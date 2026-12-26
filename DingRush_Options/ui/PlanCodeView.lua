-- The plan code window (#857, /dr plan paste): paste a code (a chat line cuts at 255 characters), name it, run or
-- save it; the saved plans with Run and Delete; the code of the route running now, to copy.
local DR = DingRush
local V = {}
DR.PlanCodeView = V

local format, tostring, tonumber, ipairs = string.format, tostring, tonumber, ipairs
local W, ROWS = 560, 6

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

-- What the box holds, in words: "Oi! and 40 more: 41 steps" or the error
function V.Preview(text)
  local PC = DR.PlanCode
  text = tostring(text or ""):gsub("%s+", "")
  if text == "" then return nil, "Paste a plan code (DRP1:...) in the box." end
  local set = PC.DecodeSet(text)
  if set and set[1] then -- #1241: several plans in one code
    local names = {}
    for i, p in ipairs(set) do names[i] = tostring(p.name or "a plan") end
    return {}, format("%d plans: %s. Run ticks them all.", #set, table.concat(names, ", "))
  end
  local v, _, msg = PC.Decode(text)
  if not v then return nil, "Not a plan: " .. tostring(msg) end
  return v, format("%s: %d steps, %s. First: %s", tostring(v.name or "a plan"), #v.steps,
    PC.Routed(v) and "the router orders them" or "in its order", PC.Words(v.steps[1]))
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
  w:SetSize(W, 340)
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
  fs(w, "GameFontNormal", 12, -10):SetText("DingRush: plan code")
  local close = CreateFrame("Button", nil, w, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", w, "TOPRIGHT", 0, 0)
  fs(w, "GameFontHighlightSmall", 16, -38):SetText("Code:")
  w.code = box(w, W - 90, 70, -34)
  fs(w, "GameFontHighlightSmall", 16, -66):SetText("Name:")
  w.name = box(w, 220, 70, -62)
  w.status = fs(w, "GameFontHighlightSmall", 16, -92, W - 32)
  w.code:SetScript("OnTextChanged", DR.Safe("plan code preview", function(self, user)
    if not user then return end
    local v, line = V.Preview(self:GetText())
    w.status:SetText(line)
    if v and v.name and w.name:GetText() == "" then w.name:SetText(tostring(v.name)) end
  end))
  local function text() return (tostring(w.code:GetText() or ""):gsub("%s+", "")) end
  button(w, "Run", 90, 16, -122, function()
    local n, why = PC.RunText(text(), w.name:GetText() ~= "" and w.name:GetText() or nil)
    if not n then w.status:SetText("Not run: " .. tostring(why)) else w:Hide() end
  end)
  button(w, "Save", 90, 112, -122, function()
    local i, why = PC.Save(w.name:GetText(), text())
    w.status:SetText(i and format("Saved as %d. %s", i, PC.Saved()[i].name) or ("Not saved: " .. tostring(why)))
    refresh(w)
  end)
  button(w, "Export my route", 140, 208, -122, function()
    local code, n = PC.ExportRoute(w.name:GetText() ~= "" and w.name:GetText() or nil)
    if not code then w.status:SetText(tostring(n)) return end
    V.Show(w, code, format("The route now: %d steps. Ctrl+C copies the whole code.", n))
  end)
  fs(w, "GameFontNormal", 16, -158):SetText("Saved plans (this character)")
  w.rows = {}
  for i = 1, ROWS do
    local y = -180 - (i - 1) * 24
    local r = { text = fs(w, "GameFontHighlightSmall", 16, y - 4, W - 200) }
    r.run = button(w, "Run", 70, W - 170, y, function()
      local p = PC.Saved()[i]
      local n, why = p and PC.RunText(p.text, p.name)
      if n then w:Hide() else w.status:SetText("Not run: " .. tostring(why)) end
    end)
    r.del = button(w, "Delete", 70, W - 92, y, function()
      PC.Delete(i)
      refresh(w)
    end)
    w.rows[i] = r
  end
  w.more = fs(w, "GameFontHighlightSmall", 16, -180 - ROWS * 24)
  if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "DingRushPlanCodeFrame") end
  return w
end

function V.Show(w, code, line)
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
  if mode == "export" then V.Show(w, text, "Ctrl+C copies the whole code; paste it in /dr plan paste or on the site.")
  else
    w.code:SetText("")
    w.name:SetText("")
    w.status:SetText("Paste a plan code (DRP1:...) in the box: Ctrl+V.")
    w.code:SetFocus()
  end
end
