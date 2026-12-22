-- /dr goto, part 3 (#747): a summon item a quest's objective needs (the Mallet of Zul'Farrak for Gahz'rilla) and the
-- steps that make it, put in front of the objective as the quests before it are. Dungeon mode shows the same need.
local _, DR = ...
local Nav, Goto = DR.Nav, DR.Goto
local format, tonumber, tostring, type, ipairs = string.format, tonumber, tostring, type, ipairs
local itemCount = Nav._.itemCount

local HUNT_YD, SPOT_YD, MAX_DEPTH = 60, 20, 4
-- How each item is made (ATT's shape: cost = the item it is made from, else a drop of npc); map = UiMap, our words.
Goto.ITEMS = {
  [9240] = { name = "Mallet of Zul'Farrak", cost = 9241, verb = "Use", npc = 7995, map = 1425, x = 59.0, y = 79.6,
    how = "Use the Sacred Mallet at the altar on top of Jintha'Alor",
    use = "Ring the Gong of Zul'Farrak with the Mallet to summon Gahz'rilla", short = "Ring the gong with the Mallet" },
  [9241] = { name = "Sacred Mallet", verb = "Do", npc = 7996, map = 1425, x = 48.6, y = 68.2,
    how = "Kill Qiaga the Keeper (level 50 elite) for the Sacred Mallet" },
  [4639] = { name = "Enchanted Sea Kelp", verb = "Do", npc = 4363, map = 1445, x = 59.9, y = 10.0,
    how = "Kill Mirefin Oracles on the north shore for an Enchanted Sea Kelp (rare drop)",
    use = "Put the kelp on the Seaworn Altar (60.4, 12.2) to bring up Dagun, an underwater elite shark",
    short = "Kelp on the Seaworn Altar" },
}
-- boss npc -> the item that summons it: a quest whose objective is that boss, or its drop, needs the item
Goto.BOSS_ITEM = {
  [7273] = 9240, -- Gahz'rilla, summoned at the Gong of Zul'Farrak (object 141832)
  [2937] = 4639, -- Dagun the Ravenous, brought up by the kelp on the Seaworn Altar (#790)
}

local function dbGet(db, id, field)
  if not (type(db) == "table" and db.Get and id) then return nil end
  local ok, v = pcall(db.Get, id, field)
  return ok and v or nil
end
local function have(item) return (tonumber(itemCount(item)) or 0) > 0 end

-- The item quest q's objective needs, or nil: a creature objective that is the boss, or an item objective it drops.
-- memo.label[q]: that objective's name (boss or item), to tell its step from the quest's other objectives (#790).
local memo = { q = {}, label = {} }
function Goto.NeedItem(q)
  q = tonumber(q)
  local QDB = DR.Data.Quests()
  if memo.db ~= QDB or memo.idb ~= _G.ItemDB then memo = { db = QDB, idb = _G.ItemDB, q = {}, label = {} } end
  if not q then return nil end
  local m = memo.q[q]
  if m ~= nil then return m or nil end
  local objs, found = dbGet(QDB, q, "objectives"), false
  if type(objs) == "table" then
    for _, e in ipairs(type(objs[1]) == "table" and objs[1] or {}) do
      local it = not found and type(e) == "table" and Goto.BOSS_ITEM[tonumber(e[1])]
      if it then found, memo.label[q] = it, dbGet(_G.NpcDB, tonumber(e[1]), "name") end
    end
    for _, e in ipairs(type(objs[3]) == "table" and objs[3] or {}) do
      local drops = type(e) == "table" and dbGet(_G.ItemDB, tonumber(e[1]), "npcDrops")
      for _, npc in ipairs(type(drops) == "table" and drops or {}) do
        local it = not found and Goto.BOSS_ITEM[tonumber(npc)]
        if it then found, memo.label[q] = it, dbGet(_G.ItemDB, tonumber(e[1]), "name") end
      end
    end
  end
  memo.q[q] = found
  return found or nil
end

-- The steps that make item, first first, without those the bags make needless: RUN defs, each done once one of its
-- get items (what it makes, and what is made from that) is in the bags. Empty when you have it.
function Goto.ItemSteps(item, made, depth)
  local e = Goto.ITEMS[tonumber(item) or 0]
  if not e then return {} end
  local get = { item }
  for _, x in ipairs(made or {}) do get[#get + 1] = x end
  for _, x in ipairs(get) do if have(x) then return {} end end
  local out = {}
  if e.cost and (depth or 0) < MAX_DEPTH then out = Goto.ItemSteps(e.cost, get, (depth or 0) + 1) end
  out[#out + 1] = { type = "RUN", get = get, verb = e.verb, name = e.how, npc = e.npc, map = e.map, x = e.x, y = e.y,
    radius = e.cost and SPOT_YD or HUNT_YD }
  return out
end

local function needOf(item)
  local e = item and Goto.ITEMS[item]
  if not e then return nil end
  return { item = item, name = e.name, use = e.use, short = e.short, have = have(item), steps = Goto.ItemSteps(item) }
end
-- q's item need: {item, name, use, short, have, steps} (steps empty when you have it), or nil when it needs none
function Goto.Need(q) return needOf(Goto.NeedItem(q)) end
function Goto.BossNeed(npc) return needOf(Goto.BOSS_ITEM[tonumber(npc) or 0]) end

-- The need in words, for a hover: "Needs the Mallet of Zul'Farrak:", "1. Kill ... (The Hinterlands 48.6, 68.2)", ...
function Goto.NeedLines(need)
  if type(need) ~= "table" then return {} end
  if need.have then return { format("%s in your bags: %s", need.name, tostring(need.use or "")) } end
  local out = { format("Needs the %s:", need.name) }
  for k, a in ipairs(need.steps) do
    out[#out + 1] = format("%d. %s (%s %.1f, %.1f)", k, tostring(a.name), DR.ZoneName(a.map), a.x, a.y)
  end
  return out
end

-- Does step s (COMPLETE, s.obj = quest log indexes) work on the objective that needs the item? Yes when the step names
-- no objectives, the log can't say, or one of its objective texts has the label (#790: not the Star or Heart steps).
local function stepWants(s)
  local label = type(memo.label[tonumber(s.q)]) == "string" and memo.label[tonumber(s.q)]:lower()
  if not (label and type(s.obj) == "table" and s.obj[1]) then return true end
  local QL = _G.C_QuestLog
  local ok, objs = pcall(function() return QL.GetQuestObjectives(s.q) end)
  if not (ok and type(objs) == "table" and objs[1]) then return true end
  for _, i in ipairs(s.obj) do
    local o = objs[tonumber(i)]
    if type(o) == "table" and type(o.text) == "string" and o.text:lower():find(label, 1, true) then return true end
  end
  return false
end

-- The hint line of quest step s whose objective needs an item: how to use it, or where it comes from; nil otherwise.
function Goto.NeedHint(s)
  if type(s) ~= "table" or s.type ~= "COMPLETE" or not s.q then return nil end
  local need = Goto.Need(s.q)
  if not need or not stepWants(s) then return nil end
  local text = need.have and tostring(need.use) or format("Needs the %s: /dr goto objective %d", need.name, s.q)
  local tips = { { title = "What to do" } }
  for _, l in ipairs(Goto.NeedLines(need)) do tips[#tips + 1] = l end
  return { text = text, short = { need.have and tostring(need.short or need.use) or ("Needs the " .. need.name) },
    tips = tips, kind = "need", key = "need:" .. tostring(s.q) }
end
