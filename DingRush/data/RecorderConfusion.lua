-- Recorder, confusion points and jumps (#1223): sl = a route step's leg, its estimate against what it took; jp = a teleport used.
local _, DR = ...
local Recorder = DR.Recorder
local R_ = Recorder._
local Rec = R_.Rec
local K = {}
Recorder.ConfK = K
local floor, max = math.floor, math.max
local GetTime, type, pcall = GetTime, type, pcall
K.SLOW_X = 2 -- a leg over this many times its estimate ...
K.SLOW_MIN = 120 -- ... and over this many s marks the spot
K.STAND_YD = 150 -- standing this near the target counts
K.STAND_MARK = 60 -- s in one stand near the target that mark the spot
K.MAP_PAIR = 60 -- s: the world map opened twice within this marks the spot
K.JUMP_YD = 200 -- yd between two position samples that are a jump
K.JUMP_SPEED = 20 -- yd/s: slower than this between two samples is a ride, not a jump
K.JUMP_GAP = 30 -- s: samples further apart (a loading screen, the tram) tell no jump
K.JUMP_QUIET = 5 -- ticks after a flight, death, Hearthstone or instance in which a move is theirs
K.JUMP_BOAT = 60 -- the same after a boat: walking on its deck hides that it carries you
K.JUMP_SPELL = 10 -- s: a spell cast this soon before a jump is named in it

-- The leg in progress, one table used again for every leg (no table a tick). on: a step is watched; t: its clock runs
local L = { on = false }
local NO_LEG = { HEARTH = true, NOTE = true } -- steps with no place to walk to
local RIDE = { FLY = true, GETFP = true } -- the leg ends where the ride starts

local function round(v) return v and floor(v + 0.5) or nil end

local function finish(how)
  if not L.on then return end
  L.on = false
  if not L.t or (L.secs < Recorder.K.LEG_MIN and not L.sx) then return end
  local m = (L.slow and "slow;" or "") .. (L.stood and "still;" or "") .. (L.maps2 and "map;" or "")
  Rec("sl", L.type, L.q, L.name, L.map, L.x, L.y, round(L.est), round(L.secs), round(L.busy), round(L.still), round(L.stand),
    L.maps, m:sub(1, -2), L.sm, L.sx, L.sy, L.fm, L.fx, L.fy, how or L.how)
end

-- A route step became current (RecStepBegin). The same step again (a replan made its table new) goes on with its leg.
function DR.ConfStep(s)
  local name = s.npc or s.name or s.area
  if L.on and L.type == s.type and L.q == s.q and L.name == name then
    L.s, L.ending = s, nil
    return
  end
  finish()
  if NO_LEG[s.type or "NOTE"] or not (s.map and s.x and s.y) then return end
  L.on, L.s, L.type, L.q, L.name, L.map, L.x, L.y = true, s, s.type, s.q, name, s.map, s.x, s.y
  L.t, L.est, L.how, L.ending, L.mapT, L.maps2, L.slow, L.stood, L.pair = nil, nil, nil, nil, nil, nil, nil, nil, nil
  L.secs, L.busy, L.still, L.stand, L.run, L.maps = 0, 0, 0, 0, 0, 0
  L.sm, L.sx, L.sy = nil, nil, nil
  R_.progQ = nil
end

-- The step ended (RecStepEnd): the leg waits 2 ticks for the same step to come back, or ends with the next one.
function DR.ConfStepEnd(how) if L.on then L.how, L.ending = how, 2 end end

-- The world map opened (RecorderSurvey's map hook).
function DR.ConfMap()
  if not (L.on and L.t) then return end
  local now = GetTime()
  L.maps = L.maps + 1
  if L.mapT and now - L.mapT <= K.MAP_PAIR then L.pair = true end
  L.mapT = now
end

-- The clock starts where you can walk; the estimate is the card's own (TravelNet.Way, cached there), once a leg.
local function start(map, x, y)
  L.t, L.fm, L.fx, L.fy = GetTime(), map, x, y
  local T, N = DR.TravelNet, DR.Nav
  if not (T and T.Way) then return end
  local off = N and N.HearthRideOff and N:HearthRideOff() or false
  local ok, w = pcall(T.Way, { map = map, x = x, y = y, player = true }, { map = L.map, x = L.x, y = L.y }, off)
  L.est = ok and type(w) == "table" and tonumber(w.sec) or nil
end

local function mark(map, x, y)
  if not L.sx then L.sm, L.sx, L.sy = map, x, y end
end

local function legTick(map, x, y, spd, dt, ride, dead, window, inst)
  if inst then return finish("instance") end
  if L.ending then
    L.ending = L.ending - 1
    if L.ending <= 0 then finish() end
    return
  end
  local fight = R_.fight or R_.ending
  if not L.t then
    if x and not (ride or dead or fight) then start(map, x, y) end
    return
  end
  if ride and RIDE[L.type] then return finish("ride") end
  L.secs = L.secs + dt
  local stood = spd == 0 and not ride
  if fight or dead or window or (stood and DR.U.flag(UnitIsAFK)) then
    L.busy = L.busy + dt
    stood = false
  end
  local s = L.s
  -- there: the quest moved on, or a fight inside the step's own area
  if L.type == "COMPLETE" or L.type == "GRIND" then
    if L.q and R_.progQ == L.q then return finish("there") end
    if fight and x then
      local d = DR.Geo.Dist(map, x, y, s.map, s.x, s.y)
      if d and d <= (s.radius or DR.Nav.CoreK.ARRIVE_YARDS) then return finish("there") end
    end
  end
  if stood and x then
    local d = DR.Geo.Dist(map, x, y, s.map, s.x, s.y)
    stood = d ~= nil and d <= K.STAND_YD
  end
  if stood then
    L.still, L.run = L.still + dt, L.run + dt
    if L.run > L.stand then L.stand = L.run end
    if L.run > K.STAND_MARK and not L.stood then L.stood = true; mark(map, x, y) end
  else
    L.run = 0
  end
  if L.pair and not L.maps2 then L.maps2 = true; mark(map, x, y) end
  if L.est and not L.slow and L.secs - L.busy > max(K.SLOW_MIN, K.SLOW_X * L.est) then L.slow = true; mark(map, x, y) end
end

-- Jumps: the last sample with a place, and the ticks still owed to a flight, a boat, a death, the Hearthstone or an instance
local pm, px, py, pt, quiet, hearthT = nil, nil, nil, 0, 0, nil

local function jumpTick(map, x, y, taxi, boat, dead, inst)
  local wait = boat and K.JUMP_BOAT or (taxi or dead or R_.hearthT ~= hearthT or inst) and K.JUMP_QUIET or 0
  hearthT = R_.hearthT
  if wait > quiet then quiet = wait end
  if not x then return end
  local now = GetTime()
  local gap = now - pt
  if quiet > 0 then
    quiet = quiet - 1
  elseif px and gap <= K.JUMP_GAP then
    local d = DR.Geo.Dist(pm, px, py, map, x, y)
    local far
    if d then far = d > K.JUMP_YD and d > K.JUMP_SPEED * gap
    else far = map ~= pm and DR.Geo.World(pm, px, py) ~= nil and DR.Geo.World(map, x, y) ~= nil end -- another continent
    if far then
      local spell = R_.castT and now - R_.castT <= K.JUMP_SPELL and R_.castID or nil
      Rec("jp", pm, px, py, map, x, y, round(gap), round(d), spell, GetSubZoneText and GetSubZoneText() or nil)
    end
  end
  pm, px, py, pt = map, x, y, now
end

-- every second, from DR:StayTick: place, the client's speed, s since the last tick, on a taxi, on a boat, dead, a service window
function DR:ConfTick(map, x, y, spd, dt, taxi, boat, dead, window)
  local inst = DR.U.flag(IsInInstance)
  jumpTick(map, x, y, taxi, boat, dead, inst)
  if L.on then legTick(map, x, y, spd, dt, taxi or boat, dead, window, inst) end
end

function DR.ConfReset() L.on = false; pm, px, py, quiet = nil, nil, nil, 0 end
function DR.ConfFlush() finish("logout") end
