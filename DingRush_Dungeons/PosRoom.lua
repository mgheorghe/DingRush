-- The room holds the estimate (#1098): the game's sub-zone text names the room you are in all the time, not only when
-- it changes. While the leg passes through that room the estimate stays on that stretch of it (Room.Hold); when it has
-- left the room, or the room changed, it is put on the leg's nearest stretch through the room (Room.Place).
local DR = DingRush
local D = DR.Dungeon
local Pos = D.Pos
local along = Pos._.along

local min, max, abs, huge, type = math.min, math.max, math.abs, math.huge, type

local Room = { K = { PAD = 10, STEP = 2, ROOM_YD = 12 } } -- docs: Loaded.lua
Pos.Room = Room
local K = Room.K

-- Room.Spans(map, f, zone) -> {s0, s1, s0, s1, ...}: the stretches of leg f (yards along it) inside the zone's boxes
-- (AreaData.lua) grown by PAD, sampled every STEP yd; empty for a zone without boxes. Cached on the leg.
function Room.Spans(map, f, zone)
  local cache = f.rooms
  if not cache then cache = {}; f.rooms = cache end
  local t = cache[zone]
  if t then return t end
  t = {}
  cache[zone] = t
  local b = D.MapAreaBoxes and D.MapAreaBoxes(map, zone)
  if not b then return t end
  local pad, s, open, last = K.PAD, 0, nil, 0
  while true do
    local x, y = along(f, s)
    local inside = false
    for i = 1, #b - 3, 4 do
      if x >= b[i] - pad and x <= b[i + 2] + pad and y >= b[i + 1] - pad and y <= b[i + 3] + pad then inside = true; break end
    end
    if inside then
      open, last = open or s, s
    elseif open then
      t[#t + 1], t[#t + 2], open = open, last, nil
    end
    if s >= f.len then break end
    s = min(f.len, s + K.STEP)
  end
  if open then t[#t + 1], t[#t + 2] = open, last end
  return t
end

-- Room.Hold(map, f, zone, at, to) -> how far along leg f a step from at to `to` may go: not past the end of the
-- stretch through the zone that holds at. Off every stretch it is not held (Room.Place speaks then).
function Room.Hold(map, f, zone, at, to)
  local t = Room.Spans(map, f, zone)
  for k = 1, #t - 1, 2 do
    if at >= t[k] - K.STEP and at <= t[k + 1] + K.STEP then return min(to, max(at, t[k + 1])) end
  end
  return to
end

-- Room.Place(map, e, st, zone) -> a fix (source "room") on the stretch of st's leg through the zone nearest to where
-- st is on it: its way in when that lies ahead (ROOM_YD), its end when the estimate ran past it (the stretch's half
-- length at least). nil when st is on such a stretch, or the leg does not pass through the zone.
function Room.Place(map, e, st, zone)
  if not (st and zone and zone ~= "") or st.src == "game" then return nil end
  local f = type(st.follow) == "table" and st.follow or Pos.Leg(map, e, st.x, st.y, st.z)
  if not f then return nil end
  local t = Room.Spans(map, f, zone)
  local at, best, bd, half = f.at, nil, huge, 0
  for k = 1, #t - 1, 2 do
    if at >= t[k] and at <= t[k + 1] then return nil end
    local s = at < t[k] and t[k] or t[k + 1]
    if abs(s - at) < bd then best, bd, half = s, abs(s - at), (t[k + 1] - t[k]) / 2 end
  end
  if not best then return nil end
  local ahead = best > at
  f.at = best
  local x, y, z = along(f, best)
  return { x = x, y = y, z = z or st.z, r = ahead and K.ROOM_YD or max(K.ROOM_YD, half), src = "room", zone = zone,
    follow = f, followWho = f.who }
end
