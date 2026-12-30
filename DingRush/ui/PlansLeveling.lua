-- PlansPage, part 1d (#1240): what a tick means while your leveling plan is ticked, under 60. A dungeon, a profession and
-- riding are goals of leveling: the tick IS the old setting (DR.SetDungeonGoals, the prof and mount objectives), a price
-- for the router, never a filter. A plan of quests runs beside leveling (DingRushLog.lpPlans.side, DR.Beside).
local _, DR = ...
local Plans, PC, Nav = DR.Plans, DR.PlanCode, DR.Nav

local tostring, tonumber, type, next, pairs, ipairs, format = tostring, tonumber, type, next, pairs, ipairs, string.format
local NONE = {}

local function say(msg) DR.Print(msg) end
local function level() return tonumber(Nav.MyLevel()) or 0 end
local function leveling() return not Plans.Store().off and level() < Plans.TOP end
-- Nothing but your leveling plan runs: no code, no list, no dungeon mode
local function free()
  local D = DR.Dungeon
  return leveling() and not DR.Only.Active() and not (D and D.Active and D:Active())
end
function Plans.Replan(why) if DR.Replan and DR.Replan.LiveWant then DR.Replan:LiveWant(why) end end

---------------------------------------------------------------- the goals of leveling
local function inReach(e) -- a dungeon of your side whose levels are not behind you
  return (tonumber(e.hi) or Plans.TOP) >= level()
end
local function eachDungeon()
  local out, D = {}, DR.Dungeon
  local _, _, faction = DR.Plan.CharInfo()
  local d = D and D.Data and D.Data()
  for _, e in ipairs(d and d.list or NONE) do if Plans.OfSide(e, faction) and inReach(e) then out[#out + 1] = tostring(e.key) end end
  return out
end
local function modeNow(was)
  local m = DR.DungeonMode()
  if m ~= was then say("plans: your Dungeons setting is now: " .. tostring(DR.Settings.DUNGEON_MODE_LABEL[m])) end
end

-- The tick on or off as the Dungeons setting. All of them ticked (or left out) is "every one once"; one off again: the
-- others stay goals of their own, and the one is the router's call.
local function setDungeon(key, on)
  local mode, keys, all = DR.DungeonMode(), {}, true
  local p = DR.Plan.Get()
  local ran = mode == "once" and p and type(p.ran) == "table" and p.ran or NONE
  for _, k in ipairs(eachDungeon()) do
    if k == key then keys[#keys + 1] = on and k or nil
    elseif DR.DungeonTicked(k) then if not ran[k] then keys[#keys + 1] = k end
    elseif not DR.Pref("dungeonSkip")[k] then all = false end
  end
  if on and mode == "once" then return DR.SetObjective("dungeon", key, nil) end -- (it was left out)
  DR.SetDungeonGoals(keys)
  if on and all then DR.SetDungeonMode("once") end
  modeNow(mode)
end

-- What row e is to leveling: { on, text, set = function(on) }, or nil when it is no goal of leveling
local function goalOf(e)
  local made = e.kind == "made" and type(e.plan) == "table" and e.plan
  if e.kind == "dungeon" then
    local de = DR.Dungeon and DR.Dungeon.Entry(e.key)
    if not (de and inReach(de)) then return nil end
    local on, mode = DR.DungeonTicked(e.key), DR.DungeonMode()
    return { on = on, set = function(v) setDungeon(e.key, v) end,
      text = on and "goal: one run" or mode == "off" and "off in your settings"
        or DR.Pref("dungeonSkip")[e.key] and "left out in your settings" or "only when it pays" }
  elseif made and e.family == "prof" and made.prof then
    local pace = DR.ProfPace(made.prof)
    local on = pace ~= nil and pace ~= "off"
    local o = on and DR.Objective("prof", made.prof) or NONE
    return { on = on, text = not on and "no goal of leveling" or pace == "by" and format("goal: %d by level %d", o.target or 300, o.by or Plans.TOP)
        or pace == "curve" and "goal: with your level" or "goal: some day",
      set = function(v) DR.SetObjective("prof", made.prof, v and DR.ProfObjective(made.prof) or nil) end }
  elseif made and e.family == "mount" and made.id == "riding-75" then
    local by = DR.MountBy()
    return { on = by ~= nil, text = by and format("goal: by level %d", by) or "no goal of leveling",
      set = function(v) DR.SetObjective("mount", nil, v and { by = DR.Model.TOOLS.MOUNT.level } or nil) end }
  end
  return nil
end

---------------------------------------------------------------- plans beside leveling
-- Only quests and dungeon runs (a goto only leads to them): the leveling router has no step for a craft or a buy of a plan
local function passing(s) return PC.Hint(s) or s.t == "goto" and not s.till end
local function questy(v)
  for _, s in ipairs(v.steps) do
    if not (PC.QUEST[s.t] or s.t == "dungeon" or passing(s)) then return false end
  end
  return #v.steps > 0
end
local function besideable(e)
  if e.available == false or type(e.plan) ~= "table" then return false end
  return (e.kind == "attune" or e.kind == "made") and type(e.plan.v) == "table" and questy(e.plan.v)
end
function Plans.Beside(pid)
  local side = Plans.Store().side
  return side ~= nil and side[pid] == true and leveling()
end

-- The list's row e gets: goal, beside, lev (words) and go (its row has Go now)
function Plans.LevelMark(e)
  if e.kind == "builtin" or not leveling() then return end
  if e.on then
    if Plans.Beside(e.pid) then e.beside, e.go, e.lev = true, true, "beside leveling" end
    return
  end
  local g = goalOf(e)
  if g then
    e.lev, e.go = g.text, true
    if g.on then e.on, e.goal = true, true end
  elseif besideable(e) then e.go = true end
end

function Plans.LevelTakes(e)
  return e.kind ~= "builtin" and not Plans.Store().on[e.pid] and free() and (goalOf(e) ~= nil or besideable(e))
end
function Plans.LevelTick(e)
  local g = goalOf(e)
  if g then
    if not g.on then g.set(true) end
    return true
  end
  local goal = e.plan.v.goal
  if PC.GoalMet(goal) then return false, "its goal is reached already: " .. PC.GoalText(goal) end
  local S = Plans.Store()
  S.side = S.side or {}
  S.on[e.pid], S.side[e.pid] = time(), true
  Plans.Follow("on")
  Plans.Replan("a plan runs beside leveling")
  return true
end
function Plans.LevelUntick(e)
  local g = e.goal and goalOf(e)
  if g and g.on then g.set(false) end
  return true
end

---------------------------------------------------------------- what the leveling router reads
local B = {}
DR.Beside = B
local cache -- { side, key, list }: the plans' payloads, made anew when the ticks change
Plans.OnChange(function() cache = nil end)

-- The plans that run beside leveling now: { { pid, name, v } }; none (the same empty table) without a tick or while
-- something else is the route
function B.Plans()
  local side = type(DingRushLog) == "table" and type(DingRushLog.lpPlans) == "table" and DingRushLog.lpPlans.side
  if not (side and next(side) and free()) then return NONE end
  if cache and cache.side == side and cache.key == DR.CharKey() then return cache.list end
  local out = {}
  for _, e in ipairs(Plans.List()) do
    if side[e.pid] and besideable(e) then out[#out + 1] = { pid = e.pid, name = e.name, v = e.plan.v } end
  end
  cache = { side = side, key = DR.CharKey(), list = out }
  return out
end

-- Their quests not handed in yet, in the plans' order: { { q, name = the plan's } }
function B.Quests()
  local out, seen = {}, {}
  for _, p in ipairs(B.Plans()) do
    for _, s in ipairs(p.v.steps) do
      local q = PC.QUEST[s.t] and tonumber(s.q)
      if q and not seen[q] and not Nav.TurnedIn(q) then
        seen[q] = true
        out[#out + 1] = { q = q, name = p.name }
      end
    end
  end
  return out
end

-- Is a run of dungeon key the next step of such a plan (all before it done)
function B.DungeonDue(key)
  for _, p in ipairs(B.Plans()) do
    for _, s in ipairs(p.v.steps) do
      if not (passing(s) or PC.Adapt.EntryDone(s, p.v)) then
        if s.t == "dungeon" and (s.key or (PC.Dungeon(s.name) or NONE).key) == key then return true end
        break
      end
    end
  end
  return false
end

-- The plans whose goal is reached or whose steps are all done lose their tick. -> how many
function B.Check()
  local over = {}
  for _, p in ipairs(B.Plans()) do
    local done = PC.GoalMet(p.v.goal)
    if not done and p.v.goal == nil then
      done = true
      for _, s in ipairs(p.v.steps) do if not (passing(s) or PC.Adapt.EntryDone(s, p.v)) then done = false break end end
    end
    if done then over[#over + 1] = p end
  end
  for _, p in ipairs(over) do
    say(format("plan %s: done", tostring(p.name)))
    Plans.Drop(p.pid)
  end
  if #over > 0 then Plans.Follow("ended") end
  return #over
end

-- At 60 leveling is over: what ran beside it is the route now
local function atTop(lv)
  local S = type(DingRushLog) == "table" and DingRushLog.lpPlans
  if not (type(S) == "table" and S.side and (tonumber(lv) or level()) >= Plans.TOP) then return end
  S.side = nil
  Plans.Follow("level 60")
end
local function on(ev, fn)
  DR:On(ev, function(_, a)
    local ok, err = pcall(fn, a)
    if not ok then DR:Error("plans beside leveling", err) end
  end)
end
on("QUEST_TURNED_IN", B.Check)
on("BAG_UPDATE_DELAYED", B.Check)
on("PLAYER_LEVEL_UP", atTop)
on("PLAYER_ENTERING_WORLD", function() C_Timer.After(5, DR.Safe("plans beside leveling", function() atTop() end)) end)
