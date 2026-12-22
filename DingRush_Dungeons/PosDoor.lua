-- Dungeon doorway fixes (#1004): the sub-zone text changing from one room of the floor plan (D.PlanOf) to another puts
-- you at the plan's door between the two, with its height; Pos.Tick asks every step.
local DR = DingRush
local D = DR.Dungeon
local Pos = D.Pos
local K, state = Pos.K, Pos.state

local huge, min, ipairs, type = math.huge, math.min, ipairs, type

local function isRoom(plan, name)
  local rooms = plan.rooms
  if type(rooms) ~= "table" then return false end
  for i = 1, #rooms do if rooms[i].name == name then return true end end
  return false
end

-- Squared distance from x, y to the segment a-b.
local function segD2(x, y, ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  local l2 = dx * dx + dy * dy
  local t = l2 > 0 and ((x - ax) * dx + (y - ay) * dy) / l2 or 0
  t = t < 0 and 0 or (t > 1 and 1 or t)
  local px, py = ax + dx * t - x, ay + dy * t - y
  return px * px + py * py
end

-- With no estimate: how far x, y lies from the next leg (the walk from the entrance nearest the next boss to it).
local function legD2(map, e, x, y)
  local nb = D.NextBoss and D:NextBoss(e)
  local g = DR.DungeonWalk and DR.DungeonWalk[map]
  local to = nb and nb.npc and g and g.b and g.b[nb.npc]
  if not (to and D.WalkPath) then return 0 end
  local path, best = nil, huge
  for _, en in ipairs(g.en or {}) do
    local p, yd = D.WalkPath(map, en, to)
    if p and yd < best then path, best = p, yd end
  end
  path = path or { to }
  local n, bd = g.n, huge
  for i = 1, #path do
    local a, b = path[i], path[i + 1] or path[i]
    bd = min(bd, segD2(x, y, n[2 * a - 1], n[2 * a], n[2 * b - 1], n[2 * b]))
  end
  return bd
end

-- Pos.DoorFix(map, e, zone, st, now) -> the fix at the door between the last room and zone, or nil. Several doors join
-- them: the one nearest st, else nearest the next leg. A blank sub-zone keeps the last room; a name not a room drops it.
function Pos.DoorFix(map, e, zone, st, now)
  local plan = D.PlanOf and D.PlanOf(map)
  if not (plan and type(plan.doors) == "table") then state.room = nil; return nil end
  if zone == "" then return nil end
  if not isRoom(plan, zone) then state.room = nil; return nil end
  local from = state.room
  state.room = zone
  if not from or from == zone then return nil end
  local best, bd
  for _, d in ipairs(plan.doors) do
    if (d.a == from and d.b == zone) or (d.a == zone and d.b == from) then
      local c
      if st then
        c = (d[1] - st.x) ^ 2 + (d[2] - st.y) ^ 2 + ((st.z and d[3]) and (d[3] - st.z) ^ 2 or 0)
      else
        c = legD2(map, e, d[1], d[2])
      end
      if not bd or c < bd then best, bd = d, c end
    end
  end
  if not best then return nil end
  return { x = best[1], y = best[2], z = best[3], r = K.DOOR_YD, src = "door", who = from, door = from, doorT = now }
end
