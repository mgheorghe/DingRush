-- Replan, part (#1391): a grind on the mobs of a quest in your log is that quest's step. After the stage search has its
-- line (V6.Order) or a grind is the whole route (v6Route), the quest's Kill step goes in front of the grind (the same
-- kills), its hand-in on the way after it; and a hand-in or accept of the line at hand goes before a grind that leads.
local _, DR = ...
local NO_LIST = {}
local Replan = DR.Replan
local floor, max, ceil, huge = math.floor, math.max, math.ceil, math.huge
local format, type, ipairs, pairs, tonumber = string.format, type, ipairs, pairs, tonumber
local tinsert, tremove = table.insert, table.remove
local L, V6, COST, HUNT = Replan._.L, Replan._.V6, Replan._.COST, Replan._.HUNT
local facts, detail, logQuests, GUARD = Replan._.facts, Replan._.detail, Replan._.logQuests, Replan._.GUARD

-- the mob of a grind item the line plays for XP (an until item, a catch-up), else nil
local function grindMob(it)
  local s = it.s
  if not ((it.untilX or it.catch) and type(s) == "table" and s.type == "GRIND" and it.pos) then return nil end
  return type(s.mobs) == "table" and tonumber(s.mobs[1]) or nil
end
local function onMob(it, npc)
  return it.rank == 2 and it.q and type(it.s) == "table" and it.s.type == "COMPLETE" and type(it.byMob) == "table"
    and it.byMob[npc] or nil
end
local function travel(a, b) return a and b and COST.Travel(a, b) or 0 end

-- What a quest the line leaves out still costs once the grind makes its kills on npc: its other work and the walks
-- (its: its items; the hand-in put in after place k where it is cheapest) -> seconds, the hand-in's place in out
local function extraCost(out, k, its, npc)
  local sec, at = 0, #out + 1
  local grind, tin = out[k], nil
  for _, it in ipairs(its) do
    local mine = onMob(it, npc)
    sec = sec + max(0, (it.w or 0) + (it.pen or 0) - (mine and mine.sec or 0))
    if it.rank == 3 then tin = it end
    if mine and it.pos then sec = sec + travel(grind.pos, it.pos) end
  end
  if tin and tin.pos then
    local best, prev = huge, grind.pos
    for j = k + 1, #out + 1 do
      local nx = out[j] and out[j].pos
      if nx or j > #out then
        local d = travel(prev, tin.pos) + (nx and travel(tin.pos, nx) - travel(prev, nx) or 0)
        if d < best then best, at = d, j end
        prev = nx or prev
      end
    end
    sec = sec + max(0, best)
  end
  return sec, at
end

-- its: a left-out quest's items, put in the line around the grind at k (its kill step at the grind's camp when npc is
-- its only mob) -> the grind's new place, or nil when the quest does not pay what it still costs
local function putIn(out, k, its, npc, lam)
  local grind, xp, mine = out[k], 0, false
  for _, it in ipairs(its) do
    if it.rank == 3 then xp = xp + (it.x or 0) end
    local e = onMob(it, npc)
    if e then
      mine = true
      local s, n = it.s, 0
      for _ in pairs(it.byMob) do n = n + 1 end
      if n == 1 or not it.pos then
        local g = grind.s
        s.map, s.x, s.y, s.radius = g.map, g.x, g.y, s.radius or g.radius
        s.unplaced, s.zoneMap, s.huntAt, s.caveKey = nil, nil, nil, nil
        it.pos, it.unplaced, it.unreachable = s, nil, nil
        it.pen = it.rpen or 0
      end
    end
    if it.unplaced or it.unreachable or (it.rank == 3 and not it.pos) then return nil end
  end
  if not mine then return nil end
  local sec, at = extraCost(out, k, its, npc)
  if sec * lam > xp then return nil end
  for _, it in ipairs(its) do if it.rank == 3 then tinsert(out, at, it) end end
  for _, it in ipairs(its) do
    if it.rank == 2 then tinsert(out, k, it); k = k + 1 end
    it.opt = nil
  end
  return k
end

-- The kills the grind at k still asks for after the line before it, named on the quest's step -> their XP
local function nameRest(out, k, comp, level)
  local xp = 0
  for j = 1, k - 1 do xp = xp + (out[j].untilX and max(0, out[j].untilX - xp) or out[j].x or 0) end
  local it = out[k]
  local left = it.untilX and max(0, it.untilX - xp) or it.x or 0
  local lo, hi, elite = V6.MobInfo(tonumber(it.s.mobs[1]))
  local x1 = lo and DR.Model and DR.Model.MobXP(level, (lo + hi) / 2, elite)
  if comp and left > 0 and x1 and x1 > 0 then
    comp.s.more = format("then ~%d more here for XP", ceil(left / x1))
  end
  return left
end

-- #1391: hand-ins ready in the log and open accepts of the line at hand (the "Here first" range of a hand-in) before a
-- grind that leads the line, nearest first -> how many
local function atHand(out, from, level)
  local N = DR.Nav
  local yd, near = N.FocusK and N.FocusK.NEAR_TURNIN_YD or 120, {}
  for k = 2, #out do
    local it = out[k]
    local s, q = it.s, it.q
    local d = q and it.pos and type(s) == "table" and not it.move and not (it.req and level < it.req)
      and N.PointDistance(from, it.pos)
    if d and d <= yd then
      local ok = s.type == "TURNIN" and N.InLog(q) and N.ObjectivesDone(q)
      if s.type == "ACCEPT" and not N.InLog(q) then
        ok = true
        for _, p in ipairs(it.needs or NO_LIST) do ok = ok and N.TurnedIn(p) end
      end
      if ok then near[#near + 1] = { k = k, d = d, it = it } end
    end
  end
  for j = #near, 1, -1 do tremove(out, near[j].k) end
  table.sort(near, function(a, b) if a.d ~= b.d then return a.d < b.d end return a.k < b.k end)
  for j, e in ipairs(near) do tinsert(out, j, e.it) end
  return #near
end

-- The search's line seq (items: all it was offered) with each grind on a log quest's mobs behind that quest's own step.
-- A quest it left out goes in when its reward pays what the grind does not already do (v6s.lam, XP a second). -> the line
function V6.GrindQuests(seq, items, v6s, ctx)
  local N, level = DR.Nav, ctx.level
  local out, inLine, any = {}, {}, false
  for k, it in ipairs(seq) do
    out[k] = it
    if it.q then inLine[it.q] = true end
    any = any or grindMob(it) ~= nil
  end
  if not any then return seq end
  if ctx.from and grindMob(out[1]) then atHand(out, ctx.from, level) end
  local lam = tonumber(v6s.lam) or 0
  local k = 1
  while k <= #out do
    local g = out[k]
    local npc = grindMob(g)
    if npc then
      local comp
      for j = k + 1, #out do -- (the line's own: the same kills, named by the quest)
        local it = out[j]
        if onMob(it, npc) and it.pos and it.pos.map == g.pos.map and N.InLog(it.q) and not (it.req and level < it.req) then
          tremove(out, j)
          tinsert(out, k, it)
          comp, k = comp or it, k + 1
        end
      end
      local byQ, order = {}, {}
      for _, it in ipairs(items) do -- (a log quest the search was offered and dropped)
        local q = it.q
        if q and not inLine[q] and N.InLog(q) and (it.rank == 2 or it.rank == 3) then
          if not byQ[q] then byQ[q] = {}; order[#order + 1] = q end
          byQ[q][#byQ[q] + 1] = it
        end
      end
      for _, c in ipairs(v6s.hereLeft or NO_LIST) do -- (a log quest of this zone the plan does not hold)
        local mobs = not c.done and not inLine[c.q] and not byQ[c.q] and HUNT.ByMob(c.hunt, c.huntShare or 1)
        if mobs and mobs[npc] and not (c.gate and level < c.gate) then
          local its = {}
          Replan._.questItems(c, level, its)
          byQ[c.q], order[#order + 1] = its, c.q
        end
      end
      for _, q in ipairs(order) do
        local n = putIn(out, k, byQ[q], npc, lam)
        if n then
          comp, k, inLine[q] = comp or out[k], n, true
          V6.OnRoute(q, byQ[q], v6s)
        end
      end
      if comp and nameRest(out, k, comp, level) <= 0 then tremove(out, k); k = k - 1 end -- (the quest's kills make it all)
    end
    k = k + 1
  end
  return out
end

-- quest q joined the plan after the search: the plan's books say so (the drop advice and the ledger read them)
function V6.OnRoute(q, its, v6s)
  local xp, sec, name = 0, 0, nil
  for _, it in ipairs(its) do
    if it.rank == 3 then xp = xp + (it.x or 0) end
    sec, name = sec + (it.w or 0), name or it.s.name
  end
  if v6s.quests then v6s.quests[q] = v6s.quests[q] or { name = name, xp = xp > 0 and floor(xp + 0.5) or nil } end
  if v6s.inPlan then v6s.inPlan[q] = true end
  if L.later then L.later[q] = nil end
  v6s.grindQ = v6s.grindQ or {}
  v6s.grindQ[q] = { line = true, sec = sec, xp = xp }
end

-- A route that is one grind (the stay's, the fallback's): the log quests on its mob, as the line above. -> the route
function V6.GrindRoute(route, here, level)
  local N, step = DR.Nav, route.steps[1]
  local npc = type(step.mobs) == "table" and tonumber(step.mobs[1])
  local nv, W = DR.Router._.nav(), DR.Waste
  if not (npc and W and W.QuestNpcs) then return route end
  local it = { s = step, pos = step, rank = 2, untilX = step.xp, x = step.xp, w = step.minutes * 60 }
  local v6s = { lam = step.xp / max(1, it.w), hereLeft = {}, quests = route.quests }
  for _, q in ipairs(logQuests()) do
    local on = false
    if not N.ObjectivesDone(q) and not (nv and type(nv.defer) == "table" and nv.defer[q])
      and not (DR.AdviceBlocked and DR.AdviceBlocked("step:q:" .. tostring(q))) then
      for _, m in ipairs(W.QuestNpcs(q) or NO_LIST) do on = on or m == npc end
    end
    local f = on and facts(q)
    if f then
      local c = { q = q, f = f, inLog = true, done = false }
      detail(c, here, level)
      if c.spot and c.spot.map == step.map and GUARD.Gate(c, level) then v6s.hereLeft[#v6s.hereLeft + 1] = c end
    end
  end
  if #v6s.hereLeft == 0 then return route end
  local steps = {}
  for k, x in ipairs(V6.GrindQuests({ it }, NO_LIST, v6s, { level = level })) do steps[k] = x.s end
  route.steps = steps
  return route
end
