-- DingRush: the stage search, part 3: the hub batch of a line, its or-opt polish, the
-- dominance cut and Search.Stage, the stage search itself, then the marginal price and the catalogue and step
-- orders. Search.lua holds the line, its terms and bounds, the actions and the rollout; SearchScope.lua the scope.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Search = DR.Search

local floor, max, min = math.floor, math.max, math.min
local ipairs, pairs, type = ipairs, pairs, type
local tsort = table.sort
-- parts 1 and 2's locals (Search._)
local S_ = Search._
local kv, LEG_QUIET, clock, scopeOf, memoTail = S_.kv, S_.LEG_QUIET, S_.clock, S_.scopeOf, S_.memoTail
local rootOf, maskOf, answer, better, avail = S_.rootOf, S_.maskOf, S_.answer, S_.better, S_.avail
local leg, apply, core, questLists, secTerms = S_.leg, S_.apply, S_.core, S_.questLists, S_.secTerms
local idle = S_.idle
local TERMS, sumTerms, endValue, boundBelow, forced = S_.TERMS, S_.sumTerms, S_.endValue, S_.boundBelow, S_.forced
local actionsOf, act, branches, rollout, seedLine = S_.actionsOf, S_.act, S_.branches, S_.rollout, S_.seedLine
local lineOf = S_.lineOf

-------------------------------------------------------------------------------------------------- hub batching
-- new #121: a pass of the hub batch is taken when the batched line has fewer fetches (Loops.Fetches) and costs at most
-- slack seconds more (a tie is the batched line's), or when it is cheaper with no more fetches
function Search.LoopTake(dsec, n0, n1, slack)
  if n1 < n0 and dsec <= (slack or 0) + 0.01 then return true end
  return n1 <= n0 and dsec < -0.01
end

-- the actions of a line, from its nodes (each node's add; a camp action of several items, act()'s actN, is one with
-- the pack credit of items done together). -> {[open index] = its action}, {[action] = true: played as act() plays it}
-- (a line the or-opt polish made carries its own: orOpt)
local function actsOf(best)
  if best.segOf then return best.segOf, best.isAct end
  local nodes, nd = {}, best
  while nd do nodes[#nodes + 1] = nd; nd = nd.parent end
  local segOf, isAct, id = {}, {}, 0
  for k = #nodes, 1, -1 do
    local x = nodes[k]
    local nA = x.actN or 0
    id = id + 1
    if nA > 0 then isAct[id] = true end
    for m, i in ipairs(x.add or NO_LIST) do
      if m == nA + 1 and nA > 0 then id = id + 1 end -- (its forced moves after it)
      segOf[i] = id
    end
  end
  return segOf, isAct
end

-- a line (open indexes) played exactly as given from the start, each item where it stands and in its action (segOf,
-- isAct: actsOf), none skipped, nothing added, no decision record touched; lv[item] = the level after it, pa[k] where
-- you stand after the k-th item. -> the node (J set), or nil when one may not go
local function strictPlay(S, E, ctx, line, rootAdd, lv, segOf, isAct, pa)
  local nd = rootOf(S, ctx)
  nd.ply = 1
  local cur, full
  local function close()
    if nd.inAct then
      for _, j in ipairs(nd.add) do full[#full + 1] = j end
      nd.add, nd.inAct = full, nil
    end
  end
  for k, i in ipairs(line) do
    if not avail(S, nd, i) then close() return nil end
    local sg = segOf[i]
    if sg ~= cur then
      close()
      cur = sg
      if sg and isAct[sg] then full, nd.add, nd.inAct = nd.add or {}, {}, true end
    end
    apply(S, E, nd, i)
    if lv then lv[S.open[i]] = nd.level end
    if pa then pa[k] = nd.pos end
    if not nd.first and not rootAdd[i] then nd.first = S.gOf[i].id end
  end
  close()
  endValue(S, E, nd)
  return nd
end

-- the fetches of a line split by why they stay: a hand-in (tin), an optional pick-up, one whose quest opens at a
-- higher level than the visit has (gated), one only the start's visit sees (v0), the rest (movable).
-- -> {tin, movable, opt, gated, v0}
local function fetchSplit(seq, list, lv, level)
  local o = { tin = 0, movable = 0, opt = 0, gated = 0, v0 = 0 }
  for _, r in ipairs(list) do
    local it = seq[r.k]
    local lvE = r.e > 0 and lv[seq[r.e]] or level
    if r.turnin then o.tin = o.tin + 1
    elseif it.opt then o.opt = o.opt + 1
    elseif it.req and (lvE or level) < it.req then o.gated = o.gated + 1
    elseif r.j == 0 then o.v0 = o.v0 + 1
    else o.movable = o.movable + 1 end
  end
  return o
end

local TURNINS = { turnins = true } -- (Loops.Fetches' opts with LOOP_TURNIN)

-- The hub batch of a line: its mandatory pick-ups (with LOOP_TURNIN its hand-ins) fetched on a later visit to a hub where they
-- were ready go in at that earlier visit, one stop a pass, each pass played exactly and taken by Search.LoopTake against the
-- line before it (LOOP_SLACK s a stop); at most LOOP_PASSES plays, none past msCap. -> the node, loop {...} or nil, the counts
local function hubBatch(S, E, ctx, best, rootAdd, msCap)
  local Lo, PD = DR.Loops, E.PD
  local L = { tried = 0, legs = 0 }
  if not (Lo and Lo.Fetches and Lo.Batch and PD) then return best, nil, L end
  E.slice()
  local slack, passes, from = kv("LOOP_SLACK") or 0, kv("LOOP_PASSES") or 0, ctx.from
  local from0 = kv("LOOP_FROM") == 1 and from or nil -- (the start as visit 0; the walk from it is priced either way)
  local fo = kv("LOOP_TURNIN") == 1 and TURNINS or nil
  local idx = {}
  for i, it in ipairs(S.open) do idx[it] = i end
  local seq = {}
  for k, i in ipairs(lineOf(best)) do seq[k] = S.open[i] end
  local n, list = Lo.Fetches(seq, PD, from0, fo)
  if n == 0 then L.left = fetchSplit(seq, list, {}, ctx.level) return best, nil, L end
  E.slice() -- (#118: the fetches, the replay and each pass's batch and play are stretches of their own)
  local pause0 = E.legPause
  E.legPause = function() L.legs = L.legs + 1; if pause0 then pause0() end end
  local lv = {}
  local segOf, isAct = actsOf(best)
  local ref = strictPlay(S, E, ctx, lineOf(best), rootAdd, lv, segOf, isAct)
  if ref and best.J and math.abs(ref.J - best.J) > 0.01 then ref, L.skip = nil, true end -- (not the line's own J)
  E.slice()
  local function allow(it, prev)
    local r = it.req
    return not r or (prev and lv[prev] or ctx.level) >= r
  end
  local tried, cur, loop = {}, best, nil
  while ref and L.tried < passes do
    local first
    for _, r in ipairs(list) do
      if not seq[r.k].opt and not tried[seq[r.k]] and (not first or r.j < first.j) then first = r end
    end
    if not first then break end
    if E.slice() >= msCap then L.cut = true break end
    local stop = {}
    for _, r in ipairs(list) do
      local it = seq[r.k]
      if not it.opt and not tried[it] and r.lo <= first.e and r.e >= first.lo then stop[#stop + 1] = r; tried[it] = true end
    end
    local order = Lo.Batch(seq, stop, PD, from, allow)
    E.slice()
    if order then
      L.tried = L.tried + 1
      -- (a moved item plays in the action before it)
      local line, seg2, moved = {}, {}, {}
      for _, r in ipairs(stop) do moved[seq[r.k]] = true end
      for k, it in ipairs(order) do
        local i = idx[it]
        line[k] = i
        seg2[i] = moved[it] and (k > 1 and seg2[line[k - 1]] or nil) or segOf[i]
      end
      local lv2 = {}
      local nd = strictPlay(S, E, ctx, line, rootAdd, lv2, seg2, isAct)
      E.slice()
      if nd and answer(S, E, nd) then
        local n2, list2 = Lo.Fetches(order, PD, from0, fo)
        local dsec = nd.J and ref.J and (ref.J - nd.J)
        if dsec and Search.LoopTake(dsec, n, n2, slack) then
          loop = loop or { stops = 0, sec = 0, stopMax = 0, before = n }
          loop.stops, loop.sec, loop.stopMax = loop.stops + 1, loop.sec + dsec, max(loop.stopMax, dsec)
          if dsec > 0.01 then
            loop.costs = loop.costs or {}
            loop.costs[#loop.costs + 1] = dsec
          elseif dsec < -0.01 then
            loop.gain, loop.nGain = (loop.gain or 0) + dsec, (loop.nGain or 0) + 1
          end
          cur, ref, seq, list, n, lv, segOf = nd, nd, order, list2, n2, lv2, seg2
        end
      end
      E.slice()
    end
  end
  E.legPause = pause0
  if loop then loop.after = n end
  L.left = fetchSplit(seq, list, lv, ctx.level)
  return cur, loop, L
end

-- The or-opt screen: per run line[a..b] (OROPT_SEG items at most, the first with a place) and per place after line[c] among
-- the OROPT_NEAR nearest, the seconds of the legs the move adds less those it saves. pa[k]: where you stand after line[k].
-- -> {{sec, a, b, c}} under 0, best first; true when cut
local function orScreen(S, E, line, pa, r0, msCap)
  local POS, mv, PD, exitTo = S.POS, S.mv, E.PD, E.exitTo
  local segMax, near = kv("OROPT_SEG") or 1, kv("OROPT_NEAR") or 6
  local n, out, kd, kc = #line, {}, {}, {}
  local function nextAt(k) if k <= n then return POS[line[k]] or nil end return exitTo end
  for a = r0 + 1, n do
    if E.slice() >= msCap then return out, true end
    local e1 = POS[line[a]] or nil
    if e1 and PD and not (mv and mv[line[a]]) then
      -- the nearest places, sorted (a few more than OROPT_NEAR: those beside the run are skipped)
      local m, cap = 0, near + segMax + 1
      for c = r0, n do
        local p = pa[c]
        local d = p and PD(p, e1)
        if d and (m < cap or d < kd[m]) then
          if m < cap then m = m + 1 end
          local j = m
          while j > 1 and kd[j - 1] > d do kd[j], kc[j] = kd[j - 1], kc[j - 1]; j = j - 1 end
          kd[j], kc[j] = d, c
        end
      end
      local prev = pa[a - 1]
      for b = a, min(n, a + segMax - 1) do
        if mv and mv[line[b]] then break end
        local sx, n1 = pa[b], nextAt(b + 1)
        local saved = leg(E, prev, e1) + (n1 and (leg(E, sx, n1) - leg(E, prev, n1)) or 0)
        local used = 0
        for t = 1, m do
          local c = kc[t]
          if c < a - 1 or c > b then
            local pc, nc = pa[c], nextAt(c + 1)
            local d = leg(E, pc, e1) + (nc and (leg(E, sx, nc) - leg(E, pc, nc)) or 0) - saved
            if d < -0.01 then out[#out + 1] = { d, a, b, c } end
            used = used + 1
            if used >= near then break end
          end
        end
      end
    end
  end
  tsort(out, function(x, y)
    if x[1] ~= y[1] then return x[1] < y[1] end
    if x[2] ~= y[2] then return x[2] < y[2] end
    if x[3] ~= y[3] then return x[3] < y[3] end
    return x[4] < y[4]
  end)
  return out, false
end

-- The or-opt polish of the beam's line (OROPT): a run of items moved to another place, the screen's best first, each played
-- exactly (strictPlay) and taken when J improves. One move a round, at most OROPT_PLAYS plays, none past msCap.
-- -> the node, {tried, moves, sec (saved), cut, skip (the replay is not the line's J)}
local function orOpt(S, E, ctx, best, rootAdd, msCap)
  local O = { tried = 0, moves = 0, sec = 0 }
  local plays = kv("OROPT_PLAYS") or 0
  local line = lineOf(best)
  local r0 = 0 -- (the start's forced hand-ins stay first)
  while r0 < #line and rootAdd[line[r0 + 1]] do r0 = r0 + 1 end
  local segOf, isAct = actsOf(best)
  local pa = { [0] = ctx.from }
  local ref = strictPlay(S, E, ctx, line, rootAdd, nil, segOf, isAct, pa)
  if not (ref and best.J and math.abs(ref.J - best.J) <= 0.01) then O.skip = true return best, O end
  local Lo, PD = DR.Loops, E.PD
  local useF = kv("LOOP_FIX") == 1 and Lo and Lo.Fetches and PD
  local from0 = kv("LOOP_FROM") == 1 and ctx.from or nil
  local fo = kv("LOOP_TURNIN") == 1 and TURNINS or nil
  local function fetchesOf(l)
    local seq = {}
    for k, i in ipairs(l) do seq[k] = S.open[i] end
    return (Lo.Fetches(seq, PD, from0, fo))
  end
  local nF = useF and fetchesOf(line) or 0
  local cur = best
  while O.tried < plays and not O.cut do
    local list, cut = orScreen(S, E, line, pa, r0, msCap)
    O.cut = cut or nil
    local took
    for _, mvd in ipairs(list) do
      if O.tried >= plays then break end
      if E.slice() >= msCap then O.cut = true break end
      local a, b, c = mvd[2], mvd[3], mvd[4]
      local l2, n = {}, #line
      local function put(from, to) for k = from, to do l2[#l2 + 1] = line[k] end end
      if c < a then put(1, c); put(a, b); put(c + 1, a - 1); put(b + 1, n)
      else put(1, a - 1); put(b + 1, c); put(a, b); put(c + 1, n) end
      -- (put inside an action, the run joins it; elsewhere it keeps its own)
      local seg2 = {}
      for i, s in pairs(segOf) do seg2[i] = s end
      local sp, sn = c > 0 and segOf[line[c]], c < n and segOf[line[c + 1]]
      if sp and sp == sn and isAct[sp] then for k = a, b do seg2[line[k]] = sp end end
      O.tried = O.tried + 1
      local pa2 = { [0] = ctx.from }
      local nd = strictPlay(S, E, ctx, l2, rootAdd, nil, seg2, isAct, pa2)
      E.slice()
      local dsec = nd and answer(S, E, nd) and (ref.J - nd.J)
      if dsec and dsec <= 0.01 then
        local n2 = useF and fetchesOf(l2) or 0
        if (useF and Search.LoopTake(dsec, nF, n2, 0)) or (not useF and dsec < -0.01) then
          nd.segOf, nd.isAct = seg2, isAct
          O.moves, O.sec = O.moves + 1, O.sec - dsec
          cur, ref, line, segOf, pa, nF = nd, nd, l2, seg2, pa2, n2
          took = true
          break
        end
      end
    end
    if not took then break end
  end
  return cur, O
end

-- #657: a quest the risk gate lets in on its price (it.riskP) stays only when the line without it is not cheaper (a
-- rollout finishes nearest first and takes every optional quest on its way): each is tried, the dearest deaths first,
-- OPT_DROP lines at most.
local function optDrop(S, E, root, best, stats)
  local tries, DA = kv("OPT_DROP") or 0, DR.Replan and DR.Replan.DeathAt
  if not DA then return best end
  while tries > 0 do
    local line, dsec, qs = lineOf(best), {}, {}
    for _, i in ipairs(line) do
      local it = S.open[i]
      if it.riskP and it.dr and it.q and it.opt and not dsec[it.q] then
        dsec[it.q] = DA(it.dr, it.dr.lo)
        qs[#qs + 1] = it.q
      end
    end
    tsort(qs, function(a, b) if dsec[a] ~= dsec[b] then return dsec[a] > dsec[b] end return a < b end)
    local took
    for _, q in ipairs(qs) do
      if tries <= 0 then break end
      tries = tries - 1
      local order = {}
      for _, i in ipairs(line) do
        local it = S.open[i]
        if not (it.opt and it.q == q) then order[#order + 1] = it end
      end
      local b = seedLine(S, E, root, order, stats)
      if better(S, E, b, best) then best, took = b, true break end
    end
    if not took then break end
  end
  return best
end

-- A quest not yet taken whose rate is under SIDE_RATE x E.lam (ctx.lam: the XP a second the tail pays) leaves the scope with
-- the items that need its turn-in; the best one stays, one that must (it.must) and one that pays with the quests it opens
-- (#1503). -> items, {[quest] = {sec, xp}} of those taken out (nil: none)
local function dominance(items, E)
  local share = kv("SIDE_RATE")
  if not (share and share > 0 and E.lam > 0) then return items, nil end
  local byQ, opens = {}, {}
  for _, it in ipairs(items) do
    if it.q and it.rank and not it.hold and not it.run then
      local r = byQ[it.q]
      if not r then r = { x = 0, xp = 0, w = 0, pts = {}, acc = false }; byQ[it.q] = r end
      r.x, r.w = r.x + (it.x or 0) + E.lam * ((it.v or 0) + (it.miss or 0)), r.w + (it.w or 0) + (it.pen or 0)
        + (it.dr and DR.Replan.DeathAt(it.dr, it.dr.lo) or 0) -- (#295)
      r.xp = r.xp + (it.x or 0)
      if it.rank == 1 then r.acc = true end
      if it.must then r.must = true end
      if it.pos then r.pts[#r.pts + 1] = it.pos end
      for _, p in ipairs(it.needs or NO_LIST) do opens[p] = opens[p] or {}; opens[p][it.q] = true end
    end
  end
  local function walkOf(r, from)
    local walk, last = 0, from
    for _, p in ipairs(r.pts) do
      if last then walk = walk + leg(E, last, p) end
      last = p
    end
    return walk, last
  end
  -- q's rate with the quests it opens in the scope, one more at a time in quest order: the best of them
  local function chainRate(q, r)
    local best, x, w, last = 0, r.x, r.w, nil
    local walk
    walk, last = walkOf(r)
    w = w + walk
    local seen, todo = { [q] = true }, { q }
    while #todo > 0 do
      local kids = {}
      for p in pairs(opens[table.remove(todo, 1)] or NO_LIST) do if not seen[p] and byQ[p] then kids[#kids + 1] = p; seen[p] = true end end
      tsort(kids)
      for _, p in ipairs(kids) do
        local rp = byQ[p]
        walk, last = walkOf(rp, last)
        x, w = x + rp.x, w + rp.w + walk
        best = max(best, x / max(1, w))
        todo[#todo + 1] = p
      end
    end
    return best
  end
  local out, bestQ, bestR, n = {}, nil, nil, 0
  for q, r in pairs(byQ) do
    if r.acc then
      local sec = r.w + walkOf(r)
      local rate = r.x / max(1, sec)
      if not bestR or rate > bestR or (rate == bestR and q < bestQ) then bestQ, bestR = q, rate end
      r.sec = sec
      if rate < share * E.lam and not r.must and not (opens[q] and chainRate(q, r) >= share * E.lam) then
        out[q] = true; n = n + 1
      end
    end
  end
  if n == 0 then return items, nil end
  out[bestQ] = nil
  -- (what needs a quest taken out goes with it)
  local grew = true
  while grew do
    grew = false
    for _, it in ipairs(items) do
      if it.q and not out[it.q] and it.needs and byQ[it.q] and byQ[it.q].acc and not byQ[it.q].must then
        for _, p in ipairs(it.needs) do
          if out[p] then out[it.q] = true; grew = true break end
        end
      end
    end
  end
  if not next(out) then return items, nil end
  for q in pairs(out) do
    local r = byQ[q]
    out[q] = { sec = r.sec - (r.x - r.xp) / E.lam, xp = r.xp } -- (as Search.Marginal says them: the seconds less what is paid in seconds)
  end
  local kept = {}
  for _, it in ipairs(items) do if not (it.q and out[it.q]) then kept[#kept + 1] = it end end
  return kept, out
end
Search.Dominance = dominance

-------------------------------------------------------------------------------------------------- the stage search
-- #118: env.PD memoised per search (a pure function of the two places: the groups, the stops, the hub batch's
-- Loops.Fetches and Loops.Batch ask the same pairs again)
local function memoPD(f)
  if not f then return nil end
  local memo = {}
  return function(a, b)
    if not (a and b) then return f(a, b) end
    local row = memo[a]
    if not row then row = {}; memo[a] = row end
    local d = row[b]
    if d == nil then d = f(a, b) or false; row[b] = d end
    return d or nil
  end
end

-- The line for the stage's items, in seconds (ctx, items, env and info fields: docs/DESIGN-V6.md "Search.Stage").
-- -> seq (the line, then the held items), J (its seconds), info
function Search.Stage(items, ctx, env)
  local clk = env.clock or clock
  local t0 = clk()
  local spent, worst = 0, 0
  -- a pause inside a leg (env.deep: the router's, inside a road walk) ends the stretch there and starts the next
  -- one when the plan goes on, so spent and worst count the search's CPU and nothing of the frames between
  if env.deep then
    env.deep(function()
      local now = clk()
      local d = now - t0
      spent = spent + d
      if d > worst then worst = d end
      t0 = now
    end, function() t0 = clk() end)
  end
  local E = { travel = env.travel, xpFor = env.xpFor, PD = memoPD(env.PD), tc = ctx.tc or {}, lam = ctx.lam or 0,
    kappa = ctx.kappa, GATE_PEN = env.GATE_PEN or 600, SD_ITEM = env.SD_ITEM or 0.25, PHI_LOG = kv("PHI_LOG"),
    full = not ctx.drop, keepLog = kv("KEEP_LOG") == 1, exitTo = ctx.exitTo, tail = nil,
    EXIT_W = env.EXIT_W or kv("EXIT_W"), byFirst = {}, hereL = {}, stopYd = kv("STOP_YD"), logM = {} }
  E.tail = memoTail(ctx.tail, E)
  ctx.tc = E.tc
  -- new #86, the moves (Moves): death as travel lands at the graveyard of the place (ctx.death(pos, level) -> the
  -- graveyard, its seconds; memoised per place and level); the exit's leg is the cheapest of the walk, the
  -- Hearthstone when it is ready and the death
  do
    local memo, death = {}, ctx.death
    E.warp = function(pos, level)
      if not (death and pos) then return nil end
      local L = floor(level or 1)
      local row = memo[pos]
      if not row then row = {}; memo[pos] = row end
      local c = row[L]
      if c == nil then
        local g, sec = death(pos, L)
        c = g and { g, sec } or false
        row[L] = c
      end
      if c then return c[1], c[2] end
      return nil
    end
    E.moveTo = function(S2, nd, to)
      local best = leg(E, nd.pos, to)
      local h = S2.hearth
      if h and nd.bind and nd.T >= nd.hAt and ctx.hearthExit ~= false then
        local it = S2.open[h]
        local t = (it.w or 0) + (it.pen or 0) + leg(E, nd.bind, to)
        if t < best then best = t end
      end
      if death then
        local g, sec = E.warp(nd.pos, nd.level)
        if g then
          local t = sec + leg(E, g, to)
          if t < best then best = t end
        end
      end
      return best
    end
  end
  local pause = env.pause or function() end
  -- env.pause() after every line expanded (Router's live pause, LIVE.MS a frame); the clock is read again only when
  -- it yielded (Router's pause says so): one API call a pause
  local function slice()
    local now = clk()
    local d = now - t0
    spent = spent + d
    if d > worst then worst = d end
    if pause() then t0 = clk() else t0 = now end
    return spent
  end
  E.slice = slice
  local scope, cut = items, nil
  if ctx.drop then scope, cut = dominance(items, E) end
  local S = scopeOf(scope, E)
  slice() -- (#118: the scope, the root and each seed line are stretches of their own)
  S.fastB = true
  if kv("GATE_GRIND") > 0 then -- #1391
    for _, it in ipairs(S.open) do if it.untilX and it.spx then E.gateSpx = min(E.gateSpx or it.spx, it.spx) end end
  end
  S.quests, S.valQ, S.secQ, S.taken, S.inLog, S.logItems = {}, {}, {}, {}, {}, 0
  for q in pairs(S.byQ) do S.quests[#S.quests + 1] = q end
  tsort(S.quests)
  for _, q in ipairs(S.quests) do
    local x, w, acc, tin = 0, 0, false, false
    for _, j in ipairs(S.byQ[q]) do
      local it = S.open[j]
      x, w = x + (it.x or 0), w + (it.w or 0)
      if it.rank == 1 then acc = true elseif it.rank == 3 then tin = true end
    end
    S.valQ[q], S.secQ[q], S.taken[q] = x, w, (acc and tin) or nil
    if not acc then S.inLog[q] = true; S.logItems = S.logItems + #S.byQ[q] end
  end
  questLists(S)
  local stats = { nodes = 0, plies = 0, merged = 0, pruned = 0, passes = 1 }
  -- new #114: before a leg not priced yet, the stretch ends, and the frame's slice too when the leg (as long as the
  -- stretch before it, legEst: mostly the last leg priced) would take it past its budget (Router's pause, its reserve);
  -- a stretch under LEG_QUIET ms goes on (cheap legs one after another)
  local legEst = 0
  E.legPause = function()
    local now = clk()
    local d = now - t0
    if d < LEG_QUIET then return end -- (the legs before were cheap, the cache's: no pause between them)
    spent = spent + d
    if d > worst then worst = d end
    legEst = d
    if pause(nil, legEst) then t0 = clk() else t0 = now end
  end
  local width, depth, cap, msCap = kv("BEAM"), kv("DEPTH"), kv("NODES"), kv("STAGE_MS")
  local useBound = kv("BOUND") ~= 0
  local NONE = { J = -math.huge, done = -1 }
  local root = rootOf(S, ctx)
  forced(S, E, root)
  endValue(S, E, root)
  slice()
  local best = answer(S, E, root) and root or NONE
  -- the incumbent: the best of the given orders (each re-scored from this state) and a nearest-first rollout
  local seedBest, keepLine
  for _, order in ipairs(env.seeds or NO_LIST) do
    local b = seedLine(S, E, root, order, stats)
    if order == env.keep then keepLine = b end -- (the route's own line, env.keep)
    if better(S, E, b, best) then best, seedBest = b, b end
    slice()
  end
  do
    local b = rollout(S, E, root, stats)
    if better(S, E, b, best) then best, seedBest = b, nil end
  end
  slice()
  -- the beam: BEAM lines a ply, DEPTH plies; each line branches to its NEAR nearest actions and RATE best by XP a
  -- second; lines with the same items done at the same stop merge (the better kept, across plies); a line whose bound
  -- is no better than the incumbent is cut. Caps: NODES lines, STAGE_MS of CPU (anytime: the incumbent is an answer).
  local atK = {} -- (#118: ":" .. at made once per item)
  local function keyOf(nd)
    local a = nd.at
    local s = atK[a]
    if not s then s = ":" .. a; atK[a] = s end
    if S.UNT then return maskOf(nd) .. s .. ":" .. nd.XP end -- (#736: an until item's size depends on the XP)
    return maskOf(nd) .. s
  end
  local seen = { [keyOf(root)] = core(E, root) }
  local beam = { root }
  local stopped
  for ply = 1, depth do
    local kids = {}
    for _, par in ipairs(beam) do
      for _, a in ipairs(branches(actionsOf(S, E, par))) do
        local nd = act(S, E, par, a)
        stats.nodes = stats.nodes + 1
        local key = keyOf(nd)
        local c = core(E, nd)
        local old = seen[key]
        if old and old >= c - 1e-9 then
          stats.merged = stats.merged + 1
        else
          seen[key] = c
          endValue(S, E, nd)
          if better(S, E, nd, best) then best = nd end
          if nd.done < S.n and useBound and boundBelow(S, E, nd, best.J - 0.01) then
            stats.pruned = stats.pruned + 1
          elseif nd.done < S.n then
            nd.key = key
            kids[#kids + 1] = nd
          end
        end
        slice() -- (a stretch a line; the caps are checked per parent)
      end
      if slice() >= msCap or stats.nodes >= cap then stopped = true break end
    end
    stats.plies = max(stats.plies, ply)
    if #kids == 0 then beam = {} break end
    local byKey, uniq = {}, {}
    for _, nd in ipairs(kids) do
      local o = byKey[nd.key]
      if not o or core(E, nd) > core(E, o) + 1e-9 then byKey[nd.key] = nd end
    end
    for _, nd in ipairs(kids) do if byKey[nd.key] == nd then uniq[#uniq + 1] = nd end end
    tsort(uniq, function(x, y)
      if x.J ~= y.J then return x.J > y.J end
      return x.key < y.key
    end)
    beam = {}
    for k = 1, min(width, #uniq) do beam[k] = uniq[k] end
    if stopped then break end
  end
  -- the horizon's end: the lines of the last ply are finished on the reference line (nearest first); cut by a cap,
  -- only the best of them
  for k, nd in ipairs(beam) do
    if stopped and k > 1 then break end
    if nd.done < S.n then
      local b = rollout(S, E, nd, stats)
      if better(S, E, b, best) then best = b end
    end
  end
  if best == NONE then best = root; endValue(S, E, root) end
  if best ~= root then best = optDrop(S, E, root, best, stats) end -- (a cut search too: its incumbent is a rollout)
  local rootAdd = {}
  for _, i in ipairs(root.add or NO_LIST) do rootAdd[i] = true end
  -- new #168: the or-opt polish (not after a cut search) of the beam's line and of the route's own, like with like
  -- before the keep rule (orI.keep: the route's line's)
  local orI
  if kv("OROPT") == 1 and not stopped and best ~= root then
    local was = best
    best, orI = orOpt(S, E, ctx, best, rootAdd, msCap)
    if keepLine == was then keepLine = best
    elseif keepLine and keepLine.J and keepLine.J > -math.huge and answer(S, E, keepLine)
      and (kv("KEEP_SEC") or 0) > 0 then
      keepLine, orI.keep = orOpt(S, E, ctx, keepLine, rootAdd, msCap)
    end
  end
  -- new #127: a tie keeps the route's own line: the best line must beat it by KEEP_SEC (its new items, a fold, are
  -- finished nearest first after it, which only KEEP_SEC bounds)
  local kept, seedSec
  local ks, beamBest = kv("KEEP_SEC") or 0, best
  if keepLine and keepLine.J and keepLine.J > -math.huge and answer(S, E, keepLine) then
    seedSec = -keepLine.J -- (in seconds J is minus the sum of the terms: no leg is priced again here)
    if keepLine ~= best and ks > 0 and seedSec + best.J < ks then best, kept = keepLine, true end
  end
  -- new #121: the hub batch of the line (not after a cut search): the beam's line and the route's own are batched,
  -- then the keep rule is applied again between them, like with like
  local loop, loopL
  if kv("LOOP_FIX") == 1 and not stopped then
    best, loop, loopL = hubBatch(S, E, ctx, beamBest, rootAdd, msCap)
    if seedSec and keepLine ~= beamBest and ks > 0 then
      local k2, l2, L2 = hubBatch(S, E, ctx, keepLine, rootAdd, msCap)
      loopL.tried, loopL.legs = loopL.tried + L2.tried, loopL.legs + L2.legs
      loopL.cut, loopL.skip = loopL.cut or L2.cut, loopL.skip or L2.skip
      if -k2.J + best.J < ks then best, loop, loopL.left = k2, l2, L2.left end
      kept = (best == keepLine) or nil
    end
  end
  local line, seq = {}, {}
  -- new #116: the line's clock, item by item (a node holds a macro-action's sum and a seed line is one node, so the
  -- line is played again through apply; its legs are all in E.tc by now). -> {[item] = {seconds with its leg, the
  -- leg's seconds}}; the held hand-ins have none. #1392: an optional grind with no XP left there is not in the answer
  local clockOf = {}
  do
    local nd = rootOf(S, ctx)
    for _, i in ipairs(lineOf(best)) do
      local T0, Tt0, out = nd.T, nd.Tt, S.OPT[i] and idle(S, nd, i)
      apply(S, E, nd, i)
      if not out then
        line[#line + 1], seq[#seq + 1] = i, S.open[i]
        clockOf[S.open[i]] = { nd.T - T0, nd.Tt - Tt0 }
      end
    end
    for _, it in ipairs(S.held) do seq[#seq + 1] = it end
  end
  slice()
  -- the decision record: the line's terms, the runner-up's (the best answer whose first action is another) and their
  -- difference, which re-add to the two J
  local alt
  for f, nd in pairs(E.byFirst) do
    -- (a batched line leaves its unbatched self cheaper: not a runner-up, new #121)
    if f ~= best.first and not (loop and nd.J > best.J + 0.01)
      and (not alt or nd.J > alt.J + 0.01 or (nd.J > alt.J - 0.01 and f < alt.first)) then alt = nd end
  end
  local terms = secTerms(S, E, best)
  local function firstOf(nd)
    for _, i in ipairs(lineOf(nd)) do if not rootAdd[i] and not (S.OPT[i] and idle(S, root, i)) then return S.open[i] end end
    return nil
  end
  local rec = { sec = sumTerms(terms), terms = terms, first = firstOf(best), kept = kept,
    loop = loop and { stops = loop.stops, sec = loop.sec } or nil }
  if alt then
    local at = secTerms(S, E, alt)
    local diff, big, bigK = {}, 0, nil
    for _, k in ipairs(TERMS) do
      diff[k] = at[k] - terms[k]
      if math.abs(diff[k]) > big + 1e-9 then big, bigK = math.abs(diff[k]), k end
    end
    rec.alt = { sec = sumTerms(at), terms = at, first = firstOf(alt) }
    rec.diff, rec.dsec, rec.largest = diff, rec.alt.sec - rec.sec, bigK
    rec.tie = rec.dsec < kv("NEAR_TIE") or nil
  end
  local marginal = Search.Marginal(S, E, line, ctx.from, slice)
  for q, c in pairs(cut or NO_LIST) do -- (#1503: the ledger says why these are not in the line)
    marginal[q] = { sec = floor(c.sec + 0.5), xp = floor(c.xp + 0.5) }
  end
  slice()
  local info = { nodes = stats.nodes, plies = stats.plies, merged = stats.merged, pruned = stats.pruned, ms = spent,
    worst = worst, cut = cut, left = S.n - #line, seedWon = (seedBest ~= nil and best == seedBest) or nil,
    stopped = stopped or nil, passes = 1, levelEnd = best.level, terms = terms, rec = rec, marginal = marginal,
    clock = clockOf, kept = kept, seedSec = seedSec, loop = loop, loopTried = loopL and loopL.tried > 0 and loopL.tried or nil,
    loopCut = loopL and loopL.cut or nil, loopSkip = loopL and loopL.skip or nil, loopLegs = loopL and loopL.legs > 0 and loopL.legs or nil,
    loopLeft = loopL and loopL.left or nil, oropt = orI }
  return seq, rec.sec, info
end

-- Per quest of the scope, its marginal seconds and XP (docs/DESIGN-V6.md 5.10): in the line, its items' own seconds plus what
-- its places add to the line's walk; not in it, its items' seconds plus the cheapest place to put them in. XP: its items' and
-- its held hand-in's. -> {[q] = {sec, xp, line = true|nil}}
function Search.Marginal(S, E, line, from, slice)
  local inLine, posOf = {}, {}
  for _, i in ipairs(line) do inLine[i] = true end
  local pts = { from }
  for _, i in ipairs(line) do
    local it = S.open[i]
    if it.pos then pts[#pts + 1] = it.pos; posOf[#pts] = i end
  end
  local held = {}
  for _, h in ipairs(S.heldList) do held[h.q] = h.x end
  local out = {}
  for n, q in ipairs(S.quests) do
    local xp, w, mine, any = held[q] or 0, 0, {}, false
    for _, j in ipairs(S.byQ[q]) do
      local it = S.open[j]
      xp, w = xp + (it.x or 0), w + (it.w or 0) + (it.pen or 0) - (it.v or 0)
      if it.dr then w = w + DR.Replan.DeathAt(it.dr, it.dr.lo) end -- (#295: its deaths at your level)
      mine[j] = true
      if inLine[j] then any = true end
    end
    local walk = 0
    if any then
      -- the walk with and without its places
      local last, without = nil, 0
      for k, p in ipairs(pts) do
        local i = posOf[k]
        if not (i and mine[i]) then
          if last then without = without + leg(E, last, p) end
          last = p
        end
      end
      local with = 0
      for k = 2, #pts do with = with + leg(E, pts[k - 1], pts[k]) end
      walk = with - without
    else
      local chain, a, b = 0, nil, nil
      for _, j in ipairs(S.byQ[q]) do
        local it = S.open[j]
        if it.pos then
          if b then chain = chain + leg(E, b, it.pos) end
          a, b = a or it.pos, it.pos
        end
      end
      if a then
        local bestIns
        for k = 1, #pts do
          local p, nx = pts[k], pts[k + 1]
          local d = leg(E, p, a) + chain + (nx and (leg(E, b, nx) - leg(E, p, nx)) or 0)
          if not bestIns or d < bestIns then bestIns = d end
        end
        walk = bestIns or 0
      end
    end
    out[q] = { sec = floor(w + walk + 0.5), xp = floor(xp + 0.5), line = any or nil }
    if slice and n % 4 == 0 then slice() end
  end
  return out
end

-- The catalogue block's line (Hubs record: q, line = { {"a", i...}, {"v", camp, i...}, {"t", i...} }) as an order
-- of the plan's items: accepts, objectives and turn-ins of its quests in the line's order (an item of the plan the line
-- does not name is left to the rollout).
function Search.CatalogueOrder(rec, items)
  if not (type(rec) == "table" and type(rec.line) == "table" and type(rec.q) == "table") then return nil end
  local byQR = {}
  for _, it in ipairs(items) do
    if it.q and it.rank then
      local key = it.q * 4 + it.rank
      local r = byQR[key]
      if not r then r = {}; byQR[key] = r end
      r[#r + 1] = it
    end
  end
  local out = {}
  for _, e in ipairs(rec.line) do
    local kind = type(e) == "table" and e[1]
    local rank = kind == "a" and 1 or kind == "v" and 2 or kind == "t" and 3 or nil
    if rank then
      for k = (rank == 2 and 3 or 2), #e do
        local q = rec.q[e[k]]
        for _, it in ipairs(q and byQR[q * 4 + rank] or NO_LIST) do out[#out + 1] = it end
      end
    end
  end
  return #out > 0 and out or nil
end

-- The plan before's line (its steps: q and type) as an order of the plan's items.
function Search.StepsOrder(steps, items)
  if type(steps) ~= "table" then return nil end
  local RANK = { ACCEPT = 1, COMPLETE = 2, TURNIN = 3 }
  local byQR, used = {}, {}
  for _, it in ipairs(items) do
    if it.q and it.rank then
      local key = it.q * 4 + it.rank
      local r = byQR[key]
      if not r then r = {}; byQR[key] = r end
      r[#r + 1] = it
    end
  end
  local out = {}
  for _, s in ipairs(steps) do
    local rank = type(s) == "table" and s.q and RANK[s.type]
    if rank then
      for _, it in ipairs(byQR[s.q * 4 + rank] or NO_LIST) do
        if not used[it] then used[it] = true; out[#out + 1] = it break end
      end
    end
  end
  return #out > 0 and out or nil
end

