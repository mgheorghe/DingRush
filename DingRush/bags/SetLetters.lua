-- #1254: the first letter of each of the player's equipment sets, bottom-right on the bag and bank buttons holding a piece
-- ("HT" for Heal and Tank, in the manager's order). Sets as the game reads them; without them, the tooltip's line.

local _, DR = ...
local SL = {}
DR.SetLetters = SL

local REPAINT_DELAY = 0.1 -- s: several events of one change repaint once
local BANK_BAG, FONT_SIZE = -1, 10 -- #1312: small, about the cross inside the role icon; not the stack count's size

-- The first character of name, a multi-byte UTF-8 one whole.
function SL.First(name)
  if type(name) ~= "string" then return nil end
  return name:match("^%s*([%z\1-\127\194-\244][\128-\191]*)")
end

-- The set names in the manager's order; nil without C_EquipmentSet.
local function managerNames()
  local ES = C_EquipmentSet
  if not (ES and ES.GetEquipmentSetIDs and ES.GetEquipmentSetInfo) then return nil end
  local out = {}
  local ok, ids = pcall(ES.GetEquipmentSetIDs)
  for _, id in ipairs(ok and type(ids) == "table" and ids or {}) do
    local okN, name = pcall(ES.GetEquipmentSetInfo, id)
    if okN and type(name) == "string" and name ~= "" then out[#out + 1] = name end
  end
  return out
end

-- The names on the tooltip's "Equipment Sets: A, B" line, as one string; nil without it.
local function tooltipList(bag, slot)
  local f = C_TooltipInfo and C_TooltipInfo.GetBagItem
  local prefix = type(EQUIPMENT_SETS) == "string" and EQUIPMENT_SETS:match("^(.-)%%s")
  if not (f and prefix) then return nil end
  local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  local head = plain(prefix)
  local ok, data = pcall(f, bag, slot)
  for _, line in ipairs(ok and type(data) == "table" and data.lines or {}) do
    local text = type(line.leftText) == "string" and plain(line.leftText)
    if text and text:sub(1, #head) == head then return text:sub(#head + 1) end
  end
  return nil
end

-- The names of the sets the item in bag, slot is in, as the game joins them ("Tank, Heal"; "" unnamed), or nil: the one
-- reader (the letters, the sale list's note and tick).
function SL.List(bag, slot)
  local SI = C_Container and C_Container.GetContainerItemEquipmentSetInfo
  if SI then
    local ok, inSet, list = pcall(SI, bag, slot)
    if ok and inSet then return type(list) == "string" and list or "" end
    if C_EquipmentSet then return nil end
  end
  return tooltipList(bag, slot)
end

-- "HT" for the item in bag, slot, or nil. A stack gets none: its count has the corner.
function SL.Letters(bag, slot)
  local get = C_Container and C_Container.GetContainerItemInfo
  if not (bag and slot and get) then return nil end
  local names = managerNames()
  if names and #names == 0 then return nil end
  local info = get(bag, slot)
  if not info or (tonumber(info.stackCount) or 1) > 1 then return nil end
  local list = SL.List(bag, slot)
  if not list or list == "" then return nil end
  local out = {}
  if names then
    local all = ", " .. list .. ", " -- whole names only: one set's name may be part of another's
    for _, name in ipairs(names) do
      if all:find(", " .. name .. ", ", 1, true) then out[#out + 1] = SL.First(name) end
    end
  else
    for name in list:gmatch("[^,]+") do out[#out + 1] = SL.First(name) end
  end
  return #out > 0 and table.concat(out) or nil
end

local texts = setmetatable({}, { __mode = "k" }) -- button -> {holder, fs}
SL.texts = texts

local function newText(button)
  local holder = CreateFrame("Frame", nil, button)
  holder:SetAllPoints(button)
  if button.GetFrameLevel and holder.SetFrameLevel then holder:SetFrameLevel((button:GetFrameLevel() or 0) + 6) end
  if holder.EnableMouse then holder:EnableMouse(false) end
  local fs = holder:CreateFontString(nil, "OVERLAY")
  local font = (STANDARD_TEXT_FONT and STANDARD_TEXT_FONT ~= "") and STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
  fs:SetFont(font, FONT_SIZE, "OUTLINE")
  fs:SetTextColor(1, 1, 1, 1)
  fs:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -3, 2)
  return { holder = holder, fs = fs }
end

-- Paint (or clear) button, which shows bag, slot.
function SL.Paint(button, bag, slot)
  if not button then return end
  local letters = SL.Letters(bag, slot)
  local t = texts[button]
  if not letters then
    if t then t.holder:Hide() end
    return
  end
  if not t then
    t = newText(button)
    texts[button] = t
  end
  t.fs:SetText(letters)
  t.holder:Show()
  t.fs:Show()
end

local function paintFrame(frame)
  if not (frame and frame.EnumerateValidItems) then return end
  for _, b in frame:EnumerateValidItems() do
    if b.GetBagID then SL.Paint(b, b:GetBagID(), b:GetID()) end
  end
end

local bagFrames = {}

-- The open bags (the bank's bags are bag frames too) and the bank's own slots.
function SL.Repaint()
  for _, frame in ipairs(bagFrames) do
    if frame.IsShown and frame:IsShown() then pcall(paintFrame, frame) end
  end
  local bank = _G.BankFrame
  if bank and bank.IsShown and bank:IsShown() then
    for i = 1, _G.NUM_BANKGENERIC_SLOTS or 24 do
      local b = _G["BankFrameItem" .. i]
      if b and b.GetID then pcall(SL.Paint, b, BANK_BAG, b:GetID()) end
    end
  end
end

-- Stands down in the gamepad UI, where touching item buttons taints them.
function SL.Hook()
  if SL.hooked or (InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled()) then return end
  SL.hooked = true
  local list = ContainerFrameContainer and ContainerFrameContainer.ContainerFrames
  for i = 1, list and #list or 0 do bagFrames[#bagFrames + 1] = list[i] end
  if ContainerFrameCombinedBags then bagFrames[#bagFrames + 1] = ContainerFrameCombinedBags end
  for _, frame in ipairs(bagFrames) do
    if frame.UpdateItems then hooksecurefunc(frame, "UpdateItems", DR.Safe("set letters bags", paintFrame)) end
  end
  if type(_G.BankFrameItemButton_Update) == "function" then
    hooksecurefunc("BankFrameItemButton_Update", DR.Safe("set letters bank", function(b)
      if b and not b.isBag and b.GetID then SL.Paint(b, BANK_BAG, b:GetID()) end
    end))
  end
end

function SL.RepaintSoon()
  if not (C_Timer and C_Timer.After) then return SL.Repaint() end
  if SL.queued then return end
  SL.queued = true
  C_Timer.After(REPAINT_DELAY, DR.Safe("set letters repaint", function()
    SL.queued = nil
    SL.Repaint()
  end))
end

DR:On("PLAYER_LOGIN", function() SL.Hook() end)
for _, ev in ipairs({ "EQUIPMENT_SETS_CHANGED", "BAG_UPDATE_DELAYED", "BANKFRAME_OPENED" }) do
  DR:On(ev, function() SL.RepaintSoon() end)
end
