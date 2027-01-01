-- Replan (#1503): what a quest pays besides its own XP, in seconds to 60, for the price that may leave it
-- (Plan.K.dropByPrice): its money, a reward you would wear, the quests it opens; and the quests no price drops.
local _, DR = ...
local Replan = DR.Replan
local NO_LIST = {}
local floor, max, min = math.floor, math.max, math.min
local format, tonumber, type, pairs, ipairs, pcall = string.format, tonumber, type, pairs, ipairs, pcall
local K, L, V6, pause = Replan._.K, Replan._.L, Replan._.V6, Replan._.pause
local facts, status, detail = Replan._.facts, Replan._.status, Replan._.detail
local GUARD, HUNT, qget = Replan._.GUARD, Replan._.HUNT, Replan._.qget
local nearestOf, travelSec = Replan._.nearestOf, Replan._.travelSec

local Worth = {}
V6.Worth = Worth
-- status answers that open with levels alone (the follow-up is worth its XP then too)
local OPENS = { level = true, hard = true }
local PAIRS = { finger = true, trinket = true } -- two of them are worn

---------------------------------------------------------------- what the data says
-- ";key=value;" text -> value
local function packed(text, key) return text and text:match(";" .. key .. "=([^;]*)") or nil end

-- DR.QuestPayData lives in the GPL plugin DingRush_Rep, loaded on first use; without it a quest pays its XP and what was seen
local tried
local function payData(key)
  if not (DR.QuestPayData or tried) then
    tried = true
    local load = C_AddOns and C_AddOns.LoadAddOn
    if load then DR.Perf.Load(load, "DingRush_Rep") end
  end
  return DR.QuestPayData and DR.QuestPayData[key]
end

-- The copper q pays
function Worth.Money(q)
  return tonumber(packed(payData("money"), q)) or 0
end

-- The gear q pays: the choices seen at its giver (DingRushDB.qrewards), else the data's
function Worth.Items(q)
  local seen = type(DingRushDB) == "table" and type(DingRushDB.qrewards) == "table" and DingRushDB.qrewards[q]
  if type(seen) == "table" then return seen end
  local out = {}
  for id in (packed(payData("gear"), q) or ""):gmatch("%d+") do out[#out + 1] = tonumber(id) end
  return out
end

-- The best piece q pays over what you wear, priced as a dungeon's reward is (Dungeon.Upgrade, Dungeon.GearGxp: the kills
-- it quickens). -> {gxp, item, slot} or nil, true while an item's data is on its way
function Worth.Gear(q)
  local D = DR.Dungeon
  if not (D and D.Upgrade and D.GearGxp) then return nil end
  local call = DR.GearRank and DR.GearRank.PcallY or pcall
  local best, waits
  for _, id in ipairs(Worth.Items(q)) do
    local was = D.pause
    D.pause = pause -- (the model's goals end a slice of this build: DR.GearRank.PcallY passes the yield on)
    local ok, up = call(D.Upgrade, id)
    D.pause = was
    if not ok then DR:Error("quest worth", up); up = nil end
    local gxp = up and D.GearGxp(up)
    if gxp and gxp > 0 and (not best or gxp > best.gxp) then best = { gxp = gxp, item = id, slot = up.slot } end
    local cached = C_Item and C_Item.IsItemDataCachedByID
    if not up and cached and DR.Plain(cached(id)) == false and D.ItemAsk and D.ItemAsk(id) then waits = true end
    pause()
  end
  return best, waits
end

---------------------------------------------------------------- the quests no price drops
local attune -- {[q] = what its line opens}: the built-in attunement and key plans of your side
local function attuneOf(q)
  if not attune then
    attune = {}
    local side = (UnitFactionGroup and UnitFactionGroup("player")) == "Horde" and "H" or "A"
    for _, p in ipairs(DR.AttunePlans or NO_LIST) do
      if p.available ~= false and p.side:find(side, 1, true) then
        for _, s in ipairs(p.v.steps) do
          if s.q then attune[s.q] = attune[s.q] or p.unlocks end
          for _, x in ipairs(s.quests or NO_LIST) do attune[x] = attune[x] or p.unlocks end
        end
      end
    end
  end
  return attune[q]
end

-- Why q stays at any price: a plan you ticked needs it, it opens a dungeon or raid, it is a class quest (their option on). nil: priced
function Worth.Keep(q, beside)
  if beside[q] then return "for " .. tostring(beside[q]) end
  local a = attuneOf(q)
  if a then return "it opens " .. a end
  if (tonumber(qget("QuestDB", q, "requiredClasses")) or 0) ~= 0 and not (DR.Pref and DR.Pref("classQuests") == false) then
    return "a class quest"
  end
  return nil
end

---------------------------------------------------------------- the quests it opens
-- The quests that follow q: its next in chain and those whose prerequisite it is, of your race and class
local function followers(q, f)
  local idx = L.index
  if idx and not idx.after then idx.after = V6.Followers() end
  local out, seen = {}, {}
  local function add(x)
    if x and x > 0 and not seen[x] then seen[x] = true; out[#out + 1] = x end
  end
  add(f and tonumber(f.nxt))
  for _, x in ipairs(idx and idx.after[q] or NO_LIST) do add(x) end
  return out
end

-- One follow-up's own seconds: what it pays less what it costs from where the quest before it ends (memo: a level's)
local memo = { made = nil, of = {} }
function Worth.Own(q, f, from, level, lam)
  local m = memo.of[q]
  if m == nil then
    m = false
    local g = nearestOf(f.sb, from)
    local okR = not (DR.Goto and DR.Goto.RaceOk) or DR.Goto.RaceOk(q)
    if g and okR then
      local lv = max(level, f.req or 0)
      local c = detail({ q = q, f = f, g = g }, g, lv)
      if c.t and (c.xp or 0) > 0 and GUARD.Gate(c, lv) then
        m = { sec = c.sec + travelSec(from, g), xp = c.val, t = c.t, money = Worth.Money(q), gear = Worth.Gear(q) }
      end
    end
    memo.of[q] = m
    pause()
  end
  if not m then return nil end
  return (m.xp + (m.gear and m.gear.gxp or 0)) / lam + DR.Plan.CopperSec(m.money, level, "nodes") * Worth.GoldShare("nodes") - m.sec, m.t
end

-- DR.Plan's gold price is the plan's own when its switch is on, else the time value at the design's share (Value KAPPA_PLAN)
function Worth.GoldShare(who) return DR.Plan.PriceOn(who) and 1 or DR.Value.K.KAPPA_PLAN end

-- The net worth of what q opens: each follow-up's own, HUNT.CHAIN_W of it a link, never under 0 (you may stop there);
-- one that waits for more quests than this gives each its share. inPlan: those the line prices itself. -> seconds, the first quest
function Worth.Chain(q, f, from, level, lam, inPlan, depth, seen)
  local N, Pl = DR.Nav, DR.Plan
  local sum, first, n = 0, nil, 0
  for _, x in ipairs(from and followers(q, f) or NO_LIST) do
    if n >= V6.LIFT.CHAIN_N then break end
    if not (seen[x] or inPlan[x] or N.InLog(x) or N.TurnedIn(x)) then
      seen[x] = true
      local fx = facts(x)
      local unheld = Pl.rt.unheld
      Pl.rt.unheld = true
      local st, needs = nil, nil
      if fx then st, needs = status(x, fx, level) end
      Pl.rt.unheld = unheld
      local later = st == "later" and type(needs) == "table"
      if fx and (st == "now" or later or OPENS[needs]) then
        n = n + 1
        local waits = 1
        for _, p in ipairs(later and needs.all or NO_LIST) do if p ~= q then waits = waits + 1 end end
        local net, t = Worth.Own(x, fx, from, level, lam)
        if net then
          local on = depth > 1 and Worth.Chain(x, fx, t, level, lam, inPlan, depth - 1, seen) or 0
          local v = HUNT.CHAIN_W * (net + on) / waits
          if v > 0 then sum, first = sum + v, first or x end
        end
      end
    end
  end
  return sum, first
end

---------------------------------------------------------------- against grinding
-- What a quest is held against (Plan.K.dropGrind): the plan's bid for XP, never less than grinding that XP takes at this
-- level (the last stays' bid falls near 0, and every quest would go with it). -> lam (XP a second), tail (Search.Stage)
function Worth.Against(level, lam, tail)
  local g = DR.Plan.K.dropGrind and tonumber(DR.Plan.GrindRate(level, (select(2, UnitClass("player")))))
  if not (g and g > 0 and lam * g > 1) then return lam, tail end
  local t0 = tail(0)
  return 1 / g, function(x) return x > 0 and max(0, min(tail(x), t0 - x * g)) or tail(x) end
end

---------------------------------------------------------------- into the line's items
-- Puts each quest's pay on its turn-in (it.v, seconds: the search and its cut read it) and marks those that stay (it.must).
-- One piece a slot counts: the best of the line's. -> v6s.pay = {[q] = {money, gear, item, chain, opens, keep}} (seconds)
function Worth.Price(items, level, v6s, lam)
  lam = tonumber(lam) or v6s and tonumber(v6s.lam)
  if not (lam and lam > 0) then return nil end
  local lv = floor(level)
  if memo.lv ~= lv or memo.at ~= L.index then memo = { lv = lv, at = L.index, of = {} } end
  local beside = {}
  for _, w in ipairs(DR.Beside and DR.Beside.Quests() or NO_LIST) do beside[w.q] = w.name end
  local pay, slots, needOf, turn = {}, {}, {}, {}
  for _, it in ipairs(items) do
    local q = it.q
    if q and it.rank then
      for _, p in ipairs(it.needs or NO_LIST) do needOf[q] = needOf[q] or {}; needOf[q][p] = true end
    end
    if q and it.rank == 3 and not it.hold and not it.run then turn[q] = it end
  end
  local list = {}
  for q in pairs(turn) do list[#list + 1] = q end
  table.sort(list)
  for _, q in ipairs(list) do
    local e = { money = DR.Plan.CopperSec(Worth.Money(q), level, "nodes") * Worth.GoldShare("nodes"), keep = Worth.Keep(q, beside) }
    local g, waits = Worth.Gear(q)
    if waits then e.keep = e.keep or "its reward's data is on the way" end
    if g then
      e.gxp, e.item = g.gxp, g.item
      local s = not PAIRS[g.slot] and g.slot
      local b = s and slots[s]
      if s and (not b or g.gxp > pay[b].gxp) then slots[s] = q end
      e.slot = s or nil
    end
    pay[q] = e
  end
  for _, q in ipairs(list) do
    local it, e = turn[q], pay[q]
    e.gear = e.gxp and (not e.slot or slots[e.slot] == q) and e.gxp / lam or 0
    e.chain, e.opens = Worth.Chain(q, facts(q), it.pos, level, lam, turn, V6.LIFT.CHAIN_N, { [q] = true })
    e.sec = e.money + e.gear + e.chain
    if e.sec > 0 then it.v = (it.v or 0) + e.sec end
  end
  -- what a quest that stays needs stays too
  local must, todo = {}, {}
  for _, q in ipairs(list) do if pay[q].keep then must[q] = true; todo[#todo + 1] = q end end
  while #todo > 0 do
    local q = table.remove(todo)
    for p in pairs(needOf[q] or NO_LIST) do
      if not must[p] then
        must[p] = true
        if pay[p] then pay[p].keep = "the quest after it stays"; todo[#todo + 1] = p end
      end
    end
  end
  for _, it in ipairs(items) do if it.q and must[it.q] and not it.opt then it.must = true end end
  v6s.pay = v6s.pay or {}
  for q, e in pairs(pay) do v6s.pay[q] = e end
  return pay
end

-- "also counted: ~4 min in money, ~12 min by Sword of Zeal, ~6 min by what it opens" (nil: nothing but XP)
function Worth.Text(e)
  if not e then return nil end
  local function mins(sec) return format("~%d min", max(1, floor(sec / 60 + 0.5))) end
  local out = {}
  if e.money >= 30 then out[#out + 1] = mins(e.money) .. " in money" end
  if e.gear >= 30 then out[#out + 1] = mins(e.gear) .. " by " .. tostring(DR.Dungeon.ItemName(e.item) or "its reward") end
  if e.chain >= 30 then out[#out + 1] = mins(e.chain) .. " by " .. (DR.Nav.QuestName and DR.Nav.QuestName(e.opens) or "what it opens") end
  if #out == 0 then return e.keep end
  return (e.keep and e.keep .. "; " or "") .. "also counted: " .. table.concat(out, ", ")
end
