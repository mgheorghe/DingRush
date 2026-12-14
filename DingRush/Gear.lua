-- DingRush gear goals (#44): which slot to fill next and how, from GearQuest Forever's ranks for your class, spec
-- and level, limited to what you can reach (craft, buy, a quest reward, a dungeon on the route), and the Commerce
-- Authority crate loop that earns Merchant's Favor for plans. GearQuest is optional (#34): no goals without it.

local _, DR = ...

local Gear = {}
DR.Gear = Gear
Gear._ = {} -- locals shared with the gear/ parts

local floor, ceil, min, max, huge, sqrt, abs = math.floor, math.ceil, math.min, math.max, math.huge, math.sqrt, math.abs
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tsort, tconcat = table.sort, table.concat

local DOT = " \194\183 "
local CACHE_SEC = 5
local SLICE_ROWS = 5000        -- GearQuest rows parsed per frame
local K = {
  BAND = 4,  -- levels ahead kept in the index
  SKILL_WINDOW = 30,  -- craft goals at most this many skill points away
  UNRANKED_TOP = 10,  -- an unranked equipped item is replaced only by a top-10 pick
  SCORE_GAIN = 1.05,  -- a goal must beat the equipped item's score by 5 %
  ERRAND_YD = 250,  -- the intake or plan vendor takes the arrow this close
  ROUTE_NEAR_YD = 400,  -- a route stop this close to the camp counts as passing it
}
Gear.K = K

Gear.FAVOR = 3402
local FAVOR_NAME = "Merchant's Favor"

local SLOT_INV = { Back = { 15 }, Chest = { 5 }, Feet = { 8 }, Finger = { 11, 12 }, Hands = { 10 }, Head = { 1 },
  Legs = { 7 }, MainHand = { 16 }, Neck = { 2 }, Ranged = { 18 }, SecondaryHand = { 17 }, Shoulder = { 3 },
  Trinket = { 13, 14 }, Waist = { 6 }, Wrist = { 9 } }
local SLOT_LABEL = { MainHand = "Main hand", SecondaryHand = "Off hand" }
local LINE = { Blacksmithing = 164, Leatherworking = 165, Alchemy = 171, Cooking = 185, Tailoring = 197,
  Engineering = 202, Enchanting = 333, ["First Aid"] = 129, Mining = 186 }
local STAT_LABEL = { sta = "stamina", str = "strength", agi = "agility", int = "intellect", spi = "spirit",
  defense = "defense", damageDone = "spell power", sp = "spell power", heal = "healing", ap = "attack power",
  crit = "crit", hit = "hit", dodge = "dodge", parry = "parry", blockValue = "block value", armor = "armor" }
local STAT_KEY = { ITEM_MOD_STAMINA_SHORT = "sta", ITEM_MOD_STRENGTH_SHORT = "str", ITEM_MOD_AGILITY_SHORT = "agi",
  ITEM_MOD_INTELLECT_SHORT = "int", ITEM_MOD_SPIRIT_SHORT = "spi", ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = "defense",
  ITEM_MOD_SPELL_POWER_SHORT = "damageDone", ITEM_MOD_ATTACK_POWER_SHORT = "ap" }
local STAT_ORDER = { "damageDone", "sp", "heal", "defense", "str", "agi", "int", "spi", "sta", "ap", "crit", "hit",
  "dodge", "parry", "blockValue" }
-- Why a stat matters for a spec, when it isn't obvious.
local STAT_NOTE = { PALADIN = { protection = { damageDone = "threat", sp = "threat" } } }

-- Azeroth Commerce Authority (Alliance, Redridge) and Durotar Supply and Logistics (Horde, Barrens), WoW Forever 1.60.1:
-- Waylaid Crates (mob drops) are filled with gathered or crafted goods into a Sealed Crate, turned in for Merchant's Favor
-- (currency 3402; 5-20 gathered, 10-40 crafted by tier), which the camp's recipe vendors take. Per camp: intake NPC, vendors.
local CAMP = {
  A = { name = "Azeroth Commerce Authority", place = "Three Corners", map = 1433,
    intake = { npc = 256390, name = "Marcy Baker", map = 1433, x = 9.7, y = 70.9 } },
  H = { name = "Durotar Supply and Logistics", place = "the Crossroads", map = 1413,
    intake = { npc = 256386, name = "Dokimi", map = 1413, x = 50.1, y = 29.4 } },
}
-- npc -> {side, name, map, x, y} (Naowh Forever RecipeData; QuestieDB marks Stondry Alliance)
local FAVOR_VENDOR = {
  [256729] = { "A", "Nina Surefire", 1433, 10.8, 72.4 }, [256730] = { "A", "Stondry Darkhammer", 1433, 10.2, 74.2 },
  [256731] = { "A", "Kalsey Sanden", 1433, 10.8, 72.4 }, [256732] = { "A", "Alynsia", 1433, 11.2, 71.4 },
  [256733] = { "A", "Fritz Fizzle", 1433, 10.4, 74.2 },
  [248196] = { "H", "Apothecary Durelle", 1413, 49.8, 29.4 }, [248197] = { "H", "Gor'mak", 1413, 49.8, 29.6 },
  [248198] = { "H", "Aza'bek", 1413, 49.6, 29.2 }, [248199] = { "H", "Beneris", 1413, 49.6, 29.8 },
  [248200] = { "H", "Fizzlefuse", 1413, 49.8, 29.6 }, [248201] = { "H", "Pawani", 1413, 49.6, 29.6 },
  [248202] = { "H", "Jim'bek", 1413, 49.6, 29.4 },
}
-- Plan prices seen on the vendor (Stondry Darkhammer, 2026-11-22): Boots and Silvered Chain Helm, 30 each.
local KNOWN_COST = { [251355] = 30, [251356] = 30, [251357] = 30, [251358] = 30, [251359] = 30,
  [251380] = 30, [251381] = 30, [251382] = 30, [251383] = 30, [251384] = 30 }

-- Waylaid Crates: item -> {label, favor, crafted}. Labels from the fills; 248683 and 248689 seen in game.
local CRATE = {
  [248682] = { "Apprentice Herbs", 5 }, [248683] = { "Apprentice Ore", 5 }, [248684] = { "Apprentice Textiles", 5 },
  [248685] = { "Apprentice Curiosities", 5 }, [248686] = { "Journeyman Herbs", 10 }, [248687] = { "Journeyman Ore", 10 },
  [248688] = { "Journeyman Textiles", 10 }, [248689] = { "Journeyman Curiosities", 10 },
  [248690] = { "Earthly Expert Herbs", 15 }, [248691] = { "Flowering Expert Herbs", 15 }, [248692] = { "Expert Ore", 15 },
  [248693] = { "Expert Textiles", 15 }, [248694] = { "Expert Curiosities", 15 },
  [248695] = { "Earthly Artisan Herbs", 20 }, [248696] = { "Flowering Artisan Herbs", 20 }, [248697] = { "Artisan Ore", 20 },
  [248698] = { "Artisan Textiles", 20 }, [248699] = { "Artisan Curiosities", 20 },
  [248702] = { "Apprentice Fabrics", 10, true }, [248703] = { "Apprentice Ingots", 10, true }, [248704] = { "Apprentice Parts", 10, true },
  [248705] = { "Journeyman Fabrics", 20, true }, [248706] = { "Journeyman Ingots", 20, true }, [248707] = { "Journeyman Parts", 20, true },
  [248708] = { "Expert Fabrics", 30, true }, [248709] = { "Expert Ingots", 30, true }, [248710] = { "Expert Parts", 30, true },
  [248711] = { "Artisan Fabrics", 40, true }, [248712] = { "Artisan Ingots", 40, true }, [248713] = { "Artisan Parts", 40, true },
}
-- What each crate takes, {{item, count}, ...}: Naowh's ns.WaylaidCrates when it's loaded, else this copy (Naowh
-- Forever WaylaidCratesData, build 1.60.1.70888).
local FILLS = {
  [248682] = { { 2447, 20 }, { 765, 20 }, { 2449, 10 }, { 785, 10 }, { 2450, 10 } },
  [248683] = { { 2770, 20 }, { 2771, 20 } },
  [248684] = { { 2589, 40 }, { 2318, 20 } },
  [248685] = { { 10940, 20 }, { 10939, 4 }, { 10978, 6 }, { 11084, 2 } },
  [248686] = { { 3820, 10 }, { 2453, 10 }, { 3355, 10 }, { 3369, 10 }, { 3356, 10 } },
  [248687] = { { 2775, 10 }, { 2772, 20 } },
  [248688] = { { 2592, 20 }, { 4306, 40 }, { 2319, 20 } },
  [248689] = { { 11083, 20 }, { 11082, 4 }, { 11138, 6 }, { 11139, 2 } },
  [248690] = { { 3357, 20 }, { 3818, 10 }, { 3821, 10 }, { 3358, 10 } },
  [248691] = { { 3819, 10 }, { 4625, 10 }, { 8831, 20 }, { 8836, 10 } },
  [248692] = { { 2776, 10 }, { 3858, 20 } },
  [248693] = { { 4338, 40 }, { 4234, 20 } },
  [248694] = { { 11137, 20 }, { 11135, 4 }, { 11177, 6 }, { 11178, 2 } },
  [248695] = { { 13464, 10 }, { 8838, 20 }, { 8839, 10 }, { 8845, 10 }, { 8846, 10 } },
  [248696] = { { 13463, 20 }, { 13465, 20 }, { 13466, 20 }, { 13467, 20 } },
  [248697] = { { 7911, 10 }, { 10620, 20 }, { 11370, 20 } },
  [248698] = { { 14047, 40 }, { 4304, 20 }, { 8170, 20 } },
  [248699] = { { 11176, 20 }, { 11175, 4 }, { 14343, 6 }, { 14344, 2 } },
  [248702] = { { 4231, 2 }, { 2996, 20 } },
  [248703] = { { 2840, 20 }, { 3576, 20 }, { 2841, 10 } },
  [248704] = { { 4359, 16 }, { 4361, 16 }, { 4363, 4 } },
  [248705] = { { 2997, 6 }, { 4305, 10 }, { 4233, 2 } },
  [248706] = { { 2842, 10 }, { 3575, 20 } },
  [248707] = { { 4371, 8 }, { 4375, 7 }, { 4382, 4 }, { 10558, 45 } },
  [248708] = { { 4339, 8 }, { 4236, 2 } },
  [248709] = { { 3860, 20 }, { 3859, 15 }, { 3577, 10 } },
  [248710] = { { 4387, 8 }, { 10559, 5 }, { 10560, 12 }, { 10561, 5 } },
  [248711] = { { 14048, 8 }, { 8172, 2 } },
  [248712] = { { 11371, 2 }, { 6037, 10 }, { 12359, 20 } },
  [248713] = { { 15994, 5 }, { 18631, 5 }, { 16000, 2 } },
}
-- Turn-ins at the intake: item -> {quest, favor low, favor high}. The quest IDs are QuestieDB's
-- objectives; which Sealed crate is the gathered one and which the crafted one isn't known, so
-- the favor is a range until a turn-in is seen (DingRushLog.gear.favorByQuest).
local SEALED = {
  [248765] = { 91899, 5, 10 }, [248770] = { 91904, 5, 10 },     -- Sealed Apprentice Crate
  [248766] = { 91900, 10, 20 }, [248771] = { 91905, 10, 20 },   -- Sealed Journeyman Crate
  [262917] = { 93862, 0, 0 },                                   -- Notarized Shipping Container (Crate Return)
  [280179] = { 98247, 50, 50, once = true },                    -- Shipping Label (one time)
}
local SEALED_QUEST = {}
for item, s in pairs(SEALED) do SEALED_QUEST[s[1]] = item end

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local num = DR.U.num
local function GQ() local g = _G.GearQuest; return type(g) == "table" and type(g.Data) == "table" and g or nil end
local function NF() local ns = _G.NaowhForever; return type(ns) == "table" and ns or nil end
local function side() local f = UnitFactionGroup and UnitFactionGroup("player"); return f == "Horde" and "H" or "A" end
local function faction() return side() == "H" and "Horde" or "Alliance" end
local myLevel = DR.U.level
local function classFile() local _, c = UnitClass("player"); return type(c) == "string" and c or nil end
local function inCombat() return InCombatLockdown and InCombatLockdown() or false end

local function saved()
  if type(DingRushLog) ~= "table" then return nil end
  DingRushLog.gear = type(DingRushLog.gear) == "table" and DingRushLog.gear or {}
  local g = DingRushLog.gear
  g.prices = type(g.prices) == "table" and g.prices or {}
  g.favorByQuest = type(g.favorByQuest) == "table" and g.favorByQuest or {}
  return g
end

local function itemName(id)
  if not id then return nil end
  if C_Item and C_Item.GetItemNameByID then
    local ok, v = pcall(C_Item.GetItemNameByID, id)
    if ok and type(v) == "string" and v ~= "" then return v end
  end
  if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
  return nil
end

local function count(id, bank)
  if not (id and C_Item and C_Item.GetItemCount) then return 0 end
  local ok, v = pcall(C_Item.GetItemCount, id, bank and true or false)
  return ok and num(v) or 0
end

local function mapName(map)
  if not (map and C_Map and C_Map.GetMapInfo) then return nil end
  local ok, info = pcall(C_Map.GetMapInfo, map)
  return ok and type(info) == "table" and info.name or nil
end

-- yards between two map points (percent), nil on another continent
local function yards(m1, x1, y1, m2, x2, y2)
  return DR.Geo.Dist(m1, x1, y1, m2, x2, y2) -- #181: DR.Geo's cached map transforms
end
local function fmtYd(d) return d >= 1000 and format("%.1f km", d / 1000) or format("%d yd", floor(d + 0.5)) end

-- Your professions: name -> {rank, max}
local function professions()
  local out = {}
  local UI = DR.UI
  if UI and UI.ReadProfessions then
    local ok, list = pcall(UI.ReadProfessions)
    for _, p in ipairs(ok and type(list) == "table" and list or {}) do
      if p.name then out[p.name] = { rank = num(p.rank) or 0, max = num(p.max) or 0 } end
    end
  end
  return out
end

-- Merchant's Favor: held (number or nil when the client can't say), name
function Gear:Favor()
  local C = C_CurrencyInfo
  if not C then return nil, FAVOR_NAME end
  if C.GetCurrencyInfo then
    local ok, info = pcall(C.GetCurrencyInfo, Gear.FAVOR)
    if ok and type(info) == "table" and num(info.quantity) and (info.name == nil or info.name ~= "") then
      return num(info.quantity), type(info.name) == "string" and info.name or FAVOR_NAME
    end
  end
  if C.GetCurrencyListSize and C.GetCurrencyListInfo then
    local ok, n = pcall(C.GetCurrencyListSize)
    for i = 1, ok and num(n) or 0 do
      local okI, info = pcall(C.GetCurrencyListInfo, i)
      if okI and type(info) == "table" and info.name == FAVOR_NAME then return num(info.quantity), FAVOR_NAME end
    end
  end
  return nil, FAVOR_NAME
end

-- {amount, observed = true when seen at the vendor} for a plan sold for Favor, or nil when nothing is known.
local function planCost(item)
  local g = saved()
  local seen = g and g.prices[item]
  if type(seen) == "table" and num(seen.amount) then return { amount = num(seen.amount), observed = true } end
  if KNOWN_COST[item] then return { amount = KNOWN_COST[item] } end
  return nil
end

-- At a merchant: remember what its items cost in Merchant's Favor.
function Gear:LearnMerchant()
  local g = saved()
  if not (g and GetMerchantNumItems and GetMerchantItemCostInfo and GetMerchantItemCostItem) then return end
  local okN, n = pcall(GetMerchantNumItems)
  local npc
  if UnitGUID then
    local guid = UnitGUID("npc")
    npc = type(guid) == "string" and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")) or nil
  end
  for i = 1, okN and num(n) or 0 do
    local okI, item = pcall(function() return GetMerchantItemID and GetMerchantItemID(i) end)
    local okC, nCost = pcall(GetMerchantItemCostInfo, i)
    if okI and num(item) and okC and num(nCost) and nCost > 0 then
      for j = 1, nCost do
        local okV, _, value, _, currency = pcall(GetMerchantItemCostItem, i, j)
        if okV and currency == FAVOR_NAME and num(value) then
          g.prices[num(item)] = { amount = num(value), npc = npc, t = time() }
        end
      end
    end
  end
  Gear.cache, Gear.gen = nil, Gear.gen + 1 -- #183: what the goals rest on changed (the advice memos see Gear.gen)
end

---------------------------------------------------------------------------
-- GearQuest index: rows of your spec, faction and level band, by slot name
---------------------------------------------------------------------------
local function tables(class)
  if class == "PALADIN" then return "paladinPicks", "itemFacts" end
  local c = class:lower()
  return c .. "Picks", c .. "ItemFacts"
end

-- GearQuest Forever (global GearQuest; class data GearQuestForever_<CLASS>): Data.<picks>Packed = {slots, specs, rows =
-- {[faction] = "item slot lo hi rank spec score extra\n..."}}; Data.<facts>[item], Data.itemStats[item], CraftRecipes[item].
-- Paladin's tables are unprefixed (paladinPicks, itemFacts); the others are <class>Picks and <class>ItemFacts.
local function packed(G, class)
  local picks = tables(class)
  local p = G.Data[picks .. "Packed"]
  if type(p) ~= "table" and not Gear.loadTried and G.Data.EnsureClassLoaded and not inCombat() then
    Gear.loadTried = true
    pcall(G.Data.EnsureClassLoaded, G.Data, class)
    p = G.Data[picks .. "Packed"]
  end
  return type(p) == "table" and type(p.rows) == "table" and type(p.slots) == "table" and type(p.specs) == "table" and p or nil
end

-- GearQuest's spec ID ("protection"): its own choice, else the route's spec.
function Gear:Spec()
  local G = GQ()
  if G and type(G.Spec) == "table" and G.Spec.GetEffectiveSpec then
    local ok, s = pcall(G.Spec.GetEffectiveSpec, G.Spec)
    if ok and type(s) == "string" and s ~= "" then return s end
  end
  local route = DR.Nav and DR.Nav.route
  local s = type(route) == "table" and route.spec
  if type(s) == "string" and s ~= "" then return (s:lower():gsub("%s+", "_")) end
  return nil
end

local ROW = "^(%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%S+) (%d+)\n?"

-- Parse SLICE_ROWS rows; done when the text ends. Each slice is its own timer callback.
local function parseSlice(job)
  local text, find, tn = job.text, string.find, tonumber
  local pos, n = job.pos, 0
  while n < SLICE_ROWS do
    local _, e, item, slot, lo, hi, rank, spec, score = find(text, ROW, pos)
    if not e then job.done = true break end
    pos, n = e + 1, n + 1
    if tn(spec) == job.spec then
      lo, hi = tn(lo), tn(hi)
      if hi >= job.level and lo <= job.level + K.BAND then
        local sn = job.slots[tn(slot)]
        if sn then
          local list = job.out[sn] or {}
          job.out[sn] = list
          list[#list + 1] = { item = tn(item), lo = lo, hi = hi, rank = tn(rank), score = tn(score) or 0 }
        end
      end
    end
  end
  job.pos = pos
end

-- The index for now, or nil while it's being built (or there's no GearQuest data).
function Gear:Index()
  local G = GQ()
  local class = classFile()
  if not (G and class) then self.status = "GearQuest not loaded"; return nil end
  local spec = self:Spec()
  local p = packed(G, class)
  if not p then self.status = "no GearQuest class data for " .. class; return nil end
  local specIdx
  for i, s in ipairs(p.specs) do if s == spec then specIdx = i end end
  if not specIdx then self.status = "GearQuest has no spec " .. tostring(spec); return nil end
  local fac, level = faction(), myLevel()
  local key = format("%s:%s:%s:%d", class, fac, spec, level)
  local idx = self.index
  if idx and idx.key == key and idx.done then return idx end
  if idx and idx.key == key then return nil end -- building
  local text = p.rows[fac]
  if type(text) ~= "string" then self.status = "GearQuest has no " .. fac .. " rows"; return nil end
  local _, facts = tables(class)
  local job = { key = key, text = text, pos = 1, spec = specIdx, level = level, slots = p.slots, out = {},
    facts = type(G.Data[facts]) == "table" and G.Data[facts] or {}, specName = spec, class = class }
  self.index = job
  self.status = "indexing GearQuest"
  local function run()
    if self.index ~= job then return end
    parseSlice(job)
    if job.done then
      job.text = nil
      self.status = "ok"
      self.cache, Gear.gen = nil, Gear.gen + 1
    elseif C_Timer and C_Timer.After then
      C_Timer.After(0, DR.Safe("gear index", run))
    else
      return run()
    end
  end
  run()
  return job.done and job or nil
end

Gear._.DOT, Gear._.CACHE_SEC, Gear._.K, Gear._.FAVOR_NAME = DOT, CACHE_SEC, K, FAVOR_NAME
Gear._.SLOT_INV, Gear._.SLOT_LABEL, Gear._.LINE, Gear._.STAT_LABEL = SLOT_INV, SLOT_LABEL, LINE, STAT_LABEL
Gear._.STAT_KEY, Gear._.STAT_ORDER, Gear._.STAT_NOTE = STAT_KEY, STAT_ORDER, STAT_NOTE
Gear._.CAMP, Gear._.FAVOR_VENDOR, Gear._.CRATE, Gear._.FILLS = CAMP, FAVOR_VENDOR, CRATE, FILLS
Gear._.SEALED, Gear._.SEALED_QUEST, Gear._.num, Gear._.GQ = SEALED, SEALED_QUEST, num, GQ
Gear._.NF, Gear._.side, Gear._.faction, Gear._.myLevel, Gear._.inCombat = NF, side, faction, myLevel, inCombat
Gear._.saved, Gear._.itemName, Gear._.count, Gear._.mapName = saved, itemName, count, mapName
Gear._.yards, Gear._.fmtYd, Gear._.professions, Gear._.planCost = yards, fmtYd, professions, planCost
