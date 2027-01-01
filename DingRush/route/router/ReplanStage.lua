-- Replan, part 11/13 (#153): the hold's reserves, V6.Stage, the order of a plan, Replan:V6Build.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Router = DR.Router
local Replan = DR.Replan
local floor, max = math.floor, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
-- #153: the earlier parts' locals (Router._, Replan._)
local RK, xpFor = Router.K, Router._.xpFor
local SC = Replan.SCORE
local travelSec, K, L, yTravel = Replan._.travelSec, Replan._.K, Replan._.L, Replan._.yTravel
local deepHooks, pause, nearest, nearestOf = Replan._.deepHooks, Replan._.pause, Replan._.nearest, Replan._.nearestOf
local facts, status, GUARD, HUNT = Replan._.facts, Replan._.status, Replan._.GUARD, Replan._.HUNT
local detail, logQuests, V6, mapName = Replan._.detail, Replan._.logQuests, Replan._.V6, Replan._.mapName
local grindStep, v6Route = Replan._.grindStep, Replan._.v6Route
do
  do
    -- #362: a quest the stay hold put off, offered where you stand (#662: giver within PATH_REACH_YD; PathTake keeps it
    -- when on the way). Not a refusal and not a level or death deferral (no v6 flag). PathTake prices it on the line.
    function V6.PathOffer(v6b, q, f, here)
      local R = DR.Router
      local h = R and R.Deferred and R:Deferred(q)
      if not (h and h.v6 and not h.blocked) then return end
      local g, d = nearestOf(f.sb, here)
      if not (g and d and d <= V6.K.PATH_REACH_YD) then return end
      local list = v6b.path
      if not list then list = {}; v6b.path = list end
      list[#list + 1] = { q = q, f = f, g = g, d = d }
    end

    -- #362: take a path offer the line makes cheap. A delivery (no objectives) whose hand-in is on the line, or a
    -- quest on a mob the line already kills: optional, so the search keeps it only when the extra time pays.
    -- The mobs' seconds already on the line come off its work (and the same share of its kill XP and risk).
    function V6.PathTake(v6b, a, v6s, items, near, onMob, addOpt, optional)
      local path = v6b.path
      if not (path and #path > 0) then return end
      table.sort(path, function(x, y)
        if x.d ~= y.d then return x.d < y.d end
        return x.q < y.q
      end)
      local room, nPath = a.free or 0, 0
      if L.logHave and L.logCap then room = max(room, L.logCap - L.logHave - #a.chosen) end
      local Pl, level = v6b.Pl, a.level
      local function huntMobs(c)
        local m
        for _, part in ipairs(c.hunt or NO_LIST) do
          for _, id in ipairs(type(part.ids) == "table" and part.ids or NO_LIST) do m = m or {}; m[id] = true end
        end
        return m
      end
      local function marginal(c)
        local mine = HUNT.ByMob(c.hunt, c.huntShare or 1)
        if not mine then c.work, c.kxp, c.risk = 0, 0, 0 return end
        local extra, total = 0, 0
        for npc, e in pairs(mine) do
          local sec = tonumber(e.sec) or 0
          total = total + sec
          local have = 0
          for _, it in ipairs(items) do
            local o = (not it.opt) and it.rank == 2 and type(it.byMob) == "table" and it.byMob[npc]
            if o then have = have + (tonumber(o.sec) or 0) end
          end
          if sec > have then extra = extra + sec - have end
        end
        local frac = total > 0 and extra / total or 0
        c.work, c.kxp, c.risk = extra, (c.kxp or 0) * frac, (c.risk or 0) * frac
      end
      for _, c0 in ipairs(path) do
        if nPath >= K.PICK_MAX or room - nPath <= 0 then break end
        if not a.inPlan[c0.q] and V6.OnWay(c0.g, a.here, items, near) then
          Pl.rt.unheld = true
          local st2 = status(c0.q, c0.f, level)
          Pl.rt.unheld = nil
          if st2 == "now" then
            local c = { q = c0.q, f = c0.f, g = c0.g, d = c0.d }
            detail(c, a.here, level)
            local okG = c.t and (c.xp or 0) > 0 and GUARD.Gate(c, level)
            local why
            if okG and not c.explore and (c.craftKinds or 0) == 0 and (c.objKinds or 0) == 0 then
              local hunts = c.hunt and #c.hunt > 0
              if not hunts and (c.kinds or 0) == 0 and near(c.t) then
                why = "on the path: its hand-in is on the way"
              elseif hunts then
                local shared = 0 -- one mob the line kills is enough: marginal prices the rest, the search decides
                for npc in pairs(huntMobs(c) or NO_LIST) do if onMob[npc] then shared = shared + 1 end end
                if shared > 0 then
                  marginal(c)
                  why = shared == 1 and "on the path: its mob is already being killed"
                    or "on the path: its mobs are already being killed"
                end
              end
            end
            if why then
              c.why = why
              local n0 = #items
              addOpt(c)
              optional(n0)
              for k = n0 + 1, #items do if items[k].s then items[k].s.fold = true end end
              a.inPlan[c.q] = true
              v6s.fold = v6s.fold or {}
              v6s.fold[#v6s.fold + 1] = c.q
              nPath = nPath + 1
            end
          end
          pause()
        end
      end
    end

    -- A quest the hold put off (LiveBuild's candidates): a reserve when it is in no stay of the plan from the current one
    -- on (Plan.StayFor) and open with the hold off, its giver within REACH_YD (v6b.res; the search takes them at D1)
    function V6.Reserve(v6b, q, f, level, here)
      local Pl = v6b.Pl
      if not v6b.K.reserves or Pl.StayFor(v6b.p, q, "any") then return end
      Pl.rt.unheld = true
      local st2, _, hard2 = status(q, f, level)
      Pl.rt.unheld = nil
      if st2 ~= "now" then return end
      local g, d = nearestOf(f.sb, here)
      if g and d <= K.REACH_YD then v6b.res[#v6b.res + 1] = { q = q, f = f, g = g, d = d, hard = hard2 or nil } end
    end

    -- The stage (docs/DESIGN-V6.md 5.4) of a plan held to the current stay (LiveBuild step 5; a = assemble's plan). exit: the
    -- medoid giver of the stay's quests the log had no room for, else the next stay's place. tail: Plan.TailAt at the stay's end
    -- level plus the line's XP. Held hand-ins (it.later), the drift rung, optional items (catch-up, reserves, folds, the next stay's accepts). -> v6s, the items
    function V6.Stage(v6b, a)
      local Pl6, p6, stay6, K6 = v6b.Pl, v6b.p, v6b.stay, v6b.K
      local N, PD, level = DR.Nav, DR.Nav.PointDistance, a.level
      local items = {}
      for k, it in ipairs(a.items) do items[k] = it end
      local cur6 = p6.cur
      local v6s = { cur = cur6, lv0 = Pl6.LevelNow(), quests = a.quests, inPlan = a.inPlan }
      local rest, restXP = {}, 0
      for _, c in ipairs(a.near) do
        if not a.inPlan[c.q] then rest[#rest + 1] = c; restXP = restXP + (c.val or 0) end
      end
      if #rest > 0 then
        local bestS
        for _, x in ipairs(rest) do
          local sum = 0
          for _, y in ipairs(rest) do sum = sum + (PD(x.g, y.g) or 5000) end
          if not bestS or sum < bestS then v6s.exitTo, bestS = x.g, sum end
        end
        v6s.exitWhat = "the rest of the stay"
      else
        v6s.exitTo, v6s.exitWhat = V6.NextPlace(p6), "the next stay"
      end
      local held0 = 0
      for _, q in ipairs(logQuests()) do
        if K6.holdLater and not a.inPlan[q] and N.ObjectivesDone(q) and not N.TurnedIn(q) and Pl6.LaterHandin(p6, q) then
          held0 = held0 + (N:QuestValueXP(q) or 0)
        end
      end
      local scopeXP = 0
      for k = 1, a.nLog do scopeXP = scopeXP + (a.logged[k].val or 0) end
      for _, c in ipairs(a.chosen) do scopeXP = scopeXP + (c.val or 0) end
      local lvC = Pl6.LevelAfter(v6s.lv0, held0 + restXP)
      local lvG
      for _, g in ipairs(stay6.grinds or NO_LIST) do
        local tg = Pl6.Target(g)
        if tg > v6s.lv0 + 1e-6 and (not lvG or tg > lvG) then lvG = tg end
      end
      local leaveLv = tonumber(stay6.leave) or 60
      local lvEnd = Pl6.LevelAfter(lvC, scopeXP)
      v6s.short = (#rest == 0 and not (lvG and lvG >= leaveLv - K6.shortLv) and lvEnd < leaveLv - K6.shortLv) or nil
      v6s.rung, v6s.drift = Pl6.Rung(p6, v6s.short)
      local cls6 = (L.plan and L.plan.class) or "WARRIOR"
      v6s.tail = function(g)
        local lvE = Pl6.LevelAfter(lvC, g)
        if lvG and lvE < lvG then
          return (Pl6.TailAt(p6, cur6, lvG) or 0) + Pl6.XPBetween(lvE, lvG) * Pl6.GrindRate(lvE, cls6)
        end
        return Pl6.TailAt(p6, cur6, lvE) or 0
      end
      v6s.lvC, v6s.lvEnd, v6s.lvG, v6s.leave = lvC, lvEnd, lvG, leaveLv
      if Pl6.SetPricedEnd then Pl6.SetPricedEnd(p6, cur6, lvEnd) end -- (#252: Plan.XPSec prices where the ledger does)
      local bid = Pl6.BidAsk(p6, cur6, lvEnd)
      v6s.lam = (bid and bid > 0) and 1 / bid or a.lam
      -- held hand-ins and breadcrumbs
      local cmpHere = {}
      for _, q in ipairs(stay6.completes or NO_LIST) do cmpHere[q] = true end
      local later6 = {}
      for _, it in ipairs(items) do
        if K6.holdLater and it.q and it.rank == 3 and Pl6.LaterHandin(p6, it.q) then
          it.later = true
          if stay6.completes and not cmpHere[it.q] and not N.InLog(it.q) then later6[it.q] = true end
        end
      end
      if next(later6) then
        local kept = {}
        for _, it in ipairs(items) do
          if later6[it.q] and it.rank == 1 then
            it.miss = (v6s.exitTo and it.pos) and (2 * travelSec(it.pos, v6s.exitTo) + K.TALK_SEC) or nil
            if it.s then it.s.why = it.s.why or "a breadcrumb: the plan does the rest of it in a later stay" end
          end
          if not (later6[it.q] and it.rank ~= 1) then kept[#kept + 1] = it end
        end
        items = kept
      end
      L.v6farLast = V6.FarOpt and V6.FarOpt(v6b, a, items) or nil -- the far stay quests FarOpt took
      local function optional(n0)
        for k = n0 + 1, #items do items[k].opt = true end
      end
      local function addOpt(c)
        local n0 = #a.items
        a.add(c) -- (assemble's add appends to its own list: move what it added to ours)
        for k = n0 + 1, #a.items do items[#items + 1] = a.items[k] end
        for k = #a.items, n0 + 1, -1 do a.items[k] = nil end
      end
      local nNew = 0
      if v6s.rung >= 1 and v6s.short then
        local need = Pl6.XPBetween(lvEnd, leaveLv)
        if K6.catchUp and not K6.ledger then -- (#233: the ledger's block replaces it)
          for _, it in ipairs(V6.CatchItems(items, need, level, cls6)) do items[#items + 1] = it end
        end
        if K6.reserves then
          table.sort(v6b.res, function(x, y) if x.d ~= y.d then return x.d < y.d end return x.q < y.q end)
          for _, c in ipairs(v6b.res) do
            if nNew >= V6.RESERVE_N or #a.chosen + nNew >= a.free then break end
            if not a.inPlan[c.q] then
              detail(c, a.here, level)
              local okG = c.t and c.xp > 0 and GUARD.Gate(c, level)
              if okG and not HUNT.Slow(c, level) then
                c.why = "a reserve quest: this stay ends short of level " .. tostring(leaveLv)
                local n0 = #items
                addOpt(c)
                optional(n0)
                for k = n0 + 1, #items do if items[k].s then items[k].s.reserve = true end end
                a.inPlan[c.q] = true
                nNew = nNew + 1
              end
              pause()
            end
          end
        end
      end
      -- #233 (S6-S8): the grind ledger on the stay's last line: top-ups, then the sized block
      if K6.ledger and #rest == 0 and V6.LedgerItems then V6.LedgerItems(v6b, a, v6s, items, level, cls6) end
      -- #115: an off-plan log quest is folded in only when its places are on the way: its objective (c.spot) and turn-in (c.t)
      -- each within V6.FOLD_YD of a line step or of you; never one you put off. At any rung with Plan.K.foldSide, else from D2
      -- (foldIn); a complete one at any rung (foldDone). #127: an objective on a folded quest's mob is on the way too (fixed point).
      local function near(p)
        if a.here and PD(a.here, p) and PD(a.here, p) <= V6.FOLD_YD then return true end
        for _, it in ipairs(items) do
          local d = (not it.opt) and it.pos and PD(it.pos, p)
          if d and d <= V6.FOLD_YD then return true end
        end
        return false
      end
      local onMob, order6 = {}, {} -- (npc -> the objective item on it: the line's, then the folds'; an item's order)
      for k, it in ipairs(items) do
        order6[it] = k
        if not it.opt and it.rank == 2 and it.pos and type(it.byMob) == "table" then
          for npc in pairs(it.byMob) do onMob[npc] = onMob[npc] or it end
        end
      end
      local function mobsOf(c)
        local m
        for _, part in ipairs(not c.done and c.hunt or NO_LIST) do
          for _, id in ipairs(type(part.ids) == "table" and part.ids or NO_LIST) do m = m or {}; m[id] = true end
        end
        return m
      end
      local function mateOf(c, fresh)
        local best
        for npc in pairs(c.mobs6 or NO_LIST) do
          local it = (fresh or onMob)[npc]
          if it and (not best or (it.q or 0) < (best.q or 0) or ((it.q or 0) == (best.q or 0)
            and (order6[it] or 0) < (order6[best] or 0))) then best = it end
        end
        return best
      end
      V6.PathTake(v6b, a, v6s, items, near, onMob, addOpt, optional) -- #362
      local foldOn = K6.foldSide or (v6s.rung >= 2 and K6.foldIn)
      local todo = {}
      for _, c in ipairs(v6b.fold) do
        if not a.inPlan[c.q] then
          -- (judged once: the turn-in, the objective's own camp; the mobs for the pack)
          c.ok6 = c.fromHold and c.t and c.t.map and c.t.x and c.t.y and (foldOn or (c.done and K6.foldDone and V6.HandinPays(v6b, a, c)))
            and near(c.t) or false
          c.spotOk6 = c.ok6 and (c.done or (c.spot and c.spot.map and c.spot.x and c.spot.y and near(c.spot))) or false
          c.mobs6 = c.ok6 and not c.done and mobsOf(c) or nil
          todo[#todo + 1] = c
        end
      end
      local function fold(c, mate)
        local n0 = #items
        addOpt(c)
        optional(n0)
        local fresh = {}
        for k = n0 + 1, #items do
          local it = items[k]
          if it.s then it.s.fold = true end
          order6[it] = k
          if mate and it.rank == 2 and it.s and mate.s and mate.s.map then -- (its objective at the mate's camp)
            it.s.map, it.s.x, it.s.y, it.s.packWith = mate.s.map, mate.s.x, mate.s.y, mate.q
            it.s.caveKey, it.s.unplaced, it.s.zoneMap = mate.s.caveKey, nil, nil
            it.s.huntAt = mate.s.huntAt -- #363: the arrow hunts at the mate's camp
            if it.unplaced then it.pen, it.unplaced = max(0, (it.pen or 0) - RK.UNPLACED_SEC), nil end
            it.unreachable = nil
            it.pos = it.s
          end
          if it.rank == 2 and it.pos and type(it.byMob) == "table" then
            for npc in pairs(it.byMob) do
              if not onMob[npc] then onMob[npc] = it; fresh[npc] = it end
            end
          end
        end
        a.inPlan[c.q] = true
        v6s.fold = v6s.fold or {}
        v6s.fold[#v6s.fold + 1] = c.q
        return fresh
      end
      local fresh, nSeen = nil, 0
      for pass = 1, #todo + 1 do
        local rest, got = {}, nil
        for _, c in ipairs(todo) do
          local mate, on = nil, false
          if c.ok6 then
            if pass == 1 and c.spotOk6 then
              on = true
            else
              mate = mateOf(c, pass > 1 and fresh or nil)
              on = mate ~= nil
            end
          end
          nSeen = nSeen + 1
          if on then
            for npc, it in pairs(fold(c, mate)) do got = got or {}; got[npc] = it end
            pause() -- (a fold builds its items: a stretch of its own)
          else
            rest[#rest + 1] = c
            if nSeen % 4 == 0 then pause() end
          end
        end
        todo, fresh = rest, got
        if not fresh or #todo == 0 then break end
      end
      -- #1240: the quests of the plans ticked beside leveling (route/router/ReplanBeside.lua); without one: nothing
      if V6.BesideItems then nNew = nNew + V6.BesideItems(v6b, a, v6s, items, todo, addOpt, a.free - #a.chosen - nNew) end
      -- #170: a complete off-plan hand-in at any distance, priced by the search (ReplanLift.lua)
      if V6.Lift then
        todo = V6.Lift(v6b, a, v6s, items, todo, { addOpt = addOpt, optional = optional, near = near, nNew = nNew })
      end
      L.v6foldLast = v6s.fold -- (new #127: the last plan's folds, for /dr plan and the tests)
      -- #396: a log quest whose places are all in the zone you are in is not "not on this stay's way". Far off, and
      -- in another zone, V6.HerePick prices staying there against this line; otherwise V6.HerePark says what it pays.
      v6s.hereMap, v6s.stayMap = a.here and a.here.map, stay6.map
      v6s.far = Pl6.FarNow and Pl6.FarNow(p6, level) or nil
      v6s.picks, v6s.hereQs, v6s.hereLeft = v6b.zoneGive, {}, {}
      local skipH = {}
      if v6s.hereMap and V6.PlacesIn then
        for _, c in ipairs(v6b.fold) do
          -- (folded or not: the stay-here line is every log quest in this zone, against the plan's whole line)
          if c.fromHold and V6.PlacesIn(c, v6s.hereMap) then
            v6s.hereQs[#v6s.hereQs + 1] = c
            if not a.inPlan[c.q] then
              v6s.hereLeft[#v6s.hereLeft + 1] = c
              skipH[c.q] = true
            end
          end
        end
      end
      for _, c in ipairs(todo) do
        if not skipH[c.q] then
          L.later = L.later or {} -- (route.later: shared with i115c's doAt)
          local e = L.later[c.q] or {}
          e.why = e.why or (c.fromHold and "its places are not on this stay's way" or "you put it off yourself")
          L.later[c.q] = e
        end
      end
      if V6.HerePark then V6.HerePark(v6s, a) end
      -- #736 E4, #799: the due grind's until camps, after the folds (the zone's log quests left out are v6s.hereLeft)
      for _, it in ipairs(V6.UntilItems(p6, items, v6s.lv0, cls6, v6s.exitTo or a.here, v6s.hereLeft)) do items[#items + 1] = it end
      -- new #86, arrive ready (docs/DESIGN-V6.md 5.8; DingRush/route/Moves.lua moveArrive): the plan's next stop trains at
      -- a level the line ends just short of: the cheapest kills on the way make it, priced against the next trip to a
      -- trainer (its miss cost); "Level 29, 4 % short: 6 more kills on the way in"
      local MV = DR.Moves
      if MV and MV.K.moveArrive and not (v6s.rung >= 1 and v6s.short) then
        local ns = MV.NextStop(p6, cur6)
        local L = ns and MV.HasTodo(ns, "train") and type(ns.need) == "table" and tonumber(ns.need.level)
        if L and L > lvEnd and L - lvEnd <= MV.C.ARRIVE_LV and not MV.Refused("move:arrive:" .. tostring(L)) then
          local c1 = V6.CatchItems(items, Pl6.XPBetween(lvEnd, L), level, cls6)[1]
          if c1 then
            c1.miss, c1.arrive = MV.C.ARRIVE_MISS, L
            c1.s.mkey = "move:arrive:" .. tostring(L)
            c1.s.note = format("%d more %s on the way in: the trainer has ranks at %d", c1.s.kills or 0,
              tostring(c1.s.name), L)
            items[#items + 1] = c1
            v6s.arrive = L
          end
        end
      end
      nNew = nNew + V6.DungeonAcceptItems(v6b, a, v6s, items, level, a.free - #a.chosen - nNew) -- #656
      if K6.collectAhead and a.free - #a.chosen - nNew > 0 then
        local nx, np = p6.stays[cur6 + 1], V6.NextPlace(p6)
        local nC = 0
        for _, q in ipairs(np and nx and nx.accepts or NO_LIST) do
          if nC >= V6.AHEAD_N or a.free - #a.chosen - nNew - nC <= 0 then break end
          local f = not a.inPlan[q] and not N.InLog(q) and not N.TurnedIn(q) and facts(q) or nil
          if f then
            Pl6.rt.unheld = true
            local st2 = status(q, f, level)
            Pl6.rt.unheld = nil
            local g = st2 == "now" and nearestOf(f.sb, a.here) or nil
            local close
            for _, it in ipairs(g and items or NO_LIST) do
              local d = it.pos and not it.opt and PD(it.pos, g)
              if d and d <= K.PICK_YD then close = true break end
            end
            local miss = close and 2 * travelSec(g, np) or 0
            if miss > V6.AHEAD_SEC then
              local st = { type = "ACCEPT", q = q, name = f.name, npc = g.npc, object = g.object, map = g.map, x = g.x,
                y = g.y, why = "collected ahead: the next stay needs it and its giver is on the way", ahead = true }
              items[#items + 1] = { s = st, q = q, rank = 1, pos = st, w = K.TALK_SEC, x = 0, opt = true, miss = miss }
              local xq = N:QuestValueXP(q) or 0
              a.quests[q] = { name = f.name, xp = xq > 0 and floor(xq + 0.5) or nil, level = f.ql > 0 and f.ql or nil,
                req = f.req > 0 and f.req or nil, later = true }
              a.inPlan[q] = true
              nC = nC + 1
            end
            pause()
          end
        end
      end
      return v6s, items
    end

    local CLK_FROM = setmetatable({}, { __mode = "k" }) -- (a step -> the placed step its leg starts from, false: you)
    -- (a step the next leg starts from: one with a place, or one that takes you somewhere: the Hearthstone, a death warp)
    local function placed(s)
      return (s.map and s.x and s.y) or s.tp or s.move == "hearth" or s.move == "death" or false
    end
    -- (a placed step's key, for step.legFrom: the leg's start, a string so a saved route keeps it; "you:map:x:y":
    -- where you were (here), "you" when that is not known)
    local function legKey(s, here)
      if not s then
        if type(here) == "table" and tonumber(here.map) and tonumber(here.x) and tonumber(here.y) then
          return format("you:%d:%.2f:%.2f", tonumber(here.map), tonumber(here.x), tonumber(here.y))
        end
        return "you"
      end
      local t = type(s.tp) == "table" and s.tp or s
      -- (%.2f: the game's saved file keeps 16 digits, so a coordinate's text may read otherwise after a reload)
      return format("%s:%s:%s:%.2f:%.2f", tostring(s.type), tostring(s.q or ""), tostring(t.map), tonumber(t.x) or 0,
        tonumber(t.y) or 0)
    end
    -- #116: the clock against the route the build made (steps in their final order): a step whose leg was measured from another
    -- placed step than the one now before it loses the leg (step.sec keeps its own work); a step the search did not clock has
    -- none. here: where you were (#121: a leg from you keeps that place). -> the steps
    function V6.ClockFix(steps, here)
      local prev = false
      for _, s in ipairs(steps or NO_LIST) do
        if type(s) == "table" then
          local from = CLK_FROM[s]
          if from == nil then
            s.sec, s.leg = nil, nil
          elseif from ~= prev then
            if s.sec and s.leg then s.sec = max(0, s.sec - s.leg) end
            s.leg = nil
          end
          s.legFrom = s.leg and legKey(prev or nil, here) or nil
          CLK_FROM[s] = nil
          if placed(s) then prev = s end
        end
      end
      return steps
    end

    V6.LegKey = legKey
    -- #121: the place a leg key starts from ("you:map:x:y" or a placed step's "type:q:map:x:y") -> {map, x, y} or nil
    -- (nil for a bare "you" or a key without a map: a Hearthstone's or a death's)
    function V6.LegStart(key)
      if type(key) ~= "string" then return nil end
      local m, x, y = key:match("^you:([^:]+):([%-%d%.]+):([%-%d%.]+)$")
      if not m then m, x, y = key:match("^[^:]*:[^:]*:([^:]+):([%-%d%.]+):([%-%d%.]+)$") end
      m, x, y = tonumber(m), tonumber(x), tonumber(y)
      if not (m and x and y) then return nil end
      return { map = m, x = x, y = y }
    end

    -- #116: step j's leg while it still holds -> seconds or nil (the navigator moves steps after the build). No ctx: while the
    -- placed step before j is its start (step.legFrom), or it is from you. #121, ctx = {from, left = fn(k) -> still to do, here,
    -- dist, near}: a step not left has no leg; it holds while you stand within near of the place it was measured from.
    function V6.LegHolds(steps, j, ctx)
      local s = type(steps) == "table" and steps[j]
      if not (type(s) == "table" and s.leg and s.legFrom) then return nil end
      if type(ctx) ~= "table" then
        local prev
        for k = j - 1, 1, -1 do
          local o = steps[k]
          if type(o) == "table" and placed(o) then prev = o break end
        end
        if legKey(prev) == s.legFrom or (not prev and s.legFrom:find("^you")) then return s.leg end
        return nil
      end
      local left = ctx.left
      if left and not left(j) then return nil end
      local from = max(1, tonumber(ctx.from) or 1)
      for k = j - 1, from, -1 do
        local o = steps[k]
        if type(o) == "table" and placed(o) and (not left or left(k)) then
          return legKey(o) == s.legFrom and s.leg or nil
        end
      end
      local at = V6.LegStart(s.legFrom)
      local d = at and ctx.here and ctx.dist and ctx.dist(ctx.here, at)
      if d and d <= (tonumber(ctx.near) or 100) then return s.leg end
      return nil
    end

    -- The order of a plan's items (LiveBuild step 5): Search.Stage in seconds, the plan in hand's line its first incumbent.
    -- Held to the plan (v6s): its exit, tail and drop switch (Plan.K.dropByPrice), the catch-up's levels, V6.Record and
    -- V6.Ledger; else the tail is XP at the live router's rate (lam). Without Search.lua: nearest first. -> seq, info, record
    function V6.Order(self, items, ctx, v6s, lam)
      local SR, N = DR.Search, DR.Nav
      if not (SR and SR.Stage and #items >= 1) then
        if #items >= 2 then return self:Greedy(items, ctx), nil, nil end
        return items, nil, nil
      end
      local seeds, keep
      local r0 = N.route
      if r0 and r0.source == "live" then
        local o = SR.StepsOrder(r0.steps, items)
        if o then seeds, keep = { o }, o end -- (new #127: a tie keeps the line you are on)
      end
      local sctx = { from = ctx.from, level = ctx.level, xpLeft = ctx.xpLeft, tc = ctx.tc, kappa = SC.STAGE_KAPPA,
        exitTo = v6s and v6s.exitTo or nil, drop = v6s and DR.Plan.DropAt(ctx.level) or nil,
        lam = v6s and v6s.lam or lam, tail = v6s and v6s.tail or function(g) return -g / max(1e-6, lam) end }
      -- new #86: held to the plan, the moves of the line (DingRush/route/Moves.lua: the Hearthstone, death as travel, the
      -- stop's bind), each an item of the search
      local MV, mvx = DR.Moves, nil
      if v6s and MV and MV.StageItems then
        local mvi
        local places = {}
        for _, it in ipairs(items) do if it.pos then places[#places + 1] = it.pos end end
        mvi, mvx = MV.StageItems({ here = ctx.from, level = ctx.level, p = DR.Plan.Get(), cur = v6s.cur, places = places })
        if #mvi > 0 then
          local all = {}
          for k, it in ipairs(items) do all[k] = it end
          for _, it in ipairs(mvi) do all[#all + 1] = it end
          items = all
        end
        sctx.bind, sctx.death, sctx.hearthExit = mvx.bind, mvx.death, mvx.hearthExit
      end
      if v6s and V6.LevelW then V6.LevelW(items, ctx.level) end -- #736 E5
      if sctx.drop then -- #1503
        sctx.lam, sctx.tail = V6.Worth.Against(ctx.level, sctx.lam, sctx.tail)
        V6.Worth.Price(items, ctx.level, v6s, sctx.lam)
        v6s.least, v6s.held = 1 / sctx.lam, sctx -- (V6.Ledger's verdicts read it; V6.HerePick prices its line the same way)
      end
      -- (new #114: its legs may pause inside a road walk, and each such pause ends its stretch: deep)
      local seq, _, info = SR.Stage(items, sctx, { travel = yTravel, xpFor = xpFor, PD = N.PointDistance,
        pause = pause, GATE_PEN = SC.GATE_PEN, SD_ITEM = SC.SD_ITEM, seeds = seeds, keep = keep, deep = deepHooks })
      L.deepCut, L.deepBack = nil, nil
      if mvx then MV.Finish(seq, sctx, mvx, travelSec) end
      -- new #116: the line's clock (the Plan page's hub loops show it; nothing prices with it): step.sec the item's
      -- seconds with its leg, step.leg that leg, CLK_FROM the placed step the leg starts from (false: you). V6.ClockFix
      -- checks the legs against the route the build makes. A move and an item the search did not order get none.
      local clk = info and info.clock
      if clk then
        local prev = ctx.fromStep or false
        for _, it in ipairs(seq) do
          local c, s = clk[it], it.s
          if type(s) == "table" then
            if c and not it.move then
              s.sec, s.leg = floor(c[1] + 0.5), floor(c[2] + 0.5)
              CLK_FROM[s] = prev
            else
              s.sec, s.leg = nil, nil
              CLK_FROM[s] = nil
            end
            if placed(s) then prev = s end
          end
        end
      end
      L.lastSearch = { ms = info.ms, worst = info.worst, nodes = info.nodes, plies = info.plies, items = #items,
        stopped = info.stopped }
      if not v6s then return seq, info, nil end
      if V6.GrindQuests then seq = V6.GrindQuests(seq, items, v6s, ctx) end -- #1391
      for q, m in pairs(info and info.marginal and v6s.grindQ or NO_LIST) do info.marginal[q] = m end
      local Pl = DR.Plan
      local lvR, xR = v6s.lv0, 0
      for _, it in ipairs(seq) do
        local x = it.untilX and max(0, it.untilX - xR) or it.x or 0 -- (#736: an until item plays what is left)
        if it.catch then
          local tg = Pl.LevelAfter(lvR, x)
          local ul = floor(tg)
          it.s.untilLevel = ul
          it.s.untilXP = ul < 60 and floor((tg - ul) * (Pl.XP[ul] or 0) + 0.5) or 0
        elseif it.untilX then -- (#1392: the item too: the level walk after the order reads it.x)
          it.x, it.w = x, x * it.spx
          it.s.xp, it.s.minutes = math.ceil(x), it.w / 60
        end
        lvR, xR = Pl.LevelAfter(lvR, x), xR + x
      end
      local p = Pl.Get()
      local rec = V6.Record(p, v6s, info, seq)
      V6.Ledger(p, v6s, info, ctx.level)
      -- #396: far off, in another zone, the quests there are a second line. The faster time to 60 replaces this one.
      if V6.HerePick then
        local s2, i2, r2 = V6.HerePick(self, ctx, v6s, seq, info, rec)
        if s2 then seq, info, rec = s2, i2, r2 end
      end
      return seq, info, rec
    end

    -- Every 2 s (Replan:LiveTick, v6): the plan's sync and guard every V6.SYNC s; a new stay plans again.
    function Replan:V6Tick()
      local Pl = DR.Plan
      if not Pl then return end -- (Router.lua alone, without Plan.lua: tests/router_test.lua)
      Pl.Tick(2)
      local p = Pl.Get()
      if not p then return end
      local t = GetTime()
      if t - (L.v6SyncT or -1e9) < V6.SYNC then return end
      L.v6SyncT = t
      local c0 = p.cur
      Pl.Sync(p)
      Pl.Guard(p, t)
      if p.cur ~= c0 then L.want = L.want or "the plan's next stay" end
      -- new #159: far off the plan: a plan from here, whose Plan.Ladder rebuilds the plan (once a cause)
      if Pl.FarDue and not DR.Nav.Flag(UnitAffectingCombat) and Pl.FarDue(p) then
        L.want = L.want or "the plan is far off you"
      end
    end

    -- V6 (#77, docs/DESIGN-V6.md 5.3, 5.5): every plan, held to the plan's stay, in order: 1. the stay's due route grind
    -- (Plan.DueGrind); 2. LiveBuild, which sees only the stay's quests (Plan.Hold); 3. the stay's next route grind; 4. the
    -- fallback grind (#95: never an empty window); 5. no camp gives XP: LiveBuild with the hold off. Runs in the plan's coroutine.
    function Replan:V6Build(req)
      L.makeRoom = nil -- new #115: set again by this plan's first build when the log is full
      L.stayWork, L.stayFold = 0, 0 -- new #115: written again by the build that makes the plan (stale when LiveBuild is not reached)
      local Pl = DR.Plan
      if Pl.ClassKeepBegin then Pl.ClassKeepBegin() end -- #260: this build's class-quest seconds, not the last one's
      Pl.rt.unheld, Pl.rt.away, Pl.rt.hearthed = nil, nil, nil -- (a build that failed half way leaves no hold off)
      local inner = {}
      for k, v in pairs(req) do inner[k] = v end
      inner.v6in = true
      -- #206: the plan's memo from here, so Plan.Sync / Guard below ask each quest's state once with LiveBuild
      Replan.PlanBegin(DR.Nav.MyLevel(), (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A")
      if Pl.SetBusy then Pl.SetBusy("the plan") end -- #795: "Planning..." while a new plan is made in slices
      local p, why0 = Pl.Ensure(pause) -- (new #83: a new Atlas plan's tail table in slices)
      if Pl.SetBusy then Pl.SetBusy(nil) end
      pause()
      if not p then
        if not L.v6said then
          L.v6said = true
          Pl.Log("none", "no plan: " .. tostring(why0) .. "; the live router plans alone")
        end
        return self:LiveBuild(inner)
      end
      Pl.Sync(p)
      Pl.Guard(p)
      pause()
      -- new #87 (V6 C5): the rungs D3 and D4 (Plan.Ladder): the plan repaired in slices, adopted by the switching rule
      if Pl.Ladder then Pl.Ladder(p, pause) end
      local m, px, py = Replan.PlanPos()
      if not (m and px and py) then return self:LiveBuild(inner) end
      local here = { map = m, x = px, y = py }
      local ahead = DR.Goto and DR.Goto.Ahead and DR.Goto.Ahead(here) or nil -- #218: from where /dr goto's steps end
      if ahead and ahead.pos then here = ahead.pos end
      local level = Pl.LevelNow()
      local _, cls = UnitClass("player")
      cls = DR.Plain(cls) or "WARRIOR"
      local stay = Pl.Current(p)
      L.side = (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A"
      local last = L.v6g
      local function decided(g, kind, text)
        local key = g and (tostring(g.mob) .. ":" .. tostring(g.map) .. ":" .. tostring(g.target)) or nil
        if last and last.key ~= key then
          Pl.Log("grind", format("grind stopped at level %.2f (%s grind to %.2f)", level, last.kind, last.target), p)
        end
        if g and (not last or last.key ~= key) then Pl.Log(kind, text, p) end
        L.v6g = g and { key = key, kind = kind, target = g.target } or nil
      end
      local around = V6.Around(stay, here)
      local function fallback(c, what, to)
        to = to or floor(level) + 1 -- (#736: a moved route grind keeps its target)
        local st = c and grindStep(c.npc, c.spot, c.ml, c.elite, to, "fallback", level, cls)
        if not st then return nil end
        L.v6path = "fallback"
        decided({ mob = c.npc, map = c.spot.map, target = to }, "fallback", format("fallback: %s; grind %s "
          .. "at %s to level %.4g (%s camp)", what, st.name, mapName(c.spot.map), to,
          c.how .. (around ~= here and ", by the stay over the sea" or "")))
        return V6.GrindRoute(v6Route(st, "no plan: the fallback grind", here, level), here, level)
      end
      local function routeGrind(g, why)
        L.stayWork, L.stayFold = 0, 0
        local spot = V6.Camp(g.mob, g.map) or (nearest("NpcDB", g.mob, here))
        if not spot then return nil end
        g.x, g.y = spot.x, spot.y
        local target = Pl.GrindTo(g, Pl.CatchCap(p, p.cur, level))
        local fb = V6.GrindPlace(g, spot, target, here, level, cls, around, p) -- #736: the cheaper camp
        if fb then return fallback(fb, fb.why, fb.upTo) end
        local st = grindStep(g.mob, spot, tonumber(g.ml) or floor(level), g.elite, target, "route", level, cls)
        if not st then return nil end
        if type(g.aoe) == "table" and g.aoe.place then -- #562: a party AoE stage of a race plan
          st.note = format("AoE farm with your party at %s until level %d", g.aoe.place, st.untilLevel)
        end
        decided({ mob = g.mob, map = spot.map, target = target }, "grind", format("grind started: %s at %s to level "
          .. "%.2f, the route's grind of stay %d (%s)", st.name, mapName(spot.map), target, p.cur or 0, why))
        L.v6path = "grind"
        return V6.GrindRoute(v6Route(st, why, here, level), here, level)
      end
      local away = V6.Away(stay, here) -- #1393: off the stay's land, no way back known
      if stay and not away and not ((Pl.K.grindInLine or 0) > 0 and V6.StayOpen(stay, level)) then -- (#736 E4: the line plays it)
        local g, why = Pl.DueGrind(p, false), "its hand-ins before it are done"
        if not g then g, why = V6.DueEarly(p, Pl.DueGrind(p, true), here, level, cls, around) end -- #736 E2
        if g then
          local r = routeGrind(g, why)
          if r then return r end
        end
      end
      local awayLine -- #1501: the Hearthstone back for the stay's quests, when that is the cheaper way to 60
      if away then
        local r
        r, awayLine = V6.BackLine(self, inner, p, stay, here, level, ahead)
        if r then
          L.v6path = "back"
          decided(nil)
          return r
        end
      end
      -- (nothing of the stay open now: no held plan to make, straight to its grind or the fallback)
      local route, why, built
      if not stay or V6.StayOpen(stay, level) then route, why = self:LiveBuild(inner); built = true end
      if type(route) == "table" and type(route.steps) == "table" and #route.steps > 0 then
        L.v6path, L.v6line = "stay", { p = p, cur = p.cur, steps = route.steps } -- (#736: V6.NextStep)
        decided(nil)
        if awayLine and route.live then route.live.hereLine = awayLine end
        if Pl.TagHubs then Pl.TagHubs(route, stay) end -- new #82, new #91: an Atlas stay's steps carry their block's ID
        return route, why
      end
      -- (Questie not ready yet: LiveDone asks again soon; new #159: also when a full log hid its verdict)
      if why == "questie" or (built and req.unready) then return route, "questie" end
      -- #233 (S9): the stay's work done, leave it short when the next stays' top-ups carry the rest; plan the next one
      if stay and not req.ledgerLeft and Pl.K.topUpLeave and V6.LedgerLeave and V6.LedgerLeave(p, level, cls) then
        local r2 = { ledgerLeft = true }
        for k, v in pairs(req) do r2[k] = r2[k] or v end
        return self:V6Build(r2)
      end
      if away then
        local r, w, c = V6.AwayLine(self, inner, p, stay, here, level, cls)
        if r then
          r.live.hereLine = awayLine
          L.v6path = "away"
          decided(nil)
          return r, w
        end
        r = c and fallback(c, "a grind here pays more than the quests here")
        if r then
          if r.live then r.live.hereLine = awayLine end
          return r
        end
      end
      if stay then
        local g = not away and Pl.DueGrind(p, true)
        if g then
          local r = routeGrind(g, "no plan inside the stay")
          if r then return r end
        end
        -- #232: at the stay's end with nothing of it left: spent, the next stay planned (a few at most)
        local up = (req.v6spent or 0) < 3 and Pl.CatchCap(p, p.cur, level)
        if up and level >= up - 1e-6 and Pl.Spend(p) then
          local again = {}
          for k, v in pairs(req) do again[k] = v end
          again.v6spent = (req.v6spent or 0) + 1
          return self:V6Build(again)
        end
      end
      -- #95: nothing of the stay can be done now (quests above your level, done or taken; or past the plan) and no route grind:
      -- the fallback grind at once. #100 (Plan.K.overSea): a stay on another continent grinds on the stay's map and its
      -- neighbours, so the next plan is made there.
      local c = V6.FallbackCamp(here, level, cls, around)
      -- #209: no camp here and no straight line to the stay's map (Zephras Isle, its mobs grey): its map's camps, so
      -- the grind's leg is the way off to the stay
      if not c and around == here and stay and stay.map and stay.map ~= here.map then
        local at = { map = stay.map, x = 50, y = 50 }
        if not DR.Nav.PointDistance(here, at) then
          around = at
          c = V6.FallbackCamp(here, level, cls, around)
        end
      end
      local fr = fallback(c, format("nothing of %s to do now", stay and format("stay %d", p.cur) or "the plan"))
      if fr then return fr end
      -- no camp that gives XP either: the live router plans alone, the hold off for this plan, so there is a step
      -- (no pcall: the plan's coroutine yields inside, and Lua 5.1 cannot yield across one; V6Build clears it first)
      Pl.rt.unheld = true
      local r2, why2 = self:LiveBuild(inner)
      Pl.rt.unheld = nil
      L.v6path = "free"
      if L.v6noCamp ~= floor(level) then
        L.v6noCamp = floor(level)
        Pl.Log("fallback", format("fallback: no camp that gives XP at level %d: the live router plans alone",
          floor(level)), p)
      end
      decided(nil)
      return r2, why2
    end

  end
end
