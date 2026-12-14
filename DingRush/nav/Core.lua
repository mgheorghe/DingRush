-- Nav, part 1/9 (#153): the navigator's core: player values, quest state, distance and direction, route loading.
-- Nav follows the planned route (Routes.lua) one step at a time and works without the step window (UI). Contract:
-- SPEC.md sections 5 (route format) and 6 (in-game files); behaviour: DESIGN.md 4.8.

local _, DR = ...

local Nav = {}
DR.Nav = Nav

local floor, ceil, min, max, sqrt = math.floor, math.ceil, math.min, math.max, math.sqrt
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local concat, tinsert, tremove = table.concat, table.insert, table.remove
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end
local PI2 = 2 * math.pi

local function say(msg) DR.Print(msg) end

-- Player values that Forever may hand out as secret in combat: read through DR.Plain,
-- keeping the last readable number so comparisons never see nil.
local plainXP, plainXPMax = 0, 1
local myLevel = DR.U.level
local function myXP()
  local v = DR.Plain(UnitXP("player"))
  if type(v) == "number" then plainXP = v end
  return plainXP
end
local function myXPMax()
  local v = DR.Plain(UnitXPMax("player"))
  if type(v) == "number" and v > 0 then plainXPMax = v end
  return plainXPMax
end
-- A player flag (UnitOnTaxi, UnitAffectingCombat...) as a plain boolean; secret reads as false.
local flag = DR.U.flag
Nav.MyLevel, Nav.MyXP, Nav.MyXPMax, Nav.Flag = myLevel, myXP, myXPMax, flag

local HEARTHSTONE_ITEM, HEARTHSTONE_SPELL = 6948, 8690
local K = {
  RUN_SPEED = 7,  -- yd/s on foot, until metrics give a measured one
  ARRIVE_YARDS = 25,  -- RUN steps without a radius
  TRAINER_YARDS = 40,
  GATE_LOOKAHEAD = 8,  -- steps searched for a level-gated ACCEPT
  GATE_MAX_KILLS = 30,  -- say the level-gate hint only when it's at most this many kills
  GATE_MAX_XP = 5000,  -- ... or this much XP when the mob XP isn't known
  ACCEPT_AHEAD = 15,  -- auto-accept route quests whose ACCEPT step is at most this far ahead
  KILL_RING = 10,
  FLY_DEST_YARDS = 60,  -- FLY.dest arrival
  GIVER_YARDS = 10,  -- "at the quest giver" when the step has no NPC id to compare
  FP_YARDS = 15,  -- GETFP: taxi map opened this close to the step position
  HUB_YARDS = 300,  -- derived hub: consecutive steps on one map within this of the first
  REROUTE_FAR = 400,  -- re-sequence only when the current step is farther than this (or elsewhere)
  REROUTE_NEAR = 400,  -- ... and a ready step is within this
  REROUTE_AHEAD = 40,  -- steps looked at
}
Nav.CoreK = K

-- Classic XP per level, for levels other than the current one (UnitXPMax) and not seen this session (maxSeen).
local XP_TABLE = {
  400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600,
  8800, 10100, 11400, 12900, 14400, 16000, 17700, 19400, 21300, 23200,
  25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300, 47400,
  50800, 54500, 58600, 62800, 67100, 71600, 76100, 80800, 85700, 90700,
  95800, 101000, 106300, 111800, 117500, 123200, 129100, 135100, 141200, 147500,
  153900, 160400, 167100, 173900, 180800, 187900, 195000, 202300, 209800,
}
local maxSeen = {}   -- level -> UnitXPMax seen this session
local function xpForLevel(l) return maxSeen[l] or XP_TABLE[l] or 0 end
Nav.XPForLevel = xpForLevel -- Router's scorer moves the level along

Nav.route, Nav.key, Nav.steps = nil, nil, {}
Nav.acceptAt, Nav.turninAt, Nav.names, Nav.byName = {}, {}, {}, {}
Nav.accepted, Nav.turned = {}, {}   -- seen by event this session (the API can lag a moment)
Nav.acceptedAt, Nav.turnedAt = {}, {} -- questID -> GetTime() of that event (periodic catch-up)
Nav.questFailed = {}                -- new #61: questID -> true while it is failed in the log (Replan:QuestFailed)
Nav.stepStartT = 0                  -- GetTime() when the current step started
Nav.flags = {}                      -- event flags for the current step: landed, hearthed, bound, trained, inInstance, leftInstance
Nav.kills = {}                      -- last KILL_RING kill XP values
Nav.adjust = {}                     -- adjuster lines for the window
Nav.adjSeen = {}                    -- adjuster keys already said in chat

local settings = DR.U.settings
local function state() return DingRushLog and DingRushLog.nav end
function Nav:Current()
  local n = state()
  if not n then return nil, nil end
  return self.steps[n.step], n.step
end

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
function Nav.FmtTime(sec)
  if not sec then return "?" end
  sec = floor(sec + 0.5)
  if sec < 60 then return sec .. "s" end
  if sec < 3600 then return floor(sec / 60) .. "m" end
  return format("%dh%02dm", floor(sec / 3600), floor(sec % 3600 / 60))
end

-- #669: a walk's time on the where rows: to 5 s under 5 min, then whole minutes rounded (FmtTime floors: 1m55s is "1m")
function Nav.FmtEta(sec)
  if not sec then return "?" end
  if sec < 59.5 then return Nav.FmtTime(sec) end
  if sec < 300 then
    local s5 = floor(sec / 5 + 0.5) * 5
    if s5 % 60 == 0 then return floor(s5 / 60) .. "m" end
    return format("%dm%02ds", floor(s5 / 60), s5 % 60)
  end
  return Nav.FmtTime(floor(sec / 60 + 0.5) * 60)
end

function Nav.FmtK(n)
  if not n then return "?" end
  if n >= 10000 then return format("%.1fk", n / 1000) end
  return tostring(floor(n + 0.5))
end

-- A table's entry for this character, e.g. DingRushRoutes["Testchar-Realm"]: the exact Name-Realm key only (#109,
-- DR.ForChar; DR.CharKey keeps the realm when GetRealmName is empty): a same-named character on another realm never
-- gets this one's route.
local function forChar(tbl) return DR.ForChar(tbl) end
Nav.ForChar = forChar

local hasPos = DR.U.hasPos
Nav.HasPos = hasPos

local function itemCount(id)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  if not f or not id then return 0 end
  local ok, n = pcall(f, id)
  return ok and tonumber(n) or 0
end

local function itemName(id)
  local f = C_Item and C_Item.GetItemNameByID
  local name = f and f(id)
  if not name and GetItemInfo then name = GetItemInfo(id) end
  return name or ("item " .. tostring(id))
end

-- Seconds left on the Hearthstone; 0 when ready, nil when the API is missing.
local function hearthCooldown()
  local f = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
  if not f then return nil end
  local ok, start, dur = pcall(f, HEARTHSTONE_ITEM)
  start, dur = DR.Plain(start), DR.Plain(dur)
  if not ok or type(start) ~= "number" or type(dur) ~= "number" then return nil end
  if start == 0 or dur <= 1.5 then return 0 end -- 1.5 s is the global cooldown
  Nav.hearthDur = dur -- the real cooldown length (Forever may differ from Classic's hour)
  return max(0, start + dur - GetTime())
end
Nav.HearthCooldown = hearthCooldown

local function zoneIs(name)
  if not name or name == "" then return false end
  name = name:lower()
  local function eq(f) local z = f and f(); return z and z ~= "" and z:lower() == name end
  return eq(GetRealZoneText) or eq(GetSubZoneText) or eq(GetMinimapZoneText) or false
end

-- Quest state: each quest's turned-in and in-the-log answers are asked of the game once per window build (Nav.qMemo)
-- or per live plan (Replan.InPlan; LiveResume drops the memo when DR.Gen.quest moves, #206): a plan asks hundreds of
-- quests (7,800 API calls).
local function planMemo(field)
  local qm = Nav.qMemo
  if qm then
    local m = qm[field]
    if not m then m = {}; qm[field] = m end
    return m
  end
  local R = DR.Replan
  local p = R and R.InPlan and R.InPlan()
  if not p then return nil end
  local m = p[field]
  if not m then m = {}; p[field] = m end
  return m, true
end

-- #206: in a plan, the turned-in quests from one C_QuestLog.GetAllCompletedQuestIDs (the plan asks of ~1,100 quests).
-- #244: once per session the list is checked against IsQuestFlaggedCompleted (every listed id, 300 spread ids not
-- listed); any mismatch turns the bulk read off for the session (Nav.bulkOff, one debug line) and each quest is asked.
local function bulkAgrees(set, ids)
  local f = C_QuestLog.IsQuestFlaggedCompleted
  if not f then return true end
  local n = #ids
  local step = n > 500 and n / 500 or 1
  local i = 1
  while i <= n do
    if not f(ids[floor(i)]) then return false end
    i = i + step
  end
  for q = 50, 30000, 100 do
    if not set[q] and f(q) then return false end
  end
  return true
end

local function doneSet(m)
  local s = m.all
  if s ~= nil then return s end
  s = false
  local get = (not Nav.bulkOff) and C_QuestLog.GetAllCompletedQuestIDs
  local ids = get and get()
  if type(ids) == "table" then
    s = {}
    for _, q in ipairs(ids) do s[q] = true end
    if Nav.bulkOk == nil then
      Nav.bulkOk = bulkAgrees(s, ids)
      if not Nav.bulkOk then
        Nav.bulkOff, s = true, false
        DR:Debug("quest state: the bulk completed list disagrees with IsQuestFlaggedCompleted, off (#244)")
      end
    end
  end
  m.all = s
  return s
end

local function turnedIn(q)
  if not q then return false end
  if Nav.turned[q] then return true end
  local f = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted
  if not f then return false end
  local m, inPlan = planMemo("qDone")
  if m then
    local v = m[q]
    if v == nil then
      local s = inPlan and doneSet(m)
      if s then v = s[q] or false else v = f(q) and true or false end
      m[q] = v
    end
    return v
  end
  return f(q) and true or false
end

local function inLogRaw(q)
  if C_QuestLog.GetLogIndexForQuestID then
    local i = C_QuestLog.GetLogIndexForQuestID(q)
    if i and i > 0 then return true end
  end
  if C_QuestLog.IsOnQuest then return C_QuestLog.IsOnQuest(q) and true or false end
  return nil
end
-- #206: the memo's quest IDs of the log from one snapshot (DR.QuestLogInfos), false when it may miss one (a collapsed
-- header, an entry without info): then each quest is asked of the game
local function logSet(m)
  local s = m.set
  if s ~= nil then return s end
  s = false
  local QL = C_QuestLog
  if DR.QuestLogInfos and QL.GetInfo then
    local infos = DR.QuestLogInfos()
    s = {}
    for k = 1, infos.n do
      local info = infos[k]
      local id = info and DR.Plain(info.questID)
      if not info or (info.isHeader and info.isCollapsed) then s = false break end
      if not info.isHeader then
        if type(id) ~= "number" then s = false break end
        s[id] = true
      end
    end
  end
  m.set = s
  return s
end
local function inLog(q)
  if not q or not C_QuestLog then return false end
  local m = planMemo("qLog")
  local v
  if m then
    v = m[q]
    if v == nil then
      local s = logSet(m)
      if s then v = s[q] or false else v = inLogRaw(q) end
      m[q] = v == nil and "none" or v
    end
    if v == "none" then v = nil end
  else
    v = inLogRaw(q)
  end
  if v ~= nil then return v end
  return Nav.accepted[q] and true or false
end
Nav.TurnedIn, Nav.InLog = turnedIn, inLog -- #125: Live:QuestUseNow keeps a raw material a logged quest wants

local function objectivesDone(q)
  return inLog(q) and C_QuestLog.IsComplete and C_QuestLog.IsComplete(q) and true or false
end
Nav.TurnedIn, Nav.InLog, Nav.ObjectivesDone = turnedIn, inLog, objectivesDone

-- #115: explore objectives (Questie's triggerEnd: an area trigger), type "event" in the quest log, by their text
-- (the rules of tools/questdb.py explore_kind, explore_name): ExploreKind "explore" for a place to walk to ("Scout
-- through the Fargodeep Mine", "Sentry Point explored"), else "event" (an escort or event the trigger only ends).
do
  local VERBS = { "fully explore ", "explore ", "scout through ", "scout out ", "scout ", "locate ", "find ",
    "enter ", "traverse ", "go to ", "search for ", "search ", "discover ", "investigate ", "overlook ", "reach " }
  local DONE = { "explored", "visited", "scouted", "found", "examined" }
  local EVENT = { "escort", "lead", "protect", "defend", "help", "save", "rescue", "free", "guide", "follow",
    "destroy", "defeat", "kill", "place", "plant", "cleanse", "cure", "question", "overhear", "confront",
    "receive", "deliver", "take", "drive", "hold", "control", "step" }
  -- the place, not the sentence: cut at ", otherwise" / ", known" / " that" / " which" / " before" / " just"
  local CUT = { { ",%s+", "otherwise" }, { ",%s+", "known" }, { "%s+", "that" }, { "%s+", "which" },
    { "%s+", "before" }, { "%s+", "just" } }
  local STOP = { ["in"] = true, ["the"] = true, ["of"] = true, ["on"] = true, ["a"] = true, ["an"] = true,
    ["at"] = true, ["to"] = true, ["and"] = true }
  local NAME_MAX = 48
  local function trim(t) return (t:gsub("^%s+", ""):gsub("%s+$", "")) end
  -- where pattern pre .. w ends on a word boundary in lower-case t (w a whole word): start, end
  local function word(t, w, pre)
    local from = 1
    while true do
      local a, b = t:find((pre or "") .. w, from)
      if not a then return nil end
      local before, after = t:sub(a - 1, a - 1), t:sub(b + 1, b + 1)
      if (pre or a == 1 or not before:find("[%w_]")) and not after:find("[%w_]") then return a, b end
      from = a + 1
    end
  end
  local function anyWord(t, list)
    for _, w in ipairs(list) do if word(t, w) then return w end end
    return nil
  end
  local function verb(t)
    for _, v in ipairs(VERBS) do if t:sub(1, #v) == v then return v end end
    return nil
  end
  function Nav.ExploreKind(text)
    if type(text) ~= "string" then return "event" end
    local t = trim(text):lower()
    if t == "" then return "event" end
    local v = verb(t)
    if v then return trim(t:sub(#v + 1)) ~= "" and "explore" or "event" end
    if anyWord(t, DONE) and not anyWord(t, EVENT) then return "explore" end
    return "event"
  end
  function Nav.ExploreName(text)
    if type(text) ~= "string" or trim(text) == "" then return "the area" end
    local t = trim(text):gsub("%.$", "")
    local v = verb(t:lower())
    if v and trim(t:sub(#v + 1)) ~= "" then
      t = trim(t:sub(#v + 1))
    else
      for _, d in ipairs(DONE) do
        local a, b = word(t:lower(), d)
        if a then t = t:sub(1, a - 1) .. t:sub(b + 1) end
      end
      t = trim(t)
    end
    local lo, cut = t:lower(), nil
    for _, c in ipairs(CUT) do
      local a = word(lo, c[2], c[1])
      if a and (not cut or a < cut) then cut = a end
    end
    if cut then t = trim(t:sub(1, cut - 1)) end
    if #t > NAME_MAX then
      local words = {}
      for w in t:sub(1, NAME_MAX + 1):gmatch("%S+") do words[#words + 1] = w end
      words[#words] = nil
      while #words > 1 and STOP[words[#words]:lower()] do words[#words] = nil end
      t = table.concat(words, " ")
    end
    if t == "" then t = trim(text):sub(1, NAME_MAX) end
    return t
  end
  -- Quest q's "event" objectives (rest = true: its other objectives instead) are all finished:
  -- true / false; nil when q is not in the log or its log entry has none of them.
  local function events(q, rest)
    if not (inLog(q) and C_QuestLog.GetQuestObjectives) then return nil end
    local objs = C_QuestLog.GetQuestObjectives(q)
    local seen, all = false, true
    for _, o in ipairs(type(objs) == "table" and objs or {}) do
      if type(o) == "table" and ((DR.Plain(o.type) == "event") ~= (rest and true or false)) then
        seen = true
        local fin = DR.Plain(o.finished)
        local need, have = tonumber(DR.Plain(o.numRequired)), tonumber(DR.Plain(o.numFulfilled)) or 0
        if fin == nil and need then fin = have >= need end
        if not fin then all = false end
      end
    end
    if not seen then return nil end
    return all
  end
  -- #115: quest q's explore objective is done (turned in, complete, or its event objectives
  -- finished); nil when the log can't say (no event objective in it).
  function Nav.ExploreDone(q)
    if not q then return nil end
    if turnedIn(q) or objectivesDone(q) then return true end
    return events(q, false)
  end
  -- Every objective of q but its explore ones is done (true when it has no others); nil when the log can't say.
  function Nav.RestDone(q)
    if not q then return nil end
    if turnedIn(q) or objectivesDone(q) then return true end
    local r = events(q, true)
    if r == nil and events(q, false) ~= nil then return true end
    return r
  end
  -- #160: the craft step's objectives: those naming one of `names` (the items a profession makes) are all
  -- finished (rest = true: the quest's other objectives instead); nil when the log can't say.
  function Nav.CraftDone(q, names, rest)
    if not q then return nil end
    if turnedIn(q) or objectivesDone(q) then return true end
    if not (inLog(q) and C_QuestLog.GetQuestObjectives and type(names) == "table") then return nil end
    local objs = C_QuestLog.GetQuestObjectives(q)
    local seen, all = false, true
    for _, o in ipairs(type(objs) == "table" and objs or {}) do
      local text = type(o) == "table" and DR.Plain(o.text)
      local named = false
      for _, n in ipairs(names) do
        if type(text) == "string" and type(n) == "string" and n ~= "" and text:find(n, 1, true) then named = true break end
      end
      if type(o) == "table" and named ~= (rest and true or false) then
        seen = true
        local fin = DR.Plain(o.finished)
        local need, have = tonumber(DR.Plain(o.numRequired)), tonumber(DR.Plain(o.numFulfilled)) or 0
        if fin == nil and need then fin = have >= need end
        if not fin then all = false end
      end
    end
    if not seen then return nil end
    return all
  end
end

function Nav.QuestName(q)
  if not q then return "?" end
  local n = Nav.names[q]
  if n then return n end
  local f = C_QuestLog and C_QuestLog.GetTitleForQuestID
  n = f and f(q)
  if n and n ~= "" then return n end
  -- #662: a quest the client has not cached yet (a fold-in off the route): the quest database's name
  local ok, qn = false, nil
  if Nav.QuestieName then ok, qn = pcall(Nav.QuestieName, q) end
  if ok and type(qn) == "string" and qn ~= "" then return qn end
  return "quest " .. q
end

-- #143: a quest's name for a chat line, Questie style: "[26] Retrieval for Mauren", the level in its
-- difficulty colour (UI.QuestLabel, the one helper; the plain name without the UI or a known level).
function Nav.ChatName(q, name)
  if name == nil or name == "" then name = Nav.QuestName(q) end
  local f = DR.QuestLabel
  if q and type(f) == "function" then
    local ok, t = pcall(f, q, name)
    if ok and type(t) == "string" then return t end
  end
  return tostring(name)
end

local function questInfo(q)
  local r = Nav.route
  return r and r.quests and r.quests[q] or nil
end

local function stepXP(s)
  if s.xp then return s.xp end
  local qi = s.q and questInfo(s.q)
  return qi and qi.xp or 0
end

-- Questie's quest XP level factor (SPEC.md section 2).
local function questFactor(qLevel, pLevel)
  return max(1, min(10, 2 * (qLevel - pLevel) + 20)) / 10
end

local function wasSkipped(i)
  local n = state()
  if not n or not n.skipped then return false end
  for _, v in ipairs(n.skipped) do if v == i then return true end end
  return false
end

-- Distance and direction: DR.Geo holds each map's transform; x, y here are fractions 0-1 (#181)
local function worldPos(map, x, y)
  return DR.Geo.World(map, x * 100, y * 100)
end

-- Yards from the player to map/x/y (percent), plus the west and north deltas (world yards: dx grows to the west,
-- dy to the north).
function Nav.Vector(map, x, y)
  return DR.Geo.Vector(map, x, y)
end

local COMPASS = { "N", "NW", "W", "SW", "S", "SE", "E", "NE" }
local RELATIVE = { "ahead", "ahead-left", "left", "behind-left", "behind", "behind-right", "right", "ahead-right" }

-- Compass point and, when the facing is readable, the turn relative to it.
function Nav.Direction(dx, dy)
  if not dx or not dy or (dx == 0 and dy == 0) then return nil end
  local bearing = atan2(dx, dy) % PI2 -- radians counter-clockwise from north, like GetPlayerFacing
  local compass = COMPASS[floor(bearing / (PI2 / 8) + 0.5) % 8 + 1]
  local facing = GetPlayerFacing and GetPlayerFacing()
  if type(facing) == "number" and not (issecretvalue and issecretvalue(facing)) then
    local rel = (bearing - facing) % PI2
    return compass, RELATIVE[floor(rel / (PI2 / 8) + 0.5) % 8 + 1]
  end
  return compass
end

function Nav.StepDistance(s)
  if not hasPos(s) then return nil end
  return Nav.Vector(s.map, s.x, s.y)
end

-- A boat (FLY with mode = "boat", #64): crossed once you're on the far dock's continent (its distance is measurable)
-- or on its map, by boat, hearth or portal alike; a taxi landing on the near side never counts.
function Nav.BoatCrossed(s)
  local dest = s and s.dest
  if type(dest) ~= "table" or not hasPos(dest) then return false end
  if Nav.Vector(dest.map, dest.x, dest.y) ~= nil then return true end
  local pm = DR.Pos()
  return pm ~= nil and pm == dest.map
end

-- Route loading: yards between two step positions (map + percent); nil across continents.
function Nav.PointDistance(a, b)
  if not (hasPos(a) and hasPos(b)) then return nil end
  return DR.Geo.Dist(a.map, a.x, a.y, b.map, b.x, b.y)
end

-- Index the current step view (the route's steps in nav.order).
local function indexRoute(steps, r)
  Nav.acceptAt, Nav.turninAt, Nav.names, Nav.byName = {}, {}, {}, {}
  for i, s in ipairs(steps) do
    local q = s.q
    if q then
      if s.name and not Nav.names[q] then Nav.names[q] = s.name end
      if s.type == "ACCEPT" and not Nav.acceptAt[q] then Nav.acceptAt[q] = i end
      if s.type == "TURNIN" and not Nav.turninAt[q] then Nav.turninAt[q] = i end
    end
  end
  for q, info in pairs(r.quests or {}) do
    if type(info) == "table" and info.name and not Nav.names[q] then Nav.names[q] = info.name end
  end
  for q, name in pairs(Nav.names) do
    local k = name:lower()
    Nav.byName[k] = Nav.byName[k] or {}
    tinsert(Nav.byName[k], q)
  end
end

-- Prepare the route's own steps once: upper-case types, the original index (_idx) and a
-- hub (step.hub from the planner, else consecutive steps on one map within HUB_YARDS).
local function prepareRoute(r)
  if r._prepared then return end
  r._prepared = true
  local hub, anchor = 0, nil
  for i, s in ipairs(r.steps) do
    if type(s.type) == "string" then s.type = s.type:upper() else s.type = "NOTE" end
    s._idx = i
    if hasPos(s) then
      local d = anchor and anchor.map == s.map and Nav.PointDistance(anchor, s)
      if not d or d > K.HUB_YARDS then
        hub = hub + 1
        anchor = s
      end
    end
    s._hub = s.hub or ("h" .. hub)
  end
end

-- The step view: route.steps in nav.order (a list of original indices) when it's valid.
local function buildView(r, order)
  if type(order) ~= "table" or #order == 0 then return r.steps, nil end
  local view, seen = {}, {}
  for _, o in ipairs(order) do
    local s = r.steps[o]
    if not s or seen[o] then return r.steps, nil end
    seen[o] = true
    view[#view + 1] = s
  end
  return view, order
end

-- The route for this character; progress in DingRushLog.nav = {route = made, step = i, skipped = {...}}.
function Nav:Load()
  local r, key = forChar(_G.DingRushRoutes)
  if type(r) ~= "table" or type(r.steps) ~= "table" or #r.steps == 0 then
    self.route, self.key, self.steps = nil, nil, {}
    return false
  end
  prepareRoute(r)
  self.route, self.key = r, key
  self.recentTips = {}
  local n = DingRushLog.nav
  if type(n) ~= "table" or n.route ~= r.made then
    n = { route = r.made, step = 1, skipped = {}, history = {}, stepGain = 0, stepT = time() }
    DingRushLog.nav = n
    if r.made then
      say(format("route updated: level %s to %s", tostring(r.fromLevel or "?"), tostring(r.toLevel or "?")))
    end
  end
  n.skipped = n.skipped or {}
  n.history = n.history or {}
  n.failed = n.failed or {}   -- questID -> why it was skipped (cascade); read by the re-planner
  n.stepGain = n.stepGain or 0
  -- Ad-hoc steps (quests the route lacks) live in nav.adhoc and are re-added after a reload.
  n.adhoc = n.adhoc or {}
  local have = r._adhoc and #r._adhoc or 0
  for k = have + 1, #n.adhoc do Nav.AppendAdhoc(r, n.adhoc[k]) end
  if n.extended and tonumber(r.extTo) then r.toLevel = r.extTo end -- #91: H0 ran out, the H1 steps carry on
  self.steps, n.order = buildView(r, n.order)
  indexRoute(self.steps, r)
  n.step = max(1, min(tonumber(n.step) or 1, #self.steps + 1))
  -- Router: session reset on a new route, nav.defer, camps switched to their alt.
  if DR.Router and DR.Router.OnLoad then
    local ok, err = pcall(DR.Router.OnLoad, DR.Router, r, n)
    if not ok then DR:Error("router load", err) end
  end
  -- #89: quests blocked earlier on this character (DingRushLog.blocks) stay dropped on any route
  if DR.Replan and DR.Replan.OnLoad then
    local ok, err = pcall(DR.Replan.OnLoad, DR.Replan, r, n)
    if not ok then DR:Error("replan load", err) end
  end
  return true
end

-- #153: the locals the later parts use (each re-localizes them from Nav._)
Nav._ = {}
Nav._.say, Nav._.myLevel, Nav._.myXP, Nav._.myXPMax, Nav._.flag = say, myLevel, myXP, myXPMax, flag
Nav._.HEARTHSTONE_ITEM, Nav._.HEARTHSTONE_SPELL = HEARTHSTONE_ITEM, HEARTHSTONE_SPELL
Nav._.maxSeen, Nav._.xpForLevel, Nav._.settings = maxSeen, xpForLevel, settings
Nav._.state, Nav._.forChar, Nav._.hasPos, Nav._.itemCount = state, forChar, hasPos, itemCount
Nav._.itemName, Nav._.hearthCooldown, Nav._.zoneIs, Nav._.turnedIn = itemName, hearthCooldown, zoneIs, turnedIn
Nav._.inLog, Nav._.objectivesDone, Nav._.questInfo, Nav._.stepXP = inLog, objectivesDone, questInfo, stepXP
Nav._.questFactor, Nav._.wasSkipped, Nav._.worldPos, Nav._.indexRoute = questFactor, wasSkipped, worldPos, indexRoute
