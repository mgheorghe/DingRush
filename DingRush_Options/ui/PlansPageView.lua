-- PlansPage, part 2/2 (#860): the Plans page, a child of the DingRush options: what is active now, then the plans by
-- kind, one row each with a tick box (#1229) and Export; your own also Rename (in the row) and Delete (asks once more).
-- No static popups or dropdown menus (SPEC.md #138). Rows are pooled: a refresh makes no new frames.
local DR = DingRush
local Plans = DR.Plans
local pcall, ipairs, pairs, tostring, format = pcall, ipairs, pairs, tostring, string.format

local W, X0, ROW, HEAD = 580, 16, 34, 30
local X1 = X0 + 28 -- a row's text, right of its tick box
local BTN, GAP, BX = 62, 4, 384 -- a row's buttons: width, gap, where the first one starts
local V = { rows = {}, heads = {} }
DR.PlansView = V

V.SECTIONS = {
  { kind = "builtin", title = "Your built-in plan", note = "Either tick sets your Dungeons setting to match. It goes on when the other ticked plans are done." },
  { kind = "range", title = "A part of it, by level", note = "Only that part's quests; your built-in plan comes back after." },
  { kind = "custom", title = "Your own plans", note = "Plan codes (DRP1:...) and the level ranges you saved. For this character." },
  { kind = "attune", title = "Attunements and keys", note = "While you level, a tick runs it beside leveling, where it pays. Go now runs it alone." },
  { kind = "dungeon", title = "Dungeons", note = "While you level, a tick makes one run a goal of leveling. No tick: only when it pays. Go now starts it." },
}

local function fs(parent, font, x, y, w)
  local f = parent:CreateFontString(nil, "ARTWORK", font)
  f:SetJustifyH("LEFT")
  f:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  if w then f:SetWidth(w) end
  if w and f.SetWordWrap then f:SetWordWrap(false) end
  return f
end
local function button(parent, text, w, fn)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, 22)
  b:SetText(text)
  b:SetScript("OnClick", DR.Safe("plans " .. text, fn))
  return b
end
local function box(parent, w, enter)
  local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  eb:SetSize(w, 20)
  eb:SetAutoFocus(false)
  eb:SetScript("OnEnterPressed", DR.Safe("plans box", enter))
  return eb
end
local function at(o, x, y)
  o:ClearAllPoints()
  o:SetPoint("TOPLEFT", V.frame, "TOPLEFT", x, y)
  o:Show()
end
local function say(text) V.status:SetText(text or "") end
local function result(ok, what, got) say(ok and format(what, tostring(got)) or tostring(got)) end

-- The page's lines (pure, tested): { head = section } and { e = entry }, in order
function V.Layout(list)
  local out = {}
  for _, s in ipairs(V.SECTIONS) do
    out[#out + 1] = { head = s }
    for _, e in ipairs(list) do if e.kind == s.kind then out[#out + 1] = { e = e } end end
  end
  for _, f in ipairs(Plans.families) do -- #1218: a made family has a heading only while it has rows
    local at0 = #out + 1
    for _, e in ipairs(list) do if e.kind == "made" and e.family == f.id then out[#out + 1] = { e = e } end end
    if out[at0] then table.insert(out, at0, { head = { kind = "made", title = f.title, note = f.note or "" } }) end
  end
  return out
end

local function endRename() V.renaming = nil; V.name:ClearFocus(); V.name:Hide() end
local function saveName(e)
  local ok, got = Plans.Rename(e, V.name:GetText())
  if ok then endRename() end
  V.Refresh()
  result(ok, "Renamed to %s.", got)
end

local function tick(r)
  local e, want = r.e, not r.e.on
  local ok, why = Plans[want and "Tick" or "Untick"](e)
  V.Refresh()
  say(ok and "" or (want and "Not ticked: " or "Still ticked: ") .. tostring(why))
end

local function row(i)
  local r = V.rows[i]
  if r then return r end
  local f = V.frame
  r = { name = fs(f, "GameFontHighlight", X1, 0, BX - X1 - 10), detail = fs(f, "GameFontHighlightSmall", X1, 0, BX - X1 - 10) }
  r.tick = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
  r.tick:SetSize(24, 24)
  r.tick:SetScript("OnClick", DR.Safe("plans tick", function() tick(r) end))
  r.export = button(f, "Export", BTN, function()
    local text, n = Plans.Export(r.e)
    if not text then say("Not exported: " .. tostring(n)) return end
    say(format("%s: %d steps, %d characters.", r.e.name, n or 0, #text))
    DR.PlanCodeView.Open("export", text)
  end)
  r.rename = button(f, "Rename", BTN, function()
    if V.renaming == r.e.id then saveName(r.e) return end
    V.renaming, V.sure = r.e.id, nil
    V.name:SetText(r.e.name)
    V.Refresh()
    V.name:SetFocus()
    V.name:HighlightText()
  end)
  r.delete = button(f, "Delete", BTN, function()
    if V.sure ~= r.e.id then V.sure = r.e.id; V.Refresh() say("Click Sure? to delete " .. r.e.name .. ".") return end
    local ok, got = Plans.Delete(r.e)
    endRename()
    V.Refresh()
    result(ok, "Deleted %s.", got)
  end)
  r.go = button(f, "Go now", BTN, function() -- #1240: Select, for a row whose tick belongs to leveling
    local ok, why = Plans.Select(r.e)
    V.Refresh()
    say(ok and "" or "Not started: " .. tostring(why))
  end)
  V.rows[i] = r
  return r
end

-- Your leveling plan is over at 60: its box can't be ticked
function V.Over(e) return e.kind == "builtin" and DR.Nav.MyLevel() >= Plans.TOP end
-- A row's second line: why it can't be done, else what is left (once it is known) and what the plan is
function V.Detail(e)
  if e.goal or e.lev and e.available == false then return e.lev .. " \194\183 " .. (e.why and tostring(e.why) or e.detail) end -- #1240
  if e.available == false then return "Not now: " .. tostring(e.why or "a step of it can't be done yet") end
  local words = e.on and e.pid and DR.PlanCode.RowWords(e.pid) -- #1584
  if words then return words end
  local left = Plans.LeftText(e, not e.on)
  local text = e.why and tostring(e.why) or e.detail
  if e.lev then text = e.lev .. " \194\183 " .. text end
  return left and left .. " \194\183 " .. text or text
end

-- What is left of the plans that are not ticked, one row a frame
local filling
local function fill()
  filling = nil
  if not (V.panel and V.panel:IsShown()) then return end
  for _, r in ipairs(V.rows) do
    local e = r.e
    if e and r.detail:IsShown() and e.kind ~= "range" and e.available ~= false and not e.goal and not e.filled then
      e.filled = true
      Plans.Left(e)
      r.detail:SetText(V.Detail(e))
      filling = true
      C_Timer.After(0, DR.Safe("plans fill", fill))
      return
    end
  end
end

local function drawRow(r, e, y)
  r.e = e
  local renaming = V.renaming == e.id
  r.name:SetText(e.name)
  local no = e.available == false and not e.lev
  if r.name.SetFontObject then r.name:SetFontObject(no and "GameFontDisable" or e.active and "GameFontNormal" or "GameFontHighlight") end
  if r.detail.SetFontObject then r.detail:SetFontObject(no and "GameFontDisableSmall" or "GameFontHighlightSmall") end
  local _, grey = e.on and e.pid and DR.PlanCode.RowWords(e.pid)
  if grey and r.name.SetFontObject then r.name:SetFontObject("GameFontDisable"); r.detail:SetFontObject("GameFontDisableSmall") end
  r.detail:SetText(V.Detail(e))
  at(r.name, X1, y - 3)
  at(r.detail, X1, y - 18)
  at(r.tick, X0 - 2, y - 3)
  r.tick:SetChecked(e.on)
  if e.on or not (no or V.Over(e)) then r.tick:Enable() else r.tick:Disable() end
  at(r.export, BX, y - 4)
  if renaming then
    r.name:Hide()
    at(V.name, X1 + 6, y)
    V.name.e = e
  end
  if e.custom then
    r.rename:SetText(renaming and "Save" or "Rename")
    r.delete:SetText(V.sure == e.id and "Sure?" or "Delete")
    at(r.rename, BX + BTN + GAP, y - 4)
    at(r.delete, BX + 2 * (BTN + GAP), y - 4)
  else
    r.rename:Hide()
    r.delete:Hide()
  end
  if e.go and e.available ~= false then at(r.go, BX + BTN + GAP, y - 4) else r.go:Hide() end
end

local function head(i)
  local h = V.heads[i]
  if not h then
    h = { title = fs(V.frame, "GameFontNormal", X0, 0, W - X0), note = fs(V.frame, "GameFontHighlightSmall", X0, 0, W - X0) }
    V.heads[i] = h
  end
  return h
end

-- What a section's heading line holds at its right: Add a code, the level range to save
local function drawTools(kind, y)
  if kind == "custom" then at(V.add, W - 110, y)
  elseif kind == "range" then
    at(V.lo, W - 222, y - 1)
    at(V.to, W - 186, y - 6)
    at(V.hi, W - 166, y - 1)
    at(V.range, W - 130, y)
  end
end

local function draw()
  local list = Plans.List()
  local _, own = Plans.Now(list)
  local head1, under = Plans.Head(list)
  V.now:SetText(head1)
  V.under:SetText(under)
  if own then V.back:Hide() else V.back:Show() end
  V.class:SetChecked(Plans.ClassOn())
  V.classText:SetText(Plans.ClassText())
  V.name:Hide()
  local y, nr, nh = -144, 0, 0
  for _, l in ipairs(V.Layout(list)) do
    if l.head then
      nh = nh + 1
      local h = head(nh)
      y = y - 12
      h.title:SetText(l.head.title)
      h.note:SetText(l.head.note)
      at(h.title, X0, y - 4)
      at(h.note, X0, y - 20)
      drawTools(l.head.kind, y)
      y = y - HEAD - 6
    else
      nr = nr + 1
      drawRow(row(nr), l.e, y)
      y = y - ROW
    end
  end
  for i = nr + 1, #V.rows do
    for k, o in pairs(V.rows[i]) do if k ~= "e" then o:Hide() end end
  end
  for i = nh + 1, #V.heads do V.heads[i].title:Hide(); V.heads[i].note:Hide() end
  V.frame:SetHeight(-y + 20)
  if not filling then filling = true; C_Timer.After(0, DR.Safe("plans fill", fill)) end
end

local function build(f)
  fs(f, "GameFontNormalLarge", X0, -12):SetText("Route · Plan library")
  fs(f, "GameFontHighlightSmall", X0, -34, W - X0):SetText("Tick the plans DingRush runs. While you level, a chain of quests runs beside leveling. Export: a code to share.")
  V.now = fs(f, "GameFontNormal", X0, -60, W - X0 - 170)
  V.back = button(f, "Back to my plan", 130, function() Plans.Back(); V.Refresh(); say() end)
  V.back:SetPoint("TOPLEFT", f, "TOPLEFT", W - 130, -56)
  V.under = fs(f, "GameFontHighlightSmall", X0, -80, W - X0)
  V.status = fs(f, "GameFontHighlightSmall", X0, -96, W - X0)
  V.class = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate") -- #1569
  V.class:SetSize(24, 24)
  V.class:SetPoint("TOPLEFT", f, "TOPLEFT", X0 - 2, -115)
  V.class:SetScript("OnClick", DR.Safe("plans class", function() Plans.SetClass(not Plans.ClassOn()); V.Refresh(); say() end))
  fs(f, "GameFontHighlight", X1, -112, W - X1):SetText("Class quests")
  V.classText = fs(f, "GameFontHighlightSmall", X1, -127, W - X1)
  V.add = button(f, "Import a code", 110, function() DR.PlanCodeView.Open("paste") end)
  local function saveRange()
    local ok, got = Plans.AddRange(V.lo:GetText(), V.hi:GetText())
    V.Refresh()
    result(ok, "Saved as %s, under your own plans.", got)
  end
  V.lo, V.hi = box(f, 30, saveRange), box(f, 30, saveRange)
  for _, b in ipairs({ V.lo, V.hi }) do
    if b.SetNumeric then b:SetNumeric(true) end
    b:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  end
  V.to = fs(f, "GameFontHighlightSmall", X0, 0)
  V.to:SetText("to")
  V.range = button(f, "Save these levels", 130, saveRange)
  V.name = box(f, BX - X1 - 20, function(self) saveName(self.e) end)
  V.name:SetScript("OnEscapePressed", function() endRename(); V.Refresh() end)
  V.built = true
end

-- Draw it again, when it is on screen
function V.Refresh()
  if not V.frame then return end
  if not V.built then build(V.frame) end
  draw()
end
-- The plans changed outside the page (the code window, /dr plans)
function V.Changed()
  if V.panel and V.built and V.panel:IsShown() then V.renaming, V.sure = nil, nil; V.Refresh() end
end

-- a tick changed or a plan ended (a name being typed stays)
Plans.OnChange(function() if V.panel and V.built and V.panel:IsShown() and not V.renaming then V.Refresh() end end)

function V.Open()
  local cat = V.category
  if cat and Settings and Settings.OpenToCategory then
    local id = cat.GetID and cat:GetID() or cat.ID
    if pcall(Settings.OpenToCategory, id) then return end
  end
  if DR.Settings and DR.Settings.Open then DR.Settings:Open() end
end

function V.Register()
  if V.panel then return V.panel end
  local panel = DR.Settings.Shell("plans") -- the core's empty panel, listed at login
  local scroll = CreateFrame("ScrollFrame", "DingRushPlansScroll", panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
  scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 4)
  local f = CreateFrame("Frame", nil, scroll)
  f:SetSize(W + X0, 600)
  scroll:SetScrollChild(f)
  V.frame = f
  panel:SetScript("OnShow", DR.Safe("plans page show", function() V.renaming, V.sure = nil, nil; V.Refresh(); say() end))
  V.panel = panel
  V.category = panel.category
  return panel
end
