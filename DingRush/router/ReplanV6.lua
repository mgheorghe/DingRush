-- Replan, part 10/13 (#153): V6: the live router held to the plan's stay (new #77), stage helpers (new #85).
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
    -- V6 (#77, docs/DESIGN-V6.md 5.3, 5.5): the live router held to the plan's current stay (DingRush/plan/*.lua); Replan:V6Build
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
    function V6.Forget() nbMemo = {} end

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
    -- XP a second to the next level (#736: leg, kills and their deaths), else the other levels' best there, else the nearest.
    function V6.FallbackCamp(here, level, cls, around)
      local Pl, M = DR.Plan, DR.Model
      around = around or here
      local K6 = Pl.K
      local Lv = floor(level)
      local need = max(1, (Pl.XP[Lv] or 0) * (1 - (level - Lv)))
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
      for _, id in ipairs(order) do
        local lo, hi, elite, hostile = mobInfo(id)
        if lo and hostile and hi > 1 and hi <= V6.HOSTILE_MAX then
          local ml = (lo + hi) / 2
          local s1, pd, x1 = M.Grind(Lv, ml, elite, cls, 1, gf, spec, pf)
          if x1 and x1 > 0 then
            local n = math.ceil(need / x1)
            for m, pts in pairs(spawnsByMap(id)) do
              if #pts >= K6.campSpawns then
                local c = centre(pts)
                local spot = { map = m, x = c[1], y = c[2] }
                local win = ml >= Lv - K6.fallbackLo and ml <= Lv + K6.fallbackHi
                if nextTo(around.map, m) and (win or K6.grindRisk) then
                  local cur = win and best or out
                  local work = n * s1 + COST.RiskSec(n * (pd or 0) * rm, spot, level)
                  if not cur or need / max(1, work) >= cur.rate then -- (no leg can make it dearer: skip the travel)
                    local rate = need / max(1, (COST.Travel(here, spot) or 0) + work)
                    if not cur or rate > cur.rate or (rate == cur.rate and id < cur.npc) then
                      cur = { npc = id, spot = spot, ml = ml, elite = elite, how = win and "best" or "priced", rate = rate }
                      if win then best = cur else out = cur end
                    end
                  end
                elseif not (best or out) then
                  local d = DR.Nav.PointDistance(around, spot)
                  if d and (not near or d < near.d or (d == near.d and id < near.npc)) then
                    near = { npc = id, spot = spot, ml = ml, elite = elite, how = "nearest", d = d }
                  end
                end
              end
            end
          end
        end
        pause()
      end
      V6.last = { cands = #order, best = best and best.npc, out = out and out.npc, near = near and near.npc } -- (/dr v6, tests)
      return best or out or near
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
      local e = p.eta
      if type(e) == "table" and e.sec then out.eta = { sec = e.sec, pace = e.pace, lo = e.lo, hi = e.hi } end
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
      if e and e.sec and FH then
        out[#out + 1] = format("     60 in ~%s of play (%s to %s)", FH(e.sec * (e.pace or 1)), FH(e.sec * (e.lo or 1)),
          FH(e.sec * (e.hi or 1)))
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
      bid, ask = bid or 0, ask or 0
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
