-- The one cost model (#75): kills, kill loops, grinding, quest XP, blocks, learned factors, worlds and dungeons (gold
-- and tools: ModelGold.lua), priced the same in the game (DR.Model) and the tools. No game calls: every input is an argument, so
-- tools/model_run.lua runs it headless.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
DR = DR or {}

local Model = {}
DR.Model = Model

local floor, max, min, exp, log, abs = math.floor, math.max, math.min, math.exp, math.log, math.abs
local ipairs, pairs, tonumber, type = ipairs, pairs, tonumber, type

---------------------------------------------------------------------------------------------------- the constants
-- The kill model (tools/combat.py, tools/xpmath.py mob_xp) and the block price (Hubs).
local K = { B_FIGHT = 0.14, B_FIGHT_LOW = 0, HARD_D = 2, HARD_F = 1.25, B_DOWN = 0.3, LOOT = 8, ELITE_HP = 2.8,
  ELITE_DMG = 3, PD_UP = 2.6, PD_UP_LOW = 4, PD_DOWN = 0.4, PD_MAX = 0.9, PET_LEVEL = 10, PARTY_EFF = 0.8, RUN = 7,
  FIX_MIN = 8, FIX_LO = 0.5, FIX_HI = 3, -- the kill factor's cap (a protection paladin measures 2.4-2.7, new #110)
  GREY = 0.4,           -- a quest whose XP factor at your level is under this is out of a block (plan.py at_level)
  LOW_RATIO = 0.5,      -- Forever: quests 10+ levels below pay ~50 % of base (plan.py qxp)
  REWARD_P = 1, -- #614: the chance a dungeon quest reward upgrade is yours once the quest is done in the run
  KILL_SHARE = 0.7, -- ESTIMATE: the kill cycle's share of a camp visit's seconds (Hubs' fit, new #51)
  REF_CLASS = "WARRIOR",
  SD0 = 0.1,            -- a block's spread when it says none
  F_LO = 0.5, F_HI = 2, -- every learned factor's bounds
  E0 = 0.4,             -- a kind's relative error until it is measured (DESIGN-V6 5.3)
  LEARN_MAX = 20,       -- a factor's measurements count up to this (the mean then moves 1/20 a time)
  MAX_LEVEL = 60,       -- no XP at the level cap
  PATH_NEAR = 1.3, PATH_YD = 800, -- the factor rises from PATH_NEAR to PATH by PATH_YD (tools/walk_measure.py)
  PATH = 1.35, TALK_SEC = 15, HANDIN_SEC = 20, -- #1054: the one home of the walk factor and the stops (tools/shared_k.py reads it)
}
-- CLASS / NOPET (a hunter or warlock below PET_LEVEL) rows: { fight s, rest s, p(death), p(death) of an elite },
-- read off tools/combat.py at levels 15-50 (NOPET: levels 3-8).
K.CLASS = { WARRIOR = { 16, 5, 0.010, 0.8 }, PALADIN = { 17.5, 3, 0.0005, 0.22 },
  HUNTER = { 14, 1.5, 0.0005, 0.02 }, ROGUE = { 15, 5.8, 0.010, 0.8 }, PRIEST = { 19, 7.5, 0.001, 0.6 },
  SHAMAN = { 16.5, 3.5, 0.0005, 0.33 }, MAGE = { 12, 7.5, 0.02, 0.85 }, WARLOCK = { 19.5, 8, 0.0005, 0.02 },
  DRUID = { 16.5, 3.7, 0.0005, 0.24 } }
K.NOPET = { HUNTER = { 14, 4.5, 0.003, 0.5 }, WARLOCK = { 19.5, 12, 0.001, 0.4 } }
-- the CLASS chance by level band { up to level, factor }
K.PD_BAND = { { 9, 0.4 }, { 19, 1.3 }, { 29, 0.8 }, { 60, 0.55 } }
K.GROUP_XP = { 1, 1, 1.166, 1.3, 1.4 }
-- player level up to -> the level difference at which a mob gives no XP
K.ZD = { { 7, 5 }, { 9, 6 }, { 11, 7 }, { 15, 8 }, { 19, 9 }, { 29, 11 }, { 39, 12 }, { 44, 13 }, { 49, 14 },
  { 54, 15 }, { 59, 16 } }
Model.K = K
-- XP to the next level, 1 to 59 (the client's): the one table; tools/xptable.py writes Python's and the website's from it
Model.XP = { 400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600, 8800, 10100, 11400, 12900, 14400, 16000, 17700,
  19400, 21300, 23200, 25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300, 47400, 50800, 54500, 58600, 62800,
  67100, 71600, 76100, 80800, 85700, 90700, 95800, 101000, 106300, 111800, 117500, 123200, 129100, 135100, 141200,
  147500, 153900, 160400, 167100, 173900, 180800, 187900, 195000, 202300, 209800 }

---------------------------------------------------------------------------------------------------- kills
-- The class row and the death-chance band of a level: row, band.
function Model.Row(level, cls)
  if level < K.PET_LEVEL and K.NOPET[cls] then return K.NOPET[cls], 1 end
  local band = 1
  for _, e in ipairs(K.PD_BAND) do
    if level <= e[1] then band = e[2] break end
  end
  return K.CLASS[cls] or K.CLASS.WARRIOR, band
end

local function grayLevel(pl)
  if pl <= 5 then return 0 end
  if pl <= 39 then return pl - 5 - floor(pl / 10) end
  if pl <= 59 then return pl - 1 - floor(pl / 5) end
  return pl - 9
end
local function zeroDiff(pl)
  for _, e in ipairs(K.ZD) do
    if pl <= e[1] then return e[2] end
  end
  return 17
end
Model.GrayLevel, Model.ZeroDiff = grayLevel, zeroDiff

-- Kill XP the model prices (#195): Forever's curve on whole levels, x 2 for an elite; at or above your level Classic's,
-- below it (45 + 5 ml) x (1 - (pl - ml) / ZD), greens 4-20 % less (tools/grind.py killxp: 378 of 423 kills fit).
function Model.MobXP(pl, ml, elite)
  pl, ml = floor(pl), floor(ml + 0.5)
  local xp
  if ml >= pl then
    xp = (45 + 5 * pl) * (1 + 0.05 * min(ml - pl, 4))
  else
    if ml <= grayLevel(pl) then return 0 end
    xp = max(0, (45 + 5 * ml) * (1 - (pl - ml) / zeroDiff(pl)))
  end
  return elite and xp * 2 or xp
end

-- #480: your kill cycle's share below EARLY_TO, EARLY_F at level 1 rising to 1 (recorded starts, tools/grind.py early).
K.EARLY_F, K.EARLY_TO = 0.34, 6
function Model.Early(level)
  local l = floor(tonumber(level) or K.EARLY_TO)
  if l >= K.EARLY_TO then return 1 end
  return K.EARLY_F + (1 - K.EARLY_F) * (max(1, l) - 1) / (K.EARLY_TO - 1)
end

-- One kill, solo, before anything measured, in parts: fight, rest (seconds), p(death), XP. Below your level the fight
-- is flat (B_FIGHT_LOW, new #117): the recorded green kills do not get shorter.
function Model.RawParts(level, ml, elite, cls)
  local row, band = Model.Row(level, cls or K.REF_CLASS)
  local d = max(-8, min(6, ml - level))
  local fight = row[1] * exp((d < 0 and K.B_FIGHT_LOW or K.B_FIGHT) * d)
  if d > K.HARD_D then fight = fight * K.HARD_F ^ (d - K.HARD_D) end
  local rest = row[2] * exp(K.B_DOWN * d)
  local up = level < K.PET_LEVEL and K.PD_UP_LOW or K.PD_UP
  local pd = (elite and row[4] or row[3] * band) * (d >= 0 and up ^ d or K.PD_DOWN ^ (-d))
  if elite then fight, rest = fight * K.ELITE_HP, rest * K.ELITE_DMG end
  local ef = Model.Early(level)
  local cf = Model.ClassF and Model.ClassF[cls or K.REF_CLASS] -- #641: community factors { fight, rest, deaths }
  if cf then fight, rest, pd = fight * cf[1], rest * cf[2], pd * cf[3] end
  return fight * ef, rest * ef, min(K.PD_MAX, pd), Model.MobXP(level, ml, elite)
end

-- One kill, solo, before anything measured: cycle seconds (fight + rest + loot), p(death), XP.
function Model.Raw(level, ml, elite, cls)
  local fight, rest, pd, xp = Model.RawParts(level, ml, elite, cls)
  return fight + rest + K.LOOT * Model.Early(level), pd, xp
end

-- A party of n (1 to 5): kills 1 + PARTY_EFF (n - 1) times faster, the risk down with its square, XP x GROUP_XP shared.
function Model.PartyOf(party) return max(1, min(5, floor(tonumber(party) or 1))) end
function Model.Party(sec, pd, xp, n)
  if n <= 1 then return sec, pd, xp end
  local sp = 1 + K.PARTY_EFF * (n - 1)
  return (sec - K.LOOT) / sp + K.LOOT, pd / (sp * sp), xp / n * K.GROUP_XP[n]
end

-- One kill of a level ml mob at your level for your class in a party, times your kill factor f: seconds, p(death), XP.
function Model.Kill(level, ml, elite, cls, party, f)
  local sec, pd, xp = Model.Raw(level, ml, elite, cls)
  sec, pd, xp = Model.Party(sec, pd, xp, Model.PartyOf(party))
  return sec * (f or 1), pd, xp
end

-- #188: a party of mixed levels (DESIGN-V6 5.12a). Classic's rule (cMaNGOS Group::RewardGroupAtKill): the XP of the
-- highest member the mob is not grey for, x GROUP_XP, shared by level; members above that one get none, and a mob grey
-- for the highest member halves the shares (GREY_HELP, unverified in Forever) or, in a dungeon, gives nobody any.
K.GREY_HELP = 0.5

-- Your XP of one kill of a level ml mob in a party (mates = {{level, class}...}) -> XP, trivial (grey for a member).
function Model.PartyXP(lv, ml, elite, mates, dungeon)
  local n, sum, top, ng = 1 + #mates, lv, lv, (ml > grayLevel(lv)) and lv or nil
  for _, m in ipairs(mates) do
    local l = m.level or m[1]
    sum, top = sum + l, max(top, l)
    if ml > grayLevel(l) and (not ng or l > ng) then ng = l end
  end
  n = min(5, n)
  local trivial = ml <= grayLevel(top)
  if not ng or lv > ng or (trivial and dungeon) then return 0, trivial end
  local xp = Model.MobXP(ng, ml, elite) * K.GROUP_XP[n] * lv / sum
  if trivial then xp = xp * K.GREY_HELP end
  return xp, trivial
end

-- One kill in a party of mixed levels: seconds, p(death), XP, trivial. The party kills at the members' own rates summed
-- x (1 + PARTY_EFF (n - 1)) / n (two equals: Model.Kill's exactly); a mob trivial for a member is priced at your solo
-- seconds (the plan never counts on that member's help). All levels equal and no dungeon: Model.Kill, to the bit.
function Model.MixedKill(level, ml, elite, cls, mates, f, dungeon)
  mates = mates or {}
  local same = not dungeon
  for _, m in ipairs(mates) do if (m.level or m[1]) ~= level then same = false end end
  if same then
    local sec, pd, xp = Model.Kill(level, ml, elite, cls, 1 + #mates, f)
    return sec, pd, xp, false
  end
  local xp, trivial = Model.PartyXP(level, ml, elite, mates, dungeon)
  local sec, pd = Model.Raw(level, ml, elite, cls)
  if not trivial then
    local n = min(5, 1 + #mates)
    local rate = 1 / (sec - K.LOOT)
    for _, m in ipairs(mates) do
      local s = Model.Raw(m.level or m[1], ml, elite, m.class or m[2] or cls)
      rate = rate + 1 / (s - K.LOOT)
    end
    local sp = rate * (sec - K.LOOT) * (1 + K.PARTY_EFF * (n - 1)) / n
    sec, pd = (sec - K.LOOT) / sp + K.LOOT, pd / (sp * sp)
  end
  return sec * (f or 1), pd, xp, trivial
end

-- #215: one kill of a duo as the plan's pricing takes it: the pair's seconds (the lower member's MixedKill, so a mob
-- trivial for the higher one is the lower one's solo kill) over your solo Model.Kill's, your XP share, trivial.
-- mate = {level, class}. Callers scale their own seconds by the factor (Loop's walk and Grind's pull stay theirs).
function Model.DuoKill(level, ml, elite, cls, mate, dungeon)
  local ol, oc = mate.level or mate[1], mate.class or mate[2] or cls
  local s
  if ol < level then s = Model.MixedKill(ol, ml, elite, oc, { { level = level, class = cls } }, 1, dungeon)
  else s = Model.MixedKill(level, ml, elite, cls, { { level = ol, class = oc } }, 1, dungeon) end
  local xp, trivial = Model.PartyXP(level, ml, elite, { { level = ol } }, dungeon)
  return s / Model.Kill(level, ml, elite, cls, 1, 1), xp, trivial
end

-- The walk between mobs: recorded kill-loop cycle seconds over Model.Kill's, summed (the median of the ratios, 1.26,
-- under-prices them); 655 solo cycles to 1 Dec 2026 (tools/grind.py walk). By character 0.96 to 2.03: the kill factors' job.
K.WALK = 1.57

-- One kill of a kill loop (fight, rest, loot, the walk to the next mob): Model.Kill x WALK. f, your measured kill
-- factor (the kill-to-kill gaps, so it holds your walk; passed once it has FIX_MIN kills), replaces WALK.
function Model.Loop(level, ml, elite, cls, party, f)
  return Model.Kill(level, ml, elite, cls, party, f or K.WALK)
end

-- #265: Model.Loop's seconds in the kinds a recording sees: the loop's seconds, its fight, its walk to the next mob (the
-- part over the cycle); the rest is rest and loot. A factor under 1 shrinks the whole cycle (no walk).
function Model.LoopParts(level, ml, elite, cls, party, f)
  local fight, rest = Model.RawParts(level, ml, elite, cls)
  local n = Model.PartyOf(party)
  local sp = n > 1 and (1 + K.PARTY_EFF * (n - 1)) or 1
  fight, rest = fight / sp, rest / sp
  local c = fight + rest + K.LOOT * Model.Early(level)
  local w = f or K.WALK
  if w >= 1 then return c * w, fight, c * w - c end
  return c * w, fight * w, 0
end

-- The grind price: pulls of n mobs, (cycle - LOOT) x (1 + PULL_AOE (n - 1)) + LOOT x n seconds, n = the class's pull x your
-- learned pull factor, 1 to PULL_MAX. No camp overhead: tools/grind.py over gives 1.03 pooled; grind-only is no slower than quest kill loops.
K.PULL_AOE = 0.5 -- each further mob adds half a mob's fight (protection paladin, solo pulls of 2-4, 76 fights)
K.PULL_MAX = 6          -- a pull is 1 to this many mobs
K.PULL_N0 = 8           -- fights the learned pull factor needs to move half way
K.PULL_LO, K.PULL_HI = 0.5, 4   -- its bounds (a class whose pull is 1 can learn pulls of up to 4)
K.PULL_LEARN_MAX = 40   -- its measurements count up to this
-- the mobs a solo pull holds: 1 for every class; by class:spec where the recordings tell the spec (the protection
-- paladin: 1.5; 268 solo fights at levels 22-33 measured 1.4; in parties it tanks pulls of 2.9, 920 fights)
K.PULL = {}
K.PULL_SPEC = { ["PALADIN:Protection"] = 1.5 }

-- The mobs of a pull for a class and spec (spec nil: not known), times your learned pull factor pf (nil: 1).
function Model.PullOf(cls, spec, pf)
  local n = (spec and spec ~= "" and K.PULL_SPEC[tostring(cls) .. ":" .. tostring(spec)]) or K.PULL[cls or ""] or 1
  return max(1, min(K.PULL_MAX, n * (tonumber(pf) or 1)))
end

-- Your learned pull factor from its store {n, m} (Model.Learn of mobs per fight against the class's pull).
function Model.PullFactor(e)
  if type(e) ~= "table" then return 1 end
  return Model.Shrink(e.n, e.m, K.PULL_N0, K.PULL_LO, K.PULL_HI)
end

-- One kill of a grind: seconds, p(death), XP, pull n. f: kill factor (nil: WALK); spec (nil: unknown); pf (nil: 1).
function Model.Grind(level, ml, elite, cls, party, f, spec, pf)
  cls = cls or K.REF_CLASS
  local sec, pd, xp = Model.Loop(level, ml, elite, cls, party, f)
  local n = Model.PullOf(cls, spec, pf)
  if n > 1 then sec = ((sec - K.LOOT) * (1 + K.PULL_AOE * (n - 1)) + K.LOOT * n) / n end
  return sec, pd, xp, n
end

-- The grind table, levels 1 to 60, for a class (spec, pf as Model.Grind; nothing measured when nil), solo, in a
-- zone of your level: {level, xp (a same-level mob, Model.MobXP), xp1, xp2 (1 and 2 levels below), sec (seconds a
-- kill of a same-level mob), kph (kills an hour), xph (grind XP an hour on same-level mobs), xph2 (on mobs 2 below)}.
function Model.GrindTable(cls, spec, pf)
  local out = {}
  for L = 1, K.MAX_LEVEL do
    local sec = Model.Grind(L, L, false, cls, 1, nil, spec, pf)
    local s2 = Model.Grind(L, max(1, L - 2), false, cls, 1, nil, spec, pf)
    local xp, xp1, xp2 = Model.MobXP(L, L), Model.MobXP(L, max(1, L - 1)), Model.MobXP(L, max(1, L - 2))
    if L >= K.MAX_LEVEL then xp, xp1, xp2 = 0, 0, 0 end
    out[L] = { level = L, xp = xp, xp1 = xp1, xp2 = xp2, sec = sec, kph = 3600 / sec, xph = xp * 3600 / sec,
      xph2 = xp2 * 3600 / s2 }
  end
  return out
end

---------------------------------------------------------------------------------------------------- quest XP
local function roundQuest(xp)
  if xp <= 100 then return 5 * floor((xp + 2) / 5) end
  if xp <= 500 then return 10 * floor((xp + 5) / 10) end
  if xp <= 1000 then return 25 * floor((xp + 12) / 25) end
  return 50 * floor((xp + 25) / 50)
end
function Model.Factor(ql, pl) return max(1, min(10, 2 * (ql - pl) + 20)) / 10 end
local factor = Model.Factor

-- Quest XP now: the client's rounding of base x the level factor, and Forever's floor for quests 10+ levels below.
function Model.QuestXP(base, ql, pl, ratio)
  if not base or base <= 0 then return 0 end
  local xp = roundQuest(base * factor(ql, pl))
  if pl - ql >= 10 then xp = max(xp, (ratio or K.LOW_RATIO) * base) end
  return floor(xp + 0.5)
end

-- The grey rule of a block: a quest whose XP factor at pl is under GREY is out (it no longer pays).
function Model.Grey(ql, pl) return factor(ql, pl) < K.GREY end

-- A block quest's XP at L: QuestXP on its base, else the guess from its level (65 x level), with the factor.
local function blockQuestXP(xpl, base, L)
  if base and base > 0 then return Model.QuestXP(base, xpl, L) end
  if xpl and xpl > 0 then return 65 * xpl * factor(xpl, L) end
  return 0
end
Model.BlockQuestXP = blockQuestXP

---------------------------------------------------------------------------------------------------- factors, worlds
-- A learned factor: e^(m n / (n + n0)), bounded lo..hi (0.5 to 2 by default); 1 with nothing measured.
function Model.Shrink(n, m, n0, lo, hi)
  n, m = tonumber(n) or 0, tonumber(m) or 0
  if n <= 0 then return 1 end
  return max(lo or K.F_LO, min(hi or K.F_HI, exp(m * n / (n + (n0 or 3)))))
end

-- One measurement into a factor's store e = {n, m} (m: running mean of log(actual / priced)). -> true when kept.
function Model.Learn(e, actual, priced, nmax)
  actual, priced = tonumber(actual), tonumber(priced)
  if not (type(e) == "table" and actual and priced and actual > 0 and priced > 0) then return false end
  e.n = min(nmax or K.LEARN_MAX, (tonumber(e.n) or 0) + 1)
  e.m = (tonumber(e.m) or 0) + (log(actual / priced) - (tonumber(e.m) or 0)) / e.n
  return true
end

-- Recalibration from followed play only (new #91): a finished stay with a price, at least FOLLOW.MIN_SEC played and
-- FOLLOW.MIN_SHARE of it followed (the Recorder's sy `fol`), teaches its stage factor, at most FOLLOW.CLAMP either way.
-- -> the clamped played seconds, or nil when the stay is not a followed one.
Model.FOLLOW = { MIN_SEC = 60, MIN_SHARE = 0.8, CLAMP = 4 }
function Model.FollowedStay(played, priced, followed)
  played, priced, followed = tonumber(played), tonumber(priced), tonumber(followed)
  local F = Model.FOLLOW
  if not (played and priced and followed and priced > 0 and played >= F.MIN_SEC) then return nil end
  if followed < F.MIN_SHARE * played then return nil end
  return max(priced / F.CLAMP, min(priced * F.CLAMP, played))
end

-- The factor table (DESIGN-V6 section 7). n0: measurements to move half way; kind: its kind of second (5.3); e: the
-- kind's measured relative error |priced / played - 1| from data/models/calib.json (`tools/model.py factors`,
-- tests/test_i75_model.py checks them); under 10 recorded segments, E0.
Model.FACTORS = {
  kill = { n0 = K.FIX_MIN, from = "fight-to-fight cycles, one mob's by the pull rule (Router.lua COST.NoteFight, #110)", on = "every kill bucket",
    store = "DingRushLog.liveCost", kind = "loop", e = 0.441 },
  grind = { n0 = 3, from = "a grind block's seconds against its price", on = "a grind block", kind = "grind",
    e = 0.365 },
  pull = { n0 = 8, from = "mobs per solo fight (Recorder.lua c0, Router.lua COST.NotePull)",
    on = "a grind's pull size (Model.Grind; bounded PULL_LO to PULL_HI)", store = "DingRushLog.livePull",
    kind = "grind", e = 0.365 },
  -- #265: the travel, objective and v6 stage factors learn in route/plan/Kinds.lua (DingRushDB.kindLearn[name])
  travel_foot = { n0 = 3, from = "a followed stay's walking on foot against its priced walking (Plan.Kinds)",
    on = "a leg on foot", store = "DingRushDB.kindLearn", kind = "travel", e = 0.28 },
  travel_mount = { n0 = 3, from = "a followed stay's walking mounted against its priced walking (Plan.Kinds)",
    on = "a mounted leg", store = "DingRushDB.kindLearn", kind = "travel", e = 0.28 },
  travel_flight = { n0 = 3, from = "each flight against the client's network (Plan.Kinds, TravelTaxi)", on = "a flight",
    store = "DingRushDB.kindLearn", kind = "travel", e = 0.28 },
  travel_boat = { n0 = 3, from = "each boat ride against its link's ride (Plan.Kinds)", on = "a boat or the tram",
    store = "DingRushDB.kindLearn", kind = "travel", e = 0.28 },
  obj_drop = { n0 = 3, from = "a NOW drop objective's played seconds against its price (Plan.Kinds)", on = "that kind",
    store = "DingRushDB.kindLearn", kind = "objective", e = 0.592 },
  obj_object = { n0 = 3, from = "a NOW object objective's played seconds against its price (Plan.Kinds)",
    on = "that kind", store = "DingRushDB.kindLearn", kind = "objective", e = 0.592 },
  obj_escort = { n0 = 3, from = "a NOW escort or event's played seconds against its price (Plan.Kinds)",
    on = "that kind", store = "DingRushDB.kindLearn", kind = "objective", e = 0.592 },
  stage = { n0 = 3, from = "a stage played to its end against its price (Hubs.Learn); a v6 stay's part played against "
    .. "its price (Plan.Kinds)", on = "that stage", store = "DingRushDB.hubLearn, DingRushDB.kindLearn",
    kind = "stage", e = K.E0 },
  pace = { n0 = 3, from = "active hours against the plan's, per session", on = "the arrival time only",
    kind = "pace", e = K.E0 },
}
Model.FACTOR_ORDER = { "kill", "grind", "pull", "travel_foot", "travel_mount", "travel_flight", "travel_boat",
  "obj_drop", "obj_object", "obj_escort", "stage", "pace" }

-- The worlds: the factors a price runs under, by part (loop, grind, travel by mode, fixed, stage, pace). Every tool
-- that judges a router takes the world as one input.
Model.WORLDS = {
  -- home: the world as the model prices it, every factor 1 (the learned factors are the caller's st inputs)
  home = { name = "home", loop = 1, grind = 1, fixed = 1, stage = 1, pace = 1,
    travel = { foot = 1, mount = 1, flight = 1, boat = 1 } },
  -- pessimist: calib.json's biases, played over priced seconds by kind, pooled, 1 to F_HI (`tools/model.py worlds`;
  -- tests/test_i75_model.py checks them): grind 13, 5321 / 7177 = 0.741, so 1; travel and fixed as calib.json has them.
  -- #797: loop is the owner's 1.3 (held out 1.397, 1.267, 1.312; calib's 1.018), tools/model.py OWNER.
  pessimist = { name = "pessimist", loop = 1.3, grind = 1, fixed = 1, stage = 1, pace = 1,
    travel = { foot = 1.388, mount = 1.388, flight = 1.388, boat = 1.388 } },
}

-- The world a price runs under: a name ("home" when nil), or a table of factors (missing parts are 1).
function Model.World(w)
  if w == nil then return Model.WORLDS.home end
  if type(w) == "string" then return Model.WORLDS[w] or Model.WORLDS.home end
  return w
end
local function travelOf(w, mode)
  local t = w.travel
  if type(t) == "number" then return t end
  return (t and tonumber(t[mode or "foot"])) or 1
end
Model.TravelFactor = function(w, mode) return travelOf(Model.World(w), mode) end

-- A block's price (docs/ALGORITHM.md 6.2) of what is left at level L: T = yd_left / speed x travel + fix_left x objective
-- + kt_left x (KILL_SHARE x kill(L) / kill(ref) x f + 1 - KILL_SHARE) x stage x loop; X = quest XP + kills x MobXP.
-- fix_left: the quests' share of fix by the line's actions, plus b.qf.
local function isElite(r) return r == true or r == 1 or r == 2 or r == 3 end
local function tlist(v) return type(v) == "table" and v or nil end

-- The facts of a block, read once. b.qf = {[index into q] = seconds}: a quest's own fixed seconds (its objective at the
-- p80 of its kind, new #79), part of b.fix. facts.qx[q] = {xp level, base}, facts.npc[npc] = {min, max, rank or elite},
-- facts.own[q] = {[npc] = true}; a missing fact is the block's own (b.qx, b.npc, b.own), else unknown.
function Model.Prep(b, facts)
  facts = facts or {}
  local FQ, FN, FO = facts.qx or b.qx or {}, facts.npc or b.npc or {}, facts.own or b.own or {}
  local q, line, kb = b.q or {}, b.line or {}, b.k or {}
  local p = { n = #q, xpl = {}, base = {}, opt = {}, fw = {}, fwSum = 0, act = {}, nAct = #line, km = {}, ke = {},
    kn = {}, kr = {}, kown = {}, kref = 0, memo = {}, inQ = {},
    rl = b.rl or b.lo or (b.band and b.band[1]) or 1, rc = b.rc or K.REF_CLASS, qf = {}, qfSum = 0 }
  local QF = tlist(b.qf) or {}
  for i, id in ipairs(q) do
    local e = FQ[id]
    local xl, base = e and tonumber(e[1]), e and tonumber(e[2])
    p.xpl[i], p.base[i] = (xl and xl > 0) and xl or p.rl, base
    p.fw[i] = 0
    local f = tonumber(QF[i])
    if f and f > 0 then p.qf[i], p.qfSum = f, p.qfSum + f end
  end
  for id, lv in pairs(b.opt or NO_LIST) do p.opt[tonumber(id) or id] = tonumber(lv) end
  -- the line: which quests each action is on (the fixed seconds and the yards go by them)
  local vq = {}
  for j, a in ipairs(line) do
    local on, first = {}, a[1] == "v" and 3 or 2
    for i = first, #a do
      local ix = a[i]
      if type(ix) == "number" and q[ix] then
        on[#on + 1] = ix
        p.fw[ix] = p.fw[ix] + 1
        if a[1] == "v" then vq[ix] = true end
      end
    end
    p.act[j] = on
  end
  for i = 1, #q do p.fwSum = p.fwSum + p.fw[i] end
  -- the kill buckets: the mob's level and rank, which quests need it, the reference's kill seconds
  for j, e in ipairs(kb) do
    local npc, n = e[1], tonumber(e[2]) or 0
    local f = tlist(FN[npc])
    local lo, hi = f and tonumber(f[1]), f and tonumber(f[2])
    p.km[j] = (lo and hi and hi > 0) and (lo + hi) / 2 or nil
    p.ke[j], p.kn[j] = (f and isElite(f[3])) and true or false, n
    local ow = {}
    for i, id in ipairs(q) do
      local own = tlist(FO[id])
      if own and own[npc] then ow[#ow + 1] = i end
    end
    -- (buckets no quest names share one list, the visited quests' or all; Model.Block counts it once, new #114)
    if #ow == 0 then
      if not p.kvq then
        local l = {}
        for i = 1, #q do if vq[i] then l[#l + 1] = i end end
        if #l == 0 then for i = 1, #q do l[#l + 1] = i end end
        p.kvq = l
      end
      ow = p.kvq
    end
    p.kown[j] = ow
    p.kr[j] = Model.Raw(p.rl, p.km[j] or p.rl, p.ke[j], p.rc)
    p.kref = p.kref + n * p.kr[j]
  end
  return p
end

-- Per-kill seconds and XP of each kill bucket, each quest's XP and grey flag at L for a class and party (kept per block).
local function unitsAt(p, L, cls, party)
  local byC = p.memo[cls]
  if not byC then byC = {}; p.memo[cls] = byC end
  local byP = byC[party]
  if not byP then byP = {}; byC[party] = byP end
  local u = byP[L]
  if u then return u end
  u = { s = {}, x = {}, q = {}, grey = {} }
  for j = 1, #p.kn do
    local ml = p.km[j] or p.rl
    local sec, pd, xp = Model.Raw(L, ml, p.ke[j], cls)
    sec, pd, xp = Model.Party(sec, pd, xp, party)
    u.s[j], u.x[j] = sec, xp
  end
  for i = 1, p.n do
    u.q[i] = blockQuestXP(p.xpl[i], p.base[i], L)
    u.grey[i] = Model.Grey(p.xpl[i], L)
  end
  byP[L] = u
  return u
end

-- What is left of block b (p = Model.Prep(b, facts)) for state st, priced: T (s), X (XP), {n, walk, fix, kill, sd}.
-- st: level, class, party (1), speed (yd/s; nil: foot), run, fix (kill factor, new #97), learned (stage factor),
-- done(q), all (no grey or opt rule), opt, world, mode. cls and learned, when given, stand for st.class, st.learned.
function Model.Block(b, p, st, cls, learned)
  local L = floor(st.level or p.rl)
  local q, done, all = b.q or {}, st.done, st.all
  local party = st.party == nil and 1 or Model.PartyOf(st.party) -- (PartyOf(nil) is 1, new #114)
  local u = unitsAt(p, L, cls or st.class or K.REF_CLASS, party)
  local inQ, nIn, noOpt = p.inQ, 0, all or st.opt == false
  for i = 1, p.n do
    local id = q[i]
    local ok = not (done and done(id))
    if ok and not all and u.grey[i] then ok = false end
    if ok and not noOpt then
      local o = p.opt[id]
      if o and L < o then ok = false end
    end
    inQ[i] = ok
    if ok then nIn = nIn + 1 end
  end
  if nIn == 0 then return 0, 0, { n = 0, walk = 0, fix = 0, kill = 0, sd = 0 } end
  -- the yards of the actions still needed, the fixed seconds of the quests left (all in: the whole line's, kept per block)
  local whole = nIn == p.n
  local nKeep = 0
  if whole and p.nActOn then nKeep = p.nActOn
  else
    for j = 1, p.nAct do
      local on = p.act[j]
      for k = 1, #on do if inQ[on[k]] then nKeep = nKeep + 1 break end end
    end
    if whole then p.nActOn = nKeep end
  end
  local ydLeft = (b.yd or 0) * (p.nAct > 0 and nKeep / p.nAct or nIn / max(1, p.n))
  local fw, X = 0, 0
  if whole and u.fwAll then fw, X = u.fwAll, u.xAll
  else
    for i = 1, p.n do
      if inQ[i] then fw, X = fw + p.fw[i], X + u.q[i] end
    end
    if whole then u.fwAll, u.xAll = fw, X end
  end
  -- (b.qf: a quest's own fixed seconds, its priced estimate: in fix, and out with that quest alone)
  local own = 0
  if p.qfSum > 0 then for i, f in pairs(p.qf) do if inQ[i] then own = own + f end end end
  local fixLeft = max(0, (b.fix or 0) - p.qfSum) * (p.fwSum > 0 and fw / p.fwSum or nIn / max(1, p.n)) + own
  local capped = L >= K.MAX_LEVEL
  -- the kills left, priced for you against the reference
  local kNow, kRef = 0, 0
  if whole and u.kAll then kNow, kRef, X = u.kAll[1], u.kAll[2], u.kAll[3]
  else
    local us, ux, kr, kn = u.s, u.x, p.kr, p.kn
    local shared, sharedN = p.kvq, nil
    for j = 1, #kn do
      local ow, kf = p.kown[j], 0
      if ow == shared and sharedN then kf = sharedN
      else
        for k = 1, #ow do if inQ[ow[k]] then kf = kf + 1 end end
        if ow == shared then sharedN = kf end
      end
      if kf > 0 then
        local n = kn[j] * kf / #ow
        kNow, kRef, X = kNow + n * us[j], kRef + n * kr[j], X + n * ux[j]
      end
    end
    if whole then u.kAll = { kNow, kRef, X } end
  end
  if capped then X = 0 end
  local w = Model.World(st.world)
  local kill = 0
  if (b.kt or 0) > 0 then
    -- (KILL_SHARE, the kill cycle's share of a visit, moves with the kill model and your kill factor; the walk
    -- between mobs, the search and the respawn waits do not. kt holds the walk already: no WALK here, new #97)
    local f = (st.fix or 1) / (b.fixAt or 1)
    if p.kref > 0 then
      kill = b.kt * (K.KILL_SHARE * kNow * f + (1 - K.KILL_SHARE) * kRef) / p.kref
    else
      kill = b.kt * nIn / max(1, p.n) * f
    end
    kill = kill * (learned or tonumber(st.learned) or 1) * (w.loop or 1) * (w.stage or 1)
  end
  local run = b.run or st.run or K.RUN
  local spd = (st.speed and st.speed > 0) and st.speed * run / K.RUN
    or run * (DR.SpeedMod and DR.SpeedMod.Own() or 1) -- on foot: the class factor (#611)
  local walk = ydLeft / spd * travelOf(w, st.mode or ((st.speed and st.speed > 0) and "mount" or "foot"))
  fixLeft = fixLeft * (w.fixed or 1)
  local T = max(1, walk + fixLeft + kill)
  return T, X, { n = nIn, walk = walk, fix = fixLeft, kill = kill, sd = (b.sd or K.SD0) * T }
end

-- A block priced in one call (the tools' entry point): Model.Prep with the facts, then Model.Block.
function Model.PriceBlock(b, facts, st)
  return Model.Block(b, Model.Prep(b, facts), st)
end

---------------------------------------------------------------------------------------------------- dungeons
-- A dungeon run priced (new #105): its cost (the group wait, the way there and back, the clear) against its value (kill
-- XP at the group's share, quests, money, the chance of an upgrade). Plan.DungeonOffer offers it when it beats the stay.

-- The measured defaults (tunables): tools/dungeonruns.py on 26 recorded runs of 7 dungeons, levels 31-37, a tanking
-- protection paladin, Group Finder groups, to 29 Nov 2026 (#110). A dungeon the runs do not cover takes DungeonData's
-- clear and the pooled rates.
Model.DUNGEON = {
  GROUP_XP = 0.226,     -- a kill's XP in a party of 5 over its solo price (Model.MobXP with its rank)
  KPM = 2.67,           -- kills a minute of clear (2563 kills over 26 clears)
  ML_OFF = -3.86,       -- the mobs' mean level against the window's centre (lo + hi) / 2 (the mean of 24 runs)
  ELITE = 0.84,         -- the share of a run's kills that are elites (the mean of 24 runs)
  WAIT = { tank = 0.6, healer = 5, dps = 20 },   -- minutes for a group by role: a tank's measured (the median of 18
                        -- searches on the board, as tank or healer); healer and dps DungeonData's queue priors
  TRAVEL_IN = 3.7,      -- minutes from the group found to inside (the median of 18), when the caller has no leg
  HOP = 1.6,            -- minutes from one wing's door to the next one's with the same group (the mean of 7)
  DEATHS = 0.35,        -- deaths a run (9 in 26); their run back is in the measured clears
  COIN_KILL = 203,      -- copper a kill, looted coin and the loot's vendor value, at COIN_LEVEL (2563 kills)
  COIN_LEVEL = 35,      -- ... scaled by (level - 1) ^ Model.GOLD.COIN_EXP
  UPGRADE_P = 0.46,     -- (#614: only where no per-item data exists) upgrades equipped a run from its loot (12 in 26 runs); run k: x (1 - UPGRADE_P) ^ (k - 1)
  SPREAD = 0.2,         -- display only: the group moves a run's XP/h this much either way (8 Cathedral runs, wait
                        -- and travel in: 11.6k to 16.6k XP/h)
  GEAR_SEC = 1200,      -- (#614: only where no per-item data exists) ESTIMATE: an upgrade saves this many seconds of play while it is worn (~3 % of the kill
                        -- time over 8 levels; tools/dungeon.py gear_xp prices one item the same way)
  CLEAR_MIN = 75,       -- minutes of a dungeon with no clear time (#231: the median of
                        -- the measured full dungeons, Deadmines 58 to Dalaran 111)
  CLEAR_N0 = 1,         -- the measured runs a dungeon's measured clear needs to move half way from DungeonData's
  LEARN_N0 = 3,         -- your own runs a learned factor needs to move half way (clear by dungeon, the wait)
  PARTY = 5,            -- the party the measurements are of
}
-- the measured runs by dungeon: clear (minutes, the mean of first in to last out, runs back included), kills (a
-- run), n (runs), ml_off and elite (as ML_OFF and ELITE, of this dungeon's kills; none where the quest database does
-- not know the mobs: Dalaran, the Hall of Thanes); tools/dungeonruns.py over the runs and the saves (#231: 2 Dec)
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
}
local DK = Model.DUNGEON
-- the number tunables' defaults (`/dr plan set dungeon.<NAME> default` puts one back)
Model.DUNGEON_DEFAULT = {}
for k, v in pairs(DK) do if type(v) == "number" then Model.DUNGEON_DEFAULT[k] = v end end
-- a run's learned factors (not in FACTOR_ORDER): the clear by dungeon and the wait, kept by Dungeon
Model.FACTORS.dungeon_clear = { n0 = DK.LEARN_N0, from = "a run's first in to last out against its price (Dungeon.lua)",
  on = "that dungeon's clear", store = "DingRushDB.dungeonLearn[key].clear", kind = "dungeon", e = K.E0 }
Model.FACTORS.dungeon_wait = { n0 = DK.LEARN_N0, from = "a group search's seconds against the wait priced",
  on = "every dungeon's wait", store = "DingRushDB.dungeonLearn.wait", kind = "dungeon", e = K.E0 }

-- A learned factor of a run from its store {n, m} (1 with nothing measured).
function Model.DungeonFactor(e)
  if type(e) ~= "table" then return 1 end
  return Model.Shrink(e.n, e.m, DK.LEARN_N0)
end

-- One run measured into the stores ({[key] = {clear = {n, m}}, wait = {n, m}}): the clear and the wait played and
-- priced in seconds (nil: not measured). -> true when anything was kept.
function Model.DungeonLearn(store, key, clearSec, pricedClear, waitSec, pricedWait)
  if type(store) ~= "table" then return false end
  local kept = false
  if key and clearSec and pricedClear then
    local e = type(store[key]) == "table" and store[key] or {}
    store[key] = e
    e.clear = type(e.clear) == "table" and e.clear or {}
    kept = Model.Learn(e.clear, clearSec, pricedClear) or kept
  end
  if waitSec and pricedWait then
    -- (a wait of a few seconds against a priced minute is a measurement too: both floored at 10 s)
    store.wait = type(store.wait) == "table" and store.wait or {}
    kept = Model.Learn(store.wait, max(10, waitSec), max(10, pricedWait)) or kept
  end
  return kept
end

-- The clear of dungeon d in minutes for 5 before your factor (DungeonData's, moved toward the measured by CLEAR_N0) and
-- the kills of a run (measured, else KPM a minute). d: {key, lo, hi, clear, kills, ml, elite}, a DingRushDungeons.list
-- entry or the marathon world's dg row.
function Model.DungeonClear(d)
  local m = d and d.key and DK.MEASURED[d.key]
  local c0 = tonumber(d and d.clear) or DK.CLEAR_MIN
  local kills = tonumber(d and d.kills)
  if m and m.clear and m.clear > 0 and c0 > 0 then
    local c = c0 * Model.Shrink(m.n, log(m.clear / c0), DK.CLEAR_N0, 0.25, 4)
    return c, kills or (m.kills and m.kills * c / m.clear) or DK.KPM * c
  end
  return c0, kills or DK.KPM * c0
end

local function partyXP(n) return K.GROUP_XP[n] / n end

-- One run (d as Model.DungeonClear's) -> T (s), V (XP, the money and the gear turned into XP at st.rate), info {wait,
-- travel, back, risk, clear, kills, ml, xpKill, xp, quests, money, gear, reward, deaths, xph}. st: party, role, wait, travel,
-- back, risk, chained (no wait, HOP, no way back), quests, run (k-th), gear, rewards (Model.DungeonGear), lam, rate, learned, world.
function Model.Dungeon(level, d, st)
  st = st or {}
  d = d or {}
  local L = max(1, min(K.MAX_LEVEL, floor(tonumber(level) or 1)))
  local n = Model.PartyOf(st.party or DK.PARTY)
  local learned = type(st.learned) == "table" and st.learned or {}
  local w = Model.World(st.world)
  -- the clear: DungeonData's moved to the measured, slower in a smaller party, x your factor, x the world's
  local clearMin, kills = Model.DungeonClear(d)
  local sp = (1 + K.PARTY_EFF * (DK.PARTY - 1)) / (1 + K.PARTY_EFF * (n - 1))
  local clear = clearMin * 60 * sp * Model.DungeonFactor(learned.clear) * (tonumber(w.dungeon) or 1)
  -- the wait and the ways there and back
  local wait, travel, back
  if st.chained then
    wait, travel, back = 0, DK.HOP * 60, 0
  else
    local wm = tonumber(st.wait) or DK.WAIT[st.role or "dps"] or DK.WAIT.dps
    wait = wm * 60 * Model.DungeonFactor(learned.wait)
    travel = tonumber(st.travel) or DK.TRAVEL_IN * 60
    back = tonumber(st.back) or travel
  end
  local risk = not st.chained and tonumber(st.risk) or 0 -- #478: the other side's land (Model.HostileRisk), s
  local T = wait + travel + clear + back + risk
  -- the kills: the mobs' level, the elite share, the group's share of a kill's XP
  local m = d.key and DK.MEASURED[d.key] or {}
  local lo, hi = tonumber(d.lo) or L, tonumber(d.hi) or L
  local ml = tonumber(d.ml) or ((lo + hi) / 2 + (tonumber(m.ml_off) or DK.ML_OFF))
  local el = tonumber(d.elite) or tonumber(m.elite) or DK.ELITE
  local xpKill = (el * Model.MobXP(L, ml, true) + (1 - el) * Model.MobXP(L, ml, false)) * DK.GROUP_XP
    * partyXP(n) / partyXP(DK.PARTY)
  if L >= K.MAX_LEVEL then xpKill = 0 end
  local X = kills * xpKill
  local Q = L >= K.MAX_LEVEL and 0 or (tonumber(st.quests) or 0)
  -- the money and the gear, in seconds, then XP at the alternative's rate
  local rate = tonumber(st.rate) or 0
  local money = DK.COIN_KILL * kills * (max(1, L - 1) / max(1, DK.COIN_LEVEL - 1)) ^ Model.GOLD.COIN_EXP
  local gear, reward = Model.DungeonGear(st.gear, st.run, st.rewards, rate)
  if not gear then -- (#614: no per-item data for this dungeon: the flat estimate stays here only)
    gear = DK.UPGRADE_P * (1 - DK.UPGRADE_P) ^ (max(1, tonumber(st.run) or 1) - 1) * DK.GEAR_SEC
  end
  local V = X + Q + rate * (money * (tonumber(st.lam) or 0) + gear + reward)
  local info = { wait = wait, travel = travel, back = back, risk = risk, clear = clear, kills = kills, ml = ml, xpKill = xpKill,
    xp = X, quests = Q, money = money, gear = gear, reward = reward, deaths = DK.DEATHS * sp, xph = V / max(1, T) * 3600 }
  return T, V, info
end

-- A run's parts in a line: "clear 28 min, group 1 min, travel 10 min, 8.2k XP of kills, 3.1k of quests"
function Model.DungeonWhy(info)
  local function m(s) return floor((s or 0) / 60 + 0.5) end
  local function k(x) return x >= 1000 and string.format("%.1fk", x / 1000) or tostring(floor(x + 0.5)) end
  local parts = { string.format("clear %d min", m(info.clear)), string.format("group %d min", m(info.wait)),
    string.format("travel %d min", m((info.travel or 0) + (info.back or 0))), k(info.xp or 0) .. " XP of kills" }
  if (info.quests or 0) > 0 then parts[#parts + 1] = k(info.quests) .. " of quests" end
  if m(info.gear) > 0 then parts[#parts + 1] = string.format("gear +%d min", m(info.gear)) end
  if m(info.reward) > 0 then parts[#parts + 1] = string.format("quest rewards +%d min", m(info.reward)) end
  return table.concat(parts, ", ")
end

return Model
