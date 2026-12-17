-- Fishing, part 1/3 (#153): where to fish on or near the route (#46), "Stop here" at the water, lures and poles.
-- This part: the skill model (zone levels, catches per point, getaways), the poles and the lures.
-- Water spots and the plan are in FishingSpots.lua; the row, the tick and the sessions in FishingTick.lua.

local _, DR = ...

local Fish = {}
DR.Fishing = Fish

local floor, ceil, min, max, sqrt, abs, huge = math.floor, math.ceil, math.min, math.max, math.sqrt, math.abs, math.huge
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall

local DOT = " \194\183 "     -- " · "
local K = {
  NEAR_YD = 30,  -- this close to known water: "Stop here"
  LEAVE_YD = 60,  -- walked this far from a spot you were offered without casting: declined
  DECLINE_SEC = 900,
  SPOT_MERGE_YD = 20,  -- casts this close are one spot
  SPOTS_MAX = 300,
  PLAN_EVERY = 5,
  PLAN_FLOOR = 15,
  PLAN_MOVE_YD = 20,
  LOOK_STEPS = 40,
  LOOK_SEC = 2700,
  DETOUR_MAX = 120,  -- s: a spot farther off the route than this isn't "near the route"
  ON_THE_WAY = 40,  -- s: the town stop's soft limit (#42): "on the way"
  SEC_PER_CAST = 12,  -- cast, bobber, loot; replaced by your own once 30 casts are recorded
  SESSION_GAP = 90,  -- s without a cast ends a session
  SESSION_MOVE_YD = 40,
  CATCH_GRACE = 30,  -- s after a cast a loot window counts as its catch (no IsFishingLoot)
  CATCH_SPAN = 100,  -- cmangos: a cast catches (skill - zone + 5)% where zone = no-getaway - 95
  MOD_SEC = 5,  -- s the Fishing skill line's modifier read is kept
  ZONE_FADE = 0.01,
  ZONE_FLOOR = 0.25,
  PRIO_ERRAND = 52,
  PRIO_TIP = 30,
  PRIO_BUY = 31,
  MAIN_HAND = 16,
  SEED_NEAR_YD = 40,  -- a seed is a pool spawn out in the water: this close counts as "at the water"
  SWIM_EVERY = 5,  -- s between swimming samples
  SAFE_YD = 40,
  SAFE_BELOW = 2,
  AHEAD_STEPS = 1500,
  AHEAD_EVERY = 30,
  ROUTE_DETOUR = 300,  -- s there and back: water this close to a route stop is "on the route"
  WORTH_FACTOR = 0.5,  -- a zone whose skill-ups run slower than this isn't worth a stop
  MIN_GAIN = 60,  -- #261: s: a pole upgrade must save at least a minute after its gold
  GETAWAY_OK = 0.75,  -- #261: below this share caught, a zone is getaway-heavy: name the lure it needs
}
Fish.K = K
-- Past no-getaway a zone skills up ZONE_FADE slower a point, at least ZONE_FLOOR (unpublished: an estimate to tune
-- from the fi records).
-- #80
local RANK_NAME = { [75] = "Journeyman", [150] = "Expert", [225] = "Artisan", [300] = "Master" }
local DOT_RGB = { red = { 255, 40, 40 }, orange = { 255, 128, 32 }, yellow = { 255, 230, 0 }, green = { 64, 200, 64 },
  grey = { 140, 140, 140 } }
local COLOR_SAYS = { red = "mostly getaways or too low", orange = "full skill-ups, some fish get away",
  yellow = "no getaways, full skill-ups", green = "no getaways, skill-ups slowing", grey = "next to no skill-ups" }

-- Classic zone fishing levels by UiMap: {minimum skill, no-getaway skill (minimum + 95)}: Blizzard Watch, "Fishing in
-- WoW Classic" (16 Sep 2019), tiers 1-5; tier 6 (330/425) from Warcraft Tavern's "WoW Classic Fishing Guide 1-300".
local Z1, Z2, Z3, Z4, Z5, Z6 = { 1, 25 }, { 1, 75 }, { 55, 150 }, { 130, 225 }, { 205, 300 }, { 330, 425 }
local ZONE = {
  [1426] = Z1, [1411] = Z1, [1429] = Z1, [1412] = Z1, [1438] = Z1, [1420] = Z1,  -- Dun Morogh .. Tirisfal
  [1413] = Z2, [1439] = Z2, [1432] = Z2, [1421] = Z2, [1436] = Z2,               -- Barrens, Darkshore, Loch Modan, Silverpine, Westfall
  [1453] = Z2, [1455] = Z2, [1457] = Z2, [1454] = Z2, [1456] = Z2, [1458] = Z2,  -- the capitals
  [1440] = Z3, [1431] = Z3, [1424] = Z3, [1433] = Z3, [1442] = Z3, [1437] = Z3,  -- Ashenvale, Duskwood, Hillsbrad, Redridge, Stonetalon, Wetlands
  [1416] = Z4, [1417] = Z4, [1443] = Z4, [1445] = Z4, [1434] = Z4, [1435] = Z4, [1441] = Z4, -- Alterac .. Thousand Needles
  [1447] = Z5, [1448] = Z5, [1444] = Z5, [1425] = Z5, [1450] = Z5, [1446] = Z5, [1449] = Z5, [1422] = Z5,
  [1428] = Z6, [1430] = Z6, [1423] = Z6, [1451] = Z6, [1452] = Z6,
}
Fish.ZONE = ZONE
-- Catches per skill point below each skill (Warcraft Tavern; Blizzard Watch and warcraft.wiki.gg give similar numbers).
local CPP = { { 100, 1 }, { 115, 2 }, { 140, 3 }, { 165, 4 }, { 190, 5 }, { 215, 6 }, { 240, 7 }, { 265, 8 }, { 290, 9 } }
-- The skill where the next rank is trainable (Craft's NEXT_RANK): the row's milestone.
local RANK_AT = { [75] = 50, [150] = 125, [225] = 200, [300] = 275 }
-- Fishing spell IDs (Classic ranks; Mainline's for safety).
local FISH_SPELL = { [7620] = true, [7731] = true, [7732] = true, [18248] = true, [131474] = true, [131476] = true,
  [131490] = true }
-- #151 / #152: every fishing pole in the game (QuestieDB Forever 1.60.1 ItemDB, weapon class 2 / subclass 20, tools/bakeddb.py); any other such item is a pole too.
-- itemID -> {name, bonus (Fishing +N; nil: read from the tooltip), req (character level), price (copper, vendor poles; a merchant read wins), vendor, src}.
local POLE_INFO = {
  [6256] = { name = "Fishing Pole", bonus = 0, req = 0, price = 23, vendor = true,
    src = "vendor: 79 fishing, trade and general goods vendors" },
  [6365] = { name = "Strong Fishing Pole", bonus = 5, req = 5, price = 900, vendor = true,
    src = "vendor: 21 fishing suppliers (Catherine Leland, Stormwind; Khara Deepwater, Loch Modan; Kilxx, Booty Bay; ...)" },
  [6366] = { name = "Darkwood Fishing Pole", bonus = 15, req = 15, src = "no vendor, quest or drop in QuestieDB" },
  [6367] = { name = "Big Iron Fishing Pole", bonus = 20, req = 25, src = "Shellfish Trap (object 176582), Desolace" },
  [12225] = { name = "Blump Family Fishing Pole", bonus = 3, req = 0,
    src = "quest 1141 The Family and the Fishing Pole (Gubber Blump, Darkshore)" },
  [19022] = { name = "Nat Pagle's Extreme Angler FC-5000", bonus = 25, req = 0,
    src = "quest 7815 Snapjaws, Mon! (Katoom the Angler, The Hinterlands)" },
  [19970] = { name = "Arcanite Fishing Pole", bonus = 35, req = 0, src = "quest 8193 Master Angler (Riggle Bassbait, Booty Bay)" },
  [25978] = { name = "Seth's Graphite Fishing Pole", bonus = 20, req = 0, src = "Burning Crusade vendor (not in Forever's DB)" },
  [285094] = { name = "Ravaged Fishing Pole", req = 20, src = "Forever: drops from Lord Angler (npc 14236), Dustwallow Marsh" },
}
Fish.POLE_INFO = POLE_INFO
-- itemID -> skill bonus of the poles whose bonus is known
local POLES = {}
for id, e in pairs(POLE_INFO) do if e.bonus then POLES[id] = e.bonus end end
local POLE_BUY = 6256
-- Lures: { itemID, skill bonus, required Fishing, name } (Classic; 10 minutes each).
local LURES = {
  { 6529, 25, 1, "Shiny Bauble" }, { 6530, 50, 50, "Nightcrawlers" }, { 6811, 50, 50, "Aquadynamic Fish Lens" },
  { 6532, 75, 100, "Bright Baubles" }, { 7307, 75, 100, "Flesh Eating Worm" }, { 6533, 100, 100, "Aquadynamic Fish Attractor" },
}
-- Dock fishing NPCs (Alliance and neutral). new #9: the core ships only who they are; the spot is NpcDB's spawn
-- (Questie, or the plugin's bracket), else the data plugin's (DingRush_Data places.dock), else none (not listed).
-- Trainers that stand away from water (Ironforge, Dun Morogh, Darnassus) are left out.
local DOCK = {
  [1651] = true, [383] = true,      -- Lee Brown, Jason Mathers (Elwynn)
  [1680] = true,                    -- Matthew Hooper (Lakeshire)
  [1683] = true, [1684] = true,     -- Warg and Khara Deepwater (Loch Modan)
  [3179] = true,                    -- Harold Riggs (Menethil Harbor)
  [4200] = true,                    -- Laird (Auberdine)
  [3607] = true, [10118] = true,    -- Androl Oakhand, Nessa Shadowsong (Rut'theran)
  [5493] = true,                    -- Arnold Leland (Stormwind canals)
  [2367] = true,                    -- Donald Rabonne (Southshore)
  [2834] = true, [15077] = true,    -- Myizz Luckycatch, Riggle Bassbait (Booty Bay)
  [7946] = true,                    -- Brannock (Feathermoon)
}
Fish.DOCK = DOCK
-- Raw fish that Cooking uses (Classic item IDs).
local RAW_FISH = {
  [6291] = true, [6303] = true, [6289] = true, [6317] = true, [6361] = true, [6308] = true, [21071] = true,
  [6362] = true, [8365] = true, [4603] = true, [13754] = true, [13758] = true, [13760] = true, [13756] = true,
  [13759] = true, [13889] = true, [13893] = true, [12238] = true, [6522] = true, [6358] = true, [6359] = true,
  [21153] = true,
}
local GOOD_COLOR = { orange = true, yellow = true, green = true }

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local P = function(v) return DR.Plain(v) end
local num = DR.U.num
local function inCombat()
  return (InCombatLockdown and P(InCombatLockdown())) or (UnitAffectingCombat and P(UnitAffectingCombat("player"))) or false
end
local function busy()
  if UnitIsDeadOrGhost and P(UnitIsDeadOrGhost("player")) then return true end
  if UnitOnTaxi and P(UnitOnTaxi("player")) then return true end
  if IsInInstance and P(IsInInstance()) then return true end
  return false
end
local function qdb(db, id, field)
  local D = _G[db]
  if not (D and D.Get and id) then return nil end
  local ok, v = pcall(D.Get, id, field)
  if ok then return v end
  return nil
end
local function count(id)
  if not (C_Item and C_Item.GetItemCount) then return 0 end
  local ok, v = pcall(C_Item.GetItemCount, id)
  return ok and num(v) or 0
end
local function itemName(id)
  if C_Item and C_Item.GetItemNameByID then
    local ok, v = pcall(C_Item.GetItemNameByID, id)
    if ok and type(v) == "string" and v ~= "" then return v end
  end
  return nil
end
local function itemIcon(id)
  local f = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
  if not f then return nil end
  local ok, v = pcall(f, id)
  return ok and P(v) or nil
end
local function mapName(map)
  if not (map and C_Map and C_Map.GetMapInfo) then return nil end
  local ok, info = pcall(C_Map.GetMapInfo, map)
  return ok and type(info) == "table" and info.name or nil
end
local function pt(map, x, y) return { map = map, x = x, y = y } end
local function yd(a, b)
  local N = DR.Nav
  if N and N.PointDistance then return N.PointDistance(a, b) end
  return nil
end
local function runSec(d)
  local N = DR.Nav
  if N and N.TravelSec then return N:TravelSec(d) end
  return d * 1.3 / 7
end
local function store()
  if type(DingRushLog) ~= "table" then return nil end
  local l = DingRushLog.live
  if type(l) ~= "table" then l = {}; DingRushLog.live = l end
  if type(l.fishSpots) ~= "table" then l.fishSpots = {} end
  if type(l.fishStats) ~= "table" then l.fishStats = { casts = 0, sec = 0 } end
  return l
end
local function round5(n)
  if n < 20 then return max(1, ceil(n)) end
  return floor(n / 5 + 0.5) * 5
end
local function minutes(sec) return max(1, floor(sec / 60 + 0.5)) end

-- The zone's fishing levels for map (its own, else a parent's): {min, noGet} or nil.
function Fish.ZoneOf(map)
  local seen = 0
  while map and seen < 5 do
    if ZONE[map] then return ZONE[map], map end
    local ok, info = pcall(function() return C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map) end)
    map = ok and type(info) == "table" and tonumber(info.parentMapID) or nil
    seen = seen + 1
  end
  return nil
end

---------------------------------------------------------------------------
-- Skill model
---------------------------------------------------------------------------
function Fish.CatchesPerPoint(k)
  for _, e in ipairs(CPP) do if k < e[1] then return e[2] end end
  return 10
end
-- Share of casts that land a catch at effective skill eff in zone z.
function Fish.CatchChance(eff, z)
  if not z then return 1 end
  if eff < z[1] then return 0 end
  if eff >= z[2] then return 1 end
  return max(0, (eff - z[2] + K.CATCH_SPAN) / K.CATCH_SPAN)
end
-- Skill-up speed in zone z at skill k, relative to the best zone (1 up to its no-getaway skill).
function Fish.ZoneFactor(k, z)
  if not z or k <= z[2] then return 1 end
  return max(K.ZONE_FLOOR, 1 - K.ZONE_FADE * (k - z[2]))
end
-- Casts from skill k to skill to in zone z with bonus (pole + lure) on top of the skill.
function Fish.Casts(k, to, z, bonus)
  local n = 0
  for j = k, to - 1 do
    local c = Fish.CatchChance(j + (bonus or 0), z) * Fish.ZoneFactor(j, z)
    if c <= 0 then return nil end
    n = n + Fish.CatchesPerPoint(j) / c
  end
  return n
end
function Fish.SecPerCast()
  local l = store()
  local s = l and l.fishStats
  if s and (s.casts or 0) >= 30 and (s.sec or 0) > 0 then return min(30, max(6, s.sec / s.casts)) end
  return K.SEC_PER_CAST
end
-- #80: catches (not casts) from skill k to skill to in zone z.
function Fish.Catches(k, to, z)
  local n = 0
  for j = k, (to or k) - 1 do n = n + Fish.CatchesPerPoint(j) / Fish.ZoneFactor(j, z) end
  return n
end

-- #80: zone z's colour at skill k with bonus (pole + best lure you have): red, orange, yellow,
-- green, grey (COLOR_SAYS); nil without zone levels.
function Fish.ZoneColor(k, bonus, z)
  if not z then return nil end
  local c, f = Fish.CatchChance(k + (bonus or 0), z), Fish.ZoneFactor(k, z)
  if c < 0.5 then return "red" end
  if f <= K.ZONE_FLOOR then return "grey" end
  if c < 1 then return "orange" end
  if f >= 0.75 then return "yellow" end
  return "green"
end
-- A coloured dot for the row: a tinted round indicator texture, "" for none.
function Fish.Dot(col)
  local c = col and DOT_RGB[col]
  if not c then return "" end
  return format("|TInterface\\COMMON\\Indicator-Gray:12:12:0:0:32:32:0:32:0:32:%d:%d:%d|t ", c[1], c[2], c[3])
end

-- #80: the skill to fish to here (zone zh, bonus bh) before the next spot on the route (zone zn, bonus bn, detour sec there) is cheaper: minimises the time to
-- reach `to` when you fish here to k and the rest there (CatchesPerPoint / (catch share x zone speed) casts a point, spc a cast). Ties: fish here. No next spot: to.
function Fish.StopAt(rank, to, zh, bh, zn, bn, detour, spc)
  if not zn or rank >= to then return to end
  spc = spc or K.SEC_PER_CAST
  local function cost(j, z, b)
    local c = Fish.CatchChance(j + (b or 0), z) * Fish.ZoneFactor(j, z)
    if c <= 0 then return huge end
    return Fish.CatchesPerPoint(j) / c * spc
  end
  local suffix = { [to] = 0 }
  for j = to - 1, rank, -1 do suffix[j] = suffix[j + 1] + cost(j, zn, bn) end
  local best, bestK, pre = nil, rank, 0
  for k = rank, to do
    local tot = pre + (k < to and ((detour or 0) + suffix[k]) or 0)
    if tot < huge and (not best or tot <= best + 1e-6) then best, bestK = tot, k end
    if k < to then pre = pre + cost(k, zh, bh) end
  end
  return bestK
end

-- #80: the lure zone z needs at rank with gear g when it's red or getaway-heavy:
-- {want = {id, bonus, name}, have = a lure in the bags that does it, chance}; nil when it doesn't.
function Fish.LureNeedFor(rank, g, z)
  if not (z and g) then return nil end
  local base = g.bonus + (g.lureOn and g.lureBonus or 0)
  local chance = Fish.CatchChance(rank + base, z)
  if chance >= K.GETAWAY_OK then return nil end
  local want = Fish.LureToBuy(rank, g.bonus, z)
  if not want then return nil end
  local have
  for _, l in ipairs(g.lures or {}) do
    if l.bonus >= want.bonus and (not have or l.bonus < have.bonus) then have = l end
  end
  return { want = want, have = have, chance = chance }
end

-- The best lure bonus in the bags (or on the pole) usable at rank.
local function bestOwnLure(g)
  local b = g.lureOn and g.lureBonus or 0
  for _, l in ipairs(g.lures or {}) do if l.bonus > b then b = l.bonus end end
  return b
end

-- Skill and gear
-- rank, max (Live's skill read, which covers GetProfessions and the Classic skill lines)
function Fish:Skill()
  local L = DR.Live
  for _, p in ipairs(L and L.profs or {}) do
    if p.name == "Fishing" then return num(p.rank) or 0, num(p.max) or 0 end
  end
  return nil
end

-- #83: the rank after `cap` when it comes from a book or a quest (Craft.RankSource), else nil.
function Fish.BookRank(cap)
  local C = DR.Craft
  if not (C and C.RankSource) then return nil end
  local ok, rs = pcall(C.RankSource, "Fishing", cap)
  return ok and rs or nil
end

-- The milestone, like Craft's: the next rank's skill, the cap, or the route's goal.
function Fish:Milestone(rank, cap)
  local to = cap
  local r = RANK_AT[cap]
  if r and Fish.BookRank(cap) then r = nil end -- #83: a book, not a trainer: fish on to the cap
  -- #133: from the trainable skill on, training is the next move (Craft's row says "Train
  -- Journeyman"): the milestone stays there, so the fishing errand clears when it's reached
  if r then to = r end
  local L = DR.Live
  local route = L and L.route
  local side = route and (route.professions or route.side)
  local goal = side and type(side.Fishing) == "table" and tonumber(side.Fishing.goal)
  if goal then to = min(to, goal) end
  return to, goal
end

local function isPole(id)
  if not id then return false end
  if POLE_INFO[id] then return true end
  if C_Item and C_Item.GetItemInfoInstant then
    local ok, _, _, _, _, _, classID, subID = pcall(C_Item.GetItemInfoInstant, id)
    return ok and P(classID) == 2 and P(subID) == 20
  end
  return false
end

-- #141: an unknown pole's Fishing bonus, read once from its tooltip ("Equip: Increased Fishing +3",
-- "Fishing +3") and cached per item ID (a tooltip that isn't loaded yet is not cached)
local poleBonusCache = {}
local function tipBonus(id)
  local seen = false
  if C_TooltipInfo and C_TooltipInfo.GetItemByID then
    local ok, d = pcall(C_TooltipInfo.GetItemByID, id)
    if ok and type(d) == "table" and type(d.lines) == "table" then
      for _, l in ipairs(d.lines) do
        local t = type(l) == "table" and P(l.leftText)
        if type(t) == "string" then
          seen = true
          local n = t:match("[Ii]ncreased [Ff]ishing %+(%d+)") or t:match("[Ff]ishing %+(%d+)")
          if n then return tonumber(n), true end
        end
      end
    end
  end
  return 0, seen
end
local function poleBonus(id)
  if POLES[id] then return POLES[id] end
  local c = poleBonusCache[id]
  if c ~= nil then return c end
  local n, seen = tipBonus(id)
  if seen then poleBonusCache[id] = n end
  return n
end
Fish.IsPole = isPole

-- every item ID in the bags (C_Container, the old API as the fallback)
local function bagItemIDs()
  local ids = {}
  local CC = C_Container
  local getN = (CC and CC.GetContainerNumSlots) or GetContainerNumSlots
  local getID = (CC and CC.GetContainerItemID) or GetContainerItemID
  if not (getN and getID) then return ids end
  for bag = 0, 5 do
    local ok, n = pcall(getN, bag)
    n = ok and num(n) or 0
    for slot = 1, n do
      local ok2, id = pcall(getID, bag, slot)
      id = ok2 and num(id) or nil
      if id and id > 0 then ids[id] = true end
    end
  end
  return ids
end

-- the best pole in the bags (any item isPole accepts) by bonus; the known IDs also by item count
local function bestBagPole()
  local best, bb
  local function try(id)
    local b = poleBonus(id)
    if not best or b > bb then best, bb = id, b end
  end
  local ok, ids = pcall(bagItemIDs)
  if not ok then ids = {} end
  for id in pairs(ids) do if isPole(id) then try(id) end end
  for pid in pairs(POLES) do if not ids[pid] and count(pid) > 0 then try(pid) end end
  return best
end

-- #151: the poles in the bank (bank slots and bank bags), read while the bank is open and kept per character in
-- DingRushLog.live.bankPoles ({[itemID] = true}); a bank that isn't readable (closed: no slots) keeps the cache
function Fish.ScanBank()
  local CC = C_Container
  local getN = (CC and CC.GetContainerNumSlots) or GetContainerNumSlots
  local getID = (CC and CC.GetContainerItemID) or GetContainerItemID
  if not (getN and getID) then return nil end
  local found, slots = {}, 0
  local function scan(b)
    local ok, n = pcall(getN, b)
    n = ok and num(n) or 0
    if b == -1 then slots = n end
    for slot = 1, n do
      local ok2, id = pcall(getID, b, slot)
      id = ok2 and num(id) or nil
      if id and id > 0 and isPole(id) then found[id] = true end
    end
  end
  scan(-1)
  if slots <= 0 then return nil end
  for b = 5, 12 do scan(b) end -- the bank bags (5: Mainline's reagent bag, a pole there is still the character's)
  local l = store()
  if l then l.bankPoles = found end
  return found
end

-- #151: does the character own a fishing pole? The one check every path asks (ProfPick's tool errand, the fishing tip, #152's upgrade): the main hand, the bags, the bank
-- (the cache above and the client's bank count), every pole in the game (POLE_INFO, any class 2 / subclass 20 item), and a character with Fishing above 1 (or casts on record) has one.
-- Returns owned, itemID, bonus, where ("equipped", "bags", "bank", "skill", "casts"); the best pole by bonus (kept in DingRushLog.live.pole); no itemID when only skill or casts say so.
function Fish.OwnedPole()
  local best, bb, where
  local function try(id, w)
    if not (id and isPole(id)) then return end
    local b = poleBonus(id) or 0
    if not best or b > bb then best, bb, where = id, b, w end
  end
  local okI, id = pcall(function() return GetInventoryItemID and P(GetInventoryItemID("player", K.MAIN_HAND)) end)
  if okI and type(id) == "number" then try(id, "equipped") end
  local okB, bp = pcall(bestBagPole)
  if okB and bp then try(bp, "bags") end
  local l = store()
  if l and type(l.bankPoles) == "table" then for pid in pairs(l.bankPoles) do try(num(pid), "bank") end end
  if C_Item and C_Item.GetItemCount then
    for pid in pairs(POLE_INFO) do
      local ok, n = pcall(C_Item.GetItemCount, pid, true)
      n = ok and num(n) or 0
      if n > count(pid) then try(pid, "bank") end
    end
  end
  if best then
    if l then l.pole = { id = best, bonus = bb } end
    return true, best, bb, where
  end
  local rank = Fish:Skill()
  if rank and rank > 1 then return true, nil, nil, "skill" end
  local s = l and l.fishStats
  if type(s) == "table" and (num(s.casts) or 0) > 0 then return true, nil, nil, "casts" end
  return false
end

-- #152: a better vendor pole than the one held, when it pays: the casts it saves over the planned fishing (now to the milestone or the route's Fishing goal, the higher; with the lure in use)
-- x seconds a cast, against its price at Plan.CopperSec (#262; a merchant read's price first). The errand carries worth = saved - gold seconds; the town tick drops a vendor farther than that.
-- Only vendor poles you can use and pay for. {id, name, bonus, held, heldBonus, to, saveSec, goldSec, worth, price} or nil.
do
  local function goldSec(copper, level) return DR.Plan.CopperSec(copper, level, "offers") end -- off: copper x mu
  Fish.GoldSec = goldSec
  -- the lowest price a merchant read saw for item, else the table's
  local function priceOf(id)
    local best
    local d = type(DingRushDB) == "table" and DingRushDB or nil
    local ms = d and type(d.offers) == "table" and type(d.offers.merchants) == "table" and d.offers.merchants
    for _, m in pairs(ms or {}) do
      local pr = type(m) == "table" and type(m.items) == "table" and num(m.items[id])
      if pr and pr > 0 and (not best or pr < best) then best = pr end
    end
    return best or (POLE_INFO[id] and POLE_INFO[id].price)
  end
  function Fish.PoleUpgrade(level)
    level = num(level) or (UnitLevel and num(UnitLevel("player"))) or 1
    local plan = Fish:Plan()
    if not plan then return nil end
    local z = plan.z or plan.zHere
    if not z then return nil end
    local own, held, hb = Fish.OwnedPole()
    if own and not held then
      local l = store()
      local lp = l and l.pole
      if type(lp) == "table" and num(lp.id) and num(lp.bonus) then held, hb = num(lp.id), num(lp.bonus) end
    end
    if not held then return nil end -- no pole (ProfPick's tool errand buys one) or one of unknown bonus
    local rank = plan.rank
    local _, goal = Fish:Milestone(rank, plan.max)
    local to = max(plan.to or rank, num(goal) or 0)
    if rank >= to then return nil end
    local g = plan.gear or {}
    local lure = max(num(g.lureBonus) or 0, plan.lure and num(plan.lure.bonus) or 0)
    local spc = plan.spc or K.SEC_PER_CAST
    local money = GetMoney and num(GetMoney()) or 0
    local cHeld = Fish.Casts(rank, to, z, hb + lure)
    local best
    for id, e in pairs(POLE_INFO) do
      local price = e.vendor and priceOf(id)
      if price and e.bonus and e.bonus > hb and (e.req or 0) <= level and money >= price then
        local cNew = Fish.Casts(rank, to, z, e.bonus + lure)
        if cNew then
          local save = ((cHeld or 2 * cNew) - cNew) * spc -- the held pole can't catch there: twice the casts
          local gs = goldSec(price, level)
          local worth = save - gs
          if worth >= K.MIN_GAIN and (not best or worth > best.worth) then
            best = { id = id, name = e.name, bonus = e.bonus, held = held, heldBonus = hb, to = to, saveSec = save,
              goldSec = gs, worth = worth, price = price }
          end
        end
      end
    end
    return best
  end
end

-- {pole = equipped pole ID, bonus (pole + gear/buffs), poleBonus, gearBonus, mod (the game's, nil: estimate), bagPole,
-- lureOn, lureBonus, lures = {{id, bonus, req, name, n}}}
function Fish:Gear(rank)
  local g = { bonus = 0, lures = {} }
  local id = GetInventoryItemID and P(GetInventoryItemID("player", K.MAIN_HAND))
  if type(id) == "number" and isPole(id) then g.pole, g.bonus = id, poleBonus(id) end
  if not g.pole then g.bagPole = bestBagPole() end
  if g.pole and GetWeaponEnchantInfo then
    local ok, has, exp = pcall(GetWeaponEnchantInfo)
    if ok and P(has) then g.lureOn, g.lureLeft = true, num(exp) and num(exp) / 1000 or nil end
  end
  for _, l in ipairs(LURES) do
    local n = count(l[1])
    if n > 0 and (rank or 0) >= l[3] then g.lures[#g.lures + 1] = { id = l[1], bonus = l[2], req = l[3], name = l[4], n = n } end
  end
  g.poleBonus, g.gearBonus = g.bonus, 0
  local mod = Fish.ReadMod() -- FishingSkill.lua
  local lure, gear = Fish.SplitMod(mod, g.bonus, g.lureOn, self.gearMod)
  if lure then -- #843: the game's total; the old guess only without it
    g.mod, g.gearBonus, g.bonus, g.lureBonus = mod, gear, g.bonus + gear, lure
    if not g.lureOn then self.gearMod = gear end
  else
    g.lureBonus = g.lureOn and (self.lastLure or 25) or 0
  end
  return g
end

-- The lure worth applying in zone z at rank: the smallest that stops getaways, else the biggest;
-- nil when the pole alone already catches everything.
function Fish.PickLure(list, rank, bonus, z)
  if not z or Fish.CatchChance(rank + bonus, z) >= 1 then return nil end
  local full, big
  for _, l in ipairs(list) do
    if Fish.CatchChance(rank + bonus + l.bonus, z) >= 1 then
      if not full or l.bonus < full.bonus then full = l end
    elseif not big or l.bonus > big.bonus then
      big = l
    end
  end
  local l = full or big
  return l and { id = l.id, bonus = l.bonus, name = l.name } or nil
end

-- The lure to buy for zone z (by the same rule over every lure your skill can use).
function Fish.LureToBuy(rank, bonus, z)
  local all = {}
  for _, l in ipairs(LURES) do if rank >= l[3] then all[#all + 1] = { id = l[1], bonus = l[2], name = l[4] } end end
  return Fish.PickLure(all, rank, bonus, z)
end

-- the lures a skill may use, the biggest bonus first: {{id, bonus, name}} (the buy tip tries them in turn)
function Fish.LuresFor(rank)
  local all = {}
  for _, l in ipairs(LURES) do if rank >= l[3] then all[#all + 1] = { id = l[1], bonus = l[2], name = l[4] } end end
  table.sort(all, function(a, b) if a.bonus ~= b.bonus then return a.bonus > b.bonus end return a.id < b.id end)
  return all
end

-- #153: the locals the later parts use (Fish._)
Fish._ = {}
Fish._.DOT = DOT
Fish._.RANK_NAME, Fish._.DOT_RGB = RANK_NAME, DOT_RGB
Fish._.COLOR_SAYS, Fish._.RANK_AT, Fish._.FISH_SPELL, Fish._.POLE_BUY = COLOR_SAYS, RANK_AT, FISH_SPELL, POLE_BUY
Fish._.DOCK, Fish._.RAW_FISH, Fish._.GOOD_COLOR, Fish._.P, Fish._.num = DOCK, RAW_FISH, GOOD_COLOR, P, num
Fish._.inCombat, Fish._.busy, Fish._.qdb, Fish._.itemName, Fish._.itemIcon = inCombat, busy, qdb, itemName, itemIcon
Fish._.mapName, Fish._.pt, Fish._.yd, Fish._.runSec, Fish._.store = mapName, pt, yd, runSec, store
Fish._.round5, Fish._.minutes, Fish._.bestOwnLure, Fish._.LURES = round5, minutes, bestOwnLure, LURES
