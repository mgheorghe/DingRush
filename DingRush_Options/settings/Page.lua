-- DingRush_Options (#1117): the main page and the controls every page draws with (S.EntryRow, S._ helpers). The panel,
-- S:Refresh and S:Open are the core's (settings/Pages.lua).
local DR = DingRush
local S = DR.Settings
local format, tostring, tonumber, type, pairs, ipairs, pcall = string.format, tostring, tonumber, type, pairs, ipairs, pcall
local min, max = math.min, math.max
local tsort = table.sort
local say = S._.say

-- The page
local W, COL = 600, 290
local function label(parent, text, font, x, y, w)
  local fs = parent:CreateFontString(nil, "ARTWORK", font or "GameFontHighlight")
  fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  if w then fs:SetWidth(w) end
  fs:SetJustifyH("LEFT")
  fs:SetText(text)
  return fs
end
local function tip(frame, title, text)
  if not text then return end
  frame:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    DR.Tip.Title(GameTooltip, title)
    DR.Tip.Note(GameTooltip, text)
    GameTooltip:Show()
  end)
  frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end
-- A checkbox: get() -> bool, set(bool). Returns the control {frame, refresh}.
local function check(parent, text, x, y, get, set, tipText)
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  cb:SetSize(24, 24)
  local fs = rawget(cb, "Text") or rawget(cb, "text")
  if type(fs) ~= "table" then
    fs = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    fs:SetPoint("LEFT", cb, "RIGHT", 2, 0)
  end
  fs:SetText(text)
  cb:SetScript("OnClick", DR.Safe("settings check", function(self) set(self:GetChecked() and true or false); S:Refresh() end))
  tip(cb, text, tipText)
  local c = { frame = cb, refresh = function() cb:SetChecked(get() and true or false) end }
  S.controls[#S.controls + 1] = c
  return c
end
-- A button that steps through values: left-click next, right-click back.
local function cycle(parent, x, y, w, textOf, values, get, set, tipText)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  b:SetSize(w, 22)
  if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
  b:SetScript("OnClick", DR.Safe("settings cycle", function(_, button)
    local cur, k = get(), 1
    for i, v in ipairs(values) do if v == cur then k = i end end
    k = button == "RightButton" and (k - 2) % #values + 1 or k % #values + 1
    set(values[k])
    S:Refresh()
  end))
  tip(b, textOf(get()), tipText)
  local c = { frame = b, refresh = function() b:SetText(textOf(get())) end }
  S.controls[#S.controls + 1] = c
  return c
end
-- Removable name buttons in a row: list() -> {{id, name}}, drop(id). Up to `most` shown.
local function tokens(parent, x, y, w, most, list, drop, empty)
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  holder:SetSize(w, 24)
  local none = label(holder, empty or "none", "GameFontDisable", 0, -4)
  local btns = {}
  local c = { frame = holder }
  function c.refresh()
    local items = list()
    tsort(items, function(a, b) return tostring(a[2]) < tostring(b[2]) end)
    none:SetShown(#items == 0)
    local cx, cy = 0, 0
    for i = 1, most do
      local b = btns[i]
      local it = items[i]
      if it then
        if not b then
          b = CreateFrame("Button", nil, holder, "UIPanelButtonTemplate")
          b:SetHeight(20)
          btns[i] = b
        end
        local text = tostring(it[2]) .. "  x"
        local bw = min(w, 24 + 7 * #text)
        if cx > 0 and cx + bw > w then cx, cy = 0, cy - 22 end
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", holder, "TOPLEFT", cx, cy)
        b:SetWidth(bw)
        b:SetText(text)
        b:SetScript("OnClick", DR.Safe("settings token", function() drop(it[1]); S:Refresh() end))
        b:Show()
        cx = cx + bw + 4
      elseif b then
        b:Hide()
      end
    end
  end
  S.controls[#S.controls + 1] = c
  return c
end
local function button(parent, text, x, y, w, fn)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  b:SetSize(w, 22)
  b:SetText(text)
  b:SetScript("OnClick", DR.Safe("settings button", function() fn(); S:Refresh() end))
  return b
end
-- A control shown only while visible() says it matters (a deadline only for "max by a level").
local function shownIf(c, visible)
  local refresh = c.refresh
  c.refresh = function()
    refresh()
    c.frame:SetShown(visible() and true or false)
  end
  return c
end

-- One account setting as a row at y (the main page's "All characters", the area pages): its control by kind.
-- dx: the indent, cx: the cycle button's x, text: the label (default e.label). Returns the y under it.
function S.EntryRow(f, e, y, dx, cx, text)
  dx, cx, text = dx or 0, cx or 150, text or e.label
  local function put(v, on) if e.put then e.put(v, on); S:Refresh() else S.Set(e.key, v, on) end end -- e.put: a row's own setter
  if e.kind == "check" then
    local c = check(f, text, 12 + dx, y, e.get, function(v) put(v) end, e.tip)
    y = y - 26
    if e.locked and S.BG_LOCKED then -- #279: shown ticked, cannot be changed; a line says why
      if c.frame.Disable then c.frame:Disable() end
      label(f, e.note, "GameFontDisableSmall", 36 + dx, y + 6, W - 60 - dx)
      y = y - 26
    end
    if e.grey then -- a row that cannot be ticked yet (e.grey() true): greyed, one line says what to do
      local why = label(f, e.gnote or "", "GameFontDisableSmall", 36 + dx, y + 6, W - 60 - dx)
      local was = c.refresh
      c.refresh = function()
        was()
        local g = e.grey() and true or false
        local fn = c.frame[g and "Disable" or "Enable"]
        if fn then fn(c.frame) end
        why:SetShown(g)
      end
      y = y - 26
    end
  elseif e.kind == "cycle" then
    label(f, text, "GameFontHighlight", 16 + dx, y - 4)
    cycle(f, cx, y, 130, function(v) return e.names[v] or v end, e.values, e.get, function(v) put(v) end, e.tip)
    y = y - 28
  elseif e.kind == "number" then
    label(f, text, "GameFontHighlight", 16 + dx, y - 4)
    local val = label(f, "", "GameFontHighlight", 300, y - 4)
    button(f, "-", 260, y, 30, function() put(max(e.lo, e.get() - 1)) end)
    button(f, "+", 330, y, 30, function() put(min(e.hi, e.get() + 1)) end)
    S.controls[#S.controls + 1] = { refresh = function() val:SetText(e.show and e.show(e.get()) or tostring(e.get())) end }
    y = y - 28
  elseif e.kind == "text" then -- #172: one name (the bank alt): type it, or "This character", or Clear
    label(f, text, "GameFontHighlight", 16 + dx, y - 4)
    local box = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    box:SetPoint("TOPLEFT", f, "TOPLEFT", 300, y)
    box:SetSize(140, 22)
    box:SetAutoFocus(false)
    box:SetScript("OnEnterPressed", DR.Safe("settings text", function(self)
      put(tostring(self:GetText() or ""))
      self:ClearFocus()
    end))
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    tip(box, e.label, e.tip)
    S.controls[#S.controls + 1] = { refresh = function()
      if not (box.HasFocus and box:HasFocus()) then box:SetText(tostring(e.get() or "")) end
    end }
    y = y - 26
    local me = button(f, "This character", 300, y, 110, function()
      put(DR.Bank and DR.Bank.Me() or (UnitName and UnitName("player")) or "")
    end)
    tip(me, e.label, "This character is the bank alt: it shows what to send back, list and collect at the mailbox.")
    button(f, "Clear", 414, y, 60, function() put("") end)
    y = y - 26
    local pick
    pick = button(f, "Pick", 300, y, 110, function()
      local B = DR.Bank
      local list = B and B.Alts and B:Alts() or {}
      local entries = { { title = true, text = "Bank alt" } }
      for _, a in ipairs(list) do
        entries[#entries + 1] = { key = "alt:" .. a.name, text = B.AltLine(a), func = function() put(a.name) end }
      end
      if #list == 0 then entries[#entries + 1] = { key = "none", text = "No other character of yours here yet", func = function() end } end
      if DR.UI and DR.UI.ShowMenu then DR.UI:ShowMenu(pick, entries) end
    end)
    tip(pick, e.label, "Choose one of your other characters in this world and faction.")
    y = y - 30
  elseif e.kind == "zones" then -- preferred / avoided zones: a button for the zone you stand in, the zones as tokens
    label(f, text, "GameFontHighlight", 16 + dx, y - 4)
    tip(button(f, "Add this zone", 150, y, 120, function() e.add() end), text, e.tip)
    y = y - 26
    tokens(f, 32 + dx, y, W - 48 - dx, 12, function()
      local out = {}
      for id, name in pairs(e.get()) do out[#out + 1] = { id, name } end
      return out
    end, function(id) e.drop(id) end)
    y = y - 50
  elseif e.kind == "names" then
    label(f, text, "GameFontHighlight", 16 + dx, y - 4)
    local box = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    box:SetPoint("TOPLEFT", f, "TOPLEFT", 300, y)
    box:SetSize(180, 22)
    box:SetAutoFocus(false)
    box:SetScript("OnEnterPressed", DR.Safe("settings name", function(self)
      local t = tostring(self:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
      if t ~= "" then put(t, true) end
      self:SetText("")
      self:ClearFocus()
    end))
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    tip(box, e.label, e.tip)
    y = y - 26
    tokens(f, 32 + dx, y, W - 48 - dx, 12, function()
      local out = {}
      for k, v in pairs(e.get()) do out[#out + 1] = { k, v } end
      return out
    end, function(k) put(tostring(e.get()[k] or k), false) end, "none added")
    y = y - 50
  end
  return y
end

function S:Build(panel)
  if self.content then return self.content end
  self.controls = {}
  local scroll = CreateFrame("ScrollFrame", "DingRushSettingsScroll", panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
  scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 4)
  local f = CreateFrame("Frame", nil, scroll)
  f:SetSize(W, 1200)
  scroll:SetScrollChild(f)
  self.scroll, self.content = scroll, f
  local y = -12
  self.versionHead = label(f, "DingRush v" .. tostring(DR.version), "GameFontNormalLarge", 12, y)
  y = y - 24
  label(f, "Preferences steer the route; what you do in the game always wins. A change plans the route again.",
    "GameFontHighlightSmall", 12, y, W - 24)
  y = y - 26
  self.charHead = label(f, "", "GameFontNormal", 12, y, W - 24)
  y = y - 26

  -- #167: what you told the router that differs from its plain plan
  if DR.Overrides then y = DR.Overrides.Section(f, y) end

  -- (every setting has a page of its area: the area files beside this one; this page holds no setting row)
  if DR.Plan and DR.Plan.OptionsSection then y = DR.Plan.OptionsSection(f, y, label, W, S.controls) end
  f:SetHeight(-y + 20)
  return f
end

-- The active overrides (settings/Overrides.lua): a header with "Clear all" and O.ROWS rows (label + Clear), refreshed with the page.
local O = DR.Overrides
function O.Section(f, y)
  local clearAll = button(f, "Clear all", 150, y + 4, 90, function() O.ClearAll() end)
  label(f, "Active overrides", "GameFontNormal", 12, y)
  y = y - 26
  local none = label(f, "None: the route is the router's own plan.", "GameFontDisable", 32, y - 4, W - 60)
  local rows = {}
  for i = 1, O.ROWS do
    local ry = y - (i - 1) * 24
    local txt = label(f, "", "GameFontHighlight", 32, ry - 4, W - 160)
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetPoint("TOPLEFT", f, "TOPLEFT", W - 110, ry + 2)
    b:SetSize(80, 22)
    b:SetText("Clear")
    b:SetScript("OnClick", DR.Safe("settings override clear", function() if b.entry then O.Clear(b.entry) end end))
    b:SetScript("OnEnter", DR.Safe("settings override tip", function(self)
      if GameTooltip and self.entry then
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(tostring(self.entry.tip), 1, 1, 1, true)
        GameTooltip:Show()
      end
    end))
    b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    rows[i] = { text = txt, btn = b }
  end
  S.controls[#S.controls + 1] = { refresh = function()
    local list = O.List()
    none:SetShown(#list == 0)
    clearAll:SetShown(#list > 0)
    for i, r in ipairs(rows) do
      local e = list[i]
      r.btn.entry = e
      r.text:SetText(e and e.short or "")
      r.btn:SetShown(e ~= nil)
    end
  end }
  S.overrideRows = rows
  return y - O.ROWS * 24 - 8
end

S._.W, S._.label, S._.button, S._.tip, S._.check, S._.cycle = W, label, button, tip, check, cycle
S._.shownIf = shownIf
