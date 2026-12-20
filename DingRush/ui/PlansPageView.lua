-- PlansPage, part 2/2 (#860): the Plans page, a child of the DingRush options: what is active now, then the plans by
-- kind, one row each with Select and Export; your own also Rename (in the row) and Delete (asks once more).
-- No static popups or dropdown menus (SPEC.md #138). Rows are pooled: a refresh makes no new frames.
local _, DR = ...
local Plans = DR.Plans
local pcall, ipairs, pairs, tostring, format = pcall, ipairs, pairs, tostring, string.format

local W, X0, ROW, HEAD = 580, 16, 34, 30
local BTN, GAP, BX = 62, 4, 318 -- a row's buttons: width, gap, where the first one starts
local V = { rows = {}, heads = {} }
DR.PlansView = V

V.SECTIONS = {
  { kind = "builtin", title = "Your built-in plan", note = "Select sets your Dungeons setting to match." },
  { kind = "range", title = "A part of it, by level", note = "Only that part's quests; your built-in plan comes back after." },
  { kind = "custom", title = "Your own plans", note = "Plan codes (DRP1:...) and the level ranges you saved. For this character." },
  { kind = "dungeon", title = "Dungeons", note = "Its quests and the run first, then your plan goes on." },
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
  return out
end

local function endRename() V.renaming = nil; V.name:ClearFocus(); V.name:Hide() end
local function saveName(e)
  local ok, got = Plans.Rename(e, V.name:GetText())
  if ok then endRename() end
  V.Refresh()
  result(ok, "Renamed to %s.", got)
end

local function row(i)
  local r = V.rows[i]
  if r then return r end
  local f = V.frame
  r = { name = fs(f, "GameFontHighlight", X0, 0, BX - X0 - 10), detail = fs(f, "GameFontHighlightSmall", X0, 0, BX - X0 - 10) }
  r.select = button(f, "Select", BTN, function()
    local ok, why = Plans.Select(r.e)
    V.Refresh()
    result(ok, "%s", ok and "" or "Not selected: " .. tostring(why))
  end)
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
  V.rows[i] = r
  return r
end

local function drawRow(r, e, y)
  r.e = e
  local renaming = V.renaming == e.id
  r.name:SetText(e.name)
  if r.name.SetFontObject then r.name:SetFontObject(e.active and "GameFontNormal" or "GameFontHighlight") end
  r.detail:SetText(e.detail)
  at(r.name, X0, y - 3)
  at(r.detail, X0, y - 18)
  at(r.select, BX, y - 4)
  r.select:SetText(e.active and "Active" or "Select")
  if e.active then r.select:Disable() else r.select:Enable() end
  at(r.export, BX + BTN + GAP, y - 4)
  if renaming then
    r.name:Hide()
    at(V.name, X0 + 6, y)
    V.name.e = e
  end
  if e.custom then
    r.rename:SetText(renaming and "Save" or "Rename")
    r.delete:SetText(V.sure == e.id and "Sure?" or "Delete")
    at(r.rename, BX + 2 * (BTN + GAP), y - 4)
    at(r.delete, BX + 3 * (BTN + GAP), y - 4)
  else
    r.rename:Hide()
    r.delete:Hide()
  end
end

local function head(i)
  local h = V.heads[i]
  if not h then
    h = { title = fs(V.frame, "GameFontNormal", X0, 0, W - X0), note = fs(V.frame, "GameFontHighlightSmall", X0, 0, W - X0) }
    V.heads[i] = h
  end
  return h
end

-- What a section's heading line holds at its right: Add a code, the level range to save, the dungeons of other levels
local function drawTools(kind, y)
  if kind == "custom" then at(V.add, W - 110, y)
  elseif kind == "dungeon" then
    V.more:SetText(V.all and "For my level" or "Show all")
    at(V.more, W - 110, y)
  elseif kind == "range" then
    at(V.lo, W - 222, y - 1)
    at(V.to, W - 186, y - 6)
    at(V.hi, W - 166, y - 1)
    at(V.range, W - 130, y)
  end
end

local function draw()
  local list = Plans.List(V.all)
  local now, own = Plans.Now(list)
  V.now:SetText("Active now: " .. now)
  if own then V.back:Hide() else V.back:Show() end
  V.name:Hide()
  local y, nr, nh = -96, 0, 0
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
end

local function build(f)
  fs(f, "GameFontNormalLarge", X0, -12):SetText("Plans")
  fs(f, "GameFontHighlightSmall", X0, -34, W - X0):SetText("Choose the plan DingRush runs. Export gives any of them as a code to share.")
  V.now = fs(f, "GameFontNormal", X0, -60, W - X0 - 170)
  V.back = button(f, "Back to my plan", 130, function() Plans.Back(); V.Refresh(); say() end)
  V.back:SetPoint("TOPLEFT", f, "TOPLEFT", W - 130, -56)
  V.status = fs(f, "GameFontHighlightSmall", X0, -80, W - X0)
  V.add = button(f, "Add a code", 110, function() DR.PlanCodeView.Open("paste") end)
  V.more = button(f, "Show all", 110, function() V.all = not V.all; V.Refresh() end)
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
  V.name = box(f, BX - X0 - 20, function(self) saveName(self.e) end)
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
  local panel = CreateFrame("Frame", "DingRushPlansPanel")
  panel.name, panel.parent = "Plans", "DingRush"
  panel:Hide()
  panel.bg = panel:CreateTexture(nil, "BACKGROUND")
  panel.bg:SetAllPoints(panel)
  if panel.bg.SetColorTexture then panel.bg:SetColorTexture(0.04, 0.04, 0.05, 0.94)
  else panel.bg:SetTexture("Interface\\Buttons\\WHITE8X8"); panel.bg:SetVertexColor(0.04, 0.04, 0.05, 0.94) end
  local scroll = CreateFrame("ScrollFrame", "DingRushPlansScroll", panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
  scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 4)
  local f = CreateFrame("Frame", nil, scroll)
  f:SetSize(W + X0, 600)
  scroll:SetScrollChild(f)
  V.frame = f
  panel:SetScript("OnShow", DR.Safe("plans page show", function() V.renaming, V.sure = nil, nil; V.Refresh(); say() end))
  V.panel = panel
  local S = DR.Settings
  if S and S.Register then S:Register() end
  if Settings and Settings.RegisterCanvasLayoutSubcategory and S and S.category then
    local ok, cat = pcall(Settings.RegisterCanvasLayoutSubcategory, S.category, panel, "Plans")
    if ok and cat then V.category = cat end
  elseif InterfaceOptions_AddCategory then
    pcall(InterfaceOptions_AddCategory, panel)
  end
  return panel
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", DR.Safe("plans page login", function() V.Register() end)) -- #1012: apart from the show
