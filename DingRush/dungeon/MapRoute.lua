-- Dungeon walking route (#849): shortest paths on the walk graph (DR.DungeonWalk, WalkData.lua) from your position
-- (#847) or the entrance to the next boss, then boss to boss in the run's order, drawn as dotted lines over the map.
local _, DR = ...
local D = DR.Dungeon

local sqrt, huge, floor, max, ipairs, type, tonumber, pcall = math.sqrt, math.huge, math.floor, math.max, ipairs, type,
  tonumber, pcall
local bridgeSet

-- Dots per leg kind: colour, alpha, size and spacing in pixels; a bridge (a jump the spawns don't trace) gets SPARSE x spacing.
D.ROUTE_DOT = { next = { 1, 0.82, 0, 1, 6, 9 }, later = { 0.95, 0.95, 0.95, 0.55, 4, 12 },
  down = { 0.5, 0.5, 0.5, 0.45, 4, 12 }, SPARSE = 2.5, MAX = 600, TEX = "Interface\\COMMON\\Indicator-Gray" }
local DOT = D.ROUTE_DOT
local MAX_SOURCES = 64 -- shortest-path trees kept per map (bosses, entrances and your last starts)

local bridges = {} -- [map] = {g, set = {["a:b"] = true}}
bridgeSet = function(map, g)
  local b = bridges[map]
  if b and b.g == g and b.x == g.x then return b.set end
  local set, x = {}, g.x or {}
  for k = 1, #x - 1, 2 do set[x[k] .. ":" .. x[k + 1]] = true end
  bridges[map] = { g = g, x = g.x, set = set }
  return set
end

local graphs = {} -- [map] = {g, adj = {[node] = {j, yards, ...}}, trees = {[source] = {dist, prev}}, n = trees kept}

local function state(map)
  local g = map and DR.DungeonWalk and DR.DungeonWalk[map]
  if type(g) ~= "table" or type(g.n) ~= "table" then return nil end
  local s = graphs[map]
  if s and s.g == g then return s end
  local n, e, adj = g.n, g.e or {}, {}
  for k = 1, #e - 1, 2 do
    local i, j = e[k], e[k + 1]
    local d = sqrt((n[2 * i - 1] - n[2 * j - 1]) ^ 2 + (n[2 * i] - n[2 * j]) ^ 2)
    local a, b = adj[i] or {}, adj[j] or {}
    adj[i], adj[j] = a, b
    a[#a + 1], a[#a + 2] = j, d
    b[#b + 1], b[#b + 2] = i, d
  end
  s = { g = g, adj = adj, trees = {}, n = 0 }
  graphs[map] = s
  return s
end

-- Dijkstra from node src over the whole graph (a binary heap): dist and prev per node.
local function tree(s, src)
  local t = s.trees[src]
  if t then return t end
  if s.n >= MAX_SOURCES then s.trees, s.n = {}, 0 end
  local dist, prev, heap, hn = { [src] = 0 }, {}, { src }, 1
  local function less(a, b) return dist[heap[a]] < dist[heap[b]] end
  while hn > 0 do
    local i = heap[1]
    heap[1] = heap[hn]; heap[hn] = nil; hn = hn - 1
    local p = 1
    while true do
      local l, r, m = 2 * p, 2 * p + 1, p
      if l <= hn and less(l, m) then m = l end
      if r <= hn and less(r, m) then m = r end
      if m == p then break end
      heap[p], heap[m] = heap[m], heap[p]; p = m
    end
    local a, di = s.adj[i], dist[i]
    for k = 1, a and #a or 0, 2 do
      local j, nd = a[k], di + a[k + 1]
      if nd < (dist[j] or huge) then
        dist[j], prev[j] = nd, i
        hn = hn + 1; heap[hn] = j
        local c = hn
        while c > 1 and dist[heap[c]] < dist[heap[floor(c / 2)]] do
          local up = floor(c / 2)
          heap[c], heap[up] = heap[up], heap[c]; c = up
        end
      end
    end
  end
  t = { dist = dist, prev = prev }
  s.trees[src] = t
  s.n = s.n + 1
  return t
end

-- The node of map's graph nearest world (x, y), and its distance in yards.
function D.WalkNearest(map, x, y)
  local s = state(map)
  if not s or type(x) ~= "number" or type(y) ~= "number" then return nil end
  local n, best, bd = s.g.n, nil, huge
  for i = 1, #n / 2 do
    local d = (n[2 * i - 1] - x) ^ 2 + (n[2 * i] - y) ^ 2
    if d < bd then best, bd = i, d end
  end
  return best, best and sqrt(bd)
end

-- The walk from node a to node b on map's graph: {node, ...} and its yards; nil when they don't connect.
function D.WalkPath(map, a, b)
  local s = state(map)
  if not (s and a and b) then return nil end
  local t = tree(s, a)
  local yd = t.dist[b]
  if not yd then return nil end
  local path, i = {}, b
  while i do path[#path + 1] = i; i = t.prev[i] end
  for k = 1, floor(#path / 2) do path[k], path[#path + 1 - k] = path[#path + 1 - k], path[k] end
  return path, yd
end

-- st.route = {map, legs = {{nodes, yd, kind = "next" | "later" | "down", boss}}, nextYd}: the run's legs in boss order;
-- the next boss's leg starts at your position (D.MapPos), else at the previous boss or the entrance. nil without a graph.
function D.RoutePlan(st)
  st.route = nil
  local map = st and st.e and tonumber(st.e.instance)
  local s = state(map)
  if not s or st.outer then return nil end
  local g = s.g
  local bn, seq = g.b or {}, {}
  for _, b in ipairs(st.bosses or {}) do
    if b.npc and bn[b.npc] then seq[#seq + 1] = b end
  end
  if #seq == 0 then return nil end
  local ok, px, py = pcall(D.MapPos or function() end)
  local here = ok and px and D.WalkNearest(map, px, py) or nil
  local first, en, best = bn[seq[1].npc], nil, huge
  for _, e in ipairs(g.en or {}) do
    local t = tree(s, e)
    if (t.dist[first] or huge) < best then en, best = e, t.dist[first] end
  end
  local legs, nextYd, from = {}, nil, en or first
  for _, b in ipairs(seq) do
    local to = bn[b.npc]
    local kind = b.down and "down" or (b.next and "next" or "later")
    local a = (kind == "next" and here) or from
    local path, yd = D.WalkPath(map, a, to)
    if path then
      legs[#legs + 1] = { nodes = path, yd = yd, kind = kind, boss = b }
      if kind == "next" then nextYd = yd end
    end
    from = to
  end
  st.route = { map = map, legs = legs, nextYd = nextYd }
  return st.route
end

-- Dots of route r into frame c with toPx(x, y) -> px, py (world yards to pixels from c's top-left), w x h pixels:
-- an even spacing along each leg, kept across its bends; textures pooled in c.routePool. Returns the dot count.
function D.RouteDots(c, r, toPx, w, h)
  local list = rawget(c, "routeDots") or {}
  local pool = rawget(c, "routePool") or {}
  c.routeDots, c.routePool = list, pool
  local k = 0
  local g = r and DR.DungeonWalk and DR.DungeonWalk[r.map]
  if g and toPx then
    local n, br = g.n, bridgeSet(r.map, g)
    for pass = 1, 2 do -- the next leg last, on top
      for _, leg in ipairs(r.legs) do
        if (leg.kind == "next") == (pass == 2) and k < DOT.MAX then
          local st, p, carry = DOT[leg.kind], leg.nodes, 0
          for q = 1, #p - 1 do
            local a, b = p[q], p[q + 1]
            local x1, y1 = toPx(n[2 * a - 1], n[2 * a])
            local x2, y2 = toPx(n[2 * b - 1], n[2 * b])
            if not (x1 and x2) then break end
            local gap = st[6] * ((br[a .. ":" .. b] or br[b .. ":" .. a]) and DOT.SPARSE or 1)
            local len = sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
            local t = carry
            while t <= len and k < DOT.MAX do
              local x, y = x1 + (x2 - x1) * t / max(len, 1e-9), y1 + (y2 - y1) * t / max(len, 1e-9)
              if x >= 0 and y >= 0 and x <= w and y <= h then
                k = k + 1
                local tx = pool[k]
                if not tx then tx = c:CreateTexture(nil, "ARTWORK"); tx:SetTexture(DOT.TEX); pool[k] = tx end
                tx:SetVertexColor(st[1], st[2], st[3], st[4])
                tx:SetSize(st[5], st[5])
                tx:ClearAllPoints(); tx:SetPoint("CENTER", c, "TOPLEFT", x, -y); tx:Show()
                local d = list[k] or {}
                list[k] = d
                d[1], d[2], d[3] = x, y, leg.kind
              end
              t = t + gap
            end
            carry = t - len
          end
        end
      end
    end
  end
  for i = k + 1, #list do list[i] = nil end
  for i = k + 1, #pool do pool[i]:Hide() end
  return k
end

-- The route on the art canvas c at view v (D.ArtLayout calls it, so pan and zoom move the dots).
function D.RouteLayout(c, v)
  return D.RouteDots(c, v and rawget(c, "route"), D.MapToPx, v and v.w or 0, v and v.h or 0)
end
