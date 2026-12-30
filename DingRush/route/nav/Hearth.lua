-- Nav, part 8/9 (#153): the Hearthstone as a router tool: use, bind and log-off advice.
local _, DR = ...
local Nav = DR.Nav
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, tostring, type, ipairs = string.format, tonumber, tostring, type, ipairs
-- #153: the earlier parts' locals (Nav._)
local say, myLevel, myXPMax, flag = Nav._.say, Nav._.myLevel, Nav._.myXPMax, Nav._.flag
local HEARTHSTONE_ITEM, state, hasPos = Nav._.HEARTHSTONE_ITEM, Nav._.state, Nav._.hasPos
local itemCount, hearthCooldown, zoneIs = Nav._.itemCount, Nav._.hearthCooldown, Nav._.zoneIs
local worldPos, QUESTSTEP, near, condFails = Nav._.worldPos, Nav._.QUESTSTEP, Nav._.near, Nav._.condFails
local liveCall, inCombat, onTaxi = Nav._.liveCall, Nav._.inCombat, Nav._.onTaxi
-- Hearthstone as a router tool (in game): use it when the inn is much nearer the next 1-3 positional steps
-- (Nav.hearthAdvice), "finish here, then hearth" (hearthSoon), bind at an inn the route returns to (bindAdvice).
-- Saving = run(you -> target) - (25 s cast + run(inn -> target)); runs are straight line x 1.3 at your speed (min 7 yd/s).
do
  local K = {
    HEARTH_OVERHEAD = 25,  -- s: 10 s cast + ~15 s loading
    HEARTH_MIN_SAVE = 90,  -- s
    PATH_FACTOR = 1.3,
    LONG_TRIP = 600,  -- s assumed when the target is on another continent than you
    HEARTH_CD_DEFAULT = 3600,
    HERE_YARDS = 400,  -- pre-hearth: the current step is around here
    LEAVE_YARDS = 600,  -- pre-hearth: a step this far away is where the route leaves
    INN_HUB_YARDS = 600,  -- steps this close to an inn are its hub
    INN_NEAR_YARDS = 30,  -- standing at the innkeeper
    BIND_PULL_YD = 60,  -- #364: the route's BIND this close is done now, in the same pass through the hub
    BIND_LOOK = 80,  -- steps looked at for the bind advice
    BIND_FAR_YARDS = 1500,  -- the current bind is far from a step beyond this
    TARGETS = 3,  -- positional steps compared ...
    LOOK = 10,  -- ... within this many steps
  }
  Nav.HearthK = K
  local TO = " to "            -- the game font has no arrow glyph
  local DASH = " \226\128\148 " -- em dash

  local function plainBind()
    local b = GetBindLocation and DR.Plain(GetBindLocation())
    return (type(b) == "string" and b ~= "") and b or nil
  end

  local function playerPoint()
    local m, x, y = DR.Pos()
    if not (m and x and y) then return nil end
    return { map = m, x = x, y = y }
  end

  local function continentOf(p)
    return p and worldPos(p.map, p.x / 100, p.y / 100) or nil
  end

  function Nav:TravelSec(d)
    return d * K.PATH_FACTOR / max(Nav.CoreK.RUN_SPEED, self.moveSpeed or 0)
  end

  -- Where the Hearthstone lands: {map, x, y, name, innkeeper?} or nil. The spot learned on HEARTHSTONE_BOUND or on
  -- landing after a hearth (DingRushLog.binds[bind name] = {map, x, y, t}), else Live's innkeeper for that bind
  -- name (Live.INN_BY_BIND).
  function Nav:BindSpot()
    local bind = plainBind()
    if not bind then return nil end
    local learned = DingRushLog and type(DingRushLog.binds) == "table" and DingRushLog.binds[bind]
    local inn = liveCall("InnByBind", bind)
    inn = type(inn) == "table" and inn or nil
    if type(learned) == "table" and learned.map and learned.x and learned.y then
      return { map = learned.map, x = learned.x, y = learned.y, name = bind, innkeeper = inn and inn.name }
    end
    if inn and inn.map and inn.x and inn.y then
      return { map = inn.map, x = inn.x, y = inn.y, name = bind, innkeeper = inn.name }
    end
    return nil
  end

  local function remember(bind)
    local p = playerPoint()
    if not (bind and p and DingRushLog) then return end
    if type(DingRushLog.binds) ~= "table" then DingRushLog.binds = {} end
    DingRushLog.binds[bind] = { map = p.map, x = floor(p.x * 100 + 0.5) / 100, y = floor(p.y * 100 + 0.5) / 100, t = time() }
  end

  function Nav:LearnBindSpot()
    if IsInInstance and IsInInstance() then return end
    remember(plainBind())
    self.bindAdvice, self.bindText = nil, nil
    if self.bindAt then self.bindSaid = self.bindSaid or {}; self.bindSaid[self.bindAt] = true end
  end

  -- A hearth cast finished: the spot after the teleport is that bind's landing point.
  function Nav:HearthCast()
    self.hearthLanding = { t = GetTime(), from = playerPoint(), bind = plainBind() }
    self.hearthAdvice, self.hearthSoon, self.hearthPassive = nil, nil, nil
    if self.hearthIgn then self.hearthIgn.t0 = nil end -- followed, not put off
    C_Timer.After(5, DR.Safe("nav hearth landing", function() Nav:LearnLanding() end)) -- no loading screen
  end

  function Nav:LearnLanding()
    local h = self.hearthLanding
    if not h then return end
    if GetTime() - h.t > 120 then self.hearthLanding = nil return end
    local p = playerPoint()
    if not p or (IsInInstance and IsInInstance()) then return end
    local d = h.from and Nav.PointDistance(h.from, p)
    if h.from and d and d <= 100 then return end -- not moved yet: wait for the loading screen
    self.hearthLanding = nil
    if h.bind and h.bind == plainBind() then remember(h.bind) end
  end

  -- Seconds the hearth saves for target t (nil: it can't help), and whether you're on another
  -- continent than t (LONG_TRIP assumed for your way there).
  function Nav:HearthSave(from, inn, t)
    local dI = Nav.PointDistance(inn, t)
    if not dI then return nil end
    local dP = Nav.PointDistance(from, t)
    local long = false
    if not dP then
      local cf, ct = continentOf(from), continentOf(t)
      if not (cf and ct and cf ~= ct) then return nil end
      long = true
    end
    local cost = long and K.LONG_TRIP or self:TravelSec(dP)
    return cost - (K.HEARTH_OVERHEAD + self:TravelSec(dI)), long
  end

  -- Up to TARGETS positional steps from step i on that still need doing, and the travel type
  -- (HEARTH or FLY) the route plans before the first of them, if any.
  function Nav:UpcomingTargets(i)
    local out, travel = {}, nil
    for j = i, min(#self.steps, i + K.LOOK) do
      local s = self.steps[j]
      if s.type == "HEARTH" or s.type == "FLY" then
        if #out == 0 then travel = s.type end
      elseif hasPos(s) and not condFails(s.cond) and not self:Satisfied(s, j == i, j) then
        out[#out + 1] = s
        if #out >= K.TARGETS then break end
      end
    end
    return out, travel
  end

  -- Version 2 routes carry the planner's hearth placement: step.save / step.wait
  -- and route.hearth = {cd, plan = {{step, to, save}}} (step = the original step index).
  local function v2(self) return self.route and (tonumber(self.route.version) or 1) >= 2 end

  -- Seconds the planner expects HEARTH step s to save (nil on a v1 route or when it doesn't say).
  function Nav:PlannedSave(s)
    if not (s and v2(self)) then return nil end
    if tonumber(s.save) then return tonumber(s.save) end
    local h = self.route.hearth
    if type(h) == "table" and type(h.plan) == "table" then
      for _, e in ipairs(h.plan) do
        if type(e) == "table" and tonumber(e.step) == s._idx then return tonumber(e.save) end
      end
    end
    return nil
  end

  -- The cooldown: measured after a cast, else the route's (hearth.cd, model.hearthCD), else an hour.
  function Nav:HearthCDLength()
    local r = self.route
    local h = r and type(r.hearth) == "table" and tonumber(r.hearth.cd)
    local m = r and type(r.model) == "table" and tonumber(r.model.hearthCD)
    return self.hearthDur or h or m or K.HEARTH_CD_DEFAULT
  end

  -- A HEARTH step within the cooldown from step i: using the stone now would cost that one.
  -- -> true/false and, on a v2 route, that hearth's planned saving in seconds.
  function Nav:PlannedHearthSoon(i)
    local cdLen = self:HearthCDLength()
    local mins = 0
    for j = i, #self.steps do
      local s = self.steps[j]
      if s.type == "HEARTH" and not condFails(s.cond) then return true, self:PlannedSave(s) end
      mins = mins + (tonumber(s.minutes) or 0)
      if mins * 60 >= cdLen then return false end
    end
    return false
  end

  -- #164: Nav:HearthHold -> why the Hearthstone is not offered, or nil: "ignored" (put off HOLD.IGNORES times this stay),
  -- "objective" (a few minutes left), "group" (a quest stop near you), "stop" (a quest stop away from the inn is nearer
  -- than the hearth saves). The live line leaves the move out (Moves.StageItems); the advice becomes Nav.hearthPassive.
  local HOLD = { IGNORES = 2, SHOWN = 30, FEW_MIN = 5, FEW_LEFT = 3, GROUP_YARDS = 1000, ASK = 120, STOP_FRAC = 0.5,
    WHEN = { ignored = "when you want it", objective = "after this objective", group = "once the group's quests are done",
      stop = "after the stops here" } }
  Nav.HEARTH_HOLD = HOLD

  function HOLD.stay()
    local Pl = DR.Plan
    local ok, p = pcall(function() return Pl and Pl.Get and Pl.Get() end)
    return ok and type(p) == "table" and p.cur or nil
  end

  function HOLD.party()
    local G = DR.Group
    local n = G and G.PartySize and G.PartySize()
    return tonumber(n) or 1
  end

  -- Called each tick with whether the Use advice shows: one shown HOLD.SHOWN s or more that goes away without a cast
  -- is put off once. The second time in a stay asks for a new line without the Hearthstone.
  function Nav:HearthOffered(on)
    local st, now = HOLD.stay(), GetTime()
    local ig = self.hearthIgn
    if not ig or ig.stay ~= st then ig = { stay = st, n = 0 }; self.hearthIgn = ig end
    if on then ig.t0 = ig.t0 or now return end
    if ig.t0 and now - ig.t0 >= HOLD.SHOWN then
      ig.n = ig.n + 1
      local R = DR.Replan
      if ig.n == HOLD.IGNORES and R and R.LiveWant then pcall(R.LiveWant, R, "the Hearthstone put off", true) end
    end
    ig.t0 = nil
  end

  function Nav:HearthIgnores()
    local ig = self.hearthIgn
    return (ig and ig.stay == HOLD.stay()) and ig.n or 0
  end

  -- Step s's objectives need only a few minutes more (by its minutes), or a few kills or items without them.
  function Nav:FewLeft(s)
    if not (s and s.type == "COMPLETE" and s.q and C_QuestLog and C_QuestLog.GetQuestObjectives) then return false end
    local objs = DR.LogObjectives(s.q)
    if type(objs) ~= "table" then return false end
    local want
    if type(s.obj) == "table" and #s.obj > 0 then
      want = {}
      for _, k in ipairs(s.obj) do want[k] = true end
    end
    local got, need = 0, 0
    for k, o in ipairs(objs) do
      if type(o) == "table" and (not want or want[k]) then
        local r = tonumber(DR.Plain(o.numRequired)) or 0
        got, need = got + min(r, tonumber(DR.Plain(o.numFulfilled)) or 0), need + r
      end
    end
    if need <= 0 or got >= need then return false end
    local m = tonumber(s.minutes)
    if m then return m * (need - got) / need <= HOLD.FEW_MIN end
    return need - got <= HOLD.FEW_LEFT
  end

  -- cur: the current step; stops: places ({map, x, y}) still to visit. -> reason or nil.
  function Nav:HearthHold(cur, me, bind, stops)
    if self:HearthIgnores() >= HOLD.IGNORES then return "ignored" end
    if self:FewLeft(cur) then return "objective" end
    if not (me and bind) then return nil end
    local best, nearSec, nearby = nil, nil, false
    for _, p in ipairs(stops or {}) do
      local dMe, dInn = Nav.PointDistance(me, p), Nav.PointDistance(bind, p)
      if dMe and not (dInn and dInn <= K.INN_HUB_YARDS) then -- a stop away from the inn
        if dMe <= HOLD.GROUP_YARDS then nearby = true end
        local sec = self:TravelSec(dMe)
        if not nearSec or sec < nearSec then nearSec = sec end
      end
      local save = self:HearthSave(me, bind, p)
      if save and (not best or save > best) then best = save end
    end
    if nearby and HOLD.party() >= 2 then return "group" end
    -- #223: a stop holds the hearth only when it is under half the saving away
    if nearSec and best and best > K.HEARTH_MIN_SAVE and nearSec < best * HOLD.STOP_FRAC then return "stop" end
    return nil
  end

  -- The pending positional steps from step i on (within LOOK), the hold's stops.
  function Nav:HearthStops(i)
    local out = {}
    for j = i, min(#self.steps, i + K.LOOK) do
      local s = self.steps[j]
      if s.type ~= "HEARTH" and hasPos(s) and not condFails(s.cond) and not self:Satisfied(s, j == i, j) then
        out[#out + 1] = s
      end
    end
    return out
  end

  function HOLD.line(to, save, long, why)
    local what = long and "saves a long trip" or format("saves ~%d min", max(2, floor((save or 0) / 60 + 0.5)))
    return format("Hearthstone to %s %s, %s", tostring(to or "your inn"), what, HOLD.WHEN[why] or HOLD.WHEN.ignored)
  end

  -- "Finish here, then Hearthstone to X (ready)": the current quest step is around here, and the
  -- first step where the route leaves this area is by the inn and the hearth pays off for it.
  function Nav:PreHearth(i, s, me, bind, cd)
    if not QUESTSTEP[s.type] then return nil end
    local here = not hasPos(s) or self:InsideArea(s) or (Nav.StepDistance(s) or math.huge) <= K.HERE_YARDS
    if not here then return nil end
    local mins = 0
    for j = i, min(#self.steps, i + 15) do
      local t = self.steps[j]
      if t.type == "HEARTH" or t.type == "FLY" or t.type == "DUNGEON" then return nil end -- planned by the route
      if j > i and hasPos(t) and not condFails(t.cond) and not self:Satisfied(t, false, j) then
        local d = Nav.PointDistance(me, t)
        if not d or d > K.LEAVE_YARDS then
          local dInn = Nav.PointDistance(bind, t)
          if not dInn or dInn > K.INN_HUB_YARDS then return nil end
          local save = self:HearthSave(me, bind, t)
          if not save or save <= K.HEARTH_MIN_SAVE then return nil end
          if cd > 0 and cd > mins * 60 then return nil end -- not back from cooldown by then
          return format("Finish here, then Hearthstone%s%s (%s)", TO, bind.name, cd == 0 and "ready" or "ready by then")
        end
      end
      mins = mins + (tonumber(t.minutes) or 0)
    end
    return nil
  end

  -- -> use advice {text, to, save?, step?} or nil (Nav.hearthAdvice; UI makes it a secure item button,
  -- DingRushHearthButton), pre-hearth text or nil (Nav.hearthSoon), a held offer's passive line (Nav.hearthPassive).
  function Nav:HearthUse(n)
    local i = n.step
    local s = self.steps[i]
    if not s then return nil end
    local cd = hearthCooldown()
    local have = itemCount(HEARTHSTONE_ITEM) > 0
    if s.type == "HEARTH" then
      -- #164: a live line's Hearthstone (Moves.lua) is held like the advice
      if cd == 0 and have then
        local bind, me = self:BindSpot(), playerPoint()
        local hold = self:HearthHold(s, me, bind, self:HearthStops(i + 1))
        -- #223: a planner HEARTH step (v1/v2) waits only for the group or after put-offs, never for a near stop
        if hold and s.mkey ~= "move:hearth" and hold ~= "group" and hold ~= "ignored" then hold = nil end
        if hold then
          local R, now = DR.Replan, GetTime()
          if R and R.LiveWant and now - (self.hearthHoldAsk or -1e9) >= HOLD.ASK then -- a new line without it
            self.hearthHoldAsk = now
            pcall(R.LiveWant, R, "the Hearthstone can wait", true)
          end
          local t = self:UpcomingTargets(i + 1)[1]
          local save, long
          if t and bind and me then save, long = self:HearthSave(me, bind, t) end
          return nil, nil, (save and save > K.HEARTH_MIN_SAVE) and HOLD.line(s.to or (bind and bind.name), save, long, hold) or nil
        end
      end
      if cd == 0 and have then
        local planned = self:PlannedSave(s)
        return { text = "Use Hearthstone" .. TO .. tostring(s.to or plainBind() or "your inn")
            .. (planned and planned >= 60 and format(" (saves ~%d min)", floor(planned / 60 + 0.5)) or ""),
          to = s.to, step = true, save = planned }
      end
      return nil -- on cooldown: the step's own text says when, and the fallback
    end
    if not have or cd == nil then return nil end
    if s.type == "DUNGEON" or s.type == "GRIND" or s.type == "FLY" or s.type == "BIND" then return nil end
    if s.type == "COMPLETE" and not hasPos(s) then return nil end -- an objective worked right here
    local bind, me = self:BindSpot(), playerPoint()
    if not (bind and me) then return nil end
    -- v1: never while a planned hearth comes up within the cooldown. v2: only when this saving
    -- beats that planned one, since using the stone now costs it.
    local soon, plannedSave = self:PlannedHearthSoon(i)
    if soon and not plannedSave then return nil end
    local targets, travel = self:UpcomingTargets(i)
    if #targets == 0 or travel then return nil end
    local hold = self:HearthHold(s, me, bind, self:HearthStops(i)) -- #164
    if cd == 0 then
      local save, long = self:HearthSave(me, bind, targets[1])
      if save and save > K.HEARTH_MIN_SAVE and not (soon and save <= plannedSave) then
        local save2 = targets[2] and self:HearthSave(me, bind, targets[2])
        if not targets[2] or (save2 and save2 > 0) then
          if hold then return nil, nil, HOLD.line(bind.name, save, long, hold) end
          local why = long and "saves a long trip" or format("saves ~%d min", max(2, floor(save / 60 + 0.5)))
          if soon then why = why .. ", more than the planned hearth" end
          return { text = format("Use Hearthstone%s%s (%s)", TO, bind.name, why), to = bind.name, save = save }
        end
      end
    end
    if soon then return nil end -- pre-hearth advice would spend the planned one too
    if hold == "group" or hold == "ignored" then return nil end -- #164: no "then hearth" either
    return nil, self:PreHearth(i, s, me, bind, cd)
  end

  -- Is binding at this inn worth it? -> text or nil.
  function Nav:BindWorth(n, inn)
    local bind, bname = self:BindSpot(), plainBind()
    local dBind = bind and Nav.PointDistance(bind, inn)
    if (dBind and dBind < 200) or (not bind and bname and zoneIs(bname)) then return nil end -- bound here
    -- v2: the planner places BIND steps; with one ahead, only its inn is advised (and why).
    if v2(self) then
      for j = n.step, min(#self.steps, n.step + K.BIND_LOOK) do
        local s = self.steps[j]
        if s.type == "BIND" and not condFails(s.cond) and not self:Satisfied(s, j == n.step, j) then
          if s.npc and inn.npc and s.npc ~= inn.npc then return nil end
          local dest, save = tostring(s.to or s.at or ""):lower(), 0
          local h = self.route.hearth
          for _, e in ipairs(type(h) == "table" and type(h.plan) == "table" and h.plan or {}) do
            if type(e) == "table" and tostring(e.to or ""):lower() == dest then save = save + (tonumber(e.save) or 0) end
          end
          return format("Bind Hearthstone here (%s)%sthe route hearths back here%s", inn.name or "the innkeeper", DASH,
            save >= 60 and format(" (saves ~%d min)", floor(save / 60 + 0.5)) or "")
        end
      end
    end
    local quests, left, hereQ, checked, farAll = 0, false, 0, 0, bind ~= nil
    local ret, retStep
    local i0 = n.step
    for j = i0, min(#self.steps, i0 + K.BIND_LOOK) do
      local s = self.steps[j]
      if s.type == "HEARTH" and s.to and bname and tostring(s.to):lower() == bname:lower() and not zoneIs(s.to) then
        return nil -- the route hearths to the current bind: rebinding would break that leg
      end
      if not condFails(s.cond) and not self:Satisfied(s, j == i0, j) then
        if hasPos(s) then
          local d = Nav.PointDistance(inn, s)
          local nearInn = d ~= nil and d <= K.INN_HUB_YARDS
          if not left then
            if nearInn then
              if QUESTSTEP[s.type] then hereQ = hereQ + 1 end
            elseif not d or d > K.INN_HUB_YARDS * 1.5 then
              left = true
            end
          elseif nearInn then
            ret, retStep = quests, s
            break
          end
          if bind and checked < 20 then
            checked = checked + 1
            local db = Nav.PointDistance(bind, s)
            if db and db <= K.BIND_FAR_YARDS then farAll = false end
          end
        end
        if QUESTSTEP[s.type] then quests = quests + 1 end
      end
    end
    local who = inn.name or "the innkeeper"
    if ret and not (bind and (Nav.PointDistance(bind, retStep) or math.huge) <= K.INN_HUB_YARDS * 2) then
      return format("Bind Hearthstone here (%s)%sroute comes back in ~%d quest%s", who, DASH, max(1, ret), ret == 1 and "" or "s")
    end
    if farAll and checked >= 5 and hereQ >= 6 then
      return format("Bind Hearthstone here (%s)%sroute stays around here for ~%d quests", who, DASH, hereQ)
    end
    return nil
  end

  -- #364: the route's BIND step ahead whose inn is within BIND_PULL_YD of you moves up in front, so a hub is done in
  -- one pass (not the inn again after the givers outside). Once per BIND step table (a re-plan makes a new one); never
  -- past a HEARTH, which lands at the old bind. true when it moved.
  function Nav:BindPull(n, map)
    local i = n.step
    local cur = self.steps[i]
    if not cur or cur.type == "BIND" or cur.type == "HEARTH" or cur.type == "DUNGEON" or cur.lpGoto then return false end
    for j = i + 1, min(#self.steps, i + K.BIND_LOOK) do
      local s = self.steps[j]
      if s.type == "HEARTH" then return false end
      if s.type == "BIND" then
        if self.bindPulledStep == s or s.map ~= map or not hasPos(s) or condFails(s.cond) then return false end
        local d = Nav.StepDistance(s)
        if not (d and d <= K.BIND_PULL_YD) or self:Satisfied(s, false, j) then return false end
        self.bindPulledStep = s
        self:PullForward(i, { j }, { [j] = true }, "bind", j)
        self:SkipSatisfied(false, "bind")
        self:StepChanged()
        return true
      end
    end
    return false
  end

  -- At an innkeeper: the bind advice, said in chat once; never again this session after you leave.
  function Nav:BindCheck(n)
    local cur = self.steps[n.step]
    if cur and cur.type == "BIND" then return nil end -- the step itself says it
    local m, px, py = DR.Pos()
    if not (m and px) then return nil end
    if self:BindPull(n, m) then return nil end -- the step now says it
    self.bindSaid = self.bindSaid or {}
    local inn, d = liveCall("NearestInn", m, px, py)
    if type(inn) ~= "table" then inn, d = nil, nil end
    local at = inn and d and d <= K.INN_NEAR_YARDS
    if self.bindAt and not (inn and inn.npc == self.bindAt and d <= K.INN_NEAR_YARDS + 30) then
      self.bindSaid[self.bindAt] = true -- walked away from it
      self.bindAt, self.bindText, self.bindPulled = nil, nil, nil
    end
    if not at or (self.bindSaid[inn.npc] and self.bindAt ~= inn.npc) then return nil end
    local text = self:BindWorth(n, inn)
    if text and self.bindAt ~= inn.npc then
      self.bindAt = inn.npc
      say("|cffc080ff" .. text .. "|r")
    end
    self.bindText = text
    -- new #115 (item 15): an advised bind is a step you do now: the route's BIND step, further down than the
    -- next one, moves up in front, once per inn visit (a re-route would push it out of sight)
    if text and self.bindPulled ~= inn.npc and not (cur and cur.lpGoto) then
      local i = n.step
      for j = i + 2, min(#self.steps, i + K.BIND_LOOK) do
        local s = self.steps[j]
        if s.type == "HEARTH" then break end -- #364: it lands at the old bind
        if s.type == "BIND" and not condFails(s.cond) and not self:Satisfied(s, false, j) and (not s.npc or s.npc == inn.npc) then
          self.bindPulled = inn.npc
          self:PullForward(i, { j }, { [j] = true }, "bind", j)
          self:SkipSatisfied(false, "bind")
          self:StepChanged()
          break
        end
      end
    end
    return text
  end

  -- Log off at an inn (#60, contract V10): Nav.logoffAdvice at a planned LOGOFF step at its inn, or wherever you rest once
  -- the session is within 10 min of the usual length and rested XP is under half a level; PLAYER_LOGOUT records nav.loggedOff.
  -- One local for the whole feature: the main chunk is near Lua's 200-locals limit.
  local LO = {
    JOIN = 20 * 60,   -- s: sessions closer than this are one play session (reloads)
    MIN = 15 * 60,    -- s: shorter play sessions don't count for the usual length
    EARLY = 10,       -- minutes before the usual length the advice starts
    REST_LOW = 0.5,   -- rested XP under this share of the level bar is "low"
    TEXT = "Log off at the inn here: rested XP for next session",
  }

  -- A logged session's end (epoch): start + the newest record's time ("kind,t,..." strings, in order).
  function LO.sessionEnd(s)
    local r = DR.Recs.Last(s)
    local t = type(r) == "string" and tonumber(r:match("^[^,]*,([%d%.]+)"))
      or (type(r) == "table" and tonumber(r[2])) or 0
    return s.start + t
  end

  -- Play sessions from DingRushLog.sessions and the freed ones' summaries (#1026): { {start, stop}, ... }, by start.
  function Nav:PlaySessions()
    local log = DingRushLog
    local spans = {}
    local sent = type(log) == "table" and type(log.sent) == "table" and type(log.sent.list) == "table" and log.sent.list
    for _, e in ipairs(sent or {}) do
      if type(e) == "table" and tonumber(e.start) and tonumber(e.stop) then spans[#spans + 1] = { e.start, e.stop } end
    end
    local list = type(log) == "table" and log.sessions
    for _, s in ipairs(type(list) == "table" and list or {}) do
      if type(s) == "table" and tonumber(s.start) then
        spans[#spans + 1] = { s.start, s == DR.session and time() or LO.sessionEnd(s) }
      end
    end
    table.sort(spans, function(a, b) return a[1] < b[1] end)
    local out = {}
    for _, sp in ipairs(spans) do
      local cur = out[#out]
      if cur and sp[1] - cur[2] < LO.JOIN then
        cur[2] = max(cur[2], sp[2])
      else
        out[#out + 1] = { sp[1], sp[2] }
      end
    end
    return out
  end

  -- Minutes played in this play session (reloads joined), or nil.
  function Nav:PlayMinutes()
    local ps = self:PlaySessions()
    local cur = ps[#ps]
    if not cur then return nil end
    return (time() - cur[1]) / 60
  end

  -- Usual play-session length in minutes: the median of the finished ones in DingRushLog.sessions (under 20 min
  -- apart are one: reloads; under 15 min don't count), at least 3; else the planner's route.session.minutes
  -- (data/runs; the log keeps only the last few sessions).
  function Nav:UsualSessionMinutes()
    local ps = self:PlaySessions()
    local lens = {}
    for k = 1, #ps - 1 do
      local d = ps[k][2] - ps[k][1]
      if d >= LO.MIN then lens[#lens + 1] = d / 60 end
    end
    if #lens >= 3 then
      table.sort(lens)
      local m = #lens
      return m % 2 == 1 and lens[(m + 1) / 2] or (lens[m / 2] + lens[m / 2 + 1]) / 2
    end
    local rs = self.route and type(self.route.session) == "table" and tonumber(self.route.session.minutes)
    return rs and rs > 0 and rs or nil
  end

  function LO.atInn()
    if IsResting and DR.Plain(IsResting()) then return true end
    local m, px, py = DR.Pos()
    if not (m and px) then return false end
    local inn, d = liveCall("NearestInn", m, px, py)
    return type(inn) == "table" and d ~= nil and d <= K.INN_NEAR_YARDS * 2
  end

  -- -> advice text or nil.
  function Nav:LogoffCheck(n)
    if DR.Race and DR.Race() then return nil end -- #481: racing, a log-off is lost time
    local cur = self.steps[n.step]
    if cur and cur.type == "LOGOFF" then
      if LO.atInn() or near(cur, K.INN_NEAR_YARDS * 2) then return LO.TEXT end
      return nil -- the step itself leads you to the inn
    end
    local played, usual = self:PlayMinutes(), self:UsualSessionMinutes()
    if not (played and usual) or played < usual - LO.EARLY then return nil end
    local rested = GetXPExhaustion and DR.Plain(GetXPExhaustion()) or 0
    if type(rested) ~= "number" then rested = 0 end
    if myLevel() >= 60 or rested >= LO.REST_LOW * myXPMax() then return nil end
    if not LO.atInn() then return nil end
    return format("%s (%s played)", LO.TEXT, Nav.FmtTime(played * 60))
  end

  -- Logging off (or reloading) on a LOGOFF step at its inn completes it.
  function Nav:LogoffMark()
    local n = state()
    local cur = n and self.steps and self.steps[n.step]
    if cur and cur.type == "LOGOFF" and (LO.atInn() or near(cur, K.INN_NEAR_YARDS * 2)) then n.loggedOff = n.step end
  end

  function Nav:HearthTick()
    local n = state()
    if not (n and self.route) or onTaxi() or (IsInInstance and IsInInstance()) or flag(UnitIsDeadOrGhost) then
      self.hearthAdvice, self.hearthSoon, self.bindAdvice, self.logoffAdvice = nil, nil, nil, nil
      self.hearthPassive = nil
      if self.hearthIgn then self.hearthIgn.t0 = nil end
      return
    end
    -- #750: no Hearthstone or log-off while an escort runs (its NPC stays behind)
    local E = DR.Live and DR.Live.Escort
    if E and E.RunningQ and E.RunningQ() then
      self.hearthAdvice, self.hearthSoon, self.hearthPassive, self.logoffAdvice = nil, nil, nil, nil
      if self.hearthIgn then self.hearthIgn.t0 = nil end
      return
    end
    if inCombat() then return end -- keep what's shown
    self.hearthAdvice, self.hearthSoon, self.hearthPassive = self:HearthUse(n)
    self:HearthOffered(self.hearthAdvice ~= nil)
    self.bindAdvice = self:BindCheck(n)
    local okL, lo = pcall(self.LogoffCheck, self, n)
    if not okL then DR:Error("nav logoff", lo) end
    self.logoffAdvice = okL and lo or nil
  end
end

