-- Plan, a crafting goal on its target (#482): the points each stage makes (pace by, eventually, curve), each rank an
-- errand of the plan's stop (Plan.CurveTrain), the crafting and mats time (Value.Replace) and the advisor's path.
-- CraftCurve is pure; CraftPlan is the record's view, memoised; the Plan page reads CraftGoals.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
DR = DR or {}
local Plan = DR.Plan or {}
DR.Plan = Plan

local floor, min, max, ceil = math.floor, math.min, math.max, math.ceil
local format, tostring, tonumber, type, ipairs, pairs, pcall = string.format, tostring, tonumber, type, ipairs, pairs, pcall

-- The skill a goal wants at level L, from skill s0 at level L0. -> number
function Plan.CraftWant(pace, target, by, s0, L0, L)
  if pace == "curve" then return min(target, max(s0, DR.Value.Curve(L))) end
  by = pace == "by" and (tonumber(by) or 60) or 60
  if L >= by or by <= L0 then return target end
  return s0 + (target - s0) * max(0, L - L0) / (by - L0)
end

-- A point's seconds at skill s and level L, and its mats share (Value.Replace less the craft and its trips). -> sec, mats
local function pointSec(prof, s, L, ctx)
  local V = DR.Value
  local P = V.POINT
  local m = V.Mats(prof, s, ctx)
  local sec = V.Replace(prof, s, L, ctx, m) or 0
  local craft = P.T_CRAFT + (P.SECONDARY[prof] and P.T_OVER_SECONDARY or P.T_OVER)
  return sec, max(0, sec - craft)
end

-- stages as GatherCurve's; goal = {pace, target, by}; skill, cap: the start; o.stops, o.trainerAt as GatherCurve's; o.ctx Value.Replace's.
-- -> {prof, target, pace, by, rows = {{k, id, at, to, skillIn, capIn, points, sec, mats, skillOut}}, errands, sec,
--    craft, mats, errand, skill, cap, short (points short of the target at 60), done (the level it is reached)}
function Plan.CraftCurve(stages, prof, goal, skill, cap, o)
  local V = DR.Value
  local P = V and V.POINT
  o, goal = o or {}, goal or {}
  local target = min(P and P.MAX or 300, tonumber(goal.target) or 300)
  local out = { prof = prof, target = target, pace = goal.pace, by = goal.by, rows = {}, errands = {}, sec = 0,
    craft = 0, mats = 0, errand = 0, short = 0 }
  skill, cap = max(1, tonumber(skill) or 1), tonumber(cap) or 75
  out.skill, out.cap = skill, cap
  if not (P and P.MATS[prof] and type(stages) == "table" and stages[1]) then return out end
  local s0, L0 = skill, tonumber(stages[1].at) or 1
  local due
  local ctx = o.ctx or {}
  for k, st in ipairs(stages) do
    local at = tonumber(st.at) or 1
    local to = max(at, tonumber(st.to) or at)
    if o.stops then
      for _, s in ipairs(type(st.stops) == "table" and st.stops or NO_LIST) do
        cap, due = Plan.CurveTrain(out, prof, skill, cap, due, tonumber(s.at) or at, s, k, o.trainerAt, target)
      end
    else
      cap, due = Plan.CurveTrain(out, prof, skill, cap, due, at, nil, k, o.trainerAt, target)
    end
    local row = { k = k, id = st.id, at = at, to = to, skillIn = skill, capIn = cap, points = 0, sec = 0, mats = 0 }
    local want = min(cap, floor(Plan.CraftWant(goal.pace, target, goal.by, s0, L0, to) + 1e-9))
    while skill < want do
      local sec, mats = pointSec(prof, skill, at, ctx)
      row.points, row.sec, row.mats, skill = row.points + 1, row.sec + sec, row.mats + mats, skill + 1
    end
    if skill >= target and not out.done then out.done = to end
    row.skillOut = skill
    out.craft, out.mats = out.craft + row.sec - row.mats, out.mats + row.mats
    out.rows[#out.rows + 1] = row
  end
  out.sec = out.craft + out.mats + out.errand
  out.skill, out.cap, out.short = skill, cap, max(0, target - skill)
  return out
end

-- The goal of a crafting profession, or nil: its objective with pace "by", "eventually" or "curve", below its target.
function Plan.CraftGoal(prof)
  local P = DR.Value and DR.Value.POINT
  local K = Plan.K
  if not (P and P.MATS[prof]) or (type(K) == "table" and K.craftCurve == false) then return nil end
  local o = DR.Objective and DR.Objective("prof", prof)
  if type(o) ~= "table" or o.avoid then return nil end
  if not (o.pace == "by" or o.pace == "eventually" or o.pace == "curve") then return nil end
  return { pace = o.pace, target = tonumber(o.target) or P.MAX, by = tonumber(o.by) }
end

-- The crafting professions with a goal, in a fixed order.
function Plan.CraftProfs()
  local out = {}
  for prof in pairs(DR.Value and DR.Value.POINT.MATS or NO_LIST) do
    if Plan.CraftGoal(prof) then out[#out + 1] = prof end
  end
  table.sort(out)
  return out
end

-- The curve of prof's goal on the plan from where you are (memoised on the plan, your level and skill, the goal and the
-- advisor's scan), or nil. Not learned yet: from 1 of 75.
local memo = {}
function Plan.CraftPlan(p, prof)
  local goal = type(p) == "table" and Plan.CraftGoal(prof)
  if not goal then return nil end
  local skill, cap = Plan.SkillOf(prof)
  if skill and skill >= goal.target then return nil end
  skill, cap = skill or 1, cap or 75
  local lv = Plan.LevelNow and Plan.LevelNow() or 1
  local seq = type(p.atlas) == "table" and p.atlas.seq or false
  local L, C = DR.Live, DR.Craft
  local adv = C and type(C.cache) == "table" and C.cache[prof]
  local key = table.concat({ tostring(p.made), tostring(p.cur), tostring(seq), floor(lv * 10), skill, cap, goal.pace,
    goal.target, tostring(goal.by), tostring(type(p.eta) == "table" and p.eta.pace), tostring(L and L.services),
    tostring(type(adv) == "table" and adv.adv) }, "|")
  local m = memo[prof]
  if m and m.p == p and m.key == key then return m.v end
  local stages, stops = Plan.GatherStages(p, lv)
  local v = Plan.CraftCurve(stages, prof, goal, skill, cap, { stops = stops, trainerAt = Plan.GatherTrainerAt })
  v.level = lv
  memo[prof] = { p = p, key = key, v = v }
  return v
end

-- The advisor's skill-up path (Craft.cache[prof].adv.segments, prof/Score.lua's plan): {{name, from, to, crafts, learn,
-- mats = {{name, n, from}}}}; from: "bags" when you hold them, else the price's source ("vendor", "AH").
function Plan.CraftPath(prof)
  local C = DR.Craft
  local c = C and type(C.cache) == "table" and C.cache[prof]
  local segs = type(c) == "table" and type(c.adv) == "table" and c.adv.segments
  local out = {}
  if type(segs) ~= "table" then return out end
  local U = type(C._) == "table" and C._ or {}
  local prices = {}
  local function nameOf(id)
    local ok, n = pcall(function() return U.itemName and U.itemName(id) end)
    return ok and type(n) == "string" and n or nil
  end
  for _, sg in ipairs(segs) do
    local r = type(sg) == "table" and sg.c
    if type(r) == "table" then
      local n = max(1, ceil(tonumber(sg.expected) or 1))
      local row = { name = r.name or nameOf(r.product) or "?", from = sg.from, to = sg.to,
        crafts = n, learn = (not r.learned and type(r.entry) == "table" and r.entry.source) or nil, mats = {} }
      for item, per in pairs(type(r.reagents) == "table" and r.reagents or NO_LIST) do
        local need = per * n
        local okH, held = pcall(function() return U.count and U.count(item, true) or 0 end)
        local okU, u = pcall(function() return U.unitPrices and U.unitPrices(prices, item) end)
        local src = okH and (tonumber(held) or 0) >= need and "bags" or (okU and type(u) == "table" and u.from) or nil
        row.mats[#row.mats + 1] = { item = item, name = nameOf(item) or ("item " .. tostring(item)),
          n = need, from = src }
      end
      table.sort(row.mats, function(a, b) return a.name < b.name end)
      out[#out + 1] = row
    end
  end
  return out
end

---------------------------------------------------------------------------------------------------- words
local function hrs(sec)
  local h = (tonumber(sec) or 0) / 3600
  if h < 1 then return format("~%d min", floor(h * 60 + 0.5)) end
  return format("~%.1f h", floor(h * 10 + 0.5) / 10)
end

-- "Blacksmithing to 225 by 50" | "... eventually" | "... on the curve"
local function goalHead(prof, c)
  local when = c.pace == "by" and format("by %d", tonumber(c.by) or 60) or (c.pace == "curve" and "on the curve" or "eventually")
  return format("%s to %d %s", prof, c.target, when)
end

-- A path step in words: "75-90: Rough Sharpening Stone x15 (Rough Stone x15 from the bags)".
function Plan.CraftStepText(s)
  local mats = {}
  for _, m in ipairs(s.mats or NO_LIST) do
    mats[#mats + 1] = format("%s x%d%s", m.name, m.n, m.from and (" from the " .. m.from) or "")
  end
  return format("%d-%d: %s x%d%s%s", s.from or 0, s.to or 0, s.name, s.crafts, s.learn and (" (learn: " .. s.learn .. ")") or "",
    #mats > 0 and (" (" .. table.concat(mats, ", ") .. ")") or "")
end

-- The Plan page's goal lines for the crafting professions: {text, tip, prof} each.
-- "Blacksmithing to 225 by 50: ~3.1 h; 118 now; Expert (125) at the stop at Ironforge, level 24"
function Plan.CraftGoals(p)
  local out = {}
  for _, prof in ipairs(Plan.CraftProfs()) do
    local c = Plan.CraftPlan(p, prof)
    if c then
      local sk = Plan.SkillOf(prof)
      local parts = { format("%s: %s", goalHead(prof, c), hrs(c.sec)), sk and format("%d now", sk) or "not learned yet" }
      if c.errands[1] then parts[#parts + 1] = Plan.GatherErrandText(c.errands[1]) end
      local tip = { format("Crafting %s, mats %s (at your time's worth), trainer walks %s", hrs(c.craft), hrs(c.mats),
        hrs(c.errand)) }
      for k = 2, #c.errands do tip[#tip + 1] = "Then " .. Plan.GatherErrandText(c.errands[k]) end
      if c.short >= 1 then
        tip[#tip + 1] = format("%d short of %d at 60: the ranks hold it at %d", floor(c.short), c.target, floor(c.skill))
      elseif c.done then
        tip[#tip + 1] = format("%d at level %d", c.target, floor(c.done))
      end
      for _, s in ipairs(Plan.CraftPath(prof)) do tip[#tip + 1] = Plan.CraftStepText(s) end
      out[#out + 1] = { text = table.concat(parts, "; "), tip = table.concat(tip, "\n"), prof = prof }
    end
  end
  return out
end

-- The ranks the crafting goals train at each stop: {[stop record] = {"Expert Blacksmithing", ...}}, and the profession
-- of each stop (the first).
function Plan.CraftStopErrands(p)
  local out, profOf = {}, {}
  for _, prof in ipairs(Plan.CraftProfs()) do
    local c = Plan.CraftPlan(p, prof)
    for _, e in ipairs(c and c.errands or NO_LIST) do
      if type(e.stop) == "table" then
        profOf[e.stop] = profOf[e.stop] or prof
        local l = out[e.stop] or {}
        l[#l + 1] = e.rank .. " " .. prof .. (e.trip and " (a trip to its trainer)" or "")
        out[e.stop] = l
      end
    end
  end
  return out, profOf
end

-- The crafting goals' hours to their targets on the plan (the arrival adds them), in s.
function Plan.CraftSec(p)
  local s = 0
  for _, prof in ipairs(Plan.CraftProfs()) do
    local c = Plan.CraftPlan(p, prof)
    if c then s = s + c.sec end
  end
  return s
end

-- A number for the page's signature: the crafting goals' skills and caps.
function Plan.CraftSum()
  local h = 0
  for _, prof in ipairs(Plan.CraftProfs()) do
    local s, c = Plan.SkillOf(prof)
    h = (h * 31 + (s or 0)) % 1000003
    h = (h * 31 + (c or 0)) % 1000003
  end
  return h
end

-- Forget the memo (a test, a rebuilt plan).
function Plan.CraftReset() memo = {} end
