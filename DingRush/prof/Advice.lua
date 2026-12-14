-- Craft, part 5/8 (#153): the advice (Craft:Compute, Craft:Advise, the row note and tooltip).
local _, DR = ...
local Craft = DR.Craft
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tsort = table.sort
-- #153: the earlier parts' locals (Craft._)
local K = Craft.K
local DOT, TIMES = Craft._.DOT, Craft._.TIMES
local TOP = Craft._.TOP
local SEG_SHOW, COLOR_HEX, LINE, GATHER = Craft._.SEG_SHOW, Craft._.COLOR_HEX, Craft._.LINE, Craft._.GATHER
local NEXT_RANK, num, money, itemName = Craft._.NEXT_RANK, Craft._.num, Craft._.money, Craft._.itemName
local count, knownSpell, PCallJ, Pause = Craft._.count, Craft._.knownSpell, Craft._.PCallJ, Craft._.Pause
local naowhPlan, questNeeds, econ, learnCost = Craft._.naowhPlan, Craft._.questNeeds, Craft._.econ, Craft._.learnCost
local plannable, score, pickScore, crafts = Craft._.plannable, Craft._.score, Craft._.pickScore, Craft._.crafts
local plan, trainerText, routeStops = Craft._.plan, Craft._.trainerText, Craft._.routeStops
local recipeName, patternName = Craft._.recipeName, Craft._.patternName
---------------------------------------------------------------------------
-- The advice
---------------------------------------------------------------------------
local function sideOf(p, side)
  local s = type(side) == "table" and side[p.name] or nil
  return type(s) == "table" and s or nil
end

-- DingRushLog.craft[prof] = {next, kind, recipe, count, to, buy = {pattern item IDs}, buyCost = {[item] = {currency,
-- name, amount, npc}} (plans sold for Merchant's Favor, Gear.lua #44), n, segs = {{recipe, count, from, to, learn}},
-- t}: for the planner (patterns to buy as BUY steps).
local function remember(prof, adv)
  if type(DingRushLog) ~= "table" then return end
  DingRushLog.craft = type(DingRushLog.craft) == "table" and DingRushLog.craft or {}
  local old = DingRushLog.craft[prof]
  if type(old) == "table" and old.next == adv.text and old.n == #(adv.buy or {}) then return end
  -- #72: the plan's segments too (recipe, count, to, train/pattern), for the planner
  local segs
  for i, st in ipairs(adv.segments or {}) do
    if i > 8 then break end
    segs = segs or {}
    local c = st.c
    segs[#segs + 1] = { recipe = c.id, count = max(1, ceil(st.expected)), from = st.from, to = st.to,
      learn = (not c.learned and c.entry and c.entry.source) or nil }
  end
  DingRushLog.craft[prof] = { next = adv.text, kind = adv.kind, recipe = adv.recipe, count = adv.count,
    to = adv.to, buy = adv.buy or {}, buyCost = adv.buyCost, n = #(adv.buy or {}), segs = segs, t = time() }
end

-- #72: Naowh's Skill-up Plan for prof: live while its window shows prof, else the one saved with
-- the scan: {steps = {{id, from, to, count, cost, learn, trainAt}}} or nil.
local function naowhSteps(prof)
  local line = LINE[prof]
  local okL, live = pcall(naowhPlan, line)
  if line and okL and type(live) == "table" and #live.steps > 0 then return live end
  local lg = DingRushLog
  local b = type(lg) == "table" and type(lg.recipes) == "table" and lg.recipes[prof]
  local np = type(b) == "table" and type(b.naowh) == "table" and b.naowh
  return np and type(np.steps) == "table" and #np.steps > 0 and np or nil
end

-- skill -> Naowh's recipe for it, from your skill up, and Naowh's step at your skill.
local function naowhPrior(np, rank)
  if not np then return nil, nil end
  local prior, at = {}, nil
  for _, s in ipairs(np.steps) do
    local a, b, id = num(s.from), num(s.to), num(s.id)
    if a and b and id then
      if a <= rank and rank < b and not at then at = s end
      for k = max(a, rank), b - 1 do if prior[k] == nil then prior[k] = id end end
    end
  end
  return prior, at
end

-- One plan segment as the hover says it: "Red Linen Bag ×22 to 100", "train Bolt of Silk Cloth
-- at 100, ×30 to 119", "get Pattern: Red Linen Robe, ×9 to 85".
local function segText(st, prof, rank)
  local c = st.c
  local n = max(1, ceil(st.expected))
  if c.learned then return format("%s %s%d to %d", recipeName(c), TIMES, n, st.to) end
  if c.entry and c.entry.source == "trainer" then
    return format("train %s%s, %s%d to %d", recipeName(c), (c.skill and c.skill > rank) and format(" at %d", c.skill) or "",
      TIMES, n, st.to)
  end
  return format("get %s, %s%d to %d", patternName(c, prof), TIMES, n, st.to)
end
Craft.SegText = segText -- (the Professions page, #121)

local function perPointText(v)
  return v < 0 and (money(-v) .. " profit/pt") or (money(v) .. "/pt")
end

-- #100: what m skill points from skill k0 cost with c as a one-off: its crafts, mats you lack at
-- the buy price, the shopping trip, the pattern and the trip to it. nil when c can't give all m.
local function tailCost(c, k0, m, ctx, cps, effort)
  for k = k0, k0 + m - 1 do
    if Craft.Chance(c, k) <= 0 or (c.skill or 0) > k then return nil end
  end
  local N = max(1, ceil(crafts(c, k0, k0 + m)))
  local e = econ(c, N, ctx)
  local total = e.cost - e.value - e.credit + effort * N + (c.learnCost or 0) + (c.travelCost or 0)
    + (#e.shop > 0 and K.SHOP_SEC * cps or 0)
  return total / m, N, e
end

local function matsText(c)
  if Craft.MatsText then -- #109: own stock (bags, bank, mail) and conversions, as the row counts them
    local okM, t = pcall(Craft.MatsText, c)
    if okM and type(t) == "string" then return t end
  end
  local parts = {}
  for item, per in pairs(c.reagents or {}) do
    parts[#parts + 1] = { n = itemName(item) or ("item " .. tostring(item)), per = per, h = count(item, true) }
  end
  tsort(parts, function(a, b) return a.n < b.n end)
  local out = {}
  for i, m in ipairs(parts) do
    if i > 3 then break end
    out[#out + 1] = format("%s %s%d%s", m.n, TIMES, m.per, m.h >= m.per and format(", you hold %d", m.h) or ", to buy")
  end
  return table.concat(out, "; ")
end

-- A green recipe with 1-3 points left in the first segment: the cheaper per point of finishing
-- with it, a one-off craft of an orange or yellow recipe, or the next segment's recipe.
-- Changes steps and returns a one-line reason, or nil.
local function tailReview(steps, cands, rank, ctx, cps, effort)
  local first = steps[1]
  if not first or first.from ~= rank then return nil end
  local m = first.to - rank
  local cur = first.c
  if m < 1 or m > K.TAIL_MAX or Craft.Colour(cur, rank) ~= "green" then return nil end
  local curPer = tailCost(cur, rank, m, ctx, cps, effort)
  if not curPer then return nil end
  local best, bestPer, bestN, nextSeg
  local nxt = steps[2] and steps[2].c
  for _, c in ipairs(cands) do
    Pause(1) -- #108
    if c ~= cur then
      local col = Craft.Colour(c, rank)
      local per, N
      if c == nxt and (c.skill or 0) <= rank and Craft.Chance(c, rank) > 0 then
        -- the next segment's recipe: its own mats and pattern are bought for the run anyway
        per, N = 0, max(1, ceil(crafts(c, rank, first.to)))
        for k = rank, first.to - 1 do per = per + (c.netEff + effort) / max(Craft.Chance(c, k), 0.01) end
        per = per / m
      elseif col == "orange" or col == "yellow" then
        per, N = tailCost(c, rank, m, ctx, cps, effort)
      end
      if per and (not bestPer or per < bestPer) then best, bestPer, bestN, nextSeg = c, per, N, c == nxt end
    end
  end
  if not best or bestPer >= curPer - math.abs(curPer) * K.TAIL_MARGIN then return nil end
  local reason = format("%s is green with %s left: %s %s%d is cheaper at %s vs %s (%s)", recipeName(cur),
    m == 1 and "1 point" or (m .. " points"), recipeName(best), TIMES, bestN, perPointText(bestPer),
    perPointText(curPer), matsText(best))
  if nextSeg then
    steps[2].from, steps[2].expected = rank, steps[2].expected + bestN
    table.remove(steps, 1)
  else
    steps[1] = { c = best, from = rank, to = first.to, expected = bestN, cost = bestPer * m, tail = true }
  end
  return reason
end

-- #72: our pick against Naowh's step at your skill: {text, agree, id} for the hover.
local function naowhCompare(at, first, cands, rank, prof)
  if not (at and first) then return nil end
  local id = num(at.id)
  local theirs
  for _, c in ipairs(cands) do if c.id == id then theirs = c end end
  local book = type(DingRushLog) == "table" and type(DingRushLog.recipes) == "table" and DingRushLog.recipes[prof]
  local rec = type(book) == "table" and type(book.recipes) == "table" and book.recipes[id]
  local name = theirs and recipeName(theirs) or (type(rec) == "table" and rec.name) or recipeName({ id = id })
  local to = num(at.to) or rank
  local n = theirs and ceil(crafts(theirs, rank, to)) or num(at.count) or 0
  if num(at.from) and num(at.count) and not theirs and to > num(at.from) then
    n = ceil(num(at.count) * (to - rank) / (to - num(at.from)))
  end
  local head = format("Naowh: %s %s%d to %d", name, TIMES, max(1, n), to)
  if first.c.id == id then return { text = head .. " (agrees)", agree = true, id = id } end
  local mine = first.c
  local chM, chT = Craft.Chance(mine, rank), theirs and Craft.Chance(theirs, rank) or 0
  local tail
  if theirs and chT > 0 and chM > 0 then
    tail = format("ours %s %s vs %s, %d%% vs %d%%", recipeName(mine), perPointText(score(mine, chM)),
      perPointText(score(theirs, chT)), floor(chM * 100 + 0.5), floor(chT * 100 + 0.5))
  else
    tail = format("ours %s (Naowh's pick is not in our options)", recipeName(mine))
  end
  return { text = head .. DOT .. tail, agree = false, id = id }
end

-- #20: the patterns a vendor sells that the plan uses within K.PATTERN_AHEAD points of your skill, priced against the plan
-- without them: {prof, item, spell, name, price, from, to, n, mats, matItem, saving, only, alt, vendors = {{npc, name, map,
-- x, y, cost}}}. Supply.lua turns them into town errands on a stop the route already makes, never a far trip.
do
  function Craft.PatternPlan(p, steps, cands, planTo, prior, ctx)
    local out, byItem = {}, {}
    local total = 0
    for _, st in ipairs(steps) do total = total + st.cost end
    local reach = steps[#steps] and steps[#steps].to or p.rank
    for _, st in ipairs(steps) do
      local c = st.c
      local e = c.entry
      local item = type(e) == "table" and num(e.recipe) or nil
      if item and not c.learned and e.source == "vendor" and st.from < planTo and st.from <= p.rank + K.PATTERN_AHEAD
        and count(item, true) == 0 and not knownSpell(c.id) then
        local w = byItem[item]
        if w then
          w.to, w.n = st.to, w.n + max(1, ceil(st.expected))
        elseif #out < K.PATTERN_MAX then
          local vendors = {}
          for _, s in ipairs(Craft.SourceList(e, p.name)) do
            if s.kind == "vendor" and s.map and s.x and s.y then vendors[#vendors + 1] = s end
          end
          local n = max(1, ceil(st.expected))
          local ec = econ(c, n, ctx)
          local matItem, matN = nil, 0
          for it in pairs(c.reagents or {}) do
            local k = count(it, false)
            if k > matN or (k == matN and k > 0 and matItem and it < matItem) then matItem, matN = it, k end
          end
          local alt = {}
          for _, o in ipairs(cands) do if o ~= c then alt[#alt + 1] = o end end
          local altSteps, stall = plan(alt, p.rank, planTo, prior)
          local altTotal, altName = 0, nil
          for _, a in ipairs(altSteps) do
            altTotal = altTotal + a.cost
            if not altName and a.from <= st.from and st.from < a.to then altName = recipeName(a.c) end
          end
          local only = stall ~= nil and stall < reach
          local saving = (not only) and (altTotal - total) or nil
          if only or (saving and saving > 0) then
            w = { prof = p.name, item = item, spell = c.id, name = patternName(c, p.name), price = learnCost(c, ctx),
              from = st.from, to = st.to, n = n, mats = ec.mats, matItem = matItem and matN > 0 and matItem or nil,
              matName = matItem and matN > 0 and itemName(matItem) or nil, saving = saving, only = only, alt = altName,
              vendors = vendors }
            byItem[item] = w
            out[#out + 1] = w
          end
        end
      end
    end
    return out
  end

    -- Every wanted pattern of the professions you have and ticked in the settings (#119), for Supply.lua. #183: kept on
    -- the advice's counters and your position (Craft.Memo); the list is shared: read it, never change it.
  local errMemo = {}
  function Craft:PatternErrands()
    local key = Craft.Memo.Key("bag", "skills", "quest", "equip", "zone", "level")
    if errMemo.list and errMemo.cache == self.cache and Craft.Memo.Hit(errMemo, key, true) then return errMemo.list end
    if errMemo.building then Craft.Memo.Reentry("Craft:PatternErrands", errMemo); return errMemo.list or {} end
    errMemo.building, errMemo.said = true, nil
    local snap = Craft.Memo.Begin()
    local ok, out = pcall(Craft.PatternErrandsNow, self)
    errMemo.building = nil
    if not ok then DR:Error("craft pattern errands", out); out = {} end
    errMemo.list, errMemo.cache = out, self.cache
    Craft.Memo.Set(errMemo, key, true, "errands", snap)
    return out
  end
  function Craft:PatternErrandsNow()
    local side, stops, myLevel = Craft.RouteContext()
    local out = {}
    for _, p in ipairs(Craft.MyProfessions()) do
      if type(p) == "table" and p.name and (num(p.max) or 0) > 0 and not GATHER[p.name]
        and not (DR.ProfWanted and DR.ProfWanted(p.name) == false) and not Craft.Quiet(p.name) then
        local ahead = stops and (stops[p.name] or false) or nil
        local ok, adv = pcall(self.Advise, self, p, side, ahead, myLevel, true)
        if ok and type(adv) == "table" then
          for _, w in ipairs(type(adv.errands) == "table" and adv.errands or {}) do out[#out + 1] = w end
        end
      end
    end
    return out
  end
end

Craft._.sideOf, Craft._.remember, Craft._.naowhSteps = sideOf, remember, naowhSteps
Craft._.naowhPrior, Craft._.segText, Craft._.perPointText = naowhPrior, segText, perPointText
Craft._.matsText, Craft._.tailReview, Craft._.naowhCompare = matsText, tailReview, naowhCompare
