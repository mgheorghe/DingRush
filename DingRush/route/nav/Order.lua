-- Nav, part 9/9 (#153): the navigator side of the router: deferrals, the gate guard, contested camps, step records.
local _, DR = ...
local Nav = DR.Nav
local floor = math.floor
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- #153: the earlier parts' locals (Nav._)
local say, myLevel, flag, state = Nav._.say, Nav._.myLevel, Nav._.flag, Nav._.state
local hasPos, hearthCooldown, questInfo = Nav._.hasPos, Nav._.hearthCooldown, Nav._.questInfo
local indexRoute, QUESTSTEP, condFails = Nav._.indexRoute, Nav._.QUESTSTEP, Nav._.condFails
local addHistory, startStep, inCombat, onTaxi = Nav._.addHistory, Nav._.startStep, Nav._.inCombat, Nav._.onTaxi
local appendAdhoc = Nav._.appendAdhoc
-- Router, navigator side (Router decides, these move steps): deferrals, visit clocks, the leave rule and contested camps
-- run on a planner route and a route planned in the game (Router:On, #129) and ask the live router for a new plan
-- (Replan:LiveWant). The gate guard and the alt areas need a planner route's tables. Other version 1 routes: /dr leave.
do
  local function routerOn()
    local R = DR.Router
    return R and R.Loaded and R:Loaded() and R or nil
  end
  -- the per-step rules: on a planner route or a route planned in the game
  local function stepRulesOn()
    local R = DR.Router
    return R and R.On and R:On() and R or nil
  end
  local function liveWant(why, quiet)
    local RP = DR.Replan
    if RP and RP.LiveWant then RP:LiveWant(why, quiet) end
  end

  function Nav:IsDeferred(q)
    local R = DR.Router
    return (q and R and R.Deferred and R:Deferred(q) ~= nil) and true or false
  end

  -- Defer quests `qs` (entry = {untilLevel, untilT?, minutes?, why, area?}, kept in nav.defer[q]): their open steps and
  -- those of quests that need them move to where the plan reaches untilLevel, or `minutes` (20) on; Ready and the focus
  -- leave them alone. -> the steps moved; 0 when nothing else is left in front of them (the caller offers a grind).
  function Nav:DeferQuests(qs, entry)
    local n, r = state(), self.route
    if not (n and r and type(qs) == "table" and #qs > 0) then return 0 end
    local i = n.step
    n.defer = type(n.defer) == "table" and n.defer or {}
    local set = {}
    for _, q in ipairs(qs) do
      set[q] = true
      local e = {}
      for k, v in pairs(entry) do e[k] = v end
      e.t = time()
      n.defer[q] = e
    end
    -- Quests that need a deferred one move with it: their ACCEPT cannot come before its turn-in.
    for _ = 1, 20 do
      local add = {}
      for q2, qi in pairs(r.quests or {}) do
        if not set[q2] and type(qi) == "table" then
          for _, list in ipairs({ qi.requires, qi.requiresAny }) do
            if type(list) == "table" then
              for _, x in ipairs(list) do if set[x] then add[#add + 1] = q2 end end
            end
          end
        end
      end
      for x in pairs(set) do
        local qi = questInfo(x)
        if type(qi) == "table" and type(qi.unlocks) == "table" then
          for _, u in ipairs(qi.unlocks) do if not set[u] then add[#add + 1] = u end end
        end
      end
      if #add == 0 then break end
      for _, q2 in ipairs(add) do set[q2] = true end
    end
    local block, rest = {}, {}
    for j = i, #self.steps do
      local s = self.steps[j]
      if s.q and set[s.q] and QUESTSTEP[s.type] and not self:Satisfied(s, false, j) then
        block[#block + 1] = s
      else
        rest[#rest + 1] = { s = s, j = j }
      end
    end
    if #block == 0 then return 0 end
    -- Insert where the plan reaches untilLevel (or `minutes` on), after at least one open step not put off itself.
    local untilL, timed = tonumber(entry.untilLevel), entry.untilT ~= nil
    local minMin = tonumber(entry.minutes) or 20
    local at, passed, mins = #rest + 1, 0, 0
    for k, e in ipairs(rest) do
      local s, j = e.s, e.j
      local lvl = tonumber(s.lvl)
      if passed > 0 and ((untilL and lvl and lvl >= untilL) or (timed and mins >= minMin)) then at = k break end
      if not condFails(s.cond) and not self:Satisfied(s, false, j) and not self:Dead(s, j)
        and not (s.q and self:IsDeferred(s.q)) then
        passed = passed + 1
        mins = mins + (tonumber(s.minutes) or 0)
      end
    end
    if passed == 0 then return 0 end
    local view = {}
    for j = 1, i - 1 do view[#view + 1] = self.steps[j] end
    for k = 1, at - 1 do view[#view + 1] = rest[k].s end
    for _, s in ipairs(block) do view[#view + 1] = s end
    for k = at, #rest do view[#view + 1] = rest[k].s end
    local order = {}
    for j, s in ipairs(view) do order[j] = s._idx end
    self.steps, n.order = view, order
    indexRoute(view, r)
    n.hold, n.holdSat = nil, nil
    addHistory(n, i, i, "defer")
    n.history[#n.history][5] = #block
    startStep(n)
    return #block
  end

  -- Two deaths in one camp: every open quest hunting there waits for the next level.
  function Nav:DeferArea(id, entry)
    local n = state()
    if not (n and self.route) then return 0 end
    local qs, seen = {}, {}
    for j = n.step, #self.steps do
      local s = self.steps[j]
      if s.type == "COMPLETE" and s.q and tonumber(s.area) == tonumber(id) and not seen[s.q]
        and not self:Satisfied(s, false, j) then
        seen[s.q] = true
        qs[#qs + 1] = s.q
      end
    end
    if #qs == 0 then return 0 end
    local cnt = self:DeferQuests(qs, entry)
    if cnt > 0 then
      self:SkipSatisfied(false, "defer")
      self:StepChanged()
    else
      for _, q in ipairs(qs) do n.defer[q] = nil end
    end
    return cnt
  end

  -- Nothing left passes the gate: an ad-hoc GRIND to the gate level in front of the pointer,
  -- at the best route.grind entry for this zone and level.
  function Nav:GrindOffer(g, s)
    local n, r, R = state(), self.route, DR.Router
    if not (n and r and R) then return false end
    local cur = self.steps[n.step]
    if cur and cur.adhoc and cur.type == "GRIND" then return false end
    local level = myLevel()
    local pm = DR.Pos()
    local grind = type(r.grind) == "table" and r.grind or {}
    local list = (s and s.map and grind[s.map]) or (pm and grind[pm]) or {}
    local best
    for _, e in ipairs(type(list) == "table" and list or {}) do
      if type(e) == "table" and level >= (tonumber(e.from) or 0) and level <= (tonumber(e.to) or 99)
        and (not best or (tonumber(e.xph) or 0) > (tonumber(best.xph) or 0)) then best = e end
    end
    local a = best and R:AreaById(best.area)
    local gate = floor(tonumber(g and g.gate) or (level + 1))
    local name = s and (s.name or Nav.QuestName(s.q)) or "the next quest"
    local def = { type = "GRIND", name = "grind", note = format("until %d: %s opens then", gate, name) }
    if a then def.map, def.x, def.y, def.radius = a.map, a.x, a.y, a.r end
    n.adhoc = n.adhoc or {}
    n.adhoc[#n.adhoc + 1] = def
    local st = appendAdhoc(r, def)
    st.level, st.area, st.mobs = gate, best and best.area, a and a.mobs
    local i = n.step
    local view = {}
    for j = 1, i - 1 do view[#view + 1] = self.steps[j] end
    view[#view + 1] = st
    for j = i, #self.steps do view[#view + 1] = self.steps[j] end
    local order = {}
    for j, x in ipairs(view) do order[j] = x._idx end
    self.steps, n.order = view, order
    indexRoute(view, r)
    n.hold, n.holdSat = nil, nil
    addHistory(n, i, i, "grind")
    startStep(n)
    R:Decide("grind", format("Nothing here passes the level gate: grind until %d%s", gate,
      best and tonumber(best.xph) and format(" (~%s XP/h)", Nav.FmtK(tonumber(best.xph))) or ""), st, nil, nil, nil,
      { key = "grind:" .. gate })
    return true
  end

  -- The gate guard, on every step change and level-up: a step R:GateCheck flags (a COMPLETE above your level + the
  -- group bonus) is put off, a group-only quest (route.quests[q].group) waits for a party that big (#62). Loops until
  -- the current step passes; when nothing left does, an ad-hoc GRIND to the gate (GrindOffer).
  function Nav:GateGuard()
    local R = routerOn()
    local n = state()
    if self.inGuard or not R or not (n and self.route) then return false end
    self.inGuard = true
    local moved, seen = false, {}
    local ok, err = pcall(function()
      for _ = 1, 12 do
        local s = self.steps[n.step]
        if not s or n.hold == n.step then break end
        local g = R:GateCheck(s)
        if not g then break end
        if seen[s] then -- everything left is put off
          if not g.group then self:GrindOffer(g, s); moved = true end
          break
        end
        seen[s] = true
        local cnt = self:DeferQuests({ s.q }, { untilLevel = g.gate, untilT = g.untilT, why = g.why,
          area = tonumber(s.area), untilGroup = g.group, gated = g.gated })
        if cnt == 0 and g.group then -- a group quest with nothing else to do stays current (no grind offer)
          if n.defer then n.defer[s.q] = nil end
          break
        end
        if not g.quiet then R:Decide("defer", g.why, s, s.q, nil, nil, { key = g.key }) end
        if cnt == 0 then self:GrindOffer(g, s); moved = true break end
        moved = true
        self:SkipSatisfied(false, "defer")
      end
    end)
    self.inGuard = false
    if not ok then DR:Error("nav gate guard", err) end
    return moved
  end

  -- Point a COMPLETE step at another hunt area (a = its areas[] entry).
  function Nav.ApplyAlt(s, a, id)
    if not (s and type(a) == "table") then return false end
    s._altFrom = s._altFrom or s.area
    s.area = tonumber(id)
    if a.map and a.x and a.y then s.map, s.x, s.y = a.map, a.x, a.y end
    if tonumber(a.r) then s.radius = tonumber(a.r) end
    return true
  end

  -- A contested camp: the step moves to its alt area, kept in nav.alt across reloads.
  function Nav:SwitchArea(s, id)
    local R, n = DR.Router, state()
    local a = R and R:AreaById(id)
    if not (s and a and n) then return false end
    Nav.ApplyAlt(s, a, id)
    n.alt = type(n.alt) == "table" and n.alt or {}
    n.alt[s._idx] = tonumber(id)
    self.insideStep = nil
    R:Decide("alt", format("%s: this camp is contested; trying the other one", s.name or Nav.QuestName(s.q)), s, s.q,
      nil, nil, { key = "alt:" .. tostring(s._idx), history = true })
    self:StepChanged()
    return true
  end

  -- From the 5 s tick: contest samples, the leave rule's actions, and what asks the live router to look again (more
  -- than REROUTE_FAR off route on a planner seed; the Hearthstone ready: a plan may use it).
  function Nav:RouterTick()
    local R = stepRulesOn()
    local n = state()
    if not (R and n) then return end
    local live = R:Live()
    local s = self:Current()
    local busy = inCombat() or onTaxi() or flag(UnitIsDeadOrGhost)
    local inside = (s and s.type == "COMPLETE" and hasPos(s) and self:InsideArea(s)) and true or false
    if inside and not onTaxi() then R:ContestTick(s) end
    local act, arg = R:VisitTick(s, inside)
    if act and not busy and n.hold ~= n.step then
      if act == "alt" then
        self:SwitchArea(s, arg)
      elseif act == "replan" then -- a contested camp with no other camp (a route planned in the game)
        R:Decide("contested", arg, s, s and s.q, nil, nil, { key = "contestplan:" .. tostring(s and s.q) })
        liveWant(arg, true)
      elseif act == "defer" and s and s.q then
        n.defer = type(n.defer) == "table" and n.defer or {}
        local cs = s
        if self:DeferQuests({ s.q }, arg) > 0 then
          if arg.contested and R.ContestBack then R:ContestBack(cs, arg, true) end -- new #130: the come-back is made
          R:Decide("leave", arg.why, s, s.q, nil, R.visit and R.visit.t,
            { key = "leave:" .. s.q .. ":" .. floor(GetTime() / 600) })
          self:SkipSatisfied(false, "defer")
          self:StepChanged()
          if live then liveWant(arg.why, true) end
        else
          n.defer[s.q] = nil
          if arg.contested then -- new #130: it could not be put back: the contested camp plans again
            if R.ContestBack then R:ContestBack(cs, arg, false) end
            R:Decide("contested", arg.replanWhy, s, s.q, nil, nil, { key = "contestplan:" .. tostring(s.q) })
            liveWant(arg.replanWhy, true)
          end
        end
      end
    end
    s = self:Current()
    if not live and s and hasPos(s) and not inside and self.offRouteStep ~= s then
      -- (a route planned in the game has its own walk-off check: Replan:OffPlan)
      local d = Nav.StepDistance(s)
      if d and d > Nav.CoreK.REROUTE_FAR then
        self.offRouteStep = s
        liveWant("you're off the route", true)
      end
    end
    local cd = hearthCooldown()
    if cd == 0 and (self.routerCd or 0) > 0 then liveWant("your Hearthstone is ready", true) end
    self.routerCd = cd
  end

  function Nav:RouterLevelUp()
    local R = stepRulesOn()
    if not R then return end
    R:ReopenCheck()
    if routerOn() and self:GateGuard() then self:StepChanged() end
  end

  -- sb when a step becomes current, se (active seconds, how it ended) when it stops; Recorder's helpers when present,
  -- else DR:Rec with the same fields.
  function Nav:RecStep(n)
    local s = self.steps[n.step]
    local cur = self.recCur
    if cur and cur.s == s then return end
    if cur then
      local h = n.history and n.history[#n.history]
      local active, how = floor((self.session.active or 0) - cur.a), h and h[4] or nil
      if DR.RecStepEnd then DR:RecStepEnd(active, how) else DR:Rec("se", active, how) end
    end
    if s then
      if DR.RecStepBegin then DR:RecStepBegin(s._idx, s) else DR:Rec("sb", s._idx, s.type, s.q, s.area) end
      self.recCur = { s = s, a = self.session.active or 0 }
      if DR.PlanHold then DR.PlanHold.Step() end -- #1232: where the leg to it began
    else
      self.recCur = nil
    end
  end

  -- /dr leave: put the current quest objective off (next level or ~20 minutes, whichever first).
  DR.commands.leave = function()
    local s = Nav:Current()
    if not (s and s.q and s.type == "COMPLETE") then say("nothing to leave: the current step is not a quest objective") return end
    local why = format("%s: left for later (your call)", s.name or Nav.QuestName(s.q))
    if Nav:DeferQuests({ s.q }, { untilLevel = myLevel() + 1, untilT = time() + 1200, minutes = 20, why = why, user = true }) > 0 then
      local R = DR.Router
      if R and R.Decide then R:Decide("leave", why, s, s.q, nil, R.visit and R.visit.t) end
      say(why)
      Nav:SkipSatisfied(false, "defer")
      Nav:StepChanged()
      -- #129: on a route planned in the game the next plan leaves it out until it lifts
      if R and R.Live and R:Live() then liveWant(why, true) end
    else
      local n = state()
      if n and n.defer then n.defer[s.q] = nil end
      say("nothing else to do first; staying here")
    end
  end
end
