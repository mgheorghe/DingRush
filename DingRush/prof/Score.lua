-- Craft, part 3/8 (#153): scoring: the chance, the cost per point, the skill-up plan (#72).
local _, DR = ...
local Craft = DR.Craft
local floor, ceil, min, max, huge = math.floor, math.ceil, math.min, math.max, math.huge
local tonumber, type, pairs, ipairs, pcall = tonumber, type, pairs, ipairs, pcall
-- #153: the earlier parts' locals (Craft._)
local K = Craft.K
local DEFAULT_CHANCE = Craft._.DEFAULT_CHANCE
local ROUGH_REACH = Craft._.ROUGH_REACH
local num, NP, itemName, count = Craft._.num, Craft._.NP, Craft._.itemName, Craft._.count
local forMe, recordedMerchants, Pause = Craft._.forMe, Craft._.recordedMerchants, Craft._.Pause
local unitPrices = Craft._.unitPrices
-- Scoring
-- #72: Naowh's own chance (ns.Professions.SkillUps.Chance(skill, yellow, grey)) when it's
-- loaded, else the same Classic formula: 1 below yellow, (grey - k) / (grey - yellow) up to grey.
local function classicChance(k, y, g)
  if k >= g then return 0 end
  if k < y then return 1 end
  return (g - k) / (g - y)
end
local function skillUpChance(k, y, g)
  local P = NP()
  local S = P and type(P.SkillUps) == "table" and P.SkillUps
  if S and type(S.Chance) == "function" then
    local ok, v = pcall(S.Chance, k, y, g)
    if ok and num(v) then return num(v) end
  end
  return classicChance(k, y, g)
end

-- Chance of a skill point from one craft at skill k: skillUpChance on yellow and grey (Craft.EstimateYellow when the
-- scan knows only grey), else DEFAULT_CHANCE by the scanned colour, for ROUGH_REACH points.
function Craft.Chance(r, k)
  if r.skill and not r.learned and k < r.skill then return 0 end
  if r.diff and r.scanSkill == k and r.learned then
    if r.diff == "orange" then return 1 end
    if r.diff == "gray" then return 0 end
  end
  local y, g = r.yellow, r.grey
  if y and g then return skillUpChance(k, y, g) end
  local base = DEFAULT_CHANCE[r.diff]
  if not base then return 0 end
  if r.scanSkill and k >= r.scanSkill + ROUGH_REACH[r.diff] then return 0 end
  return base
end

function Craft.Colour(r, k)
  local y, g = r.yellow, r.grey
  if r.skill and not r.learned and k < r.skill then return "red" end
  if y and g then
    if k >= g then return "gray" end
    if k < y then return "orange" end
    if k < floor((y + g) / 2) then return "yellow" end
    return "green"
  end
  return r.diff or "unknown"
end

-- Quest log item objectives still open: {{text, need}}.
local function questNeeds()
  local out = {}
  local Q = C_QuestLog
  if not (Q and Q.GetInfo and Q.GetQuestObjectives) then return out end
  local infos = DR.QuestLogInfos() -- #186
  for i = 1, infos.n do
    local info = infos[i]
    if type(info) == "table" and not info.isHeader and info.questID then
      local okO, objs = pcall(Q.GetQuestObjectives, info.questID)
      for _, o in ipairs(okO and type(objs) == "table" and objs or {}) do
        if o.type == "item" and type(o.text) == "string" and num(o.numRequired) then
          local need = num(o.numRequired) - (num(o.numFulfilled) or 0)
          if need > 0 then out[#out + 1] = { text = o.text, need = need } end
        end
      end
    end
  end
  return out
end

-- #100: items an alt needs a fixed number of. The alt enchanter (route.mail sends "enchanting")
-- needs exactly one rod of each tier for its Runed rods; more is surplus that sells.
Craft.ALT_NEED = { [6217] = 1, [6338] = 1, [11128] = 1, [11144] = 1, [16206] = 1 } -- Copper, Silver, Golden, Truesilver, Arcanite
-- How many of item the alt still needs: its fixed need less what it holds (DingRushDB.itemCounts).
function Craft.AltNeed(item)
  local per = Craft.ALT_NEED[item]
  if not per then return 0 end
  local L = DR.Live
  local mail = type(L) == "table" and type(L.route) == "table" and L.route.mail
  if type(mail) ~= "table" or not mail.to or type(mail.send) ~= "table" then return 0 end
  local enchants = false
  for _, c in ipairs(mail.send) do if c == "enchanting" then enchants = true end end
  if not enchants then return 0 end
  local has = 0
  local db = type(DingRushDB) == "table" and DingRushDB.itemCounts
  for who, t in pairs(type(db) == "table" and db or {}) do
    if type(who) == "string" and who:match("^[^-]+") == mail.to and type(t) == "table" then has = has + (tonumber(t[item]) or 0) end
  end
  return max(0, per - has)
end

-- Money for N crafts of r: {net (per craft), cost, value, credit, shop, mats, est}. Mats you hold count at their sell
-- value (what you give up), the rest at the buy price; the product goes to the AH up to its depth, the rest to a
-- vendor; the crafts an active quest needs are credited.
local function econ(r, N, ctx)
  local cost, est, shop, mats = 0, false, {}, huge
  for item, per in pairs(r.reagents or {}) do
    local u = unitPrices(ctx.prices, item)
    local total = per * N
    local all, bags = count(item, true), count(item, false)
    all = max(all, bags)
    mats = min(mats, floor(bags / per))
    local held = min(all, total)
    cost = cost + held * u.sell + (total - held) * u.buy
    if u.est then est = true end
    if total > all then shop[#shop + 1] = { item = item, count = total - all, each = u.buy, from = u.from, have = all } end
  end
  if mats == huge then mats = 0 end
  local value, credit = 0, 0
  if r.product then
    local pu = unitPrices(ctx.prices, r.product)
    -- #72: the AH takes pu.depth of them at its price, the rest go to a vendor
    local units = r.made * N
    local onAH = min(units, pu.depth or 0)
    value = onAH * pu.sell + (units - onAH) * (pu.vsell or pu.sell)
    -- #100: the alt's real need (at most one rod per tier, less what it or you hold) is worth
    -- what buying it would cost; the extras stay at their sell value
    local need = max(0, Craft.AltNeed(r.product) - count(r.product, true))
    if need > 0 and units > 0 and not pu.est and pu.buy > value / units then
      value = value + min(units, need) * (pu.buy - value / units)
    end
    local name = itemName(r.product) or r.name
    if name then
      for _, q in ipairs(ctx.quests) do
        if q.text:find(name, 1, true) then
          local crafts = min(N, ceil(q.need / r.made))
          credit = credit + max(0, (cost - value) / N) * crafts
        end
      end
    end
  end
  return { net = (cost - value - credit) / N, cost = cost, value = value, credit = credit, shop = shop, mats = mats, est = est }
end

-- One-time cost of learning r: the trainer fee or the pattern price.
local function learnCost(r, ctx)
  local e = r.entry
  if not e or r.learned then return 0 end
  if e.source == "trainer" then return num(e.cost) or 0 end
  if e.source == "vendor" and e.recipe then
    for _, m in ipairs(recordedMerchants(num(e.recipe))) do if m.price and m.price > 0 then return m.price end end
    for _, v in ipairs(type(e.vendors) == "table" and e.vendors or {}) do if num(v[7]) then return num(v[7]) end end
    for _, v in ipairs(type(e.sellers) == "table" and e.sellers or {}) do if num(v[4]) then return num(v[4]) end end
    local ah = Craft.AHPrice(e.recipe)
    if ah then return ah end
    local sp = Craft.SellPrice(e.recipe)
    return sp and sp * 4 or 0
  end
  return 0
end

-- Recipes that can be part of the plan: learned, or learnable from a trainer or a vendor of your faction.
local function plannable(r)
  for _, t in ipairs(r.tools or {}) do if t == "Master Forge" then return false end end -- #1381: placed only at 300
  if r.learned then return true end
  local e = r.entry
  if not e then return false end
  if e.source == "trainer" then return true end
  if e.source == "vendor" then
    for _, v in ipairs(type(e.vendors) == "table" and e.vendors or {}) do if forMe(v[3]) then return true end end
    for _, v in ipairs(type(e.sellers) == "table" and e.sellers or {}) do if forMe(v[2]) then return true end end
    if #recordedMerchants(num(e.recipe)) > 0 then return true end -- #54: a merchant you opened sells it
  end
  return false
end

-- Expected cost of one skill point: (netEff + effort) / P(skill-up). netEff: econ's net plus, spread over the crafts
-- (#54), the trainer or pattern price, the detour to its source and a SHOP_SEC trip at your time's worth; effort: a
-- craft's CRAFT_SEC at that rate, at least EFFORT.
local function score(c, ch)
  return (c.netEff + (c.effort or K.EFFORT)) / ch
end

-- #72: the score the plan picks by at skill k: GEAR_TIE off for a recipe that fills a gear slot (a tiebreak only), NAOWH_PRIOR off for Naowh's Skill-up Plan recipe at k.
-- With c.rk (Craft.RankInfo): (max(net, 0) + time) / chance, so a craft that pays never buys chance; the product counts at its sale for the crafts the AH takes (c.usedN),
-- the vendor's price after; a recipe made in full from your own stock gives skill at k (ownAt), every recipe that doesn't pay sells at the vendor's price. score(), the segment costs and Craft.MatPerPoint stay signed on c.netEff.
local function pickScore(c, ch, k, prior, ownAt)
  local R = c.rk
  local s
  if R then
    local inCap = (c.usedN or 0) < (R.capCrafts or 0)
    local out = inCap and R.outIn or R.outV
    local sellT = (inCap and R.outIn > R.outV) and (c.sellTime or 0) or 0
    if ownAt and not R.pays then out, sellT = R.outV, 0 end
    local net = R.mats - out - R.credit
    -- a sale that doesn't pay never makes a craft free: its margin is noise (one undercut), so PAY_FRAC of what the AH
    -- adds over the vendor stands against it
    if out > R.outV and not R.pays then net = net + (Craft.MATS.PAY_FRAC or 0) * (out - R.outV) end
    s = (max(net, 0) + (c.timeRank or c.effort or K.EFFORT) + sellT) / ch
  else
    local v = c.netEff + (c.effort or K.EFFORT)
    -- a craft that pays for itself: more points per craft is better (a low chance would only
    -- multiply an AH margin that the market won't absorb)
    s = v < 0 and v * ch or v / ch
  end
  local off = 0
  if c.gear then off = off + K.GEAR_TIE end
  if prior and c.id and prior[k] == c.id then off = off + K.NAOWH_PRIOR end
  return s - math.abs(s) * off
end
Craft.PickScore = pickScore -- (tests)

-- Expected crafts of r alone from skill a to b (stops where it goes gray).
local function crafts(r, a, b)
  local n, started = 0, false
  for k = a, b - 1 do
    local ch = Craft.Chance(r, k)
    if ch > 0 then n, started = n + 1 / ch, true
    elseif started then break end
  end
  return n
end

Craft.Crafts = crafts -- new #109: Mats.lua

-- Greedy plan from skill `from` to `to`, each point the lowest pickScore (the current recipe kept within STICKY):
-- {{c, from, to, expected, cost}} (cost: the segment's expected money, net + time), and where it stalled.
-- prior (#72): skill -> Naowh's recipe.
local function plan(cands, from, to, prior)
  local steps, cur = {}, nil
  local M = Craft.MATS or {}
  local LOW, HIGH, MULT = M.LOW_CH or 0, M.HIGH_CH or 1, M.LOW_MULT or 0
  for _, c in ipairs(cands) do c.usedN = 0 end -- new #109: the crafts planned so far (the AH takes the first ones)
  for k = from, to - 1 do
    Pause(1) -- new #108: in a job, a slice ends here
    -- new #109: does a recipe made in full from your own stock give skill here?
    local ownAt = false
    for _, c in ipairs(cands) do
      if c.rk and c.rk.ownFull and Craft.Chance(c, k) > 0 then ownAt = true break end
    end
    local best, bestS, bestCh
    local hi, hiS, hiCh
    for _, c in ipairs(cands) do
      local ch = Craft.Chance(c, k)
      if ch > 0 then
        local s = pickScore(c, ch, k, prior, ownAt)
        if not best or s < bestS or (s == bestS and (c.id or 0) < (best.id or 0)) then best, bestS, bestCh = c, s, ch end
        if ch >= HIGH and (not hi or s < hiS or (s == hiS and (c.id or 0) < (hi.id or 0))) then hi, hiS, hiCh = c, s, ch end
      end
    end
    if not best then return steps, k end
    -- new #109: the low-chance guard: a long shot is not the pick while a likely recipe costs at most MULT times as
    -- much (a tail of TAIL_MAX points or fewer before it goes grey is tailReview's: a one-off may take it)
    if best.rk and bestCh < LOW and hi and hi ~= best and hiS >= 0 and bestS >= 0 and hiS <= MULT * bestS
      and not (best.grey and best.grey - k <= K.TAIL_MAX) then
      best, bestS, bestCh = hi, hiS, hiCh
    end
    if cur and cur.c ~= best then
      local ch = Craft.Chance(cur.c, k)
      if ch > 0 and not (cur.c.rk and ch < LOW and bestCh >= HIGH) then
        local s = pickScore(cur.c, ch, k, prior, ownAt)
        if s - bestS <= math.abs(bestS) * K.STICKY then best, bestCh = cur.c, ch end
      end
    end
    if not cur or cur.c ~= best then
      cur = { c = best, from = k, to = k, expected = 0, cost = 0 }
      steps[#steps + 1] = cur
    end
    cur.expected = cur.expected + 1 / bestCh
    cur.cost = cur.cost + score(best, bestCh)
    cur.to = k + 1
    best.usedN = (best.usedN or 0) + 1 / bestCh
  end
  return steps, nil
end

-- #153: the locals the later parts use (Craft._)
Craft._.questNeeds, Craft._.econ, Craft._.learnCost, Craft._.plannable = questNeeds, econ, learnCost, plannable
Craft._.score, Craft._.pickScore, Craft._.crafts, Craft._.plan = score, pickScore, crafts, plan
