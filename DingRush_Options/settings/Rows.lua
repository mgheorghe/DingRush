-- DingRush_Options (#1117): the area pages' rows on screen. A page's rows (S.AddPage in the core's settings/Pages.lua; the area
-- files here) are made on its first show into the empty panel the core listed (S.Shell).
local DR = DingRush
local S = DR.Settings
local type, ipairs, pairs, pcall, tonumber, min, setmetatable = type, ipairs, pairs, pcall, tonumber, math.min, setmetatable
local label, button, tip, W = S._.label, S._.button, S._.tip, S._.W

local ROW_CX, MARK_X = 300, W - 96 -- the cycle button's x on an area page; the grey "all characters" mark's x
local INDENT = 24

-- A row's scope: "account" for DingRushDB.settings, "character" or "realm" as the schema says, row.scope for a row of its own.
local function scopeOf(r)
  if r.scope then return r.scope end
  if r.key and S.Entry(r.key) then
    local Sch = DR.SettingsSchema
    local m = S.byKey[r.key] and Sch and Sch.ACCOUNT_META[r.key]
    return m and m.scope or "account"
  end
  return r.kind and "character" or nil -- (a heading or a button: neither)
end

-- Every row of the page is for all characters (one line under the title says so, no mark on each row).
function S.AllAccount(page)
  for _, r in ipairs(page.rows) do
    local sc = scopeOf(r)
    if sc ~= nil and sc ~= "account" then return false end
  end
  return true
end

local function shown(r)
  local c = r.shownIf
  if c == nil then return true end
  if type(c) == "function" then return c() and true or false end
  return S.Get(c) and true or false
end

-- The rows of a page into content frame f, from y; each row is a frame of its own so a hidden one leaves no gap.
function S.BuildRows(page, f, y)
  page.content = page.content or f
  local keep = S.controls
  S.controls = page.controls -- the Page.lua controls register here, not on the main page's list
  page.holders, page.top = {}, y
  for i, r in ipairs(page.rows) do
    local h = CreateFrame("Frame", nil, f)
    local dx = r.indent and INDENT or 0
    local used
    if r.head then
      local gap = i > 1 and 10 or 0
      label(h, r.head, "GameFontNormal", 12, -gap - 4)
      used = gap + 26
    elseif r.note then -- a grey line that follows r.note() (nothing: empty)
      local fs = label(h, "", "GameFontDisableSmall", 36 + dx, -2, W - 60 - dx)
      page.controls[#page.controls + 1] = { refresh = function() fs:SetText(tostring(r.note() or "")) end }
      used = 22
    elseif r.button then
      local w = r.w or min(W - 40, 24 + 7 * #r.button)
      local b = button(h, r.button, 16 + dx, 0, w, function() if r.fn then r.fn() end end)
      tip(b, r.button, r.tip)
      used = 30
    elseif r.build then -- a row that draws itself: build(holder, left) returns its height
      used = r.build(h, dx)
    else
      local e = r.key and S.Entry(r.key)
      if not e and r.kind then
        e = { key = r.key or r.label, label = r.label, kind = r.kind, tip = r.tip, values = r.values, names = r.names,
          lo = r.lo, hi = r.hi, get = r.get, put = r.set, add = r.add, drop = r.drop }
      end
      if e and (r.grey or r.show) then -- the row's own look over the entry: greyed while grey() says so, a number's words
        e = setmetatable({ grey = r.grey, gnote = r.gnote, show = r.show }, { __index = e })
      end
      if e and r.set and r.key then e = setmetatable({ put = r.set }, { __index = e }) end -- a row's own setter
      if e then used = -S.EntryRow(h, e, 0, dx, ROW_CX, r.label) else used = 0 end
      if e and r.after then r.after(page.controls[#page.controls]) end -- the row's control, for cost words
      if e and r.words then S.Words(page.controls[#page.controls], r.label, r.words) end -- r.words(): text after the label
      if e and not page.allAccount and scopeOf(r) == "account" then
        label(h, "all characters", "GameFontDisableSmall", MARK_X, -6)
      end
    end
    h:SetSize(W, used)
    h.used = used
    page.holders[i] = h
  end
  S.controls = keep
  return S.LayoutRows(page)
end

-- The text after a check's label follows words() (the plan's hours on "Plan professions").
function S.Words(c, base, words)
  local fs = c and c.frame and (rawget(c.frame, "Text") or rawget(c.frame, "text"))
  if not (fs and fs.SetText and c.refresh) then return end
  local prev = c.refresh
  c.refresh = function() prev(); fs:SetText(base .. (words() or "")) end
  c.refresh()
end

-- Places the rows that are shown, one under the other; returns the y under the last.
function S.LayoutRows(page)
  local f, y = page.content, page.top
  for i, r in ipairs(page.rows) do
    local h = page.holders[i]
    local on = shown(r)
    h:SetShown(on)
    if on then
      h:ClearAllPoints()
      h:SetPoint("TOPLEFT", f, "TOPLEFT", 0, y)
      y = y - h.used
    end
  end
  if f and f.SetHeight then f:SetHeight(-y + 20) end
  return y
end

-- A page's content: the title, one line when every row is for all characters, the rows. Made once.
function S.BuildPage(id)
  local page = S.pages[id]
  if not page or page.built or not page.content then return page end
  page.built = true
  page.allAccount = S.AllAccount(page)
  local f = page.content
  label(f, page.def.title or page.name, "GameFontNormalLarge", 12, -12)
  local y = -38
  if page.allAccount then
    label(f, "Every setting here is the same for all your characters.", "GameFontDisableSmall", 12, y, W - 24)
    y = y - 22
  end
  S.BuildRows(page, f, y - 4)
  return page
end

function S.RefreshPage(page)
  if not (page and page.built) then return end
  for _, c in ipairs(page.controls) do
    if c.refresh then
      local ok, err = pcall(c.refresh)
      if not ok then DR:Error("settings page refresh", err) end
    end
  end
  S.LayoutRows(page)
end
-- S:Refresh calls this: the area pages on screen follow a change made anywhere.
function S.RefreshPages()
  for _, p in pairs(S.pages) do
    if p.built and p.panel and p.panel:IsShown() then S.RefreshPage(p) end
  end
end

-- An area page's content in its empty panel, made on the first show.
local function fill(page)
  local panel = S.Shell(page.id)
  local scroll = CreateFrame("ScrollFrame", "DingRushPageScroll_" .. page.id, panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
  scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 4)
  local f = CreateFrame("Frame", nil, scroll)
  f:SetSize(W, 400)
  scroll:SetScrollChild(f)
  page.panel, page.content, page.category = panel, f, panel.category
  panel:SetScript("OnShow", DR.Safe("settings page show", function() S.BuildPage(page.id); S.RefreshPage(page) end))
  panel.t = 0
  panel:SetScript("OnUpdate", DR.Safe("settings page tick", function(p, dt) -- in step with buttons elsewhere (the map's 2D/3D)
    p.t = (p.t or 0) + (tonumber(dt) or 0)
    if p.t < 0.5 then return end
    p.t = 0
    S.RefreshPage(page)
  end))
  return panel
end

-- Every page of S.PAGE_ORDER into its panel: an area page's rows, else its module's Register (Loaded.lua, once).
function S.FillPages()
  S.RegisterPages()
  for _, o in ipairs(S.PAGE_ORDER) do
    local page, m = S.pages[o.id], o.reg and o.reg()
    local ok, err = true, nil
    if page and not page.def.embed then
      if not page.panel then ok, err = pcall(fill, page) end
    elseif type(m) == "table" and type(m.Register) == "function" then
      ok, err = pcall(m.Register)
    end
    if not ok then DR:Error("settings page " .. o.id, err) end
  end
end
