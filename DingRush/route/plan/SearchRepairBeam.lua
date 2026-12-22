-- PlanSearch, part 4/4 (#153): the repair (new #87) of a plan on its own numbers, from the re-time's arithmetic.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local PS = DR.PlanSearch
local floor, max, min = math.floor, math.max, math.min
local ipairs, pairs, type, tonumber, sort = ipairs, pairs, type, tonumber, table.sort
-- the re-time's locals (PS._, route/plan/SearchRepair.lua)
local act, finishAt, context, legSec, metaOf = PS._.act, PS._.finishAt, PS._.context, PS._.legSec, PS.RetimeMeta

-- The repair (V6 C5, DESIGN-V6 5.3 and 6): the plan repaired from the real state on its own numbers. The first stays ahead
-- (PS.K.horizon) are free: reordered, dropped, trimmed, or a later stay of your zone pulled forward; each beam state is a
-- whole plan priced on the record's draws (PS.RetimeMeta), so the switching rule compares draw by draw.
PS.K.horizon = 8        -- the repair's free stages (DESIGN-V6 5.3: the next 6 to 10)
PS.K.repairWidth = 6    -- its beam
PS.K.repairPull = 3     -- later stays it may pull forward (the nearest of your zone, open at your level)

local function legTables(m, R)
  if m.legs then return m.legs end
  local list, edge = m.list, R.edge or {}
  local zz, into, inner, cross = {}, {}, {}, {}
  for j = 2, #list do
    local a, b, e = list[j - 1], list[j], edge[j]
    if b.k == "stage" and type(e) == "table" and not e.hearth then
      local s = legSec(e, 1)
      if a.zone == b.zone then
        inner[#inner + 1] = { s, e }
      else
        local r = zz[a.zone]
        if not r then r = {}; zz[a.zone] = r end
        if not r[b.zone] or s < r[b.zone][1] then r[b.zone] = { s, e } end
        local t = into[b.zone]
        if not t then t = {}; into[b.zone] = t end
        t[#t + 1] = { s, e }
        cross[#cross + 1] = { s, e }
      end
    end
  end
  local function med(t)
    if not t or #t == 0 then return nil end
    sort(t, function(x, y) return x[1] < y[1] end)
    return t[floor((#t + 1) / 2)][2]
  end
  local L = { zz = {}, into = {}, inner = med(inner), cross = med(cross) }
  for z, r in pairs(zz) do
    L.zz[z] = {}
    for z2, v in pairs(r) do L.zz[z][z2] = v[2] end
  end
  for z, t in pairs(into) do L.into[z] = med(t) end
  m.legs = L
  return L
end

-- The leg's record to action j after prevJ in zone prevZone: the plan's own edge where j follows prevJ; inside one zone
-- its edge there, else the median inside; between zones the cheapest leg the plan walked, else its own edge into the
-- zone, else the median leg into it, else the median change of zone.
local function legFor(T, list, edge, prevJ, prevZone, j)
  local a, pa = list[j], list[j - 1]
  if prevJ and prevJ == j - 1 then return edge[j] end
  if prevZone == a.zone then
    if pa and pa.zone == a.zone then return edge[j] end
    return T.inner
  end
  local r = prevZone and T.zz[prevZone]
  if r and r[a.zone] then return r[a.zone] end
  if pa and pa.zone ~= a.zone then return edge[j] end
  return T.into[a.zone] or T.cross
end

-- The leg's record to action j after action prevJ in zone prevZone (the repair's rule) -> record or nil.
function PS.RepairLeg(R, prevJ, prevZone, j)
  local m = metaOf(R)
  return legFor(legTables(m, R), m.list, R.edge or {}, prevJ, prevZone, j)
end

-- PS.RepairUnits(R, from, stOf) -> units: the stays of the actions from `from` on, {st, zone, items = {j...}, lo, hi,
-- n (stages)}; stOf(j) -> the stay of action j (default list[j].st).
function PS.RepairUnits(R, from, stOf)
  local m = metaOf(R)
  local list = m.list
  from = from or {}
  local share, skip = from.share or {}, from.skip or {}
  local out, by = {}, {}
  local pend = {} -- (grinds before the first stage of a stay: they go with it)
  for j = max(1, floor(tonumber(from.i) or 1)), #list do
    local a = list[j]
    if not skip[j] and not a.tail and (tonumber(share[j]) or 1) > 0 then
      local st = stOf and stOf(j) or tonumber(a.st)
      if st == nil then
        pend[#pend + 1] = j
      else
        local u = by[st]
        if not u or out[#out] ~= u then
          u = { st = st, zone = a.zone, items = {}, n = 0 }
          out[#out + 1] = u
          by[st] = u
        end
        for _, x in ipairs(pend) do u.items[#u.items + 1] = x end
        pend = {}
        u.items[#u.items + 1] = j
        if a.k == "stage" then
          u.n = u.n + 1
          u.lo = u.lo or tonumber(a.lo) or 1
          u.hi = max(u.hi or 0, tonumber(a.hi) or 60)
          u.zone = u.zone or a.zone
          if u.zone ~= a.zone and u.n == 1 then u.zone = a.zone end
        end
      end
    end
  end
  if #pend > 0 and #out > 0 then for _, x in ipairs(pend) do local it = out[#out].items; it[#it + 1] = x end end
  return out
end

-- The repair's evaluator: a whole plan priced. legs (nil: none) gets the leg record each action played with a leg was
-- priced with (#242: false for none).
local function evaluator(R, req, legs)
  local m = metaOf(R)
  local list, edge = m.list, R.edge or {}
  local T = legTables(m, R)
  local from = req.from or {}
  local share = from.share or {}
  local units = req.units or {}
  local leadMemo = {}
  local function lead(u)
    local v = leadMemo[u]
    if v == nil then
      v = req.lead and tonumber(req.lead(u)) or false
      leadMemo[u] = v
    end
    return v or nil
  end
  local base = context(R, m, from)
  base.zone = req.zone
  local tick = req.pause or function() end -- (after each action priced: a cold price is the longest piece)
  -- the last stage of a unit (its trim)
  local lastStage = {}
  for _, u in ipairs(units) do
    for k = #u.items, 1, -1 do if list[u.items[k]].k == "stage" then lastStage[u] = u.items[k] break end end
  end
  -- play unit u on state s (s.c, s.prev, s.first) -> played anything
  local function playUnit(s, u, trim)
    local c = s.c
    local cut = trim and lastStage[u] or nil
    local any = false
    for _, j in ipairs(u.items) do
      if j ~= cut then
        local a = list[j]
        local sh = max(0, min(1, tonumber(share[j]) or 1))
        local noLeg, e = false, nil
        if s.first then
          if a.k == "stage" then
            noLeg = sh < 1 or (req.zone ~= nil and a.zone == req.zone)
            if not noLeg then
              local x = lead(u)
              if x then e = { walk = x, mt = c.L >= PS.K.mountLevel } end
            end
          end
        end
        if not noLeg and not e then e = legFor(T, list, edge, s.prev, c.zone, j) end
        if act(c, a, e, noLeg, sh, false) then
          s.prev = j
          if a.k == "stage" then s.first = false end
          if legs and a.k == "stage" and not noLeg then legs[j] = e or false end
          any = true
        elseif s.prev == j - 1 then
          s.prev = j -- (passed over in the plan's order: the next action keeps its own edge, as the re-time)
        end
        tick()
      end
    end
    return any
  end
  local function copyS(s)
    local c = s.c
    local c2 = {}
    for k, v in pairs(c) do c2[k] = v end
    c2.S = { travel = c.S.travel, kill = c.S.kill, fixed = c.S.fixed, grind = c.S.grind }
    return { c = c2, prev = s.prev, first = s.first }
  end
  local function root()
    local c = {}
    for k, v in pairs(base) do c[k] = v end
    c.S = { travel = 0, kill = 0, fixed = 0, grind = 0 }
    return { c = c, prev = nil, first = true }
  end
  -- the whole plan: prefix (placed units in order, their trims), the rest in the plan's order (pre-set trims, drops)
  local function complete(s, placed, dropped, trims, glue)
    local w = copyS(s)
    local order = {}
    for _, u in ipairs(placed) do order[#order + 1] = u end
    local enter = {}
    glue = glue or {}
    for _, u in ipairs(units) do
      if not placed[u] and not dropped[u] and glue[u] ~= false then
        enter[u] = w.c.L
        playUnit(w, u, trims[u])
        order[#order + 1] = u
        local g = glue[u]
        if g and not placed[g] and not dropped[g] then
          enter[g] = w.c.L
          playUnit(w, g, trims[g])
          order[#order + 1] = g
        end
      end
    end
    finishAt(w.c, m)
    local S = w.c.S
    local mean = S.travel * m.w.travel + S.kill * m.w.kill + S.fixed * m.w.fixed + S.grind * m.w.grind
    local Td = {}
    for d, dr in ipairs(m.D) do Td[d] = S.travel * dr.travel + S.kill * dr.kill + S.fixed * dr.fixed + S.grind * dr.grind end
    return { order = order, S = S, mean = mean, T = Td, L = w.c.L, enter = enter }
  end
  return { units = units, list = list, root = root, copyS = copyS, playUnit = playUnit, complete = complete, m = m }
end

-- PS.RepairPrice(R, req, order, drop, trim) -> res: one arrangement priced (a pin's cost): order (the units placed
-- first), drop and trim ({[unit] = true}); res.legs = {[j] = the leg record action j was priced with}.
function PS.RepairPrice(R, req, order, drop, trim)
  local legs = {}
  local E = evaluator(R, req, legs)
  local s = E.root()
  local placed = {}
  local enter = {}
  drop, trim = drop or {}, trim or {}
  for _, u in ipairs(order or NO_LIST) do
    if not drop[u] then
      enter[u] = s.c.L
      E.playUnit(s, u, trim[u])
      placed[#placed + 1] = u
      placed[u] = true
    end
  end
  local r = E.complete(s, placed, drop, trim)
  for u, l in pairs(enter) do r.enter[u] = l end
  r.drop, r.trim, r.legs = drop, trim, legs
  return r
end

-- PS.Repair(R, req) -> r. req = {from, units, zone, lead = fn(unit), pins = {next, never, smaller, larger}, horizon,
--   width, noSearch, pause}; r = {plan, best, evals, applied, free}, res = {order, drop, trim, S, mean, T, L, enter}.
-- new #182: "this zone next" moves the zone's unit ahead of the units not chosen, never past a chosen one.
local function chainNext(chain, chosen, u)
  if chosen[u.st] then return end
  local at, pos = 1, nil
  for k, v in ipairs(chain) do
    if v == u then pos = k break end
    if chosen[v.st] then at = k + 1 end
  end
  if pos then table.remove(chain, pos); table.insert(chain, at, u) end
end
function PS.Repair(R, req)
  local K = PS.K
  local E = evaluator(R, req)
  local units = E.units
  local list = E.list
  local pause = req.pause or function() end
  local pins = req.pins or {}
  local evals = 0
  local applied = {}
  -- the pins: never drops the zone's stays, smaller trims its next stay, larger puts its next later stay after it, next
  -- puts its next stay first
  local drop0, trim0, glue = {}, {}, {}
  for _, u in ipairs(units) do if pins.never and pins.never[u.zone] then drop0[u] = true; applied.never = true end end
  -- new #182: the units up to the last chosen stay keep their order, placed first as a chain the search does not touch
  -- (a never pin still drops one); smaller and larger on a chosen stay change nothing.
  local fixedN = min(#units, floor(tonumber(req.fixedUpTo) or 0))
  local chosen, inChain, chain = req.chosen or {}, {}, {}
  for k = 1, fixedN do inChain[units[k]] = true; chain[k] = units[k] end
  local seenZ = {}
  for k, u in ipairs(units) do
    if not drop0[u] and not seenZ[u.zone] and chosen[u.st] then
      seenZ[u.zone] = true
      for _, kind in ipairs({ "smaller", "larger" }) do
        if pins[kind] and pins[kind][u.zone] and not applied[kind] then applied[kind] = "not applied: your chosen stay" end
      end
    elseif not drop0[u] and not seenZ[u.zone] then
      seenZ[u.zone] = true
      if pins.smaller and pins.smaller[u.zone] then
        if u.n >= 2 then trim0[u] = true else drop0[u] = true end
        applied.smaller = true
      end
      if pins.larger and pins.larger[u.zone] and inChain[u] then
        applied.larger = applied.larger or "not applied: your chosen stay"
      elseif pins.larger and pins.larger[u.zone] then
        for k2 = k + 1, #units do
          local v = units[k2]
          if v.zone == u.zone and not drop0[v] then glue[u] = v; glue[v] = false; applied.larger = true break end
        end
        if not glue[u] then applied.larger = applied.larger or "no later stay of the zone" end
      end
    end
  end
  local nextZone = pins.next
  local nextU
  if nextZone then
    for _, u in ipairs(units) do if u.zone == nextZone and not drop0[u] and glue[u] ~= false then nextU = u break end end
    applied.next = nextU and true or "no stay of the zone ahead"
    if nextU and inChain[nextU] then chainNext(chain, chosen, nextU); nextU = nil end
  end
  -- (the stays a pin is about are neither dropped nor trimmed again by the search)
  local protect = {}
  for u in pairs(trim0) do protect[u] = true end
  for u, g in pairs(glue) do protect[u] = true; if g then protect[g] = true end end
  if nextU then protect[nextU] = true end
  -- #675: a smaller or larger pin's stay stays its zone's next one: no other stay of the zone is placed before it
  local head = {}
  for u in pairs(trim0) do head[u.zone] = u end
  for u, g in pairs(glue) do if g then head[u.zone] = u end end
  -- the free units: those covering the horizon's stages (at least two), and the pulls
  local H = floor(tonumber(req.horizon) or K.horizon)
  local free, nS = {}, 0
  for _, u in ipairs(units) do
    if nS >= H and #free >= 2 then break end
    if not inChain[u] then
      free[#free + 1] = u
      free[u] = true
      nS = nS + (u.n or 0)
    end
  end
  -- a unit with its glued one: played as one
  local function playG(s, u, trim)
    local any = E.playUnit(s, u, trim)
    local g = glue[u]
    if g then any = E.playUnit(s, g, trim0[g]) or any end
    return any
  end
  local function mark(set, u)
    set[u] = true
    if glue[u] then set[glue[u]] = true end
  end
  local function key(st)
    local ks = {}
    for _, u in ipairs(units) do
      if st.placed[u] then ks[#ks + 1] = (st.trims[u] and "t" or "p") .. tostring(u.st)
      elseif st.dropped[u] then ks[#ks + 1] = "d" .. tostring(u.st) end
    end
    table.sort(ks)
    return table.concat(ks, ",") .. "|" .. tostring(st.s.c.zone) .. "|" .. floor(st.s.c.L * 20)
  end
  local function score(st)
    local r = E.complete(st.s, st.placed, st.dropped, st.trims, glue)
    evals = evals + 1
    pause()
    return r
  end
  local function newSt(s)
    local placed, dropped, trims = {}, {}, {}
    for u in pairs(drop0) do dropped[u] = true end
    for u in pairs(trim0) do trims[u] = true end
    return { s = s, placed = placed, dropped = dropped, trims = trims, order = {} }
  end
  local function child(st, u, how)
    local s2 = E.copyS(st.s)
    local c = { s = s2, placed = {}, dropped = {}, trims = {}, order = {} }
    for k, v in pairs(st.placed) do c.placed[k] = v end
    for k, v in pairs(st.dropped) do c.dropped[k] = v end
    for k, v in pairs(st.trims) do c.trims[k] = v end
    for k, v in ipairs(st.order) do c.order[k] = v end
    if how == "drop" then
      mark(c.dropped, u)
    else
      if how == "trim" then c.trims[u] = true end
      if not playG(s2, u, c.trims[u]) then return nil end
      c.order[#c.order + 1] = u
      c.placed[u] = true
      if glue[u] then c.placed[glue[u]] = true; c.order[#c.order + 1] = glue[u] end
    end
    return c
  end
  -- (the glued unit is never placed on its own)
  local function placeable(st, u)
    local h = head[u.zone]
    return not st.placed[u] and not st.dropped[u] and glue[u] ~= false
      and (h == nil or h == u or st.placed[h] or st.dropped[h])
  end
  -- the plan in hand, and with the pins alone
  local rootSt = newSt(E.root())
  for _, u in ipairs(chain) do -- (new #182: the chain; a unit with nothing open at its level is kept in place unplayed)
    if not drop0[u] then
      local c = child(rootSt, u, "place")
      if c then rootSt = c else rootSt.placed[u] = true; rootSt.order[#rootSt.order + 1] = u end
    end
  end
  local plan = E.complete(E.root(), {}, {}, {})
  evals = evals + 1
  pause()
  local pinned
  if nextU then
    pinned = child(rootSt, nextU, "place")
    if not pinned then applied.next = "its stay is not open at your level" end
  end
  pinned = pinned or rootSt
  local res0 = score(pinned)
  local function result(st, r)
    r.drop, r.trim = {}, {}
    for u in pairs(st.dropped) do r.drop[u] = true end
    for u in pairs(st.trims) do r.trim[u] = true end
    local order = {}
    for _, u in ipairs(st.order) do order[#order + 1] = u end
    for _, u in ipairs(r.order) do if not st.placed[u] then order[#order + 1] = u end end
    -- (the glued unit right after its own)
    local out, seen = {}, {}
    for _, u in ipairs(order) do
      if not seen[u] then
        seen[u] = true
        out[#out + 1] = u
        local g = glue[u]
        if g and not seen[g] then seen[g] = true; out[#out + 1] = g end
      end
    end
    r.order = out
    return r
  end
  if req.noSearch then
    plan.drop, plan.trim = {}, {}
    return { plan = plan, best = result(pinned, res0), evals = evals, applied = applied, free = free }
  end
  local best, bestSt = res0, pinned
  local front = { pinned }
  local width = floor(tonumber(req.width) or K.repairWidth)
  local depth = #free + 1
  for _ = 1, depth do
    local kids = {}
    for _, st in ipairs(front) do
      local L = st.s.c.L
      local cand = {}
      local firstFree
      for _, u in ipairs(free) do
        if placeable(st, u) then
          if not protect[u] then firstFree = firstFree or u end
          cand[#cand + 1] = u
        end
      end
      -- pulls: the nearest later stays of your zone (or of the line's), open at your level
      local np = 0
      for _, u in ipairs(units) do
        if np >= K.repairPull then break end
        if not free[u] and placeable(st, u) and (u.zone == req.zone or u.zone == st.s.c.zone)
          and (u.lo or 1) <= L + 1 and L <= (u.hi or 60) + K.late then
          cand[#cand + 1] = u
          np = np + 1
        end
      end
      for _, u in ipairs(cand) do
        local c = child(st, u, "place")
        if c then kids[#kids + 1] = c end
        if free[u] and u.n >= 2 and not st.trims[u] and not protect[u] then
          local c2 = child(st, u, "trim")
          if c2 then kids[#kids + 1] = c2 end
        end
      end
      if firstFree then kids[#kids + 1] = child(st, firstFree, "drop") end
    end
    if #kids == 0 then break end
    local scored, seen = {}, {}
    for _, c in ipairs(kids) do
      local k = key(c)
      if not seen[k] then
        seen[k] = true
        c.r = score(c)
        scored[#scored + 1] = c
      end
    end
    sort(scored, function(a, b) return a.r.mean < b.r.mean end)
    front = {}
    for i = 1, min(width, #scored) do front[i] = scored[i] end
    if scored[1] and scored[1].r.mean < best.mean - 1e-6 then best, bestSt = scored[1].r, scored[1] end
  end
  plan.drop, plan.trim = {}, {}
  return { plan = plan, best = result(bestSt, best), evals = evals, applied = applied, free = free }
end

-- #121: the locals the zone swap's re-flow prices with (PS._)
PS._.legFor, PS._.legTables = legFor, legTables

return PS
