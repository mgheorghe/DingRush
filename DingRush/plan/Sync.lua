-- Plan, part 2/5 (#153): the plan's sources (the Atlas, the warm stays, the planner's route) and the record built
-- from them; the sync of its stays with your quests and level, the arrival, the guard, the play clock.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Plan = DR.Plan
local floor, max, min = math.floor, math.max, math.min
local format, ipairs, pairs, type, tonumber, tostring = string.format, ipairs, pairs, type, tonumber, tostring
-- #153: the earlier parts' locals (Plan._)
local K, now, levelNow, cur, rt, append = Plan._.K, Plan._.now, Plan._.levelNow, Plan._.cur, Plan._.rt, Plan._.append
---------------------------------------------------------------------------------------------------- the sources
Plan.sources = {} -- [faction] = {meta, routes = {["race:CLASS"] = function() return stays end}}

-- DingRush_Plan_<A|H>/Plans.lua (tools/plan6.py) hands its stays over while it loads.
function Plan.AddSource(meta, routes)
  if type(meta) ~= "table" or type(routes) ~= "table" then return end
  Plan.sources[meta.faction or "?"] = { meta = meta, routes = routes }
end

local function charInfo()
  local race, cls, faction
  if UnitRace then local ok, _, _, id = pcall(UnitRace, "player"); race = ok and tonumber(DR.Plain and DR.Plain(id) or id) end
  if UnitClass then local ok, _, c = pcall(UnitClass, "player"); cls = ok and (DR.Plain and DR.Plain(c) or c) end
  if UnitFactionGroup then local ok, f = pcall(UnitFactionGroup, "player"); faction = ok and (DR.Plain and DR.Plain(f) or f) end
  return race, type(cls) == "string" and cls or "WARRIOR", faction == "Horde" and "Horde" or "Alliance"
end
Plan.CharInfo = charInfo

-- The warm stays of a race and class from the plan plugin (loaded on demand) -> a fresh list and its stamp, or nil.
function Plan.SourceStays(faction, key)
  local s = Plan.sources[faction]
  local D = DR.Data
  if not s and D and D.List then
    for _, e in ipairs(D:List() or NO_LIST) do
      if e.kind == "plan6" and e.faction == faction then D:Load(e.name) end
    end
    s = Plan.sources[faction]
  end
  local f = s and s.routes[key]
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f)
  if not ok or type(v) ~= "table" or #v == 0 then return nil end
  return v, tonumber(s.meta.made)
end

-- new #82: the Atlas (DingRush_Atlas, on demand): its files hand over their plans and options as they load.
Plan.atlas = {}      -- [faction] = {meta, plans = {["race:CLASS"] = function() return plan end}}
Plan.atlasOpts = {}  -- [faction] = {[lo] = {meta, opts}} (the options, for the game's repair: step C5)
function Plan.AddAtlas(meta, plans)
  if type(meta) ~= "table" or type(plans) ~= "table" then return end
  local f = meta.faction or "?"
  local a = Plan.atlas[f] or { meta = meta, plans = {} }
  a.meta = meta
  for k, fn in pairs(plans) do a.plans[k] = fn end
  Plan.atlas[f] = a
end
function Plan.AddAtlasOptions(meta, opts)
  if type(meta) ~= "table" or type(opts) ~= "table" then return end
  local f = meta.faction or "?"
  Plan.atlasOpts[f] = Plan.atlasOpts[f] or {}
  Plan.atlasOpts[f][tonumber(meta.lo) or 0] = { meta = meta, opts = opts }
end
local function clockMs() return debugprofilestop and debugprofilestop() or nil end
local function atlasBase(key) return (tostring(key or ""):gsub(":dungeons$", "")) end
-- The option brackets of a faction holding a level (one argument) or overlapping levels lo..hi (#121: the zone swap's
-- pool and splice, from the bracket below your level up to 50_60; one: at most one loaded a call, the swap's job loads
-- one a run), each tried once -> how many loaded now.
function Plan.LoadAtlasOptions(faction, level, hi, one)
  local D = DR.Data
  if not (D and D.List) then return 0 end
  local lv, n = floor(tonumber(level) or levelNow()), 0
  local top = tonumber(hi) or lv
  rt.atlasOptTried = rt.atlasOptTried or {}
  for _, e in ipairs(D:List() or NO_LIST) do
    if e.kind == "atlasopts" and e.faction == faction and e.lo and e.hi and top >= e.lo and lv <= e.hi
      and not rt.atlasOptTried[e.name] then
      rt.atlasOptTried[e.name] = true
      if D:Load(e.name) then
        n = n + 1
        if one then break end
      end
    end
  end
  return n
end
-- #121: a loaded option by its id (any faction when none is named) -> the record or nil
function Plan.AtlasOption(id, faction)
  for f, bk in pairs(Plan.atlasOpts) do
    if faction == nil or f == faction then
      for _, b in pairs(bk) do
        local o = b.opts[id] or b.opts[tostring(id)] or b.opts[tonumber(id) or false]
        if o then return o end
      end
    end
  end
  return nil
end
-- #121: each part's quests (the loaded options of a faction: a part's are its single-part option's; a part with none
-- takes its smallest option's less the other parts' known quests; a quest that lands in two parts is in neither, so
-- one part's quests never mark another done), cached until another bracket loads -> {[part] = {q}}. pause: a job's.
function Plan.PartQuests(faction, pause)
  local bk = Plan.atlasOpts[faction] or {}
  local nb = 0
  for _ in pairs(bk) do nb = nb + 1 end
  local c = rt.partQ
  if c and c.faction == faction and c.nb == nb and c.src == bk then return c.q end
  pause = pause or function() end
  local q, best = {}, {}
  for _, b in pairs(bk) do
    for _, o in pairs(b.opts) do
      local ps = type(o) == "table" and o.parts or nil
      if ps and #ps == 1 then q[ps[1]] = o.q or {} end
    end
    pause()
  end
  for _, b in pairs(bk) do
    for _, o in pairs(b.opts) do
      for _, part in ipairs(type(o) == "table" and o.parts or NO_LIST) do
        if not q[part] and (not best[part] or #o.parts < #best[part].parts) then best[part] = o end
      end
    end
    pause()
  end
  for part, o in pairs(best) do
    local other = {}
    for _, x in ipairs(o.parts) do for _, qq in ipairs(q[x] or NO_LIST) do other[qq] = true end end
    local own = {}
    for _, qq in ipairs(o.q or NO_LIST) do if not other[qq] then own[#own + 1] = qq end end
    q[part] = own
  end
  local n = {}
  for _, qs in pairs(q) do for _, qq in ipairs(qs) do n[qq] = (n[qq] or 0) + 1 end end
  local out = {}
  for part, qs in pairs(q) do
    local t = {}
    for _, qq in ipairs(qs) do if n[qq] == 1 then t[#t + 1] = qq end end
    out[part] = t
  end
  q = out
  rt.partQ = { faction = faction, nb = nb, src = bk, q = q }
  return q
end
-- #121: a part is done when every one of its quests is turned in (isDone: default the quest log's turned-in flag)
function Plan.PartDone(part, isDone, faction)
  local qs = Plan.PartQuests(faction)[part]
  if not qs or #qs == 0 then return false end
  isDone = isDone or Plan._.turnedIn
  for _, q in ipairs(qs) do if not isDone(q) then return false end end
  return true
end
-- The Atlas of a faction -> {meta, plans} or nil. One addon a race and class ("DingRush_Atlas_<Race>_<CLASS>", kind
-- "atlas", its pair in X-DingRush-Keys) and one a faction and bracket for the options (kind "atlasopts"); only the key's
-- pair and your bracket's options load, once a key (rt.atlasLoad, for /dr plan perf). An older layout loads whole; rt.atlasTried = true stops any load.
local function atlasOf(faction, key)
  local a = Plan.atlas[faction]
  local D = DR.Data
  local base = atlasBase(key)
  local tried = rt.atlasTried
  if tried == true then return a end
  if type(tried) ~= "table" then tried = {}; rt.atlasTried = tried end
  if not (a and a.plans[key]) and D and D.List and not tried[base] then
    tried[base] = true
    local t0, m0 = clockMs(), collectgarbage and collectgarbage("count")
    local names = {}
    for _, e in ipairs(D:List() or NO_LIST) do
      if e.kind == "atlas" and (not e.faction or e.faction == faction) and (not e.keys or e.keys[base]) then
        if D:Load(e.name) then names[#names + 1] = e.name end
      end
    end
    pcall(Plan.LoadAtlasOptions, faction)
    local t1, m1 = clockMs(), collectgarbage and collectgarbage("count")
    local L = rt.atlasLoad or { ms = 0, kb = 0, n = 0, names = {} }
    L.ms = (t0 and t1) and (L.ms or 0) + t1 - t0 or L.ms
    L.kb = (m0 and m1) and (L.kb or 0) + m1 - m0 or L.kb
    for _, nm in ipairs(names) do L.n = (L.n or 0) + 1; L.names[#L.names + 1] = nm end
    rt.atlasLoad = L
    a = Plan.atlas[faction]
  end
  return a
end
-- The Atlas plan of a race and class -> a fresh copy of it and the plugin's build, or nil.
function Plan.AtlasPlan(faction, key)
  local a = atlasOf(faction, key)
  local f = a and a.plans[key]
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f)
  if not ok or type(v) ~= "table" or type(v.stays) ~= "table" or #v.stays == 0 then return nil end
  return v, a.meta and a.meta.build
end
-- new #83: whether the Atlas has a plan for the key, and its build, without copying it (Plan.Ensure's check)
function Plan.AtlasHas(faction, key)
  local a = atlasOf(faction, key)
  if not (a and type(a.plans[key]) == "function") then return nil end
  return true, a.meta and a.meta.build
end

-- What the game knows of a mob and of a distance, for Plan.Regroup on a route held in the game.
local function gameOpts()
  local function npc(id)
    local Nd = _G.NpcDB
    if not (type(Nd) == "table" and Nd.Get) then return nil end
    local ok1, lo = pcall(Nd.Get, id, "minLevel")
    local ok2, hi = pcall(Nd.Get, id, "maxLevel")
    local ok3, rank = pcall(Nd.Get, id, "rank")
    lo, hi = ok1 and tonumber(lo), ok2 and tonumber(hi)
    if not lo or lo <= 0 then return nil end
    return lo, (hi and hi > 0) and hi or lo, ok3 and tonumber(rank) or 0
  end
  local function dist(a, b)
    local PD = DR.Nav and DR.Nav.PointDistance
    return PD and PD(a, b) or nil
  end
  return { npc = npc, dist = dist }
end

local function routeSteps(r)
  return type(r) == "table" and type(r.steps) == "table" and #r.steps > 0 and r.steps or nil
end

-- #388: gear picks on a planner route's steps ({name, sec} on a step's gear, or one gear table) for the plan page.
function Plan.GearFromSteps(steps)
  local out = {}
  for _, st in ipairs(type(steps) == "table" and steps or NO_LIST) do
    local g = type(st) == "table" and st.gear
    if type(g) == "table" then
      if g.name and tonumber(g.sec) then out[#out + 1] = { name = g.name, sec = tonumber(g.sec) } end
      for _, c in ipairs(g) do
        if type(c) == "table" and c.name and tonumber(c.sec) then
          out[#out + 1] = { name = c.name, sec = tonumber(c.sec) }
        end
      end
    end
  end
  return out
end

-- Build the plan record: the Atlas plan (K.source "atlas"), else the character's planner route and the warm stays
-- past its top level -> plan or nil, why.
function Plan.Build()
  local race, cls, faction = charInfo()
  local wkey = tostring(race) .. ":" .. cls
  if K.source == "atlas" then
    -- #215: a duo's follower plays the leader's Atlas plan (its key as heard), priced for your class
    local D = DR.Duo
    local lead, s, lp, lb
    if D and D.LeadKey then lead, s = D.LeadKey(faction) end
    if lead then lp, lb = Plan.AtlasPlan(faction, lead) end
    if lp then
      local p = Plan.BuildAtlas(lp, lb, cls, faction, lead)
      p.key, p.duo = lead, { lead = s.name, key = lead }
      return p
    end
    -- new #105: the Atlas plan's variant with dungeon stages, when it has one (#231: Plan.DungeonStagesOn)
    local ap, build
    if Plan.DungeonStagesOn and Plan.DungeonStagesOn() then ap, build = Plan.AtlasPlan(faction, wkey .. ":dungeons") end
    if not ap then ap, build = Plan.AtlasPlan(faction, wkey) end
    if ap then return Plan.BuildAtlas(ap, build, cls, faction, wkey) end
    -- new #112: the Atlas is the default source; a pair with no plan or plugin plays the route's plan, said once
    if not rt.saidNoAtlas and DR.Print then
      rt.saidNoAtlas = true
      DR.Print("no Atlas plan for your race and class (" .. wkey .. "): playing the route plan")
    end
  end
  local stays, source, key, srcMade = {}, "warm", wkey, nil
  local own = DR.ForChar and DR.ForChar(_G.DingRushRoutes) or nil
  local top, gearSteps = 1, nil
  if type(own) == "table" and own.source == "plan" and routeSteps(own) then
    stays = Plan.Regroup(own.steps, gameOpts())
    source, key, srcMade = "route", DR.CharKey and DR.CharKey() or wkey, tonumber(own.made)
    top = tonumber(own.toLevel) or (stays[#stays] and stays[#stays].enter) or 1
    gearSteps = own.steps
  end
  local warm, made = Plan.SourceStays(faction, wkey)
  if not warm then
    local Pl = DR.Plugins
    local seed = Pl and Pl.seed and Pl.seed.route
    local N = DR.Nav
    if not routeSteps(seed) and N and N.route and N.route.source == "warm" then seed = N.route end
    if routeSteps(seed) and seed ~= own then warm, made = Plan.Regroup(seed.steps, gameOpts()), tonumber(seed.made) end
  end
  local tail = {}
  for _, s in ipairs(warm or NO_LIST) do
    if s.leave > top then
      if #tail == 0 and #stays > 0 then s.enter = max(s.enter, top) end
      tail[#tail + 1] = s
    end
  end
  if #stays > 0 and #tail > 0 then stays[#stays].leave = tail[1].enter end
  append(stays, tail)
  if #stays == 0 then return nil, "no route to make a plan from (no planner route, no warm start for " .. wkey .. ")" end
  for i, s in ipairs(stays) do
    s.id, s.done, s.got, s.played = i, false, 0, 0
    for _, g in ipairs(s.grinds or NO_LIST) do g.map = g.map or s.map end
  end
  local p = { v = 1, made = time and time() or 0, source = source, key = key, srcMade = srcMade or made,
    class = cls, faction = faction, stays = stays, cur = 1, eta = { sec = 0, pace = K.pace, lo = K.paceLo, hi = K.paceHi },
    log = {}, played = 0, learn = { n = 0, m = 0 } }
  local picks = Plan.GearFromSteps(gearSteps) -- #388
  if #picks > 0 then p.gear = picks end
  for _, s in ipairs(stays) do s.sec, s.pk = Plan.Price(s, s.enter, cls, nil), Plan.PriceKinds(s, s.enter, cls, nil) end
  return p
end

-- The saved plan when it still fits (this character's personal route the one it was made from), else a new one
-- -> plan or nil, why. new #83: pause (Replan:V6Build's coroutine) works a new Atlas plan's tail table out in slices.
function Plan.Ensure(pause)
  local p = Plan.Get()
  local own = DR.ForChar and DR.ForChar(_G.DingRushRoutes) or nil
  local stale = p and p.source ~= "atlas" and type(own) == "table" and own.source == "plan"
    and tonumber(own.made) ~= tonumber(p.srcMade)
  -- new #82: an Atlas plan whose plugin build changed, or a plan of another source than the setting's, is remade
  if p and not stale then
    if K.source == "atlas" then
      local race, cls, faction = charInfo()
      local key = tostring(race) .. ":" .. cls
      local want = Plan.DungeonStagesOn and Plan.DungeonStagesOn() and Plan.AtlasHas(faction, key .. ":dungeons") and
        key .. ":dungeons" or key
      -- #215: a duo's follower wants the leader's plan (Plan.Build's rule), when the Atlas has it
      local D = DR.Duo
      local lead = D and D.LeadKey and D.LeadKey(faction)
      if lead and Plan.AtlasHas(faction, lead) then want = lead end
      local has, build = Plan.AtlasHas(faction, want)
      stale = has ~= nil and (p.source ~= "atlas" or tonumber(build) ~= tonumber(p.srcMade) or (p.key ~= want))
    else
      stale = p.source == "atlas"
    end
  end
  local np, why
  if p and not stale and not p.cur then
    -- past the plan's last stay before 60 (a plan made from one warm bracket, without the plan plugin): once a
    -- level, a plan from the route held now is tried; it is taken when it has a stay ahead
    local lv = floor(levelNow())
    if lv < 60 and rt.tryLv ~= lv then
      rt.tryLv = lv
      np = Plan.Build()
      if np then
        Plan.Sync(np, nil, nil, true)
        if not np.cur then np = nil end
      end
    end
    if not np then return p end
  elseif p and not stale then
    return p
  end
  if not np then np, why = Plan.Build() end
  if not np then
    -- new #82: an Atlas plan under the route source (or the other way round) is not kept when nothing replaces it
    if p and stale and (p.source == "atlas") ~= (K.source == "atlas") then
      if type(DingRushLog) == "table" then DingRushLog.plan = nil end
      return nil, why
    end
    return p, why
  end
  -- what was learned and decided carries over (new #83: also from a record DR.CheckPlanSave dropped,
  -- DingRushLog.planCarry)
  local carry = p or (type(DingRushLog) == "table" and type(DingRushLog.planCarry) == "table"
    and DingRushLog.planCarry) or nil
  if carry then
    np.log, np.learn, np.played = carry.log or {}, carry.learn or np.learn, carry.played or 0
    -- #365: the shown drift carries into an Atlas plan with its numbers, the ladder's restarts
    if np.source == "atlas" and np.atlas and np.atlas.arith then np.driftC = Plan.DriftCarry(carry) end
  end
  if type(DingRushLog) == "table" then DingRushLog.planCarry = nil end
  if type(DingRushLog) == "table" then DingRushLog.plan = np end
  rt.hold, rt.holdFor, rt.xpT = nil, nil, nil
  Plan.Log("made", np.source == "atlas" and format("plan made from the Atlas (build %s): %d stays",
    tostring(np.srcMade), #np.stays) or format("plan made from the %s route: %d stays", np.source == "route" and
    "planner's" or "warm", #np.stays), np)
  -- new #182: your zone swaps come back on the rebuilt plan: marked here, applied by Plan.SwapStep after its fight check
  if Plan.SwapMark then Plan.SwapMark(np) end
  Plan.Sync(np)
  if np.source == "atlas" then Plan.Tail(np, pause) end
  return np
end

---------------------------------------------------------------------------------------------------- sync
local function turnedIn(q)
  local N = DR.Nav
  return N and N.TurnedIn and N.TurnedIn(q) or false
end

-- The share of stay s still to play at level: by its planned hand-ins left and by its levels left, the smaller. got:
-- the hand-ins counted as done (default s.got).
local function shareLeft(s, level, got)
  local nh = #(s.handins or {})
  local share = nh > 0 and 1 - (got or s.got or 0) / nh or 1
  local span = (s.leave or 60) - (s.enter or 1)
  if span > 0 then share = min(share, ((s.leave or 60) - level) / span) end
  return max(0, min(1, share))
end
Plan.ShareLeft = shareLeft -- new #110: the Recorder's sy record prices its part of the stay with it

-- new #114: a stay's price kept for the same arguments (Plan.Sync re-times the plan every 10 s; the stays ahead are
-- priced at their enter level, the same each time): keyed by the stay, its price and grind tables, level, class, f,
-- ga and the Model
local priceMemo = setmetatable({}, { __mode = "k" })
local function priceOf(s, lv, cls, f, ga)
  local g1, g2, g3 = ga and ga[1], ga and ga[2], ga and ga[3]
  local e = priceMemo[s]
  if e and e[1] == lv and e[2] == cls and e[3] == f and e[4] == g1 and e[5] == g2 and e[6] == g3 and e[7] == s.price
    and e[8] == s.grinds and e[9] == DR.Model then
    return e[10]
  end
  local T = Plan.Price(s, lv, cls, f, ga)
  priceMemo[s] = { lv, cls, f, g1, g2, g3, s.price, s.grinds, DR.Model, T }
  return T
end

-- Seconds of the plan from its current stay on, priced now (the current stay by the share of it left).
local function leftOf(p, level, f, ga)
  local sec = 0
  for i = p.cur or (#p.stays + 1), #p.stays do
    local s = p.stays[i]
    if not s.done then
      local T = priceOf(s, max(level, s.enter), p.class, f, ga)
      if i == p.cur then T = T * shareLeft(s, level) end
      sec = sec + T
    end
  end
  return floor(sec + 0.5)
end

-- The measured pace (played over priced on finished stays, Model.Shrink around K.pace) and its band. new #83: an Atlas
-- plan's seconds are played time (K.atlasPace before anything is measured), a route's are priced (K.pace).
local function arith(p) return type(p) == "table" and p.source == "atlas" and type(p.atlas) == "table" and p.atlas.arith end
function Plan.Prior(p) return arith(p) and K.atlasPace or K.pace end
function Plan.Pace(p)
  local M = DR.Model
  local l = p and p.learn
  local n, m = l and tonumber(l.n) or 0, l and tonumber(l.m) or 0
  local f = (M and M.Shrink and n > 0) and M.Shrink(n, m, K.paceN0) or 1
  local pace = Plan.Prior(p) * f
  return pace, K.paceLo * f, K.paceHi * f, n
end

-- The arrival: eta = {sec (priced seconds left), pace, lo, hi, drift}. new #83: an Atlas plan is re-timed by
-- arithmetic on its own numbers (Plan.AtlasRetime); isDone(q) as Plan.Sync's.
function Plan.Retime(p, level, isDone)
  p = p or Plan.Get()
  if not p then return nil end
  if arith(p) and DR.PlanSearch and DR.PlanSearch.Retime then
    return Plan.AtlasRetime(p, level or levelNow(), isDone)
  end
  local COST = DR.Replan and DR.Replan.COST
  local f = COST and COST.KillF and COST.KillF() or nil
  local ga = COST and COST.GrindArgs and { COST.GrindArgs() } or nil
  local pace, lo, hi = Plan.Pace(p)
  level = level or levelNow()
  p.eta = { sec = leftOf(p, level, f, ga), pace = floor(pace * 100 + 0.5) / 100,
    lo = floor(lo * 100 + 0.5) / 100, hi = floor(hi * 100 + 0.5) / 100, drift = Plan.DriftSec(p, level) }
  if K.behindDrift and Plan.HeldDrift then p.eta.held = Plan.HeldDrift(p, level) end -- #281
  return p.eta
end

-- Drift in seconds: the play so far against the plan's own schedule at this point (the priced seconds of the stays
-- behind you and of the share of the current one done, x the pace). Positive: behind; negative: ahead.
-- (#606: done quests are priced at your level now, their XP in it: XP already earned is credited once, by the level)
function Plan.DriftSec(p, level)
  level = level or levelNow()
  -- new #83: an Atlas plan's drift is its arrival's move since taken: the play since, less the plan's seconds it took
  -- off the way, x the pace
  local a0 = arith(p) and p.atlas.at0
  -- (new #115: a schedule taken before the pricing context was kept: Plan.AtlasRetime starts it again)
  if type(a0) == "table" and a0.v ~= 2 then return 0 end
  if type(a0) == "table" and type(p.eta) == "table" and tonumber(p.eta.sec) then
    local pace, sec = Plan.Pace(p), p.eta.sec
    -- #365: a newly measured pace prices the play ahead, not the play behind: the schedule is re-based so the drift stays
    local p0 = tonumber(a0.pace)
    if p0 and p0 > 0 and pace > 0 and p0 ~= pace then a0.left = sec + p0 * ((tonumber(a0.left) or 0) - sec) / pace end
    a0.pace = pace
    return floor((tonumber(p.played) or 0) - (tonumber(a0.played) or 0) - pace * ((tonumber(a0.left) or 0) - sec) + 0.5)
  end
  local sched = 0
  for i = 1, (p.cur or #p.stays + 1) - 1 do sched = sched + (tonumber(p.stays[i].sec) or 0) end
  local c = p.cur and p.stays[p.cur]
  if c then sched = sched + (tonumber(c.sec) or 0) * (1 - shareLeft(c, level)) end
  local pace = Plan.Pace(p)
  return floor((tonumber(p.played) or 0) - pace * sched + 0.5)
end
-- (the same in whole minutes, for the log)
function Plan.Drift(p) return floor(Plan.DriftSec(p) / 60 + 0.5) end

-- new #110 (M4): the levels gained while a stay was current (lvAll), and of them those outside an instance (lvIn): a
-- stay teaches the pace only when FOLLOW.MIN_SHARE of its gain was earned outside instances (dungeon runs that
-- out-level a stay are not its play; a stay spans several maps, so the map is not asked)
local function inInstance()
  if not IsInInstance then return false end
  local ok, inside = pcall(IsInInstance)
  return ok and DR.Plain(inside) and true or false
end
local function creditStay(p, dl)
  local c = cur(p)
  if not (c and dl and dl > 0) then return end
  c.lvAll = (tonumber(c.lvAll) or 0) + dl
  if not inInstance() then c.lvIn = (tonumber(c.lvIn) or 0) + dl end
end
Plan.CreditStay = creditStay
local function earnedIn(s)
  local all = tonumber(s.lvAll) or 0
  local share = DR.Model and DR.Model.FOLLOW and DR.Model.FOLLOW.MIN_SHARE or 0.8
  return all > 0 and (tonumber(s.lvIn) or 0) >= share * all
end
Plan.EarnedIn = earnedIn

local function leave(p, i, why, t)
  local s = p.stays[i]
  s.done, s.why = true, why
  if why ~= "away" then s.backTop = nil end -- (#800: only a walk away keeps it)
  local M = DR.Model
  if (why == "hand-ins" or why == "level") and not s.backAt and (s.played or 0) >= K.paceMinSec and (s.sec or 0) > 0
    and M and M.Learn and earnedIn(s) then
    p.learn = type(p.learn) == "table" and p.learn or { n = 0, m = 0 }
    M.Learn(p.learn, s.played / Plan.Prior(p), s.sec)
  end
  if t then
    Plan.Log("left", format("stay %d (%s, %s-%s) left: %s; drift %+d min", i, DR.ZoneName(s.map), DR.Lv(s.enter),
      DR.Lv(s.leave), why, Plan.Drift(p)), p)
  end
end

-- #98: can planned hand-in q of stay s still be done in it, at level or once you are K.exhaustLevels higher? Not handed in
-- and in your log; or else taken in this stay (s.accepts; #100 K.takeAhead), its required level reached by then, no
-- excluded quest done, and its prerequisites (preQuestSingle: one, preQuestGroup: all) each done or a hand-in of this stay.
local function qdb(q, field)
  local D = DR.Data.Quests()
  if not (type(D) == "table" and D.Get) then return nil end
  local ok, v = pcall(D.Get, q, field)
  return ok and v or nil
end
local function setOf(list)
  local t = {}
  for _, x in ipairs(type(list) == "table" and list or NO_LIST) do t[x] = true end
  return t
end
local function handinOpen(q, level, isDone, s, sets, seen)
  if isDone(q) then return false end
  local N = DR.Nav
  if N and N.InLog and N.InLog(q) then return true end
  if s.accepts and not sets.acc[q] and not K.takeAhead then return false end
  if (tonumber(qdb(q, "requiredLevel")) or 1) > level + K.exhaustLevels then return false end
  local ex = qdb(q, "exclusiveTo")
  for _, x in ipairs(type(ex) == "table" and ex or NO_LIST) do if isDone(x) then return false end end
  seen[q] = true
  local function met(x)
    if isDone(x) then return true end
    return sets.hin[x] and not seen[x] and handinOpen(x, level, isDone, s, sets, seen) or false
  end
  local ok = true
  local p1 = qdb(q, "preQuestSingle")
  if type(p1) == "table" and #p1 > 0 then
    ok = false
    for _, x in ipairs(p1) do if met(x) then ok = true break end end
  end
  local pg = qdb(q, "preQuestGroup")
  for _, x in ipairs(ok and type(pg) == "table" and pg or NO_LIST) do if not met(x) then ok = false break end end
  seen[q] = nil
  return ok
end
function Plan.HandinOpen(q, level, isDone, s)
  s = s or {}
  return handinOpen(q, level, isDone or turnedIn, s, { acc = setOf(s.accepts), hin = setOf(s.handins) }, {})
end

-- new #98 (K.exhaust): stay s is used up: you have reached it (a stay above you is the fallback's, never exhausted),
-- none of its planned hand-ins can still be done (Plan.HandinOpen) and no route grind of it is ahead of you (V6Build
-- would play one before the fallback, Plan.DueGrind forced).
function Plan.Exhausted(s, level, isDone, p, i)
  if not K.exhaust or level < (tonumber(s.enter) or 1) then return false end
  isDone = isDone or turnedIn
  local cap = Plan.CatchCap(p, i, level, isDone)
  for _, g in ipairs(s.grinds or NO_LIST) do if level < Plan.GrindTo(g, cap) - 1e-6 then return false end end
  local sets = { acc = setOf(s.accepts), hin = setOf(s.handins) }
  for _, q in ipairs(s.handins or NO_LIST) do if handinOpen(q, level, isDone, s, sets, {}) then return false end end
  return true
end

-- new #115: Plan.OnStay(fn): fn(plan, new stay index, old stay index or nil, quiet) runs at the end of Plan.Sync with
-- the arrival re-timed, when the stay changes (the announcement, a new zone's clean-up offer). A hook that errors is
-- reported and does not stop the others.
local stayHooks = {}
function Plan.OnStay(fn)
  if type(fn) == "function" then stayHooks[#stayHooks + 1] = fn end
end

-- Mark the stays done or part done from the quests you have done and your level (never a step pointer), and the current
-- stay; isDone(q) and level default to the game's. -> the current stay's index (nil: past the plan), changed. Done stays
-- stay done. #98: with K.exhaust a used-up current stay (Plan.Exhausted) is left ("exhausted", logged) for the next one.
function Plan.Sync(p, isDone, level, quiet)
  p = p or Plan.Get()
  if not p then return nil end
  isDone, level = isDone or turnedIn, level or levelNow()
  local t = now()
  -- the clocks: play since the last look (a gap over 30 minutes is a logout or a pause, not play)
  if rt.lastT and t > rt.lastT and t - rt.lastT <= 1800 and not quiet then
    local dt = t - rt.lastT
    p.played = (tonumber(p.played) or 0) + dt
    local c = cur(p)
    if c then c.played = (tonumber(c.played) or 0) + dt end
  end
  -- (new #115: a quiet look leaves the clock where it is, so the next one adds the seconds it did not count; the first
  -- look and a gap over 30 minutes set it)
  if not quiet or not rt.lastT then rt.lastT = t end
  if not rt.lastLv or level > rt.lastLv + 1e-6 then rt.xpT = t end
  if rt.lastLv and level > rt.lastLv + 1e-6 and not quiet then creditStay(p, level - rt.lastLv) end -- new #110 (M4)
  rt.lastLv = level
  local old = p.cur
  -- new #115: a plan's first look (builders start at stay 1; a plan loaded from the save) is not a stay change
  local firstLook = not p.looked
  p.looked = true
  -- #215: a duo's follower judges the stays by the leader's level (its plan) and keeps up with the leader's stay
  local D = DR.Duo
  local lead = D and D.Following and D.Following(p)
  local judge = lead and min(level, tonumber(lead.level) or level) or level
  for i, s in ipairs(p.stays) do
    local got = 0
    for _, q in ipairs(s.handins or NO_LIST) do if isDone(q) then got = got + 1 end end
    s.got = got
    if not s.done then
      local nh = #(s.handins or {})
      local dk = s.dungeon and Plan.DungeonKey(s.dungeon)
      if dk and p.ran and (tonumber(p.ran[dk]) or 0) > 0 then leave(p, i, "dungeon", not quiet and i == old)
      elseif s.backAt then -- #800: taken up again (Plan.BackHere)
        local m = DR.Pos and (DR.PlanPos or DR.Pos)()
        if judge > (tonumber(s.backTop) or 0) then leave(p, i, "level", not quiet and i == old)
        elseif nh > 0 and got >= nh then leave(p, i, "hand-ins", not quiet and i == old)
        elseif m and m ~= s.map then leave(p, i, "away", not quiet and i == old)
        elseif Plan.BackLeft(s, judge, isDone) == 0 then leave(p, i, "exhausted", not quiet and i == old) end
      elseif judge >= (tonumber(s.leave) or 60) then
        leave(p, i, "level", not quiet and i == old)
        if K.backStay and got < nh then s.backTop = Plan.BackTop(p, i, s) end
      elseif nh > 0 and got >= nh then leave(p, i, "hand-ins", not quiet and i == old) end
    end
  end
  local lc = lead and tonumber(lead.cur)
  if lc then
    for i = 1, min(#p.stays, lc - 1) do if not p.stays[i].done then leave(p, i, "partner", not quiet and i == old) end end
  end
  local c
  for i, s in ipairs(p.stays) do if not s.done then c = i break end end
  local b, bxp, bsec
  if not lead then b, bxp, bsec = Plan.BackHere(p, c, judge, isDone) end
  if b then
    local s = p.stays[b]
    s.done, s.why, s.backAt, c = nil, nil, level, b
    if not quiet then
      Plan.Log("stay", format("stay %d (%s) taken up again at %.2f: %d XP at the bid pays its %d s", b,
        DR.ZoneName(s.map), level, floor(bxp + 0.5), floor(bsec + 0.5)), p)
    end
  end
  while c and Plan.Exhausted(p.stays[c], judge, isDone, p, c) do
    local s = p.stays[c]
    leave(p, c, "exhausted", false)
    if not quiet then
      Plan.Log("left", format("stay %d (%s, %s-%s) left: exhausted (none of its %d planned hand-ins can still be "
        .. "done at level %.2f or %s higher, %d done; no route grind ahead); drift %+d min", c, DR.ZoneName(s.map),
        DR.Lv(s.enter), DR.Lv(s.leave), #(s.handins or {}), level, tostring(K.exhaustLevels), s.got or 0,
        Plan.Drift(p)), p)
    end
    local nx
    for i = c + 1, #p.stays do if not p.stays[i].done then nx = i break end end
    c = nx
  end
  p.cur = c
  local changed = c ~= old
  if changed then
    rt.hold, rt.holdFor, rt.xpT, rt.awayT = nil, nil, t, nil
    if not quiet then
      local s = c and p.stays[c]
      Plan.Log("stay", s and format("stay %d entered: %s, levels %s-%s, %d quests, %d hand-ins planned, %d grinds",
        c, DR.ZoneName(s.map), DR.Lv(s.enter), DR.Lv(s.leave), #(s.quests or {}), #(s.handins or {}),
        #(s.grinds or {})) or "past the plan's last stay: the live router plans alone", p)
    end
  end
  if changed and c and p.source == "atlas" then
    -- new #83: the place of the stay you are in and of the next one (C3's line ends towards it), when the data has it
    Plan.StayAt(p, c)
    for i = c + 1, #p.stays do if not p.stays[i].done then Plan.StayAt(p, i) break end end
  end
  Plan.Retime(p, level, isDone)
  if changed and c then
    for _, fn in ipairs(stayHooks) do
      local ok, err = pcall(fn, p, c, (not firstLook) and old or nil, quiet)
      if not ok and DR.Error then DR:Error("plan stay hook", err) end
    end
  end
  return c, changed
end

-- #116: the level the plan leaves stay i at, the end of its row everywhere a stay is shown: the next stay's enter level (the
-- next one not done), never above the stay's leave level (Plan.LEAVE_SLACK) nor at or below its enter; the last stay ends at
-- its leave. At or past that enter level (level: the stay you are in) it lets go at its leave level. -> a level, or nil
function Plan.StayEnd(p, i, level)
  local s = type(p) == "table" and type(p.stays) == "table" and p.stays[i]
  if type(s) ~= "table" then return nil end
  local leave, enter = tonumber(s.leave), tonumber(s.enter)
  if not leave then return nil end
  local nx
  for j = i + 1, #p.stays do
    local o = p.stays[j]
    if type(o) == "table" and (s.done or not o.done) then nx = o break end
  end
  local upto = nx and tonumber(nx.enter) or leave
  if upto and leave and upto > leave then upto = leave end
  if upto and enter and upto <= enter then upto = leave end
  -- (stays overlap: already at or past the next one's enter level, say where this stay lets go)
  level = tonumber(level)
  if upto and level and level >= upto - 1e-9 and leave and leave > upto then upto = leave end
  return upto
end

-- #232 (K.catchNext): stay i's route grinds stop at its end (Plan.StayEnd), not at its leave level; a planned hand-in not
-- done that waits for a level up to its leave (its required level, or a router level gate: Replan live.gatedAt, live.waitAt)
-- moves the cap up to the first such level. -> the cap, or nil
function Plan.CatchCap(p, i, level, isDone)
  local s = K.catchNext and p and i and p.stays and p.stays[i]
  if not s then return nil end
  local up, lv = Plan.StayEnd(p, i), tonumber(s.leave) or 60
  if not up or up >= lv then return nil end
  isDone, level = isDone or turnedIn, level or levelNow()
  local R = DR.Replan
  local at = R and R.live and R.live.gatedAt or {}
  local at2 = R and R.live and R.live.waitAt or {}
  local wait
  for _, q in ipairs(s.handins or NO_LIST) do
    if not isDone(q) then
      local w = max(tonumber(qdb(q, "requiredLevel")) or 1, tonumber(at[q]) or 0, tonumber(at2[q]) or 0)
      if w > level + 1e-6 and w <= lv + 1e-6 and (not wait or w < wait) then wait = w end
    end
  end
  return wait and max(up, wait) or up
end

-- #232 (K.catchNext): the current stay is spent (the router has nothing of it to do now, no route grind is left and
-- you are at its end, Plan.StayEnd): it is left and the plan moves on. -> true when the stay changed
function Plan.Spend(p)
  local i = p and p.cur
  if not (i and p.stays[i]) then return false end
  leave(p, i, "spent", true)
  Plan.Sync(p)
  return p.cur ~= i
end

function Plan.StayText(p, i)
  local s = p and p.stays and p.stays[i]
  if not s then return nil end
  local upto = Plan.StayEnd(p, i, levelNow())
  local e = type(p.eta) == "table" and p.eta or {}
  local pace = tonumber(e.pace) or Plan.Pace(p)
  local sec = type(e.left) == "table" and tonumber(e.left[i]) or tonumber(s.sec)
  local when = ""
  if sec then
    local m = sec * pace / 60
    when = m < 60 and format(", about %d min", max(1, floor(m / 5 + 0.5) * 5)) or format(", about %s h", (Plan.Hours(m / 60):gsub("%.0$", "")))
  end
  return format("%s, until level %s%s", DR.ZoneName(s.map), upto and DR.Lv(upto) or "?", when)
end
-- The stay text said a moment ago (within 60 s) and not yet taken: the route notice of the plan made for the new stay
-- is that text with what comes next, and says nothing more in chat.
function Plan.TakeStayNote()
  local n = rt.stayNote
  if n and GetTime and GetTime() - n.t <= 60 then
    rt.stayNote = nil
    return n.text
  end
  return nil
end
-- new #115: the new stay, said once: "New zone: Stranglethorn Vale, until level 38, about 4 h." (Plan.StayEnd's
-- level; the time left of the stay by the arrival's re-time; "Next stay:" in the same zone): the route notice (the
-- tip row, click hides it) and one chat line. Nothing for the first plan, a load or a quiet look.
function Plan.AnnounceStay(p, i, old, quiet)
  if quiet or not old or not p.stays[i] then return end
  if rt.announced == p and rt.announcedAt == i then return end
  rt.announced, rt.announcedAt = p, i
  local body = Plan.StayText(p, i)
  if not body then return end
  local was = p.stays[old]
  local lead = (was and was.map == p.stays[i].map) and "Next stay: " or "New zone: "
  local text = lead .. body .. "."
  rt.stayNote = { text = text, t = GetTime and GetTime() or 0 } -- (the plan's install that follows carries it: Plan.TakeStayNote)
  local R = DR.Replan
  if R and GetTime then
    R.notice = { text = text, t = GetTime(), tip = { { title = "The plan's next stay" }, { "Where", DR.ZoneName(p.stays[i].map) },
      { "Until", "level " .. (body:match("until level ([%d%.]+)") or "?") }, "The plan moves on there by itself." } }
  end
  if DR.Print then DR.Print(text) end
end
Plan.OnStay(function(p, i, old, quiet) Plan.AnnounceStay(p, i, old, quiet) end)

-- #654: the objective progress of stay c's quests in the log rose since the last look (a count, an objective done)
local function objRose(c)
  local f = C_QuestLog and C_QuestLog.GetQuestObjectives
  if not f then return false end
  local n = 0
  for _, q in ipairs(c.quests or NO_LIST) do
    local ok, objs = pcall(f, q)
    for _, o in ipairs(ok and type(objs) == "table" and objs or NO_LIST) do
      if type(o) == "table" then n = n + (tonumber(o.numFulfilled) or 0) + (o.finished and 1 or 0) end
    end
  end
  local was = rt.objAt == c and rt.objN or nil
  rt.objAt, rt.objN = c, n
  return was ~= nil and n > was
end

-- The guard: K.guard s of play in a stay without XP or objective progress (#654) moves on (logged). -> true when it
-- moved.
function Plan.Guard(p, t)
  p = p or Plan.Get()
  local c = cur(p)
  t = t or now()
  -- new #82: a stay's clock starts when you reach its zone (the leg to a stage is planned travel, not a stay
  -- without XP), for at most K.guardTravel s of the way there; #590: a route plan's stay too
  if c and rt.xpT and DR.Pos then
    local m = DR.Pos()
    if m and c.map and m ~= c.map then
      rt.awayT = rt.awayT or t
      if t - rt.awayT < K.guardTravel then rt.xpT = t return false end
    elseif rt.awayT then
      rt.awayT, rt.xpT = nil, t -- (arrived: the clock starts now)
    end
  end
  if c and rt.xpT and objRose(c) then rt.xpT = t end
  if not c or not rt.xpT or t - rt.xpT < K.guard then return false end
  local i = p.cur
  leave(p, i, "guard", false)
  Plan.Log("left", format("stay %d (%s) left by the guard: %d min without XP; drift %+d min", i, DR.ZoneName(c.map),
    floor((t - rt.xpT) / 60 + 0.5), Plan.Drift(p)), p)
  rt.xpT = t
  Plan.Sync(p)
  return true
end

-- Every 2 s in the game (Replan:LiveTick): away, dead or a ghost, the guard's clock and the play clock wait.
function Plan.Tick(dt)
  local U = DR.U
  local away = U and (U.flag(UnitIsAFK) or U.flag(UnitIsDeadOrGhost))
  -- #265: time at a mailbox, the auction house or the bank (errands the plan does not price: alt mail, AH posting) is
  -- play, kept as its own line (p.off); only the guard's clock waits for it.
  if rt.win then -- (a window open for over 30 minutes is a flag that stuck, not an errand: the play clock's own gap)
    local t = now()
    for k, t0 in pairs(rt.win) do if t - t0 > 1800 then rt.win[k] = nil end end
  end
  local off = rt.win and next(rt.win) ~= nil
  if away or off then
    dt = dt or 2
    if rt.xpT then rt.xpT = rt.xpT + dt end
    if away and rt.lastT then rt.lastT = rt.lastT + dt end -- (away is not play)
    if off and not away then
      local p = Plan.Get()
      if p then p.off = (tonumber(p.off) or 0) + dt end -- (the Plan page's errands line)
    end
  end
end
-- new #115: an off-plan errand's window opened or closed (the game's own events, not the frames: TSM has its own)
function Plan.Window(kind, open)
  rt.win = rt.win or {}
  rt.win[kind] = open and now() or nil
end

-- #153: the locals the later parts use (Plan._)
Plan._.charInfo, Plan._.clockMs, Plan._.turnedIn, Plan._.arith = charInfo, clockMs, turnedIn, arith
Plan._.leave = leave
