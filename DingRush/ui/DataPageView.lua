-- DataPage, part 2/2 (#342, W13): the Data page, a child of the DingRush options beside Plan and Professions:
-- "Export my play data" (what it takes, the button, the text selected for Ctrl+C, part by part when it is long) and
-- "Import settings from the website" (the paste box, the preview, Apply, Undo); the copy window of /dr export data.
local _, DR = ...
local DP = DR.DataPage
local tostring, pcall, type = tostring, pcall, type
local concat = table.concat

local W, X0 = 580, 16
DP.COPY_H, DP.PASTE_H = 80, 56   -- the boxes' heights (px)
DP.PREVIEW_LINES = 8             -- the import preview's lines before "... and N more"
DP.PASTE_MAX = 8192              -- the paste box's letters (a settings text is at most 4,096 after its header)

local function say(msg) DR.Print(msg) end
local function enable(b, on) if on then b:Enable() else b:Disable() end end

local function fs(parent, font, x, y, w)
  local f = parent:CreateFontString(nil, "ARTWORK", font)
  f:SetJustifyH("LEFT")
  if f.SetJustifyV then f:SetJustifyV("TOP") end
  f:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  if w then f:SetWidth(w) end
  return f
end

local function button(parent, text, w, x, y)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, 22)
  b:SetText(text)
  if x then b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y) end
  return b
end

-- A multi-line edit box in a scroll frame with a dark background: the scroll frame and the edit box.
local function textBox(parent, name, w, h, maxLetters)
  local sf = CreateFrame("ScrollFrame", name, parent, "UIPanelScrollFrameTemplate")
  sf:SetSize(w, h)
  local bg = sf:CreateTexture(nil, "BACKGROUND")
  bg:SetPoint("TOPLEFT", sf, "TOPLEFT", -4, 4)
  bg:SetPoint("BOTTOMRIGHT", sf, "BOTTOMRIGHT", 4, -4)
  if bg.SetColorTexture then bg:SetColorTexture(0, 0, 0, 0.6)
  else bg:SetTexture("Interface\\Buttons\\WHITE8X8"); bg:SetVertexColor(0, 0, 0, 0.6) end
  local eb = CreateFrame("EditBox", nil, sf)
  eb:SetMultiLine(true)
  eb:SetAutoFocus(false)
  eb:SetFontObject(ChatFontNormal or GameFontHighlightSmall)
  eb:SetWidth(w)
  eb:SetHeight(h)
  if eb.SetMaxLetters then eb:SetMaxLetters(maxLetters or 0) end
  if eb.SetMaxBytes and not maxLetters then eb:SetMaxBytes(0) end
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  sf:SetScrollChild(eb)
  sf:EnableMouse(true)
  sf:SetScript("OnMouseDown", function() eb:SetFocus() end)
  return sf, eb
end

---------------------------------------------------------------------------
-- The copy box: the text selected, "Part i of n" with < and > when it is long
---------------------------------------------------------------------------
local function newCopy(parent, name, x, y, w)
  local c = { parts = {}, i = 1 }
  c.label = fs(parent, "GameFontHighlightSmall", x, y)
  c.prev = button(parent, "<", 26)
  c.next = button(parent, ">", 26)
  c.prev:SetPoint("LEFT", c.label, "RIGHT", 8, 0)
  c.next:SetPoint("LEFT", c.prev, "RIGHT", 2, 0)
  c.scroll, c.edit = textBox(parent, name, w - 24, DP.COPY_H)
  c.scroll:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 4, y - 22)
  local eb = c.edit
  eb:SetScript("OnTextChanged", function(self, user)   -- read only: a key typed puts the text back
    if user and self.fixed then self:SetText(self.fixed); self:HighlightText() end
  end)
  eb:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
  eb:SetScript("OnMouseUp", function(self) self:HighlightText() end)
  local function show(i, quiet)
    local n = #c.parts
    c.i = math.max(1, math.min(i, n))
    local text = c.parts[c.i] or ""
    eb.fixed = text
    eb:SetText(text)
    if n == 0 then c.label:SetText("")
    elseif n == 1 then c.label:SetText("Ctrl+C to copy, then paste it on the website.")
    else c.label:SetText(("Part %d of %d: Ctrl+C to copy, paste it on the website, then the next part."):format(c.i, n)) end
    if n > 1 then c.prev:Show(); c.next:Show() else c.prev:Hide(); c.next:Hide() end
    enable(c.prev, c.i > 1)
    enable(c.next, c.i < n)
    if n > 0 and not quiet and eb:IsVisible() then eb:SetFocus(); eb:HighlightText() end
  end
  c.prev:SetScript("OnClick", function() show(c.i - 1) end)
  c.next:SetScript("OnClick", function() show(c.i + 1) end)
  function c.SetParts(parts, quiet)   -- quiet: no focus (the page's OnShow)
    c.parts = parts or {}
    show(1, quiet)
  end
  c.Show = show
  c.prev:Hide(); c.next:Hide()
  return c
end
DP.NewCopy = newCopy

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------
local V = {}
DP.view = V

function V.UpdateExport()
  if not V.info then return end
  local lines = DP.PreviewLines()
  V.info:SetText(concat(lines, "\n"))
  if V.age then V.age:SetText(DP.CommunityLine()) end
  local busy = DP.job ~= nil
  enable(V.exportBtn, not busy)
  enable(V.allBtn, not busy)
  enable(V.againBtn, not busy and DP.CanAgain() ~= nil)
end

function V.UpdateUndo()
  if not V.undoBtn then return end
  enable(V.undoBtn, DP.CanUndo() ~= nil)
end

function V.UpdateImport()
  if not V.paste then return end
  local text = V.paste:GetText() or ""
  if not text:find("%S") then
    V.state = nil
    V.preview:SetText("")
    enable(V.applyBtn, false)
    return
  end
  V.state = DP.ReadImport(text)
  local lines, can = DP.ImportLines(V.state, DP.PREVIEW_LINES)
  V.preview:SetText(concat(lines, "\n"))
  enable(V.applyBtn, can and not V.state.blocking)
end

local function exportClick(all, again)
  local ok, err = DP.StartExport({ all = all, again = again }, function(last, e)
    if last then
      V.status:SetText(DP.MadeLine(last))
      V.copy.SetParts(last.parts)
    else
      V.status:SetText(DP.MESSAGES[e] or tostring(e))
    end
    V.UpdateExport()
  end)
  V.status:SetText(ok and "Building the text..." or (DP.MESSAGES[err] or tostring(err)))
  V.UpdateExport()
end

local function applyClick()
  V.UpdateImport()   -- the box as it is now, not a preview still waiting for the paste to settle
  local changes, problems = DP.ApplyImport(V.state)
  if not changes then
    V.result:SetText("Not applied: " .. tostring(problems))
  else
    V.result:SetText(("Applied %d change%s: the route plans again. Undo puts back this import's changes."):format(
      #changes, #changes == 1 and "" or "s"))
  end
  V.UpdateImport()
  V.UpdateUndo()
end

local function undoClick()
  local changes, why, kept = DP.UndoImport()
  local line = changes and DP.UndoLine(changes, kept) or tostring(why)
  V.result:SetText(line:sub(1, 1):upper() .. line:sub(2) .. ".")
  V.UpdateImport()
  V.UpdateUndo()
end

local pending = 0
local function previewSoon()
  pending = pending + 1
  local mine = pending
  C_Timer.After(0.25, DR.Safe("data page preview", function() if mine == pending then V.UpdateImport() end end))
end

local function build(f)
  local y = -12
  fs(f, "GameFontNormalLarge", X0, y):SetText("Data")
  fs(f, "GameFontHighlightSmall", X0, y - 26, W - X0):SetText("Your play data goes to the website as text, and "
    .. "settings come back the same way: copy and paste, no files.")
  V.age = fs(f, "GameFontDisableSmall", X0 + 70, y - 6, W - X0 - 70)
  V.age:SetText(DP.CommunityLine())
  y = -64
  fs(f, "GameFontNormal", X0, y):SetText("Export my play data")
  V.info = fs(f, "GameFontHighlight", X0, y - 20, W - X0)
  V.exportBtn = button(f, "Export", 120, X0, y - 92)
  V.exportBtn:SetScript("OnClick", function() exportClick(false) end)
  V.allBtn = button(f, "Export everything again", 190, X0 + 126, y - 92)
  V.allBtn:SetScript("OnClick", function() exportClick(true) end)
  V.againBtn = button(f, "Make the last text again", 190, X0 + 322, y - 92)
  V.againBtn:SetScript("OnClick", function() exportClick(false, true) end)
  V.status = fs(f, "GameFontHighlightSmall", X0, y - 120, W - X0)
  V.copy = newCopy(f, "DingRushDataCopyBox", X0, y - 150, W)
  y = y - 150 - 22 - DP.COPY_H - 18
  fs(f, "GameFontNormal", X0, y):SetText("Import settings from the website")
  fs(f, "GameFontHighlightSmall", X0, y - 18, W - X0):SetText("Paste the settings text from the website here (Ctrl+V); "
    .. "the lines below say what it changes.")
  local sf, eb = textBox(f, "DingRushDataPasteBox", W - 24 - X0, DP.PASTE_H, DP.PASTE_MAX)
  sf:SetPoint("TOPLEFT", f, "TOPLEFT", X0 + 4, y - 40)
  eb:SetScript("OnTextChanged", function(_, user) if user then previewSoon() end end)
  V.paste = eb
  y = y - 40 - DP.PASTE_H - 10
  V.preview = fs(f, "GameFontHighlightSmall", X0, y, W - X0)
  y = y - 14 * DP.PREVIEW_LINES - 8
  V.applyBtn = button(f, "Apply", 100, X0, y)
  V.applyBtn:SetScript("OnClick", applyClick)
  V.undoBtn = button(f, "Undo the last import", 160, X0 + 106, y)
  V.undoBtn:SetScript("OnClick", undoClick)
  V.result = fs(f, "GameFontHighlightSmall", X0 + 276, y - 4, W - X0 - 276)
  enable(V.applyBtn, false)
  f:SetHeight(-y + 40)
end

function DP.Refresh()
  if not (DP.panel and DP.panel:IsShown()) then return end
  V.UpdateExport()
  V.UpdateImport()
  V.UpdateUndo()
end

function DP.Register()
  if DP.panel then return DP.panel end
  local panel = CreateFrame("Frame", "DingRushDataPanel")
  panel.name, panel.parent = "Data", "DingRush"
  panel:Hide()
  panel.bg = panel:CreateTexture(nil, "BACKGROUND")   -- its own background, else other frames show through
  panel.bg:SetAllPoints(panel)
  if panel.bg.SetColorTexture then panel.bg:SetColorTexture(0.04, 0.04, 0.05, 0.94)
  else panel.bg:SetTexture("Interface\\Buttons\\WHITE8X8"); panel.bg:SetVertexColor(0.04, 0.04, 0.05, 0.94) end
  local scroll = CreateFrame("ScrollFrame", "DingRushDataScroll", panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
  scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 4)
  local f = CreateFrame("Frame", nil, scroll)
  f:SetSize(W + X0, 600)
  scroll:SetScrollChild(f)
  build(f)
  DP.content = f
  panel:SetScript("OnShow", DR.Safe("data page show", function()
    DP.Refresh()
    if DP.last and #V.copy.parts == 0 then
      V.status:SetText(DP.MadeLine(DP.last))
      V.copy.SetParts(DP.last.parts, true)
    end
  end))
  DP.panel = panel
  local S = DR.Settings
  if S and S.Register then S:Register() end
  if Settings and Settings.RegisterCanvasLayoutSubcategory and S and S.category then
    local ok, cat = pcall(Settings.RegisterCanvasLayoutSubcategory, S.category, panel, "Data")
    if ok and cat then DP.category = cat end
  elseif InterfaceOptions_AddCategory then
    pcall(InterfaceOptions_AddCategory, panel)
  end
  return panel
end

-- Open the page (/dr data); in a fight, after it.
function DP.Open()
  if DP.InCombat() then
    DP.openAfterCombat = true
    say("the Data page opens after the fight")
    return false
  end
  DP.Register()
  local cat = DP.category
  if cat and Settings and Settings.OpenToCategory then
    local id = cat.GetID and cat:GetID() or cat.ID
    if pcall(Settings.OpenToCategory, id) then return true end
  end
  if InterfaceOptionsFrame_OpenToCategory then
    pcall(InterfaceOptionsFrame_OpenToCategory, DP.panel)
    pcall(InterfaceOptionsFrame_OpenToCategory, DP.panel) -- the old list needs it twice to scroll there
    return true
  end
  say("no settings window on this client: /dr export data and /dr import <text> do the same")
  return false
end

---------------------------------------------------------------------------
-- The copy window of /dr export data
---------------------------------------------------------------------------
function DP.ShowCopy(parts)
  local w = DP.copyWin
  if not w then
    w = CreateFrame("Frame", "DingRushDataCopyFrame", UIParent)
    w:SetSize(W + 20, DP.COPY_H + 80)
    w:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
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
    fs(w, "GameFontNormal", 12, -10):SetText("DingRush: play data for the website")
    local close = CreateFrame("Button", nil, w, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", w, "TOPRIGHT", 0, 0)
    w.copy = newCopy(w, "DingRushDataCopyWinBox", 12, -34, W)
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "DingRushDataCopyFrame") end
    DP.copyWin = w
  end
  w:Show()
  w.copy.SetParts(parts)
  return w
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", DR.Safe("data page", function(_, event)
  if event == "PLAYER_LOGIN" then
    DP.Register()
  elseif event == "PLAYER_REGEN_ENABLED" and DP.openAfterCombat then
    DP.openAfterCombat = nil
    DP.Open()
  end
end))
