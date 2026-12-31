-- Nodes, part 1/3: the node types of the one live router (#129): placing a node, services, the class trainer. Every stop
-- besides quests is a scorer item priced by time (a preference is a price, never a filter, #119): Replan:LiveBuild calls
-- Nodes:Place(seq, ctx, env); a builder keeps its node when the plan comes out MARGIN_SEC better at the hurdle rate (#290).
local _, DR = ...

local Nodes = {}
DR.Nodes = Nodes

local floor, max, min, abs, ceil = math.floor, math.max, math.min, math.abs, math.ceil
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local tinsert, tremove = table.insert, table.remove

local K = {
  MARGIN_SEC = 30,                     -- a node must win this many seconds' worth at the hurdle rate
  TRAIN_SEC = 45, TRAIN_GAIN = 0.03, TRAIN_CAP = 0.15, -- per new spell, of the fight
  FIGHT_SHARE = 0.25,                  -- #1433: combat over all play, 21 recorded sessions (26.5 h, tools/review.py)
  TRAINER_STOPS = 16,                  -- #261: stops of the plan the class trainer is priced from (one per 5 % cell)
  TRAIN_NEAR_SEC = 120,                -- #125: spells due now and the trainer this close to the line go in.
                                       -- #399: the plan's trainer stop wins only within this of the nearest
  WEAPON_SEC = 30, WEAPON_COPPER = 1000, WEAPON_MIN = 0.1, FEE_CAP = 120, -- (Classic: 10s a skill)
  SWING_SEC = 2.5, SKILL_PMIN = 0.01, AVOID_CAP = 0.6, -- #159 skill-up: a swing or weapon strike; Classic's 1 % floor
  SHARE_LOW = -0.8,   -- #159: the worst kill share while it rises
                                       -- where the gear weights leave it out (seals and shocks scale with it)
  WEAPON_CANDS = 8, IDX_AHEAD = 3, IDX_BEHIND = 8, VENDOR_YD = 600, AH_SEC = 60, -- #146: weapons beyond the bags
  TRAIN_LEVELS = 10,                   -- #1436: a new spell serves at most this many levels (Train.Saving; as UTIL_LIFE)
  WEAPON_LEVELS = 2,                   -- a weapon serves this many levels past the plan (the saving it counts)
  -- Hearthstone (tools/hearth.py): where it saves the walk, waiting out the cooldown; tried with each far stop as the
  -- way back (Place:Try). BIND: at the inn by where the plan plays when your Hearthstone lands far away
  HEARTH_SEC = 25, HEARTH_PEN = 60,    -- cast + loading; the cooldown spent is worth a minute
  BIND_SEC = 20, BIND_HUB_YD = 500, BIND_FAR_YD = 1500, BIND_SHARE = 0.5, BIND_CAP = 600,
  -- grind block: a camp near where the plan ends, when it doesn't reach the level and the camp pays at least the
  -- level's usual rate (what the time to level assumes for the rest; #290, hurdleBid: its seconds an XP at most the
  -- plan's ask)
  GRIND_YD = 900, GRIND_MAX = 1800, GRIND_MIN = 1.0, GRIND_LO = 2, GRIND_HI = 1,
  grindHeld = false, -- new #115: no grind block while the plan holds stay work (V6.StayHasWork)
  grindHeldFold = false, -- #233 (P9): ... its fold-ins count as stay work too (with grindHeld)
  -- dungeon: the clear, its XP and open quests, the role's wait (DR.GroupWait "dungeon"); the settings (off, solo)
  -- price it, never ban it
  DUNGEON_FIGHT = 0.6, DUNGEON_CLEAR = 40, DUNGEON_TALK = 60,
  -- professions: a rank to train or a pattern to buy folds into a stop the plan makes ("also: ..."); town supplies:
  -- ammo, pet food, the Supply.KINDS that run short with no vendor on the stops: a BUY stop where it costs least
  -- (repairs, food and drink stay in the town errands)
  BUY_SEC = 30, FOLD_YD = 150, BUY_REACH = 1500, PROF_NEAR = 10,
  -- bag space (#172): BAG_FILL new stacks an hour; past full, loot is lost (LOOT_COPPER a level) and a vendor trip
  -- comes (FULL_TRIP_SEC). The mailbox is one the route comes within MAIL_HUB_YD of (#397), when the room and the
  -- held value pay the detour and DR.Bank.K.POSTAGE an item
  BAG_FILL = 14, LOOT_COPPER = 6, FULL_TRIP_SEC = 120, MAIL_SEC = 40, MAIL_HUB_YD = 900, -- #172 bag space
  HOLD_CAP_SEC = 900,                  -- #172: the value of holding counts this much at most
  -- death as travel (#123): die where the nearest learned graveyard is far closer to the next stop than the walk
  -- (Death.Price plus DIE_SEC and a price for the death), only when it saves WARP_MIN and WARP_FRAC of the leg; the
  -- step says so. Ordinary play plans 0 deaths.
  DIE_SEC = 40, WARP_PEN = 120, WARP_MIN = 180, WARP_FRAC = 0.3, WARP_LEG = 240, WARP_OFF = 3600,
}
Nodes.K = K

-- #146: weapon item subclass -> the skill's spell (Classic), and the classes that can learn it
local WEAPON = {
  [0] = { 196, "One-Handed Axes" }, [1] = { 197, "Two-Handed Axes" }, [2] = { 264, "Bows" }, [3] = { 266, "Guns" },
  [4] = { 198, "One-Handed Maces" }, [5] = { 199, "Two-Handed Maces" }, [6] = { 200, "Polearms" },
  [7] = { 201, "One-Handed Swords" }, [8] = { 202, "Two-Handed Swords" }, [10] = { 227, "Staves" },
  [13] = { 15590, "Fist Weapons" }, [15] = { 1180, "Daggers" }, [16] = { 2567, "Thrown" }, [18] = { 5011, "Crossbows" },
  [19] = { 5009, "Wands" },
}
Nodes.WEAPON = WEAPON
local RANGED = { [2] = true, [3] = true, [16] = true, [18] = true, [19] = true }
local CAN = {
  WARRIOR = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 15, 16, 18 }, PALADIN = { 0, 1, 4, 5, 6, 7, 8 },
  HUNTER = { 0, 1, 2, 3, 6, 7, 8, 10, 13, 15, 16, 18 }, ROGUE = { 2, 3, 4, 7, 13, 15, 16, 18 },
  PRIEST = { 4, 10, 15, 19 }, SHAMAN = { 0, 1, 4, 5, 10, 13, 15 }, MAGE = { 7, 10, 15, 19 },
  WARLOCK = { 7, 10, 15, 19 }, DRUID = { 4, 5, 10, 13, 15 },
}
-- how much of a kill the weapon is: { melee, ranged }
local WEIGHT = { HUNTER = { 0.1, 0.6 }, MAGE = { 0.05, 0.15 }, PRIEST = { 0.05, 0.15 }, WARLOCK = { 0.05, 0.15 } }
-- The weapon masters (Classic's teach lists): npc -> { name, city map, x, y, subclasses }. new #9: the core ships no
-- coordinates: x, y come from the data plugin (DingRush_Data places.masters, Nodes.UseSpots), else NpcDB's spawn in
-- that city (Nodes.MasterSpot); the services index (Questie's spawns) wins over both. With none, it isn't planned.
local MASTERS = {
  [11867] = { "Woo Ping", 1453, nil, nil, { 6, 7, 8, 10 } },
  [11865] = { "Buliwyf Stonehand", 1455, nil, nil, { 0, 1, 3, 4, 5, 13 } },
  [13084] = { "Bixi Wobblebonk", 1455, nil, nil, { 15, 16, 18 } },
  [11866] = { "Ilyenia Moonfire", 1457, nil, nil, { 2, 10, 13, 15, 16 } },
  [11868] = { "Sayoc", 1454, nil, nil, { 0, 1, 2, 13, 15, 16 } },
  [2704] = { "Hanashi", 1454, nil, nil, { 0, 1, 2, 10, 16 } },
  [11869] = { "Ansekhwa", 1456, nil, nil, { 3, 4, 5, 10 } },
  [11870] = { "Archibald", 1458, nil, nil, { 6, 7, 8, 15, 18 } },
}
Nodes.MASTERS = MASTERS

-- new #9: the data plugin's spots ({[npc] = {map, x, y}}) into MASTERS (a spot in another map than the master's
-- city is left out). Returns how many. It empties MasterSpot's cache (spotOf).
local spotOf = {}
function Nodes.UseSpots(spots)
  local n = 0
  spotOf = {}
  for id, p in pairs(type(spots) == "table" and spots or {}) do
    local e = MASTERS[id]
    if e and type(p) == "table" and tonumber(p[1]) == e[2] and tonumber(p[2]) and tonumber(p[3]) then
      e[3], e[4] = tonumber(p[2]), tonumber(p[3])
      n = n + 1
    end
  end
  return n
end

-- new #9: x, y of master id in its city: MASTERS' (the plugin's), else NpcDB's spawn there (Questie, or the
-- plugin's bracket), else nil.
function Nodes.MasterSpotReset() spotOf = {} end -- (a new NpcDB; tests)
function Nodes.MasterSpot(id)
  local e = MASTERS[id]
  if not e then return nil end
  if e[3] and e[4] then return e[3], e[4] end
  local c = spotOf[id]
  if c ~= nil then
    if c then return c[1], c[2] end
    return nil
  end
  local D, Dt = _G.NpcDB, DR.Data
  if not (type(D) == "table" and D.Get and Dt and Dt.AreaUi) then return nil end -- (asked again once there is one)
  local ok, spawns = pcall(D.Get, id, "spawns")
  local found
  if ok and type(spawns) == "table" then
    for area, pts in pairs(spawns) do
      if not found and Dt.AreaUi(area) == e[2] and type(pts) == "table" then
        for _, p in ipairs(pts) do
          if type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) and p[1] >= 0 then found = { p[1], p[2] } break end
        end
      end
    end
  end
  spotOf[id] = found or false
  if found then return found[1], found[2] end
  return nil
end
local MASTER_SIDE = { [1453] = "A", [1455] = "A", [1457] = "A", [1454] = "H", [1456] = "H", [1458] = "H" }
local HEARTHSTONE = 6948

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local function RP() return DR.Replan end
local function help() local R = RP(); return R and R.LiveHelp end
local function pause() local h = help(); if h and h.pause then h.pause() end end
local function travel(a, b)
  local R = RP()
  -- (new #114: the builders run in the plan's coroutine: a road walk of this leg may yield, Replan.Yieldable)
  if R and R.LiveTravel then
    if R.Yieldable then return R.Yieldable(R.LiveTravel, a, b) end
    return R.LiveTravel(a, b)
  end
  local d = DR.Nav.PointDistance(a, b)
  return d and d * DR.Model.K.PATH / DR.Model.K.RUN or 300
end
local function PD(a, b) return (a and b) and DR.Nav.PointDistance(a, b) or nil end
local function xpFor(level)
  local f = DR.Nav and DR.Nav.XPForLevel
  return (f and f(level)) or (1000 + level * 1500)
end
local function mins(sec)
  sec = tonumber(sec) or 0
  if sec < 90 then return format("%d s", max(1, floor(sec + 0.5))) end
  return format("%d min", floor(sec / 60 + 0.5))
end
local function mapName(map)
  local info = map and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map)
  return type(info) == "table" and info.name or nil
end
-- #181: inside a live plan its faction and class, read once (Replan.InPlan); the client elsewhere
local function plan()
  local R = RP()
  return R and R.InPlan and R.InPlan() or nil
end
local function classToken()
  local p = plan()
  if p and p.class then return p.class end
  local _, c = UnitClass("player")
  return DR.Plain(c)
end
local function className()
  local p = plan()
  if p and p.className then return p.className end
  local n = UnitClass("player")
  return DR.Plain(n)
end
local function side()
  local p = plan()
  if p and p.side then return p.side end
  return (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A"
end
-- #262 (Plan.CopperPerSec "nodes"): the plan's price of gold with Plan.K.goldNodes; off: 1 / mu (Value.lua)
local function copperPerSec(level)
  return (DR.Plan.CopperPerSec(level, "nodes"))
end
-- why a node type is not in this plan (info.skip: /dr router, the tests)
local function skip(P, kind, why)
  P.info.skip = P.info.skip or {}
  P.info.skip[kind] = why
end
-- one level's usual play time at your level (what the time to level assumes past the plan)
local function levelSec(level) return DR.Value.LevelSec(level) end

-- Walk a sequence as Replan:Score does: the place, seconds, level and value (the sum of it.v, seconds)
-- before each item (index 1..#seq + 1). Returns P, TT, LV, T, the XP left, VV and V.
local function walk(seq, ctx)
  local pos, T, lv, left, V = ctx.from, 0, ctx.level, ctx.xpLeft, 0
  local P, TT, LV, VV = {}, {}, {}, {}
  for k, it in ipairs(seq) do
    P[k], TT[k], LV[k], VV[k] = pos, T, lv, V
    if not it.run then
      if it.pos then
        if pos then T = T + travel(pos, it.pos) end
        pos = it.pos
      end
      if it.tp then pos = it.tp end
      T = T + (it.w or 0)
      V = V + (it.v or 0)
      left = left - (it.x or 0)
      while left <= 0 and lv < 60 do lv = lv + 1; left = left + xpFor(lv) end
    end
  end
  local n = #seq + 1
  P[n], TT[n], LV[n], VV[n] = pos, T, lv, V
  return P, TT, LV, T, left, VV, V
end
Nodes.Walk = walk
Nodes.Travel = travel

---------------------------------------------------------------------------
-- Placing a node
---------------------------------------------------------------------------
local Place = {}
Place.__index = Place

-- The best place for `it` (and `after` right behind it, a Hearthstone back), from index lo: k and the gain.
-- A place is allowed when the level reached there is it.req or more and it.after seconds have gone by.
-- it.placeAt (#397): only beside that stop, that index and the one after it.
function Place:Best(it, lo, after)
  local R = RP()
  local seq, hc = self.seq, self.hc
  local base = R:Score(seq, hc)
  local _, TT, LV = walk(seq, hc)
  local last = #seq + 1
  local from, to = max(1, lo or 1), last
  if it.placeAt then from, to = it.placeAt, min(last, it.placeAt + 1) end
  if from > to then return nil end
  local best, bestG
  for k = from, to do
    if (not it.req or LV[k] >= it.req) and (not it.after or TT[k] >= it.after)
      and (not after or not after.after or TT[k] >= after.after) then
      tinsert(seq, k, it)
      if after then tinsert(seq, k + 1, after) end
      local sc = R:Score(seq, hc)
      if after then tremove(seq, k + 1) end
      tremove(seq, k)
      local g = sc - base
      if not bestG or g > bestG then best, bestG = k, g end
      if k % 6 == 0 then pause() end
    end
  end
  return best, bestG
end

-- The Hearthstone item from where it lands now (nil: none, or used by this plan already).
function Place:HearthItem()
  local h = self.hearth
  if not h or self.hearthUsed then return nil end
  local s = { type = "HEARTH", node = "hearth", to = h.name, tp = { map = h.map, x = h.x, y = h.y },
    minutes = K.HEARTH_SEC / 60, pen = K.HEARTH_PEN }
  return { s = s, tp = s.tp, w = K.HEARTH_SEC, x = 0, pen = K.HEARTH_PEN, after = h.cd > 0 and h.cd or nil, node = "hearth" }
end

-- Try a node: alone, and (a far stop) with the Hearthstone back behind it. Kept when it pays; mandatory ones
-- (supplies running out) go in where they cost least. Returns true when it went in.
function Place:Try(it, why, mandatory, lo)
  local k, g = self:Best(it, lo)
  local hi = self:HearthItem()
  local k2, g2
  -- #397: a mailbox already on the route has no hearth "back" (it.noHearth). The way on is the route.
  if hi and it.pos and not it.tp and not it.noHearth then k2, g2 = self:Best(it, lo, hi) end
  local need = self.hc.lam * K.MARGIN_SEC
  local info = self.info
  local useH = g2 and (not g or g2 > g + need * 0.5)
  if useH then k, g = k2, g2 end
  if not k or (not mandatory and g < need) then
    info.skip = info.skip or {}
    info.skip[it.node or "?"] = k and format("%s: %s short", why or it.node, mins(max(0, need - (g or 0)) / self.hc.lam))
      or (why or it.node) .. ": no place for it"
    return false
  end
  tinsert(self.seq, k, it)
  it.placeAt, it.noHearth = nil, nil
  local saved = floor(g / self.hc.lam + 0.5)
  it.s.gain = saved
  if useH then
    hi.s.line = format("Hearthstone to %s after it", tostring(hi.s.to or "your inn"))
    hi.s.note = format("back to %s: the way back from %s", tostring(hi.s.to or "your inn"), tostring(why or "the stop"))
    tinsert(self.seq, k + 1, hi)
    self.hearthUsed = true
    info[#info + 1] = { kind = "hearth", text = hi.s.line, gain = 0 }
  end
  info[#info + 1] = { kind = it.node, text = it.s.line or why, gain = saved, at = k }
  return true
end

-- #1435: the part of a stop's saving (seconds) past the plan: less what its speed takes off the plan's own kills from
-- the first place it may go (index lo, level req). Score counts those through it.speed, so v is only this rest.
function Nodes.PastPlan(P, saving, speed, lo, req)
  local kills, mult, LV = 0, 1, nil
  if req then LV = select(3, walk(P.seq, P.hc)) end
  for k, it in ipairs(P.seq) do
    if not it.run then
      if (it.rank == 2 or it.kill) and k >= (lo or 1) and (not LV or LV[k] >= req) then kills = kills + (it.w or 0) * mult end
      if it.speed then mult = mult * (1 - it.speed) end
    end
  end
  return max(0, saving - speed * kills)
end

-- Services: trainers, inns, masters. The nearest entry of the services index (Live: QuestieDB NPCs with a trainer,
-- innkeeper, vendor or repair flag, your faction's) that `ok(n)` accepts, to ref: {npc, name, map, x, y}, yards.
local function nearestService(ref, ok)
  local L = DR.Live
  local svc = L and L.services
  if not (svc and ref) then return nil end
  local best, bd, k = nil, nil, 0
  local tmp = {}
  for ui, list in pairs(svc) do
    for _, n in ipairs(list) do
      k = k + 1
      if ok(n) then
        tmp.map, tmp.x, tmp.y = ui, n.x, n.y
        local d = PD(ref, tmp)
        if d and (not bd or d < bd) then best, bd = { npc = n.id, name = n.name, map = ui, x = n.x, y = n.y }, d end
      end
      if k % 400 == 0 then pause() end
    end
  end
  return best, bd
end
Nodes.NearestService = nearestService

-- QuestieDB's subNames are English ("Hunter Trainer"): the class token gives the name on any client. #165: given the
-- plan's stops ({map, x, y}), the trainer fewest seconds off the plan by the travel network (LiveTravel) from ref or a
-- stop wins, so a city the plan visits beats a nearer one across mountains. Returns the trainer and straight yards from ref.
function Nodes.ClassTrainer(ref, stops, need)
  local tok = classToken()
  local cls = type(tok) == "string" and (tok:sub(1, 1) .. tok:sub(2):lower()) or className()
  if type(cls) ~= "string" then return nil end
  local want = (cls .. " Trainer"):lower()
  local T = DR.Train
  need = need or (T and T.NeedLevel and T.NeedLevel())
  local function ok(n)
    return type(n.trainer) == "string" and n.trainer:lower():find(want, 1, true) ~= nil
      and (not (T and T.Teaches) or T.Teaches(n.id, need))
  end
  local L = DR.Live
  local svc = L and L.services
  if not (svc and ref) then return nil end
  -- where the plan goes: ref, then its stops (one per 5 % cell of a map, at most K.TRAINER_STOPS)
  local refs, seen = { ref }, {}
  for _, p in ipairs(type(stops) == "table" and stops or {}) do
    if #refs > K.TRAINER_STOPS then break end
    if type(p) == "table" and p.map and p.x and p.y then
      local key = format("%d:%d:%d", p.map, floor(p.x / 5), floor(p.y / 5))
      if not seen[key] then seen[key] = true; refs[#refs + 1] = p end
    end
  end
  local best, bestSec, bd, k = nil, nil, nil, 0
  for ui, list in pairs(svc) do
    for _, n in ipairs(list) do
      if ok(n) then
        local c = { map = ui, x = n.x, y = n.y }
        local sec
        for _, r in ipairs(refs) do
          local t = travel(r, c)
          if t and (not sec or t < sec) then sec = t end
          k = k + 1
          if k % 40 == 0 then pause() end
        end
        if sec and (not bestSec or sec < bestSec) then
          best, bestSec = { npc = n.id, name = n.name, map = ui, x = n.x, y = n.y, sec = sec }, sec
          bd = PD(ref, c)
        end
      end
    end
  end
  return best, bd
end

-- 1. Class trainer (#111): the share of a kill new spells take off: TRAIN_GAIN of the fight per spell, at most TRAIN_CAP;
-- n can be the want list's spells (Train:Plan(..).train), each with its own gain (less for a heal or a buff); a priced
-- utility (e.play, #1433) saves a share of the play itself, not of the fight.
function Nodes.SpellSpeed(n)
  local g, play = 0, 0
  if type(n) == "table" then
    for _, e in ipairs(n) do
      if e.play then play = play + e.play else g = g + (tonumber(e.gain) or K.TRAIN_GAIN) end
    end
  else
    g = K.TRAIN_GAIN * max(0, tonumber(n) or 0)
  end
  return min(K.TRAIN_CAP, min(K.TRAIN_CAP, g) * K.FIGHT_SHARE + play)
end

-- new #125: the plan's class trainer stop due at `level` (an Atlas plan's stops, tools/atlas.py train_stops): of the
-- current stay's (Moves.Stops) and the next stay's first, the one with the highest need.level at or below level (a
-- stop at a stay's last stage exit belongs to the next stay). -> {npc, need, at = {map, x, y}, name} or nil
function Nodes.PlanTrainStop(level)
  local Pl, MV = DR.Plan, DR.Moves
  local p = Pl and Pl.Get and Pl.Get()
  if not (p and MV and MV.Stops and type(p.atlas) == "table") then return nil end
  local cur = tonumber(p.cur) -- (the index: Plan.Current gives the stay itself)
  if not cur then return nil end
  level = tonumber(level) or 1
  local function due(s)
    local L = type(s) == "table" and MV.HasTodo(s, "train") and type(s.need) == "table" and tonumber(s.need.level)
    return L and L <= level and tonumber(s.town) and L or nil
  end
  -- (the due stop with the highest level: the stay's stops for 1 and 4 at one trainer and 8 at the next town's are all
  -- "due" at 8, and the one for 8 is where the plan is now)
  local pick, best
  local function consider(s)
    local L = due(s)
    if L and (not best or L > best) then pick, best = s, L end
  end
  for _, s in ipairs(MV.Stops(p, cur)) do consider(s) end
  consider(MV.NextStop(p, cur))
  if not pick then return nil end
  local at = MV.NpcAt(pick.town)
  if not at then return nil end
  local name
  for _, n in ipairs((DR.Live and DR.Live.services or {})[at.map] or {}) do
    if n.id == tonumber(pick.town) then name = n.name break end
  end
  if not name then
    local h = DR.Replan and DR.Replan.LiveHelp
    name = h and h.qget and h.qget("NpcDB", tonumber(pick.town), "name") or nil
  end
  return { npc = tonumber(pick.town), need = tonumber(pick.need.level), at = at, name = name }
end

-- The fewest seconds from any point of the line to at.
local function detour(stops, at)
  local sec
  for _, r in ipairs(stops) do
    local t = travel(r, at)
    if t and (not sec or t < sec) then sec = t end
  end
  return sec
end

-- Zone and subzone of a trainer: learned in play, else a child map at the spot (a city district).
local function trainerPlace(tr)
  local zone = mapName(tr.map)
  local sub
  local N = DR.Nav
  if N and N.SubzoneAt then sub = N.SubzoneAt(tr.map, tr.x, tr.y) end
  if (type(sub) ~= "string" or sub == "") and C_Map and C_Map.GetMapInfoAtPosition and tr.x and tr.y then
    local ok, info = pcall(C_Map.GetMapInfoAtPosition, tr.map, tr.x / 100, tr.y / 100)
    if ok and type(info) == "table" and info.mapID ~= tr.map and type(info.name) == "string"
      and (info.mapType == 3 or info.mapType == 5) then sub = info.name end
  end
  if sub == zone or sub == "" then sub = nil end
  return zone, sub
end

-- Seconds on foot after the last flight on the way from the closest point of the line; nil when that way has no flight.
local function flightTail(stops, at)
  local TN = DR.TravelNet
  if not (type(TN) == "table" and type(TN.Path) == "function" and at) then return nil end
  local from, best
  for _, r in ipairs(stops) do
    local t = travel(r, at)
    if t and (not best or t < best) then from, best = r, t end
  end
  if not from then return nil end
  local p = TN.Path(from, at)
  if not (type(p) == "table" and type(p.legs) == "table") then return nil end
  local after
  for _, l in ipairs(p.legs) do
    if l.mode == "flight" then after = 0
    elseif after and l.mode == "walk" then after = after + (tonumber(l.sec) or 0)
    elseif after then after = nil end
  end
  return after
end

local function choiceMin(sec)
  sec = tonumber(sec) or 0
  if sec < 50 then return format("%d s", max(1, floor(sec + 0.5))) end
  return format("%d min", max(1, floor(sec / 60 + 0.5)))
end

-- #399: why this trainer. The plan's stop on the way names itself; a flight's last walk is the time from the flight
-- master; anything else is the detour off the route.
local function trainerWhy(tr, stops, onPlan)
  local zone, sub = trainerPlace(tr)
  local place = sub or zone or tr.name or "the trainer"
  if onPlan then return format("%s: the plan's stop on your way", place) end
  local tail = flightTail(stops, tr)
  if tail then
    local head = (zone and sub) and format("%s, %s", zone, sub) or place
    if tail < 1 then return format("%s: at the flight master", head) end
    return format("%s: %s from the flight master", head, choiceMin(tail))
  end
  if tr.sec then return format("%s: %s off the route", place, choiceMin(tr.sec)) end
  return place
end

-- Class trainer: spells to learn now, or at the next level (then only after the level-up in the order). They make
-- the plan's kills after it quicker (it.speed); the rest of its saving is its value (it.v, Nodes.PastPlan).
function Nodes.Train(P)
  local T, env = DR.Train, P.env
  if not (T and T.Count) or env.level >= 60 then return end
  local level = env.level
  -- new #125: the plan's stop due now, and a fresh character's first visit to it (Train:FreshDue: nothing to read yet)
  local ps = Nodes.PlanTrainStop(level)
  local fresh = ps and T.FreshDue and T:FreshDue(ps, level, env.here) or false
  local now = tonumber((T:Count(level))) or 0
  local n0, n1 = tonumber((T:Count(level, true))) or 0, tonumber((T:Count(level + 1, true)))
  local req, n = nil, now
  if now <= 0 and not fresh then
    if n1 and n1 > n0 then req, n = level + 1, n1 - n0 else P.info.skip = P.info.skip or {}; P.info.skip.train = "nothing to train"; return end
  end
  local stops = {} -- #165: the plan's stops, so the trainer is the one closest to the plan by travel time
  if env.here then stops[1] = env.here end
  for _, it in ipairs(P.seq or {}) do if type(it.pos) == "table" then stops[#stops + 1] = it.pos end end
  local need = T.NeedLevel and T.NeedLevel(req or level) -- #473: a trainer whose list reaches these spells
  if ps and T.Teaches and not T.Teaches(ps.npc, need) then ps, fresh = nil, false end
  local best = Nodes.ClassTrainer(env.anchor or env.here, stops, need)
  -- #399: the plan's stop wins only on the way, within TRAIN_NEAR_SEC of the nearest trainer. Off the plan, the
  -- nearest by travel time is the stop (a city trainer straight from the flight master beats the plan's town).
  local tr, onPlan = best, false
  if ps and (fresh or not req) then
    local planSec = detour(stops, ps.at)
    local near = best and best.sec
    if not near or (planSec and planSec <= near + K.TRAIN_NEAR_SEC) then
      onPlan = true
      tr = { npc = ps.npc, name = ps.name or (best and best.npc == ps.npc and best.name) or nil, map = ps.at.map,
        x = ps.at.x, y = ps.at.y, sec = planSec or near }
    end
  end
  if not tr then P.info.skip = P.info.skip or {}; P.info.skip.train = "no class trainer known (services index)"; return end
  local why = trainerWhy(tr, stops, onPlan)
  -- new #59: a trainer you skipped comes back only when a level brings a wanted spell it didn't offer then, or the
  -- visit is free (by the plan's way, some time after the skip): never a trip for it
  local held = T.SkipHolds and T:SkipHolds(req or level, req ~= nil)
  if held and not (T.FreeVisit and T.FreeVisit(held, tr.sec)) then
    skip(P, "train", format("you skipped the trainer at level %d: it waits for new spells to train or a stop by it",
      tonumber(held.level) or level))
    return
  end
  if fresh then
    -- (nothing to read: the visit itself reads the trainer's window, and from then on the book says what it has)
    local s = { type = "TRAIN", node = "train", npc = tr.npc, name = tr.name, map = tr.map, x = tr.x, y = tr.y,
      trainLevel = level, minutes = K.TRAIN_SEC / 60, speed = 0, v = 0, why = why,
      note = onPlan and "your class spells: the plan's stop at your trainer" or "your class spells" }
    s.line = format("Class trainer %s: your class spells%s", tostring(tr.name or "trainer"),
      onPlan and " (the plan's stop)" or "")
    P:Try({ s = s, pos = s, w = K.TRAIN_SEC, x = 0, v = 0, speed = 0, node = "train", mandatory = true },
      "the class trainer", true)
    return
  end
  -- new #59: the want list: the spells your talent tree uses, within the gold plan, each with its own gain
  local plan = T.Plan and T:Plan(req or level, req ~= nil) or nil
  local spells = type(plan) == "table" and plan.named and type(plan.train) == "table" and #plan.train > 0 and plan.train or nil
  if type(plan) == "table" and plan.named and not spells then
    skip(P, "train", "nothing to train that your spec uses and the gold plan allows")
    return
  end
  -- #125: spells due now (Train:DueNow: wanted, paid for, no skip, not a few kills from more) and a trainer stop due, or
  -- the trainer within TRAIN_NEAR_SEC of the line: mandatory, where it costs least. #399: a far plan stop still forces
  -- the visit, at the nearest trainer. The priced rule below underprices a spell at low level.
  local must
  if not req and T.DueNow and T:DueNow(level, tr.sec) then
    if ps or (tr.sec and tr.sec <= K.TRAIN_NEAR_SEC) then must = true end
  end
  local speed = Nodes.SpellSpeed(spells or n)
  local after = Nodes.PastPlan(P, T.Saving(spells or n, req or level), speed, nil, req) -- the rest of it after the plan
  local cost = T.Cost and tonumber((T:Cost(req or level))) or nil -- #146: the spells' price, held back for them
  if spells then cost = plan.cost end
  local text = T.SpellText and T.SpellText(plan) or nil
  local s = { type = "TRAIN", node = "train", npc = tr.npc, name = tr.name, map = tr.map, x = tr.x, y = tr.y,
    trainLevel = req or level, minutes = K.TRAIN_SEC / 60, speed = speed, v = floor(after + 0.5),
    cost = cost and cost > 0 and cost or nil,
    note = text or format("%d new spell%s: kills ~%d%% quicker", n, n == 1 and "" or "s", floor(speed / K.FIGHT_SHARE * 100 + 0.5)) }
  s.line = format("Class trainer %s%s: %s", tostring(tr.name), req and format(" at level %d", req) or "",
    text or format("%d new spell%s", n, n == 1 and "" or "s"))
  s.why = why
  s.vp = { spells = s.v } -- (C2) what the value is, by component: the rest of the saving after the plan (D3)
  P:Try({ s = s, pos = s, w = K.TRAIN_SEC, x = 0, v = s.v, vp = s.vp, req = req, speed = speed, node = "train",
    mandatory = must and true or nil }, "the class trainer", must and true or nil)
end

-- #153: the locals the later parts use (each re-localizes them from Nodes._)
Nodes._ = {}
Nodes._.K, Nodes._.WEAPON, Nodes._.RANGED, Nodes._.CAN, Nodes._.WEIGHT = K, WEAPON, RANGED, CAN, WEIGHT
Nodes._.MASTERS, Nodes._.MASTER_SIDE, Nodes._.HEARTHSTONE, Nodes._.RP = MASTERS, MASTER_SIDE, HEARTHSTONE, RP
Nodes._.help, Nodes._.pause, Nodes._.travel, Nodes._.PD, Nodes._.mins = help, pause, travel, PD, mins
Nodes._.mapName, Nodes._.classToken, Nodes._.side, Nodes._.copperPerSec = mapName, classToken, side, copperPerSec
Nodes._.skip, Nodes._.levelSec, Nodes._.walk, Nodes._.Place = skip, levelSec, walk, Place
Nodes._.nearestService = nearestService
