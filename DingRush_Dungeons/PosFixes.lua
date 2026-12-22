-- More fix points for the dungeon position (#1092): an NPC talked to stands at its spawn, a corpse looted lay near its
-- mob's spawn (the kill fix's path, now that the combat log is dark inside), and starting or stopping to swim puts you
-- at the water's edge on your leg. Each only when the client lets it be read; each counted per map.
local DR = DingRush
local D = DR.Dungeon
local Pos = D.Pos
local K = Pos.K
local along, saved, dist, nearest, walkNode, guidParts = Pos._.along, Pos._.saved, Pos._.dist, Pos._.nearest, Pos._.walkNode,
  Pos._.guidParts

local min, max, abs, type, pairs, pcall, tonumber = math.min, math.max, math.abs, type, pairs, pcall, tonumber

local Fixes = { pending = nil, swim = nil }
Pos.Fixes = Fixes

local function hidden(v) return issecretvalue and issecretvalue(v) and true or false end

-- An NPC window opened (gossip, quest, merchant): a fix at the NPC's spawn nearest the estimate, waiting for the tick.
-- A hidden GUID is matched by the name; a creature with several spawns must stand within reach of the estimate.
function Fixes.Npc()
  local S = Pos.state
  local map = S.map
  local spawns = map and DR.DungeonSpawns and DR.DungeonSpawns[map]
  if not spawns then return nil end
  local sv = saved(map)
  local okG, guid = pcall(UnitGUID, "npc")
  local okN, name = pcall(UnitName, "npc")
  name = okN and DR.Plain(name) or nil
  local npc, pts
  if okG and hidden(guid) then Pos.Count(sv, "npcx") elseif okG then npc = guidParts(guid) end
  pts = npc and spawns[npc]
  if not pts and name and Pos.NamePts then pts = Pos.NamePts(map, name) end
  if not (pts and #pts >= 2) then return nil end
  local st = S.st
  local x, y = pts[1], pts[2]
  if st then x, y = nearest(pts, st.x, st.y) end
  if #pts > 2 and not (st and dist(x, y, st.x, st.y) <= st.r + K.NPC_YD + K.WANDER_YD) then return nil end
  local _, z = walkNode(map, x, y, st and st.z)
  Fixes.pending = { x = x, y = y, z = z, r = K.NPC_YD, src = "npc", who = name }
  return Fixes.pending
end

-- The loot window opened: every creature it comes from is a kill near that creature's spawn (Pos.Observe takes them).
function Fixes.Loot()
  local S = Pos.state
  local map = S.map
  local spawns = map and DR.DungeonSpawns and DR.DungeonSpawns[map]
  if not spawns or type(GetLootSourceInfo) ~= "function" then return 0 end
  local sv = saved(map)
  local okN, n = pcall(GetNumLootItems)
  local got, seen = 0, {}
  for slot = 1, okN and tonumber(DR.Plain(n)) or 0 do
    local src = { pcall(GetLootSourceInfo, slot) }
    for k = 2, src[1] and #src or 0, 2 do
      local g = src[k]
      if hidden(g) then
        Pos.Count(sv, "lootx")
      elseif type(g) == "string" and not seen[g] then
        seen[g] = true
        local npc = guidParts(g)
        if npc and spawns[npc] then
          S.kills[#S.kills + 1] = { npc = npc, r = K.LOOT_YD }
          got = got + 1
          Pos.Count(sv, "loot")
        end
      end
    end
  end
  return got
end

-- Whether x, y lies on the plan's water (a water quad's box, any level).
local function wet(plan, x, y)
  for _, q in pairs(plan.wet) do
    for i = 1, #q - 11, 12 do
      if x >= min(q[i], q[i + 3], q[i + 6], q[i + 9]) and x <= max(q[i], q[i + 3], q[i + 6], q[i + 9])
        and y >= min(q[i + 1], q[i + 4], q[i + 7], q[i + 10]) and y <= max(q[i + 1], q[i + 4], q[i + 7], q[i + 10]) then
        return true
      end
    end
  end
  return false
end
Fixes.Wet = wet

-- You began (into = true) or stopped swimming: the estimate at the nearest place within WATER_WIN yards along its leg
-- where the leg enters (or leaves) the plan's water; nil without a plan with water, a leg or such a place.
function Fixes.Swim(map, e, st, into)
  local plan = D.PlanOf and D.PlanOf(map)
  if not (st and plan and type(plan.wet) == "table") or st.src == "area" or st.src == "game" then return nil end
  local f = type(st.follow) == "table" and st.follow or Pos.Leg(map, e, st.x, st.y, st.z)
  if not f then return nil end
  local step, best, bd = K.WATER_STEP, nil, K.WATER_WIN
  local s = max(0, f.at - K.WATER_WIN)
  local was = wet(plan, along(f, s))
  while s < min(f.len, f.at + K.WATER_WIN) do
    local t = min(f.len, s + step)
    local now = wet(plan, along(f, t))
    if now ~= was and now == into and abs(t - f.at) <= bd then best, bd = t, abs(t - f.at) end
    s, was = t, now
  end
  if not best then return nil end
  f.at = best
  local x, y, z = along(f, best)
  return { x = x, y = y, z = z or st.z, r = K.WATER_YD, src = "water", follow = f, followWho = f.who }
end

-- Fixes.Take(map, e, st) -> the fix waiting, for Pos.Tick: the NPC's, else the water's edge when the swimming changed.
function Fixes.Take(map, e, st)
  local p = Fixes.pending
  Fixes.pending = nil
  local ok, sw = pcall(IsSwimming)
  sw = ok and DR.Plain(sw) and true or false
  local changed = Fixes.swim ~= nil and Fixes.swim ~= sw
  Fixes.swim = sw
  if p then return p end
  if changed then return Fixes.Swim(map, e, st, sw) end
  return nil
end

local safe = function(fn) return DR.Safe("dungeon fix point", fn) end
local npc = safe(function() Fixes.Npc() end)
for _, ev in pairs({ "GOSSIP_SHOW", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE", "QUEST_GREETING", "MERCHANT_SHOW" }) do
  DR:On(ev, npc)
end
DR:On("LOOT_OPENED", safe(function() Fixes.Loot() end))
DR:On("PLAYER_ENTERING_WORLD", function() Fixes.pending, Fixes.swim = nil, nil end)
