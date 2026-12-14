-- The one price of XP and of gold (#262, docs/ALGORITHM.md 4.2): every reader of an XP rate or a copper price asks
-- here and names its group. With the group's Plan.K switch on it gets the plan's price; off, today's rate unchanged.
-- Today's rates (Value.Lam0, Value.LamRoute, Value.CopperPerSec, Value.CopperSec, Value.Mu) are read only here.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Plan = DR.Plan
local type, tonumber, tostring, ipairs, floor, pcall = type, tonumber, tostring, ipairs, math.floor, pcall

-- A reader group's switch in Plan.K; all off by default (today's rates).
Plan.PRICE_SWITCH = {
  router = "xpRouter",  -- XP: the live router's lambda (Replan levelLam), the time to level, the outlook's prior
  side = "xpSide",      -- XP: the slow and grey gates' rate (at the ask), the gathering offers' rate (at the bid)
  buff = "xpBuff",      -- XP: XP food's rate before your pace is measured
  nodes = "goldNodes",  -- gold: the node builders (town stops, market and gear buys), the moves, the dungeon offer
  craft = "goldCraft",  -- gold: the crafting advisor, Value's skill and bundle pricers, the router's craft costs
  offers = "goldOffers", -- gold: gathering and fishing loot, the fishing pole
  buys = "goldBuys",    -- gold: training fees and utility, the death advice's repair
  room = "goldRoom",    -- gold: the bag room's destroy price
}
Plan.PRICE_GROUPS = { "router", "side", "buff", "nodes", "craft", "offers", "buys", "room" }
-- an XP group's rate with its switch off: "level" (Value.Lam0, a level in 8 + 5 x level minutes) or "route"
-- (Value.LamRoute, the live line's rate)
local XP_TODAY = { router = "level", side = "route", buff = "level" }
Plan.PRICE_XP = XP_TODAY

-- Is group who on the plan's price?
function Plan.PriceOn(who)
  local k = Plan.PRICE_SWITCH[who]
  local K = Plan.K
  return k ~= nil and type(K) == "table" and K[k] == true
end

---------------------------------------------------------------------------------------------------- XP
-- The plan's bid and ask at level (Plan.XPSec), kept while the plan, its stay, the stay's tail and the priced end stay.
local memo = {}
local function bidAsk(level)
  local p = Plan.Get and Plan.Get() or nil
  if type(p) ~= "table" then return Plan.XPSec(level, false) end
  local i = p.cur
  local tl = i and type(p.tail) == "table" and p.tail[i] or nil
  local e = Plan.PricedEnd and Plan.PricedEnd(p) or nil
  local m = memo
  if m.p == p and m.i == i and m.tl == tl and m.e == e and m.lv == level and m.made == p.made then
    return m.bid, m.ask, m.from
  end
  local bid, ask, from = Plan.XPSec(level, p)
  m.p, m.i, m.tl, m.e, m.lv, m.made, m.bid, m.ask, m.from = p, i, tl, e, level, p.made, bid, ask, from
  return bid, ask, from
end
function Plan.PriceReset() memo = {} end

-- XP a second group who prices with -> rate, from. On: 1 / the bid at level (use "ask": 1 / the ask), from Plan.XPSec
-- ("tail": the Atlas plan's tail; "plan": a route plan's tail points; "grind": no plan, the grind at your level). A
-- price of 0 (a flat tail) keeps today's rate. Off: today's, "level" (Value.Lam0 with xpMax) or "route".
function Plan.XPRate(level, who, use, xpMax)
  level = tonumber(level)
  if Plan.PriceOn(who) and Plan.XPSec then
    local bid, ask, from = bidAsk(level)
    local s = tonumber(use == "ask" and ask or bid)
    if s and s > 0 then return 1 / s, from end
  end
  local V = DR.Value
  if XP_TODAY[who] == "route" then return V.LamRoute(level), "route" end
  return V.Lam0(level, xpMax), "level"
end

-- Gold: seconds a copper by the plan: its price of gold (eta.gold, Plan.GoldPrice: your route's budget, the plan's gold
-- record), else Plan.GoldPrice's floor at level; a price of 0 (after the last purchase) reads the floor: a copper still
-- buys a repair. -> sec, from ("budget" | "floor") or nil.
function Plan.GoldSec(level)
  local p = Plan.Get and Plan.Get() or nil
  local g = type(p) == "table" and type(p.eta) == "table" and p.eta.gold or nil
  local s = type(g) == "table" and tonumber(g.sec) or nil
  if s and s > 0 then return s, g.from end
  g = Plan.GoldPrice and Plan.GoldPrice(nil, tonumber(level)) or nil
  s = type(g) == "table" and tonumber(g.sec) or nil
  if s and s > 0 then return s, g.from end
  return nil
end

-- The copper a second of your time is worth for group who -> copper/s, from. On: 1 / Plan.GoldSec. Off: today's,
-- Value.CopperPerSec(level, lo, kappa) ("time": your time's value, 100 copper a minute at 25, x2 per 10 levels).
function Plan.CopperPerSec(level, who, lo, kappa)
  if Plan.PriceOn(who or "nodes") then
    local s, from = Plan.GoldSec(level)
    if s then return 1 / s, from end
  end
  return DR.Value.CopperPerSec(level, lo, kappa), "time"
end

-- copper as seconds for group who. On: copper x Plan.GoldSec (no kappa: the plan's price is in seconds already).
-- Off: Value.CopperSec(copper, level, perMin, kappa).
function Plan.CopperSec(copper, level, who, perMin, kappa)
  if Plan.PriceOn(who) then
    local s = Plan.GoldSec(level)
    if s then return (tonumber(copper) or 0) * s end
  end
  return DR.Value.CopperSec(copper, level, perMin, kappa)
end

-- Seconds a copper for group who (mu). On: Plan.GoldSec. Off: Value.Mu(level, kappa).
function Plan.Mu(level, who, kappa)
  if Plan.PriceOn(who) then
    local s = Plan.GoldSec(level)
    if s then return s end
  end
  return DR.Value.Mu(level, kappa)
end

---------------------------------------------------------------------------------------------------- in use
-- The prices each group uses now, for the Plan page: {xp = {{who, sec (an XP), from, on}...}, gold = {{who, sec (a
-- copper), from, on}...}} in Plan.PRICE_GROUPS order. The gates' group shows its ask, the others the bid.
function Plan.PricesInUse(level)
  level = tonumber(level) or (Plan.LevelNow and Plan.LevelNow()) or 1
  local L = floor(level)
  local out = { xp = {}, gold = {} }
  for _, who in ipairs(Plan.PRICE_GROUPS) do
    local on = Plan.PriceOn(who)
    if XP_TODAY[who] then
      local use = who == "side" and "ask" or "bid"
      local ok, r, from = pcall(Plan.XPRate, L, who, use)
      if ok and tonumber(r) and r > 0 then out.xp[#out.xp + 1] = { who = who, sec = 1 / r, from = from, on = on, use = use } end
    else
      local ok, s, from = pcall(Plan.Mu, L, who)
      if ok and tonumber(s) then
        if on then from = select(2, Plan.GoldSec(L)) or "time" else from = "time" end
        out.gold[#out.gold + 1] = { who = who, sec = s, from = from, on = on }
      end
    end
  end
  return out
end

-- The groups of PricesInUse rows with one source and one value, in order: {{sec, from, on, whos = {who...}}...}.
function Plan.PriceGroups(rows, digits)
  local out, at = {}, {}
  local f = 10 ^ (digits or 3)
  for _, r in ipairs(rows or NO_LIST) do
    local key = tostring(r.from) .. ":" .. tostring(floor(r.sec * f + 0.5))
    local g = at[key]
    if not g then
      g = { sec = r.sec, from = r.from, on = r.on, whos = {} }
      at[key] = g
      out[#out + 1] = g
    end
    g.whos[#g.whos + 1] = r.who
  end
  return out
end
