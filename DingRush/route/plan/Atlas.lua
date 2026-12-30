-- Plan, part 3/5 (#153): the hold, the Atlas plan's re-time and tail (new #83), the stays' entry places, /dr plan perf.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Plan = DR.Plan
local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local format, ipairs, pairs, type, tonumber, tostring = string.format, ipairs, pairs, type, tonumber, tostring
-- the earlier parts' locals (Plan._)
local K, xpTo, levelNow, cur, rt = Plan._.K, Plan._.xpTo, Plan._.levelNow, Plan._.cur, Plan._.rt
local charInfo, clockMs, turnedIn, arith = Plan._.charInfo, Plan._.clockMs, Plan._.turnedIn, Plan._.arith
---------------------------------------------------------------------------------------------------- the hold
local HOLD = { why = "not in the plan's stay (v6)", v6 = true }
local LATER = { why = "the plan does this step of it in another stay (v6)", v6 = true }
local function qdb(q, field)
  local D = DR.Data.Quests()
  if not (type(D) == "table" and D.Get) then return nil end
  local ok, v = pcall(D.Get, q, field)
  return ok and v or nil
end
local function ids(v)
  local out = {}
  for _, x in ipairs(type(v) == "table" and v or NO_LIST) do if type(x) == "number" and x > 0 then out[#out + 1] = x end end
  return out
end
-- #232: the chain roots of a stay's quests: their prerequisites not handed in yet and their parent quest, to a fixed
-- point, planned in a stay before this one or in none; one a later stay plans is left to it -> set[q] = 7 (free to take)
local function addRoots(set, qs, p, now)
  local N, seen = DR.Nav, {}
  local function walk(q, d)
    if d > 8 or seen[q] then return end
    seen[q] = true
    local need = ids(qdb(q, "preQuestGroup"))
    local one = ids(qdb(q, "preQuestSingle"))
    local met = false
    for _, x in ipairs(one) do if N.TurnedIn(x) then met = true break end end
    if not met then for _, x in ipairs(one) do need[#need + 1] = x end end
    local par = tonumber(qdb(q, "parentQuest")) or 0
    if par > 0 then need[#need + 1] = par end
    for _, x in ipairs(need) do
      local i = Plan.StayOf(p, x)
      if not N.TurnedIn(x) and not (i and i > now) then
        set[x] = 7
        walk(x, d + 1)
      end
    end
  end
  for _, q in ipairs(qs or NO_LIST) do if not N.TurnedIn(q) then walk(q, 0) end end
end
-- #232: a quest no stay plans that an item starts (the live router never fetches one: it has no giver), or whose
-- prerequisite is such a quest handed in: when it reaches your log (or opens) it is a bonus, never held
local byItem, pre1 = {}, {} -- (QuestDB's facts, read once a quest)
local function bonus(q, p, d)
  d = d or 0
  if d > 4 or Plan.StayOf(p, q) then return false end
  local it = byItem[q]
  if it == nil then
    local sb = qdb(q, "startedBy")
    it = type(sb) == "table" and #ids(sb[1]) == 0 and #ids(sb[2]) == 0 and #ids(sb[3]) > 0
    byItem[q], pre1[q] = it, ids(qdb(q, "preQuestSingle"))
  end
  if it then return true end
  local N = DR.Nav
  for _, x in ipairs(pre1[q]) do
    if N.TurnedIn(x) and bonus(x, p, d + 1) then return true end
  end
  return false
end
-- The first stay of plan p that holds quest q (its quests), or nil.
function Plan.StayOf(p, q)
  if not (p and q) then return nil end
  if rt.qstayFor ~= p then
    local first, last = {}, {}
    for i, s in ipairs(p.stays) do
      for _, x in ipairs(s.quests or NO_LIST) do first[x] = first[x] or i; last[x] = i end
    end
    rt.qstay, rt.qlast, rt.qstayFor = first, last, p
  end
  return rt.qstay[q]
end

-- The hold (Router:Deferred): a quest not of the current stay is put off; so is one whose next step the route does in
-- another stay (stay.accepts, .completes, .handins). new #100, K.takeAhead: a hand-in of the stay not in your log may
-- be taken here anyway. -> the reason, or nil.
function Plan.Hold(q)
  if rt.unheld then return nil end
  local p = Plan.Get()
  local c = cur(p)
  if not (c and q) then return nil end
  if rt.holdFor ~= c then
    local set = {}
    for _, x in ipairs(c.quests or NO_LIST) do set[x] = 0 end
    for _, x in ipairs(c.accepts or NO_LIST) do set[x] = (set[x] or 0) + 1 end
    for _, x in ipairs(c.completes or NO_LIST) do set[x] = (set[x] or 0) + 2 end
    for _, x in ipairs(c.handins or NO_LIST) do set[x] = (set[x] or 0) + 4 end
    -- new #82: an Atlas stay's reserve quests (not in the plan: its top-ups when behind) are free to take
    for _, x in ipairs(c.free or NO_LIST) do if not set[x] then set[x] = 7 end end
    if K.holdRoots and p.source == "atlas" then addRoots(set, c.handins, p, p.cur or 0) end -- #232
    rt.hold, rt.holdFor = set, c
  end
  local f, aw = rt.hold[q], rt.away
  if aw and aw.stay == c then f = (aw.set[q] or (DR.Nav and DR.Nav.InLog(q))) and 7 or nil end -- #1393 (V6.AwayLine)
  if not f and Plan.Carried(q, p, c) then return nil end
  if not f and K.itemBonus and bonus(q, p) then return nil end -- #232
  if not f then
    -- dungeon mode is the player's choice (never fight the player): its dungeon's quests are not held
    local D = DR.Dungeon
    local ds = D and D.State and D:State()
    if ds then
      if rt.freeKey ~= ds.key then
        local free = {}
        local g = D.Guide and D.Guide(ds.key)
        for _, st in ipairs(g and type(g.steps) == "table" and g.steps or NO_LIST) do
          if st.q then free[st.q] = true end
          for _, x in ipairs(type(st.quests) == "table" and st.quests or NO_LIST) do free[x] = true end
        end
        rt.free, rt.freeKey = free, ds.key
      end
      if rt.free[q] then return nil end
    end
    return HOLD
  end
  if f == 7 or not c.accepts then return nil end -- (a plan made before A5a's accepts: the quest alone)
  -- #215: a quest of the stay your duo partner is on now goes with it, whatever step the plan holds it for
  local D = DR.Duo
  if D and D.MateHas and D.MateHas(q) then return nil end
  local N = DR.Nav
  if not N or N.TurnedIn(q) then return nil end
  local ok
  if not N.InLog(q) then ok = f % 2 == 1 or (K.takeAhead and f >= 4)
  elseif N.ObjectivesDone(q) then ok = f >= 4
  else ok = f % 4 >= 2 or f >= 4 end
  if ok then return nil end
  return LATER
end

-- What is left of log quest q is on map m: its turn-in, and its objectives unless done (Waste.QuestMaps: an objective
-- whose places are unknown, or none on m, fails).
local function leftOnMap(q, m, N)
  local W = DR.Waste
  local qm = m and W and W.QuestMaps and W.QuestMaps(q, N)
  if not (qm and qm.turnKnown and qm.turn[m]) then return false end
  if N.ObjectivesDone(q) then return true end
  return qm.objKnown and qm.obj[m] == true
end

-- A quest of a stay behind you still in your log that the hold lets through, read live (#119 P6). K.carryLog (new #82):
-- on an Atlas plan, any such quest; K.carryMaps (#119): on any plan, one of no stay ahead whose rest is on this stay's
-- map; K.offerAhead (#233): one of a later stay only whose rest is on this map. -> "log", "map", "ahead" or nil
function Plan.Carried(q, p, c)
  if not (q and (K.carryLog or K.carryMaps or K.offerAhead)) then return nil end
  p = p or Plan.Get()
  c = c or cur(p)
  local N = DR.Nav
  if not (c and N and N.InLog(q)) then return nil end
  local i, now = Plan.StayOf(p, q), p.cur or 0
  if K.offerAhead and i and i > now and leftOnMap(q, c.map, N) then return "ahead" end
  if not (i and i < now) then return nil end
  if K.carryLog and p.source == "atlas" then return "log" end
  if K.carryMaps and rt.qlast[q] < now and leftOnMap(q, c.map, N) then return "map" end
  return nil
end

-- new #82, #91: the live router's steps for an Atlas stay's quest carry its catalogue block's ID (stay.qb[q], the hash
-- Hubs.Learned reads, as a string) as step.hub; Nav keeps it as _hub and the Recorder's stays key on it. -> the route
function Plan.TagHubs(route, stay)
  local qb = type(stay) == "table" and stay.qb
  if not (type(qb) == "table" and type(route) == "table" and type(route.steps) == "table") then return route end
  for _, s in ipairs(route.steps) do
    local b = s.q and (qb[s.q] or qb[tostring(s.q)])
    if b then s.hub = tostring(b) end -- (a string: the recorder's stay matches hubs with string calls)
  end
  return route
end

-- The current stay's next route grind that is due: its planned hand-ins before it done (force: any one you are not past
-- yet). -> grind, its index
function Plan.DueGrind(p, force, isDone, level)
  p = p or Plan.Get()
  local c = cur(p)
  if not c then return nil end
  isDone, level = isDone or turnedIn, level or levelNow()
  local cap = Plan.CatchCap(p, p.cur, level, isDone)
  for i, g in ipairs(c.grinds or NO_LIST) do
    if level < Plan.GrindTo(g, cap) - 1e-6 and not (DR.AdviceBlocked and DR.AdviceBlocked("step:grind:" .. tostring(g.map) .. ":" .. tostring(g.untilLevel))) then
      if force then return g, i end
      local ok = true
      for _, q in ipairs(g.before or NO_LIST) do if not isDone(q) then ok = false break end end
      if ok then return g, i end
      return nil
    end
  end
  return nil
end

---------------------------------------------------------------------------------------------------- the Atlas plan
-- DESIGN-V6 5.3: an Atlas plan holds its own numbers (plan.atlas: stages, grinds, edges, kind errors, z0, L0, arith), so
-- the game re-times it by arithmetic (PlanSearch.Retime): stays[i].sec, eta, plan.tail[i], stays[i].en/.eno/.at. Without: Plan.Price.
local TAIL_D = { -0.2, -0.1, 0, 0.1, 0.2 }

-- Party, duo partner and the re-time's factors. f, spec, pf: kill factors (COST.GrindArgs; nil: nothing measured); kf:
-- the learned kind factors (nil: K.learnKinds off or nothing measured). level: the mount split.
local function retimeCtx(level)
  local COST = DR.Replan and DR.Replan.COST
  local f, spec, pf
  if COST and COST.GrindArgs then f, spec, pf = COST.GrindArgs() end
  if pf == 1 then pf = nil end
  local n
  if GetNumGroupMembers then
    local ok, v = pcall(GetNumGroupMembers)
    v = ok and tonumber(v) or 0
    if v > 1 then n = min(5, v) end
  end
  local D = DR.Duo -- #215: the duo partner as heard (nil: off, unheard or stale)
  local Kinds = Plan.Kinds -- #406: the schedule's learned kinds, as AtlasRetime prices with
  local kf = Kinds and Kinds.RetimeFactors and Kinds.RetimeFactors(level) or nil
  return f, spec, pf, n, D and D.Mate and D.Mate() or nil, kf
end

function Plan.BuildAtlas(ap, build, cls, faction, wkey)
  local stays = ap.stays
  for i, s in ipairs(stays) do
    s.id, s.done, s.got, s.played = i, false, 0, 0
    for _, g in ipairs(s.grinds or NO_LIST) do g.map = g.map or s.map end
  end
  local e
  if type(ap.em) == "table" then
    e = {}
    for k, v in pairs(ap.em) do e[k] = (tonumber(v) or 400) / 1000 end
  end
  local ok = e ~= nil and type(ap.seq) == "table" and type(ap.edge) == "table" and DR.PlanSearch ~= nil
  for _, a in ipairs(ok and ap.seq or NO_LIST) do
    if a.k == "stage" and not (a.kb and a.lo) then ok = false break end
  end
  local p = { v = 1, made = time and time() or 0, source = "atlas", key = ap.key or wkey, srcMade = build,
    class = cls, faction = faction, stays = stays, cur = 1,
    eta = { sec = 0, pace = ok and K.atlasPace or K.pace, lo = K.paceLo, hi = K.paceHi }, log = {}, played = 0,
    learn = { n = 0, m = 0 },
    atlas = { build = build, version = ap.version, source = ap.source, eta = ap.eta, band = ap.band,
      tail = ap.tail, seq = ap.seq, edge = ap.edge, S = ap.S, e = e, z0 = ap.z0, L0 = ap.L0, class = cls,
      teach = ap.teach, teachSpell = ap.teachSpell, -- (#553: the abilities its class quests teach, their spells)
      asm = type(ap.asm) == "table" and ap.asm or nil, -- (#597: what the guide assumed, the Plan page's line)
      arith = ok or nil, opt = type(ap.opt) == "table" and ap.opt or nil } } -- (#260: the options' costs)
  for _, s in ipairs(stays) do if s.dungeon then p.atlas.dungeons = true end end
  if not ok then
    for _, s in ipairs(stays) do s.sec, s.pk = Plan.Price(s, s.enter, cls, nil), Plan.PriceKinds(s, s.enter, cls, nil) end
    return p
  end
  for _, a in ipairs(ap.seq) do
    if type(a.dg) == "table" and a.dg.code and not a.dg.key then a.dg.key = Plan.DungeonKey(a.dg.code) end
  end
  -- the plan's own run from its start: each stay's seconds
  local PS = DR.PlanSearch
  local r = PS.Retime(p.atlas, { i = 1, L = tonumber(ap.L0) or 1, per = true, parts = true })
  local sec, pk = {}, {}
  for j, a in ipairs(PS.RetimeMeta(p.atlas).list) do
    local st, t = tonumber(a.st), r.sec[j]
    if st and t then
      sec[st] = (sec[st] or 0) + t
      pk[st] = Plan.AddParts(pk[st], r.parts and r.parts[j])
    end
  end
  if #stays > 0 then
    sec[#stays] = (sec[#stays] or 0) + (r.fin or 0)
    pk[#stays] = Plan.AddParts(pk[#stays], r.finParts)
  end
  for i, s in ipairs(stays) do
    s.sec = floor((sec[i] or 0) + 0.5)
    s.pk = Plan.RoundParts(pk[i]) -- #265: its seconds by kind (Plan.Kinds)
  end
  p.atlas.eta0 = floor(r.mean + 0.5)
  return p
end

-- Where the re-time starts from now: PlanSearch.Retime's `from` for an Atlas plan (see the section's header).
function Plan.AtlasFrom(p, level, isDone)
  isDone = isDone or turnedIn
  local list = DR.PlanSearch.RetimeMeta(p.atlas).list
  local c = p.cur
  -- #481: the race objective prices a launch's crowd from the first hour (PS.K.raceCrowd)
  local from = { L = level, share = {}, skip = {}, race = DR.Race and DR.Race() or nil, tree = DR.SpecTraits.ActiveTree() }
  if not c then from.i = #list + 1 return from end
  local i0
  for j, a in ipairs(list) do
    local st = tonumber(a.st)
    if st and st >= c then
      local s = p.stays[st]
      if st ~= c and s and s.done then
        from.skip[j] = true
      elseif (st == c or a.cs) and a.k == "stage" and type(a.q) == "table" and #a.q > 0 then -- (cs: new #182)
        local got = 0
        for _, q in ipairs(a.q) do if isDone(q) then got = got + 1 end end
        if got > 0 then from.share[j] = 1 - got / #a.q end
      end
      if not i0 and not from.skip[j] and (from.share[j] or 1) > 0 then i0 = j end
    end
  end
  from.i = i0 or (#list + 1)
  local s, a = p.stays[c], list[from.i]
  local m = DR.Pos and (DR.PlanPos or DR.Pos)()
  if m and s and a and tonumber(a.st) == c and m == s.map then from.here = true end
  -- new #182: a chosen stay not started yet, you not in it: the change of zone from where its swap was priced
  local z0 = type(s) == "table" and type(s.chosen) == "table" and s.chosen.z0 or nil
  if z0 ~= nil and not from.here and a and tonumber(a.st) == c
    and not (from.i > 1 and tonumber(list[from.i - 1].st) == c) then
    from.zone = z0
  end
  return from
end

-- new #115: the pricing context of the headline arrival and of the drift, solo. The learned kill factor is damped
-- (plan.atlas.fd, saved: it moves toward f by at most K.fStep a played minute) so a few more kills don't swing the
-- arrival by hours; the pull factor kept to hundredths. -> f, spec, pf
local function headCtx(p)
  local COST = DR.Replan and DR.Replan.COST
  local f, spec, pf
  if COST and COST.GrindArgs then f, spec, pf = COST.GrindArgs() end
  if pf then pf = floor(pf * 100 + 0.5) / 100 end
  if pf == 1 then pf = nil end
  local A = p.atlas
  local played = tonumber(p.played) or 0
  local fd = tonumber(A.fd)
  f = tonumber(f)
  if f == nil then
    fd = nil
  elseif fd == nil then
    fd = f
  else
    local step = max(0, played - (tonumber(A.fdAt) or played)) / 60 * K.fStep
    fd = fd + max(-step, min(step, f - fd))
  end
  A.fd, A.fdAt = fd, played
  if fd then fd = floor(fd * 100 + 0.5) / 100 end -- (hundredths: the context changes at most once a played minute)
  return fd, spec, pf
end
-- (#373: d is whole levels as the price reads it (SearchBeam floors it); floor keeps %d valid for a fraction in 5.5)
local function mateKey(m) return m and format("%d:%s", floor(tonumber(m.d) or 0), tostring(m.class)) or "solo" end
-- #214: your dungeon role and wait for the dungeon stages' price: {role, wait (minutes), pvp (#478)}, nil without Role.lua. Your
-- roles' wait, not the hour's (a stage is hours ahead), x the learned wait factor; half minutes, so it moves seldom.
local dgCtx = { t = nil, v = nil }
function Plan.DungeonCtx()
  local t = GetTime and GetTime() or nil
  local pvp = DR.PvPRealm and DR.PvPRealm() or nil -- (#478: a new realm setting re-prices at once)
  if t and dgCtx.t and t - dgCtx.t < 10 and (dgCtx.v and dgCtx.v.pvp) == pvp then return dgCtx.v end -- (10 s: Role.lua)
  dgCtx.t, dgCtx.v = t, Plan.DungeonCtxNow()
  return dgCtx.v
end
-- #614: the worn gear (item ids by slot) and your level: the dungeon price's gear changes with either
function Plan.GearSig()
  local t = { tostring(UnitLevel and UnitLevel("player") or "") }
  if GetInventoryItemID then for i = 1, 19 do t[#t + 1] = tostring(GetInventoryItemID("player", i) or 0) end end
  return table.concat(t, ",")
end
function Plan.DungeonCtxNow()
  local R, D, M = DR.RoleWait, DR.Dungeon, DR.Model
  if not (R and R.Wait and R.Roles and M and M.DungeonFactor) then return nil end
  local ok, w, role = pcall(function() return R:Wait((R:Roles())) end)
  if not (ok and tonumber(w)) then return nil end
  local okH, hf = pcall(R.HourFactor)
  hf = okH and tonumber(hf) or 1
  local l = D and D.Learned and D.Learned(nil)
  w = tonumber(w) / (hf > 0 and hf or 1) * M.DungeonFactor(l and l.wait)
  local ctx = { gsig = Plan.GearSig(), role = role or "dps", wait = floor(w * 2 + 0.5) / 2, pvp = DR.PvPRealm and DR.PvPRealm() or nil }
  -- #614: the spec's per-item gear drops and quest reward upgrades of a dungeon, as the addon prices a run (lazy, once a key)
  if D and D.Guide and D.OpenKeys then
    local gm, rm = {}, {}
    ctx.gearOf = function(key)
      local g = key and D.Guide(key)
      if not (g and type(g.keys) == "table" and #g.keys > 0) then return nil end
      if not gm[key] then
        local l = {}
        for _, k in ipairs(D.OpenKeys(g)) do l[#l + 1] = { p = k.p, gxp = k.gxp, slot = k.slot } end
        gm[key] = l
      end
      return gm[key]
    end
    ctx.rewardsOf = function(key)
      local g = key and D.Guide(key)
      if not (g and D.RewardUpgrades) then return nil end
      rm[key] = rm[key] or D.RewardUpgrades(g)
      return rm[key]
    end
  end
  return ctx
end
local function dgKey(d) return d and (DR.PlanSearch.DgSig(d) .. (d.pvp and "/pvp" or "")) or "-" end
local function kfKey(k) return k and format("%.3f/%.3f", k.travel, k.fixed) or "-" end
local function ctxKey(c)
  return format("%s|%s|%s|%s|%s|%s%s", tostring(c.f), tostring(c.spec), tostring(c.pf), mateKey(c.mate),
    dgKey(c.dg), kfKey(c.kf), c.race and "|race" or "")
end

function Plan.AtlasRetime(p, level, isDone)
  local from = Plan.AtlasFrom(p, level, isDone)
  local f, spec, pf = headCtx(p)
  -- #215: a duo's partner as heard prices the kills for the pair (Duo.Mate; nil solo)
  local mate = DR.Duo and DR.Duo.Mate and DR.Duo.Mate(level) or nil
  from.f, from.spec, from.pf, from.party, from.mate = f, spec, pf, nil, mate
  local dg = Plan.DungeonCtx()
  from.dg = dg
  from.per = true
  -- #265: with K.learnKinds, your learned travel and objective factors (nil: off or nothing measured)
  local kf = Plan.Kinds and Plan.Kinds.RetimeFactors and Plan.Kinds.RetimeFactors(level) or nil
  from.kf = kf
  local sh = 0
  for j, v in pairs(from.share) do sh = sh + j * v end
  -- (#365: the key holds your role and wait: a new role re-prices at once)
  local key = format("%d:%.4f:%.4f:%s:%s:%s:%s:%s:%s", from.i, level, sh, tostring(from.here), tostring(from.f),
    tostring(from.spec), tostring(from.pf), mateKey(mate), dgKey(dg))
  if kf then key = key .. ":kf" .. kfKey(kf) end
  if from.race then key = key .. ":race" end
  local r
  if rt.rtFor == p and rt.rtKey == key and rt.rtR then
    r = rt.rtR
  else
    r = DR.PlanSearch.Retime(p.atlas, from)
    rt.rtFor, rt.rtKey, rt.rtR = p, key, r
  end
  local pace = Plan.Pace(p)
  local mean, sd = r.mean, r.sd
  -- the schedule the drift is read from. A new context (a kill factor, a spec, a pull factor that moved) re-prices the
  -- plan: news for the arrival, not lateness (the left seconds move by what the re-pricing took, new #115)
  local ctx = { f = f, spec = spec, pf = pf, mate = mate, dg = dg, kf = kf, race = from.race }
  local a0 = p.atlas.at0
  if type(a0) ~= "table" or a0.v ~= 2 or type(a0.ctx) ~= "table" then
    p.atlas.at0 = { v = 2, left = floor(mean + 0.5), played = tonumber(p.played) or 0, ctx = ctx }
  elseif ctxKey(a0.ctx) ~= ctxKey(ctx) then
    -- (a partner heard, gone or a level apart more or less: news for the arrival, not lateness)
    local f0 = {}
    for k, v in pairs(from) do f0[k] = v end
    f0.kf = a0.ctx.kf
    f0.f, f0.spec, f0.pf, f0.mate, f0.dg, f0.per = a0.ctx.f, a0.ctx.spec, a0.ctx.pf, a0.ctx.mate, a0.ctx.dg,
      nil
    f0.race = a0.ctx.race -- (#481: the objective switched: news for the arrival, not lateness)
    local r0 = DR.PlanSearch.Retime(p.atlas, f0)
    a0.left = (tonumber(a0.left) or 0) + (mean - r0.mean)
    a0.ctx = ctx
  end
  local function r2(x) return floor(x * 100 + 0.5) / 100 end
  local lo, hi = 1, 1
  if mean > 0 then lo, hi = max(0.01, (mean - 1.2816 * sd) / mean), (mean + 1.2816 * sd) / mean end
  -- the seconds each stay has left, from this same re-time (the Then: row), scaled to its mean so they add up to it
  local left, tot = r.leftBy, r.leftTot -- (kept on the cached re-time: the same one is asked for every sync)
  if not left then
    left, tot = {}, 0
    local list = DR.PlanSearch.RetimeMeta(p.atlas).list
    local last
    for j = from.i, #list do
      local st, t = tonumber(list[j].st), r.sec and r.sec[j]
      if st and t then left[st] = (left[st] or 0) + t; tot = tot + t; last = st end
    end
    if last and (r.fin or 0) > 0 then left[last] = left[last] + r.fin; tot = tot + r.fin end
    if tot > 0 then
      local k = mean / tot
      for st, t in pairs(left) do left[st] = floor(t * k + 0.5) end
    end
    r.leftBy, r.leftTot = left, tot
  end
  p.eta = { sec = floor(mean + 0.5), pace = r2(pace), lo = r2(lo * pace), hi = r2(hi * pace), i = from.i,
    sd = floor(sd + 0.5), left = tot > 0 and left or nil }
  p.eta.drift = Plan.DriftSec(p, level)
  if K.behindDrift then p.eta.held = Plan.HeldDrift(p, level, from, mean) end -- #281
  p.eta.xp = Plan.XPPrice(p)
  p.eta.gold = Plan.GoldPrice(p, level)
  return p.eta
end

---------------------------------------------------------------------------------------------------- held (#281)
-- The quests of your log whose objectives are done, not handed in, of the current stay or one behind you, and handed in
-- by no stay ahead: their XP is as good as earned. -> {[q] = XP now}, total, or nil.
function Plan.Held(p)
  local N, W = DR.Nav, DR.Waste
  local c = p and p.cur
  if not (c and N and N.ObjectivesDone and DR.QuestLogInfos and Plan.QuestStays) then return nil end
  local any = Plan.QuestStays(p).any
  local held, tot
  local infos = DR.QuestLogInfos()
  for k = 1, infos.n do
    local info = infos[k]
    local q = info and not info.isHeader and DR.Plain(info.questID)
    local st = type(q) == "number" and any[q]
    if st and st[1] <= c and N.ObjectivesDone(q) and not N.TurnedIn(q) and not Plan.StayFor(p, q, "hin", c + 1) then
      local x = W and W.QuestXPFor and tonumber(W.QuestXPFor(N, q, info)) or 0
      held, tot = held or {}, (tot or 0) + x
      held[q] = x
    end
  end
  return held, tot
end

-- The drift with the held hand-ins counted as handed in, so hours of objectives before a batch of hand-ins are on the
-- plan's schedule, not behind it. Seconds (positive: behind), or nil with none held. from, mean: Plan.AtlasRetime's.
function Plan.HeldDrift(p, level, from, mean)
  local held, xp = Plan.Held(p)
  local e = p.eta
  if not (held and type(e) == "table" and tonumber(e.drift)) then return nil end
  local L = Plan.LevelAfter(level, xp)
  local pace = Plan.Pace(p)
  if not (arith(p) and from and mean) then
    -- a plan of priced stays: the current stay's share played, with the held ones among its hand-ins
    local c = p.stays[p.cur]
    if not c then return nil end
    local got = c.got or 0
    for _, q in ipairs(c.handins or NO_LIST) do if held[q] then got = got + 1 end end
    local done = Plan.ShareLeft(c, level) - Plan.ShareLeft(c, L, got)
    return floor(e.drift - pace * (tonumber(c.sec) or 0) * done + 0.5)
  end
  local list = DR.PlanSearch.RetimeMeta(p.atlas).list
  local share, sh = {}, 0
  for j, v in pairs(from.share) do share[j] = v end
  for j = from.i, #list do
    local a = list[j]
    local st = tonumber(a.st)
    if st and (st == p.cur or a.cs) and a.k == "stage" and type(a.q) == "table" and #a.q > 0 and not from.skip[j] then
      local n = 0
      for _, q in ipairs(a.q) do if held[q] then n = n + 1 end end
      if n > 0 then share[j] = max(0, (share[j] or 1) - n / #a.q) end
    end
  end
  for j, v in pairs(share) do sh = sh + j * v end
  local key = format("%s|%.4f|%.4f", tostring(rt.rtKey), L, sh)
  if not (rt.hdFor == p and rt.hdKey == key and rt.hdR) then
    local f2 = {}
    for k, v in pairs(from) do f2[k] = v end
    f2.share, f2.L, f2.per = share, L, nil
    local i = from.i
    while list[i] and (from.skip[i] or (share[i] or 1) <= 0) do i = i + 1 end
    if i ~= from.i then f2.i, f2.here = i, nil end -- (the leg to the next stage is still to walk)
    rt.hdFor, rt.hdKey, rt.hdR = p, key, DR.PlanSearch.Retime(p.atlas, f2)
  end
  return floor(e.drift - pace * (mean - rt.hdR.mean) + 0.5)
end

-- The drift against this schedule ("Behind plan" reads it): with K.behindDrift the held hand-ins counted (eta.held).
function Plan.DriftLadder(p)
  local e = type(p) == "table" and p.eta
  if type(e) ~= "table" then return nil end
  return K.behindDrift and tonumber(e.held) or tonumber(e.drift)
end
-- #811: the one drift the ladder's rungs and the repair read: the window's (DriftLadder, the held hand-ins counted)
-- brought to the seconds played now
function Plan.DriftOf(p, level)
  local d, e = Plan.DriftSec(p, level), type(p) == "table" and p.eta
  if K.behindDrift and type(e) == "table" and tonumber(e.held) and tonumber(e.drift) then d = d + e.held - e.drift end
  return d
end
-- The drift the window shows (#365): this schedule's plus plan.driftC, carried across rebuilds and repair adoptions.
function Plan.DriftShown(p)
  local d = Plan.DriftLadder(p)
  return d and d + (tonumber(p.driftC) or 0)
end
-- The shown drift so far, for the schedule that replaces this one (s); a plan without at0 carries its driftC only.
function Plan.DriftCarry(p)
  local c = type(p) == "table" and tonumber(p.driftC) or 0
  if arith(p) and type(p.atlas.at0) == "table" and type(p.eta) == "table" then c = c + Plan.DriftSec(p) end
  return floor(c + 0.5)
end

-- The tail of stay i: five seconds, or nil (not an Atlas plan with its numbers, no such stay); pause after each point.
function Plan.AtlasTail(p, i, pause)
  if not (arith(p) and DR.PlanSearch and p.stays[i]) then return nil end
  local PS = DR.PlanSearch
  local list = PS.RetimeMeta(p.atlas).list
  local j1 = #list + 1
  for j, a in ipairs(list) do if (tonumber(a.st) or 0) > i then j1 = j break end end
  local at = min(60, tonumber(p.stays[i].leave) or 60)
  local unit = max(1, xpTo(min(59, at)))
  local X0 = Plan.XPBetween(1, at)
  local f, spec, pf, party, mate = retimeCtx()
  local race = DR.Race and DR.Race() or nil -- (#481)
  local pts = {}
  for k, d in ipairs(TAIL_D) do
    local L = PS.AddXP(1, max(0, X0 + d * unit))
    pts[k] = floor(PS.Retime(p.atlas, { i = j1, L = L, f = f, spec = spec, pf = pf, party = party, mate = mate,
      race = race }).mean + 0.5)
    if pause then pause() end
  end
  return pts
end

-- The tail table (plan.tail) of the stays not done, a point a slice with pause (the plan's coroutine's; nil: at once).
function Plan.Tail(p, pause)
  if not arith(p) then return nil end
  p.tail = type(p.tail) == "table" and p.tail or {}
  for i = p.cur or 1, #p.stays do
    if not p.stays[i].done and type(p.tail[i]) ~= "table" then
      p.tail[i] = Plan.AtlasTail(p, i, pause)
    end
  end
  p.eta = type(p.eta) == "table" and p.eta or {}
  p.eta.xp = Plan.XPPrice(p)
  return p.tail
end

-- The bid and the ask for XP at the current stay's milestone, from plan.tail -> {stay, at, bid, ask} or nil.
function Plan.XPPrice(p)
  local c = p and p.cur
  local pts = c and type(p.tail) == "table" and p.tail[c]
  if type(pts) ~= "table" or #pts ~= #TAIL_D then return nil end
  local at = min(60, tonumber(p.stays[c].leave) or 60)
  local dx = 0.1 * max(1, xpTo(min(59, at)))
  local function r3(x) return floor(max(0, x) * 1000 + 0.5) / 1000 end
  return { stay = c, at = at, bid = r3((pts[3] - pts[4]) / dx), ask = r3((pts[2] - pts[3]) / dx) }
end

-- Stay i's entry place from its entry NPC or object (QuestieDB) -> {map, x, y} (kept in stays[i].at) or nil.
function Plan.StayAt(p, i)
  local s = p and type(p.stays) == "table" and p.stays[i]
  if type(s) ~= "table" then return nil end
  if type(s.at) == "table" then return s.at end
  local id, db = s.en, "NpcDB"
  if not id then id, db = s.eno, "ObjectDB" end
  local h = DR.Replan and DR.Replan.LiveHelp
  if not (id and h and h.qget and h.areaUi) then return nil end
  local spawns = h.qget(db, id, "spawns")
  if type(spawns) ~= "table" then return nil end
  local best
  for area, pts in pairs(spawns) do
    local ui = h.areaUi(area)
    if ui and type(pts) == "table" and not (best and best.on) then
      for _, pt in ipairs(pts) do
        local x, y = type(pt) == "table" and tonumber(pt[1]), type(pt) == "table" and tonumber(pt[2])
        if x and y and x >= 0 and y >= 0 then
          local on = ui == s.map
          if not best or (on and not best.on) then best = { map = ui, x = x, y = y, on = on } end
          if on then break end
        end
      end
    end
  end
  if best then s.at = { map = best.map, x = best.x, y = best.y } end
  return s.at
end

-- /dr plan perf: the Atlas's costs in this client on a plan of your race and class made aside: the plugin's load, a
-- plan's copy and build, a re-time cold and warm, one stay's tail and the whole table. -> the lines
function Plan.Perf()
  local out = {}
  if not clockMs() then return { "plan perf: no debugprofilestop in this client" } end
  local race, cls, faction = charInfo()
  local key = tostring(race) .. ":" .. cls
  local saved = {}
  for k, v in pairs(rt) do saved[k] = v end
  local function restore() -- (the plugin's load stays loaded and timed)
    local tried, load = rt.atlasTried, rt.atlasLoad
    for k in pairs(rt) do rt[k] = nil end
    for k, v in pairs(saved) do rt[k] = v end
    rt.atlasTried, rt.atlasLoad = tried, load
  end
  local m0 = collectgarbage and collectgarbage("count") or 0
  local t0 = clockMs()
  local ap, build = Plan.AtlasPlan(faction, key)
  local t1 = clockMs()
  local L = rt.atlasLoad
  out[#out + 1] = format("plan perf: the Atlas's load %s ms, %s KB, %s addons (your pair's and your bracket's options; "
    .. "when it loaded this session)", L and L.ms and format("%.0f", L.ms) or "?", L and L.kb and format("%.0f", L.kb) or "?",
    L and L.n or "?")
  if not ap then
    restore()
    out[#out + 1] = "plan perf: no Atlas plan for " .. key
    return out
  end
  local p = Plan.BuildAtlas(ap, build, cls, faction, key)
  local t2 = clockMs()
  local PS = DR.PlanSearch
  local lv = levelNow()
  p.cur = nil
  for i, s in ipairs(p.stays) do
    if lv >= (tonumber(s.leave) or 60) then s.done = true elseif not p.cur then p.cur = i end
  end
  local ms = {}
  if p.atlas.arith then
    PS.META[p.atlas] = nil -- (cold: no memo)
    local a = clockMs()
    Plan.AtlasRetime(p, lv)
    ms.cold = clockMs() - a
    local w = {}
    for k = 1, 9 do
      rt.rtKey = nil
      a = clockMs()
      Plan.AtlasRetime(p, lv)
      w[k] = clockMs() - a
    end
    table.sort(w)
    ms.warm = w[5]
    a = clockMs()
    Plan.AtlasTail(p, p.cur or 1)
    ms.tail1 = clockMs() - a
    a = clockMs()
    p.tail = {}
    local worst = 0
    for i = p.cur or 1, #p.stays do
      local b = clockMs()
      p.tail[i] = Plan.AtlasTail(p, i)
      worst = max(worst, clockMs() - b)
    end
    ms.tail, ms.tailWorst = clockMs() - a, worst
  end
  local m1 = collectgarbage and collectgarbage("count") or 0
  out[#out + 1] = format("plan perf: plan copy %.1f ms, build with its own run %.1f ms (%d stays, %s)", t1 - t0, t2 - t1,
    #p.stays, p.atlas.arith and "re-timed by arithmetic" or "an Atlas without its numbers: C1's prices")
  if ms.cold then
    out[#out + 1] = format("plan perf: re-time from level %.2f: %.2f ms cold, %.3f ms warm (median of 9); 60 in %s",
      lv, ms.cold, ms.warm, Plan.FmtH(p.eta and p.eta.sec))
    out[#out + 1] = format("plan perf: tail of one stay %.2f ms; the whole table %.0f ms (%d of the stays, five points "
      .. "a stay, a point a slice; the slowest stay %.2f ms)", ms.tail1, ms.tail, #p.stays - (p.cur or 1) + 1,
      ms.tailWorst)
  end
  out[#out + 1] = format("plan perf: memory %+.0f KB for the plan made aside (before a collection)", m1 - m0)
  restore()
  return out
end

-- the locals the later parts use (Plan._)
Plan._.retimeCtx = retimeCtx
