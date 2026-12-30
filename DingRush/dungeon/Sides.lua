-- The sides of a dungeon with several ways in (#1325): Stratholme's Live and Undead side, Dire Maul's wings. Which one
-- a step's needs are on, for the stop card, the strip and the arrow. Data: SideData.lua (tools/dungeon_sides.py).
local _, DR = ...
local Sides = {}
DR.Sides = Sides
local format, tonumber, type, ipairs, concat = string.format, tonumber, type, ipairs, table.concat
local NONE = {}

function Sides.Of(key) return key and type(DR.DungeonSides) == "table" and DR.DungeonSides[key] or nil end

-- The sides of one need: { side, ... }, { 0 } when any side has it, nil when the data can't tell
local function ofNeed(d, need)
  for _, t in ipairs({ "npc", "object", "item" }) do
    local v = d[t][tonumber(need[t]) or -1]
    if v then return { v } end
  end
  return d.quest[tonumber(need.q) or -1]
end

-- a need of your log's quests only: no plan of yours leads there
local function logOnly(need)
  for _, w in ipairs(type(need.who) == "table" and need.who or NONE) do if not w.log then return false end end
  return type(need.who) == "table" and #need.who > 0
end

-- a need of a quest that is complete and still to be handed in, inside: its side stays (#1373)
local function handIn(need)
  local Stays = DR.PlanPool.Runs.Stays
  for _, w in ipairs(type(need.who) == "table" and need.who or NONE) do if w.q and not w.log and Stays(w.q) then return true end end
  return need.q ~= nil and Stays(need.q)
end

-- The sides the needs still open are on, in the order one run does them; nil: the data places none
function Sides.Step(key, needs)
  local d = Sides.Of(key)
  if not d then return nil end
  local on, out = {}, {}
  for _, n in ipairs(type(needs) == "table" and needs or NONE) do
    local done = DR.PlanGroup and DR.PlanGroup.NeedDone(n) and not handIn(n)
    if not (done or logOnly(n)) then for _, i in ipairs(ofNeed(d, n) or NONE) do on[i] = true end end
  end
  for i in ipairs(d.sides) do if on[i] then out[#out + 1] = i end end
  return #out > 0 and out or nil
end

-- How many instances one run with these needs goes into: a wing that is one of its own is a clear of its own (#1338)
function Sides.Clears(key, needs)
  local d = Sides.Of(key)
  local at = d and d.apart and Sides.Step(key, needs)
  return at and #at or 1
end

local function names(d, at, field)
  local t = {}
  for _, i in ipairs(at) do t[#t + 1] = d.sides[i] and d.sides[i][field] end
  return t
end

-- "Stratholme Live", "Dire Maul East + North": the step's name with its sides, nil without
function Sides.Name(s)
  local at = Sides.Step(s.key, s.needs)
  if not at then return nil end
  local e = DR.Dungeon and DR.Dungeon.Entry and DR.Dungeon.Entry(s.key)
  return format("%s %s", e and e.name or s.name or s.key, concat(names(Sides.Of(s.key), at, "short"), " + "))
end

-- ": Live side" after the card's title
function Sides.Title(key, at)
  return at and (": " .. concat(names(Sides.Of(key), at, "name"), " + ")) or ""
end

local function boss(key, npc)
  local e = DR.Dungeon and DR.Dungeon.Entry and DR.Dungeon.Entry(key)
  for _, b in ipairs(e and type(e.bosses) == "table" and e.bosses or NONE) do if b.npc == npc then return b.name end end
end

-- "Live side, by Archivist Galford" for a need, nil when the data can't tell
function Sides.NeedText(key, need)
  local d = Sides.Of(key)
  local at = d and ofNeed(d, need)
  if not at then return nil end
  local text = at[1] == 0 and "on any side" or concat(names(d, at, "name"), " and ")
  local by = d.near[tonumber(need.object) or -1]
  by = by and boss(key, by)
  return by and (text .. ", by " .. by) or text
end

-- "Undead" for a quest of your log
function Sides.QuestText(key, q)
  local d = Sides.Of(key)
  local at = d and d.quest[q]
  if not at then return nil end
  return at[1] == 0 and "any side" or concat(names(d, at, "short"), " + ")
end

-- The door of the side creature npc is on in dungeon key: map, x, y; nil when the data can't tell (#1373)
function Sides.Door(key, npc)
  local d = Sides.Of(key)
  local s = d and d.sides[d.npc[tonumber(npc) or -1] or 0]
  if s then return s.map, s.x, s.y end
end

-- The step's place becomes the door of the first side it needs
function Sides.Place(a)
  local at = Sides.Step(a.key, a.needs)
  local s = at and Sides.Of(a.key).sides[at[1]]
  if s then a.map, a.x, a.y = s.map, s.x, s.y end
end
