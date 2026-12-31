-- Nav, part 5/9 (#153): objective progress, the activity focus, free nearby actions, ad-hoc focus.
local _, DR = ...
local Nav = DR.Nav
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local tinsert, tremove = table.insert, table.remove
-- the earlier parts' locals (Nav._)
local say, myLevel, flag = Nav._.say, Nav._.myLevel, Nav._.flag
local settings, state, hasPos, turnedIn = Nav._.settings, Nav._.state, Nav._.hasPos, Nav._.turnedIn
local inLog, objectivesDone, questInfo = Nav._.inLog, Nav._.objectivesDone, Nav._.questInfo
local questFactor, wasSkipped, indexRoute = Nav._.questFactor, Nav._.wasSkipped, Nav._.indexRoute
local TRAVEL, condFails, addHistory, startStep = Nav._.TRAVEL, Nav._.condFails, Nav._.addHistory, Nav._.startStep
local liveCall, inCombat, onTaxi = Nav._.liveCall, Nav._.inCombat, Nav._.onTaxi
-- Objective progress per quest (GetTime() of each gain): "never fight the player".
Nav.progress = {}
local K = {
  STICKY_SECONDS = 120, STICKY_EVENTS = 2,
  FOCUS_MARGIN = 60,
  NEAR_TURNIN_YD = 120,  -- a ready turn-in this close becomes the current action
  NEAR_ACCEPT_YD = 60,  -- ... and an accept the route uses later
  NEAR_DETOUR_SEC = 45,  -- ... or a turn-in whose detour from the way costs at most this
  NEAR_DETOUR_MAX_YD = 150,  -- #163: ... and only this close, or NEAR_DETOUR_MAX_SEC away
  NEAR_DETOUR_MAX_SEC = 30,
  SAID_AGAIN_SEC = 10,  -- #163: no second chat line about the same quest within this
  NEAR_HOLD_EXTRA = 30,  -- it stays current while within its range + this (hysteresis)
  NEAR_DECLINE_SEC = 600,  -- walked away from it: not offered again for this long
  NEAR_WORK_YD = 60, BATCH_N = 3, BATCH_YD = 150, FOLLOW_AHEAD = 3, FOLLOW_YD = 30,
  WORK_SEC = 60, WORK_COMBAT_SEC = 5, WORK_AHEAD = 5, -- credit, a kill or combat this recent, in the area of an open objective among the next WORK_AHEAD steps
  ADHOC_RECENT = 60,
  ADHOC_STALE = 120,
  ADHOC_VALUE_MIN = 0.5,  -- share of the route's XP per second
  ADHOC_SEC_PER_KILL = 30,  -- finding and killing one mob, for the estimate
  VENDOR_LOST_SEC = 60,  -- #1443: the way to a vendor with no known place, as a turn-in's with none (ESTIMATE)
  ADHOC_GAP_MARGIN = 2,  -- #799: progress windows at least this x the expected seconds to the next credit
  GROUND_HOLD_SEC = 180,
  TURNIN_HOLD = 60,
  TURNIN_NEAR = 450, ON_THE_WAY = 1.3, -- 450 yd
  MOUNT_EPIC_YD = 13, MOUNT_READ_SEC = 60,  -- a seen riding speed this fast is an epic mount; read again after this
  RELOCATE_FAR_YD = 800,
}
Nav.FocusK = K
function Nav:Sticky(q)
  local list = q and self.progress[q]
  if not list or objectivesDone(q) then return false end
  local now, k = GetTime(), 0
  for _, t in ipairs(list) do if now - t <= K.STICKY_SECONDS then k = k + 1 end end
  return k >= K.STICKY_EVENTS
end

function Nav:RecentProgress(q, secs)
  local list = q and self.progress[q]
  local t = list and list[#list]
  return t ~= nil and GetTime() - t <= secs
end

-- #324: a quest with a running timer keeps NOW on its step (live/Timed.lua)
local function timedHolds(s)
  local T = DR.Live and DR.Live.Timed
  return T ~= nil and T.Holds(s)
end

-- #1425: a step "near" or "reroute" put on NOW is left alone by the other one while you have not moved off it
local function pullKey(s) return tostring(s.type) .. ":" .. tostring(s.q or s._idx) end
function Nav:PullHolds(how, s)
  local p = self.pulled
  local yd = p and s and p.how == how and p.at[pullKey(s)]
  local d = yd and Nav.StepDistance(s)
  return d and d <= max(yd, K.NEAR_TURNIN_YD) + K.NEAR_HOLD_EXTRA or false
end

-- Put the steps `block` (indices > i, route order) in front of step i; `moving` marks them. first: the index in block
-- that goes in front (the nearest). Drops travel steps the move made pointless, saves nav.order; returns the dropped count.
function Nav:PullForward(i, block, moving, how, first)
  local n = state()
  if how == "near" or how == "reroute" then
    local at = {}
    for _, j in ipairs(block) do at[pullKey(self.steps[j])] = Nav.StepDistance(self.steps[j]) end
    self.pulled = { how = how, at = at }
  end
  local view = {}
  for j = 1, i - 1 do view[#view + 1] = self.steps[j] end
  if first and moving[first] then view[#view + 1] = self.steps[first] end
  for _, j in ipairs(block) do if j ~= first or not moving[first] then view[#view + 1] = self.steps[j] end end
  local after = #view
  for j = i, #self.steps do
    if not moving[j] then view[#view + 1] = self.steps[j] end
  end

    -- Drop a RUN or FLY whose next step is now closer to where you'll be than the travel's own start; a HEARTH or flight
    -- lands somewhere unknown, so the walk stops trusting `here` there.
  local here
  for j = after, 1, -1 do if hasPos(view[j]) then here = view[j] break end end
  local dropped = 0
  local k = after + 1
  while k <= min(#view, after + Nav.CoreK.REROUTE_AHEAD) do
    local s = view[k]
    local drop = false
    if (s.type == "RUN" or s.type == "FLY") and hasPos(s) and here then
      local nxt
      for m = k + 1, min(#view, k + 5) do if hasPos(view[m]) then nxt = view[m] break end end
      local dNext, dStart = nxt and Nav.PointDistance(here, nxt), Nav.PointDistance(here, s)
      drop = dNext ~= nil and (not dStart or dNext < dStart)
    end
    if drop then
      tremove(view, k)
      dropped = dropped + 1
      n.dropped = n.dropped or {}
      n.dropped[#n.dropped + 1] = s._idx
    else
      if s.type == "HEARTH" or s.type == "FLY" then
        here = (s.type == "FLY" and type(s.dest) == "table" and hasPos(s.dest)) and s.dest or nil
      elseif hasPos(s) then
        here = s
      end
      k = k + 1
    end
  end

  local order = {}
  for j, s in ipairs(view) do order[j] = s._idx end
  self.steps, n.order = view, order
  indexRoute(view, self.route)
  n.hold, n.holdSat = nil, nil
  addHistory(n, i, i, how)
  n.history[#n.history][5] = #block
  startStep(n)
  return dropped
end

-- #89: the live re-planner (DR.Replan) hands a whole new step view: its order goes to nav.order, `dropped` (travel
-- steps left out) to nav.dropped, and one history entry `how`.
function Nav:ApplyOrder(view, how, count, dropped)
  local n = state()
  if not n or type(view) ~= "table" then return false end
  local cur = self.steps[n.step]
  local order = {}
  for j, s in ipairs(view) do order[j] = s._idx end
  self.steps, n.order = view, order
  indexRoute(view, self.route)
  for _, s in ipairs(dropped or {}) do
    n.dropped = n.dropped or {}
    n.dropped[#n.dropped + 1] = s._idx
  end
  addHistory(n, n.step, n.step, how or "replan")
  n.history[#n.history][5] = count
  if self.steps[n.step] ~= cur then
    n.hold, n.holdSat = nil, nil
    startStep(n)
  end
  return true
end

-- whole: look at the whole remaining route with no distance cap (after a focused step).
function Nav:Reroute(force, whole)
  local n = state()
  if not n or not self.route then return false end
  if not force and (settings().autoReroute == false or (DR.Only and DR.Only.Active())) then return false end -- #839
  if inCombat() or onTaxi() then return false end
  local i = n.step
  local cur = self.steps[i]
  if not cur or cur.type == "DUNGEON" or cur.lpGoto then return false end -- #216: you asked for it
  if self:Satisfied(cur, true, i) then return false end
  if cur.q and (self:Sticky(cur.q) or cur.q == self.activeQ) then return false end
  if timedHolds(cur) then return false end
  local asked = force and not whole -- /dr reroute
  if not asked and self:PullHolds("near", cur) then return false end -- #1425
  local pm = DR.Pos()
  if not pm then return false end
  local curPos = hasPos(cur) and cur or self:NextPos(i)
  local dCur = curPos and Nav.StepDistance(curPos)
  local far = not dCur or dCur > Nav.CoreK.REROUTE_FAR or (curPos and curPos.map ~= pm)
  if not far and not force then return false end

  -- The nearest ready step ahead (normally stopping at a dungeon block).
  local last = whole and #self.steps or min(#self.steps, i + Nav.CoreK.REROUTE_AHEAD)
  local best, bestD
  for j = i + 1, last do
    local s = self.steps[j]
    if s.type == "DUNGEON" and not whole then last = j - 1 break end
    local left = not asked and (s.type == "TURNIN" or s.type == "ACCEPT") and self.nearDeclined[s.q] -- #1425: walked away from it
    if hasPos(s) and not (left and GetTime() - left < K.NEAR_DECLINE_SEC) and self:Ready(s, j) then
      local d = Nav.StepDistance(s)
      local ok
      if whole then ok = d and (not dCur or d < dCur * 0.75)
      else ok = d and d <= Nav.CoreK.REROUTE_NEAR and (not dCur or d < dCur / 2) end
      if ok and (not bestD or d < bestD) then best, bestD = j, d end
    end
  end
  if not best then return false end
  -- A travel step whose next stop is the nearest ready step handles itself (arrival rules).
  if TRAVEL[cur.type] and self.steps[best] == self:NextPos(i) then return false end

  -- Its hub's ready steps, in route order, that may jump ahead.
  local hub = self.steps[best]._hub
  local moving, block = {}, {}
  for j = i + 1, last do
    local s = self.steps[j]
    if s._hub == hub and self:Ready(s, j) then moving[j] = true end
  end
  for j = i + 1, last do
    if moving[j] then
      if self:CanJump(self.steps[j], j, i, moving, whole) then block[#block + 1] = j else moving[j] = nil end
    end
  end
  if #block == 0 then return false end
  local firstS = self.steps[moving[best] and best or block[1]]   -- #368: PullForward puts the nearest first
  local firstD = firstS and hasPos(firstS) and Nav.StepDistance(firstS) or nil
  local dropped = self:PullForward(i, block, moving, "reroute", best)

  -- Too many re-routes means the plan doesn't fit any more (focus follow-ups don't count).
  if not whole then
    n.reroutes = n.reroutes or {}
    local now = time()
    n.reroutes[#n.reroutes + 1] = now
    while #n.reroutes > 0 and now - n.reroutes[1] > 1800 do tremove(n.reroutes, 1) end
    if #n.reroutes > 3 and not n.replan then
      n.replan = true
      say("re-routed often: the route will be planned again")
      if DR.Replan and DR.Replan.LiveWant then DR.Replan:LiveWant("re-routed often", true) end
    end
  end

    -- the steps by name ("accept X first (236 yd); then turn in Y"), never the zone three times
  local function label(s, chat)
    if type(s) ~= "table" then return "the next step" end
    local t, what = self:StepTitle(s)
    local UI = DR.UI
    local verb = UI and type(UI.TYPE_LABEL) == "table" and UI.TYPE_LABEL[t] or tostring(t or "step")
    verb = tostring(verb):lower()
    if s.q and chat then what = Nav.ChatName(s.q, what) end
    return (what and what ~= "") and (verb .. " " .. tostring(what)) or verb
  end
  local function line(chat)
    return format("Re-routed: %s first%s%s; then %s%s", label(firstS, chat),
      firstD and format(" (%d yd)", floor(firstD + 0.5)) or "",
      #block > 1 and format(", %d more here", #block - 1) or "", label(cur, chat),
      dropped > 0 and format(" (%d travel step%s dropped)", dropped, dropped == 1 and "" or "s") or "")
  end
  say(line(true))
  if DR.RecDecision then DR:RecDecision("reroute", firstS and firstS._idx, firstS and firstS.q, line(false)) end
  self:SkipSatisfied(false, "reroute")
  self:StepChanged()
  return true
end

-- Activity focus: follow what the player is doing: (a) in the area of an open COMPLETE step -> that step; (b) progress
-- on another quest -> its COMPLETE (ad-hoc COMPLETE + TURNIN); (c) a focused step done -> re-sequence the route.

-- Free nearby actions (#48): ready turn-ins and accepts next to you come before the route; at a camp (#170) a lone
-- turn-in waits unless one is this close, BATCH_N are ready within BATCH_YD, or its NPC gives a route accept ahead.
-- Ad-hoc focus (quests the route doesn't have) needs recent objective progress and enough XP for its seconds (Plan.K.focusLedger).

Nav.focusT = {}      -- questID -> GetTime() it took the focus
Nav.nearDeclined = {} -- questID -> GetTime() the player walked away from its near action

local function inArea(s)
  if not (s and (s.type == "COMPLETE" or s.type == "GRIND") and hasPos(s)) then return false end
  local d = Nav.StepDistance(s)
  return d ~= nil and d <= (s.radius or 0) + K.FOCUS_MARGIN, d
end

local function openComplete(s, j)
  return s.type == "COMPLETE" and s.q and inLog(s.q) and not Nav:Satisfied(s, false, j) and not Nav:IsDeferred(s.q)
end
-- an open objective or a planned grind still to do
local function openWork(s, j)
  return openComplete(s, j) or (s.type == "GRIND" and not Nav:Satisfied(s, false, j))
end

-- you are working: objective credit, a kill or combat lately, in the area of an open objective among the next WORK_AHEAD steps
function Nav:Working(i)
  local now = GetTime()
  local active = inCombat() or now - (self.combatEndT or -1e9) <= K.WORK_COMBAT_SEC
    or now - (self.killT or -1e9) <= K.WORK_SEC
  if not active then
    for _, list in pairs(self.progress) do
      local t = list[#list]
      if t and now - t <= K.WORK_SEC then active = true break end
    end
  end
  if not active then return false end
  for j = i, min(#self.steps, i + K.WORK_AHEAD - 1) do
    local s = self.steps[j]
    if openWork(s, j) and inArea(s) then return true end
  end
  return false
end

-- you stand on step s's ground: it is current, its objectives (or grind) are open and you are in its area; another
-- quest's mobs fought there don't take NOW from it (Live:TickObjective).
function Nav:OnStepGround(s)
  local n = state()
  local i = n and n.step
  if not (s and i and self.steps[i] == s) then return false end
  return openWork(s, i) and inArea(s) and true or false
end

-- same-ground hysteresis: the step you work keeps NOW on its ground while it moved within GROUND_HOLD_SEC.
function Nav:HoldGround(cur)
  if not self:OnStepGround(cur) then return false end
  if cur.q and self:RecentProgress(cur.q, K.GROUND_HOLD_SEC) then return true end
  return GetTime() - (self.stepStartT or 0) < K.GROUND_HOLD_SEC
end

-- Pull `targets` (indices) plus the ready steps of the first target's hub to the front. how: the history word.
function Nav:Focus(targets, label, why, how)
  local n = state()
  local i = n.step
  local moving = {}
  for _, j in ipairs(targets) do if j > i then moving[j] = true end end
  local hub = self.steps[targets[1]] and self.steps[targets[1]]._hub
  for j = i + 1, #self.steps do
    local s = self.steps[j]
    if hub and s._hub == hub and self:Ready(s, j) then moving[j] = true end
  end
  local block = {}
  for j = i + 1, #self.steps do
    if moving[j] then
      if self:CanJump(self.steps[j], j, i, moving, true) then block[#block + 1] = j else moving[j] = nil end
    end
  end
  if #block == 0 then return false end
  for _, j in ipairs(block) do
    local s = self.steps[j]
    if s.type == "COMPLETE" then s._focus = true end
  end
  self:PullForward(i, block, moving, how or "focus", targets[1])
  say(format("Focus: %s (%s)", label, why))
  self:SkipSatisfied(false, how or "focus")
  self:StepChanged()
  return true
end

-- (a) every few seconds out of combat.
function Nav:AreaFocus()
  local n = state()
  if not n or not self.route or inCombat() or onTaxi() then return false end
  local i = n.step
  local cur = self.steps[i]
  if cur and cur.q and self:Sticky(cur.q) then return false end
  if self:NearHold(cur) then return false end -- a free action next to you comes first (#48)
  -- Already on it: in its area, or an ad-hoc objective (no area) with progress lately.
  if cur and openComplete(cur, i) and (inArea(cur) or (cur.adhoc and self:RecentProgress(cur.q, K.STICKY_SECONDS))) then
    return false
  end
  local cands = {}
  for j = i, #self.steps do
    local s = self.steps[j]
    if openComplete(s, j) then
      local ok, d = inArea(s)
      if ok and not DR.Replan.Cave.Holds(self, cur, s.q) then cands[#cands + 1] = { j = j, d = d } end -- (#1428)
    end
  end
  if #cands == 0 then return false end
  table.sort(cands, function(a, b) return a.d < b.d end)
  local targets = {}
  for _, c in ipairs(cands) do targets[#targets + 1] = c.j end
  local s = self.steps[cands[1].j]
  return self:Focus(targets, s.name or Nav.QuestName(s.q), "you're in its area")
end

-- the locals the later parts use (Nav._)
Nav._.K, Nav._.timedHolds, Nav._.openComplete, Nav._.openWork = K, timedHolds, openComplete, openWork
