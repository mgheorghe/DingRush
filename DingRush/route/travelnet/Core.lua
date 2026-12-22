-- DingRush travel network: seconds and path from any point to any other (DR.TravelNet.Seconds / Path), which the
-- Router's COST.Travel prices every leg with. Data: TravelData.lua (tools/travelnet.py) plus the GPL plugins' boats.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local TN = { stats = { queries = 0, hits = 0, builds = 0, rows = 0, pruned = 0 } }
DR.TravelNet = TN
local S = {} -- state and locals shared with the later parts
TN._ = S

local floor, min, max, huge = math.floor, math.min, math.max, math.huge
local pairs, ipairs, type, tonumber, format = pairs, ipairs, type, tonumber, string.format
local tinsert = table.insert

-- defaults when the router's COST is missing (tests); the router's numbers win
local MK = DR.Model.K
local DEF = { RUN = MK.RUN, PATH_NEAR = MK.PATH_NEAR, PATH_FAR = MK.PATH, PATH_YD = MK.PATH_YD, MOUNT_YD = 150 }
-- K: flight prior defaults (FLY_*), LAND_YD (a landing farther than this was cut short), FLY_KEEP (running-mean
-- weight), HEARTH_*, boat prior (BOAT_*), DERIVED_PEN (s a zero-confidence border adds), RES (cache cells per
-- percent), BORDER_YD, ROAD_MIN_YD (shorter walks are straight), PLAN_ROADS / PLAN_QUEUE (A* budget per live plan)
local K = { FLY_TAKE = 5, FLY_OVER = 10, FLY_SPEED = 32, FLY_CURVE = 1.15, LAND_YD = 150, FLY_MAX = 1800,
  FLY_KEEP = 9, AT_NODE_SEC = 600, HEARTH_CAST = 10, HEARTH_GAIN = 60, BOAT_SPEED = 16,
  NEAR_YD = 600, CACHE_MAX = 4000, SIG_SEC = 10,
  RES = 2, BORDER_YD = 60, DERIVED_PEN = 40, ROAD_MIN_YD = 150, PLAN_ROADS = 300, PLAN_QUEUE = 100 }
TN.K, TN.DEF = K, DEF
TN.flyVer = 0 -- bumped when a flight time or a hop chain is learned: the graph is built again
local SAYS = { boat = "boat", zeppelin = "zeppelin", tram = "Deeprun Tram", portal = "portal", flight = "flight",
  hearth = "Hearthstone", trick = "trick" }

S.G = nil -- the graph: nodes, byKey, adj, rows; nil until the first query (and after a change)
S.cache, S.nCache = {}, 0
S.rcache, S.nR = {}, 0 -- TN.Rides answers, the same cells
local sigAt, sigLast = -1e9, nil
S.sigNow = nil

local function now() return (GetTime and GetTime()) or 0 end
local function PD(a, b) return DR.Nav and DR.Nav.PointDistance and DR.Nav.PointDistance(a, b) or nil end
local function cost()
  local R = DR.Replan
  return (R and type(R.COST) == "table") and R.COST or DEF
end
-- the live plan's context (the Router's Replan.InPlan: its faction, its memo), nil outside a plan
local function inPlan()
  if S.over then return nil end -- (#625: an imagined state, TN.LegSeconds, is in no live plan)
  local R = DR.Replan
  return R and R.InPlan and R.InPlan() or nil
end
local function side()
  if S.over then return S.over.side end
  local p = inPlan()
  if p and p.side then return p.side end
  local f = UnitFactionGroup and UnitFactionGroup("player")
  return f == "Horde" and "H" or "A"
end

-- your speed over d straight yards: your mount's past MOUNT_YD once you were seen riding, else the run speed
-- #611: on foot, the player's own speed modifier (Ghost Wolf, Cheetah, Travel Form) on the one base run speed
local function footRun(C)
  local SM = DR.SpeedMod
  if S.over then return (C.RUN or DEF.RUN) * (S.over.speedF or 1) end
  return (C.RUN or DEF.RUN) * ((SM and SM.Own and SM.Own()) or 1)
end
local function runOf(d)
  local C = cost()
  local mt = C.mount
  if S.over then mt = S.over.mount end
  return (mt and d > (C.MOUNT_YD or DEF.MOUNT_YD)) and mt or footRun(C)
end
-- the path factor of a walk in one go of d straight yards: PATH_NEAR inside a camp, growing to PATH_FAR by PATH_YD
local function ramp(d)
  local C = cost()
  local near, far, yd = C.PATH_NEAR or DEF.PATH_NEAR, C.PATH_FAR or DEF.PATH_FAR, C.PATH_YD or DEF.PATH_YD
  return near + (far - near) * min(1, d / yd)
end
TN.PathFactor = ramp
local function farF() local C = cost() return C.PATH_FAR or DEF.PATH_FAR end
-- seconds to walk (or ride your mount) d yards in a straight line: the router's COST.Travel formula
local function walkSec(d)
  return d * ramp(d) / runOf(d)
end
TN.WalkSec = walkSec
-- a walking leg of the graph's candidates: linear in the yards (the far path factor), so splitting a walk never pays
local function legSec(d)
  return d * farF() / runOf(d)
end

-- DR.Roads.Walk's factor and how for the walk a -> b. A live plan runs at most K.PLAN_ROADS new A* (p.roadLeft); past
-- that a pair is priced straight (skipN counts them) and kept out of the shared caches. With a pause the A* yields (no
-- pcall: 5.1 can't yield across one). "miss" / "last": a walk not worked out yet answers straight / the last factor.
S.skipped, S.building, S.skipN = false, nil, 0
local function here() return coroutine.running() or "main" end
local function inBuild() return S.building ~= nil and S.building == here() end
function TN.SkipN() return S.skipN end
local function roadFactor(a, b)
  local R = DR.Roads
  if not (R and R.Walk) then return nil end
  local p = (not inBuild()) and inPlan() or nil
  local peek = p and (p.roadLeft or K.PLAN_ROADS) <= 0
  local RP = p and DR.Replan
  local pause = RP and RP.DeepPauseFn and RP.DeepPauseFn() or nil
  local J = R.JOB
  if not pause and J and J.Inside() then pause = J.pause end
  local ok, f, how, ran
  if pause then
    ok, f, how, ran = true, R.Walk(a, b, peek, pause)
  else
    ok, f, how, ran = pcall(R.Walk, a, b, peek)
  end
  if p and ok and ran then p.roadLeft = (p.roadLeft or K.PLAN_ROADS) - 1 end
  if ok and how == "miss" then
    S.skipped, S.skipN = true, S.skipN + 1
    -- past the budget the walk goes to the roads job (not counted): the next plan finds it priced
    if peek and (p.roadQ or 0) < K.PLAN_QUEUE and R.QueueWalk and R.QueueWalk(a, b) then p.roadQ = (p.roadQ or 0) + 1 end
    return nil
  end
  if ok and how == "last" then
    S.skipped, S.skipN = true, S.skipN + 1
    if tonumber(f) then return tonumber(f), "road" end
    return nil
  end
  if ok and tonumber(f) and (how == "road" or how == "naowh" or how == "terrain") then return tonumber(f), how end
  return nil
end
-- the yards walked over d straight yards at the straight factor sf, given Roads.Walk's factor f and how: Journeys'
-- walk and the walk grid's (#670) as they are, a road where it is cheaper, else the straight line -> yd, how
local function priced(d, sf, f, how)
  if how == "naowh" or how == "terrain" then return d * f, how end
  if how == "road" and f < sf then return d * f, "road" end
  return d * sf, "straight"
end
-- #700: is p in the lift area r ({ key, uiMap, x, y, radius x %, radius y %, s }: an ellipse in the map's percent)?
local function onArea(r, p)
  if p.map ~= r[2] or not p.x or not p.y then return false end
  local dx, dy = (p.x - r[3]) / r[5], (p.y - r[4]) / r[6]
  return dx * dx + dy * dy <= 1
end
-- #697: the seconds a walk a -> b pays for lifts: a capital's (TravelData lifts: mean wait + ride) when one end is on
-- its map and the other is not; #700 a lift area's (liftAreas: Freewind Post's mesa) when one end is in it; #726 a
-- lift border's (liftPairs: the Great Lift) when the ends are on its two maps (the graph's border pays it as extra s)
local function liftOf(a, b)
  local D = DR.TRAVEL_DATA
  if not D then return 0 end
  local am, bm, s = a.map, b.map, 0
  local L = D.lifts
  if L and am ~= bm then
    local la, lb = L[am], L[bm]
    s = (la and la[1] or 0) + (lb and lb[1] or 0)
  end
  local P = am ~= bm and D.liftPairs
  if P then
    for i = 1, #P do
      local r = P[i]
      if (am == r[2] and bm == r[3]) or (am == r[3] and bm == r[2]) then s = s + r[4] end
    end
  end
  local A = D.liftAreas
  if A then
    for i = 1, #A do
      local r = A[i]
      if (am == r[2] or bm == r[2]) and onArea(r, a) ~= onArea(r, b) then s = s + r[7] end
    end
  end
  return s
end
TN.LiftSec = liftOf
-- the walk a -> b (d: straight yards, PD) at the straight factor sf -> yd walked, seconds, how: Journeys' walk when it
-- has the leg, else the road path where cheaper than straight at sf, else straight; under K.ROAD_MIN_YD stays straight.
local function walkOf(a, b, d, sf)
  local f, how
  if d >= K.ROAD_MIN_YD then f, how = roadFactor(a, b) end
  local yd, h = priced(d, sf, f, how)
  return yd, yd / runOf(d) + liftOf(a, b), h
end
-- #669: a live walk a -> b over the walk grid (DR.Walk.Live): yd walked, seconds, "terrain"; nil without the grid, in
-- an imagined state or a plan (the router's walks stay on walkOf until #670 prices them)
local function terrainOf(a, b, d)
  local W = DR.Walk
  if S.over or not (W and W.Live and W.Has and W.Has()) or inPlan() then return nil end
  local yd, _, pending = W.Live(a, b)
  if pending then S.skipped, S.skipN = true, S.skipN + 1 end -- (asked again once the roads job lands the field)
  if not yd then return nil end
  return yd, W.Sec(yd, runOf(d)) + liftOf(a, b), "terrain"
end
-- The walk on foot from a to b in one go ({map, x, y}): seconds, yards, how ("terrain", "straight", "road", "naowh");
-- nil if unplaced. The walk grid first (#669); without it Journeys, a road or the straight line at the path factor.
function TN.Walk(a, b)
  local d = PD(a, b)
  if not d then return nil end
  local yd, sec, how = terrainOf(a, b, d)
  if not yd then yd, sec, how = walkOf(a, b, d, ramp(d)) end
  return sec, yd, how
end

-- the walking area of a point: a region (Rut'theran Village, Dalaran's platform: no walking out), the zone a capital
-- is in (data.parent), else its map
local function keyOf(D, map, x, y)
  for _, r in ipairs(D.regions or NO_LIST) do
    if map == r[2] and x >= r[3] and x <= r[5] and y >= r[4] and y <= r[6] then return r[1] end
  end
  return (D.parent and D.parent[map]) or map
end

-- the taxi nodes this character knows (DingRushDB.taxi[key][name].state 0 or 1), by name and by town
local function known()
  local O = S.over
  if O then return O.byName, O.byTown, O.n end
  local t = type(DingRushDB) == "table" and DingRushDB.taxi or nil
  local mine = type(t) == "table" and DR.CharKey and t[DR.CharKey()] or nil
  local byName, byTown, n = {}, {}, 0
  for name, v in pairs(type(mine) == "table" and mine or NO_LIST) do
    if type(name) == "string" and type(v) == "table" and (v.state == 0 or v.state == 1) then
      byName[name] = true
      byTown[(name:match("^([^,]+)") or name)] = true
      n = n + 1
    end
  end
  return byName, byTown, n
end

-- what the graph depends on, as one string: your faction and speeds at every query, the taxi nodes you know
-- at most every K.SIG_SEC (TN.Reset reads them again at once)
local function signature()
  if S.over then return S.over.key end
  local t = now()
  if not S.sigNow or t - sigAt >= K.SIG_SEC or t < sigAt then
    local names = {}
    local mine = type(DingRushDB) == "table" and type(DingRushDB.taxi) == "table" and DR.CharKey
      and DingRushDB.taxi[DR.CharKey()] or nil
    if type(mine) == "table" then
      for name, v in pairs(mine) do
        if type(name) == "string" and type(v) == "table" and (v.state == 0 or v.state == 1) then names[#names + 1] = name end
      end
      table.sort(names)
    end
    S.sigNow, sigAt = table.concat(names, ";"), t
  end
  local C = cost()
  -- (the string made again only when one of its parts moved: a frame's query asks for it every time)
  local sd, mt, run, pf, fv = side(), C.mount, footRun(C), C.PATH_FAR, TN.flyVer
  local tk = TN.TrickSig and TN.TrickSig() or "" -- (#486: a verified warp's price: level, the deathwarp setting)
  local L = sigLast
  if L and L[1] == sd and L[2] == mt and L[3] == run and L[4] == pf and L[5] == S.sigNow and L[6] == fv and L[8] == tk then
    return L[7]
  end
  local sg = format("%s|%s|%s|%s|%s|%d", sd, tostring(mt), tostring(run), tostring(pf), S.sigNow, fv)
  if tk ~= "" then sg = sg .. "|" .. tk end
  sigLast = { sd, mt, run, pf, S.sigNow, fv, sg, tk }
  return sg
end
TN.Signature = signature -- (new #121: the zone swap keys its leg cache on it)

-- #169: flight times: measured on landing (TookTaxi to PLAYER_CONTROL_GAINED, an account-wide running mean; tools/
-- travelnet.py puts every character's into TravelData), else the prior. Naowh's data is not read (all rights reserved).
-- DingRushDB.flights = { t = { ["From>To"] = { s, n, at } }, r = { ["From>To"] = "A;B;C" } }
local function flyDB(create)
  if type(DingRushDB) ~= "table" then return nil end
  local f = DingRushDB.flights
  if type(f) ~= "table" then
    if not create then return nil end
    f = {}
    DingRushDB.flights = f
  end
  if create then
    if type(f.t) ~= "table" then f.t = {} end
    if type(f.r) ~= "table" then f.r = {} end
  end
  return f
end

local function flyK(k)
  local D = DR.TRAVEL_DATA
  local f = type(D) == "table" and type(D.fly) == "table" and D.fly or nil
  return (f and tonumber(f[k])) or K["FLY_" .. k:upper()]
end

-- TRAVEL_DATA's measured flights and hop chains by "From>To", made again when the data table changes
local dIdx, dMeas, dRoutes
local function dataIndex()
  local D = DR.TRAVEL_DATA
  if dIdx ~= D then
    dMeas, dRoutes, dIdx = {}, {}, D
    if type(D) == "table" then
      for _, f in ipairs(type(D.flights) == "table" and D.flights or NO_LIST) do
        if type(f[1]) == "string" and type(f[2]) == "string" and tonumber(f[3]) then
          dMeas[f[1] .. ">" .. f[2]] = { s = tonumber(f[3]), n = tonumber(f[4]) or 1 }
        end
      end
      for _, r in ipairs(type(D.routes) == "table" and D.routes or NO_LIST) do
        if type(r[1]) == "string" and type(r[2]) == "string" and type(r[3]) == "string" then
          dRoutes[r[1] .. ">" .. r[2]] = r[3]
        end
      end
    end
  end
  return dMeas, dRoutes
end

-- the via points of the hop an -> bn (node names), in flying order, or nil: where a flight bends far off the
-- straight line (Menethil Harbor - Ironforge by the Dun Algaz pass)
local function viaOf(an, bn)
  local D = DR.TRAVEL_DATA
  local f = type(D) == "table" and type(D.fly) == "table" and D.fly or nil
  for _, v in ipairs(f and type(f.via) == "table" and f.via or NO_LIST) do
    local rev = (v[1] == bn and v[2] == an)
    if (v[1] == an and v[2] == bn) or rev then
      local pts = {}
      for i = 3, #v do
        local p = v[i]
        if type(p) == "table" then pts[#pts + 1] = { map = p[1], x = p[2], y = p[3] } end
      end
      if rev then
        local r = {}
        for i = #pts, 1, -1 do r[#r + 1] = pts[i] end
        pts = r
      end
      return pts
    end
  end
  return nil
end

-- Yards of one hop's flight path from a to b ({map, x, y}; node names an, bn): through its via points, else the
-- straight line x curve. nil when the client can't place them.
local function hopYards(a, b, an, bn)
  local via = viaOf(an, bn)
  if via then
    local pts, yd = { a }, 0
    for _, p in ipairs(via) do pts[#pts + 1] = p end
    pts[#pts + 1] = b
    for i = 1, #pts - 1 do
      local d = PD(pts[i], pts[i + 1])
      if not d then yd = nil break end
      yd = yd + d
    end
    if yd then return yd end
  end
  local d = PD(a, b)
  return d and d * flyK("curve") or nil
end
TN.HopYards = hopYards

-- The prior seconds of the flight a -> b: TRAVEL_DATA.fly's over + path / speed, over the hop chain the taxi map showed
-- (DingRushDB.flights.r, else TRAVEL_DATA.routes) when the flight changes gryphons. nil: no way known.
function TN.FlightPrior(a, b)
  if not (type(a) == "table" and type(b) == "table") then return nil end
  local key = (type(a.name) == "string" and type(b.name) == "string") and (a.name .. ">" .. b.name) or nil
  local chain
  if key then
    local f = flyDB(false)
    chain = f and type(f.r) == "table" and f.r[key] or nil
    if type(chain) ~= "string" then
      local _, routes = dataIndex()
      chain = routes[key]
    end
  end
  local yd
  if type(chain) == "string" then
    local names = {}
    for nm in chain:gmatch("[^;]+") do names[#names + 1] = nm end
    if #names > 2 and names[1] == a.name and names[#names] == b.name then
      yd = 0
      local prev = a
      for i = 2, #names do
        local nd = (i == #names) and b or TN.NodeNamed(names[i])
        local h = nd and hopYards(prev, nd, names[i - 1], names[i]) or nil
        if not h then yd = nil break end
        yd, prev = yd + h, nd
      end
    end
  end
  yd = yd or hopYards(a, b, a.name, b.name)
  if not yd then return nil end
  return flyK("over") + yd / flyK("speed")
end

-- Seconds of the flight a -> b and its source: "game" (account mean), "data" (TravelData), "world" (#278: the
-- client's flight network, DR.TravelTaxi; `from`: its table for a), "prior"; nil: no way.
function TN.FlightSec(a, b, from)
  if not (type(a) == "table" and type(b) == "table") then return nil end
  if type(a.name) == "string" and type(b.name) == "string" then
    local key = a.name .. ">" .. b.name
    local f = flyDB(false)
    local m = f and type(f.t) == "table" and f.t[key] or nil
    if type(m) == "table" and tonumber(m.s) and (tonumber(m.n) or 0) >= 1 then return tonumber(m.s), "game" end
    local meas = dataIndex()
    local d = meas[key]
    if d then return d.s, "data" end
    local T = DR.TravelTaxi
    from = from or (T and T.From(DR.TRAVEL_DATA, side(), a.name)) or nil
    if from then
      if from[b.name] then return from[b.name], "world" end
      return nil
    end
  end
  local p = TN.FlightPrior(a, b)
  if p then return p, "prior" end
  return nil
end

-- A flight you took and landed from: the running mean of its route. -> the record {s, n, at}
function TN.LearnFlight(from, to, sec)
  sec = tonumber(sec)
  if not (type(from) == "string" and type(to) == "string" and from ~= to and sec and sec > 0) then return nil end
  local f = flyDB(true)
  if not f then return nil end
  local key = from .. ">" .. to
  local m = type(f.t[key]) == "table" and f.t[key] or {}
  local n = tonumber(m.n) or 0
  local w = min(n, K.FLY_KEEP)
  m.s = floor(((tonumber(m.s) or 0) * w + sec) / (w + 1) * 10 + 0.5) / 10
  m.n = n + 1
  m.at = (time and time()) or 0
  f.t[key] = m
  TN.flyVer = TN.flyVer + 1
  return m
end

function TN.Reset()
  S.G, S.cache, S.nCache, S.sigNow, sigAt = nil, {}, 0, nil, -1e9
  S.rcache, S.nR = {}, 0
end

-- the locals the later parts use (TN._)
S.DEF, S.K, S.SAYS, S.now, S.PD, S.cost = DEF, K, SAYS, now, PD, cost
S.footRun = footRun
S.inPlan, S.side, S.runOf, S.ramp, S.farF, S.legSec = inPlan, side, runOf, ramp, farF, legSec
S.here, S.roadFactor, S.priced, S.walkOf, S.keyOf, S.known = here, roadFactor, priced, walkOf, keyOf, known
S.liftOf = liftOf
S.terrainOf = terrainOf
S.signature, S.flyDB, S.flyK = signature, flyDB, flyK
