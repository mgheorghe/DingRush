-- UI, part 11/12 (#153): bag advice, the sale list (new #40).
local _, DR = ...
local UI = DR.UI
local format, max, min = string.format, math.max, math.min
-- #153: the earlier parts' locals (UI._)
local settings, backdrop = UI._.settings, UI._.backdrop
-- Bag advice from DR.Live:ItemAdvice(bag, slot) -> nil or {kind, why, roles}; each mark is painted top-right on the item button (the stack count stays clear): a green check keeps (a.roles empty),
-- a bigger red X vendors, a gold coin "AH it" (#125), a violet DE tag disenchants (#1438), a key or an attunement item shows what it opens (#1445), and a kept gear piece shows the set it is for (#386, #739): one blue role icon (roles[1]): shield tank, sword damage, cross healing.
-- Plus a tooltip line and the merchant's sale list (#40). Quest items get none. Hooks the bag frames' UpdateItems; stands down in the gamepad UI, where touching item buttons taints them.
local MARK_TEX = {
  keep = "Interface\\RaidFrame\\ReadyCheck-Ready",
  vendor = "Interface\\RaidFrame\\ReadyCheck-NotReady", -- red X
  ah = "Interface\\MoneyFrame\\UI-GoldIcon", -- #125: "AH it": worth clearly more on the auction house
}
local MARK_SIZE = { keep = 11, vendor = 16, ah = 12 }
MARK_TEX.mail = "Interface\\Icons\\INV_Letter_15" -- new #115: goes to another character of yours by mail ("Mail to <alt>: <why>")
MARK_SIZE.mail = 13
MARK_TEX.disenchant, MARK_SIZE.disenchant = "Interface\\Icons\\INV_Enchant_Disenchant", 13 -- #765: a green or blue your Enchanting takes (drawn as a tag, MARK_TEXT)
-- the tooltip line's colour per kind (a kind not here: gold)
local MARK_COLOR = { keep = { 0.3, 0.9, 0.3 }, mail = { 0.5, 0.75, 1 }, disenchant = { 0.75, 0.55, 1 } }
UI.MARK_TEX, UI.MARK_SIZE, UI.MARK_COLOR = MARK_TEX, MARK_SIZE, MARK_COLOR
-- #1438: a kind listed here is drawn as a lettered tag, not a picture: a violet plate with a near-black rim
local MARK_TEXT = { disenchant = "DE" }
local TAG_W, TAG_H = 22, 14 -- the rim included
local TAG_PLATE, TAG_RIM = { 0.42, 0.18, 0.84 }, { 0.03, 0.02, 0.05 }
UI.MARK_TEXT = MARK_TEXT
-- #1445: a special item (a key, an attunement) shows what it opens: that picture on a gold rim, a gold key when it has none
local SPECIAL_KEY, SPECIAL_SIZE, SPECIAL_RIM = 134246, 18, { 1, 0.82, 0.2 } -- (inv_misc_key_12's file ID)
UI.SPECIAL_KEY, UI.SPECIAL_SIZE = SPECIAL_KEY, SPECIAL_SIZE
local marks = setmetatable({}, { __mode = "k" }) -- item button -> its mark texture (.extra: leftovers, hidden)
UI.marks = marks

-- #386: the role icons of the game's group finder (a 256 px sheet of 67 px cells), drawn desaturated and tinted blue (#739)
-- on a dark square so they read on any item icon. GetTexCoordsForRole gives the cell when the client has it.
local ROLE_TEX, ROLE_SIZE, ROLE_GAP = "Interface\\LFGFrame\\UI-LFG-ICON-ROLES", 14, 1
local ROLE_GAME = { tank = "TANK", healer = "HEALER", dps = "DAMAGER" }
local ROLE_CELL = { tank = { 1, 2 }, healer = { 2, 1 }, dps = { 2, 2 } } -- column, row
local ROLE_BLUE, BACK_TEX = { 0.35, 0.65, 1 }, "Interface\\Buttons\\WHITE8X8"
local ROLE_WORD = { tank = "tank", dps = "damage", healer = "healing" }
UI.ROLE_TEX, UI.ROLE_SIZE, UI.ROLE_BLUE = ROLE_TEX, ROLE_SIZE, ROLE_BLUE

function UI.RoleCoords(role)
  local f = _G.GetTexCoordsForRole
  if type(f) == "function" then
    local ok, l, r, t, b = pcall(f, ROLE_GAME[role])
    if ok and type(b) == "number" then return l, r, t, b end
  end
  local c = ROLE_CELL[role] or ROLE_CELL.dps
  local x, y = (c[1] - 1) * 67 / 256, (c[2] - 1) * 67 / 256
  return x, x + 67 / 256, y, y + 67 / 256
end

local function bankAdvice(bag, slot) -- #684: the bank's slots get the same marks
  local GR, f = DR.GearReview, C_Container and C_Container.GetContainerItemLink
  if not f then return nil end
  local ok, link = pcall(f, bag, slot)
  if not (ok and link) then return nil end
  local L = DR.Live
  local sp = L and L.SpecialKeep and L.SpecialKeep(tostring(link):match("item:(%d+)")) -- #1445: before the gear rank
  if sp then return sp end
  return GR and GR.BankMark and GR.BankMark(link) or nil
end

local function advice(bag, slot)
  if not (bag and slot) then return nil end
  if bag == -1 or bag >= 5 then
    local a = bankAdvice(bag, slot)
    return a and MARK_TEX[a.kind] and a or nil
  end
  local L = DR.Live
  if not (L and type(L.ItemAdvice) == "function") then return nil end
  local ok, a = pcall(L.ItemAdvice, L, bag, slot)
  if not ok or type(a) ~= "table" or not MARK_TEX[a.kind] then return nil end
  return a
end
UI.ItemAdvice = advice

local function gamepadUI()
  return InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled() or false
end

local function newTex(button)
  local t = button:CreateTexture(nil, "OVERLAY", nil, 7)
  local back = button:CreateTexture(nil, "OVERLAY", nil, 6)
  back:SetTexture(BACK_TEX)
  back:SetVertexColor(0, 0, 0, 0.6)
  t.back = back
  t.label = false -- #1438: the tag's letters, made on first use
  return t
end

local function hideTex(t)
  t:Hide()
  if t.back then t.back:Hide() end
  if t.label then t.label:Hide() end
end

-- #1438: t as the lettered tag: the plate, its rim behind and the letters on top.
local function styleTag(button, t, text)
  t:ClearAllPoints()
  t:SetPoint("TOPRIGHT", button, "TOPRIGHT", -2, -2)
  t:SetSize(TAG_W - 2, TAG_H - 2)
  t:SetTexture(BACK_TEX)
  t:SetTexCoord(0, 1, 0, 1)
  t:SetDesaturated(false)
  t:SetVertexColor(TAG_PLATE[1], TAG_PLATE[2], TAG_PLATE[3])
  local back = t.back
  back:ClearAllPoints()
  back:SetPoint("CENTER", t, "CENTER", 0, 0)
  back:SetSize(TAG_W, TAG_H)
  back:SetVertexColor(TAG_RIM[1], TAG_RIM[2], TAG_RIM[3], 1)
  back:Show()
  t.label = t.label or button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  t.label:ClearAllPoints()
  t.label:SetPoint("CENTER", t, "CENTER", 0, 0)
  t.label:SetText(text)
  t.label:Show()
  t:Show()
end

-- #1445: t as a special item's mark: sp.icon (else the key) without its border, the rim behind in gold.
local function styleSpecial(button, t, sp)
  if t.label then t.label:Hide() end
  t:ClearAllPoints()
  t:SetPoint("TOPRIGHT", button, "TOPRIGHT", -2, -2)
  t:SetSize(SPECIAL_SIZE, SPECIAL_SIZE)
  t:SetTexture(sp.icon or SPECIAL_KEY)
  t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  t:SetDesaturated(false)
  t:SetVertexColor(1, 1, 1)
  local back = t.back
  back:ClearAllPoints()
  back:SetPoint("CENTER", t, "CENTER", 0, 0)
  back:SetSize(SPECIAL_SIZE + 2, SPECIAL_SIZE + 2)
  back:SetVertexColor(SPECIAL_RIM[1], SPECIAL_RIM[2], SPECIAL_RIM[3], 1)
  back:Show()
  t:Show()
end

-- Draws t as the mark of kind, or as the role's icon, or as the special item sp's picture.
local function style(button, t, kind, role, i, sp)
  if sp then return styleSpecial(button, t, sp) end
  if not role and MARK_TEXT[kind] then return styleTag(button, t, MARK_TEXT[kind]) end
  if t.label then t.label:Hide() end
  local size = role and ROLE_SIZE or MARK_SIZE[kind] or 12
  t:ClearAllPoints()
  t:SetPoint("TOPRIGHT", button, "TOPRIGHT", -1 - (i - 1) * (ROLE_SIZE + ROLE_GAP), -1)
  t:SetSize(size, size)
  local back = t.back
  if role then
    t:SetTexture(ROLE_TEX)
    t:SetTexCoord(UI.RoleCoords(role))
    t:SetDesaturated(true)
    t:SetVertexColor(ROLE_BLUE[1], ROLE_BLUE[2], ROLE_BLUE[3])
    back:ClearAllPoints()
    back:SetPoint("CENTER", t, "CENTER", 0, 0)
    back:SetSize(size + 2, size + 2)
    back:SetVertexColor(0, 0, 0, 0.6)
    back:Show()
  else
    t:SetTexture(MARK_TEX[kind])
    t:SetTexCoord(0, 1, 0, 1)
    t:SetDesaturated(false)
    t:SetVertexColor(1, 1, 1)
    back:Hide()
  end
  t:Show()
end

-- The mark of the item in bag, slot on button (the game's, or a bag addon's: Marks.lua calls this for those).
function UI.PaintAdvice(button, bag, slot)
  if not button then return end
  local a = advice(bag, slot)
  local mark = marks[button]
  if not a then
    if mark then
      hideTex(mark)
      for _, t in ipairs(mark.extra) do hideTex(t) end
    end
    return
  end
  if not mark then
    mark = newTex(button)
    mark.extra = {}
    marks[button] = mark
  end
  local roles = a.kind == "keep" and type(a.roles) == "table" and #a.roles > 0 and a.roles or nil
  local sp = type(a.special) == "table" and a.special or nil
  style(button, mark, a.kind, roles and roles[1], 1, sp)
  for _, t in ipairs(mark.extra) do hideTex(t) end
  mark.kind, mark.special = a.kind, sp and sp.item or nil
  mark.roles = roles and table.concat(roles, "+") or nil
end

function UI.PaintButton(button)
  if not (button and button.GetBagID) then return end
  UI.PaintAdvice(button, button:GetBagID(), button:GetID())
end

local function paintFrame(frame)
  if not (frame and frame.EnumerateValidItems) then return end
  for _, button in frame:EnumerateValidItems() do UI.PaintButton(button) end
end
local bagFrames = {}
function UI:HookBags()
  if self.bagsHooked or gamepadUI() then return end
  self.bagsHooked = true
  local list = ContainerFrameContainer and ContainerFrameContainer.ContainerFrames
  for i = 1, list and #list or 0 do bagFrames[#bagFrames + 1] = list[i] end
  if ContainerFrameCombinedBags then bagFrames[#bagFrames + 1] = ContainerFrameCombinedBags end
  for _, frame in ipairs(bagFrames) do
    if frame.UpdateItems then hooksecurefunc(frame, "UpdateItems", function(f) pcall(paintFrame, f) end) end
  end
  if type(_G.BankFrameItemButton_Update) == "function" then -- #684: the bank's own 24 slots
    hooksecurefunc("BankFrameItemButton_Update", function(b)
      if b and not b.isBag and b.GetID then pcall(UI.PaintAdvice, b, -1, b:GetID()) end
    end)
  end
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip) pcall(UI.TooltipLine, tooltip) end)
  elseif GameTooltip and GameTooltip.HookScript then
    GameTooltip:HookScript("OnTooltipSetItem", function(tooltip) pcall(UI.TooltipLine, tooltip) end)
  end
end

-- Repaint the open bags (bag changes, or Live's advice moved), and the bank's own slots while it is open (#688).
function UI:RepaintBags()
  for _, frame in ipairs(bagFrames) do
    if frame.IsShown and frame:IsShown() then
      pcall(paintFrame, frame)
      UI.Slice() -- #234: a frame each when the window is refreshed in slices
    end
  end
  local bank = _G.BankFrame
  if bank and bank.IsShown and bank:IsShown() then
    for i = 1, _G.NUM_BANKGENERIC_SLOTS or 24 do
      local b = _G["BankFrameItem" .. i]
      if b and b.GetID then pcall(UI.PaintAdvice, b, -1, b:GetID()) end
    end
  end
end

function UI.TooltipLine(tooltip)
  local owner = tooltip and tooltip.GetOwner and tooltip:GetOwner()
  if not (owner and owner.GetBagID) then return end
  local a = advice(owner:GetBagID(), owner:GetID())
  if not a then return end
  local text = a.text and ("DingRush: " .. tostring(a.text)) or format("DingRush: %s - %s", a.kind, tostring(a.why or ""))
  if not a.text and a.kind == "keep" and type(a.roles) == "table" and #a.roles > 0 then -- #386: which set
    local words = {}
    for _, r in ipairs(a.roles) do words[#words + 1] = ROLE_WORD[r] or r end
    text = format("DingRush: keep for the %s set - %s", table.concat(words, " and "), tostring(a.why or ""))
  end
  DR.Tip.Line(tooltip, text, a.special and SPECIAL_RIM or MARK_COLOR[a.kind] or { 1, 0.82, 0.2 })
end

-- At a merchant: after the greys, offer once per visit to sell what Live marked "vendor".
-- {bag, slot, itemID, name, link, quality, icon, count, value (copper, the whole stack), why, full, inSet (listed unticked: a kept set's #1290, a tank's Defense #1377)} per slot.
-- new #40: an item you kept at the merchant waits (Live:SellDeclineState: "held" or "never") and isn't listed.
function UI.VendorAdvised()
  local out = {}
  local numSlots = C_Container and C_Container.GetContainerNumSlots
  local info = C_Container and C_Container.GetContainerItemInfo
  if not (numSlots and info) then return out end
  local L = DR.Live
  for bag = 0, 4 do
    for slot = 1, (numSlots(bag) or 0) do
      local i = info(bag, slot)
      local a = i and i.quality ~= 0 and not i.hasNoValue and not i.isLocked and advice(bag, slot)
      local id = i and i.itemID
      local okD, st = true, nil
      if a and a.kind == "vendor" and L and L.SellDeclineState then okD, st = pcall(L.SellDeclineState, L, id) end
      if a and a.kind == "vendor" and not (okD and st) then
        local n = tonumber(i.stackCount) or 1
        local okP, price = pcall(function() return DR.Craft and DR.Craft.SellPrice and DR.Craft.SellPrice(id) end)
        price = okP and tonumber(price) or 0
        local name = (type(i.itemName) == "string" and i.itemName ~= "" and i.itemName)
          or (type(i.hyperlink) == "string" and i.hyperlink:match("%[(.-)%]")) or ("item " .. tostring(id))
        out[#out + 1] = { bag = bag, slot = slot, itemID = id, name = name, count = n, value = price * n,
          link = type(i.hyperlink) == "string" and i.hyperlink or nil, quality = tonumber(i.quality), icon = i.iconFileID,
          why = a.why and tostring(a.why) or "marked as not needed", full = a.full and tostring(a.full) or nil,
          inSet = L and (L.EquipSetKept and L.EquipSetKept(bag, slot)
            or L.DefenseKept and L:DefenseKept(bag, slot)) or nil }
      end
    end
  end
  return out
end

-- #385: gear a keep rule holds, one row per item, never pre-checked. roles and rule are what the row shows.
function UI.KeptGearRows()
  local out, seen = {}, {}
  local instant = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
  for _, row in ipairs(DR.Bags and DR.Bags() or {}) do
    local bag, slot, i = row.bag, row.slot, row.info
    local id = i and i.itemID
    local classID
    if instant and id then
      local ok, _, _, _, _, _, c = pcall(instant, id)
      classID = ok and tonumber(c) or nil
    end
    local a = i and id and not seen[id] and (classID == 2 or classID == 4) and advice(bag, slot)
    if a and a.kind == "keep" and not a.special then -- (#1445: a special item is never offered)
      seen[id] = true
      local name = (type(i.itemName) == "string" and i.itemName ~= "" and i.itemName)
        or (type(i.hyperlink) == "string" and i.hyperlink:match("%[(.-)%]")) or ("item " .. tostring(id))
      out[#out + 1] = { bag = bag, slot = slot, itemID = id, name = name, count = tonumber(i.stackCount) or 1,
        value = 0, link = type(i.hyperlink) == "string" and i.hyperlink or nil, quality = tonumber(i.quality),
        icon = i.iconFileID, why = a.why and tostring(a.why) or "kept", full = a.full and tostring(a.full) or nil,
        roles = a.roles, rule = a.why and tostring(a.why) or "kept", keep = true,
        slots = { { bag = bag, slot = slot, itemID = id } } }
    end
  end
  return out
end

-- #125: what the sale holds, for the advice record: "Boar Intestines x2, Long Bo Staff, 10 Pound Mud
-- Snapper (13s 40c)" (slots of one item add up; at most UI.SALE_NAMES names, then "and N more").
UI.SALE_NAMES = 8
function UI.SaleText(list)
  local order, by, total = {}, {}, 0
  for _, it in ipairs(list or {}) do
    local k = it.itemID or it.name
    local e = by[k]
    if not e then
      e = { name = it.name or "item", count = 0 }
      by[k] = e
      order[#order + 1] = e
    end
    e.count = e.count + (it.count or 1)
    total = total + (it.value or 0)
  end
  local parts = {}
  for i, e in ipairs(order) do
    if i > UI.SALE_NAMES then
      parts[#parts + 1] = format("and %d more", #order - UI.SALE_NAMES)
      break
    end
    parts[#parts + 1] = e.count > 1 and format("%s x%d", e.name, e.count) or e.name
  end
  local text = table.concat(parts, ", ")
  if total > 0 and DR.Nav and DR.Nav.FmtMoney then text = format("%s (%s)", text, DR.Nav.FmtMoney(total)) end
  return text, total
end

-- The sale list (#40), one row per item (slots add up): checkbox, icon, name in its quality colour with the count, vendor value, short reason; hover: the item tooltip and full reason.
-- "Sell checked" sells the checked rows (only the item each slot still holds, #125) and counts each unchecked row as a decline; Cancel or Esc counts every row (Live:SellDecline);
-- the merchant closing counts nothing. SALE_PAGE rows a page ("More", "Back").
UI.SALE_PAGE, UI.SALE_ROW_H = 8, 40
UI.QUALITY_HEX = { [0] = "ff9d9d9d", [1] = "ffffffff", [2] = "ff1eff00", [3] = "ff0070dd", [4] = "ffa335ee", [5] = "ffff8000" }
UI.SALE_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

-- The rows of a VendorAdvised list: {itemID, name, link, quality, icon, count, value, why, full, inSet, slots}. A copy in
-- an equipment set has its own row (#1290).
function UI.SaleRows(list)
  local rows, by = {}, {}
  for _, it in ipairs(list or {}) do
    local k = tostring(it.itemID or it.name) .. (it.inSet and ":set" or "")
    local r = by[k]
    if not r then
      r = { itemID = it.itemID, name = it.name or "item", link = it.link, quality = it.quality, icon = it.icon,
        count = 0, value = 0, why = it.why, full = it.full, inSet = it.inSet, slots = {} }
      by[k] = r
      rows[#rows + 1] = r
    end
    r.count = r.count + (it.count or 1)
    r.value = r.value + (it.value or 0)
    r.slots[#r.slots + 1] = it
  end
  return rows
end

-- A row's texts: the name in its quality colour with " x3" for more than one, and the vendor value.
function UI.SaleRowText(r)
  local hex = UI.QUALITY_HEX[tonumber(r.quality) or 1] or UI.QUALITY_HEX[1]
  local name = format("|c%s%s|r", hex, tostring(r.name or "item"))
  if (r.count or 1) > 1 then name = name .. format(" |cffd0d0d0x%d|r", r.count) end
  local fm = DR.Nav and DR.Nav.FmtMoney
  local value = (r.value or 0) > 0 and (fm and fm(r.value) or (tostring(r.value) .. "c")) or "no value"
  return name, value
end

-- The icon of a row: the bag's, else the item's.
function UI.SaleIcon(r)
  if r.icon then return r.icon end
  local f = (C_Item and C_Item.GetItemIconByID) or _G.GetItemIcon
  local ok, icon = pcall(function() return f and r.itemID and f(r.itemID) end)
  return ok and icon or UI.SALE_ICON
end

-- The total vendor value of the checked rows.
function UI.SaleTotal(pop)
  local total = 0
  for k, r in ipairs(pop and pop.rows or {}) do if pop.checked[k] then total = total + (r.value or 0) end end
  return total
end

function UI.SaleTotalText(pop)
  local total = UI.SaleTotal(pop)
  local any = false
  for k in ipairs(pop and pop.rows or {}) do if pop.checked[k] then any = true end end
  if not any then return "Nothing checked" end
  local fm = DR.Nav and DR.Nav.FmtMoney
  return "Total: " .. (fm and fm(total) or (tostring(total) .. "c"))
end

-- The hover: the game's tooltip for the item, DingRush's full reason under it.
function UI.SaleRowTip(owner, r)
  local tt = _G.GameTooltip
  if not (tt and r) then return end
  tt:SetOwner(owner, "ANCHOR_RIGHT")
  if r.link then tt:SetHyperlink(r.link) else tt:SetText(tostring(r.name or "item")) end
  tt:AddLine(" ")
  tt:AddLine("DingRush: " .. tostring(r.full or r.why or "marked as not needed"), 1, 0.82, 0.2, true)
  tt:Show()
end

function UI.SaleBuild()
  local f = CreateFrame("Frame", "DingRushSellFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  f:SetSize(440, 120 + UI.SALE_PAGE * UI.SALE_ROW_H)
  f:SetPoint("TOP", UIParent, "TOP", 0, -140)
  f:SetFrameStrata("DIALOG")
  f:SetToplevel(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  backdrop(f)
  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -16)
  f.title:SetJustifyH("LEFT")
  f.title:SetText("DingRush: sell what you don't need? Untick what you keep.")
  f.rows = {}
  for i = 1, UI.SALE_PAGE do
    local row = CreateFrame("Frame", nil, f)
    row:SetSize(408, UI.SALE_ROW_H - 2)
    row:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -40 - (i - 1) * UI.SALE_ROW_H)
    row:EnableMouse(true)
    local cb = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    cb:SetPoint("LEFT", row, "LEFT", 0, 0)
    cb:SetScript("OnClick", function() UI:SalePopupToggle(row.index) end)
    local icon = row:CreateTexture(nil, "ARTWORK")
    icon:SetSize(30, 30)
    icon:SetPoint("LEFT", row, "LEFT", 28, 0)
    local role = row:CreateTexture(nil, "OVERLAY") -- #385: the set's icon on a kept row
    role:SetSize(14, 14)
    role:SetPoint("TOPRIGHT", icon, "TOPRIGHT", 3, 3)
    role:Hide()
    local name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    name:SetPoint("TOPLEFT", row, "TOPLEFT", 64, -3)
    name:SetWidth(250); name:SetJustifyH("LEFT")
    local value = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    value:SetPoint("TOPRIGHT", row, "TOPRIGHT", -2, -4)
    value:SetWidth(90); value:SetJustifyH("RIGHT")
    local why = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    why:SetPoint("TOPLEFT", row, "TOPLEFT", 64, -20)
    why:SetWidth(340); why:SetJustifyH("LEFT")
    row:SetScript("OnEnter", function(self) UI.SaleRowTip(self, UI.salePop and UI.salePop.rows[self.index]) end)
    row:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    row:SetScript("OnMouseUp", function(self) UI:SalePopupToggle(self.index) end)
    row.cb, row.icon, row.roleIcon, row.name, row.value, row.why = cb, icon, role, name, value, why
    f.rows[i] = row
  end
  local function button(label, w, point, x)
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(w, 22)
    b:SetPoint(point, f, point, x, 14)
    b:SetText(label)
    return b
  end
  f.sell = button("Sell checked", 110, "BOTTOMLEFT", 16)
  f.cancel = button(CANCEL or "Cancel", 80, "BOTTOMRIGHT", -16)
  f.back = button("Back", 60, "BOTTOM", -36)
  f.more = button("More", 60, "BOTTOM", 36)
  f.sell:SetScript("OnClick", function() UI:SalePopupSell() end)
  f.cancel:SetScript("OnClick", function() UI:SalePopupCancel() end)
  f.back:SetScript("OnClick", function() UI:SalePopupPage(-1) end)
  f.more:SetScript("OnClick", function() UI:SalePopupPage(1) end)
  f.total = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.total:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 18, 44)
  f.total:SetJustifyH("LEFT")
  -- hidden any other way (Esc): Cancel; the merchant closing sets pop.quiet first (no answer)
  f:SetScript("OnHide", function() if UI.salePop then UI:SalePopupFinish(nil) end end)
  if type(_G.UISpecialFrames) == "table" then table.insert(_G.UISpecialFrames, "DingRushSellFrame") end
  f:Hide()
  UI.saleFrame = f
  return f
end

function UI:SalePopupRender()
  local pop, f = UI.salePop, UI.saleFrame
  if not (pop and f) then return end
  local shown = 0
  for i = 1, UI.SALE_PAGE do
    local row, k = f.rows[i], pop.pos + i
    local r = pop.rows[k]
    row.index = r and k or nil
    if r then
      shown = shown + 1
      local name, value = UI.SaleRowText(r)
      row.name:SetText(name)
      row.value:SetText(value)
      row.why:SetText(tostring(r.rule or r.why or ""))
      row.icon:SetTexture(UI.SaleIcon(r))
      local roleName = type(r.roles) == "table" and r.roles[1] or nil
      if roleName and row.roleIcon then
        row.roleIcon.role = roleName
        row.roleIcon:SetTexture(UI.ROLE_TEX)
        row.roleIcon:SetTexCoord(UI.RoleCoords(roleName))
        row.roleIcon:SetDesaturated(true)
        row.roleIcon:SetVertexColor(UI.ROLE_BLUE[1], UI.ROLE_BLUE[2], UI.ROLE_BLUE[3])
        row.roleIcon:Show()
      elseif row.roleIcon then
        row.roleIcon.role = nil
        row.roleIcon:Hide()
      end
      row.cb:SetChecked(pop.checked[k] and true or false)
      row:Show()
    else
      row:Hide()
    end
  end
  f.total:SetText(UI.SaleTotalText(pop))
  if f.sell.SetEnabled then f.sell:SetEnabled(next(pop.checked) ~= nil) end
  if pop.pos > 0 then f.back:Show() else f.back:Hide() end
  if pop.pos + UI.SALE_PAGE < #pop.rows then f.more:Show() else f.more:Hide() end
  f:SetHeight(100 + max(1, shown) * UI.SALE_ROW_H)
end

function UI:SalePopupToggle(k)
  local pop = UI.salePop
  if not (pop and k and pop.rows[k]) then return end
  pop.checked[k] = not pop.checked[k] or nil
  self:SalePopupRender()
end

function UI:SalePopupPage(by)
  local pop = UI.salePop
  if not pop then return end
  local last = max(0, #pop.rows - 1) - (max(0, #pop.rows - 1) % UI.SALE_PAGE)
  pop.pos = min(last, max(0, pop.pos + by * UI.SALE_PAGE))
  self:SalePopupRender()
end

-- The answer: sell = true sells the checked rows; every row not sold is a decline. quiet = no answer (the merchant
-- closed): nothing sold, nothing counted.
function UI:SalePopupFinish(sell, quiet)
  local pop = UI.salePop
  if not pop then return end
  UI.salePop = nil
  local list, keep = {}, {}
  for k, r in ipairs(pop.rows) do
    if sell and pop.checked[k] then
      for _, it in ipairs(r.slots) do list[#list + 1] = it end
    elseif r.itemID and not r.keep and not r.inSet then -- (nobody unticked those: no decline)
      keep[#keep + 1] = r.itemID
    end
  end
  local f = UI.saleFrame
  if f and f:IsShown() then f:Hide() end
  if _G.GameTooltip and _G.GameTooltip.Hide then _G.GameTooltip:Hide() end
  if quiet then return end
  local L = DR.Live
  if #keep > 0 and L and L.SellDecline then
    L:SellDecline(keep)
  end
  if #list > 0 then
    UI:SellAdvised(list)
  elseif DR.AdviceDone then
    DR:AdviceDone("sell-advised", "dismissed")
  end
  pcall(UI.RepaintBags, UI)
end

function UI:SalePopupSell() self:SalePopupFinish(true) end
function UI:SalePopupCancel() self:SalePopupFinish(false) end

-- Show the list for rows (UI.SaleRows); all checked but kept gear and set pieces. Returns the frame.
function UI:SalePopupOpen(rows)
  if not CreateFrame or type(rows) ~= "table" or #rows == 0 then return nil end
  if UI.salePop then self:SalePopupFinish(nil, true) end
  local f = UI.saleFrame or UI.SaleBuild()
  local pop = { rows = rows, pos = 0, checked = {} }
  for k, r in ipairs(rows) do if not (r.keep or r.inSet) then pop.checked[k] = true end end -- #385, #1290
  UI.salePop = pop
  f:Show()
  self:SalePopupRender()
  return f
end

function UI:SellAdvised(list)
  local use = (C_Container and C_Container.UseContainerItem) or UseContainerItem
  if not use or not (DR.Nav and DR.Nav.atMerchant) then return end
  if DR.RecUI then DR:RecUI("sell", #list) end -- ui record (#43)
  local info = C_Container and C_Container.GetContainerItemInfo
  local L = DR.Live
  local k, sold = 1, 0
  local function step()
    if not (DR.Nav and DR.Nav.atMerchant) then return end
    if InCombatLockdown and InCombatLockdown() then -- #650: protected in combat; wait for the fight to end
      return C_Timer.After(0.5, DR.Safe("ui sell advised", step))
    end
    for _ = 1, 12 do
      local it = list[k]
      if not it then
        DR.Print(format("Sold %d item%s DingRush marked as not needed", sold, sold == 1 and "" or "s"))
        return
      end
      k = k + 1
      -- #125: only the item the list named (the bags may have moved since)
      local okI, cur = pcall(function() return info and info(it.bag, it.slot) end)
      local same = not it.itemID or (okI and type(cur) == "table" and cur.itemID == it.itemID)
      if same and pcall(use, it.bag, it.slot) then
        sold = sold + 1
        if it.itemID and L and L.SellCleared then L:SellCleared(it.itemID) end -- new #40: sold clears its declines
      end
    end
    C_Timer.After(0.2, DR.Safe("ui sell advised", step))
  end
  step()
end

function UI:OfferAdvisedSale()
  if self.advisedAsked then return end
  local list = UI.VendorAdvised()
  local ticked = {}
  for _, it in ipairs(list) do if not it.inSet then ticked[#ticked + 1] = it end end
  if #ticked == 0 then return end -- (#1290: set pieces alone open no window, as kept gear)
  self.advisedAsked = true
  -- #125: the items by name, count and vendor value; new #40: as a checkbox list
  -- #385: kept gear is on the list too, unticked, with its role icon and the rule
  local what = UI.SaleText(ticked)
  local rows = UI.SaleRows(list)
  for _, r in ipairs(UI.KeptGearRows()) do rows[#rows + 1] = r end
  -- #138: DingRush's own frame, never the game's shared popups
  local f = self:SalePopupOpen(rows)
  if DR.Advice then DR:Advice("sell", "sell-advised", format("Sell %s, marked as not needed", what)) end
  return f
end

DR:On("MERCHANT_SHOW", function()
  UI.advisedAsked = nil
  local s = settings()
  if s.autoSellJunk == false or (IsShiftKeyDown and IsShiftKeyDown()) then return end
  C_Timer.After(1, DR.Safe("ui advised sale", function() UI:OfferAdvisedSale() end)) -- after the greys
end)
DR:On("MERCHANT_CLOSED", function()
  UI.advisedAsked = nil
  if UI.salePop then UI:SalePopupFinish(nil, true) end -- new #40: walked away: no answer, nothing counted
end)

-- new #40: /dr sell lists the items you kept at a merchant (never offered again, or when they are asked again);
-- /dr sell reset forgets them all, so the next merchant offers them again.
function UI.SellKeptLines()
  local L = DR.Live
  local t = L and L.SellDeclines and L.SellDeclines() or {}
  local ids = {}
  for id in pairs(t) do if type(id) == "number" then ids[#ids + 1] = id end end
  table.sort(ids)
  local out = {}
  for _, id in ipairs(ids) do
    local st, r = L:SellDeclineState(id)
    local okN, name = pcall(function() return C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id) end)
    name = okN and type(name) == "string" and name or ("item " .. id)
    if st == "never" then
      out[#out + 1] = format("%s: kept 3 times, never offered again", name)
    elseif st == "held" then
      out[#out + 1] = format("%s: offered again %s", name, L.SellHeldText(r))
    else
      out[#out + 1] = format("%s: offered again at the next merchant", name)
    end
  end
  return out
end

DR.commands.sell = function(arg)
  local L = DR.Live
  if not (L and L.SellReset) then return end
  if type(arg) == "string" and arg:lower():find("^%s*reset") then
    local held, never = L:SellReset()
    local n = held + never
    pcall(UI.RepaintBags, UI)
    DR.Print(n == 0 and "sell: nothing was kept back" or
      format("sell: the %d item%s you kept are offered again at the next merchant", n, n == 1 and "" or "s"))
    return
  end
  local lines = UI.SellKeptLines()
  if #lines == 0 then DR.Print("sell: nothing kept back; the next merchant offers what DingRush marked as not needed") return end
  DR.Print("sell: what you kept at a merchant (/dr sell reset offers it all again)")
  for _, l in ipairs(lines) do DR.Print("  " .. l) end
end
-- #1021: a bag change repaints the open bags after the event, in slices; a gear scan the change needs runs as a job first
-- (the paint would run it whole: the game's worst bag event, 480 ms)
local BK = { SLICE_MS = 3, WAIT_MAX = 50 }
UI.BagsK = BK
do
  local job = { queued = false }
  UI.bagPaint = job
  local step
  local function kick(d) if not job.queued then job.queued = true; C_Timer.After(d or 0, step) end end
  local function build()
    local list = {}
    job.bank = {}
    for _, frame in ipairs(bagFrames) do
      if frame.IsShown and frame:IsShown() and frame.EnumerateValidItems then
        for _, button in frame:EnumerateValidItems() do list[#list + 1] = button end
      end
    end
    local bank = _G.BankFrame
    if bank and bank.IsShown and bank:IsShown() then
      for i = 1, _G.NUM_BANKGENERIC_SLOTS or 24 do
        local b = _G["BankFrameItem" .. i]
        if b and b.GetID then list[#list + 1] = b; job.bank[b] = true end
      end
    end
    return list
  end
  step = DR.Safe("bags repaint", function()
    job.queued = false
    local L, combat = DR.Live, InCombatLockdown and InCombatLockdown()
    if not job.list and not combat and L and L.ScanGearSliced and job.waits < BK.WAIT_MAX and L:GearStale() then
      job.waits = job.waits + 1
      if not L.gearJob then L:ScanGearSliced(GetTime()) end
      return kick(0.1)
    end
    job.list = job.list or build()
    local stopAt = debugprofilestop and debugprofilestop() + BK.SLICE_MS
    while job.i < #job.list do
      job.i = job.i + 1
      local b = job.list[job.i]
      if job.bank[b] then pcall(UI.PaintAdvice, b, -1, b:GetID()) else pcall(UI.PaintButton, b) end
      if stopAt and job.i < #job.list and debugprofilestop() >= stopAt then return kick() end
    end
    job.list = nil
  end)
  function UI.BagsRepaintSoon() -- (also when a gear scan lands with new verdicts: gear/GearScan.lua)
    job.list, job.i, job.waits = nil, 0, 0
    if C_Timer and C_Timer.After then kick() else UI:RepaintBags() end
  end
  DR:On("BAG_UPDATE_DELAYED", function() UI.BagsRepaintSoon() end)
end
-- #386: a spec swap moves the role marks: the open bags repaint once the gear is read again
for _, ev in ipairs({ "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED" }) do
  DR:On(ev, function()
    if UI.specRepaint or not (C_Timer and C_Timer.After) then return end
    UI.specRepaint = true
    C_Timer.After(0.5, DR.Safe("ui spec marks", function()
      UI.specRepaint = nil
      UI:RepaintBags()
    end))
  end)
end
DR:On("PLAYER_LOGIN", function() UI:HookBags() end)

