-- Replan, part 13/13 (#153): the plan put in as the route, batches, the live tick, the window, events.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Router = DR.Router
local Replan = DR.Replan
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
-- #153: the earlier parts' locals (Router._, Replan._)
local say, nav = Router._.say, Router._.nav
local RD = Replan.DETECT
local fmtInt, nextName, K = Replan._.fmtInt, Replan._.nextName, Replan._.K
local ELLIPSIS, L, COST, copyPlain = Replan._.ELLIPSIS, Replan._.L, Replan._.COST, Replan._.copyPlain
local dungeonPrep, signature = Replan._.dungeonPrep, Replan._.signature
-- #216: /dr goto's steps: what was done of them is noted before a new route, the rest goes in front after it
local function gotoCall(fn)
  local G = DR.Goto
  if not (G and G[fn]) then return end
  local ok, err = pcall(G[fn])
  if not ok then DR:Error("goto " .. fn, err) end
end
do
  do
    -- Put the plan in as the route: DingRushRoutes, a copy for the next /reload, a fresh nav state.
    function Replan:LiveInstall(route, req)
      local N = DR.Nav
      if DR.Only and DR.Only.Active() then return false end -- #839: /dr only: no plan over the list
      local old, n0 = N.route, nav()
      if Replan.V6 and Replan.V6.Checkpoints then Replan.V6.Checkpoints(route) end -- #463: the steps' expected XP
      if old and old.source == "live" and n0 and N:Current() ~= nil and signature(N.steps, n0.step) == signature(route.steps) then
        L.stats.same = L.stats.same + 1
        L.notInstalled = { t = GetTime(), why = "the same plan" }
        L.sameN = min(K.SAME_MAX, (L.sameN or 0) + 1) -- #129: nothing changed: the next look waits longer
        if type(old.live) == "table" and type(route.live) == "table" then old.live.tLevel = route.live.tLevel end
        if DR.UI and DR.UI.Refresh then DR.UI:Refresh() end
        return false
      end
      L.sameN, L.off = nil, nil
      L.notInstalled = nil -- a plan went in: the last "not installed" is history
      if not route.makeRoom and L.makeRoom then route.makeRoom = L.makeRoom end -- (the grind fallback carries it too)
      if old and tonumber(old.made) and route.made <= old.made then route.made = old.made + 1 end
      local key = (old and N.key) or DR.CharKey()
      if type(DingRushLog) == "table" and n0 and type(n0.failed) == "table" then
        for q, w in pairs(n0.failed) do -- the accepts you skipped stay skipped on the next plan
          if w == "skipped" and type(q) == "number" then
            DingRushLog.liveSkips = type(DingRushLog.liveSkips) == "table" and DingRushLog.liveSkips or {}
            DingRushLog.liveSkips[q] = DingRushLog.liveSkips[q] or N.MyLevel()
          end
        end
      end
      _G.DingRushRoutes = _G.DingRushRoutes or {}
      _G.DingRushRoutes[key] = route
      if type(DingRushLog) == "table" and type(route.live) == "table" and type(route.live.picked) == "table" then
        -- #144: a quest picked up for a later level waits for it in the next plans too
        DingRushLog.livePicked = type(DingRushLog.livePicked) == "table" and DingRushLog.livePicked or {}
        for q, lv in pairs(route.live.picked) do
          if lv > N.MyLevel() then DingRushLog.livePicked[q] = lv end
        end
      end
      gotoCall("Sweep")
      if type(DingRushLog) == "table" then
        DingRushLog.liveRoute = copyPlain(route)
        -- #129: the quests put off (the leave rule, two deaths, /dr leave, the gate guard) stay put off on the next plan
        -- until they lift (Router:Deferred); the plan left them out (LiveBuild)
        local defer = n0 and type(n0.defer) == "table" and next(n0.defer) and n0.defer or nil
        DingRushLog.nav = { route = route.made, step = 1, skipped = {}, history = {}, stepGain = 0, stepT = time(),
          pace = n0 and n0.pace or nil, defer = defer }
      end
      N:Load()
      -- (#203: their step changes run the guards only; the StepChanged below does the rest once, in the next frame when
      -- the install has a frame of its own: L.installOwn, Replan:LiveDone)
      N.stepHold = true
      dungeonPrep() -- #171: dungeon mode's block stays first
      gotoCall("Ensure")
      N.stepHold = L.installOwn or nil
      N.stepStartT = GetTime()
      if N.logReady then N:SkipSatisfied(true) end
      L.stats.installs = L.stats.installs + 1
      local hub = route.live and route.live.hub
      local tl = route.live and tonumber(route.live.tLevel)
      local text
      local stayNote = old and DR.Plan and DR.Plan.TakeStayNote and DR.Plan.TakeStayNote()
      if stayNote then
        -- new #115: the new stay was just said (chat, once): the notice is that text with what comes next, not a second line
        text = format("%s Next: %s", stayNote, nextName())
      elseif old and not req.takeover then
        text = format("Route updated: %s, next: %s", tostring(req.why or "the plan changed"),
          nextName())
      else -- (#129: also the first plan over a planner route or a seed that still had steps: nothing of it was "done")
        -- #162: "where you are" is the map you are on (the arrival in transit); the plan's hub follows when it differs
        local pm = Replan.PlanPos and Replan.PlanPos()
        local here = pm and DR.ZoneName(pm) or nil
        if here == "an unnamed zone" then here = nil end
        local at = here and ((hub and hub ~= here) and (here .. "; work in " .. hub) or here)
          or (hub and ("work in " .. hub))
        text = format("Route planned from where you are%s, next: %s", at and (" (" .. at .. ")") or "", nextName())
      end
      local lines = { { title = "Route planned in the game" },
        "Made from your level, your quest log, the quests you've done and where you stand.",
        { head = "Quests" } }
      if tl and N.MyLevel() < 60 then -- #129: what the plan is judged on
        table.insert(lines, 3, { format("To level %d on this plan", N.MyLevel() + 1), "~" .. N.FmtTime(tl) })
      end
      local seen = {}
      for _, s in ipairs(route.steps) do
        if s.q and not seen[s.q] then
          seen[s.q] = true
          local qi = route.quests[s.q] or {}
          lines[#lines + 1] = { tostring(s.name or qi.name or s.q), qi.xp and (fmtInt(qi.xp) .. " XP") or "" }
        end
      end
      -- #129: the stops the plan makes besides its quests (plain words, in order)
      local first = true
      for _, s in ipairs(route.steps) do
        if s.node and DR.Nodes and DR.Nodes.Line then
          if first then lines[#lines + 1] = { head = "Stops" }; first = false end
          lines[#lines + 1] = DR.Nodes.Line(s)
        end
      end
      lines[#lines + 1] = { gap = true }
      lines[#lines + 1] = "Planned again as you level, finish these, walk away from them, die, train or group up."
      self.notice = { text = text, tip = lines, t = GetTime() }
      if not stayNote then DR.Print(text) end
      if DR.RecDecision then
        local s = N:Current()
        DR:RecDecision("liveplan", s and s._idx, s and s.q, text, nil, nil)
      end
      N:StepChanged()
      if DR.UI and DR.UI.Refresh then DR.UI:Refresh() end
      return true
    end

    -- Login with no planner route: the plan kept from before the /reload (same level, not old),
    -- checked again in the background. true when a route is in.
    function Replan:LiveRestore()
      local N = DR.Nav
      if N.route or type(DingRushLog) ~= "table" then return false end
      local c = DingRushLog.liveRoute
      if type(c) ~= "table" or type(c.steps) ~= "table" or #c.steps == 0 then return false end
      if c.fromLevel ~= N.MyLevel() or time() - (tonumber(c.made) or 0) > K.CACHE_SEC then
        DingRushLog.liveRoute = nil
        return false
      end
      _G.DingRushRoutes = _G.DingRushRoutes or {}
      _G.DingRushRoutes[DR.CharKey()] = copyPlain(c)
      if not N:Load() then return false end
      dungeonPrep()
      gotoCall("Ensure")
      L.level, L.map, L.lastT = c.fromLevel, type(c.live) == "table" and c.live.map or nil, nil
      L.want = "checking the plan"
      return true
    end

    function Replan:LiveLogin()
      local N = DR.Nav
      if not N then return end
      if type(DingRushLog) == "table" then DingRushLog.overruled = nil end -- (new #95: a save from before v6 alone)
      local step = DR.Perf.Step -- #1012: each step timed in debug mode ("login: live ...")
      if DR.Only and DR.Only.Active() then step("live Only.Install", DR.Only.Install, "login") return end -- #839
      if N.route then
        -- v6 (new #95): a planner route or a warm start from Routes.lua never leads; the live router plans over it at
        -- the next tick (LiveTick), held to the plan's stay
        if N.route.source ~= "live" and type(DingRushLog) == "table" then DingRushLog.liveRoute = nil end
        return
      end
      if step("live LiveRestore", self.LiveRestore, self) then
        if DR.UI and DR.UI.Refresh then step("live UI:Refresh", DR.UI.Refresh, DR.UI) end
        return
      end
      step("live LiveStart", self.LiveStart, self, "no route yet")
    end

    -- #119: what you do wins over the preferences: joining or leaving a party, going in or out of a dungeon, or a change on
    -- the settings page plans again. Returns the reason once per change, else nil. #130: a join or a leave is held
    -- Waits.K.GROUP_SETTLE s, then plans only when the group changes what is doable (Replan.GroupMatters). L.sitPend = {key, t}.
    function Replan:SituationCheck()
      local s = DR.Situation()
      local inst = tostring(s.instance and (s.id or s.name or "in") or "out")
      local key = (s.party and "party" or "solo") .. ":" .. inst
      local old = L.sitKey
      local why = L.prefWhy
      L.prefWhy = nil
      if not old or old == key then
        L.sitKey, L.sitPend = key, nil
        return why
      end
      local wasParty, wasIn = old:sub(1, 6) == "party:", old:sub(-4) ~= ":out"
      if old:sub(old:find(":", 1, true) + 1) == inst then
        -- the same place: a join or a leave, held for the settle
        local now = GetTime()
        local p = L.sitPend
        if not (p and p.key == key) then p = { key = key, t = now }; L.sitPend = p end
        local joined = s.party and not wasParty
        local W = DR.Waits
        local settle = W and W.K.GROUP_SETTLE or 0
        if not (joined and Replan.NowWaitsForGroup(s.size)) and now - p.t < settle then return why end
        L.sitKey, L.sitPend = key, nil
        if Replan.GroupMatters(joined, s.size) then return joined and "you joined a group" or "you left the group" end
        local R = DR.Router
        if R and R.Decide then
          R:Decide("groupkeep", joined and format("Party of %d: the plan stays (the group changes nothing it can do)",
            tonumber(s.size) or 2) or "Solo again: the plan stays (it was not planned for the group)")
        end
        return why
      end
      L.sitKey, L.sitPend = key, nil
      if s.instance and not wasIn then why = "you went into " .. tostring(s.name or "a dungeon")
      elseif wasIn and not s.instance then
        -- new #115: a corpse run or the hop to the next wing with the group is not leaving: the plan waits (the key
        -- stays as it was, so it plans when the hold ends and you are still out)
        local D = DR.Dungeon
        if D and D.Hold and D.Hold() then L.sitKey = old; return why end
        why = "you left the dungeon"
      else why = why or "your group changed" end
      return why
    end

    -- new #130: is NOW a quest that waits for a group a party of `size` meets?
    function Replan.NowWaitsForGroup(size)
      local N = DR.Nav
      local cur = N and N.Current and N:Current()
      local need = cur and cur.q and Replan.GroupNeedOf(cur.q)
      return need ~= nil and (tonumber(size) or 1) >= need
    end

    -- #130: does the group change what is doable? Joining (a party of `size`): a quest the last plan priced as a group quest
    -- (L.groupSeen) or one of your log needs a group of at most `size`, a quest held for a group (nav.defer untilGroup) that
    -- size meets, one gated for its mobs (L.gatedAt) that opens with the party's level bonus, or NOW waits for the group. Leaving: planned in a party (route.live.party), or holds a group quest step.
    function Replan.GroupMatters(joined, size)
      local N = DR.Nav
      local r = N and N.route
      size = tonumber(size) or 1
      local function fits(q) local need = Replan.GroupNeedOf(q) return need ~= nil and need <= size end
      if joined then
        for q, need in pairs(L.groupSeen or NO_LIST) do if need <= size then return true end end
        for _, q in ipairs(DR.LogQuestIds and DR.LogQuestIds() or NO_LIST) do if fits(q) then return true end end
        local n = DingRushLog and DingRushLog.nav
        for _, d in pairs(type(n) == "table" and type(n.defer) == "table" and n.defer or NO_LIST) do
          local g = type(d) == "table" and tonumber(d.untilGroup)
          if g and g <= size then return true end
        end
        local bonus = size >= 3 and 3 or (size == 2 and 2 or 0)
        local lv = N.MyLevel() + bonus
        for _, at in pairs(L.gatedAt or NO_LIST) do if tonumber(at) and tonumber(at) <= lv then return true end end
        return Replan.NowWaitsForGroup(size)
      end
      if type(r) == "table" and type(r.live) == "table" and (tonumber(r.live.party) or 1) >= 2 then return true end
      local seen = {}
      for _, st in ipairs(type(r) == "table" and type(r.steps) == "table" and r.steps or NO_LIST) do
        local q = st.q
        if q and not seen[q] then
          seen[q] = true
          if Replan.GroupNeedOf(q, nil, not (N.InLog and N.InLog(q))) then return true end
        end
      end
      return false
    end

    -- new #130: is q put back for a contested camp (Router:VisitTick's come-back, nav.defer[q].contested)? It stays out
    -- of the plans for its minutes even with kills of it just now (the camp you were killing in).
    function Replan.ContestDeferred(q)
      local n = DingRushLog and DingRushLog.nav
      local d = type(n) == "table" and type(n.defer) == "table" and n.defer[q]
      return type(d) == "table" and d.contested == true
    end

    -- new #130: the party the plan goes by once a join or a leave has settled: 1 solo, 2 a party (nil before the live
    -- router has looked). route/plan/Repair.lua's goalSig keys rung D4 on it, so size changes inside a party are no D4.
    function Replan.SettledParty()
      local k = L.sitKey
      if not k then return nil end
      return k:sub(1, 6) == "party:" and 2 or 1
    end
    DR.OnPrefChange(function() L.prefWhy = "your settings changed" end)

    -- #115: a batch of accepts (or turn-ins out of the plan's order) at a hub asks for ONE plan: after SETTLE.QUIET s with none
    -- new, once you are SETTLE.HUB_YD from the last one, or after SETTLE.MAX s; "nearly done" and dirty triggers wait too.
    -- Another reason (a level, a death, your choice) plans at once. L.settle = {why, n, t0, t, at, quiet}.
    Replan.SETTLE = { QUIET = 480, HUB_YD = 120, MAX = 1200, FOLLOW = 1 }
    function Replan:Settle(why, quiet)
      local m, x, y = DR.Pos()
      local s = L.settle
      local now = GetTime()
      if not s then s = { why = why, n = 0, t0 = now, quiet = quiet } L.settle = s end
      s.n, s.t = s.n + 1, now
      s.at = (m and x and y) and { map = m, x = x, y = y } or s.at
      if s.n > 1 then s.why = format("you took %d quests", s.n) end
    end

    -- new #115: is the batch still held? true: yes (the plan's clock runs, nothing plans). false: released: into a plan
    -- with the batch's reason (quiet for a turn-in) when it was time, quietly dropped when another reason is in or the
    -- route has no open step.
    function Replan:SettleHeld()
      local st = L.settle
      if not st then return false end
      local N = DR.Nav
      local now0 = GetTime()
      local m0, x0, y0 = DR.Pos()
      local d = (st.at and m0 and x0 and y0) and N.PointDistance(st.at, { map = m0, x = x0, y = y0 }) or nil
      local left = (d and d > Replan.SETTLE.HUB_YD) or (st.at and m0 and m0 ~= st.at.map)
      if L.want or left or N.MyLevel() ~= L.level or now0 - st.t >= Replan.SETTLE.QUIET or now0 - st.t0 >= Replan.SETTLE.MAX then
        if not L.want then L.want, L.wantQuiet = st.why, st.quiet end
        L.settle = nil
        return false
      elseif N.route and N:Current() ~= nil then
        if DR.Plan and DR.Plan.Tick then DR.Plan.Tick(2) end -- the plan's clock runs while a batch is held
        return true
      end
      L.settle = nil -- a route with no open step is never held
      return false
    end

    -- #326: after hand-in q NOW is never the Hearthstone while the NPC you stand at gives q's follow-up and the plan
    -- has it open now (not in your log or the route): the live router plans again from here. SETTLE.FOLLOW s later,
    -- so the navigator has marked the hand-in and moved the step. -> the follow-up, or nil
    function Replan:FollowUpCheck(q)
      local N = DR.Nav
      local s = N and N.route and N.route.source == "live" and N:Current() or nil
      if not (s and s.type == "HEARTH") then return nil end
      local facts, status, nearestOf = Replan._.facts, Replan._.status, Replan._.nearestOf
      local f = facts(q)
      local fq = f and tonumber(f.nxt) or 0
      if fq <= 0 or N.InLog(fq) or N.TurnedIn(fq) or (N.acceptAt and N.acceptAt[fq]) then return nil end
      local f2 = facts(fq)
      local m, x, y = Replan.PlanPos()
      if not (f2 and m and x and y and status(fq, f2, N.MyLevel()) == "now") then return nil end
      local g, d = nearestOf(f2.sb, { map = m, x = x, y = y })
      if not (g and d <= K.PICK_YD) then return nil end
      self:LiveWant(format("%s is offered here", tostring(f2.name or N.QuestName(fq))), true)
      return fq
    end

    -- #129: ask the live router for a new plan (a death, a revive far from the corpse, new spells,
    -- a block, a contested camp, a divergence: anything another module knows changed the situation). The next tick
    -- plans; quiet: without the "Recalculating" bar (nothing shows unless the plan changes). Returns true.
    function Replan:LiveWant(why, quiet)
      if not L.want then L.want, L.wantQuiet = why or "the situation changed", quiet and true or nil end
      return true
    end

    -- #148: a setup item you made the NOW action (Setup.lua): the next plans hold its place the way the
    -- #121 alternative's hub is held (L.prefer: K.ALT_HOLD s, this level, until you are there). nil lets
    -- go of a hold this set (an alternative you took stays).
    function Replan:Prefer(spot, why)
      local N = DR.Nav
      if type(spot) == "table" and spot.map and spot.x and spot.y then
        L.prefer = { map = spot.map, x = spot.x, y = spot.y, t = GetTime(), level = N and N.MyLevel and N.MyLevel(),
          setup = why or true }
      elseif L.prefer and L.prefer.setup then
        L.prefer = nil
      end
      return L.prefer
    end

    -- #167: the hub you chose with /dr alt, while it is still held (not the setup item's hold), or nil.
    function Replan:Held()
      local p, N = L.prefer, DR.Nav
      if type(p) ~= "table" or p.setup then return nil end
      if GetTime() - (p.t or 0) > K.ALT_HOLD or (N and N.MyLevel and p.level ~= N.MyLevel()) then return nil end
      return p
    end

    -- #167: let go of that hold; the next plan is the best one again.
    function Replan:ClearHeld()
      if not self:Held() then return false end
      L.prefer = nil
      Replan:LiveWant("you cleared the route you chose", true)
      return true
    end

    -- #129: did you walk off the plan? The current step is K.OFF_YD away and K.OFF_GROW farther
    -- than the nearest you were to it (so walking towards it, however far, is not walking off), and the
    -- last plan is K.OFF_GAP s old. Each time it says so the mark moves: OFF_GROW more before the next.
    function Replan:OffPlan(now)
      local N = DR.Nav
      local n = nav()
      local s
      for j = (n and n.step or 1), min(#N.steps, (n and n.step or 1) + 3) do -- the next step that has a place
        if N.HasPos(N.steps[j]) then s = N.steps[j] break end
      end
      local m, x, y = DR.Pos()
      if not (s and m and x and y) or N.Flag(UnitOnTaxi) then
        L.off = nil
        return false
      end
      local d = N.PointDistance({ map = m, x = x, y = y }, s)
      local o = L.off
      if not d then return false end -- another continent: the zone change says it
      if not (o and o.step == s) then
        L.off = { step = s, near = d }
        return false
      end
      if d < o.near then o.near = d end
      if d > K.OFF_YD and d > o.near + K.OFF_GROW and now - (L.lastT or -1e9) >= K.OFF_GAP then
        o.near = d
        return true
      end
      return false
    end

    -- #129: over a planner route or seed (not a live route), "the planned route is done" only when it is. One that ran out of
    -- its stretch with the outline still to add (Replan:Extend, every third Replan:Tick) is extended first, so the plan over it
    -- is a take-over whichever came first. Returns why, takeover.
    function Replan:DoneOrTakeover()
      local N = DR.Nav
      if N:Current() == nil and self.NeedsExtend and self:NeedsExtend() then
        local okE, errE = pcall(self.Extend, self)
        if not okE then DR:Error("live extend", errE) end
      end
      if N:Current() ~= nil then return "planned from where you are", true end
      return "the planned route is done", nil
    end

    -- Every 2 s (Replan:Tick): is a (new) plan due?
    function Replan:LiveTick()
      local N = DR.Nav
      if not N or L.co or L.ready or (DR.Only and DR.Only.Active()) then return end -- #839: no plan under /dr only
      -- #129: dead or a ghost: the plan waits (Death.lua has the window); alive again it is looked at
      local D = DR.Death
      if D and D.Active then
        local ok, dead = pcall(D.Active, D)
        if ok and dead then
          if DR.Plan and DR.Plan.Tick then DR.Plan.Tick(2) end -- (new #115: time dead is not play: the clock waits too)
          return
        end
      end
      if L.wantAlive then
        self:LiveWant(L.wantAlive, true)
        L.wantAlive = nil
      end
            -- no re-plan in transit (a taxi, a boat, a zeppelin): what was asked waits for the landing. One plan is
      -- made in the air only when something asked (L.want) and the arrival is known, from the arrival, never the flight
      -- path. A ride the route has (its next placed step within 300 yd of the arrival) plans nothing at landing either.
      do
        local tr = self:Transit()
        if tr then
          if DR.Plan and DR.Plan.Tick then DR.Plan.Tick(2) end -- the plan's clock runs in the air (this return skips V6Tick)
          local k = tr.key or "taxi"
          if L.transit == nil or L.transit.key ~= k then
            -- an arrival at the route's next placed step is the route's own: nothing is planned at landing
            local onPlan = false
            if tr.map then
              for j = (nav() and nav().step or 1), #N.steps do
                local st = N.steps[j]
                if st and N.HasPos(st) and st.type ~= "FLY" then
                  local d = N.PointDistance(st, tr)
                  onPlan = d ~= nil and d <= 300
                  break
                end
              end
            end
            L.transit = { key = k, onPlan = onPlan, planned = false }
          end
          local t = L.transit
          if not (L.want and tr.map and not t.onPlan and not t.planned and not L.co and not L.ready
            and (GetTime() - (L.lastT or -1e9)) >= K.MIN_GAP) then
            return
          end
          t.planned = true
        elseif L.transit then
          local t = L.transit
          L.transit = nil
          -- landed: an on-plan ride or a plan made in the air was made for here: no zone trigger for it
          if t.onPlan or t.planned then L.map = (DR.Pos()) end
        end
      end
      -- a changed setting asks at once, a group once it has settled and changes what is doable (new #130), even with a
      -- batch held (the settle takes it in)
      local sitWhy = self:SituationCheck()
      if sitWhy then L.want = L.want or sitWhy end -- plan again from here
      -- new #130: a contested camp's minutes are over: it is lifted and the plan takes it back in
      do
        local nv = DingRushLog and DingRushLog.nav
        local df = type(nv) == "table" and type(nv.defer) == "table" and nv.defer or nil
        if df and next(df) then
          local t = time()
          for q, d in pairs(df) do
            if type(d) == "table" and d.contested and tonumber(d.untilT) and t >= d.untilT then
              if DR.Router and DR.Router.Deferred then DR.Router:Deferred(q) end
              L.want = L.want or format("%s: back to the camp", N.QuestName(q))
            end
          end
        end
      end
      -- new #115: a batch of accepts waits (see Replan:Settle); anything else asked takes it in
      if self:SettleHeld() then return end
      -- your mount's speed, once you were seen riding (COST.Travel)
      if N.Flag(IsMounted) then Replan.SeenRide(tonumber(N.moveSpeed), DR.Speed()) end
      local r = N.route
      self:V6Tick() -- V6 (new #77): the plan's sync and guard
      local can, miss = self:LiveCan()
      if not can then
        if not r then L.status, L.miss = "nodata", miss end
        return
      end
      if not N.logReady or (DR.Loading and DR.Loading("level")) then return end -- #1393: your quests and level are not in yet
      local now, level, map, px0, py0 = GetTime(), N.MyLevel(), DR.Pos()
      if px0 and py0 and not (DR.Situation and DR.Situation().instance) then L.lastOut = { map = map, x = px0, y = py0 } end
      local since = now - (L.lastT or -1e9)
      local why, quiet, takeover
      if L.want then
        why, quiet = L.want, L.wantQuiet
        if why == "the planned route is done" and r and r.source ~= "live" then why, takeover = self:DoneOrTakeover() end
      elseif L.qr and since >= K.MIN_GAP and Replan.QRetryDue(now) then -- new #159: Questie was not ready, route or not
        why, quiet = L.qr.ask, true
      elseif not r then
        if L.dirty or level ~= L.level or map ~= L.map or since >= K.EMPTY_RETRY then why = "no route yet" end
      elseif r.source == "live" then
                -- a route with no open step (a leg finished, inside a dungeon or out) is replaced at once, quietly,
        -- with the same back-off as a plan that came out the same; not while the dungeon's own hold has it (D.Hold)
        local D = DR.Dungeon
        local held = false
        if D and type(D.Hold) == "function" then
          local okH, h = pcall(D.Hold, D)
          held = okH and h and true or false
        end
        if N:Current() == nil and not held and since >= K.LOW_GAP * 2 ^ (L.sameN or 0) then
          why, quiet = "the leg is finished", true
        elseif level ~= L.level then
          why = format("you're level %d", level)
        elseif map and L.map and map ~= L.map and since >= K.MAP_GAP then
          why = "a new zone"
        elseif self:CanRun() and self:OffPlan(now) then -- #129: walked off within the zone
          why, quiet = "you moved away from the plan", true
        elseif L.visit and since >= K.VISIT_GAP and self:CanRun() then -- #129: back from a vendor or trainer
          why, quiet, L.visit = L.visit, true, nil
        -- (#129: a plan that came out the same waits twice as long each time, until something happens)
        elseif (L.dirty or since >= K.SAME_GAP * 2 ^ (L.sameN or 0)) and since >= K.LOW_GAP and self:LiveLeft(K.LOW) <= K.LOW then
          why = "the plan is nearly done"
        end
      elseif since >= K.DONE_RETRY then
        -- a planner route or a warm start (new #95): the live router plans over it, held to the plan's stay; "done"
        -- only when it is, one with steps left is taken over ("Route planned from where you are", #129)
        why, takeover = self:DoneOrTakeover()
      end
      -- #367: the first plan waits (QR.WAIT s, once) for Questie's start-up, so it is built once, with its checks
      if why and not L.qr and not L.qrUsed and not Replan.QuestieReady() and not (r and r.source == "live") then
        L.qrWait0 = L.qrWait0 or now
        if now - L.qrWait0 < Replan.QR.WAIT then return end
      end
      if why and since >= K.MIN_GAP then
        self:LiveStart(why, { quiet = quiet, takeover = takeover })
      end
    end

    -- What the window shows: the state table {status, phase, frac, miss, empty}.
    function Replan:LiveState() return L end

    -- /dr router: what the live router is working with (#129): the route, the time to the next level,
    -- your measured kill factor, what made it plan lately, and the quests the gates hold out.
    DR.commands.router = function()
      local N = DR.Nav
      local r = N and N.route
      if not r then
        say("router: no route yet (" .. tostring(L.status) .. ")")
        return
      end
      local t, lv = Replan:ToLevel()
      if type(L.notInstalled) == "table" then
        say(format("router: the last plan was not installed: %s (%d s ago)", tostring(L.notInstalled.why), floor(GetTime() - (L.notInstalled.t or 0))))
      end
      say(format("router: %s route%s%s", r.source == "live" and "planned in the game" or "the planner's",
        (type(r.live) == "table" and r.live.hub) and (", " .. tostring(r.live.hub)) or "",
        t and format(", level %d in ~%s", lv, N.FmtTime(t)) or ""))
      local fix, n = COST.Fix()
      say((n >= COST.FIX_MIN and format("kills: yours take %.0f%% of the model's time (%d measured)", fix * 100, n))
        or (n > 0 and format("kills: %d of %d measured, the class model x %.2f (the walk between mobs) is used", n,
          COST.FIX_MIN, DR.Model.K.WALK))
        or format("kills: none measured yet, the class model x %.2f (the walk between mobs) is used", DR.Model.K.WALK))
      if #L.fired > 0 then
        local from = max(1, #L.fired - 4)
        say("planned again for: " .. table.concat(L.fired, "; ", from))
      end
      local held = {}
      for q, w in pairs(L.gated or NO_LIST) do held[#held + 1] = format("%s (%s)", N.QuestName(q), Replan.HoldWords(w, q, true)) end
      for q, w in pairs(L.held or NO_LIST) do
        local dun = w == "dungeon" and L.dungeonOf and L.dungeonOf[q] -- #168: says which dungeon
        if w == "dungeon" then w = "done inside " .. ((dun and dun.name) or "a dungeon") .. ", waits for its run"
        else w = Replan.HoldWords(w, q) end -- (#123: place, camp, level, prof)
        held[#held + 1] = format("%s (%s, in your log)", N.QuestName(q), w)
      end
      table.sort(held)
      if #held > 0 then say("held out: " .. table.concat(held, ", ", 1, min(8, #held))) end
      -- #129: the stops the plan made besides its quests, and why the others are not in it
      local ni = type(r.live) == "table" and r.live.nodes or nil
      if type(ni) == "table" then
        local add, off = {}, {}
        for _, e in ipairs(ni) do add[#add + 1] = tostring(e.text) end
        for k, w in pairs(ni.skip or NO_LIST) do off[#off + 1] = format("%s (%s)", k, tostring(w)) end
        table.sort(off)
        if #add > 0 then say("stops: " .. table.concat(add, "; ")) end
        if #off > 0 then say("not in this plan: " .. table.concat(off, "; ")) end
      end
      if type(r.abandon) == "table" and #r.abandon > 0 then -- #144
        local d = {}
        for k, q in ipairs(r.abandon) do
          if k <= 4 then d[#d + 1] = format("%s: %s", N.QuestName(q), tostring(r.abandonWhy and r.abandonWhy[q] or "?")) end
        end
        say(format("log %s/%s, %d kept free; to drop: %s", tostring(L.logHave or "?"), tostring(L.logCap or "?"),
          L.keepFree or 2, table.concat(d, "; ")))
      end
    end

    -- A progress bar for the window while a plan is being made: fraction 0..1 and its label.
    function Replan:Progress()
      if (L.co or (L.ready and not L.ready.show)) and not (L.req and L.req.quiet and DR.Nav and DR.Nav.route) then
        return max(0.03, min(1, L.frac or 0)), ((DR.Nav and DR.Nav.route) and "Recalculating" or "Planning") .. ELLIPSIS
      end
      local left = self.showUntil and (self.showUntil - GetTime())
      if left and left > 0 then return max(0.5, min(1, 1 - left / RD.SHOW_SEC)), "Recalculating" .. ELLIPSIS end
      return nil
    end

    L.frame = CreateFrame("Frame")
    L.frame:Hide()
    L.frame:SetScript("OnUpdate", DR.Safe("live plan slice", function() Replan:LiveResume() end))

    -- after the navigator's own login handler (it loads the route and makes the window)
    DR:On("PLAYER_LOGIN", function()
      COST.Migrate() -- new #110: the old per-kill kill factor goes
      DR.recHook = COST.OnRec
      C_Timer.After(0, DR.Safe("live plan login", function() Replan:LiveLogin() end))
    end)
    DR:On("QUEST_TURNED_IN", function(_, q)
      L.dirty, L.sameN = true, nil
      -- #139: a quest handed in out of the plan's order (it was not the step you were on): plan again
      q = DR.Plain(q)
      local N = DR.Nav
      local s = N and N.route and N.route.source == "live" and N:Current() or nil
      if s and type(q) == "number" and s.q ~= q and N.turninAt and N.turninAt[q] then
        Replan:Settle("you turned in " .. N.QuestName(q), true)
      end
      if type(q) == "number" and C_Timer and C_Timer.After then
        C_Timer.After(Replan.SETTLE.FOLLOW, DR.Safe("live plan follow-up", function() Replan:FollowUpCheck(q) end))
      end
    end)
    DR:On("QUEST_REMOVED", function() L.dirty, L.sameN = true, nil end)
    DR:On("PLAYER_LEVEL_UP", function()
      L.dirty, L.sameN = true, nil
      COST.Stale()
      pcall(COST.DeathStale) -- (#295)
    end)
    -- #129: a death. The quest you died on is twice as risky per death (two within COST.DEATH_SEC keep it out of the
    -- plan for this level); the plan is looked at again once you are alive. On a planner seed too (Router:OnDeath
    -- prices its camp).
    DR:On("PLAYER_DEAD", DR.Safe("live plan death", function()
      COST.Break()
      -- #295: your death factor counts a death to a recent hostile NPC (the recorder's dd killer), not a player's
      local a, RK = DR.lastAttacker, DR.Recorder and DR.Recorder.K
      if a and (a.player or GetTime() - (a.t or 0) > ((RK and RK.ATTACKER_RECENT) or 0)) then a = nil end
      local tg = COST.tgt
      pcall(COST.NoteDeath, a and a.level, a and tg and tg.name == a.name and tg.elite)
      local N = DR.Nav
      local r = N and N.route
      if not r then return end
      local s = N:Current()
      local q = s and s.type == "COMPLETE" and s.q or nil
      local now, level = GetTime(), N.MyLevel()
      if q then
        local e = L.deaths[q]
        if not (e and e.level == level and now - e.t <= COST.DEATH_SEC) then e = { n = 0 } end
        e.n, e.t, e.level = e.n + 1, now, level
        L.deaths[q] = e
      end
      L.wantAlive = q and format("you died on %s", N.QuestName(q)) or "after a death"
    end))
    -- A trainer visit that cost money taught you something: the kill times changed. A vendor visit: bags,
    -- ammo and repairs are done, and you may stand somewhere else. Both are looked at quietly.
    DR:On("TRAINER_SHOW", function() L.trainMoney = DR.Num(GetMoney) end)
    DR:On("TRAINER_CLOSED", DR.Safe("live plan trainer", function()
      local m0, m1 = L.trainMoney, DR.Num(GetMoney)
      L.trainMoney = nil
      if m0 and m1 and m1 < m0 then
        COST.Stale()
        L.visit = "you trained"
      end
    end))
    DR:On("MERCHANT_CLOSED", function() L.visit = L.visit or "you were at a vendor" end)
    -- Your own fights measure the kill cycle (new #110: COST.FightMob a kill, COST.NoteFight the fight's end): the
    -- mob's level is the dead target's, else the target you had when the fight began.
    local function noteTarget()
      if not (UnitExists and DR.Plain(UnitExists("target"))) then return end
      local name, lvl = DR.Plain(UnitName("target")), DR.Num(UnitLevel, "target")
      if type(name) ~= "string" or not lvl or lvl <= 0 then return end
      local cl = UnitClassification and DR.Plain(UnitClassification("target")) or nil
      COST.tgt = { name = name, level = lvl, elite = cl == "elite" or cl == "rareelite" or cl == "worldboss" }
    end
    DR:On("PLAYER_REGEN_DISABLED", DR.Safe("live plan fight", noteTarget))
    DR:On("PLAYER_TARGET_CHANGED", DR.Safe("live plan target", noteTarget))
    DR:On("CHAT_MSG_COMBAT_XP_GAIN", DR.Safe("live plan kill", function(_, msg)
      msg = DR.Plain(msg)
      local mob = type(msg) == "string" and msg:match("^(.+) dies, you gain %d+ experience") or nil
      if not mob then return end
      noteTarget()
      local t = COST.tgt
      if t and t.name == mob then COST.FightMob(t.level, t.elite) else COST.FightMob(nil) end
    end))
    DR:On("PLAYER_REGEN_ENABLED", function()
      if L.ready and L.frame then L.frame:Show() end
    end)
    DR:On("QUEST_ACCEPTED", function(_, a, b)
      local q = DR.Plain(b or a)
      local N = DR.Nav
      L.dirty, L.sameN = true, nil
      local sk = type(DingRushLog) == "table" and DingRushLog.liveSkips
      if type(sk) == "table" and type(q) == "number" then sk[q] = nil end -- #112: you took it after all
      if type(q) == "number" and N and N.route and N.route.source == "live" and not (N.acceptAt[q] or N.turninAt[q]) then
        Replan:Settle("you took " .. N.QuestName(q))
      end
    end)
  end
end
