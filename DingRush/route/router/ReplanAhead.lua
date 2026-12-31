-- Replan, part 12/13 (#153): a route's coming steps, the alternative route (#121), the road ahead.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Router = DR.Router
local Replan = DR.Replan
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
local tremove = table.remove
-- #153: the earlier parts' locals (Router._, Replan._)
local say, nav, clock = Router._.say, Router._.nav, Router._.clock
local RD = Replan.DETECT
local QSTEP, KIND, blocks = Replan._.QSTEP, Replan._.KIND, Replan._.blocks
local fmtInt, K, L, CMP, CHORE = Replan._.fmtInt, Replan._.K, Replan._.L, Replan._.CMP, Replan._.CHORE
local areaUi, netYd, COST, levelLam = Replan._.areaUi, Replan._.netYd, Replan._.COST, Replan._.levelLam
local ELLIPSIS, pause = Replan._.ELLIPSIS, Replan._.pause
do
  do
    -- A route's coming steps. An accept you skipped by hand (nav.failed = "skipped", or DingRushLog.liveSkips =
    -- {[quest] = level}) is not planned again for CMP.SKIP_LEVELS levels.
    function L.userSkip(q, level)
      local n = nav()
      if n and type(n.failed) == "table" and n.failed[q] == "skipped" then return true end
      local sk = type(DingRushLog) == "table" and DingRushLog.liveSkips
      local at = type(sk) == "table" and tonumber(sk[q])
      if not at then return false end
      if level > at + CMP.SKIP_LEVELS then
        sk[q] = nil
        return false
      end
      return true
    end

    -- The steps a route still has for you, in order: from `start` in `steps` (the step view), then route.ext when not in the
    -- view yet. Left out: quests turned in, blocked, failed or skipped; accepts you have; objectives done; grinds you're past;
    -- a planner route's chores. #129: the live plan's nodes (s.node: trainer, bind, Hearthstone, ...) stay until done.
    local function coming(route, steps, start, n, withExt)
      local N = DR.Nav
      local out, taken = {}, {}
      local level, xp = N.MyLevel(), N.MyXP()
      local B = blocks()
      local failed = n and type(n.failed) == "table" and n.failed or {}
      local function add(arr, from)
        for j = from, #arr do
          if #out >= CMP.STEPS then return end
          local s = arr[j]
          local q, t = s.q, s.type
          local gone = false
          if q then
            local b = B[q]
            if failed[q] or N.TurnedIn(q) or (type(b) == "table" and not b.lifted and (KIND[b.kind] or {}).drop)
              or (not N.InLog(q) and L.userSkip(q, level)) then
              gone = true
            elseif t == "ACCEPT" then
              gone = N.InLog(q)
              taken[q] = true
            elseif t == "COMPLETE" then
              gone = N.ObjectivesDone(q) or not (N.InLog(q) or taken[q])
            elseif t == "TURNIN" then
              gone = not (N.InLog(q) or taken[q])
            end
          elseif t == "GRIND" then
            local ul, ux = tonumber(s.untilLevel), tonumber(s.untilXP)
            gone = ul ~= nil and (level > ul or (level == ul and ux ~= nil and xp >= ux))
          elseif s.node then
            gone = N:Satisfied(s, false, j)
          elseif CHORE[t] or not (tonumber(s.minutes) or N.HasPos(s)) then
            gone = true
          end
          if not gone then out[#out + 1] = s end
        end
      end
      add(steps, max(1, tonumber(start) or 1))
      if withExt and type(route.ext) == "table" then add(route.ext, 1) end
      return out
    end

    -- Scorer items of a list of steps. A version 2 (planner) step counts with the planner's own minutes and XP (they hold
    -- the leg, so only the first step has a position). Any other step: the travel between steps plus the usual talk, work
    -- and hand-in times (the live plan's objective steps carry their kill XP).
    local function planItems(route, list)
      local N = DR.Nav
      local v2 = (tonumber(route.version) or 1) >= 2
      local quests = type(route.quests) == "table" and route.quests or {}
      local items = {}
      for k, s in ipairs(list) do
        local t = s.type
        local qi = s.q and quests[s.q]
        local mins = tonumber(s.minutes)
        local it = { s = s, q = s.q, rank = QSTEP[t] }
        local pos = s.v6 ~= "killmore" and N.HasPos(s) and s or nil -- (#613: a kill-more step is on the way: no walk priced)
        if v2 and mins then
          it.w, it.x = mins * 60, tonumber(s.xp) or 0
          if k == 1 then
            it.pos = pos
            if pos and (t == "ACCEPT" or t == "TURNIN" or t == "GETFP") then it.w = K.HANDIN_SEC end
          end
        else
          it.pos = pos
          if t == "ACCEPT" then it.w, it.x = K.TALK_SEC, 0
          elseif t == "TURNIN" then it.w, it.x = K.HANDIN_SEC, 0
          elseif t == "COMPLETE" then it.w, it.x = (mins or 5) * 60, tonumber(s.xp) or tonumber(s.killXP) or 0
          else it.w, it.x = (mins or 0) * 60, (t == "GRIND" or s.node) and tonumber(s.xp) or 0 end
        end
        if type(s.tp) == "table" then it.tp = s.tp end -- #129: a Hearthstone or deathwarp node lands you there
        if s.node then it.speed, it.kill = tonumber(s.speed), (s.node == "grind" or s.node == "dungeon") or nil end
        if t == "TURNIN" and not (v2 and mins and s.xp) then
          it.x = tonumber(s.xp) or (type(qi) == "table" and tonumber(qi.xp)) or 0
        end
        if t == "ACCEPT" and type(qi) == "table" then it.req = tonumber(qi.req) end
        it.pen = tonumber(s.pen) -- #119: a live step's preference price
        it.v = tonumber(s.v) -- the value of its state changes (a v3 node's saving)
        -- #129: the deaths a step expects are priced on both plans alike (the planner's risk, the live model's)
        local risk = t == "COMPLETE" and tonumber(s.risk) or nil
        if risk and risk > 0 then it.pen = (it.pen or 0) + COST.RiskSec(risk, pos, N.MyLevel()) end
        items[k] = it
      end
      return items
    end
    Replan.PlanItems = planItems

    Replan.LiveComing = coming

    -- #159: until Questie.started its IsDoable says no to every quest, so a plan then is empty or misses quests. One episode a
    -- session (L.qr = {t0, fails, at, ask, readyTried, built}): Questie ready, a plan with its checks at once; else +5 s with
    -- them, +10 s without, then with them when Questie starts, until QR.GIVEUP s. QR.MAX failures with the checks end it.
    local QR = { BASE = 5, MAX = 3, GIVEUP = 300, WAIT = 15 }
    Replan.QR = QR
    -- Questie is ready: not loaded (DingRush's own data), or its start-up is over.
    function Replan.QuestieReady()
      local Q = _G.Questie
      return type(Q) ~= "table" or Q.started == true
    end
    -- Questie is loaded and started: its checks are never skipped then.
    local function started()
      local Q = _G.Questie
      return type(Q) == "table" and Q.started == true
    end
    local function qrWhy()
      return Replan.QuestieReady() and "Questie turned down every quest near you" or "Questie isn't ready yet"
    end
    local function qrSay(text)
      say(text)
      if DR.Plan and DR.Plan.Log then pcall(DR.Plan.Log, "retry", text) end
    end
    -- The episode's end: said, or (quiet) in the plan log only.
    local function qrEnd(text, quiet)
      L.qr = nil
      if not quiet then return qrSay(text) end
      if DR.Plan and DR.Plan.Log then pcall(DR.Plan.Log, "retry", text) end
    end
    -- A plan ended (LiveDone): empty (no steps), why, its request.
    function Replan.QRetryNote(empty, why, req)
      local qr, t = L.qr, GetTime()
      if (empty and why == "questie") or (req and req.unready) then
        L.index = nil -- (read again with the next plan)
        if not qr then
          if L.qrUsed then return end
          L.qrUsed = true
          L.qr = { t0 = t, fails = 1, at = t + QR.BASE }
          qrSay(empty and format("Running without a plan: %s. Retrying%s", qrWhy(), ELLIPSIS)
            or format("%s, so this plan may miss quests. Planning again%s", qrWhy(), ELLIPSIS))
          return
        end
        qr.fails = qr.fails + 1
        if qr.fails >= QR.MAX then
          return qrEnd(format("Gave up retrying: %s. The router plans again as you play.", qrWhy()))
        end
        qr.at = t + QR.BASE * qr.fails
        return
      end
      if not qr then return end
      if req and req.noQuestie then -- (made without Questie's checks: said once; a plan with them follows when it starts)
        if qr.built then return end
        qr.built, qr.at = true, nil
        local text = empty and ("No plan yet, even without Questie's quest checks: " .. tostring(why or "nothing"))
          or "Plan built without Questie's quest checks"
        if Replan.QuestieReady() then return qrEnd(text .. ".") end
        return qrSay(text .. "; planned again with them once Questie is ready.")
      end
      if empty then return qrEnd(format("Questie is ready, but no plan was built: %s.", tostring(why or "nothing"))) end
      qrEnd(qr.built and "Questie is ready: planned again with its quest checks." or "Plan built: Questie is ready.")
    end
    -- LiveTick: is the episode's next plan due at t? -> true (L.qr.ask says why). Ends it past QR.GIVEUP.
    function Replan.QRetryDue(t)
      local qr = L.qr
      if not qr then return false end
      local ready = Replan.QuestieReady()
      if ready and not qr.readyTried then
        qr.readyTried, qr.ask = true, "Questie is ready"
        return true
      end
      if t - qr.t0 >= QR.GIVEUP then
        if qr.built then qrEnd("Questie did not start in 5 minutes: the plan without its checks stays.", true)
        else qrEnd(format("Gave up retrying: %s after 5 minutes. The router plans again as you play.", qrWhy())) end
        return false
      end
      if qr.at and t >= qr.at then
        qr.at, qr.ask = nil, ready and "trying again" or "Questie isn't ready: trying again"
        return true
      end
      return false
    end

    function Replan:LiveStart(why, opts)
      if L.co or (DR.Only and DR.Only.Active()) then return false end -- #839: /dr only: the list is the route
      local can, miss = self:LiveCan()
      if not can then
        L.status, L.miss = "nodata", miss
        return false
      end
      local req = { why = why or "you asked", noQuestie = opts and opts.noQuestie or nil,
        quiet = opts and opts.quiet or nil, takeover = opts and opts.takeover or nil } -- #129: takeover (LiveTick)
      -- new #159: while Questie starts, the episode's plans after its second failure go without Questie's checks, and
      -- so does every plan after the episode; a plan with them then is marked (its result not trusted). Once Questie
      -- has started its checks are always used.
      local ready = Replan.QuestieReady()
      if not started() and (L.qr and L.qr.fails >= 2 or (L.qrUsed and not L.qr and not ready)) then
        req.noQuestie = true
      end
      if not ready and not req.noQuestie then req.unready = true end
      L.req, L.want, L.wantQuiet, L.ready = req, nil, nil, nil
      L.fired[#L.fired + 1] = req.why -- #129: what made the router plan, newest last (/dr live, tests)
      if #L.fired > 20 then tremove(L.fired, 1) end
      L.status, L.phase, L.frac = "planning", "Reading the quest database", 0
      L.co = coroutine.create(function()
        local res, why = Replan:LiveBuild(req)
        -- new #120 (B-a): the plan's quest maps made here, in its slices, not in the install's frame
        local W = DR.Waste
        if type(res) == "table" and type(res.steps) == "table" and #res.steps > 0 and why ~= "questie" and W
          and W.WarmMaps then
          W.WarmMaps(DR.Nav, pause)
        end
        return res, why
      end)
      -- (new #114: after a plan that ended in an error, or a deep pause that could not yield, the session's plans run
      -- without deep pauses: pcall and the plain A*)
      L.noDeep, L.deepTry, L.deepBack0, L.deepCut, L.deepBack = L.deepOff, 0, 0, nil, nil
      L.stats.builds = L.stats.builds + 1
      L.runSlices, L.runMs = 0, 0
      if DR.Nav and DR.Nav.route and not req.quiet then self.showUntil = GetTime() + RD.SHOW_SEC end
      if L.frame then L.frame:Show() end
      if DR.UI and DR.UI.Refresh then DR.UI:Refresh() end
      return true
    end

    -- One frame's slice of the plan (OnUpdate; tests call it directly).
    function Replan:LiveResume()
      local N = DR.Nav
      local co = L.co
      if not co then
        local r = L.ready
        local U = DR.UI
        if r and r.show then -- #203: after the install, a frame for its step change, then one for the window
          L.ready = nil
          if N.tailDue then
            if U and U.Hold then U.Hold() end
            local okT, errT = pcall(N.StepTail, N)
            if U and U.Release and U.Release(true) then L.ready = r end
            if not okT then DR:Error("live plan step change", errT) end
          elseif U and U.Building and U.Building() then -- #234: the window's refresh in slices, one a frame
            local okB, errB = pcall(U.BuildStep, "plan")
            if U.Building() then L.ready = r end
            if not okB then DR:Error("live plan window", errB) end
          elseif U and U.RefreshDue then
            U.RefreshDue()
            if U.Building and U.Building() then L.ready = r end
          end
        elseif r and not N.Flag(UnitAffectingCombat) then
          L.ready = nil
          self:LiveDone(r.route, r.why, r.req, true)
        end
        if not L.ready and L.frame then L.frame:Hide() end
        return nil
      end
      L.budget = N.Flag(UnitAffectingCombat) and K.FIGHT_MS or K.MS
      -- new #108: a frame that refreshes the window after its slice (every 0.5 s) leaves the refresh's last time out of
      -- the slice: in the client the two together averaged 8.1 ms against LIVE.MS = 4
      if L.uiMs and DR.UI and DR.UI.Refresh and GetTime() - (L.uiT or 0) >= (N.route and 0.5 or 0.1) then
        L.budget = max(L.budget * 0.25, L.budget - L.uiMs)
      end
      L.sliceStart = clock()
      L.sliceT = GetTime() -- (#114: the roads job keeps out of this frame)
      -- Navigator's quest memo lives while DR.Gen.quest stands (every quest event bumps it), not one slice: per slice its
      -- API calls grew with the slice count, i.e. with the PC's load (new #114, #206)
      local qGen = DR.Gen and DR.Gen.quest
      if L.plan and (L.plan.qGen ~= qGen or not qGen) then L.plan.qDone, L.plan.qLog, L.plan.qGen = nil, nil, qGen end
      local wasIn, wasStart = self.inCo, self.sliceStart
      L.inCo, self.inCo, self.sliceStart = true, true, L.sliceStart -- (Replan:Yield yields inside it)
      local ok, res, why = coroutine.resume(co)
      L.inCo, self.inCo, self.sliceStart = false, wasIn, wasStart
      -- (new #114: a deep pause that could not yield (tried more often than it came back, counted): this plan and the
      -- session's next ones go on without them, said once)
      if (L.deepTry or 0) > (L.deepBack0 or 0) + ((ok and res == Replan.DEEP) and 1 or 0) then
        L.deepTry, L.deepBack0, L.noDeep, L.deepOff = 0, 0, true, true
        L.stats.deepFailed = (L.stats.deepFailed or 0) + 1
        DR:Error("live plan", "a pause inside a road walk could not yield; the plans go on without them")
      elseif ok and res == Replan.DEEP then
        L.deepTry, L.deepBack0 = 0, -1 -- (its return comes at the next resume)
      end
      if res == Replan.DEEP then res = nil end
      local ms = clock() - L.sliceStart
      local st = L.stats
      st.slices, st.ms = st.slices + 1, st.ms + ms
      if ms > st.maxMs then st.maxMs = ms end
      L.runSlices, L.runMs = (L.runSlices or 0) + 1, (L.runMs or 0) + ms
      if not ok then
        L.co, L.status = nil, "error"
        Replan.PlanEnd()
        L.lastT = GetTime()
        if L.frame then L.frame:Hide() end
        DR:Error("live plan", res)
        -- (new #114: the next plans run without deep pauses: an error the pcalls caught does not end them again)
        if not L.deepOff then
          L.deepOff = true
          L.stats.deepOff = (L.stats.deepOff or 0) + 1
        end
        return nil
      end
      if coroutine.status(co) ~= "dead" then
        local now = GetTime()
        if DR.UI and DR.UI.Refresh and now - (L.uiT or 0) >= (N.route and 0.5 or 0.1) then
          L.uiT = now
          local u0 = clock()
          if DR.UI.RefreshProgress then DR.UI:RefreshProgress() else DR.UI:Refresh() end -- #1020: the bar, not the rows
          L.uiMs = clock() - u0
        end
        return true
      end
      L.co = nil
      Replan.PlanEnd()
      local req = L.req
      -- the route changes when the fight is over; new #114: with the game's clock, in a frame of its own (the install
      -- refreshes the window and prices the new route's legs: not on top of the plan's last slice)
      if N.Flag(UnitAffectingCombat) or debugprofilestop then
        L.ready = { route = res, why = why, req = req }
        return res
      end
      if L.frame then L.frame:Hide() end
      self:LiveDone(res, why, req)
      return res
    end

    -- Run the plan to its end now (tests).
    function Replan:LiveRunNow(maxSlices)
      local k = 0
      while (L.co or L.ready) and k < (maxSlices or 100000) do
        k = k + 1
        self:LiveResume()
      end
      return k
    end

    -- (#203: own = the install has a frame of its own: its window refresh goes in the next one, L.ready.show)
    function Replan:LiveDone(route, why, req, own)
      local N = DR.Nav
      local alt = type(route) == "table" and route._alt or nil -- #121
      if alt then route._alt = nil end
      local trN = Replan:Transit() -- new #115: the map you are in; in transit the arrival (never the entrance of an instance)
      -- (#1442: the level it was made for, so one made on a wrong read is made again)
      L.lastT, L.level, L.map, L.dirty = GetTime(), req and req.level or N.MyLevel(), (trN and trN.map or (DR.Pos())), nil
      L.status, L.frac = "idle", 1
      if type(route) ~= "table" or #route.steps == 0 then
        L.notInstalled = { t = GetTime(), why = tostring(why or "nothing") } -- new #115: a plan that was not built, and why
        if DR.Plan and DR.Plan.Log and L.notInstalledSaid ~= tostring(why) then
          L.notInstalledSaid = tostring(why)
          pcall(DR.Plan.Log, "nobuild", "no plan was built: " .. tostring(why or "nothing"))
        end
        if not N.route then L.status, L.empty = "empty", why end
        Replan.QRetryNote(true, why, req) -- new #159
        if DR.UI and DR.UI.Refresh then DR.UI:Refresh() end
        return false
      end
      -- (new #114: the install's window refreshes are one, made at its end; released on an error too)
      local U = DR.UI
      if U and U.Hold then U.Hold() end
      L.installOwn = own or nil
      local okI, ok = pcall(self.LiveInstall, self, route, req or {})
      L.installOwn, N.stepHold = nil, nil -- (#203: also after an install that raised inside its hold)
      local later = U and U.Release and U.Release(own and okI)
      if (later or (own and N.tailDue)) and not L.co then L.ready = { show = true } end
      if not okI then error(ok, 0) end
      -- #121: the plan that is in (this one, or the same one as before) has this alternative
      if N.route and N.route.source == "live" then self:AltSet(alt) end
      Replan.QRetryNote(false, why, req) -- new #159
      return ok
    end

    -- #121: the alternative route (L.alt = {route, made, level, t, name, tMain, tAlt}). Seconds until the next level on
    -- these steps from `here`: Replan:Score's level-up time, and past the plan's end the usual rate of the level.
    local function levelSec(route, list, here, level, pause)
      local items = planItems(route, list)
      if #items == 0 then return nil end
      local lam = levelLam(level)
      local left = max(1, DR.Nav.MyXPMax() - DR.Nav.MyXP())
      local _, T, _, tUp, XP = Replan:Score(items, { from = here, level = level, xpLeft = left, lam = lam, tc = {}, turninIn = {},
        pause = pause })
      -- (and the plan's own seconds, and whether it reaches the level)
      if tUp then return tUp, T, true end
      return T + max(0, left - XP) / lam, T, false
    end
    Replan.LevelSec = levelSec

    -- #129: the road ahead (the Route tooltip): the time to the next level on your route, the next 5 and 10 levels (hours at
    -- your pace, their quest zones and dungeons, new trainer levels, the milestones). route.outline's shape (tools/horizon.py
    -- adds only gold and quest pickups); worked out again every K.OUT_SEC s from where you are, no /reload needed.
    local OUT = { W = { [0] = 1, [1] = 1, [-1] = 0.5 }, STAY = 1.5, NEAR_YD = 2500, DUNGEON_MAP = 4,
      -- entrances inside the other side's capital (Ragefire Chasm in Orgrimmar, The Stockade in Stormwind)
      CITY = { [1454] = "H", [1456] = "H", [1458] = "H", [1453] = "A", [1455] = "A", [1457] = "A" },
      MILE = { { 10, "Talents" }, { 20, "Level 20" }, { 30, "Level 30" }, { 40, "Mount" }, { 50, "Level 50" }, { 60, "Level 60" } } }
    Replan.OUT = OUT

    -- Seconds to the next level on the route in charge, from where you stand, and that level.
    function Replan:ToLevel(pause)
      local N = DR.Nav
      local r, n = N.route, nav()
      local m, px, py = DR.Pos()
      local level = N.MyLevel()
      if not (r and n and m and px and py) or level >= 60 then return nil end
      local list = coming(r, N.steps, n.step, n, r.source ~= "live" and not n.extended)
      local t = levelSec(r, list, { map = m, x = px, y = py }, level, pause)
      if not t then t = max(1, N.MyXPMax() - N.MyXP()) / levelLam(level) end
      return t, level + 1
    end

    -- XP per second to look ahead with: your last 30 minutes, else the route's own rate, else the usual one.
    function OUT.Lam(level)
      return DR.Value.LamPace(level)
    end

    -- The zone with the most of your quests for level j: more for the zone you are in already, less the farther it is
    -- (half at OUT.NEAR_YD); over the sea by the travel network's yards (#129), none where it knows no way.
    function OUT.Zone(by, j, prev, here)
      local score = {}
      for dl, w in pairs(OUT.W) do
        for z, n in pairs(by[j + dl] or NO_LIST) do
          local ui = areaUi(z)
          local info = ui and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(ui) or nil
          local name = type(info) == "table" and info.name or nil
          if type(name) == "string" and tonumber(info.mapType) ~= OUT.DUNGEON_MAP then
            local e = score[name]
            if not e then
              local mid = { map = ui, x = 50, y = 50 }
              e = { n = 0, d = here and (DR.Nav.PointDistance(here, mid) or netYd(here, mid)) or nil }
              if ui == (here and here.map) then e.d = 0 end
              score[name] = e
            end
            e.n = e.n + w * n
          end
        end
      end
      local best, bestS
      for name, e in pairs(score) do
        if e.d or not here then
          local sc = e.n * (name == prev and OUT.STAY or 1) / (1 + (e.d or 0) / OUT.NEAR_YD)
          if not bestS or sc > bestS or (sc == bestS and name < best) then best, bestS = name, sc end
        end
      end
      return best
    end

    -- #114: in a frame (DR.Roads.Async) an outlook to make again while there is one goes to the roads job (its walks
    -- and the route's legs priced in slices there: the install's frame priced the whole route); the one before answers
    local outlookNow
    function Replan:Outlook()
      local R = DR.Roads
      local o = L.outlook
      if o and R and R.Async and R.Async() then
        local N = DR.Nav
        local RJ = R.JOB
        local fresh = o.level == N.MyLevel() and N.route and o.made == N.route.made and GetTime() - o.t < K.OUT_SEC
          and not (o.skip and RJ.landed ~= o.skip)
        if fresh then return o end
        RJ.Want("outlook", "outlook", nil, nil, function(pause) outlookNow(self, pause) end)
        return o
      end
      return outlookNow(self)
    end
    function outlookNow(self, pause)
      local N = DR.Nav
      local idx, level = L.index, N.MyLevel()
      if not (idx and type(idx.by) == "table" and level < 60 and level >= idx.level and level <= idx.level + K.AHEAD
        and N.route) then
        return nil
      end
      local now = GetTime()
      local o = L.outlook
      -- (one priced with walks not worked out yet is made again once the roads job landed something)
      local RJ = DR.Roads and DR.Roads.JOB
      if o and o.level == level and o.made == N.route.made and now - o.t < K.OUT_SEC
        and not (o.skip and RJ and RJ.landed ~= o.skip) then return o end
      local TNs = DR.TravelNet and DR.TravelNet.SkipN
      local s0 = TNs and TNs()
      local m, px, py = DR.Pos()
      local here = (m and px and py) and { map = m, x = px, y = py } or nil
      local lam, prior = OUT.Lam(level), levelLam(level)
      local tNext = self:ToLevel(pause) or max(1, N.MyXPMax() - N.MyXP()) / lam
      o = { level = level, t = now, made = N.route.made, live = true, from = level, toNext = tNext, xph = floor(lam * 3600 + 0.5) }
      -- levels a .. b - 1 are played: the zones and the seconds from now (a level's usual length is
      -- 8 + 5 x level minutes; yours is that at your pace)
      local info = here and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(here.map) or nil
      local prev = type(info) == "table" and info.name or nil
      local function stretch(a, b, sec)
        local zones = {}
        for j = a, b - 1 do
          if j > level then sec = sec + DR.Value.LevelSec(j) * prior / lam end
          local z = OUT.Zone(idx.by, j, prev, here)
          if z then
            local last = zones[#zones]
            if last and last.zone == z then last.to = j + 1 else zones[#zones + 1] = { zone = z, from = j, to = j + 1 } end
            prev = z
          end
        end
        return zones, sec
      end
      local to1, to2 = min(60, level + 5), min(60, level + K.OUT_LEVELS)
      local z1, s1 = stretch(level, to1, tNext)
      o.h1 = { to = to1, hours = s1 / 3600, zones = z1 }
      local s2 = s1
      if to2 > to1 then
        local z2
        z2, s2 = stretch(to1, to2, s1)
        o.h2 = { to = to2, hours = s2 / 3600, zones = z2 }
      end
      local function eta(lv) -- hours until level lv at this pace
        local sec = tNext
        for j = level + 1, lv - 1 do sec = sec + DR.Value.LevelSec(j) * prior / lam end
        return sec / 3600
      end
      -- dungeons of these levels (the ones your settings leave in)
      o.dungeons = {}
      local D = DR.Dungeon
      local dd = D and D.Data and D.Data() or nil
      local p = Replan.InPlan() -- #181: read once per plan
      local side = (p and p.side) or L.side or ((UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A")
      for _, e in ipairs(type(dd) == "table" and type(dd.list) == "table" and dd.list or NO_LIST) do
        local lo, hi = tonumber(e.lo), tonumber(e.hi) or 60
        local city = e.side or OUT.CITY[tonumber(e.map) or 0] -- new #27: the core says which capital it is in
        if lo and lo <= to2 and hi >= level and not (city and city ~= side) and DR.DungeonWanted(e.key) then
          o.dungeons[#o.dungeons + 1] = { name = e.name, key = e.key, lo = lo, hi = hi, best = max(lo, min(hi, level)) }
        end
      end
      table.sort(o.dungeons, function(a, b) if a.lo ~= b.lo then return a.lo < b.lo end return tostring(a.name) < tostring(b.name) end)
      -- the levels the class trainer has something new (Train.lua's count)
      o.trainer = {}
      local T = DR.Train
      if T and T.Count then
        for lv = level, to2 do
          local ok, n = pcall(T.Count, T, lv, lv ~= level)
          n = ok and tonumber(n) or nil
          if n and n > 0 then o.trainer[#o.trainer + 1] = { level = lv, rows = n } end
        end
      end
      o.milestones = {}
      for _, e in ipairs(OUT.MILE) do
        if e[1] > level and #o.milestones < 3 then
          o.milestones[#o.milestones + 1] = { level = e[1], name = "Level " .. e[1],
            what = e[2]:find("^Level") and {} or { e[2] }, eta = eta(e[1]) }
        end
      end
      -- #129: the stops this route makes besides its quests (trainers, bind, Hearthstone, grind, dungeon, supplies, a
      -- deathwarp), in order, now and next: plain words, no step numbers
      o.stops = {}
      local n = nav()
      if DR.Nodes and DR.Nodes.Line and n then
        for j = n.step or 1, #N.steps do
          local s = N.steps[j]
          if s.node and not N:Satisfied(s, j == n.step, j) then
            o.stops[#o.stops + 1] = { text = DR.Nodes.Line(s), now = #o.stops == 0 and j == n.step or nil }
            if #o.stops >= 6 then break end
          end
        end
      end
      if TNs and TNs() ~= s0 and RJ then o.skip = RJ.landed end
      L.outlook = o
      return o
    end

    -- Work out (again) the two times; false when the alternative is no longer one.
    local function altCalc(a)
      local N = DR.Nav
      local main, n = N.route, nav()
      local m, px, py = DR.Pos()
      if not (main and n and m and px and py) then return false end
      local here = { map = m, x = px, y = py }
      local level = N.MyLevel()
      local tMain = levelSec(main, coming(main, N.steps, n.step, n, false), here, level)
      local tAlt = levelSec(a.route, coming(a.route, a.route.steps, 1, nil, false), here, level)
      if not (tMain and tAlt) then return false end
      if tAlt - tMain > max(K.ALT_SEC, K.ALT_FRAC * tMain) then return false end
      a.tMain, a.tAlt, a.calcT = tMain, tAlt, GetTime()
      return true
    end

    function Replan:AltSet(route)
      local N = DR.Nav
      local main = N.route
      local a
      if type(route) == "table" and main and type(route.steps) == "table" and #route.steps > 0 and N.MyLevel() < 60 then
        local lv, mlv = type(route.live) == "table" and route.live or {}, type(main.live) == "table" and main.live or {}
        a = { route = route, made = main.made, level = N.MyLevel(), t = GetTime() }
        a.name = (lv.hub and lv.hub ~= mlv.hub and lv.hub) or lv.first or lv.hub or "another way"
        if not altCalc(a) then a = nil end
      end
      L.alt = a
      if DR.Map and DR.Map.Mark then DR.Map:Mark() end
      return a
    end

    -- The alternative to the route you are on, or nil.
    function Replan:Alt()
      local a = L.alt
      if not a then return nil end
      local N = DR.Nav
      local r = N.route
      local ok = r ~= nil and r.source == "live" and r.made == a.made and a.level == N.MyLevel()
        and GetTime() - a.t <= K.ALT_AGE
      if ok and GetTime() - (a.calcT or 0) >= K.ALT_CALC and not N.Flag(UnitAffectingCombat) then ok = altCalc(a) end
      if not ok then
        L.alt = nil
        if DR.Map and DR.Map.Mark then DR.Map:Mark() end
        return nil
      end
      return a
    end

    -- "Alt: Loch Modan, +4 min to level 10"
    function Replan:AltLine()
      local a = self:Alt()
      if not a then return nil end
      local d = a.tAlt - a.tMain
      local mins = floor(math.abs(d) / 60 + 0.5)
      local dt = mins < 1 and "about the same time" or (d > 0 and format("+%d min", mins) or format("%d min quicker", mins))
      return format("Alt: %s, %s to level %d", tostring(a.name), dt, a.level + 1)
    end

    -- The hover lines of the alternative.
    function Replan:AltTip()
      local a = self:Alt()
      if not a then return nil end
      local N = DR.Nav
      local lines = { { title = "Alternative route" },
        { format("This route, to level %d", a.level + 1), N.FmtTime(a.tMain) },
        { format("%s, to level %d", tostring(a.name), a.level + 1), N.FmtTime(a.tAlt) },
        { head = "It starts with" } }
      local seen, k = {}, 0
      for _, s in ipairs(a.route.steps) do
        if s.q and not seen[s.q] and k < 4 then
          seen[s.q] = true
          k = k + 1
          local qi = type(a.route.quests) == "table" and a.route.quests[s.q] or {}
          lines[#lines + 1] = { tostring(s.name or qi.name or s.q), qi.xp and (fmtInt(qi.xp) .. " XP") or "" }
        end
      end
      lines[#lines + 1] = { gap = true }
      lines[#lines + 1] = "Click or /dr alt: it becomes the main route, and this one the alternative."
      lines[#lines + 1] = "On the world map it is the fainter line."
      return lines
    end

    -- The alternative becomes the main route (a click on its line, /dr alt); the route you were on is
    -- the alternative now.
    function Replan:TakeAlt()
      local N = DR.Nav
      local a = self:Alt()
      if not a then
        say("no alternative route right now")
        return false
      end
      if N.Flag(UnitAffectingCombat) then
        say("the alternative route: after the fight")
        return false
      end
      if L.co or L.ready then -- a plan in the making was for the old choice
        L.co, L.ready, L.status = nil, nil, "idle"
        Replan.PlanEnd()
        if L.frame then L.frame:Hide() end
      end
      local old = N.route
      local lv = type(a.route.live) == "table" and a.route.live or {}
      if type(lv.anchor) == "table" then
        L.prefer = { map = lv.anchor.map, x = lv.anchor.x, y = lv.anchor.y, t = GetTime(), level = N.MyLevel(),
          noHome = lv.noHome, name = a.name }
      end
      L.alt = nil
      if not self:LiveInstall(a.route, { why = "you chose " .. tostring(a.name) }) then return false end
      self:AltSet(old)
      if DR.UI and DR.UI.Refresh then DR.UI:Refresh() end
      return true
    end

    DR.commands.alt = function() Replan:TakeAlt() end

  end
end
