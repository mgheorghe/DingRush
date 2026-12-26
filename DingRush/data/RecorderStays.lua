-- Recorder, part 4/5 (#153): stays, flight and boat legs, waits, quest XP offered and handed in, offer levels.
local _, DR = ...
local Recorder = DR.Recorder
local tonumber, GetTime = tonumber, GetTime
-- #153: the earlier parts' locals (Recorder._)
local Rec, Pos, npcID, complete = Recorder._.Rec, Recorder._.Pos, Recorder._.npcID, Recorder._.complete
-- Stays, quest XP offered and handed in, the level a quest was offered or refused at, flight and boat legs, waits inside an
-- objective: in the session's recs and small in-memory tables capped with DR.CapKeyed.
do
  local floor = math.floor
  local K = Recorder.K
  K.WAIT_MIN = 20 -- s standing at a quest step before it is a wait
  K.BOAT_STEP = 0.1 -- map % moved in a second while the client says the speed is 0 = carried
  K.BOAT_TICKS = 3 -- seconds carried before it is a boat leg (a teleport or a knockback is one jump)
  K.BOAT_STILL = 2 -- seconds without movement that end the leg
  K.BOAT_MIN = 15 -- a leg shorter than this is not written
  K.DT_MAX = 5 -- s counted for one tick at most (a freeze is not play)
  K.WINDOW_MAX = 600 -- s a service window may stay "open" without its close event
  K.MAX_OFFERS = 300

  local function zoneNow()
    local z = GetRealZoneText and DR.Plain(GetRealZoneText())
    return type(z) == "string" and z ~= "" and z or nil
  end
  local function curStep()
    local N = DR.Nav
    if not (N and N.Current) then return nil end
    local ok, s = pcall(N.Current, N)
    return ok and type(s) == "table" and s or nil
  end
  local function hubNow()
    local s = curStep()
    return s and s._hub or nil
  end
  local function planNow()
    local N = DR.Nav
    local r = N and N.route
    return type(r) == "table" and type(r.live) == "table" and r.live or nil
  end
  -- new #110: the v6 plan's current stay as a stay record sees it: {made, cur = the stay's index, share = its share
  -- left at your level (Plan.ShareLeft), sec = its priced s}; false when that stay is not on this map; nil without a
  -- v6 plan
  local function v6Stay(map)
    local Pl = DR.Plan
    local p = Pl and Pl.Get and Pl.Get()
    local c = p and p.cur and p.stays and p.stays[p.cur]
    if not c then return nil end
    if not (Pl.ShareLeft and Pl.LevelNow and tonumber(c.sec) and map and tonumber(c.map) == map) then return false end
    return { made = p.made, cur = p.cur, share = Pl.ShareLeft(c, Pl.LevelNow()), sec = tonumber(c.sec),
      pk = type(c.pk) == "table" and c.pk or nil }
  end
  -- The stay record's priced s: with the v6 plan's stay on its map, the part the record played (its sec x the share it moved;
  -- nil when the plan was made again, the stay changed or nothing moved); elsewhere nil; without a v6 plan, the live plan's seconds.
  local function stayPriced(s)
    local ps = s.v6
    if ps == false then return nil end
    if ps then
      local now = v6Stay(s.map)
      if not (now and now.made == ps.made and now.cur == ps.cur) then return nil end
      local d = (ps.share or 0) - (now.share or 0)
      if d <= 0 then return nil end
      local part
      if ps.pk then
        part = {}
        for k, v in pairs(ps.pk) do part[k] = floor((tonumber(v) or 0) * d + 0.5) end
      end
      return floor(ps.sec * d + 0.5), part
    end
    local plan = s.plan
    return (plan and not s.changed) and tonumber(plan.sec) or nil
  end
  local function band(level) return floor((level or 1) / 5) end

  -- Legs ----------------------------------------------------------------
  -- fl: kind (taxi, boat), from, to, seconds, map,x,y where it ended, then the start map,x,y (#265, #626: the boat
  -- feeder finds the link by the docks; TravelNet.LegsFromRecords reads the start)
  function DR:Leg(kind, from, to, secs, start)
    if type(secs) ~= "number" or secs <= 0 then return end
    local map, x, y = Pos()
    local s = type(start) == "table" and start or {}
    Rec("fl", kind, from or zoneNow(), to or zoneNow(), floor(secs + 0.5), map, x, y, s.map, s.x, s.y)
    local PK = DR.PlanKinds
    if PK and PK.FeedLeg then PK.FeedLeg(kind, from, to, secs, start, { map = map, x = x, y = y }) end
  end

  -- Stays ---------------------------------------------------------------
  local stay, wait, lastT
  local pvSaid = setmetatable({}, { __mode = "k" }) -- new #110: the sessions that wrote their pv record
  local windows = {}           -- kind -> GetTime() it opened: a vendor, trainer, bank, mail, auction or craft window
  local boatLast, boatRun, boatT0, boatFrom, boatTo, boatStill, boatLeg, boatMove, boatAt0

  local function flushWait()
    local w = wait
    wait = nil
    if w and w.secs >= K.WAIT_MIN then
      local map, x, y = Pos()
      Rec("wt", w.q, floor(w.secs + 0.5), map, x, y, w.npc)
    end
  end

  -- #191: the NPC a wait stands at: the step's own NPC (a giver or turn-in), else the unit you target (a watched or
  -- named NPC). nil when neither is known.
  local function waitNpc(st)
    return tonumber(st.npc) or npcID("target")
  end

  local function endBoat()
    if boatLeg and boatMove and boatT0 and boatMove - boatT0 >= K.BOAT_MIN then
      DR:Leg("boat", boatFrom, boatTo, boatMove - boatT0, boatAt0)
    end
    boatRun, boatT0, boatFrom, boatTo, boatStill, boatLeg, boatMove, boatAt0 = 0, nil, nil, nil, 0, false, nil, nil
  end

  -- new #91: the stay's followed seconds from the hourly audit over the stay's span (the share of the judged time on
  -- the NOW step or a free extra at its hub, times the stay's seconds). 0 without recommendations.
  local function followedSecs(s, secs)
    local A = DR.Audit
    -- (under the learning minimum a stay teaches nothing and the offline tool skips it: no run; the span is the last
    -- hour at most, so one run stays cheap)
    if not (A and A.Run and s.w0 and secs >= DR.Model.FOLLOW.MIN_SEC) then return 0 end
    local now = time()
    local ok, res = pcall(A.Run, math.max(s.w0, now - 3600), now)
    if not (ok and type(res) == "table" and res.hasRec and tonumber(res.follow)) then return 0 end
    -- new #115: extras are not followed seconds: a stay of mostly extras teaches nothing, a few only trim it
    local fol = math.min(1, math.max(0, res.follow)) * secs - math.min(secs, tonumber(res.side) or 0)
    return floor(math.max(0, fol) + 0.5)
  end

  -- A finished stay of a plan that held, played on the plan, teaches its hub's stage factor (Hubs.Learn, bounded by Model.Shrink);
  -- a stay cut by the logout, a changed plan or a hub not in the catalogue (Hubs.Has) teaches nothing. Idle in v6 until plan steps carry hub = <block id>.
  local function feedStage(s, secs, priced, fol, whole)
    local H = DR.Hubs
    local bid = whole and priced and s.hub and H and H.Has and H.Has(s.hub)
    if bid == nil or bid == false then return end
    local actual = DR.Model.FollowedStay(secs, priced, fol)
    if actual and H.Learn then H.Learn(bid, actual, priced) end -- (the catalogue's own id: Hubs.Learned's key)
  end

  local function endStay(whole)
    local s = stay
    stay = nil
    if not s then return end
    local f, t, w, d, i = floor(s.fight + 0.5), floor(s.travel + 0.5), floor(s.town + 0.5), floor(s.dead + 0.5),
      floor(s.idle + 0.5)
    local secs = f + t + w + d + i
    if secs < 3 then return end
    local priced, part = stayPriced(s)
    local fol = followedSecs(s, secs)
    -- new #110: once a session, before its first sy: pv 2 = the stay records' prices are the stay's own
    local sess = DR.session
    if type(sess) == "table" and not pvSaid[sess] then pvSaid[sess] = true; Rec("pv", 2) end
    -- #265: the played seconds on a taxi, on a boat, mounted (of travel) and at a mailbox, the auction house or the
    -- bank (of town); the priced part by kind (Plan.Kinds: travel, kill, fixed, grind, fight, walk, flight, boat)
    local tx, bo, mo, er = floor(s.taxi + 0.5), floor(s.boat + 0.5), floor(s.mount + 0.5), floor(s.errand + 0.5)
    local P = part or {}
    local pfi = part and (P.kf or 0) + (P.gf or 0) or nil
    local pw = part and (P.kw or 0) + (P.gw or 0) or nil
    Rec("sy", s.zone, s.map, s.l0, DR.U.level(), s.hub, secs, priced, f, t, w, d, i, fol, tx, bo, mo, er,
      P.t, P.k, P.f, P.g, pfi, pw, P.fl, P.bt)
    feedStage(s, secs, priced, fol, whole)
    local PK = DR.PlanKinds
    if PK and PK.FeedStay then
      PK.FeedStay({ secs = secs, fight = f, travel = t, town = w, dead = d, idle = i, followed = fol, taxi = tx, boat = bo,
        mount = mo, errand = er, priced = priced, pt = P.t, pk = P.k, pf = P.f, pg = P.g, pfi = pfi, pw = pw, pfl = P.fl,
        pbt = P.bt })
    end
  end

  function DR:StayCheck()
    local s = stay
    if not s then return end
    local z = zoneNow()
    local hub = hubNow()
    if (z and s.zone and z ~= s.zone) or band(DR.U.level()) ~= s.band
      or (hub and s.hub and hub ~= s.hub and not tostring(hub):find("^adhoc")) then
      endStay(true)
    end
  end

  function DR:StayWindow(kind, open)
    windows[kind] = open and GetTime() or nil
  end

  function DR:StayFlush()
    flushWait()
    if DR.ConfFlush then DR.ConfFlush() end -- #1223
    endBoat()
    endStay()
    lastT = nil
  end

  function DR:StayReset()
    stay, wait, lastT = nil, nil, nil
    boatLast = nil
    boatRun, boatT0, boatFrom, boatTo, boatStill, boatLeg, boatMove, boatAt0 = 0, nil, nil, nil, 0, false, nil, nil
    windows = {}
    if DR.ConfReset then DR.ConfReset() end
  end

  -- Level times (new #91): the played s of each whole level (seen from its first second), for the Plan page's splits.
  -- DingRushLog.lvSec[L] = s from level L to L + 1 (this character); DingRushLog.lvNow = {level, sec, full}, the
  -- level in progress; DingRushDB.best.lv[L] = {sec, key}, the shortest of any character that wrote its saves.
  local function levelTime(lv, dt)
    local log = DingRushLog
    if type(log) ~= "table" or type(lv) ~= "number" then return end
    local cur = log.lvNow
    if type(cur) ~= "table" or type(cur.level) ~= "number" then
      log.lvNow = { level = lv, sec = dt, full = false }
      return
    end
    if cur.level == lv then cur.sec = (tonumber(cur.sec) or 0) + dt return end
    local full = false
    if lv == cur.level + 1 and cur.full and (tonumber(cur.sec) or 0) >= 1 then
      local sec = floor(cur.sec + 0.5)
      if type(log.lvSec) ~= "table" then log.lvSec = {} end
      log.lvSec[cur.level] = sec
      local db = type(DingRushDB) == "table" and DingRushDB or nil
      if db then
        if type(db.best) ~= "table" then db.best = {} end
        if type(db.best.lv) ~= "table" then db.best.lv = {} end
        local b = db.best.lv[cur.level]
        if type(b) ~= "table" or (tonumber(b.sec) or math.huge) > sec then db.best.lv[cur.level] = { sec = sec, key = DR.CharKey() } end
      end
    end
    if lv == cur.level + 1 then full = true end
    log.lvNow = { level = lv, sec = dt, full = full }
  end

  -- every second, from the position ticker
  function DR:StayTick(map, x, y, spd)
    local now = GetTime()
    local dt = lastT and (now - lastT) or 0
    lastT = now
    if dt <= 0 then return end
    if dt > K.DT_MAX then dt = K.DT_MAX end
    levelTime(DR.U.level(), dt)
    local dead = DR.U.flag(UnitIsDeadOrGhost)
    local taxi = DR.U.flag(UnitOnTaxi)
    -- carried: the position moves while the client's own speed is 0 (a boat or zeppelin)
    local last = boatLast
    boatLast = { map = map, x = x, y = y }
    local moved = false
    if spd == 0 and not taxi and not dead and last and type(x) == "number" and type(last.x) == "number"
      and (last.map == map or boatLeg) then
      moved = math.sqrt((x - last.x) ^ 2 + (y - last.y) ^ 2) >= K.BOAT_STEP
    end
    if moved then
      boatStill, boatRun = 0, (boatRun or 0) + 1
      if boatRun == 1 then boatT0, boatFrom, boatAt0 = now - 1, zoneNow(), last end
      boatTo, boatMove = zoneNow() or boatTo, now
      if boatRun >= K.BOAT_TICKS then boatLeg = true end
    elseif boatLeg then
      boatStill = (boatStill or 0) + 1
      if boatStill >= K.BOAT_STILL then endBoat() end
    else
      boatRun, boatT0 = 0, nil
    end
    if Recorder._.boat ~= boatLeg then -- #1232: the plans look at their order when a boat has landed
      Recorder._.boat = boatLeg
      if not boatLeg and DR.PlanHold then DR.PlanHold.Landed() end
    end
    if DR.LegTick then DR:LegTick(map, x, y, spd, taxi, boatLeg) end -- #626
    if DR.ConfTick then DR:ConfTick(map, x, y, spd, dt, taxi, boatLeg, dead, next(windows) ~= nil) end -- #1223
    -- the stay
    DR:StayCheck()
    if not stay then
      local lv = DR.U.level()
      stay = { w0 = time(), zone = zoneNow(), map = map, l0 = lv, band = band(lv), hub = hubNow(), plan = planNow(),
        v6 = v6Stay(map),
        fight = 0, travel = 0, town = 0, dead = 0, idle = 0, taxi = 0, boat = 0, mount = 0, errand = 0 }
    else
      if not stay.hub then stay.hub = hubNow() end
      if planNow() ~= stay.plan then stay.changed = true end
    end
    for k, t in pairs(windows) do if now - t > K.WINDOW_MAX then windows[k] = nil end end
    local cls
    if dead then cls = "dead"
    elseif Recorder._.fight or Recorder._.ending then cls = "fight"
    elseif next(windows) then cls = "town"
    elseif taxi or boatLeg or (type(spd) == "number" and spd > 0) then cls = "travel"
    else cls = "idle" end
    stay[cls] = stay[cls] + dt
    -- #265: the travel by mode and the errands, inside their class
    if cls == "travel" then
      if taxi then stay.taxi = stay.taxi + dt
      elseif boatLeg then stay.boat = stay.boat + dt
      elseif DR.U.flag(IsMounted) then stay.mount = stay.mount + dt end
    elseif cls == "town" and (windows.ah or windows.mail or windows.bank) then
      stay.errand = stay.errand + dt
    end
    -- #138: the active seconds on the step's quest (the learned group content's clock; a wait is not on it)
    if (cls == "fight" or cls == "travel") and DR.WaitsLearn then
      local st = curStep()
      if st and st.q and not complete[st.q] then DR.WaitsLearn.Active(st.q, dt) end
    end
    -- a wait: standing at a quest step (an escort, a roleplay timer), not /afk
    local q, st
    if cls == "idle" and not DR.U.flag(UnitIsAFK) then
      st = curStep()
      q = st and st.q
      if q and complete[q] then q = nil end
    end
    if q then
      if wait and wait.q ~= q then flushWait() end
      wait = wait or { q = q, secs = 0 }
      wait.secs = wait.secs + dt
      wait.npc = wait.npc or waitNpc(st)
    else
      flushWait()
    end
  end
  DR:On("PLAYER_LOGOUT", DR.Safe("stay flush", function() DR:StayFlush() end))

  -- Quests: XP and level when offered, refused for level, XP handed in -------
  local offered, refused, lastDetail = {}, {}, nil
  DR:On("QUEST_DETAIL", function()
    local q = DR.U.num(GetQuestID and GetQuestID())
    if not q or q == 0 then return end
    local xp = DR.U.num(GetRewardXP and GetRewardXP())
    local lv = DR.U.level()
    local now = GetTime()
    lastDetail = { q = q, t = now }
    local o = offered[q]
    if o and o.level == lv and o.xp == xp then o.t = now return end
    offered[q] = { level = lv, level0 = o and o.level0 or lv, xp = xp, t = now }
    DR.CapKeyed(offered, K.MAX_OFFERS, "t")
    Rec("qo", q, lv, xp, npcID("npc"), Pos())
  end)
  DR:On("UI_ERROR_MESSAGE", function(_, a, b)
    local msg = DR.Plain(type(b) == "string" and b or a)
    if type(msg) ~= "string" then return end
    local low = msg:lower()
    if not ((ERR_QUEST_FAILED_LOW_LEVEL and msg == ERR_QUEST_FAILED_LOW_LEVEL)
      or (low:find("level", 1, true) and low:find("quest", 1, true))) then return end
    local q = lastDetail and GetTime() - lastDetail.t < 30 and lastDetail.q or nil
    local lv = DR.U.level()
    local key = tostring(q or 0) .. ":" .. lv
    if refused[key] then return end
    refused[key] = { t = GetTime() }
    DR.CapKeyed(refused, K.MAX_OFFERS, "t")
    Rec("qr", q, lv, "level", Pos())
  end)
  function DR:QuestHandedIn(q, xp)
    local o = offered[q]
    if not o then return end
    offered[q] = nil
    Rec("qv", q, o.xp, xp, o.level0, DR.U.level())
  end
end
