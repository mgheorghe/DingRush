-- Nav, part 2/9 (#153): step satisfaction and moving between steps.
local _, DR = ...
local Nav = DR.Nav
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, tostring, type, ipairs = string.format, tonumber, tostring, type, ipairs
local concat, tremove = table.concat, table.remove
-- #153: the earlier parts' locals (Nav._)
local say, myLevel, myXP, myXPMax, flag = Nav._.say, Nav._.myLevel, Nav._.myXP, Nav._.myXPMax, Nav._.flag
local state = Nav._.state
local hasPos, itemCount, zoneIs, turnedIn = Nav._.hasPos, Nav._.itemCount, Nav._.zoneIs, Nav._.turnedIn
local inLog, objectivesDone, questInfo = Nav._.inLog, Nav._.objectivesDone, Nav._.questInfo
local wasSkipped = Nav._.wasSkipped
local function grindLevel(s)
  if s.level then return tonumber(s.level) end
  local note = s.note or ""
  return tonumber(note:match("[Uu]ntil [Ll]?(%d+)")) or tonumber(note:match("[Tt]o [Ll]evel (%d+)"))
end

-- new #115: a GRIND step's live target: the level with its fraction (untilLevel + untilXP of that level's XP),
-- the one value the row, the hint and the done test read; nil without a target of its own (whole-level or quota)
function Nav.GrindTarget(s)
  if type(s) ~= "table" then return nil end
  -- the catch-up and arrive-ready steps ("N more X here") keep their N-kill quota: the untilLevel the router gives
  -- them (the line's projected level, for the record) must not keep the player killing past N kills
  if s.v6 == "catchup" then return nil end
  local ul = tonumber(s.untilLevel)
  if not ul or ul < 1 then return nil end
  local xpTo = DR.Plan and DR.Plan.XP and DR.Plan.XP[floor(ul)]
  local fx = tonumber(s.untilXP) or 0
  return ul + ((xpTo and xpTo > 0) and fx / xpTo or 0)
end
-- the XP still to get to it from where you are (0 at or past it); nil without a live target
function Nav.GrindXPLeft(s)
  local tg = Nav.GrindTarget(s)
  local XB = DR.Plan and DR.Plan.XPBetween
  if not (tg and XB) then return nil end
  local lv, xp, mx = myLevel(), myXP(), myXPMax()
  local cur = lv + (mx and mx > 0 and min(1, (xp or 0) / mx) or 0)
  if cur >= tg - 1e-9 then return 0 end
  return XB(cur, tg)
end

local TRAVEL = { RUN = true, FLY = true, HEARTH = true, BIND = true, GETFP = true }
local MANUAL = { NOTE = true, CRAFT = true, BUY = true, TRAIN = true, GRIND = true, DUNGEON = true, LOGOFF = true,
  BUFF = true, COOK = true, AH = true } -- (new #115: a skipped AH stop is passed after a later turn-in, as a BUY)
local QUESTSTEP = { ACCEPT = true, COMPLETE = true, TURNIN = true }

-- The next step after i that has a position (within a few steps).
function Nav:NextPos(i)
  for j = i + 1, min(#self.steps, i + 5) do
    if hasPos(self.steps[j]) then return self.steps[j] end
  end
  return nil
end

local function near(s, yards)
  local d = Nav.StepDistance(s)
  return d ~= nil and d <= (yards or s.radius or Nav.CoreK.ARRIVE_YARDS)
end

local function nearNext(i)
  local t = Nav:NextPos(i)
  return t ~= nil and near(t, max(Nav.CoreK.ARRIVE_YARDS, t.radius or 0))
end

-- COMPLETE.obj = { 1, 3 }: those objectives of GetQuestObjectives(q) are finished.
local function objectivesSubsetDone(q, idx)
  if not inLog(q) or not C_QuestLog.GetQuestObjectives then return false end
  local objs = DR.LogObjectives(q)
  if type(objs) ~= "table" then return false end
  for _, k in ipairs(idx) do
    local o = objs[k]
    if not o then return false end
    local fin = o.finished
    if fin == nil and o.numRequired then fin = (o.numFulfilled or 0) >= o.numRequired end
    if not fin then return false end
  end
  return true
end

-- cond = { minLevel = 27 } (skip below that level) or { ifNotDone = 123 } (skip once 123 is turned in).
local function condFails(c)
  if type(c) ~= "table" then return false end
  local ml = tonumber(c.minLevel)
  if ml and myLevel() < ml then return true end
  local nd = tonumber(c.ifNotDone)
  if nd and turnedIn(nd) then return true end
  return false
end

-- #139: the first step after i still to do -> step, index or nil: a quest step whose quest failed, or was turned
-- in, taken or finished meanwhile, is passed over, so "Next" never names a quest you just handed in. #1392: so is a
-- grind whose target you have reached ("Grind 0 XP").
function Nav:NextOpen(i)
  local failed = DingRushLog and DingRushLog.nav and DingRushLog.nav.failed or nil
  for j = (tonumber(i) or 0) + 1, #self.steps do
    local s = self.steps[j]
    local t = s.type
    local quest = t == "ACCEPT" or t == "COMPLETE" or t == "TURNIN"
    if s.v6 ~= "killmore" and not (t == "GRIND" and self:Satisfied(s, false, j)) -- (#463: decided when you leave its camp)
      and not (quest and s.q and ((type(failed) == "table" and failed[s.q]) or self:Satisfied(s, false, j))) then return s, j end
  end
  return nil
end

-- #201: standing still in a rested area (a town or inn) this long ends a travel step; a mailbox closed this
-- shortly before a mail step began counts for it
Nav.TOWN_STILL_SEC, Nav.MAIL_CLOSE_GRACE = 300, 60 -- 300 s: a legit wait at a flight master
function Nav:StoodInTown()
  if flag(UnitOnTaxi) or not (IsResting and DR.Plain(IsResting())) then return false end
  local now, st = GetTime(), Nav.stepStartT or 0
  return now - (Nav._.lastActive or now) >= Nav.TOWN_STILL_SEC and now - st >= Nav.TOWN_STILL_SEC
end

-- isCurrent: event flags and per-step XP count only for the step shown; i: the step's index (travel steps also
-- look at the next positioned step).
function Nav:Satisfied(s, isCurrent, i)
  if not s then return false end
  local t, q = s.type, s.q
  if s.fetch then return DR.PlanCode.Fetch.Have(s.fetch, s.need) end -- (#1331: only its items end a fetch, never the place)
  if s.till and DR.PlanCode.GoalMet(s.till) then return true end -- (#1239: a plan step with its own end)
  if s.takes and DR.PlanPool.Items.Spent(s) then return true end -- (#1373: what it brings is handed in)
  if type(s.get) == "table" then -- #747: an item step is done once its item (or what is made from it) is in the bags
    for _, id in ipairs(s.get) do if itemCount(id) >= (tonumber(s.getN) or 1) then return true end end -- (#839: getN of it)
    return false
  end
  if isCurrent and s.mkey and DR.PlanPool.Moves.Late(s) then return true end -- #1231
  local f = isCurrent and self.flags or {}
  if isCurrent and TRAVEL[t] and not (t == "FLY" and s.mode == "boat") and not s.lpGoto and self:StoodInTown() then
    return true
  end
  if t == "ACCEPT" then
    return q and (inLog(q) or turnedIn(q)) or false
  elseif t == "COMPLETE" then
    if not q then return false end
    if turnedIn(q) or objectivesDone(q) then return true end
    -- #115: an explore step is done on the quest's explore (event) objective, its other step (noExplore, live
    -- routes) on the rest; without an event, the obj list says. #160: a craft step is done on its item's
    -- objective (else the bags hold them), the quest's other step (noCraft) on the rest.
    if type(s.craft) == "table" then
      local cd = Nav.CraftDone(q, { s.craft.name })
      if cd ~= nil then return cd end
      return s.craft.item ~= nil and itemCount(s.craft.item) >= (tonumber(s.craft.n) or 1)
    elseif s.explore then
      local ex = Nav.ExploreDone(q)
      if ex ~= nil then return ex end
    elseif s.noExplore then
      local r = Nav.RestDone(q)
      if r ~= nil then return r end
    elseif type(s.noCraft) == "table" then
      local r = Nav.CraftDone(q, s.noCraft, true)
      if r ~= nil then return r end
    end
    return type(s.obj) == "table" and #s.obj > 0 and objectivesSubsetDone(q, s.obj)
  elseif t == "TURNIN" then
    return q and turnedIn(q) or false
  elseif t == "RUN" then
    -- (#216: a place you asked for is reached there, not by being near the step after it)
    return (hasPos(s) and near(s)) or (i ~= nil and not s.lpGoto and nearNext(i))
  elseif t == "FLY" and s.mode == "boat" then
    return Nav.BoatCrossed(s)
  elseif t == "FLY" then
    if f.landed then return true end
    local dest = s.dest
    if type(dest) == "table" and dest.map and dest.x and dest.y then
      local d = Nav.Vector(dest.map, dest.x, dest.y)
      if d and d <= Nav.CoreK.FLY_DEST_YARDS then return true end
    end
    -- Already nearer the next step than the flight master: flown, ran or ported there.
    local nx = i and self:NextPos(i)
    if nx and hasPos(s) then
      local dn, dfm = Nav.StepDistance(nx), Nav.StepDistance(s)
      if dn and dfm and dn < dfm then return true end
    end
    return false
  elseif t == "HEARTH" then
    return f.hearthed or zoneIs(s.to) or (i ~= nil and nearNext(i))
  elseif t == "GETFP" then
    return f.gotFP or false
  elseif t == "BIND" then
    if f.bound then return true end
    local bind = GetBindLocation and GetBindLocation()
    return s.at ~= nil and bind ~= nil and bind:lower() == tostring(s.at):lower()
  elseif t == "TRAIN" then
    return f.trained or false
  elseif t == "LOGOFF" then
    -- #60: done once you logged off (or reloaded) at it; skipped early in a session (not the time to stop)
    local n = state()
    if n and n.loggedOff == i then return true end
    if DR.Race and DR.Race() then return true end -- #481: racing, a log-off is lost time
    local played, usual = self:PlayMinutes(), self:UsualSessionMinutes()
    return played ~= nil and usual ~= nil and played < usual * 0.5
  elseif t == "GRIND" then
    if type(s.rep) == "table" then return DR.Rep.Reached({ key = s.rep[1], target = s.rep[2] }) end -- #841
    -- new #115: a live target is done at that target (the value the row counts down to), before the whole level
    -- a note says ("to level 13.52", "grind to level 13 (+5928 XP)" both read 13), not at the plan's XP quota
    local left = Nav.GrindXPLeft(s)
    -- #463: a kill-more step passes unless Plan.KillMore asks for kills (ahead, switched off, or past the step cap)
    if s.v6 == "killmore" then return not (DR.Plan.KillMore and DR.Plan.KillMore(left or 0, s.x1, DR.Plan.KillSecNow())) end
    if left then return left <= 0 end
    local lvl = grindLevel(s)
    if lvl and myLevel() >= lvl then return true end
    local n = state()
    return isCurrent and s.xp ~= nil and n ~= nil and (n.stepGain or 0) >= s.xp
  elseif t == "DUNGEON" then
    if type(s.quests) == "table" and #s.quests > 0 then
      local all, plan, Runs = true, s.lpOnly or s.wants, DR.PlanPool.Runs -- (#1373: a plan's run also hands in who is inside)
      for _, dq in ipairs(s.quests) do
        if not (turnedIn(dq) or objectivesDone(dq)) or plan and Runs.Stays(dq, Runs.Entry(s)) then all = false break end
      end
      if all then return true end
    end
    local PG = DR.PlanGroup -- #1233: left with a plan's need still open, the run is not done
    return f.leftInstance and not (PG and PG.NeedsDone(s) == false) or false
  elseif t == "DEATHWARP" then
    -- #123: done once you are alive at the graveyard it aimed for, or past it
    local tp = s.tp
    if type(tp) == "table" and tp.map and not flag(UnitIsDeadOrGhost) then
      local d = Nav.Vector(tp.map, tp.x, tp.y)
      if d and d <= 80 then return true end
    end
    return i ~= nil and nearNext(i)
  elseif t == "BUY" then
    return s.item ~= nil and itemCount(s.item) >= (s.count or 1)
  elseif t == "MAIL" then
    -- #172: the mailbox stop (Nodes.Bags): done once you mailed or closed the mailbox there, or nothing is left
    -- to mail (the bank alt's list is empty). new #115: the alt's stop (s.alt, Nodes.Market) once its own items left
    -- the bags; folded into the bank alt's stop, both
    if f.mailed then return true end
    if isCurrent and Nav.mailClosedT and Nav.mailClosedT >= (Nav.stepStartT or 0) - Nav.MAIL_CLOSE_GRACE then return true end
    local M = DR.Market
    -- #248: the pick-up stop (s.take) once what it takes is in the bags, never by the bank alt's list
    if type(s.take) == "table" then return M and M.StopDone and M.StopDone(s) or false end
    if type(s.alt) == "table" and M and M.StopDone then
      if not M.StopDone(s) then return false end
      if not s.alt.fold then return true end
    end
    local B = DR.Bank
    if B and B.Candidates then
      -- #177: nil while its first build runs in slices (not known yet: not done)
      local ok, list = pcall(B.Candidates, B)
      if ok and type(list) == "table" and #list == 0 then return true end
    end
    return false
  elseif t == "AH" then
    -- new #115: the auction-house stop (Nodes.Market): its window closed by it, or its items left the bags
    local M = DR.Market
    return M and M.StopDone and M.StopDone(s, f) or false
  elseif t == "NOTE" then
    if s.rest then return DR.PlanPool.Woke() end -- (a plan with nothing it can do now looks again)
    return not s.shut -- never blocks: shown as a tip for a while (SkipSatisfied); #1577: a plan that can't go on stays
  elseif t == "BUFF" then
    -- #77: the buff is up, or it can't be done now (none in the bags, cooldown, dismissed, a fight began)
    local XB = DR.XPBuff
    if not XB then return true end
    local ok, done = pcall(XB.StepDone, XB, s, isCurrent)
    return ok and done or false
  elseif t == "COOK" then
    -- #78: the food in the bags rose by the count since the step began, or nothing is left to cook from
    local XB = DR.XPBuff
    if not (XB and XB.CookDone) then return true end
    local ok, done = pcall(XB.CookDone, XB, s, isCurrent)
    return ok and done or false
  end
  return false -- CRAFT and unknown types wait for the next button
end

-- Why step i can't be done any more (nil when it can): its cond fails; its quest failed or was skipped (see Fail); or a
-- COMPLETE/TURNIN whose quest isn't in the log although its ACCEPT is behind (abandoned) or is failed in the log
-- (Replan:QuestFailed abandons it and the live router prices a retake, #61).
function Nav:Dead(s, i)
  if not s then return nil end
  if condFails(s.cond) then return "condition not met" end
  local q = s.q
  if not q or not QUESTSTEP[s.type] then return nil end
  if s.type ~= "ACCEPT" and self.questFailed[q] and inLog(q) then return "failed" end
  if inLog(q) or turnedIn(q) then return nil end
  local n = state()
  if n and n.failed and n.failed[q] then return n.failed[q] end
  if s.type == "ACCEPT" or not self.logReady then return nil end
  local at = self.acceptAt[q]
  if not at or at < i then return "not in the quest log" end
  return nil
end

-- Mark quest q failed and cascade to the quests that need it (route.quests[q].unlocks,
-- transitively). Steps of failed quests are skipped. A quest you have anyway is kept.
-- quiet: no chat line (the re-planner says it). Returns the dependants failed now that have steps.
function Nav:Fail(q, why, quiet)
  local n = state()
  if not n or not q then return end
  n.failed = n.failed or {}
  local queue, seen, also, chain = { { q, why } }, {}, {}, {}
  local first = not n.failed[q]
  while #queue > 0 do
    local item = tremove(queue, 1)
    local x, reason = item[1], item[2]
    if not seen[x] then
      seen[x] = true
      if x == q or not (inLog(x) or turnedIn(x)) then
        if not n.failed[x] then
          n.failed[x] = reason
          -- Name only dependants that have steps in this route.
          if x ~= q and (self.acceptAt[x] or self.turninAt[x]) then
            also[#also + 1] = Nav.QuestName(x)
            chain[#chain + 1] = x
          end
        end
        local qi = questInfo(x)
        if qi and type(qi.unlocks) == "table" then
          for _, u in ipairs(qi.unlocks) do queue[#queue + 1] = { u, "needs " .. Nav.QuestName(x) } end
        end
      end
    end
  end
  if not quiet and (first or #also > 0) then
    say(format("skipping %s: %s%s", Nav.QuestName(q), why or "?",
      #also > 0 and (" (and " .. concat(also, ", ") .. ")") or ""))
  end
  return chain
end

-- Catch-up after a relog or a detour: a step that isn't satisfied by itself is passed
-- when a later quest step shows you're already beyond it. Travel steps need a later
-- completed objective or turn-in; manual steps need a later turn-in.
function Nav:Passable(i)
  local s = self.steps[i]
  if not s or not (TRAVEL[s.type] or MANUAL[s.type]) then return false end
  for j = i + 1, min(#self.steps, i + 8) do
    local t = self.steps[j]
    if t.q and QUESTSTEP[t.type] and not self:Dead(t, j) then
      local ok = self:Satisfied(t, false, j)
      if not ok then return false end
      if t.type == "TURNIN" then return true end
      if t.type == "COMPLETE" and TRAVEL[s.type] then return true end
    end
  end
  return false
end

local function addHistory(n, from, to, how)
  local h = n.history
  h[#h + 1] = { time(), from, to, how }
  while #h > 300 do tremove(h, 1) end
end

local function startStep(n)
  n.stepGain = 0
  n.stepT = time()
  Nav.stepStartT = GetTime()
  Nav.flags = {}
  local inInstance = IsInInstance and IsInInstance()
  Nav.flags.inInstance = inInstance and true or false
  if Nav.RecStep then Nav:RecStep(n) end -- sb / se records
  -- #218: each /dr goto step is held in its turn until done: no free action or focus goes in front of the chain
  local s = Nav.steps and Nav.steps[n.step]
  if s and s.lpGoto and n.hold ~= n.step then n.hold, n.holdSat = n.step, false end
end

local deadSaid = {}

-- Move the current step forward over satisfied and dead steps. Returns true if it moved.
function Nav:SkipSatisfied(catchUp, how)
  local n = state()
  if not n or not self.route or n.hold == n.step then return false end
  local start, i = n.step, n.step
  while i <= #self.steps do
    local s = self.steps[i]
    if s.q and DR.ProfGate and DR.ProfGate.Waits(s) then
      i = i + 1 -- #1394: a skill quest's hand-in before the log says complete, or its crafts with the mats gone
    elseif DR.Market and DR.Market.AskOnly and DR.Market.AskOnly(s) then
      local ok, err = pcall(DR.Market.Ask, s) -- #1421: nothing to mail: the alt is asked, the route goes on
      if not ok then DR:Error("market ask", err) end
      i = i + 1
    elseif not condFails(s.cond) and self:Satisfied(s, i == start, i) then
      if s.type == "NOTE" and s.note and not s.shut then self:AddTip(s.note) end
      if s._focus and s.q then self.doneQuests[s.q] = true end -- (c): its turn-in next, then re-sequence
      i = i + 1
    else
      local why = self:Dead(s, i)
      if why then
        if s.type == "ACCEPT" and s.q then
          self:Fail(s.q, why)
        elseif not (s.q and n.failed and n.failed[s.q]) and not deadSaid[i] then
          deadSaid[i] = true
          DR.PlanHold.Free("a step can't be done") -- #1232
          -- #92: a quest that left the log is the re-planner's to announce (Replan:Removed: "was abandoned", once),
                    -- not a second "skipping ... not in the quest log" here; a failed one is Replan:QuestFailed's
          if not ((why == "not in the quest log" or why == "failed") and DR.Replan and DR.Replan.Removed) then
            local t, what = self:StepTitle(s)
            if s.q then what = Nav.ChatName(s.q, what) end -- #143: "[26] Name"
            say(format("skipping %s%s: %s", t, (what and what ~= "") and (" " .. what) or "", why))
          end
        end
        i = i + 1
      elseif catchUp and self:Passable(i) then
        i = i + 1
      else
        break
      end
    end
  end
  if i == start then return false end
  addHistory(n, start, i, how or (catchUp and "catchup" or "auto"))
  n.step = i
  startStep(n)
  return true
end

function Nav:Go(i, how)
  local n = state()
  if not n or not self.route then return end
  i = max(1, min(i, #self.steps + 1))
  local from = n.step
  local fs = self.steps[from]
  if how == "skip" and fs then
    if not wasSkipped(from) then n.skipped[#n.skipped + 1] = from end
    DR.PlanHold.Free("you skipped a step") -- #1232
    if fs.type == "ACCEPT" and fs.q then self:Fail(fs.q, "skipped") end
    -- new #59: a class trainer you skip stays skipped on the next plans (Train:SkipHolds)
    local T = DR.Train
    if fs.type == "TRAIN" and T and T.RememberSkip then
      local ok, err = pcall(T.RememberSkip, T, fs)
      if not ok then DR:Error("train skip", err) end
    end
  end
  addHistory(n, from, i, how)
  n.step = i
  startStep(n)
  if how == "back" or how == "goto" then
    -- A held step still advances once it becomes satisfied after the hold.
    n.hold = i
    n.holdSat = self:Satisfied(self.steps[i], true, i) and true or false
  elseif not (n.hold == i and self.steps[i] and self.steps[i].lpGoto) then -- (#218: startStep held a goto step)
    n.hold = nil
    self:SkipSatisfied(false)
  end
  self:StepChanged()
end

function Nav:Next(how) local n = state(); if n then self:Go(n.step + 1, how or "next") end end

-- #135: dead or a ghost the route waits (a ghost passing a RUN spot doesn't move it on).
function Nav.PlayerDead()
  local D = DR.Death
  if not (D and D.Active) then return false end
  local ok, v = pcall(D.Active, D)
  return ok and v and true or false
end

function Nav:Check()
  local n = state()
  if not n or not self.route then return end
  if Nav.PlayerDead() then return end
  local T = DR.Perf and DR.Perf.T() or function(_, fn, ...) return fn(...) end -- #177: /dr perf's sections
  if n.hold == n.step then
    if n.holdSat or not T("check: held step", self.Satisfied, self, self.steps[n.step], true, n.step) then return end
    n.hold, n.holdSat = nil, nil
  end
  local before = self.steps[n.step]
  if T("check: done steps", self.SkipSatisfied, self, false, "done") then
    -- new #129: a COMPLETE whose quest just finished (in combat too): a ready turn-in close by is NOW on the same event
    if not (before and before.type == "COMPLETE" and before.q and objectivesDone(before.q) and self:NearOnDone(before.q)) then
      T("check: step changed", self.StepChanged, self)
    end
  end
end

-- Periodic catch-up (every few seconds): on a travel or manual step that isn't done,
-- jump when one of the next 3 steps shows progress made since this step started: a
-- quest accepted or turned in since then, or (from a travel step) arrival at its position.
function Nav:CatchUp()
  local n = state()
  if not n or not self.route or n.hold == n.step then return end
  local i = n.step
  local s = self.steps[i]
  if not s or not (TRAVEL[s.type] or MANUAL[s.type]) then return end
  if self:Satisfied(s, true, i) then return end
  local since = self.stepStartT or 0
  for j = i + 1, min(#self.steps, i + 3) do
    local t = self.steps[j]
    if self:Satisfied(t, false, j) then
      local ev = t.q and max(self.acceptedAt[t.q] or -1, self.turnedAt[t.q] or -1) or -1
      local progress = ev >= since
      if not progress and TRAVEL[s.type] and hasPos(t) then progress = near(t) end
      if progress then
        addHistory(n, i, j, "catchup")
        n.step = j
        startStep(n)
        self:SkipSatisfied(false, "catchup")
        self:StepChanged()
        return
      end
    end
  end
end

local checkPending = false
function Nav:SoonCheck(delay)
  if checkPending then return end
  checkPending = true
  C_Timer.After(delay or 0.4, function()
    checkPending = false
    local ok, err = pcall(Nav.Check, Nav)
    if not ok then DR:Error("nav check", err) end
  end)
end

-- #153: the locals the later parts use (Nav._)
Nav._.grindLevel, Nav._.TRAVEL, Nav._.QUESTSTEP, Nav._.near = grindLevel, TRAVEL, QUESTSTEP, near
Nav._.condFails, Nav._.addHistory, Nav._.startStep = condFails, addHistory, startStep
