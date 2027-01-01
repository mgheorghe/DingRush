-- DingRush roads: where you can walk (road graph, what you walked, Naowh Journeys' walking maps), so Map's route
-- follows paths and TravelNet prices walks along the way (Roads.Walk).
local _, DR = ...

local Roads = {}
DR.Roads = Roads

local floor, sqrt, min, max, abs = math.floor, math.sqrt, math.min, math.max, math.abs
local type, pairs, ipairs, tonumber, format, pcall = type, pairs, ipairs, tonumber, string.format, pcall

local C = { K = 3, ENTER_YD = 300, OFF = 1.5, MAX_EXPAND = 4000, CACHE = 48, CELL = 50, JOIN = 8,
  JUMP_YD = 100, LEARN_TICK = 2, LEARN_MIN = 12, LEARN_SPEED = 16, LEARN_GRID = 6, CAP = 3000, REBUILD = 20 }
Roads.C = C
Roads._ = {} -- locals shared with the later parts

-- Map bounds: world yards of a UiMap's corners. The graph's data: Roads:Use's (tests), else the data plugin's full
-- graph (#9), else DR.RoadData (tools/roads.py: recorded trails and hand-placed city paths).
local function source()
  if Roads.data ~= nil then return Roads.data or nil end
  local W = DR.Data and DR.Data.World and DR.Data.World("roads")
  if type(W) == "table" and type(W.maps) == "table" then return W end
  return DR.RoadData
end

local boundsCache = {}
function Roads.Bounds(m)
  m = tonumber(m)
  if not m then return nil end
  local b = boundsCache[m]
  if b ~= nil then return b or nil end
  local rd = source()
  b = type(rd) == "table" and type(rd.bounds) == "table" and rd.bounds[m] or nil
  if not b and DR.Geo then
        -- the axes of tools/roads.py: x across the map (world Y, west), y down it (world X, north)
    local c0, w0, n0, w1, n1 = DR.Geo.Corners(m)
    if c0 and w0 ~= w1 and n0 ~= n1 then b = { w0, n0, w1, n1, c0 } end
  end
  boundsCache[m] = b or false
  return b
end

-- World yards (wx, wy, instance) of map m at x, y percent; nil when the map is unknown.
function Roads.World(m, x, y)
  local b = Roads.Bounds(m)
  if not (b and x and y) then return nil end
  return b[1] + (b[3] - b[1]) * x / 100, b[2] + (b[4] - b[2]) * y / 100, b[5]
end

-- Yards between two points; nil across instances or on an unknown map.
function Roads.Dist(a, b)
  local ax, ay, ai = Roads.World(a.map, a.x, a.y)
  local bx, by, bi = Roads.World(b.map, b.x, b.y)
  if not (ax and bx) or ai ~= bi then return nil end
  return sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

local function offOf(m)
  local rd = source()
  return tonumber(type(rd) == "table" and type(rd.off) == "table" and rd.off[m]) or C.OFF
end
Roads.Off = offOf
-- #1504: the way drawn a -> b through a zone whose mobs are far above you leaves the road only for a cut this much shorter
C.OFF_RED = 3 -- ESTIMATE: twice C.OFF
function Roads.RedOff(a, b)
  local T = DR.TravelNet
  local red = T and T.RedZone
  return red and (red(a.map) or red(b.map)) and C.OFF_RED or nil
end

-- The graph: static data + learned edges. Nodes are map-local (UiMap + percent, world yards wx, wy); portals join maps.
-- G = { n, m, x, y, wx, wy, inst, adj = { [i] = { j, cost, ... } }, cells = { [m] = { [key] = { i, ... } } },
--   ext = { [a * HOP + b] = true: a hop }, edits, nearM }
local HOP = 2 ^ 24 -- (G.ext's key of the hop a -> b: a * HOP + b, no string a search)
local function newGraph()
  return { n = 0, m = {}, x = {}, y = {}, wx = {}, wy = {}, inst = {}, adj = {}, cells = {}, ext = {} }
end

local function cellKey(cx, cy) return cx * 65536 + cy end

local function addNode(G, m, x, y)
  local wx, wy, inst = Roads.World(m, x, y)
  if not wx then return nil end
  local i = G.n + 1
  G.n = i
  G.m[i], G.x[i], G.y[i], G.wx[i], G.wy[i], G.inst[i], G.adj[i] = m, x, y, wx, wy, inst, {}
  local cm = G.cells[m]
  if not cm then cm = {}; G.cells[m] = cm end
  local k = cellKey(floor(wx / C.CELL), floor(wy / C.CELL))
  local list = cm[k]
  if not list then list = {}; cm[k] = list end
  list[#list + 1] = i
  return i
end

local function link(G, a, b, cost)
  if not (a and b) or a == b then return end
  local la, lb = G.adj[a], G.adj[b]
  for k = 1, #la, 2 do if la[k] == b then return end end
  la[#la + 1], la[#la + 2] = b, cost
  lb[#lb + 1], lb[#lb + 2] = a, cost
end

local function nodeDist(G, a, b)
  return sqrt((G.wx[a] - G.wx[b]) ^ 2 + (G.wy[a] - G.wy[b]) ^ 2)
end

-- Nodes of map m around world wx, wy within r yards, nearest first (at most k).
local function nearNodes(G, m, wx, wy, r, k)
  local cm = G.cells[m]
  if not cm then return {} end
  local found = {}
  local reach = floor(r / C.CELL) + 1
  local cx, cy = floor(wx / C.CELL), floor(wy / C.CELL)
  for i = cx - reach, cx + reach do
    for j = cy - reach, cy + reach do
      local list = cm[cellKey(i, j)]
      if list then
        for _, n in ipairs(list) do
          local d = sqrt((G.wx[n] - wx) ^ 2 + (G.wy[n] - wy) ^ 2)
          if d <= r then found[#found + 1] = { n, d } end
        end
      end
    end
  end
  table.sort(found, function(p, q) return p[2] < q[2] end)
  local out = {}
  for i = 1, min(k or #found, #found) do out[i] = found[i] end
  return out
end
Roads.Near = nearNodes

-- The node at m, x, y: the nearest existing one within JOIN yards, else a new one. A cell scan, no table per node,
-- no sort (#114: half of a build with learned roads).
local function joinNode(G, m, x, y)
  local wx, wy = Roads.World(m, x, y)
  if not wx then return nil end
  local cm = G.cells[m]
  if cm then
    local r = C.JOIN
    local reach = floor(r / C.CELL) + 1
    local cx, cy = floor(wx / C.CELL), floor(wy / C.CELL)
    local best, bd
    local gx, gy = G.wx, G.wy
    for i = cx - reach, cx + reach do
      for j = cy - reach, cy + reach do
        local list = cm[cellKey(i, j)]
        if list then
          for q = 1, #list do
            local n = list[q]
            local d = sqrt((gx[n] - wx) ^ 2 + (gy[n] - wy) ^ 2)
            if d <= r and (not bd or d < bd) then best, bd = n, d end
          end
        end
      end
    end
    if best then return best end
  end
  return addNode(G, m, x, y)
end

-- a learned edge "x1,y1,x2,y2" (percent x 100) of map m into G
local function learnInto(G, m, key)
  local x1, y1, x2, y2 = tostring(key):match("^(%-?%d+),(%-?%d+),(%-?%d+),(%-?%d+)$")
  if not x1 then return end
  local a = joinNode(G, m, tonumber(x1) / 100, tonumber(y1) / 100)
  local b = joinNode(G, m, tonumber(x2) / 100, tonumber(y2) / 100)
  if a and b then link(G, a, b, nodeDist(G, a, b)) end
end

-- Build the graph from data (DR.RoadData's layout) and learned (DingRushDB.roads's layout); both optional. Pauses
-- (the roads job's) every C.BUILD_STEP nodes or edges; learned edges are read into a list first, G.seq the newest.
C.BUILD_STEP = 10 -- 100 nodes or learned edges ran 6-20 client-ms between two pauses
function Roads.Build(data, learned, pause)
  local G = newGraph()
  local step = 0
  local function tick()
    step = step + 1
    if pause and step % C.BUILD_STEP == 0 then pause() end
  end
  local lList, seq = {}, 0
  if type(learned) == "table" and type(learned.maps) == "table" then
    seq = tonumber(learned.seq) or 0
    for mk, edges in pairs(learned.maps) do
      local m = tonumber(mk)
      if m and type(edges) == "table" then
        for key in pairs(edges) do lList[#lList + 1] = m; lList[#lList + 1] = key end
      end
    end
  end
  G.seq = seq
  local first = {} -- map -> node number of its node 1
  if type(data) == "table" and type(data.maps) == "table" then
    for m, t in pairs(data.maps) do
      local ns, es = t.n or {}, t.e or {}
      local base = G.n
      first[m] = base
      for k = 1, #ns - 1, 2 do
        if not addNode(G, m, ns[k] / 100, ns[k + 1] / 100) then
          -- a map without bounds: its nodes can't be placed; keep the numbering with a dead node
          G.n = G.n + 1
          G.adj[G.n] = {}
        end
        tick()
      end
      for k = 1, #es - 1, 2 do
        local a, b = base + es[k], base + es[k + 1]
        if G.m[a] and G.m[b] then link(G, a, b, nodeDist(G, a, b)) end
        tick()
      end
    end
        -- portals: map, node, map, node, extra yards (0: same place; a bridge: off-road price; the tram: its ride)
    local p = data.portals or {}
    for k = 1, #p - 4, 5 do
      local a = first[p[k]] and first[p[k]] + p[k + 1]
      local b = first[p[k + 2]] and first[p[k + 2]] + p[k + 3]
      if a and b and G.m[a] and G.m[b] then
        local extra = tonumber(p[k + 4]) or 0
        link(G, a, b, extra)
        if G.inst[a] ~= G.inst[b] or nodeDist(G, a, b) > C.JUMP_YD then
          G.ext[a * HOP + b], G.ext[b * HOP + a] = true, true -- a hop: no dots along it
        end
      end
    end
  end
  for k = 1, #lList - 1, 2 do
    learnInto(G, lList[k], lList[k + 1])
    tick()
  end
  return G
end

-- The graph in use, built lazily; rebuilt at most every C.REBUILD s when learned edges could not go in at once. An
-- edge learned into it (Roads:AddWalk) reaches the drawn legs at most C.REBUILD s later, the walk factors C.WALK_DROP s.
C.WALK_DROP = 600
function Roads:Graph()
  local now = GetTime and GetTime() or 0
  if self.G and not (self.learnDirty and now - (self.builtAt or -1e9) >= C.REBUILD) then
    if self.pathsDirty and now - (self.pathsAt or self.builtAt or -1e9) >= C.REBUILD then
      self.pathsDirty, self.pathsAt = false, now
      self.cache, self.nCache = {}, 0
    end
    if self.walksSince and now - self.walksSince >= C.WALK_DROP then
      self.walksSince = nil
      self.ver = (self.ver or 0) + 1
    end
    return self.G
  end
    -- in a frame (Roads.Async) the build goes to the roads job; the graph before answers meanwhile
  if Roads.Async() then
    Roads.JOB.Want("graph", "graph", nil, nil, Roads.GraphTask)
    return self.G
  end
  return self:BuildNow()
end
-- the graph made now (pause: the roads job's); edges learned while a paused build waited go in as it lands
function Roads:BuildNow(pause)
  local J = Roads.JOB
  if J and J.Built then J.Built("roads", self.G and "learned" or "first") end
  local learned = self.data ~= false and Roads.Learned() or nil
  local G = Roads.Build(source(), learned, pause)
  if pause and learned and type(learned.maps) == "table" and (tonumber(learned.seq) or 0) > (G.seq or 0) then
    for mk, edges in pairs(learned.maps) do
      local m = tonumber(mk)
      if m and type(edges) == "table" then
        for key, sq in pairs(edges) do
          if (tonumber(sq) or 0) > G.seq then learnInto(G, m, key) end
        end
      end
    end
    G.seq = tonumber(learned.seq) or G.seq
  end
  self.G = G
  self.builtAt, self.learnDirty = GetTime and GetTime() or 0, false
  self.pathsDirty, self.pathsAt, self.walksSince = false, nil, nil
  self.cache, self.nCache = {}, 0
  self.ver = (self.ver or 0) + 1
  return G
end
-- does the graph need a build (none yet, or edges dropped past the cap)?
function Roads:GraphStale()
  local now = GetTime and GetTime() or 0
  return not self.G or (self.learnDirty and now - (self.builtAt or -1e9) >= C.REBUILD) or false
end
function Roads.GraphTask(pause)
  if Roads:GraphStale() then Roads:BuildNow(pause) end
end

-- Use another graph source (tests): data = a RoadData-like table (plus what you walked), false = no graph, nil = default.
function Roads:Use(data)
  self.data = data
  self.G, self.cache, self.nCache = nil, {}, 0
  self.pathsDirty, self.pathsAt, self.walksSince = false, nil, nil
  boundsCache = {}
end

---------------------------------------------------------------------------
-- A* on the graph, with a start and a goal off it
-- the k nodes of G on map m nearest to wx, wy within r yards, nearest first, into ids / ds (reused): their count
local function nearInto(G, m, wx, wy, r, k, ids, ds)
  local cm = G.cells[m]
  if not cm then return 0 end
  local cnt = 0
  local reach = floor(r / C.CELL) + 1
  local cx, cy = floor(wx / C.CELL), floor(wy / C.CELL)
  for i = cx - reach, cx + reach do
    for j = cy - reach, cy + reach do
      local list = cm[cellKey(i, j)]
      if list then
        for q = 1, #list do
          local n = list[q]
          local d = sqrt((G.wx[n] - wx) ^ 2 + (G.wy[n] - wy) ^ 2)
          if d <= r and (cnt < k or d < ds[cnt]) then
            local at = cnt < k and cnt + 1 or cnt
            cnt = at
            while at > 1 and ds[at - 1] > d do
              ids[at], ds[at] = ids[at - 1], ds[at - 1]
              at = at - 1
            end
            ids[at], ds[at] = n, d
          end
        end
      end
    end
  end
  return cnt
end

-- #114: nearInto's answer kept per point (on the graph; dropped when an edge is learned; C.NEAR_MEMO points, then
-- restart): a leg's ends are the ends of many legs, and the cell scan was most of a road walk's A*.
C.NEAR_MEMO = 2000
local function nearMemo(G, m, wx, wy, r, k, ids, ds)
  local M = G.nearM
  if not M or M.r ~= r or M.k ~= k or M.n >= C.NEAR_MEMO then
    M = { r = r, k = k, n = 0 }
    G.nearM = M
  end
  local byM = M[m]
  if not byM then byM = {}; M[m] = byM end
  local byX = byM[wx]
  if not byX then byX = {}; byM[wx] = byX end
  local e = byX[wy]
  if e then
    local cnt = e[1]
    for q = 1, cnt do ids[q], ds[q] = e[2 * q], e[2 * q + 1] end
    return cnt
  end
  local cnt = nearInto(G, m, wx, wy, r, k, ids, ds)
  e = { cnt }
  for q = 1, cnt do e[2 * q], e[2 * q + 1] = ids[q], ds[q] end
  byX[wy] = e
  M.n = M.n + 1
  return cnt
end

local function straight(a, b) return { { map = a.map, x = a.x, y = a.y }, { map = b.map, x = b.x, y = b.y } }, "straight" end

---------------------------------------------------------------------------
-- #67: each A* workspace (Roads.NewSearch) reuses its tables, so a search allocates nothing once they have grown: a
-- binary heap in two arrays (f, node), stamped gScore / came / closed / exit, start and goal nodes in small arrays.

-- #114: a search that pauses (every C.PAUSE_EVERY expansions, may yield the plan's coroutine) is never disturbed by
-- other workspaces. Roads.Route never pauses; every workspace takes the same steps, so the same answers.
C.PAUSE_EVERY = 400
C.JOB_PAUSE_EVERY = 50 -- #234: in the roads job (400 expansions ran about 7 client-ms on 5.1)
function Roads.NewSearch()
  -- #1020: the heap's push and pop are inlined in the hot loop (same sifts, same heap); squares by multiplication
  local hf, hn = {}, {}
  local search = 0 -- the search's number (the stamps below)
  local gS, gAt, came, closedAt, exitV, exitAt = {}, {}, {}, {}, {}, {}
  local startN, startD, goalN, goalD, ids = {}, {}, {}, {}, {}

    -- The path a -> b on graph G: points, how ("road" or "straight"), cost. Enters and leaves the graph at the nearest
    -- nodes (C.K, C.ENTER_YD); the straight line at the map's off-road price is always a candidate. most: node budget
    -- (default C.MAX_EXPAND; Roads.Walk's C.WALK_EXPAND). costOnly (Roads.Walk): nil, how, cost. offMin: Roads.RedOff's
  return function(G, a, b, most, costOnly, pause, offMin)
    local ax, ay, ai = Roads.World(a.map, a.x, a.y)
    local bx, by, bi = Roads.World(b.map, b.x, b.y)
    if not (ax and bx) or ai ~= bi then
      if costOnly then return nil, "straight", nil end
      local p, how = straight(a, b)
      return p, how, nil
    end
    local direct = sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
    local offA, offB = max(offOf(a.map), offMin or 0), max(offOf(b.map), offMin or 0)
    local best = direct * max(offA, offB)
    if not G or G.n == 0 then
      if costOnly then return nil, "straight", best end
      return straight(a, b), "straight", best
    end
    local ns = nearMemo(G, a.map, ax, ay, C.ENTER_YD, C.K, startN, startD)
    local ng = nearMemo(G, b.map, bx, by, C.ENTER_YD, C.K, goalN, goalD)
    if ns == 0 or ng == 0 then
      if costOnly then return nil, "straight", best end
      local p = straight(a, b)
      return p, "straight", best
    end
    search = search + 1
    local sid = search
    local hf, hn, gS, gAt, came, closedAt, exitV, exitAt = hf, hn, gS, gAt, came, closedAt, exitV, exitAt
    local hs = 0 -- the heap's size (entries past it are never read)
    for q = 1, ng do exitV[goalN[q]], exitAt[goalN[q]] = goalD[q] * offB, sid end -- node -> priced yards to the goal
    local wxs, wys, adjs = G.wx, G.wy, G.adj
    for q = 1, ns do
      local sn, c = startN[q], startD[q] * offA
      if gAt[sn] ~= sid or c < gS[sn] then
        gS[sn], gAt[sn] = c, sid
        came[sn] = 0
        local dx, dy = wxs[sn] - bx, wys[sn] - by
        local f = c + sqrt(dx * dx + dy * dy)
        hs = hs + 1
        local h = hs
        while h > 1 do
          local p = (h - h % 2) / 2
          local fp = hf[p]
          if fp <= f then break end
          hf[h], hn[h] = fp, hn[p]
          h = p
        end
        hf[h], hn[h] = f, sn
      end
    end
    local bestEnd, expanded = nil, 0
    local budget = most or C.MAX_EXPAND
    local J = Roads.JOB
    local every = (pause and J and J.Inside()) and C.JOB_PAUSE_EVERY or C.PAUSE_EVERY
    while hs > 0 do
      local f, n = hf[1], hn[1]
      local xf, xn = hf[hs], hn[hs]
      hs = hs - 1
      if hs > 0 then -- (the last entry sifts down from the root, a hole moved)
        local i = 1
        while true do
          local l = i + i
          local s, fs = i, xf
          if l <= hs then
            local fl = hf[l]
            if fl < fs then s, fs = l, fl end
            if l < hs then
              local fr = hf[l + 1]
              if fr < fs then s, fs = l + 1, fr end
            end
          end
          if s == i then break end
          hf[i], hn[i] = fs, hn[s]
          i = s
        end
        hf[i], hn[i] = xf, xn
      end
      if f >= best then break end -- nothing left can beat the best found (the straight line at first)
      if closedAt[n] ~= sid then
        closedAt[n] = sid
        expanded = expanded + 1
        if expanded > budget then break end
        if pause and expanded % every == 0 then pause() end
        local gn = gS[n]
        if exitAt[n] == sid and gn + exitV[n] < best then best, bestEnd = gn + exitV[n], n end
        local adj = adjs[n]
        for k = 1, #adj - 1, 2 do
          local m2 = adj[k]
          if closedAt[m2] ~= sid then
            local g2 = gn + adj[k + 1]
            if gAt[m2] ~= sid or g2 < gS[m2] then
              gS[m2], gAt[m2] = g2, sid
              came[m2] = n
              local dx, dy = wxs[m2] - bx, wys[m2] - by
              local f2 = g2 + sqrt(dx * dx + dy * dy)
              hs = hs + 1
              local h = hs
              while h > 1 do
                local p = (h - h % 2) / 2
                local fp = hf[p]
                if fp <= f2 then break end
                hf[h], hn[h] = fp, hn[p]
                h = p
              end
              hf[h], hn[h] = f2, m2
            end
          end
        end
      end
    end
    if not bestEnd then
      if costOnly then return nil, "straight", best end
      local p = straight(a, b)
      return p, "straight", best
    end
    if costOnly then return nil, "road", best end
    local n, nid = bestEnd, 0
    while n and n ~= 0 do
      nid = nid + 1
      ids[nid] = n
      n = came[n]
    end
    local pts = { { map = a.map, x = a.x, y = a.y } }
    local prev, ext = nil, G.ext
    for q = nid, 1, -1 do
      local id = ids[q]
      local p = { map = G.m[id], x = G.x[id], y = G.y[id] }
      if prev and ext[prev * HOP + id] then p.gap = true end
      pts[#pts + 1] = p
      prev = id
    end
    pts[#pts + 1] = { map = b.map, x = b.x, y = b.y }
    return pts, "road", best
  end
end
Roads.Route = Roads.NewSearch()

-- the locals the later parts use (Roads._)
Roads._.link, Roads._.nodeDist, Roads._.joinNode = link, nodeDist, joinNode
