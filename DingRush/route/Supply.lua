-- DingRush class supplies (#124): ammo, hunter pet food, class reagents and rogue poisons, planned against the
-- route the way the town errands plan food and repairs (#42, #103): what the stretch to the next vendor uses, bought
-- at a stop the route makes. Also bags (#128), recipe patterns (#20) and ProfGate (#131).

local _, DR = ...

local Supply = {}
DR.Supply = Supply
Supply._ = {} -- locals shared with the supply/ parts

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall

Supply.RULES = {
  urgentKills = 8,      -- ammo for this few kills, with fights ahead: urgent (the cheapest vendor in reach)
  lowKills = 40,        -- the "about N kills left" line from here down
  lowSec = 1800,        -- ... and "about 20 min left" for the per-hour supplies
  reserveKills = 10,    -- ammo kept on top of the stretch's need
  shortSafety = 1.1,    -- short: what is left at the vendor < 1.1 x the stretch's need
  buySafety = 1.25,     -- buy 1.25 x the stretch's need
  priorN = 15,          -- the shots-per-kill prior weighs as much as 15 measured kills
  decayKills = 400,     -- measured kills past this: halve both counts (the rate follows the level)
  killsPerMin = 1.2,    -- a kill step without kills or XP
  dungeonPerMin = 2,
  afterRouteSec = 2700, -- play assumed after the route's last step
  hereYd = 120,         -- a vendor this close: you can buy here
  stopYd = 80,          -- a vendor this close to a route stop: the stop has one (Live.TOWN_RULES.stopNpcYd)
  snoozeSec = 600,      -- a merchant with the item opened and closed: the errand rests 10 min
  walkSec = 5,          -- the route walk is rebuilt this often (or on a step change)
  planSec = 2,
  walkSteps = 150,
  foodBelow = 20,       -- pet food counts while its level is at most 20 below yours
  sepSec = 600,         -- two vendor stops this close in time with no kill between are one visit
  minStretchSec = 3600, -- leave a vendor with at least an hour's worth (a route that keeps passing vendors)
  patSnoozeSec = 1800,  -- #20: a pattern you looked at and left: the errand rests half an hour
}
local R = Supply.RULES

-- Every supply item: name, required level (fallback for SupplyData), price in copper per purchase of `per` (an
-- estimate until a merchant window shows the real one, learned per item).
-- tools/supplies.py reads the ids between the markers. @@items
Supply.ITEM = {
  -- ammo: arrows for bows and crossbows, bullets for guns (200 per purchase)
  [2512] = { "Rough Arrow", req = 1, price = 10, per = 200, ammo = "arrow" },
  [2515] = { "Sharp Arrow", req = 10, price = 50, per = 200, ammo = "arrow" },
  [3030] = { "Razor Arrow", req = 25, price = 300, per = 200, ammo = "arrow" },
  [11285] = { "Jagged Arrow", req = 40, price = 1000, per = 200, ammo = "arrow" },
  [19316] = { "Ice Threaded Arrow", req = 51, price = 2000, per = 200, ammo = "arrow" },
  [2516] = { "Light Shot", req = 1, price = 10, per = 200, ammo = "bullet" },
  [2519] = { "Heavy Shot", req = 10, price = 50, per = 200, ammo = "bullet" },
  [3033] = { "Solid Shot", req = 25, price = 300, per = 200, ammo = "bullet" },
  [11284] = { "Accurate Slugs", req = 40, price = 1000, per = 200, ammo = "bullet" },
  [19317] = { "Ice Threaded Bullet", req = 51, price = 2000, per = 200, ammo = "bullet" },
  -- pet food by diet (one per purchase)
  [117] = { "Tough Jerky", req = 1, price = 25, per = 1 },
  [2287] = { "Haunch of Meat", req = 5, price = 125, per = 1 },
  [3770] = { "Mutton Chop", req = 15, price = 500, per = 1 },
  [3771] = { "Wild Hog Shank", req = 25, price = 1000, per = 1 },
  [4599] = { "Cured Ham Steak", req = 35, price = 1600, per = 1 },
  [8952] = { "Roasted Quail", req = 45, price = 2000, per = 1 },
  [787] = { "Slitherskin Mackerel", req = 1, price = 25, per = 1 },
  [4592] = { "Longjaw Mud Snapper", req = 5, price = 125, per = 1 },
  [4593] = { "Bristle Whisker Catfish", req = 15, price = 500, per = 1 },
  [4594] = { "Rockscale Cod", req = 25, price = 1000, per = 1 },
  [21552] = { "Striped Yellowtail", req = 35, price = 1600, per = 1 },
  [8957] = { "Spinefin Halibut", req = 45, price = 2000, per = 1 },
  [4540] = { "Tough Hunk of Bread", req = 1, price = 25, per = 1 },
  [4541] = { "Freshly Baked Bread", req = 5, price = 125, per = 1 },
  [4542] = { "Moist Cornbread", req = 15, price = 500, per = 1 },
  [4544] = { "Mulgore Spice Bread", req = 25, price = 1000, per = 1 },
  [4601] = { "Soft Banana Bread", req = 35, price = 1600, per = 1 },
  [8950] = { "Homemade Cherry Pie", req = 45, price = 2000, per = 1 },
  [2070] = { "Darnassian Bleu", req = 1, price = 25, per = 1 },
  [414] = { "Dalaran Sharp", req = 5, price = 125, per = 1 },
  [422] = { "Dwarven Mild", req = 15, price = 500, per = 1 },
  [1707] = { "Stormwind Brie", req = 25, price = 1000, per = 1 },
  [3927] = { "Fine Aged Cheddar", req = 35, price = 1600, per = 1 },
  [8932] = { "Alterac Swiss", req = 45, price = 2000, per = 1 },
  [4536] = { "Shiny Red Apple", req = 1, price = 25, per = 1 },
  [4537] = { "Tel'Abim Banana", req = 5, price = 125, per = 1 },
  [4538] = { "Snapvine Watermelon", req = 15, price = 500, per = 1 },
  [4539] = { "Goldenbark Apple", req = 25, price = 1000, per = 1 },
  [4602] = { "Moon Harvest Pumpkin", req = 35, price = 1600, per = 1 },
  [8953] = { "Deep Fried Plantains", req = 45, price = 2000, per = 1 },
  [4604] = { "Forest Mushroom Cap", req = 1, price = 25, per = 1 },
  [4605] = { "Red-speckled Mushroom", req = 5, price = 125, per = 1 },
  [4606] = { "Spongy Morel", req = 15, price = 500, per = 1 },
  [4607] = { "Delicious Cave Mold", req = 25, price = 1000, per = 1 },
  [4608] = { "Raw Black Truffle", req = 35, price = 1600, per = 1 },
  [8948] = { "Dried King Bolete", req = 45, price = 2000, per = 1 },
  -- class reagents
  [17030] = { "Ankh", req = 1, price = 2000, per = 1 },
  [17031] = { "Rune of Teleportation", req = 1, price = 1000, per = 1 },
  [5140] = { "Flash Powder", req = 1, price = 2500, per = 1 },
  [17034] = { "Maple Seed", req = 1, price = 700, per = 1 },
  [17035] = { "Stranglethorn Seed", req = 1, price = 1400, per = 1 },
  [17036] = { "Ashwood Seed", req = 1, price = 2100, per = 1 },
  [17037] = { "Hornbeam Seed", req = 1, price = 2800, per = 1 },
  [17038] = { "Ironwood Seed", req = 1, price = 3500, per = 1 },
  -- rogue poisons (sold by poison vendors on Forever)
  [6947] = { "Instant Poison", req = 20, price = 200, per = 1 },
  [6949] = { "Instant Poison II", req = 28, price = 400, per = 1 },
  [6950] = { "Instant Poison III", req = 36, price = 600, per = 1 },
  [8926] = { "Instant Poison IV", req = 44, price = 1000, per = 1 },
  [8927] = { "Instant Poison V", req = 52, price = 1500, per = 1 },
  [8928] = { "Instant Poison VI", req = 60, price = 2000, per = 1 },
} -- @@end

-- The supplies (a new one: an entry here, its items in Supply.ITEM, then tools/supplies.py --write). class, level,
-- spells and ranged gate it; items: a list (lowest level first), a table by ammo kind or diet, or ranks ({spell, item});
-- use: "kill" (rate per kill), "hour" (perHour) or "keep" (keep / stock); label: the warning's name; noun: "next <noun> vendor".
Supply.KINDS = {
  { key = "ammo", label = "Ammo", noun = "ammo", class = "HUNTER", ranged = true, use = "kill", cap = 4000,
    items = { arrow = { 2512, 2515, 3030, 11285, 19316 }, bullet = { 2516, 2519, 3033, 11284, 19317 } } },
  { key = "petfood", label = "Pet food", noun = "pet food", class = "HUNTER", level = 10, spells = { 6991 }, use = "hour",
    perHour = 4, reserve = 5, cap = 40, step = 5, diet = true,
    items = { Meat = { 117, 2287, 3770, 3771, 4599, 8952 }, Fish = { 787, 4592, 4593, 4594, 21552, 8957 },
      Bread = { 4540, 4541, 4542, 4544, 4601, 8950 }, Cheese = { 2070, 414, 422, 1707, 3927, 8932 },
      Fruit = { 4536, 4537, 4538, 4539, 4602, 8953 }, Fungus = { 4604, 4605, 4606, 4607, 4608, 8948 } } },
  { key = "poison", label = "Poison", noun = "poison", class = "ROGUE", level = 20, spells = { 2842 }, use = "hour",
    perHour = 2, reserve = 2, cap = 20, step = 5, items = { 6947, 6949, 6950, 8926, 8927, 8928 } },
  { key = "ankh", label = "Ankh", class = "SHAMAN", spells = { 20608 }, use = "keep", keep = 1, stock = 3, items = { 17030 } },
  { key = "rune", label = "Rune of Teleportation", class = "MAGE", spells = { 3561, 3562, 3563, 3565, 3566, 3567 },
    use = "keep", keep = 1, stock = 5, items = { 17031 } },
  { key = "flash", label = "Flash Powder", class = "ROGUE", spells = { 1856, 1857 }, use = "keep", keep = 2, stock = 5,
    items = { 5140 } },
  { key = "seed", label = "Rebirth seed", class = "DRUID", use = "keep", keep = 1, stock = 2,
    ranks = { { 20484, 17034 }, { 20739, 17035 }, { 20742, 17036 }, { 20747, 17037 }, { 20748, 17038 } } },
}

Supply.state = {}     -- key -> the last plan (Supply:Plan)
Supply.patterns = {}  -- #20: the recipe patterns the plan wants (Craft:PatternErrands), see PatternPlans
Supply.patItem = {}   -- #20: item -> true for those, so a merchant window records their stock too
Supply.patVendors = {} -- #20: item -> {npc = true}: the vendors Craft's data names for them
Supply.data = nil     -- else DingRushSupplyData (the data plugin's Supply.lua, #9; tests may set another)

-- #128: the bags a vendor sells, by slots (ascending: BestAt takes the last one a vendor sells). The merchant
-- window records their stock and price like a supply's; Supply:BagGroup is the town errand, Supply:BagOffer the buy
-- at the counter. price: copper, until one is seen.
Supply.BAG = {
  [4496] = { "Small Brown Pouch", slots = 6, price = 500 },
  [4498] = { "Brown Leather Satchel", slots = 8, price = 2500 },
  [4497] = { "Heavy Brown Bag", slots = 10, price = 20000 },
  [4499] = { "Huge Brown Sack", slots = 12, price = 100000 },
}
Supply.BAG_ORDER = { 4496, 4498, 4497, 4499 }

-- #169: class reagents (item -> the classes whose spells use it). Your own class's are always kept: no bag mark,
-- never mailed, sold or held by the bank alt.
Supply.CLASS_REAGENT = {
  [6265] = "WARLOCK", [5565] = "WARLOCK", [16583] = "WARLOCK",                  -- Soul Shard, Infernal Stone, Demonic Figurine
  [17020] = "MAGE", [17031] = "MAGE", [17032] = "MAGE", [17056] = "MAGE PRIEST", -- Arcane Powder, the runes, Light Feather
  [17028] = "PRIEST", [17029] = "PRIEST",                                       -- Holy and Sacred Candle
  [17033] = "PALADIN", [21177] = "PALADIN",                                     -- Symbol of Divinity, Symbol of Kings
  [17030] = "SHAMAN", [17057] = "SHAMAN", [17058] = "SHAMAN",                   -- Ankh, Shiny Fish Scales, Fish Oil
  [5140] = "ROGUE", [5530] = "ROGUE",                                           -- Flash and Blinding Powder
  [17021] = "DRUID", [17026] = "DRUID", [17034] = "DRUID", [17035] = "DRUID",   -- Wild Berries, Wild Thornroot, the seeds
  [17036] = "DRUID", [17037] = "DRUID", [17038] = "DRUID",
}
Supply.SOUL_SHARD = 6265
function Supply.ClassReagent(id, class)
  local tag = id and Supply.CLASS_REAGENT[id]
  if not tag then return false end
  if not class then local _, c = UnitClass("player"); class = DR.Plain(c) end
  return type(class) == "string" and tag:find(class, 1, true) ~= nil
end

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local function data() return Supply.data or _G.DingRushSupplyData or {} end
local function P(v) return DR.Plain(v) end
local myLevel = DR.U.level
local function classTag() local _, c = UnitClass("player"); return P(c) end
local function myFaction() return UnitFactionGroup and P(UnitFactionGroup("player")) == "Horde" and "H" or "A" end
local function money() return tonumber(P(GetMoney and GetMoney())) or 0 end
local function fmtMoney(c)
  local N = DR.Nav
  if N and N.FmtMoney then return N.FmtMoney(c) end
  return tostring(floor(c)) .. "c"
end

function Supply:Db()
  local l = DingRushLog
  if type(l) ~= "table" then return {} end
  if type(l.live) ~= "table" then l.live = {} end
  local d = l.live.supply
  if type(d) ~= "table" then d = {}; l.live.supply = d end
  d.used, d.kills = tonumber(d.used) or 0, tonumber(d.kills) or 0
  if type(d.prices) ~= "table" then d.prices = {} end -- itemID -> {price, per} seen at a merchant
  if type(d.stock) ~= "table" then d.stock = {} end   -- npcID -> {itemID -> true} seen at a merchant
  if type(d.snooze) ~= "table" then d.snooze = {} end
  return d
end

local function qdb(db, id, field)
  local D = _G[db]
  if not (D and D.Get and id) then return nil end
  local ok, v = pcall(D.Get, id, field)
  if ok then return v end
  return nil
end

function Supply.ItemName(id)
  local d = data().items
  local e = d and d[id]
  if type(e) == "table" and type(e[1]) == "string" then return e[1] end
  local t = Supply.ITEM[id] or Supply.BAG[id]
  if t then return t[1] end
  local f = C_Item and C_Item.GetItemNameByID
  local n = f and P(f(id))
  return type(n) == "string" and n or ("item " .. tostring(id))
end

local function itemReq(id)
  local d = data().items
  local e = d and d[id]
  local r = type(e) == "table" and tonumber(e.req)
  if r then return r end
  local t = Supply.ITEM[id]
  return t and t.req or 1
end

-- price per purchase, units per purchase, learned?
function Supply:Price(id)
  local seen = self:Db().prices[id]
  local t = self.ITEM[id] or self.BAG[id] or {}
  if type(seen) == "table" and tonumber(seen[1]) then return tonumber(seen[1]), max(1, tonumber(seen[2]) or t.per or 1), true end
  return t.price or 0, t.per or 1, false
end

local function spellKnown(id)
  if C_SpellBook and C_SpellBook.IsSpellKnown then
    local ok, v = pcall(C_SpellBook.IsSpellKnown, id)
    if ok and P(v) then return true end
  end
  for _, name in ipairs({ "IsPlayerSpell", "IsSpellKnown" }) do
    local f = _G[name]
    if f then
      local ok, v = pcall(f, id)
      if ok and P(v) then return true end
    end
  end
  return false
end
DR.SpellKnown = spellKnown -- (SpeedMod.Who: the druid's Aquatic Form)

local function instant(id)
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not (f and id) then return nil end
  local ok, _, _, _, _, _, classID, subID = pcall(f, id)
  if not ok then return nil end
  return P(classID), P(subID)
end

-- The ranged weapon's ammo: "arrow" (bow, crossbow), "bullet" (gun), nil (none, thrown, wand).
function Supply.AmmoKind()
  local id = GetInventoryItemID and P(GetInventoryItemID("player", 18))
  if not id then return nil end
  local cls, sub = instant(id)
  if cls ~= 2 then return nil end
  if sub == 2 or sub == 18 then return "arrow" end
  if sub == 3 then return "bullet" end
  return nil
end

-- The pet's diet (GetPetFoodTypes while a pet is out, remembered for when it isn't).
function Supply:Diet()
  local db = self:Db()
  if GetPetFoodTypes and UnitExists and P(UnitExists("pet")) then
    local list = { pcall(GetPetFoodTypes) }
    if list[1] then
      local diet = {}
      for i = 2, #list do
        local v = P(list[i])
        if type(v) == "string" then diet[#diet + 1] = v end
      end
      if #diet > 0 then db.diet = diet end
    end
  end
  return type(db.diet) == "table" and db.diet or nil
end

local function bagSlots(bag)
  local f = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  local ok, n = pcall(f or function() return 0 end, bag)
  return ok and tonumber(P(n)) or 0
end
local function bagItem(bag, slot)
  local f = C_Container and C_Container.GetContainerItemInfo
  if not f then return nil end
  local ok, info = pcall(f, bag, slot)
  return ok and type(info) == "table" and info or nil
end

-- Free slots in all bags, quiver and ammo pouch included.
local function freeSlots()
  local f = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
  if not f then return nil end
  local n = 0
  for bag = 0, 4 do
    local ok, k = pcall(f, bag)
    n = n + (ok and tonumber(P(k)) or 0)
  end
  return n
end

-- What applies, what you have, how fast it goes
-- The items of supply e for this character now (lowest level first), or nil when it doesn't apply (another class,
-- a hunter without a bow, gun or crossbow).
function Supply:Items(e)
  if e.class and classTag() ~= e.class then return nil end
  local lvl = myLevel()
  if e.level and lvl < e.level then return nil end
  if e.spells then
    local any = false
    for _, s in ipairs(e.spells) do if spellKnown(s) then any = true break end end
    if not any then return nil end
  end
  if e.ranks then
    local item
    for _, r in ipairs(e.ranks) do if spellKnown(r[1]) then item = r[2] end end
    return item and { item } or nil
  end
  if e.ranged then
    local kind = Supply.AmmoKind()
    return kind and e.items[kind] or nil
  end
  if e.diet then
    local diet = self:Diet()
    if not diet then return nil end
    local out = {}
    for _, d in ipairs(diet) do
      for _, id in ipairs(e.items[d] or {}) do out[#out + 1] = id end
    end
    table.sort(out, function(a, b) return itemReq(a) < itemReq(b) end)
    return #out > 0 and out or nil
  end
  return e.items
end

-- How many usable units of these items the bags hold. Ammo: any projectile of the weapon's kind.
function Supply:Count(e, items)
  local lvl = myLevel()
  local set = {}
  for _, id in ipairs(items) do set[id] = true end
  local kind = e.ranged and Supply.AmmoKind() or nil
  local floorReq = e.diet and lvl - R.foodBelow or nil
  local n = 0
  for bag = 0, 4 do
    for slot = 1, bagSlots(bag) do
      local info = bagItem(bag, slot)
      local id = info and P(info.itemID)
      if id then
        local hit = set[id]
        if not hit and kind then
          local t = self.ITEM[id]
          if t then hit = t.ammo == kind
          else
            local cls, sub = instant(id)
            hit = cls == 6 and sub == (kind == "arrow" and 2 or 3)
          end
        end
        if hit and itemReq(id) <= lvl and not (floorReq and itemReq(id) < floorReq) then
          n = n + (tonumber(P(info.stackCount)) or 1)
        end
      end
    end
  end
  return n
end

-- Shots per kill: (spent + prior x priorN) / (kills + priorN), measured per fight; prior = 3.5 + 0.06 x level, at
-- most 8 (4.0 at 8, 5.3 at 30, 7.1 at 60). The other supplies go per hour (Rate).
function Supply:ShotsPerKill()
  local db = self:Db()
  local prior = min(8, max(3.5, 3.5 + 0.06 * myLevel()))
  return (db.used + prior * R.priorN) / (db.kills + R.priorN), prior
end

function Supply:Rate(e)
  if e.use == "kill" then return (self:ShotsPerKill()) end
  return e.perHour or 1
end

---------------------------------------------------------------------------
-- Vendors
---------------------------------------------------------------------------
Supply.vendorCache, Supply.version = {}, 0

-- {npcID = true} that sell item id: SupplyData (tools/supplies.py), QuestieDB's ItemDB, merchants seen, Craft's.
function Supply:VendorsOf(id)
  local c = self.vendorCache[id]
  if c then return c end
  c = {}
  local d = data().items
  local e = d and d[id]
  for _, n in ipairs(type(e) == "table" and type(e.v) == "table" and e.v or {}) do c[n] = true end
  local v = qdb("ItemDB", id, "vendors")
  if type(v) == "table" then for _, n in pairs(v) do if type(n) == "number" then c[n] = true end end end
  for npc, st in pairs(self:Db().stock) do
    if type(st) == "table" and st[id] then c[tonumber(npc) or npc] = true end
  end
  for npc in pairs(self.patVendors and self.patVendors[id] or {}) do c[npc] = true end -- #20: Craft's vendors
  self.vendorCache[id] = c
  return c
end

-- The best item of the list that npc sells and you can use (highest level), or nil.
function Supply:BestAt(npc, items)
  local lvl, best = myLevel(), nil
  for _, id in ipairs(items) do
    if itemReq(id) <= lvl and self:VendorsOf(id)[npc] then best = id end
  end
  return best
end

-- The best item of the list you can use that any known vendor sells (else the best you can use).
function Supply:BestKnown(items)
  local lvl, best, any = myLevel(), nil, nil
  for _, id in ipairs(items) do
    if itemReq(id) <= lvl then
      any = id
      if next(self:VendorsOf(id)) then best = id end
    end
  end
  return best or any
end

-- The vendors on map that sell one of the items: the town index (Live:ServiceList) plus SupplyData's NPCs.
function Supply:Candidates(items, map)
  local key = table.concat(items, ",") .. "@" .. tostring(map) .. "#" .. myLevel()
  local L = DR.Live
  local c = self.candCache
  local ver = tostring(self.version) .. ":" .. tostring(L and L.services) .. ":" .. tostring(L and L.merchantsN)
  if not c or c.ver ~= ver then c = { ver = ver }; self.candCache = c end
  if c[key] then return c[key] end
  local list, have = {}, {}
  for _, n in ipairs(L and L.ServiceList and L:ServiceList(map) or {}) do
    if n.id and self:BestAt(n.id, items) and not have[n.id .. ":" .. n.x .. ":" .. n.y] then
      list[#list + 1] = n
      have[n.id .. ":" .. n.x .. ":" .. n.y] = true
      have[n.id] = true
    end
  end
  local npcs = data().npcs or {}
  local fac = myFaction()
  for id, row in pairs(npcs) do
    if not have[id] and type(row) == "table" and type(row[2]) == "string" and row[2]:find(fac, 1, true)
      and self:BestAt(id, items) then
      for k = 3, #row do
        local p = row[k]
        if type(p) == "table" and p[1] == map then
          list[#list + 1] = { id = id, name = row[1], x = p[2], y = p[3], vendor = true }
        end
      end
    end
  end
  c[key] = list
  return list
end

local function yd(a, b)
  local N = DR.Nav
  if not (a and b and N and N.PointDistance) then return nil end
  return N.PointDistance(a, b)
end

-- The nearest candidate vendor to point p (same map) within reach yards: npc, yards.
function Supply:VendorNear(items, p, reach)
  local best, bd
  for _, n in ipairs(self:Candidates(items, p.map)) do
    local d = yd(p, { map = p.map, x = n.x, y = n.y })
    if d and d <= reach and (not bd or d < bd) then best, bd = n, d end
  end
  return best, bd
end

---------------------------------------------------------------------------
-- The route ahead: kills and seconds to every stop
---------------------------------------------------------------------------

function Supply:MobXP(map)
  local L = DR.Live
  local k = L and L.kills
  if type(k) == "table" and #k > 0 then
    local s = 0
    for _, v in ipairs(k) do s = s + (tonumber(v) or 0) end
    if s > 0 then return s / #k end
  end
  local r = DR.Nav and DR.Nav.route
  local m = r and type(r.mobXP) == "table" and r.mobXP[map]
  if tonumber(m) and m > 0 then return m end
  return myLevel() * 5 + 45 -- Classic: XP of a mob of your level
end

-- Kills of a route step: the planner's step.kills, else its kill XP / kill XP, else its minutes.
function Supply.StepKills(s, mobXP)
  local k = tonumber(s.kills)
  if k then return k, 0 end
  local en = type(s.enroute) == "table" and tonumber(s.enroute.kills) or 0
  local t = s.type
  local m = tonumber(s.minutes) or (t == "DUNGEON" and 30 or 5)
  local xp = tonumber(s.xp) or 0
  if t == "DUNGEON" then return en + m * R.dungeonPerMin, en end
  if t == "GRIND" or (t == "COMPLETE" and s.mobs) then
    if xp > 0 and mobXP and mobXP > 0 then return max(en, xp / mobXP), en end
    return en + m * R.killsPerMin, en
  end
  return en, en
end

-- {pts = {{map, x, y, K, T}}, K, T, kps} from where you stand; cached for walkSec or until the step changes. pts: the
-- positioned steps ahead and route.ext's (the next horizon), their hubs, the Hearthstone's inn, flight ends.
function Supply:Walk(now, map, px, py)
  local N = DR.Nav
  local c = self.walkCache
  local s0, i0
  if N and N.Current then s0, i0 = N:Current() end
  if c and now - c.t < R.walkSec and c.i == i0 and c.s == s0 then return c.w end
  local w = { pts = {}, K = 0, T = 0 }
  local steps = N and N.steps
  if i0 and type(steps) == "table" and N.HasPos then
    local mobXP = self:MobXP(map)
    local K, T = 0, 0
    local pts = w.pts
    local hubs = N.route and type(N.route.travel) == "table" and type(N.route.travel.hubs) == "table" and N.route.travel.hubs
    local function add(p, k, t) if p and p.map and p.x and p.y then pts[#pts + 1] = { map = p.map, x = p.x, y = p.y, K = k, T = t } end end
    local function walk(s, cur, j)
      local frac = cur and 0.5 or 1
      local k, en = Supply.StepKills(s, mobXP)
      local sec = (tonumber(s.minutes) or 1) * 60 * frac
      if s.type == "HEARTH" then
        add(N.BindSpot and N:BindSpot(), K, T + 35)
      elseif N.HasPos(s) then
        add(s, K + en * frac, T)
        local h = hubs and s.hub and hubs[s.hub]
        if type(h) == "table" then add(h, K + en * frac, T) end
        if s.type == "FLY" and type(s.dest) == "table" then add(s.dest, K, T + sec) end
      end
      K, T = K + k * frac, T + sec
    end
    local extended = false
    for j = i0, min(#steps, i0 + R.walkSteps) do
      local s = steps[j]
      local cur = j == i0
      if s.extended then extended = true end
      local skip = not cur and ((N.Dead and N:Dead(s, j)) or (N.Satisfied and N:Satisfied(s, false, j)))
      if not skip then walk(s, cur, j) end
    end
    local ext = N.route and type(N.route.ext) == "table" and N.route.ext
    if ext and not extended then
      for j = 1, min(#ext, R.walkSteps) do
        if type(ext[j]) == "table" then walk(ext[j], false, nil) end
      end
    end
    w.K, w.T = K, T
  end
  -- kills per second of play: the route's, within sane bounds; 1.2 a minute without a route
  w.kps = (w.T > 300) and min(2 / 60, max(0.4 / 60, w.K / w.T)) or R.killsPerMin / 60
  self.walkCache = { t = now, i = i0, s = s0, w = w }
  return w
end

-- The route stops with a vendor of the items within stopYd, in order; where you stand first when one is within hereYd.
function Supply:VendorStops(items, w, map, px, py)
  local out = {}
  if map and px and py then
    local n, d = self:VendorNear(items, { map = map, x = px, y = py }, R.hereYd)
    if n then out[1] = { K = 0, T = 0, npc = n, d = d, here = true, map = map, x = n.x, y = n.y } end
  end
  for _, p in ipairs(w.pts) do
    local n = self:VendorNear(items, p, R.stopYd)
    if n then out[#out + 1] = { K = p.K, T = p.T, npc = n, map = p.map, x = p.x, y = p.y } end
  end
  return out
end

local function nextVisit(V, i)
  local a = V[i]
  for j = i + 1, #V do
    local b = V[j]
    if b.K >= a.K + 1 or b.T >= a.T + R.sepSec then return b end
  end
  return nil
end

-- The plan for one supply

-- {e, items, best, have, per, rate, left, short, urgent, buy, cost, need, leftAt, v1, v2, endPt, hourly, poor}, or nil.
-- Short: left at the first vendor stop < shortSafety x the use to the next stop (or route end + afterRouteSec) + a reserve;
-- buy buySafety x that + reserve - left, rounded up to the bundle, capped by bag slots and money. keep: below keep, up to stock.
function Supply:Plan(e, now, map, px, py)
  local items = self:Items(e)
  if not items or #items == 0 then return nil end
  local best = self:BestKnown(items)
  if not best then return nil end
  local have = self:Count(e, items)
  local price, per = self:Price(best)
  local st = { e = e, items = items, best = best, have = have, per = per }
  local buy
  if e.use == "keep" then
    st.short = have < (e.keep or 1)
    buy = st.short and max(0, (e.stock or e.keep or 1) - have) or 0
  else
    local r = self:Rate(e)
    st.rate = r
    local function use(dK, dT)
      if e.use == "kill" then return r * max(0, dK) end
      return r * max(0, dT) / 3600
    end
    st.left = e.use == "kill" and have / r or have / r * 3600 -- kills, or seconds
    local w = self:Walk(now, map, px, py)
    local V = self:VendorStops(items, w, map, px, py)
    local endPt = { K = w.K + w.kps * R.afterRouteSec, T = w.T + R.afterRouteSec, last = true }
    local v1 = V[1]
    local from = v1 or { K = 0, T = 0 }
    local v2 = (v1 and nextVisit(V, 1)) or endPt
    local reserve = e.use == "kill" and r * R.reserveKills or (e.reserve or 0)
    local leftAt = have - use(from.K, from.T)
    local need = use(v2.K - from.K, v2.T - from.T)
    local hour = use(w.kps * R.minStretchSec, R.minStretchSec)
    if need < hour then need, st.hourly = hour, true end
    st.v1, st.v2, st.need, st.leftAt, st.endPt = v1, v2, need, leftAt, endPt
    st.short = leftAt < need * R.shortSafety + reserve
    buy = st.short and (need * R.buySafety + reserve - max(0, leftAt)) or 0
    -- nearly out with fights ahead: urgent (ammo only)
    st.urgent = e.use == "kill" and st.left <= R.urgentKills and w.K > 0 or false
  end
  if buy > 0 then
    local unit = e.step or per
    buy = max(per, ceil(buy / unit) * unit)
    buy = ceil(buy / per) * per
    if e.cap then buy = min(buy, max(per, floor(e.cap / per) * per)) end
    local free = freeSlots()
    if free and per > 1 then buy = min(buy, max(per, (free + 1) * per)) end -- a stack of 200 a slot
    local purchases = floor(buy / per + 0.5)
    local cash = money()
    if price > 0 and purchases * price > cash then
      purchases = floor(cash / price)
      buy = purchases * per
      st.poor = true
    end
    st.cost = purchases * price
  end
  st.buy = buy
  return st
end

Supply._.R, Supply._.data, Supply._.P, Supply._.myLevel, Supply._.classTag, Supply._.myFaction, Supply._.money = R, data, P, myLevel, classTag, myFaction, money
Supply._.fmtMoney, Supply._.itemReq, Supply._.bagSlots = fmtMoney, itemReq, bagSlots
