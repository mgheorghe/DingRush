-- Recorder, legs (#626): the walked or ridden legs with start and end (record lg) and the mode changes (record mv), for TravelNet.Replay.
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local K = Recorder.K
local floor = math.floor
K.LEG_STILL = 2 -- s standing that end a foot or mounted leg
K.LEG_MIN = 5 -- a leg shorter than this is not written

local run, still = nil, 0 -- the leg in progress { t0, map, x, y, mounted, swam }; ticks standing
local mode = { mount = false, swim = false, fly = false, boat = false }

local function flag(fn) return type(fn) == "function" and DR.U.flag(fn) or false end

-- mv: mode (mount, dismount, swim, swimend, flyon, flyoff, board, leave), then map,x,y (docs/RECORDS.md)
local function Mode(name, map, x, y) Rec("mv", name, map, x, y) end

-- lg: kind (foot, mount), seconds, start map,x,y, end map,x,y, yards between them (Geo, empty across continents)
local function endLeg(map, x, y)
  local r = run
  run, still = nil, 0
  if not r then return end
  local secs = r.tl - r.t0
  if secs < K.LEG_MIN or not (r.x and x) then return end
  local d = DR.Geo and DR.Geo.Dist(r.map, r.x, r.y, map, x, y)
  Rec("lg", r.mounted and "mount" or "foot", floor(secs + 0.5), r.map, r.x, r.y, map, x, y, d and floor(d + 0.5) or nil)
end

local function step(key, on, off, v, map, x, y) -- #635: no tables a tick
  if mode[key] ~= v then Mode(v and on or off, map, x, y) end
  mode[key] = v
end

-- every second, from DR:StayTick: map,x,y, the client's speed, on a taxi, carried on a boat
function DR:LegTick(map, x, y, spd, taxi, boat)
  local mounted, swim = flag(IsMounted), flag(IsSwimming)
  step("mount", "mount", "dismount", mounted, map, x, y)
  step("swim", "swim", "swimend", swim, map, x, y)
  step("fly", "flyon", "flyoff", taxi and true or false, map, x, y)
  step("boat", "board", "leave", boat and true or false, map, x, y)
  local moving = type(spd) == "number" and spd > 0 and not taxi and not boat
  if moving then
    still = 0
    run = run or { t0 = GetTime() - 1, map = map, x = x, y = y }
    run.tl = GetTime()
    if mounted then run.mounted = true end
  elseif run then
    still = still + 1
    if taxi or boat or still >= K.LEG_STILL then endLeg(map, x, y) end
  end
end
