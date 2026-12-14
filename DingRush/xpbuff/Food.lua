-- DingRush XP buffs, part 3: XP food (cook or buy), COOK steps and the events.
local _, DR = ...
local XB = DR.XPBuff
local format, floor, min, tonumber = string.format, math.floor, math.min, tonumber
local tostring, type = tostring, type
local P, store, inCombat, itemName = XB._.P, XB._.store, XB._.inCombat, XB._.itemName
local durText = XB._.durText

-- #78 XP food: cook it, buy it on the AH, or skip it (the planner's choice, route.xpFood; COOK steps).
do
  local function route() return DR.Nav and DR.Nav.route end
  local function money(c)
    if DR.Budget and DR.Budget.Money then return DR.Budget.Money(c) end
    return format("%dc", floor(tonumber(c) or 0))
  end

  -- {[food item] = {raw item IDs}}: KNOWN's raw and the route's cook.raw
  function XB.RawLists()
    local out = {}
    for _, k in pairs(XB.KNOWN) do
      if k.item and type(k.raw) == "table" then out[k.item] = k.raw end
    end
    local r = route()
    for _, f in ipairs(type(r) == "table" and type(r.xpFood) == "table" and r.xpFood or {}) do
      local c = type(f.cook) == "table" and f.cook or nil
      if tonumber(f.item) and c and type(c.raw) == "table" and #c.raw > 0 then out[tonumber(f.item)] = c.raw end
    end
    return out
  end

  local function pctOf(f)
    local p = tonumber(f.pct) or 0
    return (p == floor(p)) and format("%d", p) or format("%.1f", p)
  end

  -- "Cook 6 Boiled Clams at the fire ahead (+5% for 90 min)"
  function XB:CookText(s)
    local n = tonumber(s.count) or 1
    local d = durText(n * (tonumber(s.dur) or 900))
    return format("Cook %d %s at the fire ahead (+%s%%%s)", n, tostring(s.name or "food"), pctOf(s),
      d and (" for " .. d) or "")
  end

  -- How many of an item are in the bags (the last scan for XP food, else C_Item / GetItemCount).
  local function have(id)
    if XB.counts[id] then return XB.counts[id] end
    if XB.rawSet and XB.rawSet[id] then return (XB.raw and XB.raw[id]) or 0 end -- the last scan's raw counts
    local f = (C_Item and C_Item.GetItemCount) or GetItemCount
    local ok, v = pcall(function() return f and f(id) end)
    v = ok and P(v) or nil
    return type(v) == "number" and v or 0
  end

  XB.cookStart = setmetatable({}, { __mode = "k" }) -- COOK step -> {count, t} when it became current
  -- Done when the food in the bags rose by the step's count since it became current, or nothing is left to cook.
  function XB:CookDone(s, isCurrent)
    local id = tonumber(s.item)
    if not id then return true end
    local st = self.cookStart[s]
    if not st then
      if not isCurrent then return false end
      st = { count = have(id), t = GetTime() }
      self.cookStart[s] = st
    end
    if have(id) >= st.count + (tonumber(s.count) or 1) then return true end
    -- nothing left to cook from (the raw is gone): the step can't be done any more
    local raw = type(s.raw) == "table" and s.raw or (XB.RawLists()[id] or {})
    local left = 0
    for _, r in ipairs(raw) do left = left + have(tonumber(r) or 0) end
    return #raw > 0 and left == 0 and GetTime() - st.t >= 5
  end

  -- Hover lines of a COOK step / tip.
  function XB:CookTip(s)
    local out = { { title = format("Cook %s", tostring(s.name or "food")) } }
    out[#out + 1] = { "Makes", format("%d (+%s%% %s, %s each)", tonumber(s.count) or 1, pctOf(s),
      s.scope == "kills" and "kill XP" or "XP", durText(s.dur) or "15 min") }
    local raw = type(s.raw) == "table" and s.raw or {}
    if #raw > 0 then
      local parts = {}
      for _, r in ipairs(raw) do parts[#parts + 1] = format("%s %d", itemName(r) or ("item " .. r), have(r)) end
      out[#out + 1] = { "In the bags", table.concat(parts, ", ") }
    end
    for _, g in ipairs(type(s.reagents) == "table" and s.reagents or {}) do
      local id = tonumber(g.item or g[1])
      if id then out[#out + 1] = { "Vendor", format("%s x%d", itemName(id) or ("item " .. id), (tonumber(g.n or g[2]) or 1) * (tonumber(s.count) or 1)) } end
    end
    if (tonumber(s.cost) or 0) > 0 then out[#out + 1] = { "Costs", money(s.cost) } end
    if (tonumber(s.skillups) or 0) > 0 then out[#out + 1] = { "Cooking", format("~%s skill-ups", tostring(s.skillups)) } end
    out[#out + 1] = "No fire near? Basic Campfire makes one from Simple Wood."
    return out
  end

  -- At the AH: "Buy 10 Boiled Clams on the AH (2s): +5% kill XP" while the price now (Craft.AHPrice) is no more than
  -- one is worth to the plan (buy.maxPrice); {text, tip, id}.
  function XB:FoodOffer(Nav)
    if not self.atAH or inCombat() then return nil end
    local r = Nav and Nav.route or route()
    for _, f in ipairs(type(r) == "table" and type(r.xpFood) == "table" and r.xpFood or {}) do
      local b = type(f.buy) == "table" and f.buy or nil
      local id = tonumber(f.item)
      if b and id and (tonumber(b.n) or 0) > 0 and have(id) < (tonumber(f.uses) or 0) + (tonumber(b.n) or 0) then
        local price, from = nil, nil
        if DR.Craft and DR.Craft.AHPrice then
          local ok, v, src = pcall(DR.Craft.AHPrice, id)
          if ok then price, from = tonumber(v), src end
        end
        price = price or tonumber(b.price)
        local worth = tonumber(b.maxPrice)
        if price and (not worth or price <= worth) then
          local n = tonumber(b.n) or 1
          local text = format("Buy %d %s on the AH (%s): +%s%% %s", n, tostring(f.name or itemName(id) or "food"),
            money(price * n), pctOf(f), f.scope == "kills" and "kill XP" or "XP")
          local tip = { { title = format("Buy %s", tostring(f.name or "food")) },
            { "Price now", format("%s each (%s)", money(price), tostring(from or b.src or "plan")) } }
          if worth then tip[#tip + 1] = { "Worth up to", money(worth) .. " each" } end
          tip[#tip + 1] = { "Gives", format("+%s%% %s for %s each", pctOf(f), f.scope == "kills" and "kill XP" or "XP",
            durText(f.dur) or "15 min") }
          if (tonumber(f.have) or 0) > 0 then tip[#tip + 1] = { "In the bags", tostring(have(id)) } end
          tip[#tip + 1] = "The planner prices XP against gold with the budget's lambda."
          if DR.Advice then pcall(DR.Advice, DR, "buy", "xpfood:buy:" .. id, text, { item = id }) end
          return { text = text, tip = tip, id = id }
        end
      end
    end
    return nil
  end

  -- A COOK step ahead (within the next few steps, not the current one): the heads-up for the rotation.
  function XB:FoodTips(Nav)
    local out = {}
    local n = DingRushLog and DingRushLog.nav
    if not (Nav and Nav.steps and n and n.step) then return out end
    for i = n.step + 1, math.min(#Nav.steps, n.step + 4) do
      local s = Nav.steps[i]
      if s and s.type == "COOK" then out[#out + 1] = { text = self:CookText(s), tip = self:CookTip(s), step = s } end
    end
    return out
  end

  DR:On("AUCTION_HOUSE_SHOW", function() XB.atAH = true end)
  DR:On("AUCTION_HOUSE_CLOSED", function() XB.atAH = nil end)
end

-- Events
local HEARTH_SPELL = 8690
DR:On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if P(unit) ~= "player" then return end
  if P(spellID) == HEARTH_SPELL then XB.hearthT = GetTime() end
end)
DR:On("BAG_UPDATE_DELAYED", function() XB.dirty = true end)
DR:On("UNIT_AURA", function(_, unit) if P(unit) == "player" then XB.dirty = true end end)
DR:On("PLAYER_REGEN_DISABLED", function()
  local N = DR.Nav
  local cur = N and N.Current and N:Current()
  if cur and cur.type == "BUFF" and N.flags then N.flags.fought = true end
end)
DR:On("PLAYER_REGEN_ENABLED", function()
  XB.dirty = true
  if XB.pending then XB:ApplyButton() end
end)
DR:On("PLAYER_LOGOUT", function()
  -- what's still up: the planner starts with it (buff time pauses while logged out)
  for id, rec in pairs(store() or {}) do
    local left = XB.aurasOk and XB:Left(id) or nil
    rec.left = (left and left > 0 and left < math.huge) and floor(left) or nil
  end
end)
