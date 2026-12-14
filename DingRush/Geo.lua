-- Map geometry (#181): map positions (a UiMap and x, y in percent) to world yards, and the distances the arrow, the
-- minimap dots, the map route, the hearth and flight estimates and the live plan use.
local _, DR = ...
local Geo = { gen = 0, RETRY = 30, stats = { reads = 0, maps = 0 } }
DR.Geo = Geo

local sqrt, abs, type, tonumber, pcall = math.sqrt, math.abs, type, tonumber, pcall

local maps = {}  -- [map] = { cont, north0, west0, north per x, west per x, north per y, west per y } or { fail = t }
local apiFn      -- the client function the cache was read with

local plain = DR.Plain

-- one client read of map at fractions u, v: instance, north, west
local function read(map, u, v)
  local f = C_Map and C_Map.GetWorldPosFromMapPos
  if not (f and CreateVector2D) then return nil end
  Geo.stats.reads = Geo.stats.reads + 1
  local ok, cont, pos = pcall(f, map, CreateVector2D(u, v))
  if not ok or not cont or not pos then return nil end
  cont = plain(cont)
  local north, west = pos.x, pos.y
  if north == nil and type(pos) == "table" and pos.GetXY then north, west = pos:GetXY() end
  north, west = tonumber(plain(north)), tonumber(plain(west))
  if cont == nil or not (north and west) then return nil end
  return cont, north, west
end
Geo.Read = read

local function now() return (GetTime and GetTime()) or 0 end

-- The transform of a map, read once per map per session: three points' world positions (corner, halfway along each edge) give
-- origin and axes, a fourth checks them; a map whose reads disagree is read point by point (`exact`). A map the client can't
-- place is re-read after Geo.RETRY s. Per-point reads cost one live plan 380,000 calls. nil when it can't place the map.
local function mapOf(map)
  local f = C_Map and C_Map.GetWorldPosFromMapPos
  if f ~= apiFn then
    maps, apiFn = {}, f
    Geo.gen = Geo.gen + 1
  end
  local m = maps[map]
  if m then
    if not m.fail then return m end
    if now() - m.fail < Geo.RETRY and now() >= m.fail then return nil end
  end
  if not map then return nil end
  local c0, n0, w0 = read(map, 0, 0)
  local c1, n1, w1 = read(map, 0.5, 0)
  local c2, n2, w2 = read(map, 0, 0.5)
  local c3, n3, w3 = read(map, 0.5, 0.5)
  if not (c0 and c1 and c2 and c3) then
    if c0 or c1 or c2 or c3 then
      m = { exact = true } -- part of it has a position: read point by point
    else
      m = { fail = now() }
      maps[map] = m
      return nil
    end
  else
    local nx, wx, ny, wy = (n1 - n0) * 2, (w1 - w0) * 2, (n2 - n0) * 2, (w2 - w0) * 2
    m = { c0, n0, w0, nx, wx, ny, wy }
    -- the centre where the axes put it, and one instance
    if c1 ~= c0 or c2 ~= c0 or c3 ~= c0 or abs(n0 + (nx + ny) / 2 - n3) > 0.01 or abs(w0 + (wx + wy) / 2 - w3) > 0.01
      or (nx == 0 and ny == 0) or (wx == 0 and wy == 0) then
      m = { exact = true }
    end
  end
  maps[map] = m
  Geo.stats.maps = Geo.stats.maps + 1
  return m
end
Geo.Map = mapOf

-- Forget every map (tests; the cache also starts again by itself when the client function changes).
function Geo.Reset()
  maps, apiFn = {}, nil
  Geo.gen = Geo.gen + 1
end

-- instance, north, west of map at x, y (percent); nil when the map has no world position
function Geo.World(map, x, y)
  if not (map and x and y) then return nil end
  local m = mapOf(map)
  if not m then return nil end
  if m.exact then return read(map, x / 100, y / 100) end
  local u, v = x / 100, y / 100
  return m[1], m[2] + m[4] * u + m[6] * v, m[3] + m[5] * u + m[7] * v
end
local world = Geo.World

-- yards between two map positions (percent); nil across instances (continents) or for a map with no position. No
-- table is created once the maps are read (tests/block_geo178.lua).
function Geo.Dist(m1, x1, y1, m2, x2, y2)
  if not (m1 and x1 and y1 and m2 and x2 and y2) then return nil end
  local a = mapOf(m1)
  if not a then return nil end
  local b = (m2 == m1) and a or mapOf(m2)
  if not b then return nil end
  if a.exact or b.exact then
    local c1, n1, w1 = world(m1, x1, y1)
    local c2, n2, w2 = world(m2, x2, y2)
    if not (c1 and c2) or c1 ~= c2 then return nil end
    local dx, dy = w2 - w1, n2 - n1
    return sqrt(dx * dx + dy * dy)
  end
  if a[1] ~= b[1] then return nil end
  local u1, v1, u2, v2 = x1 / 100, y1 / 100, x2 / 100, y2 / 100
  local dy = (b[2] + b[4] * u2 + b[6] * v2) - (a[2] + a[4] * u1 + a[6] * v1)
  local dx = (b[3] + b[5] * u2 + b[7] * v2) - (a[3] + a[5] * u1 + a[7] * v1)
  return sqrt(dx * dx + dy * dy)
end

-- yards, west delta, north delta from the player (DR.Pos) to map, x, y (percent); nil inside an instance
function Geo.Vector(map, x, y)
  local pm, px, py = DR.Pos()
  if not (pm and px and py and map and x and y) then return nil end
  local c1, n1, w1 = world(pm, px, py)
  if not c1 then return nil end
  local c2, n2, w2 = world(map, x, y)
  if not c2 or c1 ~= c2 then return nil end
  local dx, dy = w2 - w1, n2 - n1
  return sqrt(dx * dx + dy * dy), dx, dy
end

-- instance, west and north of the map's corner 0,0, west and north of its corner 1,1
function Geo.Corners(map)
  local m = map and mapOf(map)
  if not m then return nil end
  if m.exact then
    local c0, n0, w0 = read(map, 0, 0)
    local c1, n1, w1 = read(map, 1, 1)
    if not (c0 and c1) or c0 ~= c1 then return nil end
    return c0, w0, n0, w1, n1
  end
  return m[1], m[3], m[2], m[3] + m[5] + m[7], m[2] + m[4] + m[6]
end

-- width (the west span) and height (the north span) in yards of the map from corner 0,0 to 1,1; nil when either is 0
function Geo.Size(map)
  local c, w0, n0, w1, n1 = Geo.Corners(map)
  if not c then return nil end
  local w, h = abs(w1 - w0), abs(n1 - n0)
  if w == 0 or h == 0 then return nil end
  return w, h
end

-- map, x, y (percent) on map `shown` as fractions; nil across instances. nil, nil, true: no answer here (the world or
-- cosmic map, a map read point by point, a map with no position): the caller asks the client. HereBeDragons builds
-- its transform the same way and gives the same yards (block_geo178); Map asks it only for the world map (Azeroth).
local WORLD_MAPS = { [946] = true, [947] = true }
function Geo.Project(map, x, y, shown)
  if not (map and x and y and shown) then return nil end
  if map == shown then return x / 100, y / 100 end
  if WORLD_MAPS[shown] then return nil, nil, true end
  local s, a = mapOf(shown), mapOf(map)
  if not (s and a) or s.exact or a.exact then return nil, nil, true end
  local c, n, w = world(map, x, y)
  if c ~= s[1] then return nil end
  -- solve n - n0 = nx u + ny v, w - w0 = wx u + wy v
  local dn, dw = n - s[2], w - s[3]
  local det = s[4] * s[7] - s[6] * s[5]
  if det == 0 then return nil, nil, true end
  return (dn * s[7] - s[6] * dw) / det, (s[4] * dw - s[5] * dn) / det
end

-- A memo by two positions ({map, x, y}, exact): t[a.map][a.x][a.y][b.map][b.x][b.y] (the live plan's legs, #181).
-- MemoGet -> the value (false is a value), nil when not there; a position without map, x or y is never kept.
function Geo.MemoGet(t, a, b)
  local am, ax, ay, bm, bx, by = a.map, a.x, a.y, b.map, b.x, b.y
  if not (am and ax and ay and bm and bx and by) then return nil end
  t = t[am]; if not t then return nil end
  t = t[ax]; if not t then return nil end
  t = t[ay]; if not t then return nil end
  t = t[bm]; if not t then return nil end
  t = t[bx]; if not t then return nil end
  return t[by]
end
local function sub(p, k)
  local c = p[k]
  if not c then c = {}; p[k] = c end
  return c
end
function Geo.MemoSet(t, a, b, v)
  local am, ax, ay, bm, bx, by = a.map, a.x, a.y, b.map, b.x, b.y
  if not (am and ax and ay and bm and bx and by) then return end
  if ax ~= ax or ay ~= ay or bx ~= bx or by ~= by then return end -- (NaN is no key)
  sub(sub(sub(sub(sub(t, am), ax), ay), bm), bx)[by] = v
end
