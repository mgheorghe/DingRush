-- Plan codes (#857): a DRP1 text holds a whole plan as ordered steps (quests, places, dungeons, crafts, buys...),
-- played by the task pool (route/PlanPoolRun.lua, #1338), a window of steps at a time. Format: docs/WEBSITE.md
-- "DRP1 payload"; the store and /dr plan's words: PlanCodeStore.lua; travel hints and milestones: PlanCodeAdapt.lua.
local _, DR = ...
local Nav = DR.Nav
local PC = {}
DR.PlanCode = PC

local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local say, hasPos = Nav._.say, Nav._.hasPos

PC.KIND = "DRP1"
PC.VERSION = 1
local K = {
  WINDOW = 80,       -- route steps one install holds; the next part goes in when the route runs out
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
  fly = true, grind = true, note = true, fetch = true } -- (fetch: #1331, PlanCodeAdapt.lua)
PC.OTHER = OTHER

-- #1224: what a plan's goal tests and what a dungeon step needs, each kind with its fields (tools/plancode.py GOALS, NEEDS)
PC.GOALS = { item = { "item" }, quest = { "q" }, skill = { "prof", "rank" }, rep = { "faction", "standing" },
  level = { "level" }, quests = {}, -- quests (#1236): { quests = {id}, taken = {id} }
  fp = { "name" }, taxi = { "map" }, -- (#1239: a flight point, all of a continent)
  all = {} } -- (#1331: { of = {goal, ...} }, every one of them)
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
  if g.t == "all" then -- #1331
    if type(g.of) ~= "table" or #g.of == 0 then return what .. " (all) has no tests" end
    for _, x in ipairs(g.of) do
      local bad = badGoal(x, what)
      if bad then return bad end
    end
  end
  return nil
end
local function badExtras(v)
  local bad = v.goal ~= nil and badGoal(v.goal, "the plan's goal") or nil
  if bad then return bad end
  for i, e in ipairs(v.steps) do
    bad = e.till ~= nil and badGoal(e.till, format("step %d's end", i)) or nil -- #1239
    if bad then return bad end
    if e.hint ~= nil and type(e.hint) ~= "string" then return format("step %d has a hint that is no text", i) end
    if e.why ~= nil and type(e.why) ~= "string" then return format("step %d has a reason that is no text", i) end -- #1335
    if e.after ~= nil and type(e.after) ~= "table" then return format("step %d waits for no list of steps", i) end
    for _, n in ipairs(e.after or {}) do
      if type(n) ~= "number" or not v.steps[n] or n == i then return format("step %d waits for step %s, which is no other step", i, tostring(n)) end
    end
    if e.bring ~= nil and type(e.bring) ~= "table" then return format("step %d needs with it what is no list", i) end -- #1336
    for _, b in ipairs(e.bring or {}) do
      if type(b) ~= "table" or type(b.t) ~= "string" then return format("step %d has an item need that is none", i) end
      if b.t == "item" and (tonumber(b.item) or 0) <= 0 then return format("step %d needs an item with no id", i) end
      if (b.t == "gold" or b.n ~= nil) and (tonumber(b.n) or 0) <= 0 then return format("step %d needs none of its %s", i, b.t) end
    end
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
  if v.steps == nil and type(v.goal) == "table" then v.steps = {} end -- (#1582: a goal alone is a whole plan)
  if type(v.steps) ~= "table" or #v.steps == 0 and type(v.goal) ~= "table" then return "payload", MESSAGES.payload end
  if v.via ~= nil and type(v.via) ~= "string" then return "payload", "the way to try first is no word" end
  for i, e in ipairs(v.steps) do
    if type(e) ~= "table" or type(e.t) ~= "string" then return "payload", format("step %d is not a step", i) end
    if QUEST[e.t] and not tonumber(e.q) then return "payload", format("step %d (%s) has no quest id", i, e.t) end
    local it = e.t == "fetch" and (type(e.items) == "table" and e.items or {}) -- #1331
    for k = 1, it and math.max(#it, 1) or 0 do
      if type(it[k]) ~= "table" or (tonumber(it[k].item) or 0) <= 0 then return "payload", format("step %d (fetch) names no item", i) end
    end
  end
  local bad = badExtras(v)
  if bad then return "payload", bad end
  return nil
end

-- #1582: what a plan plays: its steps, and the goal quest's own step when none hands it in
function PC.Full(v)
  local g = type(v) == "table" and v.goal
  if g and #v.steps == 0 and (g.t == "rep" or g.t == "skill") and not PC.GoalMet(g) then -- (#1583: its maker's steps)
    local out = {}
    for k, x in pairs(v) do out[k] = x end
    out.steps = DR.PlanSub.GoalSteps(g) or v.steps
    return out
  end
  if not (g and g.t == "quest") then return v end
  for _, e in ipairs(v.steps) do if (e.t == "quest" or e.t == "turnin") and tonumber(e.q) == tonumber(g.q) then return v end end
  local out, steps = {}, {}
  for k, x in pairs(v) do out[k] = x end
  for i, e in ipairs(v.steps) do steps[i] = e end
  steps[#steps + 1] = { t = "quest", q = tonumber(g.q) }
  out.steps = steps
  return out
end

-- #1582: why a goal with no step has no way yet (an item's ways: route/PlanWays.lua)
function PC.NoWay(g)
  return format("the way to %s is not worked out yet", PC.GoalText(g) or "its goal")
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
  local n = id and DR.ItemInfo(id)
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
  if t == "item" then return PC.WithYou(g.item) >= (tonumber(g.n) or 1) -- (#1331: bags, worn, keyring)
  elseif t == "all" then
    for _, x in ipairs(type(g.of) == "table" and g.of or {}) do if not PC.GoalMet(x) then return false end end
    return type(g.of) == "table" and #g.of > 0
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

-- #1331: goal g tests kind (an "all" goal: one of its parts does)
function PC.GoalIs(g, kind)
  if type(g) ~= "table" then return false end
  if g.t == kind then return true end
  for _, x in ipairs(g.t == "all" and type(g.of) == "table" and g.of or {}) do if x.t == kind then return true end end
  return false
end

-- Goal g in words: "Drakefire Amulet in your bags", "Mining 300"
function PC.GoalText(g)
  local t = type(g) == "table" and g.t
  if t == "all" then
    local out = {}
    for _, x in ipairs(type(g.of) == "table" and g.of or {}) do out[#out + 1] = PC.GoalText(x) end
    return #out > 0 and table.concat(out, ", ") or nil
  elseif t == "item" then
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
    if DR.Sides then DR.Sides.Place(a) end -- #1325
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
  elseif t == "fetch" then return PC.Fetch.Def(e) -- #1331
  end
  return { type = "NOTE", name = format("unknown step %q", tostring(t)), note = "made by a newer DingRush? update it" }
end

-- Does item start quest q
local function starts(q, item)
  local D = DR.Data and DR.Data.Quests and DR.Data.Quests()
  local ok, by = pcall(function() return D.Get(q, "startedBy")[3] end)
  for _, i in pairs(ok and type(by) == "table" and by or {}) do if tonumber(i) == item then return true end end
  return false
end
PC.Starts = starts

-- The quests these entries hand in themselves: { [q] = true }, onto out; "raid": what starts it drops in a raid of theirs that
-- asks for a key, so who has it has done what comes before it (7490, the Head of Onyxia)
function PC.OwnQuests(entries, out)
  out = out or {}
  for _, e in ipairs(entries) do
    local q = (e.t == "quest" or e.t == "turnin") and tonumber(e.q)
    if q then out[q] = out[q] or true end
  end
  for _, e in ipairs(entries) do
    local d = e.t == "dungeon" and dungeon(e.name or e.key)
    local key = d and d.kind == "raid" and _G.DingRushDungeons.maps[d.key].key
    for _, n in ipairs(key and type(e.needs) == "table" and e.needs or {}) do
      for _, w in ipairs(type(n.who) == "table" and n.who or { n }) do
        local q = tonumber(w.q)
        if n.item and out[q or 0] and starts(q, tonumber(n.item)) then out[q] = "raid" end
      end
    end
  end
  return out
end

-- Entry e's route defs (quest kinds through Goto.QuestDefs; a position in the entry places its own step). own: OwnQuests
function PC.Defs(e, own)
  local mode = QUEST[e.t]
  local hint = type(e.hint) == "string" and e.hint:gsub("%s+", " ") or nil -- #1224: rides on the step itself
  if not mode then
    local a = PC.Def(e)
    if a.type ~= "NOTE" then a.hint, a.till = hint, type(e.till) == "table" and e.till or a.till end
    if e.bring then DR.PlanPool.Items.Attach(e, { a }) end -- #1336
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
  if e.bring then DR.PlanPool.Items.Attach(e, out) end -- #1336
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

-- The route steps of run R, a plan code's: the pool's (#1338); a run saved before that joins the pool first
function PC.Build(R)
  if not R.pool then DR.PlanPool.Adopt(R) end
  return DR.PlanPool.Route(R)
end

-- #1337: entry e done by its step test (PC.Adapt.EntryDone), read only: what the test latches goes into a throwaway
-- copy of run R's record (no R: a code that is not running, v)
function PC.Done(e, R, v)
  local live, had = DingRushLog.lpOnly, {}
  for k, v in pairs(R and type(R.had) == "table" and R.had or {}) do had[k] = v end
  DingRushLog.lpOnly = { had = had }
  local ok, done = pcall(PC.Adapt.EntryDone, e, v)
  DingRushLog.lpOnly = live
  return ok and done and true or false
end

-- Entry i of run R is behind you: passed by the route, or done ahead by its test
function PC.StepDone(R, i)
  local e = R.code.steps[i]
  return i < (R.at or 1) or (e.over and true) or PC.Done(e, R)
end

-- #1337: a code read against the game, nothing saved: {total, done, left, sec, rows = {{state, e, why, way, wayWhy, reason}}} and
-- what PC.LookWay adds (#1580): state, reason, shut (why it is not possible now, #1577), part, waits; ways (Pool.Ways.Look); subGoals (#1583, PlanSub.List)
function PC.Look(v)
  local ways
  v, ways = DR.PlanPool.Ways.Look(PC.Full(v)) -- #1582, #1581
  local own, done, out = PC.OwnQuests(v.steps), {}, { total = #v.steps, done = 0, rows = {}, ways = ways, goalWay = ways and ways.line and ways or nil }
  local need = DR.PlanPool.Items.Look(v) -- #1336
  out.gold = need.gold
  for i, e in ipairs(v.steps) do
    local r = { e = e, state = "left" }
    if PC.Done(e, nil, v) then
      r.state, done[i], out.done = "done", true, out.done + 1
    else
      r.why = PC.WhyNot(e, own) or need.miss[i]
      r.way, r.wayWhy, r.reason = PC.Way(e, own) -- #1580
      if r.way == "shut" then r.why = r.wayWhy end
      if r.why then r.state = "wait" end
    end
    out.rows[i] = r
  end
  PC.LookWay(v, out)
  out.subGoals = DR.PlanSub.List(v, own, done, ways and ways.way) -- (#1583: what the router adds that is no quest, with its time)
  local ok, est = pcall(PC.Time.Estimate, { code = v, at = 1 }, nil, nil, done)
  out.left, out.sec = out.total - out.done, ok and est.left or 0
  return out
end

-- The steps left of run R, as the import window counts them: a pool's tasks by the lines they come from
function PC.Left(R)
  PC.Sync(R)
  if R.pool then return DR.PlanPool.LeftLines(R) end
  local n = 0
  for i = R.at or 1, #R.code.steps do if not PC.StepDone(R, i) then n = n + 1 end end
  return n
end

-- "22 left, about 5 h"
function PC.LeftText(n, sec)
  local T = PC.Time
  return format("%d left%s", n, (sec or 0) >= 30 and (", about " .. T.About(sec)) or "")
end

local function leftNow(R)
  PC.Sync(R)
  local ok, est = pcall(PC.Time.Est, R)
  return PC.LeftText(PC.Left(R), ok and est.left or 0)
end

function PC.Line(R)
  local words, whole = nil, nil
  if R.pool then words, whole = DR.PlanPool.Shut.Line() end -- #1577
  if words then return format("Plan %s: %s%s - /dr plan stop to end it", tostring(R.name or "code"), whole and "" or leftNow(R) .. "; ", words) end
  return format("Plan %s: %s - /dr plan stop to end it", tostring(R.name or "code"), leftNow(R))
end

-- One entry in words: "turnin Oi!", "craft 5x Steel Plate Helm"
function PC.Words(e)
  if QUEST[e.t] then
    local q = tonumber(e.q)
    return format("%s %s", e.t, tostring(Nav.QuestName(q) or ("quest " .. q)))
  end
  local d = PC.Def(e)
  if d.fetch then return d.name end
  local _, what = Nav:StepTitle(d)
  return format("%s %s", e.t, tostring(what or ""))
end

function PC.Status(R)
  local one, st = DR.PlanPool.Lone(), R.pool and DR.PlanPool.State()
  say(format("plan %s: %s%s", tostring(R.name or "code"), leftNow(R),
    PC.Routed(one and one.v or R.code) and " (the router orders them)" or ", in the code's order"))
  for _, p in ipairs(st and st.plans or { { v = R.code } }) do
    local goal = PC.GoalText(p.v.goal)
    if goal then say("  goal: " .. goal) end
    local words = p.pid and DR.PlanPool.Shut.Words(DR.PlanPool.Get(), p.pid) -- #1577
    if words then say("  " .. tostring(p.name) .. " " .. words) end
  end
  local shown, more = 0, 0
  for i = R.at or 1, #R.code.steps do
    if not PC.StepDone(R, i) then
      if shown < 5 then
        say("  " .. PC.Words(R.code.steps[i]))
        shown = shown + 1
      else more = more + 1 end
    end
  end
  if more > 0 then say(format("  ... %d more", more)) end
end

-- Run payload v (name: how it is called): saved under its name and ticked (#1338). -> the route steps in now (0: it
-- waits, or nothing is left), or nil and why
function PC.Run(v, name)
  local text, why = PC.Encode(v)
  if not text then return nil, why end
  if PC.GoalMet(v.goal) then return nil, "its goal is reached already: " .. PC.GoalText(v.goal) end
  return PC.RunText(text, name or v.name)
end

-- Nav ran out of steps or a quest was done: the next window, or the end. -> true when the plan ended
function PC.Next(R)
  if R.pool then return DR.PlanPool.Next(R) end -- #1230
  DR.Only.Install("next part") -- (saved before #1338: it joins the pool)
  return DingRushLog.lpOnly ~= R
end

-- A route's steps as code entries (the plan, /dr only or a custom plan running now): {v, name, order, steps}
local function routeEntry(s)
  local t = s.type
  local e
  if t == "ACCEPT" then e = { t = "accept", q = s.q }
  elseif t == "COMPLETE" then e = s.q and { t = "objective", q = s.q } or nil
  elseif t == "TURNIN" then e = { t = "turnin", q = s.q }
  elseif t == "RUN" and s.fetch then e = { t = "fetch", items = s.fetch, text = s.note ~= s.name and s.note or nil } -- #1331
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
  if e and s.said ~= nil then e.hint = s.said or nil end -- (#1336: the author's words, not what we added)
  if e and s.need then e.need, e.feeds = true, s.feeds end
  if e and hasPos(s) and t ~= "HEARTH" and t ~= "NOTE" and not (s.fetch and not s.fixed) then e.map, e.x, e.y = s.map, s.x, s.y end
  return e
end
PC.RouteEntry = routeEntry

function PC.FromRoute(steps, name)
  local out = {}
  for _, s in ipairs(steps or {}) do
    local e = type(s) == "table" and not s.adhoc and routeEntry(s)
    if e and QUEST[e.t] and not tonumber(e.q) then e = nil end
    if e then e.need, e.feeds = nil, nil end -- (#1336: a step like any other in a plan of its own)
    if e then out[#out + 1] = e end
  end
  if #out == 0 then return nil end
  return { v = PC.VERSION, name = name, order = "given", exported = true, steps = out } -- (#911: the planner's order already; #1335)
end
