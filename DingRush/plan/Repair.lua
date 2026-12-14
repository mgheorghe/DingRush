-- Plan, part 4/5 (#153): the tail table (new #85), the drift ladder, the repair and its switching rule (new #87).
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Plan = DR.Plan
local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local format, ipairs, pairs, type, tonumber, tostring = string.format, ipairs, pairs, type, tonumber, tostring
-- the earlier parts' locals (Plan._)
local K, xpTo, xpBetween, now, levelNow = Plan._.K, Plan._.xpTo, Plan._.xpBetween, Plan._.now, Plan._.levelNow
local cur, rt, clockMs, arith, leave = Plan._.cur, Plan._.rt, Plan._.clockMs, Plan._.arith, Plan._.leave
local retimeCtx = Plan._.retimeCtx
-- The tail (#85): the plan's seconds from milestone i (the end of stay i) to the goal when reached at level lv: five points
-- at Plan.TAIL_D around its planned level, piecewise linear in the XP, never below 0. Points: plan.tail[i] (the Atlas),
-- Plan.TailFn(p, i), else Plan.TailPoints (the stays after i priced by the one model; the ask is the grind's price).
Plan.TAIL_D = { -0.2, -0.1, 0, 0.1, 0.2 }
Plan.TailFn = Plan.TailFn -- (the Atlas's hook: set at ADDON_LOADED when still nil; never cleared here)
local function grindRate(level, cls)
  local M = DR.Model
  local COST = DR.Replan and DR.Replan.COST
  local L = max(1, min(59, floor(level)))
  if not (M and M.Grind) then return 1 end
  local f, spec, pf
  if COST and COST.GrindArgs then f, spec, pf = COST.GrindArgs() end
  local s1, _, x1 = M.Grind(L, L, false, cls, 1, f, spec, pf)
  if not (s1 and x1 and x1 > 0) then return 1 end
  return s1 / x1
end
Plan.GrindRate = grindRate
-- #728: the seconds an XP of a stay's first grind with XP left to make at `level` (nil: it has none)
function Plan.GrindBid(st, level, cls, ga)
  for _, g in ipairs(type(st) == "table" and st.grinds or NO_LIST) do
    local from = max(level, tonumber(g.from) or level)
    local to = min(Plan.Target(g), from + 0.1)
    if to > from + 1e-6 then
      local s, xp = Plan.GrindSec(from, to, tonumber(g.ml) or floor(from), g.elite, cls, ga and ga[1], ga and ga[2],
        ga and ga[3])
      if s and xp and xp > 0 then return s / xp end
    end
  end
  return nil
end
function Plan.TailPoints(p, i)
  local s = p.stays[i]
  local at = s and tonumber(s.leave) or 60
  local key = tostring(i) .. ":" .. tostring(p.cur) .. ":" .. tostring(p.made)
  if rt.tailFor == p and rt.tailKey == key and rt.tailPts then return rt.tailPts, at end
  local COST = DR.Replan and DR.Replan.COST
  local f = COST and COST.KillF and COST.KillF() or nil
  local ga = COST and COST.GrindArgs and { COST.GrindArgs() } or nil
  local T, gb = 0, nil
  for j = i + 1, #p.stays do
    local o = p.stays[j]
    if not o.done then
      local lv = max(at, tonumber(o.enter) or at)
      T = T + Plan.Price(o, lv, p.class, f, ga)
      if K.grindBid then gb = gb or Plan.GrindBid(o, lv, p.class, ga) end
    end
  end
  local rest = xpBetween(at, 60)
  local g = grindRate(at, p.class)
  -- #728: XP past the milestone shortens the plan's next grind (it runs to a level): it saves that grind's s/XP, not the mean
  local bid = gb or ((T > 0 and rest > 0) and T / rest or g)
  if T <= 0 then T = rest * g end
  local ask = max(bid, g)
  local unit = xpTo(min(59, at)) -- (a level's XP; at 60, the last level's)
  local pts = {}
  for k, d in ipairs(Plan.TAIL_D) do
    local dx = d * unit
    pts[k] = max(0, T - dx * (dx > 0 and bid or ask))
  end
  rt.tailFor, rt.tailKey, rt.tailPts = p, key, pts
  return pts, at
end
-- -> seconds, or nil without a plan or a milestone i
function Plan.TailAt(p, i, lv)
  if not (p and i and p.stays and p.stays[i]) then return nil end
  local at = tonumber(p.stays[i].leave) or 60
  local pts = type(p.tail) == "table" and type(p.tail[i]) == "table" and #p.tail[i] == #Plan.TAIL_D and p.tail[i] or nil
  if not pts and Plan.TailFn then pts = Plan.TailFn(p, i) end
  if not pts then pts = Plan.TailPoints(p, i) end
  local unit = max(1, xpTo(min(59, at)))
  local u = (lv >= at and xpBetween(at, lv) or -xpBetween(lv, at)) / unit
  local D = Plan.TAIL_D
  local n = #D
  local k = 1
  while k < n - 1 and u > D[k + 1] do k = k + 1 end
  local y = pts[k] + (pts[k + 1] - pts[k]) * (u - D[k]) / (D[k + 1] - D[k])
  return max(0, y)
end
-- The level after xp more XP from level lv (with its fraction).
function Plan.LevelAfter(lv, xp)
  while xp > 0 and lv < 60 do
    local L = floor(lv)
    local left = (L + 1 - lv) * xpTo(L)
    if xp < left then return lv + xp / max(1, xpTo(L)) end
    xp, lv = xp - left, L + 1
  end
  return min(60, lv)
end
-- The bid and the ask for XP at milestone i reached at level lv, seconds per XP (DESIGN-V6 4: what d more XP saves,
-- what d less costs; d a tenth of a level).
function Plan.BidAsk(p, i, lv)
  local d = 0.1
  local t0 = Plan.TailAt(p, i, lv)
  if not t0 then return nil end
  local dx = max(1, d * xpTo(lv))
  local up = Plan.TailAt(p, i, Plan.LevelAfter(lv, dx))
  local lo = lv - d >= 1 and Plan.TailAt(p, i, lv - d) or t0
  local xl = lv - d >= 1 and max(1, xpBetween(lv - d, lv)) or 1
  return max(0, (t0 - up) / dx), max(0, (lo - t0) / xl)
end

-- #252 S0: the one price of XP the rules read, seconds an XP -> bid, ask, from ("tail", "plan" or "grind": no plan, the
-- grind's seconds an XP at your level). At the current stay's projected end level when the live build gave one.
function Plan.PricedEnd(p) return rt.endFor == p and rt.endCur == (p and p.cur) and rt.endLv or nil end
function Plan.SetPricedEnd(p, i, lv) rt.endFor, rt.endCur, rt.endLv = p, i, tonumber(lv) end
function Plan.XPSec(level, p)
  level = tonumber(level) or levelNow()
  if p == nil and Plan.Get then p = Plan.Get() end
  local i = type(p) == "table" and p.cur
  if i and type(p.stays) == "table" and p.stays[i] then
    local bid, ask = Plan.BidAsk(p, i, Plan.PricedEnd(p) or level)
    if bid then return bid, ask, arith(p) and "tail" or "plan" end
  end
  local cls = type(p) == "table" and p.class or (UnitClass and select(2, UnitClass("player"))) or nil
  local g = grindRate(level, cls)
  return g, g, "grind"
end

-- #282, #283: is quest q worth the seconds it still needs? Where the current stay's quest ledger holds q, its verdict
-- (only "skip" fails); else sec over xp x the ask fails, and an unknown xp passes. -> ok, verdict, bid, ask, from
local VERDICTS = { plan = true, reserve = true, skip = true, locked = true, unverified = true, done = true }
function Plan.QuestWorth(q, xp, sec, p)
  if p == nil and Plan.Get then p = Plan.Get() end
  local bid, ask, from = Plan.XPSec(nil, p)
  local s = type(p) == "table" and Plan.Current(p) or nil
  local L = type(s) == "table" and type(s.ledger) == "table" and s.ledger or nil
  local v = L and (L[q] or L[tostring(q)])
  local verdict = type(v) == "table" and VERDICTS[v.verdict] and v.verdict or nil
  if verdict then return verdict ~= "skip", verdict, bid, ask, from end
  xp, sec = tonumber(xp), tonumber(sec)
  return not (xp and sec) or sec <= xp * (tonumber(ask) or 0), nil, bid, ask, from
end

-- The stays of each quest (cached for the record): {acc = {[q] = {i...}}, hin = {[q] = {i...}}, any = {[q] = {i...}}}.
function Plan.QuestStays(p)
  if rt.qsFor == p and rt.qsN == #p.stays then return rt.qs end
  local out = { acc = {}, hin = {}, any = {} }
  local function put(t, q, i)
    local l = t[q]
    if not l then l = {}; t[q] = l end
    if l[#l] ~= i then l[#l + 1] = i end
  end
  for i, st in ipairs(p.stays) do
    for _, q in ipairs(st.accepts or NO_LIST) do put(out.acc, q, i) end
    for _, q in ipairs(st.handins or NO_LIST) do put(out.hin, q, i) end
    for _, q in ipairs(st.quests or NO_LIST) do put(out.any, q, i) end
  end
  rt.qs, rt.qsFor, rt.qsN = out, p, #p.stays
  return out
end
-- The first stay after the current one at or after `from` that has q in list kind ("acc", "hin", "any") -> index or nil.
function Plan.StayFor(p, q, kind, from)
  local l = Plan.QuestStays(p)[kind][q]
  from = from or p.cur or 1
  for _, i in ipairs(l or NO_LIST) do if i >= from then return i end end
  return nil
end
-- q's hand-in is the plan's at a later stay, not the current one's (a held hand-in).
function Plan.LaterHandin(p, q)
  local c = cur(p)
  if not (c and c.handins) then return false end
  for _, x in ipairs(c.handins) do if x == q then return false end end
  return Plan.StayFor(p, q, "hin", p.cur + 1) ~= nil
end

-- The stay's quest ledger (from the stage search; its format at Plan.Get, the record).
function Plan.SetLedger(p, i, ledger, level)
  local s = p and p.stays and p.stays[i]
  if not s then return end
  s.ledger, s.ledgerAt, s.ledgerLv = ledger, time and time() or 0, level and floor(level * 100 + 0.5) / 100 or nil
end

-- The drift ladder (DESIGN-V6 6), the rungs inside a stay: D0 under K.driftD1 s behind (nothing); D1 from K.driftD1 or
-- a stay ending short of its leave level (top-ups); D2 from K.driftD2 (also log quests folded in). D3 and D4 sit above
-- (Plan.Ladder). -> the stage's rung (0 to 2), the drift in s, the ladder's rung (0 to 4: plan.rung.n)
function Plan.Rung(p, short, level)
  if not p then return 0, 0, 0 end
  local d = Plan.DriftSec(p, level)
  local n = (d >= K.driftD2 and 2) or ((d >= K.driftD1 or short) and 1) or 0
  local shown = n
  local up = type(p.repair) == "table" and tonumber(p.repair.rung) or nil
  if up and up > shown then shown = up end
  local old = type(p.rung) == "table" and p.rung.n or 0
  p.rung = { n = shown, stage = n, drift = d }
  if shown ~= old then
    local why = shown >= 3 and type(p.repair) == "table" and p.repair.why or nil
    Plan.Log("rung", format("drift ladder: D%d (%+d min against the plan's schedule%s%s)", shown, floor(d / 60 + 0.5),
      short and "; this stay ends short of its level" or "", why and ("; " .. why) or ""), p)
  end
  return n, d, shown
end

-- Repair (#87; DESIGN-V6 5.3, 6): Plan.Ladder (the plan's coroutine, never in a fight) climbs above D2. D3, off the plan
-- for good (K.driftD3, K.awayLv, K.levelsD3): repaired in the background, adopted by the switching rule, backing off
-- K.backoff to K.backoffMax s, K.coolDown after an adoption. D4, the goals changed (pins, a group): solved again, pins win.
Plan.LEAVE_SLACK = 1.5  -- (tools/atlas.py LEAVE_SLACK)
local RK = {
  REPAIR_REC = 50,
}
Plan.RepairK = RK

-- plan.repair (saved): {n, adopt, rung (3 | 4 | nil), why, next (the back-off), step, adoptAt, dev = {at, why} (a
--   deviation from D3 or D4 until an adoption or off D3), rec = {minutes...} (the last 50; recN, recSum, recMax,
--   recOver: those over 15 minutes), log (the last 20), sig (the goals' signature)}.
local function repairRec(p)
  if type(p.repair) ~= "table" then p.repair = { n = 0, adopt = 0, step = 0, rec = {}, log = {} } end
  local R = p.repair
  R.rec = type(R.rec) == "table" and R.rec or {}
  R.log = type(R.log) == "table" and R.log or {}
  return R
end
Plan.RepairRec = repairRec
-- A recovery of m minutes into the record (the last REPAIR_REC kept).
local function addRec(R, m)
  m = floor(m * 10 + 0.5) / 10
  R.rec[#R.rec + 1] = m
  while #R.rec > RK.REPAIR_REC do table.remove(R.rec, 1) end
  R.recN, R.recSum = (tonumber(R.recN) or 0) + 1, (tonumber(R.recSum) or 0) + m
  R.recMax = max(tonumber(R.recMax) or 0, m)
  if m > 15 then R.recOver = (tonumber(R.recOver) or 0) + 1 end
end

local zoneName = DR.ZoneName -- new #115: never "map N"
Plan.ZoneName = zoneName

local function inFight()
  local U = DR.U
  return U and U.flag and U.flag(UnitAffectingCombat) or false
end

-- A pause that yields after K.sliceMs of work (the coroutine's pause, forced), so no slice of a repair runs long.
local function slicer(pause)
  if not pause then return function() end end
  local t0 = clockMs()
  return function()
    local t = clockMs()
    if not (t0 and t) or t - t0 >= K.sliceMs then
      pause(true)
      t0 = clockMs()
    end
  end
end
Plan.Slicer = slicer

-- The pins in force -> {next = map, never, smaller, larger}, their signature (the pins not applied yet, and "never"),
-- any. "This zone next", "smaller" and "larger" are applied once.
function Plan.PinSet(p)
  local PP = DR.PlanPage
  local list = PP and PP.Pins and PP.Pins(p) or (type(p.pins) == "table" and p.pins) or {}
  local set = { never = {}, smaller = {}, larger = {} }
  local sig = {}
  local any = false
  for _, w in ipairs(type(list) == "table" and list or NO_LIST) do
    if type(w) == "table" and w.map ~= nil then
      if w.kind == "never" then
        set.never[w.map] = true
        sig[#sig + 1] = "never:" .. tostring(w.map)
        any = true
      elseif not w.applied and (w.kind == "smaller" or w.kind == "larger") then
        set[w.kind][w.map] = true
        sig[#sig + 1] = w.kind .. ":" .. tostring(w.map)
        any = true
      elseif not w.applied and w.kind == "next" then
        set.next = w.map
        sig[#sig + 1] = "next:" .. tostring(w.map)
        any = true
      end
    end
  end
  table.sort(sig)
  return set, table.concat(sig, ","), any
end

-- The goals' signature (D4): your wishes and your group. new #130: the group as Replan.SettledParty settled it (1 solo,
-- 2 a party), so a join that falls apart is no D4; the third value is the party's real size.
local function goalSig(p)
  local _, pins = Plan.PinSet(p)
  local _, _, _, party = retimeCtx()
  local RP = DR.Replan
  local sp = RP and RP.SettledParty and RP.SettledParty() or nil
  if not sp then sp = (party and party > 1) and 2 or 1 end
  return pins .. "|" .. tostring(sp), pins, party
end
Plan.GoalSig = goalSig

-- The repair's request for an Atlas plan now (PlanSearch.Repair's req), or nil.
local function repairReq(p, level, pins, opts)
  if not (arith(p) and DR.PlanSearch and DR.PlanSearch.Repair) then return nil end
  local PS = DR.PlanSearch
  local from = Plan.AtlasFrom(p, level)
  from.f, from.spec, from.pf, from.party, from.mate = retimeCtx()
  from.dg = Plan.DungeonCtx and Plan.DungeonCtx() -- (#214: your dungeon role and wait)
  local units = PS.RepairUnits(p.atlas, from)
  if #units == 0 then return nil end
  local m = DR.Pos and (DR.PlanPos or DR.Pos)()
  -- new #182: the stays up to the last one you chose (a zone swap) keep their order (PS.Repair's fixedUpTo)
  local fixed, chosen = nil, {}
  for k, u in ipairs(units) do
    local s = p.stays[u.st]
    if type(s) == "table" and type(s.chosen) == "table" then fixed, chosen[u.st] = k, true end
  end
  return { from = from, units = units, zone = m, pins = pins, horizon = opts.horizon or K.horizon, width = opts.width,
    noSearch = opts.noSearch, pause = opts.pause, fixedUpTo = fixed, chosen = chosen }
end

-- Plan.Repair(p, pause, opts) -> r (PlanSearch.Repair's, with its req) or nil, why: on an Atlas plan's numbers. The pins
-- are constraints ("never" holds for good, the others apply once: pin.applied). opts = {pins (default: in force), level,
-- horizon, width, noSearch}.
function Plan.Repair(p, pause, opts)
  p = p or Plan.Get()
  if not p then return nil, "no plan" end
  if not arith(p) then return nil, "a route's plan has no numbers to re-route with (an Atlas plan has)" end
  opts = opts or {}
  local pins = opts.pins or Plan.PinSet(p)
  local req = repairReq(p, opts.level or levelNow(), pins, { horizon = opts.horizon, width = opts.width,
    noSearch = opts.noSearch, pause = slicer(pause) })
  if not req then return nil, "nothing of the plan ahead" end
  local r = DR.PlanSearch.Repair(p.atlas, req)
  r.req = req
  return r
end

-- The two plans differ (order, drops, trims).
local function differs(r)
  local a, b = r.plan, r.best
  if #a.order ~= #b.order then return true end
  for i = 1, #a.order do if a.order[i] ~= b.order[i] then return true end end
  if next(b.drop or {}) or next(b.trim or {}) then return true end
  return false
end
Plan.RepairDiffers = differs

-- The switching rule: gain = ETA(plan) - ETA(repaired) (#266); margin = (K.marginSec + sum of e_k x |seconds_k(plan) -
-- seconds_k(repaired)|) x Plan.REROUTE. Adopted when gain > margin and the repair wins K.wins of the 16 paired draws.
-- #121: margin(a, b) before the re-routing setting -> margin, kinds (s, b less a, rounded)
function Plan.Margin(p, a, b)
  local e = type(p.atlas) == "table" and type(p.atlas.e) == "table" and p.atlas.e or {}
  local m = K.marginSec
  local kinds = {}
  for _, k in ipairs({ "travel", "kill", "fixed", "grind" }) do
    local d = (b.S[k] or 0) - (a.S[k] or 0)
    kinds[k] = floor(d + 0.5)
    m = m + (tonumber(e[k]) or K.kindErr) * abs(d)
  end
  return m, kinds
end
function Plan.Switch(p, r)
  local a, b = r.plan, r.best
  local m, kinds = Plan.Margin(p, a, b)
  m = m * (Plan.REROUTE[K.reroute] or 1)
  local wins, of = 0, 0
  for d, t in ipairs(a.T or NO_LIST) do
    of = of + 1
    if b.T[d] and b.T[d] < t then wins = wins + 1 end
  end
  local gain = a.mean - b.mean
  local info = { gain = floor(gain + 0.5), margin = floor(m + 0.5), wins = wins, of = of, kinds = kinds }
  return (gain > m and wins >= K.wins and differs(r)) and true or false, info
end

-- Plan.Adopt(p, r, why, force) -> adopted, info. force: "pins" or "impossible": adopted whenever the repaired plan
-- differs; else the switching rule.
function Plan.Adopt(p, r, why, force)
  local ok, info = Plan.Switch(p, r)
  if force and differs(r) then ok, info.forced = true, force end
  local R = repairRec(p)
  R.log[#R.log + 1] = { t = floor(tonumber(p.played) or 0), gain = info.gain, margin = info.margin, wins = info.wins,
    adopted = ok or nil, why = why }
  while #R.log > 20 do table.remove(R.log, 1) end
  if not ok then return false, info end
  info.drift0 = Plan.DriftSec(p)
  Plan.ApplyRepair(p, r)
  R.adopt = (tonumber(R.adopt) or 0) + 1
  R.adoptAt = tonumber(p.played) or 0
  R.step, R.next = 0, nil
  return true, info
end

-- #121: a new order put in as the plan (an adoption, a zone swap): its actions, edges and stays, the drift's schedule
-- cleared, the caches on the old order reset, the current and next stays placed (StayAt), the pins' costs dropped.
local RT_ORDER = { hold = 1, holdFor = 1, rtKey = 1, rtR = 1, hdKey = 1, hdR = 1, qs = 1, qsFor = 1, tailFor = 1,
  qstayFor = 1 }
local function install(p, A, seq, edges, stays)
  A.seq, A.edge = seq, edges
  A.at0 = nil
  p.stays = stays
  p.tail = {}
  p.cur = nil
  for i, s in ipairs(stays) do if not s.done then p.cur = i break end end
  for k in pairs(RT_ORDER) do rt[k] = nil end
  rt.xpT = now()
  if p.cur then
    Plan.StayAt(p, p.cur)
    for i = p.cur + 1, #p.stays do if not p.stays[i].done then Plan.StayAt(p, i) break end end
  end
  p.costs = nil
  Plan.SwapGen = (tonumber(Plan.SwapGen) or 0) + 1 -- (the zone swap's results priced on the old order go stale)
end

-- The repaired plan made the plan in hand from the current stay on: actions and edges in the new order, a stay that
-- moved entered at the level the repair reaches it with and left Plan.LEAVE_SLACK past the next one's (catch-up grinds
-- cut there), the tail emptied, the arrival's schedule taken from here (plan.atlas.at0 cleared).
function Plan.ApplyRepair(p, r)
  local PS = DR.PlanSearch
  local A = p.atlas
  local m = PS.RetimeMeta(A)
  local list, edge = m.list, A.edge or {}
  local best = r.best
  local priced = PS.RepairPrice(A, r.req, best.order, best.drop, best.trim)
  -- the units in their new order, the actions each keeps
  local inUnit = {}
  for _, u in ipairs(r.req.units) do for _, j in ipairs(u.items) do inUnit[j] = u end end
  local units = {}
  for _, u in ipairs(best.order) do
    if not best.drop[u] then
      local items, cut = {}, nil
      if best.trim[u] then
        for k = #u.items, 1, -1 do if list[u.items[k]].k == "stage" then cut = u.items[k] break end end
      end
      for _, j in ipairs(u.items) do if j ~= cut then items[#items + 1] = j end end
      if #items > 0 then units[#units + 1] = { u = u, items = items, cut = cut } end
    end
  end
  -- the stops of the plan's sequence before each action (they go with it)
  local stopsBefore, pend, li = {}, {}, 0
  for _, a in ipairs(A.seq) do
    if type(a) == "table" and (a.k == "stage" or a.k == "grind") then
      li = li + 1
      stopsBefore[li] = pend
      pend = {}
    else
      pend[#pend + 1] = a
    end
  end
  -- the stays: the ones of no unit (done) first, as they were, then the units' stays in the new order
  local old = p.stays
  local stays, newIdx, unitOfSt = {}, {}, {}
  for _, x in ipairs(r.req.units) do unitOfSt[x.st] = x end
  for i, s in ipairs(old) do
    if not unitOfSt[i] then
      stays[#stays + 1] = s
      newIdx[i] = #stays
    end
  end
  local first = #stays + 1
  local origNext = {}
  for k, x in ipairs(r.req.units) do origNext[x] = r.req.units[k + 1] or false end
  local function copyList(t, drop)
    if type(t) ~= "table" then return t end
    local o = {}
    for _, q in ipairs(t) do if not (drop and drop[q]) then o[#o + 1] = q end end
    return o
  end
  for k, x in ipairs(units) do
    local s0 = old[x.u.st]
    local s = {}
    for key, v in pairs(s0) do s[key] = v end
    local gone
    if x.cut then
      gone = {}
      local keepQ = {}
      for _, j in ipairs(x.items) do for _, q in ipairs(type(list[j].q) == "table" and list[j].q or NO_LIST) do keepQ[q] = true end end
      for _, q in ipairs(type(list[x.cut].q) == "table" and list[x.cut].q or NO_LIST) do if not keepQ[q] then gone[q] = true end end
    end
    for _, key in ipairs({ "quests", "handins", "accepts", "completes" }) do s[key] = copyList(s0[key], gone) end
    if type(s0.grinds) == "table" then
      s.grinds = {}
      for gi, g in ipairs(s0.grinds) do
        local g2 = {}
        for kk, v in pairs(g) do g2[kk] = v end
        g2.before = copyList(g.before, gone)
        s.grinds[gi] = g2
      end
    end
    s.ledger, s.ledgerAt, s.ledgerLv = nil, nil, nil
    local nx = units[k + 1] and units[k + 1].u or false
    local prev = units[k - 1] and units[k - 1].u
    local moved = (k == 1 and x.u ~= r.req.units[1]) or (prev and origNext[prev] ~= x.u)
    s._moved = (moved or origNext[x.u] ~= nx or x.cut) and true or nil
    stays[#stays + 1] = s
    newIdx[x.u.st] = #stays
  end
  -- enter and leave of the stays that moved or whose next stay changed
  for k = first, #stays do
    local s = stays[k]
    if s._moved then
      local enter = priced.enter[units[k - first + 1].u]
      if enter then s.enter = floor(enter * 100 + 0.5) / 100 end
    end
  end
  for k = first, #stays do
    local s = stays[k]
    if s._moved then
      local nx = stays[k + 1]
      local lv = nx and min(60, (tonumber(nx.enter) or 60) + Plan.LEAVE_SLACK) or 60
      lv = floor(max(lv, (tonumber(s.enter) or 1) + 0.01) * 100 + 0.5) / 100
      local was = tonumber(s.leave) or 60
      s.leave = lv
      -- the catch-up grinds: cut at the new leave level, or one more to it at the last one's camp
      if type(s.grinds) == "table" then
        local g2, top = {}, nil
        for _, g in ipairs(s.grinds) do
          local tg = Plan.Target(g)
          if tg <= lv + 1e-6 then g2[#g2 + 1] = g end
          if not top or tg > Plan.Target(top) then top = g end
        end
        if top and lv > was + 1e-6 and abs(Plan.Target(top) - was) < 1e-6 then
          local g = {}
          for kk, v in pairs(top) do g[kk] = v end
          local ul = floor(lv)
          g.untilLevel, g.untilXP = ul, ul < 60 and floor((lv - ul) * xpTo(ul) + 0.5) or 0
          g2[#g2 + 1] = g
        end
        s.grinds = g2
      end
    end
    s._moved = nil
  end
  Plan.LateQuests(stays, first) -- #240: a quest past a moved stay's new leave level moves on (as SwapApply, #222)
  for i, s in ipairs(stays) do s.id = i end
  -- the actions and their edges (the edges are indexed by the actions; the stops have none)
  local seq, edges = {}, {}
  local function put(a, e)
    seq[#seq + 1] = a
    edges[#edges + 1] = e or false
  end
  local function keep(j)
    for _, st in ipairs(stopsBefore[j] or NO_LIST) do seq[#seq + 1] = st end
    local a = {}
    for kk, v in pairs(list[j]) do a[kk] = v end
    if tonumber(a.st) then a.st = newIdx[tonumber(a.st)] or a.st end
    put(a, edge[j])
  end
  -- (#242: the forced grind to 60 stays last, so the re-time starts at the first unit, not at it)
  for j = 1, #list do if not inUnit[j] and not list[j].tail then keep(j) end end
  local prevJ, prevZone = nil, nil
  for _, x in ipairs(units) do
    for n, j in ipairs(x.items) do
      if n == 1 then for _, st in ipairs(stopsBefore[x.u.items[1]] or NO_LIST) do seq[#seq + 1] = st end end
      local a = {}
      for kk, v in pairs(list[j]) do a[kk] = v end
      a.st = newIdx[x.u.st]
      local e = edge[j]
      if prevJ and prevJ ~= j - 1 then e = PS.RepairLeg(A, prevJ, prevZone, j) or e
      elseif not prevJ and x.u ~= r.req.units[1] then e = PS.RepairLeg(A, nil, r.req.zone, j) or e end
      -- #242: the leg the price played it with (after an action it skipped, a trim's cut), so the re-time agrees
      if priced.legs and priced.legs[j] ~= nil then e = priced.legs[j] end
      put(a, e)
      prevJ = j
      if list[j].k == "stage" then prevZone = list[j].zone end
    end
  end
  for j = 1, #list do if not inUnit[j] and list[j].tail then keep(j) end end
  for _, st in ipairs(pend) do seq[#seq + 1] = st end -- (stops after the last action)
  for i, e in ipairs(edges) do if e == false then edges[i] = nil end end
  -- the pins applied once (they read no stay: done before the new order goes in)
  local PP = DR.PlanPage
  local pins = PP and PP.Pins and PP.Pins(p) or (type(p.pins) == "table" and p.pins) or {}
  for _, w in ipairs(pins) do
    if type(w) == "table" and w.kind ~= "never" and not w.applied and r.applied and r.applied[w.kind] == true then
      w.applied = floor(tonumber(p.played) or 0)
    end
  end
  p.driftC = Plan.DriftCarry(p) -- #365: the shown drift carries; the ladder's starts again (at0 cleared)
  install(p, A, seq, edges, stays)
  return p
end

-- The pins' costs: plan.costs[map] = {next, never, smaller, larger (minutes to 60, negative: saves; nil: n/a), at}, for
-- the maps of the next K.pinZones stays; sliced. Plan.Ladder runs it after a plan change, a new stay or an hour of play.
function Plan.PinCosts(p, pause, level)
  if not arith(p) then return nil end
  local sl = slicer(pause)
  level = level or levelNow()
  local maps, seen = {}, {}
  for i = p.cur or (#p.stays + 1), #p.stays do
    local s = p.stays[i]
    if not s.done and s.map ~= nil and not seen[s.map] then
      seen[s.map] = true
      maps[#maps + 1] = s.map
      if #maps >= K.pinZones then break end
    end
  end
  local pace = Plan.Pace(p)
  local costs = {}
  for _, map in ipairs(maps) do
    local row = { at = floor(tonumber(p.played) or 0) }
    for _, kind in ipairs({ "next", "never", "smaller", "larger" }) do
      local pins = { never = {}, smaller = {}, larger = {} }
      if kind == "next" then pins.next = map else pins[kind][map] = true end
      local r = Plan.Repair(p, nil, { pins = pins, level = level, noSearch = true })
      sl()
      if r and r.applied[kind] == true then row[kind] = floor((r.best.mean - r.plan.mean) * pace / 60 + 0.5) end
    end
    costs[map] = row
  end
  p.costs = costs
  return costs
end

-- The current stay cannot go on -> why, or false: its zone pinned never, or none of its stages open at your level.
local function impossible(p, level, pins)
  local c = cur(p)
  if not c then return false end
  if pins and pins.never and pins.never[c.map] then return "its zone is pinned never" end
  if not arith(p) then return false end
  local PS = DR.PlanSearch
  local any, open = false, false
  for _, a in ipairs(PS.RetimeMeta(p.atlas).list) do
    if tonumber(a.st) == p.cur and a.k == "stage" then
      any = true
      if level <= (tonumber(a.hi) or 60) + PS.K.late then open = true break end
    end
  end
  return (any and not open) and "none of the stay's stages is open at your level" or false
end

-- D3's sign -> why (in words) or nil (see the section's header).
function Plan.OffPlan(p, level)
  local c = cur(p)
  if not c then return nil end
  local d = Plan.DriftSec(p, level)
  if d >= K.driftD3 then return format("%d min behind the plan's schedule", floor(d / 60 + 0.5)) end
  local m = DR.Pos and (DR.PlanPos or DR.Pos)()
  local live = DR.Replan and DR.Replan.live
  local path = live and live.v6path
  if m and c.map and m ~= c.map then
    if rt.awayFor ~= c then rt.awayFor, rt.awayLv, rt.awayL = c, level, 0 end
    if path ~= "fallback" and path ~= "grind" and level > rt.awayLv then rt.awayL = rt.awayL + (level - rt.awayLv) end
    rt.awayLv = level
    if rt.awayL >= K.awayLv then
      return format("%.2f levels gained off the plan's stay (in %s)", rt.awayL, zoneName(m))
    end
  else
    rt.awayFor, rt.awayLv, rt.awayL = c, level, 0
  end
  -- (the level the plan itself reaches the stay with: the stay before is left LEAVE_SLACK past this one's enter level)
  local prev = p.cur and p.stays[p.cur - 1]
  local want = max(tonumber(c.enter) or 1, prev and tonumber(prev.leave) or 0)
  if (c.got or 0) == 0 and level >= want + K.levelsD3 then
    return format("levels gained elsewhere: %.2f at stay %d, which the plan reaches at %.2f, with none of it done",
      level, p.cur, want)
  end
  return nil
end

-- new #159: far off the plan -> "lv" (levels over the level the plan has you at, moved on by the stay's hand-ins done)
-- or "drift" (s behind its schedule), the amount, or nil.
local function farOff(p, c, level)
  local prev = p.cur and p.stays[p.cur - 1]
  local want = max(tonumber(c.enter) or 1, prev and tonumber(prev.leave) or 0)
  local nh = c.handins and #c.handins or 0
  if nh > 0 then want = want + min(1, (c.got or 0) / nh) * max(0, (tonumber(c.leave) or want) - want) end
  if level > want + K.farLv then return "lv", level - want, want end
  local d = Plan.DriftSec(p, level)
  if d > K.farDrift then return "drift", d end
  return nil
end
-- Plan.FarDue(p, level) -> kind, amount, the plan's level when a far-off rebuild is due: that cause (its kind at this
-- stay and adoption count) not tried yet, and none in the last K.coolDown s of play. No garbage (V6Tick asks it).
function Plan.FarDue(p, level)
  local c = cur(p)
  if not (c and K.farRebuild) then return nil end
  local kind, x, want = farOff(p, c, level or levelNow())
  if not kind then return nil end
  local R = type(p.repair) == "table" and p.repair or nil
  if R then
    local f = type(R.far) == "table" and R.far[kind]
    if f and f.stay == p.cur and f.adopt == (tonumber(R.adopt) or 0) then return nil end
    if (tonumber(p.played) or 0) - (tonumber(R.farAt) or -1e9) < K.coolDown then return nil end
  end
  return kind, x, want
end

-- #396: far off right now (FarDue's test, without the once-a-cause wait); the live router then prices staying here.
function Plan.FarNow(p, level)
  local c = cur(p)
  if not c then return nil end
  return farOff(p, c, level or levelNow())
end

-- A route's plan (no numbers) is not repaired; its pins apply as far as they can without numbers: "never" and "this zone
-- next" ("smaller" and "larger" need the Atlas's numbers). -> {never, next} done, or nil
local function routePins(p, pins, level)
  local c = p.cur
  if not c then return nil end
  local done = {}
  for i = c, #p.stays do
    local s = p.stays[i]
    if not s.done and pins.never[s.map] then leave(p, i, "pin", false); done.never = true end
  end
  if pins.next then
    local k, first
    for i = c, #p.stays do
      if not p.stays[i].done then
        first = first or i
        if p.stays[i].map == pins.next then k = i break end
      end
    end
    if k and first and k ~= first then
      local s = table.remove(p.stays, k)
      table.insert(p.stays, first, s)
      for i, x in ipairs(p.stays) do x.id = i end
    end
    if k then done.next = true end
  end
  if not next(done) then return nil end
  local PP = DR.PlanPage
  for _, w in ipairs(PP and PP.Pins and PP.Pins(p) or NO_LIST) do
    if w.kind == "next" and done.next and not w.applied then w.applied = floor(tonumber(p.played) or 0) end
  end
  for k in pairs({ hold = 1, holdFor = 1, qs = 1, qsFor = 1, tailFor = 1 }) do rt[k] = nil end
  p.cur = nil
  Plan.Sync(p, nil, level, true)
  return done
end

local function say(msg) if DR.Print then DR.Print(msg) end end
-- new #182: what the last repair said of each pin it did not apply ("not applied: your chosen stay"), for the page
local function pinNotes(p, applied)
  local PP = DR.PlanPage
  for _, w in ipairs(PP and PP.Pins and PP.Pins(p) or NO_LIST) do
    if type(w) == "table" and not w.applied and w.kind ~= "never" then
      local v = applied and applied[w.kind]
      w.note = type(v) == "string" and v or nil
    end
  end
end
local function fmtHM(sec)
  sec = abs(tonumber(sec) or 0)
  local h, mm = floor(sec / 3600), floor(sec % 3600 / 60 + 0.5)
  if h > 0 then return format("%d h %02d m", h, mm) end
  return format("%d min", mm)
end

-- The words of an adoption (D3) or of a new plan (D4) -> the line.
local function adoptLine(p, rung, info, what)
  local c = cur(p)
  local e = p.eta or {}
  local pace = tonumber(e.pace) or Plan.Pace(p)
  if rung == 4 then
    local d = (info.gain or 0) * pace
    return format("New plan: %s, 60 comes ~%s %s.", what or "your goals changed", fmtHM(d), d >= 0 and "sooner" or "later")
  end
  local h = (tonumber(e.sec) or 0) * pace / 3600
  local late = ((info.drift0 or 0) - (info.gain or 0) * pace) / 60
  return format("Re-routed from here: %s next. 60 in ~%s h (%s%d min).", c and zoneName(c.map) or "?", Plan.Hours(h),
    late >= 0 and "+" or "-", floor(abs(late) + 0.5))
end
Plan.AdoptLine = adoptLine

-- Plan.Ladder(p, pause, level): the rungs D3 and D4, in the plan's coroutine. -> rung (3, 4 or nil), the line said
function Plan.Ladder(p, pause, level)
  if not p then return nil end
  level = level or levelNow()
  -- new #88: the tools' paybacks, once a plan build and a level (cached), a re-time a slice
  if K.tools then Plan.Tools(p, level, pause) end
  local R = repairRec(p)
  local played = tonumber(p.played) or 0
  local sig, pinSig, party = goalSig(p)
  if R.sig == nil then R.sig = sig end
  -- new #130: a signature saved before the settled party keyed a party of 3 to 5 by its size: it is a party (2) now
  if type(R.sig) == "string" then R.sig = R.sig:gsub("|([3-5])$", "|2") end
  local pins, _, anyPin = Plan.PinSet(p)
  local why4
  if R.sig ~= sig then
    local oldPins, oldParty = tostring(R.sig):match("^(.-)|(.*)$")
    local newParty = tostring(sig):match("|([^|]*)$")
    if oldPins ~= pinSig then why4 = "pins"
    elseif tostring(oldParty) ~= tostring(newParty) then why4 = newParty ~= "1" and "group" or "solo" end
  end
  local why3 = Plan.OffPlan(p, level)
  local imp = impossible(p, level, pins)
  R.rung = (why4 and 4) or (why3 and 3) or nil
  R.why = (why4 == "pins" and "your wishes changed") or (why4 == "group" and "a group formed")
    or (why4 == "solo" and "the group left") or why3
  -- the deviation's clock: open at D3 or D4, closed by an adoption or once you are off D3 under K.driftD1 of drift
  if R.rung and not R.dev then
    R.dev = { at = played, why = R.why }
  elseif R.dev and not R.rung and Plan.DriftSec(p, level) < K.driftD1 then
    addRec(R, (played - (tonumber(R.dev.at) or played)) / 60)
    R.dev, R.step, R.next = nil, 0, nil
  end
  if inFight() then
    if Plan.SwapHeld then Plan.SwapHeld(p) end -- (new #182: a pending swap asks for a re-plan after the fight)
    return R.rung
  end
  -- new #182: your zone swap from its priced re-flow, before the rungs act on the plan (which then holds it in place)
  local said = Plan.SwapStep and Plan.SwapStep(p, pause, level) or nil
  if said then why3, imp = Plan.OffPlan(p, level), impossible(p, level, pins) end
  -- #185 (D4): the mount funded by your helpers' gold: the plan is re-timed with it (Plan.Tools) and says what it saves
  local mt = K.tools and type(p.tools) == "table" and p.tools.list and p.tools.list.mount
  if type(mt) == "table" then
    local nowF = mt.fund and mt.fund.helped and true or false
    if R.funded == nil then R.funded = nowF
    elseif nowF ~= R.funded then
      R.funded = nowF
      if nowF then
        said = format("New plan: with the mount funded, 60 comes ~%s sooner.", fmtHM(mt.fund.save))
        say(said)
        Plan.Log("adopt", said, p)
      end
    end
  end
  -- D4 from your wishes on a route's plan: what can be applied without numbers
  if why4 == "pins" and not arith(p) then
    R.sig = sig
    local done = routePins(p, pins, level)
    R.sig = goalSig(p)
    if done then
      said = format("New plan: your wishes applied (%s); a route's plan has no numbers to price them.",
        (done.next and done.never and "this zone next, never this zone") or (done.next and "this zone next")
          or "never this zone")
      say(said)
      Plan.Log("adopt", said, p)
    end
    return R.rung, said
  end
  -- new #159: far off the plan: repaired from here once a cause, K.repair on or off; adopted by the switching rule
  local farWhy
  local fk, fx, fw = Plan.FarDue(p, level)
  if fk then
    R.far = type(R.far) == "table" and R.far or {}
    R.far[fk], R.farAt = { stay = p.cur, adopt = tonumber(R.adopt) or 0 }, played
    farWhy = fk == "lv" and format("far off the plan: level %.2f in stay %d, which it has at %.2f", level, p.cur, fw)
      or format("far off the plan: %d min behind its schedule", floor(fx / 60 + 0.5))
    if not arith(p) then Plan.Log("repair", farWhy .. "; a route's plan has no numbers to re-route with", p) end
  end
  local cause = farWhy or R.why or imp
  local due = (why4 == "pins") or farWhy ~= nil or (K.repair and (why4 or imp or (why3 and played >= (tonumber(R.next)
    or -1) and played - (tonumber(R.adoptAt) or -1e9) >= K.coolDown)))
  if due and arith(p) then
    local r, whyNot = Plan.Repair(p, pause, { pins = pins, level = level })
    if r then pinNotes(p, r.applied) end
    R.n = (tonumber(R.n) or 0) + 1
    R.sig = sig
    if r then
      local force = (why4 == "pins" and anyPin and "pins") or (K.repair and imp and "impossible") or nil
      local ok, info = Plan.Adopt(p, r, cause, force)
      if ok then
        Plan.Sync(p, nil, level, true)
        local what = (why4 == "pins" and "with your wishes") or (why4 == "group" and format("priced for your group of %d",
          party or 2)) or (why4 == "solo" and "priced solo again") or nil
        said = adoptLine(p, why4 and 4 or 3, info, what)
        say(said)
        Plan.Log("adopt", format("%s (gain %d s, margin %d s, %d of %d draws%s; %s)", said, info.gain, info.margin,
          info.wins, info.of, info.forced and (", " .. info.forced) or "", tostring(cause)), p)
        if R.dev then addRec(R, (played - (tonumber(R.dev.at) or played)) / 60) end
        R.dev, R.rung = nil, nil
        R.sig = goalSig(p) -- (the pins applied once are out of it now)
        Plan.Tail(p, pause)
      else
        Plan.Log("repair", format("repair: the plan in hand kept (gain %d s against a margin of %d s, %d of %d draws; %s)",
          info.gain, info.margin, info.wins, info.of, tostring(cause)), p)
        R.step = min((tonumber(R.step) or 0) + 1, 8)
        R.next = played + min(K.backoffMax, K.backoff * 2 ^ (R.step - 1))
      end
    else
      Plan.Log("repair", "repair: " .. tostring(whyNot), p)
      R.next = played + K.backoffMax
    end
  elseif why4 then
    R.sig = sig
  end
  -- the pins' costs: after a change of the plan, a new stay, or an hour of play
  if arith(p) and not inFight() then
    local key = tostring(p.cur) .. ":" .. tostring(#p.stays)
    if p.costs == nil or rt.costsFor ~= p or rt.costsKey ~= key or played - (tonumber(rt.costsAt) or -1e9) >= 3600 then
      rt.costsFor, rt.costsKey, rt.costsAt = p, key, played
      Plan.PinCosts(p, pause, level)
    end
  end
  return R.rung, said
end

-- the locals the later parts use (Plan._)
Plan._.install = install
