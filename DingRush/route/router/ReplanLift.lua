-- Replan, part (#170): far hand-ins priced, not counted. A complete off-plan quest of your log is lifted into the line at
-- any distance as an optional item the stage search prices (travel by its legs; XP as what handing it in now gains over the
-- plan's next pass, Model.QuestXP); its follow-ups ride along (Plan.K.liftDone, liftChain). #326: a far stay quest not yet taken is optional too (Plan.K.farOpt).
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Replan = DR.Replan
local floor, max, abs = math.floor, math.max, math.abs
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- #153: the earlier parts' locals (Replan._)
local K, L, V6, pause = Replan._.K, Replan._.L, Replan._.V6, Replan._.pause
local facts, status, detail, GUARD = Replan._.facts, Replan._.status, Replan._.detail, Replan._.GUARD
local nearestOf, questie = Replan._.nearestOf, Replan._.questie

local LIFT = { CHAIN_N = 4 } -- follow-ups of one lifted hand-in, at most
V6.LIFT = LIFT

-- a map and its parent are one place for a pass (a city's sub-maps, a zone's)
local parentOf = {}
local function parent(m)
  local p = parentOf[m]
  if p == nil then
    local ok, info = pcall(function() return C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(m) end)
    p = ok and type(info) == "table" and tonumber(info.parentMapID) or false
    parentOf[m] = p
  end
  return p or nil
end
local function samePlace(a, b) return a == b or parent(a) == b or parent(b) == a end
V6.SamePlace = samePlace -- (Nav:TaxiNote: a cave or sub-map of your zone is your zone)

-- The plan's next pass where p stands: the first stay after the current one on its map (or its parent's), its enter
-- level. -> level, stay index; nil: the plan does not pass there again
function V6.NextPass(plan, p)
  if not (type(plan) == "table" and type(plan.stays) == "table" and type(p) == "table" and p.map) then return nil end
  for i = (plan.cur or 1) + 1, #plan.stays do
    local s = plan.stays[i]
    if s.map and samePlace(s.map, p.map) then return tonumber(s.enter), i end
  end
  return nil
end

-- q's XP at level now and at the pass (Model.QuestXP on Questie's base, else the base the XP now implies). -> now, then
local function liftXP(c, level, lvPass)
  local M, f = DR.Model, c.f
  local QX = questie("QuestXP")
  local e = QX and type(QX.db) == "table" and QX.db[c.q]
  local base, ql = type(e) == "table" and tonumber(e[2]) or nil, type(e) == "table" and tonumber(e[1]) or nil
  ql = ql or ((f.ql or 0) > 0 and f.ql) or floor(level)
  local xp = tonumber(c.xp) or 0
  if not (M and M.QuestXP) then return xp, 0 end
  if not base then base = xp / M.Factor(ql, floor(level)) end
  local now = M.QuestXP(base, ql, floor(level))
  local later = lvPass and M.QuestXP(base, ql, floor(lvPass)) or 0
  return now, later
end

-- q has a time limit (QuestFlags.lua's, #328; else C_QuestLog.GetTimeAllowed: no log entry is selected)
local function timed(q)
  if Replan.Timed and Replan.Timed.Limit(q) then return true end
  local QL = C_QuestLog
  if not (QL and QL.GetTimeAllowed) then return false end
  local ok, total = pcall(QL.GetTimeAllowed, q)
  return ok and (tonumber(total) or 0) > 0
end

-- a quest whose prerequisites (preQuestSingle, preQuestGroup) or nextQuestInChain name q
local function after(f, q)
  if type(f) ~= "table" then return false end
  for _, p in pairs(f.pre1 or NO_LIST) do if type(p) == "number" and p == q then return true end end
  for _, p in pairs(f.preG or NO_LIST) do if type(p) == "number" and abs(p) == q then return true end end
  return false
end

-- Must the lifted hand-in be done in this line? A time limit, an item of the scope needs it, or the current stay
-- takes a quest that follows it. -> why, or nil
local function mustDo(c, items, stay)
  if timed(c.q) then return "it has a time limit" end
  for _, it in ipairs(items) do
    for _, p in ipairs(type(it.needs) == "table" and it.needs or NO_LIST) do
      if p == c.q then return "the line needs it" end
    end
  end
  local nxt = c.f and tonumber(c.f.nxt) or 0
  for _, x in ipairs(stay and stay.accepts or NO_LIST) do
    if x == nxt or after(facts(x), c.q) then return "the stay's next quest needs it" end
  end
  return nil
end

-- The quests of the index by the quest they follow (preQuestSingle, preQuestGroup): built once a build, on the first
-- chain. -> {[q] = {follow-up...}}
local function followers()
  local idx = L.index
  local rev = {}
  for k, fq in ipairs(idx and idx.list or NO_LIST) do
    local f = facts(fq)
    if f then
      for _, p in pairs(f.pre1 or NO_LIST) do
        if type(p) == "number" then rev[p] = rev[p] or {}; rev[p][#rev[p] + 1] = fq end
      end
      for _, p in pairs(f.preG or NO_LIST) do
        if type(p) == "number" then local a = abs(p); rev[a] = rev[a] or {}; rev[a][#rev[a] + 1] = fq end
      end
    end
    if k % 50 == 0 then pause() end
  end
  return rev
end
V6.Followers = followers

-- The follow-ups of lifted q whose giver stands in the line's area (h.near): optional chained items, as many as the
-- log takes (a.free less what the reserves and the chains before this one took: used) and at most LIFT.CHAIN_N
local function chain(v6b, a, items, c, h, rev, used)
  local Pl, n = v6b.Pl, 0
  local nxt = c.f and tonumber(c.f.nxt) or 0
  local cands = {}
  if nxt > 0 then cands[1] = nxt end
  for _, fq in ipairs(rev[c.q] or NO_LIST) do if fq ~= nxt then cands[#cands + 1] = fq end end
  for _, fq in ipairs(cands) do
    if n >= LIFT.CHAIN_N or #a.chosen + (h.nNew or 0) + used + n >= (a.free or 0) then break end
    local f = not a.inPlan[fq] and not DR.Nav.InLog(fq) and facts(fq)
    if f then
      Pl.rt.unheld = true
      local st, needs = status(fq, f, a.level)
      Pl.rt.unheld = nil
      local only = st == "later" and type(needs) == "table"
      for _, p in ipairs(only and needs.all or NO_LIST) do if p ~= c.q then only = false end end
      for _, p in ipairs(only and needs.any or NO_LIST) do if p ~= c.q and not DR.Nav.TurnedIn(p) then only = false end end
      local g, d = only and nearestOf(f.sb, a.here)
      if g and (h.near(g) or (DR.Nav.PointDistance(g, c.t) or 1e9) <= V6.FOLD_YD) then
        local cf = detail({ q = fq, f = f, g = g, d = d }, a.here, a.level)
        if cf.t and (cf.xp or 0) > 0 and GUARD.Gate(cf, a.level) then
          cf.needs = { all = { c.q }, any = {} }
          local n0 = #items
          h.addOpt(cf)
          h.optional(n0)
          for j = n0 + 1, #items do
            local it = items[j]
            if it.s then it.s.why = it.s.why or format("opens with %s's hand-in", tostring(c.f and c.f.name or c.q)) end
          end
          a.inPlan[fq] = true
          n = n + 1
        end
      end
    end
  end
  return n
end

-- #179: the walk there and back from where you stand is paid by what the hand-in gains over the plan's pass, at the
-- level's rate (Plan.K.liftWorth). A spur judged from the line's own steps lost H20-stonetalon: a far item of the line
-- puts a far hand-in at 0 s. #289 Plan.K.liftBid (on): the gain is priced at the bid for XP (Plan.XPSec), else the level's rate.
local function worth(K6, a, c, now, later, p)
  local walk = a.here and Replan._.travelSec(a.here, c.t) or 0
  local gain = max(0, now - later)
  local Pl = DR.Plan
  if K6.liftBid and Pl and Pl.XPSec then
    local bid, _, from = Pl.XPSec(a.level, p or false)
    if from ~= "grind" and bid then return gain * bid >= (K6.liftWorth or 0) * 2 * walk end
  end
  return gain >= (K6.liftWorth or 0) * 2 * walk * Replan._.levelLam(a.level)
end

-- Is the complete off-plan quest c worth its hand-in walk (the fold's test, foldDone)?
function V6.HandinPays(v6b, a, c)
  if mustDo(c, {}, v6b.stay) then return true end
  local now, later = liftXP(c, a.level, V6.NextPass(v6b.p, c.t))
  return worth(v6b.K, a, c, now, later, v6b.p)
end

-- V6.Stage's lift (held to a stay): the fold's candidates it left (todo) that are complete and off the plan become
-- optional hand-ins priced by their XP over the plan's next pass (Plan.K.liftDone), with their chains
-- (Plan.K.liftChain). -> the candidates left
function V6.Lift(v6b, a, v6s, items, todo, h)
  local K6 = v6b.K
  L.v6liftChain = nil
  if not K6.liftDone then return todo end
  local rest, rev = {}, nil
  for _, c in ipairs(todo) do
    local t = c.t
    if c.done and c.fromHold and t and t.map and t.x and t.y and not a.inPlan[c.q] then
      local must = mustDo(c, items, v6b.stay)
      local lvPass = V6.NextPass(v6b.p, t)
      local now, later = liftXP(c, a.level, lvPass)
      if not must and not worth(K6, a, c, now, later, v6b.p) then
        rest[#rest + 1] = c
      else
        local n0 = #items
        h.addOpt(c)
        if not must then h.optional(n0) end
        local why = must and format("off the plan, done now: %s", must)
          or lvPass and format("off the plan: %d XP now, %d at level %d when the plan is back there", floor(now + 0.5),
            floor(later + 0.5), floor(lvPass))
          or format("off the plan: %d XP; the plan does not pass there again", floor(now + 0.5))
        for k = n0 + 1, #items do
          local it = items[k]
          if it.rank == 3 and it.q == c.q then
            it.x = must and now or max(0, now - later)
            it.lift = true
            if it.s then it.s.why, it.s.lift = why, true end
          end
        end
        a.inPlan[c.q] = true
        v6s.fold = v6s.fold or {}
        v6s.fold[#v6s.fold + 1] = c.q
        v6s.lift = (v6s.lift or 0) + 1
        if K6.liftChain then
          rev = rev or followers()
          v6s.liftChain = (v6s.liftChain or 0) + chain(v6b, a, items, c, h, rev, v6s.liftChain or 0)
        end
        pause()
      end
    else
      rest[#rest + 1] = c
    end
  end
  L.v6liftChain = v6s.liftChain -- (the follow-ups this plan folded in, for /dr plan and the tests)
  return rest
end

-- #326: a quest of the stay not yet taken (its accept in the line) whose places, with those of the line's quests that
-- need it, all stand over Plan.K.farYd from you and from every other placed step of the line is optional: the stage
-- search takes the trip only when its XP pays the walk there and the way on. Never the whole line. -> {q...} or nil
function V6.FarOpt(v6b, a, items)
  local K6 = v6b.K
  if not (K6.farOpt and a.here) then return nil end
  local yd, PD = tonumber(K6.farYd) or 900, DR.Nav.PointDistance
  local byQ, fresh, dep = {}, {}, {}
  for _, it in ipairs(items) do
    if it.q and not (it.opt or it.later or it.hold or it.run or it.miss) then
      local r = byQ[it.q]
      if not r then r = {}; byQ[it.q] = r end
      r[#r + 1] = it
      if it.rank == 1 then fresh[it.q] = true end
      for _, p in ipairs(type(it.needs) == "table" and it.needs or NO_LIST) do
        dep[p] = dep[p] or {}
        dep[p][it.q] = true
      end
    end
  end
  local out
  for q in pairs(fresh) do
    local fam, todo = { [q] = true }, { q }
    while #todo > 0 do
      local p = table.remove(todo)
      for x in pairs(dep[p] or NO_LIST) do
        if not fam[x] and fresh[x] then fam[x] = true; todo[#todo + 1] = x end
      end
    end
    local pts, far = {}, true
    for x in pairs(fam) do
      for _, it in ipairs(byQ[x]) do
        local d = it.pos and PD(a.here, it.pos)
        if not (d and d > yd) then far = false break end
        pts[#pts + 1] = it.pos
      end
      if not far then break end
    end
    local rest = 0
    for x, list in pairs(far and byQ or NO_LIST) do
      if not fam[x] then
        for _, it in ipairs(list) do
          for _, p in ipairs(it.pos and pts or NO_LIST) do
            local d = PD(it.pos, p)
            if not (d and d > yd) then far = false break end
          end
          if it.pos then rest = rest + 1 end
          if not far then break end
        end
      end
      if not far then break end
    end
    if far and rest > 0 then
      out = out or {}
      for x in pairs(fam) do out[x] = true end
    end
  end
  if not out then return nil end
  local list = {}
  for x in pairs(out) do
    for _, it in ipairs(byQ[x]) do
      it.opt, it.far = true, true
      if it.s then it.s.why = it.s.why or "far from the rest of the line: in it when its XP pays the trip" end
    end
    list[#list + 1] = x
  end
  table.sort(list)
  return list
end
