-- The live router's place gate (GUARD, #153): the mobs guarding a quest's objects and places, the hold words, the
-- gates a planned quest pays as a price (#295) and the gate of a live candidate (Replan.LiveGuard).
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Replan = DR.Replan
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
-- the earlier parts' locals (Replan._)
local K, L, qget = Replan._.K, Replan._.L, Replan._.qget
local areaUi, list, pause = Replan._.areaUi, Replan._.list, Replan._.pause
local PEN, COST = Replan._.PEN, Replan._.COST
do
  do
    -- #131: the mobs guarding a quest object: hostile mobs within their aggro reach (20 yd + 1 per level above you, 5-45,
    -- + GUARD.PATH) or named by the quest within GUARD.CAVE_YD. Each must be beatable (tools/cost.py guard_cost: G2, G7) or
    -- patrol away (at most GUARD.WAIT_SHARE of its waypoints in reach). A K.RED quest is routed only with a reason.
    local GUARD = { CAVE_YD = 120, PATH = 5, WAIT_SHARE = 0.5, LEVELS = 63, BOX = 15 }
    Replan.LIVE_GUARD = GUARD
    -- new #115: an NPC with a quest role or a service is a person, not a camp's mob, whatever its faction flag says (Neeru
    -- Fireblade, Carendin Halgar, Elder Mistpaw)
    function GUARD.HasRole(id)
      local qs, qe = qget("NpcDB", id, "questStarts"), qget("NpcDB", id, "questEnds")
      if type(qs) == "table" and next(qs) ~= nil then return true end
      if type(qe) == "table" and next(qe) ~= nil then return true end
      local fl = tonumber(qget("NpcDB", id, "npcFlags"))
      return fl ~= nil and fl > 0
    end
    -- new #115: how many spawns an NPC has (a camp's mob is placed many times; a named or summoned one has one)
    function GUARD.SpawnCount(id)
      local t = qget("NpcDB", id, "spawns")
      local n = 0
      for _, pts in pairs(type(t) == "table" and t or NO_LIST) do
        if type(pts) == "table" then n = n + #pts end
      end
      return n
    end
    -- hostile NPCs by UiMap { [map] = { {id, lo, hi, elite, name} } }, built once in slices. pz: the pause of a job
    -- outside the plan's coroutine (#123: Gather's), else the plan's
    function GUARD.Index(pz)
      pz = pz or pause
      local Nd = _G.NpcDB
      if L.guardIdx and L.guardDB == Nd then return L.guardIdx end
      local idx = {}
      if type(Nd) == "table" and type(Nd.GetAllIds) == "function" then
        local okI, ids = pcall(Nd.GetAllIds)
        for k, id in ipairs(okI and type(ids) == "table" and ids or NO_LIST) do
          -- hostile: no faction it is friendly to (Questie's nil), or not yours ("AH" neutral beasts don't attack); #109: the
          -- rule of DR.IsHostileNPC (a neutral town's guard is not hostile)
          local fr = qget("NpcDB", id, "friendlyToFaction")
          local hostile = not (type(fr) == "string" and fr ~= "" and fr:find(L.side or "A", 1, true))
          local lo, hi
          if hostile then
            lo, hi = tonumber(qget("NpcDB", id, "minLevel")), tonumber(qget("NpcDB", id, "maxLevel"))
            hi = hi or lo
            if DR.IsHostileNPC and not (type(fr) == "string" and fr ~= "") then
              hostile = DR.IsHostileNPC(id, DR.HostileInfo(fr, nil, lo, hi), L.side or "A")
            end
          end
          if hostile then
            local zone = tonumber(qget("NpcDB", id, "zoneID"))
            local ui = hi and hi > 1 and hi <= GUARD.LEVELS and zone and zone > 0 and areaUi(zone)
            if ui then
              local rank = tonumber(qget("NpcDB", id, "rank")) or 0
              local list = idx[ui] or {}
              idx[ui] = list
              list[#list + 1] = { id = id, lo = lo or hi, hi = hi, elite = rank == 1 or rank == 2 or rank == 3,
                name = qget("NpcDB", id, "name"), fr = (type(fr) == "string" and fr ~= "") and fr or nil, rank = rank }
            end
          end
          if k % 50 == 0 then pz() end
        end
      end
      L.guardIdx, L.guardDB = idx, Nd
      return idx
    end
    -- yards from pt to the nearest spawn (or waypoint) of `field` on pt's map; the share of waypoints within r when given
    local gtmp = {}
    local nearNow
    -- #724: the yards from an object's spawn to a guard's spawns are the data's: kept across plans (the same 460 a plan),
    -- for this NpcDB, PointDistance and GUARD.BOX; NEAR_MEMO_N entries, then again from empty
    local NEAR_MEMO_N, nearM = 20000, nil
    function GUARD.Near(id, field, pt, r)
      if r or field ~= "spawns" or type(pt) ~= "table" then return nearNow(id, field, pt, r) end
      local Nd, PD = _G.NpcDB, DR.Nav.PointDistance
      local M = nearM
      if not M or M.db ~= Nd or M.pd ~= PD or M.box ~= GUARD.BOX or M.n >= NEAR_MEMO_N then
        M = { db = Nd, pd = PD, box = GUARD.BOX, n = 0 }
        nearM = M
      end
      local byX = M[pt.map]
      if not byX then byX = {}; M[pt.map] = byX end
      local byY = byX[pt.x]
      if not byY then byY = {}; byX[pt.x] = byY end
      local e = byY[pt.y]
      if not e then e = {}; byY[pt.y] = e end
      local d = e[id]
      if d == nil then
        d = nearNow(id, field, pt) or false
        e[id], M.n = d, M.n + 1
      end
      return d or nil
    end
    function nearNow(id, field, pt, r)
      local t = qget("NpcDB", id, field)
      if type(t) ~= "table" then return nil end
      local PD = DR.Nav.PointDistance
      local best, n, nin = nil, 0, 0
      for area, pts in pairs(t) do
        if areaUi(area) == pt.map and type(pts) == "table" then
          gtmp.map = pt.map
          -- spawns: { {x, y} }; waypoints: { { {x, y}, ... } } (one list per path)
          local paths = (field == "waypoints") and pts or { pts }
          for _, path in ipairs(paths) do
            for _, q in ipairs(type(path) == "table" and path or NO_LIST) do
              local x, y = type(q) == "table" and tonumber(q[1]), type(q) == "table" and tonumber(q[2])
              -- a cheap box first (GUARD.BOX map percent): most of a zone's spawns are far away
              if x and y and x >= 0 and y >= 0 and (r or math.abs(x - pt.x) <= GUARD.BOX and math.abs(y - pt.y) <= GUARD.BOX) then
                gtmp.x, gtmp.y = x, y
                local d = PD(pt, gtmp)
                if d then
                  n = n + 1
                  if r and d <= r then nin = nin + 1 end
                  if not best or d < best then best = d end
                end
              end
            end
          end
        end
      end
      return best, n > 0 and nin / n or nil
    end
    -- new #115: every spawn of NPC id within r yd of pt (on pt's map): { {d, x, y} }, into out (cleared) when given (#200)
    function GUARD.Dists(id, pt, r, out)
      local t = qget("NpcDB", id, "spawns")
      if out then for i = #out, 1, -1 do out[i] = nil end else out = {} end
      if type(t) ~= "table" then return out end
      local PD = DR.Nav.PointDistance
      for area, pts in pairs(t) do
        if areaUi(area) == pt.map and type(pts) == "table" then
          gtmp.map = pt.map
          for _, q in ipairs(pts) do
            local x, y = type(q) == "table" and tonumber(q[1]), type(q) == "table" and tonumber(q[2])
            if x and y and x >= 0 and y >= 0 and math.abs(x - pt.x) <= GUARD.BOX and math.abs(y - pt.y) <= GUARD.BOX then
              gtmp.x, gtmp.y = x, y
              local d = PD(pt, gtmp)
              if d and d <= r then out[#out + 1] = { d, x, y } end
            end
          end
        end
      end
      return out
    end
    -- Can objects `objs` ({ {id, p = {map, x, y}} }) of quest q be looted at `level`? -> ok, reason ("you only loot the X:
    -- kill Y (level 11 elite) first"), or false and the guard's name
    function GUARD.Check(q, objs, level)
      local cost = { sec = 0, risk = 0, xp = 0 } -- #129: the guards you kill or wait for are part of the visit
      local text = ""
      for _, line in pairs(list(qget("QuestDB", q, "objectivesText")) or NO_LIST) do
        if type(line) == "string" then text = text .. " " .. line:lower() end
      end
      local idx = GUARD.Index()
      local why
      for _, o in ipairs(objs or NO_LIST) do
        local oname = qget("ObjectDB", o.id, "name")
        oname = type(oname) == "string" and oname or "object"
        local what = (oname:find("'s ", 1, true) and "you only loot " or "you only loot the ") .. oname
        if o.explore then what = "you only walk to " .. tostring(o.explore) end -- #115
        local top
        for _, g in ipairs(idx[o.p.map] or NO_LIST) do
          local name = type(g.name) == "string" and g.name:lower() or nil
          local owner = name and #name >= 4 and text:find(name, 1, true) ~= nil
          local d = GUARD.Near(g.id, "spawns", o.p)
          local reach = max(5, min(45, 20 + (g.hi - level))) + GUARD.PATH
          if d and (d <= reach or (owner and d <= GUARD.CAVE_YD)) then
            local beat = g.hi <= level + K.RED and (not g.elite or g.hi <= level)
            local how = beat and "kill" or nil
            if not beat then
              local _, share = GUARD.Near(g.id, "waypoints", o.p, owner and GUARD.CAVE_YD or reach)
              if share and share <= GUARD.WAIT_SHARE then how = "wait" end
            end
            if not how then return false, g.name, nil, g.elite and g.hi or (g.hi - K.RED) end -- (#232: the level it opens)
            if not top or (how == "wait" and top.how ~= "wait") or g.hi > top.g.hi then
              top = { g = g, how = how, owner = owner }
            end
          end
          pause()
        end
        if top then
          local lv = format("level %d%s", top.g.hi, top.g.elite and " elite" or "")
          if top.how == "wait" then
            why = format("%s: wait for %s to %s", what, tostring(top.g.name), top.owner and "leave the cave" or "walk away")
            cost.sec = cost.sec + COST.WAIT_SEC
          else
            why = format("%s: kill %s (%s) first", what, tostring(top.g.name), lv)
            local sec, pd, xp = COST.Kill(level, top.g.hi, top.g.elite, L.sit and L.sit.size or 1)
            cost.sec, cost.risk, cost.xp = cost.sec + sec, cost.risk + pd, cost.xp + xp
          end
        else
          why = why or (what .. ": no mobs near it")
        end
      end
      return true, why, cost
    end
    -- new #115 (item 21.2): the danger of a PLACE (a giver, a finisher, an object), not only of a quest's objectives.
    GUARD.PLACE_YD, GUARD.FR_YD, GUARD.FR_N, GUARD.SELF_YD, GUARD.CAMP_N = 55, 40, 2, 2, 3
    GUARD.CAMP_SPAWNS = 2 -- a mob placed once is a named or summoned one, not a camp's
    -- #123: kinds placed on one spot (map x, y within STACK_PCT) are one mob there: a summon point or a spawn pool. #250:
    -- 0.011, the same or the adjacent 2-decimal point, so no float rounding decides
    GUARD.STACK_PCT = 0.011
    local placeInfo, distBuf = {}, {} -- (GUARD.Place's one info table for the hostility rule and one Dists list)
    -- #123: the stacking pass over GUARD.Place's kept spawns ({g, d, x, y}): highest level first (then elite, lower id), a
    -- spawn on the spot of a kind already kept is dropped; a kind left with none goes. -> the list
    function GUARD.Unstack(list, spots, pz)
      pz = pz or pause
      table.sort(spots, function(a, b)
        if a.g.hi ~= b.g.hi then return a.g.hi > b.g.hi end
        if (a.g.elite and 1 or 0) ~= (b.g.elite and 1 or 0) then return a.g.elite and true or false end
        if a.g.id ~= b.g.id then return a.g.id < b.g.id end
        return a.d < b.d
      end)
      local kept, gone, n = {}, nil, 0
      for _, s in ipairs(spots) do
        local stacked = false
        for _, k in ipairs(kept) do
          n = n + 1
          if n % 50 == 0 then pz() end
          if k.g ~= s.g and math.abs(k.x - s.x) <= GUARD.STACK_PCT and math.abs(k.y - s.y) <= GUARD.STACK_PCT then
            stacked = true
            break
          end
        end
        if stacked then gone = true else kept[#kept + 1] = s end
      end
      if not gone then return list end
      for _, g in ipairs(list) do g.ds = {} end
      for _, s in ipairs(kept) do s.g.ds[#s.g.ds + 1] = s.d end
      local out
      for _, g in ipairs(list) do if #g.ds > 0 then out = out or {}; out[#out + 1] = g end end
      return out
    end
    -- #123: both indexes are built for this NpcDB (a Place then costs only its point's scan)
    function GUARD.Built()
      local Nd = _G.NpcDB
      return L.guardIdx ~= nil and L.guardDB == Nd and L.guardFr ~= nil and L.guardFrDB == Nd
    end
    -- the friendly NPCs by map (a town's people, for the cluster rule): built on the first Place, never by Index
    function GUARD.FriendlyIdx(pz)
      pz = pz or pause
      local Nd = _G.NpcDB
      if L.guardFr and L.guardFrDB == Nd then return L.guardFr end
      local fidx = {}
      if type(Nd) == "table" and type(Nd.GetAllIds) == "function" then
        local okI, ids = pcall(Nd.GetAllIds)
        for k, id in ipairs(okI and type(ids) == "table" and ids or NO_LIST) do
          local fr = qget("NpcDB", id, "friendlyToFaction")
          -- (#109: the town's own people only; asking the hostility rule for every faction-less NPC would read thousands of levels)
          if type(fr) == "string" and fr ~= "" and fr:find(L.side or "A", 1, true) then
            local zone = tonumber(qget("NpcDB", id, "zoneID"))
            local ui = zone and zone > 0 and areaUi(zone)
            if ui then
              local fl = fidx[ui] or {}
              fidx[ui] = fl
              fl[#fl + 1] = id
            end
          end
          if k % 50 == 0 then pz() end
        end
      end
      L.guardFr, L.guardFrDB = fidx, Nd
      return fidx
    end
    -- A place's camp mobs: friendly to neither faction, no role, placed more than once, no patrol; none when GUARD.FR_N+
    -- friendly NPCs stand within GUARD.FR_YD (a town). -> { {id, hi, elite, name, ds} } within GUARD.PLACE_YD, or nil; kept
    -- per point. #250: who, a person there (Plan.K.placePeople): mobs of its own factionID are its people (Timbermaw Hold).
    function GUARD.Place(pt, pz, who)
      pz = pz or pause
      if type(pt) ~= "table" or not (pt.map and pt.x and pt.y) then return nil end
      local idx = GUARD.Index(pz)
      if L.placeMemoIdx ~= idx then L.placeMemo, L.placeMemoIdx = {}, idx end
      local key = tostring(pt.map) .. ":" .. floor(pt.x * 10) .. ":" .. floor(pt.y * 10) .. (who and (":" .. tostring(who)) or "")
      local kin = who and tonumber(qget("NpcDB", who, "factionID"))
      if kin and kin <= 0 then kin = nil end
      local town = 0
      local m = L.placeMemo[key]
      if m ~= nil then return m or nil end
      local list, spots
      local isHostile = DR.IsHostileNPC -- (#109's one rule, when it is there: a neutral town's guard is not hostile)
      -- #200: the rule's answer kept per mob while the index, the rule and your side hold (asked once, not per point)
      local side = L.side
      if L.placeHostIdx ~= idx or L.placeHostFn ~= isHostile or L.placeHostSide ~= side then
        L.placeHost, L.placeHostIdx, L.placeHostFn, L.placeHostSide = {}, idx, isHostile, side
      end
      local hostC = L.placeHost
      for _, g in ipairs(idx[pt.map] or NO_LIST) do
        -- a camp's mob: no faction, no quest role or service, not a rare (rank 2, 4) and not the NPC standing at the point
        local h = not g.fr and g.rank ~= 2 and g.rank ~= 4
        if h and isHostile then
          h = side and hostC[g.id]
          if h == nil or not side then
            placeInfo.fr, placeInfo.name, placeInfo.hi, placeInfo.lo = g.fr, g.name, g.hi, g.lo
            h = isHostile(g.id, placeInfo, side) and true or false
            if side then hostC[g.id] = h end
          end
        end
        if h then
          local near
          for _, e in ipairs(GUARD.Dists(g.id, pt, GUARD.PLACE_YD, distBuf)) do
            if e[1] >= GUARD.SELF_YD then near = near or {}; near[#near + 1] = e end
          end
          -- (the reads that cost, only for a mob that stands near: a role or service, a single spawn, a patrol)
          local role = near and GUARD.HasRole(g.id)
          if role and who then
            for _, e in ipairs(near) do if e[1] <= GUARD.FR_YD then town = town + 1 break end end
          end
          if near and (role or GUARD.SpawnCount(g.id) < GUARD.CAMP_SPAWNS
            or (type(qget("NpcDB", g.id, "waypoints")) == "table" and next(qget("NpcDB", g.id, "waypoints")) ~= nil)
            or (kin and tonumber(qget("NpcDB", g.id, "factionID")) == kin)) then
            near = nil
          end
          if near then
            local e = { id = g.id, hi = g.hi, elite = g.elite, name = g.name, ds = {} }
            list, spots = list or {}, spots or {}
            list[#list + 1] = e
            for k, s in ipairs(near) do
              e.ds[k] = s[1]
              spots[#spots + 1] = { g = e, d = s[1], x = s[2], y = s[3] }
            end
          end
        end
        pz()
      end
      if list and #spots > 1 then list = GUARD.Unstack(list, spots, pz) end
      if list and town >= GUARD.FR_N then list = nil end
      if list then
        local n = town
        for _, id in ipairs(GUARD.FriendlyIdx(pz)[pt.map] or NO_LIST) do
          local d = GUARD.Near(id, "spawns", pt)
          if d and d <= GUARD.FR_YD and d >= GUARD.SELF_YD then -- (the finisher itself, at the point, is no crowd)
            n = n + 1
            if n >= GUARD.FR_N then list = nil break end
          end
          pz()
        end
      end
      L.placeMemo[key] = list or false
      return list
    end
    -- The level from which the place is no fight above your reach: the highest mob in its aggro reach that is more than G2
    -- (+ a party's 1) above you. -> gate, mob
    function GUARD.PlaceGate(pt, level, pz, who)
      local list = GUARD.Place(pt, pz, who)
      if not list then return nil end
      local bonus = (L.sit and L.sit.size or 1) > 1 and 1 or 0
      -- the mobs of the camp at level lv: more than G2 (+ a party's 1) above lv and within their reach of it
      local function camp(lv)
        local n, top = 0, nil
        for _, g in ipairs(list) do
          if g.hi > lv + COST.G2 + bonus then
            local reach = max(5, min(45, 20 + (g.hi - lv))) + GUARD.PATH
            local inReach = 0
            for _, d in ipairs(g.ds) do if d <= reach then inReach = inReach + 1 end end
            if inReach > 0 then
              n = n + inReach
              if not top or g.hi > top.hi then top = g end
            end
          end
        end
        return n, top
      end
      -- a camp is GUARD.CAMP_N mobs or more in reach (a lone brute at a giver is the zone's, not a camp)
      local n, top = camp(level)
      if n < GUARD.CAMP_N then return nil end
      -- the gate is the first level at which it stops being one, the same from wherever you stand
      for lv = level + 1, 60 do
        if camp(lv) < GUARD.CAMP_N then return lv, top end
      end
      return 60, top
    end
    -- new #115: the level a quest waits for and why ("do at 39"), from the last plan; nil when none. DR.DoAt(q)
    function DR.DoAt(q)
      local r = DR.Nav and DR.Nav.route
      local e = (type(r) == "table" and type(r.later) == "table" and r.later[q]) or (L.later and L.later[q])
      if type(e) == "table" then return e.doAt, e.why end
      return nil
    end
    -- #810: the hold code of a log quest in the last plan (L.held: "deaths", "level", "camp"...), nil when none
    function DR.HeldOf(q) return L.held and L.held[q] or nil end
    -- new #115: does the plan come back to a quest that waits for `doAt`? Yes while the current stay ends at or after that
    -- level (or no plan says otherwise); else the drop advice offers it
    function DR.DoAtReturns(q)
      local doAt = DR.DoAt(q)
      if not doAt then return true end
      local Pl = DR.Plan
      local p = Pl and Pl.Get and Pl.Get()
      if not (p and type(p.stays) == "table" and tonumber(p.cur)) then return true end
      local r = DR.Nav and DR.Nav.route
      local e = (type(r) == "table" and type(r.later) == "table" and r.later[q]) or (L.later and L.later[q])
      local qmap = type(e) == "table" and e.map or nil
      -- the stays AHEAD (and this one): one on the quest's map that ends at or after the level it waits for
      for i = p.cur, #p.stays do
        local st = p.stays[i]
        local leave = st and tonumber(st.leave)
        local near = (not qmap) or i == p.cur or (st.map and Replan.V6 and Replan.V6.NextTo(st.map, qmap))
        if near and (not leave or doAt <= leave) then return true end
      end
      return false
    end

    -- #123: an NPC that stands in for an object of its quest's ends (the same name within GUARD.STANDIN_YD: the "Red Bag"
    -- NPC beside the Red Bag) is judged at the object's place. who: the quest's {npcs, objects}. -> the point, or nil
    GUARD.STANDIN_YD = 10
    function GUARD.StandIn(p, who)
      local objs = p and p.npc and type(who) == "table" and type(who[2]) == "table" and who[2]
      if not (objs and next(objs) ~= nil) then return nil end
      local nname = qget("NpcDB", p.npc, "name")
      if type(nname) ~= "string" then return nil end
      nname = nname:lower()
      local PD = DR.Nav.PointDistance
      for _, id in pairs(objs) do
        local oname = qget("ObjectDB", id, "name")
        local t = type(oname) == "string" and oname:lower() == nname and qget("ObjectDB", id, "spawns")
        for area, pts in pairs(type(t) == "table" and t or NO_LIST) do
          if areaUi(area) == p.map and type(pts) == "table" then
            for _, q in ipairs(pts) do
              local x, y = type(q) == "table" and tonumber(q[1]), type(q) == "table" and tonumber(q[2])
              if x and y then
                local o = { map = p.map, x = x, y = y, object = id }
                local d = PD(p, o)
                if d and d <= GUARD.STANDIN_YD then return o end
              end
            end
          end
        end
      end
      return nil
    end

    -- #123: a hold or gate code in words, for /dr live and the stay ledger. gated: a quest you don't have (L.gated), else
    -- one of your log (L.held). -> text
    local HOLD_WORDS = { place = "its place is not known: it waits until you are in its zone",
      level = "its mobs are above you: it waits for a level", prof = "it waits until you have the mats",
      hard = "its mobs are too far above you", elite = "its elites are too strong for you",
      risk = "its fights would likely kill you", guard = "its object is guarded by a mob you can't get past",
      craft = "you can't make the items it asks for", deaths = "you died on it: it waits until its mobs are nearer your level",
      red = "its fights are well above your level", gate = "a gate keeps it out",
      pvp = "a battleground quest: it needs Marks of Honor, not questing", dungeon = "it waits for its dungeon run",
      deferred = "put off for now (left, or died on): it waits", later = "picked up for a later level",
      low = "far below your level: not worth its time" }
    function Replan.HoldWords(code, q, gated)
      if code == "camp" then
        local n = gated and L.gatedAt and L.gatedAt[q] or (not gated and DR.DoAt(q)) or nil
        local what = gated and "its giver stands in a camp of mobs above you" or "a camp of mobs above you stands at its end"
        return n and format("%s: do it at level %d", what, n) or (what .. ": it waits for a level")
      end
      code = tostring(code)
      local slow = code:match("^slow: (.*)$") -- (#250: every code in words; the level when a gate has one)
      if slow then return "not worth its time: " .. slow end
      local at = gated and L.gatedAt and L.gatedAt[q]
      local w = HOLD_WORDS[code]
      if code == "prof" then w = (L.profWhy and L.profWhy[q]) or w end
      if code == "low" then w = (L.lowWhy and L.lowWhy[q] and ("not worth its time: " .. L.lowWhy[q])) or w end
      if not w then return code end
      return at and format("%s: do it at level %d", w, at) or w
    end

    -- #295: a level or risk gate that a quest the plan holds in this stay pays as a price, not a ban: the gate's
    -- switch (Plan.K) is on, the plan holds q in its current stay, and the realm is not Hardcore. -> true or nil
    local PRICE_K = { hard = "priceHard", red = "priceRed", elite = "priceElite", risk = "priceRisk",
      camp = "pricePlace", death1 = "priceDeath" }
    function GUARD.Priced(c, code)
      local Pl, key = DR.Plan, PRICE_K[code]
      -- (#598: the switch by class and spec, SpecTraits' override table)
      if not (key and c and c.q and Pl and Pl.K and DR.SpecTraits.MyK(key, Pl.K)) or (Pl.rt and Pl.rt.unheld) then return nil end
      if DR.Moves and DR.Moves.Hardcore and DR.Moves.Hardcore() then return nil end
      local p = Pl.Get and Pl.Get()
      if not (p and p.cur and Pl.StayFor) then return nil end
      return Pl.StayFor(p, c.q, "any", p.cur) == p.cur or nil
    end
    -- The death price of a priced gate (#295): r expected deaths at `level`, falling by Model's PD_UP a level, none from
    -- `to` on; x your death factor (COST.DeathF; not with seen), a death at place p (COST.DeathSecAt). -> {lo, r, up, ds, to}
    function GUARD.DeathPrice(level, r, to, p, seen)
      local up = level < COST.PET_LEVEL and COST.PD_UP_LOW or COST.PD_UP
      r = max(0, r or 0) * (seen and 1 or COST.DeathF())
      return { lo = level, r = r, up = up, ds = COST.DeathSecAt(p, level), to = to }
    end
    -- A camp's price: CAMP_PULL fights with its top mob (#678: x your spec's, CAMP_SPEC) until it stops being a camp
    local function campPrice(c, level, top, gt, code, p)
      local _, pd = COST.Raw(level, top.hi, top.elite)
      c.priced = c.priced or code
      local mul = COST.CAMP_SPEC and DR.SpecTraits.MyRiskMul() or 1
      return GUARD.DeathPrice(level, COST.CAMP_PULL * (pd or 0) * mul, gt, p)
    end
    -- The items add() made for a priced quest: optional (exit decides now, later or never), the objective's flat death pen
    -- moved into its level-dependent price, the camp's price on the step that stands in it.
    function GUARD.PriceItems(c, items, n0)
      local ds, paid = COST.DeathSec(), false
      for k = n0 + 1, #items do
        local it = items[k]
        it.opt = true
        if it.rank == 2 and c.dr and not paid and not (it.s and it.s.craft) then -- once, on the first (the kill)
          paid = true
          it.pen, it.dr, it.riskP = (it.pen or 0) - (it.rpen or ((it.s and it.s.risk) or 0) * ds), c.dr, c.riskP
        elseif it.rank == 3 and c.drT then it.dr = c.drT
        elseif it.rank == 1 and c.drG then it.dr = c.drG end
        if it.s and not it.s.why then it.s.why = format("a risk priced, not a ban (%s)", tostring(c.priced)) end
      end
    end

    -- The gate of a live candidate: guards of its objects, then the red-quest rule. -> ok, why
    function GUARD.Gate(c, level)
      local ok, why = true, nil
      -- new #115: the danger of the places: the giver (a quest you don't have is not taken into a camp) and the finisher (its
      -- turn-in waits: c.placeGate); a done quest of your log whose only step is there is held ("camp"). c.doAt: the level
      -- from which every gate below passes (#123: the latest, nothing kept from an earlier call)
      c.placeGate, c.placeWhy, c.placeTop, c.doAt, c.waitAt = nil, nil, nil, nil, nil
      c.priced, c.dr, c.drT, c.drG, c.riskP = nil, nil, nil, nil, nil -- (#295: the gates this quest pays as a price)
      local placeOn = DR.Plan and DR.Plan.K and DR.Plan.K.placeGate
      -- (#123: an NPC that stands in for an object of the quest is judged at the object; #250: a person too with
      -- Plan.K.placePeople)
      local people = placeOn and DR.Plan.K.placePeople
      local tp = placeOn and c.t and (c.t.object and c.t or GUARD.StandIn(c.t, c.f and c.f.fb) or (people and c.t.npc and c.t))
      if tp then
        local gt, top = GUARD.PlaceGate(tp, level, nil, tp == c.t and not c.t.object and c.t.npc or nil)
        if gt and gt > level and GUARD.Priced(c, "camp") then
          c.drT = campPrice(c, level, top, gt, "camp", tp)
        elseif gt and gt > level then
          c.placeGate, c.placeTop = gt, tostring(top.hi) .. (top.elite and " elite" or "")
          c.placeWhy = format("a camp of level %s mobs stands at it: back at %d", c.placeTop, gt)
          c.doAt = gt
          if c.done and c.inLog then return false, nil, "camp" end
        end
      end
      local gp = placeOn and c.g and not c.inLog and (c.g.object and c.g or GUARD.StandIn(c.g, c.f and c.f.sb)
        or (people and c.g.npc and c.g))
      if gp then
        local gt, top = GUARD.PlaceGate(gp, level, nil, gp == c.g and not c.g.object and c.g.npc or nil)
        if gt and gt > level and GUARD.Priced(c, "camp") then c.drG = campPrice(c, level, top, gt, "camp", gp)
        elseif gt and gt > level then c.doAt = max(c.doAt or 0, gt) return false, nil, "camp" end
      end
      if c.craftNo and not c.done then return false, nil, "craft" end -- #160: you can't make its items
      -- new #131: a Camping 101 quest you have not taken is not steered while its crafts to 20 can't be made
      if not c.inLog and not c.done and c.f and type(c.f.name) == "string" and c.f.name:find("^Camping 101: ")
        and DR.ProfGate and DR.ProfGate.HoldFor then
        local prof = PEN.Prof(c.f)
        if prof and DR.ProfGate.HoldFor(prof, DR.ProfGate.CAMPING_TARGET) then return false, nil, "prof" end
      end
      if c.objs and #c.objs > 0 and not c.done then
        local g, open
        ok, why, g, open = GUARD.Check(c.q, c.objs, level)
        if not ok then c.waitAt = open return false, nil, "guard" end
        if g and not c.guarded and (g.sec > 0 or g.risk > 0) then -- once per detail()
          c.guarded = true
          local gr = g.risk * DR.SpecTraits.MyRiskMul() -- (#590: the risk counted is the risk priced)
          c.work, c.risk, c.kxp = (c.work or 0) + g.sec, (c.risk or 0) + gr, (c.kxp or 0) + g.xp
          c.val = (c.xp or 0) + c.kxp
          c.sec = (c.sec or 0) + g.sec + COST.RiskSec(gr, c.spot, level)
        end
      end
      -- #129: the planner's hard gates on the mobs themselves (G2, G7, G3), when NpcDB knows their level, and your deaths on it
      local est = c.est
      local kp -- (#295: a gate on the quest's kills priced: hard, elite, risk, red)
      if est and not c.done then
        local size = L.sit and L.sit.size or 1
        if est.known and (not c.inLog or (DR.Plan and DR.Plan.K and DR.Plan.K.inLogLevel)) then -- new #115: part 2
          -- one that passes within COST.GATE_AHEAD levels is taken now and done at that level (c.gate)
          local bonus = size > 1 and 1 or 0
          local gate
          -- (#295: a gate the plan's quest pays as a price sets no "do at" and no wait: c.dr below)
          if est.hi and est.hi > level + COST.G2 + bonus then
            gate = est.hi - COST.G2 - bonus
            if GUARD.Priced(c, "hard") then gate, c.priced, kp = nil, c.priced or "hard", true
            elseif gate > level + COST.GATE_AHEAD then c.doAt = max(c.doAt or 0, gate) return false, nil, "hard" end
          end
          if est.elite then
            local _, pd = COST.Kill(level, est.hi or level, true, size)
            if pd > COST.G7 and GUARD.Priced(c, "elite") then c.priced, kp = c.priced or "elite", true
            elseif pd > COST.G7 then c.doAt = max(c.doAt or 0, level + COST.GATE_AHEAD + 1) return false, nil, "elite" end
          end
          local risk = c.risk or 0
          if risk > COST.G3 then
            local up, g, r0 = level < COST.PET_LEVEL and COST.PD_UP_LOW or COST.PD_UP, level, risk
            while risk > COST.G3 and g < level + COST.GATE_AHEAD do g, risk = g + 1, risk / up end
            -- #590: within GATE_AHEAD, past RISK_NOW deaths it is done at g as off (priced now, the search drops it)
            if (risk > COST.G3 or r0 <= COST.RISK_NOW) and GUARD.Priced(c, "risk") then
              c.priced, kp, c.riskP = c.priced or "risk", true, true -- (#657: the stage search must find it pays)
            elseif risk > COST.G3 then c.doAt = max(c.doAt or 0, level + COST.GATE_AHEAD + 1) return false, nil, "risk"
            else gate = max(gate or 0, g) end
          end
          c.gate = gate
        end
        if COST.Deaths(c.q, level) >= COST.DEATH_N then return false, nil, "deaths" end
        -- #173: you died on it, solo, its mobs DEATH_GAP+ levels up: out (any level of the session) until the gap closes
        local died = L.deaths[c.q]
        if died and (died.n or 0) >= 1 and size <= 1 and est.hi and est.hi >= level + COST.DEATH_GAP then
          if GUARD.Priced(c, "death1") then -- (#295: priced, the deaths seen there at least as likely again)
            c.priced = c.priced or "death1"
            c.dr = GUARD.DeathPrice(level, max((c.risk or 0) * COST.DeathF(), died.n), nil, c.spot, true)
          else
            c.doAt = max(c.doAt or 0, est.hi - COST.DEATH_GAP + 1)
            return false, nil, "deaths"
          end
        end
      end
      local ql = c.f.ql > 0 and c.f.ql or level
      local redPriced = ql > level + K.RED and not c.done and (c.kinds or 0) - (c.craftKinds or 0) > (c.objKinds or 0)
        and GUARD.Priced(c, "red")
      if redPriced then c.priced, kp = c.priced or "red", true end
      if kp and not c.dr then c.dr = GUARD.DeathPrice(level, COST.RiskF(c.risk, c.dmul), nil, c.spot, true) end
      if ql > level + K.RED and not redPriced then
        if c.done then return true, format("level %d quest: its objectives are done", ql) end
        if (c.kinds or 0) - (c.craftKinds or 0) > (c.objKinds or 0) then
          c.waitAt = ql - K.RED -- (#232: the level it opens)
          return false, nil, "red" -- fighting well above your level
        end
        why = c.placeWhy and format("level %d quest: its end %s", ql, c.placeWhy)
          or format("level %d quest, but %s", ql, why or "you only talk to its end")
        return true, why
      end
      return true, nil
    end
    Replan.LiveGuard = GUARD.Gate

    -- the locals the later parts use
    Replan._.GUARD = GUARD
  end
end
