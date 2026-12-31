-- Travel network, part 3/4: the best way between two points over the rows, and TN.Seconds / TN.Yards.
local _, DR = ...
local TN = DR.TravelNet
local S = TN._
local floor, huge, ipairs, type, format = math.floor, math.huge, ipairs, type, string.format
local DEF, K, now, PD, cost, inPlan = S.DEF, S.K, S.now, S.PD, S.cost, S.inPlan
local runOf, ramp, farF, legSec, roadFactor, priced = S.runOf, S.ramp, S.farF, S.legSec, S.roadFactor, S.priced
local walkOf, keyOf, row, graph, terrainOf = S.walkOf, S.keyOf, S.row, S.graph, S.terrainOf
local liftOf = S.liftOf


-- the nodes a point can walk to: its area's, or every node on its continent when the area has no border: ids[1..n],
-- secs[1..n] -> n. Two arrays solve() reuses; walks that may pause run before they are filled.
local srcI, srcS, dstI, dstS = {}, {}, {}, {}
local jsrcI, jsrcS, jdstI, jdstS = {}, {}, {}, {} -- #234: the roads job's own (its solve pauses)
local reachNow
-- #114: kept per point on the graph (g.reachM, K.REACH_MEMO points, then restart; also when speeds move): a route's
-- legs share their ends, and this walk to every node was most of a query.
K.REACH_MEMO = 600
local function reach(g, p, k, ids, secs, pz)
  local C = cost()
  local M = g.reachM
  if not M or M.n >= K.REACH_MEMO or M.run ~= S.footRun(C) or M.mount ~= C.mount or M.pf ~= C.PATH_FAR then
    M = { n = 0, run = S.footRun(C), mount = C.mount, pf = C.PATH_FAR }
    g.reachM = M
  end
  local byM = M[p.map]
  if not byM then byM = {}; M[p.map] = byM end
  local byX = byM[p.x]
  if not byX then byX = {}; byM[p.x] = byX end
  local e = byX[p.y]
  if e and e.k == k then
    local n = e.n
    for q = 1, n do ids[q], secs[q] = e[2 * q - 1], e[2 * q] end
    return n, e
  end
  local n, near = reachNow(g, p, k, ids, secs, pz)
  e = { n = n, k = k, near = near }
  for q = 1, n do e[2 * q - 1], e[2 * q] = ids[q], secs[q] end
  byX[p.y] = e
  M.n = M.n + 1
  return n, e
end
K.SOLVE_EVERY = 32 -- #234: the roads job's solve pauses every this many nodes scanned or rows read
-- #1504: the walk from p to a node is as dangerous as the one from p's nearest node (-> n, that node)
local function endDanger(g, near, i) return near and g.danger[near] and g.danger[near][i] or 0 end
function reachNow(g, p, k, ids, secs, pz)
  local n = 0
  local list = g.bordered[k] and g.byKey[k] or nil
  local nodes = g.nodes
  if list then
    for q, i in ipairs(list) do
      if pz and q % K.SOLVE_EVERY == 0 then pz() end
      local d = PD(p, nodes[i])
      if d then n = n + 1; ids[n], secs[n] = i, legSec(d) + liftOf(p, nodes[i]) end
    end
  else
    for i = 1, #nodes do
      if pz and i % K.SOLVE_EVERY == 0 then pz() end
      local d = PD(p, nodes[i])
      if d then n = n + 1; ids[n], secs[n] = i, legSec(d) + liftOf(p, nodes[i]) end
    end
  end
  if g.danger and n > 0 then
    local q = 1
    for r = 2, n do if secs[r] < secs[q] then q = r end end
    local near = ids[q]
    for r = 1, n do secs[r] = secs[r] + endDanger(g, near, ids[r]) end
    return n, near
  end
  return n
end

-- (#669: a way from you is priced over the walk grid: its own key, so the router's cached ways stay its own)
local function cellKey(a, b)
  local R = K.RES
  return format("%s%d:%d:%d>%d:%d:%d", a.player and "@" or "", a.map, floor(a.x * R), floor(a.y * R), b.map,
    floor(b.x * R), floor(b.y * R))
end

-- does the graph's way bi -> bj take a ride (anything but walks and borders)?
local function rideOn(g, bi, bj)
  local r = row(g, bi)
  local j, guard = bj, 0
  while j and j ~= bi and guard <= #g.nodes do
    local e = r.via[j]
    if e and e[3] ~= "walk" then return true end
    j, guard = r.prev[j], guard + 1
  end
  return false
end

-- #114 5: the walk from you to b goes back from straight to road only when the road beats straight by K.ROAD_BACK
-- (a share): the road's factor crosses the straight one by a hair as you walk, which flapped the way for a second
K.ROAD_BACK, K.HOW_MEMO = 0.02, 200
local lastHow, nHow = {}, 0
local function settled(b, d, sf, f, yd, how)
  if nHow >= K.HOW_MEMO then lastHow, nHow = {}, 0 end
  local byM = lastHow[b.map]
  if not byM then byM = {}; lastHow[b.map] = byM end
  local byX = byM[b.x]
  if not byX then byX = {}; byM[b.x] = byX; nHow = nHow + 1 end
  if how == "road" and byX[b.y] == "straight" and f > sf * (1 - K.ROAD_BACK) then yd, how = d * sf, "straight" end
  byX[b.y] = how
  return yd, how
end
-- the best way a -> b: seconds, source node, target node, direct flag, how, and the yards and seconds of the end walks
-- (direct: in ydA, secA). Straight when both are in one area; else a's nodes to b's over Dijkstra rows, picked on the
-- straight price, then the end walks priced along the way (walkOf): at most three bounded A* the first time.
local function solve(a, b)
  local g = graph()
  if not g then return nil end
  local D = DR.TRAVEL_DATA
  local dab = PD(a, b)
  -- a point the client can't place (an instance map, no bounds) has no way here
  if not dab and not (PD(a, a) and PD(b, b)) then return nil end
  local ka, kb = keyOf(D, a.map, a.x, a.y), keyOf(D, b.map, b.x, b.y)
  local f, fhow
  if dab and dab >= K.ROAD_MIN_YD then f, fhow = roadFactor(a, b) end
  -- Journeys' walking map has this very leg: a walk in one go, wherever the zones' borders are
  local nw = fhow == "naowh"
  local best, bi, bj, direct, how, dyd, dsec = huge, nil, nil, false, nil, nil, nil
  if dab and (nw or ka == kb or not g.bordered[ka] or not g.bordered[kb]) then
    -- #669: the walk from you over the walk grid where it has both ends
    if a.player then dyd, dsec, how = terrainOf(a, b, dab) end
    if not dyd then
      dyd, how = priced(dab, ramp(dab), f, fhow)
      if a.player then dyd, how = settled(b, dab, ramp(dab), f, dyd, how) end
      dsec = dyd / runOf(dab) + liftOf(a, b)
    end
    best, direct = dsec, true
    -- a short walk in one area: no ride or flight beats it
    if ka == kb and dab <= K.NEAR_YD then return best, nil, nil, true, how, dyd, dsec end
  end
  -- #234 (B-d 1): in the roads job solve pauses too (the reach scans, between source rows), on arrays of its own
  local RJ = DR.Roads and DR.Roads.JOB
  local pz = RJ and RJ.Inside() and RJ.pause or nil
  local srcI, srcS, dstI, dstS = srcI, srcS, dstI, dstS
  if pz then srcI, srcS, dstI, dstS = jsrcI, jsrcS, jdstI, jdstS end
  local ns, ea = reach(g, a, ka, srcI, srcS, pz)
  local nd, eb = reach(g, b, kb, dstI, dstS, pz)
  if ns > 0 and nd > 0 then
        -- #203: mb[s], node s's best to b, kept on b's reach entry: a row whose best is over best is not walked
    local mb = eb.mb
    if not mb then mb = {}; eb.mb = mb end
    for si = 1, ns do
      if pz then pz() end
      local s, ss = srcI[si], srcS[si]
      local m = mb[s]
      local skip = ss >= best
      if not skip and m and ss + m > best + 1e-9 * (best + 1) then
        skip = true
        TN.stats.pruned = TN.stats.pruned + 1
      end
      if not skip then
        local rd = row(g, s, pz).d
        local low = huge
        for ti = 1, nd do
          local t = dstI[ti]
          local rt, st = rd[t], dstS[ti]
          local c = ss + rt + st
          if c < best then best, bi, bj, direct = c, s, t, false end
          if rt + st < low then low = rt + st end
        end
        mb[s] = low
      end
    end
  end
  if best == huge then return nil end
  if direct then return best, nil, nil, true, how, dyd, dsec end
    -- the end walks along the way; Journeys' walk beats an all-walking way of the graph (that way crosses unwalkable ground)
  if nw and dsec and not rideOn(g, bi, bj) then return dsec, nil, nil, true, how, dyd, dsec end
  local na, nb, sf = g.nodes[bi], g.nodes[bj], farF()
  local ydA, secA
  if a.player then ydA, secA = terrainOf(a, na, PD(a, na) or 0) end
  if not ydA then ydA, secA = walkOf(a, na, PD(a, na) or 0, sf) end
  local ydB, secB = walkOf(nb, b, PD(nb, b) or 0, sf)
  local xA, xB = 0, 0
  if g.danger then xA, xB = endDanger(g, ea.near, bi), endDanger(g, eb.near, bj) end
  secA, secB = secA + xA, secB + xB
  local c = secA + row(g, bi).d[bj] + secB
  if dsec and dsec <= c then return dsec, nil, nil, true, how, dyd, dsec end
  return c, bi, bj, false, nil, ydA, secA, ydB, secB, g, xA, xB -- (g: a paused walk may see a new graph come)
end

-- (differs on purpose: a 0, 0 point counts here, and the answer is a strict boolean)
local function hasPos(p) return type(p) == "table" and p.map and p.x and p.y and true or false end

-- #114: an answer priced in a frame with a walk the roads job has not worked out is kept in pcache until the job lands
-- something (its gen) or K.SKIP_SEC s
S.pcache, S.nP = {}, 0
local function jobGen()
  local R = DR.Roads
  local J = R and R.JOB
  if S.over or not (J and R.Async and R.Async()) then return nil end
  return J.gen
end
TN.JobGen = jobGen
K.SKIP_SEC = 2
local function keptOk(gen, t)
  local jg = jobGen()
  if not jg then return false end
  return gen == jg or (t and now() - t < K.SKIP_SEC) or false
end

-- TN.Seconds without the plan's memo
local function seconds(a, b)
  local st = TN.stats
  st.queries = st.queries + 1
  if not graph() then return nil end
  local key = cellKey(a, b)
  local hit = S.cache[key]
  if hit ~= nil then
    st.hits = st.hits + 1
    return hit or nil
  end
  local jg = jobGen()
  local pc = jg and S.pcache[key]
  if pc and pc[3] == S.G and keptOk(pc[2], pc[4]) then
    st.hits = st.hits + 1
    S.skipN = S.skipN + 1 -- (still a price with a walk not worked out: the caller's keeping rules see it)
    return pc[1] or nil
  end
  S.skipped = false
    -- (the plan's walk may pause inside solve: cache the answer only if no walk was priced straight and the graph is unchanged)
  local c0, g0, n0 = S.cache, S.G, S.skipN
  local sec = solve(a, b)
  if S.skipped or S.skipN ~= n0 then -- (a walk priced straight past the plan's A* budget: not for the shared cache)
    if jg then
      if S.nP >= K.CACHE_MAX then S.pcache, S.nP = {}, 0 end
      if not S.pcache[key] then S.nP = S.nP + 1 end
      S.pcache[key] = { sec or false, jg, S.G, now() }
    end
    return sec
  end
  if S.cache ~= c0 or S.G ~= g0 then return sec end
  if S.nCache >= K.CACHE_MAX then S.cache, S.nCache = {}, 0 end
  S.cache[key] = sec or false
  S.nCache = S.nCache + 1
  return sec
end

-- #1220: a leg on a way (DR.Ways: a cave's mouth, a rune, a ledge): the seconds and yards of its chains (foot: yd/s in the
-- cave; at the cave code's walk factor) and the leg left in the open; nil, one table read or two, when no way is on it
local function viaWay(a, b, foot)
  local W = DR.Ways
  if not (W and (W.here or W.byMap[a.map] or W.byMap[b.map])) then return nil end
  local c = W.Cost(a, b)
  if not c then return nil end
  local wind = tonumber(DR.CaveData and DR.CaveData.wind) or DR.Caves.K.WIND
  local yd, sec, preYd, preSec = c.inside * wind, 0, 0, 0
  sec = yd / foot
  if c.pre then preYd = c.pre.inside * wind; preSec = preYd / foot end
  for i, d in ipairs(c.open) do
    local y = d * ramp(d)
    local s = y / foot
    yd, sec = yd + y, sec + s
    if c.pre and i <= c.pre.open then preYd, preSec = preYd + y, preSec + s end
  end
  return c, sec, yd, preSec, preYd
end
S.viaWay = viaWay

-- Seconds from a to b ({map, x, y}, percent), or nil when no way is known. Cached by map and half-percent cell;
-- dropped when speed, faction, known flight points or the client's maps change.
function TN.Seconds(a, b)
  if not (hasPos(a) and hasPos(b)) then return nil end
  local c, ws = viaWay(a, b, S.footRun(cost()))
  if c then
    if not c.from then return ws end
    local v = TN.Seconds(c.from, c.to)
    return v and v + ws
  end
  -- inside a live plan each pair once (by the exact positions; the cells below are half a percent)
  local p = inPlan()
  if p then
    local v = DR.Geo.MemoGet(p.secs, a, b)
    if v ~= nil then return v or nil end
    v = seconds(a, b)
    DR.Geo.MemoSet(p.secs, a, b, v or false)
    return v
  end
  return seconds(a, b)
end

-- Walking-equivalent yards (seconds x run speed / the far path factor): what the router's yard thresholds can
-- compare for a place the straight line can't measure (another continent).
function TN.Yards(a, b)
  local s = TN.Seconds(a, b)
  if not s then return nil end
  local C = cost()
  return s * S.footRun(C) / (C.PATH_FAR or DEF.PATH_FAR)
end

-- the locals the later parts use (TN._)
S.cellKey, S.solve, S.hasPos, S.jobGen, S.keptOk, S.seconds = cellKey, solve, hasPos, jobGen, keptOk, seconds
