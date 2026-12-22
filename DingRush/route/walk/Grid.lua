-- Walk grid (#667): yards walked between two points over DingRush_Data_Walk's coarse cells; a distance field per
-- target (Dijkstra in a box around both ends) makes a moving player one cell read. nil: no data, keep the straight line.
local _, DR = ...
local W = {}
DR.Walk = W

local floor, abs, max, min, sqrt = math.floor, math.abs, math.max, math.min, math.sqrt
local type, byte, find, sub = type, string.byte, string.find, string.sub

local K = {
  SWIM_F = 1.48,
  MARGIN = 12,
  MARGIN_F = 0.5,
  MAX_CELLS = 90000,
  SNAP = 2,
  KEEP = 4,
  LIVE_F = 1.15,
  LIVE_SYNC = 2500,
  PAUSE_EVERY = 200,
  MOVE_YD = 10,
  WALL_F = 1.25,
  SLOTS = 6,
  UPHILL_K = 0.5,
  CLIMB_TAN = 1.19,
  SAFE_FALL = 14.57,
  TILES_KEEP = 96,
}
W.K = K
local TILE = 1600 / 3
local DIAG = sqrt(2)

local S = { meta = nil, maps = nil, tiles = {}, nTiles = 0, fields = {}, order = {}, slots = {}, nextSlot = 1 }
W._ = S

-- the data file's call (and the tests'): meta {n, step, run, abc}, maps {[instance] = {["row_col"] = runs}}
function W.Register(meta, maps)
  if type(meta) ~= "table" or type(maps) ~= "table" then return end
  S.meta, S.maps, S.tiles, S.nTiles, S.fields, S.order, S.slots, S.nextSlot = meta, maps, {}, 0, {}, {}, {}, 1
  local code = {}
  local abc = meta.abc or ""
  for i = 1, #abc do code[byte(abc, i)] = i - 1 end
  S.code = code
end
function W.Has() return S.maps ~= nil end

-- #670: the walked cells' heights after the space: one character a change of up to meta.dz steps, else escape + 2 digits
local function heights(t, zs)
  local m, code = S.meta, S.code
  local hq, dz, zoff, b = m.hq or 2, m.dz or 44, m.zoff or 4000, #(m.abc or "")
  local z, last, i = {}, 0, 1
  for idx = 1, #t do
    if t[idx] == 1 then
      local c = code[byte(zs, i)] or dz
      if c == b - 1 then
        last = (code[byte(zs, i + 1)] or 0) * b + (code[byte(zs, i + 2)] or 0) - zoff
        i = i + 3
      else
        last, i = last + c - dz, i + 1
      end
      z[idx] = last * hq
    end
  end
  return z
end

-- one tile's classes (0 blocked, 1 walk, 2 swim) and t.z its heights, decoded once (K.TILES_KEEP kept); false where
-- the data has no such tile
local function tileOf(inst, row, col)
  if row < 0 or row > 63 or col < 0 or col > 63 then return false end
  local key = inst * 4096 + row * 64 + col -- (#670: a number, no string a lookup)
  local t = S.tiles[key]
  if t ~= nil then return t end
  if S.nTiles >= K.TILES_KEEP then S.tiles, S.nTiles = {}, 0 end
  S.nTiles = S.nTiles + 1
  local runs = S.maps[inst] and S.maps[inst][row .. "_" .. col]
  if type(runs) ~= "string" then S.tiles[key] = false return false end
  local sp = find(runs, " ", 1, true)
  t = {}
  local run, code, k = S.meta.run or 30, S.code, 0
  for i = 1, (sp or #runs + 1) - 1 do
    local c = code[byte(runs, i)] or 0
    local v, ln = floor(c / run), c % run + 1
    for _ = 1, ln do k = k + 1 t[k] = v end
  end
  if sp then t.z = heights(t, sub(runs, sp + 1)) end
  S.tiles[key] = t
  return t
end

-- the class of global cell (gi, gj); nil where no tile is in the data
local function classAt(inst, gi, gj)
  local n = S.meta.n
  local t = tileOf(inst, floor(gi / n), floor(gj / n))
  if not t then return nil end
  return t[(gi % n) * n + gj % n + 1] or 0
end
W.ClassAt = classAt
-- the height (yd) of global cell (gi, gj): 0 without heights or data
local function zAt(inst, gi, gj)
  local n = S.meta.n
  local t = tileOf(inst, floor(gi / n), floor(gj / n))
  return t and t.z and t.z[(gi % n) * n + gj % n + 1] or 0
end
W.ZAt = zAt
-- class (nil: no data) and height of global cell (gi, gj) in one tile lookup (the A*'s)
function W.CellAt(inst, gi, gj)
  local n = S.meta.n
  local t = tileOf(inst, floor(gi / n), floor(gj / n))
  if not t then return nil, 0 end
  local k = (gi % n) * n + gj % n + 1
  return t[k] or 0, t.z and t.z[k] or 0
end
-- the run yards of a step of yd yards from a cell of class ca, height za to one of cb, zb: a swum yard K.SWIM_F, a
-- climbed yard K.UPHILL_K more; nil past K.CLIMB_TAN up, or that steep down past K.SAFE_FALL (#670)
local function stepCost(ca, za, cb, zb, yd)
  if ca == 2 or cb == 2 then return yd * K.SWIM_F end
  local dz = zb - za
  local lim = yd * K.CLIMB_TAN
  if dz > lim or (-dz > lim and -dz > K.SAFE_FALL) then return nil end
  return dz > 0 and yd + K.UPHILL_K * dz or yd
end
S.stepCost = stepCost

-- instance, north, west of a point: {inst, n, w} (world yards) or {map, x, y} (percent, DR.Geo)
local function world(p)
  if type(p) ~= "table" then return nil end
  if p.inst then return p.inst, p.n, p.w end
  local G = DR.Geo
  if G and G.World and p.map and p.x and p.y then return G.World(p.map, p.x, p.y) end
  return nil
end
local function cellOf(nn, ww)
  local st = S.meta.step
  return floor((32 * TILE - nn) / st), floor((32 * TILE - ww) / st)
end

-- the nearest open cell within K.SNAP of (gi, gj), or nil
local function snap(inst, gi, gj)
  local c = classAt(inst, gi, gj)
  if c == nil then return nil end
  if c > 0 then return gi, gj end
  for r = 1, K.SNAP do
    for di = -r, r do
      for dj = -r, r do
        if max(abs(di), abs(dj)) == r and (classAt(inst, gi + di, gj + dj) or 0) > 0 then return gi + di, gj + dj end
      end
    end
  end
  return nil
end

-- binary heap of (cost, index) (also route/walk/Leg.lua's)
local function push(h, c, i)
  local n = #h.c + 1
  h.c[n], h.i[n] = c, i
  while n > 1 do
    local p = floor(n / 2)
    if h.c[p] <= h.c[n] then break end
    h.c[p], h.c[n], h.i[p], h.i[n] = h.c[n], h.c[p], h.i[n], h.i[p]
    n = p
  end
end
local function pop(h)
  local n = #h.c
  local c, i = h.c[1], h.i[1]
  h.c[1], h.i[1] = h.c[n], h.i[n]
  h.c[n], h.i[n] = nil, nil
  n = n - 1
  local k = 1
  while true do
    local l, s = 2 * k, k
    if l <= n and h.c[l] < h.c[s] then s = l end
    if l + 1 <= n and h.c[l + 1] < h.c[s] then s = l + 1 end
    if s == k then break end
    h.c[s], h.c[k], h.i[s], h.i[k] = h.c[k], h.c[s], h.i[k], h.i[s]
    k = s
  end
  return c, i
end

-- the distance field (walked yards) from cell (ti, tj) over the box [i0, i1] x [j0, j1]: {i0, j0, w, h, d}; d and the
-- classes are arrays filled first (#669: 16 bytes a cell, not a hash entry), index (i - i0) * w + (j - j0) + 1
local HUGE = 1e18
local function field(inst, ti, tj, i0, i1, j0, j1, pause)
  local w, step = j1 - j0 + 1, S.meta.step
  local n = w * (i1 - i0 + 1)
  local d, cls, zs = {}, {}, {}
  for q = 1, n do d[q], cls[q] = HUGE, -1 end
  local h = { c = {}, i = {} }
  local function cl(idx)
    local v = cls[idx + 1]
    if v < 0 then
      v = classAt(inst, i0 + floor(idx / w), j0 + idx % w) or 0
      cls[idx + 1] = v
      zs[idx + 1] = zAt(inst, i0 + floor(idx / w), j0 + idx % w)
    end
    return v
  end
  local start = (ti - i0) * w + (tj - j0)
  d[start + 1] = 0
  push(h, 0, start)
  local pops = 0
  while #h.c > 0 do
    local c, idx = pop(h)
    pops = pops + 1
    if pause and pops % K.PAUSE_EVERY == 0 then pause() end
    if c <= d[idx + 1] then
      local gi, gj = floor(idx / w), idx % w
      local here = cl(idx)
      for di = -1, 1 do
        for dj = -1, 1 do
          local ni, nj = gi + di, gj + dj
          if (di ~= 0 or dj ~= 0) and ni >= 0 and nj >= 0 and ni <= i1 - i0 and nj < w then
            local nidx = ni * w + nj
            local v = cl(nidx)
            -- a diagonal step needs both side cells open (no corner cutting)
            if v > 0 and (di == 0 or dj == 0 or (cl(gi * w + nj) > 0 and cl(ni * w + gj) > 0)) then
              -- (the field runs from the target: the step walked is the neighbour's into this cell)
              local f = stepCost(v, zs[nidx + 1], here, zs[idx + 1], step * ((di ~= 0 and dj ~= 0) and DIAG or 1))
              local nc = f and c + f
              if nc and nc < d[nidx + 1] then d[nidx + 1] = nc push(h, nc, nidx) end
            end
          end
        end
      end
    end
  end
  return { i0 = i0, i1 = i1, j0 = j0, j1 = j1, w = w, d = d }
end

local function keep(key, f)
  local o = S.order
  if S.fields[key] then
    for q = #o, 1, -1 do if o[q] == key then table.remove(o, q) end end
  end
  S.fields[key] = f
  o[#o + 1] = key
  while #o > K.KEEP do S.fields[table.remove(o, 1)] = nil end
end

-- the yards walked from (na, wa) to (nb, wb) on instance inst (b's field kept), the straight yards; nil as W.Yards.
-- cells: the largest box searched now; #669: a bigger one up to K.MAX_CELLS goes to the roads job (3rd value: its key)
local function yardsAt(inst, na, wa, nb, wb, cells)
  local ai, aj = cellOf(na, wa)
  local bi, bj = cellOf(nb, wb)
  ai, aj = snap(inst, ai, aj)
  bi, bj = snap(inst, bi, bj)
  if not (ai and bi) then return nil end
  local straight = sqrt((na - nb) ^ 2 + (wa - wb) ^ 2)
  local key = inst .. ":" .. bi .. ":" .. bj
  local function at(fl)
    if not (fl and ai >= fl.i0 and ai <= fl.i1 and aj >= fl.j0 and aj <= fl.j1) then return nil end
    local v = fl.d[(ai - fl.i0) * fl.w + (aj - fl.j0) + 1]
    return v < HUGE and v or nil
  end
  local yd = at(S.fields[key])
  if not yd then
    local m = max(K.MARGIN, floor(K.MARGIN_F * max(abs(ai - bi), abs(aj - bj))))
    local i0, i1, j0, j1 = min(ai, bi) - m, max(ai, bi) + m, min(aj, bj) - m, max(aj, bj) + m
    local n = (i1 - i0 + 1) * (j1 - j0 + 1)
    if n > cells then
      local R = DR.Roads
      local J = R and R.JOB
      if n > K.MAX_CELLS or cells >= K.MAX_CELLS or not (J and R.Async and R.Async()) then return nil end
      local jk = "walkgrid:" .. key
      if not J.Pending(jk) then
        J.Want("walkgrid", jk, nil, nil, function(pause)
          keep(key, field(inst, bi, bj, i0, i1, j0, j1, pause))
          S.built = (S.built or 0) + 1
        end)
      end
      return nil, nil, jk
    end
    local f = field(inst, bi, bj, i0, i1, j0, j1)
    keep(key, f)
    S.built = (S.built or 0) + 1
    yd = at(f)
  end
  if not yd then return nil end
  return max(yd, straight), straight
end

-- The yards walked from a to b over the grid (b's field kept for the next call), the straight yards and the cells'
-- step; nil when the grid can't say (no data at an end, another continent, no way inside the box, a box too big).
function W.Yards(a, b)
  if not S.maps then return nil end
  local ia, na, wa = world(a)
  local ib, nb, wb = world(b)
  if ia == nil or ia ~= ib or not (na and wa and nb and wb) then return nil end
  local yd, straight = yardsAt(ia, na, wa, nb, wb, K.MAX_CELLS)
  if not yd then return nil end
  return yd, straight, S.meta.step
end

-- #669: the live rows' and the arrow's walk a -> b: walked yards and straight yards, nil without the grid (and true
-- while its field is made in the roads job). Kept per target (K.SLOTS) until a moves K.MOVE_YD or the field lands.
function W.Live(a, b)
  if not S.maps then return nil end
  local ia, na, wa = world(a)
  local ib, nb, wb = world(b)
  if ia == nil or ia ~= ib or not (na and wa and nb and wb) then return nil end
  local e, slots = nil, S.slots
  for q = 1, #slots do
    local s = slots[q]
    if s.inst == ib and s.n == nb and s.w == wb then e = s break end
  end
  local J = e and e.job and DR.Roads and DR.Roads.JOB
  local landed = J and not J.Pending(e.job)
  if e and not landed and abs(e.an - na) + abs(e.aw - wa) < K.MOVE_YD then
    if e.yd then return e.yd, e.st end
    return nil, nil, e.job ~= nil
  end
  if not e then
    e = slots[S.nextSlot] or {}
    slots[S.nextSlot] = e
    S.nextSlot = S.nextSlot % K.SLOTS + 1
    e.inst, e.n, e.w = ib, nb, wb
  end
  e.an, e.aw = na, wa
  e.yd, e.st, e.job = yardsAt(ia, na, wa, nb, wb, K.LIVE_SYNC)
  if e.yd then return e.yd, e.st end
  return nil, nil, e.job ~= nil
end

-- #669: seconds for walked yards yd at speed (the steering a grid path leaves out: K.LIVE_F)
function W.Sec(yd, speed) return yd * K.LIVE_F / ((speed and speed > 0) and speed or 7) end

-- #669: W.Live from your position (DR.Pos) to t ({map, x, y}); nil without the grid or a position
local you = {}
function W.FromYou(t)
  if not (S.maps and t and DR.Pos) then return nil end
  local pm, px, py = DR.Pos()
  if not (pm and px and py) then return nil end
  you.map, you.x, you.y = pm, px, py
  return W.Live(you, t)
end

-- #669: the yards the arrow's near and here checks use for t at d straight yards: the walk where a wall makes it
-- K.WALL_F longer, else d (the grid's 8-way steps add a few % on open ground)
function W.NearYards(t, d)
  if not (d and S.maps) then return d end
  local yd = W.FromYou(t)
  if yd and yd > d * K.WALL_F then return yd end
  return d
end

S.push, S.pop, S.snap, S.cellOf, S.world, S.tileOf = push, pop, snap, cellOf, world, tileOf
function W.Reset()
  S.tiles, S.nTiles, S.fields, S.order, S.slots, S.nextSlot = {}, 0, {}, {}, {}, 1
  if W.ResetLegs then W.ResetLegs() end
end
