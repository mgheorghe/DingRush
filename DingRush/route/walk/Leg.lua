-- Walk grid legs (#670): the router's walk a -> b by a bounded A* over DingRush_Data_Walk's cells (climbs, swims and
-- cliffs priced), cached per cell pair; Roads.Walk asks it first and the roads job runs it in slices.
local _, DR = ...
local W = DR.Walk
local K, S = W.K, W._
local floor, abs, max, min, sqrt = math.floor, math.abs, math.max, math.min, math.sqrt
local format = string.format

K.LEGS = 0 -- 1: Roads.Walk prices walks by the grid (off until the gate says EVEN/GAINS, #670)
K.LEG_F = 1.34
K.MAX_EXPAND = 8000
K.H_W = 1.01 -- (the heuristic's weight: ties broken toward the goal, the price at most 1% over)
K.LEG_CACHE = 4000
local DIAG = sqrt(2)
local cellAt = W.CellAt
local MI, MJ = { -1, 1, 0, 0, -1, -1, 1, 1 }, { 0, 0, -1, 1, -1, 1, -1, 1 } -- the 8 moves, the straight ones first

local L = { cache = {}, n = 0, stats = { runs = 0, hits = 0, none = 0, closed = 0 } }
W.legs = L

-- the cell pair of the walk a -> b: key, inst, ai, aj, bi, bj, straight yards; nil when the grid can't say (no data
-- at an end, another continent)
function W.LegKey(a, b)
  if not S.maps then return nil end
  local ia, na, wa = S.world(a)
  local ib, nb, wb = S.world(b)
  if ia == nil or ia ~= ib or not (na and wa and nb and wb) then return nil end
  local ai, aj = S.cellOf(na, wa)
  local bi, bj = S.cellOf(nb, wb)
  ai, aj = S.snap(ia, ai, aj)
  bi, bj = S.snap(ib, bi, bj)
  if not (ai and bi) then return nil end
  return format("%d:%d:%d>%d:%d", ia, ai, aj, bi, bj), ia, ai, aj, bi, bj, sqrt((na - nb) ^ 2 + (wa - wb) ^ 2)
end

-- the cached run yards of a pair (false: no way on the grid), nil when not worked out yet
function W.LegPeek(key)
  local v = key and L.cache[key]
  if v ~= nil then L.stats.hits = L.stats.hits + 1 end
  return v
end

-- A* from (ai, aj) to (bi, bj) in the box around both ends -> run yards, or nil (no way, or past K.MAX_EXPAND)
local function astar(inst, ai, aj, bi, bj, pause)
  local step = S.meta.step
  local m = max(K.MARGIN, floor(K.MARGIN_F * max(abs(ai - bi), abs(aj - bj))))
  local i0, i1, j0, j1 = min(ai, bi) - m, max(ai, bi) + m, min(aj, bj) - m, max(aj, bj) + m
  local w = j1 - j0 + 1
  local g, cls, zs, done = {}, {}, {}, {}
  local h = { c = {}, i = {} }
  local function cl(idx)
    local v = cls[idx]
    if v == nil then
      local gi, gj = i0 + floor(idx / w), j0 + idx % w
      local c, z = cellAt(inst, gi, gj)
      v = c or 0
      cls[idx], zs[idx] = v, z
    end
    return v
  end
  local function hh(i, j)
    local di, dj = abs(i - (bi - i0)), abs(j - (bj - j0))
    return (max(di, dj) + (DIAG - 1) * min(di, dj)) * step * K.H_W
  end
  local start, goal = (ai - i0) * w + (aj - j0), (bi - i0) * w + (bj - j0)
  g[start] = 0
  cl(start)
  S.push(h, hh(ai - i0, aj - j0), start)
  local closed, stepCost, push, ih, dstep = 0, S.stepCost, S.push, i1 - i0, step * DIAG
  while #h.c > 0 do
    local _, idx = S.pop(h)
    if not done[idx] then
      if idx == goal then L.stats.closed = L.stats.closed + closed return g[idx] end
      done[idx] = true
      closed = closed + 1
      if closed > K.MAX_EXPAND then return nil end
      if pause and closed % K.PAUSE_EVERY == 0 then pause() end
      local gi, gj, here, gc, zh = floor(idx / w), idx % w, cls[idx], g[idx], zs[idx]
      for k = 1, 8 do
        local di, dj = MI[k], MJ[k]
        local ni, nj = gi + di, gj + dj
        if ni >= 0 and nj >= 0 and ni <= ih and nj < w then
          local nidx = ni * w + nj
          if not done[nidx] then
            local v = cls[nidx]
            if v == nil then v = cl(nidx) end
            -- (a diagonal needs both side cells open: no corner cutting; the sides come first in MI / MJ)
            if v > 0 and (k <= 4 or ((cls[gi * w + nj] or cl(gi * w + nj)) > 0 and (cls[ni * w + gj] or cl(ni * w + gj)) > 0)) then
              local f = stepCost(here, zh, v, zs[nidx], k <= 4 and step or dstep)
              local ng = f and gc + f
              if ng and ng < (g[nidx] or 1e18) then g[nidx] = ng push(h, ng + hh(ni, nj), nidx) end
            end
          end
        end
      end
    end
  end
  return nil
end

-- The run yards walked a -> b over the grid (worked out once per cell pair; pause: the roads job's or the plan's
-- slice), at least the straight yards; nil when the grid can't say or finds no way (the roads and the straight line stay).
function W.Leg(a, b, pause)
  local key, inst, ai, aj, bi, bj, straight = W.LegKey(a, b)
  if not key then return nil end
  local v = L.cache[key]
  if v == nil then
    local maps = S.maps
    local yd = astar(inst, ai, aj, bi, bj, pause)
    L.stats.runs = L.stats.runs + 1
    if S.maps ~= maps then return nil end -- (the data changed under a pause)
    v = yd and max(yd * K.LEG_F, straight) or false
    if not yd then L.stats.none = L.stats.none + 1 end
    if L.n >= K.LEG_CACHE then L.cache, L.n = {}, 0 end
    L.cache[key], L.n = v, L.n + 1
  end
  return v or nil, straight
end

function W.ResetLegs() L.cache, L.n = {}, 0 end
