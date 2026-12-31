-- Actions (#115): a quest broken into what you do, derived from its step, its objectives (Live's open objectives, each
-- mapped to its sources), ATT's objective places (DR.Place, built with --with-att) and the quest item in your bags:
--     go (when the place is far) -> use / click / deliver / loot / kill -> (the step's own turn-in comes after)
local ADDON, DR = ...
local format, tostring, tonumber, ipairs, type = string.format, tostring, tonumber, ipairs, type
local Actions = {}
DR.Actions = Actions

-- Arrived: Nav:InsideArea's rule (a COMPLETE's radius 80 plus its 30 yd of hysteresis). #261: registered as Actions.
local K = { GO_YD = 80 + 30, SPOT_SEC = 1 }
Actions.K = K
-- the kinds with no hunt waypoint of Live's: the arrow points at their place
local POINT = { use = true, click = true, deliver = true }
local CREDIT = { talk = "talk", deliver = "bring", ["do"] = "do" } -- DR.OpenKind -> the action of a credit that is no kill

local function itemName(id)
  local f = C_Item and C_Item.GetItemNameByID
  local n = f and f(id)
  if not n and GetItemInfo then n = GetItemInfo(id) end
  return type(n) == "string" and n or nil
end
local function itemCount(id)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  if not f then return 0 end
  local ok, n = pcall(f, id)
  return ok and tonumber(n) or 0
end
local function hasSpell(id)
  local f = (C_Item and C_Item.GetItemSpell) or GetItemSpell
  if not f then return false end
  local ok, n = pcall(f, id)
  return ok and n ~= nil
end

local function here()
  local map, x, y = DR.Pos()
  if map and x and y then return { map = map, x = x, y = y } end
  return nil
end

-- {map, x, y, att, guess, step} of objective idx of quest q: the step's planned place unless its placeKind is "exact",
-- else ATT's coordinate of that objective, else (an action with no objective) another objective's (a guess), else the
-- step's place.
local function placeOf(q, idx, step, ref)
  -- the place the router planned (spawn data, a hunt area) wins: ATT only fills a missing place
  if step and DR.U.hasPos(step) and step.placeKind ~= "exact" then
    return { map = step.map, x = step.x, y = step.y, step = true }
  end
  local e = DR.Place and DR.Place.Entry(q) -- ATT's, the hand and the learned places (#740)
  local PD = DR.Nav and DR.Nav.PointDistance
  local function nearest(list)
    local best, bd
    for _, p in ipairs(list or {}) do
      local pt = { map = p[1], x = p[2], y = p[3] }
      local d = (PD and ref and PD(ref, pt)) or 1e9
      if not bd or d < bd then best, bd = pt, d end
    end
    return best
  end
  if type(e) == "table" and type(e.o) == "table" then
    local own = idx and e.o[idx] and nearest(e.o[idx].at)
    if own then own.att = true return own end
    -- another objective's coordinate only for an action with no objective of its own (the use and the deliver)
    if not idx then
      local all = {}
      for _, o in pairs(e.o) do for _, p in ipairs(o.at or {}) do all[#all + 1] = p end end
      local sib = nearest(all)
      if sib then sib.att, sib.guess = true, true return sib end
    end
  end
  if step and DR.U.hasPos(step) then
    return { map = step.map, x = step.x, y = step.y, step = true, guess = step.placeGuess or nil }
  end
  return nil
end

-- new #135: own points of quest q's objectives, {[idx] = {{map, x, y}, ...}} and how many have one: ATT's overlay, else
-- (a quest of creature objectives only, objective i = creature i) Questie's spawns of those NPCs (the credit NPCs of
-- "use the item at four places"). Static data: a found set is kept.
local ownPts, uiOfArea = {}, {}
local function objectivePoints(q)
  local c = ownPts[q]
  if c then return c.pts, c.n end
  local out, n = {}, 0
  local D = DR.Data
  local e = DR.Place and DR.Place.Entry(q)
  for idx, o in pairs(type(e) == "table" and type(e.o) == "table" and e.o or {}) do
    local list = {}
    for _, p in ipairs(type(o) == "table" and type(o.at) == "table" and o.at or {}) do
      if type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) and tonumber(p[3]) then
        list[#list + 1] = { map = p[1], x = p[2], y = p[3] }
      end
    end
    if #list > 0 then out[idx], n = list, n + 1 end
  end
  local QDB, NDB = DR.Data.Quests(), _G.NpcDB
  if n == 0 and QDB and QDB.Get and NDB and NDB.Get and D and D.AreaUi then
    local ok, objs = pcall(QDB.Get, q, "objectives")
    local mobs = ok and type(objs) == "table" and objs[1]
    local pure = type(mobs) == "table" and #mobs >= 2
    for k = 2, 6 do if pure and type(objs[k]) == "table" and next(objs[k]) ~= nil then pure = false end end
    for i, m in ipairs(pure and mobs or {}) do
      local okS, sp = pcall(NDB.Get, type(m) == "table" and tonumber(m[1]) or nil, "spawns")
      local list = {}
      for area, l in pairs(okS and type(sp) == "table" and sp or {}) do
        local ui = D.AreaUi(area, uiOfArea)
        for _, p in ipairs(ui and type(l) == "table" and l or {}) do
          if type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) and p[1] >= 0 then
            list[#list + 1] = { map = ui, x = p[1], y = p[2] }
          end
        end
      end
      if #list > 0 then out[i], n = list, n + 1 end
    end
  end
  if n > 0 then ownPts[q] = { pts = out, n = n } end
  return out, n
end

-- new #135: two or more places to use or click at, each its own objective: each action gets its own point and the
-- open ones are walked nearest-first from ref (greedy over a handful); built with the list, never per frame.
local function walkPoints(q, list, ref)
  local pts, n = objectivePoints(q)
  if n < 2 then return end
  local PD = DR.Nav and DR.Nav.PointDistance
  local function dist(a, b) return (PD and a and PD(a, b)) or 1e9 end
  local slots, walk = {}, {}
  for k, a in ipairs(list) do
    local own = (a.kind == "use" or a.kind == "click") and a.idx and pts[a.idx]
    if own then
      local best, bd
      for _, p in ipairs(own) do
        local d = dist(ref, p)
        if not bd or d < bd then best, bd = p, d end
      end
      a.place = { map = best.map, x = best.x, y = best.y, att = true }
      slots[#slots + 1], walk[#walk + 1] = k, a
    end
  end
  local from, used = ref, {}
  for s = 1, #slots do
    local pick, pd
    for j, a in ipairs(walk) do
      if not used[j] then
        local d = dist(from, a.place)
        if not pd or d < pd then pick, pd = j, d end
      end
    end
    used[pick] = true
    local a = walk[pick]
    a.walk = { left = #walk, total = n >= #walk and n or #walk }
    list[slots[s]], from = a, a.place
  end
end

local function describe(p)
  if not p then return nil end
  local UI, Nav = DR.UI, DR.Nav
  if UI and UI.PlaceName and Nav then
    local ok, name = pcall(UI.PlaceName, Nav, p.map, p.x, p.y, nil)
    if ok then return name end
  end
  return format("%.0f, %.0f", p.x, p.y)
end

local function zoneOf(p)
  return p and DR.ZoneName and DR.ZoneName(p.map) or nil -- (the one zone-name formatter: never "map N")
end

-- Collection quests (Green Hills of Stranglethorn): the parent's objectives are items its child quests give. A collection
-- only when there are two or more children whose objectives are NPC drops and the parent's own items drop nowhere.
local function isCollection(q, kids)
  if #kids < 2 then return false end
  local QDB, IDB = DR.Data.Quests(), _G.ItemDB
  if not (QDB and IDB and IDB.Get) then return false end
  local function items(quest)
    local ok, objs = pcall(QDB.Get, quest, "objectives")
    local slot = ok and type(objs) == "table" and objs[3]
    local out = {}
    for _, e in ipairs(type(slot) == "table" and slot or {}) do
      local id = type(e) == "table" and tonumber(e[1])
      if id then out[#out + 1] = id end
    end
    return out
  end
  local function drops(id)
    local ok, d = pcall(IDB.Get, id, "npcDrops")
    return ok and type(d) == "table" and next(d) ~= nil
  end
  local mine = items(q)
  if #mine == 0 then return false end
  for _, id in ipairs(mine) do if drops(id) then return false end end
  for _, c in ipairs(kids) do
    local its = items(c)
    if #its == 0 then return false end
    for _, id in ipairs(its) do if not drops(id) then return false end end
  end
  return true
end

-- The child quests of q: Questie's `childQuests`, else the ids right after q whose parentQuest is q (the data lays them
-- out so).
function Actions.Children(q)
  local QDB = DR.Data.Quests()
  if not (QDB and QDB.Get) then return nil end
  local out = {}
  local ok, kids = pcall(QDB.Get, q, "childQuests")
  if ok and type(kids) == "table" and #kids > 0 then
    for _, c in ipairs(kids) do if tonumber(c) then out[#out + 1] = tonumber(c) end end
  else
    for c = q + 1, q + 8 do
      local ok2, par = pcall(QDB.Get, c, "parentQuest")
      if ok2 and tonumber(par) == q then out[#out + 1] = c end
    end
  end
  return #out > 0 and out or nil
end

local function npcName(id)
  local ND = _G.NpcDB
  local ok, n = pcall(function() return ND and ND.Get and ND.Get(id, "name") end)
  return ok and type(n) == "string" and n or nil
end

local function pagesOf(c)
  local QDB, IDB = DR.Data.Quests(), _G.ItemDB
  local ok, objs = pcall(QDB.Get, c, "objectives")
  local pages = {}
  local slot = ok and type(objs) == "table" and objs[3]
  for _, e in ipairs(type(slot) == "table" and slot or {}) do
    local id = type(e) == "table" and tonumber(e[1])
    if id then
      local nm = IDB and IDB.Get and select(2, pcall(IDB.Get, id, "name"))
      pages[#pages + 1] = { id = id, name = type(nm) == "string" and (nm:gsub("^.*%s%-%s", "")) or ("item " .. id) }
    end
  end
  return pages
end

local function collection(q, kids)
  local list = {}
  local Nav, QDB = DR.Nav, DR.Data.Quests()
  for _, c in ipairs(kids) do
    if not (Nav and Nav.TurnedIn and Nav.TurnedIn(c)) then
      local ok, nm = pcall(QDB.Get, c, "name")
      nm = ok and type(nm) == "string" and nm or ("quest " .. c)
      local pages = pagesOf(c)
      local have, missing = 0, {}
      for _, pg in ipairs(pages) do
        if itemCount(pg.id) > 0 then have = have + 1 else missing[#missing + 1] = pg.name end
      end
      local t = Nav and Nav.QuestieTurnin and Nav.QuestieTurnin(c)
      local p = t and { map = t.map, x = t.x, y = t.y } or nil
      local a = { q = q, child = c, label = nm, have = have, need = #pages, place = p }
      if #pages > 0 and have >= #pages then
        local at = p and describe(p) or "the quest giver"
        a.kind, a.verb = "deliver", "Hand in"
        a.text = format("Hand the pages of %s to %s", nm, (t and t.npc and npcName(t.npc)) or at)
        a.where, a.title = at, format("%s: hand in %s", at, nm)
      else
        local zone = zoneOf(p) or "the zone"
        a.kind, a.verb = "collect", "Collect"
        a.text = format("%s: %d of %d pages (missing %s). They drop from any humanoid in %s: keep killing on your way",
          nm, have, #pages, table.concat(missing, ", "), zone)
        a.where, a.title = "any humanoid in " .. zone, a.text
        a.place = nil -- a drop from any humanoid has no place: no arrow
      end
      list[#list + 1] = a
    end
  end
  return list
end

-- A quest's list is memoised while the quest log, the bags, the map and the step stay as they were; nothing here is
-- stored in the plan or runs per frame.
local memo = {}
local function stamp(q)
  local G = DR.Gen or {}
  local map = DR.Pos()
  return format("%s:%s:%s:%s", tostring(G.quest), tostring(G.bag), tostring(map), tostring(q))
end

-- #740: an item not cached yet answers GetItemSpell with nil: it is asked for, and its quest's list is built again
-- when it comes (GET_ITEM_INFO_RECEIVED).
local waiting = {}
local function namesUse(q, id, QDB)
  local nm = itemName(id)
  local t = nm and QDB and QDB.Get and select(2, pcall(QDB.Get, q, "objectivesText"))
  if type(t) == "string" then t = { t } end
  if type(t) ~= "table" then return false end
  nm = nm:lower()
  for _, line in ipairs(t) do
    local l = type(line) == "string" and line:lower() or ""
    for _, w in ipairs({ "use ", "use the ", "use your ", "use a ", "use an " }) do
      if l:find(w .. nm, 1, true) then return true end
    end
  end
  return false
end
local function usable(q, id, QDB)
  if hasSpell(id) or namesUse(q, id, QDB) then return true end
  local CI = C_Item
  if CI and CI.IsItemDataCachedByID and CI.RequestLoadItemDataByID and not CI.IsItemDataCachedByID(id) then
    waiting[id] = q
    pcall(CI.RequestLoadItemDataByID, id)
  end
  return false
end

Actions.Usable = function(q, id) return usable(q, id, DR.Data.Quests()) end -- (#1344)

-- Quest q's sourceItemId, then its requiredSourceItems: {id, ...}, in your bags or not.
function Actions.SourceItems(q)
  local QDB = DR.Data.Quests()
  local ids = {}
  if not (QDB and QDB.Get) then return ids end
  local _, src = pcall(QDB.Get, q, "sourceItemId")
  if tonumber(src) and tonumber(src) > 0 then ids[1] = tonumber(src) end
  local _, req = pcall(QDB.Get, q, "requiredSourceItems")
  if type(req) == "table" then
    for _, v in ipairs(req) do if tonumber(v) and tonumber(v) > 0 then ids[#ids + 1] = tonumber(v) end end
  end
  return ids
end

-- #1295: the item the client's quest log shows a Use button for, for a quest whose item no database names. -> id or nil
local function logItem(q)
  local QL = C_QuestLog
  local special = GetQuestLogSpecialItemInfo or (QL and QL.GetQuestLogSpecialItemInfo)
  local idx = special and QL and QL.GetLogIndexForQuestID and QL.GetLogIndexForQuestID(q)
  if not idx then return nil end
  local ok, link = pcall(special, idx)
  link = ok and DR.Plain(link) or nil
  return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
end

-- #1326: is something use item id takes (DR.UseTakes: the Mystic Crystal's Fetid Skull) not in your bags?
function Actions.Lacks(id)
  local t = DR.UseTakes and DR.UseTakes[id]
  for i = 1, t and #t or 0, 2 do
    if itemCount(t[i]) < t[i + 1] then return true end
  end
  return false
end

-- The quest item of quest q to use, in your bags: its sourceItemId, else one of its requiredSourceItems, with a Use
-- spell or named by the quest's text ("Use the Tallstrider Call", #740), else the quest log's own; never one that
-- lacks what it takes (#1326). -> item id or nil
local doneObjItems = {}
function Actions.UseItem(q)
  local QDB = DR.Data.Quests()
  if not (QDB and QDB.Get) then return nil end
  for _, id in ipairs(Actions.SourceItems(q)) do
    if itemCount(id) > 0 and usable(q, id, QDB) and not Actions.Lacks(id) then return id end
  end
  local own = logItem(q)
  if own and itemCount(own) > 0 and not Actions.Lacks(own) then return own end
  -- #842: a finished objective item with a Use spell (Shay's Bell) is the use item while another objective is open
  local open = DR.Live and DR.Live.logOpen and DR.Live.logOpen[q]
  local QL = C_QuestLog
  if open and #open > 0 and QL and QL.GetQuestObjectives then
    local c = doneObjItems[q]
    local gq = (DR.Gen or {}).quest
    if not (c and gq and c.quest == gq and c.n == #open) then -- one objectives read per scan, not per tick (#179)
      c = { quest = gq, n = #open }
      doneObjItems[q] = c
      local ok, objs = pcall(QL.GetQuestObjectives, q)
      for _, o in ipairs(ok and type(objs) == "table" and objs or {}) do
        local id = o.type == "item" and (o.finished or (tonumber(o.numFulfilled) or 0) >= (tonumber(o.numRequired) or 1))
          and tonumber(o.objectID)
        if id then c[#c + 1] = id end
      end
    end
    for _, id in ipairs(c) do
      if itemCount(id) > 0 and hasSpell(id) and not Actions.Lacks(id) then return id end
    end
  end
  return nil
end

DR:On("GET_ITEM_INFO_RECEIVED", function(_, id)
  id = tonumber(id)
  local q = id and waiting[id]
  if not q then return end
  waiting[id], memo[q] = nil, nil
end)

-- A use action's words with its place's name at. -> the item's name
local function useWords(a, at)
  local nm = itemName(a.item) or "the quest item"
  a.verb, a.text = "Use", format("Use %s%s", nm, at and (" at " .. at) or "")
  a.title = format("%s: use %s", (a.place and zoneOf(a.place) and at) or "Use", nm)
  return nm
end

-- #1347: the use actions' places follow you to the item's nearest use spot on your map, looked up once per K.SPOT_SEC;
-- a planned "exact" place and walkPoints' own places stay.
local function followSpots(list, step)
  if step.placeKind == "exact" and DR.U.hasPos(step) then return end
  local now = GetTime()
  for _, a in ipairs(list) do
    if a.kind == "use" and a.item and not a.walk and now - (a.spotAt or -K.SPOT_SEC) >= K.SPOT_SEC then
      a.spotAt = now
      local map, x, y = Actions.NearSpot(a.q, a.item)
      local p = a.place
      if map and not (p and p.spot and p.map == map and p.x == x and p.y == y) then
        a.place = { map = map, x = x, y = y, spot = true }
        local at = describe(a.place)
        useWords(a, at)
        a.where, a.guess = at or "place not known", nil
      end
    end
  end
end

-- The actions of quest q, in the log or not: one per open objective (Live's order), the quest item's use first when no
-- objective takes it. step (optional): its route step, for a place the data lacks. Whether one is done: Actions.Done.
function Actions.ForQuest(q, step)
  q = tonumber(q)
  if not q then return {} end
  local key = stamp(q)
  local m = memo[q]
  local liveOpen = DR.Live and DR.Live.logOpen and DR.Live.logOpen[q] or false -- the scan this list is built from
  if m and m.key == key and m.step == step and m.open == liveOpen then return m.list end
  local ref = here()
  local list = {}
  local kids = Actions.Children(q)
  if kids and not isCollection(q, kids) then kids = nil end
  if kids then
    list = collection(q, kids)
    memo[q] = { key = key, step = step, list = list, open = liveOpen }
    return list
  end
  local useItem = Actions.UseItem(q)
  local live = DR.Live
  local open = live and live.logOpen and live.logOpen[q] or nil
  local usePlace
  if useItem then usePlace = placeOf(q, nil, step, ref) end
  local usedByObjective = false
  for _, ob in ipairs(open or {}) do
    local o = type(ob.o) == "table" and ob.o or {}
    local t = DR.Plain(o.type)
    local kind = (t == "monster" and "kill") or (t == "object" and "click") or (t == "item" and "loot") or "do"
    if useItem and ob.item == useItem then kind, usedByObjective = "use", true
    elseif useItem and kind == "kill" and not ob.known and not (ob.npcs and #ob.npcs > 0) then
      -- new #132: a quest item with a spell and an objective no mob gives (a place to reach, "Craftsman's Terrace Inn
      -- 0/1"): you use the item there, nothing to kill
      kind, usedByObjective = "use", true
    end
    local npc = type(ob.npcs) == "table" and ob.npcs[1]
    if kind == "kill" then kind = CREDIT[DR.OpenKind(ob)] or kind end -- #839, #1439: a credit that is no kill
    local p = placeOf(q, ob.i, step, ref)
    list[#list + 1] = { q = q, idx = ob.i, kind = kind, label = ob.label, have = ob.have, need = ob.need, place = p,
      item = ob.item or (kind == "use" and useItem or nil), npc = (kind == "talk" or kind == "bring") and npc or nil }
  end
  if useItem and not usedByObjective then
    table.insert(list, 1, { q = q, kind = "use", item = useItem, place = usePlace, label = itemName(useItem) })
  end
  walkPoints(q, list, ref)
  for _, a in ipairs(list) do
    local at = a.place and describe(a.place)
    local what = a.label or ""
    local w = a.walk
    if a.kind == "use" then
      local nm = useWords(a, at)
      -- new #135: a place of several: the objective's label names it ("Darnassus Bank")
      if w then
        w.name, w.thing = a.label or at or "the next place", nm
        a.text = format("Use %s: %d of %d left, next %s", nm, w.left, w.total, w.name)
        a.title = format("%s: use %s", w.name, nm)
      end
    elseif a.kind == "click" then
      a.verb, a.text = "Click", format("Click %s%s", what, at and (" at " .. at) or "")
      a.title = format("%s: click %s", at or "Click", what)
      if w then
        w.name, w.thing = at or "the next place", what
        a.text = format("Click %s: %d of %d left, next %s", what, w.left, w.total, w.name)
      end
    elseif a.kind == "loot" then
      a.verb, a.text = "Loot", format("Loot %s%s", what, at and (" at " .. at) or "")
      a.title = format("%s: loot %s", at or "Loot", what)
    elseif a.kind == "talk" then
      local who = DR.Live and DR.Live.NpcName and DR.Live:NpcName(a.npc) or what
      a.verb, a.text = "Talk", format("Talk to %s%s", tostring(who), at and (" at " .. at) or "")
      a.title = format("%s: talk to %s", at or "Talk", tostring(who))
    elseif a.kind == "bring" then -- #1439: a hand-in filed as kill credit ("Waylaid Crates delivered")
      local who = a.npc and DR.Live and DR.Live.NpcName and DR.Live:NpcName(a.npc)
      a.verb, a.text = "Deliver", (who and ("Deliver to " .. who) or what) .. (at and (" at " .. at) or "")
      a.title = format("%s: %s", at or "Deliver", who and ("deliver to " .. who) or what)
    elseif a.kind == "kill" then
      a.verb, a.text = "Kill", format("Kill %s%s", what, at and (" at " .. at) or "")
      a.title = format("%s: kill %s", at or "Kill", what)
    else
      a.verb, a.text = "Do", what ~= "" and what or "Finish the quest's objective"
      a.title = format("%s: %s", at or "Do", a.text)
    end
    a.where = at or "place not known"
    a.guess = a.place and a.place.guess or nil
  end
  memo[q] = { key = key, step = step, list = list, open = liveOpen }
  return list
end

-- The done-check of an action: the objective finished (have >= need, or gone from Live's open list), the quest item
-- used up, nothing left. Cheap: reads Live's per-generation list.
function Actions.Done(a)
  if type(a) ~= "table" then return true end
  if a.child then return DR.Nav and DR.Nav.TurnedIn and DR.Nav.TurnedIn(a.child) or false end
  local live = DR.Live
  local open = live and live.logOpen and live.logOpen[a.q]
  if a.kind == "use" and a.item and not a.idx then return itemCount(a.item) == 0 end
  if not open then return false end
  for _, ob in ipairs(open) do if ob.i == a.idx then return false end end
  return true
end

-- #740: the log's quests with a use item in your bags, kept per quest log and bag change.
local withUse = { quest = -1, bag = -1, log = false, n = 0 }
local nearRef = {}
local function useQuests()
  local G, log = DR.Gen or {}, DR.Live and DR.Live.logOpen
  if type(log) ~= "table" then return 0 end
  if withUse.quest == G.quest and withUse.bag == G.bag and withUse.log == log then return withUse.n end
  local n = 0
  for q, open in pairs(log) do
    if type(open) == "table" and #open > 0 and Actions.UseItem(q) then n = n + 1; withUse[n] = q end
  end
  for i = #withUse, n + 1, -1 do withUse[i] = nil end
  withUse.quest, withUse.bag, withUse.log, withUse.n = G.quest, G.bag, log, n
  return n
end

Actions.UseQuests = useQuests -- -> how many log quests have a use item in your bags
function Actions.UseQuestAt(i) return withUse[i] end -- #883: quest i of UseQuests' list

-- The quest of a COMPLETE step (its actions are built with the step), else nil.
function Actions.NowQuest(step)
  return type(step) == "table" and step.type == "COMPLETE" and step.q or nil
end

-- #1326: the use action of a log quest whose item needs no place and has all it takes in your bags, kept per quest
-- log and bag change. -> a or nil
local ready = { a = false }
local function readyUse(n)
  for i = 1, n do
    local q = withUse[i]
    local ids = Actions.SourceItems(q)
    ids[#ids + 1] = Actions.UseItem(q)
    for _, id in ipairs(ids) do
      local t = DR.UseTakes and DR.UseTakes[id]
      if t and not t.at and itemCount(id) > 0 and not Actions.Lacks(id) then
        if ready.a and ready.a.q == q and ready.a.item == id then return ready.a end -- the same table: no redraw
        local nm = itemName(id)
        return { q = q, kind = "use", item = id, label = nm, verb = "Use", text = "Use " .. (nm or "the quest item"),
          where = "place not known" }
      end
    end
  end
  return false
end
function Actions.ReadyUse()
  local n = useQuests()
  if n == 0 then return nil end
  if ready.quest ~= withUse.quest or ready.bag ~= withUse.bag or ready.log ~= withUse.log then
    ready.a = readyUse(n)
    ready.quest, ready.bag, ready.log = withUse.quest, withUse.bag, withUse.log
  end
  return ready.a or nil
end

-- #1295: yards from (map, x, y) to the nearest NPC or object use action a's item is for: its open kill or object
-- objectives' spawns and an item objective's objects (#1326: the tubers a gopher digs up; its mobs are DropUse's),
-- 0 when one of the NPCs is your target. nil: none known here.
local entries = {}
local function targetNpc()
  if not (UnitExists and UnitGUID and UnitExists("target")) then return nil end
  local g = DR.Plain(UnitGUID("target"))
  local kind, id = (type(g) == "string" and g or ""):match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
  return (kind == "Creature" or kind == "Vehicle") and tonumber(id) or nil
end
local function targetDist(a, map, x, y)
  local L, best = DR.Live, nil
  if not (L and L.HereEntry and L.EntryNearest) then return nil end
  local npc = targetNpc()
  for _, ob in ipairs(L.logOpen and L.logOpen[a.q] or {}) do
    local t = type(ob.o) == "table" and DR.Plain(ob.o.type)
    if (t == "monster" or t == "object" or t == "item") and (not a.idx or a.idx == ob.i) then
      local key = a.q .. ":" .. ob.i .. ":" .. t
      local e = entries[key]
      if not e then
        local ok, objs = pcall(C_QuestLog.GetQuestObjectives, a.q)
        e = L:HereEntry(a.q, ob.i, ob.label, ok and type(objs) == "table" and #objs or 0)
        if e and t == "item" then e = { key = key .. ":obj", objects = e.objects } end
        entries[key] = e
      end
      for _, id in ipairs(npc and e and e.npcs or {}) do if id == npc then return 0 end end
      local d = e and not e.cloth and L:EntryNearest(e, map, x / 100, y / 100)
      if d and (not best or d < best) then best = d end
    end
  end
  return best
end

-- Yards from you to where use action a's item is used: its place, or the NPC or object it is for. nil: not known.
function Actions.UseDist(a)
  local map, x, y = DR.Pos()
  local PD = DR.Nav and DR.Nav.PointDistance
  if not (map and x and y and PD) then return nil end
  nearRef.map, nearRef.x, nearRef.y = map, x, y
  local d = a.place and PD(nearRef, a.place)
  local t = targetDist(a, map, x, y)
  if t and (not d or t < d) then d = t end
  t = Actions.PlaceDist(a.q, a.item, map, x, y) -- #1344
  if t and (not d or t < d) then d = t end
  return d
end

-- #740: the nearest open use action within yd of its place, of any log quest but skipQ, item in your bags -> a, distance
-- (step: the NOW step, so its quest's actions come from the same memo as Pick's).
function Actions.NearUse(yd, skipQ, step)
  local n = useQuests()
  if n == 0 then return nil end
  local best, bd
  local nowQ = step and Actions.NowQuest(step)
  for i = 1, n do
    local q = withUse[i]
    if q ~= skipQ then
      for _, a in ipairs(Actions.ForQuest(q, q == nowQ and step or nil)) do
        if a.kind == "use" and a.item and itemCount(a.item) > 0 and not Actions.Done(a) then
          local d = Actions.UseDist(a)
          if d and d <= (yd or 0) and (not bd or d < bd) then best, bd = a, d end
        end
      end
    end
  end
  return best, bd
end

-- The current action of a step (nil: none, or a step that is not a quest's COMPLETE): the one you fight for, else the
-- first open, with "go" in front when its place is far. NOW shows it; the arrow and TomTom carry its title.
local lastAction = {}
local function inCombat() -- as Live's scan reads it
  return ((InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and UnitAffectingCombat("player"))) and true or false
end

function Actions.Current(step)
  if type(step) ~= "table" or step.type ~= "COMPLETE" or not step.q or step.craft or step.explore then return nil end
  -- in a fight Live cannot read some objectives and leaves them out of its open list: that is not "done"; the step's
  -- last action stays (and so its arrow and title) until the fight is over
  if inCombat() and lastAction[step.q] and lastAction[step.q].step == step then return lastAction[step.q].a end
  local a = Actions.Pick(step)
  lastAction[step.q] = a and { step = step, a = a } or nil
  return a
end

function Actions.Pick(step)
  local list = Actions.ForQuest(step.q, step)
  followSpots(list, step)
  local first
  local live = DR.Live
  local act = live and live.objActive
  for _, a in ipairs(list) do
    if not Actions.Done(a) then
      first = first or a
      if act and act.q == step.q and a.idx == act.i then first = a break end -- the one you fight for (and keep it in combat)
    end
  end
  if not first then return nil end
  -- far from its place: the way there is the action (kinds with no hunt waypoint of Live's only)
  if first.place and (POINT[first.kind] or first.place.att) and not (first.guess and not first.place.att) then
    local d = DR.Nav and DR.Nav.PointDistance and DR.Nav.PointDistance(here(), first.place)
    if not d or d > K.GO_YD then
      local names = {}
      for _, a in ipairs(list) do
        if not Actions.Done(a) then names[#names + 1] = (a.verb or "Do"):lower() .. " " .. (a.label or itemName(a.item) or "the objective") end
      end
      local go = { q = step.q, kind = "go", verb = "Go", place = first.place, where = first.where,
        label = first.where, target = first }
      go.text = format("Go to %s: %s", first.where, table.concat(names, ", "))
      go.title = format("%s: %s", first.where, (names[1] or "go"))
      local w = first.walk -- new #135: one of several places: the next one and the count
      if w then
        go.where, go.label = w.name, w.name
        go.text = format("Go to %s: %s %s, %d of %d left", w.name, first.verb:lower(), w.thing, w.left, w.total)
        go.title = first.title
      end
      return go
    end
  end
  return first
end

-- #121: a step's first open action as the Plan page names it: Current's gate (a quest's COMPLETE, not a craft or
-- explore step), the first not done in ForQuest's order, never "go" (the page lists steps ahead, far from you) and no
-- write to Current's in-combat cache. -> action or nil
function Actions.FirstOpen(step)
  if type(step) ~= "table" or step.type ~= "COMPLETE" or not step.q or step.craft or step.explore then return nil end
  for _, a in ipairs(Actions.ForQuest(step.q, step)) do
    if not Actions.Done(a) then return a end
  end
  return nil
end

-- The actions after the current one of the same step, at most n.
function Actions.Next(step, n)
  local cur = Actions.Current(step)
  local out = {}
  if not cur then return out end
  local list = Actions.ForQuest(step.q, step)
  local seen = cur.kind ~= "go"
  local target = cur.kind == "go" and cur.target or cur
  for _, a in ipairs(list) do
    if a == target then seen = true
    elseif seen and not Actions.Done(a) and #out < (n or 3) then out[#out + 1] = a end
  end
  return out
end

-- The current action when the arrow should point at its place (use, click, deliver, or any action ATT placed); nil when
-- the hunt waypoint of Live's does the pointing or no place is known.
function Actions.Arrow(step)
  local a = Actions.Current(step)
  if not (a and a.place and (POINT[a.kind] or a.kind == "go" or a.place.att)) then return nil end
  return a
end

-- The place of a step's current action in words, or why there is none (for any row).
function Actions.Where(step)
  local a = Actions.Current(step)
  if a and a.where then return a.where end
  if type(step) == "table" and (step.unplaced or not DR.U.hasPos(step)) and step.type == "COMPLETE" then
    return "place not known"
  end
  return nil
end
