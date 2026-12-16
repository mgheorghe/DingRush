-- PlanSearch, part 1/4: the plan search (V6 C1; docs/DESIGN-V6.md 5.3): a beam over sequences of stage options, then LNS.
-- Scored on the expected value of the Model's error factors (PS.Moments) plus risk terms; nothing here calls the game.
-- Input problem P (from tools/atlas.py): docs/PLAN-PROBLEM.md. A plan: a list of {k="opt", o=i} and {k="grind", to=level}.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
DR = DR or {}

local PS = {}
local EMPTY = {}
DR.PlanSearch = PS

local floor, max, min, sqrt, exp, log, cos, pi = math.floor, math.max, math.min, math.sqrt, math.exp, math.log,
  math.cos, math.pi
local ipairs, pairs, type, tonumber, sort = ipairs, pairs, type, tonumber, table.sort

PS.K = {
  width = 48,          -- the beam: states kept a round
  stageQuestP = 0,     -- #616: the share of a dungeon stage's quest XP counted (0: the route takes none, gate 7 Dec)
  gray = 5,            -- #653: a stage's quest this many levels under you is grey, not counted (the router's K.GRAY)
  branch = 24,         -- children kept per state before the cut
  rounds = 400,        -- at most this many rounds
  lnsIter = 150,       -- large neighbourhood search: tries
  lnsMin = 2,          -- ... removing this many consecutive stages ...
  lnsMax = 5,          -- ... to this many
  lnsCand = 10,        -- ... and re-inserting by regret from at most this many candidates
  restCal = 0,         -- #479: searches again this many times with rest(L) priced by the plan in hand (0: one search)
  portfolio = 5,       -- #479: the plan's first this many dungeons, each banned in a beam (0: none; 14 Dec: 5, was 4)
  portfolioWidth = 1,  -- ... that beam's width as a share of width (#479 14 Dec: 1, was 0.5)
  portfolioLns = 1,    -- ... and each chosen banned result an LNS of this share of lnsIter (0: none)
  portfolioTop = 2,    -- ... chosen: the best this many by raw score (0: all; #813 15 Dec: 2, was 1)
  portfolioPlanRate = false, -- ... its rest(L) priced by the plan in hand (false: the reference rates, PS.Rates)
  portfolioKeep = true, -- ... round 2 keeps round 1's winning ban (two dungeons out at once; #813 15 Dec: on)
  portfolioNear = true, -- ... no winner: round 2 from round 1's best banned plan, its ban kept (#813)
  portfolioOwn = true, -- ... rest(L) priced from the options not banned, as a search without them (#813)
  portfolioQ = 0.6,    -- ... rest(L) at this rateQ quantile instead (0: as above; #813: finds the Orc plan 6.5 h faster)
  restQ = 0.6,         -- #479: one more search with rest(L) at this rateQ quantile, the better plan kept (0: none)
  restQ2 = 0,          -- ... and one more at this one (0: none)
  draws = 16,          -- the switching rule's paired draws of the factors (the score takes their moments, #266)
  seed = 82,           -- the draws' and the neighbourhood's random stream
  unver = 0.25,        -- #266: a stage's unverified seconds (x 1 - its option's ver) count this much more in the score
                       -- (on the gate, 4 Dec: 0.25 the best of unver 0.25 and 0.5)
  run = 7,             -- yards a second on foot (Model.K.RUN)
  mountF = 1.6,        -- mounted: x this ...
  mountLevel = 40,     -- ... from this level (the premise harness's rule)
  path = 1.35, -- a straight line x this is the walk (Router's pathFactor); the fallback of the network's leg (#625)
  hearthSec = 40,      -- the cast and the loading screen
  hearthCd = 3600,     -- its cooldown in played seconds
  bindSec = 30,        -- binding at an inn
  trainSec = 120,      -- a class-trainer stop (new #137): the talk and the short detour (ESTIMATE)
  bindFar = 2500,      -- a stage this far (yards) from the bind, or on another continent, binds at its inn
  topUp = 0.25,        -- a top-up grinds at most this much of a level to reach a stage's first level (#615: one value)
  capLevel = 40,       -- the canon's grind caps: at most capLo of a plan's time below capLevel ...
  capLo = 0.10,
  capHi = 0.20,        -- ... and capHi above it
  capPenalty = 3,      -- a grind second past its cap counts this many times in the score
  planRisk = true,     -- #587: a kill pays its expected deaths (Model p(death) x the spec's risk x deathSec), as the router prices them
  deathSec = 130,      -- ... a death's seconds: the router's deathCost (router/Core.lua DEFAULTS)
  late = 1,            -- a stage may be entered up to this many levels past its last level (its quests then grey)
  stuck = 1,           -- no stage open: the forced grind takes this many levels
  minNew = 3,          -- an option of fewer hand-ins only adds to the zone you are in (a new stay is at least this)
  legSec = 300,        -- the reference rate (PS.Rates): an option's XP over its seconds and a leg of this many
  rateQ = 0.75,        -- ... its quantile over the options open at a level
  -- new #126, the home continent first (with P.home): a race keeps to its own continent's zones to homeLevel
  homeLevel = 20,      -- below this level (the level you arrive at a stage with, before its top-up) ...
  homeSec = 14400,     -- ... each stage entered on another continent costs this in the score (not in the seconds).
                       -- #194, #140 sweep (3600-43200, all 56 pairs, the Atlas with Silverpine's chains): 14400
                       -- and up keep every non-Undead pair home below 20; 7200 sends 5 Horde pairs to Ashenvale at 15
  topUpHome = 2,       -- ... and a home option may be topped up this many levels (the bridge; else topUp) ...
  bridgeFrom = 4,      -- ... from this level on (#225: 4, so a start zone's gap at 5-6 is ground at home)
  firstLevel = 2,      -- #207 (with P.firstZone): below this level every stage is in the start zone
  startLevel = 10,     -- #225 (with P.firstZone): below this level a stage entered outside the start zone ...
  startSec = 7200,     -- ... costs this in the score (st.far, not in the seconds)
  raceCrowd = 1.5,     -- #481, the race (P.race, the re-time's from.race): kill and grind seconds x this from the first
                       -- hour, a launch's crowd in every camp (ESTIMATE; 1: off)
  grindLoop = 1,       -- #797: the grind's seconds x this (a tank spec more, SpecTraits.GrindLoop; 1: off)
  teachKill = 0.6,     -- #545: the share of the rest's seconds that are kills, for a missing ability's look-ahead
}
-- #545 (P.teach, tools/teach.py): kill and grind seconds x (1 + this) from the level a class quest teaches it until done
PS.TEACH = { pet = 0.35, voidwalker = 0.25, bearForm = 0.10, fireTotem = 0.08, poisons = 0.08, waterTotem = 0.05,
  airTotem = 0.04, earthTotem = 0.03, defStance = 0.02 }

-- the draws
-- A Park-Miller stream (the same numbers under Lua 5.1 and 5.5).
local function stream(seed)
  local s = floor(tonumber(seed) or 1) % 2147483646 + 1
  return function()
    s = (16807 * s) % 2147483647
    return s / 2147483647
  end
end
PS.Stream = stream

PS.KINDS = { "travel", "kill", "fixed", "grind" }
-- n draws of the kinds' multipliers exp(e_k z), z standard normal (Box-Muller) -> {{travel=, kill=, ...}, ...}
function PS.Draws(e, n, seed)
  local rnd = stream(seed)
  local out = {}
  for d = 1, n do
    local m = {}
    for _, k in ipairs(PS.KINDS) do
      local u1, u2 = max(1e-12, rnd()), rnd()
      local z = sqrt(-2 * log(u1)) * cos(2 * pi * u2)
      m[k] = exp((tonumber(e and e[k]) or 0.4) * z)
    end
    out[d] = m
  end
  return out
end

-- #266: the moments of the draws' multipliers in closed form, no seed: exp(e z) has the expected value exp(e^2 / 2)
-- and the variance (exp(e^2) - 1) exp(e^2) -> {w = {kind = expected value}, v = {kind = variance}}
function PS.Moments(e)
  local w, v = {}, {}
  for _, k in ipairs(PS.KINDS) do
    local s = tonumber(e and e[k]) or 0.4
    local a = exp(s * s)
    w[k], v[k] = sqrt(a), (a - 1) * a
  end
  return { w = w, v = v }
end

-- The mean and the spread of a plan's seconds, from its seconds by kind S: over moments M (PS.Moments: the expected
-- seconds, the spread of one factor a kind for the whole plan) or over draws D (PS.Draws).
local function stats(S, D)
  if D.w then
    local w, v = D.w, D.v
    local mean = S.travel * w.travel + S.kill * w.kill + S.fixed * w.fixed + S.grind * w.grind
    local var = S.travel * S.travel * v.travel + S.kill * S.kill * v.kill + S.fixed * S.fixed * v.fixed
      + S.grind * S.grind * v.grind
    return mean, sqrt(var)
  end
  local n, sum, sq = #D, 0, 0
  for d = 1, n do
    local m = D[d]
    local t = S.travel * m.travel + S.kill * m.kill + S.fixed * m.fixed + S.grind * m.grind
    sum, sq = sum + t, sq + t * t
  end
  local mean = sum / n
  return mean, sqrt(max(0, sq / n - mean * mean))
end
PS.Stats = stats

local M -- the moments of the problem in progress (#266: PS.Moments of P.e)
local function momentsOf(P)
  P._M = P._M or PS.Moments(P.e)
  return P._M
end
PS.MomentsOf = momentsOf

-- XP
PS.XP = { 400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600, 8800, 10100, 11400, 12900, 14400, 16000, 17700,
  19400, 21300, 23200, 25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300, 47400, 50800, 54500, 58600, 62800,
  67100, 71600, 76100, 80800, 85700, 90700, 95800, 101000, 106300, 111800, 117500, 123200, 129100, 135100, 141200,
  147500, 153900, 160400, 167100, 173900, 180800, 187900, 195000, 202300, 209800 }
local XP = PS.XP
-- level (with its fraction) after x more XP
local function addXP(L, x)
  while x > 0 and L < 60 do
    local l = floor(L)
    local need = (1 - (L - l)) * XP[l]
    if x >= need then
      x, L = x - need, l + 1
    else
      L, x = L + x / XP[l], 0
    end
  end
  return min(60, L)
end
PS.AddXP = addXP
-- the XP from level a to level b
local function xpBetween(a, b)
  local x, L = 0, a
  while L < b - 1e-9 and L < 60 do
    local l = floor(L)
    local upto = min(b, l + 1)
    x = x + (upto - L) * XP[l]
    L = upto
  end
  return x
end
PS.XPBetween = xpBetween

-- travel
local function dist(a, b)
  if not (a and b) or a[1] ~= b[1] then return nil end
  local dx, dy = a[2] - b[2], a[3] - b[3]
  return sqrt(dx * dx + dy * dy)
end
PS.Dist = dist

-- The leg from point a (anchors aa, flight masters af) to b (ba, bf) for state st -> seconds, and the seconds by mode
-- {foot, boat, fly, hearth}: the best of the straight line, anchor to anchor on foot and by boat (P.M / P.Mm), a flight
-- between known flight masters, and the Hearthstone when ready, from its bind.
local function leg(P, st, a, aa, af, b, ba, bf, noHearth)
  local K = PS.K
  local speed = K.run * (st.L >= K.mountLevel and K.mountF or PS.FootF(P.class, P.tree, st.L)) -- (#598)
  local path = K.path
  local best, foot, boat, fly = nil, 0, 0, 0
  local d = PS.NetLeg(P, st, a, b) -- (#625: the travel network; nil: the line, anchors and flights below)
  if d then best, foot, aa, af = d, d, nil, nil else d = dist(a, b) end
  if d and not best then best, foot = d * path / speed, d * path / speed end
  local M = st.L >= K.mountLevel and P.Mm or P.M
  local alv = P.alv -- new #113: an anchor that opens at a level (the dock of a way off Zephras Isle: its quests' level)
  if aa and ba and M then
    for _, x in ipairs(aa) do
      local row = M[x[1]]
      if row and alv and st.L < (alv[x[1]] or 0) then row = nil end
      if row then
        local wa = x[2] * path / speed
        for _, y in ipairs(ba) do
          local m = row[y[1]]
          if m and alv and st.L < (alv[y[1]] or 0) then m = nil end
          if m then
            local t = wa + m + y[2] * path / speed
            if not best or t < best then
              best, foot, boat, fly = t, wa + y[2] * path / speed, m, 0
            end
          end
        end
      end
    end
  end
  if af and bf and P.fly then
    local fz = st.fz
    local VIA = P.flyVia
    for _, x in ipairs(af) do
      local fa = P.fms[x[1]]
      if fa and fz[fa.zone] then
        local row = P.fly[x[1]]
        local vrow = VIA and VIA[x[1]]
        local wa = x[2] * path / speed
        for _, y in ipairs(bf) do
          local fb = P.fms[y[1]]
          local m = row and row[y[1]]
          -- #278: a faster flight through other flight masters, when their zones are played (known)
          local vs = vrow and fb and fz[fb.zone] and vrow[y[1]]
          if vs then
            for _, v in ipairs(vs) do
              if m and v[1] >= m then break end
              local ok = true
              for k = 2, #v do
                if not fz[v[k]] then ok = false break end
              end
              if ok then m = v[1] break end
            end
          end
          if m and fb and fz[fb.zone] then
            local wb = y[2] * path / speed
            local t = wa + m + wb
            if not best or t < best then best, foot, boat, fly = t, wa + wb, 0, m end
          end
        end
      end
    end
  end
  local hearth = 0
  if not noHearth and st.bind and st.t >= st.hAt then
    local inn = P.inns[st.bind]
    if inn then
      local t2, f2, b2, y2 = leg(P, st, inn.pt, inn.ea, inn.ef, b, ba, bf, true)
      if t2 and (not best or t2 + K.hearthSec < best) then
        best, foot, boat, fly, hearth = t2 + K.hearthSec, f2, b2, y2, K.hearthSec
      end
    end
  end
  if not best then return nil end
  return best, foot, boat, fly, hearth
end
PS.Leg = leg

-- prices
local Model
local function model() Model = Model or (DR.Model) return Model end

-- #215: the partner of a duo at your level L ({d, class} -> {level, class}).
function PS.MateAt(mate, L)
  return { level = max(1, min(60, floor(L) + floor(tonumber(mate.d) or 0))), class = mate.class }
end

-- #653: the XP of d's quests the route takes at level L: those of d.qx ({id, level, XP}) not grey; else d.quests
local function stageQuests(d, L)
  if not (L and type(d.qx) == "table") then return tonumber(d.quests) end
  local x, lo = 0, floor(L) - PS.K.gray
  for _, e in ipairs(d.qx) do
    if not (tonumber(e[2]) and e[2] > 0 and e[2] < lo) then x = x + (tonumber(e[3]) or 0) end
  end
  return x
end
-- #214: Model.Dungeon's st for a dungeon stage d: a party of 5, your role and wait (dg = {role, wait (minutes)}: the
-- game's, Plan.DungeonCtx; nil: a dps at Model.DUNGEON.WAIT, the Atlas build's), d.qsec (#187: the quests' talk, #214:
-- and the walk to their givers) on the travel term; the legs in and out are the plan's edges.
function PS.DungeonSt(dg, d, L)
  local key = d.key
  -- #614: the role the spec can queue as (a hybrid takes its fastest), the spec's per-item gear and quest rewards (dg.gearOf /
  -- dg.rewardsOf: the game's, lazy per dungeon; dg.gear / dg.rewards[key] or d.gear / d.rewards: a table the caller built);
  -- no list at all: Model.Dungeon's flat estimate
  local role = dg and dg.role or PS.SpecRole(dg and dg.class, dg and dg.spec)
  local gear = d.gear or dg and (dg.gearOf and dg.gearOf(key) or type(dg.gear) == "table" and dg.gear[key]) or nil
  local rew = d.rewards or dg and (dg.rewardsOf and dg.rewardsOf(key) or type(dg.rewards) == "table" and dg.rewards[key]) or nil
  return { party = 5, role = role, wait = dg and tonumber(dg.wait) or nil, gear = gear, rewards = rew, run = d.run,
    travel = PS.DungeonQsec(d, dg), back = 0, quests = (stageQuests(d, L) or 0) * PS.K.stageQuestP }
end
-- #478: the realm the price reads: dg's (Plan.DungeonCtx), else the setting; true PvP, nil Model.HOSTILE.PVP's
function PS.RealmPvP(dg)
  if dg then return dg.pvp or nil end
  return DR.PvPRealm and DR.PvPRealm() or nil
end
-- #478: d.qsec with its risk of the other side's land priced again here (Model.HostileRisk: the realm, --k)
function PS.DungeonQsec(d, dg)
  local q = tonumber(d.qsec) or 0
  local M = DR.Model
  if not (M and M.HostileRisk and (tonumber(d.trip) or d.cap)) then return q end
  return max(0, q - (tonumber(d.risk) or 0) + M.HostileRisk(d.trip, d.cap, tonumber(d.lo) or 1, d.plv, PS.RealmPvP(dg)))
end

-- #587: a death's seconds x the spec's risk multiplier (the router's c.risk x deathCost); nil with planRisk off
function PS.DeathRate(cls, tree)
  if not PS.K.planRisk then return nil end
  local ST = DR.SpecTraits
  return PS.K.deathSec * (ST and ST.RiskMul and ST.RiskMul(cls, tree) or 1)
end

-- An option's seconds by kind and XP at your level L (whole level), mounted or not; memoised on the option.
local function priceOpt(P, o, L)
  local Li = floor(L)
  if o.aoe then -- #562: a party AoE stage (PS.AoeStage, plan/SearchRepair.lua)
    local T, V = PS.AoeStage(o.aoe, Li, P.race, P.class, P.tree)
    return 0, 0, T or 0, V or 0, V or 0
  end
  local mounted = L >= PS.K.mountLevel
  local key = Li * 2 + (mounted and 1 or 0)
  local duo = P.duo
  local party = not duo and P.party and model().PartyOf(P.party) or 1 -- #469: a party of n at your level (Beta)
  -- (#215, #469: a duo's or a party's own memo; a dungeon run is priced the same with or without one)
  local risk = PS.K.planRisk and not duo and not o.dungeon -- #587: a solo or party kill pays its expected deaths
  local memo = o.dungeon and "_pm" or duo and "_pd" .. tostring(duo.d) .. tostring(duo.class)
    or (party > 1 and "_pdp" .. party or "_pm") .. (risk and "r" or "")
  if o.dungeon and (o._pmDg ~= P.dg or o._pmPv ~= PS.RealmPvP(P.dg)) then -- (#214: another role or wait; #478: realm)
    o._pm, o._pmDg, o._pmPv = nil, P.dg, PS.RealmPvP(P.dg)
  end
  o[memo] = o[memo] or {}
  local c = o[memo][key]
  local cf = (P.race and not o.dungeon) and PS.Crowd(P) or 1 -- #481: the memo holds the kills uncrowded
  if c then return c[1], c[2] * cf, c[3], c[4], c[5] end
  local M = model()
  if o.dungeon and M.Dungeon then
    -- new #105: a dungeon stage: one run priced by the one model (PS.DungeonSt): its seconds are its fixed part, its
    -- XP the kills' at the group's share and its quests'
    local T, V = M.Dungeon(Li, o.dungeon, PS.DungeonSt(P.dg, o.dungeon, Li))
    o[memo][key] = { 0, 0, T or 0, V or 0, V or 0 }
    return 0, 0, T or 0, V or 0, V or 0
  end
  local speed = PS.K.run * (mounted and PS.K.mountF or PS.FootF(P.class, P.tree, Li, true))
  local walk = (o.yd or 0) / speed
  local kill, kx, kx2 = 0, 0, 0
  local mate = duo and PS.MateAt(duo, Li)
  local me = mate and { { level = Li, class = P.class } }
  local rm = risk and PS.DeathRate(P.class, P.tree)
  for _, k in ipairs(o.k or NO_LIST) do
    local ml, e, n = k[1], k[2] == 1 or k[2] == true, k[3] or 0
    if mate then -- #215: the pair's kill, your share and the partner's
      local sf, x1 = M.DuoKill(Li, ml, e, P.class, mate)
      kill = kill + n * M.Loop(Li, ml, e, P.class) * sf
      kx = kx + n * x1
      kx2 = kx2 + n * (M.PartyXP(mate.level, ml, e, me))
    else -- #469: a party's kill and your share of its XP; solo: party 1
      local s1, pd, x1 = M.Loop(Li, ml, e, P.class, party > 1 and party or nil)
      kill, kx = kill + n * (s1 + (risk and (pd or 0) * rm or 0)), kx + n * (party > 1 and x1 or M.MobXP(Li, ml, e))
    end
  end
  local X = (o.xq or 0) + kx
  local X2 = (o.xq or 0) + kx2 -- (the partner takes the same quests: its XP at your quests' value)
  o[memo][key] = { walk, kill, o.fix or 0, X, X2 }
  return walk, kill * cf, o.fix or 0, X, X2
end
PS.PriceOpt = priceOpt

-- The grind from level a to b at camp c ({npc, ml, elite}) for the class: seconds, or nil when it gives no XP.
local function grindSec(P, a, b, c)
  local M = model()
  local sec, L = 0, a
  while L < b - 1e-9 and L < 60 do
    local l = floor(L)
    local upto = min(b, l + 1)
    local s1, _, x1 = M.Grind(l, c[2], c[3] == 1 or c[3] == true, P.class, not P.duo and P.party or 1) -- (#469)
    if P.duo and s1 then -- #215: the pair grinds together
      local sf, xd = M.DuoKill(l, c[2], c[3] == 1 or c[3] == true, P.class, PS.MateAt(P.duo, l))
      s1, x1 = s1 * sf, xd
    end
    if not (x1 and x1 > 0) then return nil end
    sec = sec + (upto - L) * XP[l] / x1 * s1
    L = upto
  end
  local ST = DR.SpecTraits
  sec = sec * (ST and ST.GrindLoop(P.class, P.tree) or 1) -- (#797)
  return P.race and sec * PS.Crowd(P) or sec -- (#481)
end
PS.GrindSec = grindSec

-- (PS.DuoLoss and PS.CampOf: plan/SearchCamp.lua, #799)

-- the state
local function newState(P)
  local s = P.start or {}
  local st = { L = tonumber(s.level) or 1, t = 0, pt = s.pt, zone = s.zone, ea = s.ea, ef = s.ef,
    S = { travel = 0, kill = 0, fixed = 0, grind = 0 }, gLo = 0, tLo = 0, gHi = 0, tHi = 0,
    up = {}, fz = {}, bind = s.bind, hAt = 0, n = 0, acts = {}, steps = {}, far = 0,
    tr = (tonumber(s.level) or 1) <= 1 and 0 or floor(tonumber(s.level)) } -- (tr: the level trained to, new #137)
  if s.zone then st.fz[s.zone] = true end
  for _, p in ipairs(s.done or NO_LIST) do st.up[p] = true end
  return st
end

local function copyState(st)
  local o = {}
  for k, v in pairs(st) do o[k] = v end
  o.S = { travel = st.S.travel, kill = st.S.kill, fixed = st.S.fixed, grind = st.S.grind }
  local up, fz = {}, {}
  for k in pairs(st.up) do up[k] = true end
  for k in pairs(st.fz) do fz[k] = true end
  o.up, o.fz = up, fz
  local acts, steps = {}, {}
  for i = 1, #st.acts do acts[i] = st.acts[i] end
  for i = 1, #st.steps do steps[i] = st.steps[i] end
  o.acts, o.steps = acts, steps
  return o
end
PS.CopyState = copyState

-- Seconds of kind k added at the state's level (the caps' clocks: below and above capLevel).
local function spend(st, k, sec)
  if sec <= 0 then return end
  st.S[k] = st.S[k] + sec
  st.t = st.t + sec
  if st.L < PS.K.capLevel then
    st.tLo = st.tLo + sec
    if k == "grind" then st.gLo = st.gLo + sec end
  else
    st.tHi = st.tHi + sec
    if k == "grind" then st.gHi = st.gHi + sec end
  end
end

-- #798: an option's first level: lo, or the reference class's gated one (lw, tools/atlas_problem.py gate_lo) when no
-- death prices the levels below it (planRisk off) or on a Hardcore realm. P (optional) keeps the realm's answer.
function PS.Lo(o, P)
  local lw = o.lw
  if not lw then return tonumber(o.lo) or 1 end
  local hc = P and P.hc
  if hc == nil then
    local Mv = DR.Moves
    hc = (Mv and Mv.Hardcore and Mv.Hardcore()) and true or false
    if P then P.hc = hc end
  end
  return (hc or not PS.K.planRisk) and lw or (tonumber(o.lo) or 1)
end
local planLo = PS.Lo

-- Can option o be played from state st? -> the level it is played at (after a top-up), or nil, why
local function openAt(P, st, o)
  if o.ban then return nil, "ban" end -- (#479: the portfolio's banned option)
  for _, p in ipairs(o.parts or NO_LIST) do if st.up[p] then return nil, "done" end end
  for _, p in ipairs(o.pre or NO_LIST) do if not st.up[p] then return nil, "pre" end end
  for _, g in ipairs(o.preAny or NO_LIST) do
    local any = false
    for _, p in ipairs(g) do if st.up[p] then any = true break end end
    if not any then return nil, "pre" end
  end
  if o.aoe and not (P.race or P.party) then return nil, "group" end -- (#562: a party's, the race's or the group's)
  local L = st.L
  if L > (o.hi or 60) + PS.K.late then return nil, "past" end
  -- a stay is three hand-ins or more (the canon's count, section 15): a smaller option only adds to the zone you are in
  if (o.n or 0) < PS.K.minNew and o.zone ~= st.zone and not PS.Mends(st, o) then return nil, "small" end
  -- #207: below firstLevel a stage is in the start zone (P.firstZone); none open there: the forced grind takes you up
  if P.firstZone and L < PS.K.firstLevel and o.zone ~= P.firstZone then return nil, "first" end
  local lo = planLo(o, P)
  if L < lo then
    local top = PS.K.topUp
    -- new #126: the bridge: below homeLevel a home option may be topped up topUpHome levels (grind the gap at home)
    if P.home and L < (P.homeLevel or PS.K.homeLevel) and L >= PS.K.bridgeFrom and o.en and (o.en[1] == P.home or o.en[1] == P.home2) then
      top = max(top, PS.K.topUpHome)
    end
    if lo - L > top + 1e-9 then return nil, "below" end
    return lo
  end
  return L
end
PS.OpenAt = openAt

-- #545: the kill-seconds factor of the abilities P.teach lists that st has not learned by level L (st.up["t:"..id])
local function lack(P, st, L)
  local f = 1
  for id, lv in pairs(P.teach or EMPTY) do
    if L >= lv and not st.up["t:" .. id] then f = f + (PS.TEACH[id] or 0) end
  end
  return f
end
PS.Lack = lack
-- #545: o teaches a priced ability st lacks (a class quest in a capital is worth the trip: no "small" cut)
function PS.Mends(st, o)
  for _, t in ipairs(o.teach or EMPTY) do if (PS.TEACH[t] or 0) > 0 and not st.up["t:" .. t] then return true end end
  return false
end

-- One action on a state (in place) -> true, or false when it cannot be played (the state is then unchanged).
local function play(P, st, a)
  local K = PS.K
  if a.k == "grind" then
    local L0 = st.L
    local to = min(60, a.to or (floor(L0) + 1))
    if to <= L0 + 1e-9 then return false end
    local c, z = PS.CampOf(P, st.zone, L0), st.zone
    -- #593: no camp at your level: no free grind; a forced one (or none open, a.away) goes to PS.CampAway's zone
    local move, far = 0, nil
    if not c and (a.forced or a.away) then
      c, z = PS.CampAway(P, st, L0, to) -- (#602: by seconds, the walk included)
      -- #611: the move is the leg to the camp's spot (c[4], its anchors c[5], flight masters c[6]), no flat price
      if z ~= st.zone then move, far = PS.CampLeg(P, st, c) end
    end
    local g = c and grindSec(P, L0, to, c)
    if not g then return false end
    g = g * lack(P, st, L0)
    spend(st, "travel", move)
    local zl, L1 = PS.ZqPlay(P, st, z, L0, to, not a.tail and c, g) -- (#799: a quest line first; none in the tail)
    if zl then g = L1 < to - 1e-9 and grindSec(P, L1, to, c) * lack(P, st, L1) or 0 end
    spend(st, "grind", g)
    st.L = max(to, L1)
    if z ~= st.zone then
      st.zone = z
      st.fz[z] = true
      if c[4] then st.pt, st.ea, st.ef = c[4], c[5] or EMPTY, c[6] or EMPTY end -- (#611: you stand at the camp)
    end
    st.steps[#st.steps + 1] = { k = "grind", at = L0, to = st.L, grind = g, camp = c[1], zone = z,
      forced = a.forced, tail = a.tail, t = st.t, ml = c[2], ce = (c[3] == 1 or c[3] == true) and 1 or 0,
      mv = move > 0 and move or nil, unpriced = far, zl = zl }
    st.acts[#st.acts + 1] = a
    st.n = st.n + 1
    return true
  end
  if a.k ~= "opt" then return false end
  local n0 = #st.steps
  local o = P.opts[a.o]
  local at = openAt(P, st, o)
  if not at then return false end
  local sec, foot, boat, fly, hearth = leg(P, st, st.pt, st.ea, st.ef, o.en, o.ea, o.ef)
  if not sec then return false end
  local L0 = st.L
  local step = { k = "opt", o = a.o, at = L0, zone = o.zone }
  local top
  if at > L0 + 1e-9 then
    -- (#593: the zone you are in, else the stage's, else PS.CampAway's, a detour)
    local tz = st.zone or o.zone
    local c = PS.CampOf(P, tz, L0)
    if not c and tz ~= o.zone then tz, c = o.zone, PS.CampOf(P, o.zone, L0) end
    if not c then
      c, tz = PS.CampAway(P, st, L0, at, o) -- (#602: the walk there and on to the stage included)
      if tz ~= st.zone and tz ~= o.zone then
        -- #611: the detour by its legs: here to the camp, the camp to the stage, less the way straight there
        local l1, u1 = PS.CampLeg(P, st, c)
        local l2 = c[4] and leg(P, st, c[4], c[5], c[6], o.en, o.ea, o.ef)
        local mv = (u1 or not l2) and 0 or max(0, l1 + l2 - sec)
        sec, step.mv, step.unpriced = sec + mv, mv > 0 and mv or nil, (u1 or not l2) or nil
      end
    end
    local g = c and grindSec(P, L0, at, c)
    if not g then return false end
    top = { g, c[1], at, c[2], (c[3] == 1 or c[3] == true) and 1 or 0, tz }
  end
  -- new #126: a stage entered below homeLevel off the home continent: homeSec in the score only (st.far), per stage
  -- (#241: P.homeLevel, a race's own, over K.homeLevel)
  if P.home and L0 < (P.homeLevel or K.homeLevel) and o.en and o.en[1] ~= P.home and o.en[1] ~= P.home2 then
    st.far = (st.far or 0) + K.homeSec
    step.far = true
  end
  -- #225: below startLevel a stage outside the start zone: startSec in the score only (st.far), per stage
  if P.firstZone and L0 < K.startLevel and o.zone ~= P.firstZone then
    st.far = (st.far or 0) + K.startSec
    step.away = true
  end
  -- #611: a change of zone costs its leg and nothing else
  -- new #137: a spell level reached since the last stop: one trainer stop before this stage (train_stops places it)
  if P.trainLv then
    for _, lv in ipairs(P.trainLv) do
      if lv > st.tr and lv <= L0 + 1e-9 then
        spend(st, "fixed", K.trainSec)
        step.tr = true
        st.tr = floor(L0)
        break
      end
    end
  end
  spend(st, "travel", sec)
  step.travel, step.foot, step.boat, step.fly, step.hearth = sec, foot, boat, fly, hearth
  step.mt = L0 >= K.mountLevel or nil -- (new #83: the leg was walked mounted)
  if hearth > 0 then st.hAt = st.t + K.hearthCd end
  if top then
    top[1] = top[1] * lack(P, st, L0)
    spend(st, "grind", top[1])
    st.L = top[3]
    step.top, step.topCamp, step.topTo, step.topMl, step.topE, step.topZone = top[1], top[2], top[3], top[4], top[5],
      top[6]
  end
  local walk, kill, fix, X, X2 = priceOpt(P, o, st.L)
  kill = kill * lack(P, st, st.L)
  spend(st, "travel", walk)
  spend(st, "kill", kill)
  spend(st, "fixed", fix)
  local ver = tonumber(o.ver) or 1 -- #266: the option's verified share (tools/atlas.py); its other seconds are estimates
  if ver < 1 then st.uv = (st.uv or 0) + (walk + kill + fix) * (1 - ver) end
  local X1 = PS.StayXP(P, st, o, X, step, L0) -- #592, #658: late quests, crumbs, the stay left
  X, X2 = X1, X2 + X1 - X -- (the partner hands in the same quests)
  if P.duo then -- #215: what the stage costs the partner over its worth (Duo.Plan's drop rule, in the score)
    local loss = PS.DuoLoss(P, st.L, walk + kill + fix, X2)
    if loss > 0 then st.duo, step.duo = (st.duo or 0) + loss, loss end
  end
  step.enter, step.walk, step.kill, step.fix, step.xp = st.L, walk, kill, fix, X
  st.L = addXP(st.L, X)
  step.to = st.L
  for _, p in ipairs(o.parts or NO_LIST) do st.up[p] = true end
  for _, t in ipairs(o.teach or NO_LIST) do st.up["t:" .. t] = true end -- (#545: learned from this stage on)
  st.fz[o.zone] = true
  st.pt, st.zone, st.ea, st.ef = o.ex, o.zone, o.xa, o.xf
  local inn = P.innOf and P.innOf[o.zone]
  if inn and inn ~= st.bind then
    local b = st.bind and P.inns[st.bind]
    local dd = b and dist(b.pt, o.en)
    if not b or not dd or dd > K.bindFar then
      st.bind = inn
      spend(st, "fixed", K.bindSec)
      step.bind = inn
    end
  end
  step.t = st.t
  st.steps[n0 + 1] = step
  st.acts[#st.acts + 1] = a
  st.n = st.n + 1
  return true
end
PS.Play = play

-- the score
-- The seconds still to 60 from level L, at the reference rate of each level (P.rate[l], XP a second): the beam's
-- estimate of the rest, so states at different levels compare.
local function rest(P, L)
  local sec, l = 0, L
  while l < 60 - 1e-9 do
    local b = floor(l)
    local upto = min(60, b + 1)
    sec = sec + (upto - l) * XP[b] / max(0.01, P.rate[b] or 1)
    l = upto
  end
  return sec
end
PS.Rest = rest

-- The reference rate of each level (XP a second) when the problem has none: the PS.K.rateQ quantile of the options
-- open at the level (their quest and kill XP over their seconds and a PS.K.legSec leg), at least the grind rate on a
-- mob a level below you.
function PS.Rates(P)
  local M = model()
  local by = {}
  for l = 1, 59 do by[l] = {} end
  for _, o in ipairs(P.opts) do
    for l = max(1, floor(planLo(o, P))), o.ban and 0 or min(59, floor(o.hi or 59)) do -- (#813: a banned one is out)
      local w, kl, fx, X = priceOpt(P, o, l)
      by[l][#by[l] + 1] = X / max(1, w + kl + fx + PS.K.legSec)
    end
  end
  local rate = {}
  for l = 1, 59 do
    local s1, _, x1 = M.Grind(l, max(1, l - 1), false, P.class, 1)
    local g = (x1 and x1 > 0) and x1 / s1 or 0.01
    local xs = by[l]
    sort(xs)
    local r = #xs > 0 and xs[max(1, min(#xs, floor(PS.K.rateQ * #xs + 0.5)))] or g
    rate[l] = max(r, g)
  end
  return rate
end

local function penalty(st)
  local K = PS.K
  local over = max(0, st.gLo - K.capLo * max(st.tLo, 3600)) + max(0, st.gHi - K.capHi * max(st.tHi, 3600))
  return over * K.capPenalty
end

-- #266: the expected seconds (no seed), K.unver x the unverified seconds
local function score(P, st)
  local K = PS.K
  local mean = stats(st.S, M)
  local short = 0
  if st.L < (P.goal or 60) - 1e-6 and st.done then short = 2 * rest(P, st.L) end -- (a plan that cannot reach the goal)
  for id, lv in pairs(P.teach or EMPTY) do -- #545: an ability still missing costs its share of the rest's kills
    if st.L < (P.goal or 60) - 1e-6 and not st.up["t:" .. id] then short = short + (PS.TEACH[id] or 0) * K.teachKill * rest(P, max(st.L, lv)) end
  end
  return mean + penalty(st) + short + (st.far or 0) -- (new #126: the home preference)
    + (st.duo or 0) -- (#215: the partner's loss)
    + K.unver * (st.uv or 0)
end

local function finish(P, st)
  -- the plan is done at the goal; short of it, grind to it at the last stage's camp (forced, counted)
  local guard = 0
  while st.L < (P.goal or 60) - 1e-9 and guard < 80 do
    guard = guard + 1
    if not play(P, st, { k = "grind", to = min(P.goal or 60, floor(st.L) + 1), forced = true, tail = true }) then break end
  end
  st.done = true
  return st
end

-- the beam
-- The candidate options by level (P._by, built once): from topUp below an option's first level to late past its last.
local function index(P)
  if P._by then return P._by end
  local by = {}
  for l = 1, 60 do by[l] = {} end
  for i, o in ipairs(P.opts) do
    local lo = planLo(o, P)
    local a = max(1, floor(lo - PS.K.topUp))
    -- new #126: a home option the bridge can reach (below homeLevel, from bridgeFrom) is a candidate topUpHome levels
    -- early; only those, so the LNS pool holds no option that cannot open
    if P.home and o.en and (o.en[1] == P.home or o.en[1] == P.home2) and lo - PS.K.topUpHome < (P.homeLevel or PS.K.homeLevel) then
      a = min(a, max(1, floor(PS.K.bridgeFrom), floor(lo - PS.K.topUpHome)))
    end
    local b = min(60, floor((o.hi or 60) + PS.K.late))
    for l = a, b do by[l][#by[l] + 1] = i end
  end
  P._by = by
  return by
end

local function pause(P) if P.pause then P.pause() end end

local function beam(P)
  local K = PS.K
  local by = index(P)
  local front = { newState(P) }
  local finals = {}
  local info = { rounds = 0, evaluated = 0 }
  for round = 1, K.rounds do
    info.rounds = round
    local kids = {}
    for _, st in ipairs(front) do
      local mine = {}
      local l = max(1, min(60, floor(st.L)))
      for _, i in ipairs(by[l]) do
        local o = P.opts[i]
        if openAt(P, st, o) then
          local c = copyState(st)
          if play(P, c, { k = "opt", o = i }) then
            info.evaluated = info.evaluated + 1
            c.f = score(P, c) + rest(P, c.L)
            mine[#mine + 1] = c
          end
        end
      end
      if #mine == 0 then -- #615: grinding is never a stage of its own; only the forced grind, no stage open
        local c = copyState(st)
        if play(P, c, { k = "grind", to = min(60, floor(st.L) + K.stuck),
          forced = true, away = true }) then -- (#593: no stage open here: PS.CampAway's zone)
          c.f = score(P, c) + rest(P, c.L)
          mine[#mine + 1] = c
        end
      end
      sort(mine, function(a, b) return a.f < b.f end)
      for j = 1, min(K.branch, #mine) do kids[#kids + 1] = mine[j] end
      pause(P)
    end
    if #kids == 0 then break end
    -- merge on the key (level, place, bind, mounted), keep the best
    sort(kids, function(a, b) return a.f < b.f end)
    local seen, nf = {}, {}
    for _, c in ipairs(kids) do
      if c.L >= (P.goal or 60) - 1e-9 then
        c.f = score(P, c)
        finals[#finals + 1] = c
      else
        local key = tostring(c.zone) .. ":" .. floor(c.L * 20) .. ":" .. tostring(c.bind) .. ":"
          .. (c.L >= K.mountLevel and 1 or 0)
        if not seen[key] then
          seen[key] = true
          nf[#nf + 1] = c
          if #nf >= K.width then break end
        end
      end
    end
    front = nf
    if #front == 0 then break end
  end
  for _, st in ipairs(front) do
    finish(P, st)
    st.f = score(P, st)
    finals[#finals + 1] = st
  end
  sort(finals, function(a, b) return a.f < b.f end)
  local best = finals[1]
  info.beam = best and best.f or nil
  return best, info
end

-- A plan's actions played from the start (or a copy of st0) -> the end state (level, place, parts done, zones seen,
-- bind, Hearthstone cooldown, steps, seconds by kind), the goal reached by the forced grind when short; an action
-- that cannot be played (window passed, parts done) is dropped.
function PS.Replay(P, acts, st0)
  M = momentsOf(P)
  P.rate = P.rate or PS.Rates(P)
  local st = st0 and copyState(st0) or newState(P)
  for _, a in ipairs(acts) do
    if not a.tail then play(P, st, a) end
  end
  finish(P, st)
  st.f = score(P, st)
  return st
end

local function sub(acts, a, b)
  local o = {}
  for j = a, b do if acts[j] then o[#o + 1] = acts[j] end end
  return o
end

-- the tail table
PS.TAIL = { -0.2, -0.1, 0, 0.1, 0.2 }
-- For each milestone (the start of stage i), the mean seconds to the goal when you arrive with the plan's XP and with
-- 20 % and 10 % of a level less and more, the rest replayed under the same rules -> {[i] = {five seconds}}. A bridged
-- home stage is dropped at -0.2 and -0.1 when its top-up passes topUpHome there (the game's PS.Retime: never dropped).
function PS.Tail(P, acts)
  M = momentsOf(P)
  local list = {}
  for _, a in ipairs(acts) do if not a.tail then list[#list + 1] = a end end
  local out = {}
  local st = newState(P)
  for i = 1, #list do
    local row = {}
    local base = st.L
    for j, d in ipairs(PS.TAIL) do
      local s = copyState(st)
      s.L = max(1, min(60, base + d))
      s.S = { travel = 0, kill = 0, fixed = 0, grind = 0 }
      s.t, s.gLo, s.tLo, s.gHi, s.tHi = 0, 0, 0, 0, 0
      s.hAt = st.hAt - st.t
      s.acts, s.steps = {}, {}
      local r = PS.Replay(P, sub(list, i, #list), s)
      row[j] = floor(stats(r.S, M) + 0.5)
    end
    out[i] = row
    play(P, st, list[i])
    pause(P)
  end
  return out
end

-- The bid and the ask for XP at milestone i of a tail table (DESIGN-V6 4): seconds an XP, what 10 % of a level more
-- saves and what 10 % less costs; L the level at the milestone.
function PS.BidAsk(row, L)
  local d = 0.1 * (XP[max(1, min(59, floor(L)))] or 1)
  return (row[3] - row[4]) / d, (row[2] - row[3]) / d
end

-- #153: the locals the later parts use (PS._)
PS._ = {}
PS._.stats, PS._.XP, PS._.addXP, PS._.xpBetween, PS._.model = stats, XP, addXP, xpBetween, model
PS._.spend = spend
PS._.newState, PS._.score, PS._.index, PS._.beam, PS._.sub = newState, score, index, beam, sub
PS._.prep = function(P) M = momentsOf(P); P.rate = P.rate or PS.Rates(P) end
