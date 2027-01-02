-- Dungeon position (#847): where you are inside an instance (no client coordinates there), from the entrance you came
-- in by, nameplates and target matched to the creature spawns (SpawnData.lua), your kills and dead reckoning.
-- D.MapPos() -> wx, wy (world yards, x north, y west), radius in yards, source, height; nil without an estimate.
local DR = DingRush
local D = DR.Dungeon

local sqrt, cos, sin, floor, max, min, huge = math.sqrt, math.cos, math.sin, math.floor, math.max, math.min, math.huge
local type, pairs, ipairs, pcall, tonumber, tostring, select = type, pairs, ipairs, pcall, tonumber, tostring, select

local Pos = { K = { NP_YD = 20, NEAR_YD = 10, FOLLOW_YD = 28, KILL_MELEE_YD = 8, KILL_RANGED_YD = 36, KILL_SEC = 3,
  WANDER_YD = 6, STEP_YD = 2, MAX_CAND = 200, RUN_YDS = 7, DRIFT = 0.15, TICK = 0.5, LEARN_YD = 50, ZONE_PAD = 20,
  ZONE_MIN = 3, DT_MAX = 2, PROBES = 3, PROBE_SEC = 5, SEED_YD = 10, RESTORE_SEC = 300, OUT_SEC = 600, BOSS_YD = 25,
  PULL_YD = 30, YOU_YD = 8, ROUTE_DRIFT = 0.15, GUESS_DRIFT = 0.3, ROUTE_MAX = 100, DOOR_YD = 8,
  DOOR_SEC = 15, JUMPS = 60, NAV_SEC = 1, TURN_FRAMES = 6000, TURN_IDLE_SEC = 0.5,
  NPC_YD = 6, LOOT_YD = 30, WATER_YD = 10, WATER_WIN = 40, WATER_STEP = 2 } } -- docs: Loaded.lua
D.Pos = Pos
local K = Pos.K

local function dist(ax, ay, bx, by) local dx, dy = ax - bx, ay - by; return sqrt(dx * dx + dy * dy) end

-- The point of list pts (x1, y1, x2, y2, ...) nearest to x, y: px, py, distance, index.
local function nearest(pts, x, y)
  local bx, by, bd, bi = nil, nil, huge, nil
  for i = 1, #pts - 1, 2 do
    local d = dist(pts[i], pts[i + 1], x, y)
    if d < bd then bx, by, bd, bi = pts[i], pts[i + 1], d, i end
  end
  return bx, by, bd, bi
end

-- The walk node nearest x, y (#1004: z given, nearest in 3D so stacked floors keep apart): index, its height.
local function walkNode(map, x, y, z)
  local g = DR.DungeonWalk and DR.DungeonWalk[map]
  local n, gz = g and g.n, g and g.z
  if not (n and x and y) then return nil end
  local best, bd = nil, huge
  for i = 1, #n / 2 do
    local dx, dy = n[2 * i - 1] - x, n[2 * i] - y
    local d = dx * dx + dy * dy
    if z and gz and gz[i] then d = d + 4 * (gz[i] - z) ^ 2 end
    if d < bd then best, bd = i, d end
  end
  return best, best and gz and gz[best]
end
Pos.WalkNode = walkNode

local function inBox(b, x, y, pad)
  return x >= b[1] - pad and x <= b[3] + pad and y >= b[2] - pad and y <= b[4] + pad
end

-- Pos.Solve(spawns, obs, prior, zone) -> {x, y, r, n (observations agreeing), ties} or nil.
-- obs = {{npc, r, pts (optional exact points)}}; prior = {x, y, r} picks among equal candidates and narrows;
-- zone = a learned sub-zone box {x0, y0, x1, y1}: candidates outside it lose.
function Pos.Solve(spawns, obs, prior, zone)
  local list = {}
  for _, o in ipairs(obs or {}) do
    local pts = o.pts or (spawns and spawns[o.npc])
    if pts and #pts >= 2 then list[#list + 1] = { pts = pts, r = (o.r or K.NP_YD) + K.WANDER_YD } end
  end
  if #list == 0 then return nil end
  table.sort(list, function(a, b) return #a.pts < #b.pts end)
  local base = list[1]
  local best, bestScore, ties = nil, -huge, {}
  for i = 1, min(#base.pts - 1, K.MAX_CAND * 2), 2 do
    local cx, cy = base.pts[i], base.pts[i + 1]
    local score = 1
    for j = 2, #list do
      local _, _, d = nearest(list[j].pts, cx, cy)
      if d <= base.r + list[j].r then score = score + 1 end
    end
    if zone and not inBox(zone, cx, cy, K.ZONE_PAD) then score = score - 0.5 end
    if prior and dist(cx, cy, prior.x, prior.y) <= prior.r + base.r then score = score + 0.25 end
    if score > bestScore + 1e-9 then best, bestScore, ties = { cx, cy }, score, { cx, cy }
    elseif score > bestScore - 1e-9 then ties[#ties + 1] = cx; ties[#ties + 1] = cy end
  end
  if prior and #ties > 2 then
    local bx, by = nearest(ties, prior.x, prior.y)
    best = { bx, by }
  end
  local cx, cy = best[1], best[2]
  -- the discs that agree with the candidate, then the grid points inside all of them (and the prior, if it overlaps)
  local discs = { { cx, cy, base.r } }
  for j = 2, #list do
    local px, py, d = nearest(list[j].pts, cx, cy)
    if d <= base.r + list[j].r then discs[#discs + 1] = { px, py, list[j].r } end
  end
  local function sample(usePrior)
    local sx, sy, n, pts = 0, 0, 0, {}
    local step = K.STEP_YD
    for gx = cx - base.r, cx + base.r, step do
      for gy = cy - base.r, cy + base.r, step do
        local ok = not usePrior or dist(gx, gy, prior.x, prior.y) <= prior.r
        for k = 1, #discs do
          if not ok then break end
          local c = discs[k]
          ok = dist(gx, gy, c[1], c[2]) <= c[3]
        end
        if ok then sx, sy, n = sx + gx, sy + gy, n + 1; pts[#pts + 1] = gx; pts[#pts + 1] = gy end
      end
    end
    return sx, sy, n, pts
  end
  local sx, sy, n, pts = sample(prior ~= nil)
  if n == 0 then sx, sy, n, pts = sample(false) end
  if n == 0 then return { x = cx, y = cy, r = base.r, n = #discs, ties = #ties / 2 } end
  local mx, my, r = sx / n, sy / n, 0
  for i = 1, #pts - 1, 2 do r = max(r, dist(pts[i], pts[i + 1], mx, my)) end
  r = r + K.STEP_YD
  -- equal candidates elsewhere and no prior to choose: the radius covers them all
  if not prior then for i = 1, #ties - 1, 2 do r = max(r, dist(ties[i], ties[i + 1], mx, my) + base.r) end end
  return { x = mx, y = my, r = r, n = #discs, ties = #ties / 2 }
end

-- Pos.Merge(prior, fix): the fix narrowed by a prior that agrees (inverse-variance mean); the fix when they disagree.
function Pos.Merge(prior, fix)
  if not prior then return fix end
  if not fix then return prior end
  if dist(prior.x, prior.y, fix.x, fix.y) > prior.r + fix.r then return fix end
  local wa, wb = 1 / (prior.r * prior.r), 1 / (fix.r * fix.r)
  return { x = (prior.x * wa + fix.x * wb) / (wa + wb), y = (prior.y * wa + fix.y * wb) / (wa + wb),
    r = min(prior.r, fix.r), n = fix.n, ties = fix.ties }
end

-- Pos.Reckon(st, dt, facing, speed, cap): moves the estimate along facing (radians counter-clockwise from north) and
-- grows its radius; with no facing only the radius grows, up to cap (#866: the sub-zone's area) when given.
function Pos.Reckon(st, dt, facing, speed, cap)
  if not st or not dt or dt <= 0 or not speed or speed <= 0 then return st end
  dt = min(dt, K.DT_MAX)
  if facing then
    st.x, st.y = st.x + cos(facing) * speed * dt, st.y + sin(facing) * speed * dt
    st.r = st.r + speed * dt * K.DRIFT
    st.src, st.z = "reckon", nil
  elseif not cap or st.r < cap then
    st.r = cap and min(cap, st.r + speed * dt) or st.r + speed * dt
  end
  return st
end

-- The point d yards along route f (pts x1, y1, x2, y2, ...; z one height per point or nil): x, y, z; the end past it.
local function along(f, d)
  local pts, zs = f.pts, f.z
  for i = 1, #pts - 3, 2 do
    local l = dist(pts[i], pts[i + 1], pts[i + 2], pts[i + 3])
    if d <= l then
      local t, k = l > 0 and d / l or 0, (i + 1) / 2
      local za, zb = zs[k], zs[k + 1]
      return pts[i] + (pts[i + 2] - pts[i]) * t, pts[i + 1] + (pts[i + 3] - pts[i + 1]) * t,
        za and zb and (za + (zb - za) * t) or za or zb
    end
    d = d - l
  end
  return pts[#pts - 1], pts[#pts], zs[#pts / 2]
end

-- Pos.Goal(map, e) -> walk node, boss, direct: the first boss still to kill, in D:NextBoss's order, that the walk graph
-- places (its node, else the node nearest its room's anchor, as the map's route); direct: it is the card's next boss.
-- orGuess (the estimate's own leg): with none left to name, the nearest living one, and a fourth value true (#1462).
function Pos.Goal(map, e, orGuess)
  local g = DR.DungeonWalk and DR.DungeonWalk[map]
  if not (g and e and D.OneDown) then return nil end
  local list = type(e.bosses) == "table" and e.bosses or {}
  local killed = D.OneDown(list, D.RunKilled(e))
  local from, nth = D.LastDown(list, killed), 0
  for i, b in ipairs(list) do
    if not (b.npc and killed[b.npc]) and D.WillName(b, i, from) then
      nth = nth + 1
      local to = b.npc and g.b and g.b[b.npc]
      if not to and D.WalkNearest and D.BossAnchor then to = D.WalkNearest(map, D.BossAnchor(map, b)) end
      if to then return to, b, nth == 1 end
    end
  end
  if orGuess and nth == 0 and D.NearestLeft then
    local b, to = D.NearestLeft(e)
    if b then return to, b, false, true end
  end
  return nil
end

-- Pos.Leg(map, e, x, y, z) -> {pts, z, nodes, at = 0, len, who, npc, direct}: the walk from x, y to Pos.Goal's boss,
-- never back to a node behind you first (nodes: its walk nodes); nil without a graph, a boss with a place or a way.
function Pos.Leg(map, e, x, y, z)
  local to, nb, direct, guess = Pos.Goal(map, e, true)
  local g = to and DR.DungeonWalk[map]
  local here = to and walkNode(map, x, y, z)
  local path = here and D.WalkPath and D.WalkPath(map, to, here) -- the boss's cached tree; reversed below
  if not path then return nil end
  local gz, n, first = g.z or {}, g.n, #path
  if first >= 2 then
    local a, b = path[first], path[first - 1]
    local ax, ay = n[2 * a - 1], n[2 * a]
    if (ax - x) * (n[2 * b - 1] - ax) + (ay - y) * (n[2 * b] - ay) < 0 then first = first - 1 end
  end
  local pts, zs, nodes, len = { x, y }, { z or gz[here] }, {}, 0
  for i = first, 1, -1 do
    local k = path[i]
    pts[#pts + 1], pts[#pts + 2], zs[#zs + 1], nodes[#nodes + 1] = n[2 * k - 1], n[2 * k], gz[k], k
    len = len + dist(pts[#pts - 3], pts[#pts - 2], pts[#pts - 1], pts[#pts])
  end
  return { pts = pts, z = zs, nodes = nodes, at = 0, len = len, who = nb.name, npc = nb.npc, direct = direct, guess = guess }
end

-- Pos.Follow(map, e, st, dt, speed, cap) -> true when it moved st (#880): no facing but moving, the estimate walks
-- Pos.Leg (a new one when its boss changes, #1088) by the distance run, stops at its end and carries the height (#1004);
-- the radius grows ROUTE_DRIFT (a guessed boss's leg: GUESS_DRIFT) per yard up to cap. A fix is a new st: a new leg.
function Pos.Follow(map, e, st, dt, speed, cap, zone, reach)
  if not (st and dt and dt > 0 and speed and speed > 0) or st.r > K.ROUTE_MAX or st.src == "area" then return false end
  local _, nb = Pos.Goal(map, e, true)
  local who = nb and nb.name
  if st.followWho ~= who then st.follow, st.followWho = nil, who end
  local f = st.follow
  if f == false then return false end -- no route from this estimate
  if not f then
    f = Pos.Leg(map, e, st.x, st.y, st.z) or false
    st.follow = f
    if not f then return false end
  end
  if f.at >= f.len then -- at the boss: off the route, plain reckoning
    if st.src == "route" or st.src == "guess" then st.src, st.who = "reckon", nil end
    return false
  end
  local step = min(dt, K.DT_MAX)
  local d = min(speed * step, f.len - f.at)
  -- #1375: f.far, how far the yards run can have carried you (reach: the game's speed outside a fight), from a fix's f.at anew
  local far = ((f.farAt == f.at and f.far) or f.at) + max(reach or speed, speed) * step
  if zone and Pos.Room then -- #1098: not out of the room you are in
    far = Pos.Room.Hold(map, f, zone, f.at, far)
    d = Pos.Room.Hold(map, f, zone, f.at, f.at + d) - f.at
  end
  f.at = f.at + d
  f.far, f.farAt = min(f.len, max(far, f.at)), f.at
  st.x, st.y, st.z = along(f, f.at)
  st.src, st.who = f.guess and "guess" or "route", f.who
  st.r = max(st.r, min(st.r + d * (f.guess and K.GUESS_DRIFT or K.ROUTE_DRIFT), cap or huge))
  return true
end

-- Pos.Ahead(st) -> the walk nodes of st's leg from the estimate to the farthest the yards run can have carried you
-- (#1375); nil off a route, or with none in between.
function Pos.Ahead(st)
  local f = st and (st.src == "route" or st.src == "guess") and st.follow
  if type(f) ~= "table" or not f.far or f.farAt ~= f.at or f.far <= f.at then return nil end
  local out, s, pts = {}, 0, f.pts
  for q = 1, #f.nodes do
    s = s + dist(pts[2 * q - 1], pts[2 * q], pts[2 * q + 1], pts[2 * q + 2])
    if s > f.far then break end
    if s >= f.at then out[#out + 1] = f.nodes[q] end
  end
  return out[1] and out or nil
end

---------------------------------------------------------------------------------------------------- runtime
local state = { st = nil, map = nil, kills = {}, hits = {}, t = nil, zone = nil, down = nil, downKey = nil, pull = nil }
Pos.state = state

local function plain(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if not ok then return nil end
  return DR.Plain(v)
end

-- The spawn uid and npc of a creature GUID ("Creature-0-srv-inst-zone-npc-uid").
local function guidParts(guid)
  if type(guid) ~= "string" then return nil end
  local kind, _, _, _, _, npc, uid = strsplit("-", guid)
  if kind ~= "Creature" then return nil end
  return tonumber(npc), uid
end

-- Pos.Count(sv, what): the per-map tally of the estimator's work (fix, kill, seed), saved for the next upload.
function Pos.Count(sv, what)
  if not sv then return end
  local n = sv.n or {}
  sv.n = n
  n[what] = (n[what] or 0) + 1
end

-- Pos.Jump(sv, was, fix): how far a pull, kill or door fix moved the estimate, the last JUMPS kept per map (#1088):
-- the error the estimate had gathered since its last fix, read from the saved file after a run.
function Pos.Jump(sv, was, fix)
  if not (sv and was and fix) then return end
  local list = sv.jumps or {}
  sv.jumps = list
  list[#list + 1] = { t = (time and time()) or 0, src = fix.src, was = was.src, r = floor(was.r + 0.5),
    d = floor(dist(was.x, was.y, fix.x, fix.y) + 0.5) }
  while #list > K.JUMPS do table.remove(list, 1) end
end

local function saved(map)
  if type(DingRushDB) ~= "table" then return nil end
  DingRushDB.dpos = DingRushDB.dpos or {}
  local s = DingRushDB.dpos[map] or { zones = {}, uids = {} }
  DingRushDB.dpos[map] = s
  return s
end

local function npRange()
  local fn = (C_CVar and C_CVar.GetCVar) or _G.GetCVar
  local v = tonumber(plain(fn, "nameplateMaxDistance"))
  return (v and v > 0) and v or K.NP_YD
end

-- #866: the spawns of the creatures named name in map (SpawnData.lua's names; a hidden GUID still shows a name) and
-- the first of their npcs; nil for an unknown name.
local namePts = {}
function Pos.NamePts(map, name)
  local names, sp = DR.DungeonSpawnNames and DR.DungeonSpawnNames[map], DR.DungeonSpawns and DR.DungeonSpawns[map]
  local ids = names and sp and type(name) == "string" and names[name]
  if not ids then return nil end
  if type(ids) ~= "table" then return sp[ids], ids end
  local key = map .. ":" .. name
  local pts = namePts[key]
  if not pts then
    pts = {}
    for _, id in ipairs(ids) do
      for _, v in ipairs(sp[id] or {}) do pts[#pts + 1] = v end
    end
    namePts[key] = pts
  end
  return pts, ids[1]
end

-- The observations now: the nameplates, the target's range band and the kills waiting; and how many are kills.
-- #866: a plate or target with no readable GUID is matched by its name (map given); Pos.blind = hostile plates in view
-- and none readable (true), one readable (false), nil before the first.
function Pos.Observe(spawns, sv, map)
  local obs, rng, nk = {}, npRange(), 0
  local seen, read = 0, 0
  for _, p in ipairs(DR.Plates and DR.Plates() or {}) do
    local npc, uid = guidParts(p.guid)
    local pts
    if not npc and not p.guid and map then pts, npc = Pos.NamePts(map, p.name) end
    if p.hostile and not p.player then
      seen = seen + 1
      if p.guid or p.name then read = read + 1 end
    end
    if npc and not p.player and (pts or spawns[npc]) then
      local o = { npc = npc, r = rng, uid = uid, pts = pts }
      local at = uid and sv and sv.uids[uid]
      if at and at.npc == npc then o.pts = { at.x, at.y } end
      obs[#obs + 1] = o
    end
  end
  if seen > 0 then Pos.blind = read == 0 end
  local tguid = plain(UnitGUID, "target")
  local npc = guidParts(tguid)
  local tpts
  if not npc and not tguid and map and not plain(UnitIsPlayer, "target") then
    tpts, npc = Pos.NamePts(map, plain(UnitName, "target"))
  end
  -- CheckInteractDistance is protected in combat on Forever: a call there raises ADDON_ACTION_BLOCKED, pcall or not
  local combat = (InCombatLockdown and InCombatLockdown()) or plain(UnitAffectingCombat, "player")
  if npc and (tpts or spawns[npc]) and not combat then
    local r = plain(CheckInteractDistance, "target", 3) and K.NEAR_YD
      or (plain(CheckInteractDistance, "target", 4) and K.FOLLOW_YD) or nil
    if r then obs[#obs + 1] = { npc = npc, r = r, pts = tpts } end
  end
  for i = #state.kills, 1, -1 do
    local k = state.kills[i]
    if spawns[k.npc] then obs[#obs + 1] = { npc = k.npc, r = k.r }; nk = nk + 1 end
    state.kills[i] = nil
  end
  return obs, nk
end

-- A tight fix teaches its sub-zone's box and the nameplates' spawn uids (the uid's nearest spawn, if only one is near).
local function learn(sv, st, zone, obs, spawns)
  if not sv then return end
  if zone and zone ~= "" and st.r <= K.LEARN_YD then
    local b = sv.zones[zone] or { st.x, st.y, st.x, st.y, n = 0 }
    b[1], b[2], b[3], b[4] = min(b[1], st.x), min(b[2], st.y), max(b[3], st.x), max(b[4], st.y)
    b.n = (b.n or 0) + 1
    sv.zones[zone] = b
  end
  for _, o in ipairs(obs) do
    if o.uid and not o.pts then
      local pts, near, nx, ny = spawns[o.npc], 0, nil, nil
      for i = 1, #pts - 1, 2 do
        if dist(pts[i], pts[i + 1], st.x, st.y) <= o.r + K.WANDER_YD + st.r then near, nx, ny = near + 1, pts[i], pts[i + 1] end
      end
      if near == 1 then sv.uids[o.uid] = { npc = o.npc, x = nx, y = ny } end
    end
  end
end

-- Pos.Entry(entries, spawns, out) -> x, y: the entrance you came in by. out = {cont, x, y}, your last open-world
-- position: the entrance whose trigger is nearest on that continent; else the one that lands nearest the spawns.
function Pos.Entry(entries, spawns, out)
  if type(entries) ~= "table" or #entries == 0 then return nil end
  local best, bd = nil, huge
  if out and out.x then
    for _, e in ipairs(entries) do
      local d = (e[1] == out.cont) and dist(e[2], e[3], out.x, out.y) or huge
      if d < bd then best, bd = e, d end
    end
  end
  if not best then
    for _, e in ipairs(entries) do
      local d = huge
      for _, pts in pairs(spawns or {}) do
        local _, _, nd = nearest(pts, e[4], e[5])
        if nd < d then d = nd end
      end
      if d < bd then best, bd = e, d end
    end
  end
  best = best or entries[1]
  return best[4], best[5]
end

-- The first estimate in an instance: the entrance after a zone-in (an open-world position recorded before the load
-- screen), the last estimate after a /reload inside (younger than RESTORE_SEC), else the entrance nearest the spawns.
local function seed(map, spawns, sv, epoch)
  local out, last = Pos.lastOut, sv and sv.last
  if out and epoch - (out.t or 0) > K.OUT_SEC then out = nil end
  if not out and last and last.x and epoch - (last.t or 0) <= K.RESTORE_SEC then
    return { x = last.x, y = last.y, z = last.z, r = last.r, src = "restored" }
  end
  local x, y = Pos.Entry(DR.DungeonEntries and DR.DungeonEntries[map], spawns, out)
  Pos.lastOut = nil
  if not x then return nil end
  local g, z, bd = DR.DungeonWalk and DR.DungeonWalk[map], nil, huge -- #1004: the height of its entrance node
  for _, k in ipairs(g and g.z and g.en or {}) do
    local d = dist(g.n[2 * k - 1] or 0, g.n[2 * k] or 0, x, y)
    if d < bd then z, bd = g.z[k], d end
  end
  if not z then z = select(2, walkNode(map, x, y)) end
  return { x = x, y = y, z = z, r = K.SEED_YD, src = "entry" }
end

-- D.MapAreaBoxes(map, zone) -> {x0, y0, x1, y1, ...} the WMO group boxes the sub-zone names (AreaData.lua), or nil.
function D.MapAreaBoxes(map, zone)
  local a = map and DR.DungeonAreas and DR.DungeonAreas[map]
  local b = a and type(zone) == "string" and zone ~= "" and a[zone]
  return (type(b) == "table" and #b >= 4) and b or nil
end

function Pos.InBoxes(b, x, y)
  for i = 1, #b - 3, 4 do
    if x >= b[i] and x <= b[i + 2] and y >= b[i + 1] and y <= b[i + 3] then return true end
  end
  return false
end

-- How far x, y lies from the nearest of the boxes (0 inside one).
local function boxDist(b, x, y)
  local bd = huge
  for i = 1, #b - 3, 4 do
    local dx, dy = max(b[i] - x, 0, x - b[i + 2]), max(b[i + 1] - y, 0, y - b[i + 3])
    bd = min(bd, sqrt(dx * dx + dy * dy))
  end
  return bd
end

-- Pos.AreaR(boxes) -> the radius that covers them (half the area's diagonal; #866: never a tighter claim), bounds.
function Pos.AreaR(boxes)
  local x0, y0, x1, y1 = huge, huge, -huge, -huge
  for i = 1, #boxes - 3, 4 do
    x0, y0 = min(x0, boxes[i]), min(y0, boxes[i + 1])
    x1, y1 = max(x1, boxes[i + 2]), max(y1, boxes[i + 3])
  end
  if x0 == huge then return nil end
  return dist(x0, y0, x1, y1) / 2, x0, y0, x1, y1
end

-- Pos.MapR(map) -> the radius that covers the whole dungeon (all its sub-zones' rooms), nil without AreaData.
local mapR = {}
function Pos.MapR(map)
  if mapR[map] == nil then
    local all = {}
    for _, b in pairs(DR.DungeonAreas and DR.DungeonAreas[map] or {}) do
      for i = 1, #b do all[#all + 1] = b[i] end
    end
    mapR[map] = #all >= 4 and Pos.AreaR(all) or false
  end
  return mapR[map] or nil
end

-- An estimate pinned into boxes: the walk node (#849) inside them nearest prev when prev is narrower than the area, else
-- nearest their middle (r grown by its offset, so the circle covers the rooms); no node: the box middle nearest.
function Pos.AreaPin(map, boxes, prev)
  local r, x0, y0, x1, y1 = Pos.AreaR(boxes)
  if not r then return nil end
  local mx, my = (x0 + x1) / 2, (y0 + y1) / 2
  local near = prev and prev.x and prev.r and prev.r < r
  local tx, ty = mx, my
  if near then tx, ty = prev.x, prev.y end
  local g = DR.DungeonWalk and DR.DungeonWalk[map]
  local bx, by, bd
  local n = g and g.n or {}
  for i = 1, #n - 1, 2 do
    if Pos.InBoxes(boxes, n[i], n[i + 1]) then
      local d = dist(n[i], n[i + 1], tx, ty)
      if not bd or d < bd then bx, by, bd = n[i], n[i + 1], d end
    end
  end
  if not bx then
    for i = 1, #boxes - 3, 4 do
      local cx, cy = (boxes[i] + boxes[i + 2]) / 2, (boxes[i + 1] + boxes[i + 3]) / 2
      local d = dist(cx, cy, tx, ty)
      if not bd or d < bd then bx, by, bd = cx, cy, d end
    end
  end
  if not near then r = r + dist(bx, by, mx, my) end
  return { x = bx, y = by, r = r, src = "area" }
end

local function bossName(e, npc)
  for _, b in ipairs(type(e.bosses) == "table" and e.bosses or {}) do if b.npc == npc then return b.name end end
  return nil
end

-- #880: ENCOUNTER_START (state.pull) -> a fix at that boss's spawn nearest the estimate, before the kill.
-- #1004: the height of a boss's spot px, py: its walk node when that is the spot, else the walk node nearest it.
local function bossZ(map, npc, px, py)
  local g = DR.DungeonWalk and DR.DungeonWalk[map]
  local k = g and g.z and g.b and g.b[npc]
  if k and g.n[2 * k] and dist(g.n[2 * k - 1], g.n[2 * k], px, py) <= K.NEAR_YD then return g.z[k] end
  return select(2, walkNode(map, px, py))
end

local function pullFix(e, spawns)
  local p = state.pull
  state.pull = nil
  if not p or not D.BossByEncounter then return nil end
  local enc = tonumber(p.enc)
  local b = D.BossByEncounter(e, enc, p.name)
  for _, x in ipairs((not (b and b.npc) and D.Siblings) and D.Siblings(e) or {}) do -- another wing of this instance
    if not (b and b.npc) then b = D.BossByEncounter(x, enc, p.name) end
  end
  local pts = b and b.npc and spawns[b.npc]
  if not (pts and #pts >= 2) then return nil end
  local px, py = pts[1], pts[2]
  if state.st then px, py = nearest(pts, state.st.x, state.st.y) end
  return { x = px, y = py, z = bossZ(tonumber(e.instance), b.npc, px, py), r = K.PULL_YD, src = "pull", who = b.name }
end

-- #866: a boss newly in the run's kills (D.RunKilled) -> a fix at its spawn nearest the estimate; the kills already
-- there on entry or a dungeon change are the baseline, not fixes.
local function bossFix(e, spawns)
  local killed = D.RunKilled and D.RunKilled(e)
  if type(killed) ~= "table" then return nil end
  local down, fix = state.down, nil
  if not down or state.downKey ~= e.key then
    down = {}
    for npc in pairs(killed) do down[npc] = true end
    state.down, state.downKey = down, e.key
    return nil
  end
  for npc in pairs(down) do if not killed[npc] then down[npc] = nil end end -- a new run
  for npc in pairs(killed) do
    if not down[npc] then
      down[npc] = true
      local pts = spawns[tonumber(npc) or npc]
      if pts and #pts >= 2 then
        local px, py = pts[1], pts[2]
        if state.st then px, py = nearest(pts, state.st.x, state.st.y) end
        local id = tonumber(npc) or npc
        fix = { x = px, y = py, z = bossZ(tonumber(e.instance), id, px, py), r = K.BOSS_YD, src = "kill",
          who = bossName(e, id) }
      end
    end
  end
  return fix
end

-- One step: dead reckoning since the last, then a fix from what is in view. now in seconds.
function Pos.Tick(now)
  local e = D:MapHere()
  local map = e and tonumber(e.instance)
  local spawns = map and DR.DungeonSpawns and DR.DungeonSpawns[map]
  -- #850: the game's own position where it gives one (source "game"), recorded per map as coverage
  local gm, gx, gy, gwx, gwy
  if map and D.GameMapPos then gm, gx, gy, gwx, gwy = D.GameMapPos(map) end
  local g = Pos.game
  if gm then g = g or {}; g.map, g.fx, g.fy = gm, gx, gy else g = nil end
  Pos.game = g
  local sv = map and saved(map)
  if sv and (gm or sv.game == nil) then sv.game = gm and true or false end
  if map and D.PosProbeTick then D.PosProbeTick(map, sv, now) end
  if gwx then
    local st = state.st
    if not (st and st.src == "game") then st = { src = "game", r = 0 } end
    st.x, st.y = gwx, gwy
    state.st, state.map, state.t = st, map, now
    Pos.why = nil
    return state.st
  end
  if state.st and state.st.src == "game" then state.st.src = "reckon" end -- the game stopped giving it: reckon on
  Pos.why = not map and "outside" or (not spawns and "nodata") or nil
  if not spawns then state.st, state.map, state.t = nil, nil, now; return nil end
  local epoch = (time and time()) or 0
  if state.map ~= map then
    state.st, state.map, state.hits = seed(map, spawns, sv, epoch), map, {}
    state.zone, state.down, state.room, Pos.blind = nil, nil, nil, nil
    if state.st then Pos.Count(sv, "seed") end
    if Pos.Fight then Pos.Fight.Seed(map, state.st, sv and sv.last) end
  end
  local dt = state.t and now and (now - state.t) or 0
  state.t = now
  local facing = plain(GetPlayerFacing)
  facing = type(facing) == "number" and facing or nil
  Pos.facing = facing ~= nil
  local zone = D.SubZone and D.SubZone() or ""
  local boxes = D.MapAreaBoxes(map, zone)
  local areaR = boxes and Pos.AreaR(boxes)
  if not areaR then boxes = nil end
  local speed, cap = DR.Speed and DR.Speed(), areaR or Pos.MapR(map)
  local T = Pos.Trace -- #1375: the run's trace (PosTrace.lua)
  if T then T.Before(map, state.st) end
  local reach = speed -- #1375: outside a fight every yard run can be a yard of the route
  if Pos.Fight then speed = Pos.Fight.Run(speed, dt) end -- #1091: a yard run in a fight is not a yard of progress
  if Pos.Fight and Pos.Fight.on then reach = speed end
  if state.st and not (not facing and Pos.Follow(map, e, state.st, dt, speed, cap, boxes and zone, reach)) then
    Pos.Reckon(state.st, dt, facing, speed, cap)
  end
  if T then T.Mark(state.st) end
  local zb = sv and sv.zones[zone]
  if zb and (zb.n or 0) < K.ZONE_MIN then zb = nil end
  local obs, nk = Pos.Observe(spawns, sv, map)
  local fix = #obs > 0 and Pos.Solve(spawns, obs, state.st, zb) or nil
  if fix then
    local m = Pos.Merge(state.st, fix)
    m.src = nk > 0 and "kill" or "plates"
    state.st = m
    Pos.Count(sv, nk > 0 and "kill" or "fix")
    learn(sv, m, zone, obs, spawns)
  end
  local pf = pullFix(e, spawns)
  if pf then
    Pos.Jump(sv, state.st, pf)
    state.st = pf
    Pos.Count(sv, "pull")
    learn(sv, pf, zone, {}, spawns)
  end
  local bf = bossFix(e, spawns)
  if bf then
    Pos.Jump(sv, state.st, bf)
    state.st = bf
    Pos.Count(sv, "boss")
    learn(sv, bf, zone, {}, spawns)
  end
  local df = Pos.DoorFix and Pos.DoorFix(map, e, zone, state.st, now) -- #1004: a doorway between two rooms of the plan
  if df then
    Pos.Jump(sv, state.st, df)
    state.st = df
    Pos.Count(sv, "door")
    learn(sv, df, zone, {}, spawns)
  end
  local xf = Pos.Fixes and not (pf or bf or df) and Pos.Fixes.Take(map, e, state.st) -- #1092: an NPC, the water's edge
  if xf then
    Pos.Jump(sv, state.st, xf)
    state.st = xf
    Pos.Count(sv, xf.src)
    learn(sv, xf, zone, {}, spawns)
  end
  local ff = Pos.Fight and not (pf or bf or df or xf) and Pos.Fight.Fix(map, e, state.st) -- #1091: a fight starting names a pack
  -- #850/#866: no fix this step: pin into the sub-zone's rooms when the estimate has grown as wide as them, is out of
  -- reach of them, or the sub-zone just changed (the game shows the sub-zone in BRD); #880: the route agreeing with a
  -- new sub-zone keeps it
  local s = state.st
  local pinned = s and s.src == "area" and s.zone == zone
  local agree = s and (s.src == "route" or s.src == "guess") and boxes and boxDist(boxes, s.x, s.y) <= s.r
  if boxes and not fix and not bf and not pf and not df and not ff and not xf and (not s or (state.zone and state.zone ~= zone and not agree)
    or (not pinned and s.r >= areaR - 1e-9) or (s.src ~= "door" and boxDist(boxes, s.x, s.y) > s.r)) then
    local rf = s and Pos.Room and Pos.Room.Place(map, e, s, zone) -- #1098: on the leg's stretch through the room first
    local p = not rf and Pos.AreaPin(map, boxes, s)
    if rf then
      Pos.Jump(sv, s, rf)
      state.st = rf
      Pos.Count(sv, "room")
    elseif p then
      p.zone = zone; state.st = p; Pos.Count(sv, "area")
    end
  end
  if boxes then state.zone = zone end
  local st = state.st
  if T then T.After(map, st, now or 0, zone) end
  if st and sv then
    local l = sv.last or {}
    l.x, l.y, l.z, l.r, l.t = st.x, st.y, st.z, st.r, epoch
    if Pos.Fight then l.o, l.i = Pos.Fight.odoOut, Pos.Fight.odoIn end -- #1461: the yards run since entering
    sv.last = l
  elseif not st then
    local fn = (C_CVar and C_CVar.GetCVar) or _G.GetCVar
    local all = plain(fn, "nameplateShowAll")
    Pos.why = (DR.PlatesOn and DR.PlatesOn() == false) and "plates" or (Pos.blind and "blind")
      or ((all == "0" or all == 0 or all == false) and not plain(UnitAffectingCombat, "player") and "combat") or "wait"
  end
  return st
end

-- Why there's no position: "outside", "nodata", "plates" (enemy nameplates off), "combat" (plates in combat only),
-- "blind" (#866: the client hides the plates' GUIDs and names), "wait" (no known mob seen yet).
local FIRST = "No position yet. It comes with your first kill or doorway."
local WHY = { nodata = "No position here: this dungeon has no mob data.",
  plates = "No position yet. Press V to show enemy names: the mobs you see place you.",
  blind = FIRST, combat = "No position yet. Set enemy names to always show (game options): the mobs you see place you.",
  wait = FIRST }
function D.MapPosWhy()
  if state.st then return nil end
  return WHY[Pos.why or "wait"] or WHY.wait
end

-- Before a load screen: your open-world position in world yards, for the entrance you are about to take.
function Pos.OnLeaving()
  if IsInInstance and IsInInstance() then return end
  local map, x, y = DR.Pos()
  local cont, wx, wy
  if map and x and DR.Geo and DR.Geo.Read then cont, wx, wy = DR.Geo.Read(map, x / 100, y / 100) end
  Pos.lastOut = wx and { cont = cont, x = wx, y = wy, t = (time and time()) or 0 } or nil
end

-- D.MapPos() -> wx, wy, radius_yd, source ("game", "entry", "restored", "plates", "kill", "pull", "you", "door",
-- "route", "guess", "reckon", "area", "fight", "npc", "water", "room"), height wz (nil unknown), the boss or room it names (kill, pull, route, guess, door); nil outside.
function D.MapPos()
  local st = state.st
  if not st then return nil end
  return st.x, st.y, st.r, st.src, st.z, st.who
end

-- #880, #1019: the source in words for the map footer's "Your place is ..." ("estimated from your last kill").
local WORDS = { entry = "estimated from the entrance", restored = "kept from before the reload",
  plates = "estimated from the mobs in view", reckon = "estimated from how far you ran",
  area = "estimated from the room you are in", you = "where you set it", game = "from the game", door = "at the door",
  fight = "estimated from the pack you are fighting", water = "at the water's edge",
  room = "estimated from the room you are in, on your way" }
function D.MapPosWords(src, who)
  local w = who and tostring(who)
  if src == "kill" then return w and ("estimated from the " .. w .. " kill") or "estimated from your last kill" end
  if src == "pull" then return w and ("estimated from the " .. w .. " pull") or "estimated from a boss pull" end
  if src == "route" then return "estimated along the route" .. (w and (" to " .. w) or "") end
  if src == "guess" then return "a guess" .. (w and (", on the way to " .. w .. ", the nearest boss left") or "") end
  if src == "npc" then return w and ("at " .. w .. ", whom you spoke to") or "at the one you spoke to" end
  if src == "area" and Pos.blind then return "estimated from the room and your kills" end -- #866: no plate can fix here
  return WORDS[src] or "estimated"
end

-- #866: a second sentence for the footer while no mob's name is readable (GUID and name both hidden); nil otherwise.
-- #1004: right after a doorway (DOOR_SEC, on along the route too) the room you came from.
function D.MapPosNote()
  local st = state.st
  if st and st.door and state.t and st.doorT and state.t - st.doorT <= K.DOOR_SEC then
    return "You just came through the door from " .. (D.The and D.The(st.door) or st.door) .. "."
  end
  if st and st.src ~= "area" and st.r > K.ROUTE_MAX and state.map and not Pos.Goal(state.map, D:MapHere(), true) then
    return "No boss is left to walk to, so your place is not known." -- #1462
  end
  return Pos.blind and "Here only kills and doorways place you." or nil
end

-- Pos.SetHere(wx, wy) (#880, "I'm here"): a fix at the walk node nearest the point, src "you", YOU_YD; it teaches
-- the sub-zone's box like any tight fix. Returns the new estimate, nil outside a mapped instance.
function Pos.SetHere(wx, wy)
  local map = state.map
  if not (map and type(wx) == "number" and type(wy) == "number") then return nil end
  local g = DR.DungeonWalk and DR.DungeonWalk[map]
  local n = D.WalkNearest and D.WalkNearest(map, wx, wy)
  local wz
  if n then wx, wy, wz = g.n[2 * n - 1], g.n[2 * n], g.z and g.z[n] end
  local st = { x = wx, y = wy, z = wz, r = K.YOU_YD, src = "you" }
  state.st = st
  local sv = saved(map)
  Pos.Count(sv, "you")
  learn(sv, st, D.SubZone and D.SubZone() or "", {}, DR.DungeonSpawns and DR.DungeonSpawns[map] or {})
  return st
end

-- Shift- or ctrl-click on the map art at canvas pixels px, py (MapArt.lua): you are there.
function D.MapClickHere(px, py)
  if not D.PxToMap then return nil end
  local st = Pos.SetHere(D.PxToMap(px, py))
  if st and D.MapDraw then D.MapDraw() end
  return st
end

-- ENCOUNTER_START: the pull, a fix on the next tick (#880).
function Pos.OnPull(enc, name)
  if state.map then state.pull = { enc = enc, name = name } end
end

-- Your hits and the deaths that follow within KILL_SEC: a kill in range (melee or not).
local MELEE = { SWING_DAMAGE = true, SWING_MISSED = true }
local HIT = { SWING_DAMAGE = true, RANGE_DAMAGE = true, SPELL_DAMAGE = true, SPELL_PERIODIC_DAMAGE = true }
function Pos.OnLog(now, sub, src, dest)
  if type(dest) ~= "string" then return end
  if sub == "UNIT_DIED" and D.BossOfNpc then -- #1071: a boss death names its room, even at level 60
    local b = D.BossOfNpc((guidParts(dest)))
    if b then D.BossRoom(nil, nil, b) end
  end
  if sub == "UNIT_DIED" then D.RaidDown(nil, (guidParts(dest))) end -- #1557
  if not state.map then return end
  local me = plain(UnitGUID, "player")
  if src == me and (HIT[sub] or MELEE[sub]) then
    state.hits[dest] = { t = now, melee = MELEE[sub] or false }
  elseif sub == "UNIT_DIED" or (sub == "PARTY_KILL" and src == me) then
    local h = state.hits[dest]
    state.hits[dest] = nil
    local npc = guidParts(dest)
    if h and npc and now - h.t <= K.KILL_SEC then
      state.kills[#state.kills + 1] = { npc = npc, r = h.melee and K.KILL_MELEE_YD or K.KILL_RANGED_YD }
    end
  end
end

Pos._ = { along = along, saved = saved, learn = learn, dist = dist, walkNode = walkNode, nearest = nearest,
  guidParts = guidParts }

local function clock() return (GetTime and GetTime()) or 0 end
local tick = DR.Safe("dungeonpos", Pos.Tick)
if type(CreateFrame) == "function" then
  local f, wait = CreateFrame("Frame"), 0
  f:SetScript("OnUpdate", function(_, dt)
    wait = wait - (dt or 0)
    if wait > 0 then return end
    wait = K.TICK
    if IsInInstance and IsInInstance() then tick(clock()) end
  end)
end
DR:On("PLAYER_LEAVING_WORLD", DR.Safe("dungeonposout", function() Pos.OnLeaving() end))
-- #1098: outside, the estimate is gone (the one kept for a reload too), so the next entry starts at its entrance
DR:On("PLAYER_ENTERING_WORLD", DR.Safe("dungeonposin", function()
  if IsInInstance and IsInInstance() then return end
  local sv = state.map and type(DingRushDB) == "table" and DingRushDB.dpos and DingRushDB.dpos[state.map]
  if sv then sv.last = nil end
  state.st, state.map, state.t = nil, nil, nil
end))
DR:On("ENCOUNTER_START", DR.Safe("dungeonpospull", function(_, enc, name) Pos.OnPull(DR.Plain(enc), DR.Plain(name)) end))
if type(CombatLogGetCurrentEventInfo) == "function" then -- #852: as RecorderMeasure and dungeon/Events
  DR:On("COMBAT_LOG_EVENT_UNFILTERED", function()
    if not state.map and not (IsInInstance and IsInInstance()) then return end
    local ok, _, sub, _, src, _, _, _, dest = pcall(CombatLogGetCurrentEventInfo)
    if ok then Pos.OnLog(clock(), DR.Plain(sub), DR.Plain(src), DR.Plain(dest)) end
  end)
end
