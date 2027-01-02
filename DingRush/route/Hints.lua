-- DingRush hints (#126, #149): one plain-words line under the where row saying where the current target really
-- stands ("Outside the Thunderbrew Distillery, not inside", "In the Slaughtered Lamb, downstairs"), since "37 yd W" can
-- be through a wall, a floor or a mountain; with nothing to say there is no line (and no row), never "not learned yet".
local _, DR = ...
local Hints = {}
DR.Hints = Hints

local format, floor = string.format, math.floor

local MAX_KEYS = 1500
local K = {
  MAX_DOORS = 3,
  DOOR_RECENT = 300,  -- s: a door crossed this long before reaching the target is its door
  DOOR_NEAR_YD = 80,  -- ... and this close to it
  DOOR_MERGE_YD = 15,
  LEARN_AGAIN = 60,  -- s: one target counted once a minute (gossip, then the quest window)
}
Hints.K = K
local DOT = " \194\183 "

local function db(create)
  local d = DingRushDB
  if type(d) ~= "table" then return nil end
  if type(d.hints) ~= "table" then
    if not create then return nil end
    d.hints = {}
  end
  return d.hints
end

local function data() return type(DR.HintData) == "table" and DR.HintData or {} end
local function ownData() return type(DR.OwnHints) == "table" and DR.OwnHints or {} end
-- new #26: the generated lines come from the data plugin (DingRush_Data/Hints.lua, kind "hints"), never the core
local function genData()
  local D = DR.Data
  local t = D and type(D.World) == "function" and D.World("hints")
  return type(t) == "table" and t or {}
end

-- "47, 52"
local function spot(x, y) return format("%.0f, %.0f", x, y) end

-- The target keys of a step or an errand, most specific first: { {key, kind, id, q, obj}, ... }. An errand: its NPC or
-- quest; a COMPLETE or GRIND: the objective, the quest, its objects, its mobs; else the step's object or NPC.
local function add(list, seen, kind, id, q, obj)
  id = tonumber(id)
  if not id then return end
  local key = (kind == "q") and (obj and format("q:%d:%d", id, obj) or format("q:%d", id)) or format("%s:%d", kind, id)
  if seen[key] then return end
  seen[key] = true
  list[#list + 1] = { key = key, kind = kind, id = id, q = q, obj = obj }
end
function Hints.Targets(s, errand)
  local list, seen = {}, {}
  if type(errand) == "table" then
    local key = type(errand.wkey) == "string" and errand.wkey or (type(errand.key) == "string" and errand.key) or ""
    add(list, seen, "npc", tonumber(errand.npc) or tonumber(key:match("^town:(%d+):")) or tonumber(key:match("^hunt:(%d+):")))
    if errand.q then add(list, seen, "q", errand.q) end
    return list
  end
  if type(s) ~= "table" then return list end
  local t = s.type
  if t == "COMPLETE" or t == "GRIND" then
    if s.q then
      for _, i in ipairs(type(s.obj) == "table" and s.obj or {}) do add(list, seen, "q", s.q, nil, tonumber(i)) end
      add(list, seen, "q", s.q)
    end
    for _, o in ipairs(type(s.objs) == "table" and s.objs or {}) do add(list, seen, "obj", o) end
    for _, m in ipairs(type(s.mobs) == "table" and s.mobs or {}) do add(list, seen, "npc", m) end
    if s.npc then add(list, seen, "npc", s.npc) end
    return list
  end
  if s.object then add(list, seen, "obj", s.object) end
  if s.npc then add(list, seen, "npc", s.npc) end
  return list
end

-- The hand-written entry of a target: { "text", src } or nil.
function Hints.Hand(tg)
  local d = data()
  if tg.kind == "npc" then return type(d.npc) == "table" and d.npc[tg.id] or nil end
  if tg.kind == "obj" then return type(d.obj) == "table" and d.obj[tg.id] or nil end
  local e = type(d.q) == "table" and d.q[tg.id] or nil
  if type(e) ~= "table" then return nil end
  if tg.obj then return type(e.objs) == "table" and e.objs[tg.obj] or nil end
  return type(e[1]) == "string" and e or nil
end

-- The own-words hint of a quest step (DR.OwnHints, tools/hintsrc.py emit, new #24: our words (CC0) from facts of
-- warcraft.wiki.gg (CC BY-SA 4.0), THIRD-PARTY-NOTICES.md), only where no hand-written hint exists: the text or nil.
-- ACCEPT = giver, TURNIN = turnin, COMPLETE / GRIND = objective, else item (a pickup quest).
function Hints.Own(s)
  if type(s) ~= "table" then return nil end
  local q = tonumber(s.q)
  local e = q and ownData()[q]
  if type(e) ~= "table" then return nil end
  local t = s.type
  local pick
  if t == "ACCEPT" then pick = e.giver
  elseif t == "TURNIN" then pick = e.turnin
  elseif t == "COMPLETE" or t == "GRIND" then pick = e.objective or e.item end
  return type(pick) == "string" and pick ~= "" and pick or nil
end

-- #1570: the step's NPC may need calling (SummonData): the entry, its hint and (the turn-in that always does) its action
function Hints.Summon(s)
  if type(s) ~= "table" or not (s.type == "ACCEPT" or s.type == "TURNIN") then return nil end
  local e = DR.SummonData and DR.SummonData[tonumber(s.npc)]
  if not e or (e.q and e.q ~= tonumber(s.q)) then return nil end
  local first = e.first
  if first and s.type == "TURNIN" and first.q == tonumber(s.q) then return e, first[2], first[1] end
  return e, e.gone
end

-- #839: a talk-credit objective's step: "Talk to Sputtervalve (The Barrens 63, 37)", or nil
function Hints.Talk(s)
  if type(s) ~= "table" or s.type ~= "COMPLETE" or not s.q then return nil end
  local G = DR.Goto
  local t = s.talk and s.map and { name = s.talk, map = s.map, x = s.x, y = s.y } or (G and G.Talk and G.Talk(s.q))
  if not (t and t.name and t.map and t.x and t.y) then return nil end
  return format("Talk to %s (%s %s)", tostring(t.name), DR.ZoneName(t.map), spot(t.x, t.y))
end

-- The generated line of a target (the data plugin's Hints.lua, tools/hintgen.py): "At Everyday Merchandise", or nil.
function Hints.Gen(tg)
  local d = genData()
  local t
  if tg.kind == "npc" then t = type(d.npc) == "table" and d.npc[tg.id] or nil
  elseif tg.kind == "obj" then t = type(d.obj) == "table" and d.obj[tg.id] or nil end
  return type(t) == "string" and t ~= "" and t or nil
end

-- The learned record of a target (seen at least once), or nil.
function Hints.Learned(key)
  local d = db(false)
  local r = d and d[key]
  if type(r) == "table" and ((tonumber(r.ind) or 0) + (tonumber(r.out) or 0)) > 0 then return r end
  return nil
end

-- The target's spot: the errand's, else the step's.
local function targetSpot(s, errand)
  local t = type(errand) == "table" and errand or s
  if type(t) == "table" and t.map and t.x and t.y then return t.map, t.x, t.y end
  return nil
end

-- The compass point from a spot to another on one map (percent: x grows east, y south).
local DIR8 = { "E", "SE", "S", "SW", "W", "NW", "N", "NE" }
local function compassTo(x, y, tx, ty)
  local dx, dy = (tonumber(tx) or 0) - (tonumber(x) or 0), (tonumber(ty) or 0) - (tonumber(y) or 0)
  if dx * dx + dy * dy < 0.01 then return nil end
  local a = (math.atan2 or math.atan)(dy, dx) % (2 * math.pi)
  return DIR8[floor(a / (math.pi / 4) + 0.5) % 8 + 1]
end
Hints.CompassTo = compassTo

-- "Underground in the Grizzled Den" and, with a learned entrance, ", entrance to the NW" (from the target).
local function caveText(name, ent, x, y)
  local nm = tostring(name):gsub("^[Tt]he ", "")
  local short = "Underground in " .. DR.Caves.The(nm)
  local dir = ent and x and y and ent.x and ent.y and compassTo(x, y, ent.x, ent.y)
  -- #134: a reviewed entrance (CaveData.lua) is named by its spot
  if type(ent) == "table" and ent.seeded and ent.x and ent.y then
    return short .. ", entrance at " .. format("%.1f, %.1f", ent.x, ent.y) .. (dir and (" (" .. dir .. ")") or ""), short
  end
  return dir and (short .. ", entrance to the " .. dir) or short, short
end

local LEARN_TIP = "DingRush keeps inside or outside, the subzone, the door and a cave's entrance when any of your characters gets there"
local OWN_TIP = "Written by DingRush from facts on warcraft.wiki.gg (CC BY-SA 4.0), in its own words"
local GEN_TIP = "Worked out from the map data: the building it is in or the nearest landmark you can see"

-- The generated line with what was learned in play first: "Inside, at Everyday Merchandise"; a line
-- that says inside or out already ("In the Cathedral of Light", "Upstairs, ...") stays as it is.
local SAYS_WHERE = { "^In ", "^Inside", "^Outside", "^Upstairs", "^Downstairs", "^On the", "^Walks" }
local function withLearned(gen, ind)
  for _, p in ipairs(SAYS_WHERE) do if gen:find(p) then return gen end end
  -- new #132: outdoors is the default: a line learned outdoors is the generated line as is, no "Outside, " in front
  if not ind then return gen end
  return "Inside, " .. gen:sub(1, 1):lower() .. gen:sub(2)
end

-- new #37: a subzone whose name says it is a building ("Thunderbrew Distillery", "Lion's Pride Inn", "Cathedral
-- of Light") in a sentence: "the Thunderbrew Distillery", "Lion's Pride Inn"; nil for a town, a district or a
-- field (tools/hintgen.py's SUBZONE_WORDS "In" words, the same article rule).
local BUILDING_WORDS = {}
for w in ("inn tavern distillery brewery depot keep abbey chapel church cathedral library smithy workshop barracks "
  .. "lodge hall house sanctum crypt tomb mausoleum academy armory barn manor tower mine"):gmatch("%a+") do
  BUILDING_WORDS[w] = true
end
local NO_ARTICLE = { keep = true, hold = true, abbey = true, span = true, manor = true }
function Hints.BuildingName(sub)
  if type(sub) ~= "string" or sub == "" then return nil end
  local low = sub:lower()
  local head = low:match("^(.-) of ") or low
  local last = head:match("(%S+)$")
  if not (last and BUILDING_WORDS[last]) then return nil end
  if low:find("^the ") then return "the " .. sub:sub(5) end
  local first = sub:match("^(%S+)") or ""
  if first:find("'s$") or first:find("s'$") then return sub end
  if not low:find(" of ", 1, true) and NO_ARTICLE[last] then return sub end
  return "the " .. sub
end

-- new #37: learned indoors in a building: "Inside the Thunderbrew Distillery, next to the forge" (or only "Inside
-- the Thunderbrew Distillery" when both do not fit); a generated line that says where already stays.
local function inBuilding(gen, bld)
  for _, p in ipairs(SAYS_WHERE) do if gen:find(p) then return nil end end
  local lead = "Inside " .. bld
  if #lead + 2 + #gen <= 60 then return lead .. ", " .. gen:sub(1, 1):lower() .. gen:sub(2) end
  return lead
end

-- The shorter forms of a line: up to its first comma ("At Everyday Merchandise").
local function shortOf(text)
  local first = text:match("^(.-), ")
  return first and { first } or {}
end

-- new #132: a carried item to use ("Right-click the Gnarlpine Necklace to get the jewel"): the quest's step, the item
-- in your bags (one cheap count) and the objective it gives still open. -> the line or nil
local function actLine(s, errand)
  local act = data().act
  if type(act) ~= "table" then return nil end
  local q = type(errand) == "table" and tonumber(errand.q) or (type(s) == "table" and tonumber(s.q)) or nil
  if not q then return nil end
  for id, e in pairs(act) do
    local count = (C_Item and C_Item.GetItemCount) or GetItemCount
    if type(e) == "table" and e.q == q and type(e[1]) == "string" and count and (tonumber(count(id)) or 0) > 0 then
      local open = true
      if e.obj and C_QuestLog and C_QuestLog.GetQuestObjectives then
        local ok, objs = pcall(DR.LogObjectives, q)
        local o = ok and type(objs) == "table" and objs[e.obj] or nil
        if type(o) == "table" and (DR.Plain(o.finished) or (tonumber(DR.Plain(o.numFulfilled)) or 0) >= (tonumber(DR.Plain(o.numRequired)) or 1)) then
          open = false
        end
      end
      if open then
        local tips = { { title = "What to do" }, e[1] }
        if e.src then tips[#tips + 1] = "Source: " .. tostring(e.src) end
        return { text = e[1], short = e.short and { e.short } or {}, tips = tips, kind = "act", key = "act:" .. tostring(id) }
      end
    end
  end
  return nil
end

-- #1165: are you in instance ins ({ name, e? }, Nav.StepInside) now: its instance id, else its name
local function inInstance(ins)
  if not (IsInInstance and DR.Plain(IsInInstance())) then return false end
  local ok, name, _, _, _, _, _, _, id = pcall(GetInstanceInfo)
  if not ok then return false end
  if ins.e and tonumber(ins.e.instance) and tonumber(DR.Plain(id)) == tonumber(ins.e.instance) then return true end
  return DR.Plain(name) == ins.name
end

-- #1181: a place from D.PlaceOf / D.QuestPlace as words: "Near Lord Roccor, after High Interrogator Gerstahn",
-- "At Bael'Gar"; nil without a boss name.
local function placeWords(p)
  if type(p) ~= "table" then return nil end
  local function nm(b) return type(b) == "table" and type(b.name) == "string" and b.name ~= "" and b.name or nil end
  if nm(p.at) then return "At " .. nm(p.at) end
  if not nm(p.near) then return nil end
  local t = "Near " .. nm(p.near)
  if nm(p.after) then return t .. ", after " .. nm(p.after) end
  if nm(p.before) then return t .. ", before " .. nm(p.before) end
  return t
end
local function qfield(q, f)
  local Q = DR.Data and DR.Data.Quests and DR.Data.Quests()
  if not (type(Q) == "table" and type(Q.Get) == "function") then return nil end
  local ok, v = pcall(Q.Get, q, f)
  return ok and type(v) == "table" and v or nil
end
local function npcName(id)
  local db = _G.NpcDB
  local ok, v = false, nil
  if id and type(db) == "table" and type(db.Get) == "function" then ok, v = pcall(db.Get, id, "name") end
  return ok and type(v) == "string" and v or nil
end
local function idsOf(t)
  local ids = {}
  for _, id in pairs(type(t) == "table" and t or {}) do if tonumber(id) then ids[#ids + 1] = tonumber(id) end end
  table.sort(ids)
  return ids
end
-- #1181: a DUNGEON step's quests, the first not turned in that has a place: its work (in the log, not done), else its
-- ender (in the log) or giver NPC. -> words, the NPC's or quest's name, the memo key
local function dungeonPlace(Nav, D, e, s)
  for _, q in ipairs(type(s.quests) == "table" and s.quests or {}) do
    q = tonumber(q)
    if q and not (Nav.TurnedIn and Nav.TurnedIn(q)) then
      local inLog = Nav.InLog and Nav.InLog(q)
      local p, who
      if inLog and Nav.ObjectivesDone and not Nav.ObjectivesDone(q) then
        p, who = D.QuestPlace(e, q), Nav.QuestName and Nav.QuestName(q)
      end
      if not p then
        local ends = qfield(q, inLog and "finishedBy" or "startedBy")
        local ids = idsOf(ends and ends[1])
        p, who = D.PlaceOf(e, 1, ids), npcName(ids[1])
      end
      local w = placeWords(p)
      if w then return w, who, "q:" .. q end
    end
  end
  return nil
end
-- #1181: inside an instance, a step whose NPC, object or kill is in the dungeon you are in: { text = "Near <boss>,
-- after <boss>", kind = "place" }, from the bosses' spawns (no load of the map module). nil outside, at no cost.
local placeMemo = setmetatable({}, { __mode = "k" })
function Hints.Place(s, ins)
  if type(s) ~= "table" or not (IsInInstance and DR.Plain(IsInInstance())) then return nil end
  local D, Nav = DR.Dungeon, DR.Nav
  if not (D and D.PlaceOf and D.Here and Nav) then return nil end
  local here = D:Here()
  if not here then return nil end
  local t = s.type
  local m = placeMemo[s]
  if t ~= "DUNGEON" and m and m.e == here then return m.line or nil end
  local words, who, key
  if t == "ACCEPT" or t == "TURNIN" then
    local e = ins and ins.e
    if e and tonumber(e.area) == tonumber(here.area) then e = here end -- the wing you are in (Upper or Lower)
    if e and tonumber(e.instance) == tonumber(here.instance) then
      local kind, id = s.npc and 1 or 2, tonumber(s.npc or s.object)
      words = id and placeWords(D.PlaceOf(e, kind, { id }))
      who, key = kind == 1 and npcName(id) or nil, (kind == 1 and "npc:" or "obj:") .. tostring(id)
    end
  elseif (t == "COMPLETE" or t == "GRIND") and tonumber(s.q) then
    words, key = placeWords(D.QuestPlace(here, s.q)), "q:" .. tostring(s.q)
  elseif t == "DUNGEON" and D.StepKey and D.StepKey(s) == here.key then
    words, who, key = dungeonPlace(Nav, D, here, s)
  end
  local line = false
  if words then
    local own = t ~= "DUNGEON" and Hints.Own(s)
    local text = own and format("%s: %s", words, own:sub(1, 1):lower() .. own:sub(2)) or words
    local tips = { { title = "Where exactly" }, text, (who and (who .. ": ") or "")
      .. "the boss it stands nearest, by the spawns of the server data" }
    if own then tips[#tips + 1] = OWN_TIP end
    line = { text = text, short = { words }, tips = tips, kind = "place", key = key }
  end
  if t ~= "DUNGEON" then placeMemo[s] = { e = here, line = line } end
  return line or nil
end

-- #1165: an ACCEPT or TURNIN whose NPC or object stands inside a dungeon or raid, seen from outside it: "Inside
-- Blackrock Spire (the instance)", or with the quest's own-words line "Inside Scholomance: <line>". Inside it, the
-- place line (#1181).
function Hints.Inside(s)
  local Nav = DR.Nav
  local ins = Nav and Nav.StepInside and Nav.StepInside(s)
  if not ins then return nil end
  if inInstance(ins) then return Hints.Place(s, ins) end
  local own = Hints.Own(s)
  local text = own and format("Inside %s: %s", ins.name, own:sub(1, 1):lower() .. own:sub(2))
    or format("Inside %s (the instance)", ins.name)
  local tips = { { title = "Where exactly" }, text,
    ins.e and "It stands in the instance: the arrow leads to the entrance" or "It stands in the instance" }
  if own then tips[#tips + 1] = OWN_TIP end
  local key = s.npc and ("npc:" .. tostring(s.npc)) or ("obj:" .. tostring(s.object))
  return { text = text, short = { "Inside " .. ins.name }, tips = tips, kind = "inside", key = key }
end

-- The hint line: { text, short, tips, kind, key } or nil. The first that has something: act, need (#747), hand (DR.HintData, hand-checked,
-- never guessed), inside (an NPC in an instance, or the boss it is near), place, own, cave, learned, gen (the data plugin's lines: a landmark you can see, never another NPC). None for a
-- step with no target and no spot.
function Hints:Line(Nav, s, errand)
  local targets = Hints.Targets(s, errand)
  local map, x, y = targetSpot(s, errand)
  if #targets == 0 and not map then return nil end
  local title = { title = "Where exactly" }
  -- new #132: what to do with an item you carry comes first
  local doIt = actLine(s, errand)
  if doIt then return doIt end
  local G = DR.Goto -- #747: an objective that needs a summon item says so (how to use it, or where it comes from)
  local need = type(errand) ~= "table" and G and G.NeedHint and G.NeedHint(s)
  if need then return need end
  local call, how = nil, nil
  if type(errand) ~= "table" then call, how = Hints.Summon(s) end
  if how then
    return { text = how, short = { how == call.gone and call.short or nil }, tips = { title, how, "Source: " .. tostring(call.src) }, kind = "summon", key = "npc:" .. tostring(s.npc) }
  end
  -- hand-written
  for _, tg in ipairs(targets) do
    local h = Hints.Hand(tg)
    if type(h) == "table" and type(h[1]) == "string" and h[1] ~= "" then
      local tips = { title, h[1] }
      if h.src then tips[#tips + 1] = "Source: " .. tostring(h.src) end
      local r = Hints.Learned(tg.key)
      if r and type(r.doors) == "table" and r.doors[1] then
        tips[#tips + 1] = "Learned door: " .. spot(r.doors[1].x, r.doors[1].y)
      end
      return { text = h[1], short = {}, tips = tips, kind = "hand", key = tg.key }
    end
  end
  local ins = type(errand) ~= "table" and Hints.Inside(s)
  if ins then return ins end
  local st = type(s) == "table" and s.type -- #1181: a kill or a dungeon run's quests, inside the instance
  local pl = type(errand) ~= "table" and (st == "COMPLETE" or st == "GRIND" or st == "DUNGEON") and Hints.Place(s)
  if pl then return pl end
  local talk = type(errand) ~= "table" and Hints.Talk(s)
  if talk then return { text = talk, short = shortOf(talk), tips = { title, talk }, kind = "talk", key = "q:" .. tostring(s.q) } end
  -- own words (OwnHintData.lua): a quest step with nothing hand-written
  local own = (type(errand) ~= "table") and Hints.Own(s) or nil
  if own then
    local tg = targets[1]
    return { text = own, short = shortOf(own), tips = { title, own, OWN_TIP }, kind = "own", key = tg and tg.key or ("q:" .. tostring(s.q)) }
  end
  -- a cave: the quest's own (Caves.lua), else a learned subzone that is a cave
  local Caves = DR.Caves
  -- (only where the quest's work is done: a giver of a cave quest stands in town)
  local q
  if type(errand) == "table" then q = tonumber(errand.q)
  elseif type(s) == "table" and (s.type == "COMPLETE" or s.type == "GRIND") then q = tonumber(s.q) end
  if Caves and q and map then
    local info = Caves:ForQuest(Nav, q, s, map, x, y)
    if info and info.key then
      local ent = Nav and Nav.PointDistance and Caves:Entrance(Nav, info.key, map, x, y)
      local text, short = caveText(info.name, ent, x, y)
      local more = ent and ("Entrance at " .. spot(ent.x, ent.y)) or LEARN_TIP
      return { text = text, short = { short }, tips = { title, text, more }, kind = "cave", key = "cave:" .. info.key }
    end
  end
  -- learned in play (with its generated line), else generated: the first target that has either
  for _, tg in ipairs(targets) do
    local r, g = Hints.Learned(tg.key), Hints.Gen(tg)
    if r then
      local sub = type(r.sub) == "string" and r.sub ~= "" and r.sub or nil
      if Caves and sub and Caves.IsCaveName(sub) then
        local ent = Nav and Nav.PointDistance and map and Caves:Entrance(Nav, Caves.Key(sub), map, x, y)
        local text, short = caveText(sub, ent, x, y)
        return { text = text, short = { short }, tips = { title, text, "Learned in play" }, kind = "cave", key = tg.key }
      end
      local ind, out = tonumber(r.ind) or 0, tonumber(r.out) or 0
      local door = type(r.doors) == "table" and r.doors[1] or nil
      local text, short
      if g then
        local bld = ind > out and Hints.BuildingName(sub)
        text = bld and inBuilding(g, bld) or withLearned(g, ind > out)
        short = shortOf(text)
      elseif ind > out then
        short = { "Indoors" .. (sub and (" at " .. sub) or "") }
        text = short[1] .. (door and (DOT .. "door " .. spot(door.x, door.y)) or "")
      end
      -- (new #132: learned outdoors says nothing, outdoors being the default: the next target or gen line speaks)
      if text then
        local tips = { title, text, format("Learned in play: indoors %d, outdoors %d", ind, out) }
        if g and door then tips[#tips + 1] = "Learned door: " .. spot(door.x, door.y) end
        if g then tips[#tips + 1] = GEN_TIP end
        return { text = text, short = short, tips = tips, kind = "learned", key = tg.key }
      end
    end
    if g then
      return { text = g, short = shortOf(g), tips = { title, g, GEN_TIP }, kind = "gen", key = tg.key }
    end
  end
  return nil
end

-- Talking to an NPC, looting an object and the current objective's progress keep, per target key ("npc:1267", "obj:270",
-- "q:384:2"), your subzone, IsIndoors() counts, the spot and the door. Account-wide, so the next character gets it.
local lastLearn = {}

local function indoors()
  if not IsIndoors then return nil end
  local ok, v = pcall(IsIndoors)
  if not ok then return nil end
  v = DR.Plain(v)
  if v == nil then return nil end
  return v and true or false
end

local function dist(a, b)
  local Nav = DR.Nav
  if not (Nav and Nav.PointDistance and a and b and a.map == b.map) then return nil end
  return Nav.PointDistance(a, b)
end

-- Once a second: the last outdoor spot, and the door when you step indoors.
function Hints:Tick()
  local ind = indoors()
  local map, x, y = DR.Pos()
  if ind == nil or not (map and x and y) then return end
  local now = GetTime()
  if not ind then
    self.lastOut = { map = map, x = x, y = y, t = now }
  elseif self.wasIndoors == false and self.lastOut then
    self.door = { map = self.lastOut.map, x = self.lastOut.x, y = self.lastOut.y, t = now }
  end
  self.wasIndoors = ind
end

-- Keep what you see at target key now: subzone, indoors, the spot and the door (the last outdoor spot before stepping in,
-- merged within DOOR_MERGE_YD, up to MAX_DOORS). DingRushDB.hints = { [key] = { sub, zone, map, x, y, ind, out, doors, last } }.
function Hints.Learn(key, force)
  if type(key) ~= "string" then return false end
  local now = GetTime()
  if not force and lastLearn[key] and now - lastLearn[key] < K.LEARN_AGAIN then return false end
  local ind = indoors()
  local map, x, y = DR.Pos()
  local d = db(true)
  if ind == nil or not (d and map and x and y) then return false end
  lastLearn[key] = now
  local sub = GetSubZoneText and DR.Plain(GetSubZoneText())
  local zone = GetRealZoneText and DR.Plain(GetRealZoneText())
  local r = d[key]
  if type(r) ~= "table" then r = { ind = 0, out = 0 }; d[key] = r end
  if type(sub) == "string" and sub ~= "" and sub ~= zone then r.sub = sub end
  if type(zone) == "string" and zone ~= "" then r.zone = zone end
  r.map, r.x, r.y = map, floor(x * 10 + 0.5) / 10, floor(y * 10 + 0.5) / 10
  if ind then r.ind = (tonumber(r.ind) or 0) + 1 else r.out = (tonumber(r.out) or 0) + 1 end
  local door = Hints.door
  if ind and door and now - door.t <= K.DOOR_RECENT then
    local dd = dist(door, { map = map, x = x, y = y })
    if dd and dd <= K.DOOR_NEAR_YD then
      if type(r.doors) ~= "table" then r.doors = {} end
      local merged = false
      for _, p in ipairs(r.doors) do
        local pd = dist(p, door)
        if pd and pd <= K.DOOR_MERGE_YD then p.n = (p.n or 1) + 1; merged = true; break end
      end
      if not merged and #r.doors < K.MAX_DOORS then
        r.doors[#r.doors + 1] = { map = door.map, x = floor(door.x * 10 + 0.5) / 10, y = floor(door.y * 10 + 0.5) / 10, n = 1 }
      end
      table.sort(r.doors, function(a, b) return (a.n or 1) > (b.n or 1) end)
    end
  end
  r.last = type(time) == "function" and time() or now
  if DR.CapKeyed then DR.CapKeyed(d, MAX_KEYS, "last") end
  return true
end

-- The NPC or object you are talking to: "npc:1267" / "obj:270" (nil for a player or nothing).
function Hints.UnitKey(unit)
  local guid = UnitGUID and DR.Plain(UnitGUID(unit or "npc"))
  if type(guid) ~= "string" then return nil end
  local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
  if kind == "Creature" or kind == "Vehicle" then return "npc:" .. id end
  if kind == "GameObject" then return "obj:" .. id end
  return nil
end

local function learnUnit()
  local key = Hints.UnitKey("questnpc") or Hints.UnitKey("npc")
  if key then Hints.Learn(key) end
end
for _, ev in ipairs({ "GOSSIP_SHOW", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE",
  "MERCHANT_SHOW", "TRAINER_SHOW", "TAXIMAP_OPENED", "BANKFRAME_OPENED" }) do
  DR:On(ev, DR.Safe("hints " .. ev, learnUnit))
end

-- A looted object (a chest, a crate, a barrel): the Recorder knows the loot's source.
DR:On("LOOT_OPENED", DR.Safe("hints loot", function()
  if not DR.LootSource then return end
  local id, kind = DR:LootSource()
  if kind == "obj" and id then Hints.Learn("obj:" .. id) end
end))

-- The current objective moved on: you are where it is done.
local progress = {}
function Hints:CheckProgress()
  local Nav = DR.Nav
  local s = Nav and Nav.Current and Nav:Current()
  if not (type(s) == "table" and (s.type == "COMPLETE" or s.type == "GRIND") and s.q) then return end
  if not (C_QuestLog and C_QuestLog.GetQuestObjectives) then return end
  local ok, objs = pcall(DR.LogObjectives, s.q)
  if not (ok and type(objs) == "table") then return end
  local sum = 0
  for _, o in ipairs(objs) do sum = sum + (tonumber(type(o) == "table" and DR.Plain(o.numFulfilled)) or 0) end
  local prev = progress[s.q]
  progress[s.q] = sum
  if prev and sum > prev then
    for _, i in ipairs(type(s.obj) == "table" and s.obj or {}) do Hints.Learn(format("q:%d:%d", s.q, i)) end
    Hints.Learn(format("q:%d", s.q))
  end
end
DR:On("QUEST_LOG_UPDATE", DR.Safe("hints progress", function() Hints:CheckProgress() end))

DR:On("PLAYER_LOGIN", DR.Safe("hints ticker", function()
  if Hints.ticker or not (C_Timer and C_Timer.NewTicker) then return end
  Hints.ticker = C_Timer.NewTicker(1, DR.Safe("hints tick", function() Hints:Tick() end))
end))
