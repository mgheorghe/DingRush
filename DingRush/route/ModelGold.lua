-- The one cost model's second part (#75, #153): the price of gold and the tools (the mount, XP food, First Aid), the
-- kill memo (#1027) and the measured dungeon clears (#1144). No game calls, as Model.lua: every loader of Model.lua
-- loads this file after it.
local _, DR = ...
local Model = DR.Model
local floor, max, min = math.floor, math.max, math.min
local ipairs, tonumber = ipairs, tonumber
local K = Model.K
---------------------------------------------------------------------------------------------------- dungeons
-- the measured runs by dungeon (tools/dungeonruns.py, #231, #1144): clear (minutes, the mean of first in to last out,
-- runs back in), kills (a run), n (runs), ml_off and elite (none where the quest database lacks the mobs)
Model.DUNGEON.MEASURED = {
  ScarletMonasteryGraveyard = { clear = 20.6, kills = 56.3, n = 3, ml_off = -2.5, elite = 0.53 },
  ScarletMonasteryLibrary = { clear = 27.5, kills = 72.8, n = 4, ml_off = -2.7, elite = 1 },
  ScarletMonasteryArmory = { clear = 22.2, kills = 70.2, n = 4, ml_off = -4.1, elite = 0.85 },
  ScarletMonasteryCathedral = { clear = 29.1, kills = 65.9, n = 8, ml_off = -4.1, elite = 1 },
  Gnomeregan = { clear = 83.2, kills = 265, n = 4, ml_off = -5.2, elite = 0.5 },
  Dalaran = { clear = 110.8, kills = 166, n = 1 }, -- #231: one run with a death's run back
  Stockade = { clear = 25.4, kills = 69, n = 1, ml_off = -3.6, elite = 1 },
  HallOfThanes = { clear = 68.2, kills = 139, n = 2 }, -- #231
  Deadmines = { clear = 57.6, kills = 161, n = 1, ml_off = -2.8, elite = 0.64 }, -- #231
  -- #1144 (21 Dec): the dungeons the runs reached since; Scholomance's mean holds a short run (68 kills)
  DrownedCity = { clear = 84.1, kills = 260, n = 1 },
  Kroldok = { clear = 91.5, kills = 171.3, n = 3 },
  Uldaman = { clear = 55.5, kills = 171, n = 5, ml_off = -5.4, elite = 0.58 },
  ZulFarrak = { clear = 66.5, kills = 254.7, n = 3, ml_off = -4.1, elite = 0.8 },
  Maraudon = { clear = 115.5, kills = 344, n = 2, ml_off = -4.7, elite = 0.53 },
  AlcazPrison = { clear = 28, kills = 70.8, n = 4 },
  Scholomance = { clear = 78.1, kills = 186, n = 3, ml_off = -0.6, elite = 0.66 },
  Stratholme = { clear = 75.5, kills = 236, n = 1, ml_off = -1.9, elite = 0.64 },
}
---------------------------------------------------------------------------------------------------- gold
-- The price of gold (DESIGN-V6 section 4). Copper per hour rates throughout.
Model.GOLD = {
  FLOOR_SHARE = 0.25,   -- gold is worth a quarter of the time it takes to earn
  COIN_EXP = 1.5,       -- coin and vendor value per kill ~ mob level^1.5
  UPKEEP_EXP = 1.0,     -- food and drink ~ level
  REPAIR_COMBAT = 25,   -- 25c x level per hour of kill loop
  TAIL_PRIOR_H = 4,     -- the measured rates' weight against the route's own: at least this many hours
  BAND_Z = 1,           -- no premium while the gap is within this many sd of the projection
  MOUNT_SPEED = 0.6, TRAVEL_SHARE = 0.3, DUAL_SPEC_HOUR = 0.05, LATE_SHARE = 0.5, GOLD = 10000,
}
local GK = Model.GOLD

-- Copper spent an hour at level L: food and drink, travel and postage, repairs (the kill loop's share f_kill).
function Model.Upkeep(U, L, f_kill)
  local food = (U.food or 0) * (max(1, L) / max(1, U.level or L)) ^ GK.UPKEEP_EXP
  local rep = max(GK.REPAIR_COMBAT * L * (f_kill or 0), U.repair or 0)
  return food + (U.travel or 0) + rep
end

-- The route's rates for the projection: its own per hour, shrunk toward the measured ones (scaled to the route's
-- level), weighted by hours. R = {quest, loot, hours, level}; Ms = {quest, loot, level, hours} (nil: none measured);
-- qs = {[level] = mean quest money} (nil: quest money does not scale). -> quest, loot (copper per hour at R.level)
function Model.GoldTails(R, Ms, qs)
  local hours, Lr = R.hours or 0, R.level or 1
  local q, lo = R.quest or 0, R.loot or 0
  if not Ms then return q, lo end
  local w = max(GK.TAIL_PRIOR_H, Ms.hours or 0)
  if Ms.quest then
    local qm = Ms.quest
    local a, b = qs and qs[floor(Lr + 0.5)], qs and qs[floor((Ms.level or Lr) + 0.5)]
    if a and b and b > 0 then qm = qm * a / b end
    q = (hours * q + w * qm) / (hours + w)
  end
  if Ms.loot then
    local lm = Ms.loot * (max(1, Lr - 1) / max(1, (Ms.level or Lr) - 1)) ^ GK.COIN_EXP
    lo = (hours * lo + w * lm) / (hours + w)
  end
  return q, lo
end

-- Copper an hour earned less upkeep at level L, from the tails at R.level scaled to L (training not counted).
function Model.GoldNet(G, L)
  local R = G.route or {}
  local q, lo = Model.GoldTails(R, G.measured, G.qscale)
  local qs, Lr = G.qscale, R.level or L
  local qs0 = qs and qs[floor(Lr + 0.5)]
  if qs0 and qs0 > 0 then q = q * ((qs[floor(L)] or qs0) / qs0) end
  lo = lo * (max(1, L - 1) / max(1, Lr - 1)) ^ GK.COIN_EXP
  return q + lo - Model.Upkeep(G.upkeep or {}, L, R.f_kill)
end

-- The floor: gold after the purchases is worth FLOOR_SHARE of the time to earn it, at the higher of the income measured
-- (G.earned, gross; 1g/h unknown) and the net income at the purchase level (a new character's first
-- hours earn a few silver). G.gold_value (seconds a gold) is used as given.
function Model.GoldFloor(G, L)
  if G.gold_value then return max(0, G.gold_value / GK.GOLD) end
  local f0 = GK.FLOOR_SHARE * 3600 / max(1, G.earned or GK.GOLD)
  local net = L and Model.GoldNet(G, L)
  if not net or net <= 0 then return f0 end
  return min(f0, GK.FLOOR_SHARE * 3600 / net)
end

-- The share of an hour of play lost while a purchase waits for its gold: the mount the travel share x (1 - 1 /
-- (1 + MOUNT_SPEED)), dual spec DUAL_SPEC_HOUR, a purchase of training alone LATE_SHARE. P.milestones = {{kind,
-- cost}}: of several, the one that waits is the least worth a copper (bought last); P.late: given.
local function lateOf(kind, travel)
  if kind == "riding" then return (travel or GK.TRAVEL_SHARE) * (1 - 1 / (1 + GK.MOUNT_SPEED)) end
  if kind == "dual_spec" then return GK.DUAL_SPEC_HOUR end
  return GK.LATE_SHARE
end
function Model.LateHour(P, travel)
  if P.late then return P.late end
  local best, bv
  for _, m in ipairs(P.milestones or {}) do
    local c = tonumber(m.cost or m[2]) or 0
    if c > 0 then
      local v = lateOf(m.kind or m[1], travel)
      if not bv or v / c < bv then best, bv = v, v / c end
    end
  end
  if best then return best end
  if P.kind then return lateOf(P.kind, travel) end
  return GK.LATE_SHARE
end

-- One purchase's price. P = {level, need (copper on reaching it, owed training included), gold (projected), sd, share,
-- milestones, kind or late, options = {{price, gold (nil: no limit)}}}; G as GoldPrice's.
-- -> lambda (seconds per copper), {floor, status = track | band | short, gap, band, short, late}
function Model.GoldSolve(P, G)
  local L = P.level or 40
  local fl = Model.GoldFloor(G, L)
  local gap = (P.need or 0) - (P.gold or 0)
  local band = (G.band or GK.BAND_Z) * (P.sd or 0)
  local status, short = "short", 0
  if gap <= 0 then status = "track" elseif gap <= band then status = "band" else short = gap * (P.share or 1) end
  local net = Model.GoldNet(G, L)
  local lv = Model.LateHour(P, G.route and G.route.travel)
  local late = net > 0 and max(fl, lv * 3600 / net) or 4 * fl
  local info = { floor = fl, status = status, gap = gap, band = band, short = short, late = late, net = net }
  if short <= 0 then return fl, info end
  -- the money-saving options in order of seconds per copper, taken until they cover the shortfall; waiting past the
  -- purchase (late) has no limit, so it caps the price
  local opts = { { price = late } }
  for _, o in ipairs(P.options or {}) do opts[#opts + 1] = o end
  table.sort(opts, function(a, b) return (a.price or 0) < (b.price or 0) end)
  local left, lam = short, fl
  for _, o in ipairs(opts) do
    if left <= 0 then break end
    local g = o.gold
    if g == nil then
      lam, left = max(lam, o.price or 0), 0
    elseif g > 0 then
      lam, left = max(lam, o.price or 0), left - g
    end
  end
  return lam, info
end

-- Seconds per copper at t seconds from now: the lambda of the first purchase ahead the plan is short for, else the floor
-- at the next purchase, 0 after the last. G = {earned, gold_value, band, route, measured, qscale, upkeep, purchases =
-- {P with P.t, ordered}}. -> seconds per copper, the purchase's GoldSolve parts (nil after the last)
function Model.GoldPrice(G, t)
  t = t or 0
  local nxt, nInfo
  for _, P in ipairs(G.purchases or {}) do
    if (P.t or 0) >= t then
      local lam, info = Model.GoldSolve(P, G)
      if info.status == "short" then return lam, info end
      if not nxt then nxt, nInfo = P, info end
    end
  end
  if not nxt then return 0, nil end
  return nInfo.floor, nInfo
end

---------------------------------------------------------------------------------------------------- goals at 60
-- #779: the epic mount at 60 (copper: Forever's Journeyman Riding with the epic included; the paladin and warlock class
-- quests' fees and materials, ESTIMATE) and the priority's weight W: an hour farming its gold at 60 in leveling hours.
Model.GOAL = { LEVEL = 60, EPIC = 10000000, EPIC_PALADIN = 6500000, EPIC_WARLOCK = 7000000, FAST_W = 0, BALANCED_W = 1,
  GOLD_W = 2 }
local GO = Model.GOAL
function Model.EpicCost(cls) return GO["EPIC_" .. tostring(cls or "")] or GO.EPIC end
function Model.GoalWeight(priority)
  return (priority == "fast" and GO.FAST_W) or (priority == "gold" and GO.GOLD_W) or GO.BALANCED_W
end

-- The gold the goal at 60 holds now. Q = {level, have, cls, priority, mailIn, train (copper owed on the way), secs =
-- function(L) seconds of play at level L}; G as GoldNet's. The gold earned on the way and mailed in pays first; the
-- rest is held from what you have, x min(1, W). -> reserve (copper), {need, earn, short, w, lam (seconds a copper)}
function Model.GoalReserve(Q, G)
  local L0, L1 = Q.level or 1, GO.LEVEL
  local need = Model.EpicCost(Q.cls) + max(0, Q.train or 0)
  local earn = 0
  for l = floor(L0), L1 - 1 do
    local s = (Q.secs and Q.secs(l) or 0) * (l == floor(L0) and (1 - (L0 - l)) or 1)
    if s > 0 then earn = earn + max(0, Model.GoldNet(G, l)) * s / 3600 end
  end
  local w = Model.GoalWeight(Q.priority)
  local short = max(0, need - earn - max(0, Q.mailIn or 0))
  local have = max(0, Q.have or 0)
  local reserve = floor(min(have, short) * min(1, w) + 0.5)
  local net = Model.GoldNet(G, L1 - 1)
  local lam = Model.GoldFloor(G, L1)
  if short > have and net > 0 then lam = max(lam, w * 3600 / net) end
  return reserve, { need = need, earn = floor(earn + 0.5), short = floor(short + 0.5), w = w, lam = lam }
end

---------------------------------------------------------------------------------------------------- tools
-- What a tool changes in a price and what it costs (new #88, DESIGN-V6 5.7): its payback is two re-times of the plan
-- (with and without it) less its seconds and copper. Every number is an ESTIMATE until play measures it.
Model.TOOLS = {
  MOUNT = { level = 40, cost = 1000000, honored = 900000, free = { PALADIN = true, WARLOCK = true }, trip = 600 },
  FOOD = { pct = 0.05, dur = 900, eat = 10, level = 15, copper = 20, stack = 40, buy = 180 },
  FIRST_AID = { level = 5, BANDAGE = 8, EAT_EQ = 18, DEBUFF = 60, CRAFT = 3, CLOTH = 0.6, TRAIN = 1200, COPPER = 20000,
    HEALTH = { WARRIOR = 1, ROGUE = 1, HUNTER = 0.7, WARLOCK = 0.5, MAGE = 0.3 } },
  -- #485 the Cozy Sleeping Bag (item 211527): +pct XP for dur s of play, setup s in it each time (XPBuff's KNOWN,
  -- measured); kills: 40 recorded same-mob pairs at x1.03 (212 -> 218, 293 -> 302); chain: the quests that earn it (ESTIMATE)
  BAG = { item = 211527, level = 14, pct = 0.03, dur = 7200, setup = 180, kills = true, chain = 7200 },
  -- #554 potions: cd and the ranks are cMaNGOS item_template/spell_template (rank: level, mean restore, vendor copper,
  -- item, name); use, buy, stack and MANA (the share of a class's rest that is mana) are ESTIMATEs (TunablesRegB)
  POTION = { level = 1, cd = 120, use = 0.5, buy = 30, stack = 10,
    MANA = { PRIEST = 1, PALADIN = 1, DRUID = 1, SHAMAN = 1, MAGE = 0.7, WARLOCK = 0.5, HUNTER = 0.3 },
    HP = { { 1, 80, 20, 118, "Minor Healing Potion" }, { 3, 160, 100, 858, "Lesser Healing Potion" },
      { 12, 320, 300, 929, "Healing Potion" }, { 21, 520, 500, 1710, "Greater Healing Potion" },
      { 35, 800, 1000, 3928, "Superior Healing Potion" }, { 45, 1400, 4000, 13446, "Major Healing Potion" } },
    MP = { { 5, 160, 40, 2455, "Minor Mana Potion" }, { 14, 320, 120, 3385, "Lesser Mana Potion" },
      { 22, 520, 480, 3827, "Mana Potion" }, { 31, 800, 480, 6149, "Greater Mana Potion" },
      { 41, 1200, 1600, 13443, "Superior Mana Potion" }, { 49, 1800, 6000, 13444, "Major Mana Potion" } } },
  -- gold an Atlas plan earns an hour net of upkeep and training at NET_LEVEL, x (level - 1) ^ COIN_EXP, when no
  -- planner route says its own (ESTIMATE: the paladin's 1g 10s an hour at 28, less training)
  NET = 8000, NET_LEVEL = 28,
}
local TK = Model.TOOLS

-- The mount (riding at MOUNT.level: every walked yard +60 %, PlanSearch's mountF): its copper for a class, 100 g
-- with the first mount, 90 g at Honored (the home city), free for the class mounts (tools/budget_costs.py has the same). MOUNT.trip:
-- the trainer and the vendor, or the class quest. Model.MountLevel: the level its gold is in hand at.
function Model.MountCost(cls, honored)
  if TK.MOUNT.free[cls or ""] then return 0 end
  return honored and TK.MOUNT.honored or TK.MOUNT.cost
end

-- XP food: +FOOD.pct kill XP for FOOD.dur s of play (Boiled Clams, XPBuff's KNOWN), FOOD.eat s to eat, from
-- FOOD.level; bought FOOD.stack at a time at an auction house (FOOD.buy s a visit, FOOD.copper each: the TSM
-- snapshot of #78). One food's seconds (the eating and its share of a visit) and copper.
function Model.FoodCost()
  local F = TK.FOOD
  return F.eat + F.buy / max(1, F.stack), F.copper
end

-- First Aid on one kill: the kill cycle with bandages over without (1: a class whose rest is not health). A kill's
-- health rest (HEALTH) goes over EAT_EQ bandages, one per DEBUFF s, x CLOTH; each saves EAT_EQ - BANDAGE s and costs
-- CRAFT s. TRAIN s and COPPER: the trainer visits, the Expert book and the Artisan quest, once, at FIRST_AID.level.
function Model.RestF(level, ml, elite, cls)
  local A = TK.FIRST_AID
  local h = A.HEALTH[cls or ""]
  if not h or h <= 0 then return 1 end
  local fight, rest = Model.RawParts(level, ml, elite, cls)
  local cyc = (fight + rest + K.LOOT) * K.WALK
  local n = min(rest * h / A.EAT_EQ, cyc / A.DEBUFF) * A.CLOTH
  local save = n * (A.EAT_EQ - A.BANDAGE - A.CRAFT)
  if save <= 0 or cyc <= 0 then return 1 end
  return max(0.5, 1 - save / cyc)
end

-- #554: a class's potion at a level: health (FIRST_AID.HEALTH's share of its rest) or mana (POTION.MANA's), the larger;
-- the best rank by level; save: the seconds the level's vendor food or drink (gear/World.lua) takes for its restore.
-- -> {kind, share, item, name, restore, copper, save} or nil (a class without a share, no rank yet, no rate table)
function Model.PotionAt(level, cls)
  local P = TK.POTION
  local h, m = TK.FIRST_AID.HEALTH[cls or ""] or 0, P.MANA[cls or ""] or 0
  if h <= 0 and m <= 0 then return nil end
  local hp = h >= m
  local best
  for _, r in ipairs(hp and P.HP or P.MP) do if level >= r[1] then best = r end end
  local GM = DR.GearMath and DR.GearMath._ and DR.GearMath._.mobs
  local tbl = GM and GM[hp and "food" or "drink"]
  if not (best and tbl) then return nil end
  local rate
  for _, r in ipairs(tbl) do if not rate or level >= r[1] then rate = r[2] / r[3] end end
  return { kind = hp and "hp" or "mp", share = hp and h or m, item = best[4], name = best[5], restore = best[2],
    copper = best[3], save = best[2] / max(1e-9, rate) }
end

-- #554 a potion on one kill, as RestF: the kill cycle with potions over without. The kill's rest (its kind's share) goes
-- over the potion's save, at most one per POTION.cd s of cycle, x POTION.use; none when the save is under pot.buy s +
-- its copper x pot.lam. -> factor, potions a kill
function Model.PotionF(level, ml, elite, cls, pot)
  local u = Model.PotionAt(level, cls)
  if not u or u.save <= (tonumber(pot and pot.buy) or 0) + u.copper * (tonumber(pot and pot.lam) or 0) then return 1, 0 end
  local fight, rest = Model.RawParts(level, ml, elite, cls)
  local cyc = (fight + rest + K.LOOT) * K.WALK
  if cyc <= 0 then return 1, 0 end
  local n = min(rest * u.share / u.save, cyc / TK.POTION.cd) * TK.POTION.use
  return max(0.5, 1 - n * u.save / cyc), n
end

-- The level the mount's gold is in hand at: from L0, gap copper short, earning Model.GoldNet(G, l) an hour over the
-- plan's seconds per level (secs: PlanSearch.Retime's r.lv; L0's from L0 on).
-- -> the level with its fraction (61: not by 60), the seconds of play waited
function Model.MountLevel(G, gap, L0, secs)
  L0 = tonumber(L0) or TK.MOUNT.level
  gap = tonumber(gap) or 0
  if gap <= 0 then return L0, 0 end
  local left, waited = gap, 0
  local l0 = floor(L0)
  for l = l0, 59 do
    local s = tonumber(secs and secs[l]) or 0 -- (of level l0: the part of it from L0 on, as a re-time from L0 has it)
    local net = Model.GoldNet(G, l)
    if s > 0 and net > 0 then
      local got = net * s / 3600
      if got >= left then
        local part = left / got
        return (l == l0 and L0 or l) + part * (l == l0 and (1 - (L0 - l0)) or 1), waited + s * part
      end
      left, waited = left - got, waited + s
    end
  end
  return 61, waited
end

---------------------------------------------------------------------------------------------------- the other side's land
-- #478: a dungeon's way across the other side's land, in expected seconds to 60 (atlas_dungeons.hostile_risk, the same
-- sum). The run logs record no PvP death (dd names no player killer): the hazards are ESTIMATEs to sweep on the gate.
Model.HOSTILE = {
  PVP = 0,              -- the realm: 0 PvE (the default; the game's setting pvpRealm says), 1 PvP
  PVE_HAZ = 0.00167,    -- deaths a second flagged by the other side's capital, any realm (one in 10 min). ESTIMATE
  PVP_HAZ = 0.00083,    -- deaths a second on their land, PvP (one in 20 min). ESTIMATE
  GAP_F = 0.1,          -- the hazard x (1 + GAP_F x levels the likely players are above you). ESTIMATE
  GAP_MIN = 0.25,       -- ... at least this
  GAP_MAX = 3,          -- ... at most this
  FLAG_SEC = 300,       -- the PvP flag stays this long after you leave their ground (the game's rule)
  CAP_SEC = 30,         -- s on their capital's ground at the portal, each way. ESTIMATE
  CORPSE_F = 1,         -- a corpse run x the way's seconds across their land (the nearest own graveyard). ESTIMATE
  SICK_LEVEL = 10,      -- a spirit res gives resurrection sickness past this level ...
  SICK_MAX = 600,       -- ... 1 min a level over it, at most this (s)
  SICK_F = 0.75,        -- ... and costs this share of its time (stats -75 %)
  RES_SEC = 30,         -- s of a release and a res
  GROUP_SEC = 300,      -- s the dungeon group waits or re-forms for a death on the way. ESTIMATE
}
local HK = Model.HOSTILE

-- Exposure x deaths a second x a death's seconds. trip: s one way across their land; cap: 1, the portal is on their
-- capital's ground (flagged on any realm); plv: the likely players' level; pvp: nil, HK.PVP. -> risk s, exposure s
function Model.HostileRisk(trip, cap, level, plv, pvp)
  trip, level = tonumber(trip) or 0, tonumber(level) or 1
  if pvp == nil then pvp = (tonumber(HK.PVP) or 0) > 0 end
  local capOn = cap == 1 or cap == true
  if trip <= 0 and not capOn then return 0, 0 end
  local flag = capOn and (HK.FLAG_SEC + 2 * HK.CAP_SEC) or 0
  local open = pvp and 2 * trip or 0 -- (PvP: the open land too; the flagged time keeps the flagged hazard)
  local gap = min(HK.GAP_MAX, max(HK.GAP_MIN, 1 + HK.GAP_F * ((tonumber(plv) or level) - level)))
  local deaths = (flag * HK.PVE_HAZ + open * HK.PVP_HAZ) * gap
  local run = trip * HK.CORPSE_F
  if level > HK.SICK_LEVEL then run = min(run, min(HK.SICK_MAX, (level - HK.SICK_LEVEL) * 60) * HK.SICK_F) end
  return floor(deaths * (run + HK.RES_SEC + HK.GROUP_SEC) + 0.5), floor(flag + open + 0.5)
end

-- #614: the gear a run brings, in seconds at `rate` (XP/s): list = the spec's upgrades {p, gxp, slot?} (the addon's D.OpenKeys,
-- the planner's the same); run k sees the chance runs 1..k-1 missed (run_values, tools/dungeon_catalog.py).
-- rewards: quest reward upgrades' gxp, each at REWARD_P, first run only. -> gear (nil: no per-item data), reward.
function Model.DungeonGear(list, run, rewards, rate)
  rate = tonumber(rate) or 0
  local reward = 0
  for _, r in ipairs(type(rewards) == "table" and rewards or {}) do
    reward = reward + Model.K.REWARD_P * (tonumber(type(r) == "table" and (r.gxp or r[1]) or r) or 0)
  end
  if (tonumber(run) or 1) > 1 then reward = 0 end
  reward = rate > 0 and reward / rate or 0
  if type(list) ~= "table" then return nil, reward end
  local k = max(1, floor(tonumber(run) or 1))
  local bySlot, order = {}, {}
  for i, g in ipairs(list) do
    local sl = g.slot or ("#" .. i)
    if not bySlot[sl] then bySlot[sl] = {}; order[#order + 1] = sl end
    bySlot[sl][#bySlot[sl] + 1] = { p = tonumber(g.p or g[1]) or 0, gxp = tonumber(g.gxp or g[2]) or 0 }
  end
  local xp = 0
  for _, sl in ipairs(order) do
    local cs = bySlot[sl]
    table.sort(cs, function(a, b) return a.gxp > b.gxp end)
    local miss = 1
    for _, c in ipairs(cs) do
      xp = xp + c.gxp * c.p * miss * (1 - c.p) ^ (k - 1)
      miss = miss * (1 - c.p)
    end
  end
  return rate > 0 and xp / rate or 0, reward
end

-- #614: an upgrade's XP = the kill time it saves (c0, c1: the gear model's kill cycle, Cast.lua cycle_s, without and with it) over
-- GEAR_LEVELS worn levels x GEAR_SHARE; tools/dungeon_catalog.py gear_xp_cycles prices the same.
Model.K.GEAR_SHARE, Model.K.GEAR_LEVELS = 0.55, 8
function Model.GearXP(c0, c1, level, levels)
  c0, c1 = tonumber(c0) or 0, tonumber(c1) or 0
  local L = math.max(1, math.floor(tonumber(level) or 1))
  local n = math.min(tonumber(levels) or Model.K.GEAR_LEVELS, 60 - L)
  if c0 <= 0 or c1 >= c0 or n <= 0 then return 0 end
  local span = 0
  for l = L, L + math.floor(n) - 1 do span = span + (DR.Plan and DR.Plan.XP and DR.Plan.XP[l] or 0) end
  return span * Model.K.GEAR_SHARE * (1 - c1 / c0)
end

---------------------------------------------------------------------------------------------------- the kill memo
-- #1027: RawParts, Raw, Kill and MobXP answer from tables of what they computed for the same arguments (pure in Model.K
-- and Model.ClassF; elite counts only as true or false). Model.Forget() empties them: Tunables' refresh after a set, a new ClassF.
local rawParts, raw, kill, mobXP, partyOf = Model.RawParts, Model.Raw, Model.Kill, Model.MobXP, Model.PartyOf
local MEMO_MAX = 50000 -- entries before a wipe (fractional levels would grow it without end)
local mRP, mRaw, mKill, mXP, cfSeen, nMemo
function Model.Forget()
  mRP, mRaw, mKill, mXP, cfSeen, nMemo = {}, {}, {}, { {}, {} }, Model.ClassF, 0
end
Model.Forget()

local function slotOf(m, c, s, level)
  local a = m[c]
  if not a then a = {}; m[c] = a end
  local b = a[s]
  if not b then b = {}; a[s] = b end
  local t = b[level]
  if not t then t = {}; b[level] = t end
  return t
end
local function counted()
  nMemo = nMemo + 1
  if nMemo > MEMO_MAX then Model.Forget() end
end

function Model.RawParts(level, ml, elite, cls)
  if Model.ClassF ~= cfSeen then Model.Forget() end
  if level == nil or level ~= level or ml ~= ml then return rawParts(level, ml, elite, cls) end
  local t = slotOf(mRP, cls or K.REF_CLASS, elite and 2 or 1, level)
  local e = t[ml]
  if not e then
    local f, r, pd, xp = rawParts(level, ml, elite, cls)
    e = { f, r, pd, xp }
    t[ml] = e
    counted()
  end
  return e[1], e[2], e[3], e[4]
end

function Model.Raw(level, ml, elite, cls)
  if Model.ClassF ~= cfSeen then Model.Forget() end
  if level == nil or level ~= level or ml ~= ml then return raw(level, ml, elite, cls) end
  local t = slotOf(mRaw, cls or K.REF_CLASS, elite and 2 or 1, level)
  local e = t[ml]
  if not e then
    local s, pd, xp = raw(level, ml, elite, cls)
    e = { s, pd, xp }
    t[ml] = e
    counted()
  end
  return e[1], e[2], e[3]
end

-- (stored at f = 1, x f on the way out: Kill's own last step, so the same bits)
function Model.Kill(level, ml, elite, cls, party, f)
  if Model.ClassF ~= cfSeen then Model.Forget() end
  if level == nil or level ~= level or ml ~= ml then return kill(level, ml, elite, cls, party, f) end
  local n = party == nil and 1 or partyOf(party)
  local t = slotOf(mKill, cls or K.REF_CLASS, (elite and 5 or 0) + n, level)
  local e = t[ml]
  if not e then
    local s, pd, xp = kill(level, ml, elite, cls, n, 1)
    e = { s, pd, xp }
    t[ml] = e
    counted()
  end
  return e[1] * (f or 1), e[2], e[3]
end

function Model.MobXP(pl, ml, elite)
  local p, m = floor(pl), floor(ml + 0.5)
  if p ~= p or m ~= m then return mobXP(pl, ml, elite) end
  local b = mXP[elite and 2 or 1]
  local t = b[p]
  if not t then t = {}; b[p] = t end
  local x = t[m]
  if not x then
    x = mobXP(p, m, elite)
    t[m] = x
    counted()
  end
  return x
end
