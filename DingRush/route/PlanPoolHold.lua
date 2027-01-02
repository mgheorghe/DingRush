-- The task pool, part 7 (#1232): holding course. When the order is looked at again (events only), when a new order replaces
-- the one in hand, what stays in front (the leg you are on, the stop you stand at), and the line that says why.
local _, DR = ...
local Nav, PC, Pool = DR.Nav, DR.PlanCode, DR.PlanPool
local H = {}
DR.PlanHold, Pool.Hold = H, H

local format, tostring, type, pairs, ipairs = string.format, tostring, type, pairs, ipairs
local max, min, floor = math.max, math.min, math.floor
local flag, hasPos = DR.U.flag, Nav._.hasPos

local K = {
  QUIET_SEC = 600,   -- active s after a switch with no other
  LEG_YD = 40,       -- this far from where NOW began you are on its leg
  OFF_SEC = 120,     -- the way to NOW this much longer than when it began: you went elsewhere
  ASIDE_SEC = 90,    -- a stop this near may go in front of the leg's end when that saves GAIN_SEC (#1525)
  LOOK_SEC = 1,      -- s from an event to the look: the log and the position have settled
}
H.K = K

local function run()
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  return type(R) == "table" and type(R.code) == "table" and R or nil
end
local function active() return tonumber(Nav.session and Nav.session.active) or 0 end

---------------------------------------------------------------- events only
-- In a fight, in flight, on a boat or dead the order is left alone
function H.Busy()
  local St = DR.Recorder and DR.Recorder._
  return flag(UnitAffectingCombat) or (InCombatLockdown and InCombatLockdown()) or flag(UnitOnTaxi) or flag(UnitIsDeadOrGhost)
    or (St and St.boat) or false
end

-- The step your next goal is: NOW, or the goal the hints and travel moves in front of it lead to
local function goal()
  local n = type(DingRushLog) == "table" and DingRushLog.nav
  local i = type(n) == "table" and tonumber(n.step) or nil
  while i and Nav.steps[i] and Nav.steps[i].pcHint do i = i + 1 end
  return i and Nav.steps[i] or nil, i
end
local keyOf = Pool.Search.Key

local due, waiting -- the reason of a look that waits: for the end of a fight or flight, for LOOK_SEC

-- The goals of the last order asked for that are still to do, searched on from the order in hand
local function search()
  local req, open = H.req, {}
  local _, i = goal()
  if not (req and i) or Pool.Search.Running() or (IsInInstance and IsInInstance()) then return end
  for j = i, #Nav.steps do
    local s = Nav.steps[j]
    if not s.pcHint and not Nav:Satisfied(s, false, j) then open[keyOf(s)] = true end
  end
  local new, list = {}, {}
  for k, v in pairs(req) do new[k] = v end
  for _, d in ipairs(req.tasks) do if open[keyOf(d)] then list[#list + 1] = d end end
  new.tasks = list
  Pool.Search.Look(new)
end

-- Look again because of why ("you landed"): the route made anew when a step went stale, else a search from the order in hand
function H.Look(why)
  local R = run()
  if not R or PC.Adapt.busy then return end
  if H.Wait(why) then return end
  H.why = why
  DR.FlipEvent()
  if not PC.Adapt.Refresh(why) and H.reqOf == R then search() end
  if not Pool.Search.Running() then H.free = nil end
end
-- Is this no moment to look? why is kept for the event that ends it
function H.Wait(why)
  if not H.Busy() then return false end
  due = why or due or "you are free again"
  return true
end
function H.Soon(why)
  if not run() then return end
  if not waiting then
    C_Timer.After(K.LOOK_SEC, DR.Safe("plan look", function()
      local w = waiting
      waiting = nil
      H.Look(w)
    end))
  end
  waiting = why
end

-- What Pool.Order was asked for last
function H.Asked(req) H.req, H.reqOf = req, run() end

-- You asked, or a task became impossible: the leg and the quiet time hold nothing at the next look
function H.Free(why)
  if not run() then return end
  H.free = why
  DR.FlipEvent()
  H.Soon(why)
end

---------------------------------------------------------------- the leg and the stop
-- NOW is another step (Nav:RecStep): where its leg began. The same goal in a new route goes on with its leg.
function H.Step()
  local s = run() and goal()
  local key = s and keyOf(s)
  if H.leg and H.leg.key == key then return end
  local m, x, y = DR.Pos()
  H.leg = key and { key = key, at = m and x and y and { map = m, x = x, y = y } or nil } or nil
end

local function yards(a, b) return a and b and a.map == b.map and Nav.PointDistance(a, b) or 1e9 end

-- The node of line whose leg you are on, or nil: you left the place it began, and are no further from its end than then
local function onLeg(S, line)
  local L = not H.free and H.leg
  local at = L and S.from and Pool.Cost.Spot(S, L.at)
  if not at then return nil end
  for _, el in ipairs(line) do
    if el.key == L.key then
      if yards(at, S.from) <= min(K.LEG_YD, yards(at, el.at) / 4) then return nil end -- (still where it began)
      local now, was, far = Pool.Cost.Leg(S, S.from, el.at), Pool.Cost.Leg(S, at, el.at), DR.Only.K.FAR_SEC
      return (now == far or was == far or now <= was + K.OFF_SEC) and el or nil -- (far: not priced, as from inside a dungeon)
    end
  end
  return nil
end

-- line with what holds in front: the end of the leg you are on, else all you can do where you stand. line itself when
-- it has them there already
function H.Front(S, line)
  if not line or #line < 2 then return line end
  local here, yd, take, got = {}, DR.Search.K.STOP_YD, {}, {}
  local leg = onLeg(S, line)
  for _, el in ipairs(line) do
    if el == leg or (not leg and S.from and yards(el.at, S.from) <= yd) then here[el] = true end
  end
  for _, el in ipairs(line) do
    if here[el] then
      local ok = true
      for p in pairs(el.pre) do if not got[p] then ok = false break end end
      if ok then take[#take + 1], got[el] = el, true end
    end
  end
  local same = true
  for k, el in ipairs(take) do same = same and line[k] == el end
  if same then return line end
  for _, el in ipairs(line) do if not got[el] then take[#take + 1] = el end end
  return take
end

-- line with every stop finished before it is left: a task at a place the line is at, ready by then, is done on that visit
function H.Stops(S, line)
  if not line then return line end
  local yd, out, got = DR.Search.K.STOP_YD, {}, {}
  local function ready(el)
    for p in pairs(el.pre) do if not got[p] then return false end end
    return true
  end
  for k, el in ipairs(line) do
    if not got[el] then
      out[#out + 1], got[el] = el, true
      local more = true
      while more do -- (one done here may open the next)
        more = false
        for j = k + 1, #line do
          local v = line[j]
          if not got[v] and yards(v.at, el.at) <= yd and ready(v) then out[#out + 1], got[v], more = v, true, true end
        end
      end
    end
  end
  return out
end

H.OnLeg = onLeg

---------------------------------------------------------------- a switch
-- Search.Best's answer with the front held -> line, seconds
function H.Hold(S, line, best, sec)
  H.next = nil
  local out = H.Front(S, best)
  if out ~= best then best, sec = out, (Pool.Search.Price(S, out)) end
  for k, el in ipairs(line) do if best[k] ~= el then return best, sec end end
  return line, sec
end

local function quiet()
  local R = run()
  local t = R and tonumber(R.turned)
  if not t then return false end
  if t > active() then R.turned, t = active(), active() end -- (a new session's clock)
  return active() - t < K.QUIET_SEC
end

-- The seconds another order or way (PlanWays.lua) has to save to take the place of one that takes sec
function H.Margin(sec) return max(Pool.K.GAIN_SEC, Pool.K.GAIN_SHARE * sec) end

-- Is a new order (sec) taken over the one in hand (was)? fresh: the plans were just ticked, there is no order to hold yet
function H.Pays(was, sec, fresh)
  local free, gain = H.free, was - sec
  H.free = nil
  if not fresh and (gain <= H.Margin(was) or (quiet() and not free)) or gain <= 1 then return false end
  H.next = { gain = gain, why = free or H.why, fresh = fresh }
  return true
end

-- #1525: line (was s) with one stop near you put in front, the rest in its order, when that saves GAIN_SEC: a giver beside
-- you is taken before you leave the zone, on a leg too and whatever share of the time left that is. Not when NOW is in this
-- zone, when you set out for it in this zone, or when right after it does as well: NOW stays -> line, sec; or nil
function H.Aside(S, line, was)
  if not S.from or line[1].at.map == S.from.map or quiet() then return nil end
  if onLeg(S, line) and H.leg.at.map == S.from.map then return nil end
  local gain, best, bs, one = Pool.K.GAIN_SEC, nil, was - Pool.K.GAIN_SEC, 1
  while line[one + 1] and line[one + 1].at == line[1].at do one = one + 1 end
  local function with(k, g) -- line with its k-th put after its first g
    local new = {}
    for j = 1, g do new[j] = line[j] end
    new[g + 1] = line[k]
    for j = g + 1, #line do if j ~= k then new[#new + 1] = line[j] end end
    new = H.Stops(S, new)
    return new, (Pool.Search.Price(S, new))
  end
  for k = one + 1, #line do
    local el = line[k]
    if el.at ~= line[k - 1].at and el.d.type ~= "DUNGEON" and not next(el.pre) and Pool.Cost.Leg(S, S.from, el.at) <= K.ASIDE_SEC then
      local new, s = with(k, 0)
      if s < bs and select(2, with(k, one)) - s >= gain then best, bs = new, s end
      if S.step then S.step() end
    end
  end
  if best then H.next = { gain = was - bs, why = H.why } end
  return best, bs
end

function H.Text(why, gain)
  local min = floor((gain or 0) / 60 + 0.5)
  return format("New order: %s.%s", why, min > 0 and format(" Saves %d min.", min) or "")
end

-- The order Adopt took is in: say why, then hold it
function H.Switched()
  local x, R = H.next, run()
  H.next = nil
  if not (x and R) then return end
  if x.fresh then
    if x.gain >= 60 then DR.Print(H.Text("a faster way through your plans", x.gain)) end
    return
  end
  R.turned = active()
  DR.Print(H.Text(x.why or "a faster way", x.gain))
end

-- The seconds of the route from NOW on, for a switch made elsewhere (your group is ready); nil when nothing prices it
function H.Left()
  local _, i = goal()
  local list = {}
  for j = i or 1, #Nav.steps do list[#list + 1] = Nav.steps[j] end
  local ok, sec = pcall(Pool.Cost.Of, list)
  return i and ok and sec or nil
end

---------------------------------------------------------------- the events
local function name(q) return tostring(Nav.QuestName(q) or ("quest " .. tostring(q))) end
local function on(ev, fn) DR:On(ev, DR.Safe("plan hold", fn)) end
local function zone() local z = GetRealZoneText and DR.Plain(GetRealZoneText()); return type(z) == "string" and z ~= "" and z or "a new zone" end

on("QUEST_TURNED_IN", function(_, q) H.Soon(format("%s is handed in", name(DR.Plain(q)))) end)
on("QUEST_ACCEPTED", function(_, a, b)
  Pool.Givers.Took(DR.Plain(b or a))
  H.Soon(format("you took %s", name(DR.Plain(b or a))))
end)
on("QUEST_REMOVED", function(_, q)
  q = DR.Plain(q)
  if not run() or not q then return end
  C_Timer.After(K.LOOK_SEC, DR.Safe("plan hold", function() -- (a hand-in removes it too)
    if Nav._.turnedIn(q) or Nav._.inLog(q) then return end
    for _, s in ipairs(Nav.steps) do if s.q == q then H.Free(name(q) .. " left your log") return end end
  end))
end)
on("ZONE_CHANGED_NEW_AREA", function() H.Soon("you are in " .. zone()) end)
function H.Landed() H.Soon("you landed in " .. zone()) end
on("PLAYER_CONTROL_GAINED", H.Landed)
on("GROUP_JOINED", function() H.Soon("you joined a group") end)
for _, ev in ipairs({ "PLAYER_ALIVE", "PLAYER_UNGHOST" }) do on(ev, function() H.Soon("you died") end) end
-- the end of a fight or a boat looks only when an event came in it
function H.Clear() if due then local w = due; due = nil; H.Soon(w) end end
on("PLAYER_REGEN_ENABLED", H.Clear)
