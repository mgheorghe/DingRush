-- Replan, part 5/13 (#153): the live router (#102): its constants and state, the index, preferences.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Router = DR.Router
local Replan = DR.Replan
local min, max = math.min, math.max
local tonumber, type, pairs, ipairs = tonumber, type, pairs, ipairs
-- #153: the earlier parts' locals (Router._, Replan._)
local clock = Router._.clock
local travelSec = Replan._.travelSec
do
  -- #102: the live router plans from the situation as it is (level, position, the log, QuestieDB, Questie's IsDoable; not
  -- blocked, skipped or put-off quests): candidates by level, race and class, a hub (the giver whose quests within HUB_YD
  -- pay best per second; held: the stay's), the stage search's order -> a version 1 route (source = "live", DingRushLog.liveRoute).
  do
    -- MS, FIGHT_MS: the plan's slice in ms per frame (out of, in a fight)
    local K = { MS = 4, FIGHT_MS = 1, AHEAD = 3, GRAY = 5, RED = 2, NEAR_MAX = 40, HUB_YD = 350, REACH_YD = 900,
      MAX_NEW = 10, MAX_LOG = 12, LOW = 2, KILLS = 8, USES = 5, USE_SEC = 12, ITEMS = 6,
      UNKNOWN_SEC = 120,  -- #1398: a quest's objectives with no known source: their time
      ATT_SEC = 90,       -- new #115: an objective ATT places (no spawn data): its time at the place
      TALK_SEC = DR.Model.K.TALK_SEC, HANDIN_SEC = DR.Model.K.HANDIN_SEC, RADIUS = 80, EMPTY_RETRY = 60, DONE_RETRY = 60, MAP_GAP = 30,
      LOW_GAP = 20, SAME_GAP = 120, MIN_GAP = 3, CACHE_SEC = 43200, WAIT_SEC = 15, SRC_MAX = 6, CHAIN_PASSES = 3,
      TALK_RED = 3, MAX_COUNT = 30, SIDE_RATE = 0.5,
      GRAY_UNLOCK = 0,    -- #659: a grey quest whose chain reaches a quest not grey within this many links is taken (0: none; off, 8 Dec gate)
      -- #129: a thin plan goes on to the next places until it covers PLAN_SEC (at most HOPS more, each within HOP_YD of the
      -- last; a longer way is the travel network's); a plan that came out the same doubles the next "nearly done" wait
      -- (SAME_MAX times); walking off: a step OFF_YD away and OFF_GROW past your nearest, OFF_GAP s after the last plan; a visit: VISIT_GAP s.
      PLAN_SEC = 1800, HOPS = 3, SAME_MAX = 3, OFF_YD = 400, OFF_GROW = 300, OFF_GAP = 45, VISIT_GAP = 30,
      OUT_LEVELS = 10, OUT_SEC = 30, SRC_YD = 200, HOP_YD = 1500,
      -- new #212: a route's XP/h is what its next LINE_SEC earn (Replan.LineXPH); 0: its line alone
      LINE_SEC = 3600,
      -- #144: quests picked up on the way: at most PICK_MAX a plan, givers within PICK_YD of a stop, for
      -- at most PICK_LEVELS levels ahead
      PICK_MAX = 4, PICK_YD = 60, PICK_LEVELS = 3,
      -- #121, the alternative route: its hub is at least ALT_MIN_YD from the main one (same continent); it is offered when it
      -- reaches the next level no later than the main route's time x (1 + ALT_FRAC) (or + ALT_SEC); ALT_DIFF of its quests are
      -- not in the main route; its times are redone every ALT_CALC s, dropped after ALT_AGE s; a hub you chose is kept ALT_HOLD s
      ALT_MIN_YD = 900, ALT_FRAC = 0.5, ALT_SEC = 600, ALT_DIFF = 0.3, ALT_CALC = 60, ALT_AGE = 1800, ALT_HOLD = 1800 }
    -- QuestSort IDs of seasonal and world-event quests: left out when Questie can't say (IsDoable)
    local EVENT_SORT = { [-22] = true, [-41] = true, [-284] = true, [-364] = true, [-365] = true, [-366] = true,
      [-367] = true, [-368] = true, [-369] = true, [-370] = true, [-374] = true, [-375] = true, [-376] = true,
      [-1001] = true, [-1002] = true, [-1003] = true, [-1005] = true, [-1006] = true, [-1007] = true, [-1008] = true }
    Replan.EVENT_SORT = EVENT_SORT
    local ELLIPSIS = "\226\128\166"
    local L = { facts = {}, uiOf = {}, status = "idle", frac = 0, deaths = {}, fired = {},
      stats = { builds = 0, installs = 0, same = 0, slices = 0, ms = 0, maxMs = 0, yields = 0 } }
    Replan.live, Replan.LIVE = L, K
    -- #181: what one plan reads once (L.plan, made as Replan:LiveBuild starts): your side "A" / "H", class, level, and
    -- the legs it priced (COST.OpenTravel, TravelNet.Seconds by both positions: placing and ordering ask for the same
    -- legs again and again). Replan.InPlan() gives it in the plan's coroutine, nil elsewhere; it ends with the plan.
    do
      local running = coroutine.running
      function Replan.InPlan()
        local p = L.plan
        -- (#228: a plan with no coroutine is a stale one, never the main thread's: its memos would answer for it)
        -- (#236: Lua 5.2+ names the main thread too, with true: never a plan there, as in the client's 5.1)
        local co, main = running()
        if p and p.co and not main and p.co == co then return p end
        return nil
      end
      function Replan.PlanBegin(level, side)
        local _, cls = UnitClass("player")
        local name = UnitClass("player")
        L.plan = { co = running(), side = side, level = level, class = DR.Plain(cls), className = DR.Plain(name),
          legs = {}, foot = {}, secs = {}, hits = 0, misses = 0 }
        return L.plan
      end
      function Replan.PlanEnd()
        local p = L.plan
        L.plan = nil
        if p then L.lastPlanMemo = { hits = p.hits, misses = p.misses } end -- (/dr live, tests)
      end
      -- #114: the deep pause inside a road walk (Roads.Walk's A*, every Roads.C.PAUSE_EVERY nodes) ends a spent slice. It yields
      -- only under a site marked Replan.Yieldable (no debug library to see the stack); below one (COST.Travel, TN.Seconds, ...)
      -- Replan.PCall skips pcall, so an error or a failed yield ends the plan and turns deep pauses off (L.deepOff, deepTry/deepBack0, deepCut/deepBack).
      local DEEP = {}
      Replan.DEEP = DEEP
      function Replan.Yieldable(fn, a, b)
        local p = Replan.InPlan()
        if not p then return fn(a, b) end
        p.mayYield = (p.mayYield or 0) + 1
        local v = fn(a, b)
        p.mayYield = p.mayYield - 1
        return v
      end
      function Replan.PCall(fn, ...)
        local p = Replan.InPlan()
        if p and (p.mayYield or 0) > 0 and not L.noDeep then return true, fn(...) end
        local RJ = DR.Roads and DR.Roads.JOB
        if RJ and RJ.Inside() then return true, fn(...) end -- (#114: the roads job: its walks pause, an error ends the task)
        return pcall(fn, ...)
      end
      local function deepPause()
        if not L.inCo or L.noDeep or clock() - L.sliceStart < L.budget then return end
        local p = L.plan
        if not (p and (p.mayYield or 0) > 0) then return end
        if Replan.YieldOracle then Replan.YieldOracle() end
        L.stats.yields = L.stats.yields + 1
        L.stats.deep = (L.stats.deep or 0) + 1
        if L.deepCut then L.deepCut() end
        L.deepTry = (L.deepTry or 0) + 1
        coroutine.yield(DEEP)
        L.deepBack0 = (L.deepBack0 or 0) + 1
        if L.deepBack then L.deepBack() end
      end
      function Replan.DeepPauseFn()
        local p = Replan.InPlan()
        if p and (p.mayYield or 0) > 0 and not L.noDeep then return deepPause end
        return nil
      end
    end
    local function yTravel(a, b) return Replan.Yieldable(travelSec, a, b) end
    local function deepHooks(cut, back) L.deepCut, L.deepBack = cut, back end
    -- the steps of a route the time to level looks at (coming: at most STEPS), and how long an accept you skipped
    -- stays out of the plans (SKIP_LEVELS levels)
    local CMP = { STEPS = 40, SKIP_LEVELS = 1 }
    local CHORE = { TRAIN = true, BIND = true, BUFF = true, LOGOFF = true, HEARTH = true, NOTE = true }

    local function qget(db, id, field)
      local D = DR.Data.DB(db)
      if not (type(D) == "table" and D.Get and id) then return nil end
      local ok, v = pcall(D.Get, id, field)
      if ok then return v end
      return nil
    end
    local function questie(name)
      local QL = _G.QuestieLoader
      -- #130: without Questie, DingRush_Data's stand-in (Data.lua; ZoneDB only)
      if not (type(QL) == "table" and QL.ImportModule) then return DR.Data and DR.Data.Module(name) or nil end
      local ok, m = pcall(QL.ImportModule, QL, name)
      return ok and type(m) == "table" and m or nil
    end
    local function areaUi(area)
      local u = L.uiOf[area]
      if u ~= nil then return u or nil end
      local Z = questie("ZoneDB")
      if not (Z and Z.GetUiMapIdByAreaId) then return nil end
      local ok, v = pcall(Z.GetUiMapIdByAreaId, Z, area)
      local ui = ok and type(v) == "number" and v > 0 and v or nil
      L.uiOf[area] = ui or false
      return ui
    end
    local function list(v) return type(v) == "table" and v or nil end
    -- #1296: an item's drop rates, {[npc] = per mille}, without the estimates (dropEst): the router prices those as unknown
    function Replan._.dropRates(item)
      local rates, est = list(qget("ItemDB", item, "dropRates")), list(qget("ItemDB", item, "dropEst"))
      if not (rates and est) then return rates end
      local out = {}
      for npc, v in pairs(rates) do if not est[npc] then out[npc] = v end end
      return out
    end
    -- (new #114: reserve, ms: the next step's expected cost, which would take the slice past its budget; a slice
    -- already a quarter spent ends here then: Search.lua's road walks, each priced on its own. -> true when it yielded)
    local function pause(force, reserve)
      if not L.inCo then return end
      local used = clock() - L.sliceStart
      if force or used >= L.budget or (reserve and used + reserve >= L.budget and used >= L.budget * 0.25) then
        L.stats.yields = L.stats.yields + 1
        coroutine.yield()
        return true
      end
    end

    -- Live planning needs QuestieDB's tables and Questie's ZoneDB (the map of a spawn).
    function Replan:LiveCan()
      local Q, Nd = DR.Data.Quests(), _G.NpcDB
      local need = DR.Data and DR.Data.NEEDS or "Questie (DingRush_Data alone has no quest data)" -- new #9
      if not (type(Q) == "table" and Q.Get and Q.GetAllIds and type(Nd) == "table" and Nd.Get) then
        return false, need
      end
      local Z = questie("ZoneDB")
      if not (Z and Z.GetUiMapIdByAreaId) then return false, need end
      return true
    end

    -- #129: a spawn over the sea counts with the travel network's walking yards (TravelNet.Yards, FAR_PTS points per zone)
    -- plus SEA_YD, so it comes after everything on this continent and is planned when this side has too little. HOP_SEC: a
    -- thin plan goes past K.HOP_YD (or over the sea) when the network gets you there within it.
    local NET = { FAR_PTS = 4, HOP_SEC = 600, SEA_YD = 10000 }
    Replan.NET = NET
    local function netYd(a, b)
      local T = DR.TravelNet
      return T and T.Yards and T.Yards(a, b) or nil
    end
    local function seaYd(a, b)
      local y = netYd(a, b)
      return y and y + NET.SEA_YD or nil
    end
    -- a place over the sea: on another continent, or a boat, zeppelin or portal away (DR.TravelNet.Rides)
    local SEA = { boat = true, zeppelin = true, portal = true }
    local function overSea(a, b)
      if not DR.Nav.PointDistance(a, b) then return true end
      local T = DR.TravelNet
      local m = T and T.Rides and T.Rides(a, b)
      for _, x in ipairs(m or NO_LIST) do if SEA[x] then return true end end
      return false
    end
    local tmp = {}
    Replan._.spawnSeen = false -- new #115: set by nearest() when the data has a spawn point (reachable from here or not)
    -- The spawn of NPC / object id nearest to ref: {map, x, y} and the yards; nil when it has none you can get to.
    local function nearestNow(db, id, ref)
      local spawns = qget(db, id, "spawns")
      if type(spawns) ~= "table" then return nil end
      local PD = DR.Nav.PointDistance
      local bm, bx, by, bestD
      for area, pts in pairs(spawns) do
        local ui = areaUi(area)
        if ui and type(pts) == "table" then
          tmp.map = ui
          local far = 0
          for _, p in ipairs(pts) do
            local x, y = type(p) == "table" and tonumber(p[1]), type(p) == "table" and tonumber(p[2])
            if x and y and x >= 0 and y >= 0 then
              Replan._.spawnSeen = true
              tmp.x, tmp.y = x, y
              local d = PD(ref, tmp)
              if not d and far < NET.FAR_PTS then
                far = far + 1
                d = seaYd(ref, tmp)
              end
              if d and (not bestD or d < bestD) then bm, bx, by, bestD = ui, x, y, d end
            end
          end
        end
      end
      if not bestD then return nil end
      return { map = bm, x = bx, y = by }, bestD
    end
    -- #724: a plan asks for the same spawn from the same place again and again: kept per plan, by ref (and its spot)
    local function nearest(db, id, ref)
      local pl = ref and Replan.InPlan()
      if not pl then return nearestNow(db, id, ref) end
      local M = pl.nearM
      if not M then M = {}; pl.nearM = M end
      local r = M[ref]
      if not r or r.map ~= ref.map or r.x ~= ref.x or r.y ~= ref.y then
        r = { map = ref.map, x = ref.x, y = ref.y, NpcDB = {}, ObjectDB = {} }
        M[ref] = r
      end
      local byId = r[db]
      local e = byId and byId[id]
      if not e then
        local seen0 = Replan._.spawnSeen
        Replan._.spawnSeen = false
        local p, d = nearestNow(db, id, ref)
        e = { seen = Replan._.spawnSeen, d = d, map = p and p.map, x = p and p.x, y = p and p.y }
        Replan._.spawnSeen = seen0 or e.seen
        if byId then byId[id] = e end
        return p, d
      end
      if e.seen then Replan._.spawnSeen = true end
      if not e.d then return nil end
      return { map = e.map, x = e.x, y = e.y }, e.d
    end

    local function friendly(npc)
      local f = qget("NpcDB", npc, "friendlyToFaction")
      if type(f) ~= "string" or f == "" then return true end
      return f:find(L.side or "A", 1, true) ~= nil
    end

    -- The nearest of a quest's starters or finishers ({npc IDs, object IDs}) to ref.
    local NONE = {}
    local function nearestOf(who, ref, given)
      if type(who) ~= "table" then return nil end
      local best, bestD
      for kind = 1, 2 do
        for _, id in pairs(list(who[kind]) or NONE) do
          if type(id) == "number" and (kind == 2 or friendly(id)) then
            local p, d = nearest(kind == 1 and "NpcDB" or "ObjectDB", id, ref)
            if p and (not bestD or d < bestD) then
              best, bestD = p, d
              if kind == 1 then p.npc = id else p.object = id end
            end
          end
        end
      end
      -- #582: a quest an item starts: here once the item is in the bags; given (quest ids): at their turn-in, when the item is their reward
      for _, id in pairs(not best and ref and list(who[3]) or NONE) do
        local has = type(id) == "number" and GetItemCount and (GetItemCount(id) or 0) > 0
        for _, rq in pairs(type(id) == "number" and not has and given and list(qget("ItemDB", id, "questRewards")) or NONE) do
          for _, p in ipairs(given) do if p == rq then has = true end end
        end
        if has then best, bestD = { map = ref.map, x = ref.x, y = ref.y, item = id }, 0 break end
      end
      return best, bestD
    end

    -- QuestieDB's facts of quest q, read once.
    local function facts(q)
      local f = L.facts[q]
      if f ~= nil then return f or nil end
      local name = qget("QuestDB", q, "name")
      if type(name) ~= "string" then
        if DR.Data.Quests() then L.facts[q] = false end
        return nil
      end
      local function n(field) return tonumber(qget("QuestDB", q, field)) or 0 end
      local function t(field) return list(qget("QuestDB", q, field)) end
      f = { id = q, name = name, req = n("requiredLevel"), ql = n("questLevel"), sb = t("startedBy"), fb = t("finishedBy"),
        pre1 = t("preQuestSingle"), preG = t("preQuestGroup"), excl = t("exclusiveTo"), nxt = n("nextQuestInChain"),
        parent = n("parentQuest"), special = n("specialFlags"), maxLevel = n("requiredMaxLevel"),
        crumb = n("breadcrumbForQuestId"), offBy = n("disabledByQuest"), untilQ = n("availableUntilCompleted"),
        withQ = n("availableStartingWith"), srcItem = n("sourceItemId"), sort = n("zoneOrSort") }
      -- a profession, reputation, spell or specialization gate: only Questie can tell (IsDoable)
      f.skill = t("requiredSkill") -- {skill line, value}: #119 prices a profession quest by preference
      f.gates = t("gates") -- #780: DingRush_Quests' non-quest requirement groups (Replan._.gateState)
      f.gated = (f.skill or t("requiredMinRep") or t("requiredMaxRep") or t("requiredRanks")) ~= nil
        or n("requiredSpell") ~= 0 or n("requiredSpecialization") ~= 0
      L.facts[q] = f
      return f
    end
    Replan.LiveFacts = facts

    -- new #115: the map of the quest's own zone (zoneOrSort), nil when it names none (a sort, a dungeon)
    local function zoneMapOf(f)
      local a = f and tonumber(f.sort)
      if a and a > 0 then return areaUi(a) end
      return nil
    end
    Replan.ZoneMapOf = zoneMapOf
    -- new #115: a candidate whose objectives have no place (no spot, explore point or craft station, and no spawn in
    -- the data at all: a spawn out of reach from here is still a place)
    local function unplaced(c)
      return not c.done and not c.spot and not c.explore and not c.hasSpawns and not (c.crafts and #c.crafts > 0) or false
    end

    -- Questie's quest tags: "raid", "pvp", "dungeon", "group" or nil (raid and PvP first: those stay out).
    local TAGS = { { "IsRaidQuest", "raid" }, { "IsPvPQuest", "pvp" }, { "IsDungeonQuest", "dungeon" },
      { "IsGroupQuest", "group" } }
    local function tagged(q)
      local QD = L.QD
      if not QD then return nil end
      for _, e in ipairs(TAGS) do
        local fn = QD[e[1]]
        if type(fn) == "function" then
          local ok, v = pcall(fn, q)
          if ok and v then return e[2] end
        end
      end
      return nil
    end
    Replan.Tagged = tagged
    -- #144: a battleground quest (Questie's tag, else its zone is a battleground or QuestSort -25, else it
    -- asks for Marks of Honor): never a questing step. One in the log is parked and left alone (#279).
    local PVP_SORT = { [-25] = true, [3277] = true, [2597] = true, [3358] = true }
    local PVP_ITEM = { [20558] = true, [20559] = true, [20560] = true }
    local function pvpQuest(q, f)
      if not DR.IgnoreBG() then return false end -- #279: the setting; off, a battleground quest is any other
      if tagged(q) == "pvp" or (f and PVP_SORT[tonumber(f.sort) or 0]) then return true end
      local objs = qget("QuestDB", q, "objectives")
      for _, e in pairs(type(objs) == "table" and list(objs[3]) or NO_LIST) do
        if type(e) == "table" and PVP_ITEM[tonumber(e[1]) or 0] then return true end
      end
      return false
    end

    -- #119: preferences price a candidate in seconds (the hub choice, the pick, Replan:Score via item.pen), never filter it: a
    -- quest you'd rather not do is planned when it pays enough. In a party group and dungeon quests cost no wait; inside a
    -- dungeon its quests cost nothing extra; a preferred zone takes a share off. Untagged: a dungeon zone counts.
    local PEN = { AVOID = 600, PREFER = 0.25, PREFER_MAX = 300, PROF = 900, GROUP_SOLO = 1800, GROUP_WAIT = 600,
      DUNGEON_OFF = 3600, DUNGEON_SOLO = 1800, DUNGEON_WAIT = 900, DUNGEON_PARTY_OFF = 300 }
    Replan.PEN = PEN
    -- skill line -> profession (QuestieDB requiredSkill[1])
    PEN.SKILL = { [164] = "Blacksmithing", [165] = "Leatherworking", [171] = "Alchemy", [182] = "Herbalism",
      [186] = "Mining", [197] = "Tailoring", [202] = "Engineering", [333] = "Enchanting", [393] = "Skinning",
      [356] = "Fishing", [129] = "First Aid", [185] = "Cooking" }
    -- The profession a quest is for: its skill gate, else a "Camping 101: Cooking" style name.
    function PEN.Prof(f)
      local sk = type(f.skill) == "table" and tonumber(f.skill[1])
      if sk and PEN.SKILL[sk] then return PEN.SKILL[sk] end
      local n = type(f.name) == "string" and f.name:match("^Camping 101: (.+)$")
      if n then
        for _, p in pairs(PEN.SKILL) do if p == n then return p end end
      end
      return nil
    end
    -- The DingRushDungeons entry for a quest's zone (QuestieDB zoneOrSort is the dungeon's area).
    function PEN.Dungeon(f)
      local D = DR.Dungeon
      local d = D and D.Data and D.Data()
      local area = tonumber(f.sort)
      if not (d and area and area > 0) then return nil end
      for _, e in ipairs(d.list) do if tonumber(e.area) == area then return e end end
      return nil
    end
    -- #789: true when every point of spawns {[area] = {{x, y}}} is on an outdoor map (not a dungeon's area)
    local function outdoors(spawns, dun)
      local any = false
      for area, pts in pairs(type(spawns) == "table" and spawns or NO_LIST) do
        local a = tonumber(area)
        local ui = a and not dun[a] and areaUi(a)
        local info = ui and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(ui)
        if not ui or (type(info) == "table" and tonumber(info.mapType) == 4) then return false end
        for _, p in ipairs(list(pts) or NO_LIST) do
          if (tonumber(p[1]) or -1) < 0 then return false end
          any = true
        end
      end
      return any
    end
    local function idsOut(db, ids, dun)
      local any = false
      for _, id in pairs(list(ids) or NO_LIST) do
        if type(id) ~= "number" or not outdoors(qget(db, id, "spawns"), dun) then return false end
        any = true
      end
      return any
    end
    -- #789: is all of quest f's known work outdoors: every objective's spawns (an item: its drop sources), its explore
    -- point and its ender? An objective with no place, or any place inside, says no. f.noObj: the data lists none.
    function PEN.WorkOutside(f)
      if f.out ~= nil or not f.id then return f.out or false end
      local dun = {}
      local d = DR.Dungeon and DR.Dungeon.Data and DR.Dungeon.Data()
      for _, e in ipairs(d and d.list or NO_LIST) do dun[tonumber(e.area) or 0] = true end
      local fb = f.fb or NO_LIST
      local ok = (fb[1] or fb[2]) ~= nil and (fb[1] == nil or idsOut("NpcDB", fb[1], dun))
        and (fb[2] == nil or idsOut("ObjectDB", fb[2], dun))
      local objs = list(qget("QuestDB", f.id, "objectives")) or NO_LIST
      local te = list(qget("QuestDB", f.id, "triggerEnd"))
      local n = 0
      for _, e in pairs(list(objs[1]) or NO_LIST) do n = n + 1; ok = ok and idsOut("NpcDB", { type(e) == "table" and e[1] }, dun) end
      for _, e in pairs(list(objs[2]) or NO_LIST) do n = n + 1; ok = ok and idsOut("ObjectDB", { type(e) == "table" and e[1] }, dun) end
      for _, e in pairs(list(objs[3]) or NO_LIST) do
        local item = type(e) == "table" and tonumber(e[1])
        if item ~= f.srcItem then
          n = n + 1
          local nd, od = list(qget("ItemDB", item, "npcDrops")), list(qget("ItemDB", item, "objectDrops"))
          ok = ok and (nd or od) ~= nil and (nd == nil or idsOut("NpcDB", nd, dun)) and (od == nil or idsOut("ObjectDB", od, dun))
        end
      end
      for _, e in pairs(list(objs[5]) or NO_LIST) do n = n + 1; ok = ok and type(e) == "table" and idsOut("NpcDB", e[1], dun) end
      if next(list(objs[4]) or NO_LIST) or next(list(objs[6]) or NO_LIST) then n, ok = n + 1, false end
      if te then n = n + 1; ok = ok and outdoors(te[2], dun) end
      f.noObj, f.out = n == 0, ok and true or false
      -- #789: a talk-only breadcrumb whose chain leads into dungeon work stays that dungeon's (1489 -> 1490 -> 914)
      local nq, k = f.out and f.noObj and ((f.nxt ~= 0 and f.nxt) or (f.crumb ~= 0 and f.crumb)), 0
      while nq and k < 6 do
        k = k + 1
        local g = facts(nq)
        if not g then break end
        local tg = tagged(nq)
        if (tg == "dungeon" or (tg == nil and PEN.Dungeon(g))) and not PEN.WorkOutside(g) then f.out = false break end
        nq = (g.nxt ~= 0 and g.nxt) or (g.crumb ~= 0 and g.crumb)
      end
      return f.out
    end
    -- #789: q's ender is the place of its work: the data lists no objective, the ender is outdoors and the log shows no
    -- kill or item objective (an event or object one is met there: 96337's floorboard by its trunk)
    local HUNTED = { monster = true, item = true, reputation = true }
    function Replan.EnderIsPlace(q)
      q = tonumber(q)
      local f = q and facts(q)
      if not (f and PEN.WorkOutside(f) and f.noObj) or DR.SkillObjective(q) then return false end
      local QL = C_QuestLog
      local ok, objs = false, nil
      if QL and QL.GetQuestObjectives then ok, objs = pcall(QL.GetQuestObjectives, q) end
      for _, o in ipairs(ok and type(objs) == "table" and objs or NO_LIST) do
        if type(o) == "table" and HUNTED[o.type] then return false end
      end
      return true
    end
    -- #789: is all of q's known work (objectives and ender) outdoors: then it is no dungeon quest (Dungeon:InsideQuests)
    function Replan.QuestOutside(q)
      local f = facts(tonumber(q) or 0)
      return f and PEN.WorkOutside(f) or false
    end
    -- Is f a dungeon quest (tag: Questie's tag, nil when it has none: then its zone decides), its DingRushDungeons
    -- entry (nil when the zone isn't one), and are you inside that dungeon (sit = DR.Situation()).
    -- #168: PEN.Of prices one you could take by it; the live plan holds one in your log by it.
    function PEN.DungeonOf(f, tag, sit)
      local e = (tag == "dungeon" or tag == nil) and PEN.Dungeon(f) or nil
      if not (tag == "dungeon" or e) then return false end
      if PEN.WorkOutside(f) then return false end -- #789: its objectives and ender are all outdoors
      local inside = sit.instance and ((sit.id and tonumber(e and e.instance) == sit.id) or (e and sit.name == e.name))
      return true, e, inside and true or false
    end
    -- #171: the dungeon quest q is done in (its DingRushDungeons entry) and whether you are inside it; nil when q is
    -- not a dungeon quest or its dungeon is unknown (Dungeon:Redirect, Dungeon:InsertPrep)
    function Replan.QuestDungeon(q)
      q = tonumber(q)
      local f = q and facts(q)
      if not f then return nil end
      local d, e, inside = PEN.DungeonOf(f, tagged(q), DR.Situation())
      if not (d and e) then return nil end
      return e, inside
    end
    local function waitFor(kind, dflt)
      local fn = DR.GroupWait
      if type(fn) == "function" then
        local ok, v = pcall(fn, kind)
        v = ok and tonumber(v)
        if v and v >= 0 then return v end
      end
      return dflt
    end
    -- new #130: the party quest q needs (2..5) or nil: the route's group field, Questie's tag (tag: given, else read),
    -- the quest log's suggestedGroup (not read with noLog: a quest you have not taken), the cMaNGOS group flag
    -- (Waits.GroupNeed, the one rule: its other returns too).
    function Replan.GroupNeedOf(q, tag, noLog)
      local W = DR.Waits
      if not W then return nil end
      local r = DR.Nav and DR.Nav.route
      local qi = q and type(r) == "table" and type(r.quests) == "table" and r.quests[q] or nil
      if tag == nil and q then tag = tagged(q) end
      local sg
      local QL = C_QuestLog
      if q and not noLog and QL and QL.GetLogIndexForQuestID and QL.GetInfo then
        local okI, idx = pcall(QL.GetLogIndexForQuestID, q)
        idx = okI and DR.Plain(idx) or nil
        if idx then
          local okG, info = pcall(QL.GetInfo, idx)
          sg = okG and type(info) == "table" and tonumber(DR.Plain(info.suggestedGroup)) or nil
        end
      end
      local WL = DR.WaitsLearn
      local ln, lw
      if WL and q then ln, lw = WL.Need(q) end
      return W.GroupNeed(q, qi, tag, sg, nil, ln, lw, DR.Nav and DR.Nav.MyLevel and DR.Nav.MyLevel())
    end
    -- Seconds the preferences add to candidate c (negative: a preferred zone), and why (short words).
    -- sit = DR.Situation(). A quest already in your log pays only the zone term: you took it.
    function PEN.Of(c, sit)
      local f = c.f or {}
      local pen, why = 0, nil
      if not c.inLog then
        local prof = PEN.Prof(f)
        if prof and not DR.ProfWanted(prof) then pen, why = pen + PEN.PROF, "profession off" end
        local tag = f.tag
        local dungeon, e, inside = PEN.DungeonOf(f, tag, sit)
        if dungeon then
          if not inside then
            local want = DR.DungeonWanted(e and e.key)
            if sit.party then
              if not want then pen, why = pen + PEN.DUNGEON_PARTY_OFF, "dungeon off" end
            elseif not want then pen, why = pen + PEN.DUNGEON_OFF, "dungeon off"
            elseif DR.Pref("group") ~= "solo" then pen, why = pen + waitFor("dungeon", PEN.DUNGEON_WAIT), "group wait"
            else pen, why = pen + PEN.DUNGEON_SOLO, "solo" end
          end
        else
          -- new #130: the party it needs from every static source (Waits.GroupNeed), not Questie's tag alone
          local need = Replan.GroupNeedOf(c.q, tag or false, true)
          if need then
            if c.q then L.groupSeen = L.groupSeen or {}; L.groupSeen[c.q] = need end
            local D = DR.Duo -- #215: a duo partner heard just now makes a party of 2
            if (tonumber(sit.size) or (sit.party and 2) or 1) < need and not (D and D.GroupMet and D.GroupMet(need)) then
              if DR.Pref("group") ~= "solo" then pen, why = pen + waitFor("group", PEN.GROUP_WAIT), "group wait"
              else pen, why = pen + PEN.GROUP_SOLO, "solo" end
            end
          end
        end
      end
      local avoid, prefer = false, false
      for _, p in ipairs({ c.g or false, c.spot or false, c.t or false }) do
        if p then
          local z = DR.ZonePref(p.map)
          if z < 0 then avoid = true elseif z > 0 then prefer = true end
        end
      end
      if avoid then
        pen, why = pen + PEN.AVOID, why or "zone avoided"
      elseif prefer then
        pen, why = pen - min(PEN.PREFER_MAX, PEN.PREFER * max(0, c.sec or 0)), why or "zone preferred"
      end
      return pen, why
    end

    -- #153: the locals the later parts use (each re-localizes them from Replan._)
    Replan._.K, Replan._.EVENT_SORT, Replan._.ELLIPSIS, Replan._.L = K, EVENT_SORT, ELLIPSIS, L
    Replan._.yTravel, Replan._.deepHooks, Replan._.CMP, Replan._.CHORE = yTravel, deepHooks, CMP, CHORE
    Replan._.qget, Replan._.questie, Replan._.areaUi, Replan._.list = qget, questie, areaUi, list
    Replan._.pause, Replan._.NET, Replan._.netYd, Replan._.seaYd, Replan._.overSea = pause, NET, netYd, seaYd, overSea
    Replan._.nearest, Replan._.friendly, Replan._.nearestOf, Replan._.facts = nearest, friendly, nearestOf, facts
    Replan._.zoneMapOf, Replan._.unplaced, Replan._.tagged, Replan._.pvpQuest = zoneMapOf, unplaced, tagged, pvpQuest
    Replan._.PEN = PEN
  end
end
