-- DingRush account, part 2: what the main needs, who it asks, and the helper's list.
local _, DR = ...
local A = DR.Account
local format, floor, max, min = string.format, math.floor, math.max, math.min
local tonumber, tostring, type, ipairs = tonumber, tostring, type, ipairs
local pairs, pcall, tsort, K = pairs, pcall, table.sort, A.K
local num, myLevel = DR.U.num, DR.U.level
local now, money, mins, myKey = A._.now, A._.money, A._.mins, A._.myKey
local myName, tagOf, stock, db = A._.myName, A._.tagOf, A._.stock, A._.db
local readSlots, readSpare = A._.readSlots, A._.readSpare

-- What the main needs: {gold = copper short, bags = slots to fill, why}, the largest of the plan's reserve, the
-- budget's milestone within NEAR_LEVELS and the first purchase the plan is short for. G defaults to A.PlanGold().
function A.Need(G)
  if G == nil then G = A.PlanGold() end
  local have = num(GetMoney and GetMoney()) or 0
  local gold, why = 0, {}
  local Nd = DR.Nodes
  if Nd and Nd.Reserve then
    local ok, total = pcall(Nd.Reserve)
    total = ok and num(total) or 0
    if total > have then gold, why = total - have, { format("the plan's buys ahead %s", money(total)) } end
  end
  local N, B = DR.Nav, DR.Budget
  local okB, st = pcall(function() return B and B.Status and N and B:Status(N.route) end)
  if okB and type(st) == "table" and st.need then
    local b = B.Data(N.route)
    local lvl = B.Level and B.Level() or myLevel()
    if b and lvl and lvl >= (num(b.target.level) or 99) - K.NEAR_LEVELS and st.need - have > gold then
      gold, why = st.need - have, { format("%s %s", B.Name(b), money(st.need)) }
    end
  end
  if G and DR.Model and DR.Model.GoldPrice then
    local ok, _, info = pcall(DR.Model.GoldPrice, G, 0)
    if ok and type(info) == "table" and info.status == "short" and (info.gap or 0) > gold then
      gold, why = info.gap, { "the plan's next purchase" }
    end
  end
  local bags = 0
  if myLevel() <= K.BAG_LEVEL then
    local s = readSlots()
    local cap = num(_G.NUM_BAG_SLOTS) or 4
    if s and s.equipped < cap then bags = cap - s.equipped end
  end
  return { gold = max(0, floor(gold)), bags = bags, why = why }
end

local function openState(r)
  return type(r) == "table" and (r.state == nil or r.state == "open" or r.state == "sent")
    and now() - (tonumber(r.t) or 0) < K.REQ_DAYS * 86400
end

-- The main asks each helper for what its snapshot can fill: gold (less KEEP, at least MIN_GOLD) and spare bags. An
-- open or sent request counts against the need; a "cannot" holds until the helper's snapshot is newer. What no helper
-- fills stays in the plan. -> {asked = {{to, gold, bags, state}}, gold, bags (unfilled), need}
function A.Ask(G, force)
  local d, key = db(), myKey()
  if not (d and key) then return nil end
  local t = GetTime and GetTime() or 0
  if not force and A.askT and t - A.askT < K.ASK_SEC and not G then return A.lastAsk end
  A.askT = t
  local need = A.Need(G)
  local gold, bags = need.gold, need.bags
  local asked = {}
  local helpers = A.Helpers()
  -- open requests first: they cover part of the need
  for _, h in ipairs(helpers) do
    local r = d.requests[h.key]
    if openState(r) and r.fromKey == key then
      gold, bags = gold - (num(r.gold) or 0), bags - (num(r.bags) or 0)
      asked[#asked + 1] = { to = h.to, gold = r.gold, bags = r.bags, state = r.state }
    end
  end
  for _, h in ipairs(helpers) do
    local r = d.requests[h.key]
    local busy = openState(r) and r.fromKey == key
    local cannot = type(r) == "table" and r.state == "cannot" and r.fromKey == key
      and (num(r.cannotT) or 0) >= (num(stock()[h.key] and stock()[h.key].moneyT) or 0)
      and (num(r.cannotT) or 0) >= (num(stock()[h.key] and stock()[h.key].slotsT) or 0)
    if not busy and not cannot and (gold > 0 or bags > 0) then
      local g = (h.money and gold > 0) and min(gold, h.money - K.KEEP) or 0
      if g < K.MIN_GOLD then g = 0 end
      local b = (bags > 0) and min(bags, h.spareBags) or 0
      if g > 0 or b > 0 then
        d.requests[h.key] = { fromKey = key, from = myName(), to = h.to, gold = floor(g), bags = b, t = now(), state = "open",
          level = myLevel() }
        gold, bags = gold - g, bags - b
        asked[#asked + 1] = { to = h.to, gold = floor(g), bags = b, state = "open" }
      elseif r and r.fromKey == key and r.state == "open" then
        d.requests[h.key] = nil
      end
    end
  end
  A.lastAsk = { asked = asked, gold = max(0, floor(gold)), bags = max(0, bags), need = need }
  -- #484: what no helper sends, a helper that has the recipe may make (bags/account/Craft.lua), when that costs least
  if A.CraftAsk then
    local okC, v = pcall(function() return A.CraftAsk(A.CraftNeeds(max(0, bags))) end)
    A.lastAsk.crafts = okC and v or nil
  end
  return A.lastAsk
end

-- what the helpers are expected to send: {gold, bags} of the requests open or sent from this character
function A.Help()
  local d, key = db(), myKey()
  local gold, bags = 0, 0
  if d then
    for _, r in pairs(d.requests) do
      if openState(r) and r.fromKey == key then gold, bags = gold + (num(r.gold) or 0), bags + (num(r.bags) or 0) end
    end
  end
  return { gold = gold, bags = bags }
end

-- new #88: the gold record of the plan in hand (Plan.GoldG: an Atlas plan's, its mount at 40), or nil.
function A.PlanGold()
  local Pl = DR.Plan
  local ok, G = pcall(function() return Pl and Pl.GoldG and Pl.GoldG() end)
  return ok and type(G) == "table" and G or nil
end

-- Model.GoldPrice with the helpers' gold in hand: each purchase's projected gold is that much higher, so a purchase
-- the help covers falls to the floor price and one it does not cover is priced as before (the fallback). G and t as
-- Model.GoldPrice's; seconds per copper, the purchase's parts.
function A.GoldPrice(G, t)
  local M = DR.Model
  if not (M and M.GoldPrice) then return nil end
  local h = A.Help().gold
  if h <= 0 or type(G) ~= "table" then return M.GoldPrice(G, t) end
  local c = {}
  for k, v in pairs(G) do c[k] = v end
  c.purchases = {}
  for i, P in ipairs(G.purchases or {}) do
    local q = {}
    for k, v in pairs(P) do q[k] = v end
    q.gold = (num(P.gold) or 0) + h
    c.purchases[i] = q
  end
  return M.GoldPrice(c, t)
end

-- the helper's list
local function parts(gold, bags)
  local p = {}
  if (gold or 0) > 0 then p[#p + 1] = money(gold) end
  if (bags or 0) > 0 then p[#p + 1] = format("%d bag%s", bags, bags == 1 and "" or "s") end
  return table.concat(p, " and ")
end
A.Parts = parts

-- The request to this character from its main, checked against what it has now -> {from, to, gold, bags, items =
-- {{bag, slot, id}}, asked = {gold, bags}, sec, key, text, lines} or nil. One it cannot fill at all is marked
-- "cannot" (the main plans without it): nil, A.cannot = {from, text}.
function A.Mine()
  local d, key = db(), myKey()
  local r = d and key and d.requests[key]
  if not (openState(r) and r.state ~= "sent") then return nil end
  if not A.IsMainOwn(r) then return nil end
  local have = num(GetMoney and GetMoney()) or 0
  local g = min(num(r.gold) or 0, have - K.KEEP)
  if g < K.MIN_GOLD then g = 0 end
  local items, n = {}, 0
  local want = num(r.bags) or 0
  if want > 0 then
    local ids = {}
    for id in pairs(readSpare()) do ids[#ids + 1] = id end
    tsort(ids)
    local sp = readSpare()
    for _, id in ipairs(ids) do
      for _, pos in ipairs(sp[id].list) do
        if n < want then n = n + 1; items[#items + 1] = { bag = pos.bag, slot = pos.slot, id = id } end
      end
    end
  end
  local asked = { gold = num(r.gold) or 0, bags = want }
  if g == 0 and n == 0 then
    r.state, r.cannotT = "cannot", now()
    A.cannot = { from = r.from, text = format("%s asked this character for %s; it has %s and no spare bag, so there is nothing to send. "
      .. "%s plans without it.", tostring(r.from), parts(asked.gold, asked.bags), money(have), tostring(r.from)) }
    return nil, A.cannot
  end
  local ft, mt = tagOf(r.fromKey), tagOf(key)
  local to = (ft == "" or ft == mt) and r.from or (tostring(r.from) .. "-" .. ft)
  local out = { from = r.from, to = to, gold = g, bags = n, items = items, asked = asked, sec = K.ROUND_SEC, key = key }
  out.text = format("%s needs %s (%s)", tostring(r.from), parts(g, n), mins(K.ROUND_SEC))
  out.lines = { format("Helper list for %s: send %s (about %s).", tostring(r.from), parts(g, n), mins(K.ROUND_SEC)) }
  if g > 0 then
    out.lines[#out.lines + 1] = format("  gold: %s asked, you have %s, send %s%s", money(asked.gold), money(have), money(g),
      g < asked.gold and " (all you can spare)" or "")
  elseif asked.gold > 0 then
    out.lines[#out.lines + 1] = format("  gold: %s asked, you have %s: none to send", money(asked.gold), money(have))
  end
  if want > 0 then
    out.lines[#out.lines + 1] = format("  bags: %d of %d asked%s", n, want, n < want and " (the rest stays in the plan)" or "")
  end
  out.lines[#out.lines + 1] = "  At a mailbox the tip row sends it (your click), or /dr account send."
  return out
end

-- the requester is one of this account's characters (a request in the table is trusted only from them)
function A.IsMainOwn(r)
  local st = stock()
  return type(r) == "table" and st ~= nil and type(st[r.fromKey]) == "table" and A.IsOwn(r.from)
end

A._.parts = parts
