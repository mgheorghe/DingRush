-- DingRush ways (#1220): the waypoint chain to a target a straight walk can't reach (a cave's mouth, inside, a rune, its
-- landing) and back out. WayData.lua holds them (tools/ways.py); the arrow, the map line and the travel time go through.
-- A way counts its gates (a reviewed cave's mouth, a rune): `part` is how many are behind you, or before a link.
local _, DR = ...
local Ways = { gen = 0 } -- gen: moves when where you stand on a way changes (the map's caches)
DR.Ways = Ways

local type, ipairs, pairs, next, tostring, pcall, sqrt = type, ipairs, pairs, next, tostring, pcall, math.sqrt
local min, max = math.min, math.max

local K = {
  OFF_YD = 80,  -- farther than this from the chain you joined: the arrow goes to its nearest link
  PASS_YD = 20,  -- a place link this close is passed
  STEP_YD = 30,  -- a jump starts this close to its rune (a second's run before the last position)
  LAND_YD = 40,  -- ... and ends this close to its landing
  CLIMB_YD = 12,  -- a place link of a climb is passed this close (its loops lie one above the other)
  PAD_YD = 6,  -- a pad or gate (a rune or portal without its trigger pair) has taken you this close
  FAR_YD = 300,  -- this far from every link of a climb it starts over
}
Ways.K = K

local byMap = {} -- [uiMap] = the ways whose target or links are on it
Ways.byMap = byMap
local state = {} -- [way] = { part, back (came out through a rune), px, py, pm, list, i, joined }
local here -- the way you are behind a rune of (or on the way out of), else nil

-- Read the ways again (the file load; tests give their own data).
function Ways.Load(data)
  for k in pairs(byMap) do byMap[k] = nil end
  state, here = {}, nil
  Ways.here = nil
  for _, w in ipairs(type(data) == "table" and data or {}) do
    local function on(map)
      local t = byMap[map] or {}
      if t[#t] ~= w then t[#t + 1] = w end
      byMap[map] = t
    end
    for _, s in ipairs(w.spots) do on(s[1]) end
    for _, s in ipairs(w.at or {}) do on(s[2]) end
    for _, s in ipairs(w.there or {}) do on(s[1]) end
    for _, l in ipairs(w.links) do
      on(l.map)
      if l.to then on(l.to.map) end
    end
  end
end

local function dist(a, b) return DR.Geo.Dist(a.map, a.x, a.y, b.map, b.x, b.y) end
local function caveOf(w, p) return w.cave ~= nil and DR.Caves ~= nil and p ~= nil and DR.Caves.PointCave(p) == w.cave end

-- is m, x, y a place past way w already (a mesa's top)?
local function isThere(w, m, x, y)
  for _, s in ipairs(w.there or {}) do
    local d = s[1] == m and DR.Geo.Dist(s[1], s[2], s[3], m, x, y)
    if d and d <= s[4] then return true end
  end
  return false
end

local function servesAt(w, p)
  if not (w.at and p.object and p.x and p.y) then return false end
  for _, s in ipairs(w.at) do
    local d = s[1] == p.object and s[2] == p.map and DR.Geo.Dist(s[2], s[3], s[4], p.map, p.x, p.y)
    if d and d <= s[5] then return true end
  end
  return false
end

-- The way that serves a place or step p ({map, x, y}, npc, object, q), or nil. A spot serves only a place that names no
-- other NPC or object, and no quest done inside the way's own cave (it lies under the ledge).
local function serving(p)
  local list = p.map and byMap[p.map]
  if not list then return nil end
  for i = 1, #list do
    local w = list[i]
    if (p.npc and w.npcs[p.npc]) or (p.object and w.objects[p.object]) or servesAt(w, p) then return w end
    if not p.npc and not p.object and p.x and p.y then
      for _, s in ipairs(w.spots) do
        if s[1] == p.map then
          local d = DR.Geo.Dist(s[1], s[2], s[3], p.map, p.x, p.y)
          if d and d <= s[4] then
            local q = w.cave and p.q and DR.Caves and DR.Caves.QuestCave(p.q, p.map, p.x, p.y)
            if not q or q ~= w.cave then return w end
          end
        end
      end
    end
  end
  return nil
end
Ways.Serving = serving

local function moved(w, st)
  here = (st.part > (w.cave and 1 or 0) or (st.back and st.part > 0)) and w or (here ~= w and here or nil)
  Ways.here, Ways.gen = here, Ways.gen + 1
  if DR.Map and DR.Map.Mark then DR.Map:Mark() end
  if DR.MiniRoute and DR.MiniRoute.Mark then DR.MiniRoute:Mark() end
end

-- the rune of chain L stepped on between the last position and m, x, y, or nil
local function jumped(L, st, m, x, y)
  local D = DR.Geo.Dist
  for i = 1, #L do
    local l = L[i]
    if l.to then
      local span = D(l.map, l.x, l.y, l.to.map, l.to.x, l.to.y)
      local a, b = D(st.pm, st.px, st.py, l.map, l.x, l.y), D(m, x, y, l.to.map, l.to.x, l.to.y)
      local d = D(st.pm, st.px, st.py, m, x, y)
      -- (another continent: no span to measure, both ends are enough)
      if a and b and a <= K.STEP_YD and b <= K.LAND_YD and (not span or (d and d >= span / 2)) then return l end
    end
  end
  return nil
end

-- is m, x, y still beyond the last rune passed: near its landing or a place or spot of that side?
local function beyond(w, part, m, x, y)
  local D = DR.Geo.Dist
  local function near(p, yd)
    local d = D(m, x, y, p.map or p[1], p.x or p[2], p.y or p[3])
    return d ~= nil and d <= yd
  end
  for _, l in ipairs(w.links) do
    if l.to and l.part + 1 == part and near(l.to, K.OFF_YD) then return true end
    if l.part == part and near(l, K.OFF_YD) then return true end
  end
  if part == w.gates then
    for _, s in ipairs(w.spots) do if near(s, K.OFF_YD + s[4]) then return true end end
  end
  return false
end

local function outdoors()
  local ok, v = pcall(IsIndoors or tostring)
  return ok and IsIndoors ~= nil and DR.Plain(v) == false
end

-- A climb's links count in order: st.i moves on at a link, or at the one after it (a bend cut short); #links + 1: all
-- passed. Far from all of them it starts over. The first look indoors at its portal takes you as up there.
local function climb(w, st, m, x, y)
  local L, D, was = w.links, DR.Geo.Dist, st.i
  local n, near = #L, nil
  local function by(l)
    local d = D(m, x, y, l.map, l.x, l.y)
    if d and (not near or d < near) then near = d end
    if not d then return false end
    if l.kind == "gate" or l.kind == "door" then return d <= (l.kind == "gate" and K.PAD_YD or K.CLIMB_YD) and not outdoors() end
    return d <= (l.kind == "pad" and K.PAD_YD or K.CLIMB_YD)
  end
  local at = {}
  for i = 1, n do at[i] = by(L[i]) end
  if not st.i then
    local d = L[n].kind == "gate" and not outdoors() and D(m, x, y, L[n].map, L[n].x, L[n].y)
    st.i = d and d <= K.OFF_YD / 2 and n or 1
  elseif not near or near > K.FAR_YD then
    st.i = 1
  end
  for i = 1, n do -- out of the door again: back at it, and from the ground at the start
    if L[i].kind == "door" and st.i >= i and outdoors() then
      local d = D(m, x, y, L[i].map, L[i].x, L[i].y)
      st.i = d and d <= K.OFF_YD / 2 and i or 1
      break
    end
  end
  while st.i <= n and (at[st.i] or at[st.i + 1]) do st.i = st.i + (at[st.i] and 1 or 2) end
  if st.i ~= was then moved(w, st) end
end

-- where m, x, y stands on way w: st.part. A rune is passed when the position jumps to its landing; the first look, with
-- no jump seen (a login on the ledge), takes a place at the landing out in the open as beyond the rune.
local function look(w, m, x, y)
  local st = state[w]
  local first = not st
  if first then st = { part = 0 }; state[w] = st end
  if w.climb then
    st.pm, st.px, st.py = m, x, y
    climb(w, st, m, x, y)
    return st
  end
  local Cv, cave = DR.Caves, w.cave and 1 or 0
  local part, was = st.part, st.back
  local up = not first and jumped(w.links, st, m, x, y)
  local down = not first and not up and jumped(w.back, st, m, x, y)
  if up then
    part, st.back = up.part + 1, nil
  elseif down then
    part, st.back = down.part - 1, true
  end
  if (up or down) and w.cave and Cv then Cv.SetInside(w.cave, part == 1) end
  if part > cave and not beyond(w, part, m, x, y) then part, st.back = 0, nil end
  if part <= cave then
    part = w.cave and Cv and Cv:Track(w.cave, m, x, y) and 1 or 0
    if part == 0 then st.back = nil end
    if first and part == 0 and outdoors() then
      for _, l in ipairs(w.links) do
        local d = l.to and DR.Geo.Dist(m, x, y, l.to.map, l.to.x, l.to.y)
        if d and d <= K.LAND_YD then part = l.part + 1 end
      end
    end
  end
  st.pm, st.px, st.py = m, x, y
  if part ~= st.part or was ~= st.back or first then
    st.part = part
    moved(w, st)
  end
  return st
end

-- Once a second from the caves tick, with its position read. Off a way's maps nothing is done.
function Ways.Tick(m, x, y)
  local list = m and byMap[m]
  if not list then
    -- gone from the ways' maps (a hearth, a portal); no position at all is a loading screen
    if m and next(state) then state, here, Ways.here, Ways.gen = {}, nil, nil, Ways.gen + 1 end
    return
  end
  if not (x and y) then return end
  for w in pairs(state) do -- (#1302: a way of another map only is left behind, as above)
    local on = false
    for i = 1, #list do on = on or list[i] == w end
    if not on then
      state[w] = nil
      if here == w then here, Ways.here = nil, nil end
      Ways.gen = Ways.gen + 1
    end
  end
  for i = 1, #list do look(list[i], m, x, y) end
end

-- yards from the player n, w to the piece a -> b, or nil on another continent
local function toLine(c, n, w, a, b)
  local W = DR.Geo.World
  local ca, na, wa = W(a.map, a.x, a.y)
  local cb, nb, wb = W(b.map, b.x, b.y)
  if ca ~= c or cb ~= c then return nil end
  local dn, dw = nb - na, wb - wa
  local len = dn * dn + dw * dw
  local t = len > 0 and max(0, min(1, ((n - na) * dn + (w - wa) * dw) / len)) or 0
  local en, ew = na + dn * t - n, wa + dw * t - w
  return sqrt(en * en + ew * ew), t
end

-- The link of chain L you are on from part st.part at m, x, y: its index, or #L + 1 when all are passed. From afar the
-- first one; once on the chain the end of the piece you are at; off it (OFF_YD) the nearest link of the same part.
local function pointer(w, st, L, m, x, y)
  if w.climb then return st.i or 1 end
  local a, b
  for i = 1, #L do
    if L[i].part == st.part then a, b = a or i, i end
  end
  if not a then return #L + 1 end
  if st.list ~= L or st.at ~= st.part then st.list, st.at, st.i, st.joined = L, st.part, nil, false end
  if a == b then st.i = a return a end
  local c, n, west = DR.Geo.World(m, x, y)
  local best, seg, near, nearD
  for i = a, b do
    local d, t = toLine(c, n, west, L[i], L[min(i + 1, b)])
    if d and (not best or d < best) then best, seg = d, (t > 0 and i < b) and i + 1 or i end
    local dl = DR.Geo.Dist(m, x, y, L[i].map, L[i].x, L[i].y)
    if dl and (not nearD or dl < nearD) then near, nearD = i, dl end
  end
  local inCave = w.cave and st.part == 1 -- (a winding cave leaves the straight line and is still the way)
  local i = st.i
  if best and (best <= K.OFF_YD or inCave) then
    if not st.joined or st.off then i = seg end
    st.joined, st.off = true, false
  elseif st.joined and near then
    i, st.off = near, true
  end
  i = max(a, min(b, i or a))
  while i < b and not L[i].to do
    local d = DR.Geo.Dist(m, x, y, L[i].map, L[i].x, L[i].y)
    if not (d and d <= K.PASS_YD) then break end
    i = i + 1
  end
  if st.i ~= i then
    st.i = i
    Ways.gen = Ways.gen + 1
  end
  return i
end

local function targetName(s)
  local L = DR.Live
  if s.npc and L and L.NpcName then
    local ok, n = pcall(L.NpcName, L, s.npc)
    if ok and type(n) == "string" and n ~= "" then return n end
  end
  if type(s.name) == "string" and s.name ~= "" then return s.name end
  return type(s.title) == "string" and s.title or nil
end

-- the way back as far as the way's own cave: the runes only
local function toCave(w)
  if not w.inner then
    w.inner = {}
    for _, l in ipairs(w.back) do if l.part > 1 then w.inner[#w.inner + 1] = l end end
  end
  return w.inner
end

-- Step (or place) s's chain from where you stand, nil when a straight walk will do: { way = id, name, dir = "in" | "out",
-- links, n = #links, at = your link (n + 1: all passed), link = links[at], target = its name }. A link: { kind, verb, map,
-- x, y, title, hint, trigger, lands, to = { map, x, y } }.
function Ways.For(s)
  if type(s) ~= "table" or not s.map then return nil end
  if not here and not byMap[s.map] then return nil end
  local m, x, y = DR.Pos()
  if not (m and x and y) then return nil end
  local w, L, dir = serving(s), nil, "in"
  if here and here ~= w then
    w, dir = here, "out"
    if not w.back[1] then return nil end
    L = w.back
    -- a target inside the way's own cave: only the runes lead there, and from the cave no link does
    if w.cave and (caveOf(w, s) or (s.q and DR.Caves and DR.Caves.QuestCave(s.q, s.map, s.x, s.y) == w.cave)) then
      if state[w].part <= 1 then return nil end
      L = toCave(w)
    end
  elseif w then
    if isThere(w, m, x, y) then return nil end
    L = w.links
  else
    return nil
  end
  local at = 1 -- (in another zone: all of it is ahead)
  if byMap[m] then at = pointer(w, state[w] or look(w, m, x, y), L, m, x, y) end
  return { way = w.id, name = w.name, dir = dir, links = L, n = #L, at = at, link = L[at], target = targetName(s) }
end

---------------------------------------------------------------------------
-- The arrow
---------------------------------------------------------------------------

-- Nav:ArrowTarget's target t by the way: a copy at your link (wayLink, wayAt, wayN, wayTo; goal = the target's own place).
-- Second: true when a way decides, so the cave's entrance is not asked. Without a way t comes back as it is.
function Ways.Redirect(Nav, t)
  local s = Nav:Current()
  if not here and not (byMap[t and t.map or 0] or (s and byMap[s.map or 0])) then return t, false end
  if t and (t.kind == "death" or (t.ride and (t.ride.riding or t.ride.mode == "hearth"))) then return t, false end
  local base, of = t, t
  if s and s.map and (not t or (not t.live and t.map == s.map and t.x == s.x and t.y == s.y)) then of = s end
  if not t and s and Nav.HasPos(s) then -- (nothing to point at "in the area": it is in the area on the flat map only)
    base = { map = s.map, x = s.x, y = s.y }
  end
  local c = of and base and Ways.For(of)
  if not c then return t, false end
  local l = c.link
  if not l then return t, true end
  local out = {}
  for k, v in pairs(base) do out[k] = v end
  out.map, out.x, out.y, out.title = l.map, l.x, l.y, l.verb .. ": " .. l.title
  out.wayLink, out.wayAt, out.wayN, out.wayTo, out.goal = l, c.at, c.n, c.target, base
  return out, true
end

---------------------------------------------------------------------------
-- The travel time: DR.TravelNet asks for every leg on a way's map
---------------------------------------------------------------------------

-- your part of way w when p is where you stand ({ player } or your spot), else nil
local function yours(w, p)
  local st = state[w]
  if not st or st.pm ~= p.map or p.npc or p.object then return nil end
  local d = p.player and 0 or DR.Geo.Dist(p.map, p.x, p.y, st.pm, st.px, st.py)
  return d and d < 5 and st.part or nil
end

-- the way a point is at the end of and its part: you beyond a rune, else a served place
local function endOf(p)
  local part = here and yours(here, p)
  if part then return here, part end
  local w = serving(p)
  if w then return w, w.gates end
  return nil
end

-- how many links ways a and b share from their start on (the trunk of two climbs), 0 for ways with gates
local function shared(a, b)
  if a.gates > 0 or b.gates > 0 then return 0 end
  local n = 0
  for i = 1, min(#a.links, #b.links) do
    local p, q = a.links[i], b.links[i]
    if p.map ~= q.map or p.x ~= q.x or p.y ~= q.y then break end
    n = i
  end
  return n
end

-- the links from the end of way a to the end of way b that leave a's chain where b's does
local function across(a, b, n)
  local out = {}
  for i = #a.links, n, -1 do out[#out + 1] = a.links[i] end
  for i = n + 1, #b.links do out[#out + 1] = b.links[i] end
  return out
end

-- a leg p -> links -> q in the open, as Ways.Cost gives it
local function openLeg(p, links, first, q)
  local t = { inside = 0, open = {} }
  for i = first, #links do
    t.open[#t.open + 1] = dist(p, links[i]) or 0
    p = links[i]
  end
  t.open[#t.open + 1] = dist(p, q) or 0
  return t
end

-- add the walk from p over chain L's links of parts lo..hi to the sums t -> the place it ends at
local function along(w, L, p, lo, hi, t, to)
  local function leg(a, b, cave)
    local d = dist(a, b) or 0
    if cave then t.inside = t.inside + d else t.open[#t.open + 1] = d end
  end
  local part = L == w.back and hi or lo
  for _, l in ipairs(L) do
    if l.part >= lo and l.part <= hi then
      leg(p, l, w.cave and l.part == 1 or l.kind == "inside")
      p, part = l.to or l, l.part
      if l.to then part = L == w.back and part - 1 or part + 1 end
    end
  end
  if to then leg(p, to, w.cave and part == 1) end
  return to or p
end

-- is one end of a -> b inside the cave of the way that serves the other?
function Ways.InCave(a, b)
  if not (byMap[a.map] or byMap[b.map]) then return false end
  local wa, wb = serving(a), serving(b)
  return (wa ~= nil and wa.cave ~= nil and caveOf(wa, b)) or (wb ~= nil and wb.cave ~= nil and caveOf(wb, a)) or false
end

-- The way a -> b through the chains at its ends, or nil when none is on it: { inside = yards walked in caves, open =
-- { yards of each walk in the open }, from, to = the leg left between them (nil: the chains are the whole way), pre, post }.
function Ways.Cost(a, b)
  if not (here or byMap[a.map] or byMap[b.map]) then return nil end
  local wa, pa = endOf(a)
  local wb, pb = endOf(b)
  if not (wa or wb) then return nil end
  if (wb and not wa and isThere(wb, a.map, a.x, a.y)) or (wa and not wb and isThere(wa, b.map, b.x, b.y)) then return nil end
  if wb and wb.climb and yours(wb, a) and (state[wb].i or 1) > 1 then return openLeg(a, wb.links, state[wb].i, b) end
  if wa and wb and wa ~= wb then
    local n = shared(wa, wb)
    if n > 0 then return openLeg(a, across(wa, wb, n), 1, b) end
  end
  -- an end inside the other's cave is on the same way: no leg in the open between them
  if not wa and wb.cave and (caveOf(wb, a) or yours(wb, a) == 1) then wa, pa = wb, 1
  elseif not wb and wa.cave and (caveOf(wa, b) or yours(wa, b) == 1) then wb, pb = wa, 1 end
  local t = { inside = 0, open = {} }
  if wa == wb then
    if pa == pb then return nil end
    if pa < pb then along(wa, wa.links, a, pa, pb, t, b)
    else
      if not wa.back[1] then return nil end
      along(wa, wa.back, a, pb + 1, pa, t, b)
    end
    return t
  end
  local from, to = a, b
  if wa then
    local out = wa.back
    if not out[1] or out[#out].part > 1 then return nil end -- (one-way: no way out is known)
    from = along(wa, out, a, 0, pa, t)
  end
  t.pre = { inside = t.inside, open = #t.open }
  if wb then
    to = wb.links[1]
    along(wb, wb.links, to, 0, pb, t, b)
  end
  t.from, t.to = from, to
  return t
end

---------------------------------------------------------------------------
-- The map line
---------------------------------------------------------------------------

-- The stops Map.Points puts before step s: { stops, leg = "rune" when a jump leads to s, cave = the cave you are in after
-- it }, or nil when no way is on the leg. prev: the step before (nil: from where you stand).
function Ways.MapStops(prev, s)
  if not (here or byMap[s.map] or (prev and byMap[prev.map])) or s.type == "HEARTH" then return nil end
  local stops, leg = {}, nil
  local function add(L, i)
    for k = i, #L do
      local l = L[k]
      local p, text = stops[#stops], l.verb .. ": " .. l.title
      if p and not leg and p.map == l.map and p.x == l.x and p.y == l.y then
        p.labels[#p.labels + 1] = text
      else
        stops[#stops + 1] = { map = l.map, x = l.x, y = l.y, kind = "cave", labels = { text }, leg = leg, way = true }
      end
      leg = l.to and "rune" or nil
    end
  end
  local w, from = serving(s), nil
  if not prev then
    local c = Ways.For(s)
    if not c then return nil end
    from = c.dir == "out" and here or nil
    add(c.links, c.at)
    if from and w then add(w.links, 1) end
  else
    from = serving(prev)
    if not (w or from) then return nil end
    if not from and w and isThere(w, prev.map, prev.x, prev.y) then from = w end
    local n = from and w and from ~= w and shared(from, w) or 0
    if n > 0 then
      add(across(from, w, n), 1)
    elseif from ~= w then
      if from then add(caveOf(from, s) and toCave(from) or from.back, 1) end
      if w then add(w.links, caveOf(w, prev) and 2 or 1) end
    end
  end
  return { stops = stops, leg = leg, cave = from and caveOf(from, s) and from.cave or nil }
end

Ways.Load(DR.WayData)
