-- The Atlas plan's tools (new #88): the mount, XP food, First Aid, the Sleeping Bag (#485) and potions (#554), priced by
-- their payback on the plan's re-time;
-- the gold record and the price of gold.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Plan = DR.Plan
local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local format, ipairs, pairs, type, tonumber, tostring = string.format, ipairs, pairs, type, tonumber, tostring
-- the earlier parts' locals (Plan._)
local K, levelNow, cur, rt, arith = Plan._.K, Plan._.levelNow, Plan._.cur, Plan._.rt, Plan._.arith
local retimeCtx = Plan._.retimeCtx
-- DESIGN-V6 5.7 (#88, #106): a tool is planned when Retime(without) - Retime(with) - seconds to get it - copper x
-- the price of gold beats 5.3's margin, its switch (Moves.K) is on and its advice key ("tool:mount", ...) is not refused.
-- The mount's copper costs the wait for it (in `with`): it is the purchase the price of gold is for.
Plan.TOOLS = { "mount", "xpFood", "firstAid", "bag", "potion" }
Plan.TOOL_KEY = { mount = "tool:mount", xpFood = "tool:food", firstAid = "tool:aid", bag = "tool:bag", potion = "tool:potion" }
Plan.TOOL_NAME = { mount = "Mount", xpFood = "XP food", firstAid = "First Aid", bag = "Sleeping Bag", potion = "Potions" }
local TOOL_KEY = Plan.TOOL_KEY

-- A tool's switch and its advice key: on unless switched off or refused.
function Plan.ToolOn(id)
  local Mv = DR.Moves
  if not (Mv and Mv.On) then return id == "mount" end
  return Mv.On(id, TOOL_KEY[id]) and true or false
end

-- you ride already (the travel model has seen your mount's speed)
local function hasMount()
  local COST = DR.Replan and DR.Replan.COST
  return COST and COST.mount ~= nil and true or false
end

-- #485: the Cozy Sleeping Bag is in your bags (XPBuff's last scan, or its record)
local function hasBag(item)
  local XB = DR.XPBuff
  if XB and type(XB.counts) == "table" and (tonumber(XB.counts[item]) or 0) > 0 then return true end
  local live = type(_G.DingRushLog) == "table" and type(DingRushLog.live) == "table" and DingRushLog.live
  for _, r in pairs(live and type(live.xpBuffs) == "table" and live.xpBuffs or NO_LIST) do
    if type(r) == "table" and r.kind == "bag" and (tonumber(r.count) or 0) > 0 then return true end
  end
  return false
end

local function money()
  local f = _G.GetMoney
  if not f then return 0 end
  local ok, v = pcall(f)
  return ok and tonumber(DR.Plain and DR.Plain(v) or v) or 0
end

-- The gold record of a plan (Model.GoldPrice's G) from level on: your planner route's budget when it has one, else the
-- plan's own (your copper, its seconds per level at Model.TOOLS.NET an hour, the mount at 40 as its purchase).
-- -> G (G.from "route" | "plan"), the purchase P (nil: none ahead), the gold for the mount at 40
function Plan.GoldRecord(p, level, secs)
  local M = DR.Model
  if not (M and M.TOOLS) then return nil end
  local T = M.TOOLS
  local own = DR.ForChar and DR.ForChar(_G.DingRushRoutes) or nil
  local b = type(own) == "table" and type(own.budget) == "table" and own.budget or nil
  local tg, inc = b and type(b.target) == "table" and b.target, b and type(b.income) == "table" and b.income
  if tg and inc and tonumber(tg.need) and tonumber(tg.gold) then
    local Lr = tonumber(b.level0) or level
    local G = { from = "route", route = { quest = tonumber(inc.quest) or 0, loot = tonumber(inc.loot) or 0, level = Lr,
      hours = 0 }, upkeep = { food = (tonumber(inc.upkeep) or 0) + (tonumber(inc.train) or 0), level = Lr } }
    local P = { level = tonumber(tg.level) or T.MOUNT.level, need = tonumber(tg.need), gold = tonumber(tg.gold),
      sd = tonumber(tg.sd) or 0, kind = "riding", t = 0 }
    G.purchases = (tonumber(tg.level) or 0) >= level and { P } or {}
    -- (the mount's gold: the projection less the training bought on the way; the mount comes before dual spec)
    return G, G.purchases[1], P.gold - (tonumber(tg.train) or 0) - (tonumber(tg.owed) or 0)
  end
  local G = { from = "plan", route = { quest = 0, loot = T.NET, level = T.NET_LEVEL, hours = 0 }, upkeep = {} }
  local need = M.MountCost(p and p.class)
  local L40 = T.MOUNT.level
  if need <= 0 or level >= L40 + 1 or hasMount() then G.purchases = {} return G, nil, nil end
  local gold = money()
  for l = floor(level), L40 - 1 do
    local s = tonumber(secs and secs[l]) or 0
    if s > 0 then gold = gold + max(0, M.GoldNet(G, l)) * s / 3600 end
  end
  local P = { level = L40, need = need, gold = floor(gold + 0.5), sd = 0, kind = "riding",
    milestones = { { "riding", need } }, t = 0 }
  G.purchases = { P }
  return G, P, P.gold
end

-- #779: the gold the epic mount at 60 holds from have (copper) at level, with its parts; 0 with no goal wanted, the
-- epic owned, or at 60 with its gold. Your gold record's income (Plan.GoldRecord), Value.LevelSec a level, the mail-in
-- setting (before 60 only). -> reserve, info or nil
function Plan.GoalReserve(level, have)
  local M, Nv = DR.Model, DR.Nav
  if not (M and M.GoalReserve and DR.Pref and DR.Pref("epicMount") == true) then return 0, nil end
  if Nv and Nv.MountFactor and (tonumber((Nv:MountFactor())) or 0) >= 2 then return 0, nil end
  level = min(tonumber(level) or levelNow(), M.GOAL.LEVEL)
  local cls = _G.UnitClass and select(2, _G.UnitClass("player")) or nil
  local G = Plan.GoldRecord({ class = cls }, level)
  if not G then return 0, nil end
  local V, T, at60 = DR.Value, DR.Train, level >= M.GOAL.LEVEL
  local train = T and T.Owed and tonumber((T:Owed(level, M.GOAL.LEVEL - 1))) or 0 -- the ranks on the way to 60
  have = tonumber(have) or money()
  local r, gi = M.GoalReserve({ level = level, have = have, cls = cls, priority = DR.Pref("goldPriority"),
    mailIn = at60 and 0 or (tonumber(DR.Pref("mailIn")) or 0) * M.GOLD.GOLD, secs = V and V.LevelSec, train = train }, G)
  if at60 and have >= gi.need then return 0, nil end
  return r, gi
end

-- The gold record Plan.Tools made last for the plan in hand (Account.Need's default, new #89), or nil.
function Plan.GoldG()
  local p = Plan.Get()
  if p and rt.toolGFor == p then return rt.toolG end
  return nil
end

-- The helpers' gold (new #89: A.Help, the requests open or sent from this character)
local function helpGold()
  local A = DR.Account
  if not (A and A.Help) then return 0 end
  local ok, h = pcall(A.Help)
  return ok and type(h) == "table" and tonumber(h.gold) or 0
end

-- The margin of a tool (5.3's): K.marginSec + sum of e_k x |seconds_k with - seconds_k without|, x K.toolMargin.
local function toolMargin(p, a, b)
  local e = type(p.atlas) == "table" and type(p.atlas.e) == "table" and p.atlas.e or {}
  local m = K.marginSec
  for _, k in ipairs({ "travel", "kill", "fixed", "grind" }) do
    m = m + (tonumber(e[k]) or K.kindErr) * abs((a.S[k] or 0) - (b.S[k] or 0))
  end
  return m * (tonumber(K.toolMargin) or 1)
end

-- #484: one XP food's seconds and copper from its cheapest source: bought (Model.FoodCost), or made by the main or
-- a helper with the recipe (Account.CraftFood). lam: seconds a copper. -> eat, copper, source ("buy" | "self" | "helper" | "mail")
function Plan.FoodPrice(lam)
  local eat, cop = DR.Model.FoodCost()
  local A = DR.Account
  local e1, c1, s1 = eat, cop, "buy"
  if A and A.CraftFood then
    local ok, e2, c2, src = pcall(A.CraftFood, lam)
    if ok and e2 and c2 then e1, c1, s1 = e2, c2, src end -- (CraftFood prices buying at the live auction price)
  end
  -- #483: your helper buys a stack and mails it, the pick-up in place of the visit (when it costs you fewer seconds)
  local MK, T = DR.Market, DR.Model.TOOLS
  local per = MK and MK.FoodMailSec and T and MK.FoodMailSec(cop, T.FOOD.stack)
  if per and T.FOOD.eat + per + cop * (lam or 0) < e1 + c1 * (lam or 0) then return T.FOOD.eat + per, cop, "mail" end
  return e1, c1, s1
end

-- #554: one potion's seconds to get: its share of a buy on the path (POTION.buy over the stack), or your helper buys a
-- stack and mails it (MarketBuy.FoodMailSec: the errand over the stack) when that costs you fewer. -> s, source
function Plan.PotionPrice(copper)
  local PO = DR.Model.TOOLS.POTION
  local own = PO.buy / max(1, PO.stack)
  local MK = DR.Market
  local per = MK and MK.FoodMailSec and MK.FoodMailSec(copper, PO.stack)
  if per and per < own then return per, "mail" end
  return own, "buy"
end

-- #554: the potions a plan drinks and their copper, from its seconds per level with them and without (r.lv)
local function potionsOf(lv0, lv1, cls)
  local n, cop = 0, 0
  for l, s in pairs(lv0 or NO_LIST) do
    local d = s - (tonumber(lv1 and lv1[l]) or s)
    local u = d > 0 and DR.Model.PotionAt(l, cls)
    if u then n, cop = n + d / u.save, cop + d / u.save * u.copper end
  end
  return n, cop
end

local function hrs(sec) return format("%.1f h", (tonumber(sec) or 0) / 3600) end

-- The tools of an Atlas plan at your level -> p.tools, or nil (no numbers to price with). From Plan.Ladder in the plan's
-- coroutine; pause (nil: at once) after each re-time. Kept until the level, the stay or the build changes.
function Plan.Tools(p, level, pause)
  if not (arith(p) and DR.PlanSearch and DR.Model and DR.Model.TOOLS) then return nil end
  level = level or levelNow()
  local tl = type(p.tools) == "table" and p.tools or nil
  if tl and tl.at == floor(level) and tl.cur == p.cur and tl.build == p.srcMade and (tl.help or 0) == helpGold() then
    return tl
  end
  local PS, M = DR.PlanSearch, DR.Model
  local T = M.TOOLS
  local tick = (pause and Plan.Slicer) and Plan.Slicer(pause) or function() end
  -- (where the re-times start, and your party and factors: read once, each re-time its own copy)
  local f0 = Plan.AtlasFrom(p, level)
  f0.f, f0.spec, f0.pf, f0.party, f0.mate = retimeCtx()
  local function from(extra)
    local f = {}
    for k, v in pairs(f0) do f[k] = v end
    f.pause = pause and tick or nil
    for k, v in pairs(extra or NO_LIST) do f[k] = v end
    return f
  end
  local r0 = PS.Retime(p.atlas, from({ lv = true }))
  tick()
  local help = helpGold()
  local out = { at = floor(level), cur = p.cur, build = p.srcMade, help = help, list = {} }
  -- the gold: the record, the gap at 40 after your helpers' gold, the price
  local G, P, at40 = Plan.GoldRecord(p, level, r0.lv)
  rt.toolG, rt.toolGFor = G, p
  local A = DR.Account
  local lam
  if G then
    local okA, l = pcall(function() return (A and A.GoldPrice) and A.GoldPrice(G, 0) or M.GoldPrice(G, 0) end)
    lam = okA and tonumber(l) or nil
  end
  local floorLam = M.GoldFloor(G or {}, level)
  if not lam or lam <= 0 then lam = floorLam end
  out.lam = floor(lam * 10000 + 0.5) / 10000
  -- the mount's gap: its copper less the gold for it at 40 and your helpers' (a class mount costs none)
  local mcost = M.MountCost(p.class)
  local gap = (P and mcost > 0) and (mcost - (at40 or 0) - help) or 0
  out.gold = G and { from = G.from, need = P and P.need or 0, mount = mcost, at40 = at40 and floor(at40 + 0.5),
    help = help, gap = floor(max(0, gap) + 0.5), net40 = floor(M.GoldNet(G, T.MOUNT.level) + 0.5), have = money() } or nil
  -- the mount
  local mt = { id = "mount", key = TOOL_KEY.mount, from = T.MOUNT.level }
  if hasMount() or level >= 60 then
    mt.why, mt.done = hasMount() and "you ride already" or "level 60", true
  else
    local Lm = T.MOUNT.level
    if gap > 0 and G then Lm = M.MountLevel(G, gap, max(level, T.MOUNT.level), r0.lv) end
    mt.at = floor(Lm * 100 + 0.5) / 100
    local with = r0
    if Lm > T.MOUNT.level + 1e-9 then with = PS.Retime(p.atlas, from({ mount = Lm })); tick() end
    local without = PS.Retime(p.atlas, from({ mount = 61 }))
    tick()
    mt.with, mt.without = floor(with.mean + 0.5), floor(without.mean + 0.5)
    mt.get, mt.copper = T.MOUNT.trip, mcost
    -- (its copper costs the wait for its gold, which is in `with`: the mount is the purchase the price of gold is for)
    mt.payback = floor(without.mean - with.mean - mt.get + 0.5)
    mt.margin = floor(toolMargin(p, with, without) + 0.5)
    mt.late = floor(with.mean - r0.mean + 0.5)
    mt.short = floor(max(0, gap) + 0.5)
    -- #185: the funded variant: fund.save = the seconds the funded mount (at 40) takes off 60 against the plan as it
    -- stands (still short), or what your helpers' gold took off (in hand)
    if mt.short > 0 then
      mt.fund = { save = mt.late, short = mt.short }
    elseif help > 0 and mcost > 0 and G then
      local gap0 = mcost - (at40 or 0)
      if gap0 > 0 then
        local L0 = M.MountLevel(G, gap0, max(level, T.MOUNT.level), r0.lv)
        if L0 > Lm + 1e-9 then
          local w0 = PS.Retime(p.atlas, from({ mount = L0 })); tick()
          mt.fund = { save = floor(w0.mean - with.mean + 0.5), helped = true }
        end
      end
    end
    if mt.fund and mt.fund.save <= 0 then mt.fund = nil end
  end
  out.list.mount = mt
  -- XP food
  local fd = { id = "xpFood", key = TOOL_KEY.xpFood, from = max(T.FOOD.level, floor(level)) }
  if level >= 60 then fd.why = "level 60" else
    local eat, cop, src = Plan.FoodPrice(lam)
    local food = { from = fd.from, pct = T.FOOD.pct, dur = T.FOOD.dur, eat = T.FOOD.eat, cost = eat + cop * lam }
    local with = PS.Retime(p.atlas, from({ food = food }))
    tick()
    local n = tonumber(with.foods) or 0
    fd.foods, fd.source = floor(n + 0.5), src
    fd.with, fd.without = floor(with.mean + 0.5), floor(r0.mean + 0.5)
    fd.get = floor(n * (eat - T.FOOD.eat) + 0.5)
    fd.copper = floor(n * cop + 0.5)
    fd.payback = floor(r0.mean - with.mean - fd.get - fd.copper * lam + 0.5)
    fd.margin = floor(toolMargin(p, with, r0) + 0.5)
  end
  out.list.xpFood = fd
  -- First Aid
  local A2 = T.FIRST_AID
  local fa = { id = "firstAid", key = TOOL_KEY.firstAid, from = max(A2.level, floor(level)) }
  if not A2.HEALTH[p.class or ""] then fa.why = "your class heals itself between fights"
  elseif level >= 60 then fa.why = "level 60" else
    local with = PS.Retime(p.atlas, from({ aid = fa.from }))
    tick()
    fa.with, fa.without = floor(with.mean + 0.5), floor(r0.mean + 0.5)
    fa.get, fa.copper = A2.TRAIN, A2.COPPER
    fa.payback = floor(r0.mean - with.mean - fa.get - fa.copper * lam + 0.5)
    fa.margin = floor(toolMargin(p, with, r0) + 0.5)
  end
  out.list.firstAid = fa
  -- #485 the Cozy Sleeping Bag: its chain once (none when the bag is in your bags), then its buff from there
  local B = T.BAG
  local have = hasBag(B.item)
  local bg = { id = "bag", key = TOOL_KEY.bag, from = have and floor(level) or max(B.level, floor(level)), have = have or nil }
  if level >= 60 then bg.why = "level 60" else
    local with = PS.Retime(p.atlas, from({ bag = { from = bg.from, pct = B.pct, dur = B.dur, setup = B.setup,
      kills = B.kills } }))
    tick()
    bg.with, bg.without = floor(with.mean + 0.5), floor(r0.mean + 0.5)
    bg.get, bg.copper = have and 0 or B.chain, 0
    bg.payback = floor(r0.mean - with.mean - bg.get + 0.5)
    bg.margin = floor(toolMargin(p, with, r0) + 0.5)
  end
  out.list.bag = bg
  -- #554 potions: the class's kind and rank by level (Model.PotionAt), bought on the path or mailed by your helper
  local PO = T.POTION
  local pt = { id = "potion", key = TOOL_KEY.potion, from = max(PO.level, floor(level)) }
  local u0
  for l = pt.from, 59 do
    u0 = M.PotionAt(l, p.class)
    if u0 then pt.from = l break end
  end
  if level >= 60 then pt.why = "level 60"
  elseif not u0 then pt.why = "no potion priced for your class" else
    local per, src = Plan.PotionPrice(u0.copper)
    local with = PS.Retime(p.atlas, from({ lv = true, pot = { from = pt.from, buy = per, lam = lam } }))
    tick()
    local n, cop = potionsOf(r0.lv, with.lv, p.class)
    pt.potions, pt.source, pt.item, pt.name, pt.price = floor(n + 0.5), src, u0.item, u0.name, u0.copper
    pt.with, pt.without = floor(with.mean + 0.5), floor(r0.mean + 0.5)
    pt.get, pt.copper = floor(n * per + 0.5), floor(cop + 0.5)
    pt.payback = floor(r0.mean - with.mean - pt.get - pt.copper * lam + 0.5)
    pt.margin = floor(toolMargin(p, with, r0) + 0.5)
  end
  out.list.potion = pt
  for _, id in ipairs(Plan.TOOLS) do
    local t = out.list[id]
    t.pays = (t.payback or 0) > (t.margin or 0)
    t.on = t.pays and Plan.ToolOn(id) or false
    t.refused = (DR.Moves and DR.Moves.Refused and DR.Moves.Refused(TOOL_KEY[id])) or nil
    if t.done then t.on = true end
  end
  p.tools = out
  return out
end

-- The tools' on and off again from their switches and keys (a tool's line clicked on the Plan page), no re-time.
function Plan.ToolRecheck(p)
  local tl = type(p) == "table" and type(p.tools) == "table" and p.tools.list
  if not tl then return nil end
  for _, id in ipairs(Plan.TOOLS) do
    local t = tl[id]
    if type(t) == "table" and not t.done then
      t.on = t.pays and Plan.ToolOn(id) or false
      t.refused = (DR.Moves and DR.Moves.Refused and DR.Moves.Refused(TOOL_KEY[id])) or nil
    end
  end
  return tl
end

-- One tool's line for the Plan page and /dr plan tools, or nil.
function Plan.ToolText(t, gold)
  if type(t) ~= "table" then return nil end
  local name = Plan.TOOL_NAME[t.id] or tostring(t.id)
  if t.why then return format("%s: %s", name, t.why) end
  if not t.payback then return nil end
  local state = t.on and "in the plan" or (t.pays and (t.refused and "pays, but you turned it off"
    or "pays, but its switch is off") or "not worth it")
  local what
  if t.id == "mount" then
    local cost = (t.copper or 0) > 0 and (DR.Budget and DR.Budget.Money and DR.Budget.Money(t.copper) or (t.copper .. "c"))
      or "free (class mount)"
    if (t.short or 0) > 0 then
      local short = DR.Budget and DR.Budget.Money and DR.Budget.Money(t.short) or (t.short .. "c")
      what = format("%s, %s short at 40: bought at %s, 60 comes ~%s later than with the gold at 40", cost, short,
        t.at and t.at <= 60 and format("%.1f", t.at) or "never", hrs(t.late))
    else
      what = format("%s at %s", cost, t.at and format("%.0f", t.at) or "40")
    end
  elseif t.id == "bag" then
    local T = DR.Model and DR.Model.TOOLS
    local pct = T and T.BAG.pct * 100 or 3
    what = t.have and format("in your bags, +%d %% quest XP from level %d", pct, t.from or 0)
      or format("its quest chain from level %d, then +%d %% quest XP", t.from or 0, pct)
  elseif t.id == "potion" then
    what = format("~%d potions from level %d (%s first)%s", t.potions or 0, t.from or 0, tostring(t.name or "?"),
      t.source == "mail" and ", bought and mailed by your helper" or ", bought on the way")
  elseif t.id == "xpFood" then
    what = format("~%d foods from level %d (+5 %% kill XP)%s", t.foods or 0, t.from or 0,
      ({ helper = ", cooked by your helper", self = ", cooked by you", mail = ", bought and mailed by your helper" })[t.source or ""] or "")
  else
    what = format("bandages from level %d", t.from or 0)
  end
  return format("%s: %s; saves %s for %s and %s (net %+.1f h): %s", name, what, hrs((t.without or 0) - (t.with or 0)),
    hrs(t.get), DR.Budget and DR.Budget.Money and DR.Budget.Money(t.copper or 0) or tostring(t.copper or 0),
    (t.payback or 0) / 3600, state)
end

-- #185: the funded mount's one line (the Plan page, /dr plan tools), or nil when no gold is missing or in from helpers.
function Plan.FundText(p)
  local tl = type(p) == "table" and type(p.tools) == "table" and p.tools.list
  local f = tl and tl.mount and tl.mount.fund
  if type(f) ~= "table" then return nil end
  local M = DR.Budget and DR.Budget.Money
  if f.helped then
    return format("Mount funded by your helpers' gold: 60 comes ~%s sooner than without it.", hrs(f.save))
  end
  return format("With the mount funded (%s to find), 60 would come ~%s sooner.",
    M and M(f.short) or (f.short .. "c"), hrs(f.save))
end

-- What the plan holds for the harness's world to play: {mount = level, noMount, food = {from, pct, dur, eat, buy,
-- stack}, aid = {from, train}, bag = {from, pct, dur, setup, kills, chain}, pot = {from, buy, lam}} of the tools on, or nil.
function Plan.ToolPlay(p)
  local tl = type(p) == "table" and type(p.tools) == "table" and p.tools.list
  if not tl then return nil end
  local T = DR.Model and DR.Model.TOOLS
  local out = {}
  if tl.mount and tl.mount.on and not tl.mount.done then out.mount = tl.mount.at end
  if tl.mount and not tl.mount.on then out.noMount = true end
  if T and tl.xpFood and tl.xpFood.on then
    out.food = { from = tl.xpFood.from, pct = T.FOOD.pct, dur = T.FOOD.dur, eat = T.FOOD.eat, buy = T.FOOD.buy,
      stack = T.FOOD.stack }
  end
  if T and tl.firstAid and tl.firstAid.on then out.aid = { from = tl.firstAid.from, train = T.FIRST_AID.TRAIN } end
  local b = tl.bag
  if T and b and b.on then
    out.bag = { from = b.from, pct = T.BAG.pct, dur = T.BAG.dur, setup = T.BAG.setup, kills = T.BAG.kills, chain = b.get or 0 }
  end
  local pt = tl.potion -- #554 (buy: s a potion; the world plays the kill cycle x Model.PotionF)
  if T and pt and pt.on and (pt.potions or 0) > 0 then
    out.pot = { from = pt.from, buy = (pt.get or 0) / pt.potions, lam = p.tools.lam or 0 }
  end
  return out
end

-- The price of gold, seconds a copper (DESIGN-V6 4): your planner route's budget price, else (new #88) the plan's own
-- gold record's (Plan.Tools), else the model's floor -> {sec, from ("budget", "floor"), by ("route" | "plan"), gap}
local goldPrice
function Plan.GoldPrice(p, level)
  local g = goldPrice(p, level)
  -- #779: the epic mount at 60 short of the gold you have prices gold at its late price when that is dearer
  local _, gi = Plan.GoalReserve(level)
  if gi and g and gi.lam > (g.sec or 0) then return { sec = floor(gi.lam * 10000 + 0.5) / 10000, from = "goal" } end
  return g
end
function goldPrice(p, level)
  local own = DR.ForChar and DR.ForChar(_G.DingRushRoutes) or nil
  local b = type(own) == "table" and type(own.budget) == "table" and own.budget or nil
  local lam = b and tonumber(b.lambda)
  if lam and lam > 0 then return { sec = lam, from = "budget", by = "route" } end
  local tl = type(p) == "table" and type(p.tools) == "table" and p.tools or nil
  if tl and tonumber(tl.lam) and tl.gold then
    local short = (tonumber(tl.gold.gap) or 0) > 0
    return { sec = tl.lam, from = short and "budget" or "floor", by = "plan", gap = tl.gold.gap }
  end
  local M = DR.Model
  local fl = M and M.GoldFloor and M.GoldFloor({}, level or levelNow())
  return fl and { sec = floor(fl * 10000 + 0.5) / 10000, from = "floor" } or nil
end
