-- The open raids in the map window (#1557): a raid has no row in DungeonData's list (the leveling side never sees one),
-- only its client block (D.Data().maps), so this module makes the map's own entry of it: name, instance map and bosses,
-- no loot and no quests. D:Here stays nil in a raid; the map files ask D:MapHere.
local DR = DingRush
local D = DR.Dungeon

local type, tonumber, pairs, ipairs, pcall = type, tonumber, pairs, ipairs, pcall
local lower = string.lower

D.RAID = { WORD = 5 } -- letters: a shorter word of a fight's name names no boss
local entries = {} -- [key] = {of = the client block's row, e = the entry}; its kills (e.down) last the session

-- D.RaidEntry(key) -> {key, name, instance, raid = true, bosses = {{npc, name}}, down = {[npc] = true}}, or nil
function D.RaidEntry(key)
  local d = D.Data()
  local m = d and type(d.maps) == "table" and key and d.maps[key]
  if not (type(m) == "table" and m.kind == "raid" and tonumber(m.instance)) then return nil end
  local c = entries[key]
  if not c or c.of ~= m then
    c = { of = m, e = { key = key, name = m.name, instance = m.instance, raid = true, down = {} } }
    entries[key] = c
  end
  local list = type(m.bosses) == "table" and m.bosses or nil
  if c.list ~= list or not c.e.bosses then -- (the data plugin's bosses may come later than the first look)
    local own = { raid = true }
    for _, b in ipairs(list or {}) do own[#own + 1] = { npc = b.npc, name = b.name } end
    c.list, c.e.bosses = list, own
  end
  return c.e
end

-- The dungeon you are in, else the raid: the entry the map, the position and the minimap route work with.
function D:MapHere()
  local e = D:Here()
  if e then return e end
  if not (IsInInstance and DR.Plain(IsInInstance())) then return nil end
  local ok, _, _, _, _, _, _, _, id = pcall(GetInstanceInfo)
  id = ok and tonumber(DR.Plain(id)) or nil
  local d = id and D.Data()
  for key, m in pairs(d and type(d.maps) == "table" and d.maps or {}) do
    if m.kind == "raid" and tonumber(m.instance) == id then return D.RaidEntry(key) end
  end
  return nil
end

-- A raid's kills are its own, never the leveling run's, and its bosses die in any order: none is skipped.
local killed, nextBoss, lastDown = D.RunKilled, D.NextBoss, D.LastDown
function D.RunKilled(e)
  if type(e) == "table" and e.raid then return e.down end
  return killed(e)
end

function D:NextBoss(e)
  if not (type(e) == "table" and e.raid) then return nextBoss(self, e) end
  for i, b in ipairs(e.bosses) do if not e.down[b.npc] then return b, i end end
  return nil
end

function D.LastDown(list, down)
  if type(list) == "table" and list.raid then return 0, 0 end
  return lastDown(list, down)
end

-- The boss a fight's name means (tools/dungeon_boss_rooms.py boss_of): the one called so, else the one boss a longer
-- word of it names ("Sylvestris and Stormwraith"); nil when none or several have one.
function D.RaidBossNamed(e, name)
  if type(name) ~= "string" then return nil end
  local low = lower(name)
  for _, b in ipairs(e.bosses) do if lower(b.name or "") == low then return b end end
  local said, hit = {}, nil
  for w in low:gmatch("%a+") do if #w >= D.RAID.WORD then said[w] = true end end
  for _, b in ipairs(e.bosses) do
    local mine
    for w in lower(b.name or ""):gmatch("%a+") do if said[w] then mine = true end end
    if mine then
      if hit then return nil end
      hit = b
    end
  end
  return hit
end

-- A boss of the raid you are in is down: by its fight's name, or by its creature id.
function D.RaidDown(name, npc)
  local e = D:MapHere()
  if not (e and e.raid) then return nil end
  local b = name and D.RaidBossNamed(e, name)
  for _, x in ipairs(npc and e.bosses or {}) do if x.npc == npc then b = x end end
  if b then e.down[b.npc] = true end
  return b
end

DR:On("ENCOUNTER_END", DR.Safe("raidmap", function(_, _, name, _, _, success)
  if tonumber(DR.Plain(success)) == 1 then D.RaidDown(DR.Plain(name)) end
end))
DR:On("BOSS_KILL", DR.Safe("raidmap", function(_, _, name) D.RaidDown(DR.Plain(name)) end))
