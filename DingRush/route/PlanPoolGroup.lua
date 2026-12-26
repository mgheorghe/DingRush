-- Group steps (#1233): a plan's dungeon run waits for a group; "I have a group" or walking in makes it NOW.
-- Saved: DingRushLog.lpPlans.group = { key, how = "said"|"inside", seen = been inside, out = time left it }.
local _, DR = ...
local Nav, PC, Pool = DR.Nav, DR.PlanCode, DR.PlanPool
local G = { K = { OUT_SEC = 180 } } -- a step outside shorter than this keeps the run NOW
DR.PlanGroup = G
local K = G.K

local format, tonumber, tostring, type, next, pairs, ipairs, pcall = string.format, tonumber, tostring, type, next, pairs, ipairs, pcall
local floor, min, max, concat = math.floor, math.min, math.max, table.concat

local function run()
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  return type(R) == "table" and type(R.code) == "table" and R or nil
end
local function state()
  local S = type(DingRushLog) == "table" and DingRushLog.lpPlans
  return type(S) == "table" and type(S.group) == "table" and S.group or nil
end
local function keep(g)
  local S = DingRushLog.lpPlans
  if type(S) ~= "table" then S = { v = 1, on = {} }; DingRushLog.lpPlans = S end
  S.group = g
end

-- The key of the dungeon whose run you have a group for, or nil
function G.Key() local g = state(); return g and g.key or nil end

-- The dungeon runs still to do, in route order: the pool's DUNGEON tasks (one plan alone: a pool of one)
function G.Runs()
  local out, P = {}, run() and Pool.Get()
  for _, x in ipairs(P and P.tasks or {}) do if x.type == "DUNGEON" then out[#out + 1] = x end end
  return out
end

local function entry(key)
  local D = DR.Dungeon
  return D and D.Entry and D.Entry(key) or nil
end
local function nameOf(key) local e = entry(key); return e and e.name or tostring(key) end

local function count(item)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  return f and tonumber(DR.Plain(f(item))) or 0
end

-- One need of a run: true done, false open, nil when nothing can tell (a kill no quest or item counts)
function G.NeedDone(n)
  local quests, all = 0, true
  for _, w in ipairs(type(n.who) == "table" and n.who or {}) do
    if w.q then quests = quests + 1; if not Pool.Runs.Met(w.q) then all = false end end
  end
  if quests > 0 then return all end
  if n.q then return Pool.Runs.Met(n.q) end
  if n.item then return count(n.item) >= (tonumber(n.n) or 1) end
  return nil
end

-- A run step's needs: false while one is open, true when all are done, else nil
function G.NeedsDone(s)
  local needs = type(s) == "table" and s.lpOnly and s.needs
  if type(needs) ~= "table" or #needs == 0 then return nil end
  local all = true
  for _, n in ipairs(needs) do
    local d = G.NeedDone(n)
    if d == false then return false end
    if d == nil then all = nil end
  end
  return all
end

-- A stop with no quest (a place, a buy) written after a waiting run's line by every plan that wants it
local function follows(x, runs)
  if x.q or x.type == "DUNGEON" or not (x.plans and x.plans[1] and x.lines) then return false end
  for _, pid in ipairs(x.plans) do
    local after = false
    for _, r in ipairs(runs) do
      local a, b = r.lines and r.lines[pid], x.lines[pid]
      if a and b and b[1] > a[1] then after = true end
    end
    if not after then return false end
  end
  return true
end

-- The tasks that wait for a group, by pk: the runs (held: yours, apart) and what comes after them
local function waits(tasks, held)
  local late, runs = {}, {}
  for _, x in ipairs(tasks) do if x.type == "DUNGEON" and x ~= held then late[x.pk], runs[#runs + 1] = true, x end end
  for _, x in ipairs(tasks) do if x ~= held and follows(x, runs) then late[x.pk] = true end end
  local more = true
  while more do
    more = false
    for _, x in ipairs(tasks) do
      if not late[x.pk] and x ~= held then
        for k in pairs(x.after or {}) do if late[k] then late[x.pk], more = true, true break end end
      end
    end
  end
  return late
end

-- The pool's tasks: your group's run first, what you can do alone next, the runs that wait and what follows them last
function G.Arrange(tasks)
  local g, held = state(), nil
  for _, x in ipairs(g and tasks or {}) do
    if x.type == "DUNGEON" and x.key == g.key then held = x break end
  end
  if g and not held then keep(nil) end -- (its run is done, or its plan is off)
  local late, out = waits(tasks, held), {}
  if held then out[1] = held end
  for _, x in ipairs(tasks) do if x ~= held and not late[x.pk] then out[#out + 1] = x end end
  for _, x in ipairs(tasks) do if late[x.pk] then out[#out + 1] = x end end
  return out
end

-- A window of arranged tasks in route order: Pool.Order's, with every waiting run after all you can do alone (so the
-- solo stops end near its door), and your group's run in front
function G.Order(window)
  local key = G.Key()
  local held = window[1] and window[1].type == "DUNGEON" and window[1].key == key and window[1] or nil
  local late, solo, byKey, req = waits(window, held), {}, {}, {}
  for _, x in ipairs(window) do if x ~= held and not late[x.pk] then solo[#solo + 1] = x.pk end end
  for _, x in ipairs(window) do
    if x ~= held then
      byKey[x.pk] = x
      if x.type == "DUNGEON" then
        local y = {}
        for k, v in pairs(x) do y[k] = v end
        y.after = {}
        for k in pairs(x.after or {}) do y.after[k] = true end
        for _, k in ipairs(solo) do y.after[k] = true end
        x = y
      end
      req[#req + 1] = x
    end
  end
  local from = held and Nav._.hasPos(held) and { map = held.map, x = held.x, y = held.y } or nil
  local out = { held }
  for _, x in ipairs(Pool.Order({ tasks = req, from = from })) do out[#out + 1] = byKey[x.pk] end
  return out
end

-- A run with no quest to tell that nav has passed stays passed: it was moved ahead of its place in the code
local function passed(steps, R, key)
  local r, n = Nav.route, DingRushLog.nav
  if not (r and r.made == R.made and type(n) == "table") then return false end
  for j = 1, (tonumber(n.step) or 1) - 1 do
    local s = Nav.steps[j]
    if s and s.type == "DUNGEON" and s.key == key and not s.quests and s.pcI then
      R.skip = type(R.skip) == "table" and R.skip or {}
      R.skip[PC.Adapt.SkipKey(s.pcI, s)] = true
      for i = #steps, 1, -1 do if steps[i].type == "DUNGEON" and steps[i].key == key then table.remove(steps, i) end end
      return true
    end
  end
  return false
end

-- One plan alone runs as its own code: its route steps with your group's run in front, its travel hints dropped
function G.Front(steps, R)
  local g = state()
  if not (g and R and not R.pool) then return steps end
  if passed(steps, R, g.key) then keep(nil) return steps end
  local at
  for i, s in ipairs(steps) do if s.type == "DUNGEON" and s.key == g.key then at = i break end end
  local a
  if at then
    a = table.remove(steps, at)
    while at > 1 and steps[at - 1].pcHint do at = at - 1; table.remove(steps, at) end
  else
    for i, e in ipairs(R.code.steps) do
      local d = e.t == "dungeon" and PC.Def(e)
      if d and d.key == g.key and not Nav:Satisfied(d, false, nil) then
        a = PC.Def(e)
        a.pcI, a.lpOnly = i, true
        break
      end
    end
  end
  if a then table.insert(steps, 1, a) end
  return steps
end

local function reorder(why, line)
  local R = run()
  if not R then return end
  if not R.pool then PC.Adapt.KeepSkips(R) end
  local was = line and DR.PlanHold.Left()
  DR.Only.Install(why)
  local now = was and DR.PlanHold.Left()
  if now and was - now >= 60 then line = format("%s Saves %d min.", line, floor((was - now) / 60 + 0.5)) end
  if line then DR.Print(line) end
end

local function openQuests(x)
  local out = {}
  for _, q in ipairs(x.wants or {}) do
    if not (Nav._.inLog(q) or Nav._.turnedIn(q)) then out[#out + 1] = tostring(Nav.QuestName(q) or ("quest " .. q)) end
  end
  return out
end

-- You have a group for dungeon key: its run becomes NOW. -> true, or false and why
function G.Set(key, how)
  local found
  for _, x in ipairs(G.Runs()) do if x.key == key then found = x break end end
  if not found then return false, "no active plan needs a run of " .. nameOf(key) end
  if G.Key() == key then
    state().how = how or "said"
    return true
  end
  keep({ key = key, how = how or "said", seen = how == "inside" or nil })
  local missed = how ~= "inside" and openQuests(found) or {}
  local line = how == "inside" and format("New order: you are in %s, so its run is NOW.", nameOf(key))
    or format("New order: your group for %s is ready.", nameOf(key))
  if #missed > 0 then line = line .. " Not in your log yet: " .. concat(missed, ", ") .. "." end
  reorder("group", line)
  return true
end

-- The run waits for a group again. quiet: nothing was NOW for it
function G.Clear(why)
  local g = state()
  if not g then return false end
  keep(nil)
  local still
  for _, x in ipairs(G.Runs()) do if x.key == g.key then still = true end end
  if still then reorder("group off", format("New order: %s needs a group%s.", nameOf(g.key), why or "")) end
  return true
end

local function inside()
  local D = DR.Dungeon
  local e = D and D.Here and D:Here()
  return e or nil
end

local pending
local function later(sec)
  if pending then return end
  pending = true
  C_Timer.After(sec, DR.Safe("plan group later", function() pending = nil; G.Look() end))
end

-- Where you are: walking into a dungeon a plan needs makes its run NOW; left with it open for OUT_SEC, it waits again
function G.Look()
  if not run() then return end
  local here, g = inside(), state()
  if here then
    local inst, pick = tonumber(here.instance), nil
    for _, x in ipairs(G.Runs()) do
      local e = entry(x.key)
      if x.key == here.key or (inst and e and tonumber(e.instance) == inst) then
        if g and x.key == g.key then pick = x.key break end -- (wings share an instance: yours stays)
        if not pick or x.key == here.key then pick = x.key end
      end
    end
    if pick then
      G.Set(pick, "inside")
      local now = state()
      if now then now.seen, now.out = true, nil end
    end
  elseif g and g.seen then
    if UnitIsDeadOrGhost and DR.Plain(UnitIsDeadOrGhost("player")) then g.out = nil return end -- (PLAYER_UNGHOST looks again)
    g.out = g.out or time()
    local left = g.out + K.OUT_SEC - time()
    if left > 0 then later(left + 1) else G.Clear(" again") end
  end
end

-- "I have a group" from the card or /dr plans group <dungeon>; "off" takes it back
function G.Command(text)
  text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local low, runs = text:lower(), G.Runs()
  if low == "off" or low == "no" then
    if not G.Clear() then DR.Print("plans: no run has a group") end
    return
  end
  local hit
  for _, x in ipairs(runs) do
    local name = nameOf(x.key):lower()
    if low ~= "" and (name == low or tostring(x.key):lower() == low) then hit = x.key break end
    if low ~= "" and not hit and name:find(low, 1, true) then hit = x.key end
  end
  if not hit and low == "" and #runs == 1 then hit = runs[1].key end
  if not hit then
    local names = {}
    for _, x in ipairs(runs) do names[#names + 1] = nameOf(x.key) end
    DR.Print(#names == 0 and "plans: no active plan needs a dungeon run"
      or "plans: /dr plans group <dungeon> - " .. concat(names, ", ") .. "; off takes it back")
    return
  end
  local ok, why = G.Set(hit, "said")
  if not ok then DR.Print("plans: " .. tostring(why)) end
end

-- " · needs a group" after a plan's run step, wherever its name is shown
function G.Title(s)
  local name = s.name or "dungeon"
  if not s.lpOnly or not run() then return name end
  return name .. " \194\183 " .. (G.Key() == s.key and "your group" or "needs a group")
end

-- What is left to do alone: -> stops, seconds (nil: not priced), their names
function G.Meanwhile()
  local P = run() and Pool.Get()
  if not P then return 0 end
  local late = waits(P.tasks)
  for _, x in ipairs(P.tasks) do if x.type == "DUNGEON" then late[x.pk] = true end end
  local steps, names = {}, {}
  for _, x in ipairs(P.tasks) do
    local e = not late[x.pk] and PC.RouteEntry(x)
    if e then
      steps[#steps + 1] = e
      names[#names + 1] = tostring(x.name or x.q and Nav.QuestName(x.q) or x.type)
    end
  end
  local ok, left = pcall(DR.Plans.Count, { steps = steps })
  if not (ok and left) then return 0 end
  return left.stops, left.sec, names
end

local function look() G.Look() end
for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do
  -- (nav sees a dungeon left 2 s after the event: look after it)
  DR:On(ev, function() C_Timer.After(3, DR.Safe("plan group", look)) end)
end
for _, ev in ipairs({ "PLAYER_UNGHOST", "PLAYER_ALIVE" }) do DR:On(ev, DR.Safe("plan group", look)) end
