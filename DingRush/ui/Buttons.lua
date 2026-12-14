-- UI, part 12/12 (#153): the secure quest item, x, Hearthstone and skull buttons.
local _, DR = ...
local UI = DR.UI
local format, max = string.format, math.max
-- #153: the earlier parts' locals (UI._)
local LAYOUT, ROW_X, ROW_W, layoutY = UI._.LAYOUT, UI._.ROW_X, UI._.ROW_W, UI._.layoutY
-- Quest item button: a secure "use item" icon at the start of the Use row, parented to UIParent at an absolute
-- position (not anchored to the window). Item, icon, place and visibility change only out of combat (else on
-- PLAYER_REGEN_ENABLED). For a key: a macro with /click DingRushQuestItemButton.
local ITEM_SIZE = 14
local NEXT_X = ROW_X -- #142: the next card's rows start where the now card's do
-- a row's y and height in the layout on screen (#140: rows move when others give their slot back)
local function rowY(key)
  for _, l in ipairs(LAYOUT) do if l[1] == key then return layoutY(key), l[4] end end
  return layoutY("next"), 12
end
UI.RowY, UI.NEXT_X = rowY, NEXT_X -- #77: XPBuff.lua places its button at the start of the buff row (#143)

function UI:EnsureItemButton()
  if self.itemButton then return self.itemButton end
  if InCombatLockdown and InCombatLockdown() then return nil end
  local b = CreateFrame("Button", "DingRushQuestItemButton", UIParent, "SecureActionButtonTemplate")
  b:SetSize(ITEM_SIZE, ITEM_SIZE)
  b:SetFrameStrata("MEDIUM")
  if b.RegisterForClicks then b:RegisterForClicks("AnyUp", "AnyDown") end
  b:SetAttribute("type", "item")
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints(b)
  b:SetScript("PostClick", function(_, _, down)
    if down then return end
    local id = UI.itemShown and UI.itemShown.id
    if DR.RecUI then DR:RecUI("quest-item", id) end
    if DR.Place and DR.Place.Used then DR.Place.Used(id) end -- #740: an advance right after learns the place
  end)
  b:SetScript("OnEnter", function(self)
    if not GameTooltip or not UI.itemShown then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    if UI.itemShown.link and GameTooltip.SetHyperlink then GameTooltip:SetHyperlink(UI.itemShown.link)
    else GameTooltip:SetText("Use: " .. tostring(UI.itemShown.name)) end
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  b:Hide()
  self.itemButton = b
  return b
end

-- Point the button at item (or hide it); its row's text moves right to make room. hearthRow: "next", "tip" or false,
-- the row the Hearthstone button starts. buffRow: XPBuff.lua's button starts the NOW card's buff row (#143).
-- itemRow: the quest item's row, "next" (the Use row) or "buff" (a route BUFF step).
function UI:SetQuestItem(item, hearthRow, buffRow, itemRow)
  self.wantItem = item or false
  self.wantHearth = hearthRow or false
  self.itemRow = itemRow == "buff" and "buff" or "next"
  local f = self.frame
  for _, key in ipairs({ "next", "buff" }) do
    local row = self.rows and self.rows[key]
    if row then
      local icon = (item and self.itemRow == key) or (key == "next" and hearthRow == "next") or (key == "buff" and buffRow)
      local off = icon and (ITEM_SIZE + 4) or 0
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", f, "TOPLEFT", NEXT_X + off, (rowY(key)))
      row:SetWidth(ROW_W - off)
      if self.rowW then self.rowW[key] = ROW_W - off end
    end
  end
  local tip = self.rows and self.rows.tip
  if tip then
    local off, y = hearthRow == "tip" and (ITEM_SIZE + 4) or 0, rowY("tip")
    tip:ClearAllPoints()
    tip:SetPoint("TOPLEFT", f, "TOPLEFT", NEXT_X + off, y)
    tip:SetWidth(ROW_W - off)
    if self.rowW then self.rowW.tip = ROW_W - off end
    local tb = self.tipButton
    if tb then
      tb:ClearAllPoints()
      tb:SetPoint("TOPLEFT", f, "TOPLEFT", NEXT_X + off, y)
      tb:SetWidth(ROW_W - off)
    end
  end
  self:ApplyQuestItem()
end

-- #70: show the LFG button with a group offer; the tip row (text and click area) leaves it room.
UI.LFG_W = 34
function UI:ApplyLFG(on)
  local b = self.lfgButton
  if not b then return end
  b:SetShown(on and true or false)
  if not on or not self.rowW then return end
  local w = (self.rowW.tip or ROW_W) - UI.LFG_W
  self.rowW.tip = w
  if self.rows and self.rows.tip then self.rows.tip:SetWidth(w) end
  if self.tipButton then self.tipButton:SetWidth(w) end
end

-- new #106: the x button of a refusable offer (the tip row leaves it room), and what it and the next button do.
UI.TIPX_W = 14
function UI:ApplyTipX(on)
  local b = self.tipXButton
  if not b then return end
  b:SetShown(on and true or false)
  if not on or not self.rowW then return end
  local w = (self.rowW.tip or ROW_W) - UI.TIPX_W
  self.rowW.tip = w
  if self.rows and self.rows.tip then self.rows.tip:SetWidth(w) end
  if self.tipButton then self.tipButton:SetWidth(w) end
end

-- The x: block the offer in the tip row for this character. Returns the key, or nil with no offer shown.
function UI:BlockOffer()
  local key = UI.offerKey
  if not key or not DR.AdviceBlock then return nil end
  if DR.RecUI then DR:RecUI("offer-x", key) end
  DR:AdviceBlock(key, UI.offerKind)
  return key
end

-- new #106: the key of what the NOW card shows, for the X: an errand ("step:errand:<key>"), the step's quest
-- ("step:q:<id>", Router:Deferred leaves it out of every plan), or a grind of the plan ("step:grind:<map>:<level>").
function UI.StepKey(Nav)
  local n = Nav or DR.Nav
  if not n then return nil end
  local okS, s = pcall(function() return n.Current and n:Current() end)
  s = okS and type(s) == "table" and s or nil
  local okE, e = pcall(function() return UI.Errand and UI.Errand(n, s) end)
  if okE and type(e) == "table" then
    local k = e.wkey or e.key
    if type(k) == "string" and k ~= "" then return "step:errand:" .. k, "errand" end
  end
  if s and tonumber(s.q) then return "step:q:" .. tonumber(s.q), s.type and s.type:lower() or "quest" end
  if s and type(s.mkey) == "string" and s.mkey ~= "" then return "step:" .. s.mkey, "move" end -- new #86: a move (Moves.lua)
  if s and s.type == "GRIND" then return "step:grind:" .. tostring(s.map) .. ":" .. tostring(s.untilLevel), "grind" end
  return nil
end

-- The NOW card's X: take that step out of the plan for good (this character). Returns the key, or nil.
function UI:BlockStep()
  local key, kind = UI.StepKey(DR.Nav)
  if not key or not DR.AdviceBlock then return nil end
  if DR.RecUI then DR:RecUI("step-x", key) end
  DR:AdviceBlock(key, kind)
  if DR.Replan and DR.Replan.LiveWant then pcall(DR.Replan.LiveWant, DR.Replan, "taken out", true) end
  return key
end

-- Next (the window's next button): put the offer in the tip row off for now (DR.ADVICE_SKIP_SEC).
function UI:SkipOffer()
  local key = UI.offerKey
  if not key or not DR.AdviceSkip then return nil end
  DR:AdviceSkip(key)
  return key
end

function UI.OfferMenuEntries()
  if not UI.offerKey then return nil end
  return {
    { title = true, text = "This offer" },
    { key = "skip", text = "Not now (next: put it off)", func = function() UI:SkipOffer() UI:Refresh() end },
    { key = "x", text = "Don't offer this again", func = function() UI:BlockOffer() UI:Refresh() end },
  }
end

function UI:ApplyQuestItem()
  self:ApplyHearth() -- the Hearthstone button follows the same rules (and the window)
  if self.ApplyRadarSkull then self:ApplyRadarSkull() end -- #156: so does the radar's skull button
  if self.BigItemApply then self:BigItemApply() end -- #740: and the big quest item button
  if InCombatLockdown and InCombatLockdown() then
    self.itemPending = true
    return
  end
  self.itemPending = nil
  local item = self.wantItem
  local f = self.frame
  local show = item and f and f:IsShown()
  local b = show and self:EnsureItemButton() or self.itemButton
  if not b then return end
  if not show then
    if b:IsShown() then b:Hide() end
    self.itemShown, self.itemKey = nil, nil
    return
  end
  local left, top = f:GetLeft(), f:GetTop()
  local y = rowY(self.itemRow or "next") -- #143: a route BUFF step's item sits on the NOW card's buff row
  local key = format("%s|%s|%s|%s", tostring(item.link or item.name), tostring(left), tostring(top), tostring(y))
  if key == self.itemKey then return end
  self.itemKey, self.itemShown = key, item
  b:SetAttribute("item", item.link or item.name)
  b.icon:SetTexture(item.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
  if left and top then
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left + NEXT_X, top + y + 1)
  end
  b:Show()
end

-- Hearthstone button: the same secure item button (item:6948) at the start of the Use row ("Use Hearthstone to
-- Darkshire", a ready HEARTH step), or of the tip row when a quest item has the Use row. Changed only out of combat.
-- For a key: a macro with /click DingRushHearthButton.
local HEARTHSTONE_ITEM = 6948
local HEARTH_ICON = "Interface\\Icons\\INV_Misc_Rune_01"

function UI:EnsureHearthButton()
  if self.hearthButton then return self.hearthButton end
  if InCombatLockdown and InCombatLockdown() then return nil end
  local b = CreateFrame("Button", "DingRushHearthButton", UIParent, "SecureActionButtonTemplate")
  b:SetSize(ITEM_SIZE, ITEM_SIZE)
  b:SetFrameStrata("MEDIUM")
  local f = self.frame
  if f and f.GetFrameLevel and b.SetFrameLevel then b:SetFrameLevel((f:GetFrameLevel() or 1) + 5) end
  if b.RegisterForClicks then b:RegisterForClicks("AnyUp", "AnyDown") end
  b:SetAttribute("type", "item")
  b:SetAttribute("item", "item:" .. HEARTHSTONE_ITEM)
  b:SetScript("PostClick", function(_, _, down) if not down and DR.RecUI then DR:RecUI("hearth-button") end end)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints(b)
  local icon = (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(HEARTHSTONE_ITEM))
    or (GetItemIcon and GetItemIcon(HEARTHSTONE_ITEM))
  b.icon:SetTexture(icon or HEARTH_ICON)
  b:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    if GameTooltip.SetItemByID then GameTooltip:SetItemByID(HEARTHSTONE_ITEM)
    else GameTooltip:SetText("Hearthstone") end
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  b:Hide()
  self.hearthButton = b
  return b
end

function UI:ApplyHearth()
  if InCombatLockdown and InCombatLockdown() then
    self.hearthPending = true
    return
  end
  self.hearthPending = nil
  local rowKey = self.wantHearth
  local f = self.frame
  local show = rowKey and f and f:IsShown()
  local b = show and self:EnsureHearthButton() or self.hearthButton
  if not b then return end
  if not show then
    if b:IsShown() then b:Hide() end
    self.hearthKey = nil
    return
  end
  local left, top = f:GetLeft(), f:GetTop()
  local key = format("%s|%s|%s|%s", tostring(rowKey), tostring(left), tostring(top), tostring((rowY(rowKey))))
  if key == self.hearthKey then return end
  self.hearthKey = key
  if left and top then
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left + NEXT_X, top + rowY(rowKey) + 1)
  end
  b:Show()
end

DR:On("PLAYER_REGEN_ENABLED", function()
  if UI.itemPending or UI.hearthPending then UI:ApplyQuestItem() end
end)

-- #156: the radar's skull button at the end of the NOW card's "Seen: <name>" title. SetRaidTarget is protected on
-- Forever (from an event or a tick the game blocks the addon), so only your click marks: a secure macro button
-- (Radar.SkullMacro), changed only out of combat. Off: /dr radar skull off. Key: /click DingRushRadarSkullButton.
UI.SKULL_SIZE = 16
UI.SKULL_ICON = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8"

function UI:EnsureRadarSkullButton()
  if self.skullButton then return self.skullButton end
  if InCombatLockdown and InCombatLockdown() then return nil end
  local b = CreateFrame("Button", "DingRushRadarSkullButton", UIParent, "SecureActionButtonTemplate")
  b:SetSize(UI.SKULL_SIZE, UI.SKULL_SIZE)
  b:SetFrameStrata("MEDIUM")
  local f = self.frame
  if f and f.GetFrameLevel and b.SetFrameLevel then b:SetFrameLevel((f:GetFrameLevel() or 1) + 5) end
  if b.RegisterForClicks then b:RegisterForClicks("AnyUp", "AnyDown") end
  b:SetAttribute("type", "macro")
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints(b)
  b.icon:SetTexture(UI.SKULL_ICON)
  b:SetScript("PostClick", function(_, _, down)
    if not down and DR.RecUI then DR:RecUI("radar-skull", UI.skullShown and UI.skullShown.name) end
  end)
  b:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    local name = UI.skullShown and UI.skullShown.name or "it"
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Skull on " .. tostring(name))
    GameTooltip:AddLine("Click: target " .. tostring(name) .. " and put the skull on it, when it's in range.", 1, 1, 1, true)
    GameTooltip:AddLine("The game lets only your click mark a mob, so the radar doesn't do it by itself.", 0.7, 0.7, 0.7, true)
    GameTooltip:AddLine("Not in range: your target is cleared and nothing is marked.", 0.7, 0.7, 0.7, true)
    GameTooltip:AddLine("/dr radar skull off hides this button.", 0.55, 0.75, 1, true)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  b:Hide()
  self.skullButton = b
  return b
end

-- The title row leaves the button its room (a font string: any time), then the button follows.
function UI:SetRadarSkull(want)
  self.wantSkull = type(want) == "table" and want.name and want or false
  local f, fs = self.frame, self.rows and self.rows.title
  local L = self.layout or UI.LAYOUT_FULL
  local r = L and L.rows and L.rows.title
  if f and fs and r then
    local w = self.wantSkull and max(1, r.w - UI.SKULL_SIZE - 4) or r.w
    fs:SetWidth(w)
    if self.rowW then self.rowW.title = w end
  end
  self:ApplyRadarSkull()
end

function UI:ApplyRadarSkull()
  if InCombatLockdown and InCombatLockdown() then
    self.skullPending = true
    return
  end
  self.skullPending = nil
  local want = self.wantSkull
  local f = self.frame
  local show = want and f and f:IsShown()
  local b = show and self:EnsureRadarSkullButton() or self.skullButton
  if not b then return end
  if not show then
    if b:IsShown() then b:Hide() end
    self.skullShown, self.skullKey = nil, nil
    return
  end
  local L = self.layout or UI.LAYOUT_FULL
  local r = L and L.rows and L.rows.title
  local left, top = f:GetLeft(), f:GetTop()
  local x, y = r and (r.x + r.w - UI.SKULL_SIZE) or (ROW_X + ROW_W - UI.SKULL_SIZE), r and r.y or rowY("title")
  local key = format("%s|%s|%s|%s|%s", tostring(want.name), tostring(left), tostring(top), tostring(x), tostring(y))
  if key == self.skullKey and b:IsShown() then self.skullShown = want return end
  self.skullKey, self.skullShown = key, want
  local R = DR.Live and DR.Live.Radar
  b:SetAttribute("macrotext", R and R.SkullMacro and R.SkullMacro(want.name) or ("/targetexact " .. tostring(want.name)))
  if left and top then
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left + x, top + y)
  end
  b:Show()
end

DR:On("PLAYER_REGEN_ENABLED", function()
  if UI.skullPending then UI:ApplyRadarSkull() end
end)
