-- Replan, part 7/13 (#153): objective times priced like the planner (HUNT, new #45).
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Router = DR.Router
local Replan = DR.Replan
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
-- #153: the earlier parts' locals (Router._, Replan._)
local DEFAULTS = Router._.DEFAULTS
local travelSec, K, L, qget, areaUi = Replan._.travelSec, Replan._.K, Replan._.L, Replan._.qget, Replan._.areaUi
local list, pause, nearest, friendly = Replan._.list, Replan._.pause, Replan._.nearest, Replan._.friendly
local PEN, COST, GUARD = Replan._.PEN, Replan._.COST, Replan._.GUARD
-- the run speed with the player's class factor (#611; Ghost Wolf, Cheetah, ...): the one base speed times the factor
local function footRun() return COST.RUN * (DR.SpeedMod and DR.SpeedMod.Own() or 1) end
do
  do
    -- #45: objective times priced like the planner (tools/cost.py visit, tools/drops.py, tools/combat.py respawn_limited_time).
    -- Camps: an objective's spawns on the nearest one's map, linked at LINK yd, split while wider than R_MAX (tools/areas.py).
    -- SEARCH_SEC once a quest. Geometry is read once (HUNT.geo); the parts go on c.hunt and the COMPLETE step (s.est, HUNT.Text).
    local HUNT = { LINK = 60, NEIGHBOUR_YD = 250, SEARCH_SEC = 30, USE_SEC = 8, OBJ_RESPAWN = 300, CAMP_PATH = 1.0,
      NONTARGET = 0.5, NONTARGET_CAP = 0.5, WAY_YD = 20, CELL = 60, MAX_PTS = 160, UNIQUE_SPAWNS = 3, ONE_P = 0.9,
      MIN_P = 0.01, RATE_SRC = 8, REACH_YD = 400, R_MAX = 125, SRC_YD = 600, SRC_LEVELS = 1, WAIT_SHARE = 1.25,
      -- #363: a kill hunt goes to the camp with the least hunt + walk (from you, on to the quest's explore point), and
      -- roaming past a camp pays the walk to the spawns it reaches; false: the camp nearest the nearest spawn
      PICK_CAMP = true,
      LOG_TURNIN = true, -- #736: a log quest's camp: from its turn-in back to you
      FARM_RISK = true, -- #678: a staged item's farm also costs its kills' expected deaths (HUNT.FarmSec)
      geo = {}, grid = {}, gen = nil }
    Replan.HUNT = HUNT
    local sqrt, ceil = math.sqrt, math.ceil
    -- the caches start again when the quest data changes (a bracket loaded or dropped, Questie loaded), the maps' world
    -- positions (Geo.gen) or your side (what is hostile)
    local function huntFresh()
      local g = tostring(DR.Data and DR.Data.gen or 0) .. ":" .. tostring(_G.NpcDB) .. ":" .. tostring(DR.Geo.gen) .. ":"
        .. tostring(L.side)
      if HUNT.gen ~= g then HUNT.geo, HUNT.grid, HUNT.gen = {}, {}, g end
    end
    -- seconds for k kills (or uses) at `cyc` each from a camp of n: the standing ones first, then the respawn stream
    -- (tools/combat.py respawn_limited_time)
    function HUNT.Respawned(k, cyc, n, resp, others)
      if k <= 0 then return 0 end
      local share = 1 / (1 + max(0, others or 0))
      local standing = max(1, n) * share
      if k <= standing then return k * cyc end
      local rate = max(1, n) / max(1, resp) * share
      return standing * cyc + (k - standing) * max(cyc, 1 / rate)
    end
    -- The spawns of ids (an NpcDB / ObjectDB list) on UiMap `map` in world yards, grouped into camps:
    -- { pts = {{n, w, id}}, camps = {{n, cn, cw, nn, ids = {[id] = spawns}, x0, x1, y0, y1, pts}}, nnAll, inst }
    function HUNT.Geo(db, ids, map)
      huntFresh()
      local key = db .. ":" .. map .. ":" .. table.concat(ids, ",")
      local g = HUNT.geo[key]
      if g ~= nil then return g or nil end
      local G = DR.Geo
      local pts, inst = {}, nil
      for _, id in ipairs(ids) do
        local spawns = qget(db, id, "spawns")
        for area, list0 in pairs(type(spawns) == "table" and spawns or NO_LIST) do
          if type(list0) == "table" and areaUi(area) == map then
            for _, p in ipairs(list0) do
              local x, y = type(p) == "table" and tonumber(p[1]), type(p) == "table" and tonumber(p[2])
              if x and y and x >= 0 and y >= 0 then
                local c, nn, ww = G.World(map, x, y)
                if c and (inst == nil or c == inst) then
                  inst = c
                  pts[#pts + 1] = { nn, ww, id, x, y } -- (x, y: the map position, #363's hunt place)
                end
              end
            end
          end
        end
      end
      if #pts == 0 then HUNT.geo[key] = false return nil end
      if #pts > HUNT.MAX_PTS then -- evenly thinned (the counts are scaled back below)
        local keep, step = {}, #pts / HUNT.MAX_PTS
        for i = 1, HUNT.MAX_PTS do keep[i] = pts[floor((i - 1) * step) + 1] end
        g = { scale = #pts / HUNT.MAX_PTS }
        pts = keep
      else
        g = { scale = 1 }
      end
      -- single linkage at LINK yd (union-find), the nearest neighbour of every point on the way
      local n, parent, nnd = #pts, {}, {}
      for i = 1, n do parent[i] = i end
      local function root(i)
        while parent[i] ~= i do parent[i] = parent[parent[i]]; i = parent[i] end
        return i
      end
      local link2 = HUNT.LINK * HUNT.LINK
      for i = 1, n do
        local a = pts[i]
        for j = i + 1, n do
          local b = pts[j]
          local dn, dw = a[1] - b[1], a[2] - b[2]
          local d2 = dn * dn + dw * dw
          if d2 >= 1 then
            if not nnd[i] or d2 < nnd[i] then nnd[i] = d2 end
            if not nnd[j] or d2 < nnd[j] then nnd[j] = d2 end
          end
          if d2 <= link2 then
            local ri, rj = root(i), root(j)
            if ri ~= rj then parent[ri] = rj end
          end
        end
        if i % 20 == 0 then pause() end
      end
      local byRoot, lists, all, alln = {}, {}, 0, 0
      for i = 1, n do
        local r = root(i)
        local l = byRoot[r]
        if not l then
          l = {}
          byRoot[r] = l
          lists[#lists + 1] = l
        end
        l[#l + 1] = pts[i]
        if nnd[i] then all, alln = all + sqrt(nnd[i]), alln + 1 end
      end
      -- a camp is split at its median along its wider side while its p90 radius is over R_MAX (tools/areas.py split)
      local camps = {}
      local function p90(l)
        if #l < 2 then return 0 end
        local cn, cw = 0, 0
        for _, p in ipairs(l) do cn, cw = cn + p[1], cw + p[2] end
        cn, cw = cn / #l, cw / #l
        local d = {}
        for i, p in ipairs(l) do
          local dn, dw = p[1] - cn, p[2] - cw
          d[i] = dn * dn + dw * dw
        end
        table.sort(d)
        return sqrt(d[min(#d, floor(0.9 * #d) + 1)])
      end
      local function split(l)
        if #l < 2 or p90(l) <= HUNT.R_MAX then camps[#camps + 1] = l return end
        local n0, n1, w0, w1 = math.huge, -math.huge, math.huge, -math.huge
        for _, p in ipairs(l) do
          n0, n1, w0, w1 = min(n0, p[1]), max(n1, p[1]), min(w0, p[2]), max(w1, p[2])
        end
        local ax = (n1 - n0) >= (w1 - w0) and 1 or 2
        table.sort(l, function(a, b) return a[ax] < b[ax] end)
        local h = floor(#l / 2)
        local lo, hi = {}, {}
        for i, p in ipairs(l) do if i <= h then lo[#lo + 1] = p else hi[#hi + 1] = p end end
        split(lo)
        split(hi)
      end
      for _, l in ipairs(lists) do split(l) end
      for k, l in ipairs(camps) do
        local c = { n = 0, cn = 0, cw = 0, ids = {}, x0 = math.huge, x1 = -math.huge, y0 = math.huge, y1 = -math.huge,
          pts = l }
        for _, p in ipairs(l) do
          c.n = c.n + 1
          c.cn, c.cw = c.cn + p[1], c.cw + p[2]
          c.ids[p[3]] = (c.ids[p[3]] or 0) + 1
          if p[1] < c.y0 then c.y0 = p[1] end
          if p[1] > c.y1 then c.y1 = p[1] end
          if p[2] < c.x0 then c.x0 = p[2] end
          if p[2] > c.x1 then c.x1 = p[2] end
        end
        camps[k] = c
      end
      for _, c in ipairs(camps) do
        c.cn, c.cw = c.cn / c.n, c.cw / c.n
        -- the spacing inside the camp (its own points' nearest neighbours)
        local s, k = 0, 0
        for i = 1, #c.pts do
          local a, best = c.pts[i], nil
          for j = 1, #c.pts do
            if j ~= i then
              local b = c.pts[j]
              local dn, dw = a[1] - b[1], a[2] - b[2]
              local d2 = dn * dn + dw * dw
              if d2 >= 1 and (not best or d2 < best) then best = d2 end
            end
          end
          if best then s, k = s + sqrt(best), k + 1 end
        end
        c.nn = k > 0 and s / k or HUNT.LINK / 2
        pause()
        c.n = c.n * g.scale
        for id, v in pairs(c.ids) do c.ids[id] = v * g.scale end
      end
      g.pts, g.camps, g.inst, g.map = pts, camps, inst, map
      g.nnAll = alln > 0 and all / alln or nil
      HUNT.geo[key] = g
      return g
    end
    -- the camp of g nearest to p ({map, x, y}) and its yards
    function HUNT.Nearest(g, p)
      local c0, pn, pw = DR.Geo.World(p.map, p.x, p.y)
      if not c0 or c0 ~= g.inst then return g.camps[1], nil end
      local best, bd
      for _, c in ipairs(g.camps) do
        for _, q in ipairs(c.pts) do
          local dn, dw = q[1] - pn, q[2] - pw
          local d2 = dn * dn + dw * dw
          if not bd or d2 < bd then best, bd = c, d2 end
        end
      end
      return best, bd and sqrt(bd) or nil
    end
    -- hostile spawns of UiMap `map` by CELL yd cell: { [cell] = { n = all, [npc] = spawns } } (GUARD.Index's mobs)
    function HUNT.Grid(map)
      huntFresh()
      local gr = HUNT.grid[map]
      if gr then return gr end
      gr = {}
      local G, C = DR.Geo, HUNT.CELL
      for _, m in ipairs(GUARD.Index()[map] or NO_LIST) do
        local spawns = qget("NpcDB", m.id, "spawns")
        for area, pts in pairs(type(spawns) == "table" and spawns or NO_LIST) do
          if type(pts) == "table" and areaUi(area) == map then
            for _, p in ipairs(pts) do
              local x, y = type(p) == "table" and tonumber(p[1]), type(p) == "table" and tonumber(p[2])
              local c, nn, ww
              if x and y then c, nn, ww = G.World(map, x, y) end
              if c then
                local key = floor(nn / C) * 65536 + floor(ww / C)
                local cell = gr[key]
                if not cell then cell = { n = 0 }; gr[key] = cell end
                cell.n = cell.n + 1
                cell[m.id] = (cell[m.id] or 0) + 1
              end
            end
          end
        end
        pause()
      end
      HUNT.grid[map] = gr
      return gr
    end
    -- the targets' share of the hostile spawns in and around camp c (own: the quest's mobs, not in the way); 1 when
    -- nothing is known
    function HUNT.Share(map, c, own)
      local gr = HUNT.Grid(map)
      local C, pad = HUNT.CELL, HUNT.WAY_YD
      local all, mine = 0, 0
      for a = floor((c.y0 - pad) / C), floor((c.y1 + pad) / C) do
        for b = floor((c.x0 - pad) / C), floor((c.x1 + pad) / C) do
          local cell = gr[a * 65536 + b]
          if cell then
            all = all + cell.n
            for id in pairs(own) do mine = mine + (cell[id] or 0) end
          end
        end
      end
      if all <= 0 or mine <= 0 then return 1 end
      return min(1, mine / all)
    end
    -- #107: the droppers of an item that cannot be its source for quest f (tools/drops.py not_source, the same rule): an NPC
    -- SOURCE_ABOVE or more levels above the quest, or a boss or a raid's elite for a quest set neither in a raid nor in its
    -- zone; none when that would leave no source. -> {[npc] = true} or nil
    HUNT.SOURCE_ABOVE = 20
    HUNT.RAIDS = { [1977] = true, [2159] = true, [2677] = true, [2717] = true, [3428] = true, [3429] = true,
      [3456] = true }
    function HUNT.NotSources(npcs, f, objs)
      local out, left = nil, false
      local ql, qz = tonumber(f and f.ql) or 0, tonumber(f and f.sort)
      for _, npc in pairs(npcs or NO_LIST) do
        if type(npc) == "number" then
          local lo = tonumber(qget("NpcDB", npc, "minLevel"))
          local rank = tonumber(qget("NpcDB", npc, "rank")) or 0
          local z = tonumber(qget("NpcDB", npc, "zoneID"))
          local no = lo and ql > 0 and lo >= ql + HUNT.SOURCE_ABOVE
          if not no and (rank == 3 or ((rank == 1 or rank == 2) and z and HUNT.RAIDS[z])) then
            no = not (qz and (HUNT.RAIDS[qz] or qz == z))
          end
          if no then out = out or {}; out[npc] = true else left = true end
        end
      end
      if out and not left and not next(objs or {}) then return nil end
      return out
    end
    -- new #127: the mobs of a drop objective that count for a pack: those whose drop rate (the data plugin's) is
    -- PACK_RATE or more (tools/atlas.py's floor and rule: a mob with no known rate is left out). -> ids (empty: none
    -- counts)
    HUNT.PACK_RATE = 0.05
    function HUNT.PackIds(item, ids)
      local rates = qget("ItemDB", item, "dropRates")
      local out = {}
      for _, id in ipairs(type(rates) == "table" and ids or NO_LIST) do
        local v = tonumber(rates[id])
        if v and v / 1000 >= HUNT.PACK_RATE then out[#out + 1] = id end
      end
      return out
    end
    -- new #127: an objective's seconds and kill XP per mob (the pack credit of Search.lua): each hunt's (part.sec,
    -- part.kxp; never the quest's work, which also carries waits and the contest) shared out evenly over its mobs, x
    -- share (the log's part left). -> {[npc] = {sec, kxp}} or nil
    function HUNT.ByMob(hunt, share)
      local out
      share = share or 1
      for _, part in ipairs(hunt or NO_LIST) do
        local ids, sec = part.ids, tonumber(part.sec) or 0
        if type(ids) == "table" and #ids > 0 and sec > 0 and (part.kind == "kill" or part.kind == "drop") then
          local n = #ids
          for _, id in ipairs(ids) do
            out = out or {}
            local e = out[id] or { sec = 0, kxp = 0 }
            e.sec = e.sec + sec * share / n
            e.kxp = e.kxp + (tonumber(part.kxp) or 0) * share / n
            out[id] = e
          end
        end
      end
      return out
    end
    -- The drop chance of `item` from the mobs `ids`, weighted by their spawns `w` ({[id] = n}, else 1 each): the data plugin's
    -- dropRates, else QuestieDB's GetItemDroprate; none known: 1 when every source is rare or elite or has at most UNIQUE_SPAWNS
    -- spawns, else DR.DropK.DEFAULT_P; your loot moves it (DR.DropPosterior). -> p, source ("plugin", "questie", "unique", "default"; " + yours")
    function HUNT.Rate(item, ids, w, q)
      local rates = qget("ItemDB", item, "dropRates")
      rates = type(rates) == "table" and rates or nil
      local sum, src, known = 0, nil, 0
      for k, id in ipairs(ids) do
        if k > HUNT.RATE_SRC then break end
        local v = rates and tonumber(rates[id])
        local s = v and "plugin"
        if v then
          v = v / 1000
        else
          local fn = L.QD and L.QD.GetItemDroprate
          if type(fn) == "function" then
            local ok, r = pcall(fn, item, id)
            if ok and type(r) == "table" then r = r[1] end
            r = ok and tonumber(r)
            if r and r > 0 then v, s = r / 100, "questie" end
          end
        end
        local wt = (w and tonumber(w[id])) or 1
        if v then sum, known, src = sum + min(1, v) * wt, known + wt, src or s end
      end
      local p
      if known > 0 then
        p = sum / known
      else
        local spawns, rare = 0, true
        for _, id in ipairs(ids) do
          local rank = tonumber(qget("NpcDB", id, "rank")) or 0
          if rank == 0 then rare = false end
          for _, pts in pairs(list(qget("NpcDB", id, "spawns")) or NO_LIST) do
            if type(pts) == "table" then spawns = spawns + #pts end
          end
        end
        if #ids > 0 and (rare or spawns <= HUNT.UNIQUE_SPAWNS) then p, src = 1, "unique"
        else p, src = DR.DropK.DEFAULT_P, "default" end
      end
      -- your loot: Live's count for the log objective that names the item
      local N = DR.Nav
      if q and N.InLog(q) and C_QuestLog and C_QuestLog.GetQuestObjectives then
        local name = qget("ItemDB", item, "name")
        local objs = type(name) == "string" and C_QuestLog.GetQuestObjectives(q) or nil
        for i, o in ipairs(type(objs) == "table" and objs or NO_LIST) do
          local text = type(o) == "table" and DR.Plain(o.text)
          if type(text) == "string" and text:find(name, 1, true) then
            local r = N.LiveCall and N.LiveCall("ObjectiveRate", q, i)
            local kills = tonumber(type(r) == "table" and r.kills) or 0
            local drops = tonumber(type(r) == "table" and r.drops) or 0
            if kills > 0 then
              p = DR.DropPosterior(p, DR.DropK.PRIOR_N, kills, drops)
              src = src .. " + yours"
            end
            break
          end
        end
      end
      if p >= HUNT.ONE_P then p = 1 end
      return max(HUNT.MIN_P, p), src
    end
    -- #363 (PICK_CAMP): the other camps by their yards from camp c, the nearest first (kept on g)
    local function byDist(g, c)
      g.near = g.near or {}
      local l = g.near[c]
      if l then return l end
      l = {}
      for _, o in ipairs(g.camps) do
        if o ~= c then
          local dn, dw = o.cn - c.cn, o.cw - c.cw
          l[#l + 1] = { n = o.n, d = sqrt(dn * dn + dw * dw), c = o }
        end
      end
      table.sort(l, function(a, b) return a.d < b.d end)
      g.near[c] = l
      return l
    end
    -- #735: k kills over the ids by their spawns you walk among: camp c's, or (going on to `used`) within NEIGHBOUR_YD of them
    local function killsOf(g, c, used, k)
      local cs, own, r2, w, sum = { c }, {}, HUNT.NEIGHBOUR_YD * HUNT.NEIGHBOUR_YD, {}, 0
      if not used then
        for id, v in pairs(c.ids) do w[id] = v * k / max(1e-9, c.n) end
        return w
      end
      for _, o in ipairs(used or NO_LIST) do cs[#cs + 1] = o end
      for _, o in ipairs(cs) do for _, p in ipairs(o.pts) do own[p] = true end end
      for i, p in ipairs(g.pts) do
        local near = own[p]
        for _, o in ipairs(cs) do
          if near then break end
          local dn, dw = p[1] - o.cn, p[2] - o.cw
          near = dn * dn + dw * dw <= r2
        end
        if near then w[p[3]], sum = (w[p[3]] or 0) + 1, sum + 1 end
        if i % 40 == 0 then pause() end
      end
      for id, v in pairs(w) do w[id] = v * k / sum end
      return w
    end
    -- The hunt for k targets in camp c. One target: cyc (COST.Kill, the walk to the next mob, #97; an object's USE_SEC) x per,
    -- the camp's other mobs in your way (NONTARGET a kill x their share, at most NONTARGET_CAP); an object adds the walk nn x thin x
    -- CAMP_PATH / RUN x sqrt(1 + others). Then the respawn stream, the camps within NEIGHBOUR_YD, or roaming. -> seconds, all kills, facts
    local function huntAt(g, c, db, ids, k, cyc, p0, own, others, resp, pick)
      local n = max(1, c.n)
      local thin = n > 1 and sqrt(n / max(1, n - min(k, n) / 2)) or 1
      -- (new #97: a kill's cycle, COST.Kill, holds the walk between mobs; an object's use does not)
      local walk = db == "NpcDB" and 0 or c.nn * thin * HUNT.CAMP_PATH / footRun() * sqrt(1 + others)
      local per = 1
      if db == "NpcDB" then
        local s = HUNT.Share(g.map, c, own or {})
        per = 1 + min(HUNT.NONTARGET_CAP, HUNT.NONTARGET * (1 - s) / max(s, 1e-6))
      end
      local one = cyc * per + walk
      local T = HUNT.Respawned(k, one, n, resp, others)
      local work, how, camps, spawns = k * one, "camp", 1, n -- work: the time without a wait for a respawn
      local usedC -- (#735: the other camps the hunt goes on to)
      if k > n then
        -- the camps of the same targets within NEIGHBOUR_YD
        local sup, hops, hopSum, nb = 0, 0, 0, {}
        for _, o in ipairs(g.camps) do
          if o ~= c then
            local dn, dw = o.cn - c.cn, o.cw - c.cw
            local d = sqrt(dn * dn + dw * dw)
            if d <= HUNT.NEIGHBOUR_YD then sup, hops, hopSum, nb[#nb + 1] = sup + o.n, hops + 1, hopSum + d, o end
          end
        end
        if sup > 0 then
          -- #735: their standing mobs, then their share of the respawn stream; a hop per camp visit
          local extra = min(k - n, sup) + max(0, k - n - sup) * sup / (n + sup)
          local hop = hopSum / hops * COST.PATH_HUNT / footRun()
          local used = hops * extra / sup
          local t2 = HUNT.Respawned(k, one, n + sup, resp, others) + used * hop
          if t2 < T then
            T, work, how, camps, spawns = t2, k * one + used * hop, "camps", 1 + min(hops, ceil(used - 1e-9)), n + sup
            usedC = nb
          end
        end
        -- or roaming on over all their spawns on the map (the rest of them, then their respawn; new #97: the walk
        -- between them is in the kill cycle, as in the camp); objects stay with the camps near the first (tools/cost.py
        -- _object_seconds prices one camp of them)
        if db == "NpcDB" and g.nnAll and #g.camps > 1 then
          local total = 0
          for _, o in ipairs(g.camps) do total = total + o.n end
          local oz = one
          local rest = max(1, total - n)
          local roamWalk, reached, rc = 0, nil, nil
          if pick then
            -- #363: only the camps nearest c until they hold the kills still wanted, and the walk to the farthest one
            -- and back (the quest's next leg starts at c)
            local got, far, nc = 0, 0, 0
            rc = {}
            for _, o in ipairs(byDist(g, c)) do
              if got >= k - n then break end
              got, far, nc, rc[nc + 1] = got + o.n, o.d, nc + 1, o.c
            end
            rest, roamWalk, reached = max(1, got), 2 * far * COST.PATH_HUNT / footRun(), nc + 1
          end
          local t3 = n * one + HUNT.Respawned(k - n, oz, rest, resp, others) + roamWalk
          if t3 < T then
            T, work, how, spawns = t3, n * one + (k - n) * oz + roamWalk, "roam", reached and n + rest or total
            camps = reached or min(#g.camps, max(2, ceil(k / max(1, total / #g.camps))))
            usedC = rc
            if not rc then
              usedC = {}
              for _, o in ipairs(g.camps) do if o ~= c then usedC[#usedC + 1] = o end end
            end
          end
        end
      end
      -- a hunt whose respawn waits add over a quarter to its work (T > WAIT_SHARE x work) says so
      return T, k * per, { n = spawns, camps = camps, how = how, wait = T > work * HUNT.WAIT_SHARE, per = per,
        walk = walk, resp = resp, one = one }, usedC
    end
    -- #363 (PICK_CAMP): the camp with the least hunt + walk from pick.ref to its nearest spawn and on to the nearest
    -- of pick.anchors (its open explore point, else its turn-in). The walk is not in the seconds (the step's travel
    -- holds it); h.at is that spawn. nil off ref's continent, or not under bound.
    local function pickCamp(g, db, ids, k, cyc, p0, own, others, resp, pick, bound)
      local W = DR.Geo.World
      local ci, rn, rw = W(pick.ref.map, pick.ref.x, pick.ref.y)
      if not (ci and ci == g.inst) then return nil end
      local an = {}
      for _, a in ipairs(pick.anchors or NO_LIST) do
        local ca, a1, a2 = W(a.map, a.x, a.y)
        if ca == g.inst then an[#an + 1] = { a1, a2 } end
      end
      local per = COST.PATH_HUNT / footRun()
      local cand = {}
      for _, c in ipairs(g.camps) do
        local bd, bq, da
        for _, q in ipairs(c.pts) do
          local dn, dw = q[1] - rn, q[2] - rw
          local d2 = dn * dn + dw * dw
          if not bd or d2 < bd then bd, bq = d2, q end
          for _, a in ipairs(an) do
            local en, ew = q[1] - a[1], q[2] - a[2]
            local e2 = en * en + ew * ew
            if not da or e2 < da then da = e2 end
          end
        end
        cand[#cand + 1] = { c = c, q = bq, walk = (sqrt(bd) + (da and sqrt(da) or 0)) * per }
        if #cand % 20 == 0 then pause() end
      end
      table.sort(cand, function(a, b) return a.walk < b.walk end)
      local best, evals = nil, 0
      for _, e in ipairs(cand) do
        if e.walk >= (best and best.cost or bound or math.huge) then break end -- (the rest cost more)
        local T, all, h, used = huntAt(g, e.c, db, ids, k, cyc, p0, own, others, resp, true)
        evals = evals + 1
        if evals % 10 == 0 then pause() end
        if not best or T + e.walk < best.cost then
          best = { cost = T + e.walk, T = T, all = all, h = h, q = e.q, c = e.c, used = used }
        end
      end
      if not (best and best.q[4]) then return nil end
      best.h.at = { map = g.map, x = best.q[4], y = best.q[5] }
      if bound and best.cost >= bound then return nil end
      if db == "NpcDB" then best.h.w = killsOf(g, best.c, best.used, k) end
      return best.T, best.all, best.h, best.cost
    end
    -- The hunt for k targets among `ids` of `db` from p0: the quickest camp within REACH_YD of the nearest spawn, the walk
    -- past it counted (the planner's best_area). Respawn: the shortest Router:RespawnSec of the mobs, else DEFAULTS.respawn
    -- (300 s); objects OBJ_RESPAWN. -> seconds, all kills, the facts. pick ({ref, anchors, via}, #363): PICK_CAMP chooses by pickCamp.
    function HUNT.Hunt(db, ids, k, cyc, p0, own, others, pick)
      if not (p0 and k and k > 0) then return nil end
      local g = HUNT.Geo(db, ids, p0.map)
      if not g then return nil end
      -- (mobs with one spawn in all asked for more than once: the point stands for a camp the data doesn't have; the
      -- kills are priced as they come, COST.Kill each)
      if db == "NpcDB" and #g.pts <= 1 and k > 1 then return nil end
      others = others or 0
      local resp = HUNT.OBJ_RESPAWN
      if db == "NpcDB" then
        resp = nil
        for _, id in ipairs(ids) do
          local r = Router:RespawnSec(id)
          if r and (not resp or r < resp) then resp = r end
        end
        resp = resp or DEFAULTS.respawn
      end
      if pick and HUNT.PICK_CAMP and db == "NpcDB" and pick.ref then
        local T, all, h, cost = pickCamp(g, db, ids, k, cyc, p0, own, others, resp, pick)
        local vm = pick.via and pick.via.map ~= p0.map and HUNT.Geo(db, ids, pick.via.map)
        if vm and (#vm.pts > 1 or k <= 1) then
          local T2, a2, h2 = pickCamp(vm, db, ids, k, cyc, p0, own, others, resp, pick, cost)
          if T2 then T, all, h = T2, a2, h2 end
        end
        if T then return T, all, h end
      end
      -- each camp's yards from p0 (its nearest point), the nearest first
      local c0, pn, pw = DR.Geo.World(p0.map, p0.x, p0.y)
      local cand, dmin = {}, nil
      for _, c in ipairs(g.camps) do
        local bd
        if c0 and c0 == g.inst then
          for _, q in ipairs(c.pts) do
            local dn, dw = q[1] - pn, q[2] - pw
            local d2 = dn * dn + dw * dw
            if not bd or d2 < bd then bd = d2 end
          end
        end
        bd = bd and sqrt(bd) or 0
        cand[#cand + 1] = { c = c, d = bd }
        if not dmin or bd < dmin then dmin = bd end
      end
      local bestT, bestAll, bestH, bestCost, bestC, bestUsed
      for _, e in ipairs(cand) do
        if e.d <= dmin + HUNT.REACH_YD then
          local T, all, h, used = huntAt(g, e.c, db, ids, k, cyc, p0, own, others, resp)
          local extra = (e.d - dmin) * COST.PATH_HUNT / footRun()
          if not bestCost or T + extra < bestCost then
            bestT, bestAll, bestH, bestCost, bestC, bestUsed = T + extra, all, h, T + extra, e.c, used
          end
        end
      end
      if bestH and db == "NpcDB" then bestH.w = killsOf(g, bestC, bestUsed, k) end
      return bestT, bestAll, bestH
    end
    -- The count of the objective naming `name` in its quest's objective text, as tools/questdb.py parse_counts reads it: the
    -- clause (split at punctuation and "and") holding every word of the name (stemmed) gives its number, or 1 when it has
    -- none; a text with no number at all asks for one of each; else dflt.
    local STOP = { ["of"] = true, ["the"] = true, ["a"] = true, ["an"] = true, ["from"] = true, ["in"] = true,
      ["to"] = true, ["for"] = true, ["on"] = true, ["at"] = true }
    local function stemOf(w)
      w = w:gsub("'s$", ""):gsub("'", "")
      local n = #w
      if n > 4 and w:sub(-3) == "ves" then return w:sub(1, -4) .. "f" end
      if n > 4 and w:sub(-3) == "ies" then return w:sub(1, -4) .. "y" end
      if n > 4 and w:sub(-3) == "men" then return w:sub(1, -4) .. "man" end
      if n > 3 and (w:sub(-4) == "ches" or w:sub(-4) == "shes" or w:sub(-4) == "sses" or w:sub(-3) == "xes") then
        return w:sub(1, -3)
      end
      if n > 3 and w:sub(-1) == "s" and w:sub(-2) ~= "ss" then return w:sub(1, -2) end
      return w
    end
    function HUNT.Count(lines, name, dflt)
      if type(name) ~= "string" or name == "" then return dflt end
      local want = {}
      for w0 in name:lower():gmatch("[%w']+") do
        local w = stemOf(w0)
        if not STOP[w] and not tonumber(w) then want[#want + 1] = w end
      end
      if #want == 0 then return dflt end
      local anyNum = false
      for _, line in ipairs(lines or NO_LIST) do
        if line:find("%d") then anyNum = true end
        for clause in (line:gsub(" and ", ";") .. ";"):gmatch("([^,.;:!?()]+)") do
          local have, num = {}, nil
          for w in clause:gmatch("[%w']+") do
            local v = tonumber(w)
            if v then
              if not num then num = v end
            else
              have[stemOf(w)] = true
            end
          end
          local all = true
          for _, w in ipairs(want) do if not have[w] then all = false break end end
          if all then
            if num and num >= 1 and num <= K.MAX_COUNT then return num end
            if not num then return 1 end
          end
        end
      end
      if not anyNum and #(lines or {}) > 0 then return 1 end
      return dflt
    end
    -- /dr why's words for a candidate's parts (c.hunt), at the quest's share still to do: "25 Bloody Bone Necklace at
    -- 16% drop = ~154 kills, 6 camps, ~4 h 2 min; 10 Crate: 4 spawns, 1 camp, waits on respawns, ~12 min"
    local function huntMin(sec)
      local m = floor(sec / 60 + 0.5)
      if m < 1 then return format("~%d s", floor(sec + 0.5)) end
      if m < 60 then return format("~%d min", m) end
      return format("~%d h %d min", floor(m / 60), m % 60)
    end
    function HUNT.Text(parts, share)
      if type(parts) ~= "table" or #parts == 0 then return nil end
      share = share or 1
      local out = {}
      for _, h in ipairs(parts) do
        local n = max(1, floor(h.n * share + 0.5))
        local camps = h.camps and format(", %d camp%s", h.camps, h.camps == 1 and "" or "s") or ""
        if h.how == "roam" then camps = ", spread out" end
        local wait = h.wait and ", waits on respawns" or ""
        local t = huntMin(h.sec * share)
        if h.kind == "drop" then
          local pct = h.p * 100
          out[#out + 1] = format("%d %s at %s drop = ~%d kills%s%s, %s", n, tostring(h.name),
            pct >= 9.95 and format("%d%%", floor(pct + 0.5)) or format("%.1f%%", pct), floor(h.kills * share + 0.5),
            camps, wait, t)
        elseif h.kind == "kill" then
          out[#out + 1] = format("%d %s = ~%d kills%s%s, %s", n, tostring(h.name), floor(h.kills * share + 0.5), camps,
            wait, t)
        elseif h.kind == "staged" then -- #483
          out[#out + 1] = format("%d %s: the helper buys it and mails it ahead, %s", n, tostring(h.name), t)
        else
          local sp = floor((h.spawns or 0) + 0.5)
          out[#out + 1] = format("%d %s: %d spawn%s%s%s, %s", n, tostring(h.name), sp, sp == 1 and "" or "s", camps,
            wait, t)
        end
      end
      return table.concat(out, "; ")
    end

    -- #115: an explore objective (QuestieDB triggerEnd whose text is a place: Nav.ExploreKind) is a
    -- walk to the nearest of its points: EXPLORE_SEC there, EXPLORE_R yd around it; its guards are
    -- checked as an object's (GUARD.Check). Other triggerEnds (escorts, events) stay as they were.
    K.EXPLORE_SEC, K.EXPLORE_R = 10, 20

    -- #160: an item objective with no drop, object or vendor is made by a profession (DR.Craft.QuestCraft): a craft step at
    -- the profession's station nearest the quest. Its time: SEC a craft, SHOP_SEC when mats are to buy, LEARN_SEC for a
    -- recipe you lack, the walk. One you can't make holds the quest (GUARD.Gate "craft"); a grey one stays only when it pays.
    local CRAFT = { SEC = 5, SHOP_SEC = 60, LEARN_SEC = 300, SKILLUP_SEC = 30, LOW_PAY = 0.5, VENDORS = 6,
      LOW_RATIO = 0.5, LOW_DIFF = 10 }
    Replan.LIVE_CRAFT = CRAFT
    -- What the log still wants of the objective naming `name` (nil: the log can't say, 0: done).
    function CRAFT.Need(q, name)
      local QL = C_QuestLog
      if not (type(name) == "string" and name ~= "" and DR.Nav.InLog(q) and QL and QL.GetQuestObjectives) then return nil end
      local objs = QL.GetQuestObjectives(q)
      for _, o in ipairs(type(objs) == "table" and objs or NO_LIST) do
        local text = type(o) == "table" and DR.Plain(o.text)
        if type(text) == "string" and text:find(name, 1, true) then
          if DR.Plain(o.finished) == true then return 0 end
          local have, need = tonumber(DR.Plain(o.numFulfilled)) or 0, tonumber(DR.Plain(o.numRequired))
          if need then return max(0, need - have) end
        end
      end
      return nil
    end
    -- #131: the nearest FRIENDLY vendor of item to ref (nil when none known): vendors whose stock was seen at a merchant
    -- first, then the others by id up to CRAFT.VENDORS_FAR (Empty Vial has 115 in QuestieDB, a third the other faction's:
    -- a Horde vendor in Alterac Valley must never be named).
    CRAFT.VENDORS_FAR = 40
    function CRAFT.VendorFor(item, ref)
      local spawnSeen = Replan._.spawnSeen -- #148: nearest() sets it; a vendor's spawn is not the quest's
      local ids, nSeen
      if DR.ProfGate and DR.ProfGate.VendorIds then ids, nSeen = DR.ProfGate.VendorIds(item) end
      if not ids then
        ids = {}
        for _, npc in pairs(list(qget("ItemDB", item, "vendors")) or NO_LIST) do ids[#ids + 1] = npc end
        table.sort(ids, function(x, y) return tonumber(x) and tonumber(y) and x < y end)
      end
      local best, bd, bestSeen, bdSeen, far = nil, nil, nil, nil, 0
      for k, npc in ipairs(ids) do
        local seen = k <= (nSeen or 0)
        if type(npc) == "number" and friendly(npc) and (seen or far < CRAFT.VENDORS_FAR) then
          if not seen then far = far + 1 end
          local p, d = nearest("NpcDB", npc, ref)
          if p then
            local nm = qget("NpcDB", npc, "name")
            local v = { npc = npc, name = type(nm) == "string" and nm or nil, map = p.map, x = p.x, y = p.y, seen = seen or nil }
            if not bd or d < bd then best, bd = v, d end
            if seen and (not bdSeen or d < bdSeen) then bestSeen, bdSeen = v, d end
          end
        end
      end
      Replan._.spawnSeen = spawnSeen
      return bestSeen or best, bestSeen and bdSeen or bd
    end
    function Replan.VendorFor(item, ref)
      L.side = L.side or ((UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A")
      return CRAFT.VendorFor(item, ref)
    end
    -- The craft for `item` of quest q (about n of them): the step's facts plus its seconds and place; false when
    -- the log says it is done; nil when it isn't a craft.
    function CRAFT.Of(q, item, f, n, ref, level)
      local C = DR.Craft
      if not (C and C.QuestCraft) then return nil end
      local dbName = qget("ItemDB", item, "name")
      dbName = type(dbName) == "string" and dbName or nil
      local prof = PEN.Prof(f)
      local c = C.QuestCraft(item, n, prof, dbName)
      if not c then return nil end
      local left = CRAFT.Need(q, c.name)
      if left == nil and dbName ~= c.name then left = CRAFT.Need(q, dbName) end
      if left == 0 then return false end
      if left and left ~= c.n then c = C.QuestCraft(item, left, prof, dbName) or c end
      local PD = DR.Nav.PointDistance
      -- where to buy each mat you lack: its vendor nearest the quest
      for _, s in ipairs(c.shop or NO_LIST) do
        -- new #131: any vendor Supply knows (SupplyData, QuestieDB, merchants you opened), the seen ones first
        local best = CRAFT.VendorFor(s.item, ref)
        if best then s.at, s.from = best, "vendor" end
      end
      -- the station nearest the quest
      if c.station and C.Stations then
        local bd
        for _, st in ipairs(C.Stations(c.station) or NO_LIST) do
          local d = PD(ref, st)
          if d and (not bd or d < bd) then c.at, bd = { map = st.map, x = st.x, y = st.y }, d end
        end
      end
      -- new #29: a mat a node gives that you can gather (the ore of a bar) is mined when that takes less
      -- than its price at your time's worth (DR.Chain.GatherSec); a mat with no price at all is mined
      local CH, gsec, bought = DR.Chain, 0, 0
      for _, s in ipairs(c.shop or NO_LIST) do
        local g = CH and CH.GatherSec and CH.GatherSec(s.item, s.count)
        local copper = (s.each or 0) * (s.count or 0)
        if g and (s.est or g < DR.Plan.CopperSec(copper, level, "craft", 1)) then
          s.gather, gsec, c.cost = true, gsec + g, max(0, (c.cost or 0) - copper)
        else
          bought = bought + 1
        end
      end
      local sec = c.crafts * CRAFT.SEC + (bought > 0 and CRAFT.SHOP_SEC or 0) + gsec
        + (c.learned == false and CRAFT.LEARN_SEC or 0) + DR.Plan.CopperSec(c.cost or 0, level, "craft", 1)
      if c.at then sec = sec + travelSec(ref, c.at) end
      -- new #29: one you can't make (the recipe above your skill, no profession) that the auction house sells is bought
      -- there (its price, else a prior: DR.Chain.BuyPrice), not held: the quest stays on the plan
      local each, from = nil, nil
      if c.can and CH and CH.BuyPrice then each, from = CH.BuyPrice(item) end
      if each then
        c.buy = { each = floor(each + 0.5), from = from }
        sec = CRAFT.SHOP_SEC + DR.Plan.CopperSec(each * c.n, level, "craft", 1)
      end
      c.sec = sec
      return c
    end
    -- new #29: a recipe you can learn makes the item (your scan, Naowh's recipes, Craft.SMELT; not the quest's skill
    -- gate) (kept per item while no recipe scan, merchant or trainer read moved Craft.gen: the planner asks it per
    -- objective)
    CRAFT.made = { gen = -1 }
    function CRAFT.Made(item)
      local C = DR.Craft
      if not (C and C.MadeBy) then return false end
      local m = CRAFT.made
      if m.gen ~= C.gen then m = { gen = C.gen }; CRAFT.made = m end
      local v = m[item]
      if v == nil then
        local r = C.MadeBy(item)
        v = (type(r) == "table" and r.prof and r.src ~= "quest") and true or false
        m[item] = v
      end
      return v
    end
    -- new #29: a random-loot container ("Battered Chest", "Waterlogged Footlocker", "Alliance Strongbox", "Kolkar's Booty")
    CRAFT.CHEST = { "Chest$", "Footlocker$", "Strongbox$", "Booty$", "Lockbox$" }
    function CRAFT.Chest(o)
      local n = qget("ObjectDB", o, "name")
      if type(n) ~= "string" then return false end
      for _, pat in ipairs(CRAFT.CHEST) do if n:find(pat) then return true end end
      return false
    end
    -- The step's copy of a craft (plain data: it is saved with the route).
    function CRAFT.Step(c)
      local s = { item = c.item, n = c.n, name = c.name, prof = c.prof, verb = c.verb, learned = c.learned, rank = c.rank,
        ups = floor((c.ups or 0) * 10 + 0.5) / 10, colour = c.colour, station = c.station, can = c.can, mats = {}, shop = {},
        cost = floor((c.cost or 0) + 0.5), skill = c.skill, spell = c.spell,
        buy = c.buy and { each = c.buy.each, from = c.buy.from } or nil }
      for _, m in ipairs(c.mats or NO_LIST) do s.mats[#s.mats + 1] = { item = m.item, name = m.name, need = m.need, have = m.have } end
      for _, b in ipairs(c.shop or NO_LIST) do
        s.shop[#s.shop + 1] = { item = b.item, name = b.name, count = b.count, each = b.each, from = b.from, est = b.est,
          gather = b.gather, at = b.at and { npc = b.at.npc, name = b.at.name, map = b.at.map, x = b.at.x, y = b.at.y } or nil }
      end
      return s
    end
    -- Quest money (copper) from Naowh's quest data when it is loaded, else 0.
    function CRAFT.Money(q)
      local ns = _G.NaowhForever
      local D = type(ns) == "table" and type(ns.CompletoQuestData) == "table" and ns.CompletoQuestData or nil
      local g = D and type(D.Gains) == "table" and D.Gains[q]
      return type(g) == "table" and tonumber(g[2]) or 0
    end

    -- #153: the locals the later parts use (each re-localizes them from Replan._)
    Replan._.HUNT, Replan._.CRAFT = HUNT, CRAFT
  end
end
