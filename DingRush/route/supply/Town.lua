-- Supply part 2/4: town errands, recipe patterns, the mid-route warning, bags.
local _, DR = ...
local Supply = DR.Supply
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local R, data, P, myLevel, myFaction, money, fmtMoney = Supply._.R, Supply._.data, Supply._.P, Supply._.myLevel, Supply._.myFaction, Supply._.money, Supply._.fmtMoney
local bagSlots = Supply._.bagSlots

---------------------------------------------------------------------------
-- Town errands (Live:TickTown) and the mid-route warning
---------------------------------------------------------------------------
local function round10(n)
  if n < 20 then return max(1, floor(n + 0.5)) end
  return floor(n / 10 + 0.5) * 10
end

function Supply:Snoozed(key, now, len)
  local t = self:Db().snooze[key]
  return type(t) == "number" and now - t >= 0 and now - t < (len or R.snoozeSec)
end

-- Plans for every supply, asked every second by the Live tick. #183: kept while planKey's inputs stay (DR.Gen through
-- Craft.Memo, #180), you stay within Craft.MEMO.MOVE_YD (looked at once planSec old) and at most Craft.MEMO.SEC;
-- without Craft, every planSec. The pattern plans (Craft:PatternErrands) are part of it.
local function planKey(self, map)
  local M = DR.Craft and DR.Craft.Memo
  if not M then return nil end
  return M.Key("bag", "money", "quest", "level", "zone", "skills") .. ":" .. tostring(self.version) .. ":" .. tostring(map)
end
function Supply:Refresh(now, map, px, py)
  local c = self.planT
  local M = DR.Craft and DR.Craft.Memo
  if c and c.map == map and c.ver == self.version then
    if M and c.k then
      if M.Hit(c, planKey(self, map), true) then return self.state end
    elseif now - c.t < R.planSec then
      return self.state
    end
  end
  local snap = M and M.Begin()
  local state = {}
  for _, e in ipairs(self.KINDS) do
    local ok, st = pcall(self.Plan, self, e, now, map, px, py)
    if not ok then DR:Error("supply plan " .. tostring(e.key), st)
    elseif st then state[e.key] = st end
  end
  self.state = state
  local okP, pl = pcall(self.PatternPlans, self, now)
  if okP then self.patterns = pl else DR:Error("supply patterns", pl); self.patterns = {} end
  local okQ, qb = pcall(self.QuestNeeds, self)
  if okQ then self.questBuys = qb else DR:Error("supply quest items", qb); self.questBuys = {} end
  self.planT = { t = now, map = map, ver = self.version }
  if M then M.Set(self.planT, planKey(self, map), true, "supply", snap) end
  return state
end

-- "~450 needed before the next ammo vendor" (nil for a keep supply).
local function why(st)
  if not st.need then return nil end
  local e = st.e
  local amount
  if e.use == "kill" then amount = format("~%d", round10(st.need)) else amount = format("~%d", max(1, ceil(st.need))) end
  if st.hourly then return format("%s for the next hour", amount) end
  if st.v2 and st.v2.last then
    return format("%s needed before the route's end", amount)
  end
  return format("%s needed before the next %s vendor", amount, e.noun or e.label:lower())
end

-- Town errand groups for Live:TickTown, one per short supply: folded into a stop the route makes within 20 min, or
-- now when the vendor is a short detour; never a far trip (noFar) unless urgent (urgentKills of ammo left).
function Supply:Groups(map, px, py, now)
  local state = self:Refresh(now, map, px, py)
  local out = {}
  for _, e in ipairs(self.KINDS) do
    local st = state[e.key]
    if st and st.short and (st.buy or 0) > 0 and not (self:Snoozed(e.key, now) and not st.urgent) then
      local items = st.items
      local w = why(st)
      local function pick(n)
        local id = (n and n.id and self:BestAt(n.id, items)) or st.best
        local _, per = self:Price(id)
        return id, max(per, ceil(st.buy / per) * per)
      end
      local function whatFor(n)
        local id, count = pick(n)
        return format("Buy %d %s", count, Supply.ItemName(id))
      end
      local money = {}
      if st.cost and st.cost > 0 then money[#money + 1] = fmtMoney(st.cost) end
      if st.poor then money[#money + 1] = "all you can afford" end
      -- #370: the NOW card's what row: the item, its count and the price
      local function itemsFor(n)
        local id, count = pick(n)
        local cost = table.concat(money, ", ")
        return { format("%s \195\151%d", Supply.ItemName(id), count) .. (cost ~= "" and (" (" .. cost .. ")") or "") }
      end
      local detail = {}
      if w then detail[#detail + 1] = w end
      for _, m in ipairs(money) do detail[#detail + 1] = m end
      out[#out + 1] = { kind = "supply:" .. e.key, what = whatFor(nil), whatFor = whatFor, itemsFor = itemsFor, why = w,
        detail = table.concat(detail, ", "), urgent = st.urgent and true or false, rank = st.urgent and 2 or 5,
        noFar = true, match = function(n) return n.id ~= nil and self:BestAt(n.id, items) ~= nil end,
        listOn = function(m) return self:Candidates(items, m) end }
    end
  end
  for _, g in ipairs(self:PatternGroups(now)) do out[#out + 1] = g end
  local okQ, qg = pcall(self.QuestGroups, self, now)
  if not okQ then DR:Error("supply quest groups", qg) end
  for _, g in ipairs(okQ and qg or {}) do out[#out + 1] = g end
  local okB, bg = pcall(self.BagGroup, self, now)
  if not okB then DR:Error("supply bag group", bg) elseif bg then out[#out + 1] = bg end
  return out
end

-- Recipe patterns (#20): a pattern a vendor on the route sells, when it is the cheapest way to keep skilling a profession

-- Craft.PatternPlan prices the skill-ups with and without the pattern and its trip; each becomes a town errand (noFar).
-- Vendors: Craft's (Naowh's data, merchants opened), SupplyData (rec = profession), QuestieDB's ItemDB, the services.
function Supply:PatternPlans(now)
  local C = DR.Craft
  local out = {}
  if not (C and C.PatternErrands) then
    self.patItem, self.patVendors = {}, {}
    return out
  end
  local cash = money()
  local items, pv, sig = {}, {}, {}
  for _, e in ipairs(C:PatternErrands()) do
    items[e.item] = true
    local set = {}
    for _, v in ipairs(e.vendors or {}) do if v.npc then set[v.npc] = true end end
    pv[e.item] = set
    local ids = {}
    for npc in pairs(set) do ids[#ids + 1] = npc end
    table.sort(ids)
    sig[#sig + 1] = e.item .. ":" .. table.concat(ids, ",")
    if not self:Snoozed("pattern:" .. e.item, now, R.patSnoozeSec) and (e.price or 0) <= cash then out[#out + 1] = e end
  end
  table.sort(sig)
  local s = table.concat(sig, ";")
  if s ~= self.patSig then -- the vendors changed: the vendor and candidate caches start again
    self.patSig, self.patVendors = s, pv
    self.vendorCache, self.candCache, self.version = {}, nil, self.version + 1
  end
  self.patItem = items
  local kept = {}
  for _, e in ipairs(out) do
    if next(self:VendorsOf(e.item)) or #(e.vendors or {}) > 0 then kept[#kept + 1] = e end
  end
  return kept
end

-- The vendors of pattern e on map, in the services-index shape: {id, name, x, y}.
function Supply:PatternCandidates(e, map)
  local L = DR.Live
  local ver = tostring(self.version) .. ":" .. tostring(L and L.services) .. ":" .. tostring(L and L.merchantsN)
  local c = self.candCache
  if not c or c.ver ~= ver then c = { ver = ver }; self.candCache = c end
  local key = "pat:" .. tostring(e.item) .. "@" .. tostring(map)
  if c[key] then return c[key] end
  local list, have = {}, {}
  local V = self:VendorsOf(e.item)
  for _, n in ipairs(L and L.ServiceList and L:ServiceList(map) or {}) do
    if n.id and V[n.id] then
      list[#list + 1] = n
      have[n.id] = true
    end
  end
  local fac = myFaction()
  local npcs = data().npcs or {}
  for id in pairs(V) do
    local row = npcs[id]
    if not have[id] and type(row) == "table" and type(row[2]) == "string" and row[2]:find(fac, 1, true) then
      for k = 3, #row do
        local p = row[k]
        if type(p) == "table" and p[1] == map then
          list[#list + 1] = { id = id, name = row[1], x = p[2], y = p[3], vendor = true }
          have[id] = true
        end
      end
    end
  end
  for _, v in ipairs(e.vendors or {}) do
    if v.map == map and v.npc and not have[v.npc] then
      list[#list + 1] = { id = v.npc, name = v.name, x = v.x, y = v.y, vendor = true }
      have[v.npc] = true
    end
  end
  c[key] = list
  return list
end

-- "skill-ups to 55 with the Light Leather you have, 35c, saves ~1s 20c vs Cheap Bolt"
local function patternWhy(e, noPrice)
  local parts = { format("skill-ups to %d", e.to or 0) }
  if (e.mats or 0) >= 1 and e.matName then parts[1] = parts[1] .. format(" with the %s you have", e.matName) end
  if (e.price or 0) > 0 and not noPrice then parts[#parts + 1] = fmtMoney(e.price) end
  if e.only then
    parts[#parts + 1] = format("nothing else gives skill past %d", e.from or 0)
  elseif (e.saving or 0) > 0 then
    parts[#parts + 1] = format("saves ~%s vs %s", fmtMoney(floor(e.saving)), e.alt or "the next best recipe")
  end
  return table.concat(parts, ", ")
end

Supply.PatternWhy = patternWhy -- Craft:ScanMerchant's tip uses the same words (without the price it shows itself)

-- Town errand groups for Live:TickTown, one per pattern.
function Supply:PatternGroups(now)
  local out = {}
  for _, e in ipairs(self.patterns or {}) do
    local text = patternWhy(e)
    out[#out + 1] = { kind = "pattern:" .. e.item, what = "Buy " .. tostring(e.name), why = text, detail = text,
      urgent = false, rank = 6, noFar = true,
      match = function(n) return n.id ~= nil and self:VendorsOf(e.item)[n.id] == true end,
      listOn = function(m) return self:PatternCandidates(e, m) end }
  end
  return out
end

-- #1443: a purchase is asked only for a quest the route does (a step of it ahead) or one worth its time left at the
-- plan's price: the same test that keeps you on the route (Nav:AdhocWorth), so one quest gets one answer.
function Supply:QuestWanted(q)
  local N = DR.Nav
  if not (N and type(N.steps) == "table" and #N.steps > 0) then return true end
  local _, i = N:Current()
  for j = tonumber(i) or 1, #N.steps do
    local s = N.steps[j]
    if s.q == q and (s.type == "COMPLETE" or s.type == "TURNIN") then return true end
  end
  if not N.AdhocWorth then return true end
  local ok, worth = pcall(N.AdhocWorth, N, q)
  return not ok or worth == true
end
-- The quests a purchase was shown for (a row, a tip, the counter): the drop card leaves them alone this session.
function Supply:QuestAsk(only)
  self.questAsked = self.questAsked or {}
  for q in pairs(type(only) == "table" and only or {}) do self.questAsked[q] = true end
end
function Supply:QuestAsked(q) return self.questAsked ~= nil and self.questAsked[q] == true end

-- #1427: is source s (Live:HereSources) an item only a vendor gives? (QuestieDB lists vendors as droppers too, #362)
function Supply.OnlySold(s)
  if not (s.kind == "item" and s.name and #(s.vendors or {}) > 0 and #(s.objects or {}) == 0) then return false end
  local sold, C = {}, DR.Replan and DR.Replan.LIVE_CRAFT
  for _, v in ipairs(s.vendors) do sold[v] = true end
  for _, v in ipairs(s.npcs or {}) do if not sold[v] then return false end end
  return not (C and C.Made and C.Made(s.item))
end

-- #1427: the objective items of quests in the log that only a vendor gives
-- and that the bags and the bank lack: {item, name, need, quests = {names}, only = {q = nothing else is open}}.
function Supply:QuestNeeds()
  local L, N, C = DR.Live, DR.Nav, DR.Replan and DR.Replan.LIVE_CRAFT
  local out, by = {}, {}
  if not (L and L.HereSources and N and C and C.Need) then return out end
  local count = (C_Item and C_Item.GetItemCount) or GetItemCount
  for _, q in ipairs(DR.LogQuestIds()) do
    local buys = {}
    local open = not N._.objectivesDone(q) and not (DR.AdviceBlocked and DR.AdviceBlocked("step:q:" .. tostring(q)))
      and self:QuestWanted(q) -- #1443
    for _, s in ipairs(open and L:HereSources(q) or {}) do
      local left = Supply.OnlySold(s) and C.Need(q, s.name) or 0
      if left > 0 then buys[#buys + 1] = { s = s, left = left } end
    end
    if #buys > 0 then
      local nOpen = 0
      for _, o in ipairs(DR.LogObjectives(q) or {}) do
        if type(o) == "table" and P(o.finished) ~= true then nOpen = nOpen + 1 end
      end
      for _, b in ipairs(buys) do
        local e = by[b.s.item]
        if not e then
          local all = count and tonumber(P(count(b.s.item, true))) or 0
          local bags = count and tonumber(P(count(b.s.item))) or 0
          e = { item = b.s.item, name = b.s.name, need = -max(0, all - bags), quests = {}, only = {} } -- (the log counts the bags)
          by[e.item], out[#out + 1] = e, e
        end
        e.need, e.only[q] = e.need + b.left, nOpen <= #buys
        e.quests[#e.quests + 1] = N.QuestName(q)
      end
    end
  end
  for k = #out, 1, -1 do if out[k].need <= 0 then table.remove(out, k) end end
  return out
end

-- What e's purchase costs: the price seen at a merchant, else the known vendor price; nil when none is known.
function Supply:QuestCost(e)
  local price, per, seen = self:Price(e.item)
  if not seen then price, per = DR.Nodes and DR.Nodes.BuyPrice and DR.Nodes.BuyPrice(e.item) or nil, 1 end
  return price and price * ceil(e.need / per) or nil
end

-- Town errand groups, one per item (#1427): NOW within a near turn-in's detour (near), else a stop's; never a far trip.
function Supply:QuestGroups(now)
  local out, L, F = {}, DR.Live, DR.Nav and DR.Nav.FocusK
  if L and tonumber(L.freeSlots) == 0 then return out end -- it would not fit
  for _, e in ipairs(self.questBuys or {}) do
    local cost = self:QuestCost(e)
    if (cost or 0) <= money() and not self:Snoozed("quest:" .. e.item, now) then
      local items = { e.item }
      local row = format("%s \195\151%d", e.name, e.need) .. (cost and format(" (%s)", fmtMoney(cost)) or "")
      out[#out + 1] = { kind = "quest:" .. e.item, what = e.need > 1 and format("Buy %d %s", e.need, e.name) or "Buy " .. e.name,
        detail = cost and fmtMoney(cost) or "", items = { row }, why = "for " .. table.concat(e.quests, ", "),
        urgent = false, rank = 4, noFar = true, near = true, only = e.only,
        nowSec = F and L and L.TOWN_RULES and F.NEAR_DETOUR_SEC + L.TOWN_RULES.talkSec or nil,
        match = function(n) return n.id ~= nil and self:BestAt(n.id, items) ~= nil end,
        listOn = function(m) return self:Candidates(items, m) end }
    end
  end
  return out
end

local function whenText(v, now)
  if v.here then return "here" end
  local t = v.T or 0
  if t < 90 then return "next stop" end
  return format("in ~%d min", max(1, floor(t / 60 + 0.5)))
end

-- The mid-route warning: "Ammo: about 40 kills left - next ammo vendor in ~12 min".
function Supply:Tick(out, now)
  local map, px, py = DR.Pos()
  self:Refresh(now, map, px, py)
  local COL = { urgent = { 1, 0.45, 0.35 }, mild = { 0.9, 0.85, 0.6 } }
  for _, e in ipairs(self.KINDS) do
    local st = self.state[e.key]
    if st and st.left and e.use ~= "keep" then
      local left, firstK = st.left, nil
      local low, txt
      if e.use == "kill" then
        firstK = st.v1 and st.v1.K or (st.endPt and st.endPt.K) or 0
        low = left <= R.lowKills or (not (st.v1 and st.v1.here) and left < firstK)
        local k = floor(left + 0.5)
        txt = k < 1 and format("%s: out", e.label) or format("%s: about %d kill%s left", e.label, k, k == 1 and "" or "s")
      else
        firstK = st.v1 and st.v1.T or (st.endPt and st.endPt.T) or 0
        low = left <= R.lowSec or (not (st.v1 and st.v1.here) and left < firstK)
        local m = floor(left / 60 + 0.5)
        txt = m < 1 and format("%s: out", e.label)
          or format("%s: about %s left", e.label, m >= 90 and format("%d h", floor(m / 60 + 0.5)) or format("%d min", m))
      end
      -- the errand row already says where and when: then the line is the count alone
      local errand = st.short and (st.buy or 0) > 0 and not (self:Snoozed(e.key, now) and not st.urgent)
      if low then
        if errand then -- nothing to add
        elseif st.v1 then
          txt = txt .. format(" - next %s vendor %s", e.noun or e.label:lower(), whenText(st.v1, now))
        elseif map and px then
          local n, d = self:VendorNear(st.items, { map = map, x = px, y = py }, 100000)
          if n then txt = txt .. format(" - nearest: %s %d yd", tostring(n.name or "vendor"), floor(d + 0.5))
          else txt = txt .. format(" - no %s vendor on the route", e.noun or e.label:lower()) end
        end
        local urgent = e.use == "kill" and left <= R.urgentKills
        out[#out + 1] = { text = txt, c = urgent and COL.urgent or COL.mild, prio = urgent and 59 or 36, kind = "supply" }
      end
    end
  end
  local eq = self:BagToEquip() -- #167: equip the bag you hold before buying one
  if eq then out[#out + 1] = { text = format("Equip your %s: a bag slot is empty", tostring(eq.name)), c = COL.mild,
    prio = 36, kind = "supply" } end
end

-- Buy a bag early (#128): an empty bag slot, money to spare and the bags filling (or far into the game) make a town errand
local bagInvSlot = DR.BagInvSlot -- #167, data/RecorderBags.lua
Supply.BagInvSlot = bagInvSlot

-- The first empty bag slot (1-4 as ContainerID), or nil when all four hold a bag. #167: a bag with slots counts too
-- (the inventory slot number differs between clients).
function Supply:EmptyBagSlot()
  if not GetInventoryItemID then return nil end
  for i = 1, 4 do
    if not P(GetInventoryItemID("player", bagInvSlot(i))) and bagSlots(i) == 0 then return i end
  end
  return nil
end

-- #167: the bag sizes a tailor makes (skill, slots): Linen Bag, Woolen Bag, Small Silk Pack, Mageweave and Runecloth Bag
Supply.TAILOR_BAG = { { 45, 6 }, { 80, 8 }, { 150, 10 }, { 225, 12 }, { 260, 14 } }

-- #167: a bag worth buying has more slots than this: the smallest bag you wear (quivers and the like aside) or the
-- biggest one your tailoring makes.
function Supply:BagFloor()
  local floorN, getFree = 0, (C_Container and C_Container.GetContainerNumFreeSlots) or _G.GetContainerNumFreeSlots
  for i = 1, 4 do
    local n = bagSlots(i)
    local ok, _, family = false, nil, nil
    if n > 0 and getFree then ok, _, family = pcall(getFree, i) end
    if n > 0 and not (ok and (tonumber(P(family)) or 0) ~= 0) and (floorN == 0 or n < floorN) then floorN = n end
  end
  local L = DR.Live
  for _, pr in ipairs(L and type(L.profs) == "table" and L.profs or {}) do
    if pr.name == "Tailoring" then
      for _, b in ipairs(self.TAILOR_BAG) do if (tonumber(pr.rank) or 0) >= b[1] then floorN = max(floorN, b[2]) end end
    end
  end
  return floorN
end

-- #167: a bag in your bags (not worn) while a bag slot is empty: {id, name}, else nil. Kept while DR.Gen.bag stays.
function Supply:BagToEquip()
  local f = C_Item and C_Item.GetItemInfoInstant
  if not (f and DR.Bags and self:EmptyBagSlot()) then return nil end
  local k = self.bagEquipKept
  if k and k.gen == DR.Gen.bag and k.f == f then return k.bag end
  local bag
  for _, e in ipairs(DR.Bags()) do
    local id = tonumber(P(e.info.itemID))
    local ok, _, _, _, loc = pcall(f, id or 0)
    if id and ok and loc == "INVTYPE_BAG" then bag = { id = id, name = Supply.ItemName(id) } break end
  end
  self.bagEquipKept = { gen = DR.Gen.bag, f = f, bag = bag }
  return bag
end

-- The bags you can pay for (ascending slots; each at most 60 % of the spendable money, or 5s), or nil when none is
-- wanted: under level 5, no empty bag slot, a bag to equip, or over 12 free slots before level 8. #167: only bags
-- bigger than BagFloor.
function Supply:BagWant()
  if myLevel() < 5 or not self:EmptyBagSlot() or self:BagToEquip() then return nil end
  local floorN = self:BagFloor()
  local L = DR.Live
  local free = L and tonumber(L.freeSlots)
  if free and free > 12 and myLevel() < 8 then return nil end
  local spare = DR.Spendable and DR.Spendable(money()) or money()
  local items = {}
  for _, id in ipairs(self.BAG_ORDER) do
    local price = self:Price(id)
    if price > 0 and price <= spare and price <= max(500, floor(spare * 0.6)) and self.BAG[id].slots > floorN then
      items[#items + 1] = id
    end
  end
  if #items == 0 then return nil end
  return items
end

function Supply:BagGroup(now)
  if self:Snoozed("bag", now) then return nil end
  local L = DR.Live
  local quiet, passing
  if L and L.BagTipQuiet then quiet, passing = L.BagTipQuiet(now) end -- #160: its rounds
  if quiet and not passing then return nil end
  local items = self:BagWant()
  if not items then return nil end
  local function whatFor(n)
    local id = (n and n.id and self:BestAt(n.id, items)) or items[#items]
    return format("Buy a %d-slot bag", self.BAG[id].slots)
  end
  return { kind = "bag", what = whatFor(nil), whatFor = whatFor, why = "more room before the bags fill",
    detail = "", urgent = false, rank = 4, noFar = true, early = true,
    passOnly = passing or nil, -- #1426: the tip rests; only a vendor you pass is offered
    match = function(n) return n.id ~= nil and self:BestAt(n.id, items) ~= nil end,
    listOn = function(m) return self:Candidates(items, m) end }
end

-- At the counter: the biggest bag this merchant sells that you can pay for, as a buy offer; nil when none is wanted.
function Supply:BagOffer()
  local stock = self.merchantStock or self:ScanMerchant()
  local L = DR.Live
  if L and L.RefreshUpkeep then L:RefreshUpkeep(GetTime()) end -- (greys sold just now freed slots)
  local items = self:BagWant()
  if L and tonumber(L.freeSlots) == 0 then return nil end -- the purchase would not fit
  if not (items and stock and next(stock)) then return nil end
  local pick
  for _, id in ipairs(items) do if stock[id] then pick = id end end
  if not pick then return nil end
  local price = self:Price(pick)
  return { index = stock[pick], id = pick, name = Supply.ItemName(pick), count = 1, cost = price, per = 1, maxStack = 1,
    unit = price, bag = true }
end
