-- Roads, part 2/3: Roads.Net / Path (cached legs), Roads.Walk (walk factors), and learning what you walk.
local _, DR = ...
local Roads = DR.Roads
local C = Roads.C
local floor, max, min, abs, type, pairs, ipairs, tonumber, format, pcall = math.floor, math.max, math.min, math.abs, type,
  pairs, ipairs, tonumber, string.format, pcall
local link, nodeDist, joinNode = Roads._.link, Roads._.nodeDist, Roads._.joinNode

---------------------------------------------------------------------------
-- Roads.Path: cached, with DR.TravelNet for legs between maps
---------------------------------------------------------------------------
local WALK = { walk = true, run = true, foot = true, road = true }
local function wp(v)
  if type(v) ~= "table" then return nil end
  local p = (type(v.to) == "table" and v.to) or v
  local m, x, y = tonumber(p.map or p[1]), tonumber(p.x or p[2]), tonumber(p.y or p[3])
  if not (m and x and y) then return nil end
  local mode = v.mode or v.how or v.kind
  return { map = m, x = x, y = y, walk = mode == nil or WALK[mode] or false }
end

-- The travel network's way a -> b as waypoints (nil when none or one straight walk). Each TravelNet.Path leg's end is
-- a waypoint, walked on the graph when its mode is "walk", else a gap; a walk leg's via points are waypoints too.
function Roads.Net(a, b)
  local net = DR.TravelNet
  if type(net) ~= "table" or type(net.Path) ~= "function" then return nil end
  local ok, res
  if Roads.JOB.Inside() then ok, res = true, net.Path(a, b) -- its walks pause in the roads job
  else ok, res = pcall(net.Path, a, b) end
  if not ok or type(res) ~= "table" or res.direct then return nil end
  local list = (type(res.points) == "table" and res.points) or (type(res.path) == "table" and res.path)
    or (type(res.legs) == "table" and res.legs) or (type(res.hops) == "table" and res.hops) or res
  local out = {}
  for _, v in ipairs(list) do
    if type(v) == "table" and type(v.via) == "table" then
      for _, q in ipairs(v.via) do
        local p = wp(q)
        if p then p.walk = true; out[#out + 1] = p end
      end
    end
    local p = wp(v)
    if p then out[#out + 1] = p end
  end
  return out[1] and out or nil
end

local function key(a, b)
  return format("%d:%.1f:%.1f>%d:%.1f:%.1f", a.map, a.x, a.y, b.map, b.x, b.y)
end

-- The way a -> b ({map, x, y} percent): points {map, x, y[, gap]} and how ("road", "net", "straight"), cached per leg.
-- A leg between maps asks DR.TravelNet first. gap = true: no dots lead to the point (tram, boat, flight). In a frame a
-- way not known yet is made in the roads job (Map and the minimap marked on landing); meanwhile the last way, else nil.
local lastWay, nLastWay = {}, 0
local function stopKey(b) return format("%d:%.1f:%.1f", b.map, b.x, b.y) end
local function copyPt(p) return { map = p.map, x = p.x, y = p.y, player = p.player } end
-- a frame's task for the job; one already queued takes the newest start in place (no copies while it waits)
local function want(kind, k, a, b)
  local t = Roads.JOB.byKey[k]
  if t and t.a and t.b then
    t.a.map, t.a.x, t.a.y, t.a.player = a.map, a.x, a.y, a.player
    t.b.map, t.b.x, t.b.y = b.map, b.x, b.y
    return
  end
  Roads.JOB.Want(kind, k, copyPt(a), copyPt(b))
end

-- #1008: the way from you is made again only when you leave its line: the segment of e.pts nearest to a (on a's map,
-- before a gap, C.REUSE_SEGS from the last one you were on: a shortcut across it is a new way) within C.REUSE_YD
C.REUSE_YD, C.REUSE_SEGS = 12, 8
local function onLine(e, a)
  local World, pts, from = Roads.World, e.pts, e.at or 1
  local ax, ay = World(a.map, a.x, a.y)
  local p = pts and pts[from]
  if not (ax and p and p.map == a.map) then return nil end
  local px, py = World(p.map, p.x, p.y)
  local best, bestD = nil, C.REUSE_YD * C.REUSE_YD
  for i = from, min(#pts - 1, from + C.REUSE_SEGS - 1) do
    local q = pts[i + 1]
    if q.gap or q.map ~= a.map then break end
    local qx, qy = World(q.map, q.x, q.y)
    local dx, dy = qx - px, qy - py
    local l2 = dx * dx + dy * dy
    local t = l2 > 0 and max(0, min(1, ((ax - px) * dx + (ay - py) * dy) / l2)) or 0
    local ex, ey = px + dx * t - ax, py + dy * t - ay
    local d2 = ex * ex + ey * ey
    if d2 <= bestD then best, bestD = i, d2 end
    px, py = qx, qy
  end
  if best then e.at = best end
  return best
end
local function sameGraph(e)
  local G = Roads.G
  return G ~= nil and e.G == G and e.ver == Roads.ver and e.edits == G.edits
end
-- the last way to b from you, trimmed to start at a, while a is on its line and the graphs are the same; else nil
local function reuse(e, a, k)
  if not (e.player and sameGraph(e)) then return nil end
  if e.sig and not (DR.TravelNet and DR.TravelNet.Signature and DR.TravelNet.Signature() == e.sig) then return nil end
  if e.memoK == k then return e.memo end
  local i = onLine(e, a)
  if not i then return nil end
  local out = { { map = a.map, x = a.x, y = a.y } }
  for j = i + 1, #e.pts do out[#out + 1] = e.pts[j] end
  e.memoK, e.memo = k, out
  Roads.reused = (Roads.reused or 0) + 1
  return out
end
function Roads:Path(a, b, pause)
  if not (a and b and tonumber(a.map) and tonumber(b.map) and a.x and a.y and b.x and b.y) then return nil, nil end
  local G = self:Graph()
  self.cache = self.cache or {}
  local k = key(a, b)
  local hit = self.cache[k]
  if hit then return hit[1], hit[2] end
  if not pause and Roads.Async() then
    local sk = stopKey(b)
    local last = lastWay[sk]
    if a.player and last then
      local pts = reuse(last, a, k)
      if pts then return pts, last.how end
    end
    want("path", a.player and ("you>" .. sk) or k, a, b)
    if last and last.player == (a.player and true or false) then
      local pts = { { map = a.map, x = a.x, y = a.y } }
      for i = 2, #last.pts do pts[i] = last.pts[i] end
      return pts, last.how
    end
    return nil, nil
  end
  if not G then return nil, nil end
  local route = (pause and Roads.JOB.Inside()) and Roads.JOB.search or Roads.Route
  local pts, how
  if a.map ~= b.map then
    local net = Roads.Net(a, b)
    if net then
      pts, how = { { map = a.map, x = a.x, y = a.y } }, "net"
      local prev = pts[1]
      net[#net + 1] = { map = b.map, x = b.x, y = b.y, walk = true }
      for _, p in ipairs(net) do
        if p.walk then
          local sub = route(G, prev, p, nil, false, pause, Roads.RedOff(prev, p))
          for i = 2, #sub do
            local q, last = sub[i], pts[#pts]
            if not (q.map == last.map and q.x == last.x and q.y == last.y) then pts[#pts + 1] = q end
          end
        else
          pts[#pts + 1] = { map = p.map, x = p.x, y = p.y, gap = true }
        end
        prev = p
      end
    end
  end
  if not pts then pts, how = route(G, a, b, nil, false, pause, Roads.RedOff(a, b)) end
  if pause and Roads.G ~= G then return pts, how end
  if (self.nCache or 0) >= C.CACHE then self.cache, self.nCache = {}, 0 end
  self.cache[k] = { pts, how }
  self.nCache = (self.nCache or 0) + 1
  if nLastWay >= C.CACHE * 4 then lastWay, nLastWay = {}, 0 end
  local sk = stopKey(b)
  if not lastWay[sk] then nLastWay = nLastWay + 1 end
  local T = DR.TravelNet
  lastWay[sk] = { pts = pts, how = how, player = a.player and true or false, G = G, ver = Roads.ver, edits = G.edits,
    sig = how == "net" and T and T.Signature and T.Signature() or nil }
  return pts, how
end

-- Roads.Walk(a, b) -> factor, how over the straight line: "naowh" (Journeys' leg), "terrain" (#670, the walk grid),
-- "road" (Roads.Route beats the straight line, cached per half-percent cell pair, A* stops after C.WALK_EXPAND nodes)
-- or nil (the caller's own price). peek: no A* ("miss").
local walkCache, nWalk, walkVer = {}, 0, nil
Roads.walkStats = { calls = 0, hits = 0, routes = 0, naowh = 0 }
C.WALK_CACHE, C.WALK_EXPAND = 4000, 1500
local function walkKey(a, b)
  return format("%d:%d:%d>%d:%d:%d", a.map, floor(a.x * 2), floor(a.y * 2), b.map, floor(b.x * 2), floor(b.y * 2))
end
-- pause (the live plan's): the A* runs in the plan's workspace and may pause; its answer is kept only when the graph
-- and the cache are unchanged. -> factor, how, ran (true when this call ran an A*: the plan's road budget)
local planSearch
-- #114: in a frame a walk not worked out yet is queued for the roads job and answers "last" (the last factor to that
-- place) or "miss" (straight); neither is for a caller's cache. #1008: on the last walk's line from you, that line.
local lastTo, nLastTo = {}, 0
local function destKey(b) return format("%d:%d:%d", b.map, floor(b.x * 2), floor(b.y * 2)) end
-- the last road walk e to b priced from a on its line (its graph part kept, the rest off-road) -> factor, false
-- (straight is as good) or nil (not on its line, another b or graph; a straight answer: a road may start nearer)
local function lineWalk(e, a, b, direct)
  if not (e.f and e.cost and e.pts and e.bm == b.map and a.map == b.map and e.bx == b.x and e.by == b.y and sameGraph(e)) then return nil end
  local i = onLine(e, a)
  local pts, n, dist, off = e.pts, #e.pts, Roads.Dist, e.off
  -- (along the off-road way onto the roads a search from here may enter them elsewhere: only near its start)
  if not i or (i == 1 and n > 2 and (dist(a, pts[1]) or 1e9) > C.REUSE_YD) then return nil end
  local c
  if i >= n - 1 then c = off * direct
  else
    local pre = off * (dist(pts[1], pts[2]) or 0)
    for j = 2, i do pre = pre + (dist(pts[j], pts[j + 1]) or 0) end
    c = e.cost - pre + off * (dist(a, pts[i + 1]) or 0)
  end
  if c >= direct * off then return false end
  return max(1, c / direct)
end
function Roads.Walk(a, b, peek, pause)
  if not (a and b and tonumber(a.map) and tonumber(b.map) and tonumber(a.x) and tonumber(a.y) and tonumber(b.x)
    and tonumber(b.y)) then return nil end
  local st = Roads.walkStats
  st.calls = st.calls + 1
  local direct = Roads.Dist(a, b)
  if not direct or direct < 1 then return nil end
  local NW = Roads.NW
  local nyd = NW and NW.PeekYards and NW.PeekYards(a, b) or nil
  if nyd then
    st.naowh = st.naowh + 1
    return max(1, nyd / direct), "naowh"
  end
  local f, how, ran = Roads.TerrainWalk(a, b, direct, peek, pause)
  if how then return f, how, ran end
  local G = Roads:Graph()
  if walkVer ~= Roads.ver then walkCache, nWalk, walkVer = {}, 0, Roads.ver end
  local k = walkKey(a, b)
  local hit = walkCache[k]
  if hit ~= nil then
    st.hits = st.hits + 1
    if hit then return hit, "road" end
    return nil
  end
  if peek then return nil, "miss" end
  if not pause and (not G or Roads.Async()) then
    if Roads.Async() then
      local dk = destKey(b)
      local last = a.player and lastTo[dk]
      local rf = last and lineWalk(last, a, b, direct)
      if rf ~= nil then
        if nWalk >= C.WALK_CACHE then walkCache, nWalk = {}, 0 end
        walkCache[k], nWalk = rf, nWalk + 1
        st.reused = (st.reused or 0) + 1
        if rf then return rf, "road" end
        return nil
      end
      want("walk", a.player and ("you>" .. dk) or k, a, b)
      st.queued = (st.queued or 0) + 1
      if last and last.f then return last.f, "last" end
    end
    return nil, "miss"
  end
  st.routes = st.routes + 1
  local pts, how, cost
  local costOnly = not a.player -- (the way from you is kept: lineWalk)
  if pause then
    local J = Roads.JOB
    local ws
    if J.Inside() then ws = J.search
    else planSearch = planSearch or Roads.NewSearch(); ws = planSearch end
    local ver, edits, wc = Roads.ver, G.edits, walkCache
    pts, how, cost = ws(G, a, b, C.WALK_EXPAND, costOnly, pause)
    if not (Roads.G == G and Roads.ver == ver and G.edits == edits and walkCache == wc) then
      st.stale = (st.stale or 0) + 1
      local f = (how == "road" and tonumber(cost)) and max(1, cost / direct) or nil
      if f then return f, "road", true end
      return nil, nil, true
    end
  else
    pts, how, cost = Roads.Route(G, a, b, C.WALK_EXPAND, costOnly)
  end
  local f = (how == "road" and tonumber(cost)) and max(1, cost / direct) or false
  if nWalk >= C.WALK_CACHE then walkCache, nWalk = {}, 0 end
  walkCache[k], nWalk = f, nWalk + 1
  if a.player then
    if nLastTo >= C.WALK_CACHE then lastTo, nLastTo = {}, 0 end
    local dk = destKey(b)
    if lastTo[dk] == nil then nLastTo = nLastTo + 1 end
    lastTo[dk] = { f = f, pts = pts, cost = tonumber(cost), off = Roads.Off(a.map), bm = b.map, bx = b.x, by = b.y, G = G,
      ver = Roads.ver, edits = G.edits }
  end
  if f then return f, "road", true end
  return nil, nil, true
end
-- #670: the walk grid's leg a -> b (DR.Walk.Leg) -> factor, "terrain", ran; nil, "miss" (not worked out: peek, or
-- queued for the roads job in a frame); nil when the grid can't say or finds no way (the road graph goes on)
function Roads.TerrainWalk(a, b, direct, peek, pause)
  local W = DR.Walk
  local key = W and W.LegKey and W.K.LEGS == 1 and W.LegKey(a, b)
  if not key then return nil end
  local hit = W.LegPeek(key)
  if hit then return max(1, hit / direct), "terrain" end
  if hit == false then return nil end
  if peek then return nil, "miss" end
  if not pause and Roads.Async() then
    want("walk", "t>" .. key, a, b)
    return nil, "miss"
  end
  local yd = W.Leg(a, b, pause)
  if yd then return max(1, yd / direct), "terrain", true end
  return nil
end

-- #234 (B-f): the walk a -> b for the roads job, when it is not worked out or queued yet -> true when queued
function Roads.QueueWalk(a, b)
  local J = Roads.JOB
  if not (J and a and b and tonumber(a.map) and tonumber(b.map)) or J.n >= C.JOB_MAX / 2 then
    return false
  end
  local W = DR.Walk
  local tk = W and W.LegKey and W.K.LEGS == 1 and W.LegKey(a, b)
  if tk then
    if W.LegPeek(tk) ~= nil or J.Pending("t>" .. tk) then return false end
    J.Want("walk", "t>" .. tk, copyPt(a), copyPt(b))
    return true
  end
  if walkVer == Roads.ver and walkCache[walkKey(a, b)] ~= nil then return false end
  local k = a.player and ("you>" .. destKey(b)) or walkKey(a, b)
  if J.Pending(k) then return false end
  J.Want("walk", k, copyPt(a), copyPt(b))
  return true
end

---------------------------------------------------------------------------
-- Learning what you walk (DingRushDB.roads = { v, seq, n, maps = { [ui] = { ["x1,y1,x2,y2"] = seq } } })
---------------------------------------------------------------------------
function Roads.Learned()
  local db = DingRushDB and DingRushDB.roads
  return type(db) == "table" and db or nil
end

local function db()
  if not DingRushDB then return nil end
  local r = DingRushDB.roads
  if type(r) ~= "table" or r.v ~= 1 then
    r = { v = 1, seq = 0, n = 0, maps = {} }
    DingRushDB.roads = r
  end
  return r
end

-- Snap map m's x, y (percent) to the learning grid: integer percent x 100.
local function snap(m, x, y)
  local b = Roads.Bounds(m)
  if not b then return nil end
  local w, hgt = abs(b[3] - b[1]), abs(b[4] - b[2])
  local g = C.LEARN_GRID
  local lx = floor(x / 100 * w / g + 0.5) * g
  local ly = floor(y / 100 * hgt / g + 0.5) * g
  return floor(lx / w * 10000 + 0.5), floor(ly / hgt * 10000 + 0.5)
end

-- Drop the oldest edges until n <= cap. -> true when it dropped some
local function prune(r, cap)
  if r.n <= cap then return false end
  local all = {}
  for m, edges in pairs(r.maps) do
    for k, s in pairs(edges) do all[#all + 1] = { m, k, tonumber(s) or 0 } end
  end
  table.sort(all, function(p, q) return p[3] < q[3] end)
  local drop = #all - floor(cap * 0.9)
  for i = 1, max(0, drop) do
    local e = all[i]
    r.maps[e[1]][e[2]] = nil
    if not next(r.maps[e[1]]) then r.maps[e[1]] = nil end
  end
  r.n = #all - max(0, drop)
  return true
end

-- Add the walked stretch (m, x1, y1) -> (m, x2, y2), snapped to the C.LEARN_GRID yd grid (a road walked twice is one
-- edge), at most C.CAP edges (the oldest go first). Returns true when it is a new edge.
function Roads:AddWalk(m, x1, y1, x2, y2)
  local r = db()
  if not r then return false end
  local ax, ay = snap(m, x1, y1)
  local bx, by = snap(m, x2, y2)
  if not (ax and bx) or (ax == bx and ay == by) then return false end
  if ax > bx or (ax == bx and ay > by) then ax, ay, bx, by = bx, by, ax, ay end
  local k = ax .. "," .. ay .. "," .. bx .. "," .. by
  r.maps[m] = r.maps[m] or {}
  r.seq = (r.seq or 0) + 1
  local new = r.maps[m][k] == nil
  r.maps[m][k] = r.seq
  if new then
    r.n = (r.n or 0) + 1
    local G = self.G
    if not prune(r, C.CAP) and G and self.data ~= false then
            -- into the graph in use at once, as Roads.Build adds it (a rebuild costs 300 ms); G.edits tells a paused search
      local na = joinNode(G, m, ax / 100, ay / 100)
      local nb = joinNode(G, m, bx / 100, by / 100)
      if na and nb then link(G, na, nb, nodeDist(G, na, nb)) end
      G.nearM = nil
      G.edits = (G.edits or 0) + 1
      local now = GetTime and GetTime() or 0
      self.pathsDirty = true
      self.walksSince = self.walksSince or now
    else
      self.learnDirty = true -- (no graph yet, or edges dropped: the next build has them)
    end
  end
  return new
end

-- One look at where you are (ticker, every C.LEARN_TICK s): the stretch since the last look (C.LEARN_MIN yd or more,
-- at a walking speed, out of combat, not on a taxi or swimming or dead or in an instance) is learned (AddWalk).
function Roads:LearnTick()
  local function reset() self.last = nil end
  local function yes(fn, ...) -- a flag from the client (a secret value counts as no)
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn, ...)
    v = ok and (DR.Plain and DR.Plain(v) or (not DR.Plain and v)) or nil
    return v and true or false
  end
  if yes(InCombatLockdown) or yes(UnitOnTaxi, "player") or yes(IsSwimming) or yes(UnitIsDeadOrGhost, "player")
    or yes(IsInInstance) then return reset() end
  local m, x, y = DR.Pos()
  if not (m and x and y) or not Roads.Bounds(m) then return reset() end
  local now = GetTime and GetTime() or 0
  local cur = { map = m, x = x, y = y, t = now }
  local last = self.last
  if last and last.map == m then
    local d = Roads.Dist(last, cur)
    if not d then return reset() end
    if d < C.LEARN_MIN then return end -- not far enough yet: keep the last sample
    local dt = now - last.t
    if dt > 0 and d <= C.LEARN_SPEED * dt + 5 and dt <= 10 * C.LEARN_TICK then
      self:AddWalk(m, last.x, last.y, x, y)
    end
  end
  self.last = cur
end

