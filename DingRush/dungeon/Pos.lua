-- Dungeon position (#847): where you are inside an instance (no client coordinates there), from the entrance you came
-- in by, nameplates and target matched to the creature spawns (SpawnData.lua), your kills and dead reckoning.
-- D.MapPos() -> wx, wy (world yards, x north, y west), radius in yards, source; nil without an estimate.
local _, DR = ...
local D = DR.Dungeon

local sqrt, cos, sin, floor, max, min, huge = math.sqrt, math.cos, math.sin, math.floor, math.max, math.min, math.huge
local type, pairs, ipairs, pcall, tonumber, tostring = type, pairs, ipairs, pcall, tonumber, tostring

local Pos = { K = { NP_YD = 20, NEAR_YD = 10, FOLLOW_YD = 28, KILL_MELEE_YD = 8, KILL_RANGED_YD = 36, KILL_SEC = 3,
  WANDER_YD = 6, STEP_YD = 2, MAX_CAND = 200, RUN_YDS = 7, DRIFT = 0.15, TICK = 0.5, LEARN_YD = 50, ZONE_PAD = 20,
  ZONE_MIN = 3, DT_MAX = 2, PROBES = 3, PROBE_SEC = 5, SEED_YD = 10, RESTORE_SEC = 300, OUT_SEC = 600, AREA_YD = 60 } } -- docs: TunablesRegC.lua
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

-- Pos.Reckon(st, dt, facing, speed): moves the estimate along facing (radians counter-clockwise from north) and
-- grows its radius; with no facing only the radius grows (speed nil: unknown, the run speed).
function Pos.Reckon(st, dt, facing, speed)
  if not st or not dt or dt <= 0 or not speed or speed <= 0 then return st end
  dt = min(dt, K.DT_MAX)
  if facing then
    st.x, st.y = st.x + cos(facing) * speed * dt, st.y + sin(facing) * speed * dt
    st.r = st.r + speed * dt * K.DRIFT
    st.src = "reckon"
  else
    st.r = st.r + speed * dt
  end
  return st
end

---------------------------------------------------------------------------------------------------- runtime
local state = { st = nil, map = nil, kills = {}, hits = {}, t = nil }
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

-- The observations now: the nameplates, the target's range band and the kills waiting; and how many are kills.
function Pos.Observe(spawns, sv)
  local obs, rng, nk = {}, npRange(), 0
  for _, p in ipairs(DR.Plates and DR.Plates() or {}) do
    local npc, uid = guidParts(p.guid)
    if npc and not p.player and spawns[npc] then
      local o = { npc = npc, r = rng, uid = uid }
      local at = sv and sv.uids[uid]
      if at and at.npc == npc then o.pts = { at.x, at.y } end
      obs[#obs + 1] = o
    end
  end
  local npc = guidParts(plain(UnitGUID, "target"))
  -- CheckInteractDistance is protected in combat on Forever: a call there raises ADDON_ACTION_BLOCKED, pcall or not
  local combat = (InCombatLockdown and InCombatLockdown()) or plain(UnitAffectingCombat, "player")
  if npc and spawns[npc] and not combat then
    local r = plain(CheckInteractDistance, "target", 3) and K.NEAR_YD
      or (plain(CheckInteractDistance, "target", 4) and K.FOLLOW_YD) or nil
    if r then obs[#obs + 1] = { npc = npc, r = r } end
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
    return { x = last.x, y = last.y, r = last.r, src = "restored" }
  end
  local x, y = Pos.Entry(DR.DungeonEntries and DR.DungeonEntries[map], spawns, out)
  Pos.lastOut = nil
  if x then return { x = x, y = y, r = K.SEED_YD, src = "entry" } end
  return nil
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

-- An estimate pinned into boxes: the walk node (#849) inside them nearest prev (else their middle), else the middle of
-- the box nearest it; r = half the area's diagonal, at most AREA_YD.
function Pos.AreaPin(map, boxes, prev)
  local x0, y0, x1, y1 = huge, huge, -huge, -huge
  for i = 1, #boxes - 3, 4 do
    x0, y0 = min(x0, boxes[i]), min(y0, boxes[i + 1])
    x1, y1 = max(x1, boxes[i + 2]), max(y1, boxes[i + 3])
  end
  if x0 == huge then return nil end
  local tx, ty = (x0 + x1) / 2, (y0 + y1) / 2
  if prev and prev.x then tx, ty = prev.x, prev.y end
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
  return { x = bx, y = by, r = min(K.AREA_YD, dist(x0, y0, x1, y1) / 2), src = "area" }
end

-- One step: dead reckoning since the last, then a fix from what is in view. now in seconds.
function Pos.Tick(now)
  local e = D.Here and D:Here()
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
    if state.st then Pos.Count(sv, "seed") end
  end
  local dt = state.t and now and (now - state.t) or 0
  state.t = now
  local facing = plain(GetPlayerFacing)
  facing = type(facing) == "number" and facing or nil
  Pos.facing = facing ~= nil
  if state.st then Pos.Reckon(state.st, dt, facing, DR.Speed and DR.Speed()) end
  local zone = D.SubZone and D.SubZone() or ""
  local zb = sv and sv.zones[zone]
  if zb and (zb.n or 0) < K.ZONE_MIN then zb = nil end
  local obs, nk = Pos.Observe(spawns, sv)
  local fix = #obs > 0 and Pos.Solve(spawns, obs, state.st, zb) or nil
  if fix then
    local m = Pos.Merge(state.st, fix)
    m.src = nk > 0 and "kill" or "plates"
    state.st = m
    Pos.Count(sv, nk > 0 and "kill" or "fix")
    learn(sv, m, zone, obs, spawns)
  end
  -- #850: no fix this step and no estimate in the sub-zone's rooms: pin it there (the game shows the sub-zone in BRD)
  local boxes = not fix and D.MapAreaBoxes(map, zone)
  if boxes and not (state.st and Pos.InBoxes(boxes, state.st.x, state.st.y)) then
    local p = Pos.AreaPin(map, boxes, state.st)
    if p then p.zone = zone; state.st = p; Pos.Count(sv, "area") end
  end
  local st = state.st
  if st and sv then
    local l = sv.last or {}
    l.x, l.y, l.r, l.t = st.x, st.y, st.r, epoch
    sv.last = l
  elseif not st then
    local fn = (C_CVar and C_CVar.GetCVar) or _G.GetCVar
    local all = plain(fn, "nameplateShowAll")
    Pos.why = (DR.PlatesOn and DR.PlatesOn() == false) and "plates"
      or ((all == "0" or all == 0 or all == false) and not plain(UnitAffectingCombat, "player") and "combat") or "wait"
  end
  return st
end

-- Why there's no position: "outside", "nodata", "plates" (enemy nameplates off), "combat" (plates in combat only),
-- "wait" (no known mob seen yet).
local WHY = { nodata = "no spawn data for this dungeon", plates = "enemy nameplates are off: turn them on (V)",
  combat = "nameplates show only in combat: Options, Nameplates, Always Show Nameplates",
  wait = "waiting for a first fix: a known mob's nameplate in view (V shows enemy nameplates)" }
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

-- D.MapPos() -> wx, wy, radius_yd, source ("game", "entry", "restored", "plates", "kill", "reckon"); nil outside
-- or before the first fix.
function D.MapPos()
  local st = state.st
  if not st then return nil end
  return st.x, st.y, st.r, st.src
end

-- Your hits and the deaths that follow within KILL_SEC: a kill in range (melee or not).
local MELEE = { SWING_DAMAGE = true, SWING_MISSED = true }
local HIT = { SWING_DAMAGE = true, RANGE_DAMAGE = true, SPELL_DAMAGE = true, SPELL_PERIODIC_DAMAGE = true }
function Pos.OnLog(now, sub, src, dest)
  if not state.map or type(dest) ~= "string" then return end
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
if type(CombatLogGetCurrentEventInfo) == "function" then -- #852: as RecorderMeasure and dungeon/Events
  DR:On("COMBAT_LOG_EVENT_UNFILTERED", function()
    if not state.map then return end
    local ok, _, sub, _, src, _, _, _, dest = pcall(CombatLogGetCurrentEventInfo)
    if ok then Pos.OnLog(clock(), DR.Plain(sub), DR.Plain(src), DR.Plain(dest)) end
  end)
end
