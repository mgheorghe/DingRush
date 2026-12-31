-- Travel network, part 2/4: the graph (links from the data tables and plugins, nodes, edges) and its Dijkstra rows.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local TN = DR.TravelNet
local S = TN._
local floor, min, max, huge, pairs, ipairs, type, tonumber, tinsert = math.floor, math.min, math.max, math.huge, pairs, ipairs, type, tonumber, table.insert
local DEF, K, PD, cost, inPlan, side = S.DEF, S.K, S.PD, S.cost, S.inPlan, S.side
local farF, here, walkOf, keyOf, known, signature = S.farF, S.here, S.walkOf, S.keyOf, S.known, S.signature

-- The graph. DingRush_Data_Travel (tools/plugin_travel.py, GPL-3.0, LoadOnDemand) sets DR.TRAVEL_PLUGIN = { borders,
-- links } and the flight joins (#308); asked for once, else DR.TRAVEL_PLUGIN stays whatever was set.
local pluginTried
local function plugin()
  if DR.TRAVEL_PLUGIN == nil and not pluginTried then
    pluginTried = true
    local load = (C_AddOns and C_AddOns.LoadAddOn) or LoadAddOn
    if load then DR.Perf.Load(load, "DingRush_Data_Travel") end
  end
  local P = DR.TRAVEL_PLUGIN
  return type(P) == "table" and P or nil
end
local function pairKey(a, b)
  if a > b then a, b = b, a end
  return a .. ":" .. b
end

-- Boats and zeppelins, one link per id, from up to two tables in this order: TRAVEL_DATA.links (MIT core, #175),
-- DR.TRAVEL_PLUGIN.links (GPL-3.0, cMaNGOS cycles). #698: the plugin's hand table is gone. GPL values are read
-- at runtime only and fill only what the core lacks; the core also has TRAVEL_DATA.docks and .rides.
local function boatK(D, k, dflt)
  local b = type(D) == "table" and type(D.boat) == "table" and D.boat or nil
  return (b and tonumber(b[k])) or dflt
end
local function sideOf(s) return (s == "A" or s == "H") and s or false end
local function endOf(map, x, y, name)
  map, x, y = tonumber(map), tonumber(x), tonumber(y)
  if not (map and x and y) then return nil end
  return { map, x, y, name }
end
-- every link -> { {id, mode, side, both, wait, ride, a, b, cycle, dwell, from, core, how} }; an end with no spot: no edge.
-- Wait: half the cycle, else the row's. Ride: recorded, else the core's, else half the cycle less the dwell (#690: the
-- row's, else boat.dwell) or straight at BOAT_SPEED, else the row's.
local function linkRows(D, P)
  local out, byId = {}, {}
  local function take(id, mode, side, both, wait, ride, a, b, cycle, from, dwell)
    if type(id) ~= "string" then return end
    local r = byId[id]
    if not r then
      r = { id = id, mode = mode, side = side, both = both and true or false, wait = tonumber(wait),
        ride = tonumber(ride), a = a, b = b, from = from, core = from == "core" }
      byId[id] = r
      out[#out + 1] = r
    else
      r.a, r.b = r.a or a, r.b or b
      r.wait, r.ride = r.wait or tonumber(wait), r.ride or tonumber(ride)
      if both and not r.core then r.both = true end
    end
    cycle = tonumber(cycle)
    if cycle and cycle > 0 and not r.cycle then r.cycle = cycle end
    r.dwell = r.dwell or tonumber(dwell)
  end
  for _, l in ipairs(type(D.links) == "table" and D.links or NO_LIST) do
    take(l[1], l[2], sideOf(l[3]), l[4], l[5], l[6], endOf(l[7], l[8], l[9], l[10]), endOf(l[11], l[12], l[13], l[14]),
      l[15], "core", l[16])
  end
  for _, l in ipairs(P and type(P.links) == "table" and P.links or NO_LIST) do
    take(l[1], l[2], sideOf(l[3]), l[4], l[5], l[6], endOf(l[7], l[8], l[9], l[10]), endOf(l[11], l[12], l[13], l[14]),
      l[17], "travel")
  end
  for _, d in ipairs(type(D.docks) == "table" and D.docks or NO_LIST) do
    local r = byId[d[1]]
    if r and (d[2] == "a" or d[2] == "b") and not r[d[2]] then r[d[2]] = endOf(d[3], d[4], d[5], d[6]) end
  end
  local rec = {}
  for _, m in ipairs(type(D.rides) == "table" and D.rides or NO_LIST) do
    if type(m[1]) == "string" and tonumber(m[2]) then rec[m[1]] = tonumber(m[2]) end
  end
  local speed, dwell = boatK(D, "speed", K.BOAT_SPEED), boatK(D, "dwell", 0)
  for _, r in ipairs(out) do
    if r.cycle and not (r.core and r.wait) then r.wait = r.cycle / 2 end
    r.wait = r.wait or 0
    if rec[r.id] then
      r.ride, r.how = rec[r.id], "measured"
    elseif r.core and r.ride and r.ride > 0 then
      r.how = "row"
    elseif r.cycle then
      r.ride, r.how = max(10, r.cycle / 2 - (r.dwell or dwell)), "cycle"
      local d = (r.mode == "boat" or r.mode == "zeppelin") and r.a and r.b
        and PD({ map = r.a[1], x = r.a[2], y = r.a[3] }, { map = r.b[1], x = r.b[2], y = r.b[3] }) or nil
      if d and speed > 0 and d / speed < r.ride then r.ride, r.how = max(10, d / speed), "distance" end
    else
      r.ride, r.how = r.ride or 0, "row"
    end
  end
  return out
end

-- The graph: nodes are border ends, docks and flight masters per walking area (keyOf). Edges: walks within an area
-- (walkOf), borders (extra seconds), rides (dock wait + ride; boats, zeppelins, tram, portals) and flights to flight
-- masters whose taxi node you know (K.FLY_TAKE + TN.FlightSec).
local function build(D, sig)
  local mySide = side()
  local nodes, byKey, adj, bordered = {}, {}, {}, {}
  local function node(map, x, y, kind, name, extra)
    local n = { map = map, x = x, y = y, kind = kind, name = name, key = keyOf(D, map, x, y) }
    if extra then for k, v in pairs(extra) do n[k] = v end end
    nodes[#nodes + 1] = n
    local i = #nodes
    adj[i] = {}
    local list = byKey[n.key]
    if not list then list = {}; byKey[n.key] = list end
    list[#list + 1] = i
    return i
  end
  -- yd: the yards walked along a walk edge, for Path's legs
  local function edge(i, j, sec, mode, name, yd, words)
    tinsert(adj[i], { j, sec, mode, name, yd, words })
  end
  local C = cost()
    -- the data plugin only ADDS: a zone pair or link id the core has keeps the core's; its borders carry K.DERIVED_PEN
  local P = plugin()
  local function addBorder(b)
    local kind = b[9]
    local pen = (kind and kind ~= "walked" and kind ~= "hand") and (1 - min(1, max(0, tonumber(b[10]) or 0.3))) * K.DERIVED_PEN or 0
    local i = node(b[1], b[2], b[3], "border", b[8], { evidence = kind, conf = b[10] })
    local j = node(b[4], b[5], b[6], "border", b[8], { evidence = kind, conf = b[10] })
    local extra = tonumber(b[7]) or 0
        -- kept only when both ends are at one place on the client's maps, so mismatched data is never a shortcut
    local d = PD(nodes[i], nodes[j])
    if d and d <= max(K.BORDER_YD, extra * S.footRun(C)) then
      edge(i, j, extra + pen, "walk", b[8], d)
      edge(j, i, extra + pen, "walk", b[8], d)
      bordered[nodes[i].key], bordered[nodes[j].key] = true, true
    end
  end
  local function addLink(l)
    local s = l.side
    if l.a and l.b and (not s or s == mySide) then
      local i = node(l.a[1], l.a[2], l.a[3], "dock", l.a[4], { link = l.id })
      local j = node(l.b[1], l.b[2], l.b[3], "dock", l.b[4], { link = l.id })
      local sec = l.wait + l.ride
      edge(i, j, sec, l.mode, l.id)
      if l.both then edge(j, i, sec, l.mode, l.id) end
            -- a dock walls its zone in, but not a zone of TRAVEL_DATA.open (#175)
      local open = type(D.open) == "table" and D.open or {}
      for _, n in ipairs({ i, j }) do
        if not open[nodes[n].key] then bordered[nodes[n].key] = true end
      end
    end
  end
  local pairs_ = {}
  for _, b in ipairs(D.borders or NO_LIST) do
    pairs_[pairKey(b[1], b[4])] = true
    addBorder(b)
  end
  -- every link once (linkRows): the core's ids first, then the plugin's borders, then the plugins' links (node order)
  local links = linkRows(D, P)
  for _, l in ipairs(links) do if l.core then addLink(l) end end
  if P then
    for _, b in ipairs(P.borders or NO_LIST) do
      local k = pairKey(b[1], b[4])
      if not pairs_[k] then pairs_[k] = true; addBorder(b) end
    end
  end
  for _, l in ipairs(links) do if not l.core then addLink(l) end end
  local byName, byTown = known()
  local fms = {}
  for _, f in ipairs(D.fms or NO_LIST) do
    if type(f[5]) == "string" and f[5]:find(mySide, 1, true) then
      local name = f[6]
      local town = type(name) == "string" and (name:match("^([^,]+)") or name) or nil
      local i = node(f[2], f[3], f[4], "fm", name, { npc = f[1], known = (byName[name] or (town and byTown[town])) and true or false })
      fms[#fms + 1] = i
    end
  end
  -- #486: a verified zone trick is a one-way edge (route/travelnet/Tricks.lua); its ends wall no zone in
  for _, t in ipairs(TN.TrickEdges and TN.TrickEdges(mySide) or NO_LIST) do
    local i = node(t.a[1], t.a[2], t.a[3], "trick", nil, { trick = t.id })
    local j = node(t.b[1], t.b[2], t.b[3], "trick", nil, { trick = t.id })
    edge(i, j, t.sec, "trick", t.id, nil, t.words)
  end
  -- walks inside an area: every pair of its nodes, along the road where one is known (Roads.Walk, cached)
  local sf = farF()
  local danger, dg = TN.DangerOf and TN.DangerOf() or nil, nil -- #1504: a camp above you on the way; dg[i][j]: its s
  if danger then
    dg = {}
    for i = 1, #nodes do dg[i] = {} end
  end
    -- (in the roads job a pause between two walks too)
  local RJ = DR.Roads and DR.Roads.JOB
  local pz = RJ and RJ.Inside() and RJ.pause or nil
  for _, list in pairs(byKey) do
    for a = 1, #list do
      for b = a + 1, #list do
        if pz then pz() end
        local i, j = list[a], list[b]
        local d = PD(nodes[i], nodes[j])
        if d then
          local yd, s = walkOf(nodes[i], nodes[j], d, sf)
          local x = danger and danger(nodes[i], nodes[j]) or 0
          if x > 0 then s, dg[i][j], dg[j][i] = s + x, x, x end
          edge(i, j, s, "walk", nil, yd)
          edge(j, i, s, "walk", nil, yd)
        end
      end
    end
  end
  -- flights: to a flight master you know, from any of your faction's (you learn the one you start from); measured,
  -- else along the client's paths through the nodes you know (#278), else the prior (TN.FlightSec)
  local T = DR.TravelTaxi
  local function knows(nm) return byName[nm] or byTown[nm:match("^([^,]+)") or nm] end
  for _, i in ipairs(fms) do
    local from = T and T.From(D, mySide, nodes[i].name, knows) or nil
    for _, j in ipairs(fms) do
      if i ~= j and nodes[j].known and nodes[i].name ~= nodes[j].name then
        local s = TN.FlightSec(nodes[i], nodes[j], from)
        if s then edge(i, j, K.FLY_TAKE + s, "flight", nodes[j].name) end
      end
    end
  end
  TN.stats.builds = TN.stats.builds + 1
  -- key: what it was built for (signature()); sig: that and the build's number (TN.Way's cache goes with the graph)
  return { nodes = nodes, byKey = byKey, adj = adj, bordered = bordered, rows = {}, key = sig, danger = dg,
    sig = sig .. "|" .. TN.stats.builds, side = mySide, run = S.footRun(C), links = links }
end

-- the client's maps, the distance function and the data: a changed stub (tests) or new data is a new graph. Inside a
-- live plan the graph is checked once. In a frame (DR.Roads.Async) a graph to make goes to the roads job; the graph
-- before answers meanwhile. The live plan has it made first, in its own slices (TN.Ready).
local failedSig
local row -- (below: Dijkstra rows)
local function stale(D, sig, wp, pd, P)
  return not S.G or S.G.key ~= sig or S.G.wp ~= wp or S.G.pd ~= pd or S.G.data ~= D or S.G.plug ~= P
end
-- #1008 (debug counts): which part of what the graph was built for moved (signature()'s parts, in order)
local SIG_PARTS = { "side", "mount", "run", "path", "taxi", "fly", "trick" }
local function whyStale(D, sig, P)
  local G = S.G
  if not G then return "first" end
  if G.key ~= sig then
    local a, b = {}, {}
    for v in (G.key .. "|"):gmatch("([^|]*)|") do a[#a + 1] = v end
    for v in (sig .. "|"):gmatch("([^|]*)|") do b[#b + 1] = v end
    for i = 1, max(#a, #b) do if a[i] ~= b[i] then return SIG_PARTS[i] or "trick" end end
  end
  if G.data ~= D then return "data" end
  if G.plug ~= P then return "plugin" end
  return "client"
end
local function graph()
  local D = DR.TRAVEL_DATA
  if type(D) ~= "table" then return nil end
  local p = inPlan()
  if p and S.G and p.tnGraph == S.G then return S.G end
  local wp, pd = C_Map and C_Map.GetWorldPosFromMapPos, DR.Nav and DR.Nav.PointDistance
  local P = plugin() -- (before the signature: its camps are in it, #1504)
  local sig = signature()
  if stale(D, sig, wp, pd, P) then
    local R = DR.Roads
    local J = R and R.JOB
    if J and R.Async() and not S.over then
      if failedSig ~= sig then J.Want("tngraph", "tngraph", nil, nil, TN.GraphTask) end
      return S.G
    end
    if J and J.Log() then J.Built("travel", whyStale(D, sig, P)) end
    S.building = here() -- (its walks are priced along the road whatever the plan's A* budget)
    local okB, g
    if J and J.Inside() then
      failedSig = sig -- (a build that raises in the job is not tried again for this signature)
      okB, g = true, build(D, sig)
      failedSig = nil
    else
      okB, g = pcall(build, D, sig)
    end
    S.building = nil
    if not okB then error(g, 0) end
        -- #203: a graph made again in the job comes in with its rows made
    if S.G and J and J.Inside() then
      for s = 1, #g.nodes do
        row(g, s, J.pause)
        J.pause()
      end
    end
    S.G = g
    S.G.wp, S.G.pd, S.G.data, S.G.plug = wp, pd, D, P
    S.cache, S.nCache, S.rcache, S.nR = {}, 0, {}, 0
  end
  if p then p.tnGraph = S.G end
  return S.G
end
-- #114: the graph in use now, without making one
function TN.Current() return S.G end
-- #1510: is there no graph yet and is the roads job making one (till then a place over the sea is not known)
function TN.Waits()
  local R = DR.Roads
  return R ~= nil and R.JOB ~= nil and R.Async() and not S.over and graph() == nil and R.JOB.Pending("tngraph") or false
end
function TN.GraphTask()
  local R = DR.Roads
  if R and R.GraphStale and R:GraphStale() then R:BuildNow(R.JOB.pause) end
  local g = graph()
    -- (its rows made here too, one a pause)
  if g then TN.WarmRows(g, R and R.JOB and R.JOB.pause) end
end
-- #114: the live plan, at its start: the road graph and the travel network's made first, in the roads job run in the
-- plan's slices (budget(): ms left; wait(): yields the plan's frame)
function TN.Ready(budget, wait)
  local R = DR.Roads
  local J = R and R.JOB
  local D = DR.TRAVEL_DATA
  if not (J and debugprofilestop and type(D) == "table") then return end
  if R:GraphStale() then J.Want("graph", "graph", nil, nil, R.GraphTask) end
  local wp, pd = C_Map and C_Map.GetWorldPosFromMapPos, DR.Nav and DR.Nav.PointDistance
  local P = plugin()
  local sig = signature()
  if stale(D, sig, wp, pd, P) and failedSig ~= sig then
    J.Want("tngraph", "tngraph", nil, nil, TN.GraphTask)
  end
  J.Finish({ "graph", "tngraph" }, budget, wait)
end

-- Dijkstra from node s: { d, prev, via }. pz (#234): a pause every K.SOLVE_EVERY nodes settled
function row(g, s, pz)
  local r = g.rows[s]
  if r then return r end
  local n = #g.nodes
  local d, prev, via, done = {}, {}, {}, {}
  for i = 1, n do d[i] = huge end
  d[s] = 0
  local heap, hn = { s }, 1 -- binary heap of node ids by d
  local function push(i)
    hn = hn + 1
    heap[hn] = i
    local c = hn
    while c > 1 do
      local p = floor(c / 2)
      if d[heap[p]] <= d[heap[c]] then break end
      heap[p], heap[c] = heap[c], heap[p]
      c = p
    end
  end
  local function pop()
    local top = heap[1]
    heap[1] = heap[hn]
    heap[hn] = nil
    hn = hn - 1
    local c = 1
    while true do
      local l, rr, m = 2 * c, 2 * c + 1, c
      if l <= hn and d[heap[l]] < d[heap[m]] then m = l end
      if rr <= hn and d[heap[rr]] < d[heap[m]] then m = rr end
      if m == c then break end
      heap[m], heap[c] = heap[c], heap[m]
      c = m
    end
    return top
  end
  local settled = 0
  while hn > 0 do
    local u = pop()
    if not done[u] then
      done[u] = true
      if pz then
        settled = settled + 1
        if settled % K.SOLVE_EVERY == 0 then pz() end
      end
      local du = d[u]
      for _, e in ipairs(g.adj[u]) do
        local v, nd = e[1], du + e[2]
        if nd < d[v] then
          d[v], prev[v], via[v] = nd, u, e
          push(v)
        end
      end
    end
  end
  r = { d = d, prev = prev, via = via }
  g.rows[s] = r
  TN.stats.rows = TN.stats.rows + 1
  return r
end
-- every row of g, a pause after each (stops when another graph came)
function TN.WarmRows(g, pause)
  for s = 1, #g.nodes do
    if S.G ~= g then return end
    row(g, s, pause)
    if pause then pause() end
  end
end

-- the locals the later parts use (TN._)
S.row, S.graph = row, graph
