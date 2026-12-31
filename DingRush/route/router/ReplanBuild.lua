-- Replan, part 9/13 (#153): Replan:LiveBuild, the plan for the situation as it is: the quests around you, the hub, the
-- quest log's holds (ReplanOrder.lua orders them into the route).
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Router = DR.Router
local Replan = DR.Replan
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
local tremove = table.remove
-- the earlier parts' locals (Router._, Replan._)
local RK = Router.K
local say, nav, xpFor = Router._.say, Router._.nav, Router._.xpFor
local QSTEP, travelSec, K, L, yTravel = Replan._.QSTEP, Replan._.travelSec, Replan._.K, Replan._.L, Replan._.yTravel
local questie, pause, NET, seaYd = Replan._.questie, Replan._.pause, Replan._.NET, Replan._.seaYd
local overSea, nearestOf, facts, zoneMapOf = Replan._.overSea, Replan._.nearestOf, Replan._.facts, Replan._.zoneMapOf
local unplaced, tagged, pvpQuest, PEN = Replan._.unplaced, Replan._.tagged, Replan._.pvpQuest, Replan._.PEN
local COST, status, GUARD, HUNT, CRAFT = Replan._.COST, Replan._.status, Replan._.GUARD, Replan._.HUNT, Replan._.CRAFT
local detail, buildIndex, logQuests = Replan._.detail, Replan._.buildIndex, Replan._.logQuests
local levelLam, clock = Replan._.levelLam, Router._.clock
local orderRoute = Replan._.orderRoute -- (route/router/ReplanOrder.lua: assemble's second half)
local nearGate = Replan._.nearGate -- (route/router/ReplanOrder.lua: the near list's gates, #491)
-- #123: the gate fails a level opens (GUARD.Gate's c.doAt)
local LEVEL_FAIL = { camp = true, hard = true, elite = true, risk = true }

-- new #212: a live line's XP an hour, in 0.5-3 x lam: its XP, then lam up to K.LINE_SEC. The line alone (LINE_SEC 0)
-- reads 3 x lam on a few hand-ins; Waste, Focus, the gates (Plan.XPRate "side") and dungeon picks use it.
function Replan.LineXPH(xp, sec, lam)
  local H = tonumber(K.LINE_SEC) or 0
  local xph = xp / max(60, sec) * 3600
  if H > 0 and sec < H then xph = (xp + lam * (H - sec)) / H * 3600 end
  return floor(max(lam * 1800, min(lam * 10800, xph)) + 0.5)
end
do
  do

    -- The plan for the situation as it is: a route table, or nil and why there is none.
    function Replan:LiveBuild(req)
      req.level = req.level or DR.Nav.MyLevel() -- #1442: the level this plan is made for (LiveDone)
      if not req.v6in and DR.Plan then return Replan:V6Build(req) end -- held to the plan's stay (V6, new #77)
      local TQ = Replan.Timed -- #328 (route/router/ReplanTimed.lua)
      L.stayWork, L.stayFold = 0, 0 -- new #115: written before Nodes:Place by the build that makes the plan
      local N = DR.Nav
      L.phase, L.frac = "Reading the quest database", 0
      local level = N.MyLevel()
      L.sit = DR.Situation() -- #119: what you are doing wins over the preferences
      L.side = (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A"
      -- #181: the faction, class and level of this plan, read once (#206: V6Build's plan and memo kept)
      local p0 = req.v6in and Replan.InPlan()
      if p0 then p0.level, p0.side = level, L.side else Replan.PlanBegin(level, L.side) end
      -- #114: the road graph and the travel network, when due, are made in the roads job driven in this plan's slices
      local TNr = DR.TravelNet
      if TNr and TNr.Ready then
        TNr.Ready(function() return L.budget - (clock() - L.sliceStart) end, function() pause(true) end)
      end
      L.QD = questie("QuestieDB")
      L.doable = (not req.noQuestie and L.QD and type(L.QD.IsDoable) == "function") and L.QD.IsDoable or nil
      local QC = questie("QuestieCorrections")
      L.hidden = QC and type(QC.hiddenQuests) == "table" and QC.hiddenQuests or nil
      local idx = L.index
      if not (idx and level >= idx.level and level <= idx.level + K.AHEAD) then
        idx = buildIndex(level)
        L.index, L.outlook = idx, nil
      end
      -- the index needs neither: at login the quest log and your position come a moment later
      local t0 = GetTime()
      while not (N.logReady and (Replan.PlanPos())) and GetTime() - t0 < K.WAIT_SEC do pause(true) end
      local m, px, py = Replan.PlanPos()
      if not (m and px and py) then return nil, "no position" end
      local here = req.from or { map = m, x = px, y = py } -- (#1501: from where the Hearthstone lands: V6.BackLine)
      -- #218: /dr goto's steps come first: the plan starts where they end, their time and XP count in it
      local ahead = DR.Goto and DR.Goto.Ahead and DR.Goto.Ahead(here) or nil
      if ahead and ahead.pos then here = ahead.pos end
      -- new #85: held to the plan's current stay (Replan:V6Build), the stage search orders the stay's open quests: no hub is
      -- chosen or held (Hubs and #121's alternative are the live router's alone). v6b: the plan, its stay and tunables, the
      -- reserves (quests of no stay ahead, open now) and D2's fold-ins (off-plan quests of the log).
      local v6b
      do
        local Pl6 = DR.Plan
        local p6 = req.v6in and Pl6 and not Pl6.rt.unheld and not Pl6.rt.away and Pl6.Get() or nil
        local stay6 = p6 and Pl6.Current(p6) or nil
        if stay6 then
          v6b = { Pl = Pl6, p = p6, stay = stay6, K = Pl6.K, res = {}, fold = {} }
          if Pl6.FarNow then v6b.far = Pl6.FarNow(p6, level) and true or nil end -- #396: pickups in this zone
          v6b.dacc = Replan.V6.DungeonAccepts(stay6) -- #656: taken by the stage alone (ACCEPT, the run does the rest)
        end
      end

      -- 1. what can be taken now (nearest giver first) and what opens later in a chain
      L.phase, L.frac = "Looking at the quests around you", 0.6
      local cands, later, byQuestie = {}, {}, 0
      for k, q in ipairs(idx.list) do
        if not N.InLog(q) and not (v6b and v6b.dacc and v6b.dacc[q]) then
          local f = facts(q)
          if f then
            local st, why, hard = status(q, f, level)
            if st == "now" then
              local g, d = nearestOf(f.sb, here)
              if g then cands[#cands + 1] = { q = q, f = f, g = g, d = d, hard = hard or nil } end
            elseif st == "later" then
              later[#later + 1] = { q = q, f = f, needs = why, hard = hard or nil }
            elseif why == "questie" then
              byQuestie = byQuestie + 1
            elseif v6b and why == "deferred" then
              Replan.V6.Reserve(v6b, q, f, level, here) -- new #85: a reserve when it is in no stay ahead and open
              Replan.V6.PathOffer(v6b, q, f, here) -- #362: offered where you stand, left out of the stay
              -- #396: a pickup in the zone you are in while the plan is far off (eight at most; #580: open now)
              if v6b.far and #(v6b.zoneGive or {}) < Replan.V6.K.ZONE_GIVE_MAX and Replan.ZoneMapOf
                  and Replan.ZoneMapOf(f) == here.map and Replan.V6.ZoneGive
                  and status(q, f, level, true) == "now" then
                local g = nearestOf(f.sb, here)
                if g and g.map == here.map then Replan.V6.ZoneGive(v6b, q, f, g) end
              end
            end
          end
        end
        L.frac = 0.6 + 0.2 * k / #idx.list
        pause()
      end
      table.sort(cands, function(a, b) if a.d ~= b.d then return a.d < b.d end return a.q < b.q end)
      local near, gated = {}, {}
      L.gated = gated
      L.gatedAt, L.groupSeen = {}, {} -- new #130: the level a gated quest opens at; the group quests priced (GroupMatters)
      L.waitAt = {} -- #232: the level a quest its guards or its level (red) keep out opens at (Plan.CatchCap)
      -- the nearest K.NEAR_MAX givers' quests (v6 holds those of other stays out: Router:Deferred)
      local pick = {}
      for k = 1, min(#cands, K.NEAR_MAX) do pick[#pick + 1] = cands[k] end
      for k = 1, #pick do
        local c = detail(pick[k], here, level)
        -- no turn-in on this continent, no XP, fighting well above your level or an object guarded by a mob you can't pass
        -- (#131): not for this plan
        if c.t and c.xp > 0 then
                    -- the guards (#131), honestly slow, a timer that runs out on the way (#328)
          local ok, why, gwhy, fail = nearGate(c, level)
          if ok then
            c.why = why or (c.retakeWait and format("taken again after it failed: its NPC is back in ~%d min",
              max(1, floor(c.retakeWait / 60 + 0.5)))) or nil -- new #61
            near[#near + 1] = c
          else
            gated[c.q] = gwhy -- #129: what the gates kept out, and why (L.gated)
            if LEVEL_FAIL[fail] then L.gatedAt[c.q] = c.doAt end -- #123: only a gate a level opens
            if fail and c.waitAt then L.waitAt[c.q] = c.waitAt end
          end
        end
        L.frac = 0.8 + 0.08 * k / #pick
        pause()
      end

      -- 2. the hub: the giver whose surroundings pay best per second, the walk there included
      L.phase = "Choosing where to quest"
      local PD = N.PointDistance
      local anchor, bestRate
      for _, a in ipairs(v6b and {} or near) do
        local value, sec = 0, yTravel(here, a.g)
        for _, c in ipairs(near) do
          local d = PD(a.g, c.g)
          if d and d <= K.HUB_YD then value, sec = value + c.val + 1, sec + c.sec end
        end
        local rate = value / max(1, sec)
        a.rate = rate
        if not overSea(here, a.g) and (not bestRate or rate > bestRate) then anchor, bestRate = a, rate end
        pause()
      end
      -- #129: a hub over the sea only when there is none on this side (a thin plan still goes on there)
      if not anchor and not v6b then
        for _, a in ipairs(near) do if not bestRate or a.rate > bestRate then anchor, bestRate = a, a.rate end end
      end
      if v6b then anchor = near[1] end -- (new #85: only a place: the stage search takes the stay's nearest givers)
      -- new #39 (Hubs.lua): the hub is the best block of play over a horizon longer than the plan's (its quests, follow-ups,
      -- the log's turn-ins there, the walk); the hub of the plans before stays while it is close
      local HB = DR.Hubs
      local ranked, heldHub
      local trans = { away = false, cheap = 0, left = 0 }
      -- the leave rule: a quest where you stand is done first when it pays Hubs.K.CHEAP of the hub block's rate
      local function cheap(c, anchor)
        return DR.Hubs.Cheap(c, anchor, levelLam(level))
      end
      if HB and anchor and #near > 1 and not v6b then
        local envH = { here = here, level = level, later = later, PD = PD, travel = travelSec, pause = pause,
          facts = facts, nearestOf = nearestOf, logQuests = logQuests, lam = levelLam(level), hubYd = K.HUB_YD,
          faction = L.side == "H" and "Horde" or "Alliance" }
        ranked = HB.Score(near, envH)
        local best
        for _, a in ipairs(ranked) do if not overSea(here, a.g) then best = a break end end
        best = best or ranked[1]
        heldHub = HB.Held(L, ranked, best, { level = level, PD = PD, hubYd = K.HUB_YD, here = here })
        anchor = heldHub or best
        bestRate = anchor.rate
      end
      -- #121: the hub you chose with the alternative stays the main one (ALT_HOLD s, this level, until you are there); the
      -- quests at your feet stay out as they were in the alternative
      local pref, noHome = L.prefer, false
      if v6b then pref = nil end
      if pref and (GetTime() - (pref.t or 0) > K.ALT_HOLD or pref.level ~= level) then pref = nil end
      if pref then
        local dh = PD(here, pref)
        if dh and dh <= K.HUB_YD then pref = nil end
      end
      if pref and anchor then
        local pa
        for _, a in ipairs(near) do
          local d = PD(pref, a.g)
          if d and d <= K.HUB_YD and (not pa or a.rate > pa.rate) then pa = a end
        end
        if pa then anchor, bestRate, noHome = pa, pa.rate, pref.noHome and true or false else pref = nil end
      end
      L.prefer = pref
      if HB and ranked then
        HB.Hold(L, anchor, level, heldHub ~= nil and anchor == heldHub, here, PD)
        trans.away = not DR.Plan.rt.away and HB.Away(here, anchor, PD, K.REACH_YD) -- (#1393: off the stay your log goes too)
      end
      local have, cap = N.LogCount()
      -- #144: the log keeps DR.LogFree() slots free: a breadcrumb or the next step of a chain always fits
      local keepFree = DR.LogFree and DR.LogFree() or 2
      local free = (have and cap) and max(0, cap - have - keepFree) or K.MAX_NEW
      L.logHave, L.logCap, L.keepFree = have, cap, keepFree
      local logged, nLog
      -- one plan around `anchor` (nil: the quest log alone); noHome: without the givers at your feet; alt: the alternative
      local function assemble(anchor, bestRate, noHome, alt)
      local chosen, inPlan, hop = {}, {}, {}
      local function byRate(a, b)
        local ar, br = a.val / max(1, a.sec), b.val / max(1, b.sec)
        if ar ~= br then return ar > br end
        return a.q < b.q
      end
      -- #119: a quest the preferences price up must still pay at least SIDE_RATE of what the unpriced quests around pay per
      -- second, its price included; with nothing unpriced around it is planned all the same: a price, not a ban.
      local plainXP, plainSec = 0, 0
      for _, c in ipairs(near) do
        if not (c.pen and c.pen > 0) then plainXP, plainSec = plainXP + c.val, plainSec + c.sec end
      end
      local plainRate = plainSec > 0 and plainXP / plainSec or nil
      local function pays(c)
        return not (c.pen and c.pen > 0 and plainRate and c.val / max(1, c.sec) < K.SIDE_RATE * plainRate)
      end
      local function take(set, cap0)
        for _, c in ipairs(set) do
          if #chosen >= min(K.MAX_NEW, cap0 or free) then break end
          if not inPlan[c.q] and pays(c) then
            chosen[#chosen + 1] = c
            inPlan[c.q] = true
          end
        end
      end
      if v6b and not alt then
        -- new #85: the stay's quests open now, nearest giver first, as many as the log takes (the stage search orders them).
        -- new #115: a stay's planned accept may take the slots kept free (a full log says which quest to drop: route.makeRoom)
        take(near, (have and cap) and max(0, cap - have) or free)
      elseif anchor then
        -- where you are first: the givers within HUB_YD of you, and of each other from there on (the first often opens the rest)
        local home, pts, grew = {}, { here }, not noHome
        for _, c in ipairs(near) do c.home = nil end
        while grew do
          grew = false
          for _, c in ipairs(near) do
            if not c.home then
              for _, p in ipairs(pts) do
                local d = PD(p, c.g)
                if d and d <= K.HUB_YD then
                  c.home, grew = true, true
                  pts[#pts + 1] = c.g
                  home[#home + 1] = c
                  break
                end
              end
            end
          end
          pause()
        end
        table.sort(home, byRate)
        -- new #39: leaving for a hub elsewhere: a quest at your feet goes first when it is cheap, else it waits
        if trans.away and not alt and anchor.block then
          local keep = {}
          for _, c in ipairs(home) do
            if cheap(c, anchor) then
              keep[#keep + 1] = c
              trans.cheap = trans.cheap + 1
            else
              trans.left = trans.left + 1
            end
          end
          home = keep
        end
        take(home)
        -- then the hub: its own quests, and what pays well enough around it
        local hub, around = {}, {}
        for _, c in ipairs(near) do
          local d = PD(anchor.g, c.g)
          if d and d <= K.HUB_YD then
            hub[#hub + 1] = c
          elseif d and d <= K.REACH_YD and c.val / max(1, c.sec + yTravel(anchor.g, c.g)) >= K.SIDE_RATE * bestRate then
            around[#around + 1] = c
          end
        end
        table.sort(hub, byRate)
        table.sort(around, byRate)
        take(hub)
        take(around)
        -- #129: a thin plan goes on to the next places (the giver whose surroundings pay best from the last place, the walk
        -- included) until it covers K.PLAN_SEC or the log is full; `hop` marks those.
        local at, total = anchor.g, 0
        for _, c in ipairs(chosen) do total = total + c.sec end
        -- (an alternative leaves the quests at your feet out here too: it is the other way to go)
        local function open(c)
          if inPlan[c.q] then return false end
          if not noHome then return true end
          local dh = PD(here, c.g)
          return not (dh and dh <= K.HUB_YD)
        end
        for _ = 1, K.HOPS do
          if total >= K.PLAN_SEC or #chosen >= min(K.MAX_NEW, free) then break end
          local nxt, nrate
          for _, a in ipairs(near) do
            local da = open(a) and pays(a) and (PD(at, a.g) or -1) or nil
            -- #129: past K.HOP_YD or over the sea when the travel network times it within NET.HOP_SEC
            if da and (da < 0 or da > K.HOP_YD) then
              local T = DR.TravelNet
              local s = T and T.Seconds and T.Seconds(at, a.g)
              if not (s and s <= NET.HOP_SEC) then da = nil end
            end
            if da then
              local value, sec = 0, yTravel(at, a.g)
              for _, c in ipairs(near) do
                local d = open(c) and PD(a.g, c.g) or nil
                if d and d <= K.HUB_YD then value, sec = value + c.val + 1, sec + c.sec end
              end
              local rate = value / max(1, sec)
              if not nrate or rate > nrate then nxt, nrate = a, rate end
            end
          end
          pause()
          if not nxt then break end
          local more = {}
          for _, c in ipairs(near) do
            local d = open(c) and PD(nxt.g, c.g) or nil
            if d and d <= K.HUB_YD then more[#more + 1] = c end
          end
          table.sort(more, byRate)
          local n0 = #chosen
          take(more)
          if #chosen == n0 then break end
          total = total + yTravel(at, nxt.g)
          for k = n0 + 1, #chosen do
            total = total + chosen[k].sec
            hop[chosen[k].q] = true
          end
          at = nxt.g
        end
      end

      -- 3. what is in the log already (objectives and turn-ins you can get to, nearest first). One whose objective is over
      -- the sea and its turn-in here keeps its place by the turn-in and waits for a plan that goes there.
      if not logged then
      L.phase, L.frac = "Adding your quest log", 0.9
      logged, L.held, L.logRank, L.sideCrafts, L.lowWhy, L.dungeonOf = {}, nil, {}, {}, nil, nil
      L.later, L.profWhy, L.hereKept = nil, nil, nil -- -- DR.DoAt; the profession holds' whys (#131); #396
      local picked = type(DingRushLog) == "table" and type(DingRushLog.livePicked) == "table"
        and DingRushLog.livePicked or {}
      for _, q in ipairs(logQuests()) do
        local f = facts(q)
        if f and not (L.hidden and L.hidden[q]) and not N.TurnedIn(q) then
          local c = detail({ q = q, f = f, inLog = true, done = N.ObjectivesDone(q) or nil }, here, level)
          local p = c.spot or c.t
          local d = p and PD(here, p)
          if p and not d then
            local dt = c.t and PD(here, c.t)
            if dt and p == c.spot then d, c.sea = dt, true else d = seaYd(here, p) end
          end
          -- #131: a logged quest whose objects are guarded by a mob you can't pass waits in the log, out of this plan; a red one
          -- you took yourself stays, with its why. #129: so does one you died on COST.DEATH_N times at this level (L.held).
          local okG, whyG, failG = GUARD.Gate(c, level)
          if not okG and (failG == "guard" or failG == "deaths" or failG == "craft") then
            d = nil
            L.held = L.held or {}
            L.held[q] = failG
          elseif not okG and (failG == "camp" or failG == "hard" or failG == "elite" or failG == "risk")
            and (failG == "camp" or not (N.RecentProgress and N:RecentProgress(q, 120))) then -- (a camp does not lift for a kill)
            -- new #115: one of your log above you (its place or its mobs) waits, "do at N", never a drop candidate ("camp" for a
            -- camp at a giver or finisher, "level" for its mobs). A kill in the last 120 s lifts the hold: you are already at it.
            d = nil
            L.held = L.held or {}
            L.held[q] = failG == "camp" and "camp" or "level"
            L.later = L.later or {}
            local e = L.later[q] or {} -- (merged by key: this sets doAt and map, and why only when empty)
            L.later[q] = e
            e.doAt, e.map = c.doAt, c.t and c.t.map or nil
            if not e.why or e.why == "" then
              e.why = c.placeWhy or format("its mobs are above you: back at %s", tostring(c.doAt or "?"))
            end
          end
          -- #144: a battleground quest is never a questing step; one picked up for later waits for its level unless you work on
          -- it. #168: a dungeon quest whose objectives are inside waits for its run while you are outside (Questie may name no
          -- zone for its dungeon: inside any instance it can't be told apart, so it stays).
          local held
          local sit = L.sit or DR.Situation()
          local dungeon, dun, inside = PEN.DungeonOf(f, tagged(q), sit)
          -- new #115: its objectives have no place and you are not in its zone: it waits ("place"), after the holds above. A
          -- guessed place (its turn-in) would send you across the map to an NPC that cannot help.
          local noPlace = unplaced(c) and not dungeon and zoneMapOf(f) ~= here.map and not (L.held and L.held[q])
          -- new #131: a profession quest waits until its crafts can be made from the bags or a friendly vendor sells what is
          -- missing; gathering ones are never held. Checked before the stay hold (no fold-in while it waits).
          local profWhy
          if not c.done and DR.ProfGate then
            local holdP, whyP = DR.ProfGate.Hold(q, f, PEN.Prof(f))
            if holdP then profWhy = whyP or "it waits until you have the mats" end
            if noPlace and not profWhy then profWhy = DR.ProfGate.NoCraft(q) end
            profWhy = profWhy or DR.GoodsGate.Why(q) -- #1481: a delivery without its goods waits the same way
          end
          if pvpQuest(q, f) then
            held = "pvp"
          elseif dungeon and not c.done and not inside and not (dun == nil and sit.instance) then
            held = "dungeon"
          elseif noPlace and not profWhy then
            held = "place"
          elseif profWhy then
            held = "prof"
            L.profWhy = L.profWhy or {}
            L.profWhy[q] = profWhy
          elseif N.IsDeferred and N:IsDeferred(q)
            and (DR.AdviceBlocked and DR.AdviceBlocked("step:q:" .. tostring(q)) or Replan.ContestDeferred(q)
              or not (N.RecentProgress and N:RecentProgress(q, 120))) then
            -- (new #131: the X is a refusal, not a deferral: a skill-up counted as progress does not lift it; new #130: nor do
            -- kills at a contested camp put back for its minutes)
            held = "deferred" -- #129: the leave rule, two deaths or /dr leave put it off
          elseif tonumber(picked[q]) and level < picked[q] and not (N.RecentProgress and N:RecentProgress(q, 600)) then
            held = "later"
          end
          -- new #45: honestly slow and not paying its time: it waits in the log
          if not held and d then
            local slow, whySlow = HUNT.Slow(c, level)
            if slow then
              held = "slow"
              L.lowWhy = L.lowWhy or {}
              L.lowWhy[q] = whySlow
            end
          end
          -- #160: one far below your level that doesn't pay its time is left out (a craft quest is offered as a side task:
          -- Replan.SideCrafts)
          if not held and d and not (N.RecentProgress and N:RecentProgress(q, 120)) then
            local low, whyLow = CRAFT.Low(c, level)
            if low then
              held = "low"
              c.lowWhy = whyLow
              if c.crafts then
                local list = {}
                for _, cr in ipairs(c.crafts) do list[#list + 1] = CRAFT.Step(cr) end
                L.sideCrafts[#L.sideCrafts + 1] = { q = q, name = f.name, level = f.ql > 0 and f.ql or nil, why = whyLow,
                  crafts = list }
              end
            end
          end
          -- new #39: leaving for a hub elsewhere: a quest of the log away from the hub (past REACH_YD of it) is done first when
          -- it is within REACH_YD of you and cheap, else it waits in the log
          if not held and d and trans.away and not alt and anchor and anchor.block then
            local pa = (not c.done and c.spot) or c.t
            local da, dt = pa and PD(anchor.g, pa), c.t and PD(anchor.g, c.t)
            if not (da and da <= K.REACH_YD) and not (dt and dt <= K.REACH_YD) then
              local dh = pa and PD(here, pa)
              if dh and dh <= K.REACH_YD and cheap(c, anchor) then
                trans.cheap = trans.cheap + 1
              else
                held, trans.left = "left", trans.left + 1
              end
            end
          end
          -- new #85 (D2): an off-plan quest of your log (held: in no stay ahead) may be folded in where it pays
          if held == "deferred" and d and v6b and not v6b.Pl.StayFor(v6b.p, q, "any") and not unplaced(c) then
            c.d = d
            c.fromHold = not (nav() and type(nav().defer) == "table" and nav().defer[q])
              and not (DR.AdviceBlocked and DR.AdviceBlocked("step:q:" .. tostring(q))) -- the X takes it out for good
            v6b.fold[#v6b.fold + 1] = c
          end
          if held then
            d = nil
            L.held = L.held or {}
            L.held[q] = held
            if held == "low" then L.lowWhy = L.lowWhy or {}; L.lowWhy[q] = c.lowWhy end
            if held == "slow" then L.held[q] = "slow: " .. tostring(L.lowWhy and L.lowWhy[q]) end
            if held == "dungeon" then L.dungeonOf = L.dungeonOf or {}; L.dungeonOf[q] = dun or false end
            if held == "place" then -- new #115: said once, in the chat (the "held out" line is /dr live's)
              L.placeSaid = L.placeSaid or {}
              if not L.placeSaid[q] then
                L.placeSaid[q] = true
                local zm = zoneMapOf(f)
                say(format("%s: its place is not known, so it waits until you are in %s",
                  tostring(f.name), zm and DR.ZoneName(zm) or "its zone"))
              end
            end
          elseif picked[q] and level >= (tonumber(picked[q]) or 0) then
            picked[q] = nil
          end
          c.why = whyG
          if d then
            c.d = d
            logged[#logged + 1] = c
          end
          -- #144: every quest in the log by what it pays per second from here (the drop advice reads it); #168: one for a
          -- dungeon your settings leave out pays nothing here
          local off = held == "dungeon" and not DR.DungeonWanted(dun and dun.key)
          L.logRank[#L.logRank + 1] = { q = q, name = f.name,
            rate = (held == "pvp" or off) and 0 or (c.val or 0) / max(1, c.sec or 1),
            held = held or (L.held and L.held[q]) or nil, d = d, done = c.done, later = picked[q],
            dungeon = held == "dungeon" and (dun and dun.name or "a dungeon") or nil, dungeonOff = off or nil }
        end
        pause()
      end
      table.sort(logged, function(a, b) if a.d ~= b.d then return a.d < b.d end return a.q < b.q end)
      nLog = min(#logged, K.MAX_LOG)
      if anchor and not overSea(here, anchor.g) then
        local keep, wait = {}, {}
        for k = 1, nLog do
          local c = logged[k]
          if c.sea then wait[#wait + 1] = c else keep[#keep + 1] = c end
        end
        if #keep > 0 and #wait > 0 then
          for k = nLog + 1, #logged do wait[#wait + 1] = logged[k] end
          nLog = #keep
          for _, c in ipairs(wait) do keep[#keep + 1] = c end
          logged = keep
        end
      end
      end
      for k = 1, nLog do inPlan[logged[k].q] = true end

      -- 4. the chain: quests that open once a planned quest is turned in, around the same hub. #326: or at any distance
      -- when the giver stands at the hand-in of a planned quest it needs
      local ref = anchor and anchor.g or here
      local tinAt = {}
      for k = 1, nLog do if logged[k].t then tinAt[logged[k].q] = logged[k].t end end
      for _, c in ipairs(chosen) do if c.t then tinAt[c.q] = c.t end end
      local function atHandin(c)
        for _, key in ipairs({ "all", "any" }) do
          for _, p in ipairs(c.needs[key]) do
            if tinAt[p] then
              local g2, d2 = nearestOf(c.f.sb, tinAt[p], type(c.f.sb) == "table" and c.f.sb[3] and { p } or nil)
              if g2 and d2 <= K.PICK_YD then return g2 end
            end
          end
        end
        return nil
      end
      for _ = 1, K.CHAIN_PASSES do
        local added = false
        for _, c in ipairs(later) do
          if not inPlan[c.q] and #chosen < min(K.MAX_NEW + 4, free) then
            local ok = true
            for _, p in ipairs(c.needs.all) do if not inPlan[p] then ok = false break end end
            if ok and #c.needs.any > 0 then
              ok = false
              for _, p in ipairs(c.needs.any) do if inPlan[p] then ok = true break end end
            end
            if ok then
              local need, at = nil, nil
              if type(c.f.sb) == "table" and c.f.sb[3] then
                need = {}
                for _, p in ipairs(c.needs.all) do need[#need + 1] = p; at = at or tinAt[p] end
                for _, p in ipairs(c.needs.any) do need[#need + 1] = p; at = at or tinAt[p] end
              end
              local g, d = nearestOf(c.f.sb, ref, need)
              if g and g.item and at then g, d = nearestOf(c.f.sb, at, need) end -- at the turn-in that gives it
              local dh = g and ref ~= here and PD(here, g) or nil
              if g and not (d <= K.REACH_YD or (dh and dh <= K.REACH_YD)) then
                local g2 = atHandin(c)
                if g2 then g, d = g2, PD(ref, g2) or d else g = nil end
              end
              if g then
                c.g, c.d = g, d
                detail(c, here, level)
                local okG, whyG = GUARD.Gate(c, level)
                if c.t and c.xp > 0 and okG and pays(c) then
                  c.why = whyG
                  chosen[#chosen + 1] = c
                  inPlan[c.q] = true
                  tinAt[c.q] = c.t
                  added = true
                end
              end
              pause()
            end
          end
        end
        if not added then break end
      end
      -- new #115: a truly full log cannot take the stay's next accept: route.makeRoom = {q, name, why} says which quest to
      -- drop (the one that pays least)
      if v6b then L.makeRoom = nil end
      if v6b and have and cap and have >= cap and #near > 0 then
        local worst
        for _, e in ipairs(L.logRank or NO_LIST) do
          -- the drop advice's filter (route.abandon): never a quest the plan keeps
          local drop = e.held ~= "pvp" and not (  -- #279: a battleground quest is never the one to drop
            e.done or e.later or e.held == "deferred" or e.held == "left" or e.held == "prof" -- new #131: waits for its mats, never dropped
            or (inPlan[e.q] and not e.held) or (e.held == "dungeon" and not e.dungeonOff))
          if drop and (not worst or e.rate < worst.rate) then worst = e end
        end
        if worst then
          L.makeRoom = { q = worst.q, name = worst.name or N.QuestName(worst.q), why = "the log is full: it pays least" }
        end
      end
      if #chosen == 0 and (nLog == 0 or alt) then
        L.stayWork, L.stayFold = 0, 0
        return nil, (byQuestie > 0 and #cands == 0) and "questie" or "nothing"
      end

      return orderRoute(self, req, N, PD, TQ, alt, anchor, cands, cap, chosen, free, gated, have, here, hop, inPlan,
        keepFree, level, logged, m, nLog, near, noHome, ref, v6b)
      end

      local route, mainIn, mainHop = assemble(anchor, bestRate, noHome)
      if not route then return nil, mainIn end
      -- new #39: the hub decision in words (/dr why), when the plan leaves for a hub elsewhere
      if HB and trans.away and anchor then
        route.live.transition = HB.Text(here, anchor, ranked, trans.cheap, trans.left, PD)
      end
      -- #129: the time to the next level on this plan (what plans are compared on)
      route.live.tLevel = Replan.LevelSec and Replan.LevelSec(route, route.steps, here, level) or nil
      local aSec = ahead and ahead.sec or 0
      if ahead then -- (#218)
        local lv = route.live
        lv.sec, lv.xp = lv.sec + floor(aSec + 0.5), lv.xp + floor(ahead.xp + 0.5)
        route.predictedXPH = Replan.LineXPH(lv.xp, lv.sec, levelLam(level))
        if lv.tLevel then lv.tLevel = lv.tLevel + aSec end
        lv.lpGoto = { n = ahead.n, sec = floor(aSec + 0.5), xp = floor(ahead.xp + 0.5) }
      end
      -- #121: the alternative: the best of the other hubs (ALT_MIN_YD or more from the main one, this continent, its quest
      -- not in the main plan), planned without the quests at your feet; kept when another zone or ALT_DIFF of its quests own.
      if anchor and level < 60 and not v6b then
        local second
        for _, a in ipairs(near) do
          -- (#129: the places the main plan goes on to afterwards may be where the alternative starts)
          if a ~= anchor and (not mainIn[a.q] or mainHop[a.q]) and (not second or a.rate > second.rate) then
            local d = PD(anchor.g, a.g)
            if d and d >= K.ALT_MIN_YD then second = a end
          end
        end
        pause()
        if second then
          L.phase = "Looking at another way"
          local ar, altIn = assemble(second, second.rate, true, true)
          if ar then
            local own, all = 0, 0
            for q in pairs(altIn) do
              all = all + 1
              if not mainIn[q] or mainHop[q] then own = own + 1 end
            end
            if ar.live.hub ~= route.live.hub or own >= K.ALT_DIFF * all then
              ar.live.tLevel = Replan.LevelSec and Replan.LevelSec(ar, ar.steps, here, level) or nil
              if ar.live.tLevel then ar.live.tLevel = ar.live.tLevel + aSec end
              route._alt = ar
            end
          end
        end
      end
      L.frac = 1
      return route
    end

  end
end
