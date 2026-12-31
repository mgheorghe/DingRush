-- Gear settings pages (#387, #407): Esc > Options > AddOns > DingRush > Gear · Specs / Weights / Selling / Tooltips and swaps,
-- and /dr settings gear. Four short pages, each in a scroll frame (#830). Values live in DR.GearSettings (advisor at once;
-- SettingsSchema.lua lists them for the site).
local DR = DingRush
local GS = DR.GearSettings

local GP = { controls = {}, blocks = {}, pages = {}, order = {} }
DR.GearPage = GP

local format, floor, tostring, type, pcall, ipairs = string.format, math.floor, tostring, type, pcall, ipairs
local tconcat = table.concat

local W, X0 = 580, 16
local PAGE_NAMES = DR.Settings and DR.Settings.PageNames and DR.Settings.PageNames("gear")
  or { "Gear · Specs", "Gear · Weights", "Gear · Selling", "Gear · Tooltips and swaps" } -- (the order table's)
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
  return add({ key = key, frame = cb, refresh = function() cb:SetChecked(GS.Get(key) == true) end })
end

-- A button that steps through a setting's values (left click next, right click back).
local function cycle(parent, key, x, y, w, textOf)
  local d = GS.byKey[key]
  local values = {}
  for _, v in ipairs(d.steps or d.optionsNow and d.optionsNow() or d.options) do values[#values + 1] = type(v) == "table" and v.value or v end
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
  return add({ key = key, frame = b, refresh = function() b:SetText(textOf(GS.Get(key))) end })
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
    return add({ key = key, frame = s, refresh = function()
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
  return add({ key = key, refresh = function() val:SetText(words(GS.Get(key))) end })
end

---------------------------------------------------------------------------
-- The weights of one kept spec (#830: laid out on Refresh, as tall as its shown rows)
---------------------------------------------------------------------------
local ROW_H, HEAD_H, OWN_H, GAP, CAP_N = 14, 24, 26, 8, 10
GP.PAGE_H, GP.ROW_H, GP.HEAD_H, GP.OWN_H = 580, ROW_H, HEAD_H, OWN_H -- PAGE_H: the default options canvas
local ROLE_WORD = { tank = "tank", healer = "healer", dps = "damage" }
local MODE_TIP = "Auto: worked out for your race, talents and level.\nOwn: your own numbers, typed in the box.\nClick to switch."
local TIER_TIP = "main: at least half the best per point of item budget; secondary a fifth; minor a twentieth."
local CAP_WORD = { crit = "Crit-immune", crush = "No crushes", table = "Full table", melee_hit = "Melee hit cap",
  spell_hit = "Spell hit cap", armor = "Armor cap" }
local CAP_UNIT = { crit = " Defense", crush = " Defense", table = "%", melee_hit = "%", spell_hit = "%", armor = " armor" }

local function modeWord(v) return v == "own" and "Own" or "Auto" end
-- The first words of a stat's why, up to the first stop.
function GP.Short(text)
  local s = tostring(text or ""):match("^([^:;,%(%.]*)") or ""
  return (s:gsub("%s+$", ""))
end
-- One short line for a GearTable line: "Crit-immune vs 54: +130 Defense".
function GP.CapText(line)
  local word = CAP_WORD[line.id]
  if not word then return tostring(line.text or "") end
  local what = format("%s vs %s: ", word, tostring(line.mob))
  if line.met then return what .. "|cff4ade80yes|r" end
  return what .. "|cffffd24a+" .. tostring(line.more) .. (CAP_UNIT[line.id] or "") .. "|r"
end
local function put(obj, parent, x, y)
  obj:ClearAllPoints()
  obj:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
end
-- A mouse frame whose tooltip is fn(self) -> title, text.
local function hoverTip(frame, fn)
  frame:EnableMouse(true)
  frame:SetScript("OnEnter", function(self)
    local title, text = fn(self)
    if not title then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    DR.Tip.Title(GameTooltip, title)
    DR.Tip.Note(GameTooltip, text)
    GameTooltip:Show()
  end)
  frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- n = 1, 2 (kept specs with a mode and own numbers) or 3 (the damage set: worked out only).
local function weightBlock(f, n)
  local b = { n = n, rows = {}, f = f, y = 0, height = 0 }
  b.head = fs(f, "GameFontNormal", X0, 0, W - 2 * X0 - (n < 3 and 250 or 120))
  b.head:SetWordWrap(false)
  b.check = CreateFrame("Frame", nil, f)
  b.check:SetSize(110, 14)
  b.check.text = b.check:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.check.text:SetAllPoints(b.check)
  b.check.text:SetJustifyH("RIGHT")
  hoverTip(b.check, function(self) return self.note and "How far these weights are checked", self.note end)
  local key = n < 3 and ("weights" .. n)
  if key then
    b.mode = cycle(f, key, 0, 0, 60, modeWord)
    tip(b.mode.frame, GS.byKey[key].label, MODE_TIP)
    b.pawn = button(f, "Pawn", 0, 0, 60, function() GP.ShowPawn(n) end)
    tip(b.pawn, "Pawn scale", "Puts these weights in the copy box below as a Pawn scale string: copy it, then Pawn > Import.")
    b.ownBox = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    b.ownBox:SetSize(W - 2 * X0 - 90, 22)
    b.ownBox:SetAutoFocus(false)
    add({ key = "own" .. n, frame = b.ownBox, refresh = function() end }) -- (the box is set by fillBlock)
    if b.ownBox.SetMaxLetters then b.ownBox:SetMaxLetters(600) end
    b.ownBox:SetScript("OnEnterPressed", DR.Safe("gear page own", function(self)
      local ok, why = GS.Set("own" .. n, tostring(self:GetText() or ""))
      GP.status:SetText(ok and "" or ("Own numbers not saved: " .. tostring(why)))
      self:ClearFocus()
    end))
    b.ownBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() GP.Refresh() end)
    tip(b.ownBox, GS.byKey["own" .. n].label, GS.byKey["own" .. n].tip .. " Press Enter to save.")
    b.ownHint = fs(f, "GameFontDisableSmall", 0, 0, 80)
    b.ownHint:SetText("Enter saves")
  end
  for i = 1, #GS.STATS do
    local r = { hover = CreateFrame("Frame", nil, f) }
    r.hover:SetSize(W - 2 * X0, ROW_H)
    r.name = fs(r.hover, "GameFontHighlightSmall", 6, 0, 110)
    r.weight = fs(r.hover, "GameFontHighlightSmall", 120, 0, 44)
    r.tier = fs(r.hover, "GameFontHighlightSmall", 168, 0, 66)
    r.why = fs(r.hover, "GameFontDisableSmall", 238, 0, W - 2 * X0 - 240)
    r.why:SetWordWrap(false)
    hoverTip(r.hover, function(self) local d = self.row return d and d.name, d and (tostring(d.why or "") .. "\n\n" .. TIER_TIP) end)
    b.rows[i] = r
  end
  GP.blocks[n] = b
  return b
end

local function fillBlock(b, sp, kept)
  local title = b.n == 1 and "Main spec" or b.n == 2 and "Second spec" or "Solo damage set"
  local show = kept and sp and not sp.missing
  b.visible, b.own = kept and true or false, false
  b.nrows = 0
  if kept and not sp then
    b.head:SetText(title .. ": not needed (a kept spec is a damage set)")
  elseif kept and sp.missing then
    b.head:SetText(title .. ": none found yet")
  elseif show then
    b.head:SetText(format("%s: %s, %s", title, tostring(sp.label), ROLE_WORD[sp.role] or tostring(sp.role or "set")))
    b.nrows = math.min(#sp.rows, #b.rows)
  end
  b.head:SetShown(b.visible)
  local word = show and sp.source ~= "own" and sp.checkedWord
  b.check:SetShown(word and true or false)
  b.check.note = word and CHECK_NOTE[sp.checked] or false
  if word then
    local text = sp.checked == "no-model" and "No model yet" or ("Checked: " .. word)
    b.check.text:SetText((CHECK_COLOR[sp.checked] or "") .. text .. "|r")
  end
  if b.mode then
    b.own = show and sp.source == "own" or false
    b.ownBox:SetShown(b.own)
    b.ownHint:SetShown(b.own)
    b.pawn:SetShown(show and true or false)
    b.mode.frame:SetShown(b.visible)
    if b.own and not (b.ownBox.HasFocus and b.ownBox:HasFocus()) then b.ownBox:SetText(GS.Get("own" .. b.n)) end
  end
  for i, r in ipairs(b.rows) do
    local row = i <= b.nrows and sp.rows[i]
    r.hover.row = row or nil
    r.hover:SetShown(row and true or false)
    if row then
      r.name:SetText(row.name)
      r.weight:SetText(format("%.2f", row.weight))
      r.tier:SetText((TIER_COLOR[row.tier] or "") .. (TIER_WORD[row.tier] or row.tier) .. "|r")
      r.why:SetText(GP.Short(row.why))
    end
  end
end

-- Puts block b at y (its rows only as far as shown) -> the y below it.
local function placeBlock(b, y)
  b.y, b.height = y, 0
  if not b.visible then return y end
  local f = b.f
  put(b.head, f, X0, y - 4)
  if b.mode then
    put(b.mode.frame, f, W - X0 - 124, y)
    put(b.pawn, f, W - X0 - 60, y)
  end
  put(b.check, f, W - X0 - (b.mode and 240 or 110), y - 4)
  local top = y - HEAD_H
  if b.own then
    put(b.ownBox, f, X0 + 6, top)
    put(b.ownHint, f, W - X0 - 78, top - 4)
    top = top - OWN_H
  end
  for i = 1, b.nrows do put(b.rows[i].hover, f, X0, top - (i - 1) * ROW_H) end
  b.height = y - (top - b.nrows * ROW_H)
  return y - b.height - GAP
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
-- Page bodies (#407: four short pages)
---------------------------------------------------------------------------
local LEGEND = {
  { tex = "Interface\\LFGFrame\\UI-LFG-ICON-ROLES", coords = { 0, 19 / 64, 22 / 64, 41 / 64 }, text = "Green shield: kept for the tank set" },
  { tex = "Interface\\LFGFrame\\UI-LFG-ICON-ROLES", coords = { 20 / 64, 39 / 64, 22 / 64, 41 / 64 }, text = "Green sword: kept for the damage set" },
  { tex = "Interface\\LFGFrame\\UI-LFG-ICON-ROLES", coords = { 20 / 64, 39 / 64, 1 / 64, 20 / 64 }, text = "Green cross: kept for the healing set (two icons when two kept specs want the piece)" },
  { tex = "Interface\\RaidFrame\\ReadyCheck-Ready", text = "Green check: kept for another reason (a level to reach, a set you collect, a tool, mail to an alt)" },
  { tex = "Interface\\MoneyFrame\\UI-GoldIcon", text = "Yellow coin: auction it" },
  { tex = "Interface\\RaidFrame\\ReadyCheck-NotReady", text = "Red X: vendor it" },
  { tex = "Interface\\Icons\\INV_Enchant_Disenchant", text = "DE tag: nothing keeps it, no AH sale, and your Enchanting gets more from it than a vendor" },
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
  GP.specLayout = {} -- {head = text} | {key = key}, top to bottom (the tests read it)
  local lay = GP.specLayout
  local function head(text) lay[#lay + 1] = { head = text } end
  local function row(key) lay[#lay + 1] = { key = key } end
  local y = -12
  fs(f, "GameFontNormalLarge", X0, y):SetText("Gear · Specs")
  y = y - 22
  fs(f, "GameFontHighlightSmall", X0, y, W - 2 * X0):SetText(
    "Which sets DingRush keeps, and how a tank or healer balances staying alive against threat or healing.")
  y = y - 28

  -- #1415: the build you level as
  row("build")
  fs(f, "GameFontNormal", X0, y - 4):SetText(GS.byKey.build.label)
  cycle(f, "build", X0 + 110, y, 180, function(v)
    for _, o in ipairs(GS.byKey.build.options) do if o.value == v then return o.label end end
  end)
  y = y - 32

  -- #824: the three presets, then the questing share of a dungeon or raid mix
  fs(f, "GameFontNormal", X0, y):SetText("Score gear for")
  y = y - 24
  for i, o in ipairs(GS.byKey.priority.options) do
    button(f, o.label, X0 + 6 + (i - 1) * 104, y, 100, function() GS.Preset(o.value) end)
  end
  local now = fs(f, "GameFontHighlight", X0 + 330, y - 4, W - 2 * X0 - 330)
  add({ key = "priority", refresh = function() now:SetText("Now: " .. GS.MixLabel()) end }) -- (the three preset buttons set it)
  y = y - 30
  fs(f, "GameFontHighlight", X0 + 6, y - 6):SetText("Mix")
  slider(f, "questMix", X0 + 80, y, "questing", "dungeons or raids")
  y = y - 34

  head("Scores")
  fs(f, "GameFontNormal", X0, y):SetText("Scores")
  y = y - 24
  row("showPve"); check(f, "showPve", X0, y)
  y = y - 30

  head("PvP")
  fs(f, "GameFontNormal", X0, y):SetText("PvP")
  y = y - 24
  row("showPvp"); check(f, "showPvp", X0, y)
  y = y - 26
  row("pvpType")
  fs(f, "GameFontHighlight", X0 + 6, y - 4):SetText("PvP type")
  cycle(f, "pvpType", X0 + 80, y, 140, function(v) return GS.byKey.pvpType.options[1].value == v and "Battlegrounds"
    or v == "duel" and "Duels" or "World PvP" end)
  row("keepPvp"); check(f, "keepPvp", X0 + 230, y)
  y = y - 30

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
  y = y - 28

  -- #1238: a plan that puts one item in your bags
  fs(f, "GameFontNormal", X0, y):SetText("Plan an item")
  y = y - 22
  GP.planItem = textBox(f, X0, y, 240)
  local go = button(f, "Plan it", X0 + 256, y, 90, function() DR.GearPlan.Say(GP.planItem:GetText()) end)
  tip(go, "Plan it", "Type an item's number or paste its link. The plan to get it is saved in your Plans and ticked.")
  y = y - 30
  f:SetHeight(-y + 16)
end

local function buildWeights(f)
  GP.weights = f
  fs(f, "GameFontNormalLarge", X0, -12):SetText("Gear · Weights")
  fs(f, "GameFontHighlightSmall", X0, -34, W - 2 * X0):SetText("What one point of each stat is worth. Hover a line for why.")
  GP.top = -54
  GP.capHead = fs(f, "GameFontNormal", X0, GP.top)
  GP.capHead:SetText("Caps")
  GP.caps = {}
  for i = 1, CAP_N do
    local c = CreateFrame("Frame", nil, f)
    c:SetSize((W - 2 * X0) / 2 - 4, ROW_H)
    c.text = fs(c, "GameFontHighlightSmall", 6, 0, (W - 2 * X0) / 2 - 10)
    c.text:SetWordWrap(false)
    hoverTip(c, function(self) return self.full and "Caps", self.full end)
    GP.caps[i] = c
  end
  for n = 1, 3 do weightBlock(f, n) end

  -- the tail moves under the last shown block: {frame, x, y below the tail's top}
  GP.tail = {}
  local function tail(obj, x, dy) GP.tail[#GP.tail + 1] = { obj, x, dy } return obj end
  tail(fs(f, "GameFontNormal", X0, 0), X0, 0):SetText("Move the numbers")
  tail(button(f, "My DingRush string", X0, 0, 150, function() GP.ShowExport() end), X0, -22)
  GP.copy = tail(textBox(f, X0 + 150, 0, W - 2 * X0 - 160), X0 + 156, -22)
  GP.copy:SetScript("OnTextChanged", function(self, user) -- read only: a key typed puts the text back
    if user and self.fixed then self:SetText(self.fixed) self:HighlightText() end
  end)
  GP.copy:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
  tail(button(f, "Read pasted text", X0, 0, 150, function() GP.ReadPaste() end), X0, -48)
  GP.paste = tail(textBox(f, X0 + 150, 0, W - 2 * X0 - 160), X0 + 156, -48)
  if GP.paste.SetMaxLetters then GP.paste:SetMaxLetters(8192) end
  GP.paste:SetScript("OnEnterPressed", DR.Safe("gear page paste", function(self) GP.ReadPaste() self:ClearFocus() end))
  GP.applyBtn = tail(button(f, "Apply what was read", X0, 0, 150, function() GP.ApplyPaste() end), X0, -74)
  GP.status = tail(fs(f, "GameFontHighlightSmall", X0 + 160, 0, W - 2 * X0 - 160), X0 + 160, -78)
  GP.status:SetWordWrap(true)
  GP.applyBtn:Disable()
  GP.Layout()
end

-- #830: caps, then the shown blocks, then the tail, each right under the one above; sets the content's height.
function GP.Layout()
  local f = GP.weights
  if not f then return end
  local y, half = GP.top, (W - 2 * X0) / 2
  local nCaps = 0
  for _, c in ipairs(GP.caps) do if c:IsShown() and c.full then nCaps = nCaps + 1 end end
  GP.capHead:SetShown(nCaps > 0)
  if nCaps > 0 then
    y = y - 18
    for i = 1, nCaps do put(GP.caps[i], f, X0 + ((i - 1) % 2) * half, y - floor((i - 1) / 2) * ROW_H) end
    y = y - math.ceil(nCaps / 2) * ROW_H - GAP
  end
  for n = 1, 3 do y = placeBlock(GP.blocks[n], y) end
  for _, t in ipairs(GP.tail) do put(t[1], f, t[2], y - 4 + t[3]) end
  y = y - 4 - 110
  GP.height = -y
  f:SetHeight(-y)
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
  fs(f, "GameFontNormalLarge", X0, y):SetText(PAGE_NAMES[4])
  y = y - 22
  fs(f, "GameFontHighlightSmall", X0, y, W - 2 * X0):SetText(
    "What the icons on bag items mean, then the tooltip and the trinket swaps. Marks update when you change a kept spec or swap talents.")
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
  check(f, "dawnSwap", X0, y)
  y = y - 26
  check(f, "dawnDungeon", X0, y)
  y = y - 26
  f:SetHeight(-y + 16)
end

local PAGE_DEFS = {
  { id = "specs", name = PAGE_NAMES[1], build = buildSpecs },
  { id = "weights", name = PAGE_NAMES[2], build = buildWeights },
  { id = "selling", name = PAGE_NAMES[3], build = buildSelling },
  { id = "marks", name = PAGE_NAMES[4], build = buildMarks },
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

-- "Main spec: Restoration, picked; standard talents until you spend points there. Scored for: dungeon"
function GP.MainText(s)
  if not s.picked then return format("Main spec: %s, %s", tostring(s.label), s.purpose) end
  return format("Main spec: %s, picked; %s. Scored for: %s", s.label,
    s.own and "your own talents" or "standard talents until you spend points there", s.mix)
end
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
    GP.spec1:SetText(s1 and GP.MainText(s1) or "Main spec: not known yet")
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
    local T = DR.GearTable
    local sheet = T and T.Player and T.Player()
    local lines = sheet and not sheet.hidden and T.Lines and T.Lines(sheet) or {}
    for i, c in ipairs(GP.caps) do
      local line = lines[i]
      c.full = line and line.text or nil
      c.text:SetText(line and GP.CapText(line) or "")
      c:SetShown(line and true or false)
    end
    GP.Layout()
  end
end

-- A Gear page in its empty panel (the core's S.Shell, the nth of the gear id).
local function makePanel(def, i)
  local panel = DR.Settings.Shell("gear", i)
  -- #830: a scroll frame, as on the About, Data and Plan pages
  local scroll = CreateFrame("ScrollFrame", "DingRushGearScroll_" .. def.id, panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
  scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 4)
  local f = CreateFrame("Frame", nil, scroll)
  f:SetSize(W + X0, 400)
  scroll:SetScrollChild(f)
  panel.scroll, panel.content = scroll, f
  panel:SetScript("OnShow", DR.Safe("gear page show", function() GP.Build(def.id); GP.Refresh() end))
  return panel
end

-- #1012: a page's content is made on its first show (279 KB for the four at login before); id nil: every page
GP.built = {}
function GP.Build(id)
  for _, def in ipairs(PAGE_DEFS) do
    local p = GP.pages[def.id]
    if p and (id == nil or def.id == id) and not GP.built[def.id] then GP.built[def.id] = true; def.build(p.panel.content) end
  end
end

function GP.Register()
  if GP.panel then return GP.panel end
  for i, def in ipairs(PAGE_DEFS) do
    local panel = makePanel(def, i)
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
  local pick = DR.GearBuild.Pick()
  local parts = { "build " .. (pick and pick.label or "from your talents"), GS.SpecKept(2) and "second spec kept" or "second spec not kept" }
  if GS.On("extra") then parts[#parts + 1] = "damage set kept" end
  parts[#parts + 1] = "scored for " .. GS.MixLabel()
  parts[#parts + 1] = format("tank %d%% alive, healer %d%% healing", GS.Get("tank"), GS.Get("healer"))
  parts[#parts + 1] = format("weights %s / %s", GS.Get("weights1") == "own" and "own" or "worked out",
    GS.Get("weights2") == "own" and "own" or "worked out")
  local off = {}
  for i, key in ipairs(GS.RULES) do if not GS.Rule(key) then off[#off + 1] = tostring(i) end end
  parts[#parts + 1] = #off == 0 and "rules 1-4 on" or ("rules off: " .. tconcat(off, ", "))
  parts[#parts + 1] = format("margin %d%%", GS.Get("margin"))
  local T = DR.GearTable
  local sheet = T and T.Player and T.Player()
  if sheet and not sheet.hidden and T.Lines then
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
        v = d.parse and (d.parse(arg) or arg) or arg:lower()
      end
      local ok, why = false, "no value"
      if v ~= nil and (arg ~= "" or d.kind == "text") then ok, why = GS.Set(d.key, v) end
      if not ok then say(format("/dr settings gear %s: %s (%s)", word, tostring(why), d.label)) return end
      say(GP.Summary())
      return
    end
  end
  say("/dr settings gear - open Specs; weights|selling|marks; show | reset | build auto|<spec> | spec2 on|off | extra on|off | tank 0-100 | healer 0-100 | "
    .. "priority questing|dungeon|raid | questmix 0-100 | "
    .. "weights1|weights2 model|own | own1|own2 Stat=weight, ... | keepspecs|keepother|auction|vendor on|off | margin 0-50 | itemtip|mountswap|dawnswap|dawndungeon on|off")
end

GS.OnChange(function() GP.Refresh() end)
for _, ev in ipairs({ "PLAYER_LEVEL_UP", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_EQUIPMENT_CHANGED" }) do
  DR:On(ev, function() GP.Refresh() end)
end
DR:On("PLAYER_REGEN_ENABLED", function()
  if GP.openAfterCombat then
    local id = GP.openAfterCombat
    GP.openAfterCombat = nil
    GP.Open(id)
  end
end)
