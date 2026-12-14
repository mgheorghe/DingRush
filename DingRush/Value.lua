-- The value core: exchange rates in one currency, the seconds of play a change of state saves (sv; its XP equivalent
-- XPE = lambda x sv), and the skill and offer pricers (docs/ALGORITHM.md 9). Nothing here reads more than
-- the level, the route and the settings.
local _, DR = ...
local Value = {}
DR.Value = Value

local max, min, floor, type, tonumber, pairs, ipairs = math.max, math.min, math.floor, type, tonumber, pairs, ipairs

local K = {
  LAM_MIN = 0.3,           -- XP/s at least, before anything is measured
  LEVEL_MIN = 8,           -- a level's usual minutes: LEVEL_MIN + LEVEL_PER x level
  LEVEL_PER = 5,
  XPMAX_DEFAULT = 400,     -- a level's XP when the client says nothing
  N0_SEC = 1800,           -- the prior's weight in a blend, in measured seconds
  PACE_FLOOR = 0.25,       -- the outlook's lambda is at least this share of lambda0
  HURDLE_T_MIN = 60,       -- s: a plan shorter than this rates as this long
  TIME_VALUE_25 = 100,     -- copper per minute of your time at level 25 (1s/min), x2 per 10 levels
  TIME_VALUE_MIN = 10,     -- copper per minute at least
  RATE_MIN = 0.01,         -- copper per second at least
  KAPPA = 1, -- the share of your earning time a copper costs, in the game
  KAPPA_PLAN = 0.25,       -- the design's (and the planner's) share
  D = 0.9,                 -- the discount for later, per ten levels
  LREF = 60,               -- the reference level for later
  ALPHA = { only = 0, level = 0.2, balanced = 0.5, complete = 1.0 },
  APPETITE = "balanced",
  PI0 = { prof = 0.6, recipe = 0.3, dungeon = 0.4, quest = 0.2, flight = 0.6, rep = 0.2, explore = 0.1, bag = 0.6 },
  AVERSE = 0.2,            -- an aversion's pi: this share of pi0
}
Value.K = K

local num, myLevel = DR.U.num, DR.U.level
local function nav() return DR.Nav end

-- Today's XP rates and copper prices: the fallbacks with a group's switch off (plan/Price.lua); readers outside this file ask Plan.XPRate, Plan.CopperPerSec, Plan.CopperSec or Plan.Mu.
-- One level's usual play time in seconds: 60 x (8 + 5L).
function Value.LevelSec(level) return 60 * (K.LEVEL_MIN + K.LEVEL_PER * level) end

-- lambda0, XP/s before anything is measured: max(LAM_MIN, xpMax / LevelSec(L)); xpMax defaults to this level's
-- UnitXPMax.
function Value.Lam0(level, xpMax)
  if xpMax == nil then
    local N = nav()
    xpMax = N and N.MyXPMax and N.MyXPMax() or nil
  end
  return max(K.LAM_MIN, (xpMax or K.XPMAX_DEFAULT) / Value.LevelSec(level))
end

-- A measurement blended with a prior: (n x m + n0 x prior) / (n + n0).
function Value.Blend(measured, n, prior, n0)
  if n == nil then return prior end
  n, measured = num(n), num(measured)
  if not (n and n > 0 and measured) then return prior end
  n0 = n0 or K.N0_SEC
  return (n * measured + n0 * prior) / (n + n0)
end

-- lambda by the measured-blend rule: n measured active seconds (the last hour) at lamM XP/s against N0_SEC of the
-- prior; no measurement: Lam0.
function Value.Lam(level, n, lamM, xpMax)
  return Value.Blend(lamM, n, Value.Lam0(level, xpMax), K.N0_SEC)
end

-- The lambda the router prices grey quests with (CRAFT.Rate): the live plan's predicted XP/h at this level, a
-- planner route's lambda, else Lam0.
function Value.LamRoute(level)
  local N = nav()
  local r = N and N.route
  local lam = r and r.source == "live" and r.live and tonumber(r.live.level) == level and r.predictedXPH
    and tonumber(r.predictedXPH) / 3600 or nil
  if r and r.source ~= "live" then lam = tonumber(r.lambda) or ((tonumber(r.predictedXPH) or 0) / 3600) end
  if not (lam and lam > 0) then lam = Value.Lam0(level) end
  return lam
end

-- #262: the readers in this file ask the one price (plan/Price.lua) when it is loaded; else today's rates.
local function xpRate(level, who, use)
  local P = DR.Plan
  if P and P.XPRate then return (P.XPRate(level, who, use)) end
  return who == "side" and Value.LamRoute(level) or Value.Lam0(level)
end
local function copperSec(copper, level, who, kappa)
  local P = DR.Plan
  if P and P.CopperSec then return P.CopperSec(copper, level, who, nil, kappa) end
  return Value.CopperSec(copper, level, nil, kappa)
end
local function mu(level, who, kappa)
  local P = DR.Plan
  if P and P.Mu then return P.Mu(level, who, kappa) end
  return Value.Mu(level, kappa)
end

-- The lambda the outlook looks ahead with (OUT.Lam): your last 30 minutes, else the route's predicted XP/h, else
-- the router's rate (Plan.XPRate "router": Lam0 with xpRouter off); at least PACE_FLOOR x that rate.
function Value.LamPace(level)
  local N = nav()
  local p = N and N.Pace30 and N:Pace30() or nil
  local plan = N and N.route and tonumber(N.route.predictedXPH) or nil
  local lam = xpRate(level, "router")
  local v = (p and p > 0 and p) or (plan and plan > 0 and plan) or lam * 3600
  return max(K.PACE_FLOOR * lam, v / 3600)
end

-- lambda_h, the plan's own rate as the hurdle: max(lam, xp / max(HURDLE_T_MIN, t)).
function Value.Hurdle(lam, xp, t)
  return max(lam, (xp or 0) / max(K.HURDLE_T_MIN, t or 0))
end

---------------------------------------------------------------- copper
-- Your time's worth in copper a minute: DingRushDB.settings.copperPerMin, else TIME_VALUE_25 at level 25,
-- doubling every 10 levels (Craft.CopperPerMin).
function Value.CopperPerMin(level)
  local s = type(DingRushDB) == "table" and type(DingRushDB.settings) == "table" and DingRushDB.settings
  local v = s and num(s.copperPerMin)
  if v and v >= 0 then return v end
  local L = num(level)
  if not L and UnitLevel then local ok, lv = pcall(UnitLevel, "player"); L = ok and num(lv) or nil end
  L = L or 25
  return max(K.TIME_VALUE_MIN, floor(K.TIME_VALUE_25 * 2 ^ ((L - 25) / 10) + 0.5))
end

-- r(L), copper per second: CopperPerMin / 60 (blended with n measured seconds at rm c/s when given), at least lo
-- (default RATE_MIN).
function Value.Rate(level, lo, n, rm)
  return max(lo or K.RATE_MIN, Value.Blend(rm, n, Value.CopperPerMin(level) / 60, K.N0_SEC))
end

-- mu(L), seconds per copper: kappa / r(L). kappa: the share of the earning time a copper costs; the game's craft,
-- node and death code prices a copper at the full time (KAPPA = 1), the design and budget.py at KAPPA_PLAN 0.25.
function Value.Mu(level, kappa) return (kappa or K.KAPPA) / Value.Rate(level) end

-- 1 / mu: the copper one second of your time is worth (r / kappa).
function Value.CopperPerSec(level, lo, kappa) return Value.Rate(level, lo) / (kappa or K.KAPPA) end

-- Copper -> seconds (c x mu). perMin: the router's craft form, a floor in copper a minute and the division by the
-- minute it always made (kept to the bit).
function Value.CopperSec(copper, level, perMin, kappa)
  if perMin then return copper * (kappa or K.KAPPA) / max(perMin, Value.CopperPerMin(level)) * 60 end
  return copper * (kappa or K.KAPPA) / Value.Rate(level)
end

---------------------------------------------------------------- later, wanted, worth
-- delta, the discount for later: D ^ ((lref - L) / 10), lref 60; 1 at or past lref.
function Value.Delta(level, lref)
  lref = lref or K.LREF
  if level >= lref then return 1 end
  return K.D ^ ((lref - level) / 10)
end

-- pi, the chance an atom is ever wanted: 1 for an objective, else alpha x pi0[kind] (o.appetite "only" |
-- "level" | "balanced" | "complete" or a number; "only" is 0; o.averse: the floor, AVERSE x pi0).
function Value.Pi(kind, o)
  o = o or {}
  local a = o.appetite or K.APPETITE
  local alpha = type(a) == "number" and a or K.ALPHA[a] or K.ALPHA[K.APPETITE]
  local p0 = K.PI0[kind] or 0
  if o.averse then return K.AVERSE * p0 end
  return max(o.objective and 1 or 0, alpha * p0)
end

-- (V1): min(Rnow, U + pi x delta x Rref)
function Value.Omega(Rnow, U, pi, delta, Rref)
  return min(Rnow, (U or 0) + (pi or 0) * (delta or 1) * (Rref or Rnow))
end

---------------------------------------------------------------- the pricer
local pricers = {}
local NOT_VALUE = { xp = true, speed = true, slots = true }

function Value.Register(component, fn) pricers[component] = fn end

-- one atom's seconds: its own sv, a pricer of its kind ("atom:<kind>"), else (V1) from its numbers
function Value.Atom(a, state, level)
  if type(a) ~= "table" then return 0 end
  state = state or {}
  level = level or num(state.level) or myLevel()
  if num(a.sv) then return num(a.sv) end
  local fn = a.kind and pricers["atom:" .. a.kind]
  if fn then return fn(a, state, level) or 0 end
  local R = num(a.R)
  if not R then return nil end
  local pi = num(a.pi) or Value.Pi(a.kind, { objective = a.objective, appetite = state.appetite, averse = a.averse })
  return Value.Omega(R, num(a.U) or 0, pi, Value.Delta(level, a.lref), num(a.Rref) or R)
end

-- The pricer (4.2/4.3) -> sv, parts. delta: a bundle's state change ({xp, copper, skill, atoms, slots, speed}); state: ({level,
-- lam, kappa, appetite, ...}). parts[component] = its seconds, sv their sum. Built in: copper (x mu) and atoms; others need a
-- registered pricer (Value.Register), else are worth 0 and listed in parts.unpriced. Never in sv: xp, speed; slots are dead time.
function Value.Of(delta, state)
  state = state or {}
  local level = num(state.level) or myLevel()
  local parts, sv = {}, 0
  if type(delta) ~= "table" then return 0, parts end
  local keys = {}
  for k in pairs(delta) do if not NOT_VALUE[k] then keys[#keys + 1] = k end end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end) -- one order: one sum
  for _, k in ipairs(keys) do
    local ch, s = delta[k], nil
    if k == "copper" then
      s = num(ch) and copperSec(num(ch), level, "craft", state.kappa) or 0
    elseif k == "atoms" then
      s = 0
      for _, a in ipairs(type(ch) == "table" and ch or {}) do
        local v = Value.Atom(a, state, level)
        if v then s = s + v else parts.unpriced = parts.unpriced or {}; parts.unpriced[#parts.unpriced + 1] = a end
      end
    elseif pricers[k] then
      s = pricers[k](ch, state, level) or 0
    else
      parts.unpriced = parts.unpriced or {}
      parts.unpriced[#parts.unpriced + 1] = k
    end
    if s then parts[k] = s; sv = sv + s end
  end
  return sv, parts
end

-- Value.Point prices one point of a profession or secondary skill in seconds saved: omega = min( R(now), U + phi x pi x
-- delta(L, lref) x R(lref) ). R: Value.Replace; U: Value.Use. tools/value.py is the same pricer offline (tests/test_value.py).
local ceil = math.ceil
local POINT = {
  MAX = 300,
  T_CRAFT = 5,               -- t_craft / P: a 3 s cast and a click at an average skill-up chance of 0.8
  T_OVER = 8,                -- a primary craft's share of trainer and shopping trips, s a point
  T_OVER_SECONDARY = 4,      -- ... First Aid's and Cooking's
  SPARSE_SKILL = 245,        -- gathering: nodes are sparse from this skill ...
  SPARSE_F = 1.4,            -- ... and a point costs this much more
  MOUNT_LEVEL = 40,          -- gathering on foot below it, mounted from it
  SEC_PER_CAST = 12, -- Fishing's, when it is not loaded
  BANDS = { 75, 150, 225 },  -- the prior's skill bands: below 75 | 75-149 | 150-224 | 225-300
  -- material copper a point without a recipe scan. ESTIMATE (design 1.4); "borrowed": no row in the design
  MATS = {
    Tailoring = { 40, 150, 500, 2500 },
    Blacksmithing = { 100, 400, 1500, 6000 },
    ["First Aid"] = { 30, 150, 400, 600 },
    Cooking = { 15, 40, 100, 300 },
    Leatherworking = { 40, 150, 500, 2500 },    -- borrowed: Tailoring's (hides and leather like cloth)
    Alchemy = { 40, 150, 500, 2500 },           -- borrowed: Tailoring's (herbs)
    Engineering = { 100, 400, 1500, 6000 },     -- borrowed: Blacksmithing's (bars)
    Enchanting = { 100, 400, 1500, 6000 },      -- borrowed: Blacksmithing's (dust and essences)
  },
  SECONDARY = { ["First Aid"] = true, Cooking = true },
  -- the catch-up farm, s a point: { on foot, mounted }. ESTIMATE
  TAU = { Mining = { 70, 47 }, Herbalism = { 60, 40 }, Skinning = { 28, 22 } },
  -- the stream a gatherer behind need() loses, in s of loot an hour of levelling. ESTIMATE: about 10 useful nodes an
  -- hour on a levelling route at 30 s each (the vein table of 1.5: 22-48 s); 20 skinnable corpses at 10 s
  STREAM = { Mining = 300, Herbalism = 300, Skinning = 200 },
  -- First Aid: a tier's rest saved over TIER_LEVELS levels of play (to 60), spread over its TIER_POINTS points
  F_KILL = 0.49, TIER_GAIN = 0.3, TIER_LEVELS = 7, TIER_POINTS = 35,
  BETA = { WARRIOR = 0.4, ROGUE = 0.4, HUNTER = 0.2, MAGE = 0.15, WARLOCK = 0.15,          -- ESTIMATE
    PRIEST = 0.1, PALADIN = 0.1, DRUID = 0.1, SHAMAN = 0.1 },
  REST_DEFAULT = { 16, 5 }, -- a kill's fight and rest seconds when the router's COST is not loaded (the warrior's)
  LOOT_DEFAULT = 8, PET_LEVEL_DEFAULT = 10,
  -- Cooking: own food replaces FOOD_SHARE of the food bought; upkeep UPKEEP c/h at UPKEEP_LEVEL, in proportion to the
  -- level (budget.py PRIOR_UPKEEP); POINTS_PER_LEVEL on the curve; a class that conjures its food: 0
  FOOD_SHARE = 0.5, UPKEEP = 465, UPKEEP_LEVEL = 27.5, POINTS_PER_LEVEL = 5, NO_FOOD = { MAGE = true },
  -- the rank caps, and the level the rank after each is trained at (Classic: Journeyman 10, Expert 20, Artisan 35)
  CAPS = { 75, 150, 225, 300 },
  RANK_LEVEL = { [75] = 10, [150] = 20, [225] = 35 },
  -- a recipe colour's chance of a point (the average over the colour's band): 1, 1.3 and 4 crafts a point
  COLOUR = { orange = 1, yellow = 0.75, green = 0.25, grey = 0, gray = 0, red = 0 },
  NODE_YELLOW = 25, NODE_GREY = 100, -- a node of skill req: yellow at req + 25, grey at req + 100
}
Value.POINT = POINT

local function kap(ctx) return ctx.kappa or K.KAPPA end

-- seconds of play from the start of level a to the start of level b
function Value.PlaySec(a, b)
  a, b = max(1, floor(a)), min(60, floor(b))
  if b <= a then return 0 end
  local n = b - a
  return 60 * (K.LEVEL_MIN * n + K.LEVEL_PER * (a + b - 1) * n / 2)
end

function Value.CapAt(level)
  local c = POINT.CAPS[1]
  for i = 1, #POINT.CAPS - 1 do
    local cap = POINT.CAPS[i]
    if level >= POINT.RANK_LEVEL[cap] then c = POINT.CAPS[i + 1] end
  end
  return c
end

-- sigma*(L) of the pace "curve"
function Value.Curve(level) return min(Value.CapAt(level), POINT.POINTS_PER_LEVEL * level) end

-- the skill the zones of level L need (design 1.4); 0 for a profession without one
function Value.Need(prof, level)
  local L = min(60, level)
  if prof == "Mining" then
    if L >= 48 then return 245 elseif L >= 38 then return 175 elseif L >= 28 then return 125 elseif L >= 18 then return 65 end
    return 1
  elseif prof == "Herbalism" then
    return max(1, min(POINT.MAX, 5 * (L - 4)))
  elseif prof == "Skinning" then
    if L <= 10 then return 1 elseif L <= 20 then return 10 * L - 100 end
    return min(POINT.MAX, 5 * L)
  end
  return 0
end

local function band(skill)
  for i, b in ipairs(POINT.BANDS) do if skill < b then return i end end
  return #POINT.BANDS + 1
end

-- m(sigma), the net material copper a point, and where it came from: ctx.mats, the recipe scan (Craft.MatPerPoint:
-- what Craft's plan() priced for the segment at sigma), else the prior MATS (ESTIMATE)
function Value.Mats(prof, skill, ctx)
  ctx = ctx or {}
  if num(ctx.mats) then return num(ctx.mats), "ctx" end
  local C = DR.Craft
  if ctx.scan ~= false and C and C.MatPerPoint then
    local m = C.MatPerPoint(prof, skill)
    if num(m) then return num(m), "scan" end
  end
  local row = POINT.MATS[prof]
  return row and row[band(skill)] or nil, row and "prior" or nil
end

local function tau(prof, level, mounted)
  local row = POINT.TAU[prof]
  local on = mounted
  if on == nil then on = level >= POINT.MOUNT_LEVEL end
  return on and row[2] or row[1]
end

local function spcOf(ctx)
  if num(ctx.spc) then return num(ctx.spc) end
  local F = DR.Fishing
  return F and F.SecPerCast and F.SecPerCast() or POINT.SEC_PER_CAST
end

-- R(sigma, l), the replacement cost of a point bought at level l, in seconds (m: a craft's material copper, Mats). Crafts:
-- m(sigma) x mu(l) + T_CRAFT + T_OVER (T_OVER_SECONDARY for First Aid and Cooking). Gathering: TAU (on foot below MOUNT_LEVEL,
-- mounted from it) x SPARSE_F from SPARSE_SKILL. Fishing: Fishing.CatchesPerPoint(sigma) x Fishing.SecPerCast(), at any level.
function Value.Replace(prof, skill, level, ctx, m, mounted)
  ctx = ctx or {}
  if POINT.TAU[prof] then
    return tau(prof, level, mounted) * (skill >= POINT.SPARSE_SKILL and POINT.SPARSE_F or 1)
  elseif prof == "Fishing" then
    local F = DR.Fishing
    if not (F and F.CatchesPerPoint) then return nil end
    return F.CatchesPerPoint(skill) * spcOf(ctx)
  elseif POINT.MATS[prof] then
    if m == nil then m = Value.Mats(prof, skill, ctx) end
    local over = POINT.SECONDARY[prof] and POINT.T_OVER_SECONDARY or POINT.T_OVER
    return max(0, m) * mu(level, "craft", kap(ctx)) + POINT.T_CRAFT + over
  end
  return nil
end

local function classOf(ctx)
  if type(ctx.class) == "string" then return ctx.class end
  if UnitClass then
    local ok, _, c = pcall(UnitClass, "player")
    c = ok and DR.Plain(c) or nil
    if type(c) == "string" then return c end
  end
  return "WARRIOR"
end

-- a kill's rest share for class at level L: rest / (fight + rest + loot), the router's COST.CLASS (COST.Row's rule)
function Value.RestShare(cls, level)
  local RP = DR.Replan
  local C = RP and RP.COST
  local row
  if C and C.CLASS then
    if level < (C.PET_LEVEL or POINT.PET_LEVEL_DEFAULT) and C.NOPET and C.NOPET[cls] then row = C.NOPET[cls] end
    row = row or C.CLASS[cls] or C.CLASS.WARRIOR
  end
  row = row or POINT.REST_DEFAULT
  return row[2] / (row[1] + row[2] + (C and C.LOOT or POINT.LOOT_DEFAULT))
end

-- U, the use value of the point itself: First Aid's rest saved (beta x rest share x F_KILL x TIER_GAIN x TIER_LEVELS
-- levels of play / TIER_POINTS), Cooking's food (FOOD_SHARE x upkeep x mu x hours a level / POINTS_PER_LEVEL; a mage
-- 0), ctx.U; 0 for the rest (their payoff is products, priced when they are made)
function Value.Use(prof, skill, level, ctx)
  ctx = ctx or {}
  if num(ctx.U) then return num(ctx.U) end
  if prof == "First Aid" then
    local cls = classOf(ctx)
    local beta = POINT.BETA[cls] or POINT.BETA.WARRIOR
    local h = min(POINT.TIER_LEVELS, max(0, 60 - level)) * Value.LevelSec(level)
    return beta * Value.RestShare(cls, level) * POINT.F_KILL * POINT.TIER_GAIN * h / POINT.TIER_POINTS
  elseif prof == "Cooking" then
    if POINT.NO_FOOD[classOf(ctx)] then return 0 end
    local upkeep = num(ctx.upkeep) or POINT.UPKEEP * level / POINT.UPKEEP_LEVEL
    return POINT.FOOD_SHARE * upkeep * mu(level, "craft", kap(ctx)) * Value.LevelSec(level) / 3600 / POINT.POINTS_PER_LEVEL
  end
  return 0
end

-- a gatherer behind the zones ahead (sigma < Need(L + 5)) while the stream still pays the catch-up
function Value.Binding(prof, skill, level, ctx)
  ctx = ctx or {}
  if not POINT.TAU[prof] then return false end
  local n = Value.Need(prof, level + 5)
  if skill >= n then return false end
  local hours = num(ctx.hoursLeft) or Value.PlaySec(level, 60) / 3600
  local stream = num(ctx.stream) or POINT.STREAM[prof]
  return stream * hours >= (n - skill) * tau(prof, level, ctx.mounted)
end

-- the chance of a point: a colour (its band's average), or Classic's 1 below yellow, (grey - k) / (grey - yellow) to
-- grey (Craft.Chance is the recipe's own: Naowh's when loaded, the scan's colour)
function Value.Chance(k, yellow, grey)
  if type(k) == "string" then return POINT.COLOUR[k] or 0 end
  if k >= grey then return 0 end
  if k < yellow then return 1 end
  return (grey - k) / (grey - yellow)
end

function Value.NodeChance(skill, req)
  if skill < req then return 0 end
  return Value.Chance(skill, req + POINT.NODE_YELLOW, req + POINT.NODE_GREY)
end

local function objectiveFor(prof, ctx)
  if ctx.objective ~= nil then return ctx.objective or nil end
  local list = ctx.objectives
  if list == nil and DR.Objectives then
    local ok, l = pcall(DR.Objectives)
    list = ok and l or nil
  end
  local all
  for _, o in ipairs(type(list) == "table" and list or {}) do
    if type(o) == "table" and o.kind == "prof" then
      if o.key == prof then return o end
      if o.key == "*" and o.avoid then all = o end
    end
  end
  return all
end

local function appetiteOf(ctx)
  if ctx.appetite ~= nil then return ctx.appetite end
  if DR.Appetite then
    local ok, a = pcall(DR.Appetite)
    if ok and a then return a end
  end
  return K.APPETITE
end

-- One point of prof (skill -> skill + 1) at level L in seconds saved -> sv, info = {R, Rref, U, pi, lref, delta, phi, binding, m,
-- src, cost, chance, ev = chance x sv, capped, max}. The chance is the colour's, never the value: 0 with sigma at ctx.cap,
-- ctx.colour, ctx.yellow and ctx.grey (Value.Chance), else 1. Other ctx: kappa, class, mounted, stream, hoursLeft, upkeep, scan = false.
function Value.Point(prof, skill, level, ctx)
  ctx = ctx or {}
  local info = { prof = prof, skill = skill, level = level }
  if skill >= POINT.MAX then info.max = true; return 0, info end
  local m, src
  if POINT.MATS[prof] then
    m, src = Value.Mats(prof, skill, ctx)
    info.m, info.src = m, src
  end
  local Rnow = Value.Replace(prof, skill, level, ctx, m, ctx.mounted)
  if not Rnow then info.unknown = true; return 0, info end
  local U = Value.Use(prof, skill, level, ctx)
  -- pi and lref from the objective (ctx.objective, else ctx.objectives, else DR.Objectives()): pace "by": pi 1, lref = by (phi =
  -- clamp(K / (share x H), 1, 3)); "eventually": pi 1, lref 60; "curve": pi 1, lref L under sigma*(L), else where the curve
  -- reaches the point; an aversion: AVERSE x pi0; none: alpha x pi0. A binding gatherer: pi 1, lref L. ctx.pi, ctx.lref override.
  local obj = objectiveFor(prof, ctx)
  local averse = obj and obj.avoid and true or false
  if averse then obj = nil end
  if obj and skill >= (num(obj.target) or POINT.MAX) then obj = nil end
  local lref, phi, bind = K.LREF, 1, false
  local pi = Value.Pi("prof", { objective = obj and true or nil, appetite = appetiteOf(ctx), averse = averse })
  if obj then
    if obj.pace == "by" then
      lref = num(obj.by) or K.LREF
    elseif obj.pace == "curve" then
      if skill < Value.Curve(level) then lref = level
      else lref = min(60, max(level, ceil((skill + 1) / POINT.POINTS_PER_LEVEL))) end
    end
  end
  local b = ctx.binding
  if b == nil then b = Value.Binding(prof, skill, level, ctx) end
  if not averse and b then pi, lref, bind = 1, level, true end
  if num(ctx.pi) then pi = num(ctx.pi) end
  if num(ctx.lref) then lref = num(ctx.lref) end
  lref = max(level, lref)
  local mountedRef
  if lref <= level then mountedRef = ctx.mounted end
  local Rref = Value.Replace(prof, skill, lref, ctx, m, mountedRef)
  local d = Value.Delta(level, lref)
  if obj and num(obj.share) and obj.pace == "by" then
    local need = ((num(obj.target) or POINT.MAX) - skill) * Rref
    local h = Value.PlaySec(level, num(obj.by) or K.LREF)
    phi = h <= 0 and 3 or min(3, max(1, need / (num(obj.share) * h)))
  end
  local sv = Value.Omega(Rnow, U, phi * pi, d, Rref)
  local cost = Rnow
  if POINT.MATS[prof] then cost = max(0, m) * mu(level, "craft", kap(ctx)) + POINT.T_CRAFT end
  local ch = 1
  if num(ctx.cap) and skill >= num(ctx.cap) then ch, info.capped = 0, true
  elseif ctx.colour then ch = Value.Chance(ctx.colour)
  elseif num(ctx.yellow) and num(ctx.grey) then ch = Value.Chance(skill, num(ctx.yellow), num(ctx.grey)) end
  info.R, info.Rref, info.U, info.pi, info.lref, info.delta, info.phi, info.binding = Rnow, Rref, U, pi, lref, d, phi, bind
  info.cost, info.chance, info.ev, info.averse, info.objective = cost, ch, ch * sv, averse or nil, obj and true or nil
  return sv, info
end

-- The rank after cap is the atom at the cap: Point(cap) x ctx.points (the points the plan would earn past the cap
-- before the next trainer it passes) - ctx.fee x mu; 0 under its level gate (RANK_LEVEL, or ctx.gate from the
-- trainer window).
function Value.Rank(prof, cap, level, ctx)
  ctx = ctx or {}
  local gate = num(ctx.gate) or POINT.RANK_LEVEL[cap]
  if not gate or level < gate then return 0 end
  local c = {}
  for k, v in pairs(ctx) do c[k] = v end
  c.cap = nil
  local w = Value.Point(prof, cap, level, c)
  return w * (num(ctx.points) or 0) - (num(ctx.fee) or 0) * mu(level, "craft", kap(ctx))
end

-- points from..to-1 of prof
local function points(prof, from, to, state, level)
  local s = 0
  if not (type(prof) == "string" and num(from) and num(to)) then return 0 end
  for k = num(from), num(to) - 1 do s = s + (Value.Point(prof, k, level, state)) end
  return s
end

-- Registered pricers: delta.skill = {[prof] = {from, to}} (each point from..to-1), atoms {kind = "skill", key = prof,
-- skill = sigma (or from, to), n} and {kind = "rank", key = prof, cap, points, fee}.
Value.Register("skill", function(ch, state, level)
  local s, profs = 0, {}
  for prof in pairs(type(ch) == "table" and ch or {}) do profs[#profs + 1] = prof end
  table.sort(profs, function(a, b) return tostring(a) < tostring(b) end) -- one order: one sum
  for _, prof in ipairs(profs) do
    local r = ch[prof]
    if type(r) == "table" then s = s + points(prof, r[1] or r.from, r[2] or r.to, state, level) end
  end
  return s
end)

Value.Register("atom:skill", function(a, state, level)
  local from = num(a.skill) or num(a.from)
  if not from then return 0 end
  return points(a.key or a.prof, from, num(a.to) or from + (num(a.n) or 1), state, level)
end)

Value.Register("atom:rank", function(a, state, level)
  local c = {}
  for k, v in pairs(state or {}) do c[k] = v end
  c.points, c.fee, c.gate = a.points, a.fee, a.gate
  return Value.Rank(a.key or a.prof, num(a.cap), level, c)
end)

-- A node, a corpse or the water you stand by is an offer priced in seconds saved: worth = chance x Value.Point + loot x mu; cost =
-- (lambda_h / lambda) x (work + detour) x side (SIDE_X over the side-time budget); need = min(MARGIN, detour). Taken when
-- worth > 0 and worth - cost >= need; an aversion only within ON_PATH s of detour.
local format = string.format
local OFFER = {
  MARGIN = 30,               -- s: Nodes.K.MARGIN_SEC, the hurdle's margin
  PATH = 1.3,                -- the walk is this much longer than the straight line
  WALK = 7, RIDE = 11.2,     -- yards a second on foot and mounted
  ON_PATH = 2,               -- s of detour that is still "on the path" (about 10 yd on foot)
  WORK = { Mining = 9, Herbalism = 7, Skinning = 5, Fishing = 0 }, -- s: the cast, the loot, a dismount. ESTIMATE
  LOOT_N = 2,                -- items a node or a corpse gives. ESTIMATE
  AH_SHARE = 0.5,            -- of a price addon's auction price a sale counts on
  SIDE_WINDOW = 7200, SIDE_MIN = 1200, SIDE_X = 2, SIDE_BASE = 0.10,
  SHOW_SEC = 300,            -- /dr why shows a decision this long
  TAKE_ALL = nil,            -- tests: every offer is taken (the errand's mechanics under test, not its price)
  VERB = { Mining = "mine", Herbalism = "pick", Skinning = "skin", Fishing = "fish" },
  LOOT_WORD = { Mining = "ore", Herbalism = "herbs", Skinning = "leather", Fishing = "fish" },
}
Value.OFFER = OFFER

-- The detour, the extra walk there and back or off and on the leg, in seconds: yards x PATH at WALK or RIDE yd/s.
function Value.DetourSec(yd, mounted)
  yd = num(yd) or 0
  if yd <= 0 then return 0 end
  return yd * OFFER.PATH / (mounted and OFFER.RIDE or OFFER.WALK)
end

-- The prior copper of one item a node of skill req gives, a corpse of mob level L, a catch at level L. ESTIMATE:
-- about what merchants pay in Classic (Copper Ore 5c, Iron 57c, Thorium 257c; Peacebloom 5c, Sungrass 31c; a level
-- 20 hide 8c, 40: 32c; a raw fish 1c a ten levels)
function Value.LootPrior(prof, req, level)
  req, level = num(req) or 1, num(level) or 1
  if prof == "Mining" then return floor(5 + req * req / 300 + 0.5) end
  if prof == "Herbalism" or prof == "Herb Gathering" then return floor(5 + req * req / 2000 + 0.5) end
  if prof == "Skinning" then return floor(max(1, level * level / 50) + 0.5) end
  if prof == "Fishing" then return max(1, floor(level / 10 + 0.5)) end
  return 0
end

-- The copper one node, corpse or catch is worth ("AH": a price addon's auction price x AH_SHARE | "vendor": what a
-- merchant pays | "prior"); the offer prices it at mu (Plan.CopperSec "offers", #262; off: the game's kappa)
function Value.Loot(prof, item, req, level, n)
  n = num(n) or (prof == "Fishing" and 1 or OFFER.LOOT_N)
  local C = DR.Craft
  if item and C then
    if C.AHPrice then
      local ok, v = pcall(C.AHPrice, item)
      if ok and num(v) and num(v) > 0 then return num(v) * OFFER.AH_SHARE * n, "AH" end
    end
    if C.SellPrice then
      local ok, v = pcall(C.SellPrice, item)
      if ok and num(v) and num(v) > 0 then return num(v) * n, "vendor" end
    end
  end
  return Value.LootPrior(prof, req, level) * n, "prior"
end

---------------------------------------------------------------- the side budget
-- The side budget (design 2.3.2): DR.SideBudget() of the play. Side time (accepted offers, Value.SideNote) over
-- the last SIDE_WINDOW seconds (at least SIDE_MIN of play counted) beyond it is charged SIDE_X times.
Value.side = { log = {}, t0 = nil }
function Value.SideReset() Value.side = { log = {}, t0 = nil } end

local function clock(now)
  if num(now) then return num(now) end
  return GetTime and GetTime() or 0
end

-- Side time spent now, in seconds (an accepted offer's work and detour, a cast)
function Value.SideNote(sec, now)
  sec = num(sec)
  if not (sec and sec > 0) then return end
  now = clock(now)
  local S = Value.side
  S.t0 = S.t0 or now
  S.log[#S.log + 1] = { t = now, s = sec }
end

function Value.SideBudget()
  if DR.SideBudget then
    local ok, b = pcall(DR.SideBudget)
    if ok and num(b) then return num(b) end
  end
  return OFFER.SIDE_BASE
end

-- The side share of the last SIDE_WINDOW seconds of play: share, side seconds, play seconds counted
function Value.SideShare(now)
  now = clock(now)
  local S = Value.side
  S.t0 = S.t0 or now
  local log, spent, keep = S.log, 0, nil
  for i, e in ipairs(log) do
    if now - e.t < OFFER.SIDE_WINDOW then
      spent = spent + e.s
      if keep then keep[#keep + 1] = e end
    elseif not keep then
      keep = {}
      for j = 1, i - 1 do keep[j] = log[j] end
    end
  end
  if keep then S.log = keep end
  local play = max(OFFER.SIDE_MIN, min(OFFER.SIDE_WINDOW, now - S.t0))
  return spent / play, spent, play
end

-- SIDE_X while the side share is at or over the budget, else 1; the share; the budget
function Value.SideFactor(now)
  local share = Value.SideShare(now)
  local b = Value.SideBudget()
  return share >= b and OFFER.SIDE_X or 1, share, b
end

---------------------------------------------------------------- the offer
local function secs(x) return floor((x or 0) + 0.5) end

-- "Copper Vein 60 yd off the path: +18 s skill +6 s ore vs 9 s to mine + 22 s detour (22 s margin): taken"
function Value.OfferText(r)
  local prof = r.prof or "?"
  local what
  if r.kind == "fish" then
    what = format("Fishing here (~%d casts)", secs(r.casts))
  else
    local off = r.extraYd and r.detour > OFFER.ON_PATH
    local where = off and format("%d yd off the path", secs(r.extraYd)) or (r.kind == "skin" and "at hand" or "on the path")
    what = format("%s %s", tostring(r.name or prof), where)
  end
  local gain = {}
  if r.skill > 0 or r.loot <= 0 then gain[#gain + 1] = format("+%d s skill", secs(r.skill)) end
  if r.loot > 0 then gain[#gain + 1] = format("+%d s %s", secs(r.loot), r.lootWord or OFFER.LOOT_WORD[prof] or "loot") end
  local cost = {}
  if r.work > 0 then cost[#cost + 1] = format("%d s to %s", secs(r.work), OFFER.VERB[prof] or "gather") end
  if r.detour >= 0.5 then cost[#cost + 1] = format("%d s detour", secs(r.detour)) end
  if #cost == 0 then cost[1] = "0 s" end
  local tail = {}
  if r.need >= 0.5 then tail[#tail + 1] = format("%d s margin", secs(r.need)) end
  if r.ratio > 1.05 then tail[#tail + 1] = format("time at the plan's rate x%.1f", r.ratio) end
  if r.side > 1 then tail[#tail + 1] = "over your side budget: its time counts twice" end
  local verdict = r.take and "taken" or "declined"
  if r.blocked then verdict = format("declined (not interested in %s: never out of the way)", prof) end
  return format("%s: %s vs %s%s: %s", what, table.concat(gain, " "), table.concat(cost, " + "),
    #tail > 0 and (" (" .. table.concat(tail, ", ") .. ")") or "", verdict)
end

-- o = {kind ("gather" | "skin" | "fish"), prof, skill, level, chance, points, point and pointInfo, loot (copper), lootWord,
-- detour (s), extraYd, work (s), name, casts, lam, hurdle (XP/s), now, ctx (Value.Point's)}
-- -> r = {take, worth, skill, loot, cost, need, net, side, ratio, averse, blocked, text (Value.OfferText), ...}
function Value.Offer(o)
  local level = num(o.level) or myLevel()
  local ctx = o.ctx or {}
  local r = { kind = o.kind or "gather", prof = o.prof, name = o.name, level = level, extraYd = num(o.extraYd),
    work = num(o.work) or OFFER.WORK[o.prof] or 0, detour = max(0, num(o.detour) or 0), casts = num(o.casts),
    lootWord = o.lootWord, key = o.key }
  -- the skill: each point of the offer, at its chance
  local chance = max(0, num(o.chance) or 1)
  local skill, info = 0, o.pointInfo
  local sk = num(o.skill)
  if o.prof and sk then
    local n = max(1, floor(num(o.points) or 1))
    for k = 0, n - 1 do
      local sv, inf
      if k == 0 and num(o.point) then sv, inf = num(o.point), o.pointInfo
      else sv, inf = Value.Point(o.prof, sk + k, level, ctx) end
      skill = skill + (sv or 0)
      if k == 0 then info = inf end
      if chance == 0 then break end
    end
  end
  r.chance, r.skill = chance, chance * skill
  r.averse = (type(info) == "table" and info.averse) or nil
  r.copper = max(0, num(o.loot) or 0)
  r.loot = r.copper > 0 and copperSec(r.copper, level, "offers", ctx.kappa) or 0
  r.worth = r.skill + r.loot
  -- the time, at the plan's rate (#262: the one price's "side" group)
  local lam = num(o.lam) or xpRate(level, "side")
  local hurdle = num(o.hurdle)
  if not hurdle then
    local N = nav()
    local v = N and type(N.route) == "table" and type(N.route.value) == "table" and num(N.route.value.hurdle)
    hurdle = v and v / 3600 or lam
  end
  r.ratio = (lam > 0 and hurdle > lam) and hurdle / lam or 1
  local PK = DR.Plan and DR.Plan.K
  if PK and PK.offerSec then r.ratio = 1 end -- (#291: seconds, no ratio of two rates)
  local side, share, budget = Value.SideFactor(o.now)
  r.side, r.share, r.budget = side, share, budget
  r.cost = r.ratio * (r.work + r.detour) * side
  r.need = min(OFFER.MARGIN, r.detour)
  r.net = r.worth - r.cost
  r.take = r.worth > 0 and r.net >= r.need
  if r.averse and r.detour > OFFER.ON_PATH then r.take, r.blocked = false, true end
  if OFFER.TAKE_ALL then r.take, r.blocked = true, nil end -- (a test switch: the mechanics behind an offer under test)
  if o.explain ~= false then r.text = Value.OfferText(r) end -- (explain = false: the caller words the one it keeps)
  return r
end

---------------------------------------------------------------- /dr why
Value.offers = {}
local OFFER_KINDS = { "gather", "skin", "fish", "chain" }
local OFFER_TAG = { gather = "node", skin = "skin", fish = "fish", chain = "made" } -- chain: new #29, DR.Chain

-- Keep the last decision of a kind (r: the offer taken, or the best declined one), at time now; r = nil forgets it
function Value.Noted(kind, r, now)
  if type(r) ~= "table" then Value.offers[kind] = nil return end
  Value.offers[kind] = { text = r.text, take = r.take and true or false, t = clock(now) }
end

-- /dr why's lines: each kind's last decision of the last SHOW_SEC seconds, then the side time against its budget
function Value.OfferLines(now)
  now = clock(now)
  local out = {}
  for _, k in ipairs(OFFER_KINDS) do
    local e = Value.offers[k]
    if e and now - e.t <= OFFER.SHOW_SEC then out[#out + 1] = OFFER_TAG[k] .. ": " .. e.text end
  end
  local share, spent, play = Value.SideShare(now)
  if spent > 0 then
    out[#out + 1] = format("side time: %d%% of the last %d min of play (budget %d%%)", floor(share * 100 + 0.5),
      floor(play / 60 + 0.5), floor(Value.SideBudget() * 100 + 0.5))
  end
  return out
end
