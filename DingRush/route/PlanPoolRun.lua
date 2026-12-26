-- The task pool, part 3 (#1230): the run. DingRushLog.lpPlans.pool holds the plans and what is done; the run record
-- (DingRushLog.lpOnly, pool = true) plays the pool as one code made anew on each install. Shapes: docs/PLANPOOL.md.
local _, DR = ...
local Nav, PC, Pool = DR.Nav, DR.PlanCode, DR.PlanPool

local format, tonumber, tostring, type, next, pairs, ipairs = string.format, tonumber, tostring, type, next, pairs, ipairs
local min = math.min
local NONE = {}
local OWN = { after = true, lines = true, lead = true, want = true, entry = true } -- a task's fields the route step leaves out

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

function Pool.NewPlan(pid, name, v) return { pid = pid, name = name, v = v, done = {}, pre = PC.Adapt.Pre(v) } end

local function herePt()
  local m, x, y = DR.Pos()
  return m and x and y and { map = m, x = x, y = y } or nil
end

-- A running code as a plan of the pool: what it passed is done, what you skipped stays skipped (held and skip into st)
function Pool.FromRun(R, pid, name, st)
  local p = Pool.NewPlan(pid, name, R.code)
  p.pre = R.pre or p.pre
  PC.Adapt.KeepSkips(R)
  PC.Sync(R)
  local skip = type(R.skip) == "table" and R.skip or NONE
  for i, e in ipairs(R.code.steps) do
    if not PC.QUEST[e.t] then
      local a = PC.Def(e)
      if i < (R.at or 1) then
        p.done[i] = not PC.RunQuests(e) or nil
        if st and p.done[i] and not PC.Hint(e) and a.item and (a.type == "BUY" or a.type == "CRAFT") then
          local k = Pool.Key(a)
          st.held[k] = (st.held[k] or 0) + (tonumber(e.n) or 1)
        end
      elseif skip[PC.Adapt.SkipKey(i, a)] then p.done[i] = true end
    end
  end
  for k in pairs(skip) do
    local t, q = tostring(k):match("^%d+:(%u+):(%d+)$")
    if st and t and Pool.QUESTY[t] then st.skip[t .. ":" .. q] = true end
  end
  return p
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
  e.open = x.open
  return e
end

local function stepOf(x, i)
  local s = {}
  for k, v in pairs(x) do if not OWN[k] then s[k] = v end end
  s.pcI, s.lpOnly = i, true
  return s
end

local cache = {} -- { made, at, P }

-- The pool's next window as route steps, from where you are (PC.Build's answer for a pool); R.code made anew
function Pool.Route(R)
  local st = Pool.State()
  if not st then return {} end
  fold(R, st)
  local P = Pool.Build(st.plans, st.held, st.skip)
  local steps, msAt, all = {}, {}, true
  for i, e in ipairs(R.code.steps) do
    if finished(e) then
      steps[#steps + 1] = e
      if type(R.msAt) == "table" then msAt[#steps] = R.msAt[i] end
    end
  end
  R.msAt, R.msFrom = msAt, #steps + 1
  local at, window = #steps + 1, {}
  local tasks = DR.PlanGroup.Arrange(P.tasks) -- #1233: runs that wait for a group go last
  for i = 1, min(#tasks, PC.K.WINDOW) do window[i] = tasks[i] end
  window = DR.PlanGroup.Order(window)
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
  for i = #window + 1, #tasks do steps[#steps + 1], all = entryOf(tasks[i]), false end
  if all and #window > 0 then for _, t in ipairs(P.tails) do lead(t, #steps) end end
  R.code = { v = PC.VERSION, name = R.name, order = "pool", steps = steps }
  R.at = at
  cache = { state = st, code = R.code, P = P }
  return PC.Adapt.Pass(out, herePt())
end

-- The pool that runs now (docs/PLANPOOL.md), one plan alone as a pool of one; nil when no plan code runs. Read only.
function Pool.Get()
  local R = run()
  if not R then return nil end
  local st = R.pool and Pool.State()
  if st then
    if not (cache.P and cache.state == st and cache.code == R.code) then
      cache = { state = st, code = R.code, P = Pool.Build(st.plans, st.held, st.skip) }
    end
    return cache.P
  elseif R.pool then return nil end
  local sig = format("%s:%s:%s", tostring(R.made), tostring(PC.Sync(R)), tostring(DR.Gen and DR.Gen.quest))
  if not (cache.code == R.code and cache.sig == sig) then
    local one = { held = {}, skip = {} }
    local p = Pool.FromRun(R, DR.Plans and DR.Plans.KeyOf(R) or "code", R.name or R.code.name or "code", one)
    cache = { code = R.code, sig = sig, P = Pool.Build({ p }, one.held, one.skip) }
  end
  return cache.P
end

local function nameOf(plans) return #plans == 1 and plans[1].name or format("%s + %d more", tostring(plans[1].name), #plans - 1) end

-- Is the route made for these plan records already, in this order
function Pool.Same(recs)
  local pids = Pool.On() and run().pids
  if not pids or #pids ~= #recs then return false end
  for i, p in ipairs(recs) do if pids[i] ~= p.pid then return false end end
  return true
end

-- The pool of these plan records becomes the route. -> the step count
function Pool.Start(recs, why)
  local was, st = run(), Pool.State()
  if not st then
    st = { v = 1, plans = {}, held = {}, skip = {} }
    DingRushLog.lpPlans.pool = st
  end
  if was and was.pool then fold(was, st) end
  if was and not was.pool then -- (the code that ran alone: what it did counts)
    local pid = DR.Plans.KeyOf(was)
    for i, p in ipairs(recs) do if p.pid == pid then recs[i] = Pool.FromRun(was, pid, p.name, st) end end
  end
  st.plans = recs
  local pids = {}
  for i, p in ipairs(recs) do pids[i] = p.pid end
  local keep = was and was.pool and was.code.steps or {}
  DingRushLog.lpOnly = { ids = {}, pool = true, pids = pids, name = nameOf(recs), at = 1, t = was and was.t or time(), played = was and was.played,
    msAt = was and was.pool and was.msAt or nil, code = { v = PC.VERSION, name = nameOf(recs), order = "pool", steps = keep } }
  local R, n = DingRushLog.lpOnly, DR.Only.Install(why or "pool")
  if DingRushLog.lpOnly == R and Pool.Next(R) then return 0 end -- (a plan had nothing left: the rest went in without it)
  if n > 0 then DR.Print(format("plans: %s run as one route, %d steps in now", nameOf(recs), n)) end
  return n
end

-- Plan pid of the pool goes on by itself, as its own code: the lines done stay done. -> the step count
function Pool.Alone(pid)
  local R, st = run(), Pool.State()
  local p = st and Pool.Plan(st, pid)
  if not p then return 0 end
  if R and R.pool then fold(R, st) end
  local one = { ids = {}, code = p.v, name = p.name, at = 1, t = R and R.t or time(), pre = p.pre, played = R and R.played, skip = {} }
  while p.done[one.at] and one.at < #p.v.steps do one.at = one.at + 1 end
  for i, e in ipairs(p.v.steps) do
    for _, a in ipairs((p.done[i] or next(st.skip)) and PC.Defs(e) or NONE) do
      if p.done[i] or st.skip[Pool.Key(a)] then one.skip[PC.Adapt.SkipKey(i, a)] = true end
    end
  end
  local lo, hi = pid:match("^range:(%d+)%-(%d+)$")
  if lo then one.range = { lo = tonumber(lo), hi = tonumber(hi) } end
  one.attune, one.dungeon = pid:match("^attune:(.+)$"), pid:match("^dungeon:(.+)$")
  one.fam = pid:match("^made:.+$")
  DingRushLog.lpOnly, DingRushLog.lpPlans.pool = one, nil
  return DR.Only.Install("one plan left")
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

-- A quest was done, a goal reached or nav ran out: the plans with nothing left end, the others go on. -> true when the
-- route was made anew or the pool ended
function Pool.Next(R)
  local st = Pool.State()
  if not st then return DR.Only.Finish("plans: nothing left") end
  local open, over, text, more = {}, {}, nil, false
  for _, e in ipairs(Pool.LeftSteps()) do for _, pid in ipairs(e.plans) do open[pid] = true end end
  for _, p in ipairs(st.plans) do
    local goal = PC.GoalMet(p.v.goal)
    local v = not goal and not open[p.pid] and DR.Plans.Remade(p.pid, p.v) -- #1239: the steps that open next
    if v then p.v, p.done, p.pre, more = v, {}, PC.Adapt.Pre(v), true
    elseif goal or not open[p.pid] then
      if text then DR.Print(text) end
      over[#over + 1] = p.pid
      text = goal and format("plan %s: done, %s", p.name, PC.GoalText(p.v.goal)) or format("plan %s: all %d steps done", p.name, #p.v.steps)
    end
  end
  if #over == 0 then
    if more or not Nav:Current() then DR.Only.Install("next part") end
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
    if type(p.v.goal) == "table" and (kind == nil or p.v.goal.t == kind) and (not met or PC.GoalMet(p.v.goal)) then return true end
  end
  return false
end
