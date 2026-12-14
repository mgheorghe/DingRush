-- Craft advice part 2/3: Craft:Compute and ComputeNow.
local _, DR = ...
local Craft = DR.Craft
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tsort = table.sort
local K, DOT, TIMES, GATHER, money = Craft.K, Craft._.DOT, Craft._.TIMES, Craft._.GATHER, Craft._.money
local NEXT_RANK, num, PCallJ, Pause = Craft._.NEXT_RANK, Craft._.num, Craft._.PCallJ, Craft._.Pause
local questNeeds, econ, learnCost = Craft._.questNeeds, Craft._.econ, Craft._.learnCost
local crafts, plannable, pickScore = Craft._.crafts, Craft._.plannable, Craft._.pickScore
local plan, routeStops, trainerText = Craft._.plan, Craft._.routeStops, Craft._.trainerText
local recipeName, patternName, sideOf = Craft._.recipeName, Craft._.patternName, Craft._.sideOf
local remember, naowhSteps, naowhPrior = Craft._.remember, Craft._.naowhSteps, Craft._.naowhPrior
local perPointText, matsText, tailReview = Craft._.perPointText, Craft._.matsText, Craft._.tailReview
local naowhCompare = Craft._.naowhCompare


-- adv = {kind, text, recipe, count, to, mats, options, shop, patterns, buy, source, segments, naowh}, or nil when
-- nothing beats the row's own note (not learned, goal reached). #108: in a job each open Compute is counted for
-- Craft.Pause.
function Craft:Compute(p, side, ahead, myLevel)
  local j = Craft.JOBS.Enter()
  local adv = Craft.ComputeNow(self, p, side, ahead, myLevel)
  Craft.JOBS.Leave(j)
  return adv
end
function Craft.ComputeNow(self, p, side, ahead, myLevel)
  if type(p) ~= "table" or not p.name or (p.max or 0) <= 0 then return nil end
  local s = sideOf(p, side)
  local goal = s and tonumber(s.goal)
    -- #44: a gear goal this profession makes (Gear.lua): until its skill is there, that skill is the next milestone;
    -- after, the gear is a tiebreak for the skill-ups (#72): the row names it only as the plan's pick, when nothing gives
    -- skill, when its plans are to buy or learn (an errand), or at the cap or goal.
  local gate0 = Craft.RankGate and Craft.RankGate(p, myLevel) or nil -- #109: the next trainer rank and its level
  local okG, gg = pcall(function() return DR.Gear and DR.Gear:CraftGoalFor(p) end)
  if not okG or type(gg) ~= "table" then gg = nil end
  Pause(1) -- #108: in a job, a slice may end after each part
  local gearAdv
  if gg and gg.ready then
    local okA, ga = pcall(DR.Gear.CraftAdvice, DR.Gear, p, gg, ahead, myLevel)
    if okA and type(ga) == "table" and ga.text then
            -- #109: at a cap a trainer raises, the rank is the row (the gear craft in the hover); a rank the level holds
            -- back leads the row, the gear craft after it ("meanwhile")
      local capRank = p.rank >= p.max and gate0 ~= nil
      if ga.kind == "pattern" or (p.rank >= p.max and not capRank) or (goal and p.rank >= goal) then
        ga.why = ga.why or Craft.GearWhy(ga)
        remember(p.name, ga); return ga
      end
      gearAdv = ga
    end
  end
  local function gearOr(a)
    if gearAdv then remember(p.name, gearAdv); return gearAdv end
    return a
  end
  if goal and p.rank >= goal then return nil end
  local nr = NEXT_RANK[p.max]
  -- #83: Expert and Artisan of Fishing, First Aid and Cooking are a book and a quest, not a trainer
  local rs = nr and Craft.RankSource(p.name, p.max)
  if rs then nr = nil end
  local milestone = p.max
  if nr and p.rank < nr[2] then milestone = nr[2] end
  if goal then milestone = min(milestone, goal) end
  if gg and gg.skill > p.rank and gg.skill < milestone then milestone = gg.skill end
  local adv = { source = Craft.PriceSource() }

  if rs and p.rank >= rs.skill then
    local pick, near = Craft.RankPick(rs, myLevel)
    -- capped: the book or the quest is the blocker; below the cap only when the route passes it
    if p.rank >= p.max or near then
      adv.kind = rs.kind
      adv.text = Craft.RankText(rs, pick, myLevel)
      adv.why = format("the cap: %s raises it to %d", tostring(rs.rank), num(rs.cap) or (p.max + 75))
      adv.rank, adv.bookNote = rs, Craft.RankHover(rs, pick, near)
      adv.vendor = { when = pick and pick.when }
      adv.go = { kind = rs.kind == "book" and "vendor" or "quest", what = format("%s %s", rs.rank, p.name), src = pick and pick.src,
        srcs = rs.list, word = "book", rankMax = p.max }
      return adv
    end
  end
  -- #101: the rank's trainer: the route's stop unless it was seen without the rank, else the
  -- nearest that teaches it (Naowh's trainers for the rank, a seen offer first)
  local rt
  if nr and p.rank >= nr[2] then
    local okT, v = pcall(Craft.RankTrainer, p, ahead, myLevel)
    rt = okT and type(v) == "table" and v or { text = trainerText(ahead, myLevel), ahead = ahead }
    adv.unconfirmed = rt.unconfirmed
  end
  local gated = gate0 and gate0.gated or false
    -- Rank cap reached: training is the blocker. #109: unless the level holds the rank back: then the gate is the
    -- row (never a Train nag you can't act on), with a gear craft after it when there is one
  if nr and p.rank >= p.max and gated then
    adv.kind = "gate"
    adv.text = Craft.GateText(gate0)
    adv.why = "the cap until then"
    adv.gate, adv.gear = gate0, gg
    if gearAdv then
      adv.text = adv.text .. DOT .. "meanwhile " .. (gearAdv.text:gsub("^%u", string.lower))
      adv.why = gearAdv.why or Craft.GearWhy(gearAdv)
      adv.stepText = gearAdv.stepText
      adv.go, adv.recipe, adv.steps = gearAdv.go, gearAdv.recipe, gearAdv.steps
    end
    remember(p.name, adv)
    return adv
  end
  if nr and p.rank >= p.max then
    adv.kind = "train"
    adv.text = format("Train %s (%s)", nr[1], rt.text)
    adv.why = format("the cap: %s raises it to %d", nr[1], p.max + 75)
    adv.go = { kind = "trainer", what = nr[1] .. " " .. p.name, rankMax = p.max, src = rt.pick and rt.pick.src }
    adv.gear = gg
    return adv
  end
  local ra = rt and rt.ahead
  if nr and p.rank >= nr[2] and not gated and type(ra) == "table" and (ra.current or ra.here) then
    adv.kind = "train"
    adv.text = format("Train %s now", nr[1])
    adv.why = format("the trainer is here; %s raises the cap to %d", nr[1], p.max + 75)
    adv.go = { kind = "trainer", what = nr[1] .. " " .. p.name, rankMax = p.max, src = rt.pick and rt.pick.src }
    return adv
  end

  -- Gathering: nodes to the milestone.
  local g = GATHER[p.name]
  if g and nr and p.rank >= nr[2] and not gated then return nil end -- next rank trainable: the row's trainer text stays
  if g then
    local to, n = milestone, nil
    local gate = DR.Live and type(DR.Live.gates) == "table" and DR.Live.gates[p.name]
    if type(gate) == "table" and num(gate.gap) and gate.gap > 0 and num(gate.req) and gate.req < to then
      to, n = gate.req, gate.gap
    end
    if p.name == "Fishing" and DR.Fishing then -- #46: casts and where to fish (DR.Fishing)
      local okF, fa = pcall(DR.Fishing.RowAdvice, DR.Fishing, p, to)
      if okF and type(fa) == "table" and fa.text then
        adv.kind, adv.to, adv.count, adv.text, adv.fish = "gather", fa.to or to, fa.count, fa.text, true
        adv.why = fa.why or "each catch can give a point"
        adv.go = { kind = "fish" }
        return adv
      end
    end
    n = n or ceil((to - p.rank) * K.GATHER_PER_POINT)
    if n <= 0 then return nil end
    adv.kind, adv.to, adv.count = "gather", to, n
    adv.text = format("%s ~%d more %s (to %d)", g[1], n, g[2], to)
    -- #55: which node types here give skill-ups: "mine Tin, Silver, Iron · skip Copper (grey),
    -- Gold (needs 155)"; the count moves to the hover
    local L = DR.Live
    if (p.name == "Mining" or p.name == "Herbalism") and L and L.GatherInfo and L.GatherText then
      local okI, info = pcall(L.GatherInfo, L, p.name, p.rank, p.max)
      local bt = okI and type(info) == "table" and L.GatherText(info)
      if type(bt) == "string" and bt ~= "" then
        -- the count from the node chances of the types on the map, not the flat 1.25 a point
        local nodes = Craft.NodeCount and Craft.NodeCount(info.types, p.rank, to)
        if nodes and nodes > 0 and not gate then
          adv.count = nodes
          adv.text = format("%s ~%d more %s (to %d)", g[1], nodes, g[2], to)
        end
        adv.bands, adv.countText, adv.text = info, adv.text, bt
      end
            -- #90: where in this zone (Gather.lua: the places, your quest path, a loop), made here in the advice's job:
            -- Craft.PCall (no pcall inside a job) and Craft.Pause in its loops; the hover and the click read it
      local Gt = DR.Gather
      if Gt and Gt.Where then
        local okW, w = PCallJ(Gt.Where, p.name, p.rank, p.max, { pause = function() Pause(1) end })
        if okW and type(w) == "table" then
          adv.where = w
          local suf = Gt.RowSuffix(w)
          if suf and adv.bands then
            -- the place right after what to mine: the row's two lines cut its end ("skip ..."), which the hover repeats
            local head, rest = adv.text:match("^(.-) \194\183 (.*)$")
            if head then adv.text = head .. " \194\183 " .. suf .. " \194\183 " .. rest
            else adv.text = adv.text .. " \194\183 " .. suf end
          end
        end
      end
    end
    adv.go = { kind = p.name == "Fishing" and "fish" or "node" }
    adv.why = format("%s give skill to %d", g[2], to)
    return adv
  end

  Pause(1)
  local book, scanSkill, from = self:Book(p.name, p.rank)
  Pause(1)
  if not book then
    adv.kind = "noscan"
    adv.text = format("open %s to plan", p.name)
    adv.why = "its recipes are read when the window opens"
    if nr and p.rank >= nr[2] then
      adv.go = { kind = "trainer", what = nr[1] .. " " .. p.name, rankMax = p.max, src = rt and rt.pick and rt.pick.src }
    end
    return gearOr(adv)
  end
  adv.scan, adv.scanSkill = from, scanSkill
  if nr and p.rank >= nr[2] and not gated then adv.trainNote = format("%s is trainable: %s", nr[1], rt and rt.text or trainerText(ahead, myLevel))
  elseif nr and gated then adv.trainNote = Craft.GateText(gate0) end -- #109

  local ctx = { prices = {}, quests = questNeeds(), stockOnly = Craft.StockOnly and Craft.StockOnly(p.name) or nil }
  local simTo = max(milestone, goal or 0)
  -- #72: the plan runs on to the cap (or the goal below it) in segments, like Naowh's
  local planTo = max(simTo, (goal and goal < p.max) and goal or p.max)
  local cands = {}
  -- #54: a recipe to learn costs its price + the detour to its source, a missing mat a shopping
  -- trip, both at your time's worth (no flat penalty for learning)
  local cps = DR.Plan.CopperPerSec(myLevel, "craft", 0) -- #262: the plan's price with goldCraft; off: 1 / mu, unfloored
  local effort = max(K.EFFORT, K.CRAFT_SEC * cps) -- #72: a craft's time
  local here, rstops = routeStops()
  Pause(1)
  local srcOpts = { ahead = ahead, myLevel = myLevel, max = p.max, here = here, stops = rstops }
  local gearIds = {}
  if gg then
    if gg.recipe then gearIds[gg.recipe] = true end
    if type(gg.plan) == "table" and gg.plan.spell then gearIds[gg.plan.spell] = true end
  end
  local copyOf = {} -- #183: the book is shared (Craft:Book's memo): plan on copies of its entries
  for _, r0 in ipairs(book) do
    Pause(1) -- #108
    if plannable(r0) and next(r0.reagents or {}) then
      local r = r0
      local start = max(p.rank, r.skill or 0)
      local n0 = crafts(r, start, simTo)
      if n0 <= 0 then n0 = crafts(r, start, planTo) end -- gives skill only past the milestone
      if n0 > 0 then
        r = {}
        for k, v in pairs(r0) do r[k] = v end
        copyOf[r0] = r
        local N0 = max(1, ceil(n0))
        r.econ = econ(r, N0, ctx)
        r.learnCost = learnCost(r, ctx)
        r.src = not r.learned and Craft.RecipeSource(r, p.name, srcOpts) or nil
        r.travelCost = r.src and r.src.sec * cps or 0
        r.shopCost = #r.econ.shop > 0 and K.SHOP_SEC * cps or 0
        r.netEff = r.econ.net + (r.learnCost + r.travelCost + r.shopCost) / N0
        r.effort = effort
        r.gear = (r.id and gearIds[r.id]) or nil
                -- #109: the ranking's numbers (Mats.lua): own stock, conversions, the outlet; its time a craft
        local okR, rk = pcall(Craft.RankInfo, r, N0, ctx)
        if okR and type(rk) == "table" then
          r.rk = rk
          r.timeRank = effort + cps * (rk.matSec or 0)
          r.sellTime = cps * (Craft.MATS.SELL_SEC or 0) * (r.made or 1)
        elseif not okR then DR:Error("craft rank info", rk) end
        cands[#cands + 1] = r
      end
    end
  end
  -- #72: Naowh's Skill-up Plan is the prior: its recipe for a skill wins unless ours is clearly cheaper
  local np = naowhSteps(p.name)
  local prior, nAt = naowhPrior(np, p.rank)
  local steps = plan(cands, p.rank, planTo, prior)
  Pause(1)
  local tailWhy = tailReview(steps, cands, p.rank, ctx, cps, effort) -- #100
  Pause(1)
  adv.segments = steps
  adv.planTo = planTo
  local last = steps[#steps]
  adv.reach = last and min(last.to, simTo) or p.rank -- #54: the skill the plan gets to (to the milestone)
  adv.naowh = naowhCompare(nAt, steps[1], cands, p.rank, p.name)

  -- options at your skill, cheapest per point first
  local opts = {}
  local ownNow = false -- #109: a recipe made in full from your own stock gives skill now
  for _, c in ipairs(cands) do
    c.usedN = 0
    if c.rk and c.rk.ownFull and Craft.Chance(c, p.rank) > 0 then ownNow = true end
  end
  for _, c in ipairs(cands) do
    Pause(1) -- #108
    local ch = Craft.Chance(c, p.rank)
    if ch > 0 then
      opts[#opts + 1] = { c = c, chance = ch, score = pickScore(c, ch, p.rank, prior, ownNow),
        perPoint = (Craft.RankPer and Craft.RankPer(c, ch, ownNow)) or (c.netEff / ch), -- #109: what it was ranked on
        colour = Craft.Colour(c, p.rank) }
    end
  end
  tsort(opts, function(a, b) if a.score ~= b.score then return a.score < b.score end return (a.c.id or 0) < (b.c.id or 0) end)
  adv.options = opts
  -- #100: one line for the hover: why the pick, and the runner-up's cost per point
  local pick1 = steps[1] and steps[1].c
  if pick1 then
    if tailWhy then adv.reason = tailWhy
    else
      local mine, other
      for _, o in ipairs(opts) do
        if o.c == pick1 then mine = o elseif not other then other = o end
      end
      if mine then
        local cheapest = not (other and other.perPoint < mine.perPoint)
        adv.reason = format(cheapest and "cheapest per point: %s %s (%s)" or "pick: %s %s (%s)", recipeName(pick1),
          perPointText(mine.perPoint), matsText(pick1))
        if other then
          adv.reason = adv.reason .. format("; next best %s %s", recipeName(other.c), perPointText(other.perPoint))
        end
      end
    end
  end

  -- patterns to buy along the plan to the milestone (for the planner) and every recipe to learn in it
  local buy, seenBuy, learn = {}, {}, {}
  for _, st in ipairs(steps) do
    local c = st.c
    if st.from < simTo and not c.learned and c.entry then
      learn[#learn + 1] = c
      if c.entry.source == "vendor" and c.entry.recipe and not seenBuy[c.entry.recipe] then
        seenBuy[c.entry.recipe] = true
        buy[#buy + 1] = c.entry.recipe
      end
    end
  end
  adv.buy, adv.learn = buy, learn
  do -- #20: patterns to buy on the way (Supply.lua turns them into town errands)
    local okE, errs = PCallJ(Craft.PatternPlan, p, steps, cands, planTo, prior, ctx) -- (#108: its plan() pauses)
    if okE then adv.errands = errs else DR:Error("craft pattern errands", errs) end
  end

  local first = steps[1]
  if not first and scanSkill and scanSkill < p.rank - 5 then
    adv.kind = "noscan"
    adv.text = format("open %s again to plan skill-ups", p.name)
    adv.why = "its recipes were read at a lower skill"
    return gearOr(adv)
  end
  if not first then
    if gearAdv then return gearOr(adv) end
    -- nothing gives skill: drops and quests are all that's left
    if p.rank >= p.max and not nr then
            -- #109: the last rank's cap: nothing to train, no nag
      adv.kind, adv.why = "idle", "at the cap of the last rank"
      remember(p.name, adv)
      return adv
    end
    adv.kind = "train"
    adv.text = format("no recipe gives skill: new recipes (%s)", trainerText(ahead, myLevel))
    adv.why = "nothing you know gives skill"
    adv.go = { kind = "trainer", what = "new " .. p.name .. " recipes", rankMax = (nr and p.rank >= nr[2]) and p.max or nil }
    adv.patterns = {}
    for _, r in ipairs(book) do
      if not r.learned and r.entry and (r.grey or 0) > p.rank and (r.skill or 0) <= p.max then
        adv.patterns[#adv.patterns + 1] = copyOf[r] or r
      end
    end
    remember(p.name, adv)
    return adv
  end
  local c = first.c
  if c.gear and gearAdv then
    -- #72: the gear recipe is also the cheapest skill-up: craft (or train) it, the hover has the plan
    gearAdv.options, gearAdv.segments, gearAdv.planTo, gearAdv.naowh = adv.options, steps, planTo, adv.naowh
    gearAdv.reach, gearAdv.learn, gearAdv.source = adv.reach, adv.learn, adv.source
    return gearOr(adv)
  end
  adv.recipe = c.id
  if c.learned then
    local to = min(first.to, milestone)
    local n = max(1, ceil(crafts(c, p.rank, to)))
        -- #109: availability gates the row (the plan stays): the pick, else the cheapest option here with a source
    local okP, st, m, c2, n2, to2, short0 = pcall(Craft.CraftRowPick, c, n, to, opts, p, ctx)
    if not okP then DR:Error("craft row pick", st); st = nil end
    if st == "idle" then
      adv.kind, adv.text, adv.recipe = "idle", nil, nil
      adv.why = Craft.IdleWhy(m, ctx)
      adv.steps, adv.own, adv.short, adv.to, adv.items = m.steps, m.own, m.short, to, m.items
      if gg then pcall(DR.Gear.Annotate, DR.Gear, adv, gg, milestone) end
      remember(p.name, adv)
      return adv
    elseif st == "ok" then
      if c2 ~= c then
        local mv
        for _, o in ipairs(opts) do if o.c == c2 then mv = o end end
        adv.reason = format("%s has no source for its mats here; %s is the cheapest with one%s", recipeName(c),
          recipeName(c2), mv and (" (" .. perPointText(mv.perPoint) .. ")") or "")
      end
      c, n, to = c2, n2, to2
      adv.recipe = c.id
    end
    local e = econ(c, n, ctx)
    adv.kind, adv.count, adv.to, adv.mats, adv.shop, adv.cost = "craft", n, to, e.mats, e.shop, e
    adv.text = format("Craft %s %s%d to %d", recipeName(c), TIMES, n, to)
    adv.what = recipeName(c)
    adv.go = { kind = "craft", what = recipeName(c), recipe = c.id, count = n, shop = e.shop, mats = e.mats,
      short = st == "ok" and short0 or nil }
    if st == "ok" then
      local okF, err = pcall(Craft.FillRow, adv, c, n, m, opts, p, ctx, to)
      if not okF then DR:Error("craft row", err) end
    end
        -- #109: a long shot says so ("63 crafts for 4 points")
    if (to - p.rank) > 0 and n / (to - p.rank) > 3 and adv.reason then
      adv.reason = adv.reason .. format("; %d crafts for %d points", n, to - p.rank)
    end
  elseif c.entry.source == "trainer" then
    -- #51: which trainer and when: the route's TRAIN stop, else the one nearest the route
    adv.kind = "train"
    local want = Craft.RecipeWant(c, p.name) -- #101: a trainer that teaches it, a seen offer first
    local tlist, seen, _, lacking = Craft.TrainersFor(p.name, want)
    local pick = Craft.PickSource(tlist, { ahead = ahead, myLevel = myLevel, want = want })
    if not seen and ((lacking or 0) > 0 or not pick or (pick.src and pick.src.fallback)) then
      adv.unconfirmed = format("Unconfirmed: no trainer seen teaching %s yet", recipeName(c))
    end
    if pick then
      adv.text = format("Train %s%strainer %s", recipeName(c), DOT, Craft.PickText(pick))
    else
      adv.text = format("Train %s (%s)", recipeName(c), trainerText(ahead, myLevel))
    end
    adv.go = { kind = "trainer", src = pick and pick.src, what = recipeName(c), recipe = c.id }
  else
    -- #51: "Get Pattern: Red Linen Robe · Alexandra Bolero, Stormwind City · in ~6 quests"
    adv.kind = "pattern"
    local pname = patternName(c, p.name)
    local list = {}
    for _, src in ipairs(Craft.SourceList(c.entry, p.name)) do if src.kind == "vendor" then list[#list + 1] = src end end
    local pick = c.src and c.src.pick or Craft.PickSource(list, { item = c.entry.recipe, myLevel = myLevel })
    adv.text = "Get " .. pname
    if pick then
      local sp = pick.src
      adv.vendor = { name = sp.name, npc = sp.npc, map = sp.map, x = sp.x, y = sp.y, when = pick.when, route = pick.route }
      adv.text = adv.text .. DOT .. Craft.PickText(pick)
      -- #148: a vendor by a stop of the route: where, which stop it is folded into, and when
      -- ("Picking up Pattern: X at Vayn Moongaze (Zephras Isle, Windrunner Village) in ~10 objectives (~25 min)")
      local S = DR.Setup
      local okW, fw = false, nil
      if S and S.PatternWhen and sp.map then okW, fw = pcall(S.PatternWhen, sp) end
      local folded = okW and type(fw) == "table" and S.PatternText(pname, sp, fw) or nil
      if folded then
        adv.text, adv.foldNote = folded, S.FoldNote(fw)
        if sp.limited then adv.foldNote = (adv.foldNote and (adv.foldNote .. "; ") or "") .. "limited stock" end
      end
      -- #54: the vendor is right here and the bags hold the mats: buy it and use them
      if not pick.route and pick.d and pick.d <= K.NEAR_BUY_YD then
        local to = min(first.to, milestone)
        local n = max(1, ceil(crafts(c, p.rank, to)))
        local e = econ(c, n, ctx)
        if e.mats >= 1 then
          local price = learnCost(c, ctx)
          local k = min(e.mats, n)
          adv.text = format("Buy %s here%s%s%s %s%d with what you carry", pname,
            price > 0 and (" (" .. money(price) .. ")") or "", DOT, Craft.Verb(p.name), TIMES, k)
          adv.count, adv.to, adv.mats, adv.shop, adv.cost = n, to, e.mats, e.shop, e
        end
      end
    end
    adv.go = { kind = "vendor", src = pick and pick.src, what = pname, recipe = c.id, item = c.entry.recipe,
      word = Craft.Word(p.name) }
  end
  if not adv.why then -- #109: every row says why
    if adv.count and adv.kind == "pattern" then adv.why = "you carry its mats"
    elseif adv.kind == "train" or adv.kind == "pattern" then adv.why = "the cheapest skill-ups next need it" end
  end
  if gg then pcall(DR.Gear.Annotate, DR.Gear, adv, gg, milestone) end -- #44: "to 95 for <helm>", plan buys
  remember(p.name, adv)
  return adv
end
