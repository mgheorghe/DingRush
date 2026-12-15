-- Gear settings pages (#387, #407): Esc > Options > AddOns > DingRush > Gear · Specs / Weights / Selling / Marks,
-- and /dr settings gear. Four short pages instead of one scroll. Values live in DR.GearSettings (advisor at once;
-- SettingsSchema.lua lists them for the site).
local _, DR = ...
local GS = DR.GearSettings

local GP = { controls = {}, blocks = {}, pages = {}, order = {} }
DR.GearPage = GP

local format, floor, tostring, type, pcall, ipairs = string.format, math.floor, tostring, type, pcall, ipairs
local tconcat = table.concat

local W, X0 = 580, 16
local ROWS = #GS.STATS -- weight rows per block
local TIER_COLOR = { main = "|cff4ade80", secondary = "|cffffd24a", minor = "|cffa0a0a0", none = "|cff707070" }
local TIER_WORD = { main = "main", secondary = "secondary", minor = "minor", none = "no use" }
-- #391: the gear check's mark of a kept spec's worked-out weights
local CHECK_COLOR = { measured = "|cff4ade80", ["classic-only"] = "|cffa0a0a0", ["no-model"] = "|cff707070" }
local CHECK_NOTE = {
  measured = "Recorded fights agree with the model within 30%.",
  ["classic-only"] = "These weights rest on Classic formulas and assumed rotations. They are not confirmed for Forever.",
  ["no-model"] = "The model has no row for this tree yet.",
}

local function say(msg) DR.Print(msg) end
local function inCombat() return InCombatLockdown and InCombatLockdown() or false end

---------------------------------------------------------------------------
-- Controls
---------------------------------------------------------------------------
local function fs(parent, font, x, y, w)
  local f = parent:CreateFontString(nil, "ARTWORK", font or "GameFontHighlight")
  f:SetJustifyH("LEFT")
  f:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  if w then f:SetWidth(w) end
  return f
end
local function tip(frame, title, text)
  if not (frame and text) then return end
  frame:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    DR.Tip.Title(GameTooltip, title)
    DR.Tip.Note(GameTooltip, text)
    GameTooltip:Show()
  end)
  frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end
local function button(parent, text, x, y, w, fn)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  b:SetSize(w, 22)
  b:SetText(text)
  b:SetScript("OnClick", DR.Safe("gear page button", fn))
  return b
end
local function add(c) GP.controls[#GP.controls + 1] = c return c end

-- A checkbox on one setting of DR.GearSettings.
local function check(parent, key, x, y)
  local d = GS.byKey[key]
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  cb:SetSize(24, 24)
  local t = rawget(cb, "Text") or rawget(cb, "text")
  if type(t) ~= "table" then
    t = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    t:SetPoint("LEFT", cb, "RIGHT", 2, 0)
  end
  t:SetText(d.label)
  cb:SetScript("OnClick", DR.Safe("gear page check", function(self) GS.Set(key, self:GetChecked() and true or false) end))
  tip(cb, d.label, d.tip)
  return add({ frame = cb, refresh = function() cb:SetChecked(GS.Get(key) == true) end })
end

-- A button that steps through a setting's values (left click next, right click back).
local function cycle(parent, key, x, y, w, textOf)
  local d = GS.byKey[key]
  local values = {}
  for _, v in ipairs(d.steps or d.options) do values[#values + 1] = type(v) == "table" and v.value or v end
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  b:SetSize(w, 22)
  if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
  b:SetScript("OnClick", DR.Safe("gear page cycle", function(_, mouse)
    local cur, k = GS.Get(key), 1
    for i, v in ipairs(values) do if v == cur then k = i end end
    k = mouse == "RightButton" and (k - 2) % #values + 1 or k % #values + 1
    GS.Set(key, values[k])
  end))
  tip(b, d.label, d.tip)
  return add({ frame = b, refresh = function() b:SetText(textOf(GS.Get(key))) end })
end

-- A slider on a 0-100 setting (the value is set when the mouse is let go; keys and the wheel set it at once).
local sliderN = 0
local function slider(parent, key, x, y, left, right)
  local d = GS.byKey[key]
  sliderN = sliderN + 1
  local name = "DingRushGearSlider" .. sliderN
  local val = fs(parent, "GameFontNormal", x + 270, y - 6, 200)
  local function words(v) return format("%s %d%%, %s %d%%", left, v, right, 100 - v) end
  local ok, s = pcall(CreateFrame, "Slider", name, parent, "OptionsSliderTemplate")
  if ok and s and s.SetMinMaxValues then
    s:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y - 6)
    s:SetWidth(250)
    s:SetMinMaxValues(d.lo, d.hi)
    if s.SetValueStep then s:SetValueStep(10) end
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
    local lo, hi, title = _G[name .. "Low"], _G[name .. "High"], _G[name .. "Text"]
    if lo and lo.SetText then lo:SetText(tostring(d.lo)) end
    if hi and hi.SetText then hi:SetText(tostring(d.hi)) end
    if title and title.SetText then title:SetText("") end
    local busy = false
    s:SetScript("OnValueChanged", DR.Safe("gear page slider", function(self, v)
      if busy then return end
      v = floor((tonumber(v) or 0) + 0.5)
      val:SetText(words(v))
      if not self.down and v ~= GS.Get(key) then GS.Set(key, v) end
    end))
    s:SetScript("OnMouseDown", function(self) self.down = true end)
    s:SetScript("OnMouseUp", DR.Safe("gear page slider up", function(self)
      self.down = false
      local v = floor((tonumber(self:GetValue()) or 0) + 0.5)
      if v ~= GS.Get(key) then GS.Set(key, v) end
    end))
    tip(s, d.label, d.tip)
    return add({ frame = s, refresh = function()
      busy = true
      s:SetValue(GS.Get(key))
      val:SetText(words(GS.Get(key)))
      busy = false
    end })
  end
  -- no slider on this client: the same value in steps of 10
  local function step(by) GS.Set(key, math.max(d.lo, math.min(d.hi, GS.Get(key) + by))) end
  button(parent, "-", x, y, 30, function() step(-10) end)
  button(parent, "+", x + 34, y, 30, function() step(10) end)
  return add({ refresh = function() val:SetText(words(GS.Get(key))) end })
end

---------------------------------------------------------------------------
-- The weights of one kept spec
---------------------------------------------------------------------------
local function modeWord(v) return v == "own" and "My own numbers" or "Worked out for my race, talents and level" end

-- n = 1, 2 (kept specs with a mode and own numbers) or 3 (the damage set: worked out only); y = the block's top.
local function weightBlock(f, n, y)
  local b = { n = n, rows = {} }
  b.head = fs(f, "GameFontNormal", X0, y, W - 2 * X0)
  b.check = CreateFrame("Frame", nil, f)
  b.check:SetPoint("TOPRIGHT", f, "TOPLEFT", W - X0, y)
  b.check:SetSize(150, 14)
  b.check:EnableMouse(true) -- a plain frame gets no OnEnter without it
  b.check.text = b.check:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.check.text:SetAllPoints(b.check)
  b.check.text:SetJustifyH("RIGHT")
  b.check:SetScript("OnEnter", function(self)
    if not self.note then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    DR.Tip.Title(GameTooltip, "How far these weights are checked")
    DR.Tip.Note(GameTooltip, self.note)
    GameTooltip:Show()
  end)
  b.check:SetScript("OnLeave", function() GameTooltip:Hide() end)
  local key = n < 3 and ("weights" .. n)
  if key then
    b.mode = cycle(f, key, X0, y - 22, 300, modeWord)
    b.pawn = button(f, "Pawn scale", X0 + 308, y - 22, 100, function() GP.ShowPawn(n) end)
    tip(b.pawn, "Pawn scale", "Puts these weights in the box below as a Pawn scale string: copy it, then Pawn > Import.")
    b.ownBox = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    b.ownBox:SetPoint("TOPLEFT", f, "TOPLEFT", X0 + 6, y - 52)
    b.ownBox:SetSize(W - 2 * X0 - 90, 22)
    b.ownBox:SetAutoFocus(false)
    if b.ownBox.SetMaxLetters then b.ownBox:SetMaxLetters(600) end
    b.ownBox:SetScript("OnEnterPressed", DR.Safe("gear page own", function(self)
      local ok, why = GS.Set("own" .. n, tostring(self:GetText() or ""))
      GP.status:SetText(ok and "" or ("Own numbers not saved: " .. tostring(why)))
      self:ClearFocus()
    end))
    b.ownBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() GP.Refresh() end)
    tip(b.ownBox, GS.byKey["own" .. n].label, GS.byKey["own" .. n].tip .. " Press Enter to save.")
    b.ownHint = fs(f, "GameFontDisableSmall", X0 + W - 2 * X0 - 78, y - 56, 80)
    b.ownHint:SetText("Enter saves")
    b.top = y - 80
  else
    b.top = y - 24
  end
  for i = 1, ROWS do
    local ry = b.top - (i - 1) * 16
    b.rows[i] = { name = fs(f, "GameFontHighlightSmall", X0 + 6, ry, 110), weight = fs(f, "GameFontHighlightSmall", X0 + 120, ry, 50),
      tier = fs(f, "GameFontHighlightSmall", X0 + 172, ry, 70), why = fs(f, "GameFontDisableSmall", X0 + 246, ry, W - X0 - 262) }
    b.rows[i].why:SetWordWrap(false)
  end
  b.bottom = b.top - ROWS * 16 - 8
  GP.blocks[n] = b
  return b.bottom
end

local function fillBlock(b, sp, kept)
  local title = b.n == 1 and "Main spec" or b.n == 2 and "Second spec" or "Damage set for questing alone"
  local show = kept and sp and not sp.missing
  if not kept then
    b.head:SetText(title .. ": not kept")
  elseif not sp then
    b.head:SetText(title .. ": not needed (a kept spec is a damage set)")
  elseif sp.missing then
    b.head:SetText(title .. ": no second spec found yet (talents in the other set, or a Dual spec role in the settings)")
  else
    b.head:SetText(format("%s: %s, %s", title, tostring(sp.label), sp.purpose))
  end
  local word = show and sp.source ~= "own" and sp.checkedWord
  b.check:SetShown(word and true or false)
  b.check.note = word and CHECK_NOTE[sp.checked] or false
  if word then
    local text = sp.checked == "no-model" and "No model yet" or ("Checked: " .. word)
    b.check.text:SetText((CHECK_COLOR[sp.checked] or "") .. text .. "|r")
  end
  if b.mode then
    b.ownBox:SetShown(show and sp.source == "own" or false)
    b.ownHint:SetShown(show and sp.source == "own" or false)
    b.pawn:SetShown(show and true or false)
    b.mode.frame:SetShown(kept and true or false)
    if show and b.ownBox:IsShown() and not (b.ownBox.HasFocus and b.ownBox:HasFocus()) then
      b.ownBox:SetText(GS.Get("own" .. b.n))
    end
  end
  for i, r in ipairs(b.rows) do
    local row = show and sp.rows[i]
    if row then
      r.name:SetText(row.name)
      r.weight:SetText(format("%.2f", row.weight))
      r.tier:SetText((TIER_COLOR[row.tier] or "") .. (TIER_WORD[row.tier] or row.tier) .. "|r")
      r.why:SetText(row.why)
    else
      r.name:SetText("") r.weight:SetText("") r.tier:SetText("") r.why:SetText("")
    end
  end
end

-- The Pawn scale of kept spec n in the copy box.
function GP.ShowPawn(n)
  local sp = GS.Specs()[n]
  local text = GS.PawnScale(sp)
  if not text then GP.status:SetText("No weights to put in a Pawn scale.") return end
  GP.copy.fixed = text
  GP.copy:SetText(text)
  GP.copy:SetFocus()
  GP.copy:HighlightText()
  GP.status:SetText(format("Pawn scale of the %s spec: Ctrl+C, then Pawn > Options > Import.", tostring(sp.label)))
end

---------------------------------------------------------------------------
-- Page bodies (#407: four short pages, no scroll)
---------------------------------------------------------------------------
local LEGEND = {
  { tex = "Interface\\LFGFrame\\UI-LFG-ICON-ROLES", coords = { 0, 19 / 64, 22 / 64, 41 / 64 }, text = "Green shield: kept for the tank set" },
  { tex = "Interface\\LFGFrame\\UI-LFG-ICON-ROLES", coords = { 20 / 64, 39 / 64, 22 / 64, 41 / 64 }, text = "Green sword: kept for the damage set" },
  { tex = "Interface\\LFGFrame\\UI-LFG-ICON-ROLES", coords = { 20 / 64, 39 / 64, 1 / 64, 20 / 64 }, text = "Green cross: kept for the healing set (two icons when two kept specs want the piece)" },
  { tex = "Interface\\RaidFrame\\ReadyCheck-Ready", text = "Green check: kept for another reason (a level to reach, a set you collect, a tool, mail to an alt)" },
  { tex = "Interface\\MoneyFrame\\UI-GoldIcon", text = "Yellow coin: auction it" },
  { tex = "Interface\\RaidFrame\\ReadyCheck-NotReady", text = "Red X: vendor it" },
  { tex = "Interface\\Icons\\INV_Enchant_Disenchant", text = "Disenchant icon: soulbound, your Enchanting gets more from it than a vendor" },
}

local function icon(parent, spec, x, y)
  local t = parent:CreateTexture(nil, "ARTWORK")
  t:SetSize(16, 16)
  t:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  t:SetTexture(spec.tex)
  if spec.coords then t:SetTexCoord(spec.coords[1], spec.coords[2], spec.coords[3], spec.coords[4]) end
  return t
end

local function textBox(parent, x, y, w)
  local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  eb:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 6, y)
  eb:SetSize(w, 22)
  eb:SetAutoFocus(false)
  if eb.SetMaxLetters then eb:SetMaxLetters(0) end
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  return eb
end

local function buildSpecs(f)
  local y = -12
  fs(f, "GameFontNormalLarge", X0, y):SetText("Gear · Specs")
  y = y - 22
  fs(f, "GameFontHighlightSmall", X0, y, W - 2 * X0):SetText(
    "Which sets DingRush keeps, and how a tank or healer balances staying alive against threat or healing.")
  y = y - 28

  fs(f, "GameFontNormal", X0, y):SetText("Specs kept")
  y = y - 22
  GP.spec1 = fs(f, "GameFontHighlight", X0 + 6, y, W - 2 * X0)
  y = y - 20
  check(f, "spec2", X0, y)
  y = y - 24
  GP.spec2 = fs(f, "GameFontDisableSmall", X0 + 28, y, W - 2 * X0 - 28)
  y = y - 18
  check(f, "extra", X0, y)
  y = y - 24
  GP.spec3 = fs(f, "GameFontDisableSmall", X0 + 28, y, W - 2 * X0 - 28)
  y = y - 28

  fs(f, "GameFontNormal", X0, y):SetText("Tank and healer sliders")
  y = y - 24
  fs(f, "GameFontHighlight", X0 + 6, y - 6):SetText("Tank")
  slider(f, "tank", X0 + 80, y, "alive", "threat")
  y = y - 30
  fs(f, "GameFontHighlight", X0 + 6, y - 6):SetText("Healer")
  slider(f, "healer", X0 + 80, y, "healing", "lasting")
  y = y - 24
  fs(f, "GameFontDisableSmall", X0 + 6, y, W - 2 * X0):SetText(
    "A slider moves the weights of any kept spec that tanks or heals. 70 / 50 is the starting point.")
  y = y - 20
  f:SetHeight(-y + 16)
end

local function buildWeights(f)
  local y = -12
  fs(f, "GameFontNormalLarge", X0, y):SetText("Gear · Weights")
  y = y - 22
  fs(f, "GameFontHighlightSmall", X0, y, W - 2 * X0):SetText(
    "What a point of a stat is worth. Main: at least half the best per point of item budget, secondary a fifth, minor a twentieth.")
  y = y - 28
  GP.caps = fs(f, "GameFontDisableSmall", X0, y, W - 2 * X0)
  GP.caps:SetWordWrap(true)
  -- Crit, crushing, the full table, armor, melee hit and spell hit. About eight short lines.
  y = y - 104
  for n = 1, 3 do y = weightBlock(f, n, y) - 10 end

  fs(f, "GameFontNormal", X0, y):SetText("Move the numbers")
  y = y - 24
  button(f, "My DingRush string", X0, y, 150, function() GP.ShowExport() end)
  GP.copy = textBox(f, X0 + 150, y, W - 2 * X0 - 160)
  GP.copy:SetScript("OnTextChanged", function(self, user) -- read only: a key typed puts the text back
    if user and self.fixed then self:SetText(self.fixed) self:HighlightText() end
  end)
  GP.copy:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
  y = y - 28
  button(f, "Read pasted text", X0, y, 150, function() GP.ReadPaste() end)
  GP.paste = textBox(f, X0 + 150, y, W - 2 * X0 - 160)
  if GP.paste.SetMaxLetters then GP.paste:SetMaxLetters(8192) end
  GP.paste:SetScript("OnEnterPressed", DR.Safe("gear page paste", function(self) GP.ReadPaste() self:ClearFocus() end))
  y = y - 28
  GP.applyBtn = button(f, "Apply what was read", X0, y, 150, function() GP.ApplyPaste() end)
  GP.status = fs(f, "GameFontHighlightSmall", X0 + 160, y - 4, W - 2 * X0 - 160)
  GP.status:SetWordWrap(true)
  GP.applyBtn:Disable()
  y = y - 40
  f:SetHeight(-y + 16)
end

local function buildSelling(f)
  local y = -12
  fs(f, "GameFontNormalLarge", X0, y):SetText("Gear · Selling")
  y = y - 22
  fs(f, "GameFontHighlightSmall", X0, y, W - 2 * X0):SetText(
    "Keep rules first, then sell rules. Only the best piece for each kept set is kept, even in an equipment set; profession tools always are.")
  y = y - 28
  for _, key in ipairs(GS.RULES) do
    check(f, key, X0, y)
    y = y - 26
  end
  fs(f, "GameFontHighlight", X0 + 6, y - 4):SetText("Margin")
  cycle(f, "margin", X0 + 80, y, 90, function(v) return format("%d%%", tonumber(v) or 10) end)
  fs(f, "GameFontDisableSmall", X0 + 180, y - 6, W - X0 - 190):SetText(GS.byKey.margin.tip)
  y = y - 28
  f:SetHeight(-y + 16)
end

local function buildMarks(f)
  local y = -12
  fs(f, "GameFontNormalLarge", X0, y):SetText("Gear · Marks")
  y = y - 22
  fs(f, "GameFontHighlightSmall", X0, y, W - 2 * X0):SetText(
    "What the icons on bag items mean. Marks update when you change a kept spec or swap talents.")
  y = y - 28
  for _, e in ipairs(LEGEND) do
    icon(f, e, X0 + 6, y)
    fs(f, "GameFontHighlightSmall", X0 + 30, y - 2, W - X0 - 40):SetText(e.text)
    y = y - 22
  end
  y = y - 8
  check(f, "itemTip", X0, y)
  y = y - 26
  check(f, "mountSwap", X0, y)
  y = y - 26
  f:SetHeight(-y + 16)
end

local PAGE_DEFS = {
  { id = "specs", name = "Gear · Specs", build = buildSpecs },
  { id = "weights", name = "Gear · Weights", build = buildWeights },
  { id = "selling", name = "Gear · Selling", build = buildSelling },
  { id = "marks", name = "Gear · Marks", build = buildMarks },
}

---------------------------------------------------------------------------
-- Paste and export
---------------------------------------------------------------------------
function GP.ShowExport()
  local parts, why = GS.Export()
  if not parts then GP.status:SetText("Not made: " .. tostring(why)) return end
  local text = tconcat(parts, " ")
  GP.copy.fixed = text
  GP.copy:SetText(text)
  GP.copy:SetFocus()
  GP.copy:HighlightText()
  GP.status:SetText(#parts == 1 and "Ctrl+C to copy: the gear settings of this character, for the website or another character of the same class."
    or format("Ctrl+C to copy (%d parts).", #parts))
end

function GP.ReadPaste()
  local state = GS.ReadImport(GP.paste:GetText())
  GP.read = state
  local msg
  if state.msg then msg = "Not a DingRush text: " .. tostring(state.msg) .. "."
  elseif state.blocking then msg = "Not applied: " .. tostring(state.blocking.why) .. "."
  elseif #state.rows == 0 then msg = "Nothing to change: the gear settings are already these."
  else
    local names = {}
    for i, r in ipairs(state.rows) do if i <= 4 then names[#names + 1] = r.label end end
    msg = format("%d gear setting%s would change (%s%s).", #state.rows, #state.rows == 1 and "" or "s", tconcat(names, ", "),
      #state.rows > 4 and ", ..." or "")
  end
  if state.ignored and state.ignored > 0 then msg = msg .. format(" %d entries that are not gear are left alone.", state.ignored) end
  GP.status:SetText(msg)
  if state.rows and #state.rows > 0 and not state.blocking then GP.applyBtn:Enable() else GP.applyBtn:Disable() end
end

function GP.ApplyPaste()
  local n, why = GS.ApplyImport(GP.read)
  GP.read = nil
  GP.applyBtn:Disable()
  GP.status:SetText(n and format("Applied: %d gear setting%s changed.", n, n == 1 and "" or "s") or ("Not applied: " .. tostring(why)))
end

---------------------------------------------------------------------------
-- Refresh, register, open, commands
---------------------------------------------------------------------------
function GP.Refresh()
  if not GP.panel then return end
  local any
  for _, p in ipairs(GP.order) do
    if p.panel and p.panel:IsShown() then any = true break end
  end
  if not any then return end
  local specs = GS.Specs()
  local s1, s2, s3 = specs[1], specs[2], specs[3]
  if GP.spec1 then
    GP.spec1:SetText(s1 and format("Main spec: %s, %s", tostring(s1.label), s1.purpose) or "Main spec: not known yet")
    GP.spec2:SetText(not GS.SpecKept(2) and "The second spec's gear is not kept: its best pieces may be offered for sale."
      or s2 and not s2.missing and format("Second spec: %s, %s", tostring(s2.label), s2.purpose)
      or "No second spec found yet: put talent points in the other set, or pick a Dual spec role in the DingRush settings.")
    GP.spec3:SetText(not GS.On("extra") and "" or s3 and format("Damage set kept: %s", s3.purpose)
      or "Not needed: a kept spec is a damage set already.")
  end
  if GP.blocks[1] then
    fillBlock(GP.blocks[1], s1, true)
    fillBlock(GP.blocks[2], s2, GS.SpecKept(2))
    fillBlock(GP.blocks[3], s3, GS.On("extra"))
  end
  for _, c in ipairs(GP.controls) do
    if c.refresh then
      local ok, err = pcall(c.refresh)
      if not ok then DR:Error("gear page refresh", err) end
    end
  end
  if GP.caps then
    local text = ""
    local T = DR.GearTable
    local sheet = T and T.Player and T.Player()
    if sheet and T.Lines then
      local bits = {}
      for _, line in ipairs(T.Lines(sheet)) do bits[#bits + 1] = line.text end
      text = tconcat(bits, " ")
    end
    GP.caps:SetText(text)
  end
end

local function makePanel(def)
  local panel = CreateFrame("Frame", "DingRushGearPanel_" .. def.id)
  panel.name, panel.parent = def.name, "DingRush"
  panel:Hide()
  panel.bg = panel:CreateTexture(nil, "BACKGROUND")
  panel.bg:SetAllPoints(panel)
  if panel.bg.SetColorTexture then panel.bg:SetColorTexture(0.04, 0.04, 0.05, 0.94)
  else panel.bg:SetTexture("Interface\\Buttons\\WHITE8X8"); panel.bg:SetVertexColor(0.04, 0.04, 0.05, 0.94) end
  -- Content sits on the panel: no scroll (#407).
  local f = CreateFrame("Frame", nil, panel)
  f:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
  f:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -4)
  f:SetWidth(W + X0)
  def.build(f)
  panel:SetScript("OnShow", DR.Safe("gear page show", function() GP.Refresh() end))
  local S = DR.Settings
  if Settings and Settings.RegisterCanvasLayoutSubcategory and S and S.category then
    local ok, cat = pcall(Settings.RegisterCanvasLayoutSubcategory, S.category, panel, def.name)
    if ok and cat then panel.category = cat end
  elseif InterfaceOptions_AddCategory then
    pcall(InterfaceOptions_AddCategory, panel)
  end
  return panel
end

function GP.Register()
  if GP.panel then return GP.panel end
  local S = DR.Settings
  if S and S.Register then S:Register() end
  for _, def in ipairs(PAGE_DEFS) do
    local panel = makePanel(def)
    local page = { id = def.id, name = def.name, panel = panel }
    GP.pages[def.id] = page
    GP.order[#GP.order + 1] = page
  end
  GP.panel = GP.pages.specs.panel -- /dr settings gear and the tests open Specs
  return GP.panel
end

-- Open one Gear page (default Specs). id: specs | weights | selling | marks.
function GP.Open(id)
  if inCombat() then
    GP.openAfterCombat = id or "specs"
    say("the Gear page opens after the fight")
    return false
  end
  GP.Register()
  local page = GP.pages[id or "specs"] or GP.pages.specs
  local cat = page.panel.category
  if cat and Settings and Settings.OpenToCategory then
    local cid = cat.GetID and cat:GetID() or cat.ID
    if pcall(Settings.OpenToCategory, cid) then return true end
  end
  if InterfaceOptionsFrame_OpenToCategory then
    pcall(InterfaceOptionsFrame_OpenToCategory, page.panel)
    pcall(InterfaceOptionsFrame_OpenToCategory, page.panel)
    return true
  end
  say("no settings window on this client: " .. GP.Summary())
  return false
end

function GP.Summary()
  local parts = { GS.SpecKept(2) and "second spec kept" or "second spec not kept" }
  if GS.On("extra") then parts[#parts + 1] = "damage set kept" end
  parts[#parts + 1] = format("tank %d%% alive, healer %d%% healing", GS.Get("tank"), GS.Get("healer"))
  parts[#parts + 1] = format("weights %s / %s", GS.Get("weights1") == "own" and "own" or "worked out",
    GS.Get("weights2") == "own" and "own" or "worked out")
  local off = {}
  for i, key in ipairs(GS.RULES) do if not GS.Rule(key) then off[#off + 1] = tostring(i) end end
  parts[#parts + 1] = #off == 0 and "rules 1-4 on" or ("rules off: " .. tconcat(off, ", "))
  parts[#parts + 1] = format("margin %d%%", GS.Get("margin"))
  local T = DR.GearTable
  local sheet = T and T.Player and T.Player()
  if sheet and T.Lines then
    local _, boss = T.Fight(sheet.level)
    for _, line in ipairs(T.Lines(sheet)) do
      if line.id == "crit" and line.mob == boss then parts[#parts + 1] = line.text break end
    end
  end
  return "gear: " .. tconcat(parts, "; ")
end

-- /dr settings gear [show | reset | specs|weights|selling|marks | <word> <value>]
function GP.Command(rest)
  rest = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local word, arg = rest:match("^(%S*)%s*(.-)$")
  word = (word or ""):lower()
  if word == "" then GP.Open("specs") return end
  if word == "show" then say(GP.Summary()) return end
  if GP.pages[word] then GP.Open(word) return end
  if word == "reset" then
    for _, d in ipairs(GS.DEFS) do GS.Set(d.key, nil) end
    say(GP.Summary())
    return
  end
  for _, d in ipairs(GS.DEFS) do
    if d.cmd == word then
      local v = arg
      if d.kind == "check" then
        v = ({ on = true, off = false, yes = true, no = false })[arg:lower()]
      elseif d.kind == "number" then
        v = tonumber(arg)
      elseif d.kind == "choice" then
        v = arg:lower()
      end
      local ok, why = false, "no value"
      if v ~= nil and (arg ~= "" or d.kind == "text") then ok, why = GS.Set(d.key, v) end
      if not ok then say(format("/dr settings gear %s: %s (%s)", word, tostring(why), d.label)) return end
      say(GP.Summary())
      return
    end
  end
  say("/dr settings gear - open Specs; weights|selling|marks; show | reset | spec2 on|off | extra on|off | tank 0-100 | healer 0-100 | "
    .. "weights1|weights2 model|own | own1|own2 Stat=weight, ... | keepspecs|keepother|auction|vendor on|off | margin 0-50 | itemtip|mountswap on|off")
end

local settings = DR.commands and DR.commands.settings
DR.commands = DR.commands or {}
DR.commands.settings = function(rest)
  local w, more = tostring(rest or ""):match("^%s*(%S*)%s*(.-)%s*$")
  if w:lower() == "gear" then return GP.Command(more) end
  if settings then return settings(rest) end
end

GS.OnChange(function() GP.Refresh() end)
for _, ev in ipairs({ "PLAYER_LEVEL_UP", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_EQUIPMENT_CHANGED" }) do
  DR:On(ev, function() GP.Refresh() end)
end
DR:On("PLAYER_LOGIN", DR.Safe("gear page", function() GP.Register() end))
DR:On("PLAYER_REGEN_ENABLED", function()
  if GP.openAfterCombat then
    local id = GP.openAfterCombat
    GP.openAfterCombat = nil
    GP.Open(id)
  end
end)
