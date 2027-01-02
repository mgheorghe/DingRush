-- The plan code window (#857, /dr plan paste): paste a code (a chat line cuts at 255 characters), name it, run
-- (saved and ticked, #1338; or only this one) or save it; the saved plans with Run and Delete; the code of the route running now, to copy.
local DR = DingRush
local V = {}
DR.PlanCodeView = V

local format, tostring, tonumber, ipairs = string.format, tostring, tonumber, ipairs
local W, ROWS = 560, 6
local LINE, LIST_H, MAX_LINES = 14, 168, 500
local TICK = "|TInterface\\Buttons\\UI-CheckBox-Check:12:12|t "

local function say(msg) DR.Print(msg) end
local function fs(parent, font, x, y, w)
  local f = parent:CreateFontString(nil, "ARTWORK", font)
  f:SetJustifyH("LEFT")
  f:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  if w then f:SetWidth(w) end
  return f
end
local function button(parent, text, w, x, y, fn)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, 22)
  b:SetText(text)
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  b:SetScript("OnClick", DR.Safe("plan code " .. text, fn))
  return b
end
-- One single-line box: it draws only what shows, so a code of megabytes pastes and copies whole.
local function box(parent, w, x, y)
  local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  eb:SetSize(w, 20)
  eb:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  eb:SetAutoFocus(false)
  if eb.SetMaxLetters then eb:SetMaxLetters(0) end
  if eb.SetMaxBytes then eb:SetMaxBytes(0) end
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  return eb
end

local function rowText(r)
  local words = DR.PlanCode.Words(r.e)
  if r.state == "done" then return TICK .. words end
  if r.state == "wait" then return format("%s - not now: %s", words, r.why) end
  return words .. " - left"
end

-- #1337: what the box holds, read against the game: the summary, and a row a step ({state, text}), or the error
function V.Preview(text)
  local PC = DR.PlanCode
  text = tostring(text or ""):gsub("%s+", "")
  if text == "" then return nil, "Paste a plan code (DRP1:...) in the box." end
  local set = PC.DecodeSet(text)
  local v = nil
  if not (set and set[1]) then
    local msg
    v, _, msg = PC.Decode(text)
    if not v then return nil, "Not a plan: " .. tostring(msg) end
    set = { v }
  end
  local rows, card, total, done, sec, shut = {}, {}, 0, 0, 0, nil
  for _, p in ipairs(set) do -- (#1241: several plans in one code)
    local look = PC.Look(p)
    total, done, sec = total + look.total, done + look.done, sec + (look.shut and 0 or look.sec)
    local no = look.shut and "not possible now: " .. look.shut -- #1577
    if v then
      for _, t in ipairs(PC.Card(p, look)) do card[#card + 1] = { state = "card", text = t } end -- #1584
    end
    shut = shut or no
    if not v then rows[#rows + 1] = { state = "plan", text = tostring(p.name or "a plan") .. (no and " - " .. no or "") } end
    if look.gold then rows[#rows + 1] = { state = "gold", text = look.gold } end -- #1336
    for _, r in ipairs(look.rows) do rows[#rows + 1] = { state = r.state, text = rowText(r) } end
  end
  local line = format("%d steps: %d done already, %s", total, done, v and shut or PC.LeftText(total - done, sec))
  if not v then line = format("%d plans, %s. Run ticks them all.", #set, line) end
  return v or {}, line, rows, card, v and shut ~= nil
end

-- #1584: a plan that can't be done now is still kept: ticked, grey, until it opens
local function buttons(w, no)
  w.run:SetText(no and "Keep it, grey, until it opens" or "Run")
  w.run:SetSize(no and 216 or 90, 22)
  if no then w.runOnly:Hide() else w.runOnly:Show() end
end
V.Buttons = buttons

-- The list under the code box; nil rows: empty
local function list(w, rows)
  rows = rows or {}
  local n = #rows > MAX_LINES and MAX_LINES or #rows
  for i = 1, n do
    local f = w.lines[i]
    if not f then
      f = fs(w.child, "GameFontHighlightSmall", 0, -(i - 1) * LINE, W - 60)
      f:SetWordWrap(false)
      w.lines[i] = f
    end
    f:SetText(i == MAX_LINES and #rows > MAX_LINES and format("... and %d more", #rows - i + 1) or rows[i].text)
    f:Show()
  end
  for i = n + 1, #w.lines do w.lines[i]:Hide() end
  w.child:SetHeight(n > 0 and n * LINE or 1)
  w.scroll:SetVerticalScroll(0)
end

local function refresh(w)
  local L = DR.PlanCode.Saved()
  for i, r in ipairs(w.rows) do
    local p = L[i]
    r.text:SetText(p and format("%d. %s (%d steps)", i, tostring(p.name), tonumber(p.n) or 0) or "")
    if p then r.run:Show(); r.del:Show() else r.run:Hide(); r.del:Hide() end
  end
  if DR.PlansView then DR.PlansView.Changed() end -- (#860: the Plans page behind it)
  w.more:SetText(#L > ROWS and format("... and %d more: /dr plan saved", #L - ROWS) or "")
end

local function build()
  local PC = DR.PlanCode
  local w = CreateFrame("Frame", "DingRushPlanCodeFrame", UIParent)
  w:SetSize(W, 520)
  w:SetPoint("CENTER", UIParent, "CENTER", 0, 100)
  w:SetFrameStrata("DIALOG")
  w:SetMovable(true)
  w:EnableMouse(true)
  w:RegisterForDrag("LeftButton")
  w:SetScript("OnDragStart", w.StartMoving)
  w:SetScript("OnDragStop", w.StopMovingOrSizing)
  local bg = w:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(w)
  if bg.SetColorTexture then bg:SetColorTexture(0.04, 0.04, 0.05, 0.95)
  else bg:SetTexture("Interface\\Buttons\\WHITE8X8"); bg:SetVertexColor(0.04, 0.04, 0.05, 0.95) end
  fs(w, "GameFontNormal", 12, -10):SetText("DingRush: import a plan")
  local close = CreateFrame("Button", nil, w, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", w, "TOPRIGHT", 0, 0)
  fs(w, "GameFontHighlightSmall", 16, -38):SetText("Code:")
  w.code = box(w, W - 90, 70, -34)
  fs(w, "GameFontHighlightSmall", 16, -66):SetText("Name:")
  w.name = box(w, 220, 70, -62)
  w.status = fs(w, "GameFontHighlightSmall", 16, -92, W - 32)
  w.scroll = CreateFrame("ScrollFrame", "DingRushPlanCodeScroll", w, "UIPanelScrollFrameTemplate")
  w.scroll:SetPoint("TOPLEFT", w, "TOPLEFT", 16, -110)
  w.scroll:SetSize(W - 50, LIST_H)
  w.child = CreateFrame("Frame", nil, w.scroll)
  w.child:SetSize(W - 56, 1)
  w.scroll:SetScrollChild(w.child)
  w.lines = {}
  w.code:SetScript("OnTextChanged", DR.Safe("plan code preview", function(self, user)
    if not user then return end
    local v, line, rows, card, no = V.Preview(self:GetText())
    w.status:SetText(line)
    buttons(w, no)
    card = card or {}
    for _, r in ipairs(rows or {}) do card[#card + 1] = r end -- (the card above the steps)
    list(w, card)
    if v and v.name and w.name:GetText() == "" then w.name:SetText(tostring(v.name)) end
  end))
  local function text() return (tostring(w.code:GetText() or ""):gsub("%s+", "")) end
  local function run(only)
    local n, why = PC.RunText(text(), w.name:GetText() ~= "" and w.name:GetText() or nil, only)
    if n then w:Hide() return end
    w.status:SetText("Not run: " .. tostring(why))
    refresh(w) -- (it may be saved)
  end
  w.run = button(w, "Run", 90, 16, -302, function() run() end)
  w.runOnly = button(w, "Run only this", 120, 112, -302, function() run(true) end)
  button(w, "Save", 90, 238, -302, function()
    local i, why = PC.Save(w.name:GetText(), text())
    w.status:SetText(i and format("Saved as %d. %s", i, PC.Saved()[i].name) or ("Not saved: " .. tostring(why)))
    refresh(w)
  end)
  button(w, "Export my route", 140, 334, -302, function()
    local code, n = PC.ExportRoute(w.name:GetText() ~= "" and w.name:GetText() or nil)
    if not code then w.status:SetText(tostring(n)) return end
    V.Show(w, code, format("The route now: %d steps. Ctrl+C copies the whole code.", n))
  end)
  fs(w, "GameFontNormal", 16, -338):SetText("Saved plans (this character)")
  w.rows = {}
  for i = 1, ROWS do
    local y = -360 - (i - 1) * 24
    local r = { text = fs(w, "GameFontHighlightSmall", 16, y - 4, W - 200) }
    r.run = button(w, "Run", 70, W - 170, y, function()
      local n, why = PC.RunSaved(i)
      if n then w:Hide() else w.status:SetText("Not run: " .. tostring(why)) end
    end)
    r.del = button(w, "Delete", 70, W - 92, y, function()
      PC.Delete(i)
      refresh(w)
    end)
    w.rows[i] = r
  end
  w.more = fs(w, "GameFontHighlightSmall", 16, -360 - ROWS * 24)
  if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "DingRushPlanCodeFrame") end
  return w
end

function V.Show(w, code, line)
  list(w)
  buttons(w)
  w.code:SetText(code or "")
  if w.code.SetCursorPosition then w.code:SetCursorPosition(0) end
  w.code:SetFocus()
  w.code:HighlightText()
  w.status:SetText(line or "")
end

-- mode "paste" (empty box, focused) or "export" (text in the box, selected)
function V.Open(mode, text)
  if InCombatLockdown and InCombatLockdown() then say("plan code: after the fight") return end
  local w = V.win or build()
  V.win = w
  w:Show()
  refresh(w)
  if mode == "export" then V.Show(w, text, "Ctrl+C copies the whole code; import it here (the Plans icon) or on the site.")
  else
    w.code:SetText("")
    w.name:SetText("")
    list(w)
    w.status:SetText("Paste a plan code (DRP1:...) in the box: Ctrl+V.")
    w.code:SetFocus()
  end
end
