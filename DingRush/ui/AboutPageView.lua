-- AboutPage, part 2/2 (#644): the About page, a child of the DingRush options: the sections of About.Build as text,
-- the links as read-only boxes to copy from, the share checkbox. No static popups or dropdown menus (SPEC.md #138).
local _, DR = ...
local About = DR.About
local pcall, ipairs = pcall, ipairs

local W, X0 = 580, 16
local V = {}
About.view = V

local function fs(parent, font, x, y, w)
  local f = parent:CreateFontString(nil, "ARTWORK", font)
  f:SetJustifyH("LEFT")
  f:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  if w then f:SetWidth(w) end
  return f
end

-- A one-line read-only box: a key typed puts the text back.
local function linkBox(parent, x, y, text)
  local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  eb:SetSize(W - X0 - 24, 20)
  eb:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 6, y)
  eb:SetAutoFocus(false)
  eb:SetText(text)
  eb:SetCursorPosition(0)
  eb:SetScript("OnTextChanged", function(self, user) if user then self:SetText(text); self:HighlightText() end end)
  eb:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  return eb
end

local function build(f)
  local info = About.Gather()
  local y = -12
  fs(f, "GameFontNormalLarge", X0, y):SetText("About")
  y = y - 30
  for _, s in ipairs(About.Build(info)) do
    fs(f, "GameFontNormal", X0, y):SetText(s.title)
    y = y - 20
    for _, l in ipairs(s.lines) do
      if s.copy then
        local label, link = l:match("^(.-: )(.*)$")
        fs(f, "GameFontHighlightSmall", X0, y):SetText(label or "")
        y = y - 14
        linkBox(f, X0, y, link or l)
        y = y - 26
      else
        local t = fs(f, "GameFontHighlightSmall", X0, y, W - X0)
        t:SetText(l)
        y = y - (t.GetStringHeight and t:GetStringHeight() or 14) - 4
      end
    end
    if s.title == "Sharing" and info.canShare then
      local cb = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
      cb:SetPoint("TOPLEFT", f, "TOPLEFT", X0 - 4, y)
      cb:SetChecked(info.share)
      fs(f, "GameFontHighlight", X0 + 26, y - 6):SetText("Take part in sharing world facts")
      cb:SetScript("OnClick", function(self) About.SetShare(self:GetChecked() and true or false) end)
      V.share = cb
      y = y - 30
    end
    y = y - 10
  end
  f:SetHeight(-y + 20)
end

function About.Register()
  if About.panel then return About.panel end
  local panel = CreateFrame("Frame", "DingRushAboutPanel")
  panel.name, panel.parent = "About", "DingRush"
  panel:Hide()
  panel.bg = panel:CreateTexture(nil, "BACKGROUND")
  panel.bg:SetAllPoints(panel)
  if panel.bg.SetColorTexture then panel.bg:SetColorTexture(0.04, 0.04, 0.05, 0.94)
  else panel.bg:SetTexture("Interface\\Buttons\\WHITE8X8"); panel.bg:SetVertexColor(0.04, 0.04, 0.05, 0.94) end
  local scroll = CreateFrame("ScrollFrame", "DingRushAboutScroll", panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
  scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 4)
  local f = CreateFrame("Frame", nil, scroll)
  f:SetSize(W + X0, 600)
  scroll:SetScrollChild(f)
  build(f)
  About.panel = panel
  local S = DR.Settings
  if S and S.Register then S:Register() end
  if Settings and Settings.RegisterCanvasLayoutSubcategory and S and S.category then
    local ok, cat = pcall(Settings.RegisterCanvasLayoutSubcategory, S.category, panel, "About")
    if ok and cat then About.category = cat end
  elseif InterfaceOptions_AddCategory then
    pcall(InterfaceOptions_AddCategory, panel)
  end
  return panel
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", DR.Safe("about page", function() About.Register() end))
