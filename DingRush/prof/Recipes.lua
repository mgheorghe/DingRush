-- Craft, part 2/8 (#153): prices, Naowh data, the recipe scan, saved recipes (#183), the recipe book.
local _, DR = ...
local Craft = DR.Craft
local floor, min, max = math.floor, math.min, math.max
local tonumber, tostring, type, pairs, ipairs, pcall = tonumber, tostring, type, pairs, ipairs, pcall
-- #153: the earlier parts' locals (Craft._)
local K = Craft.K
local SCAN_DELAY = Craft._.SCAN_DELAY
local DIFF_COLOR = Craft._.DIFF_COLOR
local DIFF_NAME, LINE, LINE_NAME = Craft._.DIFF_NAME, Craft._.LINE, Craft._.LINE_NAME
local VENDOR_PRICE, num, NF, NP = Craft._.VENDOR_PRICE, Craft._.num, Craft._.NF, Craft._.NP
---------------------------------------------------------------------------
-- Prices
---------------------------------------------------------------------------
local function tsm(id, src)
  local api = _G.TSM_API
  if not (type(api) == "table" and api.GetCustomPriceValue) then return nil end
  local ok, v = pcall(api.GetCustomPriceValue, src, "i:" .. id)
  v = ok and num(v)
  return v and v > 0 and v or nil
end
local function auctionatorAPI()
  local A = _G.Auctionator
  local api = type(A) == "table" and type(A.API) == "table" and A.API.v1
  return type(api) == "table" and api.GetAuctionPriceByItemID and api or nil
end
local function auctionator(id)
  local api = auctionatorAPI()
  if not api then return nil end
  local ok, v = pcall(api.GetAuctionPriceByItemID, "DingRush", id)
  v = ok and num(v)
  return v and v > 0 and v or nil
end
local function naowhAH(id)
  local ns = NF()
  if not (ns and type(ns.AuctionPrice) == "function") then return nil end
  local ok, v = pcall(ns.AuctionPrice, id)
  v = ok and num(v)
  return v and v > 0 and v or nil
end

-- #1036: our own auction scan (gear/scan/Auction.lua, loaded later: DingRushDB.ahScan), this realm and faction only; read-only.
local scanKey, scanAny, scanAnyAt
local function scanItem(id)
  local d = DingRushDB
  local st = type(d) == "table" and d.ahScan
  if type(st) ~= "table" or type(st.scans) ~= "table" then return nil end
  if not scanKey then
    local AH = DR.Scan and DR.Scan.AH
    local realm, fac = GetRealmName and GetRealmName(), UnitFactionGroup and UnitFactionGroup("player")
    if not (AH and AH.Key and realm and realm ~= "" and fac) then return nil end -- the realm is empty early in a login
    scanKey = AH.Key()
  end
  local sc = st.scans[scanKey]
  local e = type(sc) == "table" and type(sc.items) == "table" and sc.items[id]
  if type(e) ~= "table" or not num(e.at) or time() - e.at > K.SCAN_MAX_AGE then return nil end
  return e
end
-- the scan finished or the realm changed: forget the key and the "any price" answer
function Craft.ScanFlush() scanKey, scanAny, scanAnyAt = nil, nil, nil end
local function scanPrice(id)
  local e = scanItem(id)
  local v = e and num(e.min)
  return v and v > 0 and v or nil
end
local function scanListed(id)
  local e = scanItem(id)
  local n = e and num(e.n)
  return n and n > 0 and n or nil
end
-- does the scan hold any fresh price? kept for a minute
local function scanHolds()
  local now = time()
  if scanAnyAt and now - scanAnyAt < 60 then return scanAny end
  scanAny, scanAnyAt = false, now
  local d = DingRushDB
  local st = type(d) == "table" and d.ahScan
  if type(st) == "table" and type(st.scans) == "table" then
    scanItem(0)
    local sc = scanKey and st.scans[scanKey]
    for id in pairs(type(sc) == "table" and type(sc.items) == "table" and sc.items or {}) do
      if scanPrice(id) then scanAny = true break end
    end
  end
  return scanAny
end

-- The auction price of one item and its source: TSM, Auctionator, our scan, then Naowh's AuctionPrice (its scan, else release data).
function Craft.AHPrice(id)
  local v = tsm(id, "dbmarket") or tsm(id, "dbminbuyout")
  if v then return v, "TSM" end
  v = auctionator(id)
  if v then return v, "Auctionator" end
  v = scanPrice(id)
  if v then return v, "DingRush scan" end
  v = naowhAH(id)
  if v then return v, "Naowh AH" end
  return nil
end

-- #765: TSM's Destroy value of one, else nil (Craft.DEPrice: prof/Disenchant.lua).
function Craft.TSMDestroy(id) return tsm(id, "destroy") end

-- new #115: the lowest buyout alone (the owner posts one copper under it): TSM dbminbuyout by the link (a random-
-- suffix green is its own item), Auctionator, our scan, Naowh. -> price, source
function Craft.AHLowest(id, link)
  local api = _G.TSM_API
  if type(api) == "table" and api.GetCustomPriceValue then
    local key = "i:" .. tostring(id)
    if type(link) == "string" and api.ToItemString then
      local okS, s = pcall(api.ToItemString, link)
      if okS and type(s) == "string" and s ~= "" then key = s end
    end
    local ok, v = pcall(api.GetCustomPriceValue, "dbminbuyout", key)
    v = ok and num(v)
    if v and v > 0 then return v, "TSM" end
  end
  local v = auctionator(id)
  if v then return v, "Auctionator" end
  v = scanPrice(id)
  if v then return v, "DingRush scan" end
  v = naowhAH(id)
  if v then return v, "Naowh AH" end
  return nil
end

-- What the prices come from: "TSM", "Auctionator", "DingRush scan", "Naowh AH" or "vendor only".
function Craft.PriceSource()
  local api = _G.TSM_API
  if type(api) == "table" and api.GetCustomPriceValue then return "TSM" end
  if auctionatorAPI() then return "Auctionator" end
  if scanHolds() then return "DingRush scan" end
  local ns = NF()
  if ns and type(ns.AuctionPrice) == "function" then return "Naowh AH" end
  return "vendor only"
end

-- Merchant price of a vendor-sold reagent, else nil.
function Craft.VendorPrice(id)
  local P = NP()
  if P then
    local V = type(P.Vendors) == "table" and P.Vendors
    if V and V.Price then
      local ok, v = pcall(V.Price, id)
      if ok and num(v) and num(v) > 0 then return num(v) end
    end
    local t = type(P.VendorPrices) == "table" and P.VendorPrices[id]
    if num(t) and num(t) > 0 then return num(t) end
  end
  return VENDOR_PRICE[id]
end

-- What a merchant pays for one.
function Craft.SellPrice(id)
  if not (id and C_Item and C_Item.GetItemInfo) then return nil end
  local ok, v = pcall(function() return select(11, DR.ItemInfo(id)) end) -- #177: kept per item
  v = ok and num(v)
  if not v and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
  return v
end

-- #72: how much of the AH price a sale can count on, and how many the AH takes: AH_REALIZE and
-- MARKET_SHARE of the listings with LISTED_ENOUGH of them (Naowh's scan count), else AH_THIN
-- (few listings, or no count known) and at most MARKET_UNKNOWN.
function Craft.AHConfidence(id)
  local ns = NF()
  local n
  if ns and type(ns.AuctionListed) == "function" then
    local ok, v = pcall(ns.AuctionListed, id)
    n = ok and num(v) or nil
  end
  n = n or scanListed(id)
  if n and n >= K.LISTED_ENOUGH then return K.AH_REALIZE, max(1, floor(n * K.MARKET_SHARE)) end
  return K.AH_THIN, n and max(1, floor(n * K.MARKET_SHARE)) or K.MARKET_UNKNOWN
end

-- {buy, from, sell, vsell, depth, est, thin}: buy = the cheaper of vendor and AH (est: no price, its sell value stands in); sell = what one fetches (#72): the higher of
-- the vendor and the AH after the cut, the AH part only Craft.AHConfidence of it; the AH takes `depth` of them, the rest fetch the vendor's vsell.
local function unitPrices(cache, id)
  local u = cache[id]
  if u then return u end
  local vend, vsell = Craft.VendorPrice(id), Craft.SellPrice(id)
  local ah, ahFrom = Craft.AHPrice(id)
  u = {}
  if vend and (not ah or vend <= ah) then u.buy, u.from = vend, "vendor"
  elseif ah then u.buy, u.from = ah, ahFrom
  else u.buy, u.from, u.est = vsell or 0, "est.", true end
  local conf, depth = 1, 0
  if ah then conf, depth = Craft.AHConfidence(id) end
  u.thin = ah ~= nil and conf < K.AH_REALIZE
  u.vsell, u.depth = vsell or 0, depth
  u.sell = max(vsell or 0, ah and floor(ah * (1 - K.AH_CUT) * conf) or 0)
    -- new #109 (Mats.lua's ranking): listed (nil: unknown); post, one posted unit's net (new #115's rule: one copper
    -- under the lowest buyout, after the cut and 5% of the vendor price; else the lower of market and lowest); sale, the
    -- higher of vendor and post; outlet; cap, how many the AH takes. vsellKnown: the item info was cached (vsell 0: none)
  u.vsellKnown, u.ah = vsell ~= nil, ah
  if ah then
    local ns = NF()
    if ns and type(ns.AuctionListed) == "function" then
      local okL, n = pcall(ns.AuctionListed, id)
      u.listed = okL and num(n) or nil
    end
    u.listed = u.listed or scanListed(id)
    local low = Craft.AHLowest and select(1, Craft.AHLowest(id)) or nil
    if low then
      u.post = max(0, floor((low - 1) * (1 - K.AH_CUT) - 0.05 * (vsell or 0)))
    else
      u.post = floor(min(ah, low or ah) * (1 - K.AH_CUT) * conf)
    end
  end
  u.sale = max(vsell or 0, u.post or 0)
  u.outlet = (u.post and u.post > (vsell or 0)) and "AH" or "vendor"
  u.cap = depth
  cache[id] = u
  return u
end
Craft.Unit = unitPrices -- new #109: Mats.lua (an alias, not a new top-level local)

-- Naowh Forever data (optional): ns.RecipeData[skill line].recipes (spell, item, skill, yellow, grey, source, cost,
-- recipe, vendors/sellers/quests/drops) and ns.Professions.RecipeReagents[spell]; the live maxTrivialLevel wins
local naowhIndex = {} -- line -> {spell -> entry} (false: no data)
local function naowhLine(line)
  local ns = NF()
  local d = ns and type(ns.RecipeData) == "table" and ns.RecipeData[line]
  return type(d) == "table" and type(d.recipes) == "table" and d or nil
end
local function naowhEntries(line)
  local idx = naowhIndex[line]
  if idx ~= nil then return idx or nil end
  local d = line and naowhLine(line)
  if not d then return nil end -- not cached: Naowh may load later
  idx = {}
  for _, e in ipairs(d.recipes) do if type(e) == "table" and e.spell then idx[e.spell] = e end end
  naowhIndex[line] = idx
  return idx
end
-- new #109: Mats.lua's ways (a recipe's skill and source)
function Craft.NaowhEntry(prof, spell)
  local idx = naowhEntries(LINE[prof])
  return idx and spell and idx[spell] or nil
end
local function naowhReagents(spell)
  local P = NP()
  local t = P and type(P.RecipeReagents) == "table" and P.RecipeReagents[spell]
  if type(t) ~= "table" then return nil end
  local out = {}
  for i = 1, #t - 1, 2 do if t[i] and t[i + 1] then out[t[i]] = t[i + 1] end end
  return out, tonumber(t.made) or 1
end

-- Naowh's own Skill-up Plan for the open profession, saved with the scan.
local function naowhPlan(line)
  local P = NP()
  local Plan = P and type(P.SkillUpPlan) == "table" and P.SkillUpPlan
  if not (Plan and Plan.Get) then return nil end
  local R = type(P.Recipes) == "table" and P.Recipes
  if R and R.Profession then
    local ok, pr = pcall(R.Profession)
    if ok and type(pr) == "table" and pr.id and pr.id ~= line then return nil end
  end
  local ok, plan = pcall(Plan.Get)
  if not (ok and type(plan) == "table" and type(plan.steps) == "table") then return nil end
  local out = {}
  for i, s in ipairs(plan.steps) do
    if i > 8 then break end
    local c = type(s.c) == "table" and s.c or {}
    out[#out + 1] = { id = c.id, from = s.from, to = s.to, count = s.count, cost = s.cost,
      learn = s.r ~= nil or nil, trainAt = s.trainAt }
  end
  return { steps = out, total = plan.total, reach = plan.reach }
end

-- Recipe scan (profession window open): DingRushLog.recipes[prof] = {skill, max, t, naowh = {steps},
-- recipes = {[id] = {name, diff, learned, grey, ups, reagents = {[item] = n}, product, made, tools}}}
local function openProfession()
  local T = C_TradeSkillUI
  if not T then return nil end
  for _, f in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsNPCCrafting" }) do
    if T[f] then local ok, v = pcall(T[f]); if ok and v then return nil end end
  end
  local base, child
  if T.GetBaseProfessionInfo then local ok, v = pcall(T.GetBaseProfessionInfo); base = ok and type(v) == "table" and v or nil end
  if T.GetChildProfessionInfo then local ok, v = pcall(T.GetChildProfessionInfo); child = ok and type(v) == "table" and v or nil end
  local src = (child and (num(child.maxSkillLevel) or 0) > 0) and child or base
  if not src then return nil end
  local name = (base and (LINE_NAME[base.professionID] or LINE_NAME[base.parentProfessionID]))
    or LINE_NAME[src.professionID] or LINE_NAME[src.parentProfessionID]
  if not name and LINE[src.professionName] then name = src.professionName end
  if not name and base and LINE[base.professionName] then name = base.professionName end
  if not name then return nil end
  return name, num(src.skillLevel) or 0, num(src.maxSkillLevel) or 0
end

-- one recipe of the scan from a DR.TradeList row
local function scanRec(row)
  local rec = { name = row.name, learned = row.learned, diff = DIFF_COLOR[row.rd] or DIFF_NAME[row.df] or "unknown",
    grey = num(row.grey), ups = num(row.ups), reagents = {} }
  if rec.grey and rec.grey <= 0 then rec.grey = nil end
  if row.sch then
    for k = 1, row.ns do
      local item = row.si[k]
      if row.sr[k] ~= false and item then rec.reagents[item] = num(row.sq[k]) or 1 end
    end
    local out = num(row.out)
    if out and out > 0 then rec.product, rec.made = out, max(1, num(row.qmin) or 1) end
  end
  if row.req then -- #51: the station it needs ("Anvil"), for the row click
    rec.tools = {}
    for k, name in ipairs(row.tools) do rec.tools[k] = name end
  end
  return rec
end

-- #1022: a list update that moved nothing keeps the book (its time moves); moved rows get new recipe tables, the rest
-- are kept, and the book is a new table so every memo on it sees the change
local scanned = { book = nil, gen = nil, ver = {} }
Craft._.scanned = scanned
function Craft:Scan()
  local T = C_TradeSkillUI
  if not (DingRushLog and T and T.GetAllRecipeIDs and T.GetRecipeInfo) then return false end
  local prof, skill, cap = openProfession()
  if not prof then return false end
  local L = DR.TradeList.Read()
  if not L then return false end
  DingRushLog.recipes = type(DingRushLog.recipes) == "table" and DingRushLog.recipes or {}
  local book = DingRushLog.recipes[prof]
  local st = scanned
  if st.book ~= nil and st.book == book and st.gen == L.gen and book.skill == skill and book.max == cap then
    book.t = time()
    return true
  end
  local keep = st.book == book and type(book) == "table" and type(book.recipes) == "table" and book.recipes or nil
  local recipes, n, ver = {}, 0, st.ver
  for i = 1, L.n do
    local rid = L.ids[i]
    local row = L.rows[rid]
    if row.info and row.name then
      local old = keep and keep[rid]
      recipes[rid] = (old and ver[rid] == row.ver) and old or scanRec(row)
      ver[rid] = row.ver
      n = n + 1
    end
  end
  if n == 0 then return false end
  local nb = { skill = skill, max = cap, t = time(), recipes = recipes }
  nb.naowh = (keep and book.skill == skill and book.max == cap) and book.naowh or naowhPlan(LINE[prof])
  DingRushLog.recipes[prof] = nb
  st.book, st.gen = nb, L.gen
  Craft.cache = {}
  Craft.Bump(true)
  return true
end

-- The saved recipes, packed (#183): DingRushLog.recipes was 212 KB of a level-30 main's 812 KB file. Packed at PLAYER_LOGOUT, unpacked at PLAYER_LOGIN, so every reader
-- sees the full form (an unpacked save is read as it is). What goes, per recipe and per book.packed: docs/PROF-NOTES.md (Packed recipes).
do
  local function empty(t) return type(t) == "table" and next(t) == nil end
  local function sameReagents(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do if b[k] ~= v then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
  end
  function Craft.PackBook(prof, book)
    if type(book) ~= "table" or type(book.recipes) ~= "table" or book.packed then return false end
    local line = LINE[prof]
    local nidx = line and naowhEntries(line)
    local naowh = nidx ~= nil and NP() ~= nil
    for id, r in pairs(book.recipes) do
      if type(r) == "table" then
        if r.made == 1 then r.made = nil end
        if r.ups == 1 then r.ups = nil end
        if empty(r.tools) then r.tools = nil end
        local e = naowh and nidx[id]
        if naowh and r.learned == false then
          local nr = naowhReagents(id)
          if (nr and sameReagents(r.reagents, nr)) or (not nr and (r.reagents == nil or empty(r.reagents))) then
            r.reagents = nil
          end
          local item = type(e) == "table" and num(e.item) or nil
          if item and r.product == item then r.product = nil
          elseif item and r.product == nil then r.product = false end
          if type(e) == "table" then r.name = nil end
          r.tools, r.ups = nil, nil
        elseif empty(r.reagents) then
          r.reagents = nil
        end
      end
    end
    book.packed = naowh and 1 or 2
    return true
  end
  function Craft.UnpackBook(prof, book)
    if type(book) ~= "table" or type(book.recipes) ~= "table" or not book.packed then return false end
    local line = LINE[prof]
    local nidx = line and naowhEntries(line)
    if book.packed == 1 and not (nidx and NP()) then return false end -- Naowh's data is not here: kept packed
    local S = C_Spell
    for id, r in pairs(book.recipes) do
      if type(r) == "table" then
        local e = book.packed == 1 and nidx[id] or nil
        if book.packed == 1 and r.learned == false then
          if r.reagents == nil then r.reagents = naowhReagents(id) or {} end
          if r.product == nil then r.product = type(e) == "table" and num(e.item) or nil
          elseif r.product == false then r.product = nil end
          if r.name == nil and type(e) == "table" and S and S.GetSpellName then
            local ok, n = pcall(S.GetSpellName, id)
            if ok and type(n) == "string" and n ~= "" then r.name = n end
          end
        elseif r.reagents == nil then
          r.reagents = {}
        end
        if r.product and r.made == nil then r.made = 1 end
        if r.ups == nil then r.ups = 1 end
      end
    end
    book.packed = nil
    Craft.Bump(true)
    return true
  end
  function Craft.PackRecipes()
    local all = type(DingRushLog) == "table" and type(DingRushLog.recipes) == "table" and DingRushLog.recipes
    local n = 0
    for prof, book in pairs(all or {}) do
      local ok, did = pcall(Craft.PackBook, prof, book)
      if not ok then DR:Error("craft pack " .. tostring(prof), did) elseif did then n = n + 1 end
    end
    return n
  end
  function Craft.UnpackRecipes()
    local all = type(DingRushLog) == "table" and type(DingRushLog.recipes) == "table" and DingRushLog.recipes
    local n = 0
    for prof, book in pairs(all or {}) do
      local ok, did = pcall(Craft.UnpackBook, prof, book)
      if not ok then DR:Error("craft unpack " .. tostring(prof), did) elseif did then n = n + 1 end
    end
    return n
  end
  DR:On("PLAYER_LOGIN", DR.Safe("craft unpack", function() Craft.UnpackRecipes() end))
  DR:On("PLAYER_LOGOUT", DR.Safe("craft pack", function() Craft.PackRecipes() end))
end

do
  local pending = false
  local function schedule()
    if pending or not (C_Timer and C_Timer.After) then return end
    pending = true
    C_Timer.After(SCAN_DELAY, DR.Safe("craft scan", function()
      pending = false
      Craft:Scan()
    end))
  end
  for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED" }) do
    DR:On(e, DR.Safe("craft " .. e, schedule))
  end
    -- #183: the advice and the bag marks follow DR.Gen (Craft.Memo), not every BAG_UPDATE_DELAYED or QUEST_LOG_UPDATE
end

---------------------------------------------------------------------------
-- The recipe book of a profession: learned recipes and the ones to learn
---------------------------------------------------------------------------

-- #72: the yellow threshold of a recipe the scan knows only the grey of (no Naowh data), from its
-- colour at the scan's skill s. Most recipes span YELLOW_GAP from yellow to grey; bounded so the
-- colour holds: orange yellow > s, yellow yellow <= s < (yellow + grey) / 2, green past that.
function Craft.EstimateYellow(g, diff, s)
  local y = g - K.YELLOW_GAP
  if diff == "orange" or diff == "red" then y = max(y, s + 1)
  elseif diff == "yellow" then y = max(min(y, s), 2 * s - g + 2)
  elseif diff == "green" then y = min(y, 2 * s - g)
  elseif diff ~= "gray" then return nil end
  return min(max(y, 1), g)
end
-- Forget the cached Naowh index, the books and the advice (tests; Naowh loading late).
function Craft.Reset()
  naowhIndex = {}; Craft._.recipeItems = nil; Craft.cache = {}; Craft.keepIdx = nil; Craft.jobBuild = nil; Craft.keepParts = nil
  if Craft.JOBS then -- new #108: a half-made job goes with the memos (its keep index's flag too)
    if Craft.JOBS.byKey.keep and Craft.JOBS.byKey.keep.co then Craft.keepBuilding = false end
    Craft.JOBS.Clear()
  end
  Craft.Bump(true) -- #183: the books and every memo start again
  if Craft.MadeReset then Craft.MadeReset() end -- #160
end

-- Craft:Book(prof, rank) -> list, scan skill, "scan" | "live"; nil without any scan. Each recipe: {id, name, learned, diff, yellow, grey, skill, reagents, product, made,
-- entry (Naowh), scanSkill}. Kept per profession (#183) until the scan, Live's recipe list, the rank, Naowh's index or Craft.bookGen change.
-- The list is shared: read it, never change it (Craft:Compute plans on copies of its entries).
local bookBuild
do
  local memo = {}
  Craft.bookMemo = memo
  function Craft:Book(prof, rank)
    local lg = DingRushLog
    if type(lg) ~= "table" then return nil end
    local line = LINE[prof]
    local nidx = line and naowhEntries(line)
    local recs = type(lg.recipes) == "table" and lg.recipes or nil
    local scan = recs and recs[prof]
    local scanned = type(scan) == "table" and type(scan.recipes) == "table"
    local lv = type(lg.live) == "table" and lg.live or nil
    local live = (not scanned) and lv and type(lv.recipes) == "table" and lv.recipes[prof] or nil
    local lrank = (not scanned) and lv and type(lv.recipesRank) == "table" and lv.recipesRank[prof] or nil
    local useRank = (not scanned) and lrank == nil and rank or nil
    local m = memo[prof]
    if m and not Craft.MEMO.off and m.lg == lg and m.scan == scan and m.recipes == (scanned and scan.recipes or nil)
      and m.skill == (scanned and scan.skill or nil) and m.live == live and m.lrank == lrank and m.rank == useRank
      and m.nidx == nidx and m.gen == Craft.bookGen then
      return m.list, m.scanSkill, m.from
    end
    local list, scanSkill, from = bookBuild(prof, rank, lg, nidx, scan)
    Craft.MEMO.builds.book = (Craft.MEMO.builds.book or 0) + 1
    memo[prof] = { lg = lg, scan = scan, recipes = scanned and scan.recipes or nil, skill = scanned and scan.skill or nil,
      live = live, lrank = lrank, rank = useRank, nidx = nidx, gen = Craft.bookGen, list = list, scanSkill = scanSkill,
      from = from }
    return list, scanSkill, from
  end
  -- #1011: a number that moves when prof's recipe book inputs move (its scan, the live list, a book bump), no garbage
  local marks = {}
  function Craft.BookMark(prof)
    local lg = type(DingRushLog) == "table" and DingRushLog or nil
    local scan = lg and type(lg.recipes) == "table" and lg.recipes[prof] or nil
    local recs = type(scan) == "table" and scan.recipes or nil
    local sk = type(scan) == "table" and scan.skill or nil
    local lv = lg and type(lg.live) == "table" and lg.live or nil
    local live = lv and type(lv.recipes) == "table" and lv.recipes[prof] or nil
    local lrank = lv and type(lv.recipesRank) == "table" and lv.recipesRank[prof] or nil
    local m = marks[prof]
    if not m then m = { n = 0 }; marks[prof] = m end
    if m.lg ~= lg or m.scan ~= scan or m.recs ~= recs or m.sk ~= sk or m.live ~= live or m.lrank ~= lrank
      or m.gen ~= Craft.bookGen then
      m.lg, m.scan, m.recs, m.sk, m.live, m.lrank, m.gen, m.n = lg, scan, recs, sk, live, lrank, Craft.bookGen, m.n + 1
    end
    return m.n
  end
end

function bookBuild(prof, rank, lg, nidx, scan)
  local list, seen = {}, {}
  local scanSkill
  local function add(id, rec, sk)
    local e = id and nidx and nidx[id]
    local r = { id = id, name = rec.name, learned = rec.learned ~= false, diff = rec.diff or rec.color,
      reagents = rec.reagents or {}, product = rec.product, made = rec.made, scanSkill = sk, entry = e }
    if e then
      r.yellow, r.grey, r.skill = num(e.yellow), num(e.grey), num(e.skill)
      if not r.product and e.item then r.product = e.item end
      if not next(r.reagents) then
        local nr, made = naowhReagents(id)
        if nr then r.reagents, r.made = nr, r.made or made end
      end
    end
    if num(rec.grey) then r.grey = num(rec.grey) end -- the live maxTrivialLevel wins
    if r.grey and not r.yellow and sk then r.yellow, r.yellowEst = Craft.EstimateYellow(r.grey, r.diff, sk), true end
    if r.yellow and r.grey and r.yellow > r.grey then r.yellow = r.grey end
    r.made = r.made or 1
    list[#list + 1] = r
    if id then seen[id] = r end
  end
  if type(scan) == "table" and type(scan.recipes) == "table" then
    scanSkill = num(scan.skill)
    for id, rec in pairs(scan.recipes) do if type(rec) == "table" then add(id, rec, scanSkill) end end
  else
    local live = type(lg.live) == "table" and type(lg.live.recipes) == "table" and lg.live.recipes[prof]
    if type(live) ~= "table" or not next(live) then return nil end
    scanSkill = type(lg.live.recipesRank) == "table" and num(lg.live.recipesRank[prof]) or nil
    scanSkill = scanSkill or rank
    for name, rec in pairs(live) do
      if type(rec) == "table" then add(num(rec.id), { name = name, color = rec.color, reagents = rec.reagents }, scanSkill) end
    end
  end
  -- Recipes to learn: Naowh's list, minus what the scan says you know.
  for spell, e in pairs(nidx or {}) do
    local known = seen[spell]
    if not (known and known.learned) and (e.source == "trainer" or e.source == "vendor" or e.source == "quest" or e.source == "drop") then
      local reagents, made = naowhReagents(spell)
      if known then known.unlearned = true end
      if not known and reagents then
        list[#list + 1] = { id = spell, learned = false, reagents = reagents, made = made or 1, product = e.item,
          yellow = num(e.yellow), grey = num(e.grey), skill = num(e.skill), entry = e }
      elseif known then
        known.learned = false
      end
    end
  end
  return list, scanSkill, scan and "scan" or "live"
end

-- #153: the locals the later parts use (Craft._)
Craft._.unitPrices, Craft._.naowhEntries, Craft._.naowhReagents = unitPrices, naowhEntries, naowhReagents
Craft._.naowhPlan = naowhPlan
