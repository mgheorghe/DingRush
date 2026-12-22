-- DingRush account, part 4 (#484): a crafting helper. An own alt that already has the profession and the recipe
-- (its snapshot as last seen) makes the main's bags, XP food or bandages, priced against buying them or the main
-- making them. An alt that would first have to be skilled up is never offered (owner, 6 Dec).
local _, DR = ...
local A = DR.Account
local format, floor, max = string.format, math.floor, math.max
local tonumber, tostring, type, ipairs, pairs, pcall = tonumber, tostring, type, ipairs, pairs, pcall
local K, num = A.K, DR.U.num
local now, mins, myKey, myName = A._.now, A._.mins, A._.myKey, A._.myName
local stock, db, tagOf = A._.stock, A._.db, A._.tagOf

A.CK = {
  CAST_SEC = 2,   -- one craft's cast on the helper or the main (ESTIMATE)
  BUY_SEC = 180,  -- the main's visit to an auction house for it (Model.TOOLS.FOOD.buy, ESTIMATE)
  AID_N = 20,     -- bandages asked at a time
}
local CK = A.CK

-- What a helper can make for the main: the product, its profession, the skill and the mats of one craft.
A.CRAFT = {
  { kind = "bag", id = 4238, name = "Linen Bag", prof = "Tailoring", skill = 45, mats = { [2996] = 3, [2320] = 3 } },
  { kind = "food", id = 5525, name = "Boiled Clams", prof = "Cooking", skill = 50, mats = { [5503] = 1, [159] = 1 } },
  { kind = "aid", id = 1251, name = "Linen Bandage", prof = "First Aid", skill = 1, mats = { [2589] = 1 } },
  { kind = "aid", id = 2581, name = "Heavy Linen Bandage", prof = "First Aid", skill = 40, mats = { [2589] = 2 } },
  { kind = "aid", id = 3530, name = "Wool Bandage", prof = "First Aid", skill = 80, mats = { [2592] = 1 } },
  { kind = "aid", id = 3531, name = "Heavy Wool Bandage", prof = "First Aid", skill = 115, mats = { [2592] = 2 } },
  { kind = "aid", id = 6450, name = "Silk Bandage", prof = "First Aid", skill = 150, mats = { [4306] = 1 } },
  { kind = "aid", id = 6451, name = "Heavy Silk Bandage", prof = "First Aid", skill = 180, mats = { [4306] = 2 } },
  { kind = "aid", id = 8544, name = "Mageweave Bandage", prof = "First Aid", skill = 210, mats = { [4338] = 1 } },
  { kind = "aid", id = 8545, name = "Heavy Mageweave Bandage", prof = "First Aid", skill = 240, mats = { [4338] = 2 } },
  { kind = "aid", id = 14529, name = "Runecloth Bandage", prof = "First Aid", skill = 260, mats = { [14047] = 1 } },
  { kind = "aid", id = 14530, name = "Heavy Runecloth Bandage", prof = "First Aid", skill = 290, mats = { [14047] = 2 } },
}
local MAT_NAME = { [2996] = "Bolt of Linen Cloth", [2320] = "Coarse Thread", [5503] = "Clam Meat",
  [159] = "Refreshing Spring Water", [2589] = "Linen Cloth", [2592] = "Wool Cloth", [4306] = "Silk Cloth",
  [4338] = "Mageweave Cloth", [14047] = "Runecloth" }

function A.CraftRow(name)
  for _, r in ipairs(A.CRAFT) do if r.name == name then return r end end
  return nil
end

local function knowsIn(recipes, row)
  local b = type(recipes) == "table" and recipes[row.prof]
  if type(b) ~= "table" then return false end
  if num(b.skill) and num(b.skill) < row.skill then return false end
  if type(b.names) == "table" then return b.names[row.name] == true end
  for _, r in pairs(type(b.recipes) == "table" and b.recipes or {}) do -- (the main's own scan: DingRushLog.recipes)
    if type(r) == "table" and r.name == row.name and r.learned ~= false then return true end
  end
  return false
end

-- The first helper (A.Helpers' order) whose snapshot has row's profession and recipe, or nil.
function A.CraftHelper(row)
  local st = stock()
  for _, h in ipairs(A.Helpers()) do
    local e = st and st[h.key]
    if type(e) == "table" and knowsIn(e.recipes, row) then return h end
  end
  return nil
end

local function mainKnows(row)
  local lg = type(DingRushLog) == "table" and DingRushLog.recipes
  return knowsIn(lg, row)
end

-- one of an item, in copper: a vendor's price, else the auction house's, else nil
local function copperOf(id)
  local C = DR.Craft
  local v = C and C.VendorPrice and num(C.VendorPrice(id))
  if v and v > 0 then return v end
  v = C and C.AHPrice and num((C.AHPrice(id)))
  return v and v > 0 and v or nil
end

local function matsCopper(row)
  local c = 0
  for id, n in pairs(row.mats) do
    local p = copperOf(id)
    if not p then return nil end
    c = c + p * n
  end
  return c
end

-- n of row at lam seconds a copper: {n, mats (one craft's copper), helper, buy, self (seconds, nil: not possible),
-- best ("helper" | "buy" | "self"), h}. The helper pays the log-over and the casts; the main pays the casts.
function A.CraftPrice(row, n, lam, h)
  n, lam = max(1, floor(num(n) or 1)), num(lam) or 0
  if h == nil then h = A.CraftHelper(row) end
  local mats = matsCopper(row)
  local out = { n = n, mats = mats, h = h or nil }
  if mats and h then out.helper = mats * n * lam + K.ROUND_SEC + CK.CAST_SEC * n end
  if mats and mainKnows(row) then out.self = mats * n * lam + CK.CAST_SEC * n end
  local C = DR.Craft
  local buy = C and C.AHPrice and num((C.AHPrice(row.id)))
  if buy and buy > 0 then out.buy = buy * n * lam + CK.BUY_SEC end
  for _, k in ipairs({ "self", "buy", "helper" }) do -- (a tie goes to the main's own hands)
    if out[k] and (not out.best or out[k] < out[out.best]) then out.best = k end
  end
  return out
end

-- the price of gold, seconds a copper (Plan.GoldPrice), else the model's floor
local function lamNow()
  local Pl = DR.Plan
  local ok, g = pcall(function() return Pl and Pl.GoldPrice and Pl.GoldPrice(Pl.Get and Pl.Get(), DR.U.level()) end)
  return ok and type(g) == "table" and num(g.sec) or 0
end

local function craftsDb()
  local d = db()
  if d and type(d.crafts) ~= "table" then d.crafts = {} end
  return d
end
local function openReq(r)
  return type(r) == "table" and r.state == "open" and now() - (num(r.t) or 0) < K.REQ_DAYS * 86400
end

-- What the main needs made: {bags = n, food = n, aid = {n, skill}} from the plan's tools (XP food and First Aid on)
-- and the bags no helper sends (bags: A.Ask's unfilled).
function A.CraftNeeds(bags)
  local out = { bags = bags or 0 }
  local Pl, T = DR.Plan, DR.Model and DR.Model.TOOLS
  local ok, p = pcall(function() return Pl and Pl.Get and Pl.Get() end)
  local tl = ok and type(p) == "table" and type(p.tools) == "table" and p.tools.list or {}
  local count = _G.GetItemCount
  local have = function(id) local okC, c = pcall(count or function() return 0 end, id) return okC and num(c) or 0 end
  if T and type(tl.xpFood) == "table" and tl.xpFood.on and have(5525) < T.FOOD.stack / 2 then
    out.food = T.FOOD.stack - have(5525)
  end
  local fa = type(DingRushLog) == "table" and type(DingRushLog.recipes) == "table" and DingRushLog.recipes["First Aid"]
  if type(tl.firstAid) == "table" and tl.firstAid.on and type(fa) == "table" and num(fa.skill) then
    out.aid = { n = CK.AID_N, skill = num(fa.skill) }
  end
  return out
end

-- The main's needs priced and, when a helper's craft is the cheapest, asked of it (one open request per helper; an
-- open one keeps its time). needs: A.CraftNeeds'; lam: seconds a copper. -> {{kind, row, n, price}} the verdicts.
function A.CraftAsk(needs, lam)
  local d, key = craftsDb(), myKey()
  if not (d and key and type(needs) == "table") then return {} end
  lam = lam or lamNow()
  local want = {}
  if (num(needs.bags) or 0) > 0 then want[#want + 1] = { row = A.CraftRow("Linen Bag"), n = needs.bags } end
  if (num(needs.food) or 0) > 0 then want[#want + 1] = { row = A.CraftRow("Boiled Clams"), n = needs.food } end
  local aid = type(needs.aid) == "table" and needs.aid
  if aid and (num(aid.n) or 0) > 0 then
    local best -- the best bandage the main's First Aid uses that a helper makes
    for _, r in ipairs(A.CRAFT) do
      if r.kind == "aid" and r.skill <= (num(aid.skill) or 0) and A.CraftHelper(r) then best = r end
    end
    if best then want[#want + 1] = { row = best, n = aid.n } end
  end
  local out = {}
  for _, w in ipairs(want) do
    local pr = A.CraftPrice(w.row, w.n, lam)
    out[#out + 1] = { kind = w.row.kind, row = w.row, n = pr.n, price = pr }
    local h = pr.h
    if pr.best == "helper" and h then
      local r = d.crafts[h.key]
      if not (openReq(r) and r.fromKey == key) then
        r = { fromKey = key, from = myName(), to = h.to, t = now(), state = "open", list = {} }
        d.crafts[h.key] = r
      end
      local found
      for _, it in ipairs(r.list) do if it.id == w.row.id then found = it end end
      if not found then
        r.list[#r.list + 1] = { id = w.row.id, name = w.row.name, kind = w.row.kind, n = pr.n,
          save = floor(max(pr.buy or 0, pr.self or 0) - pr.helper + 0.5) }
      end
    end
  end
  return out
end

-- one craft's mats as text: "3 Bolt of Linen Cloth, 3 Coarse Thread"
local function matsText(row, n)
  local ids = {}
  for id in pairs(row.mats) do ids[#ids + 1] = id end
  table.sort(ids)
  local p = {}
  for _, id in ipairs(ids) do p[#p + 1] = format("%d %s", row.mats[id] * n, MAT_NAME[id] or ("item " .. id)) end
  return table.concat(p, ", ")
end

-- The products of a request lying in this character's bags: {{bag, slot, id}} up to each one's n.
local function madeItems(list)
  local Cn = _G.C_Container
  local slots, info = Cn and Cn.GetContainerNumSlots, Cn and Cn.GetContainerItemInfo
  local out, left = {}, {}
  for _, it in ipairs(list) do left[it.id] = (left[it.id] or 0) + (num(it.n) or 1) end
  if not (slots and info) then return out end
  for bag = 0, num(_G.NUM_BAG_SLOTS) or 4 do
    for s = 1, num(slots(bag)) or 0 do
      local i = info(bag, s)
      local id = type(i) == "table" and num(i.itemID)
      if id and (left[id] or 0) > 0 and not i.isBound then
        out[#out + 1] = { bag = bag, slot = s, id = id }
        left[id] = left[id] - (num(i.stackCount) or 1)
      end
    end
  end
  return out
end

-- The craft request to this character from its main -> {from, to, key, list, items (made, to mail), lines} or nil.
function A.CraftMine()
  local d, key = craftsDb(), myKey()
  local r = d and key and d.crafts[key]
  if not (openReq(r) and A.IsMainOwn(r)) then return nil end
  local ft, mt = tagOf(r.fromKey), tagOf(key)
  local to = (ft == "" or ft == mt) and r.from or (tostring(r.from) .. "-" .. ft)
  local lines = { format("Helper list for %s: make and mail (about %s with the log-over):", tostring(r.from), mins(K.ROUND_SEC)) }
  for _, it in ipairs(r.list) do
    local row = A.CraftRow(it.name)
    lines[#lines + 1] = format("  make %d %s (mats %s)", num(it.n) or 1, tostring(it.name), row and matsText(row, num(it.n) or 1) or "?")
  end
  return { from = r.from, to = to, key = key, list = r.list, items = madeItems(r.list), lines = lines }
end

-- The craft request sent (A.Send's letter held its made items).
function A.CraftSent(key)
  local d = craftsDb()
  local r = d and key and d.crafts[key]
  if openReq(r) then r.state, r.sentT = "sent", now() end
end

-- XP food for the plan (Plan.Tools): one food's seconds and copper from its cheapest source, with the source
-- ("helper" | "self"), or nil when buying it stays the cheapest. lam: seconds a copper.
function A.CraftFood(lam)
  local M = DR.Model
  local T = M and M.TOOLS
  if not (T and M.FoodCost) then return nil end
  local eat, cop = M.FoodCost()
  local row = A.CraftRow("Boiled Clams")
  local C = DR.Craft
  local ahc = C and C.AHPrice and num((C.AHPrice(row.id))) or nil
  local buyCop = (ahc and ahc > 0) and ahc or cop
  local pr = A.CraftPrice(row, T.FOOD.stack, lam)
  local base = eat + buyCop * (lam or 0)
  local best, bE, bC
  for _, k in ipairs({ "self", "helper" }) do
    if pr[k] then
      local e = T.FOOD.eat + (pr[k] - pr.mats * pr.n * (lam or 0)) / pr.n
      local v = e + pr.mats * (lam or 0)
      if v < base - 1e-9 and (not best or v < bE + bC * (lam or 0)) then best, bE, bC = k, e, pr.mats end
    end
  end
  if not best then return nil end
  return bE, bC, best
end
