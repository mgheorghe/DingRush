-- Position probe (#850): what the client gives inside an instance, saved without a /dump: on entry, PROBE_SEC later
-- and at the first combat, a snapshot into DingRushDB.dpos[map].probe (the last PROBES kept). Every value is DR.Plain.
local _, DR = ...
local D = DR.Dungeon
local Pos = D.Pos

local type, pcall, ipairs, tostring, tremove = type, pcall, ipairs, tostring, table.remove

local function plain(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v, w = pcall(fn, ...)
  if not ok then return nil end
  return DR.Plain(v), DR.Plain(w)
end

local function cvar(name)
  local v = plain((C_CVar and C_CVar.GetCVar) or _G.GetCVar, name)
  return v ~= nil and tostring(v) or nil
end

-- One snapshot: {t, why, ui, mt, xy, wi, facing, speed, plates, hostile, npcs, names, known, enemies, all, inst}.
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
  return { t = (time and time()) or 0, why = why, ui = ui, mt = type(info) == "table" and DR.Plain(info.mapType) or nil,
    xy = (type(x) == "number" and type(y) == "number") and true or false, wi = wi,
    facing = type(plain(GetPlayerFacing)), speed = plain(GetUnitSpeed, "player"), plates = plates, hostile = hostile,
    npcs = npcs, names = names, known = known, enemies = cvar("nameplateShowEnemies"), all = cvar("nameplateShowAll"),
    inst = plain(IsInInstance) and true or false }
end

local function keep(sv, why, map)
  if not sv then return end
  local list = sv.probe or {}
  sv.probe = list
  list[#list + 1] = D.PosProbe(why, map)
  while #list > Pos.K.PROBES do tremove(list, 1) end
end

-- From Pos.Tick: the entry, PROBE_SEC later and the first combat of each entry into map.
local cur = { map = nil, t0 = 0, later = false, combat = false }
D.posProbeState = cur
function D.PosProbeTick(map, sv, now)
  now = now or 0
  if cur.map ~= map then
    cur.map, cur.t0, cur.later, cur.combat = map, now, false, false
    keep(sv, "enter", map)
    return
  end
  if not cur.later and now - cur.t0 >= Pos.K.PROBE_SEC then cur.later = true; keep(sv, "later", map) end
  if not cur.combat and plain(UnitAffectingCombat, "player") then cur.combat = true; keep(sv, "combat", map) end
end
DR:On("PLAYER_LEAVING_WORLD", function() cur.map = nil end)
