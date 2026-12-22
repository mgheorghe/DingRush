-- Replan, part 3/13 (#153): the live router's bookkeeping (#89), candidate plans.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Router = DR.Router
local Replan = DR.Replan
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
local tremove = table.remove
-- #153: the earlier parts' locals (Router._)
local RK = Router.K
local DEFAULTS, nav, clock = Router._.DEFAULTS, Router._.nav, Router._.clock
local xpFor = Router._.xpFor
-- The live router's bookkeeping (#89): where the route left the game, and what it learns. Detect: not offered (not in the
-- NPC's list, or no dialog in NODIALOG_SEC), done, abandoned, softer divergences (level, death, slow step, off route).
-- Act: Nav:Fail drops the quest and its chain; the router plans again. Learn: DingRushLog.blocks (tools/ingest.py); a block lifts once offered, else retried RETRY_LEVELS levels later.
local Replan = { dialogT = {}, seenT = {}, blockT = {}, quickT = {}, stats = { yields = 0 } }
DR.Replan = Replan
do
  local QSTEP = { ACCEPT = 1, COMPLETE = 2, TURNIN = 3 }
  local BUDGET_MS = 2       -- per frame (Replan:Yield, inside the live plan's coroutine)
  -- (V5 S4, v5 router's score only): an objective's spread of its seconds (kappa x sd, Hubs.lua K.KAPPA) and the weight of the trip on (Phi; K.PHI_W).
  -- DR.Tunables "Score": GATE_PEN s (x lambda) per accept below its required level; SD_ITEM, PHI_W (V5); STAGE_KAPPA (V6 C3, docs/DESIGN-V6.md 4: 0.5).
  local SC = { GATE_PEN = 600, SD_ITEM = 0.25, PHI_W = 1, STAGE_KAPPA = 0.5 }
  Replan.SCORE = SC
  -- #261: registered as ReplanDetect (the later parts read them from Replan.DETECT)
  local RD = {
    SEARCH = 12,         -- the local search moves the first this many items
    PASSES = 3,
    SHOW_SEC = 1.5,      -- "Recalculating..." shows at least this long
    NOTICE_SEC = 60,     -- the tip row line
    NODIALOG_SEC = 30,
    NODIALOG_YARDS = 12,
    SCAN_AHEAD = 60,
    RETRY_LEVELS = 2,
    MAX_TRIES = 2,
    ABANDON_SEC = 3600,  -- #92: an abandon block lifts after this long (or at the next level-up)
    EXTEND_LEFT = 1,     -- #91: extend from route.ext when this many live steps or fewer are left
    SLOW_FACTOR = 1.25,  -- a COMPLETE step past p80 x this is "slow"
    DIVERGE_GAP = 20,    -- s between divergences that ask the live router to look again
    SEEN_SEC = 10,       -- #660: a quest on QUEST_DETAIL this recently is never blocked as not offered
    QUICK_LIFT_SEC = 10, -- #660: a block lifted this soon was a false read: no drop replan, no drop notice
    QUICK_HOLD_SEC = 120, -- #660: ... and no drop advice for the quest this long after
  }
  Replan.DETECT = RD

  local KIND = {
    offered = { why = "not offered by this NPC", say = "%s isn't offered", drop = true },
    nodialog = { why = "not offered (no dialog at the NPC)", say = "%s isn't offered", drop = true },
    done = { why = "already done", say = "%s is already done", drop = false },
    abandoned = { why = "abandoned", say = "%s was abandoned", drop = true },
    -- new #61: failed FAIL.DROP_AFTER times this session (Replan:QuestFailed); lifts at the next login
    failed = { why = "failed twice this session", say = "%s failed again and was abandoned", drop = true },
  }
  Replan.KIND = KIND
  -- new #61: a failed quest. RESPAWN_SEC: an escort's NPC is back at its spot this long after the fail (the walk back
  -- counts against it); DROP_AFTER: the fail that drops it for the session; CHECK_SEC: the abandon is looked at again.
  local FAIL = { RESPAWN_SEC = 300, DROP_AFTER = 2, CHECK_SEC = 4, SCAN_GAP = 0.5 }
  Replan.FAIL = FAIL
  Replan.failN = {}   -- quest -> its fails this session
  Replan.failing = {} -- quest -> {t, n, escort, name, tried}: failed in the log, its abandon asked for
  Replan.retake = {}  -- quest -> {t, wait}: back at its giver after a fail (Replan.RetakeWait)

  local function blocks()
    if type(DingRushLog) ~= "table" then return {} end
    if type(DingRushLog.blocks) ~= "table" then DingRushLog.blocks = {} end
    return DingRushLog.blocks
  end
  Replan.Blocks = blocks

  local function fmtInt(v)
    local s, k = tostring(floor((tonumber(v) or 0) + 0.5)), 0
    repeat s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2") until k == 0
    return s
  end
  Replan.FmtInt = fmtInt

  local function names(list, most)
    local out = {}
    for k, q in ipairs(list) do
      if k > (most or 3) then out[#out] = out[#out] .. " and others" break end
      out[#out + 1] = DR.Nav.QuestName(q)
    end
    if #out <= 1 then return out[1] or "" end
    return table.concat(out, ", ", 1, #out - 1) .. " and " .. out[#out]
  end

  -- XP the route would have earned from q (its TURNIN in this route, not turned in yet).
  local function routeXP(q)
    local N = DR.Nav
    if not (q and N.turninAt[q]) or N.TurnedIn(q) then return 0 end
    local r = N.route
    local qi = r and type(r.quests) == "table" and r.quests[q]
    local s = N.steps[N.turninAt[q]]
    return tonumber(s and s.xp) or (type(qi) == "table" and tonumber(qi.xp)) or 0
  end

  function Replan:CanRun()
    local N = DR.Nav
    if not (N and N.route and nav()) then return false end
    return not (N.Flag(UnitAffectingCombat) or N.Flag(UnitOnTaxi) or N.Flag(UnitIsDeadOrGhost))
  end

  -- new #115: in transit: on a taxi, or on a boat or zeppelin you boarded (Nav:RidingTarget). -> nil, or
  -- {map, x, y} the arrival (no fields when it is not known, e.g. after a /reload in the air: no plan until landing).
  function Replan:Transit()
    local N = DR.Nav
    if not N then return nil end
    local taxi = N.Flag and N.Flag(UnitOnTaxi)
    local ok, t = pcall(function() return N.RidingTarget and N:RidingTarget() end)
    if not ok then t = nil end
    -- a boat or zeppelin you boarded counts once you are off the dock's map or have no position (on foot 100 yd from
    -- the dock the boarding window is still open, but you are not riding)
    if t and not taxi then
      local b = N.boarding
      local m, x, y = DR.Pos()
      if m and x and y and not (type(b) == "table" and type(b.from) == "table" and b.from.map and m ~= b.from.map) then t = nil end
    end
    if not (taxi or t) then return nil end
    if type(t) == "table" and t.map and t.x and t.y then
      return { map = t.map, x = t.x, y = t.y, taxi = taxi and true or nil, key = tostring(t.wkey or t.title or "ride") }
    end
    return { taxi = taxi and true or nil }
  end

  -- new #115: where a plan starts: the arrival while in transit, else DR.Pos(). In transit with no known arrival: nil
  -- (never the flight path over a foreign zone). Inside an instance (a map but no x, y): the dungeon's entrance, else
  -- the last place seen outside; with neither, nil (and the plan says why it was not built).
  function Replan.PlanPos()
    local tr = Replan:Transit()
    if tr then return tr.map, tr.x, tr.y end
    local m, x, y = DR.Pos()
    if not (m and x and y) and DR.Situation and DR.Situation().instance then
      local s = DR.Situation()
      local D = DR.Dungeon
      local ok, e = pcall(function() return D and D.Find and s.name and D.Find(s.name) end)
      local en = ok and type(e) == "table" and e.entrance or nil
      if type(en) == "table" and en.map and en.x and en.y then return en.map, en.x, en.y end
      local lo = Replan.live and Replan.live.lastOut
      if type(lo) == "table" then return lo.map, lo.x, lo.y end
      return nil
    end
    return m, x, y
  end
  DR.PlanPos = Replan.PlanPos

  function Replan:Yield()
    if self.inCo and clock() - (self.sliceStart or 0) >= BUDGET_MS then
      self.stats.yields = self.stats.yields + 1
      coroutine.yield()
    end
  end

  -------------------------------------------------------------------------
  -- Candidate plans
  -------------------------------------------------------------------------
  local function travelSec(a, b)
    if not (a and b) then return 0 end
    if Router:Loaded() then return Router:TravelSec(a, b) end
    if Replan.LiveTravel then return Replan.LiveTravel(a, b) end -- #129: the live router's travel cost
    local d = DR.Nav.PointDistance(a, b)
    if d then return d * DEFAULTS.pathFactor / DEFAULTS.runSpeed end
    return 300
  end

  -- Is this order possible? accept < objective < turn-in per quest; a prerequisite turned in
  -- inside the stretch comes before the accept that needs it; a held step (deferred or gated,
  -- #92) never has fewer free steps in front of it than in the current order (never pulled forward).
  local function valid(seq, turninIn)
    local rank, done, free = {}, {}, 0
    for _, it in ipairs(seq) do
      if it.hold then
        if free < (it.before or 0) then return false end
      elseif not it.run then
        free = free + 1
      end
      if it.q and it.rank then
        if it.rank < (rank[it.q] or 0) then return false end
        rank[it.q] = it.rank
        if it.needs then
          for _, r in ipairs(it.needs) do
            if turninIn[r] and not done[r] then return false end
          end
        end
        if it.rank == 3 then done[it.q] = true end
      end
    end
    return true
  end
  Replan.Valid = valid

  -- #158: a plan's items without the steps of a quest you don't have whose prerequisite isn't turned in, by you or by
  -- the plan before it (DR.Nav.OpenPrereqs); a quest cut takes the quests that need it along.
  -- -> the items kept, and {[quest] = true} of the ones taken out (nil: none).
  function Replan.CutPrereqs(seq)
    local N = DR.Nav
    if not (N and N.OpenPrereqs) then return seq, nil end
    local doneIn, cut, kept = {}, {}, {}
    for _, it in ipairs(seq) do
      local q = it.q
      local keep = true
      if q and it.rank and not N.InLog(q) then
        if cut[q] == nil then cut[q] = #N.OpenPrereqs(q, doneIn) > 0 end
        keep = not cut[q]
      end
      if keep then
        kept[#kept + 1] = it
        if q and it.rank == 3 then doneIn[q] = true end
      end
    end
    if #kept == #seq then return seq, nil end
    local out = {}
    for q, c in pairs(cut) do if c then out[q] = true end end
    return kept, out
  end

  -- #295: a priced gate's deaths for an item done at `level` (it.dr from GUARD.DeathPrice): r / up^(level - lo)
  -- deaths x ds seconds, none from level `to`. -> seconds, the spread's square (a Poisson count of deaths)
  function Replan.DeathAt(dr, level)
    if dr.to and level >= dr.to then return 0, 0 end
    local r = dr.r / dr.up ^ max(0, level - dr.lo)
    return r * dr.ds, r * dr.ds * dr.ds
  end
  local deathAt = Replan.DeathAt

  -- The score of a sequence: XP - lam x T - lam x GATE_PEN x viol - lam x pen + lam x V.
  -- it.pen is the preference price (#119), it.v the seconds of value of the item's state changes (Value.Of, or a v3
  -- node's own saving); they sum as pen - v, item by item. -> score, T, viol, tUp, XP, V
  function Replan:Score(seq, ctx)
    local pos, T, XP, level, xpLeft, viol = ctx.from, 0, 0, ctx.level, ctx.xpLeft, 0
    local tc, pen, V = ctx.tc, 0, 0
    local kappa, sd2 = ctx.kappa, 0 -- new #52 (V5 S4): the risk of time (kappa x sd) on the objectives' seconds
    local tUp -- #121: the seconds in at which the next level is reached (nil: not in this sequence)
    local mult = 1 -- #129: new spells or a better weapon make the kills after them quicker (it.speed)
    local pz = ctx.pause -- (#114: the roads job's, when it makes the outlook)
    for _, it in ipairs(seq) do
      if pz then pz() end
      if not it.run then
        local v = it.v or 0 -- the value of the item's state changes, seconds
        pen = pen + (it.pen or 0) - v -- #119: preference price in seconds: a cost, not time on the clock
        V = V + v
        local w = it.w or 0
        if mult < 1 and (it.rank == 2 or it.kill) then w = w * mult end
        if it.pos then
          local t = 0
          if pos then
            local row = tc[pos]
            if not row then row = {}; tc[pos] = row end
            t = row[it.pos]
            if not t then t = travelSec(pos, it.pos); row[it.pos] = t end
          end
          T = T + t
          pos = it.pos
        end
        if it.tp then pos = it.tp end -- #129: a Hearthstone or a deathwarp moves you without the walk
        if it.req and level < it.req then viol = viol + 1 end
        if kappa and it.rank == 2 then local sw = SC.SD_ITEM * w; sd2 = sd2 + sw * sw end
        if it.dr then
          local ds, dv = deathAt(it.dr, level)
          pen = pen + ds
          if kappa then sd2 = sd2 + dv end
        end
        local x = level < 60 and (it.x or 0) or 0 -- #170: no XP past the level cap (60)
        T, XP = T + w, XP + x
        xpLeft = xpLeft - x
        if not tUp and level < 60 and xpLeft <= 0 then
          -- a turn-in pays at its end; work (kills) pays as it goes
          tUp = w > 60 and (T + w * xpLeft / max(1, it.x or 0)) or T
        end
        if it.speed then mult = mult * (1 - it.speed) end
        while xpLeft <= 0 and level < 60 do
          level = level + 1
          xpLeft = xpLeft + xpFor(level)
        end
        if level >= 60 and xpLeft < 0 then XP, xpLeft = XP + xpLeft, 0 end -- #170: the part past the cap
      end
    end
    -- #165: where the stretch must end up (the dungeon after its prep): the way there from the last stop counts
    if ctx.to and pos then
      local row = tc[pos]
      if not row then row = {}; tc[pos] = row end
      local t = row[ctx.to]
      if not t then t = travelSec(pos, ctx.to); row[ctx.to] = t end
      T = T + t
    end
    -- new #52 (docs/ALGORITHM.md 7.4): Phi, the trip from the line's end on to the next block's entry (ctx.phiTo), and kappa x
    -- sd, both at the line's rho (ctx.lam). The live router passes neither (new #95); DingRush/route/Search.lua's line
    -- scores with them.
    local extra = 0
    if ctx.phiTo and pos then
      local row = tc[pos]
      if not row then row = {}; tc[pos] = row end
      local t = row[ctx.phiTo]
      if not t then t = travelSec(pos, ctx.phiTo); row[ctx.phiTo] = t end
      extra = extra + SC.PHI_W * t
    end
    if kappa then extra = extra + kappa * math.sqrt(sd2) end
    if extra ~= 0 then
      return XP - ctx.lam * T - ctx.lam * SC.GATE_PEN * viol - ctx.lam * pen - ctx.lam * extra, T, viol, tUp, XP, V
    end
    return XP - ctx.lam * T - ctx.lam * SC.GATE_PEN * viol - ctx.lam * pen, T, viol, tUp, XP, V
  end
  -- new #53 (V5 S5): what DingRush/route/Search.lua's line is scored with, as Score: the legs, the XP table, the v5 constants
  -- (GATE_PEN, SD_ITEM, PHI_W read through to Replan.SCORE, so a set through DR.Tunables shows)
  Replan.ScoreHelp = setmetatable({ travel = travelSec, xpFor = xpFor }, { __index = SC })

  -- Greedy: from where you'll be, the nearest item that may go next.
  function Replan:Greedy(items, ctx)
    local left, seq, pos, held = {}, {}, ctx.from, {}
    for _, it in ipairs(items) do
      if it.hold then held[#held + 1] = it elseif not it.run then left[#left + 1] = it end
    end
    local level = ctx.level
    while #left > 0 do
      local best, bestT, bestK
      for k, it in ipairs(left) do
        local ok = true
        for _, o in ipairs(left) do -- an earlier rank of the same quest, or a prerequisite, still left
          if o ~= it and o.q and o.q == it.q and o.rank < it.rank then ok = false break end
          if it.needs and o.rank == 3 then
            for _, r in ipairs(it.needs) do if o.q == r then ok = false break end end
            if not ok then break end
          end
        end
        if ok then
          local t = (it.pos and pos) and travelSec(pos, it.pos) or (it.unplaced and RK.UNPLACED_SEC) or 0 -- new #115
          if it.req and level < it.req then t = t + SC.GATE_PEN end
          if not bestT or t < bestT then best, bestT, bestK = it, t, k end
        end
      end
      if not best then -- nothing may go (a cycle in bad data): the rest in route order
        for _, it in ipairs(left) do seq[#seq + 1] = it end
        break
      end
      seq[#seq + 1] = best
      tremove(left, bestK)
      if best.pos then pos = best.pos end
      self:Yield()
    end
    for _, it in ipairs(held) do seq[#seq + 1] = it end -- #92: what can't be done now stays behind
    return seq
  end

  -- First-improvement or-opt (move one item) and 2-opt (reverse a run) over the first SEARCH items.
  function Replan:LocalSearch(seq, ctx)
    local best = {}
    for k, it in ipairs(seq) do best[k] = it end
    local bestScore = self:Score(best, ctx)
    local m = min(#best, RD.SEARCH)
    for _ = 1, RD.PASSES do
      local improved = false
      for a = 1, m do
        for b = 1, m do
          if a ~= b then
            local cand = {}
            for k, it in ipairs(best) do cand[k] = it end
            local it = tremove(cand, a)
            table.insert(cand, b, it)
            if valid(cand, ctx.turninIn) then
              local sc = self:Score(cand, ctx)
              if sc > bestScore + 1e-6 then best, bestScore, improved = cand, sc, true end
            end
            self:Yield()
          end
          if b > a + 1 then
            local cand = {}
            for k, it in ipairs(best) do cand[k] = it end
            for k = 0, b - a do cand[a + k] = best[b - k] end
            if valid(cand, ctx.turninIn) then
              local sc = self:Score(cand, ctx)
              if sc > bestScore + 1e-6 then best, bestScore, improved = cand, sc, true end
            end
          end
        end
      end
      if not improved then break end
    end
    return best, bestScore
  end

  -- "Recalculating..." in the header: a live plan being made over a route that is in (not a quiet one), and
  -- SHOW_SEC after a block.
  function Replan:Busy()
    local live = self.live -- #102
    if live and live.co ~= nil and DR.Nav and DR.Nav.route ~= nil and not (live.req and live.req.quiet) then return true end
    return self.showUntil ~= nil and GetTime() < self.showUntil
  end

  local function nextName()
    local N = DR.Nav
    local s = N:Current()
    if not s then return "the route is done" end
    local t, what = N:StepTitle(s)
    if what and what ~= "" then return what end
    return tostring(t):lower()
  end

  -- A block, said: one line in chat and on the tip row; DR.Tip lines for the hover. entries = {{q, kind, why,
  -- npcName, chain, xp}, ...}.
  function Replan:Announce(entries)
    local lines = { { title = "Route updated" } }
    local text
    entries = entries or {}
    if #entries > 0 then
      local byKind, order, chain, xp = {}, {}, {}, 0
      for _, e in ipairs(entries) do
        if not byKind[e.kind] then byKind[e.kind] = {}; order[#order + 1] = e.kind end
        local list = byKind[e.kind]
        list[#list + 1] = e.q
        for _, c in ipairs(e.chain or NO_LIST) do chain[#chain + 1] = c end
        xp = xp + (tonumber(e.xp) or 0)
      end
      local parts = {}
      for _, k in ipairs(order) do
        local list = byKind[k]
        local sayK = (KIND[k] or KIND.offered).say
        if #list > 1 then sayK = sayK:gsub("isn't", "aren't"):gsub(" is ", " are "):gsub(" was ", " were ") end
        parts[#parts + 1] = format(sayK, names(list))
      end
      local first = entries[1]
      local drops = (KIND[first.kind] or KIND.offered).drop
      local what = table.concat(parts, "; ")
      local act
      if drops then
        act = #entries > 1 and "dropped them" or "dropped it"
        if #chain > 0 then act = act .. " and " .. names(chain) end
      else
        act = "skipped " .. (#entries > 1 and "their" or "its") .. " steps"
      end
      text = format("Route updated: %s - %s%s, next: %s", what, act,
        xp > 0 and format(" (-%s XP)", fmtInt(xp)) or "", nextName())
      lines[#lines + 1] = { head = "What changed" }
      for _, e in ipairs(entries) do
        local why = e.why or "?"
        if e.npcName then why = why:gsub("this NPC", e.npcName):gsub("the NPC", e.npcName) end
        lines[#lines + 1] = { DR.Nav.QuestName(e.q), why }
        for _, c in ipairs(e.chain or NO_LIST) do lines[#lines + 1] = { DR.Nav.QuestName(c), "needs it: dropped" } end
      end
      if xp > 0 then lines[#lines + 1] = { "XP given up", fmtInt(xp) } end
    else
      return
    end
    lines[#lines + 1] = { "Next", nextName() }
    lines[#lines + 1] = "The live router plans again from where you are."
    if #entries > 0 and entries[1].kind == "failed" then -- new #61: for this session only
      lines[#lines + 1] = { gap = true }
      lines[#lines + 1] = "Dropped for this session: it can be planned again after the next login."
    elseif #entries > 0 and (KIND[entries[1].kind] or {}).drop then
      lines[#lines + 1] = { gap = true }
      lines[#lines + 1] = "Remembered on this character; the next planner run leaves it out."
    end
    self.notice = { text = text, tip = lines, t = GetTime() }
    DR.Print(text)
    local s = DR.Nav:Current()
    if DR.RecDecision then
      local first = entries[1]
      DR:RecDecision("replan", s and s._idx, first and first.q, text, nil, nil)
    end
  end

  function Replan:Notice()
    local nt = self.notice
    if nt and GetTime() - nt.t <= RD.NOTICE_SEC then return nt end
    return nil
  end
  function Replan:Dismiss() self.notice = nil end

  -- #153: the locals the later parts use (each re-localizes them from Replan._)
  Replan._ = {}
  Replan._.QSTEP = QSTEP
  Replan._.KIND, Replan._.FAIL, Replan._.blocks = KIND, FAIL, blocks
  Replan._.fmtInt, Replan._.names, Replan._.routeXP, Replan._.travelSec = fmtInt, names, routeXP, travelSec
  Replan._.nextName = nextName
end
