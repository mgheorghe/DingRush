-- Fights as landmarks (#1091): the yards run in a fight and outside one count apart, each with a factor learned from the
-- fixes that tell the truth; a fight starting slides the estimate along its leg to the nearest pack of spawns not yet used.
-- Pos.Tick asks Fight.Run for the pace and Fight.Fix for the slide; Pos.Jump's records get the signed error and the yards.
local DR = DingRush
local D = DR.Dungeon
local Pos = D.Pos
local along, saved = Pos._.along, Pos._.saved

local sqrt, floor, max, min, abs, huge = math.sqrt, math.floor, math.max, math.min, math.abs, math.huge
local type, pairs, ipairs, tonumber = type, pairs, ipairs, tonumber

local Fight = { K = { OUT = 1, IN = 0.5, OUT_LO = 0.7, OUT_HI = 1.05, IN_LO = 0, IN_HI = 1, PACE_MIN = 8, RUN_MIN = 20,
  RATIO_LO = 0.3, RATIO_HI = 1.5, PACK_YD = 8, PACK_MAX = 30, PACK_OFF = 20, PULL_BACK = 8, SNAP_MIN = 10, SNAP_MAX = 35,
  FIGHT_YD = 15 }, on = false, pending = false, ranIn = 0, ranOut = 0, used = {}, packs = {},
  moving = false, sure = false, lastSpeed = nil, odoIn = 0, odoOut = 0 } -- docs: Loaded.lua
Pos.Fight = Fight
local K = Fight.K

---------------------------------------------------------------------------------------------------- the pace
local function store()
  if type(DingRushDB) ~= "table" then return nil end
  local p = DingRushDB.dpace
  if type(p) ~= "table" then
    p = { n = 0, oo = 0, oi = 0, ii = 0, od = 0, id = 0 }
    DingRushDB.dpace = p
  end
  return p
end

-- Fight.Factors() -> the share of a yard that is progress along the route outside a fight and in one: the least-squares
-- fit of the learned samples once PACE_MIN are in (each kept inside its bounds), else OUT and IN.
function Fight.Factors()
  local p = store()
  if not p or p.n < K.PACE_MIN then return K.OUT, K.IN end
  if p.oo <= 0 then return K.OUT, K.IN end
  if p.ii < 1 then return max(K.OUT_LO, min(K.OUT_HI, p.od / p.oo)), K.IN end -- no running in fights seen yet
  local det = p.oo * p.ii - p.oi * p.oi
  local a, b
  if det <= 1e-3 * p.oo * p.ii then -- the two always in one proportion: one factor for every yard is all they tell
    a = (p.od + p.id) / (p.oo + 2 * p.oi + p.ii)
    b = a
  else
    a, b = (p.od * p.ii - p.id * p.oi) / det, (p.id * p.oo - p.od * p.oi) / det
  end
  return max(K.OUT_LO, min(K.OUT_HI, a)), max(K.IN_LO, min(K.IN_HI, b))
end

-- Fight.Factor() -> the factor now (in a fight or not).
function Fight.Factor()
  local a, b = Fight.Factors()
  return Fight.on and b or a
end

-- Fight.Speed(speed) -> your speed: the game's, and in a fight, where it hides it (#1098), the last one it gave while
-- the moving events say you move (only once such an event came in this fight: before it nothing is known).
function Fight.Speed(speed)
  if speed and speed > 0 then
    Fight.lastSpeed = speed
  elseif speed == nil and Fight.on and Fight.sure then
    speed = Fight.moving and (Fight.lastSpeed or Pos.K.RUN_YDS) or 0
  end
  return speed
end

-- Fight.Run(speed, dt) -> the speed that counts as progress; the raw yards go to the in-fight or the outside sum.
function Fight.Run(speed, dt)
  speed = Fight.Speed(speed)
  if not (speed and speed > 0) then return speed end
  local d = speed * min(max(dt or 0, 0), Pos.K.DT_MAX)
  if Fight.on then Fight.ranIn = Fight.ranIn + d else Fight.ranOut = Fight.ranOut + d end
  if Fight.on then Fight.odoIn = Fight.odoIn + d else Fight.odoOut = Fight.odoOut + d end -- #1461: since entering
  return speed * Fight.Factor()
end

-- Fight.Learn(yards) -> true when the yards run since the last true fix became a sample: yards = the route between
-- the two fixes. Too little running, or a ratio no walk explains (a detour, a run back after a wipe), teaches nothing.
function Fight.Learn(yards)
  local o, i = Fight.ranOut, Fight.ranIn
  Fight.ranOut, Fight.ranIn = 0, 0
  local p = store()
  if not (p and yards and o + i >= K.RUN_MIN) then return false end
  local ratio = yards / (o + i)
  if ratio < K.RATIO_LO or ratio > K.RATIO_HI then return false end
  p.n, p.oo, p.oi, p.ii, p.od, p.id = p.n + 1, p.oo + o * o, p.oi + o * i, p.ii + i * i, p.od + o * yards, p.id + i * yards
  return true
end

---------------------------------------------------------------------------------------------------- the packs
-- Fight.Packs(map) -> {x1, y1, x2, y2, ...}: the middles of the map's spawn groups (points within PACK_YD of a neighbour,
-- found on a grid), without the ones wider than PACK_MAX (a crowd names no place). Cached per map.
function Fight.Packs(map)
  local list = Fight.packs[map]
  if list then return list end
  list = {}
  Fight.packs[map] = list
  local sp = DR.DungeonSpawns and DR.DungeonSpawns[map]
  if not sp then return list end
  local xs, ys, cell, n, c = {}, {}, {}, 0, K.PACK_YD
  for _, pts in pairs(sp) do
    for k = 1, #pts - 1, 2 do
      n = n + 1
      xs[n], ys[n] = pts[k], pts[k + 1]
      local key = floor(pts[k] / c) * 100003 + floor(pts[k + 1] / c)
      local t = cell[key]
      if not t then t = {}; cell[key] = t end
      t[#t + 1] = n
    end
  end
  local parent = {}
  for i = 1, n do parent[i] = i end
  local function root(i)
    while parent[i] ~= i do parent[i] = parent[parent[i]]; i = parent[i] end
    return i
  end
  for i = 1, n do
    local gx, gy = floor(xs[i] / c), floor(ys[i] / c)
    for dx = -1, 1 do
      for dy = -1, 1 do
        local t = cell[(gx + dx) * 100003 + gy + dy]
        for k = 1, t and #t or 0 do
          local j = t[k]
          if j > i and (xs[i] - xs[j]) ^ 2 + (ys[i] - ys[j]) ^ 2 <= c * c then parent[root(j)] = root(i) end
        end
      end
    end
  end
  local g = {}
  for i = 1, n do
    local r = root(i)
    local a = g[r]
    if not a then a = { 0, 0, 0, huge, huge, -huge, -huge }; g[r] = a end
    a[1], a[2], a[3] = a[1] + xs[i], a[2] + ys[i], a[3] + 1
    a[4], a[5], a[6], a[7] = min(a[4], xs[i]), min(a[5], ys[i]), max(a[6], xs[i]), max(a[7], ys[i])
  end
  for _, a in pairs(g) do
    if (a[6] - a[4]) ^ 2 + (a[7] - a[5]) ^ 2 <= K.PACK_MAX * K.PACK_MAX then
      list[#list + 1] = a[1] / a[3]
      list[#list + 1] = a[2] / a[3]
    end
  end
  return list
end

-- The yards along leg f nearest x, y, how far off the leg that is, and whether x, y lies behind the leg's start.
local function project(f, x, y)
  local pts, pos, bs, bd, behind = f.pts, 0, 0, huge, false
  for i = 1, #pts - 3, 2 do
    local ax, ay = pts[i], pts[i + 1]
    local dx, dy = pts[i + 2] - ax, pts[i + 3] - ay
    local l2 = dx * dx + dy * dy
    local raw = l2 > 0 and ((x - ax) * dx + (y - ay) * dy) / l2 or 0
    local t = max(0, min(1, raw))
    local d = (ax + dx * t - x) ^ 2 + (ay + dy * t - y) ^ 2
    local l = sqrt(l2)
    if d < bd then bd, bs, behind = d, pos + l * t, pos == 0 and raw < 0 end
    pos = pos + l
  end
  return bs, sqrt(bd), behind
end
Fight.Project = project

-- The packs along leg f of map: f.packs = {pack index, yards along, ...} for the ones within PACK_OFF of it.
local function onLeg(map, f)
  local t = f.packs
  if t then return t end
  t = {}
  f.packs = t
  local list = Fight.Packs(map)
  for k = 1, #list - 1, 2 do
    local s, off, behind = project(f, list[k], list[k + 1])
    if off <= K.PACK_OFF and not behind then t[#t + 1] = (k + 1) / 2; t[#t + 1] = s end
  end
  return t
end

-- Fight.Fix(map, e, st) -> true when a fight that just started slid st along its leg: to PULL_BACK before the nearest
-- pack not yet used, within the estimate's radius (SNAP_MIN to SNAP_MAX). The pack is used up either way.
function Fight.Fix(map, e, st)
  if not Fight.pending then return false end
  Fight.pending = false
  if not (st and map) or Pos.state.pull or st.src == "area" or st.src == "game" or st.r > Pos.K.ROUTE_MAX then return false end
  local f = st.follow
  if type(f) ~= "table" then
    f = Pos.Leg(map, e, st.x, st.y, st.z)
    if not f then return false end
    st.follow, st.followWho = f, f.who
  end
  local used = Fight.used[map]
  if not used then used = {}; Fight.used[map] = used end
  local t, win = onLeg(map, f), max(K.SNAP_MIN, min(K.SNAP_MAX, st.r))
  local best, bd, bs = nil, win, nil
  for k = 1, #t - 1, 2 do
    local s = max(0, t[k + 1] - K.PULL_BACK)
    local d = abs(s - f.at)
    if not used[t[k]] and d <= bd then best, bd, bs = t[k], d, s end
  end
  if not best then return false end
  used[best] = true
  local was = { x = st.x, y = st.y, r = st.r, src = st.src }
  f.at = min(f.len, bs)
  st.x, st.y, st.z = along(f, f.at)
  st.src, st.who, st.r = "fight", nil, K.FIGHT_YD
  local sv = saved(map)
  Pos.Count(sv, "fight")
  Fight.base(sv, was, st)
  return true
end

---------------------------------------------------------------------------------------------------- the fixes
-- Pos.Jump with the fight's part: a true fix (a door, a pull, a kill) also saves the signed error along the leg (a: the
-- fix lies that far ahead of the estimate) and the yards run in and out of fights since the last one, and teaches the pace.
Fight.base = Pos.Jump
function Pos.Jump(sv, was, fix)
  Fight.base(sv, was, fix)
  if was and fix and fix.src == "pull" then -- #1461: the estimate a boss pull is about to replace, for its bk record
    Pos.prePull = { x = was.x, y = was.y, r = was.r, src = was.src, who = fix.who }
  end
  local list = sv and sv.jumps
  local rec = list and list[#list]
  if not (rec and was and fix) then return end
  rec.i, rec.o = floor(Fight.ranIn + 0.5), floor(Fight.ranOut + 0.5)
  local f = was.follow
  if type(f) == "table" then
    local s, off = project(f, fix.x, fix.y)
    if off <= K.PACK_OFF then rec.a = floor(s - f.at + 0.5) end
  end
  local map = Pos.state.map
  local a = Fight.last and Fight.last.map == map and D.WalkNearest and D.WalkNearest(map, Fight.last.x, Fight.last.y)
  local b = a and D.WalkNearest(map, fix.x, fix.y)
  local _, yards = nil, nil
  if a and b and D.WalkPath then _, yards = D.WalkPath(map, a, b) end
  rec.learned = Fight.Learn(yards) or nil
  Fight.last = { map = map, x = fix.x, y = fix.y }
end

-- The first estimate in an instance (the entrance): the yards run and the pace's next sample start from it.
-- #1461: the yards since entering start over too, except over a /reload inside (last: the saved estimate, with them).
function Fight.Seed(map, st, last)
  Fight.ranIn, Fight.ranOut, Fight.pending = 0, 0, false
  Fight.last = st and st.src == "entry" and { map = map, x = st.x, y = st.y } or nil
  local kept = st and st.src == "restored" and type(last) == "table" and last or nil
  Fight.odoOut, Fight.odoIn, Pos.prePull = kept and tonumber(kept.o) or 0, kept and tonumber(kept.i) or 0, nil
end

-- D.KillPlace(name, alt) -> the bk record's place (#1461), all in whole yards: the estimate as the boss died (x, y,
-- radius, source), the yards run outside and inside fights since entering, then the estimate its pull replaced
-- (x, y, radius, source) when a pull of this boss (by either name) did. Nothing without an estimate.
function D.KillPlace(name, alt)
  local st = Pos.state.st
  if not (st and st.x and st.y) then return end
  local function yd(v) return floor((tonumber(v) or 0) + 0.5) end
  if st.src == "game" then return yd(st.x), yd(st.y), yd(st.r), st.src end -- the game's own place: no yards are summed
  local p = Pos.prePull
  if not (p and p.who and (p.who == name or p.who == alt)) then
    return yd(st.x), yd(st.y), yd(st.r), st.src, yd(Fight.odoOut), yd(Fight.odoIn)
  end
  Pos.prePull = nil
  return yd(st.x), yd(st.y), yd(st.r), st.src, yd(Fight.odoOut), yd(Fight.odoIn), yd(p.x), yd(p.y), yd(p.r), p.src
end

-- A new instance, or leaving one: the packs are all alive again and the sums start over.
function Fight.Reset()
  Fight.used, Fight.pending, Fight.ranIn, Fight.ranOut, Fight.last = {}, false, 0, 0, nil
end

local safe = function(fn) return DR.Safe("dungeon fight", fn) end
DR:On("PLAYER_REGEN_DISABLED", safe(function()
  Fight.on, Fight.sure = true, false
  if Pos.state.map then Fight.pending = true end
end))
DR:On("PLAYER_REGEN_ENABLED", safe(function() Fight.on, Fight.pending, Fight.sure = false, false, false end))
-- The moving events: in a fight they are all that tells of your movement; each one there is counted per map ("fmove").
local function moved(on)
  Fight.moving = on
  if Fight.on then
    Fight.sure = true
    if Pos.state.map then Pos.Count(saved(Pos.state.map), "fmove") end
  end
end
DR:On("PLAYER_STARTED_MOVING", function() moved(true) end)
DR:On("PLAYER_STOPPED_MOVING", function() moved(false) end)
DR:On("PLAYER_ENTERING_WORLD", safe(function()
  Fight.on = (InCombatLockdown and InCombatLockdown()) and true or false
  if not (IsInInstance and IsInInstance()) then Fight.Reset() end
end))
