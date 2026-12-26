-- Plan codes, part 3 (#911): the router adapts a code to where you are. Travel steps are hints (passed once done past,
-- stood past or a detour); milestones (dungeons, marked steps, the last goal) keep their place, and the router orders
-- the free steps between them for the least time (unless order "given"). docs/WEBSITE.md "DRP1 payload".
local _, DR = ...
local Nav, PC = DR.Nav, DR.PlanCode
local A = {}
PC.Adapt = A

local tonumber, tostring, type, pairs, ipairs = tonumber, tostring, type, pairs, ipairs
local min = math.min
local hasPos, flag = Nav._.hasPos, Nav._.flag
local inLog, turnedIn, objectivesDone = Nav._.inLog, Nav._.turnedIn, Nav._.objectivesDone
local K, QUEST, OTHER = PC.K, PC.QUEST, PC.OTHER
local NONE = {}
local STAGE = { ACCEPT = 1, COMPLETE = 2, TURNIN = 3 }
local WORDS = { "boat", "ship", "zeppelin", "zep", "tram", "portal", "fly", "flight", "hearth", "hearthstone", "ride",
  "travel", "dock" }

-- "travel" (fly, hearth, a travel note), "note" (a plain note, or a kind this version does not know), nil (a goal)
function PC.Hint(e)
  local t = e.t
  if t == "fly" or t == "hearth" then return "travel" end
  if t == "note" then
    if e.travel then return "travel" end
    local s = tostring(e.text or ""):lower()
    if s:find("->", 1, true) or s:find("\226\134\146", 1, true) then return "travel" end -- (-> or the arrow sign)
    for _, w in ipairs(WORDS) do if s:find("%f[%a]" .. w .. "%f[%A]") then return "travel" end end
    return "note"
  end
  if QUEST[t] or OTHER[t] then return nil end
  return "note"
end

-- A milestone keeps its place: every step before it stays before, every one after stays after.
function PC.Milestone(e) return e.t == "dungeon" or e.milestone == true or e.milestone == 1 end

-- The router orders the code's free steps: every code but one marked order "given" (#911)
function PC.Routed(code) return type(code) == "table" and code.order ~= "given" end

-- Entry e done, as a sign of where you went: its quest (turned in; taken for a pick-up), a dungeon's quests
local function entryDone(e)
  if e.open then return false end -- (#1230: a pooled run a plan names no quest for ends when you leave it)
  if e.till then return PC.GoalMet(e.till) end -- (#1239)
  local t, q = e.t, tonumber(e.q)
  if q then
    if t == "pickup" or t == "accept" then return (inLog(q) or turnedIn(q)) and true or false end
    if t == "objective" then return (turnedIn(q) or objectivesDone(q)) and true or false end
    return turnedIn(q) and true or false
  end
  local quests = t == "dungeon" and PC.RunQuests(e)
  if quests then
    for _, dq in ipairs(quests) do
      if not (turnedIn(dq) or objectivesDone(dq)) then return false end
    end
    return true
  end
  return false
end
A.EntryDone = entryDone

-- The entries done when the plan started: no sign of where you went since. -> {[i] = true}
function A.Pre(code)
  local pre = {}
  for i, e in ipairs(code.steps) do if entryDone(e) then pre[i] = true end end
  return pre
end

-- The last entry done since the start (0: none): every hint before it is passed.
function A.LastDone(R)
  local steps, pre = R.code.steps, type(R.pre) == "table" and R.pre or {}
  for i = #steps, R.at or 1, -1 do
    if not pre[i] and entryDone(steps[i]) then return i end
  end
  return 0
end

function A.LastGoal(code)
  for i = #code.steps, 1, -1 do if not PC.Hint(code.steps[i]) then return i end end
  return 0
end

local function herePt()
  local m, x, y = DR.Pos()
  if m and x and y then return { map = m, x = x, y = y } end
  return nil
end

-- The seconds a -> b, or nil when nothing prices it (another map and no travel net)
function A.Leg(a, b, first)
  if not (hasPos(a) and hasPos(b)) then return nil end
  if a.map == b.map and a.x == b.x and a.y == b.y then return 0 end
  local T = DR.TravelNet
  if T and T.Way then
    local ok, w = pcall(T.Way, a, b, not first)
    if ok and type(w) == "table" and tonumber(w.sec) then return w.sec end
  end
  local d = a.map == b.map and Nav.PointDistance(a, b)
  return d and d / DR.Only.K.RUN_YDS or nil
end

-- Where a travel hint sends you through: the flight master (else the landing), the inn of the Hearthstone (jump)
local function place(h)
  if h.type == "FLY" then
    if hasPos(h) then return h end
    if type(h.dest) == "table" and hasPos(h.dest) then return h.dest end
  elseif h.type == "HEARTH" then
    local ok, b = pcall(Nav.BindSpot, Nav)
    if ok and b and (not h.to or tostring(h.to):lower() == tostring(b.name):lower()) then
      return { map = b.map, x = b.x, y = b.y, jump = true }
    end
  end
  return nil
end

-- The seconds hint h adds on the way prev -> g (nil: not priced)
local function detour(h, prev, g, first)
  local p = place(h)
  if not (p and prev and g) then return nil end
  local direct, back = A.Leg(prev, g, first), A.Leg(p, g, false)
  local to = p.jump and K.HEARTH_SEC or A.Leg(prev, p, first)
  if not (direct and back and to) then return nil end
  return to + back - direct
end
A.Detour = detour

-- You stand at or past travel hint h on the way to g: landed, in its town, nearer g than its flight master
local function reached(h, g)
  local probe = {}
  for k, v in pairs(h) do probe[k] = v end
  if Nav:Satisfied(probe, false, nil) then return true end
  if hasPos(h) and g and hasPos(g) then
    local dn, dh = Nav.StepDistance(g), Nav.StepDistance(h)
    if dn and dh and dn < dh then return true end
  end
  return false
end

local function isTravel(h) return h.pcHint == "travel" and h.type ~= "NOTE" and not h.mkey end

-- The list without the hints you made pointless: each group of hints with the goal after it, a detour from the stop
-- before (from: where you stand) drops the group's travel, and in front of the first goal, one you stand past.
function A.Pass(list, from)
  local out, prev, first, n, k = {}, from, true, #list, 1
  while k <= n do
    local j = k
    while j <= n and list[j].pcHint do j = j + 1 end
    local g
    for x = j, n do if not list[x].pcHint and hasPos(list[x]) then g = list[x] break end end
    local drop, upto = false, k - 1
    for x = k, j - 1 do
      if isTravel(list[x]) and place(list[x]) then
        local d = detour(list[x], prev, g, first)
        drop = d ~= nil and d > K.HINT_SEC
        break
      end
    end
    if drop then upto = j - 1
    elseif first then
      for x = j - 1, k, -1 do
        if isTravel(list[x]) and reached(list[x], g) then upto = x break end
      end
    end
    for x = k, j - 1 do
      if not (x <= upto and list[x].pcHint == "travel" and not list[x].mkey) then out[#out + 1] = list[x] end
    end
    if j <= n then
      out[#out + 1] = list[j]
      if hasPos(list[j]) then prev = list[j] end
      first = false
    end
    k = j + 1
  end
  return out
end

-- The goals, the hints in front of each goal entry (lead[entry]), the hints after the last goal
local function split(defs)
  local goals, lead, pend = {}, {}, {}
  for _, a in ipairs(defs) do
    if a.pcHint then pend[#pend + 1] = a
    else
      if #pend > 0 then
        local l = lead[a.pcI] or {}
        for _, h in ipairs(pend) do l[#l + 1] = h end
        lead[a.pcI], pend = l, {}
      end
      goals[#goals + 1] = a
    end
  end
  return goals, lead, pend
end

-- Each step after the one before it of its entry, after an earlier stage of its quest, and a giver after the hand-ins
-- of the quests before it that its own quest needs (#860)
local function predsOf(seg)
  local preds, last, handin = {}, {}, {}
  for k, a in ipairs(seg) do
    preds[k] = {}
    if last[a.pcI] then preds[k][last[a.pcI]] = true end
    last[a.pcI] = k
    local st = a.q and STAGE[a.type]
    for j = 1, st and k - 1 or 0 do
      local b = seg[j]
      if b.q == a.q and (STAGE[b.type] or 9) < st then preds[k][j] = true end
    end
    local pr = a.type == "ACCEPT" and a.q and Nav.Prereqs(a.q) or nil
    for _, p in ipairs(pr and pr.all or NONE) do if handin[p] then preds[k][handin[p]] = true end end
    for _, p in ipairs(pr and pr.any or NONE) do if handin[p] then preds[k][handin[p]] = true end end
    if a.type == "TURNIN" and a.q then handin[a.q] = k end
  end
  return preds
end

A.Split, A.PredsOf = split, predsOf -- (#1231: route/PlanPoolSearch.lua)

local function lastPlace(list)
  for k = #list, 1, -1 do if hasPos(list[k]) then return list[k] end end
  return nil
end

-- One segment's goals for the least time (#911): from where the last ended (else where you stand) to its anchor
-- (the next milestone; nil: free end). A goal with no place rides with the placed goal after it. -> the goals
local function orderSeg(seg, from, to)
  local preds, placed, ride, wait, carrier = predsOf(seg), {}, {}, {}, {}
  for k, a in ipairs(seg) do
    if hasPos(a) then
      placed[#placed + 1] = a
      ride[#placed], carrier[k], wait = wait, #placed, {}
    else wait[#wait + 1] = k end
  end
  for c, ks in ipairs(ride) do for _, k in ipairs(ks) do carrier[k] = c end end
  local hp = {}
  for c = 1, #placed do hp[c] = {} end
  for k = 1, #seg do
    local c = carrier[k]
    for p in pairs(c and preds[k] or {}) do
      local cp = carrier[p]
      if cp and cp ~= c then hp[c][cp] = true end
    end
  end
  local out = {}
  for _, c in ipairs(#placed > 1 and DR.Only.OrderDefs(placed, hp, from, to) or (#placed == 1 and { 1 } or {})) do
    for _, k in ipairs(ride[c]) do out[#out + 1] = seg[k] end
    out[#out + 1] = placed[c]
  end
  for _, k in ipairs(wait) do out[#out + 1] = seg[k] end -- (no placed goal after them: last, in the code's order)
  return out
end

-- The router's order (#911): milestones and the code's last goal keep their place; the free goals between two go for
-- the least time, each segment ending next to the milestone after it (past the window: at nextPt, the code's next
-- goal); only the first ROUTER_MAX; each hint before its goal
function A.Order(R, defs, nextPt)
  local goals, lead, tail = split(defs)
  local steps, lastGoal = R.code.steps, A.LastGoal(R.code)
  local fixed = {}
  for k, a in ipairs(goals) do fixed[k] = PC.Milestone(steps[a.pcI]) or a.pcI == lastGoal end
  local function anchor(k) -- the first placed goal from goals[k] on: where the segment before it must end
    for x = k, #goals do if hasPos(goals[x]) then return goals[x] end end
    return nextPt
  end
  local ordered, seg, budget = {}, {}, K.ROUTER_MAX
  local function flush(k)
    local n = min(#seg, budget)
    local head = {}
    for x = 1, n do head[x] = seg[x] end
    local from = #ordered > 0 and lastPlace(ordered) or nil
    local to = n == #seg and anchor(k) or seg[n + 1]
    for _, a in ipairs(n > 1 and orderSeg(head, from, to) or head) do ordered[#ordered + 1] = a end
    for x = n + 1, #seg do ordered[#ordered + 1] = seg[x] end
    budget, seg = budget - n, {}
  end
  for k, a in ipairs(goals) do
    if fixed[k] then
      flush(k)
      ordered[#ordered + 1] = a
    else
      seg[#seg + 1] = a
    end
  end
  flush(#goals + 1)
  local out, led = {}, {}
  for _, a in ipairs(ordered) do
    if not led[a.pcI] then
      for _, h in ipairs(lead[a.pcI] or {}) do out[#out + 1] = h end
      led[a.pcI] = true
    end
    out[#out + 1] = a
  end
  for _, h in ipairs(tail) do out[#out + 1] = h end
  return out
end

-- A window's defs as the route: ordered by the router (not with order "given"), then the hints you made pointless
-- passed. nextPt: the code's next goal past the window, where its last segment heads
function A.Arrange(R, defs, nextPt)
  if #defs > 0 then defs = DR.PlanPool.Order({ R = R, defs = defs, nextPt = nextPt }) end
  return DR.PlanPool.Moves.Into(A.Pass(defs, herePt())) -- (#1231: a bind, Hearthstone or flight that pays)
end

-- NOW or NEXT shows a step you made pointless, or a later step is done out of order -> true
function A.Stale(R)
  local route, n, steps = Nav.route, DingRushLog and DingRushLog.nav, Nav.steps
  if not (route and route.source == "code" and route.made == R.made and type(n) == "table") then return false end
  local i = tonumber(n.step) or 1
  while steps[i] and not steps[i].pcHint and Nav:Satisfied(steps[i], false, i) do i = i + 1 end
  local pre, hintI, list, goals = type(R.pre) == "table" and R.pre or {}, nil, {}, 0
  local router = PC.Routed(R.code)
  for j = i, #steps do
    local s = steps[j]
    if s.pcI then
      if s.pcHint then hintI = hintI or s.pcI
      elseif j > i and (router or (hintI and s.pcI > hintI)) and not pre[s.pcI] and entryDone(R.code.steps[s.pcI] or {}) then
        return true
      end
    end
    if goals < 2 then
      list[#list + 1] = s
      if not s.pcHint then goals = goals + 1 end
    end
  end
  return #A.Pass(list, herePt()) < #list
end

-- A route step's key across installs: the steps you skipped stay skipped when the route is made anew
function A.SkipKey(i, a) return tostring(i) .. ":" .. tostring(a.type) .. ":" .. tostring(a.q or a.name) end
function A.KeepSkips(R)
  local n = DingRushLog.nav
  for _, j in ipairs(type(n) == "table" and type(n.skipped) == "table" and n.skipped or {}) do
    local s = Nav.steps[j]
    if s and s.pcI then
      R.skip = type(R.skip) == "table" and R.skip or {}
      R.skip[A.SkipKey(s.pcI, s)] = true
    end
  end
end

-- Look again (you moved, a quest step was done): a code's route made anew when NOW or NEXT went stale. -> true then
function A.Refresh(why)
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  if A.busy or not (type(R) == "table" and R.code) or DR.PlanHold.Wait(why) then return false end -- (#1232)
  A.busy = true
  local ok, stale = pcall(A.Stale, R)
  if ok and stale then
    if not R.pool then A.KeepSkips(R) end
    ok, stale = pcall(DR.Only.Install, why or "adapt")
  end
  A.busy = nil
  if not ok then DR:Error("plan code adapt", stale) return false end
  return stale and true or false
end

-- #1224: the running plan's goal looked at (its kind: only for a goal of that kind); reached: the plan ends. -> true then
function A.GoalCheck(kind)
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  local g = type(R) == "table" and type(R.code) == "table" and R.code.goal
  local pool = type(R) == "table" and R.pool and DR.PlanPool.HasGoal(kind, true) -- #1230
  if A.busy or not pool and (type(g) ~= "table" or (kind and g.t ~= kind)) then return false end
  if InCombatLockdown and InCombatLockdown() then return false end -- (PLAYER_REGEN_ENABLED looks again)
  return (pool or PC.GoalMet(g)) and PC.Next(R) or false
end
-- the client's value is a moment behind its event; a standing is read REP_DEBOUNCE s after it (data/RecorderRep.lua)
local GOAL_EVENTS = { BAG_UPDATE_DELAYED = { "item", 0 }, SKILL_LINES_CHANGED = { "skill", 1 }, PLAYER_LEVEL_UP = { "level", 1 },
  UPDATE_FACTION = { "rep", DR.Recorder.K.REP_DEBOUNCE + 1 }, TAXIMAP_OPENED = { "taxi", 1 }, --[[#1239]] PLAYER_REGEN_ENABLED = { nil, 0 } }
for ev, x in pairs(GOAL_EVENTS) do
  local kind, wait = x[1], x[2]
  local look = DR.Safe("plan goal", function() A.GoalCheck(kind) end)
  DR:On(ev, function()
    local R = DingRushLog and DingRushLog.lpOnly
    local s = type(R) == "table" and Nav:Current()
    if s and s.till and s.till.t == kind then C_Timer.After(wait, function() Nav:SoonCheck() end) end -- #1239
    if not (type(R) == "table" and type(R.code) == "table" and (R.code.goal or R.pool and DR.PlanPool.HasGoal())) then return end
    if wait > 0 then C_Timer.After(wait, look) else look() end
  end)
end
for _, ev in ipairs({ "ZONE_CHANGED_NEW_AREA", "PLAYER_CONTROL_GAINED" }) do
  DR:On(ev, function() A.Refresh("moved") end)
end
