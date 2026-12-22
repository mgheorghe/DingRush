-- PlanSearch, part 2/4 (#479 split): the search's driver (beam, LNS, the rest calibration, the portfolio) and the LNS.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local PS = DR.PlanSearch
local floor, max, min = math.floor, math.max, math.min
local ipairs, pairs, sort = ipairs, pairs, table.sort
-- the earlier part's locals (PS._)
local XP, newState, score, index, beam, sub, prep = PS._.XP, PS._.newState, PS._.score, PS._.index, PS._.beam,
  PS._.sub, PS._.prep
local play, priceOpt, stream = PS.Play, PS.PriceOpt, PS.Stream
local function pause(P) if P.pause then P.pause() end end

-- #479: each level's rate from a plan's own score seconds a level (rest(L) as that plan's)
local function rateOf(P, acts)
  local st, pts, rate = newState(P), { { 1, 0 } }, {}
  for _, a in ipairs(acts) do
    if not a.tail and play(P, st, a) then pts[#pts + 1] = { st.L, score(P, st) } end
  end
  local function at(L)
    for j = 2, #pts do
      local a, b = pts[j - 1], pts[j]
      if L <= b[1] and b[1] > a[1] then return a[2] + (b[2] - a[2]) * max(0, L - a[1]) / (b[1] - a[1]) end
    end
  end
  for l = 1, 59 do
    local s0, s1 = at(l), at(l + 1)
    rate[l] = (s0 and s1 and s1 > s0) and XP[l] / (s1 - s0) or P.rate[l]
  end
  return rate
end

-- #479, the portfolio: the plan's first K.portfolio dungeons, each banned in a beam K.portfolioWidth as wide (rest
-- at the reference rates unless K.portfolioPlanRate, no LNS); a result that beats the plan replayed with every option in is kept and polished
-- (LNS), and then the new plan's first dungeons not banned yet get their turn (one more round).
local function firsts(P, best, done)
  local ids, seen, n = {}, {}, 0
  for _, a in ipairs(best.acts) do
    local o = a.k == "opt" and P.opts[a.o]
    if o and o.dungeon and n < PS.K.portfolio and not seen[a.o] then
      n, seen[a.o] = n + 1, true
      if not done[a.o] then ids[#ids + 1] = a.o end
    end
  end
  return ids
end

-- #479: the banned results to polish: the best portfolioTop by raw score (0: all)
local function chosen(rs)
  local idx, out = {}, {}
  for j, r in ipairs(rs) do if r then idx[#idx + 1] = j end end
  sort(idx, function(a, b) if rs[a].f ~= rs[b].f then return rs[a].f < rs[b].f end return a < b end)
  for n, j in ipairs(idx) do if PS.K.portfolioTop <= 0 or n <= PS.K.portfolioTop then out[j] = true end end
  return out
end
PS.PortfolioChosen = chosen

-- #813: a banned beam; K.portfolioOwn: rest(L) from the options not banned (as the search without them prices it)
local function portBeam(P)
  local K = PS.K
  if not K.portfolioOwn then return beam(P) end
  local r0, q0 = P.rate, K.rateQ
  K.rateQ = K.portfolioQ > 0 and K.portfolioQ or q0
  P.rate = PS.Rates(P)
  K.rateQ = q0
  local b = beam(P)
  P.rate = r0
  return b
end

local function portfolio(P, best, info, rate0)
  local K = PS.K
  local w, done, got, ban, raw, keep = K.width, {}, { floor(best.f) }, {}, {}, {}
  if #firsts(P, best, done) == 0 then return best end -- a plan without dungeons: nothing to ban, no cost
  P.rate = K.portfolioPlanRate and rateOf(P, best.acts) or rate0
  if K.portfolioQ > 0 then -- #813: the banned beams price rest(L) at the portfolioQ quantile
    local q0 = K.rateQ
    K.rateQ = K.portfolioQ
    P.rate = PS.Rates(P)
    K.rateQ = q0
  end
  local from = best
  for round = 1, 2 do
    local ids, won, rs, lns = firsts(P, from, done), false, {}, {}
    K.width = max(1, floor(w * K.portfolioWidth + 0.5))
    for _, i in ipairs(ids) do
      done[i], P.opts[i].ban = true, true
      for _, k in ipairs(keep) do P.opts[k].ban = true end -- K.portfolioKeep: the earlier winning bans stay
      local b2 = portBeam(P)
      P.opts[i].ban = nil
      for _, k in ipairs(keep) do P.opts[k].ban = nil end
      rs[#rs + 1], ban[#ban + 1] = b2 and PS.Replay(P, b2.acts) or false, P.opts[i].id or i
      raw[#raw + 1] = rs[#rs] and floor(rs[#rs].f) or false
    end
    K.width = w
    local it = K.lnsIter
    K.lnsIter = floor(it * K.portfolioLns + 0.5) -- the chosen banned results a short LNS before the comparison
    if K.lnsIter > 0 then
      for j in pairs(chosen(rs)) do rs[j], lns[j] = PS.LNS(P, rs[j], {}), K.portfolioLns >= 1 end
    end
    K.lnsIter = it
    for j, r in ipairs(rs) do
      got[#got + 1] = r and floor(r.f) or false
      if r and r.f < best.f - 1e-6 then best, won = r, j end
    end
    if not won and K.portfolioNear and round == 1 then -- #813: round 2 from the best banned plan, its ban kept
      for j, r in ipairs(rs) do if r and (not won or r.f < rs[won].f) then won = j end end
      if won then from, keep[#keep + 1] = rs[won], ids[won] end
      won = false
    else
      if not won then break end
      from = best
    end
    if K.portfolioKeep then keep[#keep + 1] = ids[won] end -- (won false: no-op)
    if won and K.lnsIter > 0 and not lns[won] then best = PS.LNS(P, best, {}); from = best end -- (a whole LNS had)
  end
  info.portfolio, info.portfolioBan, info.portfolioRaw = got, ban, raw
  return best
end

-- PS.Search(P) -> best state (its acts and steps), info {rounds, kept, evaluated, lns = {tries, better}}
function PS.Search(P)
  local K = PS.K
  prep(P)
  local best, info = beam(P)
  if best and K.lnsIter > 0 then best = PS.LNS(P, best, info) end
  local rate0 = P.rate
  for _ = 1, best and K.restCal or 0 do -- #479: again with rest priced by the plan in hand; the better score kept
    P.rate = rateOf(P, best.acts)
    local b2, i2 = beam(P)
    if b2 and K.lnsIter > 0 then b2 = PS.LNS(P, b2, i2) end
    if b2 and b2.f < best.f then best = b2 end
  end
  for _, q in ipairs({ K.restQ, K.restQ2 }) do -- #479: rest(L) at another quantile, searched, polished, better kept
    if best and q > 0 then
      local q0 = K.rateQ
      K.rateQ = q
      P.rate = PS.Rates(P)
      K.rateQ = q0
      local b2, i2 = beam(P)
      P.rate = rate0
      if b2 and K.lnsIter > 0 then b2 = PS.LNS(P, PS.Replay(P, b2.acts), i2) end
      b2 = b2 and PS.Replay(P, b2.acts)
      info.restQ = info.restQ or {}
      info.restQ[#info.restQ + 1] = b2 and floor(b2.f) or false
      if b2 and b2.f < best.f - 1e-6 then best = b2 end
    end
  end
  if best and K.portfolio > 0 then best = portfolio(P, best, info, rate0) end
  P.rate = rate0
  return best, info
end

-- The state after the first i actions of a plan (a prefix, replayed).
local function prefix(P, acts, i)
  local st = newState(P)
  for j = 1, i do if not acts[j].tail then play(P, st, acts[j]) end end
  return st
end

-- Large neighbourhood search: remove lnsMin..lnsMax consecutive stages and re-insert by regret (the candidate that
-- loses most by missing its best position in the gap goes first) from the removed ones and the options open over the
-- gap's levels, while an insertion lowers the score; keep the result when it beats the plan in hand.
function PS.LNS(P, best, info)
  local K = PS.K
  local rnd = stream(K.seed + 7)
  local by = index(P)
  local acts = {}
  for _, a in ipairs(best.acts) do if not a.tail then acts[#acts + 1] = a end end
  local cur = PS.Replay(P, acts)
  local tries, better = 0, 0
  for _ = 1, K.lnsIter do
    if #acts < 3 then break end
    tries = tries + 1
    local k = K.lnsMin + floor(rnd() * (K.lnsMax - K.lnsMin + 1))
    k = min(k, #acts - 1)
    local i = 1 + floor(rnd() * (#acts - k + 1))
    local pre = sub(acts, 1, i - 1)
    local removed = sub(acts, i, i + k - 1)
    local post = sub(acts, i + k, #acts)
    local st0 = prefix(P, pre, #pre)
    -- candidates: the removed options and the options open over the gap's levels not in pre or post
    local inPlan = {}
    for _, a in ipairs(pre) do if a.k == "opt" then inPlan[a.o] = true end end
    for _, a in ipairs(post) do if a.k == "opt" then inPlan[a.o] = true end end
    local partsUsed = {}
    for o in pairs(inPlan) do for _, p in ipairs(P.opts[o].parts or NO_LIST) do partsUsed[p] = true end end
    local cands, cset = {}, {}
    for _, a in ipairs(removed) do if a.k == "opt" and not cset[a.o] then cset[a.o] = true; cands[#cands + 1] = a.o end end
    local Lgap = max(1, min(60, floor(st0.L)))
    local pool = {}
    for l = Lgap, min(60, Lgap + 2) do
      for _, o in ipairs(by[l]) do
        if not cset[o] and not inPlan[o] then
          local clash = false
          for _, p in ipairs(P.opts[o].parts or NO_LIST) do if partsUsed[p] then clash = true break end end
          if not clash then
            local w, kl, fx, X = priceOpt(P, P.opts[o], st0.L)
            pool[#pool + 1] = { o = o, r = X / max(1, w + kl + fx) }
            cset[o] = true
          end
        end
      end
    end
    sort(pool, function(a, b) if a.r ~= b.r then return a.r > b.r end return a.o < b.o end)
    for j = 1, #pool do
      if #cands >= K.lnsCand then break end
      cands[#cands + 1] = pool[j].o
    end
    -- regret insertion into the gap
    local gap = {}
    local function total(g)
      local all = {}
      for _, a in ipairs(g) do all[#all + 1] = a end
      for _, a in ipairs(post) do all[#all + 1] = a end
      return PS.Replay(P, all, st0).f
    end
    local base = total(gap)
    local left = {}
    for _, o in ipairs(cands) do left[#left + 1] = o end
    while #left > 0 and #gap < k + 2 do
      local pick, pickPos, pickF, pickReg
      for ci, o in ipairs(left) do
        local b1, b2, pos
        for p = 1, #gap + 1 do
          local g = {}
          for j = 1, p - 1 do g[#g + 1] = gap[j] end
          g[#g + 1] = { k = "opt", o = o }
          for j = p, #gap do g[#g + 1] = gap[j] end
          local f = total(g)
          if not b1 or f < b1 then b2, b1, pos = b1, f, p elseif not b2 or f < b2 then b2 = f end
        end
        local reg = (b2 or b1) - b1
        if b1 < base - 1e-6 and (not pick or reg > pickReg + 1e-9 or (math.abs(reg - pickReg) <= 1e-9 and b1 < pickF)) then
          pick, pickPos, pickF, pickReg = ci, pos, b1, reg
        end
      end
      pause(P)
      if not pick then break end
      local o = table.remove(left, pick)
      table.insert(gap, pickPos, { k = "opt", o = o })
      base = pickF
    end
    if base < cur.f - 1e-6 then
      local all = {}
      for _, a in ipairs(pre) do all[#all + 1] = a end
      for _, a in ipairs(gap) do all[#all + 1] = a end
      for _, a in ipairs(post) do all[#all + 1] = a end
      local st = PS.Replay(P, all)
      if st.f < cur.f - 1e-6 then
        cur = st
        acts = {}
        for _, a in ipairs(st.acts) do if not a.tail then acts[#acts + 1] = a end end
        better = better + 1
      end
    end
  end
  info.lns = { tries = tries, better = better, from = best.f, to = cur.f }
  return cur
end
