-- Live, part 6/13 (#153): bag item helpers, the town stop, Well Fed upkeep (#5).
local _, DR = ...
local Live = DR.Live
local floor = math.floor
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- #153: the earlier parts' locals (Live._)
local PROF_TRAINER, COLOR, okv, mapName = Live._.PROF_TRAINER, Live._.COLOR, Live._.okv, Live._.mapName
local inCombat, busy, dist01, qdb, areaUi = Live._.inCombat, Live._.busy, Live._.dist01, Live._.qdb, Live._.areaUi
---------------------------------------------------------------------------
-- Bags: item info helpers
---------------------------------------------------------------------------

-- #765: soulbound, for every mail and AH check: info.isBound, the item's bind type (on pickup, quest), else for gear and
-- bind-on-equip/use C_Item.IsBound or the tooltip's Soulbound line, kept per slot and link until the bags change.
local boundYes, boundNo, boundGen = {}, {}, -1
local function tipSoulbound(bag, slot, link)
  local word, TL = _G.ITEM_SOULBOUND or "Soulbound", Live.TipLines
  local ok, lines = false, nil
  if TL then ok, lines = pcall(TL, "bag", bag, slot, link) end
  for i = 1, ok and type(lines) == "table" and math.min(#lines, 6) or 0 do
    local l = lines[i]
    if type(l) == "table" and l.left == word then return true end
  end
  return false
end
local function bound(bag, slot, info)
  if type(info) ~= "table" or not info.itemID then return false end
  if info.isBound then return true end
  local bind = select(14, DR.ItemInfo(info.hyperlink or info.itemID))
  local yes = bind == 1 or bind == 4
  if not yes then
    local f = C_Item and C_Item.GetItemInfoInstant
    local cls = f and select(6, f(info.itemID))
    if not (bind == 2 or bind == 3 or cls == 2 or cls == 4) then return false end
    local gen = DR.Gen and DR.Gen.bag or 0
    if gen ~= boundGen then
      for k in pairs(boundYes) do boundYes[k] = nil end
      for k in pairs(boundNo) do boundNo[k] = nil end
      boundGen = gen
    end
    local k, link = bag * 1000 + slot, info.hyperlink or info.itemID
    if boundNo[k] == link then return false end
    yes = boundYes[k] == link
    if not yes then
      local IL, IB = _G.ItemLocation, C_Item and C_Item.IsBound
      if IL and IL.CreateFromBagAndSlot and IB then
        local okL, loc = pcall(IL.CreateFromBagAndSlot, IL, bag, slot)
        local okB, b = pcall(IB, okL and loc or nil)
        yes = okL and okB and okv(b) and b == true
      end
      yes = yes or tipSoulbound(bag, slot, info.hyperlink)
      if yes then boundYes[k] = link else boundNo[k] = link end
    end
  end
  if yes then info.isBound = true end
  return yes
end
Live.Bound = bound

local function bagInfo(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    -- #182: inside the live tick a slot is read once (the food and the upkeep scans run in the same tick)
    local tc = Live.tc
    local bags = tc and tc.bags
    if tc and not bags then bags = {}; tc.bags = bags end
    local k = bags and bag * 1000 + slot
    if bags and bags[k] ~= nil then return bags[k] or nil end
    local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
    if not (ok and type(info) == "table" and info.itemID) then info = nil end
    if info and not info.isBound then bound(bag, slot, info) end
    if bags then bags[k] = info or false end
    return info
  end
  return nil
end

local function numSlots(bag)
  local f = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  return f and f(bag) or 0
end

local function itemInstant(id)
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not f then return nil end
  local _, _, _, equipLoc, _, classID, subClassID = f(id)
  return classID, subClassID, equipLoc
end

local function itemFull(linkOrID)
  local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not f then return nil end
  local name, _, quality, ilvl, minLevel = DR.ItemInfo(linkOrID) -- #177: kept per item
  return name, quality, ilvl, minLevel
end

-- Feature: town stop (repair, sell junk, buy food and drink where the services are). #103: food and drink are cheap and mobs die fast in the first
-- levels: no supply errand below min_level (route.town.min_level, else settings.townSupplyLevel, else 6). Classes that need no drinks early
-- (no_drink_level): hunters, warriors, rogues, unless the profile's drink says otherwise.
local TOWN_DEFAULT = { repair_below = 0.6, min_free_slots = 6, drink = true, food = true, min_drinks = 20, min_food = 10,
  min_level = 6 }
local NO_DRINK_LEVEL = { HUNTER = 20, WARRIOR = 99, ROGUE = 99 }
local K = {
  TOWN_YD = 120,  -- this close to a repair NPC or innkeeper counts as in town
  TOWN_NEAR_YD = 300,  -- ... or the needed NPC is this close (out of combat)
  WELL_FED_EVERY = 5,
}
Live.TownK = K
local FLAG_FALLBACK = { REPAIR = 16384, INNKEEPER = 128, TRAINER = 16, VENDOR = 4, BANKER = 256, AUCTIONEER = 4096 } -- Classic npcFlags
local function hasFlag(flags, bit) return type(flags) == "number" and bit and floor(flags / bit) % 2 == 1 end

-- Every friendly repair NPC, innkeeper, trainer and vendor by UiMap, from QuestieDB, built once in slices.
-- new #29: also the bankers (bank) and auctioneers (ah), for DR.Chain's "in your bank" and "buy at the AH".
function Live:BuildServices()
  if self.services or self.servicesBuilding then return end
  self.servicesTry = GetTime()
  local NpcDB = _G.NpcDB
  if not (NpcDB and NpcDB.GetAllIds and NpcDB.Get) then self.status.town = "QuestieDB missing" return end
  local flags = (_G.LibQuestieDB and LibQuestieDB.Enum and LibQuestieDB.Enum.npcFlags) or FLAG_FALLBACK
  local REPAIR, INN = flags.REPAIR or FLAG_FALLBACK.REPAIR, flags.INNKEEPER or FLAG_FALLBACK.INNKEEPER
  local TRAINER = flags.TRAINER or FLAG_FALLBACK.TRAINER
  local BANK, AH = flags.BANKER or FLAG_FALLBACK.BANKER, flags.AUCTIONEER or FLAG_FALLBACK.AUCTIONEER
  -- any vendor buys junk (#42); the Classic bit only when the enum is the Classic one
  local VENDOR = flags.VENDOR or (REPAIR == FLAG_FALLBACK.REPAIR and FLAG_FALLBACK.VENDOR) or nil
  local faction = UnitFactionGroup("player") == "Horde" and "H" or "A"
  local idx = {}
  self.servicesBuilding = true
  local co = coroutine.create(function()
    local ids = NpcDB.GetAllIds()
    for n = 1, #ids do
      local id = ids[n]
      local f = qdb("NpcDB", id, "npcFlags")
      local repair, inn = hasFlag(f, REPAIR), hasFlag(f, INN)
      local bank, ah = hasFlag(f, BANK), hasFlag(f, AH)
      local vendor = VENDOR and hasFlag(f, VENDOR) or false
      local trainer = hasFlag(f, TRAINER) and qdb("NpcDB", id, "subName")
      if type(trainer) ~= "string" then trainer = nil end
      local sub = vendor and not trainer and qdb("NpcDB", id, "subName") or nil -- #105: tool vendors by subname
      if type(sub) ~= "string" then sub = nil end
      if repair or inn or trainer or vendor or bank or ah then
        local fr = qdb("NpcDB", id, "friendlyToFaction")
        local spawns = type(fr) == "string" and fr:find(faction, 1, true) and qdb("NpcDB", id, "spawns")
        if type(spawns) == "table" then
          local name = qdb("NpcDB", id, "name")
          for area, pts in pairs(spawns) do
            local ui = areaUi(area)
            if ui and type(pts) == "table" then
              local list = idx[ui] or {}
              idx[ui] = list
              for _, p in ipairs(pts) do
                if type(p) == "table" and p[1] and p[2] then
                  list[#list + 1] = { id = id, name = name, repair = repair, inn = inn, trainer = trainer,
                    vendor = vendor, sub = sub, x = p[1], y = p[2], bank = bank or nil, ah = ah or nil }
                end
              end
            end
          end
        end
      end
      if n % 300 == 0 then coroutine.yield() end
    end
  end)
  local function slice()
    local ok, err = coroutine.resume(co)
    if not ok then
      self.servicesBuilding = false
      DR:Error("live services", err)
      return
    end
    if coroutine.status(co) == "dead" then
      self.services, self.servicesBuilding = idx, false
      local n = 0
      for _ in pairs(idx) do n = n + 1 end
      self.status.town = format("services on %d maps", n)
    else
      C_Timer.After(0, DR.Safe("live services", slice))
    end
  end
  slice()
end

-- Inns and trainers for the navigator's Hearthstone and trainer advice (on Live: no new file-level locals).
-- GetBindLocation() name -> the innkeeper there (npc id; UiMap and percent from QuestieDB, used when the services
-- index isn't built or lacks the NPC). Alliance and neutral inns.
Live.INN_BY_BIND = {
  ["stormwind city"] = { npc = 6740, map = 1453, x = 60.4, y = 75.3 },
  ["goldshire"] = { npc = 295, map = 1429, x = 43.8, y = 65.8 },
  ["lakeshire"] = { npc = 6727, map = 1433, x = 21.9, y = 44.8 },
  ["darkshire"] = { npc = 6790, map = 1431, x = 73.9, y = 44.4 },
  ["sentinel hill"] = { npc = 8931, map = 1436, x = 52.9, y = 53.7 },
  ["ironforge"] = { npc = 5111, map = 1455, x = 18.1, y = 51.5 },
  ["kharanos"] = { npc = 1247, map = 1426, x = 47.4, y = 52.5 },
  ["thelsamar"] = { npc = 6734, map = 1432, x = 35.5, y = 48.4 },
  ["menethil harbor"] = { npc = 1464, map = 1437, x = 10.7, y = 61.0 },
  ["southshore"] = { npc = 2352, map = 1424, x = 51.2, y = 58.9 },
  ["aerie peak"] = { npc = 7744, map = 1425, x = 14.2, y = 41.6 },
  ["booty bay"] = { npc = 6807, map = 1434, x = 27.0, y = 77.3 },
  ["darnassus"] = { npc = 6735, map = 1457, x = 67.4, y = 15.7 },
  ["dolanaar"] = { npc = 6736, map = 1438, x = 55.6, y = 59.8 },
  ["auberdine"] = { npc = 6737, map = 1439, x = 37.0, y = 44.1 },
  ["astranaar"] = { npc = 6738, map = 1440, x = 37.0, y = 49.2 },
  ["theramore isle"] = { npc = 6272, map = 1445, x = 66.6, y = 45.2 },
  ["ratchet"] = { npc = 6791, map = 1413, x = 62.0, y = 39.4 },
  ["gadgetzan"] = { npc = 7733, map = 1446, x = 52.5, y = 27.9 },
  ["feathermoon stronghold"] = { npc = 7736, map = 1444, x = 31.0, y = 43.5 },
  ["nijel's point"] = { npc = 11103, map = 1443, x = 66.3, y = 6.5 },
  ["everlook"] = { npc = 11118, map = 1452, x = 61.4, y = 38.8 },
  ["stonetalon peak"] = { npc = 16458, map = 1442, x = 35.8, y = 5.7 },
}

-- The inn a bind name points at: {npc, name, map, x, y} or nil. The services index (QuestieDB
-- spawns) wins over the table's coordinates; a city bind ("Ironforge") also matches the only
-- innkeeper on the map of that name.
function Live:InnByBind(bind)
  if type(bind) ~= "string" or bind == "" then return nil end
  local known = self.INN_BY_BIND[bind:lower()]
  local svc = self.services
  if known and svc then
    for ui, list in pairs(svc) do
      for _, n in ipairs(list) do
        if n.id == known.npc then return { npc = n.id, name = n.name, map = ui, x = n.x, y = n.y } end
      end
    end
  end
  if known then
    return { npc = known.npc, name = self:NpcName(known.npc) or "the innkeeper", map = known.map, x = known.x, y = known.y }
  end
  if svc then
    for ui, list in pairs(svc) do
      if mapName(ui):lower() == bind:lower() then
        for _, n in ipairs(list) do
          if n.inn then return { npc = n.id, name = n.name, map = ui, x = n.x, y = n.y } end
        end
      end
    end
  end
  return nil
end

-- The nearest innkeeper on this map: {npc, name, map, x, y}, yards; nil before the index is built.
function Live:NearestInn(map, px, py)
  local list = map and px and self.services and self.services[map]
  if not list then return nil end
  local best, bestD
  for _, n in ipairs(list) do
    if n.inn then
      local d = dist01(map, px / 100, py / 100, n.x / 100, n.y / 100)
      if d and (not bestD or d < bestD) then best, bestD = n, d end
    end
  end
  if not best then return nil end
  return { npc = best.id, name = best.name, map = map, x = best.x, y = best.y }, bestD
end

-- The profession a trainer NPC teaches (QuestieDB subName "Blacksmithing Trainer" ...), or nil.
function Live:TrainerProfession(npc)
  local sub = npc and qdb("NpcDB", npc, "subName")
  if type(sub) ~= "string" then return nil end
  for prof, pats in pairs(PROF_TRAINER) do
    for _, pat in ipairs(pats) do
      if sub:find(pat, 1, true) then return prof end
    end
  end
  return nil
end

-- #101: the rank cap a trainer teaches up to, from its subName ("Journeyman Blacksmith" 150, "Expert
-- Blacksmith" 225, "Apprentice ..." 75, Forever's "Junior ... Trainer" 75, any other trainer 300); a string is the
-- subName itself. nil when unknown. (#235: Naowh's rank lists leave every Junior trainer out: Apprentice only.)
function Live:TrainerCap(npc)
  local sub = npc
  if type(npc) ~= "string" then sub = npc and qdb("NpcDB", npc, "subName") end
  if type(sub) ~= "string" or sub == "" then return nil end
  if sub:find("^Apprentice") or sub:find("^Junior") then return 75 end
  if sub:find("^Journeyman") then return 150 end
  if sub:find("^Expert") then return 225 end
  return 300
end

-- #101: the town errand's trainer test for profession p (and its next rank, rankName): a function(n) over the
-- services index. The rank's trainers (Naowh's list, plus one seen teaching it) when Naowh has one; else its read
-- offer (DingRushDB.offers, Craft.Teaches); else the subName match unless its subName rank is below.
function Live:TrainMatch(p, rankName)
  local pats = PROF_TRAINER[p.name] or {}
  local C, want, allow = DR.Craft, nil, nil
  if rankName and C and C.RankWant and C.TrainersFor then
    local okW, w = pcall(C.RankWant, p.name, (p.max or 0) + 75)
    want = okW and type(w) == "table" and w or nil
    local okL, list, _, ranked = pcall(C.TrainersFor, p.name, want)
    if want and okL and ranked and type(list) == "table" then
      allow = {}
      for _, s in ipairs(list) do if s.npc then allow[s.npc] = true end end
    end
  end
  return function(n)
    if not n.trainer then return false end
    if allow then return allow[n.id] == true end
    if want and n.id and C.Teaches then
      local has = C.Teaches(n.id, want)
      if has ~= nil then return has end -- its offer was read
    end
    if want then
      local cap = self:TrainerCap(n.trainer)
      if cap and cap < want.rank then return false end
    end
    for _, pat in ipairs(pats) do if n.trainer:find(pat, 1, true) then return true end end
    return false
  end
end

-- Is a trainer for this profession within `yards` of the player (same map)?
function Live:NearTrainer(prof, yards)
  local map, px, py = DR.Pos()
  local list = map and px and self.services and self.services[map]
  if not list then return false end
  for _, n in ipairs(list) do
    if n.trainer then
      for _, pat in ipairs(PROF_TRAINER[prof] or {}) do
        if n.trainer:find(pat, 1, true) then
          local d = dist01(map, px / 100, py / 100, n.x / 100, n.y / 100)
          if d and d <= yards then return true end
        end
      end
    end
  end
  return false
end

-- Food and drink in the bags (Consumable / Food & Drink; the item's spell says which).
function Live:RefreshFood(now)
  -- #182: the bags change only with an event (bagsChanged clears foodT); Live.BAG_SEC heals a missed one
  if self.foodT and now - self.foodT < (Live.noMemo and 10 or Live.BAG_SEC) then return end
  self.foodT = now
  local drinks, foods = 0, 0
  local buff -- the biggest stack of Well Fed food: {itemID, count, bag, slot}
  for bag = 0, 4 do
    for slot = 1, numSlots(bag) do
      local info = bagInfo(bag, slot)
      if info then
        local classID, sub = itemInstant(info.itemID)
        if classID == 0 and sub == 5 and self:IsBuffFood(info.itemID, bag, slot) then
          local n = info.stackCount or 1
          if not buff or n > buff.count then buff = { itemID = info.itemID, count = n, bag = bag, slot = slot } end
        end
        if classID == 0 and sub == 5 then
          local spell = (C_Item and C_Item.GetItemSpell or GetItemSpell)
          local sname = spell and spell(info.itemID)
          local n = info.stackCount or 1
          if sname == "Drink" then drinks = drinks + n
          elseif sname == "Food" then foods = foods + n
          else drinks, foods = drinks + n, foods + n end -- both, or unknown
        end
      end
    end
  end
  self.drinks, self.foods = drinks, foods
  self.buffFood = buff
end

-- Well Fed upkeep (issue #5): the buff from cooked food. Known Classic buff foods, and any food
-- whose tooltip says "well fed" (C_TooltipInfo), cached per item.
local WELL_FED_SPELL = 19705 -- "Well Fed" (one of many ranks; used for the localized name)
local WELL_FED_ICON = 136000 -- Interface\Icons\Spell_Misc_Food
local BUFF_FOOD = {
  [724] = true, [1082] = true, [2680] = true, [2683] = true, [2684] = true, [2687] = true, [2888] = true,
  [3220] = true, [3662] = true, [3663] = true, [3664] = true, [3666] = true, [3726] = true, [3727] = true,
  [3728] = true, [3729] = true, [4457] = true, [5474] = true, [5476] = true, [5477] = true, [5478] = true,
  [5479] = true, [5480] = true, [5525] = true, [5527] = true, [6888] = true, [12209] = true, [12210] = true,
  [12212] = true, [12213] = true, [12214] = true, [13927] = true, [13928] = true, [13929] = true,
  [13931] = true, [13934] = true, [16766] = true, [17197] = true, [17222] = true, [18045] = true,
  [20452] = true, [21023] = true,
}
local buffFoodCache = {}

function Live:IsBuffFood(id, bag, slot)
  if BUFF_FOOD[id] then return true end
  local c = buffFoodCache[id]
  if c ~= nil then return c end
  if not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then return false end
  local ok, data = pcall(C_TooltipInfo.GetBagItem, bag, slot)
  local hit = false
  if ok and type(data) == "table" and type(data.lines) == "table" then
    for _, l in ipairs(data.lines) do
      local t = l.leftText
      if okv(t) and type(t) == "string" and t:lower():find("well fed", 1, true) then hit = true break end
    end
    buffFoodCache[id] = hit -- only cache a tooltip that was there
  end
  return hit
end

function Live:WellFedName()
  if not self.wellFedName then
    local f = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
    local ok, n = pcall(f or function() end, WELL_FED_SPELL)
    self.wellFedName = (ok and okv(n) and type(n) == "string" and n ~= "") and n or "Well Fed"
  end
  return self.wellFedName
end

-- true / false, or nil when auras can't be read (in combat on Forever, API missing).
function Live:HasWellFed()
  if inCombat() or not C_UnitAuras or DR.U.aurasSecret() then return nil end
  local name = self:WellFedName()
  if C_UnitAuras.GetAuraDataBySpellName then
    local ok, a = pcall(C_UnitAuras.GetAuraDataBySpellName, "player", name, "HELPFUL")
    if ok and type(a) == "table" then return true end
  end
  if not C_UnitAuras.GetAuraDataByIndex then return nil end
  for i = 1, 40 do
    if DR.U.aurasSecret(i, "HELPFUL") then return nil end
    local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
    if not ok then return nil end
    if type(a) ~= "table" then break end
    local n, icon = DR.Plain(a.name), DR.Plain(a.icon)
    if n == name or icon == WELL_FED_ICON then return true end
  end
  return false
end

function Live:TickWellFed(out, now)
  local s = self.step
  if busy() or inCombat() then return end
  -- only where kills happen: a COMPLETE or GRIND step, or no route at all
  if s and s.type ~= "COMPLETE" and s.type ~= "GRIND" and s.type ~= "DUNGEON" then return end
  -- #182: the auras are read again on a player UNIT_AURA (DR.Gen.aura), at least every Live.BAG_SEC
  local ag = DR.Gen.aura or 0
  if not self.wellFedT or self.wellFedG ~= ag or now - self.wellFedT >= (Live.noMemo and K.WELL_FED_EVERY or Live.BAG_SEC) then
    self.wellFedT, self.wellFedG = now, ag
    self.wellFed = self:HasWellFed()
  end
  if self.wellFed ~= false then return end
  -- #77: XP-buff food in the bags: XPBuff.lua's nudge names it (and knows when kills are ahead)
  local okX, hasX = pcall(function() return DR.XPBuff and DR.XPBuff:HasFood() end)
  if okX and hasX then return end
  self:RefreshFood(now)
  local food = self.buffFood
  if food then
    local name = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(food.itemID)) or itemFull(food.itemID)
    out[#out + 1] = { text = format("Eat %s for %s", tostring(name or "your buff food"), self:WellFedName()),
      c = COLOR.mild, prio = 30, kind = "wellfed" }
    return
  end
  -- none in the bags: worth a word only where you can do something about it
  local resting = IsResting and DR.Plain(IsResting())
  if resting then
    local cook = self.skills and self.skills.Cooking
    out[#out + 1] = { text = format("No %s food: %s", self:WellFedName(),
      cook and "cook some here or buy it at the Auction House" or "buy some at the Auction House"),
      c = COLOR.mild, prio = 15, kind = "wellfed" }
  end
end

function Live:RefreshUpkeep(now)
  -- #182: bags and durability change only with an event (bagsChanged, UPDATE_INVENTORY_DURABILITY clear upkeepT)
  if self.upkeepT and now - self.upkeepT < (Live.noMemo and 5 or Live.BAG_SEC) then return end
  self.upkeepT = now
  local lowest, sum, nDur
  if GetInventoryItemDurability then
    sum, nDur = 0, 0
    for slot = 1, 18 do
      local cur, mx = GetInventoryItemDurability(slot)
      cur, mx = DR.Plain(cur), DR.Plain(mx)
      if type(cur) == "number" and type(mx) == "number" and mx > 0 then
        local p = cur / mx
        if not lowest or p < lowest then lowest = p end
        sum, nDur = sum + p, nDur + 1
      end
    end
  end
  self.durability = lowest
  self.durabilityAvg = (nDur and nDur > 0) and sum / nDur or nil -- #42: < 30 % on average is urgent
  local free, total
  local getFree = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
  if getFree then
    free = 0
    for bag = 0, 4 do
      local n, bagType = getFree(bag)
      if n and (bagType == nil or bagType == 0) then
        free = free + n
        total = (total or 0) + (tonumber(numSlots(bag)) or 0) -- (the file's own slot count: #186 scan ceiling)
      end
    end
  end
  self.freeSlots, self.totalSlots = free, total
  -- new #128: how fast the bags fill (slots lost in the last 15 min), for the vendor stop's timing
  if free then
    local h = self.freeHist
    if type(h) ~= "table" then h = {}; self.freeHist = h end
    local last = h[#h]
    if not last or last.free ~= free then
      h[#h + 1] = { t = now, free = free }
      while #h > 1 and now - h[1].t > 900 do table.remove(h, 1) end
    end
  end
  -- #103, #756: the slots with a vendor mark (red X, greys included); nil when the bag API can't say
  if C_Container and C_Container.GetContainerItemInfo then
    self.junkCount = self:RoomScan(now).vendor
  else
    self.junkCount = nil
  end
end

-- #153: the locals the later parts of Live use (each re-localizes them from Live._)
Live._.bagInfo, Live._.numSlots, Live._.itemInstant, Live._.itemFull = bagInfo, numSlots, itemInstant, itemFull
Live._.TOWN_DEFAULT, Live._.NO_DRINK_LEVEL = TOWN_DEFAULT, NO_DRINK_LEVEL
