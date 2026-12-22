-- Replan, part 6/13 (#153): the in-game cost model (COST), deaths, travel and whether a quest can be taken.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Router = DR.Router
local Replan = DR.Replan
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
-- the earlier parts' locals (Replan._)
local blocks, K, EVENT_SORT, L, qget = Replan._.blocks, Replan._.K, Replan._.EVENT_SORT, Replan._.L, Replan._.qget
local areaUi, list, pause, tagged = Replan._.areaUi, Replan._.list, Replan._.pause, Replan._.tagged
local pvpQuest, PEN = Replan._.pvpQuest, Replan._.PEN
do
  do
    -------------------------------------------------------------------
    -- #129: the in-game cost model, the planner's in small form (tools/combat.py, xpmath.py, cost.py gates, power_fix), so
    -- live plans and planner routes score alike (#112). new #75: the kill model is DingRush/route/Model.lua's; COST calls it.
    local MODEL = DR.Model
    -- The planner's hard gates: G2 levels a target may be above you (one more in a party), G7 an elite's p(death) a kill,
    -- G3 deaths expected on the quest, DEATH_N deaths on it within DEATH_SEC; passing within GATE_AHEAD levels: taken now.
    -- #173: DEATH_GAP, a solo death on a quest whose mobs stand this many levels up keeps it out until the gap closes.
    local COST = { G2 = 2, G3 = 0.35, G7 = 0.10, FIX_N = 40, FIX_KEEP = 10, LOOP_GAP = 180, IDLE = 120,
      PATH_NEAR = MODEL.K.PATH_NEAR, PATH_FAR = MODEL.K.PATH, PATH_YD = MODEL.K.PATH_YD, MOUNT_MIN = 9, MOUNT_MAX = 14, MOUNT_YD = 150,
      PATH_HUNT = 1.6, -- #1054: between the camps of a hunt; the measured factor is of trips between NPCs, not of this
      FAR_SEC = 300, DEATH_N = 2, DEATH_SEC = 600, WAIT_SEC = 45, GATE_AHEAD = 2, DEATH_GAP = 2,
      RISK_NOW = 1, -- #590: a priced risk (Plan.K.priceRisk) whose gate passes within GATE_AHEAD is priced now only up to this many deaths
      -- #129: a camp Router:Contested calls contested takes CONTEST times its work on the next plan
      CONTEST = 2,
      -- #295: a priced camp gate: the fights with the camp's top mob an accept or hand-in that stands in it costs
      CAMP_PULL = 2, CAMP_SPEC = true, -- #678: x your spec's risk (SpecTraits.MyRiskMul), router and world
      PD_RANGE = false, -- #678: p(death) the mean over the mob's level range (COST.MobPD); off: route guard Undead Mage +11 h
      -- #295: the learned death factor and the death priced by its place (route/router/ReplanDeath.lua)
      DEATH_PRIOR = 0.5, DEATH_F_LO = 0.25, DEATH_F_HI = 30, DEATH_DECAY = 0.8, DEATH_REST = 30, DEATH_SERVE_YD = 300,
      DEATH_ONCE = 30, DEATH_MEMO_N = 4000 }
    Replan.COST = COST
    for _, k in ipairs({ "B_FIGHT", "HARD_D", "HARD_F", "B_DOWN", "LOOT", "ELITE_HP", "ELITE_DMG", "PD_UP", "PD_UP_LOW",
      "PD_DOWN", "PD_MAX", "PET_LEVEL", "PARTY_EFF", "FIX_MIN", "FIX_LO", "FIX_HI", "RUN", "CLASS", "NOPET", "PD_BAND",
      "GROUP_XP", "ZD" }) do COST[k] = MODEL.K[k] end

    -- the speed you ride (COST.mount) from the smoothed one (v) once it settled on the client's (spd): each step of
    -- its climb was a new travel graph and all its rows (#1008: 154 a session). -> true when it moved
    COST.MOUNT_SETTLE = 0.25
    function Replan.SeenRide(v, spd)
      if not (v and spd and spd >= COST.MOUNT_MIN and math.abs(v - spd) <= COST.MOUNT_SETTLE) then return false end
      local m = min(COST.MOUNT_MAX, spd)
      if m <= (COST.mount or 0) then return false end
      COST.mount = m
      return true
    end

    -- Your class for the kill model: cls when given (new #51: Hubs.lua's reference warrior), else the plan's (#181), else yours.
    local function classOf(cls)
      if cls then return cls end
      local p = Replan.InPlan()
      if p then return p.class end
      local _, c = UnitClass("player")
      return DR.Plain(c)
    end
    function COST.Row(level, cls) return MODEL.Row(level, classOf(cls)) end

    -- Kill XP of a level `ml` mob at player level `pl` (solo, not rested).
    COST.MobXP = MODEL.MobXP

    -- The model alone: cycle seconds, p(death) and XP of one kill, solo, before anything measured.
    function COST.Raw(level, ml, elite, cls) return MODEL.Raw(level, ml, elite, classOf(cls)) end

    -- Your measured factor on the kill cycle (1 unmeasured) and its samples (new #110: `seen`, which COST.Stale leaves alone;
    -- a store without it counts its n).
    function COST.Fix()
      local st = type(DingRushLog) == "table" and DingRushLog.liveCost or nil
      local n = type(st) == "table" and (tonumber(st.seen) or tonumber(st.n)) or 0
      if n <= 0 then return 1, 0 end
      return MODEL.Shrink(n, st.m, COST.FIX_MIN, COST.FIX_LO, COST.FIX_HI), n
    end

    -- One kill of a level `ml` mob at your `level` in a party, as a kill loop prices it (Model.Loop, new #97) -> seconds,
    -- p(death), XP.
    function COST.Kill(level, ml, elite, party)
      return MODEL.Loop(level, ml, elite, classOf(nil), party, COST.KillF())
    end
    -- Your measured kill factor once it has FIX_MIN kills, else nil (the shared WALK prices your kill loops).
    function COST.KillF()
      local fix, n = COST.Fix()
      return n >= COST.FIX_MIN and fix or nil
    end

    -- new #94: your learned pull factor (1 with nothing measured) and the fights behind it.
    function COST.PullFactor()
      local st = type(DingRushLog) == "table" and DingRushLog.livePull or nil
      return MODEL.PullFactor(st), type(st) == "table" and tonumber(st.n) or 0
    end
    -- Your spec for the pull size: your talent tree (Train.Spec), nil when it is not known.
    local function specOf()
      local T = DR.Train
      local ok, s = pcall(function() return T and T.Spec and T.Spec() end)
      return ok and s or nil
    end
    -- What Model.Grind takes of you besides the mob (#95): your kill factor once it has FIX_MIN kills (else nil: WALK), your
    -- spec and your learned pull factor.
    function COST.GrindArgs()
      return COST.KillF(), specOf(), (COST.PullFactor())
    end
    -- One kill of a grind (Model.Grind): seconds, p(death), XP, the pull.
    function COST.Grind(level, ml, elite, party)
      return MODEL.Grind(level, ml, elite, classOf(nil), party, COST.GrindArgs())
    end
    -- new #94: a solo fight you ended with `kills` kills (the recorder's c0) feeds the learned pull factor (not in a party
    -- or an instance, not an elite target).
    function COST.NotePull(kills)
      kills = tonumber(kills)
      if not (kills and kills >= 1) or type(DingRushLog) ~= "table" then return false end
      if DR.Situation().party or (COST.tgt and COST.tgt.elite) then return false end
      if IsInInstance then
        local ok, inside = pcall(IsInInstance)
        if ok and DR.Plain(inside) then return false end
      end
      local st = DingRushLog.livePull
      if type(st) ~= "table" then
        st = { n = 0, m = 0 }
        DingRushLog.livePull = st
      end
      return MODEL.Learn(st, kills, MODEL.PullOf(classOf(nil), specOf()), MODEL.K.PULL_LEARN_MAX)
    end

    -- NpcDB's level range and rank of a mob: lo, hi, elite; nil when it has no level.
    function COST.Mob(id)
      local lo, hi = tonumber(qget("NpcDB", id, "minLevel")), tonumber(qget("NpcDB", id, "maxLevel"))
      lo, hi = lo or hi, hi or lo
      if not (hi and hi > 0) then return nil end
      local rank = tonumber(qget("NpcDB", id, "rank")) or 0
      return lo, hi, rank == 1 or rank == 2 or rank == 3
    end
    -- #678: one mob's p(death): with PD_RANGE the mean over its levels lo..hi (p is convex in level), else its middle's
    function COST.MobPD(level, lo, hi, e, cls)
      if not COST.PD_RANGE or hi - lo < 1 then
        local _, pd = MODEL.Raw(level, (lo + hi) / 2, e, cls)
        return pd
      end
      local s, n = 0, 0
      for ml = floor(lo), floor(hi) do
        local _, pd = MODEL.Raw(level, ml, e, cls)
        s, n = s + pd, n + 1
      end
      return s / n
    end
    -- #655: one kill's p(death) over these mobs, the router's and the premise world's: the mean of COST.MobPD per mob (p
    -- is convex in level: the mean level's understates it) x your spec's, in a party. Also the mobs, mean level, elite, top.
    -- #735: w ({[id] = kills}) weights the mean by the kills each id gives (the chosen camps' spawns); none: equal
    function COST.MobsPD(level, ids, party, w)
      local sum, n, wn, lv, elite, top, cls = 0, 0, 0, 0, false, nil, classOf(nil)
      for _, id in ipairs(ids) do
        local lo, hi, e = COST.Mob(id)
        local wt = w and (tonumber(w[id]) or 0) or 1
        if lo and wt > 0 then
          local pd = COST.MobPD(level, lo, hi, e, cls)
          sum, n, wn, lv, elite = sum + pd * wt, n + 1, wn + wt, lv + (lo + hi) / 2 * wt, elite or e
          if not top or hi > top then top = hi end
        end
      end
      if n == 0 then
        if w then return COST.MobsPD(level, ids, party) end -- (the camp holds none of them)
        return nil, 0
      end
      local _, pd = MODEL.Party(0, sum / wn * DR.SpecTraits.MyRiskMul(), 0, MODEL.PartyOf(party))
      return pd, n, lv / wn, elite, top
    end
    -- #735: adds a hunt's `all` kills to est.w ({[id] = kills}: the step's mobW, the premise world's weights), shared
    -- by the hunt's kills per id w (HUNT.Hunt's h.w), else equally over its ids
    function COST.AddKills(est, ids, w, all)
      local ws = 0
      for _, v in pairs(w or {}) do ws = ws + v end
      est.w = est.w or {}
      for _, id in ipairs(ids) do
        local v = ws > 0 and (tonumber(w[id]) or 0) * all / ws or (ws > 0 and 0 or all / #ids)
        if v > 0 then est.w[id] = (est.w[id] or 0) + v end
      end
    end

    -- new #110: your kill factor, learned per fight as tools/grind.py walk measures WALK: a cycle runs from one solo fight's
    -- end to the next one's; one mob's seconds are the pull rule backwards against Model.Raw of the fight's mean mob level.
    -- LOOP_GAP s out of combat, IDLE s with no record, INTERRUPT, a party, instance or elite fight break the chain.
    COST.INTERRUPT = { qa = true, qt = true, v = true, fs = true, fe = true, hs = true, dd = true, da = true,
      ["in"] = true, out = true }
    COST.cyc = { last = nil, lastRec = nil, mobs = {} }
    function COST.Break() COST.cyc.last = nil end
    -- DR:Rec's hook: every record the recorder writes (the INTERRUPT kinds break the chain; a quiet stretch does).
    function COST.OnRec(kind)
      local c, now = COST.cyc, GetTime()
      if c.lastRec and now - c.lastRec > COST.IDLE then c.last = nil end
      c.lastRec = now
      if COST.INTERRUPT[kind] then c.last = nil end
    end
    -- A kill of the fight going on: its mob's level (nil: not known) and rank.
    function COST.FightMob(ml, elite)
      local m = COST.cyc.mobs
      m[#m + 1] = { ml = tonumber(ml), elite = elite and true or false }
    end
    -- One fight ended (the recorder's c0): t0, t1 its GetTime() start and end, kills its kills. -> true when kept.
    function COST.NoteFight(t0, t1, kills)
      local c = COST.cyc
      local mobs = c.mobs
      c.mobs = {}
      local prev = c.last
      local inside = false
      if IsInInstance then
        local ok, v = pcall(IsInInstance)
        inside = ok and DR.Plain(v) and true or false
      end
      local elite, sum, nl = false, 0, 0
      for _, m in ipairs(mobs) do
        if m.elite then elite = true end
        if m.ml and m.ml > 0 then sum, nl = sum + m.ml, nl + 1 end
      end
      if not (DR.Situation().party or inside) and COST.NoteRisk then COST.NoteRisk(mobs) end -- (#295)
      if DR.Situation().party or inside or elite or type(DingRushLog) ~= "table" then
        c.last = nil
        return false
      end
      t0, t1, kills = tonumber(t0), tonumber(t1), tonumber(kills) or 0
      if not (t0 and t1) then c.last = nil return false end
      c.last = t1
      if not prev or kills < 1 or nl == 0 or t0 - prev > COST.LOOP_GAP then return false end
      local s = t1 - prev
      local loot, aoe = MODEL.K.LOOT, MODEL.K.PULL_AOE
      local one = max(loot, (s - loot * kills) / (1 + aoe * (kills - 1)) + loot)
      local level = DR.Nav.MyLevel()
      local model = COST.Raw(level, sum / nl, false)
      if not (model and model > 0) then return false end
      local st = DingRushLog.liveCost
      if type(st) ~= "table" or st.v ~= 2 then
        st = { v = 2, n = 0, m = 0, seen = 0 }
        DingRushLog.liveCost = st
      end
      st.n = min(COST.FIX_N, (tonumber(st.n) or 0) + 1)
      st.seen = min(COST.FIX_N, (tonumber(st.seen) or 0) + 1)
      -- (one fight moves the factor at most Model.FOLLOW.CLAMP times either way: a long fight is one sample, new #110)
      local cl = MODEL.FOLLOW and MODEL.FOLLOW.CLAMP or 4
      local r = max(1 / cl, min(cl, one / model))
      st.m = (tonumber(st.m) or 0) + (math.log(r) - (tonumber(st.m) or 0)) / st.n
      st.level = level
      return true
    end
    -- new #110: a liveCost store without v = 2 (per kill: its gaps held the pulls) is dropped once, at login.
    function COST.Migrate()
      local st = type(DingRushLog) == "table" and DingRushLog.liveCost or nil
      if type(st) == "table" and st.v ~= 2 then
        DingRushLog.liveCost = nil
        return true
      end
      return false
    end
    -- Your power changed (a level, new spells): what was measured counts less (n cut, seen kept: new #110).
    function COST.Stale()
      local st = type(DingRushLog) == "table" and DingRushLog.liveCost or nil
      if type(st) == "table" and (tonumber(st.n) or 0) > COST.FIX_KEEP then st.n = COST.FIX_KEEP end
    end

    -- Seconds a death costs (the planner's death_cost).
    function COST.DeathSec() return Router:Model("deathCost") end

    -- Deaths you had on quest q at this level within DEATH_SEC of each other, and the risk factor they give.
    function COST.Deaths(q, level)
      local e = L.deaths[q]
      if not (e and e.level == level) then return 0, 1 end
      return e.n, 2 ^ min(4, e.n)
    end

    -- #134: a leg into or out of a cave goes by its entrance (DR.Caves.TravelVia: inside at PATH_NEAR, no mount)
    function COST.Travel(a, b)
      if not (a and b) then return 0 end
      local C = DR.Caves
      if C and C.TravelVia then
        local ok, v = Replan.PCall(C.TravelVia, a, b, COST.OpenTravel, COST.PATH_NEAR / COST.RUN) -- (new #114)
        if ok and tonumber(v) then return v end
      end
      return COST.OpenTravel(a, b)
    end
    -- #181: inside a plan each leg is priced once (Replan.InPlan().legs, by the two positions)
    local openTravel
    function COST.OpenTravel(a, b)
      if not (a and b) then return 0 end
      local p = Replan.InPlan()
      if not p then return openTravel(a, b) end
      local G = DR.Geo
      -- (the greedy order on foot prices its legs with the travel network off: those are kept apart)
      local memo = DR.TravelNet and p.legs or p.foot
      local v = G.MemoGet(memo, a, b)
      if v then p.hits = p.hits + 1 return v end
      p.misses = p.misses + 1
      v = openTravel(a, b)
      G.MemoSet(memo, a, b, v)
      return v
    end
    -- the straight line x a path factor growing with the distance (PATH_NEAR in a camp to PATH_FAR from PATH_YD on) / RUN,
    -- or your mount's speed past MOUNT_YD once you were seen riding
    function openTravel(a, b)
      local net = DR.TravelNet -- #129: the travel network answers first when it knows the way
      if type(net) == "table" and type(net.Seconds) == "function" then
        local ok, v = Replan.PCall(net.Seconds, a, b) -- (new #114: no pcall where the plan's road walk may pause)
        v = ok and tonumber(v) or nil
        if v then return v end
      end
      local d = DR.Nav.PointDistance(a, b)
      if not d then return COST.FAR_SEC end
      local run = (COST.mount and d > COST.MOUNT_YD) and COST.mount or COST.RUN * (DR.SpeedMod and DR.SpeedMod.Own() or 1) -- (#611)
      return d * (COST.PATH_NEAR + (COST.PATH_FAR - COST.PATH_NEAR) * min(1, d / COST.PATH_YD)) / run
    end
    Replan.LiveTravel = COST.Travel

    local function known(q)
      local N = DR.Nav
      return N.TurnedIn(q) or N.InLog(q)
    end

    -- #659: a grey quest is worth its unlock: its chain (next in chain, else the quest it is a breadcrumb for; f: q's facts)
    -- reaches a quest of level lo or more, or of no level, within `links` links
    local function greyUnlock(q, lo, f, links)
      for _ = 1, links or K.GRAY_UNLOCK do
        local n = f and f.nxt or tonumber(qget("QuestDB", q, "nextQuestInChain")) or 0
        if n == 0 then n = f and f.crumb or tonumber(qget("QuestDB", q, "breadcrumbForQuestId")) or 0 end
        local ql = n ~= 0 and tonumber(qget("QuestDB", n, "questLevel"))
        if not ql then return false end
        if ql <= 0 or ql >= lo then return true end
        q, f = n, nil
      end
      return false
    end

    -- #582: a repeatable quest is taken once when the plan names it or a one-time quest of the index follows it
    local function repeatOnce(q)
      local Pl = DR.Plan
      local p = Pl and Pl.Get and Pl.Get()
      local qs = p and Pl.QuestStays and Pl.QuestStays(p)
      if qs and (qs.acc[q] or qs.any[q]) then return true end
      local idx = L.index
      if not idx then return false end
      if idx.repOnce == nil then
        local set = {} -- #1020: every quest's facts (~6 ms, 890 KB the first time): sliced, kept once whole
        for _, fq in ipairs(idx.list) do
          local g = Replan.LiveFacts(fq)
          if g and g.special % 2 == 0 then
            for _, x in pairs(g.pre1 or NO_LIST) do if type(x) == "number" then set[x] = true end end
            for _, x in pairs(g.preG or NO_LIST) do if type(x) == "number" then set[math.abs(x)] = true end end
          end
          pause()
        end
        idx.repOnce = set
      end
      return idx.repOnce[q] == true
    end

    -- #780: DingRush_Quests' gates, {{type, ref, value}, ...} per group, a group met by any row: true when all are
    -- met, false when one is not, "unknown" when one depends on what the game can't tell (an object or NPC used, a
    -- learned block); value 0 = not held / known / on
    local GATE = {
      item = function(r, v) local n = GetItemCount and GetItemCount(r) or 0 if v == 0 then return n == 0 end return n >= (v or 1) end,
      spell = function(r, v)
        local k = (IsPlayerSpell and IsPlayerSpell(r)) or (IsSpellKnown and IsSpellKnown(r)) or false
        if v == 0 then return not k end return k
      end,
      aura = function(r, v)
        local get = C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID
        if not get then return nil end
        local on = get(r) ~= nil
        if v == 0 then return not on end return on
      end,
      quest_done = function(r) return DR.Nav.TurnedIn(r) end,
      quest_not_done = function(r) return not (DR.Nav.TurnedIn(r) or DR.Nav.InLog(r)) end,
      level_min = function(_, v, level) return level >= (v or 0) end,
      level_max = function(_, v, level) return level <= (v or 99) end,
    }
    local function gateState(groups, level)
      local state = true
      for _, g in ipairs(groups) do
        local met, unknown = false, false
        for _, row in ipairs(type(g) == "table" and g or NO_LIST) do
          local fn = type(row) == "table" and GATE[row[1]]
          local ok, v = false, nil
          if fn then ok, v = pcall(fn, row[2], row[3], level) end
          if ok and v == true then met = true break end
          if not (ok and v == false) then unknown = true end
        end
        if not met then
          if not unknown then return false end
          state = "unknown"
        end
      end
      return state
    end
    Replan._.gateState = gateState

    -- Can quest q (not in the log) be taken? "now"; "later" plus {all, any} (the quests to turn in first); or nil and why.
    local NONE = {} -- #635: the empty list read in place of a nil one (no table a call)
    local function status(q, f, level, lift) -- lift (#580): as if the plan did not put it off (the zone pickups)
      local N = DR.Nav
      if N.TurnedIn(q) then return nil, "done" end
      local b = blocks()[q]
      if type(b) == "table" and not b.lifted then return nil, "blocked" end
      if L.userSkip and L.userSkip(q, level) then return nil, "skipped" end -- #112
      if not lift and N.IsDeferred and N:IsDeferred(q) then return nil, "deferred" end -- #129: put off, until it lifts
      if f.req > level or (f.maxLevel > 0 and level > f.maxLevel) then return nil, "level" end
      local ql = f.ql > 0 and f.ql or level
      if ql > level + K.RED + K.TALK_RED then return nil, "hard" end
      if ql < level - K.GRAY and not greyUnlock(q, level - K.GRAY, f) then return nil, "gray" end
      local hard = ql > level + K.RED -- too hard to fight for; a delivery is fine (judged with its objectives)
      if f.special % 2 == 1 and not repeatOnce(q) then return nil, "repeatable" end
      if f.parent ~= 0 and not N.InLog(f.parent) then return nil, "parent" end
      if f.nxt ~= 0 and known(f.nxt) then return nil, "chain" end
      if f.crumb ~= 0 and known(f.crumb) then return nil, "breadcrumb" end
      if f.offBy ~= 0 and N.InLog(f.offBy) then return nil, "disabled" end
      if f.untilQ ~= 0 and N.TurnedIn(f.untilQ) then return nil, "over" end
      if f.withQ ~= 0 and not known(f.withQ) then return nil, "not yet" end
      for _, x in pairs(f.excl or NONE) do
        if type(x) == "number" and known(x) then return nil, "exclusive" end
      end
      if L.hidden and L.hidden[q] then return nil, "hidden" end
      -- #119: dungeon and group quests are priced by preference (PEN.Of), raid and PvP stay out
      local tag = tagged(q)
      if tag == "raid" or (tag == "pvp" and DR.IgnoreBG()) then return nil, "group" end
      if pvpQuest(q, f) then return nil, "pvp" end -- #144: no Questie tags: its zone or its Marks say so
      f.tag = tag
      local needs
      for _, p in pairs(f.preG or NONE) do
        p = type(p) == "number" and math.abs(p)
        if p and not N.TurnedIn(p) then
          needs = needs or { all = {}, any = {} }
          needs.all[#needs.all + 1] = p
        end
      end
      if f.pre1 and next(f.pre1) ~= nil then
        local have = false
        for _, p in pairs(f.pre1) do
          if type(p) == "number" and N.TurnedIn(p) then have = true break end
        end
        if not have then
          needs = needs or { all = {}, any = {} }
          for _, p in pairs(f.pre1) do
            if type(p) == "number" then needs.any[#needs.any + 1] = p end
          end
        end
      end
      if needs then return "later", needs, hard end
      local gate = f.gates and gateState(f.gates, level)
      if gate == false then return nil, "gate" end
      if L.doable then
        local ok, v = pcall(L.doable, q)
        if ok and v == false then return nil, "questie" end
      elseif f.gated or gate == "unknown" or EVENT_SORT[f.sort] then
        return nil, "gated"
      end
      return "now", nil, hard
    end

    -- the locals the later parts use (each re-localizes them from Replan._)
    Replan._.COST, Replan._.status, Replan._.greyUnlock = COST, status, greyUnlock
  end
end
