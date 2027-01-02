-- The task pool, part 3 (#1230): the run. DingRushLog.lpPlans.pool holds the plans and what is done; the run record
-- (DingRushLog.lpOnly, pool = true) plays the pool as one code made anew on each install. Shapes: docs/PLANPOOL.md.
local _, DR = ...
local Nav, PC, Pool = DR.Nav, DR.PlanCode, DR.PlanPool

local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local min = math.min
local inLog, turnedIn, objectivesDone = Nav._.inLog, Nav._.turnedIn, Nav._.objectivesDone
local NONE = {}
local OWN = { after = true, lines = true, lead = true, want = true, entry = true, nospot = true, givers = true, added = true } -- a task's fields the route step leaves out

local function run()
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  return type(R) == "table" and type(R.code) == "table" and R or nil
end
-- The saved pool { v, plans, held, skip }, or nil
function Pool.State()
  local S = type(DingRushLog) == "table" and DingRushLog.lpPlans
  local st = type(S) == "table" and S.pool
  return type(st) == "table" and type(st.plans) == "table" and st or nil
end
function Pool.On() local R = run(); return R ~= nil and R.pool ~= nil and Pool.State() ~= nil end
function Pool.Holds(pid) return Pool.On() and Pool.Plan(Pool.State(), pid) ~= nil end

-- The one plan of the pool, when it holds no other; else nil
function Pool.Lone()
  local st = Pool.On() and Pool.State()
  return st and #st.plans == 1 and st.plans[1] or nil
end

function Pool.NewPlan(pid, name, v) return { pid = pid, name = name, v = PC.Full(v), done = {} } end

local function herePt()
  local m, x, y = DR.Pos()
  return m and x and y and { map = m, x = x, y = y } or nil
end

-- A run saved before #1338 (one code alone) as a plan: what it passed is done, what you skipped stays skipped (held and
-- skip into st)
local function fromRun(R, pid, name, st)
  local p = Pool.NewPlan(pid, name, R.code)
  PC.Adapt.KeepSkips(R)
  PC.Sync(R)
  local skip = type(R.skip) == "table" and R.skip or NONE
  for i, e in ipairs(R.code.steps) do
    if not PC.QUEST[e.t] then
      local a = PC.Def(e)
      if i < (R.at or 1) then
        p.done[i] = not PC.RunQuests(e) or nil
        if p.done[i] and not PC.Hint(e) and a.item and (a.type == "BUY" or a.type == "CRAFT") then
          local k = Pool.Key(a)
          st.held[k] = (st.held[k] or 0) + (tonumber(e.n) or 1)
        end
      elseif skip[PC.Adapt.SkipKey(i, a)] then p.done[i] = true end
    end
  end
  for k in pairs(skip) do
    local t, q = tostring(k):match("^%d+:(%u+):(%d+)$")
    if t and Pool.QUESTY[t] then st.skip[t .. ":" .. q] = true end
    local bank = tostring(k):match("NEED:BANK:.+$") -- (#1336: a bank stop you skipped)
    if bank then st.skip[bank] = true end
  end
  return p
end

-- Run R, saved before #1338, joins the pool as a plan of its own: its steps passed, its skips and its played time stay
function Pool.Adopt(R)
  local pid, name = DR.Plans.Own(R)
  local st, S, passed = { v = 1, plans = {}, held = {}, skip = {} }, DR.Plans.Store(), {}
  st.plans[1] = fromRun(R, pid, name, st)
  for i, e in ipairs(R.code.steps) do
    if i < (R.at or 1) or PC.Adapt.EntryDone(e, R.code) then
      local x = {}
      for k, v in pairs(e) do x[k] = v end
      x.over = true
      passed[#passed + 1] = x
    end
  end
  S.pool, S.on[pid] = st, S.on[pid] or R.t or time()
  R.pool, R.pids, R.name, R.at = true, { pid }, name, #passed + 1
  R.code = { v = PC.VERSION, name = name, order = "pool", steps = passed }
  for _, k in ipairs({ "made", "skip", "pre", "hand", "noMove", "upto", "range", "attune", "dungeon", "fam" }) do R[k] = nil end
end

-- What nav passed or skipped since the route went in, written to the pool: once per entry (e.over)
local function fold(R, st)
  local r, n = Nav.route, DingRushLog.nav
  if not (r and r.source == "code" and r.made == R.made and type(n) == "table") then return end
  local skipped, steps = {}, R.code.steps
  for _, j in ipairs(n.skipped or NONE) do skipped[j] = true end
  for j, s in ipairs(Nav.steps) do
    local e = s.pk and not s.pcHint and steps[s.pcI]
    if e and not e.over then
      if skipped[j] then st.skip[s.pk], e.over = true, true
      elseif j < (n.step or 1) and not Pool.QUESTY[s.type] and not s.quests then
        e.over = true
        Pool.LineDone(st, e)
      end
    end
  end
end

local function finished(e) return e.over or PC.Adapt.EntryDone(e) end

-- Task x as an entry of the code the run record holds
local function entryOf(x)
  local e = PC.RouteEntry(x) or { t = "note", text = tostring(x.name or x.type) }
  e.pk, e.plans, e.lines, e.want, e.sec = x.pk, x.plans, x.lines, x.want, x.sec
  e.open, e.takes = x.open, x.takes
  return e
end

local function stepOf(x, i)
  local s = {}
  for k, v in pairs(x) do if not OWN[k] then s[k] = v end end
  s.pcI, s.lpOnly = i, true
  return s
end

---------------------------------------------------------------- what can't be NOW
-- A task nav passes although it is not done (a hand-in whose accept you skipped, a skill that rises elsewhere) rests: it
-- stays in the pool and out of the route until a fact about it changes. rest: { of = the saved pool, at = { [pk] = its facts } }
local rest = { at = {} }

local function factsOf(P, pk)
  local x, out = P.byKey[pk], {}
  if not x then return nil end
  local function quest(q)
    out[#out + 1] = format("%s:%s%s%s%s", q, tostring(inLog(q)), tostring(turnedIn(q)), tostring(objectivesDone(q)), tostring(P.byKey["ACCEPT:" .. q] ~= nil))
  end
  if x.q then quest(x.q) end
  for _, q in ipairs(type(x.quests) == "table" and x.quests or NONE) do quest(q) end
  out[#out + 1] = tostring(x.q and DR.ProfGate and DR.ProfGate.Waits(x)) .. tostring(Nav:Satisfied(x, false))
  return table.concat(out, " ")
end

-- The tasks for the route now, and those that rest
local function awake(P, st, tasks)
  if rest.of ~= st then rest = { of = st, at = {} } end
  if not next(rest.at) then return tasks, NONE end
  for pk, was in pairs(rest.at) do if factsOf(P, pk) ~= was then rest.at[pk] = nil end end
  local up, down = {}, {}
  for _, x in ipairs(tasks) do local to = rest.at[x.pk] and down or up; to[#to + 1] = x end
  return up, down
end

-- The route just made ran out at once: its tasks rest. -> true when there were any
local function tire()
  local R, P, any = run(), Pool.Get(), false
  if not (P and R.pool) or Nav:Current() then return false end
  for _, s in ipairs(Nav.route and Nav.route.made == R.made and Nav.steps or NONE) do
    if s.pk and not s.pcHint then rest.at[s.pk], any = factsOf(P, s.pk), true end
  end
  return any
end

-- Why task x rests: what you skipped, else the reason of PC.Way (#1580), else what its state says
function Pool.Rests(pk) return rest.at[pk] ~= nil end
function Pool.RestWhy(x)
  local st, out = Pool.State(), x.q and not inLog(x.q)
  local name = tostring(x.q and Nav.QuestName(x.q) or x.name or x.type)
  local why = x.q and DR.ProfGate and DR.ProfGate.NoCraft(x.q)
  if why then return why end
  if out and st.skip["ACCEPT:" .. x.q] then return format("you skipped taking %s", name) end
  return out and select(2, PC.Way({ t = "quest", q = x.q }, (Pool.Get() or NONE).own)) or out and format("%s is not in your log", name) or name .. " can't be done yet"
end

-- The one step of a route whose tasks all rest: no place, done when one of them may be NOW again
local function restStep(st, x)
  local p, why = Pool.Plan(st, x.plans[1]), Pool.RestWhy(x)
  return { type = "NOTE", shut = true, rest = true, lpOnly = true, name = why,
    note = format("Plan %s waits: %s. /dr plan stop ends it.", tostring(p and p.name), why) }
end

-- Did a fact about a resting task change
function Pool.Woke()
  local P = Pool.Get()
  for pk, was in pairs(P and rest.at or NONE) do if factsOf(P, pk) ~= was then return true end end
  return false
end

local cache = {} -- { made, at, P }

-- The pool's next window as route steps, from where you are (PC.Build's answer for a pool); R.code made anew
function Pool.Route(R)
  local st = Pool.State()
  if not st then return {} end
  fold(R, st)
  local P = Pool.Givers.Build(st) -- #1416
  Pool.Givers.Place(P.tasks, herePt(), st) -- #1416
  PC.Fetch.Place(P.tasks, herePt()) -- #1331
  Pool.Givers.Guess(P, st) -- #1418
  local steps, msAt, all = {}, {}, true
  for i, e in ipairs(R.code.steps) do
    if finished(e) then
      steps[#steps + 1] = e
      if type(R.msAt) == "table" then msAt[#steps] = R.msAt[i] end
    end
  end
  R.msAt, R.msFrom = msAt, #steps + 1
  local at, window = #steps + 1, {}
  local tasks, resting = awake(P, st, DR.PlanGroup.Arrange(P.tasks)) -- #1233: runs that wait for a group go last
  for i = 1, min(#tasks, PC.K.WINDOW) do window[i] = tasks[i] end
  local to
  for i = #window + 1, #tasks do if Nav._.hasPos(tasks[i]) then to = tasks[i] break end end
  window = DR.PlanGroup.Order(window, to)
  local out = {}
  local function lead(hints, i)
    for _, h in ipairs(hints or NONE) do
      local s = stepOf(h, i)
      s.pcHint = h.pcHint
      out[#out + 1] = s
    end
  end
  for _, x in ipairs(window) do
    steps[#steps + 1] = entryOf(x)
    lead(x.lead, #steps)
    lead(Pool.Moves.Before(x, x.lead), #steps) -- #1231
    out[#out + 1] = stepOf(x, #steps)
  end
  R.upto = #steps
  for i = #window + 1, #tasks do
    steps[#steps + 1], all = entryOf(tasks[i]), false
    steps[#steps].hints = tasks[i].lead and #tasks[i].lead or nil
  end
  for _, x in ipairs(resting) do steps[#steps + 1], all = entryOf(x), false end
  for _, t in ipairs(#window > 0 and P.tails or NONE) do
    if all then lead(t, #steps) else steps[#steps].hints = (steps[#steps].hints or 0) + #t end
  end
  R.code = { v = PC.VERSION, name = R.name, order = "pool", steps = steps }
  R.at = at
  cache = { state = st, code = R.code, P = P }
  Pool.Shut.Say(P) -- #1577
  out = PC.Adapt.Pass(out, herePt())
  if #out == 0 then out[1] = resting[1] and restStep(st, resting[1]) or Pool.Shut.Step(P) end
  return out
end

-- The pool that runs now (docs/PLANPOOL.md); nil when no plan runs. Read only.
function Pool.Get()
  local R = run()
  if not R then return nil end
  local st = R.pool and Pool.State()
  if not st then return nil end
  if not (cache.P and cache.state == st and cache.code == R.code) then
    cache = { state = st, code = R.code, P = Pool.Givers.Build(st) }
  end
  return cache.P
end

-- R.had (what a fetch, buy or craft had in this run, #1336) without the entries of gone that keep has not
local function forget(R, gone, keep)
  if type(R.had) ~= "table" then return end
  local key, stays = PC.Fetch.HadKey, {}
  for _, e in ipairs(keep) do local k = key(e); if k then stays[k] = true end end
  for _, e in ipairs(gone) do local k = key(e); if k and not stays[k] then R.had[k] = nil end end
end

local function nameOf(plans) return #plans == 1 and plans[1].name or format("%s + %d more", tostring(plans[1].name), #plans - 1) end

-- Is the route made for these plan records already, in this order
function Pool.Same(recs)
  local pids = Pool.On() and run().pids
  if not pids or #pids ~= #recs then return false end
  for i, p in ipairs(recs) do if pids[i] ~= p.pid then return false end end
  return true
end

-- The pool of these plan records becomes the route: what it did and its played time stay while a plan of it stays.
-- -> the step count
function Pool.Start(recs, why)
  local was, st = run(), Pool.State()
  if st and was and was.pool then fold(was, st) end
  if not st then
    st = { v = 1, plans = {}, held = {}, skip = {} }
    DR.Plans.Store().pool = st
  end
  local had, pids, stays, new, fresh, old = {}, {}, false, false, {}, {}
  for _, k in ipairs(was and was.pids or NONE) do had[k] = true end
  st.plans = recs
  for i, p in ipairs(recs) do
    pids[i] = p.pid
    if had[p.pid] then stays = true else new = true end
    for _, e in ipairs(p.v.steps) do table.insert(had[p.pid] and old or fresh, e) end
  end
  if not stays then was = nil end
  local name = nameOf(recs)
  DingRushLog.lpOnly = { ids = {}, pool = true, pids = pids, name = name, at = 1, t = was and was.t or time(), played = was and was.played,
    msAt = was and was.msAt, code = { v = PC.VERSION, name = name, order = "pool", steps = was and was.code.steps or {} } }
  local R = DingRushLog.lpOnly
  R.had = was and was.had
  forget(R, fresh, old) -- (a plan that joins has had nothing yet)
  Pool.Unskip(st, fresh, old)
  local n = DR.Only.Install(why or "pool")
  if DingRushLog.lpOnly == R and Pool.Next(R) then return 0 end -- (a plan had nothing left: the rest went in without it)
  if n == 0 or not new or DingRushLog.lpOnly ~= R then return n end
  if #recs > 1 then
    DR.Print(format("plans: %s run as one route, %d steps in now", name, n))
    return n
  end
  local s, now = Nav:Current(), ""
  if s then
    local t, w = Nav:StepTitle(s)
    now = format(" NOW: %s %s", tostring(t), tostring(s.q and Nav.ChatName(s.q, w) or w))
  end
  DR.Print(format("plan %s: %d steps, %s.%s", name, #recs[1].v.steps, PC.Routed(recs[1].v) and "the router orders them" or "in the code's order", now))
  return n
end

-- A plan of the pool has a new name
function Pool.Renamed(from, to, name)
  local R, st = run(), Pool.State()
  local p = st and Pool.Plan(st, from)
  if not p then return end
  if R and R.pool then fold(R, st) end
  p.pid, p.name = to, name
  if R and R.pool then
    for i, k in ipairs(R.pids) do if k == from then R.pids[i] = to end end
    R.name = nameOf(st.plans)
    DR.Only.Install("renamed")
  end
end

-- What makes a step the same one in another version of its plan: its kind, quest, item, count, place; not its words, its
-- time, what to have with you or the numbers of the steps it waits for
local WORDS = { text = true, hint = true, why = true, sec = true, after = true, milestone = true, travel = true, bring = true }
local function sign(v)
  if type(v) ~= "table" then return type(v) == "number" and format("%.10g", v) or tostring(v) end
  local named, out = v.q or v.item or v.items or v.t == "goto" and v.map and v.x, {}
  for k, x in pairs(v) do
    if not (WORDS[k] and not (k == "text" and v.t == "note")) and not (k == "name" and named) then out[#out + 1] = tostring(k) .. "=" .. sign(x) end
  end
  table.sort(out)
  return "{" .. table.concat(out, ",") .. "}"
end

-- The tasks line e of a plan can make, by their keys (a second run or visit under the first's), onto out
local function base(pk) return (tostring(pk):gsub("#%d+$", "")) end
local function keysOf(e, own, out)
  local q = PC.QUEST[e.t] and tonumber(e.q)
  if q then for t in pairs(Pool.QUESTY) do out[t .. ":" .. q] = true end end
  for _, a in ipairs(PC.Defs(e, own)) do
    out[a.type == "DUNGEON" and "DUNGEON:" .. tostring(a.key or tostring(a.name):lower()) or base(Pool.Key(a))] = true
  end
end

-- #1574: what was skipped, or refused by its giver (#1577), before these steps joined is to do again, unless the steps that
-- stay have it too
function Pool.Unskip(st, fresh, old)
  local mine, kept = {}, {}
  for l, out in pairs({ [fresh] = mine, [old] = kept }) do
    local own = PC.OwnQuests(l)
    for _, e in ipairs(l) do keysOf(e, own, out) end
  end
  for k in pairs(st.skip) do if mine[base(k)] and not kept[base(k)] then st.skip[k] = nil end end
  for k in pairs(mine) do
    local q = not kept[k] and tonumber(k:match("^ACCEPT:(%d+)$"))
    if q and Pool.Shut.Refusal(q) then DR.Replan:Lift(q, "asked") end
  end
end

-- Plan pid of the pool has a new version v (#1338): each step that is still the same one keeps being done or skipped; a
-- changed or removed one loses it, and what was bought for it is what the new one counts from
function Pool.Update(pid, v)
  local R, st = run(), Pool.State()
  local p = st and Pool.Plan(st, pid)
  if not p then return end
  v = PC.Full(v) -- #1582
  if Pool.On() then fold(R, st) end
  local at, done, gone, kept, stay = {}, {}, {}, {}, {}
  for j, e in ipairs(v.steps) do
    local k = sign(e)
    at[k] = at[k] or {}
    table.insert(at[k], j)
  end
  local own = PC.OwnQuests(p.v.steps)
  for i, e in ipairs(p.v.steps) do
    local l = at[sign(e)]
    local j = l and table.remove(l, 1)
    keysOf(e, own, j and kept or gone)
    if j then done[j] = p.done[i]
    elseif p.done[i] and (e.t == "buy" or e.t == "craft") then
      local k = Pool.Key(PC.Def(e))
      local n = (tonumber(st.held[k]) or 0) - (tonumber(e.n) or 1)
      st.held[k] = n > 0 and n or nil
    end
  end
  for _, o in ipairs(st.plans) do
    if o ~= p then
      local theirs = PC.OwnQuests(o.v.steps)
      for _, e in ipairs(o.v.steps) do keysOf(e, theirs, kept); stay[#stay + 1] = e end
    end
  end
  for k in pairs(st.skip) do if gone[base(k)] and not kept[base(k)] then st.skip[k] = nil end end
  for _, e in ipairs(v.steps) do stay[#stay + 1] = e end
  if Pool.On() then forget(R, p.v.steps, stay) end
  p.v, p.done = v, done
  if Pool.On() then DR.Only.Install("a new version") end
end

-- The entry of run R that line i of plan pid is in, the last one; nil: none
function Pool.EntryOf(R, pid, i)
  for j = #R.code.steps, 1, -1 do
    local e = R.code.steps[j]
    for _, l in ipairs(type(e.lines) == "table" and e.lines[pid] or NONE) do if l == i then return j end end
  end
  return nil
end

-- How many steps of the plans are left in run R: a quest's tasks are one step, a step two plans share is one, a travel line
-- or note counts until you are past it
function Pool.LeftLines(R)
  local n, seen, r, nav = 0, {}, Nav.route, DingRushLog.nav
  for j = r and r.made == R.made and type(nav) == "table" and nav.step or #Nav.steps + 1, #Nav.steps do
    if Nav.steps[j].pcHint and not Nav.steps[j].mkey then n = n + 1 end
  end
  for i = R.at or 1, #R.code.steps do
    if not PC.StepDone(R, i) then
      local e = R.code.steps[i]
      local pid = type(e.plans) == "table" and e.plans[1]
      n = n + (e.hints or 0) + (pid and 0 or 1)
      for _, l in ipairs(pid and type(e.lines) == "table" and e.lines[pid] or NONE) do
        local k = pid .. "|" .. l
        if not seen[k] then seen[k], n = true, n + 1 end
      end
    end
  end
  return n
end

-- The entries of the pool still to do, for one plan (pid) or all
function Pool.LeftSteps(pid)
  local R, st, out = run(), Pool.State(), {}
  if not (R and R.pool and st) then return out end
  fold(R, st)
  for _, e in ipairs(R.code.steps) do
    if not finished(e) then
      for _, x in ipairs(e.plans or NONE) do if pid == nil or x == pid then out[#out + 1] = e break end end
    end
  end
  return out
end

-- The next part goes in. One nav runs through at once holds nothing that can be NOW: its tasks rest and the part after it
-- is tried, until one shows a step or all rest. Each round has fewer tasks.
local looking = false
local function nextPart()
  if looking then return end -- (the route of the round that runs ran out: that round goes on)
  looking = true
  local ok, err
  repeat ok, err = pcall(DR.Only.Install, "next part") until not ok or not tire()
  looking = false
  if not ok then error(err, 0) end
end

-- A quest was done, a goal reached or nav ran out: the plans with nothing left end, the others go on. -> true when the
-- route was made anew or the pool ended
function Pool.Next(R)
  local st = Pool.State()
  if not st then return DR.Only.Finish("plans: nothing left") end
  local open, over, text, more = {}, {}, nil, false
  for _, e in ipairs(Pool.LeftSteps()) do for _, pid in ipairs(e.plans) do open[pid] = true end end
  local stops = (Pool.Get() or NONE).stops or NONE -- (#1577: a plan that can't go on is not done)
  for _, p in ipairs(st.plans) do
    local goal = PC.GoalMet(p.v.goal)
    local v, why = nil, nil
    if stops[p.pid] and not goal then open[p.pid] = true end
    if not goal and not open[p.pid] then v, why = DR.Plans.Remade(p.pid, p.v) end -- #1239: the steps that open next
    if v then p.v, p.done, more = PC.Full(v), {}, true
    elseif goal or not open[p.pid] then
      if text then DR.Print(text) end
      over[#over + 1] = p.pid
      text = goal and format("plan %s: done, %s", p.name, PC.GoalText(p.v.goal)) or why and format("plan %s: ended, %s", p.name, why)
        or format("plan %s: all %d steps done", p.name, #p.v.steps)
    end
  end
  if #over == 0 then
    if more then DR.Only.Install("next part") elseif not Nav:Current() then nextPart() end
    return false
  end
  if #over < #st.plans then
    DR.Print(text)
    if DR.Plans.PoolEnded(over) then return true end
    text = "plans: nothing left"
  end
  return DR.Only.Finish(text)
end

-- Has a plan of the pool a goal of this kind (nil: any), reached (met)
function Pool.HasGoal(kind, met)
  for _, p in ipairs(Pool.On() and Pool.State().plans or NONE) do
    if type(p.v.goal) == "table" and (kind == nil or PC.GoalIs(p.v.goal, kind)) and (not met or PC.GoalMet(p.v.goal)) then return true end
  end
  return false
end
