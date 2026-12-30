-- DingRush quest-item marks (#53): a purple "!" in the top-right corner of every bag and merchant slot whose item a
-- quest needs, and a purple "Quest item: <quest>" line on its tooltip. A quest item is never sold or mailed; /dr selftest (#98) is here
-- too.

local _, DR = ...
local Marks = {}
DR.Marks = Marks

local format, lower, pairs, ipairs, type, tonumber, tostring, pcall = string.format, string.lower, pairs, ipairs, type, tonumber, tostring, pcall
local concat = table.concat

local REBUILD_MIN = 0.5            -- s between rebuilds of the set
local REPAINT_DELAY = 0.3          -- s after an event before the open windows are repainted
local MARK_FONT_SIZE = 16
local COLOR = { 0.69, 0.30, 1.0 }  -- #B04DFF

local function okv(v) return v ~= nil and not (issecretvalue and issecretvalue(v)) end
local function now() return GetTime and GetTime() or 0 end

local function qdb(db, id, field)
  local D = DR.Data.DB(db)
  if not (D and D.Get and id) then return nil end
  local ok, v = pcall(D.Get, id, field)
  if ok then return v end
  return nil
end

local function idOf(link)
  return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
end
local function nameOfLink(link)
  return type(link) == "string" and link:match("%[(.-)%]") or nil
end

local function classOf(id)
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not (f and id) then return nil end
  local ok, _, _, _, _, _, classID = pcall(f, id)
  return ok and classID or nil
end

-- A key or tool bound to a quest is a quest item too, whatever its class (#1341).
local function questBound(id)
  local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not (f and id) then return false end
  local ok, bind = pcall(function() return (select(14, f(id))) end)
  return ok and bind == 4
end

local function itemName(id)
  if not id then return nil end
  local f = C_Item and C_Item.GetItemNameByID
  if f then
    local ok, n = pcall(f, id)
    if ok and type(n) == "string" and n ~= "" then return n end
  end
  f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if f then
    local ok, n = pcall(f, id)
    if ok and type(n) == "string" and n ~= "" then return n end
  end
  return nil
end

local function bagInfo(bag, slot)
  local f = C_Container and C_Container.GetContainerItemInfo
  if not f then return nil end
  local ok, info = pcall(f, bag, slot)
  return ok and type(info) == "table" and info.itemID and info or nil
end

-- isQuestItem, questID, isActive for a bag slot (Mainline gives a table, Classic three values).
local function slotQuestInfo(bag, slot)
  local f = (C_Container and C_Container.GetContainerItemQuestInfo) or GetContainerItemQuestInfo
  if not (f and bag and slot) then return nil end
  local ok, a, b, c = pcall(f, bag, slot)
  if not ok then return nil end
  local isQuest, q, active
  if type(a) == "table" then isQuest, q, active = a.isQuestItem, a.questID, a.isActive
  else isQuest, q, active = a, b, c end
  -- Forever returns questID 0 (and may set isQuestItem) for ordinary items: 0 is truthy in
  -- Lua, so only a positive quest id counts, and isQuestItem only with a real quest behind it.
  q = tonumber(DR.Plain(q))
  if not q or q <= 0 then q = nil end
  isQuest = (DR.Plain(isQuest) == true) and q ~= nil or nil
  return isQuest, q, DR.Plain(active)
end

local function questTitle(q, logTitles)
  if not q then return nil end
  local t = logTitles and logTitles[q]
  if t then return t end
  local f = C_QuestLog and C_QuestLog.GetTitleForQuestID
  if f then
    local ok, v = pcall(f, q)
    if ok and type(v) == "string" and v ~= "" then return v end
  end
  local n = qdb("QuestDB", q, "name")
  if type(n) == "string" then return n end
  return "quest " .. tostring(q)
end

Marks.QuestTitle = questTitle

local function questDone(q)
  local f = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted
  if not (f and q) then return false end
  local ok, v = pcall(f, q)
  return ok and v == true
end

-- "Bronze Tube: 0/1" (Classic) or "0/1 Bronze Tube" (Mainline) -> "Bronze Tube"
function Marks.ObjectiveItemName(text)
  if type(text) ~= "string" then return nil end
  local n = text:match("^(.-):%s*%d+%s*/%s*%d+") or text:match("^%d+%s*/%s*%d+%s+(.+)$")
  if not n then return nil end
  n = n:gsub("%s*%(.-%)%s*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
  return n ~= "" and n or nil
end

-- set = {ids = {[itemID] = entry}, names = {[lower name] = entry}}; entry = {quests = {labels}, has = {}}, rebuilt lazily at
-- most every REBUILD_MIN s once dirty. Sources: the log's item objectives (done or not), QuestieDB's items, the bags' quest
-- items ("starts <quest>"), the route's items from the current step on, the chain's mats, QuestieDB's startQuest (Marks:AnyItem).
local function newSet() return { ids = {}, names = {} } end

-- q, kind (#1340): the label's quest and how the item serves it ("start" | "need"), for DR.QuestInfo
local function addLabel(e, label, q, kind)
  if q then e.ids = e.ids or {}; e.ids[q] = e.ids[q] or kind or "need" end
  if not label or e.has[label] then return end
  e.has[label] = true
  e.quests[#e.quests + 1] = label
end

local function add(set, id, name, label, q, kind)
  id = tonumber(id)
  local e = (id and set.ids[id]) or (name and set.names[lower(name)])
  if not e then e = { quests = {}, has = {} } end
  if id then set.ids[id] = e end
  name = name or (id and itemName(id))
  if name then set.names[lower(name)] = set.names[lower(name)] or e end
  addLabel(e, label, q, kind)
  return e
end

local function idList(v)
  local out = {}
  if tonumber(v) then out[1] = tonumber(v)
  elseif type(v) == "table" then
    for _, x in pairs(v) do
      if tonumber(x) then out[#out + 1] = tonumber(x)
      elseif type(x) == "table" and tonumber(x[1]) then out[#out + 1] = tonumber(x[1]) end
    end
  end
  return out
end

-- Quest q's items from QuestieDB: objectives[3] item ids, requiredSourceItems, sourceItemId.
local function questieItems(q)
  local out = {}
  local objs = qdb("QuestDB", q, "objectives")
  if type(objs) == "table" and type(objs[3]) == "table" then
    for _, e in pairs(objs[3]) do
      if type(e) == "table" and tonumber(e[1]) then out[#out + 1] = tonumber(e[1]) end
    end
  end
  for _, id in ipairs(idList(qdb("QuestDB", q, "requiredSourceItems"))) do out[#out + 1] = id end
  for _, id in ipairs(idList(qdb("QuestDB", q, "sourceItemId"))) do out[#out + 1] = id end
  return out
end

local function addLog(set, logTitles)
  local Q = C_QuestLog
  if not (Q and Q.GetInfo) then return end
  local infos = DR.QuestLogInfos() -- #186
  local special = GetQuestLogSpecialItemInfo or (Q and Q.GetQuestLogSpecialItemInfo)
  for i = 1, infos.n do
    local info = infos[i]
    local q = type(info) == "table" and not info.isHeader and info.questID
    if q then
      local title = (type(info.title) == "string" and info.title ~= "" and info.title) or questTitle(q)
      logTitles[q] = title
      if Q.GetQuestObjectives then
        local okO, objs = pcall(Q.GetQuestObjectives, q)
        for _, o in ipairs(okO and type(objs) == "table" and objs or {}) do
          if type(o) == "table" and o.type == "item" then
            local name = Marks.ObjectiveItemName(o.text)
            if name then add(set, nil, name, title, q) end
          end
        end
      end
      for _, id in ipairs(questieItems(q)) do add(set, id, nil, title, q) end
      if special then
        local idx = Q.GetLogIndexForQuestID and Q.GetLogIndexForQuestID(q) or i
        local okS, link = pcall(special, idx)
        local id = okS and idOf(link)
        if id then add(set, id, nameOfLink(link), title, q) end
      end
    end
  end
end

local function addBags(set, logTitles)
  local last = (NUM_BAG_SLOTS or 4) + ((NUM_REAGENTBAG_SLOTS or 0) > 0 and 1 or 0)
  for _, it in ipairs(DR.Bags(last)) do -- #186: the bags snapshot
    local bag, slot, info = it.bag, it.slot, it.info
    if info.itemID then
      local id = info.itemID
      local name = info.itemName or nameOfLink(info.hyperlink)
      local isQuest, q, active = slotQuestInfo(bag, slot)
      if q and active == false then
        add(set, id, name, "starts " .. questTitle(q, logTitles), q, "start")
      elseif q then
        add(set, id, name, questTitle(q, logTitles), q)
      elseif isQuest or classOf(id) == 12 then
        local e = set.ids[id] or add(set, id, name, nil)
        local sq = tonumber(qdb("ItemDB", id, "startQuest")); if sq and sq <= 0 then sq = nil end
        if sq and not questDone(sq) and not logTitles[sq] then addLabel(e, "starts " .. questTitle(sq, logTitles), sq, "start") end
      end
    end
  end
end

-- Route items from the current step on, for quests not done yet.
local function addRoute(set, logTitles)
  local N = DR.Nav
  if not (N and type(N.steps) == "table" and N.Current) then return end
  local okC, _, cur = pcall(N.Current, N)
  cur = okC and tonumber(cur) or 1
  local quests = N.route and type(N.route.quests) == "table" and N.route.quests or {}
  local seenQ = {}
  for i = cur, #N.steps do
    local s = N.steps[i]
    local q = type(s) == "table" and tonumber(s.q)
    if q and not questDone(q) then
      local title = logTitles[q] or s.name or questTitle(q, logTitles)
      if s.type == "COMPLETE" and type(s.items) == "table" then
        for _, id in ipairs(idList(s.items)) do add(set, id, nil, title, q) end
      elseif s.type == "BUY" and tonumber(s.item) then
        add(set, tonumber(s.item), nil, title, q)
      end
      if not seenQ[q] then
        seenQ[q] = true
        local rq = quests[q]
        for _, o in ipairs(type(rq) == "table" and type(rq.obj) == "table" and rq.obj or {}) do
          if type(o) == "table" and tonumber(o.item) then add(set, tonumber(o.item), nil, title, q) end
        end
      end
    end
  end
end

-- new #29: the mats an open quest's chain uses (Silver Ore for its Silver Bar: DR.Chain.Reagents)
local function addChain(set)
  local C = DR.Chain
  if not (C and C.Reagents) then return end
  for id, label in pairs(C.Reagents()) do add(set, id, nil, label).mat = true end
end

function Marks:Rebuild()
  local set, logTitles = newSet(), {}
  local ok, err = pcall(addLog, set, logTitles)
  if not ok then DR:Error("marks log", err) end
  ok, err = pcall(addBags, set, logTitles)
  if not ok then DR:Error("marks bags", err) end
  ok, err = pcall(addRoute, set, logTitles)
  if not ok then DR:Error("marks route", err) end
  ok, err = pcall(addChain, set)
  if not ok then DR:Error("marks chain", err) end
  self.set, self.logTitles, self.builtT, self.dirty = set, logTitles, now(), false
  self.anyCache = {}
  DR.QuestInfo.Forget()
  return set
end

function Marks:Set()
  if not self.set or (self.dirty and now() - (self.builtT or -1e9) >= REBUILD_MIN) then self:Rebuild() end
  return self.set
end

-- Any item (vendor, link): a quest-class item or a quest-starter by QuestieDB, cached per id.
local GENERIC = { quests = {}, has = {} }
function Marks:AnyItem(id)
  if not id then return nil end
  self.anyCache = self.anyCache or {}
  local c = self.anyCache[id]
  if c ~= nil then return c or nil end
  local e
  local sq = tonumber(qdb("ItemDB", id, "startQuest")); if sq and sq <= 0 then sq = nil end
  if sq and not questDone(sq) then
    e = { quests = {}, has = {} }
    local inLog = self.logTitles and self.logTitles[sq]
    addLabel(e, inLog or ("starts " .. questTitle(sq, self.logTitles)), sq, "start")
  elseif classOf(id) == 12 or questBound(id) then
    e = GENERIC
  end
  self.anyCache[id] = e or false
  return e
end

-- entry or nil for an item; bag/slot (optional) add the slot's own quest info.
function Marks:Lookup(id, name, bag, slot)
  id = tonumber(id)
  local set = self:Set()
  local e = (id and set.ids[id]) or (type(name) == "string" and set.names[lower(name)])
  if e then return e end
  if bag and slot then
    local isQuest, q, active = slotQuestInfo(bag, slot)
    if q then
      local t = { quests = {}, has = {} }
      addLabel(t, (active == false and "starts " or "") .. questTitle(q, self.logTitles), q, active == false and "start" or nil)
      return t
    end
    if isQuest then return GENERIC end
  end
  return self:AnyItem(id)
end

function Marks:IsQuestSlot(bag, slot, info)
  info = info or bagInfo(bag, slot)
  if not info then return false end
  local ok, e = pcall(self.Lookup, self, info.itemID, info.itemName or nameOfLink(info.hyperlink), bag, slot)
  return ok and e ~= nil
end

function Marks:Text(e)
  if not e then return nil end
  if #e.quests == 0 then return "Quest item" end
  return "Quest item: " .. concat(e.quests, ", ")
end

function Marks:Dirty()
  self.dirty = true
  self.anyCache = {}
  DR.QuestInfo.Forget()
  if self.repaintTimer or not (C_Timer and C_Timer.After) then return end
  self.repaintTimer = true
  local function fire()
    -- a rebuild within REBUILD_MIN would still give the old set: wait for it
    local wait = Marks.dirty and Marks.builtT and REBUILD_MIN - (now() - Marks.builtT) or 0
    if wait > 0 then
      C_Timer.After(wait + 0.05, DR.Safe("marks repaint", fire))
      return
    end
    Marks.repaintTimer = nil
    Marks:Repaint()
  end
  C_Timer.After(REPAINT_DELAY, DR.Safe("marks repaint", fire))
end

---------------------------------------------------------------------------
-- The mark: a purple "!" on its own child frame, above the icon and the cooldown
---------------------------------------------------------------------------
local marks = setmetatable({}, { __mode = "k" }) -- button -> {holder, fs}
Marks.marks = marks

local function newMark(button, size)
  local holder = CreateFrame("Frame", nil, button)
  holder:SetAllPoints(button)
  if button.GetFrameLevel and holder.SetFrameLevel then holder:SetFrameLevel((button:GetFrameLevel() or 0) + 6) end
  if holder.EnableMouse then holder:EnableMouse(false) end
  local fs = holder:CreateFontString(nil, "OVERLAY")
  local font = (STANDARD_TEXT_FONT and STANDARD_TEXT_FONT ~= "") and STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
  fs:SetFont(font, size or MARK_FONT_SIZE, "THICKOUTLINE")
  fs:SetTextColor(COLOR[1], COLOR[2], COLOR[3], 1)
  if fs.SetShadowColor then fs:SetShadowColor(0, 0, 0, 1); fs:SetShadowOffset(1, -1) end
  fs:SetText("!")
  fs:SetPoint("TOPRIGHT", holder, "TOPRIGHT", -3, 2) -- top-right, a little above the slot (#738)
  return { holder = holder, fs = fs }
end

-- Show or hide button's mark for entry e (nil hides).
function Marks.Paint(button, e)
  if not button then return end
  local m = marks[button]
  if not e then
    if m then m.holder:Hide() end
    return
  end
  if not m then
    m = newMark(button)
    marks[button] = m
  end
  m.holder:Show()
  m.fs:Show()
end

function Marks.Shown(button)
  local m = button and marks[button]
  return m ~= nil and m.holder:IsShown() and true or false
end

local function gamepadUI()
  return InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled() or false
end

-- A game bag button (GetBagID / GetID).
function Marks.PaintBagButton(button)
  if not (button and button.GetBagID) then return end
  local bag, slot = button:GetBagID(), button:GetID()
  local info = bag and slot and bagInfo(bag, slot)
  local e = info and Marks:Lookup(info.itemID, info.itemName or nameOfLink(info.hyperlink), bag, slot)
  Marks.Paint(button, e)
  if e then DR.QuestInfo.Start() end -- #1340: indexed by the time you hover
end

local function paintFrame(frame)
  if not (frame and frame.EnumerateValidItems) then return end
  for _, button in frame:EnumerateValidItems() do Marks.PaintBagButton(button) end
end

---------------------------------------------------------------------------
-- Merchant window
---------------------------------------------------------------------------
local function merchantItem(index)
  local id = GetMerchantItemID and GetMerchantItemID(index)
  local link = GetMerchantItemLink and GetMerchantItemLink(index)
  id = id or idOf(link)
  local name = DR.U.merchantItem(index)
  return id, name or nameOfLink(link)
end

local function buybackItem(index)
  local link = GetBuybackItemLink and GetBuybackItemLink(index)
  local name = GetBuybackItemInfo and GetBuybackItemInfo(index)
  return idOf(link), name or nameOfLink(link)
end

function Marks:PaintMerchant()
  local mf = _G.MerchantFrame
  if not mf then return end
  local buyback = mf.selectedTab == 2
  local perPage = buyback and (BUYBACK_ITEMS_PER_PAGE or 12) or (MERCHANT_ITEMS_PER_PAGE or 10)
  local count = buyback and (GetNumBuybackItems and GetNumBuybackItems() or 0)
    or (GetMerchantNumItems and GetMerchantNumItems() or 0)
  for i = 1, math.max(perPage, 12) do
    local button = _G["MerchantItem" .. i .. "ItemButton"]
    if button then
      local e
      if i <= perPage then
        local index = buyback and i or (((tonumber(mf.page) or 1) - 1) * perPage + i)
        if index <= count then
          local id, name
          if buyback then id, name = buybackItem(index) else id, name = merchantItem(index) end
          if id or name then e = self:Lookup(id, name) end
        end
      end
      Marks.Paint(button, e)
    end
  end
  -- the last item sold, shown on the merchant tab
  local bb = _G.MerchantBuyBackItemItemButton
  if bb then
    local e
    local n = GetNumBuybackItems and GetNumBuybackItems() or 0
    if not buyback and n > 0 then
      local id, name = buybackItem(n)
      if id or name then e = self:Lookup(id, name) end
    end
    Marks.Paint(bb, e)
  end
end

---------------------------------------------------------------------------
-- Tooltip line
---------------------------------------------------------------------------
function Marks.OnTooltip(tt, data)
  if not (tt and tt.AddLine) then return end
  local id = type(data) == "table" and okv(data.id) and tonumber(data.id) or nil
  local name, link
  if tt.GetItem then
    local ok, n, l = pcall(tt.GetItem, tt)
    if ok then name, link = okv(n) and n or nil, okv(l) and l or nil end
  end
  id = id or idOf(link)
  if not (id or name) then return end
  local owner = tt.GetOwner and tt:GetOwner()
  local bag, slot
  if owner and owner.GetBagID then
    local ok, b = pcall(owner.GetBagID, owner)
    if ok and b then bag, slot = b, owner:GetID() end
  end
  local e = Marks:Lookup(id, name, bag, slot)
  if not e then return end
  local info = id and DR.QuestInfo.For(id, e)
  DR.Tip.Line(tt, info and info.title or Marks:Text(e), COLOR) -- #82
  if info then DR.QuestInfo.AddTo(tt, id, e) end -- #1340
end

-- Painted on the game's bags (UpdateItems; the "!" sits top-right; UI's marks share that corner, but a quest item
-- never gets one), the merchant and buyback buttons, and the bag addons below. Every hook is pcall-guarded; the game's bag
-- buttons stand down in the gamepad UI.
local bagFrames = {}
local guard = function(where, fn) return DR.Safe("marks " .. where, fn) end

function Marks:HookGameBags()
  if self.bagsHooked or gamepadUI() then return end
  self.bagsHooked = true
  local list = ContainerFrameContainer and ContainerFrameContainer.ContainerFrames
  for i = 1, list and #list or 0 do bagFrames[#bagFrames + 1] = list[i] end
  if ContainerFrameCombinedBags then bagFrames[#bagFrames + 1] = ContainerFrameCombinedBags end
  for _, frame in ipairs(bagFrames) do
    if frame.UpdateItems then hooksecurefunc(frame, "UpdateItems", guard("bags", paintFrame)) end
  end
end

function Marks:HookMerchant()
  if self.merchantHooked then return end
  self.merchantHooked = true
  local paint = guard("merchant", function() Marks:PaintMerchant() end)
  if _G.MerchantFrame_UpdateMerchantInfo then hooksecurefunc("MerchantFrame_UpdateMerchantInfo", paint) end
  if _G.MerchantFrame_UpdateBuybackInfo then hooksecurefunc("MerchantFrame_UpdateBuybackInfo", paint) end
end

function Marks:HookTooltips()
  if self.tipHooked then return end
  self.tipHooked = true
  local TDP = _G.TooltipDataProcessor
  local types = Enum and Enum.TooltipDataType
  if TDP and TDP.AddTooltipPostCall and types and types.Item then
    TDP.AddTooltipPostCall(types.Item, guard("tooltip", Marks.OnTooltip))
    return
  end
  for _, tt in ipairs({ GameTooltip, ItemRefTooltip }) do
    if tt and tt.HookScript then tt:HookScript("OnTooltipSetItem", guard("tooltip", Marks.OnTooltip)) end
  end
end

-- #386: UI's keep/vendor/role mark on a bag addon's button, for the addons that say the bag and slot.
function Marks.PaintAdvice(button, bag, slot)
  local UI = DR.UI
  if UI and UI.PaintAdvice then UI.PaintAdvice(button, bag, slot) end
  if DR.SetLetters then DR.SetLetters.Paint(button, bag, slot) end -- #1254: the set letters too
end

-- Installed bag addons. Each is optional and pcall-guarded; a hook is added once.
Marks.addonHooks = {}
local function loaded(name)
  local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  if not f then return false end
  local ok, v = pcall(f, name)
  return ok and v and true or false
end

local addonHookers = {
  Baganator = function()
    local api = _G.Baganator and _G.Baganator.API
    if not (api and api.RegisterCornerWidget) then return false end
    local owners = setmetatable({}, { __mode = "k" })
    api.RegisterCornerWidget("DingRush quest item", "dingrush_quest", function(corner, details)
      local ok, e = pcall(Marks.Lookup, Marks, details and details.itemID, details and (details.itemName or nameOfLink(details.itemLink)))
      return ok and e ~= nil
    end, function(button)
      local m = newMark(button, MARK_FONT_SIZE)
      m.holder:ClearAllPoints()
      m.holder:SetSize(12, 18)
      m.fs:ClearAllPoints()
      m.fs:SetPoint("CENTER", m.holder, "CENTER", 0, 0)
      owners[m.holder] = button
      return m.holder
    end, { corner = "top_right", priority = 1 }, true)
    Marks.baganator = api
    return true
  end,
  EllesmereUIBags = function()
    local bags = _G.EUI_Bags
    if not (bags and bags.RegisterItemOverlayIcon) then return false end
    bags.RegisterItemOverlayIcon("DingRushQuest", function(button, data)
      local ok, err = pcall(function()
        local info = data and data.info
        local e = info and info.itemID and Marks:Lookup(info.itemID, info.itemName, data.bag, data.slot)
        Marks.Paint(button, e)
        Marks.PaintAdvice(button, data and data.bag, data and data.slot)
      end)
      if not ok then DR:Error("marks ellesmere", err) end
    end)
    return true
  end,
  Bagnon = function()
    local B = _G.Bagnon
    local Item = B and (B.Item or B.ItemSlot)
    if not (Item and Item.Update) then return false end
    hooksecurefunc(Item, "Update", guard("bagnon", function(button)
      local info = type(button.info) == "table" and button.info or nil
      local link = info and info.hyperlink or (button.GetItem and button:GetItem())
      local id = info and info.itemID or idOf(link)
      local bag = button.GetBag and button:GetBag()
      local slot = button.GetID and button:GetID()
      local e = (id or link) and Marks:Lookup(id, info and info.itemName or nameOfLink(link),
        type(bag) == "number" and bag or nil, slot)
      Marks.Paint(button, e)
      Marks.PaintAdvice(button, type(bag) == "number" and bag or nil, slot)
    end))
    return true
  end,
  AdiBags = function()
    local LS = _G.LibStub
    local Ace = LS and LS("AceEvent-3.0", true)
    if not (Ace and Ace.Embed) then return false end
    local listener = {}
    Ace:Embed(listener)
    listener:RegisterMessage("AdiBags_UpdateButton", guard("adibags", function(_, button)
      if not button then return end
      local id = button.itemId or (button.itemLink and idOf(button.itemLink))
      local e = id and Marks:Lookup(id, nameOfLink(button.itemLink), button.bag, button.slot)
      Marks.Paint(button, e)
      Marks.PaintAdvice(button, button.bag, button.slot)
    end))
    Marks.adiListener = listener
    return true
  end,
  ArkInventory = function()
    local A = _G.ArkInventory and _G.ArkInventory.API
    if not (A and A.ItemFrameUpdated) then return false end
    hooksecurefunc(A, "ItemFrameUpdated", guard("arkinventory", function(frame)
      local i = A.ItemFrameItemTableGet and A.ItemFrameItemTableGet(frame)
      local link = type(i) == "table" and i.h or nil
      local e = link and Marks:Lookup(idOf(link), nameOfLink(link))
      Marks.Paint(frame, e)
    end))
    return true
  end,
}
Marks.addonHookers = addonHookers

function Marks:HookAddons()
  for name, fn in pairs(addonHookers) do
    if not self.addonHooks[name] and loaded(name) then
      local ok, res = pcall(fn)
      if not ok then DR:Error("marks hook " .. name, res)
      elseif res then self.addonHooks[name] = true end
    end
  end
end

-- Repaint what is open: the game's bags, the merchant, Baganator's buttons.
function Marks:Repaint()
  for _, frame in ipairs(bagFrames) do
    if frame.IsShown and frame:IsShown() then pcall(paintFrame, frame) end
  end
  if _G.MerchantFrame and _G.MerchantFrame.IsShown and _G.MerchantFrame:IsShown() then
    local ok, err = pcall(self.PaintMerchant, self)
    if not ok then DR:Error("marks merchant", err) end
  end
  if self.baganator and self.baganator.RequestItemButtonsRefresh then pcall(self.baganator.RequestItemButtonsRefresh) end
end

-- Never sold, never mailed: Live:ItemAdvice gives nothing for a quest item, Live:MailCandidates leaves it out (except what the
-- bank alt holds for a later quest), and Nav:SellAndRepair skips it (Marks:IsQuestSlot). Live loads first.
local L = DR.Live
if L and type(L.ItemAdvice) == "function" and not L.marksWrapped then
  L.marksWrapped = true
  local advice, mail = L.ItemAdvice, L.MailCandidates
  L.ItemAdvice = function(self, bag, slot)
    if Marks:IsQuestSlot(bag, slot) then return nil end -- no keep/vendor mark, never offered for sale
    return advice(self, bag, slot)
  end
  if type(mail) == "function" then
    L.MailCandidates = function(self, ...)
      local list, to = mail(self, ...)
      if type(list) ~= "table" then return list, to end
      local out = {}
      for _, c in ipairs(list) do
        -- #172: the bank alt holds a quest item for a quest not taken yet (a later level): that one may go
        local later = c.kind == "hold" and type(c.need) == "table" and c.need.kind == "quest"
        if later or not Marks:IsQuestSlot(c.bag, c.slot) then out[#out + 1] = c end
      end
      return out, to
    end
  end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function dirty() Marks:Dirty() end
for _, ev in ipairs({ "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "BAG_UPDATE_DELAYED",
  "UNIT_QUEST_LOG_CHANGED" }) do
  DR:On(ev, dirty)
end
DR:On("MERCHANT_SHOW", function()
  if C_Timer and C_Timer.After then C_Timer.After(0, guard("merchant", function() Marks:PaintMerchant() end)) end
end)
DR:On("MERCHANT_UPDATE", function()
  if C_Timer and C_Timer.After then C_Timer.After(0, guard("merchant", function() Marks:PaintMerchant() end)) end
end)
DR:On("PLAYER_LOGIN", function()
  Marks.dirty = true
  Marks:HookGameBags()
  Marks:HookMerchant()
  Marks:HookTooltips()
  Marks:HookAddons()
end)
DR:On("ADDON_LOADED", function(_, name)
  if addonHookers[name] and Marks.tipHooked then Marks:HookAddons() end
end)

-- /dr selftest: which optional APIs and addons this client really has. A short result in chat, the full list in
-- DingRushDB.selftest; "/dr selftest marks" tries the raid mark on your target.
do
  local ST = {}
  DR.SelfTest = ST
  -- { label, "fn"|"tbl"|"any", path... }; "any" = one of several paths ("A.b")
  local PROBES = {
    { "C_TradeSkillUI", "tbl", "C_TradeSkillUI" },
    { "C_TradeSkillUI.OpenTradeSkill", "fn", "C_TradeSkillUI.OpenTradeSkill" },
    { "C_TradeSkillUI.GetRecipeRequirements", "fn", "C_TradeSkillUI.GetRecipeRequirements" },
    { "GetTradeSkillInfo (old trade API)", "fn", "GetTradeSkillInfo" },
    { "GetCraftInfo (old craft API)", "fn", "GetCraftInfo" },
    { "C_VignetteInfo.GetVignettes", "fn", "C_VignetteInfo.GetVignettes" },
    { "C_VignetteInfo.GetVignetteInfo", "fn", "C_VignetteInfo.GetVignetteInfo" },
    { "C_VignetteInfo.GetVignettePosition", "fn", "C_VignetteInfo.GetVignettePosition" },
    { "C_GossipInfo.GetAvailableQuests", "fn", "C_GossipInfo.GetAvailableQuests" },
    { "C_GossipInfo.GetActiveQuests", "fn", "C_GossipInfo.GetActiveQuests" },
    { "C_GossipInfo.SelectAvailableQuest", "fn", "C_GossipInfo.SelectAvailableQuest" },
    { "C_GossipInfo.SelectActiveQuest", "fn", "C_GossipInfo.SelectActiveQuest" },
    { "SetRaidTarget", "fn", "SetRaidTarget" },
    { "GetRaidTargetIndex", "fn", "GetRaidTargetIndex" },
    { "spellbook name (GetSpellBookItemName or C_SpellBook)", "any", "GetSpellBookItemName", "C_SpellBook.GetSpellBookItemName" },
    { "factions (GetFactionInfo or C_Reputation, #841)", "any", "GetFactionInfo", "C_Reputation.GetFactionDataByIndex" },
    { "GetNumSpellTabs", "fn", "GetNumSpellTabs" },
    { "GetSpellTabInfo", "fn", "GetSpellTabInfo" },
    { "C_SpellBook.GetNumSpellBookSkillLines", "fn", "C_SpellBook.GetNumSpellBookSkillLines" },
    { "spell info (GetSpellInfo or C_Spell)", "any", "GetSpellInfo", "C_Spell.GetSpellName" },
    { "GetQuestLogSpecialItemInfo", "any", "GetQuestLogSpecialItemInfo", "C_QuestLog.GetQuestLogSpecialItemInfo" },
    { "C_QuestLog.GetMaxNumQuestsCanAccept", "fn", "C_QuestLog.GetMaxNumQuestsCanAccept" },
    { "C_QuestLog.GetQuestObjectives", "fn", "C_QuestLog.GetQuestObjectives" },
    { "C_QuestLog.GetTimeAllowed", "fn", "C_QuestLog.GetTimeAllowed" },
    { "C_QuestLog.AbandonQuest", "fn", "C_QuestLog.AbandonQuest" },
    { "C_NamePlate.GetNamePlates", "fn", "C_NamePlate.GetNamePlates" },
    { "C_Map.GetUserWaypoint", "fn", "C_Map.GetUserWaypoint" },
    { "C_Map.SetUserWaypoint", "fn", "C_Map.SetUserWaypoint" },
    { "C_Map.GetWorldPosFromMapPos", "fn", "C_Map.GetWorldPosFromMapPos" },
    { "C_TaxiMap.GetAllTaxiNodes", "fn", "C_TaxiMap.GetAllTaxiNodes" },
    { "C_Container.GetContainerItemInfo", "fn", "C_Container.GetContainerItemInfo" },
    { "C_Container.GetContainerItemQuestInfo", "fn", "C_Container.GetContainerItemQuestInfo" },
    { "C_Container.UseContainerItem", "fn", "C_Container.UseContainerItem" },
    { "C_Item.GetItemInfo", "fn", "C_Item.GetItemInfo" },
    { "C_Item.GetItemSpell", "fn", "C_Item.GetItemSpell" },
    { "C_PlayerInfo.CanUseItem", "fn", "C_PlayerInfo.CanUseItem" },
    { "C_UnitAuras.GetAuraDataByIndex", "fn", "C_UnitAuras.GetAuraDataByIndex" },
    { "C_UnitAuras.GetAuraDataBySpellName", "fn", "C_UnitAuras.GetAuraDataBySpellName" },
    { "C_AuctionHouse.PostItem", "fn", "C_AuctionHouse.PostItem" },
    { "C_Timer.NewTicker", "fn", "C_Timer.NewTicker" },
    { "CVar reader (C_CVar.GetCVar or GetCVar)", "any", "C_CVar.GetCVar", "GetCVar" },
    { "issecretvalue", "fn", "issecretvalue" },
    { "InCombatLockdown", "fn", "InCombatLockdown" },
    { "hooksecurefunc", "fn", "hooksecurefunc" },
    { "GetLootRollItemLink (#99 roll advice)", "fn", "GetLootRollItemLink" },
    { "GetLootRollItemInfo", "fn", "GetLootRollItemInfo" },
    { "GetInstanceInfo (#99 which dungeon)", "fn", "GetInstanceInfo" },
    { "GetNumTrainerServices (#101 trainer offer)", "fn", "GetNumTrainerServices" },
    { "GetTrainerServiceInfo", "fn", "GetTrainerServiceInfo" },
    { "GetTrainerServiceSkillReq", "fn", "GetTrainerServiceSkillReq" },
    { "GetTrainerServiceLevelReq", "fn", "GetTrainerServiceLevelReq" },
    { "GetTrainerServiceCost", "fn", "GetTrainerServiceCost" },
    { "GetTrainerServiceItemLink", "fn", "GetTrainerServiceItemLink" },
    { "GetTrainerServiceTypeFilter", "fn", "GetTrainerServiceTypeFilter" },
    { "SetTrainerServiceTypeFilter", "fn", "SetTrainerServiceTypeFilter" },
    { "ExpandTrainerSkillLine", "fn", "ExpandTrainerSkillLine" },
    { "CollapseTrainerSkillLine", "fn", "CollapseTrainerSkillLine" },
    { "GetMerchantNumItems (#101 vendor offer)", "fn", "GetMerchantNumItems" },
    { "merchant filter (GetMerchantFilter + SetMerchantFilter)", "fn", "SetMerchantFilter" },
    { "Group Finder list (GetLFDChoiceOrder, #99)", "fn", "GetLFDChoiceOrder" },
    { "TomTom", "tbl", "TomTom" },
    { "TomTom.AddWaypoint", "fn", "TomTom.AddWaypoint" },
    { "TSM_API", "tbl", "TSM_API" },
    { "Auctionator.API.v1", "tbl", "Auctionator.API.v1" },
    { "GatherMate2", "tbl", "GatherMate2" },
    { "GatherMateData2MineDB", "tbl", "GatherMateData2MineDB" },
    { "Questie", "tbl", "Questie" },
    { "QuestieDB", "tbl", "QuestieDB" },
    { "QuestieLoader (#3 focus)", "tbl", "QuestieLoader" },
    { "C_SuperTrack.SetSuperTrackedQuestID", "fn", "C_SuperTrack.SetSuperTrackedQuestID" },
    { "NaowhForever (#3 Journeys pins)", "tbl", "NaowhForever" },
    { "NaowhForever.SetGuideWaypoint", "fn", "NaowhForever.SetGuideWaypoint" },
    { "bag frames (#3 marks: ContainerFrameContainer or CombinedBags)", "any", "ContainerFrameContainer", "ContainerFrameCombinedBags" },
    { "MerchantFrame_UpdateMerchantInfo (#3 merchant marks)", "fn", "MerchantFrame_UpdateMerchantInfo" },
    { "C_Item.GetItemSpell or GetItemSpell (#3 Drink/Food kind)", "any", "C_Item.GetItemSpell", "GetItemSpell" },
    { "SendMail (#3 alt mail)", "fn", "SendMail" },
  }
  ST.PROBES = PROBES

  local function resolve(path)
    local v = _G
    for part in tostring(path):gmatch("[^.]+") do
      if type(v) ~= "table" then return nil end
      v = v[part]
    end
    return v
  end
  local function have(kind, path)
    local ok, v = pcall(resolve, path)
    if not ok or v == nil then return false end
    if kind == "tbl" then return type(v) == "table" end
    return type(v) == "function" or type(v) == "table" -- a callable table counts
  end

  -- Probe everything, never throws: { ok = {labels}, missing = {labels}, values = {k = v}, build, t }
  function ST.Run()
    local res = { ok = {}, missing = {}, values = {}, t = type(time) == "function" and time() or 0 }
    for _, p in ipairs(PROBES) do
      local present = false
      if p[2] == "any" then
        for i = 3, #p do if have("fn", p[i]) then present = true break end end
      else
        present = have(p[2], p[3])
      end
      local list = present and res.ok or res.missing
      list[#list + 1] = p[1]
    end
    local function val(key, fn, ...)
      if type(fn) ~= "function" then return end
      local ok, v = pcall(fn, ...)
      if ok then
        v = DR.Plain(v)
        if v ~= nil then res.values[key] = tostring(v) end
      end
    end
    local q = _G.C_QuestLog
    val("maxQuests", q and q.GetMaxNumQuestsCanAccept)
    local cv = (_G.C_CVar and _G.C_CVar.GetCVar) or _G.GetCVar
    val("nameplateShowEnemies", cv, "nameplateShowEnemies")
    val("nameplateShowAll", cv, "nameplateShowAll")
    if type(GetBuildInfo) == "function" then
      local ok, a, b = pcall(GetBuildInfo)
      if ok then res.build = tostring(a) .. " (" .. tostring(b) .. ")" end
    end
    return res
  end

  function ST.Report()
    local res = ST.Run()
    DR.Print(string.format("selftest: %d of %d present; client %s", #res.ok, #res.ok + #res.missing, res.build or "?"))
    if #res.missing > 0 then
      DR.Print("|cffff9040missing|r: " .. table.concat(res.missing, ", "))
    else
      DR.Print("nothing missing")
    end
    local bits = {}
    for _, k in ipairs({ "maxQuests", "nameplateShowEnemies", "nameplateShowAll" }) do
      if res.values[k] then bits[#bits + 1] = k .. " " .. res.values[k] end
    end
    if #bits > 0 then DR.Print(table.concat(bits, ", ")) end
    DR.Print("/dr selftest marks (with a mob targeted) tries the skull; /reload saves this list for ingest")
    DingRushDB = DingRushDB or {}
    local old = type(DingRushDB.selftest) == "table" and DingRushDB.selftest.marks or nil
    res.marks = old
    DingRushDB.selftest = res
    return res
  end

  -- Optional: the raid mark on the target; the old mark goes back. -> true/false, why
  function ST.Marks()
    if type(SetRaidTarget) ~= "function" or type(GetRaidTargetIndex) ~= "function" then
      DR.Print("marks: SetRaidTarget / GetRaidTargetIndex missing on this client")
      return false, "no api"
    end
    if not (UnitExists and UnitExists("target")) or (UnitIsUnit and UnitIsUnit("target", "player")) then
      DR.Print("marks: target any mob first, then /dr selftest marks")
      return false, "no target"
    end
    if InCombatLockdown and InCombatLockdown() then
      DR.Print("marks: in combat lockdown, try again out of combat")
      return false, "combat"
    end
    local okR, old = pcall(GetRaidTargetIndex, "target")
    old = okR and DR.Plain(old) or nil
    local okS, err = pcall(SetRaidTarget, "target", 8)
    local okG, now = pcall(GetRaidTargetIndex, "target")
    now = okG and DR.Plain(now) or nil
    local worked = okS and now == 8
    pcall(SetRaidTarget, "target", old or 0)
    local why = worked and "the skull went on and came off again"
      or (not okS and ("SetRaidTarget raised: " .. tostring(err)) or "SetRaidTarget ran but the mark did not appear (solo marks may be blocked)")
    DR.Print("marks: " .. why)
    DingRushDB = DingRushDB or {}
    DingRushDB.selftest = DingRushDB.selftest or {}
    DingRushDB.selftest.marks = { ok = worked and true or false, why = why, t = type(time) == "function" and time() or 0 }
    return worked, why
  end

  DR.commands = DR.commands or {}
  DR.commands.selftest = function(rest)
    if tostring(rest or ""):lower():match("^marks?") then ST.Marks() else ST.Report() end
  end
end
