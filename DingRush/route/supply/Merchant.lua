-- Supply part 3/4: the open merchant and the shots-per-kill measuring.
local _, DR = ...
local Supply = DR.Supply
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local R, P, myLevel, classTag, money, itemReq = Supply._.R, Supply._.P, Supply._.myLevel, Supply._.classTag, Supply._.money, Supply._.itemReq

---------------------------------------------------------------------------
-- At the merchant: what it sells (stock, prices), the buy offer, the snooze when you leave
---------------------------------------------------------------------------
local function npcID()
  local g = UnitGUID and P(UnitGUID("npc"))
  if type(g) ~= "string" then return nil end
  local kind, _, _, _, _, id = strsplit("-", g)
  if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
  return tonumber(id)
end

local function merchantRow(i)
  local name, price, qty, avail, usable
  if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
    local t = C_MerchantFrame.GetItemInfo(i)
    if type(t) == "table" then name, price, qty, avail, usable = t.name, t.price, t.stackCount, t.numAvailable, t.isUsable end
  end
  if not name and GetMerchantItemInfo then
    local _
    name, _, price, qty, avail, _, usable = GetMerchantItemInfo(i)
  end
  local id = GetMerchantItemID and GetMerchantItemID(i)
  if not id and GetMerchantItemLink then
    local link = GetMerchantItemLink(i)
    id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
  end
  return id, name, tonumber(price), tonumber(qty), tonumber(avail), usable
end

-- MERCHANT_SHOW: the supply items this merchant sells, their prices.
function Supply:ScanMerchant()
  local n = GetMerchantNumItems and GetMerchantNumItems() or 0
  local db = self:Db()
  local npc = npcID()
  local stock, quest = {}, {}
  local okQ, qb = pcall(self.QuestNeeds, self)
  for _, e in ipairs(okQ and qb or {}) do quest[e.item] = true end
  for i = 1, n do
    local id, _, price, qty = merchantRow(i)
    if id and (self.ITEM[id] or self.patItem[id] or self.BAG[id] or quest[id]) then
      stock[id] = i
      if price then db.prices[id] = { price, max(1, qty or 1) } end
    end
  end
  self.merchantStock = stock
  if npc and next(stock) then
    local s = {}
    for id in pairs(stock) do s[id] = true end
    db.stock[npc] = s
  end
  self.vendorCache, self.version = {}, self.version + 1
  return stock
end

-- #1427: a quest item this merchant sells that you still need and can pay for, as a buy offer; nil when none.
function Supply:QuestOffer()
  local stock = self.merchantStock or self:ScanMerchant()
  local L = DR.Live
  if not next(stock) then return nil end
  if L and L.RefreshUpkeep then L:RefreshUpkeep(GetTime()) end -- (greys sold just now freed slots)
  if L and tonumber(L.freeSlots) == 0 then return nil end
  for _, e in ipairs(self:QuestNeeds()) do
    local i = stock[e.item]
    local avail = i and select(5, merchantRow(i))
    local price, per = self:Price(e.item)
    local n = ceil(e.need / per)
    if i and not (avail and avail >= 0 and avail < n) and n * price <= money()
      and not (DR.AdviceRefused and DR.AdviceRefused("buy:" .. e.name)) then
      return { index = i, id = e.item, name = e.name, count = n * per, cost = n * price, per = per, unit = price / per,
        maxStack = max(1, tonumber(GetMerchantItemMaxStack and P(GetMerchantItemMaxStack(i))) or 1), quest = true }
    end
  end
  return nil
end

-- The buy offer at this merchant: the first short supply it sells, {index, id, name, count, cost, per,
-- maxStack, unit, supply}; Navigator's tip row shows it ("Buy 400 Light Shot (20c) - click").
function Supply:MerchantOffer()
  local stock = self.merchantStock or self:ScanMerchant()
  if not next(stock) then return nil end
  local now = GetTime()
  local map, px, py = DR.Pos()
  self.planT = nil
  local state = self:Refresh(now, map, px, py)
  for _, e in ipairs(self.KINDS) do
    local st = state[e.key]
    if st and st.short and (st.buy or 0) > 0 then
      local lvl, id = myLevel(), nil
      for _, it in ipairs(st.items) do if stock[it] and itemReq(it) <= lvl then id = it end end
      if id then
        local price, per = self:Price(id)
        local count = max(per, ceil(st.buy / per) * per)
        local purchases = floor(count / per)
        if price > 0 and purchases * price > money() then purchases = floor(money() / price); count = purchases * per end
        if count > 0 then
          return { index = stock[id], id = id, name = Supply.ItemName(id), count = count, cost = purchases * price,
            per = per, maxStack = per, unit = price / per, supply = e.key }
        end
      end
    end
  end
  return nil
end

-- MERCHANT_CLOSED at a merchant that sold a short supply: the errand rests (bought, or declined).
function Supply:MerchantClosed(now)
  local stock = self.merchantStock
  self.merchantStock = nil
  if not stock or not next(stock) then return end
  local db = self:Db()
  for _, e in ipairs(self.KINDS) do
    local st = self.state[e.key]
    if st then
      for _, id in ipairs(st.items or {}) do
        if stock[id] then db.snooze[e.key] = now break end
      end
    end
  end
  for id in pairs(self.BAG) do -- #128: a bag on the counter that you left there
    if stock[id] and self:BagWant() then
      db.snooze.bag = now
      if DR.Live and DR.Live.BagTipLeft then DR.Live.BagTipLeft(now) end -- #160: a round
      break
    end
  end
  local okQ, qb = pcall(self.QuestNeeds, self)
  for _, e in ipairs(okQ and qb or {}) do -- #1427: a quest item you left there
    if stock[e.item] then db.snooze["quest:" .. e.item] = now end
  end
  for _, w in ipairs(self.patterns or {}) do -- #20: a pattern on the counter that you left there
    if stock[w.item] then db.snooze["pattern:" .. w.item] = now end
  end
  self.planT = nil
end

---------------------------------------------------------------------------
-- Measuring shots per kill: ammo before and after each fight, the kills in it
---------------------------------------------------------------------------
local AMMO = Supply.KINDS[1]

function Supply:AmmoNow()
  if classTag() ~= "HUNTER" then return nil end
  local items = self:Items(AMMO)
  if not items then return nil end
  return self:Count(AMMO, items)
end

function Supply:FightStart()
  local n = self:AmmoNow()
  self.fight = n and { ammo = n, kills = 0 } or nil
end

function Supply:FightKill()
  if self.fight then self.fight.kills = self.fight.kills + 1 end
end

function Supply:FightEnd()
  local f = self.fight
  self.fight = nil
  if not f then return end
  local after = self:AmmoNow()
  if not after then return end
  local used = f.ammo - after
  -- a fight without a kill (or with ammo looted or bought in it) says nothing about shots per kill
  if f.kills < 1 or used < 0 or used > 60 * f.kills then return end
  local db = self:Db()
  db.used, db.kills = db.used + used, db.kills + f.kills
  if db.kills > R.decayKills then db.used, db.kills = db.used / 2, db.kills / 2 end
  self.planT = nil
end

DR:On("PLAYER_REGEN_DISABLED", DR.Safe("supply fight", function() Supply:FightStart() end))
DR:On("PLAYER_REGEN_ENABLED", function()
  -- the last kill's XP line can come just after combat ends
  C_Timer.After(1, DR.Safe("supply fight end", function() Supply:FightEnd() end))
end)
DR:On("CHAT_MSG_COMBAT_XP_GAIN", function(_, msg)
  msg = P(msg)
  if type(msg) == "string" and msg:find(" dies, you gain ", 1, true) then Supply:FightKill() end
end)
DR:On("MERCHANT_SHOW", function()
  C_Timer.After(0.2, DR.Safe("supply merchant", function() Supply:ScanMerchant() end))
end)
DR:On("MERCHANT_CLOSED", DR.Safe("supply merchant closed", function() Supply:MerchantClosed(GetTime()) end))
DR:On("BAG_UPDATE_DELAYED", function() Supply.planT = nil end)
