-- Craft mats part 2/2: the step text, the craft row and its why.
local _, DR = ...
local Craft = DR.Craft
if not Craft then return end
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tostring, type, pairs, ipairs, pcall = string.format, tostring, type, pairs, ipairs, pcall
local K, nameOf, keysOf, matsFor = Craft.MATS, Craft._.nameOf, Craft._.keysOf, Craft._.matsFor
local DOT = " \194\183 "
local function money(c) return Craft.Money(c) end

---------------------------------------------------------------------------
-- The step text and the row
---------------------------------------------------------------------------
local GREATER = {}
for lesser, list in pairs(Craft.CONVERT) do
  for _, w in ipairs(list) do if w.via == "split" then for g in pairs(w.reagents) do GREATER[lesser] = g end end end
end

-- One step's words: "split 4 Greater Magic Essence into 12 Lesser Magic Essence",
-- "buy 18 Simple Wood at a vendor (6s 84c)"
function Craft.StepText(s)
  if type(s) ~= "table" then return nil end
  local n, what = s.n or 0, nameOf(s.item)
  if s.kind == "bank" then return format("take %d %s from your bank", n, what) end
  if s.kind == "mail" then return format("take %d %s from your mail", n, what) end
  if s.kind == "alt" then
    return format("mail %d %s from %s", n, what, tostring(s.alt or (s.bankAlt and "your bank alt") or "an alt"))
  end
  if s.kind == "split" then
    return format("split %d %s into %d %s", s.casts or ceil(n / 3), nameOf(s.from), n, what)
  end
  if s.kind == "combine" then return format("combine %d %s into %d %s", (s.casts or n) * 3, nameOf(s.from), n, what) end
  if s.kind == "open" then return format("open %d %s", s.casts or n, nameOf(s.from)) end
  if s.kind == "make" or s.kind == "smelt" then
    local verb = s.kind == "smelt" and "smelt" or "make"
    return format("%s %d %s first%s", verb, n, what, s.station and (" (" .. s.station:lower() .. ")") or "")
  end
  if s.kind == "vendor" then
    -- #131: "buy 21 Empty Vial from Mythrin'dir (84c)" when the step knows who sells it
    return format("buy %d %s %s (%s)", n, what, s.npcName and ("from " .. s.npcName) or "at a vendor", money(s.copper or 0))
  end
  if s.kind == "ah" then
    return format("buy %d %s at the AH%s (~%s)", n, what, s.later and " at your next capital" or "", money(s.copper or 0))
  end
  return nil
end

-- the shopping list (the hover, the click) from the steps: what a vendor or the auction house sells, the row's own
-- numbers: {{item, count, each, from}}
function Craft.ShopFromSteps(steps)
  local out = {}
  for _, s in ipairs(steps or {}) do
    if s.kind == "vendor" or s.kind == "ah" then
      out[#out + 1] = { item = s.item, count = s.n, each = s.each or 0, from = s.kind == "vendor" and "vendor" or "AH",
        later = s.later }
    end
  end
  return out
end

-- the steps after the bags: "take 40 Bronze Bar from your bank, buy 18 Simple Wood at a vendor (6s 84c)"
function Craft.StepsText(steps, maxN)
  local out = {}
  for _, s in ipairs(steps or {}) do
    if #out >= (maxN or 2) then break end
    local t = Craft.StepText(s)
    if t then out[#out + 1] = t end
  end
  return #out > 0 and table.concat(out, ", ") or nil
end

-- The row: "Craft X ×N to M: why · step". budget (characters, the tile's two lines): the first form that fits of
-- the full row, the head and the why, the head and the short why; the step is the hover's first line anyway.
function Craft.Row(adv, budget)
  if type(adv) ~= "table" or not adv.text then return nil end
  local head = adv.text
  local why = (type(adv.why) == "string" and adv.why ~= "" and adv.kind ~= "gear") and adv.why or nil -- (a gear head says why)
  local short = adv.whyShort or why
  local step = (type(adv.stepText) == "string" and adv.stepText ~= "") and adv.stepText or nil
  local full = head .. (why and (": " .. why) or "") .. (step and (DOT .. step) or "")
  if not budget or #full <= budget then return full end
  local hw = head .. (why and (": " .. why) or "")
  if #hw <= budget then return hw end
  local hs = head .. (short and (": " .. short) or "")
  if #hs <= budget then return hs end
  return head
end

-- The ranking's numbers for one candidate (Craft's pickScore). r: a candidate (reagents, product, made, econ, learnCost,
-- travelCost, shopCost); N: its crafts in the plan. Ranking:

--   mats   own units at their sale value (past the AH's depth: max(vsell, AH_THIN x sale)), bought ones at buy price
--   out    the product's sale (the higher of vendor and AH post) for the crafts the AH takes, the vendor's after that
--   net    mats - out - the quest credit + the trainer, pattern and shopping costs spread over the crafts

--   score  (max(net, 0) + time) / chance: a craft that pays or breaks even never buys chance. pays: out - mats >=
--          max(PAY_MIN, PAY_FRAC x mats) on real prices on both sides

--   Where a recipe made from your own stock gives skill, one that does not pay counts its product at the vendor's
--   price; below LOW_CH a craft loses to one at HIGH_CH or better that scores at most LOW_MULT times as much.
function Craft.RankInfo(r, N, ctx)
  N = max(1, N or 1)
  ctx = ctx or {}
  local m = matsFor(r.reagents, N, ctx, false, true)
  local mats = m.copper / N
  local real = true
  for item in pairs(r.reagents or {}) do
    local u = Craft.Unit(ctx.prices, item)
    if u.est then real = false end
  end
  local outIn, outV, capC = 0, 0, 0
  if r.product then
    local pu = Craft.Unit(ctx.prices, r.product)
    local made = r.made or 1
    outIn = made * (pu.sale or 0)
    outV = made * (pu.vsell or 0)
    capC = (pu.outlet == "AH") and floor((pu.cap or 0) / made) or math.huge
    if pu.est or (not pu.vsellKnown and not pu.ah) then real = false end
  end
  local e = r.econ or {}
  local credit = (e.credit or 0) / N
  local extra = ((r.learnCost or 0) + (r.travelCost or 0)) / N -- (the shopping trip is in matSec)
  local profit = outIn - mats
  local pays = real and outIn > 0 and profit >= max(K.PAY_MIN, K.PAY_FRAC * mats) or false
  return { mats = mats + extra, outIn = outIn, outV = outV, capCrafts = capC, credit = credit, pays = pays,
    ownFull = m.own >= N and m.nshort == 0 and not m.ahOrAlt, own = m.own, now = m.now, reach = m.reach, matSec = m.sec / N,
    profit = profit }
end

-- The craft row (Craft's ComputeNow): which recipe, how many, the why and the steps
-- the skill after n crafts of c from rank (to at most): its expected points
local function skillAfter(c, rank, n, to)
  local k, left = rank, n
  while k < to do
    local ch = Craft.Chance(c, k)
    if ch <= 0 or left + 1e-9 < 1 / ch then break end
    left, k = left - 1 / ch, k + 1
  end
  return k
end

-- Availability gates the row, not the plan: the pick when a source gives it one craft, else the cheapest option at
-- your skill that has one. -> "ok", m (MatsFor with steps), c, n, to | "idle", m
function Craft.CraftRowPick(c, n, to, opts, p, ctx)
  local m = Craft.MatsFor(c.reagents, n, ctx, true)
  if m.reach < 1 then
    local alt
    for _, o in ipairs(opts or {}) do
      local oc = o.c
      if oc ~= c and oc.learned and (o.chance or 0) > 0 then
        local to2 = min(to, oc.grey or to)
        local n2 = max(1, ceil(Craft.Crafts(oc, p.rank, to2)))
        local m2 = Craft.MatsFor(oc.reagents, n2, ctx, true)
        if m2.reach >= 1 then alt = { c = oc, n = n2, to = to2, m = m2 } break end
      end
    end
    if not alt then return "idle", m end
    c, n, to, m = alt.c, alt.n, alt.to, alt.m
  end
  local short0 = m.short
  local supply = m.reach
  if supply < n then
    -- the sources give fewer crafts than the segment needs: the row counts what they give (short0: the rest)
    local k = skillAfter(c, p.rank, supply, to)
    n, to = supply, max(k, p.rank + 1)
    m = Craft.MatsFor(c.reagents, n, ctx, true)
  end
  return "ok", m, c, n, to, (#short0 > 0) and short0 or nil
end

-- nodes to gather from skill `from` to `to`: at each point the best non-rare node type on the map (Value.NodeChance),
-- 1 / chance a point. nil when no type gives a point at some skill in the range (the caller keeps its rough count)
function Craft.NodeCount(types, from, to)
  local NC = DR.Value and DR.Value.NodeChance
  if type(types) ~= "table" or not NC then return nil end
  local sum = 0
  for k = from, to - 1 do
    local best = 0
    for _, t in ipairs(types) do
      if not t.rare and t.req then
        local c = NC(k, t.req)
        if c > best then best = c end
      end
    end
    if best <= 0 then return nil end
    sum = sum + 1 / best
  end
  return floor(sum + 0.5)
end

local function pct(ch) return floor((ch or 0) * 100 + 0.5) end
local function outletWord(o) return o == "AH" and "the AH" or "a vendor" end

-- the ranking's per point at skill k for the first craft of c (signed: below 0 it pays), its time in: the numbers the
-- pick was made on (the hover's options and the reason line)
function Craft.RankPer(c, ch, ownAt)
  local R = c.rk
  if not R or not ch or ch <= 0 then return nil end
  local out = R.outIn
  local sale = R.outIn > R.outV and (R.capCrafts or 0) > 0
  if not sale then out = R.outV end
  if ownAt and not R.pays then out, sale = R.outV, false end
  local net = R.mats - out - R.credit
  if sale and not R.pays then net = net + K.PAY_FRAC * (out - R.outV) end
  return (net + (c.timeRank or c.effort or 10)) / ch
end

-- the why of a craft row, on the row's own count n (pts: its skill points): the money first (with the outlet and
-- how many must sell), then own stock (only when no vendor, AH or alt step), then the chance. -> why, short
function Craft.CraftWhy(c, opts, ctx, n, pts, m)
  local R = c.rk or {}
  local mine
  for _, o in ipairs(opts or {}) do if o.c == c then mine = o end end
  local ch = mine and mine.chance or 0
  n, pts = max(1, n or 1), max(1, pts or 1)
  local pu = c.product and Craft.Unit(ctx.prices, c.product) or nil
  local sold = min(n, R.capCrafts or 0)
  if R.pays and pu then
    if pu.outlet == "AH" then
      return format("+%s each, %d sold at the AH", money(R.profit or 0), sold), format("+%s each at the AH", money(R.profit or 0))
    end
    return format("+%s each at a vendor", money(R.profit or 0)), nil
  end
  -- the cheapest only through a sale? (with its product at the vendor's price another recipe would win)
  if pu and (R.outIn or 0) > (R.outV or 0) and mine then
    local best, bestS
    for _, o in ipairs(opts or {}) do
      local r = o.c.rk
      if r then
        local v = (max(r.mats - r.outV - r.credit, 0) + (o.c.timeRank or o.c.effort or 10)) / o.chance
        if not best or v < bestS then best, bestS = o.c, v end
      end
    end
    if best and best ~= c then
      local total = (R.mats - R.credit) * n - sold * R.outIn - (n - sold) * R.outV
      return format("%s/pt if %d sell at the AH", money(max(0, total / pts)), sold), "if they sell at the AH"
    end
  end
  local bought = m and m.bought
  if R.ownFull and not bought then
    for _, o in ipairs(opts or {}) do
      if o.c ~= c and mine and (o.perPoint or 0) < (mine.perPoint or 0) then return "own mats, nothing to buy or sell", "own mats" end
    end
    return format("%d%%, all your own mats", pct(ch)), "own mats"
  end
  -- a product that fetches money from a vendor: say so, the sale pays back part of the mats
  if pu and pu.outlet == "vendor" and (pu.vsell or 0) > 0 and not R.pays then
    return format("%d%% skill-up, vendor them at %s each", pct(ch), money(pu.vsell)), format("%d%%, vendor them", pct(ch))
  end
  return format("%d%% skill-up, cheapest per point", pct(ch)), format("%d%%, cheapest", pct(ch))
end

-- an idle row's why: the first missing mat and where it could come from
function Craft.IdleWhy(m, ctx)
  if ctx and ctx.stockOnly then return "stock only: your cloth goes to Tailoring" end
  local s = m and m.short and m.short[1]
  if not s then return "no source for its mats here" end
  local u = Craft.Unit((ctx or {}).prices or {}, s.item)
  local where = (u.ah and (u.listed or 1) > 0 and "the AH at a capital") or "no known source"
  return format("%d %s: %s", s.n, nameOf(s.item), where)
end

function Craft.GearWhy(ga)
  if type(ga) == "table" and ga.why then return ga.why end
  local g = type(ga) == "table" and ga.gear
  return (g and g.empty) and "it fills an empty slot" or "a gear upgrade you can make"
end

-- the steps that send you somewhere for your own stock: the row is that step (kind "mats"); a conversion or a purchase
-- keeps the craft's head with the step after it
local OWN_KIND = { bank = true, mail = true, alt = true }

-- fills adv's why, steps, step, own, sell, the shopping list and (no mats in the bags, an own-stock trip first) the
-- "mats" kind with its arrow (the banker or the mailbox)
function Craft.FillRow(adv, c, n, m, opts, p, ctx, to)
  adv.steps, adv.own, adv.items = m.steps, m.own, m.items -- (items: the Professions page's mats, #121)
  local first
  for _, s in ipairs(m.steps or {}) do if s.kind ~= "bags" then first = s break end end
  adv.step = first
  adv.why, adv.whyShort = Craft.CraftWhy(c, opts, ctx, n, (to or (p.rank + 1)) - p.rank, m)
  local shop = Craft.ShopFromSteps(m.steps)
  adv.shop = shop
  if type(adv.go) == "table" then adv.go.shop = shop end
  local st = Craft.StepsText(m.steps, 2)
  if m.now >= n then
    adv.stepText = nil
  elseif m.now > 0 then
    adv.stepText = st and format("%d now, then %s", m.now, st) or nil
  else
    adv.stepText = st
    if first and OWN_KIND[first.kind] then
      adv.kind = "mats"
      local t = Craft.StepText(first) or ""
      adv.text = (t:gsub("^%l", string.upper))
      adv.why = format("for %s \195\151%d", tostring(adv.what or c.name), n)
      adv.whyShort = nil
      -- the arrow: the banker or the mailbox nearest you (Chain's place finders, the quest chains' own). No recipe on
      -- it: Craft:Waypoint would clear it as learned
      local Pl = DR.Chain and DR.Chain.Places
      local okP, mp, x, y = pcall(DR.Pos)
      local here = (okP and mp and x and y) and { map = mp, x = x, y = y } or nil
      local find = Pl and ((first.kind == "bank" and Pl.Bank) or (first.kind == "mail" and Pl.Mailbox)) or nil
      local okF, pl = false, nil
      if find and here then okF, pl = pcall(find, here) end
      if okF and type(pl) == "table" and pl.map then
        adv.go = { kind = "place", what = t, count = n, shop = shop,
          src = { map = pl.map, x = pl.x, y = pl.y, name = pl.name or (first.kind == "bank" and "the banker" or "the mailbox"),
            npc = pl.npc } }
      end
      local rest
      for _, s in ipairs(m.steps or {}) do
        if s ~= first and not rest then rest = Craft.StepText(s) end
      end
      adv.stepText = rest
    end
  end
  -- money is its own list: every recipe at your skill that pays
  local sell = {}
  for _, o in ipairs(opts or {}) do
    local r = o.c.rk
    if r and r.pays and o.c.learned and o.c.product then
      local pu = Craft.Unit(ctx.prices, o.c.product)
      sell[#sell + 1] = { recipe = o.c.id, item = o.c.product, n = min(r.capCrafts or 0, max(1, r.reach or 0)),
        each = r.profit, outlet = pu.outlet, cap = pu.cap }
    end
  end
  adv.sell = #sell > 0 and sell or nil
end

-- the hover's mats of a recipe: "Strange Dust \195\1512, you hold 223; Lesser Magic Essence \195\1512, split from your own;
-- Simple Wood \195\1511, at a vendor" (own = bags, bank and mail; at most three)
function Craft.MatsText(c)
  local out = {}
  local ctx = { prices = {}, avail = {} }
  for _, item in ipairs(keysOf(c.reagents)) do
    if #out >= 3 then break end
    local per = c.reagents[item]
    local held = Craft.Avail(item, ctx).own
    local how
    if held >= per then how = format("you hold %d", held)
    else
      local m1 = Craft.MatsFor({ [item] = per }, 1, ctx, true)
      local conv
      for _, st in ipairs(m1.steps or {}) do if st.kind == "split" or st.kind == "combine" or st.kind == "open" or st.kind == "make" or st.kind == "smelt" then conv = st end end
      if m1.own >= 1 and conv then how = (conv.kind == "make" or conv.kind == "smelt") and "made from your own" or (conv.kind .. " from your own")
      elseif Craft.VendorPrice and Craft.VendorPrice(item) then how = "at a vendor"
      else how = "to buy" end
    end
    out[#out + 1] = format("%s \195\151%d, %s", nameOf(item), per, how)
  end
  return table.concat(out, "; ")
end

-- one line of money: "Linen Bag ×4: +1s 20c each at the AH"
function Craft.SellText(sl)
  return format("%s %s%d: +%s each at %s", nameOf(sl.item), "\195\151", sl.n or 0, money(sl.each or 0), outletWord(sl.outlet))
end
