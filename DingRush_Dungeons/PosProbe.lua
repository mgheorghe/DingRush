-- Position probe (#850, #1089): what the client gives inside an instance, saved without a /dump: snapshots on entry,
-- PROBE_SEC later and at the first combat (DingRushDB.dpos[map].probe), the game's waypoint distance with a dungeon quest
-- tracked (.nav), the movement events seen inside (.ev); outdoors, how turns explain the facing (DingRushDB.turnProbe).
local DR = DingRush
local D = DR.Dungeon
local Pos = D.Pos
local K = Pos.K

local type, pcall, ipairs, tostring, tonumber, tremove, abs = type, pcall, ipairs, tostring, tonumber, table.remove, math.abs
local PI = math.pi

local function plain(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v, w = pcall(fn, ...)
  if not ok then return nil end
  return DR.Plain(v), DR.Plain(w)
end

-- fn(...) for the saved file: "secret" where the client hides the value (DR.Plain would hide that there was one).
local function seen(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if not ok then return "error" end
  if issecretvalue and issecretvalue(v) then return "secret" end
  return v
end

local function cvar(name)
  local v = plain((C_CVar and C_CVar.GetCVar) or _G.GetCVar, name)
  return v ~= nil and tostring(v) or nil
end

-- What kind of GUID the unit has ("Creature", "Player", ...), "secret" when the client hides it, nil with no unit.
local function guidKind(unit)
  local g = seen(UnitGUID, unit)
  if type(g) ~= "string" then return nil end
  return g == "secret" and g or g:match("^(%a+)")
end

-- One snapshot: {t, why, ui, mt, xy, wi, facing, speed, plates, hostile, npcs, names, known, enemies, all, inst}; #1089:
-- the minimap's view radius, zoom, indoor flag, rotation setting and compass turn, the target's and mouseover's GUID kind.
-- #866: names = plates with a readable name, known = plates the map's spawn table knows (by GUID or by name).
function D.PosProbe(why, map)
  local cm = C_Map or {}
  local ui = plain(cm.GetBestMapForUnit, "player")
  local info = ui and plain(cm.GetMapInfo, ui)
  local v = ui and plain(cm.GetPlayerMapPosition, ui, "player")
  local x, y
  if type(v) == "table" then
    x, y = DR.Plain(v.x), DR.Plain(v.y)
    if x == nil and v.GetXY then x, y = plain(v.GetXY, v) end
  end
  local wi = ui and CreateVector2D and plain(cm.GetWorldPosFromMapPos, ui, CreateVector2D(0.5, 0.5))
  local plates, hostile, npcs, names, known = 0, 0, 0, 0, 0
  local sp = map and DR.DungeonSpawns and DR.DungeonSpawns[map]
  for _, p in ipairs(DR.Plates and DR.Plates() or {}) do
    plates = plates + 1
    if p.hostile then hostile = hostile + 1 end
    if p.npc then npcs = npcs + 1 end
    if p.name then names = names + 1 end
    if (p.npc and sp and sp[p.npc]) or (map and Pos.NamePts and Pos.NamePts(map, p.name)) then known = known + 1 end
  end
  local mm, comp = _G.Minimap, _G.MinimapCompassTexture
  return { t = (time and time()) or 0, why = why, ui = ui, mt = type(info) == "table" and DR.Plain(info.mapType) or nil,
    xy = (type(x) == "number" and type(y) == "number") and true or false, wi = wi,
    facing = type(plain(GetPlayerFacing)), speed = plain(GetUnitSpeed, "player"), plates = plates, hostile = hostile,
    npcs = npcs, names = names, known = known, enemies = cvar("nameplateShowEnemies"), all = cvar("nameplateShowAll"),
    inst = plain(IsInInstance) and true or false,
    view = seen(C_Minimap and C_Minimap.GetViewRadius), zoom = type(mm) == "table" and seen(mm.GetZoom, mm) or nil,
    indoors = seen(IsIndoors), rot = cvar("rotateMinimap"),
    comp = type(comp) == "table" and seen(comp.GetRotation, comp) or nil, tgt = guidKind("target"), mo = guidKind("mouseover") }
end

local function keep(sv, why, map)
  if not sv then return end
  local list = sv.probe or {}
  sv.probe = list
  list[#list + 1] = D.PosProbe(why, map)
  while #list > K.PROBES do tremove(list, 1) end
end

-- What the game's navigation says now: {any, kind, q, way, d (yards), state, scr, t}; nil without the two namespaces.
local function navRead()
  local N, S = C_Navigation, C_SuperTrack
  if not (type(N) == "table" and type(S) == "table") then return nil end
  return { any = seen(S.IsSuperTrackingAnything), kind = seen(S.GetHighestPrioritySuperTrackingType),
    q = seen(S.GetSuperTrackedQuestID), way = seen(S.IsSuperTrackingUserWaypoint), d = seen(N.GetDistance),
    state = seen(N.GetTargetState), scr = seen(N.HasValidScreenPosition), t = (time and time()) or 0 }
end

-- D.PosNavProbe(sv, e) (#1089, idea 8): the game's waypoint distance inside dungeon e, into sv.nav = {before, have, q,
-- after, later}. Out of combat it tracks the dungeon's first open quest (have), reads after NAV_SEC and 3 x NAV_SEC and
-- puts back what was tracked: nothing, a quest or the user waypoint. Any other kind of tracking is left alone.
function D.PosNavProbe(sv, e)
  local rec = { before = navRead() }
  if sv then sv.nav = rec end
  local was = rec.before
  if not (was and C_Timer and C_Timer.After) then return rec end
  local S = C_SuperTrack
  local set = S.SetSuperTrackedQuestID
  local ok, iq = pcall(D.InsideQuests, { type = "DUNGEON", key = e and e.key })
  local q = ok and type(iq) == "table" and iq.open and iq.open[1] and tonumber(iq.open[1].q) or nil
  rec.have = q
  local back
  if was.any == false then back = 0
  elseif type(was.q) == "number" and was.q > 0 then back = was.q
  elseif was.way == true and type(S.SetSuperTrackedUserWaypoint) == "function" then back = "way" end
  local mine = false
  if q and q ~= was.q and back and type(set) == "function" and not (InCombatLockdown and InCombatLockdown()) then
    mine = pcall(set, q)
    rec.q = q
  end
  C_Timer.After(K.NAV_SEC, DR.Safe("dungeon nav probe", function()
    rec.after = navRead()
    C_Timer.After(2 * K.NAV_SEC, DR.Safe("dungeon nav probe", function()
      rec.later = navRead()
      if not mine then return end
      if back == "way" then pcall(S.SetSuperTrackedUserWaypoint, true) else pcall(set, back) end
    end))
  end))
  return rec
end

-- From Pos.Tick: the entry, PROBE_SEC later (with the navigation probe) and the first combat of each entry into map.
local cur = { map = nil, t0 = 0, later = false, combat = false }
D.posProbeState = cur
function D.PosProbeTick(map, sv, now)
  now = now or 0
  if cur.map ~= map then
    cur.map, cur.t0, cur.later, cur.combat = map, now, false, false
    keep(sv, "enter", map)
    return
  end
  if not cur.later and now - cur.t0 >= K.PROBE_SEC then
    cur.later = true
    keep(sv, "later", map)
    D.PosNavProbe(sv, D.Here and D:Here())
  end
  if not cur.combat and plain(UnitAffectingCombat, "player") then cur.combat = true; keep(sv, "combat", map) end
end
DR:On("PLAYER_LEAVING_WORLD", function() cur.map = nil end)

-- The movement and zone events seen inside a mapped instance, counted per map (.ev): what a position could lean on.
local EVENTS = { "PLAYER_STARTED_TURNING", "PLAYER_STOPPED_TURNING", "PLAYER_STARTED_LOOKING", "PLAYER_STOPPED_LOOKING",
  "PLAYER_STARTED_MOVING", "PLAYER_STOPPED_MOVING", "ZONE_CHANGED_INDOORS", "MINIMAP_UPDATE_ZOOM",
  "PLAYER_SOFT_INTERACT_CHANGED" }
for _, ev in ipairs(EVENTS) do
  DR:On(ev, function()
    local map = Pos.state.map
    local sv = map and type(DingRushDB) == "table" and DingRushDB.dpos and DingRushDB.dpos[map]
    if not sv then return end
    local t = sv.ev or {}
    sv.ev = t
    t[ev] = (t[ev] or 0) + 1
    if ev == "PLAYER_SOFT_INTERACT_CHANGED" then -- which kinds of GUID the soft-interact target shows inside (.soft)
      local s = sv.soft or {}
      sv.soft = s
      local kind = guidKind("softinteract") or "none"
      s[kind] = (s[kind] or 0) + 1
    end
  end)
end

---------------------------------------------------------------------------------------------------- idea 9
-- Outdoors, where the facing can be read: least-squares sums of its change per frame against the mouse-look movement
-- (mouse) and the turn keys' seconds (key), the turns no input explains (none), until TURN_FRAMES frames are in.
local Turn = { last = nil, keysAt = -1e9, left = {}, right = {}, on = 0, idleAt = -1e9, done = false }
D.TurnProbe = Turn

local function acc(t, x, y)
  t.n, t.sxx, t.sxy, t.syy = t.n + 1, t.sxx + x * x, t.sxy + x * y, t.syy + y * y
end

local function down(keys)
  for i = 1, #keys do if plain(IsKeyDown, keys[i]) then return true end end
  return false
end

local function bound(into, action)
  for k = #into, 1, -1 do into[k] = nil end
  local a, b = plain(GetBindingKey, action)
  if type(a) == "string" then into[#into + 1] = a end
  if type(b) == "string" then into[#into + 1] = b end
end

-- Turn.Store() -> the saved sums (made on first use).
function Turn.Store()
  if type(DingRushDB) ~= "table" then return nil end
  local sv = DingRushDB.turnProbe
  if type(sv) ~= "table" or sv.v ~= 1 then
    sv = { v = 1, frames = 0, total = 0, both = 0, idle = 0, mouse = { n = 0, sxx = 0, sxy = 0, syy = 0 },
      key = { n = 0, sxx = 0, sxy = 0, syy = 0 }, none = { n = 0, sum = 0 },
      api = { delta = type(GetCursorDelta), key = type(IsKeyDown), look = type(IsMouselooking) } }
    DingRushDB.turnProbe = sv
  end
  return sv
end

-- One reading (dt seconds, now). While a turning or looking event is open every frame is read; otherwise the facing is
-- read every TURN_IDLE_SEC and its change counts as idle (a turn no event announced). Sets Turn.done at TURN_FRAMES.
function Turn.Tick(dt, now)
  local sv = Turn.Store()
  if not sv or sv.frames >= K.TURN_FRAMES then Turn.done = true; return end
  local active = Turn.on > 0
  local f = plain(GetPlayerFacing)
  if type(f) ~= "number" or plain(IsInInstance) then Turn.last = nil; return end
  local last = Turn.last
  Turn.last = f
  if not last then return end
  local d = f - last
  if d > PI then d = d - 2 * PI elseif d < -PI then d = d + 2 * PI end
  if not active then sv.idle = sv.idle + abs(d); return end
  if not dt or dt <= 0 or dt > 0.25 then return end
  if now - Turn.keysAt >= 10 or now < Turn.keysAt then
    Turn.keysAt = now
    bound(Turn.left, "TURNLEFT"); bound(Turn.right, "TURNRIGHT")
  end
  local look = plain(IsMouselooking) and true or false
  local dx = look and tonumber((plain(GetCursorDelta))) or 0
  local l, r = down(Turn.left), down(Turn.right)
  local key = (l ~= r) and (l and dt or -dt) or 0
  if abs(d) <= 1e-5 and dx == 0 and key == 0 then return end
  sv.frames, sv.total = sv.frames + 1, sv.total + abs(d)
  if look and not (l or r) then acc(sv.mouse, dx, d)
  elseif key ~= 0 and not look then acc(sv.key, key, d)
  elseif look or l or r then sv.both = sv.both + 1
  else sv.none.n, sv.none.sum = sv.none.n + 1, sv.none.sum + abs(d) end
end

DR:On("PLAYER_STARTED_TURNING", function() Turn.on = Turn.on + 1 end)
DR:On("PLAYER_STARTED_LOOKING", function() Turn.on = Turn.on + 1 end)
DR:On("PLAYER_STOPPED_TURNING", function() Turn.on = Turn.on > 0 and Turn.on - 1 or 0; Turn.last = nil end)
DR:On("PLAYER_STOPPED_LOOKING", function() Turn.on = Turn.on > 0 and Turn.on - 1 or 0; Turn.last = nil end)
DR:On("PLAYER_ENTERING_WORLD", function() Turn.on, Turn.last = 0, nil end)
if type(CreateFrame) == "function" then
  local f = CreateFrame("Frame")
  local tick = DR.Safe("turn probe", Turn.Tick)
  -- the per-frame part is plain: idle, one reading every TURN_IDLE_SEC
  f:SetScript("OnUpdate", function(self, dt)
    if Turn.done then self:SetScript("OnUpdate", nil); return end
    local now = (GetTime and GetTime()) or 0
    if Turn.on == 0 then
      if now - Turn.idleAt < K.TURN_IDLE_SEC and now >= Turn.idleAt then return end
      Turn.idleAt = now
    end
    tick(dt, now)
  end)
end
