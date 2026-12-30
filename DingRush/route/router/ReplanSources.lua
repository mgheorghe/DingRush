-- Replan (#1398): which of an item's sources a quest is planned at: the cheapest by walk and kills, not its list's first.
local _, DR = ...
local NO_LIST = {}
local Replan = DR.Replan
local K, L, HUNT, CRAFT = Replan._.K, Replan._.L, Replan._.HUNT, Replan._.CRAFT
local qget, areaUi, list, pause = Replan._.qget, Replan._.areaUi, Replan._.list, Replan._.pause
local COST = Replan._.COST
local huge, max, min = math.huge, math.max, math.min

-- one place per area of a source ({map, x, y, pts: its spawns}...), kept while the data stays (keyed as L.namedC)
local function placesOf(db, id)
  local own, gen = _G[db], DR.Data and DR.Data.gen
  local C = L.srcC
  if not (C and C.gen == gen) then C = { gen = gen }; L.srcC = C end
  local D = C[db]
  if not (D and D.own == own) then D = { own = own, at = {} }; C[db] = D end
  local v = D.at[id]
  if v then return v end
  v = {}
  for area, pts in pairs(list(qget(db, id, "spawns")) or NO_LIST) do
    local p = type(pts) == "table" and pts[1]
    local ui = type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) and areaUi(area)
    if ui then v[#v + 1] = { map = ui, x = tonumber(p[1]), y = tonumber(p[2]), pts = pts } end
  end
  D.at[id] = v
  return v
end

-- the yards to a source's nearest spawn on ref's own map (found by map percent, squared): no route distance asked
local ASPECT2 = 1.5 * 1.5 -- (a map is 3 wide to 2 high)
local function onMap(place, ref)
  local best, at = huge, nil
  for _, p in ipairs(place.pts) do
    local x, y = tonumber(p[1]), tonumber(p[2])
    local d = x and y and (x - ref.x) ^ 2 * ASPECT2 + (y - ref.y) ^ 2
    if d and d < best then best, at = d, { map = place.map, x = x, y = y } end
  end
  if not at then return nil end
  local W = DR.Geo.World
  local c0, n0, w0 = W(ref.map, ref.x, ref.y)
  local c1, n1, w1 = W(at.map, at.x, at.y)
  return c0 and c0 == c1 and ((n1 - n0) ^ 2 + (w1 - w0) ^ 2) ^ 0.5 or huge
end

local function byNear(a, b) if a.d ~= b.d then return a.d < b.d end return a.k < b.k end
local function byList(a, b) return a.k < b.k end

-- One mob's known drop rate of `item` (rates: Replan._.dropRates(item)) -> p, source; nil when nobody knows it
function HUNT.RateOf(rates, item, id)
  local v = rates and tonumber(rates[id])
  if v then return v / 1000, "plugin" end
  local fn = L.QD and L.QD.GetItemDroprate
  if type(fn) ~= "function" then return nil end
  local ok, r = pcall(fn, item, id)
  if ok and type(r) == "table" then r = r[1] end
  r = ok and tonumber(r)
  if r and r > 0 then return r / 100, "questie" end
end

-- id -> the seconds of the kills that give n of the item: a near mob that rarely drops it can cost more than a farther one
function HUNT.DropSecs(item, n, level, ql, party)
  local rates = Replan._.dropRates(item)
  rates = type(rates) == "table" and rates or nil
  return function(id)
    local p = HUNT.RateOf(rates, item, id) or HUNT.Unknown({ id })
    local lo, hi, elite = COST.Mob(id)
    local s1 = COST.Kill(level, lo and (lo + hi) / 2 or (ql > 0 and ql or level), elite, party)
    return n / min(1, max(HUNT.MIN_P, p)) * s1
  end
end

-- At most K.SRC_MAX of the sources ids (skip[id]: never), in the list's order: all when they are few, else the cheapest from
-- ref (the walk + secs(id), when given): those on its map, then (when they are fewer) the others by one place per area.
function HUNT.Sources(db, ids, skip, ref, secs)
  local left = {}
  for _, id in pairs(ids or NO_LIST) do
    if type(id) == "number" and not (skip and skip[id]) then left[#left + 1] = id end
  end
  if #left <= K.SRC_MAX or not ref then return left end
  local here, rest = {}, {}
  local PD, run = DR.Nav.PointDistance, COST.RUN * (DR.SpeedMod and DR.SpeedMod.Own() or 1)
  local function cost(id, yd) return yd / run + (secs and yd < huge and secs(id) or 0) end
  for k, id in ipairs(left) do
    local d, places = nil, placesOf(db, id)
    for _, p in ipairs(places) do
      local yd = p.map == ref.map and onMap(p, ref)
      if yd then d = min(d or huge, yd) end
    end
    if d then here[#here + 1] = { k = k, d = cost(id, d) } elseif #places > 0 then rest[#rest + 1] = { k = k, places = places } end
    if k % 25 == 0 then pause() end -- (a world drop has over a thousand)
  end
  table.sort(here, byNear)
  if #here < K.SRC_MAX then
    for n, r in ipairs(rest) do
      r.d = huge
      for _, p in ipairs(r.places) do r.d = min(r.d, PD(ref, p) or huge) end
      r.d = cost(left[r.k], r.d)
      if n % 25 == 0 then pause() end
    end
    table.sort(rest, byNear)
    for n = 1, min(#rest, K.SRC_MAX - #here) do here[#here + 1] = rest[n] end
  end
  for n = #here, K.SRC_MAX + 1, -1 do here[n] = nil end
  table.sort(here, byList)
  local out = {}
  for n, r in ipairs(here) do out[n] = left[r.k] end
  return out
end

-- The same for the objects that hold an item; random-loot chests only when nothing else gives it (made: a recipe does).
function HUNT.Holders(objs, made, ref)
  local chest, other = {}, made and true or false
  for k, o in ipairs(objs or NO_LIST) do
    if CRAFT.Chest(o) then chest[o] = true else other = true end
    if k % 25 == 0 then pause() end
  end
  return HUNT.Sources("ObjectDB", objs, other and chest or nil, ref)
end

-- Do the bags hold n of the item already?
function HUNT.InBags(item, n)
  return GetItemCount ~= nil and (tonumber(GetItemCount(item)) or 0) >= n
end
