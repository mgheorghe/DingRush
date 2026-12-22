-- The client's flight network (TRAVEL_DATA.taxi, #278): how long a flight takes between two taxi nodes along the
-- direct paths, through the nodes you know, with one take-off. tools/travelnet.py writes the table from the world
-- build; without it TravelNet.lua keeps its prior (any node to any node).
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Taxi = {}
DR.TravelTaxi = Taxi
local pairs, ipairs, tonumber, type = pairs, ipairs, tonumber, type
local floor = math.floor

-- #308: DingRush_Data_Travel's joins (GPL-3.0, cMaNGOS): { path in, path out, seconds saved }. A flight that goes on
-- through a node does not land there; without the plugin a flight is the plain sum of its paths.
local function joinsOf()
  local P = DR.TRAVEL_PLUGIN
  return type(P) == "table" and type(P.joins) == "table" and P.joins or nil
end

-- per data table: name[id], side[id], out[id] = { {to id, seconds, path id}, ... }, over (s of the one take-off),
-- save[path in][path out] = seconds (with the joins)
local idx, idxD, idxJ = nil, false, false
local fromCache = {}
local function index(D)
  local J = joinsOf()
  if idxD == D and idxJ == J then return idx end
  idxD, idxJ, idx, fromCache = D, J, nil, {}
  local T = type(D) == "table" and type(D.taxi) == "table" and D.taxi or nil
  if not (T and type(T.nodes) == "table" and type(T.paths) == "table") then return nil end
  local x = { name = {}, side = {}, out = {}, over = tonumber(T.over) or 0 }
  for _, n in ipairs(T.nodes) do
    local id = tonumber(n[1])
    if id and type(n[6]) == "string" then
      x.name[id], x.side[id] = n[6], type(n[5]) == "string" and n[5] or ""
    end
  end
  for k, p in ipairs(T.paths) do
    local a, b, s = tonumber(p[2]), tonumber(p[3]), tonumber(p[4])
    if a and b and s and x.name[a] and x.name[b] then
      local o = x.out[a]
      if not o then o = {}; x.out[a] = o end
      o[#o + 1] = { b, s, tonumber(p[1]) or -k }
    end
  end
  if J then
    local save = {}
    for _, j in ipairs(J) do
      local a, b, s = tonumber(j[1]), tonumber(j[2]), tonumber(j[3])
      if a and b and s and s > 0 then
        local t = save[a]
        if not t then t = {}; save[a] = t end
        t[b] = s
      end
    end
    x.save = save
  end
  idx = x
  return x
end

-- Does the data carry the flight network?
function Taxi.Has(D) return index(D) ~= nil end

-- Dijkstra over a few dozen nodes (a scan for the nearest); a path's seconds hold the take-off: counted once
local function byNode(x, src, side, known, res)
  local dist, done = { [src] = 0 }, {}
  while true do
    local u, du
    for id, d in pairs(dist) do
      if not done[id] and (not du or d < du) then u, du = id, d end
    end
    if not u then break end
    done[u] = true
    local nm = x.name[u]
    if u ~= src and (not res[nm] or du + x.over < res[nm]) then res[nm] = du + x.over end
    if u == src or not known or known(nm) then
      for _, e in ipairs(x.out[u] or NO_LIST) do
        local v = e[1]
        if not done[v] and x.side[v]:find(side, 1, true) then
          local nd = du + e[2] - x.over
          if not dist[v] or nd < dist[v] then dist[v] = nd end
        end
      end
    end
  end
end

-- #308, with the joins: Dijkstra over the path that arrived (a binary heap of (seconds, path id), stale entries
-- skipped), so flying on from path p into path q saves save[p][q]
local function byPath(x, src, side, known, res)
  local dist, at, done, hk, hp, n = {}, {}, {}, {}, {}, 0
  local function push(p, d)
    n = n + 1
    local i = n
    while i > 1 do
      local up = floor(i / 2)
      if hk[up] <= d then break end
      hk[i], hp[i] = hk[up], hp[up]
      i = up
    end
    hk[i], hp[i] = d, p
  end
  local function pop()
    local top, d, p = hp[1], hk[n], hp[n]
    hk[n], hp[n], n = nil, nil, n - 1
    if n > 0 then
      local i = 1
      while true do
        local c = i * 2
        if c > n then break end
        if c < n and hk[c + 1] < hk[c] then c = c + 1 end
        if hk[c] >= d then break end
        hk[i], hp[i] = hk[c], hp[c]
        i = c
      end
      hk[i], hp[i] = d, p
    end
    return top
  end
  local function relax(u, du, last)
    local sv = last and x.save[last]
    for _, e in ipairs(x.out[u] or NO_LIST) do
      local v, q = e[1], e[3]
      if v ~= src and not done[q] and x.side[v]:find(side, 1, true) then
        local nd = du + e[2] - x.over - (sv and sv[q] or 0)
        if not dist[q] or nd < dist[q] then
          dist[q], at[q] = nd, v
          push(q, nd)
        end
      end
    end
  end
  relax(src, 0, nil)
  while n > 0 do
    local p = pop()
    if not done[p] then
      done[p] = true
      local v, dp = at[p], dist[p]
      local nm = x.name[v]
      if not res[nm] or dp + x.over < res[nm] then res[nm] = dp + x.over end
      if not known or known(nm) then relax(v, dp, p) end
    end
  end
end

-- { [node name] = seconds } of side's ("A" / "H") flights from the node named `from`, landing at any node of the side;
-- a flight goes on only through nodes known(name) says you know (nil: every node). nil without the network or the
-- node.
function Taxi.From(D, side, from, known)
  local x = index(D)
  if not (x and type(from) == "string" and type(side) == "string") then return nil end
  local key = not known and (side .. ">" .. from) or nil
  if key and fromCache[key] then return fromCache[key] end
  local src
  for id, nm in pairs(x.name) do
    if nm == from and x.side[id]:find(side, 1, true) then src = id break end
  end
  if not src then return nil end
  local res = {}
  if x.save then byPath(x, src, side, known, res) else byNode(x, src, side, known, res) end
  if key then fromCache[key] = res end
  return res
end
