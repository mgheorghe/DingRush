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
}
PC.K = K

-- The step kinds: quest ones expand through Goto.QuestDefs (mode), the rest are one route step.
local QUEST = { quest = "objective", pickup = "start", accept = "start", objective = "objective", turnin = "turnin" }
PC.QUEST = QUEST
local OTHER = { ["goto"] = true, dungeon = true, craft = true, buy = true, train = true, bind = true, hearth = true,
  fly = true, grind = true, note = true }
PC.OTHER = OTHER

local MESSAGES = {
  payload = "the code holds no plan (no steps)",
  newer = "this plan code was made by a newer version of DingRush or the site: update the addon",
  long = "the code is too long",
}

-- A payload's problems: nil when it is a plan, else a code and message. Unknown step kinds are kept (shown as notes).
function PC.Validate(v)
  if type(v) ~= "table" then return "payload", MESSAGES.payload end
  if (tonumber(v.v) or 0) > PC.VERSION then return "newer", MESSAGES.newer end
  if type(v.steps) ~= "table" or #v.steps == 0 then return "payload", MESSAGES.payload end
  for i, e in ipairs(v.steps) do
    if type(e) ~= "table" or type(e.t) ~= "string" then return "payload", format("step %d is not a step", i) end
    if QUEST[e.t] and not tonumber(e.q) then return "payload", format("step %d (%s) has no quest id", i, e.t) end
  end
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

-- A dungeon by name or key ({key, name, map, x, y}) from the dungeon list, or nil
local function dungeon(name)
  local D = _G.DingRushDungeons
  local want = tostring(name or ""):lower()
  for _, d in ipairs(type(D) == "table" and type(D.list) == "table" and D.list or {}) do
    if type(d) == "table" and (tostring(d.name or ""):lower() == want or tostring(d.key or ""):lower() == want) then
      return d
    end
  end
  return nil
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
    return pos(e, { type = "RUN", name = e.name or e.text, radius = tonumber(e.radius) or 15, note = e.text })
  elseif t == "dungeon" then
    local d = dungeon(e.name or e.key) or {}
    local a = { type = "DUNGEON", name = e.name or d.name, key = e.key or d.key, map = d.map, x = d.x, y = d.y,
      quests = type(e.quests) == "table" and e.quests or nil, note = e.text or "run it, then leave" }
    return pos(e, a)
  elseif t == "craft" then
    local id = tonumber(e.item)
    local name = format("%dx %s", n, itemName(id, e))
    return pos(e, { type = "CRAFT", item = id, count = n, get = id and { id } or nil, getN = n, name = name,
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
    return pos(e, { type = "GRIND", level = lv, name = e.name, mobs = type(e.mobs) == "table" and e.mobs or nil,
      radius = tonumber(e.radius), note = e.text or (lv and format("grind until %d", lv)) or "grind" })
  elseif t == "note" then
    return { type = "NOTE", name = tostring(e.text or ""), note = tostring(e.text or "") }
  end
  return { type = "NOTE", name = format("unknown step %q", tostring(t)), note = "made by a newer DingRush? update it" }
end

-- Entry e's route defs (quest kinds through Goto.QuestDefs; a position in the entry places its own step).
function PC.Defs(e)
  local mode = QUEST[e.t]
  if not mode then return { PC.Def(e) } end
  local q = tonumber(e.q)
  local G = DR.Goto
  local list = G and G.QuestDefs and G.QuestDefs(q, mode) or {}
  if type(list) ~= "table" then return {} end
  local own = e.t == "objective" and "COMPLETE" or (e.t == "turnin" and "TURNIN") or (mode == "start" and "ACCEPT")
  local out = {}
  for _, a in ipairs(list) do
    if not (e.t == "objective" and a.type == "TURNIN" and a.q == q) then
      if a.type == own and a.q == q then pos(e, a) end
      if e.text and a.q == q then a.note = e.text end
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
  local code = R.code
  local entries = code.steps
  PC.Sync(R)
  local past = PC.Adapt.LastDone(R)
  local defs, byKey, pend, skip = {}, {}, {}, type(R.skip) == "table" and R.skip or {}
  local i = R.at or 1
  while i <= #entries and #defs < K.WINDOW do
    local e = entries[i]
    local hint = PC.Hint(e)
    local added, dup = 0, 0
    for _, a in ipairs((hint and i < past) and {} or PC.Defs(e)) do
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
    PC.Routed(R.code) and " (the router orders them between milestones)" or ", in the code's order"))
  local from = R.at or 1
  for i = from, min(#R.code.steps, from + 4) do say(format("  %d. %s", i, PC.Words(R.code.steps[i]))) end
  if from + 4 < #R.code.steps then say(format("  ... %d more", #R.code.steps - from - 4)) end
end

-- Run payload v (name: how it is called): it becomes the route. -> the step count, or nil and why
function PC.Run(v, name)
  local code, why = PC.Validate(v)
  if code then return nil, why end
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
  elseif t == "DUNGEON" then e = { t = "dungeon", name = s.name, key = s.key, quests = s.quests }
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
