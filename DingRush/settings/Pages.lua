-- DingRush settings, part 6: the list of pages under DingRush in the options list and their empty panels (#1117). A page's
-- rows (S.AddPage) and drawing are DingRush_Options's, loaded on a panel's first show, /dr settings and the minimap button.
local _, DR = ...
local S = DR.Settings
local type, ipairs, pairs, pcall, tostring, tonumber = type, ipairs, pairs, pcall, tostring, tonumber
local say = S._.say

-- The areas (S.ACCOUNT's and Schema.PLAIN's `area`), in the options list's order.
S.AREAS = { "route", "maps", "dungeons", "gear", "professions", "bags", "window", "data" }

-- The pages under DingRush, in this order. reg: the module whose Register() fills a page that is not an area page;
-- an area page (S.AddPage) needs none. frame: the panel's global name (default DingRushPage_<id>).
S.PAGE_ORDER = {
  { id = "route", name = "Route" },
  { id = "plan", name = "Route · My plan", reg = function() return DR.PlanPage end, frame = "DingRushPlanPanel" },
  { id = "plans", name = "Route · Plan library", reg = function() return DR.PlansView end, frame = "DingRushPlansPanel" },
  { id = "maps", name = "Maps" },
  { id = "dungeons", name = "Dungeons" },
  { id = "gear", reg = function() return DR.GearPage end, -- Specs, Weights, Selling, Tooltips and swaps
    names = { "Gear · Specs", "Gear · Weights", "Gear · Selling", "Gear · Tooltips and swaps" },
    frames = { "DingRushGearPanel_specs", "DingRushGearPanel_weights", "DingRushGearPanel_selling", "DingRushGearPanel_marks" } },
  { id = "professions", name = "Professions" },
  { id = "profnow", name = "Professions · Now", reg = function() return DR.ProfPage end, frame = "DingRushProfPanel" },
  { id = "bags", name = "Bags and alts" },
  { id = "window", name = "Window and alerts" },
  { id = "data", name = "Data", reg = function() return DR.DataPage end, frame = "DingRushDataPanel" },
  { id = "about", name = "About", reg = function() return DR.About end, frame = "DingRushAboutPanel" },
}

-- The names the options list shows, in order ("DingRush" first); S.PageName(id, i) is one page's (i: the nth of a multi-page id).
function S.ShownNames()
  local out = { "DingRush" }
  for _, o in ipairs(S.PAGE_ORDER) do
    for _, n in ipairs(o.names or { o.name }) do out[#out + 1] = n end
  end
  return out
end
function S.PageNames(id)
  for _, o in ipairs(S.PAGE_ORDER) do if o.id == id then return o.names or { o.name } end end
end
function S.PageName(id, i)
  for _, o in ipairs(S.PAGE_ORDER) do
    if o.id == id then return o.names and o.names[i or 1] or o.name end
  end
end

S.pages, S.areaPages = {}, {}

-- A Schema.PLAIN setting as an entry of the page's controls (S.Entry falls back to it).
local KIND = { check = "check", choice = "cycle", number = "number" }
local hidden
function S.Hidden(key)
  local Sch = DR.SettingsSchema
  if not (Sch and Sch.PLAIN and Sch.Entry) then return nil end
  if not hidden then
    hidden = {}
    for _, h in ipairs(Sch.PLAIN) do hidden[h.key] = { h = h } end
  end
  local slot = hidden[key]
  if not slot then return nil end
  if not slot.e then
    local h, se = slot.h, Sch.Entry(key)
    if not (se and KIND[h.kind]) then return nil end
    local e = { key = key, area = h.area, label = h.label, tip = h.tip or h.note, kind = KIND[h.kind], lo = h.lo, hi = h.hi,
      get = se.get, set = function(v) return se.set(v) end }
    if h.options then
      e.values, e.names = {}, {}
      for i, o in ipairs(h.options) do e.values[i] = o.value; e.names[o.value] = o.label end
    end
    slot.e = e
  end
  return slot.e
end

-- def = {id, name, area, rows, embed}; a row: {head} | {key, label} | {kind, label, get, set, scope, entry} | {button, fn} | {build},
-- each with indent = true and shownIf = "<key>" (or a function). embed: rows inside a page with its own Register,
-- which calls S.BuildRows(page, content, y) and S.RefreshPage(page) itself.
function S.AddPage(def)
  local page = { def = def, id = def.id, name = def.name or def.id, rows = def.rows or {}, controls = {} }
  S.pages[def.id] = page
  if def.area then S.areaPages[def.area] = page end
  return page
end
function S.AreaPage(area) return area and S.areaPages[area] or nil end
-- The schema keys a row sets: its `key`, and `entry` (one schema key, or a list) for a row with its own getter and setter.
function S.RowKeys(r)
  local out = { r.key }
  local e = r.entry
  if type(e) == "table" then for _, k in ipairs(e) do out[#out + 1] = k end elseif e then out[#out + 1] = e end
  return out
end
-- The page whose rows set a schema key (nil: none does).
function S.PageOfKey(key)
  for id, p in pairs(S.pages) do
    for _, r in ipairs(p.rows) do
      for _, k in ipairs(S.RowKeys(r)) do if k == key then return id end end
    end
  end
  return nil
end

-- The empty panels: one a page name, made at ADDON_LOADED in S.PAGE_ORDER's order. Its first show loads
-- DingRush_Options (DR.Options), whose Loaded.lua fills every panel and sets its OnShow; the show then runs that.
S.shells = {}
local function shellShow(p)
  local O = DR.Options
  if not (O and O.Load()) then
    if p.why then p.why:SetText(DR.Modules.Text("DingRush_Options")) end
    return
  end
  local fn = p:GetScript("OnShow")
  if fn and fn ~= p.shellShow then fn(p) end
end
local function orderOf(id)
  for _, o in ipairs(S.PAGE_ORDER) do if o.id == id then return o end end
end
-- S.Shell(id, i) -> the panel of the nth page of id (a multi-page id such as gear), made and listed once.
function S.Shell(id, i)
  i = i or 1
  local key = id .. "#" .. i
  if S.shells[key] then return S.shells[key] end
  local o = orderOf(id)
  if not o then return nil end
  S:Register()
  local panel = CreateFrame("Frame", o.frames and o.frames[i] or o.frame or ("DingRushPage_" .. id))
  panel.name, panel.parent, panel.pageId, panel.pageN = S.PageName(id, i), "DingRush", id, i
  panel:Hide()
  panel.bg = panel:CreateTexture(nil, "BACKGROUND") -- its own background, else other frames show through
  panel.bg:SetAllPoints(panel)
  if panel.bg.SetColorTexture then panel.bg:SetColorTexture(0.04, 0.04, 0.05, 0.94)
  else panel.bg:SetTexture("Interface\\Buttons\\WHITE8X8"); panel.bg:SetVertexColor(0.04, 0.04, 0.05, 0.94) end
  panel.bgColor = { 0.04, 0.04, 0.05, 0.94 }
  panel.why = panel:CreateFontString(nil, "ARTWORK", "GameFontDisable")
  panel.why:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, -16)
  panel.shellShow = DR.Safe("settings page load", shellShow)
  panel:SetScript("OnShow", panel.shellShow)
  if Settings and Settings.RegisterCanvasLayoutSubcategory and S.category then
    local ok, cat = pcall(Settings.RegisterCanvasLayoutSubcategory, S.category, panel, panel.name)
    if ok and cat then panel.category = cat end
  elseif InterfaceOptions_AddCategory then
    pcall(InterfaceOptions_AddCategory, panel)
  end
  S.shells[key] = panel
  return panel
end

-- Every page under DingRush in S.PAGE_ORDER's order (ADDON_LOADED, before any page's own login handler runs).
-- S.pageLog: the ids in the order they were registered.
function S.RegisterPages()
  if S.pagesDone then return end
  S.pagesDone = true
  S:Register()
  S.pageLog = {}
  for _, o in ipairs(S.PAGE_ORDER) do
    for i = 1, #(o.names or { o.name }) do
      local ok, err = pcall(S.Shell, o.id, i)
      if not ok then DR:Error("settings page " .. o.id, err) end
    end
    S.pageLog[#S.pageLog + 1] = o.id
  end
end
DR:On("ADDON_LOADED", function(_, name) if name == "DingRush" then S.RegisterPages() end end)

local function openCat(cat, panel)
  if cat and Settings and Settings.OpenToCategory then
    local cid = cat.GetID and cat:GetID() or cat.ID
    if pcall(Settings.OpenToCategory, cid) then return true end
  end
  if InterfaceOptionsFrame_OpenToCategory and panel then
    pcall(InterfaceOptionsFrame_OpenToCategory, panel)
    pcall(InterfaceOptionsFrame_OpenToCategory, panel) -- the old list needs it twice to scroll there
    return true
  end
  return false
end

-- Open one page (/dr settings <id>); in a fight, after it.
function S.OpenPage(id)
  local o = orderOf(id)
  if not o then return false end
  if InCombatLockdown and InCombatLockdown() then
    S.openPageAfterCombat = id
    say("the " .. tostring(S.PageName(id)) .. " page opens after the fight")
    return false
  end
  S.RegisterPages()
  if DR.Options then DR.Options.Load() end
  local panel = S.Shell(id)
  if openCat(panel and panel.category, panel) then return true end
  say("no settings window on this client")
  return false
end
DR:On("PLAYER_REGEN_ENABLED", function()
  local id = S.openPageAfterCombat
  if id then S.openPageAfterCombat = nil; S.OpenPage(id) end
end)

-- The main page's controls follow the settings (S.Set calls it); the open area pages too (DingRush_Options).
function S:Refresh()
  if self.charHead then
    self.charHead:SetText(string.format("This character: %s", tostring(DR.CharKey and DR.CharKey() or "?")))
  end
  for _, c in ipairs(self.controls or {}) do
    if c.refresh then
      local ok, err = pcall(c.refresh)
      if not ok then DR:Error("settings refresh", err) end
    end
  end
  if S.RefreshPages then S.RefreshPages() end
end

-- The main panel in Esc > Options > AddOns (the Settings API, else the old interface options list); its content is
-- DingRush_Options's S:Build, made on the first show.
function S:Register()
  if self.panel then return self.panel end
  local panel = CreateFrame("Frame", "DingRushSettingsPanel")
  panel.name = "DingRush"
  panel:Hide()
  panel:SetScript("OnShow", DR.Safe("settings show", function(p)
    if DR.Options then DR.Options.Load() end
    if S.Build then S:Build(p) end
    S:Refresh()
  end))
  -- #167: the overrides list follows the game while the page is open (twice a second)
  panel.ovT = 0
  panel:SetScript("OnUpdate", DR.Safe("settings overrides", function(p, dt)
    p.ovT = (p.ovT or 0) + (tonumber(dt) or 0)
    if p.ovT < 0.5 or not S.content then return end
    p.ovT = 0
    S:Refresh()
  end))
  self.panel = panel
  if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
    local ok, cat = pcall(Settings.RegisterCanvasLayoutCategory, panel, "DingRush")
    if ok and cat then
      self.category = cat
      pcall(Settings.RegisterAddOnCategory, cat)
    end
  elseif InterfaceOptions_AddCategory then
    pcall(InterfaceOptions_AddCategory, panel)
  end
  return panel
end

-- Open the main page (the Settings window is not opened in a fight: after it).
function S:Open()
  if InCombatLockdown and InCombatLockdown() then
    self.openAfterCombat = true
    say("settings open after the fight")
    return false
  end
  if DR.Options and not DR.Options.Load() then DR.Modules.Tell(DR.Options.MODULE) end
  self:Register()
  if openCat(self.category, self.panel) then return true end
  say("no settings window on this client: " .. S.Summary())
  return false
end
