-- Actions, use spots (#1344): where a log quest's use items are used, for the big quest item button: DR.UseSpots (the GPL
-- plugin DingRush_UseSpots, loaded on first use) and the quest's own event spot (QuestieDB triggerEnd).
local _, DR = ...
local Actions = DR.Actions
local ipairs, pairs, type, tonumber, tostring = ipairs, pairs, type, tonumber, tostring

-- WIDE_YD: how far an all-over place (a dungeon, a subzone, a zone) counts, so a spot nearer than that wins and the
-- button does not glow; it stays inside the button's SHOW_YD (60).
local K = { WIDE_YD = 59, SHOW_YD = 60 }
Actions.PlaceK = K

local function itemCount(id)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  local ok, n = pcall(f or function() return 0 end, id)
  return ok and tonumber(n) or 0
end

local tried
local function spots()
  if not DR.UseSpots and not tried and not (InCombatLockdown and InCombatLockdown()) then
    tried = true
    local load = (C_AddOns and C_AddOns.LoadAddOn) or _G.LoadAddOn
    if type(load) == "function" then DR.Perf.Load(load, "DingRush_UseSpots") end
  end
  local U = DR.UseSpots
  return type(U) == "table" and type(U.item) == "table" and type(U.quest) == "table" and U or nil
end

local function qget(q, f)
  local QDB = DR.Data.Quests()
  if not (QDB and QDB.Get) then return nil end
  local ok, v = pcall(QDB.Get, q, f)
  return ok and v or nil
end

-- {{x, y}, ...} of an entry's packed spots on map; unpacked once.
local unpacked = setmetatable({}, { __mode = "k" })
local function pointsOf(at, map)
  local m = unpacked[at]
  if not m then m = {}; unpacked[at] = m end
  local pts = m[map]
  if not pts then
    pts = {}
    for x, y in tostring(at[map] or ""):gmatch("([%d%.]+),([%d%.]+)") do pts[#pts + 1] = { map = map, x = tonumber(x), y = tonumber(y) } end
    m[map] = pts
  end
  return pts
end

-- Are you in one of the subzones (client area ids, by their name in your language)?
local function inArea(ids)
  local name = C_Map and C_Map.GetAreaInfo
  if not name then return false end
  for _, f in ipairs({ GetSubZoneText or false, GetMinimapZoneText or false, GetRealZoneText or false }) do
    local z = f and DR.Plain(f())
    if type(z) == "string" and z ~= "" then
      for _, id in ipairs(ids) do
        local ok, n = pcall(name, id)
        if ok and n == z then return true end
      end
    end
  end
  return false
end

local function instance()
  if not (IsInInstance and DR.Plain((IsInInstance()))) then return nil end
  local ok, _, _, _, _, _, _, _, id = pcall(GetInstanceInfo)
  return ok and tonumber(DR.Plain(id)) or nil
end
local function has(list, v)
  for _, x in ipairs(type(list) == "table" and list or {}) do if x == v then return true end end
  return false
end

-- An entry's NPCs and objects as Live's targets, one table per entry (Live keeps their spawns by its key).
local targets, objects, enders = {}, {}, {}
local function targetsOf(e, key)
  local t = targets[e]
  if not t then t = { key = "use:" .. key, npcs = e.npc or {}, objects = e.obj or {} }; targets[e] = t end
  return t
end
local function objectsOf(e, key)
  local t = objects[e]
  if not t then t = { key = "useobj:" .. key, npcs = {}, objects = e.obj }; objects[e] = t end
  return t
end
local function endersOf(q)
  local t = enders[q]
  if not t then
    local fb = qget(q, "finishedBy")
    if type(fb) ~= "table" then return nil end
    t = { key = "useend:" .. q, npcs = type(fb[1]) == "table" and fb[1] or {}, objects = type(fb[2]) == "table" and fb[2] or {} }
    enders[q] = t
  end
  return t
end

-- Your target's NPC id, or nil.
local function targetNpc()
  if not (UnitExists and UnitGUID and UnitExists("target")) then return nil end
  local g = DR.Plain(UnitGUID("target"))
  local kind, id = (type(g) == "string" and g or ""):match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
  return (kind == "Creature" or kind == "Vehicle") and tonumber(id) or nil
end

local uiOfArea, ref = {}, {}
-- Yards from (map, x, y) to where quest q's item is used, WIDE_YD all through a place without a spot; nil: not here.
function Actions.PlaceDist(q, item, map, x, y)
  local U, L, PD = spots(), DR.Live, DR.Nav and DR.Nav.PointDistance
  local e = U and (U.quest[q] or U.item[item])
  local best
  local function take(d) if d and (not best or d < best) then best = d end end
  ref.map, ref.x, ref.y = map, x, y
  local onMap = map and x and y and PD
  if e then
    if e.buff and Actions.BuffUp(item) then return nil end
    if e.any or (e.map and e.map == map) or (e.area and inArea(e.area)) then take(K.WIDE_YD) end
    if e.inst then
      local id = instance()
      if id and has(e.inst, id) then take(K.WIDE_YD) end
    end
    if e.npc and has(e.npc, targetNpc()) then take(0) end
    if onMap then
      for _, p in ipairs(e.at and pointsOf(e.at, map) or {}) do take(PD(ref, p)) end
      if L and L.EntryNearest then
        if e.npc or e.obj then take((L:EntryNearest(targetsOf(e, q .. ":" .. item), map, x / 100, y / 100))) end
        local t = e.ends and endersOf(q)
        if t then take((L:EntryNearest(t, map, x / 100, y / 100))) end
      end
    end
  end
  local te = onMap and qget(q, "triggerEnd")
  for area, pts in pairs(type(te) == "table" and type(te[2]) == "table" and te[2] or {}) do
    if type(pts) == "table" and DR.Data.AreaUi(area, uiOfArea) == map then
      for _, p in ipairs(pts) do
        local px, py = type(p) == "table" and tonumber(p[1]), type(p) == "table" and tonumber(p[2])
        if px and py and px >= 0 then take(PD(ref, { map = map, x = px, y = py })) end
      end
    end
  end
  if best and e and e.yd and best <= e.yd then best = math.min(best, K.WIDE_YD) end
  return best
end

-- The use spot of quest q's item nearest to you on your map: the plugin's points and its objects' spawns (an NPC walks:
-- Live's hunt leads to it). -> map, x, y or nil
function Actions.NearSpot(q, item)
  local map, x, y = DR.Pos()
  local U, L, PD = map and x and y and spots(), DR.Live, DR.Nav and DR.Nav.PointDistance
  local e = U and PD and (U.quest[q] or U.item[item])
  if not e then return nil end
  local best, bx, by
  ref.map, ref.x, ref.y = map, x, y
  for _, p in ipairs(e.at and pointsOf(e.at, map) or {}) do
    local d = PD(ref, p)
    if d and (not best or d < best) then best, bx, by = d, p.x, p.y end
  end
  if e.obj and L and L.EntryNearest then
    local d, _, ox, oy = L:EntryNearest(objectsOf(e, q .. ":" .. item), map, x / 100, y / 100)
    if d and ox and oy and (not best or d < best) then best, bx, by = d, ox, oy end
  end
  if best then return map, bx, by end
  return nil
end

-- The log's (quest, use item) pairs in your bags, kept per quest log and bag change: every use item of an open quest, and
-- of a quest without objectives (its hand-in needs the item: Clarice's Pendant); a done quest's `late` items only (#1457).
local pairsOf = { n = 0 }
local acts = {}
local hasObj = {} -- quests known to have objectives: that never changes
local function noObjectives(q)
  if hasObj[q] then return false end
  local QL = C_QuestLog
  local ok, objs = pcall(QL and QL.GetQuestObjectives or tostring, q)
  if ok and type(objs) == "table" and #objs > 0 then hasObj[q] = true end
  return ok and type(objs) == "table" and #objs == 0
end
local function actionOf(q, item)
  local key = q .. ":" .. item
  local nm = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(item)
  local a = acts[key]
  if a and a.label == nm then return a end
  a = { q = q, kind = "use", item = item, label = nm, verb = "Use", text = "Use " .. (nm or "the quest item"),
    where = "place not known" }
  acts[key] = a
  return a
end
-- Quest q's source items, read once per quest database: a log scan makes no garbage here (#179).
local sources = {}
local function sourcesOf(q)
  local QDB = DR.Data.Quests()
  if sources.db ~= QDB then sources = { db = QDB } end
  local s = sources[q]
  if not s then s = Actions.SourceItems(q); sources[q] = QDB and s or nil end
  return s
end
local seen, withItem = {}, {} -- item -> the quest it was looked at for; quest -> UseItem has one for it
local function add(P, n, q, id)
  if not id or seen[id] == q then return n end
  seen[id] = q
  if itemCount(id) == 0 or not Actions.Usable(q, id) or Actions.Lacks(id) then return n end
  P[n + 1] = actionOf(q, id)
  return n + 1
end
local NONE = {}
local function refresh()
  local G, log = DR.Gen or {}, DR.Live and DR.Live.logOpen
  if type(log) ~= "table" then return 0 end
  local P = pairsOf
  if P.quest == G.quest and P.bag == G.bag and P.log == log then return P.n end
  for k in pairs(seen) do seen[k] = nil end
  for k in pairs(withItem) do withItem[k] = nil end
  for i = 1, Actions.UseQuests() do withItem[Actions.UseQuestAt(i)] = true end
  local n = 0
  for q, open in pairs(log) do
    if type(open) == "table" then
      local src, bare = sourcesOf(q), #open == 0 and noObjectives(q)
      local own = (withItem[q] or bare) and Actions.UseItem(q) or nil
      local U = (#src > 0 or own) and spots() or DR.UseSpots
      local e = U and U.quest and U.quest[q] or NONE
      if #open > 0 or bare then
        for _, id in ipairs(e.late or NONE) do seen[id] = q end -- not before the kill
        for _, id in ipairs(src) do n = add(P, n, q, id) end
        n = add(P, n, q, own)
        for _, id in ipairs(e.items or NONE) do n = add(P, n, q, id) end
      else
        for _, id in ipairs(e.late or NONE) do n = add(P, n, q, id) end
      end
    end
  end
  for i = #P, n + 1, -1 do P[i] = nil end
  P.quest, P.bag, P.log, P.n = G.quest, G.bag, log, n
  return n
end

-- #1457: a Punctured Voodoo Doll makes a class trinket with the four Edge of Madness items; no quest asks for it. Doll ->
-- {class id, the class enchant quest that takes the doll instead}.
local DOLLS = { [19813] = { 1, 8184 }, [19814] = { 4, 8186 }, [19815] = { 2, 8185 }, [19816] = { 3, 8187 }, [19817] = { 7, 8188 },
  [19818] = { 8, 8189 }, [19819] = { 9, 8190 }, [19820] = { 5, 8191 }, [19821] = { 11, 8192 } }
-- The use action of your class's doll with all it takes in your bags, its enchant quest not in your log; kept per quest
-- log and bag change. -> a or nil
local free = { a = false }
function Actions.FreeUse()
  local G, log = DR.Gen or {}, DR.Live and DR.Live.logOpen
  if free.quest == G.quest and free.bag == G.bag and free.log == log then return free.a or nil end
  local _, _, class = UnitClass("player")
  free.a, free.quest, free.bag, free.log = false, G.quest, G.bag, log
  for id, d in pairs(DOLLS) do
    if d[1] == class and itemCount(id) > 0 and not Actions.Lacks(id) and not (type(log) == "table" and log[d[2]]) then
      free.a = actionOf(0, id)
    end
  end
  return free.a or nil
end

-- Is there a use action no open objective asks for: a done quest's, a quest's without objectives, a doll (#1457)?
function Actions.AnyPlace() return refresh() > 0 or Actions.FreeUse() ~= nil end

-- The use action whose item is used nearest to you, within yd (default SHOW_YD), and its yards. -> a, d or nil
function Actions.PlaceUse(yd)
  local n = refresh()
  if n == 0 then return nil end
  local map, x, y = DR.Pos()
  local best, bd
  for i = 1, n do
    local a = pairsOf[i]
    local d = a and Actions.PlaceDist(a.q, a.item, map, x, y)
    if d and d <= (yd or K.SHOW_YD) and (not bd or d < bd or (d == bd and a.item < best.item)) then best, bd = a, d end
  end
  return best, bd
end

-- The nearer of NearUse's and PlaceUse's action; the same item keeps NearUse's, which names its place. -> a, d or nil
function Actions.SpotUse(yd, skipQ, step)
  local a, d = Actions.NearUse(yd, skipQ, step)
  local b, e = Actions.PlaceUse(yd)
  if b and (not a or (e < d and b.item ~= a.item)) then return b, e end
  return a, d
end
