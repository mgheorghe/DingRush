-- Replan, part 8/13 (#153): a quest's objectives (spot), named targets, detail, the XP rate.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Router = DR.Router
local Replan = DR.Replan
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
local tremove = table.remove
-- #153: the earlier parts' locals (Router._, Replan._)
local nav, xpFor = Router._.nav, Router._.xpFor
local QSTEP, travelSec, K, L, yTravel = Replan._.QSTEP, Replan._.travelSec, Replan._.K, Replan._.L, Replan._.yTravel
local qget, questie, areaUi, list = Replan._.qget, Replan._.questie, Replan._.areaUi, Replan._.list
local pause, nearest, nearestOf, facts = Replan._.pause, Replan._.nearest, Replan._.nearestOf, Replan._.facts
local seaYd = Replan._.seaYd
local PEN, COST, HUNT, CRAFT, greyUnlock = Replan._.PEN, Replan._.COST, Replan._.HUNT, Replan._.CRAFT, Replan._.greyUnlock
-- the run speed with the player's class factor (#611)
local function footRun() return COST.RUN * (DR.SpeedMod and DR.SpeedMod.Own() or 1) end
do
  do
    -- Where quest q's objectives are (nearest ref), their seconds, mobs, kinds; ex: its explore {name, p}; crafts (#160,
    -- not in sec); parts: each objective's hunt facts (new #45), for /dr why; huntAts: the hunts' chosen camps (#363,
    -- HUNT.PICK_CAMP). via (#736): where you are, when ref is a log quest's turn-in (the pick's walk ends there).
    local function spot(q, f, ref, level, via)
      local objs = qget("QuestDB", q, "objectives")
      local best, bestD, mobs, kinds, sec, kills = nil, nil, {}, 0, 0, 0
      local crafts
      local loot, objKinds = {}, 0 -- #131: the objects to loot, nearest spawn to ref, for the guard check
      local near = { NpcDB = {}, ObjectDB = {} } -- new #45: the nearest spawn of each target (take)
      local parts = {}
      local function addObj(id)
        local p = near.ObjectDB[id] or nearest("ObjectDB", id, ref)
        if p then loot[#loot + 1] = { id = id, p = { map = p.map, x = p.x, y = p.y } } end
      end
      local own = {}
      if type(objs) == "table" then
        for _, e in pairs(list(objs[1]) or NO_LIST) do
          if type(e) == "table" and type(e[1]) == "number" then own[e[1]] = true end
        end
        for _, e in pairs(list(objs[3]) or NO_LIST) do
          local item = type(e) == "table" and e[1]
          if type(item) == "number" then
            for _, npc in pairs(list(qget("ItemDB", item, "npcDrops")) or NO_LIST) do
              if type(npc) == "number" then own[npc] = true end
            end
          end
        end
        for _, e in pairs(list(objs[5]) or NO_LIST) do
          if type(e) == "table" and type(e[1]) == "table" then
            for _, npc in pairs(e[1]) do if type(npc) == "number" then own[npc] = true end end
          end
        end
      end
      local function nearestOfIds(db, ids)
        local bp, bd
        for _, id in ipairs(ids) do
          local p = near[db][id]
          if p and (not bd or p.d < bd) then bp, bd = p, p.d end
        end
        return bp
      end
      -- #129: n kills of these mobs, priced by their level and rank (COST.Kill); a mob NpcDB has no level for counts at
      -- the quest's level. est: expected deaths, kill XP, the highest mob level. hunts go to HUNT.Hunt below (new #45),
      -- where the objectives on the same mobs share their kills.
      local est = { risk = 0, kxp = 0, elite = false, known = false }
      local party = L.sit and L.sit.size or 1
      local hunts = {}
      local function fight(ids, n, part)
        -- #655: p(death) is the per-mob mean x your spec's (COST.MobsPD, the premise world's too); seconds, XP at the mean level
        local mpd, k, ml, elite, top = COST.MobsPD(level, ids, party)
        if top and (not est.hi or top > est.hi) then est.hi = top end
        if k == 0 then ml = f.ql > 0 and f.ql or level else est.known = true end
        if elite then est.elite = true end
        local s1, pd, xp = COST.Kill(level, ml, elite, party)
        pd = mpd or pd * DR.SpecTraits.MyRiskMul()
        hunts[#hunts + 1] = { ids = ids, k = n, s1 = s1, pd = pd, xp = xp, part = part }
        if part then
          part.ids = part.ids or ids -- new #127: the mobs it kills (the pack credit, Search.lua; the folds)
          parts[#parts + 1] = part
        end
      end
      local staged = 0
      local function use(ids, n, part)
        local T, _, h = HUNT.Hunt("ObjectDB", ids, n, HUNT.USE_SEC, nearestOfIds("ObjectDB", ids))
        if not T then T = n * K.USE_SEC end
        part.sec, part.kills = T, 0
        if h then part.camps, part.how, part.spawns, part.wait = h.camps, h.how, h.n, h.wait end
        parts[#parts + 1] = part
        return T
      end
      -- QuestieDB has no counts: the numbers in the objective text ("kill 6 Troggs and 6 Burly
      -- Troggs", "8 pieces of Tough Wolf Meat") give the usual one
      local KILLS, ITEMS = K.KILLS, K.ITEMS
      local sum, cnt = 0, 0
      local lines = {}
      for _, line in pairs(list(qget("QuestDB", q, "objectivesText")) or NO_LIST) do
        if type(line) == "string" then
          lines[#lines + 1] = line:lower()
          for num in line:gmatch("%d+") do
            local v = tonumber(num)
            if v and v >= 1 and v <= K.MAX_COUNT then sum, cnt = sum + v, cnt + 1 end
          end
        end
      end
      if cnt > 0 then KILLS, ITEMS = sum / cnt, sum / cnt end
      -- new #45: how many of an objective (slot: QuestieDB's objectives slot, id: its target): the data plugin's counts
      -- (quest.objCounts, the planner's: tools/plugin.py), else the objective text's (HUNT.Count), else the usual one
      local oc = qget("QuestDB", q, "objCounts")
      oc = type(oc) == "table" and oc or nil
      local function countOf(slot, id, name, dflt)
        local t = oc and oc[slot]
        local v = type(t) == "table" and tonumber(t[id])
        if v and v >= 1 then return v end
        return HUNT.Count(lines, name, dflt)
      end
      local function nm(db, id)
        local v = qget(db, id, "name")
        return type(v) == "string" and v or nil
      end
      -- #363: with HUNT.PICK_CAMP a mob's nearest spawn is not the place: its hunt's chosen camp is (below)
      local pickOn = HUNT.PICK_CAMP
      local function take(db, id)
        local p, d = nearest(db, id, ref)
        if p and (not bestD or d < bestD) and not (pickOn and db == "NpcDB") then best, bestD = p, d end
        if p and near[db] then near[db][id] = { map = p.map, x = p.x, y = p.y, d = d } end
        return p ~= nil, d
      end
      -- #129: the sources of one objective you will fight: the nearest and those within K.SRC_YD of it (wolf meat drops
      -- off level 1 and level 9 wolves; you hunt the ones here). With yd (new #45), a hunt longer than its first camp
      -- also goes on to the sources within yd at most HUNT.SRC_LEVELS above the ones here.
      local function nearSet(src, yd)
        local dmin
        for _, e in ipairs(src) do if not dmin or e[2] < dmin then dmin = e[2] end end
        local ids, top = {}, nil
        for _, e in ipairs(src) do
          if e[2] <= dmin + K.SRC_YD then
            ids[#ids + 1] = e[1]
            local _, hi = COST.Mob(e[1])
            if hi and (not top or hi > top) then top = hi end
          end
        end
        if yd and yd > K.SRC_YD then
          for _, e in ipairs(src) do
            if e[2] > dmin + K.SRC_YD and e[2] <= dmin + yd then
              local _, hi = COST.Mob(e[1])
              if top and hi and hi <= top + HUNT.SRC_LEVELS then ids[#ids + 1] = e[1] end
            end
          end
        end
        return ids
      end
      if type(objs) == "table" then
        for _, e in pairs(list(objs[1]) or NO_LIST) do
          if type(e) == "table" and type(e[1]) == "number" then
            if take("NpcDB", e[1]) then mobs[#mobs + 1] = e[1] end
            local name = nm("NpcDB", e[1])
            local n = countOf(1, e[1], name, KILLS)
            fight({ e[1] }, n, { kind = "kill", name = name or "mob", n = n })
            kinds = kinds + 1
          end
        end
        for _, e in pairs(list(objs[2]) or NO_LIST) do
          if type(e) == "table" and type(e[1]) == "number" then
            kinds = kinds + 1
            if take("ObjectDB", e[1]) then addObj(e[1]) objKinds = objKinds + 1 end
            local name = nm("ObjectDB", e[1])
            local n = countOf(2, e[1], name, K.USES)
            sec = sec + use({ e[1] }, n, { kind = "object", name = name or "object", n = n })
          end
        end
        for _, e in pairs(list(objs[3]) or NO_LIST) do
          local item = type(e) == "table" and e[1]
          if type(item) == "number" and item ~= f.srcItem then
            local got, fromObj, k = false, false, 0
            local b0, d0, m0, l0 = best, bestD, #mobs, #loot
            local src = {}
            local nd = list(qget("ItemDB", item, "npcDrops")) or {}
            local skip = HUNT.NotSources(nd, f, list(qget("ItemDB", item, "objectDrops"))) or {} -- new #107
            for _, v in pairs(list(qget("ItemDB", item, "vendors")) or NO_LIST) do skip[v] = true end -- #362: bought, not hunted
            for _, npc in pairs(nd) do
              k = k + 1
              if k > K.SRC_MAX then break end
              local has, dn = false, nil
              if type(npc) == "number" and not skip[npc] then has, dn = take("NpcDB", npc) end
              if has then
                got = true
                mobs[#mobs + 1] = npc
                src[#src + 1] = { npc, dn }
              end
            end
            -- QuestieDB lists random-loot chests among an item's objects: no place to go for it when a recipe (CRAFT.Made)
            -- or another object gives it.
            local made = not got and CRAFT.Made(item)
            local drops = list(qget("ItemDB", item, "objectDrops")) or {}
            local noChest = made
            if not noChest then
              k = 0
              for _, o in pairs(drops) do
                k = k + 1
                if k > K.SRC_MAX then break end
                if type(o) == "number" and not CRAFT.Chest(o) then noChest = true break end
              end
            end
            k = 0
            local objIds = {}
            for _, o in pairs(drops) do
              k = k + 1
              if k > K.SRC_MAX then break end
              if type(o) == "number" and not (noChest and CRAFT.Chest(o)) and take("ObjectDB", o) then
                fromObj = true addObj(o)
                objIds[#objIds + 1] = o
              end
            end
            local name = nm("ItemDB", item)
            local n = countOf(3, item, name, ITEMS)
            if got then
              -- new #45: count / p kills of the sources you hunt, p weighted by their spawns in the camp (HUNT.Rate)
              local ids = nearSet(src, HUNT.SRC_YD)
              local p0 = nearestOfIds("NpcDB", ids)
              local g = p0 and HUNT.Geo("NpcDB", ids, p0.map)
              local camp = g and HUNT.Nearest(g, p0)
              local p, psrc = HUNT.Rate(item, ids, camp and camp.ids, q)
              local bs = HUNT.Staged(q, item, n, n / p, ids, name, level, f.ql, party, mobs, m0, loot, l0, parts)
              if bs then
                best, bestD, sec, staged = b0, d0, sec + bs, staged + 1
              else
                fight(ids, n / p, { kind = "drop", name = name or "item", n = n, p = p, src = psrc,
                  ids = HUNT.PackIds(item, ids) })
              end
              kinds = kinds + 1
            elseif fromObj then
              kinds = kinds + 1
              sec = sec + use(objIds, n, { kind = "object", name = name or "item", n = n })
              objKinds = objKinds + 1
            elseif not made and next(list(qget("ItemDB", item, "vendors")) or {}) then
              -- #526: a vendor sells it: the walk to the nearest one and a purchase, not a hunt
              local bv
              for _, v in pairs(list(qget("ItemDB", item, "vendors")) or NO_LIST) do
                if type(v) == "number" then
                  local has, dv = take("NpcDB", v)
                  if has and (not bv or dv < bv) then bv = dv end
                  local pv = has and pickOn and near.NpcDB[v] -- take() leaves a mob's place to its camp; a vendor has none
                  if pv and (not bestD or dv < bestD) then best, bestD = pv, dv end
                end
              end
              if bv then
                local buy = DR.Nodes and DR.Nodes.K and DR.Nodes.K.BUY_SEC or 30
                sec = sec + buy
                parts[#parts + 1] = { kind = "buy", name = name or "item", n = n, sec = buy, kills = 0 }
                kinds = kinds + 1
              end
            elseif made or not next(list(qget("ItemDB", item, "vendors")) or {}) then
              -- #160: no drop, no object, no vendor: a profession makes it (or nothing we know does)
              local cr = CRAFT.Of(q, item, f, ITEMS, ref, level)
              if cr then
                crafts = crafts or {}
                crafts[#crafts + 1] = cr
                kinds = kinds + 1
              end
            end
            pause()
          end
        end
        for _, e in pairs(list(objs[5]) or NO_LIST) do
          if type(e) == "table" and type(e[1]) == "table" then
            local src, all = {}, {}
            for _, npc in pairs(e[1]) do
              if type(npc) == "number" then
                all[#all + 1] = npc
                local has, dn = take("NpcDB", npc)
                if has then
                  mobs[#mobs + 1] = npc
                  src[#src + 1] = { npc, dn }
                end
              end
            end
            local name = type(e[3]) == "string" and e[3] or nm("NpcDB", type(e[2]) == "number" and e[2] or all[1] or 0)
            local n = countOf(5, type(e[2]) == "number" and e[2] or all[1] or 0, name, KILLS)
            fight(#src > 0 and nearSet(src, HUNT.SRC_YD) or all, n, { kind = "kill", name = name or "mob", n = n })
            kinds = kinds + 1
          end
        end
      end
      local te = qget("QuestDB", q, "triggerEnd")
      local ex, exD, exSec
      if type(te) == "table" and type(te[2]) == "table" then
        local N = DR.Nav
        local isEx = N.ExploreKind and N.ExploreKind(te[1]) == "explore"
        kinds, exSec = kinds + 1, isEx and K.EXPLORE_SEC or 20 -- (added to sec after the hunts, as it always was)
        local exP
        for area, pts in pairs(te[2]) do
          local ui = areaUi(area)
          for _, p in ipairs((ui and type(pts) == "table") and pts or NO_LIST) do
            local c = { map = ui, x = type(p) == "table" and tonumber(p[1]), y = type(p) == "table" and tonumber(p[2]) }
            local d = c.x and c.y and N.PointDistance(ref, c)
            if isEx then
              if d and (not exD or d < exD) then exP, exD = c, d end
            elseif d and (not bestD or d < bestD) then best, bestD = c, d end
          end
        end
        if exP then
          ex = { name = N.ExploreName(te[1]), p = exP }
          loot[#loot + 1] = { explore = ex.name, p = exP }
          objKinds = objKinds + 1
        end
      end
      -- #363: a hunt's camp is picked from where you are and on to the open explore point, else the turn-in
      local pick, gpts
      if pickOn and #hunts > 0 then
        -- (the turn-in's look-up must not mark the objectives as placed: nearest() sets spawnSeen)
        local seen0 = Replan._.spawnSeen
        local anchor = ex and not (DR.Nav.ExploreDone and DR.Nav.ExploreDone(q)) and ex.p or via or nearestOf(f.fb, ref)
        Replan._.spawnSeen = seen0
        pick, gpts = { ref = ref, anchors = anchor and { anchor } or nil, via = via }, {}
      end
      local function placeHunt(h, ids, part)
        if not pickOn then return end
        local p = h and h.at or nearestOfIds("NpcDB", ids)
        if p then gpts[#gpts + 1] = { p = p, at = h and h.at, part = part } end
      end
      -- the camp nearest ref is the place when nearer than an object's or a trigger's; the walk from the place to each
      -- other camp goes in sec and its part. -> the chosen camps' spawns (step.huntAt), nil for none
      local function placeHunts(gs)
        local PD, out = DR.Nav.PointDistance, {}
        for _, e in ipairs(gs) do
          local d = PD(ref, e.p) or seaYd(ref, e.p) -- #781: a camp over the sea (drops only there) is still the place
          if d and (not bestD or d < bestD) then best, bestD = { map = e.p.map, x = e.p.x, y = e.p.y }, d end
          if e.at then out[#out + 1] = { map = e.at.map, x = e.at.x, y = e.at.y } end
        end
        for _, e in ipairs(gs) do
          local d = best and PD(best, e.p)
          if d and d > 0 then
            local w = d * COST.PATH_HUNT / footRun()
            sec = sec + w
            if e.part then e.part.sec = (e.part.sec or 0) + w end
          end
        end
        return #out > 0 and out or nil
      end
      -- new #45: the hunts. Objectives whose mobs overlap share their kills (tools/cost.py _hunt): the largest one's,
      -- or the sum over the ones on mobs of their own when that is more; each is priced once, its seconds and kills
      -- shared out by the kills each wanted
      local groups = {}
      for _, h in ipairs(hunts) do
        local into
        for _, g in ipairs(groups) do
          for _, m in ipairs(g) do
            for _, a in ipairs(m.ids) do
              for _, b in ipairs(h.ids) do if a == b then into = g break end end
              if into then break end
            end
            if into then break end
          end
          if into then break end
        end
        if into then into[#into + 1] = h else groups[#groups + 1] = { h } end
      end
      for _, g in ipairs(groups) do
        table.sort(g, function(a, b) return a.k > b.k end)
        local used, dis, sumK, ids, seen = {}, 0, 0, {}, {}
        for _, m in ipairs(g) do
          local free = true
          for _, a in ipairs(m.ids) do if used[a] then free = false break end end
          if free then
            dis = dis + m.k
            for _, a in ipairs(m.ids) do used[a] = true end
          end
          sumK = sumK + m.k
          for _, a in ipairs(m.ids) do if not seen[a] then seen[a] = true; ids[#ids + 1] = a end end
        end
        local lead = g[1]
        local Kg = max(lead.k, dis)
        local T, all, h = HUNT.Hunt("NpcDB", ids, Kg, lead.s1, nearestOfIds("NpcDB", ids), own, nil, pick)
        if not T then T, all = Kg * lead.s1, Kg end
        placeHunt(h, ids, lead.part)
        local pd = h and h.w and COST.MobsPD(level, ids, party, h.w) or lead.pd -- #735: by the kills each id gives
        est.risk, est.kxp = est.risk + all * pd, est.kxp + all * lead.xp
        COST.AddKills(est, ids, h and h.w, all)
        sec, kills = sec + T, kills + all
        for _, m in ipairs(g) do
          local part = m.part
          if part then
            part.sec, part.kills = T * m.k / max(1e-9, sumK), m.k * all / max(1e-9, Kg)
            part.kxp = part.kills * (lead.xp or 0) -- new #127
            if h then part.camps, part.how, part.spawns, part.wait = h.camps, h.how, h.n, h.wait end
          end
        end
      end
      local huntAts = gpts and placeHunts(gpts) or nil
      if #parts > staged then sec = sec + HUNT.SEARCH_SEC end
      if exSec then sec = sec + exSec end
      if ex and not best then best, bestD = ex.p, exD end
      if staged > 0 and not best then best = nearestOf(f.fb, ref) end -- #483
      -- new #115: nothing placed by Questie / the data plugin: ATT's objective coordinates
      -- (DingRush_Data/Objectives.lua, built with --with-att) say where the quest's objectives are (an objective
      -- without a coordinate is not in it)
      if not best and not ex and DR.Place then
        local ap, ad = DR.Place.Nearest(q, ref)
        if ap then
          best, bestD = ap, ad
          kinds, sec = kinds + 1, sec + K.ATT_SEC
        end
      end
      return best, sec, mobs, kinds, kills, loot, objKinds, est, ex, crafts, parts, huntAts
    end

    -- The share of a logged quest's objectives still to do (1 when the log can't say).
    local function leftShare(q)
      local objs = C_QuestLog and C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(q)
      local have, need = 0, 0
      for _, o in ipairs(type(objs) == "table" and objs or NO_LIST) do
        local h, nd = tonumber(DR.Plain(o.numFulfilled)), tonumber(DR.Plain(o.numRequired))
        if h and nd and nd > 0 then have, need = have + min(h, nd), need + nd end
      end
      if need <= 0 then return 1 end
      return max(0.1, 1 - have / need)
    end

    -- The respawn wait of q's named-only objectives (Waits.Named, Waits.K.NAMED): kills and items whose QuestieDB sources
    -- could all be named. Cached per quest in L.namedC (keyed by NpcDB and Data.gen); respawns are read at each price
        -- (a route's measured ones change).
    function Replan.NamedPrior(q)
      local W = DR.Waits
      if not W then return 0 end
      local db, dgen = _G.NpcDB, DR.Data and DR.Data.gen
      local C = L.namedC
      if not (C and C.db == db and C.dgen == dgen) then C = { db = db, dgen = dgen, q = {} }; L.namedC = C end
      local e0 = C.q[q]
      if e0 == false then return 0 end
      local PD = DR.Nav.PointDistance
      local function price(e)
        return W.NamedBlend(q, W.Named(e.list, { info = Router.NpcFacts, db = db, dgen = dgen,
          respawn = function(id) return Router:RespawnSec(id) end,
          dist = function(a, b)
            local pa, pb = e.pos[a], e.pos[b]
            return pa and pb and PD(pa, pb) or nil
          end }) or 0) -- #138: and the run logs' waits
      end
      if e0 then return price(e0) end
      local v = false
      local objs = qget("QuestDB", q, "objectives")
      if type(objs) ~= "table" then C.q[q] = false return 0 end
      local function named1(id, n) return W.IsNamed(W.NpcInfo(id, Router.NpcFacts, db, dgen), n, 1, nil) end
      local cands = {}
      for _, e in pairs(list(objs[1]) or NO_LIST) do
        if type(e) == "table" and type(e[1]) == "number" and named1(e[1], 1) then
          cands[#cands + 1] = { ids = { e[1] }, slot = 1, id = e[1], kill = true, p = 1 }
        end
      end
      for _, e in pairs(list(objs[3]) or NO_LIST) do
        local item = type(e) == "table" and e[1]
        if type(item) == "number" then
          local ids, all = {}, true
          for _, npc in pairs(list(qget("ItemDB", item, "npcDrops")) or NO_LIST) do
            if type(npc) == "number" then ids[#ids + 1] = npc end
          end
          for _, npc in ipairs(ids) do if not named1(npc, #ids) then all = false break end end
          if #ids > 0 and all then cands[#cands + 1] = { ids = ids, slot = 3, id = item } end
          pause() -- (the first look at a quest reads its NPCs: the plan's slice budget holds)
        end
      end
      if #cands == 0 then C.q[q] = false return 0 end
      local oc = qget("QuestDB", q, "objCounts")
      oc = type(oc) == "table" and oc or nil
      local lines = {}
      for _, line in pairs(list(qget("QuestDB", q, "objectivesText")) or NO_LIST) do
        if type(line) == "string" then lines[#lines + 1] = line:lower() end
      end
      local list0 = {}
      for _, o in ipairs(cands) do
        local t = oc and oc[o.slot]
        local n = type(t) == "table" and tonumber(t[o.id]) or nil
        if not n then
          local nm = qget(o.slot == 1 and "NpcDB" or "ItemDB", o.id, "name")
          n = HUNT.Count(lines, type(nm) == "string" and nm or nil, o.slot == 1 and K.KILLS or K.ITEMS)
        end
        o.need = n
        if o.slot == 3 then
          local other = next(list(qget("ItemDB", o.id, "objectDrops")) or {}) ~= nil
            or next(list(qget("ItemDB", o.id, "vendors")) or {}) ~= nil
          if not other then
            o.p = HUNT.Rate(o.id, o.ids, nil, q)
            list0[#list0 + 1] = o
          end
          pause()
        else
          list0[#list0 + 1] = o
        end
      end
      if #list0 > 0 then
        local pos = {}
        for _, o in ipairs(list0) do
          for _, id in ipairs(o.ids) do
            if pos[id] == nil then
              pos[id] = false
              for area, pts in pairs(list(qget("NpcDB", id, "spawns")) or NO_LIST) do
                local p1 = type(pts) == "table" and pts[1]
                local ui = type(p1) == "table" and areaUi(area)
                if ui and tonumber(p1[1]) and tonumber(p1[2]) then
                  pos[id] = { map = ui, x = tonumber(p1[1]), y = tonumber(p1[2]) }
                  break
                end
              end
            end
          end
        end
        v = { list = list0, pos = pos }
      end
      C.q[q] = v
      return v and price(v) or 0
    end

    -- Fill in a candidate: the objective spot, the turn-in, XP and the seconds it takes from its
    -- giver (or from `from` for a quest in the log).
    local function detail(c, from, level)
      local f = c.f
      local walk = (c.g and from and not c.inLog) and yTravel(from, c.g) or 0 -- (new #61: to the giver)
      from = c.g or from
      c.guarded, c.est, c.gate, c.crafts, c.craftNo, c.craftKinds = nil, nil, nil, nil, nil, nil
      c.hunt, c.estText, c.retakeWait, c.huntAt = nil, nil, nil, nil
      if not c.done then
        local ti = HUNT.LOG_TURNIN and c.inLog and from and nearestOf(f.fb, from) or nil -- #736: hunted on the way to it
        Replan._.spawnSeen = false
        c.spot, c.work, c.mobs, c.kinds, c.kills, c.objs, c.objKinds, c.est, c.explore, c.crafts, c.hunt, c.huntAt =
          spot(c.q, f, ti or from, level, ti and from or nil)
        c.hasSpawns = Replan._.spawnSeen
        if not (c.spot or c.explore) and Replan.EnderIsPlace(c.q) then -- #789: no objective in the data: go to the ender
          c.spot = nearestOf(f.fb, from)
          c.hasSpawns = c.spot ~= nil or c.hasSpawns
        end
        if c.explore and c.inLog and DR.Nav.ExploreDone(c.q) then -- #115: explored already
          local p = c.explore.p
          c.explore, c.kinds, c.objKinds, c.work = nil, c.kinds - 1, c.objKinds - 1, c.work - K.EXPLORE_SEC
          for k = #c.objs, 1, -1 do if c.objs[k].explore then tremove(c.objs, k) end end
          if c.spot == p then c.spot = nil end
        end
        local share = 1
        if c.inLog then
          share = leftShare(c.q)
          c.work, c.kills = c.work * share, c.kills * share
          c.est.risk, c.est.kxp = c.est.risk * share, c.est.kxp * share
          if c.kinds == 0 then c.kinds, c.work = 1, 120 end -- in the log and not done: something is left
        end
        c.estText = HUNT.Text(c.hunt, share) -- new #45: what the objectives take, for /dr why
        c.huntShare = share -- new #127 (HUNT.ByMob)
        -- #160: the crafts take their own time (each one's count is what the log still wants); the first one
        -- you can't make says why the quest waits (GUARD.Gate "craft")
        c.craftNo, c.craftKinds = nil, c.crafts and #c.crafts or 0
        for _, cr in ipairs(c.crafts or NO_LIST) do
          c.work = c.work + (cr.sec or 0)
          if cr.can and not cr.buy and not c.craftNo then c.craftNo = cr.can end -- (new #29: bought, it doesn't wait)
        end
        -- #129: a camp found contested this session on a plan made in the game (Router:Contested keys it by quest)
        -- takes COST.CONTEST times its work
        local R = DR.Router
        local cc = R and R.session and R.session.contest and R.session.contest[-c.q]
        if cc and cc.on then c.work, c.contested = (c.work or 0) * COST.CONTEST, true end
        -- #161: a named target that wasn't up when its spawn points were searched: the respawn wait
        if cc and not cc.on and cc.wait and R.NamedWait then
          c.namedWait = R:NamedWait(cc)
          c.work = (c.work or 0) + c.namedWait
        end
        -- new #61: taken again after a fail: an escort's NPC respawns first (what the walk there doesn't cover)
        local rw = not c.inLog and Replan.RetakeWait(c.q, walk) or 0
        if rw > 0 then c.retakeWait, c.work = rw, (c.work or 0) + rw end
        -- new #130: an escort's first accept waits for its NPC (out with another player); a named-only objective waits
        -- for its respawns (not when this session measured that wait: c.namedWait)
        c.escortWait, c.namedPrior = nil, nil
        local W = DR.Waits
        if W then
          if f.escort == nil then f.escort = W.IsEscort(c.q, Replan.IsEscortEvent) end
          if f.escort and not c.inLog and rw <= 0 and type(f.sb) == "table" and type(f.sb[1]) == "table" and #f.sb[1] > 0
            and not PEN.DungeonOf(f, f.tag, L.sit or DR.Situation()) then
            c.escortWait = W.Escort(c.q)
            c.work = (c.work or 0) + c.escortWait
          end
          if W.K.NAMED and not c.namedWait and not f.escort then
            local nw = Replan.NamedPrior(c.q) * share
            if nw > 0 then c.namedPrior, c.work = nw, (c.work or 0) + nw end
          end
          local words = {}
          if c.escortWait then words[#words + 1] = format("waits ~%d min for the escort's NPC", max(1, floor(c.escortWait / 60 + 0.5))) end
          if c.namedPrior then words[#words + 1] = format("~%d min of respawns (named target)", max(1, floor(c.namedPrior / 60 + 0.5))) end
          if #words > 0 then
            c.estText = (c.estText and (c.estText .. "; ") or "") .. table.concat(words, "; ")
          end
        end
      end
      c.t = nearestOf(f.fb, c.spot or from)
      c.xp = DR.Nav:QuestValueXP(c.q) or 0
      -- #129: the kills pay XP too (what a plan is worth is all the XP it brings), and they can kill you:
      -- the deaths expected (twice as many per death you had on this quest) are priced in seconds
      local _, dmul = COST.Deaths(c.q, level)
      c.kxp, c.risk = c.est and c.est.kxp or 0, (c.est and c.est.risk or 0) * dmul -- (#598/#655: est.risk holds the spec's)
      c.val = c.xp + c.kxp
      local sec = (c.work or 0) + K.HANDIN_SEC + (c.g and K.TALK_SEC or 0)
      -- #134: a spot inside a reviewed cave (CaveData.quests) is walked to by its entrance, and left the same way
      local sp = c.spot
      c.caveKey = nil
      local ck = sp and not c.explore and DR.Caves and DR.Caves.QuestCave and DR.Caves.QuestCave(c.q, sp.map, sp.x, sp.y)
      if ck then
        local tagged = { map = sp.map, x = sp.x, y = sp.y, caveKey = ck }
        if DR.Caves.PointCave(tagged) then sp, c.caveKey = tagged, tagged.caveKey end
      end
      if sp then sec = sec + yTravel(from, sp) end
      local last = sp or from
      local ex = c.explore and c.explore.p
      if ex and ex ~= c.spot then sec, last = sec + yTravel(last, ex), ex end -- #115: and on to the point
      if c.t then sec = sec + yTravel(last, c.t) end
      c.sec = sec
      -- #119: the preferences' price (seconds; negative in a preferred zone), counted in every rate below
      c.pen, c.penWhy = PEN.Of(c, L.sit or DR.Situation())
      -- #295: the deaths priced x your death factor (not stacked on this quest's own) and where they happen
      c.dmul = dmul
      c.sec = max(1, sec + c.pen + COST.RiskSec(c.risk, c.spot, level, dmul))
      local df = c.risk >= 0.005 and COST.DeathF() or 1
      if df ~= 1 then
        c.estText = (c.estText and (c.estText .. "; ") or "") .. format("deaths priced x%.1f (your record)", df)
      end
      return c
    end

    -- Every quest ID you could take within K.AHEAD levels, by level, race and class.
    local function buildIndex(level)
      local Q = DR.Data.Quests()
      local ids = Q.GetAllIds()
      local _, _, raceID = UnitRace("player")
      local _, _, classID = UnitClass("player")
      -- #127: QuestieDB's race bits (Skyborne 95 / 96 are 2^32 / 2^33, not 2^(raceID - 1)); arithmetic test
      local raceBit, classBit = DR.RaceMask(tonumber(raceID) or 1), 2 ^ ((tonumber(classID) or 1) - 1)
      local function has(mask, b)
        mask = tonumber(mask) or 0
        return mask == 0 or (b > 0 and floor(mask / b) % 2 == 1)
      end
      -- #129: by[quest level][zone] = your quests there, for the road ahead (Replan:Outlook)
      local out, by, n = {}, {}, #ids
      local RO = DR.Data and DR.Data.World and DR.Data.World("races") -- new #145: overrides.json "races" (new #139) win
      for k = 1, n do
        local id = ids[k]
        local req = tonumber(qget("QuestDB", id, "requiredLevel")) or 0
        local ql = tonumber(qget("QuestDB", id, "questLevel")) or req
        local inIdx = req <= level + K.AHEAD
          and (ql <= 0 or ((ql >= level - K.GRAY or greyUnlock(id, level - K.GRAY)) -- #659: its unlock
            and ql <= level + K.AHEAD + K.RED + K.TALK_RED))
        local inOut = ql >= level - 1 and ql <= level + K.AHEAD + K.OUT_LEVELS + 1
        if (inIdx or inOut) and has(RO and RO[id] or qget("QuestDB", id, "requiredRaces"), raceBit)
          and has(qget("QuestDB", id, "requiredClasses"), classBit) then
          if inIdx then out[#out + 1] = id end
          local z = inOut and tonumber(qget("QuestDB", id, "zoneOrSort")) or 0
          if z > 0 then
            local row = by[ql] or {}
            by[ql] = row
            row[z] = (row[z] or 0) + 1
          end
        end
        if k % 8 == 0 then
          L.frac = 0.6 * k / n
          pause()
        end
      end
      return { level = level, list = out, total = n, by = by }
    end

    local logQuests = DR.LogQuestIds -- #186: the ids from DR.QuestLogInfos() (kept per quest log change)

    -- XP per second the router plans with (#262, Plan.XPRate "router": 1 / the plan's bid with xpRouter; off: a
    -- level in 8 + 5 x level minutes).
    local function levelLam(level)
      return (DR.Plan.XPRate(level, "router"))
    end

    -- The rate the slow and grey gates weigh a quest's pay against (Plan.XPRate "side": 1 / the ask with xpSide; off:
    -- the live line's rate).
    local function gateRate(level)
      return (DR.Plan.XPRate(level, "side", "ask"))
    end
    -- #252 S8 (Plan.K.gateSec): the ask for XP, seconds an XP (Plan.XPSec), that the slow and grey gates weigh a
    -- quest's seconds against; nil with the switch off (the rate rules above).
    function CRAFT.Ask(level)
      local Pl = DR.Plan
      if not (Pl and Pl.K and Pl.K.gateSec and Pl.XPSec) then return nil end
      local _, ask = Pl.XPSec(level)
      return (ask and ask > 0) and ask or nil
    end
    -- A quest at or under grey level stays on the plan only when what it pays (XP at CRAFT.LOW_RATIO, kills' XP, money,
    -- crafts' skill-ups) covers its time at CRAFT.LOW_PAY of gateRate; a class quest, a gear upgrade or its chain's
    -- unlock (#659) keeps it. Returns true and why when it goes. With gateSec: when its seconds are over its XP at the ask.
    function CRAFT.Low(c, level)
      local f = c.f
      local ql = (f.ql or 0) > 0 and f.ql or level
      local gray = (level <= 5 and 0) or (level <= 39 and level - 5 - floor(level / 10))
        or (level <= 59 and level - 1 - floor(level / 5)) or level - 9
      if ql > gray then return false end
      local QX = questie("QuestXP")
      local e = QX and type(QX.db) == "table" and QX.db[c.q]
      local base = type(e) == "table" and tonumber(e[2]) or nil
      local xp = c.xp or 0
      if base and level - ql >= CRAFT.LOW_DIFF then xp = max(xp, CRAFT.LOW_RATIO * base) end
      -- each craft's skill-ups at what a point of that profession is worth to you (Value.Point: your objectives and
      -- appetite; a profession you are not interested in at its floor)
      local upSec = 0
      for _, cr in ipairs(c.crafts or NO_LIST) do
        local ups, rank = cr.ups or 0, tonumber(cr.rank)
        if ups > 0 then
          local sv, info
          if type(cr.prof) == "string" and rank then sv, info = DR.Value.Point(cr.prof, rank, level) end
          if not sv or (info and info.unknown) then sv = CRAFT.SKILLUP_SEC end -- (a skill the pricer doesn't know)
          upSec = upSec + ups * sv
        end
      end
      local xpW = (c.val or 0) - (c.xp or 0) + xp
      local sideSec = upSec + DR.Plan.CopperSec(CRAFT.Money(c.q), level, "craft", 1)
      local sec = max(1, c.sec or 1)
      local ask = CRAFT.Ask(level)
      local worthSec, uncovered
      if ask then -- #252 S8: its seconds against what its XP is worth at the ask, plus its crafts and money
        worthSec = xpW * ask + sideSec
        c.worth = floor(worthSec / ask + 0.5)
        uncovered = sec - worthSec
        if sec <= worthSec then return false end
      else
        local lam = gateRate(level)
        local worth = xpW + lam * sideSec
        c.worth = floor(worth + 0.5)
        local bar = CRAFT.LOW_PAY * lam
        uncovered = sec - worth / max(bar, 1e-9)
        if worth / sec >= bar then return false end
      end
      -- #260: on (the default), a class quest stays. The seconds past the gate are that option's cost this build.
      if (tonumber(qget("QuestDB", c.q, "requiredClasses")) or 0) ~= 0
          and not (DR.Pref and DR.Pref("classQuests") == false) then
        if uncovered > 0 and DR.Plan and DR.Plan.NoteClassKeep then DR.Plan.NoteClassKeep(uncovered) end
        return false
      end
      if greyUnlock(c.q, gray + 1, f, max(1, K.GRAY_UNLOCK)) then return false end -- #659: its chain's unlock
      local G = DR.Gear
      if G and G.RewardUpgrade then
        local ok, up = pcall(G.RewardUpgrade, G, c.q, f.name)
        if ok and up then return false end
      end
      if worthSec then
        return true, format("a level %d quest: ~%d min for %d XP; the plan makes that in %d", ql, math.ceil(sec / 60),
          floor(xp + 0.5), math.ceil(worthSec / 60))
      end
      return true, format("a level %d quest: %d XP for ~%d min", ql, floor(xp + 0.5), math.ceil(sec / 60))
    end
    -- A quest with at least SLOW_SEC of hunting that pays less than SLOW of gateRate for its time (its XP, kills' XP,
    -- CHAIN_W of the follow-up) waits (L.held "slow"); not one with progress in the last SLOW_RECENT s or objectives
    -- done. With gateSec: when its seconds are over its worth at the ask (CRAFT.Ask).
    HUNT.SLOW, HUNT.SLOW_SEC, HUNT.CHAIN_W, HUNT.SLOW_RECENT = 0.35, 900, 0.7, 300
    function HUNT.Slow(c, level)
      if c.done or not (c.hunt and #c.hunt > 0) or (c.work or 0) < HUNT.SLOW_SEC then return false end
      local N = DR.Nav
      if c.inLog and N.RecentProgress and N:RecentProgress(c.q, HUNT.SLOW_RECENT) then return false end
      local worth = c.val or 0
      local nxt = c.f and (c.f.nxt or 0) or 0
      if nxt ~= 0 then worth = worth + HUNT.CHAIN_W * (N:QuestValueXP(nxt) or 0) end
      local sec = max(1, c.sec or 1)
      local ask = CRAFT.Ask(level)
      if ask then -- #252 S8: held when its seconds cost more than its worth at the ask
        if sec <= worth * ask then return false end
        return true, format("~%d min for %d XP; the plan makes that in %d", math.ceil(sec / 60), floor(worth + 0.5),
          math.ceil(worth * ask / 60))
      end
      local hurdle = gateRate(level)
      if worth / sec >= HUNT.SLOW * hurdle then return false end
      return true, format("~%d min for %d XP: %d XP/h, under %d%% of the %d XP/h it competes with", math.ceil(sec / 60),
        floor(worth + 0.5), floor(worth / sec * 3600 + 0.5), floor(HUNT.SLOW * 100 + 0.5), floor(hurdle * 3600 + 0.5))
    end

    -- #160: the quests the plan left out that a profession could still do (Craft:Tooltip, /dr live):
    -- {{q, name, level, why, crafts = {step copies}}}
    function Replan.SideCrafts() return L.sideCrafts or {} end

    -- #129: what Nodes.lua (the live plan's node types) reads from the live router
    Replan.LiveHelp = { pause = pause, qget = qget, areaUi = areaUi, facts = facts, nearestOf = nearestOf,
      levelLam = levelLam, xpFor = xpFor, travel = travelSec, L = L, K = K,
      -- new #45: a quest's objectives priced (tests: tests/block_hunt45.lua, the planner comparison of tools/scenarios.py)
      spot = spot, detail = detail }
    -- #153: the locals the later parts use (each re-localizes them from Replan._)
    Replan._.detail, Replan._.buildIndex, Replan._.logQuests = detail, buildIndex, logQuests
    Replan._.levelLam = levelLam
  end
end
