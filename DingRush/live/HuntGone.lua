-- Live: hunt spawn points known empty (#825): your kills and dead or tapped mobs in reach mark them as seen
-- for every hunt arrow (TickHunt, TickHuntArea, TickPick) through Live:HuntSkip.
local _, DR = ...
local Live = DR.Live
local K = Live.ObjectiveK
local dist01, inCombat = Live._.dist01, Live._.inCombat
local type, ipairs, lower = type, ipairs, string.lower

-- Marks, newest last: {map, x, y (0-100), r (yd), name (lower case), npc, guid, till}
Live.huntGone = {}

-- Adds a mark at (x, y) on map; drops the expired ones and the oldest past HUNT_GONE_MAX.
function Live:HuntGoneAdd(z, now)
  local keep = {}
  for _, o in ipairs(self.huntGone or {}) do
    if o.till > now then
      if z.guid and o.guid == z.guid then return false end -- the same unit marks once
      keep[#keep + 1] = o
    end
  end
  while #keep >= K.HUNT_GONE_MAX do table.remove(keep, 1) end
  z.till = now + K.HUNT_SEEN_SEC
  keep[#keep + 1] = z
  self.huntGone = keep
  return true
end

-- Your kill of mob `name`: its spawn points within HUNT_KILL_YD of you count as seen.
function Live:HuntKilled(name, now)
  if type(name) ~= "string" or name == "" then return false end
  local map, x, y = DR.Pos()
  if not (map and x and y) then return false end
  return self:HuntGoneAdd({ map = map, x = x, y = y, r = K.HUNT_KILL_YD, name = lower(name) }, now or GetTime())
end

-- A target or mouseover that is dead, tapped by another player or hurt (#749's test), in interact range out of combat:
-- the one spawn point of its NPC nearest you, within HUNT_TAP_YD, counts as seen. Nameplates have no position.
function Live:HuntSeeUnit(u, now)
  local R = self.Radar
  local r = R and R.ReadUnit and R.ReadUnit(u)
  if not (r and r.npc and r.name) then return false end
  if not (r.dead or r.tapped or (r.hp and r.hpMax and r.hpMax > 0 and r.hp < r.hpMax)) then return false end
  if inCombat() or type(CheckInteractDistance) ~= "function" then return false end
  local ok, near = pcall(CheckInteractDistance, u, 4)
  if not (ok and DR.Plain(near)) then return false end
  local map, px, py = DR.Pos()
  if not (map and px and py) then return false end
  local best, bd
  for _, p in ipairs(self:HuntPoints({ key = "gone#" .. r.npc, npcs = { r.npc } }, map)) do
    local d = dist01(map, px / 100, py / 100, p.x / 100, p.y / 100)
    if d and d <= K.HUNT_TAP_YD and (not bd or d < bd) then best, bd = p, d end
  end
  if not best then return false end
  return self:HuntGoneAdd({ map = map, x = best.x, y = best.y, r = K.HUNT_PT_YD, name = lower(r.name), npc = r.npc,
    guid = r.guid }, now or GetTime())
end

-- Whether NPC id (or a list of IDs) is the mark's mob.
local function isMob(self, npc, z)
  if type(npc) == "table" then
    for _, id in ipairs(npc) do if isMob(self, id, z) then return true end end
    return false
  end
  if z.npc and npc == z.npc then return true end
  local n = npc and self:NpcName(npc)
  return type(n) == "string" and lower(n) == z.name
end

-- Spawn point `key` at (x, y) (0-100) on map of npc (an ID or a list), d yd from you: true while it counts as seen.
-- Seen: you came within HUNT_SEEN, or a mark of its mob covers it (until the mark ends).
function Live:HuntSkip(key, map, x, y, npc, d, now)
  local seen = self.huntSeen
  if d <= K.HUNT_SEEN then seen[key] = now + K.HUNT_SEEN_SEC end
  local till = seen[key] or 0
  local g = self.huntGone
  if npc and g and #g > 0 then
    for _, z in ipairs(g) do
      if z.till > till and z.till > now and z.map == map then
        local dz = dist01(map, x / 100, y / 100, z.x / 100, z.y / 100)
        if dz and dz <= z.r and isMob(self, npc, z) then till = z.till end
      end
    end
    if till > (seen[key] or 0) then seen[key] = till end
  end
  return till > now
end

DR:On("PLAYER_TARGET_CHANGED", function() Live:HuntSeeUnit("target") end)
DR:On("UPDATE_MOUSEOVER_UNIT", function() Live:HuntSeeUnit("mouseover") end)
