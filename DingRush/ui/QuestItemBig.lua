-- UI (#740): the big quest-item button: a secure "use item" icon with its count, cooldown and "Use: <name> at <place>".
-- Shown at a use place, NPC or object (#1295), for a NOW or fought use with no place, where a buff item's mobs are (#883),
-- with what it takes in your bags (#1326), in its quest's dungeon (#1327); the step window closed too. Shift-drag moves it.
local _, DR = ...
local UI = DR.UI
local format, tostring, ipairs, type, tonumber = string.format, tostring, ipairs, type, tonumber
local K = { SIZE = 60, NEAR_YD = 40, SHOW_YD = 60 }
UI.BigItemK = K
local NAME = "DingRushBigItemButton"
local DEFAULT_POS = { "CENTER", "CENTER", 0, -180 }

local function settings() return DR.U.settings() end
local function count(id)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  local ok, n = pcall(f or function() return 0 end, id)
  return ok and tonumber(n) or 0
end
local function iconOf(id)
  local f = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
  return f and f(id) or "Interface\\Icons\\INV_Misc_QuestionMark"
end

-- A quest whose open objectives Live read and found none is done: its item is no longer needed.
local function questDone(q)
  local open = DR.Live and DR.Live.logOpen and DR.Live.logOpen[q]
  return type(open) == "table" and #open == 0
end

-- The use action to show: one ready in your bags (#1326), else the NOW step's or the fought quest's with no known place,
-- else the nearest within SHOW_YD of its use place (#740, #1344), else what the map or dungeon you are in asks for
-- (#883, #1327), else a voodoo doll ready to combine (#1457). -> a or nil
local function hereUse(step)
  local A = DR.Actions
  return A.SpotUse and A.SpotUse(K.SHOW_YD, nil, step) or (A.DropUse and A.DropUse())
    or (A.DungeonUse and A.DungeonUse()) or (A.FreeUse and A.FreeUse()) or nil
end
function UI.BigItemPick(step)
  local A = DR.Actions
  if not A then return nil end
  local ready = A.ReadyUse and A.ReadyUse()
  if ready then return ready end
  local cands = {}
  if type(step) == "table" and step.q and step.type == "COMPLETE" then cands[1] = { q = step.q, step = step } end
  local act = DR.Live and DR.Live.objActive
  if act and act.q and not (cands[1] and cands[1].q == act.q) then cands[#cands + 1] = { q = act.q } end
  for _, c in ipairs(cands) do
    if not questDone(c.q) then
      for _, a in ipairs(A.ForQuest(c.q, c.step)) do
        if a.kind == "use" and a.item and not a.place and count(a.item) > 0 and not A.Done(a) then return a end
      end
    end
  end
  return hereUse(step)
end

-- "Use: Tallstrider Call at Riverglades" (the place's words when the action has one).
function UI.BigItemLabel(a)
  local nm = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(a.item)) or "the quest item"
  local at = a.place and a.where and a.where ~= "place not known" and a.where or nil
  return at and format("Use: %s at %s", nm, at) or ("Use: " .. nm)
end

local function near(a)
  local A = DR.Actions
  local d = a and A and A.UseDist and A.UseDist(a)
  return d ~= nil and d <= K.NEAR_YD
end

local function savePos(b)
  local p, _, rp, x, y = b:GetPoint()
  settings().bigItemPos = { p, rp, x, y }
end
local function place(b)
  local pos = type(settings().bigItemPos) == "table" and settings().bigItemPos or DEFAULT_POS
  b:ClearAllPoints()
  b:SetPoint(pos[1] or "CENTER", UIParent, pos[2] or "CENTER", tonumber(pos[3]) or 0, tonumber(pos[4]) or 0)
end

-- Made at load (a secure frame can't be made in combat); hidden until a use action wants it.
local function create()
  local b = CreateFrame("Button", NAME, UIParent, "SecureActionButtonTemplate")
  b:SetSize(K.SIZE, K.SIZE)
  b:SetFrameStrata("MEDIUM")
  if b.RegisterForClicks then b:RegisterForClicks("AnyUp", "AnyDown") end
  b:SetAttribute("type", "item")
  b:SetMovable(true)
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnDragStart", function(self) if IsShiftKeyDown() and not InCombatLockdown() then self:StartMoving() end end)
  b:SetScript("OnDragStop", function(self) if not InCombatLockdown() then self:StopMovingOrSizing(); savePos(self) end end)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints(b)
  b.glow = b:CreateTexture(nil, "OVERLAY")
  b.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
  b.glow:SetBlendMode("ADD")
  b.glow:SetPoint("CENTER", b, "CENTER", 0, 0)
  b.glow:SetSize(K.SIZE * 1.9, K.SIZE * 1.9)
  b.glow:Hide()
  local ag = b.glow.CreateAnimationGroup and b.glow:CreateAnimationGroup()
  b.pulse = ag or false
  if ag then
    local an = ag:CreateAnimation("Alpha")
    if an then an:SetFromAlpha(1); an:SetToAlpha(0.3); an:SetDuration(0.6) end
    ag:SetLooping("BOUNCE")
  end
  b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalLarge")
  b.count:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -3, 3)
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  b.label:SetPoint("TOP", b, "BOTTOM", 0, -4)
  b.cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
  if b.cd then b.cd:SetAllPoints(b) end
  b:SetScript("PostClick", function(_, _, down)
    if down then return end
    if DR.RecUI then DR:RecUI("big-item", UI.bigItem) end
    if DR.Place and DR.Place.Used then DR.Place.Used(UI.bigItem) end
  end)
  b:SetScript("OnEnter", function(self)
    if not (GameTooltip and UI.bigItem) then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    if GameTooltip.SetItemByID then GameTooltip:SetItemByID(UI.bigItem) end
    GameTooltip:AddLine("Shift-drag to move", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  if InCombatLockdown() then UI.bigPending = true else b:Hide() end
  UI.bigButton = b
  return b
end
create()

-- Count, cooldown, label and glow are plain regions: they follow at once, in combat too.
local function drawPlain(b, a)
  local n = count(a.item)
  if n ~= UI.bigCount then UI.bigCount = n; b.count:SetText(n > 1 and tostring(n) or "") end
  if a ~= UI.bigDrawn then UI.bigDrawn = a; b.label:SetText(UI.BigItemLabel(a)) end -- ForQuest's memo keeps a
  local cdf = C_Container and C_Container.GetItemCooldown or GetItemCooldown
  local start, dur = 0, 0
  if cdf then start, dur = cdf(a.item) end
  if b.cd and b.cd.SetCooldown then b.cd:SetCooldown(tonumber(start) or 0, tonumber(dur) or 0) end
  local on = near(a)
  if on ~= UI.bigGlow then
    UI.bigGlow = on
    if on then b.glow:Show(); if b.pulse then b.pulse:Play() end
    else b.glow:Hide(); if b.pulse then b.pulse:Stop() end end
  end
end

-- Show, hide or repoint the button for UI.bigWant; in combat only the plain regions change, the rest waits for
-- PLAYER_REGEN_ENABLED.
function UI:BigItemApply()
  local b = self.bigButton
  if not b then return end
  local s = settings()
  local a = self.bigWant
  if not a or s.bigItemOff then a = nil end
  if InCombatLockdown() then
    self.bigPending = true
    if a and a.item == self.bigItem then drawPlain(b, a) end
    return
  end
  self.bigPending = nil
  if not self.bigPlaced then place(b); self.bigPlaced = true end
  if self.bigKeyWant ~= nil then self:BigItemBind() end
  if not a then
    if b:IsShown() then b:Hide() end
    self.bigItem = nil
    return
  end
  if a.item ~= self.bigItem then
    b:SetAttribute("item", "item:" .. a.item)
    b.icon:SetTexture(iconOf(a.item))
    self.bigItem = a.item
  end
  drawPlain(b, a)
  if not b:IsShown() then b:Show() end
end

-- From the window's refresh: the NOW step's use action, then apply.
function UI:BigItemUpdate()
  local N = DR.Nav
  local ok, step = pcall(function() return N and N.Current and N:Current() end)
  local okA, a = pcall(UI.BigItemPick, ok and step or nil)
  self.bigWant = okA and a or false
  self:BigItemApply()
end

-- The optional key: an override binding that clicks the button (protected: out of combat only).
function UI:BigItemBind()
  local b = self.bigButton
  if not b then return end
  if InCombatLockdown() then self.bigPending = true; self.bigKeyWant = true return end
  self.bigKeyWant = nil
  if ClearOverrideBindings then ClearOverrideBindings(b) end
  local key = settings().bigItemKey
  if type(key) == "string" and key ~= "" and SetOverrideBindingClick then
    SetOverrideBindingClick(b, true, key, NAME, "LeftButton")
  end
end

DR:On("PLAYER_LOGIN", function()
  UI.bigPlaced = nil
  UI.bigKeyWant = true
  UI:BigItemApply()
end)
DR:On("PLAYER_REGEN_ENABLED", function() if UI.bigPending then UI:BigItemApply() end end)
DR:On("BAG_UPDATE_DELAYED", function() if UI.bigWant then UI:BigItemUpdate() end end)
-- #740, #741: walking into or out of range of a use place shows or hides the buttons: checked each second; #883: so
-- does entering a drop quest's mob map and its buff coming or going.
local lastNear = false
local function nearTick()
  local A, N = DR.Actions, DR.Nav
  if not (A and A.NearUse and A.UseQuests) or InCombatLockdown() then return end
  local f = UI.frame
  if f and not f:IsShown() then return UI:BigItemUpdate() end -- #1327: a closed window has no refresh to do it
  local a = false
  if A.UseQuests() > 0 or A.AnyPlace() then
    local ok, s = false, nil
    if N and N.Current then ok, s = pcall(N.Current, N) end
    a = (A.ReadyUse and A.ReadyUse()) or hereUse(ok and s or nil) or false
  end
  if a ~= lastNear then
    lastNear = a
    if UI.Refresh then UI:Refresh() end
  end
end
if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(1, DR.Safe("big item near", nearTick)) end

DR:On("BAG_UPDATE_COOLDOWN", function()
  local b, a = UI.bigButton, UI.bigWant
  if b and a and a.item == UI.bigItem then drawPlain(b, a) end
end)

-- /dr useitem [on|off|reset|key <KEY>|key off]
local function cmd(rest)
  local s = settings()
  local w, arg = tostring(rest or ""):match("^%s*(%S*)%s*(%S*)")
  w = w:lower()
  if w == "off" or w == "on" then
    s.bigItemOff = w == "off" or nil
    DR.Print("Quest item button " .. (s.bigItemOff and "off" or "on"))
  elseif w == "reset" then
    s.bigItemPos, UI.bigPlaced = nil, nil
    DR.Print("Quest item button: back to its place")
  elseif w == "key" then
    s.bigItemKey = (arg ~= "" and arg:lower() ~= "off") and arg:upper() or nil
    UI.bigKeyWant = true
    DR.Print("Use quest item key: " .. (s.bigItemKey or "none"))
  else
    DR.Print(format("/dr useitem on|off|reset|key <KEY>|key off (now %s, key %s)", s.bigItemOff and "off" or "on",
      tostring(s.bigItemKey or "none")))
    return
  end
  UI:BigItemApply()
end
if DR.commands then DR.commands.useitem = cmd end
if type(DR.COMMAND_HELP) == "table" then DR.COMMAND_HELP.useitem = "[on | off | reset | key <KEY> | key off] - the big quest item button" end
