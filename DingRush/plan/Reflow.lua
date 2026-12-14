-- PlanSearch, the zone swap's re-flow (#121): a stay played in another zone, then the plan re-flowed from it on its own
-- numbers: a head (the alternative zone's options, or the stay's own stages), a beam over the next stages, each child priced
-- as a whole plan to 60 (act, finishAt), the rest spliced in order. Nothing here calls the game: callers hand in options and legs (plan/Swap.lua).
local _, DR = ...
local PS = DR.PlanSearch
local floor, max, min = math.floor, math.max, math.min
local ipairs, pairs, type, tonumber, tostring, sort = ipairs, pairs, type, tonumber, tostring, table.sort
-- #153: the earlier parts' locals (PS._)
local act, finishAt, context, legFor = PS._.act, PS._.finishAt, PS._.context, PS._.legFor
local legTables, stagePrice, legSec = PS._.legTables, PS._.stagePrice, PS._.legSec
local metaOf = PS.RetimeMeta
local EMPTY = {}

-- Open at level L by the tool's strict rule: at most a top-up below its first level, at most K.late past its last.
local function openStrict(a, L)
  local K = PS.K
  local lo, hi = tonumber(a.lo) or 1, tonumber(a.hi) or 60
  local top = K.topUp
  return L <= hi + K.late and lo - L <= top + 1e-9
end
PS.OpenStrict = openStrict

local function copyCtx(c)
  local c2 = {}
  for k, v in pairs(c) do c2[k] = v end
  c2.S = { travel = c.S.travel, kill = c.S.kill, fixed = c.S.fixed, grind = c.S.grind }
  return c2
end
-- A child's set: its own entries over its parent's (one metatable a parent; the beam makes ~1,200 children a re-flow
-- and copying the sets made the collector's steps the longest pieces of a slice)
local MT = setmetatable({}, { __mode = "k" })
local function childSet(t)
  local mt = MT[t]
  if not mt then mt = { __index = t }; MT[t] = mt end
  return setmetatable({}, mt)
end

-- A state: {c (pricing context), prev (the plan's last action played, its index; nil after an option), n, first (no stage
-- played yet), lastB (the binding stage played last), up = {[part]=true}, qd = {[quest]=true}, used = {[j]=true} (plan
-- actions out of the splice), h (the window's picks as one number: the key), path = {a, e, sh, L, up} (newest first)}.
local function newState(c)
  return { c = c, n = 0, first = true, up = {}, qd = {}, used = {}, h = 0 }
end
local function copyState(st)
  return { c = copyCtx(st.c), prev = st.prev, n = st.n, first = st.first, lastB = st.lastB, up = childSet(st.up),
    qd = childSet(st.qd), used = childSet(st.used), h = st.h, path = st.path }
end
-- The job's own buffers loaded with state st (a child priced on them makes no table) -> the buffer state
local function loadBuf(X, st)
  local w, c, S, S0 = X.wbuf, X.cbuf, X.sbuf, st.c.S
  for k in pairs(c) do c[k] = nil end
  for k, v in pairs(st.c) do c[k] = v end
  S.travel, S.kill, S.fixed, S.grind = S0.travel, S0.kill, S0.fixed, S0.grind
  c.S = S
  w.c, w.prev, w.n, w.first, w.lastB = c, st.prev, st.n, st.first, st.lastB
  return w
end

local function allowed(X, a) return not (X.never[a.zone] or X.excl[a.zone]) end

-- The leg's record to action a (j: its index in the plan, nil for an option) from state st: the head's leg in, the
-- plan's own rule (legFor) for its actions, else inside a zone the median leg, else the caller's leg between zones.
local function edgeFor(X, st, a, j)
  if st.first and a.k == "stage" and X.legIn then return X.legIn end
  if j then
    local e = legFor(X.T, X.list, X.edge, st.prev, st.c.zone, j)
    -- new #182: a Hearthstone leg to a bind this re-flow has not played last (dropped or moved) is walked
    local b = type(e) == "table" and e.hearth and X.bindOf[j]
    if b and b ~= st.lastB then
      local z = st.c.zone
      if z == a.zone then return X.T.inner end
      local r = z and X.T.zz[z]
      return (r and r[a.zone]) or X.T.into[a.zone] or X.T.cross
    end
    return e
  end
  local z = st.c.zone
  if a.zone == z then return X.T.inner end
  return (X.leg and X.leg(z, a.zone, st.c.L)) or X.T.cross
end

-- One action played on state st (in place) -> true when act played it. The first action played takes no leg when you
-- are at it or it is part-done (the re-time's rule for its first action). rec: the splice's record; false: none; nil:
-- the state's path (the head and the window).
local function play(X, st, a, e, sh, strict, j, rec)
  local c = st.c
  local L0 = c.L
  -- (the re-time's rules: no leg to the first stage played when here or part-done, a catch-up grind before it or not;
  -- a plan action passed over in the plan's order keeps it, so the next one takes its own edge)
  if not act(c, a, e, st.first and (X.here or sh < 1), sh, strict) then
    if j and st.prev == j - 1 then st.prev = j end
    return false
  end
  st.n = st.n + 1
  st.prev = j
  if a.b and j then st.lastB = j end
  if a.k == "stage" then st.first = false end
  if rec then
    local k = #rec.seq + 1
    rec.seq[k], rec.edge[k], rec.at[k] = a, e or false, L0
    if sh < 1 then rec.share[k] = sh end
  elseif rec == nil then
    st.path = { a = a, e = e or false, sh = sh, L = L0, up = st.path }
  end
  return true
end

-- The parts and quests of action a marked played on state st (up, qd: its sets).
local function mark(X, up, qd, a)
  for _, p in ipairs(X.partsOf(a) or EMPTY) do up[p] = true end
  if qd then for _, q in ipairs(X.qOf(a) or EMPTY) do qd[q] = true end end
end

-- A head or window candidate on state st (j: its index in the plan, nil for an option): its parts not played, done or
-- reserved; its need.pre done; none of its quests played (new #121: a stage with no option record and an option can hold
-- the same quests), nor, for an option, turned in at the current stay (X.qdone: the stay's shares price those).
local function fresh(X, st, a, j)
  local ps = X.partsOf(a)
  if ps then
    for _, p in ipairs(ps) do if st.up[p] or X.done[p] or X.reserved[p] then return false end end
    for _, p in ipairs(X.preOf(a) or EMPTY) do if not (st.up[p] or X.done[p]) then return false end end
  end
  local qd, qdone = st.qd, X.qdone
  for _, q in ipairs(X.qOf(a) or EMPTY) do if qd[q] or (not j and qdone[q]) then return false end end
  return true
end
-- The share of the plan's action j left (an option, j nil: whole)
local function shareOf(X, j)
  if not j then return 1 end
  return max(0, min(1, tonumber(X.share[j]) or 1))
end
-- A quest of action a played already: on state st, or in the splice so far (xq)
local function dupQ(X, st, xq, a)
  local qd = st.qd
  for _, q in ipairs(X.qOf(a) or EMPTY) do if qd[q] or xq[q] then return true end end
  return false
end
local function bigEnough(a, st)
  local n = tonumber(a.n) or (type(a.q) == "table" and #a.q) or 0
  return n >= PS.K.minNew or a.zone == st.c.zone
end
-- XP a second of action a (j: its plan index) at the running level, its leg counted as act counts it (#611, #638), but
-- for the first stage's (X.legIn or none: the same for every pick): the head's and the window's order
local function rate(X, st, a, j)
  local c = st.c
  local w, k, f, XP = stagePrice(c, a, c.L)
  local t = w + k + f
  if not (st.first and (X.here or X.legIn or shareOf(X, j) < 1)) then
    local e = edgeFor(X, st, a, j)
    t = t + legSec(e, c.L, c.mlv) + (tonumber(e and e.mv) or 0)
  end
  return XP / max(1, t)
end

-- The alternative's head: the zone's open options, the best rate first, never two sharing a part, open and need.pre
-- checked again at the running level; with X.headTo only up to the stay's own XP: at least one option, and the last
-- one may run past it (X.headCut: options left).
local function headRate(X, st, pause)
  local taken = {}
  while true do
    if X.headTo and st.n > 0 and st.c.L >= X.headTo - 1e-9 then
      for k, a in ipairs(X.head) do
        if not taken[k] and openStrict(a, st.c.L) and fresh(X, st, a) then X.headCut = true break end
      end
      break
    end
    local best, bestR
    for k, a in ipairs(X.head) do
      if not taken[k] and openStrict(a, st.c.L) and fresh(X, st, a) then
        local r = rate(X, st, a)
        if not best or r > bestR then best, bestR = k, r end
        if k % 8 == 0 then pause() end
      end
    end
    if not best then break end
    taken[best] = true
    local a = X.head[best]
    if play(X, st, a, edgeFor(X, st, a, nil), 1, true, nil) then mark(X, st.up, st.qd, a) end
  end
end

-- The base's head: the stay's own actions in the plan's order, played as the re-time plays them.
local function headPlan(X, st)
  for _, j in ipairs(X.head) do
    local a = X.list[j]
    if not X.skip[j] and not a.tail then
      local sh = max(0, min(1, tonumber(X.share[j]) or 1))
      if play(X, st, a, edgeFor(X, st, a, j), sh, false, j) then mark(X, st.up, st.qd, a) end
    end
    st.used[j] = true
  end
end

-- The splice from state st: the plan's remaining actions in order, non-strict (act tops up to a stage's first level); a stage is dropped when all its parts or a quest of it were played, or a need.pre part was not (cascading); a partly played stage gives way to the options of the rest (X.subst; none: dropped). Insert leaves the old stay's actions out (X.d0..X.d1). A chosen stay must be open when reached. Then the forced grind to 60.
-- -> the mean (rec: {S, mean, L}, the actions recorded), or nil, why. Without rec: on the job's buffers; x: a window pick played after st.
local function complete(X, st, rec, x)
  local w
  if rec then w = { c = copyCtx(st.c), prev = st.prev, n = st.n, first = st.first, lastB = st.lastB }
  elseif x then w = X.wbuf
  else w = loadBuf(X, st) end
  rec = rec or false
  local up, base, xq = X.scratch, st.up, X.qscratch
  for k in pairs(up) do up[k] = nil end
  for k in pairs(xq) do xq[k] = nil end
  if x then mark(X, up, xq, x.a) end
  local xj = x and x.j
  local list, done, chosenSeen = X.list, X.done, nil
  for j = X.j0, #list do
    local a = list[j]
    if a.tail then
      if rec then rec.tails[#rec.tails + 1] = a end
    elseif not st.used[j] and j ~= xj and not X.skip[j] and (j < X.d0 or j > X.d1) and allowed(X, a) then
      local sh = max(0, min(1, tonumber(X.share[j]) or 1))
      if a.k ~= "stage" then
        play(X, w, a, nil, sh, false, j, rec)
      else
        local cs = tonumber(a.st)
        if cs and X.chosen[cs] and chosenSeen ~= cs then
          chosenSeen = cs
          if not openStrict(a, w.c.L) then
            return nil, string.format("your chosen stay %d is not open at level %.1f after it", cs, w.c.L)
          end
        end
        local ps = X.partsOf(a)
        if dupQ(X, st, xq, a) then -- (dropped: a quest of it was played)
        elseif not ps then
          if play(X, w, a, edgeFor(X, w, a, j), sh, false, j, rec) then mark(X, up, xq, a) end
        else
          local ok, rem, nDone = true, nil, 0
          for _, p in ipairs(X.preOf(a) or EMPTY) do if not (up[p] or base[p] or done[p]) then ok = false end end
          for _, p in ipairs(ps) do if up[p] or base[p] or done[p] then nDone = nDone + 1 end end
          if ok and nDone == 0 then
            if play(X, w, a, edgeFor(X, w, a, j), sh, false, j, rec) then mark(X, up, xq, a) end
          elseif ok and nDone < #ps then
            rem = {}
            for _, p in ipairs(ps) do if not (up[p] or base[p] or done[p]) then rem[#rem + 1] = p end end
            for _, s in ipairs(X.subst and X.subst(a, rem) or EMPTY) do
              local okS = not X.never[s.zone] -- (new #183: a substitute in a banned zone is none)
              for _, p in ipairs(X.preOf(s) or EMPTY) do if not (up[p] or base[p] or done[p]) then okS = false end end
              for _, p in ipairs(X.partsOf(s) or EMPTY) do if up[p] or base[p] or done[p] then okS = false end end
              if okS and not dupQ(X, st, xq, s) and play(X, w, s, edgeFor(X, w, s, nil), 1, false, nil, rec) then
                mark(X, up, xq, s)
              end
            end
          end
        end
      end
    end
  end
  finishAt(w.c, X.m)
  local S, wt = w.c.S, X.m.w
  local mean = S.travel * wt.travel + S.kill * wt.kill + S.fixed * wt.fixed + S.grind * wt.grind
  if rec then return { S = S, mean = mean, L = w.c.L } end
  return mean
end

-- The window's candidates on state st, best rate first: the plan's next X.window stages not taken (before a chosen stay),
-- then the pool's options; each open at the running level, fresh, big enough for a new zone, allowed. The list and its
-- records are the job's own (X.cout, X.cpool): reused each call, so finish with one list before asking for the next.
local function byRate(x, y) if x.r ~= y.r then return x.r > y.r end return x.k < y.k end
local function byMean(x, y) return x.mean < y.mean end
local function addCand(X, n, a, j)
  n = n + 1
  local x = X.cpool[n]
  if not x then x = {}; X.cpool[n] = x end
  x.a, x.j = a, j
  X.cout[n] = x
  return n
end
local function candidates(X, st, pause)
  local out, n, L = X.cout, 0, st.c.L
  local nOwn = 0
  for j = X.jw, X.jEnd do
    if nOwn >= X.window then break end
    local a = X.list[j]
    if a.k == "stage" and not a.tail and not st.used[j] and not X.skip[j] and shareOf(X, j) > 0 and allowed(X, a) then
      nOwn = nOwn + 1
      if openStrict(a, L) and bigEnough(a, st) and fresh(X, st, a, j) then n = addCand(X, n, a, j) end
    end
  end
  for k, a in ipairs(X.pool) do
    if allowed(X, a) and openStrict(a, L) and bigEnough(a, st) and fresh(X, st, a) then n = addCand(X, n, a, nil) end
    if k % 128 == 0 then pause() end
  end
  for k = n + 1, #out do out[k] = nil end
  for k = 1, n do
    local x = out[k]
    x.r, x.k = rate(X, st, x.a, x.j), k
    if k % 2 == 0 then pause() end -- (a cold price is the longest piece: up to 1 ms in the client)
  end
  sort(out, byRate)
  return out
end

-- A window pick's code, hashed: a state's h is the sum of its picks' (any order the same; collisions only skip a child)
local HP = 2147483647
local function codeOf(X, a)
  local c = X.codes[a]
  if not c then
    X.ncode = X.ncode + 1
    c = (X.ncode * 2654435761) % HP
    X.codes[a] = c
  end
  return c
end

-- PS.Reflow(R, req) -> res: the plan R (plan.atlas) re-flowed from action req.j0; Plan.SwapReflow builds req (from, head + headOrder, headTo, pool, done, parts bookkeeping, leg/legIn, prevJ, never, exclFrom, drop, qdone, chosen, skip, window, width, evals, pause).
-- res: seq/edge/share/at (what act played, n of them, nHead the head's), S, mean, T (per draw), L, evals, capped, why, thenZones, oldAfter, headCut; from and R (PS.Retime(res.R, res.from) prices res.mean).
function PS.Reflow(R, req)
  local m = metaOf(R)
  local list = m.list
  local from = req.from or {}
  local X = { m = m, list = list, edge = R.edge or {}, T = legTables(m, R), leg = req.leg, legIn = req.legIn,
    head = req.head or {}, pool = req.pool or {}, done = req.done or {}, partsOf = req.partsOf, preOf = req.preOf,
    qOf = req.qOf or function(a) return a.q end, subst = req.subst, never = req.never or {}, excl = {},
    chosen = req.chosen or {}, skip = req.skip or {}, share = from.share or {}, here = from.here and true or false,
    window = floor(tonumber(req.window) or 8), scratch = {}, reserved = {}, wbuf = {}, cbuf = {},
    sbuf = {}, qscratch = {}, codes = {}, ncode = 0, cout = {}, cpool = {}, kids = {}, kpool = {}, seen = {},
    qdone = req.qdone or EMPTY, headTo = tonumber(req.headTo), d0 = 1, d1 = 0 }
  if type(req.drop) == "table" and req.drop[1] then X.d0, X.d1 = req.drop[1], req.drop[2] end
  X.j0 = max(1, floor(tonumber(req.j0) or 1))
  -- (new #182: each Hearthstone leg's bind, the last binding stage before it)
  X.bindOf = {}
  local lastB
  for j, a in ipairs(list) do
    local e = X.edge[j]
    if type(e) == "table" and e.hearth then X.bindOf[j] = lastB end
    if a.b then lastB = j end
  end
  -- (the chosen stays' parts are reserved out of the head and the window, which ends at the first of them)
  X.jEnd = #list
  for j = X.j0, #list do
    local a = list[j]
    local cs = tonumber(a.st)
    if cs and X.chosen[cs] and a.k == "stage" then
      if X.jEnd == #list then X.jEnd = j - 1 end
      for _, p in ipairs(X.partsOf(a) or EMPTY) do X.reserved[p] = true end
    end
  end
  local c0 = context(R, m, from)
  c0.zone = from.zone
  if c0.zone == nil then c0.zone = list[X.j0 - 1] and list[X.j0 - 1].zone or R.z0 end
  local L0, z0 = c0.L, c0.zone
  local root = newState(c0)
  root.prev = tonumber(req.prevJ) -- (the plan's action before the head, its order kept: its own edges)
  for j = X.j0 - 1, 1, -1 do if list[j].b then root.lastB = j break end end
  local pause = req.pause or function() end
  if req.headOrder == "plan" then headPlan(X, root) else headRate(X, root, pause) end
  local nHead = root.n
  X.excl = req.exclFrom or {}
  X.jw = X.j0
  -- (the cap split evenly over the window's depths, so the base and every alternative search equally deep)
  local cap = floor(tonumber(req.evals) or 1200)
  local perDepth = max(1, floor(cap / max(1, X.window)))
  local evals, capped = 1, false
  local best, why = complete(X, root)
  local bestSt = best and root
  pause()
  -- the beam over the window (the kids' records and the seen set are the job's own, reused each depth)
  local front = { root }
  local width = floor(tonumber(req.width) or 6)
  local kids, kpool, seen = X.kids, X.kpool, X.seen
  for _ = 1, best and X.window or 0 do
    local nk, dEvals = 0, 0
    for k in pairs(seen) do seen[k] = nil end
    for _, st in ipairs(front) do
      for _, x in ipairs(candidates(X, st, pause)) do
        if evals >= cap or dEvals >= perDepth then capped = true break end
        -- (each child priced on the buffers: st and its pick; only those entering the beam are made)
        local w = loadBuf(X, st)
        if play(X, w, x.a, edgeFor(X, w, x.a, x.j), shareOf(X, x.j), true, x.j, false) then
          local h = (st.h + codeOf(X, x.a)) % HP
          local key = ((h * 10007 + (tonumber(w.c.zone) or 0)) % HP) * 2048 + floor(w.c.L * 20)
          if not seen[key] then
            seen[key] = true
            local r = complete(X, st, nil, x)
            evals, dEvals = evals + 1, dEvals + 1
            pause()
            if r then
              nk = nk + 1
              local kr = kpool[nk]
              if not kr then kr = {}; kpool[nk] = kr end
              kr.st, kr.a, kr.j, kr.mean, kr.h = st, x.a, x.j, r, h
              kids[nk] = kr
            end
          end
        end
      end
      if evals >= cap or dEvals >= perDepth then break end
    end
    for k = nk + 1, #kids do kids[k] = nil end
    if nk == 0 then break end
    sort(kids, byMean)
    front = {}
    for i = 1, min(width, nk) do
      local k = kids[i]
      local kid = copyState(k.st)
      play(X, kid, k.a, edgeFor(X, kid, k.a, k.j), shareOf(X, k.j), true, k.j)
      mark(X, kid.up, kid.qd, k.a)
      if k.j then kid.used[k.j] = true end
      kid.h, kid.mean = k.h, k.mean
      front[i] = kid
    end
    if front[1].mean < best - 1e-6 then best, bestSt = front[1].mean, front[1] end
    if evals >= cap then break end
  end
  for k in pairs(kids) do kids[k] = nil end
  if not best then
    return { why = why, evals = evals, capped = capped, n = 0, nHead = nHead, seq = {}, edge = {}, headCut = X.headCut }
  end
  -- the best child played again with its record: the head and window's path, then the splice
  pause()
  local rec = { seq = {}, edge = {}, share = {}, at = {}, tails = {} }
  local path = {}
  local node = bestSt.path
  while node do path[#path + 1] = node; node = node.up end
  for k = #path, 1, -1 do
    local nd = path[k]
    local i = #rec.seq + 1
    rec.seq[i], rec.edge[i], rec.at[i] = nd.a, nd.e, nd.L
    if nd.sh < 1 then rec.share[i] = nd.sh end
  end
  local r = complete(X, bestSt, rec)
  local n = #rec.seq
  for _, a in ipairs(rec.tails) do rec.seq[#rec.seq + 1] = a; rec.edge[#rec.edge + 1] = false end
  local T = {}
  for d, dr in ipairs(m.D) do
    T[d] = r.S.travel * dr.travel + r.S.kill * dr.kill + r.S.fixed * dr.fixed + r.S.grind * dr.grind
  end
  -- the next two zones after the head, and whether the old map comes back after it (insert)
  local thenZ, seenZ, oldAfter = {}, {}, false
  local hz = rec.seq[1] and rec.seq[1].zone
  for k = nHead + 1, n do
    local a = rec.seq[k]
    if a.k == "stage" then
      if req.oldMap ~= nil and a.zone == req.oldMap then oldAfter = true end
      if #thenZ < 2 and a.zone ~= hz and not seenZ[a.zone] then seenZ[a.zone] = true; thenZ[#thenZ + 1] = a.zone end
    end
  end
  local fr = { i = 1, L = L0, zone = z0, here = X.here, share = rec.share, party = from.party, f = from.f,
    spec = from.spec, pf = from.pf, mount = from.mount, food = from.food, aid = from.aid, mate = from.mate,
    dg = from.dg, bag = from.bag, pot = from.pot }
  return { seq = rec.seq, edge = rec.edge, share = rec.share, at = rec.at, n = n, nHead = nHead, S = r.S, mean = r.mean,
    T = T, L = r.L, evals = evals, capped = capped, thenZones = thenZ, oldAfter = oldAfter, headCut = X.headCut,
    from = fr, R = { class = R.class, e = R.e, z0 = z0, L0 = L0, seq = rec.seq, edge = rec.edge } }
end

return PS
