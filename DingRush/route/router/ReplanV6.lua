-- Replan, part 10/13: V6: the live router held to the plan's stay, stage helpers.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Replan = DR.Replan
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
-- #153: the earlier parts' locals (Replan._)
local fmtInt, L, qget, areaUi, list = Replan._.fmtInt, Replan._.L, Replan._.qget, Replan._.areaUi, Replan._.list
local pause, nearestOf, facts, COST = Replan._.pause, Replan._.nearestOf, Replan._.facts, Replan._.COST
local status = Replan._.status
do
  do
    -- V6 (#77, docs/DESIGN-V6.md 5.3, 5.5): the live router held to the plan's current stay (DingRush/route/plan/*.lua); Replan:V6Build
    -- sets the order of its plans; every decision goes to the plan's log and an nd record (Plan.Log). A camp: one hostile NPC
    -- with Plan.K.campSpawns spawns or more on one map, its spot the spawn nearest their centre (tools/premise.py camps()).
    local V6 = { HOSTILE_MAX = 63, SYNC = 10 }
    Replan.V6 = V6
    -- the spawns of npc by map: {[uiMap] = {{x, y}, ...}}
    local function spawnsByMap(npc)
      local spawns = qget("NpcDB", npc, "spawns")
      local out = {}
      if type(spawns) ~= "table" then return out end
      for area, pts in pairs(spawns) do
        local ui = areaUi(area)
        if ui and type(pts) == "table" then
          local l = out[ui] or {}
          out[ui] = l
          for _, p in ipairs(pts) do
            local x, y = type(p) == "table" and tonumber(p[1]), type(p) == "table" and tonumber(p[2])
            if x and y and x >= 0 and y >= 0 then l[#l + 1] = { x, y } end
          end
        end
      end
      return out
    end
    -- the spawn nearest the centre of pts
    local function centre(pts)
      local cx, cy = 0, 0
      for _, p in ipairs(pts) do cx, cy = cx + p[1], cy + p[2] end
      cx, cy = cx / #pts, cy / #pts
      local best, bd
      for _, p in ipairs(pts) do
        local d = (p[1] - cx) ^ 2 + (p[2] - cy) ^ 2
        if not bd or d < bd or (d == bd and (p[1] < best[1] or (p[1] == best[1] and p[2] < best[2]))) then
          best, bd = p, d
        end
      end
      return best
    end
    V6.Centre = centre
    -- #807: npc's camps {{spot = {map, x, y}, n = spawns}, ...} in spawnsByMap's order, kept (NpcDB is fixed; V6.Forget)
    local campMemo = {}
    local function campsOf(npc)
      local l = campMemo[npc]
      if l then return l end
      l = {}
      for m, pts in pairs(spawnsByMap(npc)) do
        if #pts > 0 then local c = centre(pts); l[#l + 1] = { spot = { map = m, x = c[1], y = c[2] }, n = #pts } end
      end
      campMemo[npc] = l
      return l
    end
    V6.CampsOf = campsOf
    -- npc's camp on map: {map, x, y}, or nil when it has no spawn there
    function V6.Camp(npc, map)
      local pts = spawnsByMap(npc)[map]
      if not (pts and #pts > 0) then return nil end
      local c = centre(pts)
      return { map = map, x = c[1], y = c[2] }
    end
    -- npc's levels, whether it is an elite and whether it is hostile to you
    local function mobInfo(npc)
      local lo, hi = tonumber(qget("NpcDB", npc, "minLevel")), tonumber(qget("NpcDB", npc, "maxLevel"))
      if not lo or lo <= 0 then return nil end
      hi = (hi and hi > 0) and hi or lo
      local fr = qget("NpcDB", npc, "friendlyToFaction")
      local hostile = not (type(fr) == "string" and fr:find(L.side or "A", 1, true))
      -- #109: the one hostility rule (a neutral town's guard is not hostile); asked only for no faction at all
      if hostile and DR.IsHostileNPC and not (type(fr) == "string" and fr ~= "") then
        hostile = DR.IsHostileNPC(npc, DR.HostileInfo(fr, nil, lo, hi), L.side or "A")
      end
      local rank = tonumber(qget("NpcDB", npc, "rank")) or 0
      return lo, hi, rank == 1 or rank == 2 or rank == 3, hostile
    end
    V6.MobInfo = mobInfo
    -- map b is next to map a: the same instance, bounds that overlap or come within Plan.K.neighbourYd
    local nbMemo = {}
    local function nextTo(a, b)
      if a == b then return true end
      local key = tostring(a) .. ":" .. tostring(b)
      local v = nbMemo[key]
      if v ~= nil then return v end
      local G = DR.Geo
      v = false
      if G and G.Corners then
        local ia, wa0, na0, wa1, na1 = G.Corners(a)
        local ib, wb0, nb0, wb1, nb1 = G.Corners(b)
        if ia and ib and ia == ib then
          local tol = DR.Plan.K.neighbourYd
          local ax0, ax1, ay0, ay1 = min(wa0, wa1), max(wa0, wa1), min(na0, na1), max(na0, na1)
          local bx0, bx1, by0, by1 = min(wb0, wb1), max(wb0, wb1), min(nb0, nb1), max(nb0, nb1)
          v = ax0 <= bx1 + tol and bx0 <= ax1 + tol and ay0 <= by1 + tol and by0 <= ay1 + tol
        end
      end
      nbMemo[key] = v
      return v
    end
    V6.NextTo = nextTo
    function V6.Forget() nbMemo, campMemo = {}, {} end

    local function mapName(m)
      return DR.ZoneName(m) -- new #115: never "map N"
    end
    -- A GRIND step at spot for npc (level ml, elite) from your level to `target` (a level with its fraction), priced
    -- by the one model's grind price level by level (Plan.GrindSec: Model.Grind, new #94; COST.GrindArgs: your kill
    -- factor once measured, spec and pull) -> step, or nil when its kills give no XP.
    local function grindStep(npc, spot, ml, elite, target, kind, level, cls)
      local Pl = DR.Plan
      local sec, xp = Pl.GrindSec(level, target, ml, elite, cls, COST.GrindArgs())
      if not (sec and xp and xp > 0) then return nil end
      local ul = floor(target + 1e-9)
      local ux = ul < 60 and floor((target - ul) * (Pl.XP[ul] or 0) + 0.5) or 0
      local name = qget("NpcDB", npc, "name")
      name = type(name) == "string" and name or ("npc " .. tostring(npc))
      local where = mapName(spot.map)
      local note = ux == 0 and format("Grind %s at %s to level %d", name, where, ul)
        or format("Grind %s at %s: %s XP (to %d%% of level %d)", name, where, fmtInt(math.ceil(xp)),
          floor(ux / max(1, Pl.XP[ul] or 1) * 100), ul)
      return { type = "GRIND", map = spot.map, x = spot.x, y = spot.y, radius = 60, mobs = { npc }, name = name,
        untilLevel = ul, untilXP = ux, level = ux == 0 and ul or nil, xp = math.ceil(xp - 1e-6),
        minutes = sec / 60, note = note, lvl = floor(level * 100) / 100, v6 = kind }
    end
    -- the one-step route of a grind
    local function v6Route(step, why, here, level)
      local lv = floor(level)
      return { made = time(), version = 1, source = "live", fromLevel = lv, toLevel = min(60, lv + 1),
        predictedXPH = floor(step.xp / max(60, step.minutes * 60) * 3600 + 0.5), steps = { step }, quests = {},
        town = { repair_below = 0.6, min_free_slots = lv < 10 and 2 or 4, food = false, min_food = 0,
          drink = lv >= 10, min_drinks = lv >= 10 and 10 or 0 },
        live = { why = why, level = lv, map = here.map, hub = mapName(step.map), sec = floor(step.minutes * 60 + 0.5),
          fix = floor((COST.Fix()) * 100 + 0.5) / 100, v6 = step.v6 } }
    end

    -- new #95: is any quest of the stay open to you now (in your log, or not done and its required level reached)? A
    -- stay above your level (the stays before it done ahead of it) has none: the held plan would come out empty.
    function V6.StayOpen(st, level)
      local N = DR.Nav
      for _, q in ipairs(st and st.quests or NO_LIST) do
        if not N.TurnedIn(q) then
          if N.InLog(q) then return true end
          if (tonumber(qget("QuestDB", q, "requiredLevel")) or 1) <= level then return true end
        end
      end
      return false
    end

    -- new #100: where the fallback looks for its camps: the current stay's map when it is on another continent than you
    -- (Plan.K.overSea), else where you are
    function V6.Around(stay, here)
      local K6 = DR.Plan.K
      if not (K6.overSea and stay and stay.map and here and here.map ~= stay.map) then return here end
      local at = { map = stay.map, x = 50, y = 50 }
      if DR.Nav.PointDistance(here, at) then return here end
      return at
    end

    -- The fallback camp -> {npc, spot, ml, elite, how = "best" | "priced" | "nearest", rate}, or nil: of your level's quests'
    -- kill mobs and the plan's own on around's map and its neighbours (#100), fallbackLo below to fallbackHi above you, the most
    -- XP a second to upTo or the next level (#736: leg, kills, deaths, leg on to `on` x grindLeg), else other levels', else nearest.
    function V6.FallbackCamp(here, level, cls, around, on, upTo)
      local Pl, M = DR.Plan, DR.Model
      around = around or here
      local K6 = Pl.K
      local Lv = floor(level)
      local need = max(1, (Pl.XP[Lv] or 0) * (min(upTo or Lv + 1, Lv + 1) - level))
      local wOn = on and K6.grindLeg or 0
      local cand, order = {}, {}
      local function add(id)
        id = tonumber(id)
        if id and not cand[id] then cand[id] = true; order[#order + 1] = id end
      end
      for _, q in ipairs(L.index and L.index.list or NO_LIST) do
        local objs = qget("QuestDB", q, "objectives")
        for _, e in ipairs(type(objs) == "table" and list(objs[1]) or NO_LIST) do
          if type(e) == "table" then add(e[1]) end
        end
      end
      local p = Pl.Get()
      for _, s in ipairs(p and p.stays or NO_LIST) do
        for _, g in ipairs(s.grinds or NO_LIST) do add(g.mob) end
        for _, k in ipairs(s.price and s.price.kills or NO_LIST) do add(k[1]) end
      end
      table.sort(order)
      local gf, spec, pf = COST.GrindArgs()
      local rm = K6.grindRisk and DR.SpecTraits.MyRiskMul() or 0
      local best, out, near
      local far = {} -- #807: the camps for nearest, measured only when nothing is priced (id, camp, ml, elite)
      for _, id in ipairs(order) do
        local lo, hi, elite, hostile = mobInfo(id)
        if lo and hostile and hi > 1 and hi <= V6.HOSTILE_MAX then
          local ml = (lo + hi) / 2
          local s1, pd, x1 = M.Grind(Lv, ml, elite, cls, 1, gf, spec, pf)
          if x1 and x1 > 0 then
            local n = math.ceil(need / x1)
            for _, cp in ipairs(campsOf(id)) do
              local spot = cp.spot
              local m = spot.map
              if cp.n >= K6.campSpawns then
                local win = ml >= Lv - K6.fallbackLo and ml <= Lv + K6.fallbackHi
                if nextTo(around.map, m) and (win or K6.grindRisk) then
                  local cur = win and best or out
                  local work = n * s1 + COST.RiskSec(n * (pd or 0) * rm, spot, level)
                  if not cur or need / max(1, work) >= cur.rate then -- (no leg can make it dearer: skip the travel)
                    local legOn = wOn > 0 and wOn * (COST.Travel(spot, on) or 0) or 0
                    local rate = need / max(1, (COST.Travel(here, spot) or 0) + work + legOn)
                    if not cur or rate > cur.rate or (rate == cur.rate and id < cur.npc) then
                      cur = { npc = id, spot = spot, ml = ml, elite = elite, how = win and "best" or "priced", rate = rate }
                      if win then best = cur else out = cur end
                    end
                  end
                elseif not (best or out) then
                  local k = #far
                  far[k + 1], far[k + 2], far[k + 3], far[k + 4] = id, spot, ml, elite or false
                end
              end
            end
          end
        end
        pause()
      end
      for k = 1, (best or out) and 0 or #far, 4 do
        local id, spot = far[k], far[k + 1]
        local d = DR.Nav.PointDistance(around, spot)
        if d and (not near or d < near.d or (d == near.d and id < near.npc)) then
          near = { npc = id, spot = spot, ml = far[k + 2], elite = far[k + 3], how = "nearest", d = d }
        end
      end
      V6.last = { cands = #order, best = best and best.npc, out = out and out.npc, near = near and near.npc } -- (/dr plan, tests)
      local c = best or out or near
      if c then local s = c.spot; c.spot = { map = s.map, x = s.x, y = s.y } end -- (the camp memo's own stays unshared)
      return c
    end
    -- #736: a grind from here to level `to` at spot: leg + kills + their deaths (Model.Grind's p) -> seconds, XP
    function V6.GrindPrice(here, spot, ml, elite, level, to, cls)
      local sec, xp, dx = DR.Plan.GrindSec(level, to, ml, elite, cls, COST.GrindArgs())
      if not (sec and xp and xp > 0) then return nil end
      local risk = COST.RiskSec((dx or 0) * DR.SpecTraits.MyRiskMul(), spot, level)
      return (here and COST.Travel(here, spot) or 0) + sec + risk, xp
    end
    -- #736: a route grind g above the fallback's levels: the fallback camp when it gives more XP a second to your next level
    function V6.FallbackFirst(g, spot, target, here, level, cls, around)
      local ml = tonumber(g.ml) or floor(level)
      if not DR.Plan.K.grindRisk or ml <= floor(level) + DR.Plan.K.fallbackHi then return nil end -- (one the fallback could pick)
      local sec, xp = V6.GrindPrice(here, spot, ml, g.elite, level, min(target, floor(level) + 1), cls)
      if not sec then return nil end
      local c = V6.FallbackCamp(here, level, cls, around)
      return c and c.rate and c.rate > xp / max(1, sec) and c or nil
    end
    -- #736: where the line in hand goes next: the first open quest step of the stay's last line, else the next stay
    local function open(s, N) -- (a placed step of the line not done yet)
      local q, t = s.q, s.type
      return q and s.map and s.x and s.y and not N.TurnedIn(q) and not (t == "ACCEPT" and N.InLog(q))
        and not (t == "COMPLETE" and N.ObjectivesDone(q))
    end
    function V6.NextStep(p)
      local N, ln = DR.Nav, L.v6line
      for _, s in ipairs(ln and ln.p == p and ln.cur == p.cur and ln.steps or NO_LIST) do
        if open(s, N) then return { map = s.map, x = s.x, y = s.y } end
      end
      return V6.NextPlace(p)
    end
    -- #736: a due route grind g's place -> the camp to play instead (c.upTo its target, c.why the window's words), or nil.
        -- Plan.K.grindLeg 0: FallbackFirst. Else the plan's camp against the best near one for the same XP (to the next whole
    -- level at most), each with its leg in, kills, deaths and the leg on to the line's next step at that weight.
    function V6.GrindPlace(g, spot, target, here, level, cls, around, p)
      local w, upTo = DR.Plan.K.grindLeg or 0, min(target, floor(level) + 1)
      if w <= 0 then
        local c = V6.FallbackFirst(g, spot, target, here, level, cls, around)
        if c then c.upTo, c.why = upTo, format("stay %d's grind costs more at your level", p.cur or 0) end
        return c
      end
      local sec, xp = V6.GrindPrice(here, spot, tonumber(g.ml) or floor(level), g.elite, level, upTo, cls)
      if not sec then return nil end
      local on = V6.NextStep(p)
      sec = sec + (on and w * (COST.Travel(spot, on) or 0) or 0)
      local c = V6.FallbackCamp(here, level, cls, around, on, upTo)
      if not (c and c.rate and c.rate > xp / max(1, sec)) or (c.npc == tonumber(g.mob) and c.spot.map == spot.map) then
        return nil
      end
      local name = qget("NpcDB", g.mob, "name")
      c.upTo, c.why = upTo, format("grind here instead of %s at %s: the plan's camp is %d min away, %d min more in all",
        type(name) == "string" and name or ("npc " .. tostring(g.mob)), mapName(spot.map),
        floor((COST.Travel(here, spot) or 0) / 60 + 0.5), floor((sec - xp / c.rate) / 60 + 0.5))
      return c
    end
    local function detour(a, spot, b)
      local T = COST.Travel
      return (T(a, spot) or 0) + (b and (T(spot, b) or 0) - (T(a, b) or 0) or 0)
    end
    -- #736: your level after xp more XP (a whole level reached is exact: a float step can't stall)
    function V6.LevelAfter(level, xp)
      local XP, lv, left = DR.Plan.XP, level, xp or 0
      while left > 0 do
        local Lf = floor(lv)
        local per = XP[Lf]
        if not per then break end
        local room = (Lf + 1 - lv) * per
        if left < room then return lv + left / per end
        lv, left = Lf + 1, left - room
      end
      return lv
    end
    -- #736 E2 (Design 1b): the stay's next route grind g, not due yet, played now -> g, why; else nil. Only when the line
    -- in hand is about to carry you away from its camp and now (detour + kills) beats both later options for the same XP:
    -- the plan's camp from where its last `before` hand-in lands (the return trip at Plan.K.grindEarly) and the best near one.
    function V6.DueEarly(p, g, here, level, cls, around)
      local Pl, N = DR.Plan, DR.Nav
      local w, ln = Pl.K.grindEarly or 0, L.v6line
      if w <= 0 or not (g and ln and ln.p == p and ln.cur == p.cur) then return nil end
      local spot = V6.Camp(g.mob, g.map)
      if not spot then return nil end
      local before, steps, i0, j = {}, ln.steps or NO_LIST, nil, nil
      for _, q in ipairs(g.before or NO_LIST) do before[q] = true end
      for i, s in ipairs(steps) do
        if open(s, N) then
          i0 = i0 or i
          if s.type == "TURNIN" and before[s.q] then j = i end
        end
      end
      if not (i0 and j) then return nil end
      local xp = 0 -- (the XP the line brings up to that hand-in)
      for i = i0, j do if open(steps[i], N) then xp = xp + (Pl.StepXP(steps[i]) or 0) end end
      local target = Pl.GrindTo(g, Pl.CatchCap(p, p.cur, level))
      local now, T = steps[i0], COST.Travel
      if level >= target - 1e-6 or (T(here, spot) or 0) >= (T(now, spot) or 0) then return nil end -- (not leaving it yet)
      local lv = V6.LevelAfter(level, xp)
      if lv >= target - 1e-6 then return nil end -- (the line's own XP reaches it)
      local ml = tonumber(g.ml) or floor(level)
      local sN, xN = V6.GrindPrice(nil, spot, ml, g.elite, level, target, cls)
      local sL, xL = V6.GrindPrice(nil, spot, ml, g.elite, lv, target, cls)
      if not (sN and sL) then return nil end
      local due, after = steps[j], nil
      for i = j + 1, #steps do if open(steps[i], N) then after = steps[i] break end end
      after = after or V6.NextPlace(p)
      local nowSec = detour(here, spot, now) + xL * sN / xN
      local later = w * detour(due, spot, after) + sL
      local c = V6.FallbackCamp(due, lv, cls, around, after, target)
      if c and c.spot then
        local sC, xC = V6.GrindPrice(nil, c.spot, c.ml, c.elite, lv, target, cls)
        if sC then later = min(later, w * detour(due, c.spot, after) + xL * sC / xC) end
      end
      if nowSec >= later then return nil end
      return g, format("before the line leaves its camp: %d min now against %d min after its hand-ins", floor(nowSec / 60 + 0.5),
        floor(later / 60 + 0.5))
    end

    -----------------------------------------------------------------------
    -- new #85 (V6 C3): the stage search's helpers (Replan:LiveBuild step 5b calls them; docs/DESIGN-V6.md 5.4, 5.10, 5.11)
    -----------------------------------------------------------------------
    V6.FOLD_YD = 300     -- new #115: a log quest off the plan is folded in when its places are this close to the line
    -- new #115: does the plan just built hold stay work? (the number of its open stay actions, written by LiveBuild)
    -- (#233 P9, folds: its fold-ins count too)
    function V6.StayHasWork(folds) return (L.stayWork or 0) > 0 or (folds and (L.stayFold or 0) > 0) or false end
    V6.RESERVE_N = 3    -- reserve quests offered to one search at most
    V6.AHEAD_N = 2      -- quests collected ahead in one plan at most
    V6.AHEAD_SEC = 120  -- ... when not taking one costs more than this (the trip back from the next stay)
    V6.CATCH_N = 3      -- catch-up camps offered to one search at most
    V6.CATCH_MAX = 60   -- kills in one catch-up at most

    function V6.NextStay(p) -- the next stay not done, and its index
      local i = p and p.cur and p.cur + 1
      local nx = i and p.stays[i]
      while nx and nx.done do i = i + 1; nx = p.stays[i] end
      return nx, i
    end
    -- new #115 (Z3): the enter level of the next stay not done (what the hint, the row and the standalone slice target;
    -- never the current stay's leave, which is the next enter + LEAVE_SLACK); nil in the last stay
    function V6.NextEnter(p)
      local nx = V6.NextStay(p)
      return nx and tonumber(nx.enter) or nil
    end
    -- The next stay's place (where the line ends towards when the stay holds nothing more): its entry (stays[i].at, the
    -- Atlas), else its first route grind's spot, else the nearest giver of its first accepts to its map's middle, else
    -- that middle. nil past the last stay.
    function V6.NextPlace(p)
      local nx, i = V6.NextStay(p)
      if not nx then return nil end
      local memo = L.v6np
      if memo and memo.p == p and memo.i == i then return memo.at end
      local at = type(nx.at) == "table" and nx.at.map and nx.at or nil
      for _, g in ipairs(not at and nx.grinds or NO_LIST) do
        if g.x and g.y then at = { map = g.map or nx.map, x = g.x, y = g.y } break end
      end
      local mid = { map = nx.map, x = 50, y = 50 }
      for k, q in ipairs(not at and (nx.accepts or nx.quests) or NO_LIST) do
        if k > 6 then break end
        local f = facts(q)
        local g = f and nearestOf(f.sb, mid)
        if g then at = { map = g.map, x = g.x, y = g.y } break end
      end
      at = at or mid
      L.v6np = { p = p, i = i, at = at }
      return at
    end

    -- The catch-up recipe: kills at the camps of the line's objectives (the CATCH_N with a hostile mob that give the most XP a
    -- second; #278: the line's first ones let a slow camp in), enough for `need` XP (at most CATCH_MAX), priced by the one
    -- model's grind price at your level. -> optional items (their GRIND step's level and XP are set once the line has them)
    function V6.CatchItems(items, need, level, cls)
      local out, seen = {}, {}
      local M = DR.Model
      if not (M and M.Grind) or need <= 0 then return out end
      local gf, spec, pf = COST.GrindArgs()
      local L0 = floor(level)
      for _, it in ipairs(items) do
        local st = it.s
        local npc = it.rank == 2 and it.pos and not it.opt and type(st) == "table" and type(st.mobs) == "table"
          and tonumber(st.mobs[1]) or nil
        if npc and not seen[npc] then
          seen[npc] = true
          local lo, hi, elite, hostile = V6.MobInfo(npc)
          if lo and hostile then
            local ml = (lo + hi) / 2
            local s1, _, x1 = M.Grind(L0, ml, elite, cls, 1, gf, spec, pf)
            if s1 and s1 > 0 and x1 and x1 > 0 then
              local n = min(V6.CATCH_MAX, math.ceil(need / x1))
              local name = qget("NpcDB", npc, "name")
              name = type(name) == "string" and name or ("npc " .. tostring(npc))
              local gs = { type = "GRIND", map = it.pos.map, x = it.pos.x, y = it.pos.y, radius = 60, mobs = { npc },
                name = name, kills = n, minutes = n * s1 / 60, xp = math.ceil(n * x1), v6 = "catchup", lvl = floor(level * 100) / 100,
                note = format("%d more %s here: this stay ends short of its level", n, name) }
              out[#out + 1] = { s = gs, rank = 2, pos = gs, w = n * s1, x = n * x1, opt = true, catch = true, kill = true,
                rate = x1 / s1, k = #out }
            end
          end
        end
      end
      table.sort(out, function(a, b) if a.rate ~= b.rate then return a.rate > b.rate end return a.k < b.k end)
      for k = #out, V6.CATCH_N + 1, -1 do out[k] = nil end
      return out
    end

    V6.UNTIL_N = 3 -- #736 E4: the line's own camps one grind is offered at, besides the plan's and the exit's
    -- #799: the quests whose kills npc's camp makes: the line's, named; the zone's log quests the plan does not hold (left),
    -- named and their reward x the share of their hunt on npc x Plan.K.untilQuestW as the XP it brings closer -> names, credit
    local function questsOn(npc, items, left, w)
      local names, seen, credit = {}, {}, 0
      local function add(q, nm)
        if q and not seen[q] then seen[q] = true; names[#names + 1] = nm or (DR.Nav.QuestName and DR.Nav.QuestName(q)) or ("quest " .. q) end
      end
      for _, it in ipairs(items) do
        local st = it.s
        if it.rank == 2 and it.q and not (it.untilX or it.catch) and ((type(it.byMob) == "table" and it.byMob[npc])
          or (type(st) == "table" and type(st.mobs) == "table" and tonumber(st.mobs[1]) == npc)) then add(it.q) end
      end
      for _, c in ipairs(w > 0 and left or NO_LIST) do
        local mine = not c.done and Replan.HUNT.ByMob(c.hunt, c.huntShare or 1)
        if mine and mine[npc] then
          local tot = 0
          for _, e in pairs(mine) do tot = tot + e.sec end
          add(c.q, c.name)
          credit = credit + w * (tonumber(c.xp) or 0) * (tot > 0 and mine[npc].sec / tot or 0)
        end
      end
      return names, credit
    end
    -- #736 E4 (Plan.K.grindInLine): the stay's next route grind as until items (Search.Until), one per camp: the plan's, the
    -- UNTIL_N best of the line's objectives and `left`'s (#799), the best near `exit`; each to the grind's target at its
    -- seconds an XP less questsOn's credit (the kills also make those quests). -> items
    function V6.UntilItems(p, items, level, cls, exit, left)
      local Pl, SR, out = DR.Plan, DR.Search, {}
      local g = (Pl.K.grindInLine or 0) > 0 and SR and SR.Until and Pl.DueGrind(p, true, nil, level)
      if not g then return out end
      local target = Pl.GrindTo(g, Pl.CatchCap(p, p.cur, level))
      local need = Pl.XPBetween(level, target)
      if not (need and need > 0) then return out end
      local plan = qget("NpcDB", g.mob, "name")
      plan = format("%s at %s", type(plan) == "string" and plan or ("npc " .. tostring(g.mob)), mapName(g.map))
      local seen, own, w = {}, {}, Pl.K.untilQuestW or 0
      local function item(npc, spot, ml, elite)
        local key = tostring(npc) .. ":" .. tostring(spot and spot.map)
        if not spot or seen[key] then return nil end
        seen[key] = true
        local sec, xp = V6.GrindPrice(nil, spot, ml, elite, level, target, cls)
        local st = sec and grindStep(npc, spot, ml, elite, target, "route", level, cls)
        if not st then return nil end
        if npc ~= tonumber(g.mob) then st.note = st.note .. format(", the plan's grind (%s) on the line's way", plan) end
        local names, credit = questsOn(npc, items, left, w)
        local x1 = DR.Model.MobXP(level, ml, elite)
        if #names > 0 and x1 and x1 > 0 then -- ("Beware of Pterrordax, Roll the Bones: 25 kills here (...)")
          st.note = format("%s: %d kills here (%s)", table.concat(names, ", "), math.ceil(need / x1), st.note)
        end
        local spx = sec / xp * need / (need + min(credit, need))
        return SR.Until(st, need, spx, { s = st, inLine = true, rate = 1 / spx, k = #own, credit = credit > 0 and credit or nil })
      end
      out[1] = item(tonumber(g.mob), V6.Camp(g.mob, g.map), tonumber(g.ml) or floor(level), g.elite)
      for _, it in ipairs(items) do
        local st = it.s
        local npc = it.rank == 2 and it.pos and not it.opt and type(st) == "table" and type(st.mobs) == "table"
          and tonumber(st.mobs[1]) or nil
        local lo, hi, elite, hostile
        if npc then lo, hi, elite, hostile = V6.MobInfo(npc) end
        if lo and hostile and hi <= V6.HOSTILE_MAX then own[#own + 1] = item(npc, it.pos, (lo + hi) / 2, elite) end
      end
      for _, c in ipairs(w > 0 and left or NO_LIST) do -- #799: the camps of the zone's log quests the plan does not hold
        local map, ids = not c.done and type(c.spot) == "table" and c.spot.map, {}
        for npc in pairs(map and Replan.HUNT.ByMob(c.hunt, c.huntShare or 1) or NO_LIST) do ids[#ids + 1] = npc end
        table.sort(ids)
        for _, npc in ipairs(ids) do
          local lo, hi, elite, hostile = V6.MobInfo(npc)
          if lo and hostile and hi <= V6.HOSTILE_MAX then own[#own + 1] = item(npc, V6.Camp(npc, map), (lo + hi) / 2, elite) end
        end
      end
      table.sort(own, function(a, b) if a.rate ~= b.rate then return a.rate > b.rate end return a.k < b.k end)
      for k = 1, min(#own, V6.UNTIL_N) do out[#out + 1] = own[k] end
      local c = exit and V6.FallbackCamp(exit, level, cls, nil, nil, target)
      if c and c.how ~= "nearest" then out[#out + 1] = item(c.npc, c.spot, c.ml, c.elite) end
      return out
    end

    -- #736 E5 (Design 3, Search.K.LEVEL_W): each kill item's work at 1 and 2 levels up, from Model.Grind's kill seconds at
    -- its mob's level (an until item: its seconds an XP), as it.lr = {level, x at +1, x at +2} for the stage search
    function V6.LevelW(items, level, cls)
      local lw, M = DR.Search and DR.Search.K.LEVEL_W or 0, DR.Model
      if lw <= 0 or not (M and M.Grind) or not level then return end
      local gf, spec, pf = COST.GrindArgs()
      local L0 = floor(level)
      cls = cls or (L.plan and L.plan.class) or "WARRIOR"
      for _, it in ipairs(items) do
        local st = it.s
        local npc = it.rank == 2 and type(st) == "table" and type(st.mobs) == "table" and tonumber(st.mobs[1]) or nil
        local lo, hi, elite = nil, nil, nil
        if npc then lo, hi, elite = V6.MobInfo(npc) end
        it.lr = nil
        if lo and L0 + 2 <= 60 then
          local ml, r = (lo + hi) / 2, { level }
          local s0, _, x0 = M.Grind(L0, ml, elite, cls, 1, gf, spec, pf)
          for k = 1, 2 do
            local s1, _, x1 = M.Grind(L0 + k, ml, elite, cls, 1, gf, spec, pf)
            local q = s0 and s1 and s0 > 0 and s1 / s0
            if q and it.untilX then q = (x1 and x1 > 0 and x0 and x0 > 0) and q * x0 / x1 or nil end
            r[k + 1] = q and 1 + lw * (q - 1) or 1
          end
          it.lr = r
        end
      end
    end

    -- A step in words, for the decision record.
    local function stepWords(it)
      if not it then return "nothing" end
      local st = it.s or {}
      local nm = st.name or (st.q and DR.Nav.QuestName and DR.Nav.QuestName(st.q)) or "?"
      if st.type == "ACCEPT" then return "take " .. nm end
      if st.type == "TURNIN" then return "hand in " .. nm end
      if st.type == "GRIND" then return st.note or ("grind " .. nm) end
      return "work on " .. nm
    end
    V6.StepWords = stepWords
    local function r1(x) return floor((x or 0) * 10 + 0.5) / 10 end
    -- The decision record of a stage search (docs/DESIGN-V6.md 5.11): the line's first step and the runner-up's, their terms in
    -- seconds (Search.TERMS), the difference and its largest term, the stay and the arrival band. sec / altSec sum the terms;
    -- dsec = altSec - sec. A new first step: an nd record (Decide "v6why"); catch-ups and folds log once.
    function V6.Record(p, v6s, info, seq)
      local rec = info.rec
      local TERMS = DR.Search.TERMS
      local function terms(t)
        local o, sum = {}, 0
        for _, k in ipairs(TERMS) do o[k] = r1(t[k]); sum = sum + o[k] end
        return o, r1(sum)
      end
      local st = p.stays[p.cur] or {}
      local out = { stay = p.cur, of = #p.stays, map = st.map, enter = st.enter, leave = st.leave,
        first = stepWords(rec.first), q = rec.first and rec.first.q, rung = v6s.rung, short = v6s.short,
        exit = v6s.exitWhat, kept = rec.kept }
      -- new #116 (S1): where the stay's row ends (the level the plan leaves it at), for /dr why's "on plan" line
      if DR.Plan and DR.Plan.StayEnd then out.ends = DR.Plan.StayEnd(p, p.cur, DR.Plan.LevelNow and DR.Plan.LevelNow()) end
      out.terms, out.sec = terms(rec.terms)
      if rec.alt then
        out.alt = stepWords(rec.alt.first)
        out.altTerms, out.altSec = terms(rec.alt.terms)
        out.diff = {}
        local big
        for _, k in ipairs(TERMS) do
          out.diff[k] = r1(out.altTerms[k] - out.terms[k])
          if not big or math.abs(out.diff[k]) > math.abs(out.diff[big]) then big = k end
        end
        out.dsec, out.largest = r1(out.altSec - out.sec), big
        out.tie = out.dsec < DR.Search.K.NEAR_TIE or nil
      end
      out.eta = DR.PlanPage and DR.PlanPage.Arrival(p) -- #1430: hours, as the HUD says them
      local R = DR.Router
      if L.v6whyKey ~= out.first and R and R.Decide then
        L.v6whyKey = out.first
        R:Decide("v6why", V6.WhyText(out))
      end
      local Pl = DR.Plan
      for _, it in ipairs(seq) do
        if it.catch then
          local key = tostring(p.cur) .. ":" .. tostring(it.s.mobs[1])
          if L.v6catch ~= key then
            L.v6catch = key
            Pl.Log("catchup", format("%s (level %.2f, the stay leaves at %s)", it.s.note, v6s.lvEnd or 0, tostring(v6s.leave)), p)
          end
        end
      end
      for _, q in ipairs(v6s.fold or NO_LIST) do
        L.v6fold = L.v6fold or {}
        if not L.v6fold[q] then
          L.v6fold[q] = true
          Pl.Log("fold", format("Off the plan: %+d min to 60. Folding in %s.", floor((v6s.drift or 0) / 60 + 0.5),
            DR.Nav.QuestName and DR.Nav.QuestName(q) or tostring(q)), p)
        end
      end
      return out
    end

    local WORD = { travel = "the walk", work = "the work", risk = "the risk of time", gates = "levels short",
      pen = "your preferences", exit = "the way on", tail = "the rest of the plan", miss = "what the next stop needs",
      log = "the log left" }
    V6.WORD = WORD
    local function mins(sec) return format("%.1f min", (sec or 0) / 60) end
    -- One line for the nd record.
    function V6.WhyText(w)
      if not w.alt then return format("line: %s first (stay %d of %d)", w.first, w.stay or 0, w.of or 0) end
      if w.kept and (w.dsec or 0) < 0 then -- new #127: the line you are on, kept within the keep margin
        return format("line: %s first, kept; %s first would save %.1f min", w.first, w.alt, -w.dsec / 60)
      end
      if w.tie then return format("line: %s first; %s first is about equal (%+.1f min)", w.first, w.alt, w.dsec / 60) end
      return format("line: %s first; %s first adds %s (%s %+.1f min)", w.first, w.alt, mins(w.dsec), WORD[w.largest]
        or tostring(w.largest), (w.diff[w.largest] or 0) / 60)
    end
    -- /dr why (UI.lua): the decision record of the plan in hand, in the words of docs/DESIGN-V6.md 5.11. -> lines
    function V6.WhyLines(route)
      local w = type(route) == "table" and type(route.live) == "table" and route.live.why6 or nil
      if type(w) ~= "table" then return {} end
      local out = { "NOW  " .. tostring(w.first) }
      -- #121: where the stay ends at your level now (Plan.StayEnd), while it is still the plan's current stay on the
      -- same map; else the end the record was made with
      local Pl, ends = DR.Plan, nil
      local p = Pl and Pl.Get and Pl.Get()
      local s = p and w.stay and p.cur == w.stay and type(p.stays) == "table" and p.stays[w.stay]
      if type(s) == "table" and s.map == w.map and Pl.StayEnd then
        ends = Pl.StayEnd(p, w.stay, Pl.LevelNow and Pl.LevelNow())
      end
      out[#out + 1] = format("     on plan: %s (%s to %s), stay %d of %d", mapName(w.map), DR.Lv(w.enter or 0),
        DR.Lv(ends or w.ends or w.leave or 0), w.stay or 0, w.of or 0)
      local t = w.terms or {}
      out[#out + 1] = format("     this line: %s walking, %s of work, then %s on to %s", mins(t.travel), mins(t.work),
        mins(t.exit), tostring(w.exit or "the next stay"))
      if w.alt and w.kept and (w.dsec or 0) < 0 then
        out[#out + 1] = format("     instead: %s first would save %.1f min; kept the line you are on (under %d s)", w.alt,
          -w.dsec / 60, DR.Search.K.KEEP_SEC or 0)
      elseif w.alt and w.tie then
        out[#out + 1] = format("     instead: %s first is about equal (%+.1f min); staying with the plan", w.alt, w.dsec / 60)
      elseif w.alt then
        out[#out + 1] = format("     instead: %s first would add ~%s (%s %+.1f min)", w.alt, mins(w.dsec),
          WORD[w.largest] or tostring(w.largest), (w.diff[w.largest] or 0) / 60)
      end
      -- #396: staying in the zone you are in, priced against this line ("leave Riverglades: +N min to 60 if you stay")
      if type(w.hereLine) == "string" and w.hereLine ~= "" then out[#out + 1] = "     " .. w.hereLine end
      if w.rung and w.rung > 0 then
        out[#out + 1] = format("     drift: D%d%s", w.rung, w.short and " (this stay ends short of its level)" or "")
      end
      local e = w.eta
      local FH = DR.Plan and DR.Plan.FmtH
      if e and e.h and FH then
        local band = e.lo and format(" (%s to %s)", FH(e.lo * 3600), FH(e.hi * 3600)) or ""
        out[#out + 1] = format("     60 in ~%s of play%s", FH(e.h * 3600), band)
      end
      return out
    end
    Replan.V6WhyLines = V6.WhyLines

    -- The quest ledger of the current stay (docs/DESIGN-V6.md 5.10), written to the plan (Plan.SetLedger): the quests of the
    -- search (in the line: "plan"; left out: "reserve" when its seconds are under the ask for its XP, "skip" over it), then the
    -- stay's others: "done", "skip" (the live router's gates; grey), "unverified", "plan" (for a later step or line), "locked".
    local LOCKED = { level = true, hard = true, parent = true, chain = true, breadcrumb = true, ["not yet"] = true,
      exclusive = true, disabled = true, questie = true, gated = true, group = true, over = true }
    function V6.Ledger(p, v6s, info, level)
      local N = DR.Nav
      local st = p.stays[p.cur]
      if not st then return nil end
      local bid, ask = DR.Plan.BidAsk(p, p.cur, v6s.lvEnd or level)
      bid = max(bid or 0, v6s.least or 0) -- (#1503: what the search held the quests against)
      ask = max(ask or 0, bid)
      local led = {}
      for q, m in pairs(info.marginal or NO_LIST) do
        local v, why
        if m.line then
          v = "plan"
        elseif (m.xp or 0) <= 0 then
          v, why = "skip", "no XP"
        elseif m.sec <= m.xp * ask then
          v, why = "reserve", format("~%d min for %s XP: under the ask (%d min), over the bid (%d min)",
            floor(m.sec / 60 + 0.5), fmtInt(m.xp), floor(m.xp * ask / 60 + 0.5), floor(m.xp * bid / 60 + 0.5))
        else
          v, why = "skip", format("~%d min for %s XP; the plan makes that in %d", floor(m.sec / 60 + 0.5), fmtInt(m.xp),
            floor(m.xp * bid / 60 + 0.5))
        end
        local pays = v6s.pay and V6.Worth.Text(v6s.pay[q]) -- #1503
        if pays then why = why and why .. "; " .. pays or pays end
        led[q] = { verdict = v, sec = m.sec, xp = m.xp, why = why }
      end
      for k, q in ipairs(st.quests or NO_LIST) do
        if not led[q] then
          local e
          if N.TurnedIn(q) then
            e = { verdict = "done" }
          else
            local f = facts(q)
            local xp = N:QuestValueXP(q)
            xp = xp and floor(xp + 0.5) or nil
            local g = L.gated and L.gated[q]
            if not f then e = { verdict = "unverified", why = "not in the quest data" }
            elseif not xp or xp <= 0 then e = { verdict = "unverified", why = "no XP figure" }
            elseif g then e = { verdict = "skip", xp = xp, why = Replan.HoldWords(g, q, true) }
            elseif N.InLog(q) then
              e = { verdict = "plan", xp = xp, why = L.held and L.held[q] and ("in your log: " .. Replan.HoldWords(L.held[q], q)) or "in your log" }
            else
              local s1, w1 = status(q, f, level)
              if s1 == "now" then e = { verdict = "plan", xp = xp, why = "open: a later line of this stay" }
              elseif w1 == "deferred" then e = { verdict = "plan", xp = xp, why = "the plan takes it in another stay" }
              elseif s1 == "later" then e = { verdict = "locked", xp = xp, why = "a prerequisite first" }
              elseif LOCKED[w1] then e = { verdict = "locked", xp = xp, why = w1 }
              else e = { verdict = "skip", xp = xp, why = w1 } end
            end
          end
          led[q] = e
        end
        if k % 8 == 0 then pause() end
      end
      DR.Plan.SetLedger(p, p.cur, led, level)
      return led
    end

    -- #153: the locals the later parts use (each re-localizes them from Replan._)
    Replan._.V6, Replan._.mapName, Replan._.grindStep, Replan._.v6Route = V6, mapName, grindStep, v6Route
  end
end
