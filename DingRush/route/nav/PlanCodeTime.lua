-- Plan codes, part 5 (#1246): a running plan's progress for the XP card at max level: the played time on its run
-- record, the time left priced with the router's own costs, the milestones placed by time.
local _, DR = ...
local Nav = DR.Nav
local PC = DR.PlanCode
local T = {}
PC.Time = T

local format, tonumber, tostring, type, ipairs = string.format, tonumber, tostring, type, ipairs
local max, min, floor = math.max, math.min, math.floor
local hasPos = Nav._.hasPos

local K = PC.K

-- Played time (#1246): GetTime's seconds while logged in, added to R.played; the clock is a file local, so the time
-- logged off (and a /reload's gap) never counts. now: the clock (tests).
local lastR, lastT
function T.Tick(R, now)
  if type(R) ~= "table" then return end
  now = tonumber(now) or (GetTime and tonumber(GetTime())) or nil
  if not now then return end
  local d = (lastR == R and lastT and now >= lastT) and (now - lastT) or 0
  R.played = (tonumber(R.played) or 0) + d
  lastR, lastT = R, now
end
function T.Reset() lastR, lastT = nil, nil end

-- The code's last step that is no hint; 0: none
local function lastGoal(code)
  for i = #code.steps, 1, -1 do if not PC.Hint(code.steps[i]) then return i end end
  return 0
end

T.Last = lastGoal

-- #1337: the bar's milestones: dungeon runs and the goal, never a goto. -> {[i] = true}, the goal test or nil
-- (the goal: the plan's own, else its last goal step; several plans at once have none)
function T.Marks(R)
  local one = R.pool and DR.PlanPool.Lone()
  local v = one and one.v or not R.pool and R.code or nil
  local marks, goal = {}, v and v.goal or nil
  for i, e in ipairs(R.code.steps) do if e.t == "dungeon" then marks[i] = true end end
  local i = v and not goal and lastGoal(v) or 0
  if i > 0 and v.steps[i].t ~= "goto" then
    i = one and DR.PlanPool.EntryOf(R, one.pid, i) or not one and i
    if i then marks[i] = true end
  end
  return marks, goal
end

-- The milestones passed since the last note get R.played as their time (R.msAt[i]).
function T.Note(R)
  if type(R) ~= "table" or type(R.code) ~= "table" then return end
  local steps, at = R.code.steps, tonumber(R.at) or 1
  R.msAt = type(R.msAt) == "table" and R.msAt or {}
  local marks = T.Marks(R)
  for j = tonumber(R.msFrom) or 1, min(#steps, at - 1) do
    if marks[j] and R.msAt[j] == nil then R.msAt[j] = tonumber(R.played) or 0 end
  end
  R.msFrom = max(tonumber(R.msFrom) or 1, at)
end

-- A step's short name for the hover: the dungeon, the quest, the place
function T.Name(e)
  if type(e) ~= "table" then return "" end
  local q = tonumber(e.q)
  if q then return tostring(Nav.QuestName and Nav.QuestName(q) or ("quest " .. q)) end
  return tostring(e.name or e.to or e.at or e.text or e.t or "")
end

-- The seconds of doing step e at its place (the travel apart): the step's own sec, else the router's prices: a dungeon
-- run by DR.Dungeon.Price (the one model), the Nodes vendor, trainer, inn and hearth seconds.
function T.DoSec(e, level)
  if type(e) ~= "table" then return 0 end
  local own = tonumber(e.sec)
  if own then return max(0, own) end
  local t, NK = e.t, DR.Nodes and DR.Nodes.K or {}
  if t == "dungeon" then
    local D, d = DR.Dungeon, PC.Dungeon and PC.Dungeon(e.name or e.key)
    if D and D.Price and d and d.kind ~= "raid" then -- (#1237: no measured raid time, so none is counted)
      local ok, sec, _, info = pcall(D.Price, d, level, 0, { travel = 0, back = 0 })
      if ok and tonumber(sec) then -- (#1338: each wing after the first with the same group: a hop to its door and its clear)
        local more = DR.Sides and DR.Sides.Clears(d.key, e.needs) - 1 or 0
        return max(0, sec) + more * (info.clear + DR.Model.DUNGEON.HOP * 60)
      end
    end
    return 0
  elseif t == "quest" or t == "objective" then return K.OBJECTIVE_SEC
  elseif t == "buy" then return tonumber(e.from == "ah" and NK.AH_SEC or NK.BUY_SEC) or 0
  elseif t == "train" then return tonumber(NK.TRAIN_SEC) or 0
  elseif t == "bind" then return tonumber(NK.BIND_SEC) or 0
  elseif t == "hearth" then return tonumber(NK.HEARTH_SEC) or 0
  end
  return 0
end

local function placeOf(e)
  local ok, defs = pcall(PC.Defs, e)
  for _, a in ipairs(ok and type(defs) == "table" and defs or {}) do if hasPos(a) then return a end end
  return nil
end

-- The time left of run R from entry R.at, from place `from` (nil: where you are): each entry's leg by
-- DR.Only.LegSec (the code router's own legs: the travel net, else a walk) plus its DoSec; an entry of skip is done.
-- -> {left, cum = {[i] = s from now to the end of entry i}, at, played, done = skip}
function T.Estimate(R, from, level, skip)
  local steps = R.code.steps
  local at = tonumber(R.at) or 1
  local legSec = DR.Only and DR.Only.LegSec
  if from == nil then
    local m, x, y = DR.Pos()
    if m and x and y then from = { map = m, x = x, y = y } end
  end
  level = tonumber(level) or (Nav.MyLevel and Nav.MyLevel()) or 60
  local first, sum, cum = true, 0, {}
  for i = at, #steps do
    local e = not (skip and skip[i]) and steps[i] or nil
    local p = e and placeOf(e)
    if p and from and legSec then
      local ok, s = pcall(legSec, from, p, first)
      sum = sum + (ok and tonumber(s) or 0)
      first = false
    end
    if p then from = p end
    sum = sum + (e and T.DoSec(e, level) or 0)
    cum[i] = sum
  end
  return { left = sum, cum = cum, at = at, played = tonumber(R.played) or 0, done = skip }
end

-- #1337: the estimate of running run R without the entries done, priced again when a step is done or the route moves
local cache = setmetatable({}, { __mode = "k" })
function T.Est(R)
  local done, n = {}, 0
  for i = tonumber(R.at) or 1, #R.code.steps do
    if PC.StepDone(R, i) then done[i], n = true, n + 1 end
  end
  local key = format("%s:%s:%s:%d:%s", tostring(R.made), tostring(R.at), tostring(R.code), n, tostring(#R.code.steps))
  local c = cache[R]
  if not (c and c.key == key) then
    c = { key = key, est = T.Estimate(R, nil, nil, done) }
    cache[R] = c
  end
  return c.est
end

-- #1337: "40 min", "5 h 40 min", "5 h", "12 h"
function T.About(sec)
  sec = max(0, floor((tonumber(sec) or 0) + 0.5))
  local h, m = floor(sec / 3600), floor((sec % 3600) / 60)
  if h == 0 then return format("%d min", max(1, m)) end
  if h >= 10 or m == 0 then return format("%d h", h) end
  return format("%d h %d min", h, m)
end

-- "45 m", "7 h 10 m", "12 h"
function T.Fmt(sec)
  sec = max(0, floor((tonumber(sec) or 0) + 0.5))
  local h, m = floor(sec / 3600), floor((sec % 3600) / 60)
  if h == 0 then return format("%d m", m) end
  if h >= 10 then return format("%d h", h) end
  return format("%d h %d m", h, m)
end

-- The bar's values for run R and its estimate est (T.Estimate): fill = spent / (spent + left); the time left counts
-- down within the step you are on, never under the steps after it. Pure.
-- -> {plan, frac, restFrac, spent, left, total, text, ticks = {x}, tickDone = {bool}, ms = {{i, name, done, sec}}, msDone, sigx}
function T.BarValues(R, est)
  local steps = R.code.steps
  local spent = max(0, tonumber(R.played) or 0)
  est = type(est) == "table" and est or { left = 0, cum = {}, at = R.at or 1, played = spent }
  local at = tonumber(est.at) or 1
  local rest = est.left - (tonumber(est.cum[at]) or 0)
  local left = max(rest, est.left - max(0, spent - (tonumber(est.played) or spent)))
  local total = spent + left
  local v = { plan = true, maxLevel = true, cur = 0, max = 0, rested = 0, restFrac = 0, spent = spent, left = left,
    total = total, frac = total > 0 and min(1, spent / total) or 0, ticks = {}, tickDone = {}, ms = {}, msDone = 0,
    name = tostring(R.name or "plan") }
  v.pct = floor(v.frac * 100)
  local msAt = type(R.msAt) == "table" and R.msAt or {}
  local marks, goal = T.Marks(R)
  local nextMs
  local function mark(j, name, done, sec)
    sec = min(sec, total)
    local m = { i = j, name = name, done = done, sec = sec }
    if done then v.msDone = v.msDone + 1 else nextMs = nextMs or m end
    v.ms[#v.ms + 1] = m
    v.ticks[#v.ticks + 1] = total > 0 and sec / total or 0
    v.tickDone[#v.tickDone + 1] = done
  end
  for j, e in ipairs(steps) do
    if marks[j] then
      local passed = j < at
      local done = passed or (est.done and est.done[j]) or false
      mark(j, T.Name(e), done, passed and (tonumber(msAt[j]) or spent * j / max(1, at - 1))
        or done and spent or (spent + (tonumber(est.cum[j]) or left)))
    end
  end
  if goal then mark(#steps + 1, PC.GoalText(goal) or "the goal", PC.GoalMet(goal), total) end
  v.head = #v.ms > 0 and format("milestone %d/%d%s", min(#v.ms, v.msDone + 1), #v.ms,
    nextMs and (": " .. nextMs.name) or "") or nil
  v.text = format("%s spent \194\183 ~%s left", T.Fmt(spent), T.Fmt(left))
  local words, whole = nil, nil
  if R.pool then words, whole = DR.PlanPool.Shut.Line() end -- #1577: what can't be done, in place of the milestone
  if words then v.head, v.heads = words, { words, (words:match("^[^:]+")) } end
  if whole then v.text = T.Fmt(spent) .. " spent" end
  local sig = { v.text, words or "", format("%.3f", v.frac) }
  for k, x in ipairs(v.ticks) do sig[#sig + 1] = format("%.3f%s", x, v.tickDone[k] and "d" or "") end
  v.sigx = table.concat(sig, "|")
  return v
end

-- The run record of a plan code now running, or nil
function T.Running()
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  return type(R) == "table" and type(R.code) == "table" and type(R.code.steps) == "table" and R or nil
end

-- The bar's values now (ticks the played time, notes the milestones, prices once a step): nil without a plan code.
function T.Values()
  local R = T.Running()
  if not R then return nil end
  T.Tick(R)
  if PC.Sync then pcall(PC.Sync, R) end
  T.Note(R)
  local ok, est = pcall(T.Est, R)
  return T.BarValues(R, ok and est or nil)
end
