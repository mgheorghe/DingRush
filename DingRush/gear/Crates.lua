-- Gear part 3/3: crates, the tip text, the craft row, events.
local _, DR = ...
local Gear = DR.Gear
local floor, ceil, min, max, huge, sqrt, abs = math.floor, math.ceil, math.min, math.max, math.huge, math.sqrt, math.abs
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tsort, tconcat = table.sort, table.concat
local DOT, K, FAVOR_NAME, CAMP, CRATE = Gear._.DOT, Gear._.K, Gear._.FAVOR_NAME, Gear._.CAMP, Gear._.CRATE
local FILLS, SEALED, SEALED_QUEST = Gear._.FILLS, Gear._.SEALED, Gear._.SEALED_QUEST
local num, NF, side, myLevel, inCombat = Gear._.num, Gear._.NF, Gear._.side, Gear._.myLevel, Gear._.inCombat
local saved, itemName, count, mapName = Gear._.saved, Gear._.itemName, Gear._.count, Gear._.mapName
local yards, fmtYd, routeStop, when = Gear._.yards, Gear._.fmtYd, Gear._.routeStop, Gear._.when

---------------------------------------------------------------------------
-- Commerce Authority crates
---------------------------------------------------------------------------
local function crateFills(id)
  local ns = NF()
  local t = ns and type(ns.WaylaidCrates) == "table" and ns.WaylaidCrates[id]
  return type(t) == "table" and t or FILLS[id]
end

-- The learned, non-gray recipe that makes item: profession, recipe name.
local function skillUpFor(item)
  local books = type(DingRushLog) == "table" and type(DingRushLog.recipes) == "table" and DingRushLog.recipes
  for prof, book in pairs(books or {}) do
    for _, r in pairs(type(book) == "table" and type(book.recipes) == "table" and book.recipes or {}) do
      if type(r) == "table" and r.product == item and r.learned ~= false and r.diff ~= "gray" then return prof, r.name end
    end
  end
  return nil
end

-- {waylaid = {{item, label, favor, fill = {item, need, have}, canFill, skillUp}}, sealed = {{item, n, lo, hi}},
--  sealedN, lo, hi}
function Gear:Crates()
  local out = { waylaid = {}, sealed = {}, sealedN = 0, lo = 0, hi = 0 }
  local g = saved()
  for id, cr in pairs(CRATE) do
    local n = count(id)
    if n > 0 then
      local best
      for _, b in ipairs(crateFills(id) or {}) do
        local item, need = num(b[1]), num(b[2])
        if item and need then
          local have = count(item)
          local prof = skillUpFor(item)
          local s = min(1, have / need) + (prof and 0.5 or 0)
          if not best or s > best.s then best = { item = item, need = need, have = have, skillUp = prof, s = s } end
        end
      end
      out.waylaid[#out.waylaid + 1] = { item = id, n = n, label = itemName(id) or ("Waylaid Crate: " .. cr[1]),
        favor = cr[2], crafted = cr[3] or false, fill = best, canFill = best and best.have >= best.need or false }
    end
  end
  tsort(out.waylaid, function(a, b)
    if a.canFill ~= b.canFill then return a.canFill end
    return a.item < b.item
  end)
  for id, s in pairs(SEALED) do
    local n = count(id)
    if n > 0 then
      local seen = g and num(g.favorByQuest[s[1]])
      local lo, hi = seen or s[2], seen or s[3]
      out.sealed[#out.sealed + 1] = { item = id, n = n, lo = lo, hi = hi }
      out.sealedN, out.lo, out.hi = out.sealedN + n, out.lo + lo * n, out.hi + hi * n
    end
  end
  tsort(out.sealed, function(a, b) return a.item < b.item end)
  return out
end

-- Favor needed for the next two plans the goals buy with it: need, have
local function favorNeed(goals)
  local need, n = 0, 0
  for _, gl in ipairs(goals) do
    local p = gl.pick
    local cost = p.how == "craft" and not p.known and not p.planHeld and p.plan and p.plan.cost
    if cost and n < 2 then need, n = need + cost.amount, n + 1 end
  end
  return need, (Gear:Favor())
end

local function favorText(lo, hi)
  if hi <= 0 then return "" end
  if lo == hi then return format(" (+%d favor)", lo) end
  return format(" (+%d-%d favor)", lo, hi)
end

local function crateLine(goals)
  local cr = Gear:Crates()
  local intake = CAMP[side()].intake
  if cr.sealedN > 0 then
    local d = yards(intake.map, intake.x, intake.y, DR.Pos())
    local where
    if d and d <= K.ERRAND_YD then where = "here"
    else
      local stop = routeStop(function(s) return s.map == intake.map and s.x and (yards(s.map, s.x, s.y, intake.map, intake.x, intake.y) or huge) <= K.ROUTE_NEAR_YD end)
      where = stop and ("route passes " .. (when(stop) or "soon")) or (d and fmtYd(d)) or (mapName(intake.map) or "Redridge")
    end
    return format("Turn in %d sealed crate%s at %s%s (%s)", cr.sealedN, cr.sealedN == 1 and "" or "s", intake.name,
      favorText(cr.lo, cr.hi), where)
  end
  local need, have = favorNeed(goals)
  local lacking = need > 0 and have and have < need
  local w = cr.waylaid[1]
  if w and w.fill then
    local fillName = itemName(w.fill.item) or ("item " .. w.fill.item)
    if w.canFill then
      return format("Fill %s: %d %s (have %d), turn in at %s (+%d favor)", w.label, w.fill.need, fillName, w.fill.have,
        intake.name, w.favor)
    elseif w.fill.skillUp then
      return format("%s: make %d %s (%s skill-up, have %d) to fill it (+%d favor)", w.label, w.fill.need, fillName,
        w.fill.skillUp, w.fill.have, w.favor)
    elseif lacking then
      return format("%s: needs %d %s (have %d) for +%d favor", w.label, w.fill.need, fillName, w.fill.have, w.favor)
    end
  end
  if lacking then
    return format("Need %d Merchant's Favor (have %d): fill Waylaid Crates (mob drops, AH), turn in at %s", need, have,
      intake.name)
  end
  return nil
end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------
local function slotState(gl)
  if gl.eq.empty then return gl.label .. " is empty" end
  local nm = gl.eq.name or "your item"
  if gl.eq.rank then return format("%s: %s #%d", gl.label, nm, gl.eq.rank) end
  return format("%s: %s (unranked)", gl.label, nm)
end

local function planText(p)
  local pl = p.plan or {}
  if p.planHeld then return format("learn %s (in your bags)", pl.name or "the plans") end
  local v = pl.vendor
  if not v then return pl.trainer and format("learn it from a %s trainer", tostring(p.prof)) or nil end
  local cost = pl.cost
  local favor = Gear:Favor()
  local s = format("buy %s from %s", pl.name or "the plans", tostring(v.name))
  if v.favor then
    if cost and favor then s = s .. format(" for %d favor (you have %d)", cost.amount, favor)
    elseif cost then s = s .. format(" for %d favor", cost.amount)
    else s = s .. " for Merchant's Favor" end
  end
  return s
end

-- "Head is empty: craft Crusader's Silvered Chain Helm (Blacksmithing 95, you 80): buy Plans ... for 30 favor (you have 55)"
function Gear.GoalText(gl)
  local p = gl.pick
  local head = slotState(gl)
  local s
  if p.how == "craft" then
    if p.known and p.have >= p.skill then s = format("%s: craft %s now (%s %d)", head, p.name, p.prof, p.skill)
    else
      s = format("%s: craft %s (%s %d, you %d)", head, p.name, p.prof, p.skill, p.have)
      if not p.known then
        local pt = planText(p)
        if pt then s = s .. ": " .. pt end
      end
    end
  elseif p.how == "vendor" then
    s = format("%s: buy %s%s%s", head, p.name, p.npc and (" from " .. tostring(p.npc)) or "",
      p.where and (" (" .. tostring(p.where) .. ")") or "")
  elseif p.how == "quest" then
    s = format("%s: %s from '%s' (%s)", head, p.name, p.quest, p.when or "on your route")
  elseif p.how == "dungeon" then
    s = format("%s: %s drops in %s (%s)", head, p.name, p.zone, p.when or "on your route")
  else
    s = head .. ": " .. p.name
  end
  -- #390: the source line from GearSrc, when the pick carries one
  if type(p.where) == "string" and p.where ~= "" then return s .. " - " .. p.where end
  return s
end

-- "Head pick: Crusader's #6 (+11 spell power for threat) over Protector's #7 (+7 defense)"
function Gear.VariantText(gl)
  local p, a = gl.pick, gl.alt
  if not (a and p.short and a.short) then return nil end
  return format("%s pick: %s #%d%s over %s #%d%s", gl.label, p.short, p.rank, p.edge ~= "" and (" (" .. p.edge .. ")") or "",
    a.short, a.rank, a.edge ~= "" and (" (" .. a.edge .. ")") or "")
end

-- The tip row's lines: the top goal (now), its variant pick (next), the crate loop.
function Gear:Tips()
  local goals = self:Goals()
  local out = {}
  local gl = goals[1]
  if gl then
    out[#out + 1] = Gear.GoalText(gl)
    local v = Gear.VariantText(gl)
    if v then out[#out + 1] = v
    elseif goals[2] then out[#out + 1] = "Next: " .. Gear.GoalText(goals[2]) end
  end
  local ok, cl = pcall(crateLine, goals)
  if not ok then DR:Error("gear crates", cl) elseif cl then out[#out + 1] = cl end
  return out
end

-- Craft integration: Craft's gear goal for profession p = {name, rank, max}: {skill, item, name, slot, empty, known,
-- planHeld, plan, recipe, ready, goal}
function Gear:CraftGoalFor(p)
  if type(p) ~= "table" or not p.name then return nil end
  local ok, goals = pcall(self.Goals, self)
  for _, gl in ipairs(ok and goals or {}) do
    local c = gl.pick
    if c.how == "craft" and c.prof == p.name then
      return { skill = c.skill, item = c.item, name = c.name, slot = gl.label, empty = gl.eq.empty, known = c.known,
        planHeld = c.planHeld, plan = c.plan, recipe = c.recipe, ready = (num(p.rank) or 0) >= c.skill, goal = gl }
    end
  end
  return nil
end

-- The row's advice once your skill reaches the goal: craft it, learn the plans, or get them
-- (#51: from which vendor or trainer, nearest the route, and when: Craft.PickSource).
-- ahead: Nav:TrainerStops()[prof] (the route's TRAIN stop), as for Craft:Compute.
function Gear:CraftAdvice(p, gg, ahead, myLevel)
  local adv = { kind = "gear", recipe = gg.recipe, gear = gg, buy = {}, buyCost = {} }
  local why = gg.empty and format("%s is empty", gg.slot) or format("for your %s", gg.slot)
  local C = DR.Craft
  local word = C and C.Word and C.Word(p.name) or "Plans"
  local pl = gg.plan or {}
  if gg.known then
    adv.text = format("Craft %s (%s)", gg.name, why)
    local book = type(DingRushLog) == "table" and type(DingRushLog.recipes) == "table" and DingRushLog.recipes[p.name]
    local r = book and type(book.recipes) == "table" and gg.recipe and book.recipes[gg.recipe]
    local short
    if type(r) == "table" and type(r.reagents) == "table" and next(r.reagents) then
      local mats = huge
      for item, n in pairs(r.reagents) do mats = min(mats, floor(count(item) / max(1, num(n) or 1))) end
      adv.mats = mats -- the bags only (UI.ProfDoable)
      -- #109: the bank, mail, conversions and vendors too (Mats): the steps, never "(need mats)"
      local okM, m = false, nil
      if C and C.MatsFor then okM, m = pcall(C.MatsFor, r.reagents, 1, nil, true) end
      if okM and type(m) == "table" then
        adv.steps, adv.own, short = m.steps, m.own, #m.short > 0
        if m.now < 1 then
          adv.stepText = (m.reach < 1) and (C.IdleWhy and C.IdleWhy(m)) or (C.StepsText and C.StepsText(m.steps, 2))
        end
      elseif mats < 1 then short = true end
    end
    adv.why = gg.empty and "it fills an empty slot" or "a gear upgrade you can make"
    adv.go = { kind = "craft", what = gg.name, recipe = gg.recipe, count = 1,
      needMats = adv.mats ~= nil and adv.mats < 1 and (short or adv.own == nil or adv.own < 1) or nil }
  elseif gg.planHeld then
    adv.kind = "pattern"
    adv.text = format("Learn %s (in your bags), then craft it (%s)", pl.name or (word .. ": " .. gg.name), why)
    adv.why = "the plans are in your bags"
  elseif pl.vendor then
    -- "Get Plans: Crusader's Silvered Chain Helm · Stondry Darkhammer, Redridge Mountains · in ~3 quests · 30 of 55 favor"
    adv.kind = "pattern"
    local pname = pl.name or (word .. ": " .. gg.name)
    local pick = C and C.PickSource and C.PickSource(pl.vendors, { item = pl.item, myLevel = myLevel })
    local v = pick and pick.src or pl.vendor
    adv.vendor = v
    adv.text = "Get " .. pname .. DOT .. (pick and C.PickText(pick) or tostring(v.name))
    local cost, favor = pl.cost, self:Favor()
    if v.favor and cost then
      adv.text = adv.text .. DOT .. (favor and format("%d of %d favor", cost.amount, favor) or format("%d favor", cost.amount))
    end
    adv.go = { kind = "vendor", src = v, what = pname, recipe = pl.spell, item = pl.item, word = word }
    self:AddBuy(adv, gg)
  elseif pl.trainer then
    -- Naowh: the trainer teaches it (Green Linen Bracers, Tailoring 35): which trainer and when
    adv.kind = "train"
    local pick = C and C.PickSource and C.Trainers and C.PickSource(C.Trainers(p.name), { ahead = ahead, myLevel = myLevel })
    adv.text = format("Train %s%s%s", gg.name, DOT, pick and ("trainer " .. C.PickText(pick)) or "at a trainer")
    adv.go = { kind = "trainer", src = pick and pick.src, what = gg.name, recipe = pl.spell }
  else
    adv.kind = "pattern"
    adv.text = format("Get %s (a vendor sells it, see /dr gear)", pl.name or (word .. ": " .. gg.name))
  end
  adv.why = adv.why or (gg.empty and "its slot is empty" or "a gear upgrade you can make") -- #109
  return adv
end

-- The plan into adv.buy (for the planner), with its Favor cost in adv.buyCost.
function Gear:AddBuy(adv, gg)
  local pl = gg.plan
  if gg.known or gg.planHeld or not (pl and pl.item and pl.vendor) then return end
  adv.buy = adv.buy or {}
  for _, b in ipairs(adv.buy) do if b == pl.item then return end end
  adv.buy[#adv.buy + 1] = pl.item
  adv.buyCost = adv.buyCost or {}
  if pl.vendor.favor then
    adv.buyCost[pl.item] = { currency = Gear.FAVOR, name = FAVOR_NAME, amount = pl.cost and pl.cost.amount or nil,
      npc = pl.vendor.npc }
  end
end

-- Before the skill is there: the milestone was the goal's skill, so say what it's for.
function Gear:Annotate(adv, gg, milestone)
  if type(adv) ~= "table" or type(gg) ~= "table" then return end
  adv.gear = gg
  if adv.kind == "craft" and adv.to == gg.skill and adv.text then
    -- "Craft Silver Rod ×15 to 95 for Crusader's Silvered Chain Helm"
    local name = tostring(gg.name):gsub("%%", "%%%%")
    adv.text = adv.text:gsub(" to (%d+)", " to %1 for " .. name, 1)
  end
  self:AddBuy(adv, gg)
end

-- Hover lines on the professions row.
function Gear:CraftTooltip(tt, gg)
  if not (tt and tt.AddLine and type(gg) == "table" and gg.goal) then return end
  local gl = gg.goal
  local T = DR.Tip -- #82
  T.Gap(tt)
  T.Head(tt, "Gear goal (GearQuest rank for your spec)")
  T.Note(tt, Gear.GoalText(gl), { 0.85, 0.85, 0.85 })
  local v = Gear.VariantText(gl)
  if v then T.Note(tt, v, { 0.85, 0.85, 0.85 }) end
  if gl.later then T.Item(tt, "Later", format("%s #%d (%s)", gl.later.name, gl.later.rank, gl.later.why), { 0.6, 0.75, 0.95 }) end
end

-- Live integration: {map, x, y, prio, kind, key, title, head, act[, prof]} within ERRAND_YD of the intake (sealed crates)
-- or a plan vendor you can pay, else nil.
function Gear:Waypoint(map, px, py)
  if not (map and px and py) or inCombat() then return nil end
  local intake = CAMP[side()].intake
  local cr = self:Crates()
  if cr.sealedN > 0 then
    local d = yards(map, px, py, intake.map, intake.x, intake.y)
    if d and d <= K.ERRAND_YD then
      local what = format("turn in %d sealed crate%s%s", cr.sealedN, cr.sealedN == 1 and "" or "s", favorText(cr.lo, cr.hi))
      return { map = intake.map, x = intake.x, y = intake.y, prio = 56, kind = "gear", key = "gear:intake",
        title = "Turn in crates: " .. intake.name, head = "Turn in crates: " .. intake.name,
        act = format("Talk to %s: %s", intake.name, what) }
    end
  end
  local favor = self:Favor()
  for _, gl in ipairs(self:Goals()) do
    local p = gl.pick
    local v = p.how == "craft" and not p.known and not p.planHeld and p.plan and p.plan.vendor
    local cost = p.plan and p.plan.cost
    if v and v.map and (not v.favor or not cost or (favor and favor >= cost.amount)) then
      local d = yards(map, px, py, v.map, v.x, v.y)
      if d and d <= K.ERRAND_YD then
        local name = p.plan.name or ("plans: " .. p.name)
        return { map = v.map, x = v.x, y = v.y, prio = 56, kind = "gear", key = "gear:plan:" .. tostring(p.plan.item),
          prof = p.prof, -- #52: the professions tile shows this profession while it's the errand
          title = "Buy plans: " .. tostring(v.name), head = "Buy plans: " .. tostring(v.name),
          act = format("Talk to %s: buy %s%s", tostring(v.name), name,
            (v.favor and cost) and format(" (%d of %d favor)", cost.amount, favor or 0) or "") }
      end
    end
  end
  return nil
end

---------------------------------------------------------------------------
-- Events and /dr gear
---------------------------------------------------------------------------
local favorBefore, favorLast, favorStep -- pending turn-in; last value seen; the last change {gain, t}
local function dirty() Gear.cache = nil end
-- #183: and for the memos that rest on the goals (Craft.Memo.Key adds Gear.gen): spec, talents, Favor
local function moved() Gear.cache, Gear.gen = nil, Gear.gen + 1 end
for _, e in ipairs({ "BAG_UPDATE_DELAYED", "SKILL_LINES_CHANGED", "TRADE_SKILL_LIST_UPDATE" }) do
  DR:On(e, DR.Safe("gear " .. e, dirty))
end
for _, e in ipairs({ "PLAYER_SPECIALIZATION_CHANGED", "CHARACTER_POINTS_CHANGED" }) do
  DR:On(e, DR.Safe("gear " .. e, moved))
end
-- #183: PLAYER_EQUIPMENT_CHANGED fires once per slot of a gear swap (917 to 1,297 API calls a fire in the #178
-- review): the goals are dropped once, EQUIP_DEBOUNCE s after the last one
do
  local EQUIP_DEBOUNCE = 0.3
  Gear.EQUIP_DEBOUNCE = EQUIP_DEBOUNCE
  local lastT, pending = 0, false
  local function settle()
    local left = EQUIP_DEBOUNCE - ((GetTime and GetTime() or 0) - lastT)
    if left > 0.001 and C_Timer and C_Timer.After then
      C_Timer.After(left, DR.Safe("gear equipment", settle))
      return
    end
    pending = false
    Gear.equipGen = Gear.equipGen + 1
    dirty()
  end
  DR:On("PLAYER_EQUIPMENT_CHANGED", DR.Safe("gear PLAYER_EQUIPMENT_CHANGED", function()
    lastT = GetTime and GetTime() or 0
    if pending then return end
    if not (C_Timer and C_Timer.After) then return settle() end
    pending = true
    C_Timer.After(EQUIP_DEBOUNCE, DR.Safe("gear equipment", settle))
  end))
end
DR:On("PLAYER_LEVEL_UP", DR.Safe("gear level", function() Gear.index = nil; dirty() end))
DR:On("MERCHANT_SHOW", DR.Safe("gear merchant", function() Gear:LearnMerchant() end))
-- A crate turn-in: remember how much Favor its quest gave (the currency update may come first).
local function learnFavor(q, gain)
  local g = saved()
  if g and q and gain and gain > 0 then g.favorByQuest[q] = gain end
end
DR:On("QUEST_TURNED_IN", DR.Safe("gear turn-in", function(_, q)
  q = num(q)
  if not (q and SEALED_QUEST[q]) then return end
  local now = GetTime and GetTime() or 0
  if favorStep and now - favorStep.t <= 2 then learnFavor(q, favorStep.gain); favorStep = nil; return end
  favorBefore = { q = q, n = Gear:Favor() or favorLast }
end))
DR:On("CURRENCY_DISPLAY_UPDATE", DR.Safe("gear favor", function()
  moved()
  local n = Gear:Favor()
  if n and favorLast and n > favorLast then favorStep = { gain = n - favorLast, t = GetTime and GetTime() or 0 } end
  if n then favorLast = n end
  local b = favorBefore
  if not b then return end
  favorBefore = nil
  if b.n and n then learnFavor(b.q, n - b.n) end
end))

DR.commands = DR.commands or {}
DR.commands.gear = function()
  local say = function(m) DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffDingRush|r gear: " .. m) end
  local goals = Gear:Goals()
  local favor = Gear:Favor()
  say(format("%s; spec %s, level %d, %s %s", tostring(Gear.status or "?"), tostring(Gear:Spec() or "?"),
    myLevel(), FAVOR_NAME, favor and tostring(favor) or "unknown"))
  if #goals == 0 then say("no reachable upgrade found") end
  for i, gl in ipairs(goals) do
    if i > 6 then break end
    say(Gear.GoalText(gl))
    local v = Gear.VariantText(gl)
    if v then say("  " .. v) end
    if gl.later then say(format("  later: %s #%d (%s)", gl.later.name, gl.later.rank, gl.later.why)) end
  end
  local ok, cl = pcall(crateLine, goals)
  if ok and cl then say(cl) end
end
