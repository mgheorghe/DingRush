-- PlansPage, part 1b (#1229): the character's active set of plans, DingRushLog.lpPlans: which are ticked, since when.
-- All ticked plans are equal and run as one, in the task pool (#1230, DR.PlanPool), one alone too (#1338). Run on a plan
-- code saves and ticks it; a quest list (/dr only) runs first, the ticked plans after it.
local _, DR = ...
local Plans = DR.Plans

local pairs, ipairs, next, select, type, tostring, pcall, error = pairs, ipairs, next, select, type, tostring, pcall, error
local LEVELING = "leveling" -- the built-in leveling plan's key, both rows
Plans.LEVELING = LEVELING

local listeners, dirty, busy = {}, false, nil -- busy: "one" (a start by hand), "next" (the set's own), "stop"

local function say(msg) DR.Print(msg) end
local function onlyRec()
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  return type(R) == "table" and R or nil
end
local function dungeonKey()
  local D = DR.Dungeon
  local e = D and D.Active and D:Active()
  return e and "dungeon:" .. tostring(e.key) or nil
end

-- { v = 1, on = { [key] = time ticked }, off = true (leveling unticked), side = { [key] = true } (#1240: beside leveling), pool = the task pool's state }
local function store()
  if type(DingRushLog) ~= "table" then return { on = {} } end
  local S = DingRushLog.lpPlans
  if type(S) ~= "table" or type(S.on) ~= "table" then S = { v = 1, on = {} }; DingRushLog.lpPlans = S end
  return S
end

-- A list entry's key in the saved set: stable when the list changes (an own plan by its name, not its number)
function Plans.Key(e)
  if e.kind == "builtin" then return LEVELING end
  if e.kind == "custom" then return "custom:" .. e.name end
  return e.id
end

-- The key of a run saved before #1338 (one code alone); nil for the pool, a quest list and a code that was never saved
local function keyOf(R)
  if not (R and R.code) or R.pool then return nil end
  if type(R.range) == "table" then return "range:" .. tostring(R.range.lo) .. "-" .. tostring(R.range.hi) end
  if R.dungeon then return "dungeon:" .. tostring(R.dungeon) end
  if R.attune then return "attune:" .. R.attune end
  if R.fam then return R.fam end
  for _, p in ipairs(DR.PlanCode.Saved()) do if p.name == R.name then return "custom:" .. tostring(p.name) end end
  for _, p in ipairs(DR.AttunePlans or {}) do -- (a record from before #1229)
    if p.v == R.code or p.v.name == R.name and p.side:find(tostring((select(3, DR.Plan.CharInfo()))):sub(1, 1), 1, true) then
      return "attune:" .. p.id
    end
  end
  return nil
end

-- The key and name such a run R goes on under in the pool; a code never saved is saved first, under a free name
function Plans.Own(R)
  local key, PC = keyOf(R), DR.PlanCode
  for _, e in ipairs(key and Plans.List() or {}) do if e.pid == key then return key, e.name end end
  local base = tostring(R.name or R.code.name or "my plan")
  local name, n = base, 1
  while PC.Find(name) or tonumber(name) do n = n + 1; name = base .. " (" .. n .. ")" end
  local text = PC.Encode(R.code)
  local i = text and PC.Save(name, text)
  if i then name = PC.Saved()[i].name end
  return "custom:" .. name, name
end

-- Does plan pid run now: in the pool, or as dungeon mode
function Plans.Runs(pid)
  local R = onlyRec()
  if R and R.pool then return DR.PlanPool.Holds(pid) or dungeonKey() == pid end
  return pid ~= nil and (keyOf(R) == pid or dungeonKey() == pid)
end

-- A dungeon's mode started elsewhere has its tick too
local function sync()
  local S = store()
  if busy then return S end
  local k = dungeonKey()
  if k and not S.on[k] then S.on[k] = time(); dirty = true end
  S.cur, S.dm = nil, nil -- (#1229's queue)
  if S.off and next(S.on) == nil and not onlyRec() then S.off = nil; dirty = true end -- (your leveling plan is back)
  return S
end

-- fn(why) runs after the set changed: a tick on or off, a plan that ended, one started elsewhere
function Plans.OnChange(fn) listeners[#listeners + 1] = fn end
local function fire(why)
  if not dirty then return end
  dirty = false
  DR.FlipEvent() -- #1232
  for _, fn in ipairs(listeners) do
    local ok, err = pcall(fn, why)
    if not ok then DR:Error("plans change", err) end
  end
end

local function guarded(mode, fn, ...)
  local was = busy
  busy = mode
  local ok, a, b = pcall(fn, ...)
  busy = was
  if not ok then error(a, 0) end
  return a, b
end

local function levelingDone() return DR.Nav.MyLevel() >= Plans.TOP end
function Plans.IsOn(e)
  local S = sync()
  if e.kind == "builtin" then return not S.off and not levelingDone() and e.variant == true end
  return S.on[Plans.Key(e)] ~= nil
end
Plans.Store = store
function Plans.Since(e) return store().on[Plans.Key(e)] end
-- The keys ticked, leveling apart, listed or not
function Plans.OnKeys() return sync().on end

-- The active plans in list order, your leveling plan included while it is ticked and under 60: the list's entries, with
-- pid, since (time ticked) and now (its steps are the route)
function Plans.Active(list)
  local out = {}
  for _, e in ipairs(list or Plans.List()) do
    if e.on and not e.goal then -- (#1240: a leveling goal is a choice of the leveling plan)
      e.now = e.beside or e.active and (e.kind == "builtin" or Plans.Runs(e.pid)) or false
      out[#out + 1] = e
    end
  end
  return out
end

local function drop(key)
  local S = store()
  if S.on[key] then S.on[key] = nil; dirty = true end
  if S.side then S.side[key] = nil; S.side = next(S.side) and S.side or nil end
  for i, p in ipairs(S.pool and S.pool.plans or {}) do if p.pid == key then table.remove(S.pool.plans, i) break end end
  if S.pool and #S.pool.plans == 0 then S.pool = nil end
end

-- The ticked plans in list order that run by themselves: not your leveling plan nor what runs beside it (#1240)
local function ticked()
  local S, out = store(), {}
  for _, e in ipairs(Plans.List()) do if e.kind ~= "builtin" and S.on[e.pid] and not e.beside then out[#out + 1] = e end end
  return out
end

-- The pool's record of entry e: the one it has, else a fresh one. -> rec, or nil and why
local function record(e)
  local Pool = DR.PlanPool
  local st = Pool.State()
  if st and Pool.Plan(st, e.pid) then return Pool.Plan(st, e.pid) end
  local v, why = Plans.Payload(e, true)
  if not v then return nil, tostring(why) end
  if DR.PlanCode.GoalMet(v.goal) then return nil, "its goal is reached already: " .. DR.PlanCode.GoalText(v.goal) end
  return Pool.NewPlan(e.pid, e.name, v)
end

-- A run saved before #1338 joins the pool now (the login does it after 3 s)
local function settle()
  local R = onlyRec()
  if R and R.code and not R.pool then DR.Only.Install("plans") end
end

-- Dungeon e alone, with a prep guide of yours: no plan of its own, its prep goes into your route
local function guided(e, ended)
  if ended then DR.Only.Back("next plan") end
  if onlyRec() then DR.Only.Clear() end
  return DR.Dungeon:Start(e.key)
end

-- The route follows the ticks: none, or the pool of them. ended: what ran just ended. -> true when a ticked plan runs now
local function refill(why, ended)
  settle()
  local R, D, Pool = onlyRec(), DR.Dungeon, DR.PlanPool
  if R and not R.code then return false end -- (a quest list: they wait)
  local on = ticked()
  if #on == 0 and R and store().side then DingRushLog.lpOnly, store().pool = nil, nil return false end -- (back beside leveling)
  while #on > 0 do
    local recs, bad, no = {}, nil, nil
    local lone, st = #on == 1 and on[1].kind == "dungeon" and on[1] or nil, Pool.State()
    if lone and not onlyRec() and dungeonKey() == lone.pid then return true end -- (its mode runs)
    if lone and D.Guide(lone.key) and not (st and Pool.Plan(st, lone.pid)) then
      if guarded("one", guided, lone, ended) then return true end
      bad, no = 1, "no such dungeon"
    else
      for k, e in ipairs(on) do
        recs[k], no = record(e)
        if not recs[k] then bad = k break end
      end
    end
    if not bad then
      local dk = dungeonKey()
      if dk and not (lone and lone.pid == dk) then guarded("stop", D.Stop, D, #on > 1 and "its plan joins the others" or "plan chosen") end
      if not Pool.Same(recs) then guarded("next", Pool.Start, recs, why) end
      if not onlyRec() then -- (none has a step left)
        for _, e in ipairs(on) do drop(e.pid) end
        return false
      end
      if lone and lone.pid ~= dk and D.Start then guarded("next", D.Start, D, lone.key) end
      return true
    end
    if no then say("plans: " .. on[bad].name .. " is off: " .. tostring(no)) end
    drop(on[bad].pid)
    table.remove(on, bad)
  end
  return false
end

local function follow(why)
  local had = onlyRec()
  if not refill(why) and had and not onlyRec() then DR.Only.Back(why) end
end

-- #1240: the set changed (PlansLeveling.lua): the route follows it
function Plans.Follow(why)
  dirty = true
  follow(why)
  sync()
  fire(why)
end
function Plans.Drop(key) drop(key) end

-- Something about what runs may have changed (Only.Install, dungeon mode on)
function Plans.Changed(why)
  if busy then return end
  sync()
  if #ticked() > 1 then follow(why) end
  fire(why or "changed")
end

-- Plans of the pool ended (pids): their ticks go, the others go on. -> true when one does
function Plans.PoolEnded(pids)
  for _, k in ipairs(pids) do drop(k) end
  local went = refill("plan done")
  fire("ended")
  return went
end

-- Only's list or the pool ended (R, no longer in DingRushLog.lpOnly). -> true when a ticked plan took over
function Plans.Ended(R)
  if busy then return busy == "next" end
  local D, dk = DR.Dungeon, dungeonKey()
  local st = R and R.pool and DR.PlanPool.State()
  while st and st.plans[1] do
    local k = st.plans[1].pid
    drop(k)
    if k == dk and next(store().on) then guarded("stop", D.Stop, D, "its plan is done") end
  end
  sync()
  local went = dungeonKey() == nil and refill("next plan", true) -- (a dungeon's mode goes on in your route)
  sync()
  fire("ended")
  return went
end
-- Dungeon mode ended (key: the dungeon it was)
function Plans.Stopped(key)
  if busy then return end
  if key and not Plans.Runs("dungeon:" .. key) then drop("dungeon:" .. key) end
  sync()
  if not onlyRec() then refill("next plan") end
  sync()
  fire("ended")
end

-- Plans ticked that wait for what runs (a quest list)
function Plans.Waiting()
  local S, n = sync(), 0
  for k in pairs(S.on) do if not Plans.Runs(k) and not Plans.Beside(k) then n = n + 1 end end
  return n
end

-- Why entry e can't start: nothing to run, or its goal is reached; nil when it can
local function unfit(e)
  local st = DR.PlanPool.State()
  if st and DR.PlanPool.Plan(st, e.pid) then return nil end
  local v, why = Plans.Payload(e, true)
  if not v then return tostring(why) end
  return DR.PlanCode.GoalMet(v.goal) and "its goal is reached already: " .. DR.PlanCode.GoalText(v.goal) or nil
end

local function refuse(e)
  if e.available == false then return tostring(e.why or "it can't be done now") end
end

-- Tick a plan: it joins the ticked ones, one route for all. -> true, or false and why
function Plans.Tick(e)
  if type(e) ~= "table" then return false, "no such plan" end
  if Plans.LevelTakes(e) then return Plans.LevelTick(e) end -- #1240: a goal of leveling, or beside it
  local no = refuse(e)
  if no then return false, no end
  local S = sync()
  if e.kind == "builtin" then
    if levelingDone() then return false, "you are level 60 already" end
    local ok, why = Plans.SetRuns(e.runs == true)
    if not ok then return false, why end
    S.off, dirty = nil, true
    if S.side then follow("leveling ticked") end
    fire("on")
    return true
  end
  if S.on[e.pid] then return true end
  no = unfit(e)
  if no then return false, no end
  S.on[e.pid], dirty = time(), true
  follow("plan ticked")
  sync()
  fire("on")
  return true
end

-- Untick a plan: its own tasks leave the route, the others go on. -> true, or false and why
function Plans.Untick(e)
  if type(e) ~= "table" then return false, "no such plan" end
  local S = sync()
  if e.kind == "builtin" then
    if S.off or levelingDone() or not e.on then return true end
    if next(S.on) == nil then return false, "it runs when no other plan is ticked: tick another one first" end
    S.off, dirty = true, true
    if S.side then follow("leveling unticked") end
  elseif not S.on[e.pid] then return Plans.LevelUntick(e)
  else
    settle()
    local D, one = DR.Dungeon, DR.PlanPool.Lone()
    if dungeonKey() == e.pid then guarded("stop", D.Stop, D, "unticked") end
    if one and one.pid == e.pid then DR.Only.Clear()
    else
      if Plans.Beside(e.pid) then Plans.Replan("a plan beside leveling is off") end
      drop(e.pid)
      follow("plan unticked")
      sync()
    end
  end
  fire("off")
  return true
end

-- Only this plan (and your leveling plan after it): every other tick goes, a quest list and another dungeon's mode end; what
-- it did already stays (#1338). -> true, or false and why
function Plans.Select(e)
  if type(e) ~= "table" then return false, "no such plan" end
  local no = refuse(e)
  if no then return false, no end
  if e.kind == "builtin" then
    local S = sync()
    local ok, why = guarded("one", Plans.ToLeveling, e)
    if ok then S.on, S.off, S.pool, S.side, dirty = {}, nil, nil, nil, true end
    sync()
    fire("select")
    return ok, why
  end
  settle()
  no = unfit(e)
  if no then return false, no end
  local S, D, R = sync(), DR.Dungeon, onlyRec()
  if dungeonKey() and dungeonKey() ~= e.pid then guarded("stop", D.Stop, D, "plan chosen") end
  local others = {}
  for k in pairs(S.on) do if k ~= e.pid then others[#others + 1] = k end end
  for _, k in ipairs(others) do drop(k) end
  S.off, S.side, dirty = nil, nil, true
  S.on[e.pid] = S.on[e.pid] or time()
  if R and not R.code then DingRushLog.lpOnly = nil end
  if not refill("plan chosen") and R and not onlyRec() then DR.Only.Back("plan chosen") end
  sync()
  fire("select")
  return true
end

-- Every tick off, back to the built-in plan the live router plays
function Plans.Back()
  local S = sync()
  S.on, S.off, S.pool, S.side, dirty = {}, nil, nil, nil, true
  guarded("one", Plans.StopAll)
  sync()
  fire("back")
end

-- Own plan `from` was saved again as `to` (the same name, maybe in other capitals) with payload v: ticked, it goes on with
-- the new steps from where it was (#1338)
function Plans.NewVersion(from, to, v)
  settle()
  if from ~= to then Plans.Moved(from, to) end
  if not store().on["custom:" .. to] then return end
  DR.PlanPool.Update("custom:" .. to, v)
  dirty = true
  sync()
  fire("new version")
end

-- An own plan was renamed (to: its new name) or deleted (nil)
function Plans.Moved(from, to)
  settle()
  local S = store()
  local a, b = "custom:" .. tostring(from), to and "custom:" .. tostring(to) or nil
  if not S.on[a] or a == b then return end
  if b then
    S.on[b], S.on[a], dirty = S.on[a], nil, true
    guarded("next", DR.PlanPool.Renamed, a, b, tostring(to))
  else
    local held = DR.PlanPool.Holds(a)
    drop(a)
    if held then follow("plan deleted") end
  end
  fire("moved")
end
