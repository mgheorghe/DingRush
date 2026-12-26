-- Dungeon walking route (#849): shortest paths on the walk graph (DR.DungeonWalk, WalkData.lua) from your position
-- (#847) or the entrance to the next boss, then boss to boss in the run's order. One leg is drawn, as marching dots
-- (#1003, #1256): the one you walk now; a later one only while its boss is hovered.
local DR = DingRush
local D = DR.Dungeon

local sqrt, huge, floor, max, min, ipairs, pairs, type, tonumber, pcall = math.sqrt, math.huge, math.floor, math.max, math.min,
  ipairs, pairs, type, tonumber, pcall
local atan2 = math.atan2 or math.atan

-- Legs per kind (#1003): r, g, b, alpha, dot px, gap px (x the zoom factor); "down" legs are not drawn. The lead leg's
-- every CHEVRON-th dot is a chevron; dots on another plan level x OTHER_A; MARCH px/s toward the goal (0: still).
D.ROUTE = { next = { 1, 0.85, 0.1, 1, 5, 9 }, later = { 0.8, 0.8, 0.82, 0.6, 3, 15 }, CHEVRON = 4, ARROW_SIZE = 11,
  OTHER_A = 0.35, MARCH = 6, MAX = 500, MAX_DOTS = 400, MAX_ARROWS = 60,
  DOT_TEX = "Interface\\AddOns\\DingRush\\media\\MapDot", ARROW_TEX = "Interface\\AddOns\\DingRush\\media\\MapArrow" }
local RS = D.ROUTE
local MAX_SOURCES = 64 -- shortest-path trees kept per map (bosses, entrances and your last starts)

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

-- #901: a boss with no spawn or walk node (b.area, a sub-zone of AreaData.lua) stands at the centre of its largest box.
function D.BossAnchor(map, b)
  local bx = type(b) == "table" and b.area and D.MapAreaBoxes and D.MapAreaBoxes(map, b.area)
  if not bx then return nil end
  local at, big = 1, -1
  for i = 1, #bx - 3, 4 do
    local a = (bx[i + 2] - bx[i]) * (bx[i + 3] - bx[i + 1])
    if a > big then at, big = i, a end
  end
  return (bx[at] + bx[at + 2]) / 2, (bx[at + 1] + bx[at + 3]) / 2
end

-- #901: boss b's mark spot {x, y, z} on art a of map: its spawn, else its anchor at its sub-zone's level (D.ArtLevel),
-- else (#1101) its walk node: a boss the server spawns from code has no art spawn but a place on the walk graph.
function D.BossSpot(a, map, b)
  local spot = b.npc and a.bosses and a.bosses[b.npc]
  if spot then return spot end
  local x, y = D.BossAnchor(map, b)
  if not x then
    local g = DR.DungeonWalk and DR.DungeonWalk[tonumber(map)]
    local i = g and g.b and b.npc and g.b[tonumber(b.npc)]
    return i and { g.n[2 * i - 1], g.n[2 * i], g.z and g.z[i] } or nil
  end
  return { x, y, D.ArtLevel and D.ArtLevel(a, D.MapAreaBoxes(map, b.area), nil, map, x, y) or nil }
end

-- #1059: true when map's walk graph places boss npc by its room only (WalkData ap), so its mark and yards are rough.
function D.WalkApprox(map, npc)
  local g = DR.DungeonWalk and DR.DungeonWalk[tonumber(map)]
  return (npc and g and g.ap and g.ap[npc]) and true or false
end

-- st.route = {map, legs = {{nodes, yd, kind = "next" | "later" | "down", boss}}, nextYd}: the run's legs in boss order;
-- the lead leg (the next boss's, else the first to a boss still up) starts at your position (D.MapPos), the others at
-- the previous boss or the entrance. nil without a graph.
function D.RoutePlan(st)
  st.route = nil
  local map = st and st.e and tonumber(st.e.instance)
  local s = state(map)
  if not s or st.outer then return nil end
  local g = s.g
  local bn, seq = g.b or {}, {}
  local to = {} -- #901: only the bosses D:NextBoss names (plan); no spawn node: the node nearest the anchor
  for _, b in ipairs(st.bosses or {}) do
    local n = b.plan and (bn[b.npc] or D.WalkNearest(map, D.BossAnchor(map, b)))
    if n then seq[#seq + 1] = b; to[#seq] = n end
  end
  if #seq == 0 then return nil end
  local ok, px, py, _, _, pz = pcall(D.MapPos or function() end)
  local here = ok and px and D.WalkNearest(map, px, py) or nil
  if here and type(pz) == "number" and D.Pos and D.Pos.WalkNode then here = D.Pos.WalkNode(map, px, py, pz) or here end -- #1259: not a storey off
  local first, en, best = to[1], nil, huge
  for _, e in ipairs(g.en or {}) do
    local t = tree(s, e)
    if (t.dist[first] or huge) < best then en, best = e, t.dist[first] end
  end
  local lead
  for k, b in ipairs(seq) do
    if b.next then lead = k; break end
    if not (lead or b.down) then lead = k end
  end
  local legs, nextYd, from = {}, nil, en or first
  for k, b in ipairs(seq) do
    local kind = b.down and "down" or (b.next and "next" or "later")
    local a = (k == lead and here) or from
    local path, yd = D.WalkPath(map, a, to[k])
    if path then
      legs[#legs + 1] = { nodes = path, yd = yd, kind = kind, boss = b }
      if kind == "next" then nextYd = yd end
    end
    from = to[k]
  end
  st.route = { map = map, legs = legs, nextYd = nextYd }
  return st.route
end

-- The one leg the map draws (#1256): the next boss's, else the first to a boss still up; nil when none.
function D.RouteLead(r)
  local first
  for _, leg in ipairs(r and r.legs or {}) do
    if leg.kind == "next" then return leg end
    if not first and leg.kind ~= "down" then first = leg end
  end
  return first
end

-- Liang-Barsky: the part t0..t1 of segment (x1, y1)-(x2, y2) inside 0..w x 0..h, nil when none.
local function edge(p, q, t0, t1)
  if p == 0 then if q < 0 then return nil end return t0, t1 end
  local r = q / p
  if p < 0 then if r > t1 then return nil end return max(t0, r), t1 end
  if r < t0 then return nil end
  return t0, min(t1, r)
end
local function clip(x1, y1, x2, y2, w, h)
  local dx, dy = x2 - x1, y2 - y1
  local t0, t1 = edge(-dx, x1, 0, 1)
  if t0 then t0, t1 = edge(dx, w - x1, t0, t1) end
  if t0 then t0, t1 = edge(-dy, y1, t0, t1) end
  if t0 then t0, t1 = edge(dy, h - y1, t0, t1) end
  if t0 and t1 > t0 then return t0, t1 end
end

-- D.RouteDashes(pos, len, on, per) -> {d1, e1, d2, e2, ...}: the drawn spans of a piece len long starting pos along its
-- leg, dashes on of every per (per nil: one span); the phase is carried, never re-derived by %, so it always ends (#881).
function D.RouteDashes(pos, len, on, per)
  if not (len and len > 0) then return {} end
  if not per or per <= 0 or not on or on >= per then return { 0, len } end
  local out, d, ph, n = {}, 0, pos % per, 0
  while d < len and n < 10000 do
    n = n + 1
    local e
    if ph < on - 1e-9 then
      e = min(len, d + max(on - ph, 1e-6))
      out[#out + 1] = d; out[#out + 1] = e
    else
      e = min(len, d + max(per - ph, 1e-6))
    end
    ph, d = ph + (e - d), e
    if ph >= per - 1e-9 then ph = 0 end
  end
  return out
end

-- The plan level of walk node i (cached per plan; nil without a plan).
local nodeLv = { plan = false }
local function levelOf(plan, g, i)
  if not plan then return nil end
  if nodeLv.plan ~= plan or nodeLv.g ~= g then
    for k in pairs(nodeLv) do nodeLv[k] = nil end
    nodeLv.plan, nodeLv.g = plan, g
  end
  local L = nodeLv[i]
  if L == nil then
    L = D.PlanLevelAt and D.PlanLevelAt(plan, g.n[2 * i - 1], g.n[2 * i], g.z and g.z[i]) or false
    nodeLv[i] = L
  end
  return L or nil
end

-- Pooled record r of list (k-th) or a new one.
local function slot(list, k)
  local r = list[k]
  if not r then r = {}; list[k] = r end
  return r
end

-- A dot (kind's style, alpha al) at x, y.
local function dot(c, S, x, y, st, size, al, other)
  local k = S.nd + 1
  local t = S.dotPool[k]
  if not t then t = c:CreateTexture(nil, "ARTWORK", nil, 5); t:SetTexture(RS.DOT_TEX); S.dotPool[k] = t end
  S.nd = k
  t:SetSize(size, size); t:SetVertexColor(st[1], st[2], st[3], al)
  t:ClearAllPoints(); t:SetPoint("CENTER", c, "TOPLEFT", x, -y); t:Show()
  local r = slot(S.dots, k)
  r[1], r[2], r[3], r[4], r[5], r[6] = x, y, S.kind, size, al, other
end

-- A chevron (MapArrow points right at angle 0) at x, y turned to angle (radians, counter-clockwise).
local function chevron(c, S, x, y, angle, size, st, al)
  local k = S.na + 1
  local t = S.arrowPool[k]
  if not t then t = c:CreateTexture(nil, "ARTWORK", nil, 6); t:SetTexture(RS.ARROW_TEX); S.arrowPool[k] = t end
  S.na = k
  t:SetSize(size, size); t:SetVertexColor(st[1], st[2], st[3], al)
  t:ClearAllPoints(); t:SetPoint("CENTER", c, "TOPLEFT", x, -y)
  local turn = DR.Map and DR.Map.Turn
  if turn then turn(t, angle) elseif t.SetRotation then t:SetRotation(angle) end
  t:Show()
  local r = slot(S.arrows, k)
  r[1], r[2], r[3], r[4], r[5] = x, y, angle, S.kind, size
end

-- One leg as dots every gap px (screen) from the march phase, the lead leg's every CHEVRON-th a chevron; dots off your
-- plan level (or band without a plan) dimmed; S.lines records the clipped path pieces.
local function legDraw(c, S, leg, g, toPx, w, h, z)
  local st = RS[leg.kind]
  if not st then return end
  S.kind = leg.kind
  local n, p, pos, gz = g.n, leg.nodes, 0, g.z
  local gap, size = st[6] * z, st[5] * z
  local at, cnt, chev = S.phase % gap, 0, leg == S.lead and RS.CHEVRON or nil
  local q0, q1 = 1, #p
  if S.floor then -- #1259: only the stretch on the floor shown, and half the step off it (the stairs)
    q0, q1 = D.PaintRun(S.paint, g, p, S.floor)
    if not q0 then return end
  end
  for q = q0, min(q1, #p - 1) do
    local a, b = p[q], p[q + 1]
    local x1, y1 = toPx(n[2 * a - 1], n[2 * a], gz and gz[a])
    local x2, y2 = toPx(n[2 * b - 1], n[2 * b], gz and gz[b])
    if not (x1 and x2) then return end
    if q == q1 then x2, y2 = (x1 + x2) / 2, (y1 + y2) / 2 end
    local dx, dy = x2 - x1, y2 - y1
    local len = sqrt(dx * dx + dy * dy)
    local la, lb, band = levelOf(S.plan, g, a), levelOf(S.plan, g, b), 0
    if S.floor then
      band = 0
    elseif S.plan then
      band = (la == S.active or lb == S.active) and 0 or 1
    elseif gz and D.ArtBand then
      band = D.ArtBand(((gz[a] or 0) + (gz[b] or 0)) / 2, S.lz)
    end
    local al = st[4] * (band == 0 and 1 or RS.OTHER_A)
    local t0, t1 = clip(x1, y1, x2, y2, w, h)
    if t0 and S.k < RS.MAX then
      S.k = S.k + 1
      local r = slot(S.lines, S.k)
      r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9] = x1 + dx * t0, y1 + dy * t0, x1 + dx * t1, y1 + dy * t1,
        S.kind, size, al, band, leg.boss and leg.boss.npc
    end
    local ang = atan2(-dy, dx)
    while len > 0 and at <= pos + len and S.nd < RS.MAX_DOTS do
      local t = (at - pos) / len
      local x, y = x1 + dx * t, y1 + dy * t
      cnt = cnt + 1
      if x >= 0 and y >= 0 and x <= w and y <= h then
        if chev and cnt % chev == 0 and S.na < RS.MAX_ARROWS then
          chevron(c, S, x, y, ang, RS.ARROW_SIZE * z, st, al)
        else
          dot(c, S, x, y, st, size, al, band ~= 0)
        end
      end
      at = at + gap
    end
    pos = pos + len
  end
end

-- The canvas's reused draw state (no garbage per repaint).
local function stateOf(c)
  local S = rawget(c, "routeS")
  if S then return S end
  S = { dotPool = {}, arrowPool = {}, lines = {}, dots = {}, arrows = {}, phase = 0, drawn = 0 }
  c.routeS, c.routeDotPool, c.routeArrowPool, c.routeLines, c.routeDots, c.routeArrows = S, S.dotPool, S.arrowPool,
    S.lines, S.dots, S.arrows
  return S
end

-- Route r into c by toPx(x, y, z) in w x h px at zoom z; records c.routeLines {x1, y1, x2, y2, kind, dot size, alpha,
-- band, npc}, c.routeDots {x, y, kind, size, alpha, other} and c.routeArrows {x, y, angle, kind, size}; lz, plan, active
-- place the dimmed dots, paint and floorNo (#1259) leave only that floor's stretch; only D.RouteLead's leg and the hovered npc's (#902) are drawn. Returns the path pieces drawn.
function D.RouteDraw(c, r, toPx, w, h, z, lz, hover, plan, active, paint, floorNo)
  local S = stateOf(c)
  S.k, S.nd, S.na, S.lz, S.plan, S.active = 0, 0, 0, lz, plan, active
  S.paint, S.floor = paint, paint and floorNo or nil
  S.r, S.toPx, S.w, S.h, S.z, S.hover, S.drawn = r, toPx, w, h, z, hover, S.phase
  local g = r and DR.DungeonWalk and DR.DungeonWalk[r.map]
  S.lead = g and D.RouteLead(r) or nil
  if g and toPx then
    local lead = S.lead
    for pass = 1, 2 do -- the lead leg last, on top
      for _, leg in ipairs(r.legs) do
        local b = leg.boss
        local shown = leg == lead or (hover ~= nil and b ~= nil and b.npc == hover)
        if shown and (leg == lead) == (pass == 2) then legDraw(c, S, leg, g, toPx, w, h, z or 1) end
      end
    end
  end
  for i = S.k + 1, #S.lines do S.lines[i] = nil end
  for i = S.nd + 1, #S.dots do S.dots[i] = nil end
  for i = S.na + 1, #S.arrows do S.arrows[i] = nil end
  for i = S.nd + 1, #S.dotPool do S.dotPool[i]:Hide() end
  for i = S.na + 1, #S.arrowPool do S.arrowPool[i]:Hide() end
  return S.k
end

-- The march: while c is shown the phase grows MARCH px/s and the dots are redrawn each whole pixel.
local function marcher(c)
  if rawget(c, "routeMarch") or type(CreateFrame) ~= "function" then return end
  local f = CreateFrame("Frame", nil, c)
  c.routeMarch = f
  if not f.SetScript then return end
  f:SetScript("OnUpdate", function(_, dt)
    local S = rawget(c, "routeS")
    if not (S and S.r and RS.MARCH > 0) then return end
    S.phase = S.phase + (dt or 0) * RS.MARCH
    if S.phase - S.drawn >= 1 then
      D.RouteDraw(c, S.r, S.toPx, S.w, S.h, S.z, S.lz, S.hover, S.plan, S.active, S.paint, S.floor)
    end
  end)
end

-- The route on the art canvas c at view v (D.ArtLayout calls it, so pan and zoom move it; sizes follow the zoom).
function D.RouteLayout(c, v)
  local hv = rawget(c, "hover")
  marcher(c)
  return D.RouteDraw(c, v and rawget(c, "route"), D.MapToPx, v and v.w or 0, v and v.h or 0, D.ArtScale and D.ArtScale(v) or 1,
    v and v.lz, hv and hv.npc, v and v.plan, v and v.active, v and v.paint, v and v.floor)
end
