-- What a quest item is for (#1340): the rows under the "Quest item" line of its tooltip: each quest's state, area, who
-- gives or takes it and where, and whether the item is safe to delete. Filled by an index of every quest's items.
local _, DR = ...
local QI = {}
DR.QuestInfo = QI

local format, type, tonumber, pairs, ipairs, pcall = string.format, type, tonumber, pairs, ipairs, pcall
local concat, tsort, tinsert, floor = table.concat, table.sort, table.insert, math.floor

-- SLICE_MS: the index build's share of a frame; SHOWN: quests with their own rows; NAMED: quests on the first line; HOPS: links followed
local K = { SLICE_MS = 2, SLICE_N = 200, SHOWN = 2, NAMED = 3, HOPS = 4 }
QI.K = K
local KEEP, SAFE, UNSURE = { 1, 0.6, 0.2 }, { 0.25, 0.9, 0.4 }, { 0.8, 0.8, 0.8 }
QI.KEEP, QI.SAFE, QI.UNSURE = KEEP, SAFE, UNSURE

-- Look-alikes no quest takes: item -> the quest, the right item and the object both come from (objects 176150, 176151).
local DECOY = { [15696] = { q = 5154, right = "Annals of Darrowshire", from = "Musty Tome" } }

local function qget(q, field)
  local Q = DR.Data.Quests()
  if not (Q and type(Q.Get) == "function") then return nil end
  local ok, v = pcall(Q.Get, q, field)
  if ok then return v end
  return nil
end

---------------------------------------------------------------------------
-- The index: item -> {[quest] = "start" (begins it) | "given" (handed over at the accept) | "need"}
---------------------------------------------------------------------------
local index = {}

local function put(by, id, q, kind)
  id = tonumber(type(id) == "table" and id[1] or id)
  if not id or id <= 0 then return end
  local t = by[id]
  if not t then t = {}; by[id] = t end
  if kind ~= "need" or not t[q] then t[q] = kind end
end
local function each(by, list, q, kind)
  for _, x in pairs(type(list) == "table" and list or {}) do put(by, x, q, kind) end
end

local function indexQuest(by, q)
  local objs, starts = qget(q, "objectives"), qget(q, "startedBy")
  each(by, type(objs) == "table" and objs[3], q, "need")
  each(by, qget(q, "requiredSourceItems"), q, "need")
  put(by, qget(q, "sourceItemId"), q, "given")
  each(by, type(starts) == "table" and starts[3], q, "start")
end

local function step(s, whole)
  local clock = not whole and debugprofilestop
  local t0, n = clock and clock() or 0, 0
  while s.k < #s.ids do
    s.k, n = s.k + 1, n + 1
    indexQuest(s.by, s.ids[s.k])
    if not whole and (n >= K.SLICE_N or (clock and clock() - t0 >= K.SLICE_MS)) then break end
  end
  if s.k >= #s.ids then
    s.done = true
    QI.Forget()
  elseif C_Timer and C_Timer.After then
    C_Timer.After(0, DR.Safe("quest item index", function() if s == index then step(s) end end))
  end
end

-- Starts the index build, or again when the quest data changed; whole = in one go. True when the index is complete.
function QI.Start(whole)
  local Q = DR.Data.Quests()
  if not (Q and type(Q.GetAllIds) == "function") then return false end
  if index.db ~= Q or index.gen ~= DR.Data.gen then
    local ok, ids = pcall(Q.GetAllIds)
    if not (ok and type(ids) == "table") then return false end
    index = { db = Q, gen = DR.Data.gen, ids = ids, k = 0, by = {} }
    step(index, whole)
  end
  return index.done == true
end

---------------------------------------------------------------------------
-- One quest
---------------------------------------------------------------------------
local OPEN = { turnin = 1, ["do"] = 2, accept = 3, chain = 4, later = 5 }
local STATE = { turnin = "ready to hand in", ["do"] = "in your log", accept = "not taken yet", done = "done",
  closed = "closed by another quest", other = "not for your race or class" }

local function flagged(q)
  local f = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted
  local ok, v = pcall(f or type, q)
  return f ~= nil and ok and v == true
end

local function stateOf(q, f)
  local N, D, titles = DR.Nav, DR.Dungeon, DR.Marks.logTitles
  if titles and titles[q] then
    local ok, done = pcall(function() return N and N.ObjectivesDone and N.ObjectivesDone(q) end)
    return ok and done and "turnin" or "do"
  end
  local again = (tonumber(qget(q, "specialFlags")) or 0) % 2 == 1 -- repeatable: never over
  if flagged(q) and not again then return "done" end
  if f and not f.mine then return "other" end
  local excl = qget(q, "exclusiveTo")
  for _, x in pairs(not again and type(excl) == "table" and excl or {}) do
    if flagged(tonumber(x)) then return "closed" end
  end
  local st, why = D.QuestState(q, f)
  if st == "done" then st = "accept" end
  return st, why
end

local function areaName(q)
  local area = tonumber(qget(q, "zoneOrSort"))
  local f = C_Map and C_Map.GetAreaInfo
  if not (f and area and area > 0) then return nil end
  local ok, n = pcall(f, area)
  return ok and type(n) == "string" and n ~= "" and n or nil
end

-- "Chromie, Western Plaguelands 39, 67"; an indoor spot names its dungeon. Second value: the zone alone.
local function placeOf(who, spot)
  local zone, at
  if type(spot) == "table" and spot.map then
    zone = spot.inside or DR.ZoneName(spot.map)
    at = zone
    if not spot.inside and tonumber(spot.x) and tonumber(spot.y) then
      at = format("%s %d, %d", zone, floor(spot.x + 0.5), floor(spot.y + 0.5))
    end
  end
  return who and at and (who .. ", " .. at) or who or at, zone
end

local function giver(q, f) return placeOf(f and f.giver, DR.Nav.QuestieStart(q)) end
local function taker(q, f) return placeOf(f and f.taker, DR.Nav.QuestieTurnin(q)) end

local function describe(q, kind)
  local D = DR.Dungeon
  local f = D.QuestFacts(q)
  local titles = DR.Marks.logTitles
  local st, why = stateOf(q, f)
  local e = { q = q, kind = kind, st = st, open = OPEN[st], rows = {},
    name = titles and titles[q] or f and f.name or DR.Marks.QuestTitle(q) }
  local rows, place, zone = e.rows, nil, nil
  local text = STATE[st] or (st == "later" and why) or "not taken yet"
  if st == "chain" then text = "other quests come first" end
  rows[1] = { "Status", text }
  if not e.open then return e end
  local label
  if st == "turnin" then
    label, place, zone = "Hand in to", taker(q, f)
  elseif st ~= "do" then
    label, place, zone = "Take it from", giver(q, f)
  end
  local area = areaName(q) or zone
  if area then rows[#rows + 1] = { "Area", area } end
  local first = st == "chain" and D.OpenChain(q, f, {}, { [q] = true }, 0)
  first = first and first[#first]
  if first then
    local ff = D.QuestFacts(first.q)
    local logged = first.state == "do" or first.state == "turnin"
    rows[#rows + 1] = { logged and "Finish first" or "Start with", first.name }
    label = first.state == "turnin" and "Hand in to" or "Take it from"
    place = first.state == "turnin" and taker(first.q, ff) or not logged and giver(first.q, ff) or nil
  end
  if place then rows[#rows + 1] = { label, place } end
  return e
end

---------------------------------------------------------------------------
-- The item
---------------------------------------------------------------------------

-- A done quest's item with a use, a slot to wear it in or another item class may serve elsewhere (a summoning mallet).
local function otherUse(id)
  local C = C_Item or {}
  local spell, instant = C.GetItemSpell or GetItemSpell, C.GetItemInfoInstant or GetItemInfoInstant
  local okS, s = pcall(spell or type, id)
  if spell and okS and s then return true end
  if not instant then return true end
  local ok, _, _, _, slot, _, class = pcall(instant, id)
  return not ok or class ~= 12 or (type(slot) == "string" and slot ~= "" and slot ~= "INVTYPE_NON_EQUIP_IGNORE")
end

local function dbGet(db, id, field)
  local D = DR.Data.DB(db)
  local ok, v = pcall(D and D.Get or type, id, field)
  if D and ok then return v end
  return nil
end
local function itemName(id)
  local f = C_Item and C_Item.GetItemNameByID
  local ok, n = pcall(f or type, id)
  if f and ok and type(n) == "string" and n ~= "" then return n end
  n = dbGet("ItemDB", id, "name")
  return type(n) == "string" and n or nil
end

-- The quests of item id: {[quest] = kind}, and of what it leads to (DR.QuestItemLinks): via[quest] = the first such item.
local function questsOf(id)
  local L = DR.QuestItemLinks or {}
  local out, via, seen, now = {}, {}, { [id] = true }, { { id } }
  for hop = 0, K.HOPS do
    local nxt = {}
    for _, at in ipairs(now) do
      local item, first = at[1], at[2]
      local link = L[item] or {}
      for q, kind in pairs(index.by[item] or {}) do
        if not out[q] and (hop == 0 or kind ~= "given") then out[q], via[q] = kind, first end
      end
      for _, q in ipairs(link.need or {}) do
        if not out[q] then out[q], via[q] = "need", first end
      end
      for _, to in ipairs(link.to or {}) do
        if not seen[to] then seen[to] = true; nxt[#nxt + 1] = { to, first or to } end
      end
    end
    now = nxt
  end
  return out, via
end

-- The first quest that gives the item (a reward), by name.
local function gaveIt(id)
  local link = (DR.QuestItemLinks or {})[id]
  local rewards = dbGet("ItemDB", id, "questRewards")
  local q = link and link.from and link.from[1] or type(rewards) == "table" and tonumber(rewards[1])
  return q and DR.Marks.QuestTitle(q) or nil
end

-- Where an item no quest is known for comes from: "Musty Tome", "Scourge Champion and 3 more".
local SOURCES = { { "npcDrops", "NpcDB" }, { "objectDrops", "ObjectDB" }, { "vendors", "NpcDB" }, { "itemDrops", "ItemDB" } }
local function comesFrom(id)
  for _, s in ipairs(SOURCES) do
    local list = dbGet("ItemDB", id, s[1])
    local n = type(list) == "table" and #list or 0
    local name = n > 0 and dbGet(s[2], tonumber(list[1]), "name")
    if type(name) == "string" then return n > 1 and format("%s and %d more", name, n - 1) or name end
  end
  return nil
end

local function verdict(id, list, keep)
  local again, why
  for _, e in ipairs(list) do
    if e.open then
      local logged = e.st == "do" or e.st == "turnin"
      if logged and not e.via then return "Keep it: " .. e.name .. " is in your log.", KEEP end
      if e.kind == "given" then again = again or e else keep = keep or e end
    else
      why = why or e
    end
  end
  if keep then
    local name = type(keep) == "table" and keep.name
    if name and keep.via then return format("Keep it: it leads to %s, for %s.", keep.via, name), KEEP end
    return name and format(keep.kind == "start" and "Keep it: it starts %s." or "Keep it: %s needs it.", name)
      or "Keep it: a quest needs it.", KEEP
  end
  if otherUse(id) then return "No open quest needs it, but it may have another use.", UNSURE end
  if again then return "Safe to delete: you get it again with the quest.", SAFE end
  if #list > 1 then return "Safe to delete: no quest left for it.", SAFE end
  return "Safe to delete: its quest is " .. STATE[why.st] .. ".", SAFE
end

local function build(id, entry)
  local ready = QI.Start()
  local decoy = DECOY[id]
  local quests, via = {}, {}
  if ready then quests, via = questsOf(id) end
  for q, kind in pairs(entry.ids or {}) do quests[q], via[q] = quests[q] or kind, nil end
  if decoy then quests = { [decoy.q] = "need" } end
  local list = {}
  for q, kind in pairs(quests) do
    local e = describe(q, kind)
    e.via = via[q] and itemName(via[q])
    if e.via and e.open then tinsert(e.rows, 1, { "Leads to", e.via }) end
    list[#list + 1] = e
  end
  tsort(list, function(a, b)
    if (a.open or 9) ~= (b.open or 9) then return (a.open or 9) < (b.open or 9) end
    return a.q < b.q
  end)
  local out = { lines = {}, ready = ready or decoy ~= nil }
  local names = {}
  for i = 1, #list <= K.NAMED and #list or K.NAMED do names[i] = list[i].name end
  local more = #list - #names
  if decoy then out.title = "Quest item: the wrong one for " .. list[1].name
  elseif #entry.quests == 0 and #names > 0 then
    out.title = "Quest item: " .. concat(names, ", ") .. (more > 0 and format(" and %d more", more) or "")
  end
  for i = 1, #list < K.SHOWN and #list or K.SHOWN do
    local e = list[i]
    if i == 1 or e.open then
      if i > 1 or (#list > 1 and list[2].open) then out.lines[#out.lines + 1] = { head = e.name } end
      for _, r in ipairs(e.rows) do out.lines[#out.lines + 1] = r end
    end
  end
  if decoy then
    out.verdict, out.color = format("Safe to delete: no quest takes it. The right one from a %s is %s.", decoy.from, decoy.right), SAFE
  elseif #list > 0 and (ready or list[1].open) then
    out.verdict, out.color = verdict(id, list, entry.mat)
  elseif entry.mat then
    out.verdict, out.color = "Keep it: a quest needs it.", KEEP
  elseif ready then
    local gave, from = gaveIt(id), comesFrom(id)
    out.lines = { gave and { "You got it from", gave } or from and { "Comes from", from } or nil }
    out.verdict = gave and "No quest asks for it, but it may have a use of its own."
      or "No quest known for it, so it can't be called safe to delete."
    out.color = UNSURE
  elseif not DR.Data.Quests() then
    out.verdict, out.color = "No quest data loaded.", UNSURE
  else
    out.verdict, out.color = "Still looking up its quests.", UNSURE
  end
  return out
end

local cache = {}
function QI.Forget() cache = {} end

-- {title (nil: the mark's own text), lines (DR.Tip.Lines), verdict, color} for item id and its Marks entry.
function QI.For(id, entry)
  local now = DR.Data.Quests()
  local c = cache[id]
  if c and c.entry == entry and c.db == now and c.gen == DR.Data.gen then return c end
  c = build(id, entry)
  c.entry, c.db, c.gen = entry, now, DR.Data.gen
  if c.ready and DR.Data.ZonesReady() then cache[id] = c end
  return c
end

function QI.AddTo(tt, id, entry)
  local c = QI.For(id, entry)
  DR.Tip.Lines(tt, c.lines)
  DR.Tip.Line(tt, c.verdict, c.color)
end
