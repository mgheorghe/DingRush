-- Plan codes (#857): a DRP1 text holds a whole plan as ordered steps (quests, places, dungeons, crafts, buys...),
-- run through /dr only's mode (DingRushLog.lpOnly.code), a window of steps at a time. Format: docs/WEBSITE.md
-- "DRP1 payload"; the store and /dr plan's words: PlanCodeStore.lua; travel hints and milestones: PlanCodeAdapt.lua.
local _, DR = ...
local Nav = DR.Nav
local PC = {}
DR.PlanCode = PC

local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local min = math.min
local say, hasPos = Nav._.say, Nav._.hasPos

PC.KIND = "DRP1"
PC.VERSION = 1
local K = {
  WINDOW = 80,       -- route steps one install holds; the next part goes in when the route runs out
  ROUTER_MAX = 120,  -- route steps at most of a window the router orders (the rest keep the code's order)
  HINT_SEC = 60,     -- s: a travel step (fly, hearth) that adds more than this to the router's own way is passed
  HEARTH_SEC = 10,   -- s: the Hearthstone's cast, when a hearth step is priced against the router's way
  MAX_CHARS = 2000000,  -- characters a pasted code may have (about 30,000 steps)
  OBJECTIVE_SEC = 300,  -- s: #1246: a quest step's objectives in the plan bar's time left, when the step has no sec
}
PC.K = K

-- The step kinds: quest ones expand through Goto.QuestDefs (mode), the rest are one route step.
local QUEST = { quest = "objective", pickup = "start", accept = "start", objective = "objective", turnin = "turnin" }
PC.QUEST = QUEST
local OTHER = { ["goto"] = true, dungeon = true, craft = true, buy = true, train = true, bind = true, hearth = true,
  fly = true, grind = true, note = true }
PC.OTHER = OTHER

-- #1224: what a plan's goal tests and what a dungeon step needs, each kind with its fields (tools/plancode.py GOALS, NEEDS)
PC.GOALS = { item = { "item" }, quest = { "q" }, skill = { "prof", "rank" }, rep = { "faction", "standing" },
  level = { "level" }, quests = {}, -- quests (#1236): { quests = {id}, taken = {id} }
  fp = { "name" }, taxi = { "map" } } -- (#1239: a flight point, all of a continent)
local TEXT = { prof = true, name = true } -- the fields that are words
PC.NEEDS = { kill = "npc", object = "object", talk = "npc" }

local MESSAGES = {
  payload = "the code holds no plan (no steps)",
  newer = "this plan code was made by a newer version of DingRush or the site: update the addon",
  long = "the code is too long",
}

-- #1224: what is wrong with the goal, the hints or the needs, or nil; a kind this version does not know is kept
local function badGoal(g, what)
  if type(g) ~= "table" or type(g.t) ~= "string" then return what .. " is not a goal" end
  for _, k in ipairs(PC.GOALS[g.t] or {}) do
    local ok = TEXT[k] and type(g[k]) == "string" and g[k] ~= "" or not TEXT[k] and (tonumber(g[k]) or 0) > 0
    if not ok then return format("%s (%s) has no %s", what, g.t, k) end
  end
  if g.t == "quests" and type(g.quests) ~= "table" then return what .. " (quests) has no quests" end
  return nil
end
local function badExtras(v)
  local bad = v.goal ~= nil and badGoal(v.goal, "the plan's goal") or nil
  if bad then return bad end
  for i, e in ipairs(v.steps) do
    bad = e.till ~= nil and badGoal(e.till, format("step %d's end", i)) or nil -- #1239
    if bad then return bad end
    if e.hint ~= nil and type(e.hint) ~= "string" then return format("step %d has a hint that is no text", i) end
    if e.needs ~= nil and type(e.needs) ~= "table" then return format("step %d has needs that are no list", i) end
    for _, n in ipairs(e.needs or {}) do
      if type(n) ~= "table" or type(n.t) ~= "string" or (PC.NEEDS[n.t] and (tonumber(n[PC.NEEDS[n.t]]) or 0) <= 0) then
        return format("step %d has a need with no id", i)
      end
    end
  end
  return nil
end

-- A payload's problems: nil when it is a plan, else a code and message. Unknown step kinds are kept (shown as notes).
function PC.Validate(v)
  if type(v) ~= "table" then return "payload", MESSAGES.payload end
  if (tonumber(v.v) or 0) > PC.VERSION then return "newer", MESSAGES.newer end
  if type(v.steps) ~= "table" or #v.steps == 0 then return "payload", MESSAGES.payload end
  for i, e in ipairs(v.steps) do
    if type(e) ~= "table" or type(e.t) ~= "string" then return "payload", format("step %d is not a step", i) end
    if QUEST[e.t] and not tonumber(e.q) then return "payload", format("step %d (%s) has no quest id", i, e.t) end
  end
  local bad = badExtras(v)
  if bad then return "payload", bad end
  return nil
end

-- The code of a payload {v, name, order, steps}: one string, or nil and why.
function PC.Encode(v)
  local code, why = PC.Validate(v)
  if code then return nil, why end
  local T = DR.Text
  local out = T and T.Pack(PC.KIND, v, false)
  if not out then return nil, "LibDeflate is not loaded" end
  return out[1]
end

-- The payload of a pasted code: v; or nil, error code, message (Text.MESSAGES, or this file's).
function PC.Decode(text)
  text = tostring(text or "")
  if #text > K.MAX_CHARS then return nil, "long", MESSAGES.long end
  local T = DR.Text
  if not T then return nil, "lib", "the text codec is not loaded" end
  local v, code, msg = T.Unpack(text, PC.KIND)
  if v == nil then
    if code == "kind" then msg = "this is a DingRush text, but not a plan code" end
    return nil, code, msg
  end
  local c, m = PC.Validate(v)
  if c then return nil, c, m end
  return v
end

local function pos(e, a)
  local m, x, y = tonumber(e.map), tonumber(e.x), tonumber(e.y)
  if m and x and y then a.map, a.x, a.y = m, x, y end
  return a
end
local function itemName(id, e)
  if e.name then return tostring(e.name) end
  local n = id and GetItemInfo and GetItemInfo(id)
  return n or ("item " .. tostring(id))
end

-- A dungeon by name or key ({key, name, map, x, y}) from the dungeon list, or a raid (kind "raid", #1237), or nil
local function dungeon(name)
  local D = _G.DingRushDungeons
  local want = tostring(name or ""):lower()
  for _, d in ipairs(type(D) == "table" and type(D.list) == "table" and D.list or {}) do
    if type(d) == "table" and (tostring(d.name or ""):lower() == want or tostring(d.key or ""):lower() == want) then
      return d
    end
  end
  for key, m in pairs(type(D) == "table" and type(D.maps) == "table" and D.maps or {}) do
    if m.kind == "raid" and (tostring(m.name):lower() == want or key:lower() == want) then
      return { key = key, name = m.name, instance = m.instance, kind = m.kind, map = m.map, x = m.x, y = m.y }
    end
  end
  return nil
end
PC.Dungeon = dungeon

-- #1239: the flight points you know, as the taxi map showed them: { [name] = its row }
local function knownNodes()
  local db = type(DingRushDB) == "table" and type(DingRushDB.taxi) == "table" and DingRushDB.taxi[DR.CharKey()]
  local out = {}
  for name, v in pairs(type(db) == "table" and db or {}) do
    if type(v) == "table" and (v.state == 0 or v.state == 1) then out[name] = v end
  end
  return out
end

-- The continent map (1414, 1415) a map lies on, from the client's world positions; nil: neither
local onMap = {}
function PC.Continent(map)
  if onMap[map] == nil then
    local w = Nav._.worldPos(map, 0.5, 0.5)
    if w == nil then return nil end
    onMap[map] = w == 1 and 1414 or w == 0 and 1415 or false
  end
  return onMap[map] or nil
end

-- #1239: your side's flight points of a continent (1414 Kalimdor, 1415 Eastern Kingdoms): known, all, the rows not known
function PC.TaxiCount(continent)
  local D = DR.TRAVEL_DATA
  local _, _, faction = DR.Plan.CharInfo()
  local side, known, n, all, rest = faction:sub(1, 1), knownNodes(), 0, 0, {}
  for _, f in ipairs(type(D) == "table" and D.fms or {}) do
    if f[1] > 0 and f[5]:find(side, 1, true) and PC.Continent(f[2]) == continent then
      all = all + 1
      if known[f[6]] then n = n + 1 else rest[#rest + 1] = f end
    end
  end
  return n, all, rest
end

-- #1224: is goal g reached, read from the game: an item in the bags or worn, a quest handed in, a skill, a standing, a level
function PC.GoalMet(g)
  if type(g) ~= "table" then return false end
  local t = g.t
  if t == "item" then
    local id = tonumber(g.item)
    local n = tonumber(Nav._.itemCount(id)) or 0
    local worn = (C_Item and C_Item.IsEquippedItem) or IsEquippedItem
    if n == 0 and worn and id and Nav._.flag(function() return worn(id) end) then n = 1 end
    return n >= (tonumber(g.n) or 1)
  elseif t == "quest" then return Nav._.turnedIn(tonumber(g.q)) and true or false
  elseif t == "skill" and g.prof == "Riding" then -- #1239: a skill line of its own, or a class mount
    local f, src = Nav:MountFactor()
    return (src == "skill" or src == "spell") and f >= ((tonumber(g.rank) or math.huge) > 75 and 2 or 1.6)
  elseif t == "fp" then return knownNodes()[tostring(g.name)] ~= nil
  elseif t == "taxi" then
    local n, all = PC.TaxiCount(tonumber(g.map))
    return all > 0 and n >= all
  elseif t == "skill" then
    local C = DR.Craft
    local rank, cap = nil, nil
    if C and C.ProfRank then rank, cap = C.ProfRank(g.prof) end
    return (rank or 0) >= (tonumber(g.rank) or math.huge) and (cap or 0) >= (tonumber(g.cap) or 0) -- (#1239: cap, a rank trained)
  elseif t == "rep" then
    local Rep = DR.Rep
    return Rep and Rep.Reached({ key = tostring(g.faction), target = tonumber(g.standing) or math.huge }) or false
  elseif t == "quests" then -- (#1236: every one of quests handed in, every one of taken at least in the log)
    for _, q in ipairs(type(g.quests) == "table" and g.quests or {}) do if not Nav._.turnedIn(q) then return false end end
    for _, q in ipairs(type(g.taken) == "table" and g.taken or {}) do
      if not (Nav._.turnedIn(q) or Nav._.inLog(q)) then return false end
    end
    return type(g.quests) == "table" and #g.quests > 0
  elseif t == "level" then return (tonumber(Nav.MyLevel()) or 0) >= (tonumber(g.level) or math.huge)
  end
  return false -- (a kind this version does not know never ends the plan)
end

-- Goal g in words: "Drakefire Amulet in your bags", "Mining 300"
function PC.GoalText(g)
  local t = type(g) == "table" and g.t
  if t == "item" then
    local n = tonumber(g.n) or 1
    return format("%s%s in your bags", n > 1 and (n .. "x ") or "", itemName(tonumber(g.item), g))
  elseif t == "quest" then return tostring(Nav.QuestName(tonumber(g.q)) or ("quest " .. tostring(g.q))) .. " handed in"
  elseif t == "skill" and g.cap then return format("%s up to %d trained", g.prof, tonumber(g.cap) or 0)
  elseif t == "skill" then return format("%s %d", g.prof, tonumber(g.rank) or 0)
  elseif t == "rep" then
    return format("%s with %s", DR.Rep and DR.Rep.NAMES[tonumber(g.standing)] or "?", tostring(g.name or ("faction " .. tostring(g.faction))))
  elseif t == "quests" then return "all its quests handed in"
  elseif t == "level" then return "level " .. tostring(g.level)
  elseif t == "fp" then return "the flight point " .. tostring(g.name)
  elseif t == "taxi" then return "every flight point of " .. (g.map == 1414 and "Kalimdor" or "the Eastern Kingdoms")
  end
  return nil
end

-- A dungeon entry's quests: its own, else those of its needs when each names one (#1224); nil: none
function PC.RunQuests(e)
  if type(e.quests) == "table" and #e.quests > 0 then return e.quests end
  local out, seen = {}, {}
  for _, n in ipairs(type(e.needs) == "table" and e.needs or {}) do
    local q = tonumber(n.q)
    if not q then return nil end
    if not seen[q] then seen[q] = true; out[#out + 1] = q end
  end
  return #out > 0 and out or nil
end

-- #911: the flight master of a taxi node by name ("Menethil Harbor" or its full name), your side's: {map, x, y} or nil
function PC.Node(name)
  local T, D = DR.TravelNet, DR.TRAVEL_DATA
  if not (T and T.NodeNamed and type(name) == "string" and name ~= "") then return nil end
  local n = T.NodeNamed(name)
  local want = name:lower()
  for _, f in ipairs(not n and type(D) == "table" and type(D.fms) == "table" and D.fms or {}) do
    if type(f[6]) == "string" and f[6]:lower():match("^([^,]+)") == want then
      n = T.NodeNamed(f[6])
      if n then break end
    end
  end
  return n and { map = n.map, x = n.x, y = n.y } or nil
end

-- One non-quest entry as a route step def.
function PC.Def(e)
  local t, n = e.t, tonumber(e.n) or 1
  if t == "goto" then
    if type(e.till) == "table" and e.till.t == "fp" then -- #1239
      return pos(e, { type = "GETFP", name = e.till.name, npc = tonumber(e.npc), note = e.text })
    end
    return pos(e, { type = "RUN", name = e.name or e.text, radius = tonumber(e.radius) or 15, note = e.text })
  elseif t == "dungeon" then
    local d = dungeon(e.name or e.key) or {}
    local a = { type = "DUNGEON", name = e.name or d.name, key = e.key or d.key, map = d.map, x = d.x, y = d.y,
      quests = PC.RunQuests(e), needs = type(e.needs) == "table" and e.needs or nil, note = e.text or "run it, then leave" }
    return pos(e, a)
  elseif t == "craft" then
    local id = tonumber(e.item)
    local name = format("%dx %s", n, itemName(id, e))
    return pos(e, { type = "CRAFT", item = id, count = n, get = not e.till and id and { id } or nil, getN = n, name = name,
      prof = e.prof, note = e.text or ((e.prof and (tostring(e.prof) .. ": ") or "") .. "craft " .. name) })
  elseif t == "buy" then
    local id = tonumber(e.item)
    local ah = e.from == "ah"
    return pos(e, { type = "BUY", item = id, count = n, npc = tonumber(e.npc), ah = ah or nil, name = itemName(id, e),
      note = e.text or (ah and "buy it on the auction house" or "buy it from a vendor") })
  elseif t == "train" then
    return pos(e, { type = "TRAIN", npc = tonumber(e.npc), name = e.name or e.prof, prof = e.prof, note = e.text })
  elseif t == "bind" then
    return pos(e, { type = "BIND", at = e.at or e.name, npc = tonumber(e.npc), note = e.text })
  elseif t == "hearth" then
    return { type = "HEARTH", to = e.to or e.name, note = e.text }
  elseif t == "fly" then
    local dest = e.dest
    dest = type(dest) == "table" and tonumber(dest.map) and { map = tonumber(dest.map), x = tonumber(dest.x),
      y = tonumber(dest.y) } or PC.Node(e.to or e.name)
    return pos(e, { type = "FLY", to = e.to or e.name, npc = tonumber(e.npc), dest = dest, note = e.text })
  elseif t == "grind" then
    local lv = tonumber(e.level)
    local g = type(e.till) == "table" and e.till.t == "rep" and e.till -- #1239: Steps.lua's reputation grind
    return pos(e, { type = "GRIND", level = lv, name = e.name, mobs = type(e.mobs) == "table" and e.mobs or nil,
      rep = g and { tostring(g.faction), tonumber(g.standing), tonumber(e.each) } or nil, radius = tonumber(e.radius), note = e.text or (lv and format("grind until %d", lv)) or PC.GoalText(e.till) or "grind" })
  elseif t == "note" then
    return { type = "NOTE", name = tostring(e.text or ""), note = tostring(e.text or "") }
  end
  return { type = "NOTE", name = format("unknown step %q", tostring(t)), note = "made by a newer DingRush? update it" }
end

-- The quests these entries hand in themselves: { [q] = true }, onto out
function PC.OwnQuests(entries, out)
  out = out or {}
  for _, e in ipairs(entries) do if (e.t == "quest" or e.t == "turnin") and tonumber(e.q) then out[tonumber(e.q)] = true end end
  return out
end

-- Entry e's route defs (quest kinds through Goto.QuestDefs; a position in the entry places its own step). own: OwnQuests
function PC.Defs(e, own)
  local mode = QUEST[e.t]
  local hint = type(e.hint) == "string" and e.hint:gsub("%s+", " ") or nil -- #1224: rides on the step itself
  if not mode then
    local a = PC.Def(e)
    if a.type ~= "NOTE" then a.hint, a.till = hint, type(e.till) == "table" and e.till or nil end
    return { a }
  end
  local q = tonumber(e.q)
  if mode == "start" and q and (Nav._.inLog(q) or Nav._.turnedIn(q)) then return {} end -- (taken: the line is done, #1231)
  local G = DR.Goto
  local list = G and G.QuestDefs and G.QuestDefs(q, mode, own, e.t == "objective") or {}
  if type(list) ~= "table" then return {} end
  local own = e.t == "objective" and "COMPLETE" or (e.t == "turnin" and "TURNIN") or (mode == "start" and "ACCEPT")
  local out = {}
  for _, a in ipairs(list) do
    if not (e.t == "objective" and a.type == "TURNIN" and a.q == q) then
      if a.type == own and a.q == q then pos(e, a) end
      if e.text and a.q == q then a.note = e.text end
      if hint and a.q == q and (not own or a.type == own) then a.hint = hint end
      out[#out + 1] = a
    end
  end
  return out
end

-- Nav's progress folded into R.at: the first entry with a step still ahead (past the window when none is).
function PC.Sync(R)
  local r, n = Nav.route, DingRushLog and DingRushLog.nav
  if not (r and r.source == "code" and r.made == R.made and type(n) == "table") then return R.at end
  local skip = {}
  for _, j in ipairs(n.skipped or {}) do skip[j] = true end
  local at
  for j = n.step or 1, #Nav.steps do
    local s = Nav.steps[j]
    if s and s.pcI and not skip[j] and (not at or s.pcI < at) then at = s.pcI end
  end
  R.at = at or (R.upto or R.at) + 1
  return R.at
end

-- #911: the place of the code's first goal from entry i on (a few looked at), where a window's last segment heads
local function nextPlace(entries, i)
  for x = i, min(#entries, i + 4) do
    if not PC.Hint(entries[x]) then
      for _, a in ipairs(PC.Defs(entries[x])) do if hasPos(a) then return a end end
    end
  end
  return nil
end

-- The route steps of the next window, from R.at (the done entries at its front passed over): the router's order
-- between milestones (#911; the code's with order "given"); a hint before the last entry done, or before a goal done,
-- is passed.
function PC.Build(R)
  if R.pool then return DR.PlanPool.Route(R) end -- #1230
  local code = R.code
  local entries = code.steps
  if PC.GoalMet(code.goal) then return {} end -- (#1224: Only.Install then ends the plan, PC.Next)
  PC.Sync(R)
  local past = PC.Adapt.LastDone(R)
  local defs, byKey, pend, skip = {}, {}, {}, type(R.skip) == "table" and R.skip or {}
  local i, own = R.at or 1, PC.OwnQuests(entries)
  while i <= #entries and #defs < K.WINDOW do
    local e = entries[i]
    local hint = PC.Hint(e)
    local added, dup = 0, 0
    for _, a in ipairs((hint and i < past) and {} or PC.Defs(e, own)) do
      local probe = {}
      for k, v in pairs(a) do probe[k] = v end
      local qk = a.q and (tostring(a.type) .. ":" .. tostring(a.q)) or nil
      if qk and byKey[qk] then dup = dup + 1
      elseif skip[PC.Adapt.SkipKey(i, a)] then -- (you skipped it: it stays skipped)
      elseif a.type == "NOTE" or not Nav:Satisfied(probe, false, nil) then
        if qk then byKey[qk] = true end
        a.pcI, a.lpOnly, a.pcHint = i, true, hint
        defs[#defs + 1] = a
        added = added + 1
        if hint then pend[#pend + 1] = #defs end
      end
    end
    if not hint then -- (its hints led to a goal done: passed)
      if added == 0 and dup == 0 then for _, k in ipairs(pend) do defs[k] = false end end
      pend = {}
    end
    i = i + 1
  end
  local list = {}
  for _, a in ipairs(defs) do if a then list[#list + 1] = a end end
  list = PC.Adapt.Arrange(R, list, PC.Routed(code) and nextPlace(entries, i) or nil)
  list = DR.PlanGroup.Front(list, R) -- #1233: your group's run first
  local at
  for _, a in ipairs(list) do if not at or a.pcI < at then at = a.pcI end end
  R.at, R.upto = at or i, i - 1
  return list
end

function PC.Left(R)
  PC.Sync(R)
  return #R.code.steps - (R.at or 1) + 1
end

function PC.Line(R)
  return format("Plan %s: step %d of %d - /dr plan stop to end it", tostring(R.name or "code"),
    min(R.at or 1, #R.code.steps), #R.code.steps)
end

-- One entry in words: "quest Oi! (84318)", "craft 5x Steel Plate Helm"
function PC.Words(e)
  if QUEST[e.t] then
    local q = tonumber(e.q)
    return format("%s %s (%d)%s", e.t, tostring(Nav.QuestName(q) or ("quest " .. q)), q, e.milestone and " [milestone]" or "")
  end
  local d = PC.Def(e)
  local _, what = Nav:StepTitle(d)
  return format("%s %s%s", e.t, tostring(what or ""), e.milestone and " [milestone]" or "")
end

function PC.Status(R)
  local left = PC.Left(R)
  say(format("plan %s: %d of %d steps left%s", tostring(R.name or "code"), left, #R.code.steps,
    PC.Routed(R.code) and " (the router orders them)" or ", in the code's order"))
  local goal = PC.GoalText(R.code.goal)
  if goal then say("  goal: " .. goal) end
  local from = R.at or 1
  for i = from, min(#R.code.steps, from + 4) do say(format("  %d. %s", i, PC.Words(R.code.steps[i]))) end
  if from + 4 < #R.code.steps then say(format("  ... %d more", #R.code.steps - from - 4)) end
end

-- Run payload v (name: how it is called): it becomes the route. -> the step count, or nil and why
function PC.Run(v, name)
  local code, why = PC.Validate(v)
  if code then return nil, why end
  if PC.GoalMet(v.goal) then return nil, "its goal is reached already: " .. PC.GoalText(v.goal) end
  DingRushLog.lpOnly = { ids = {}, code = v, name = name or v.name, at = 1, t = time(), pre = PC.Adapt.Pre(v) }
  local n = DR.Only.Install("plan code")
  if not DingRushLog.lpOnly then return 0 end
  local s = Nav:Current()
  local now = ""
  if s then
    local t, w = Nav:StepTitle(s)
    now = format(" NOW: %s %s", tostring(t), tostring(s.q and Nav.ChatName(s.q, w) or w))
  end
  say(format("plan %s: %d steps (%d route steps go in now), %s.%s", tostring(name or v.name or "code"), #v.steps, n,
    PC.Routed(v) and "the router orders them" or "in the code's order", now))
  return n
end

-- Nav ran out of steps or a quest was done: the next window, or the end. -> true when the plan ended
function PC.Next(R)
  if R.pool then return DR.PlanPool.Next(R) end -- #1230
  if PC.GoalMet(R.code.goal) then -- #1224: also with steps left
    return DR.Only.Finish(format("plan %s: done, %s", tostring(R.name or "code"), PC.GoalText(R.code.goal)))
  end
  if PC.Left(R) <= 0 and R.fam then -- #1239: a made plan goes on with the steps that open next
    local v = DR.Plans.Remade(R.fam, R.code)
    if v then
      R.code, R.at, R.upto, R.skip, R.pre = v, 1, nil, nil, PC.Adapt.Pre(v)
      DR.Only.Install("next part")
      return false
    end
  end
  if PC.Left(R) <= 0 then return DR.Only.Finish(format("plan %s: all %d steps done", tostring(R.name or "code"),
    #R.code.steps)) end
  if not Nav:Current() then DR.Only.Install("next part") end
  return false
end

-- A route's steps as code entries (the plan, /dr only or a custom plan running now): {v, name, order, steps}
local function routeEntry(s)
  local t = s.type
  local e
  if t == "ACCEPT" then e = { t = "accept", q = s.q }
  elseif t == "COMPLETE" then e = s.q and { t = "objective", q = s.q } or nil
  elseif t == "TURNIN" then e = { t = "turnin", q = s.q }
  elseif t == "RUN" or t == "GETFP" then e = { t = "goto", name = s.name }
  elseif t == "DUNGEON" then e = { t = "dungeon", name = s.name, key = s.key, quests = s.quests, needs = s.needs }
  elseif t == "CRAFT" then e = { t = "craft", item = s.item or (type(s.get) == "table" and s.get[1]) or nil,
    n = s.count or s.getN, prof = s.prof, text = s.item == nil and s.note or nil }
  elseif t == "BUY" then e = { t = "buy", item = s.item, n = s.count, npc = s.npc, from = s.ah and "ah" or nil }
  elseif t == "TRAIN" then e = { t = "train", npc = s.npc, name = s.name, prof = s.prof }
  elseif t == "BIND" then e = { t = "bind", at = s.at, npc = s.npc }
  elseif t == "HEARTH" then e = { t = "hearth", to = s.to }
  elseif t == "FLY" and s.mode ~= "boat" then e = { t = "fly", to = s.to, npc = s.npc, dest = s.dest }
  elseif t == "GRIND" then e = { t = "grind", level = s.level or tonumber(tostring(s.note or ""):match("[Uu]ntil (%d+)")),
    mobs = s.mobs }
  elseif t == "NOTE" then e = { t = "note", text = s.note or s.name }
  end
  if t == "GETFP" and s.till then e.npc = s.npc elseif t == "GRIND" and s.rep and s.till then e.name, e.each = s.name, s.rep[3] end
  if e and t ~= "NOTE" then e.hint, e.till = s.hint, s.till end
  if e and hasPos(s) and t ~= "HEARTH" and t ~= "NOTE" then e.map, e.x, e.y = s.map, s.x, s.y end
  return e
end
PC.RouteEntry = routeEntry

function PC.FromRoute(steps, name)
  local out = {}
  for _, s in ipairs(steps or {}) do
    local e = type(s) == "table" and not s.adhoc and routeEntry(s)
    if e and QUEST[e.t] and not tonumber(e.q) then e = nil end
    if e then out[#out + 1] = e end
  end
  if #out == 0 then return nil end
  return { v = PC.VERSION, name = name, order = "given", steps = out } -- (#911: the planner's order already)
end
