-- DingRush alt mail (new #115 items 10, 11, 22.2): which of your other characters takes an item, and the AH by the
-- owner's habit. The one source for "which alt takes it": the bag mark (Live:ItemAdviceNow), the letter
-- (Live:MailCandidates) and the plan's mailbox stop all ask AM.RouteFor.
local _, DR = ...
local format, floor, max, min = string.format, math.floor, math.max, math.min
local tonumber, tostring, type, ipairs, pairs, pcall = tonumber, tostring, type, ipairs, pairs, pcall

local AM = {}
DR.AltMail = AM

AM.K = {
  SWITCH_SEC = 60,       -- the alt switch: log over, mail or post a few items, log back (ESTIMATE; learnt, below)
  SWITCH_MIN = 30, SWITCH_MAX = 180, SWITCH_GAP = 900, SWITCH_EMA = 0.3,
  STALE_DAYS = 60,       -- an alt not seen for this long is ignored
  DEPOSIT_2H = 0.05,     -- the deposit of a 2 hour post, a share of the vendor price (ESTIMATE; PLAY-CHECKLIST)
  DURATION = 1,          -- the alt's post duration (1, 2, 3): 1, the shortest, is the owner's 2 h (PLAY-CHECKLIST)
  MIN_SAMPLES = 8,       -- sales + returns of an item class before the sell-through changes the value
  CACHE_SEC = 5,
  EXPIRY_ROUND = 600,    -- s: a letter's absolute expiry, rounded, is part of its key
  SALES_MAX = 200,
}
local K = AM.K

local function now() return time and time() or 0 end
local function clock() return GetTime and GetTime() or 0 end
local function plain(v) if DR.Plain then return DR.Plain(v) end return v end
local num = DR.U.num

local function acct()
  if type(DingRushDB) ~= "table" then return nil end
  local d = DingRushDB.account
  if type(d) ~= "table" then d = { v = 1 }; DingRushDB.account = d end
  if type(d.requests) ~= "table" then d.requests = {} end
  if type(d.offer) ~= "table" then d.offer = {} end
  return d
end
-- DingRushDB.account.mailRoutes: ["<CharKey>"] = {cloth, greens, recipes, post (true / false beats the learnt
-- default), ids = {[itemID] = true}, off = true}; .global = {cloth, greens, recipes, own}.
local function routes()
  local d = acct()
  if not d then return nil end
  if type(d.mailRoutes) ~= "table" then d.mailRoutes = {} end
  return d.mailRoutes
end
local function ah()
  local d = acct()
  if not d then return nil end
  if type(d.ah) ~= "table" then d.ah = {} end
  local t = d.ah
  if type(t.stat) ~= "table" then t.stat = {} end
  if type(t.posted) ~= "table" then t.posted = {} end
  if type(t.sales) ~= "table" then t.sales = {} end
  if type(t.seen) ~= "table" then t.seen = {} end
  return t
end

---------------------------------------------------------------------------
-- settings
---------------------------------------------------------------------------
local function changed()
  local B = DR.Bank
  if B and B.Changed then pcall(B.Changed) end
  if DR.Live then DR.Live.routeT, DR.Live.mailSet, DR.Live.adviceHold = nil, nil, {} end
  if DR.Market and DR.Market.Dirty then DR.Market.Dirty() end -- (the sale list is read again)
end
AM.Changed = changed

-- a global switch: "cloth", "greens", "recipes" (default on) and "own" (our own send even with TSM: default off)
function AM.Pref(key)
  local r = routes()
  local g = r and type(r.global) == "table" and r.global or nil
  local v = g and g[key]
  if v == nil then return key ~= "own" end
  return v and true or false
end
function AM.SetPref(key, v)
  local r = routes()
  if not r then return end
  if type(r.global) ~= "table" then r.global = {} end
  r.global[key] = v and true or false
  changed()
end
-- one alt's own switch (key = CharKey; value true | false | nil = the learnt default)
function AM.SetRoute(charKey, kind, value)
  local r = routes()
  if not (r and charKey and kind) then return end
  if type(r[charKey]) ~= "table" then r[charKey] = {} end
  r[charKey][kind] = value
  changed()
end
function AM.SetItem(charKey, itemID, on)
  local r = routes()
  if not (r and charKey and tonumber(itemID)) then return end
  if type(r[charKey]) ~= "table" then r[charKey] = {} end
  if type(r[charKey].ids) ~= "table" then r[charKey].ids = {} end
  r[charKey].ids[tonumber(itemID)] = on and true or nil
  changed()
end

---------------------------------------------------------------------------
-- who is there
---------------------------------------------------------------------------
local function profSet(list)
  local s = {}
  for _, p in ipairs(type(list) == "table" and list or {}) do
    if type(p) == "string" then s[p] = true elseif type(p) == "table" and p.name then s[p.name] = true end
  end
  return s
end

-- the logged-in character's professions {[name] = true}: the live list, else the roster's
function AM.MyProfs()
  local L = DR.Live
  if L and type(L.profs) == "table" and #L.profs > 0 then return profSet(L.profs) end
  local ch = type(DingRushDB) == "table" and DingRushDB.chars
  local mine = type(ch) == "table" and DR.CharKey and ch[DR.CharKey()]
  return profSet(type(mine) == "table" and mine.profs or nil)
end

-- The other characters of this world, faction and ruleset: {key, name, to, level, class, profs = {[name] = true},
-- known = {[prof] = {[recipe] = true}}, money, bankAlt}, the bank alt first, then by name. Cached CACHE_SEC.
function AM.Alts()
  local c = AM.altsC
  if c and clock() - c.t < K.CACHE_SEC then return c.list end
  local list = {}
  local A = DR.Account
  local okH, helpers = pcall(function() return A and A.Helpers and A.Helpers() or {} end)
  local st = type(DingRushDB) == "table" and DingRushDB.stock or {}
  local ch = type(DingRushDB) == "table" and DingRushDB.chars or {}
  for _, h in ipairs(okH and helpers or {}) do
    local r, e = ch[h.key], st[h.key]
    local seen = type(r) == "table" and tonumber(r.seen or r.t) or (type(e) == "table" and tonumber(e.t)) or nil
    if not (seen and seen > 0 and now() - seen > K.STALE_DAYS * 86400) then
      local known = {}
      for prof, b in pairs(type(e) == "table" and type(e.recipes) == "table" and e.recipes or {}) do
        known[prof] = type(b) == "table" and type(b.names) == "table" and b.names or {}
      end
      list[#list + 1] = { key = h.key, name = h.name, to = h.to, level = h.level, class = h.class,
        profs = profSet(type(r) == "table" and r.profs or nil), known = known, money = h.money, bankAlt = h.isBankAlt }
    end
  end
  table.sort(list, function(a, b)
    if (a.bankAlt and true or false) ~= (b.bankAlt and true or false) then return a.bankAlt and true or false end
    return tostring(a.name) < tostring(b.name)
  end)
  AM.altsC = { t = clock(), list = list }
  return list
end

-- What an alt takes: {cloth, greens, recipes, post}: the learnt default (Tailoring, Enchanting, any profession, the bank alt)
-- unless the alt's own setting or the global switch says otherwise. off = true takes nothing.
function AM.Kinds(alt)
  local r = routes() or {}
  local cfg = type(r[alt.key]) == "table" and r[alt.key] or {}
  if cfg.off then return {} end
  local function pick(kind, default)
    if cfg[kind] ~= nil then return cfg[kind] and true or false end
    return default and AM.Pref(kind) or false
  end
  return {
    cloth = pick("cloth", alt.profs.Tailoring),
    greens = pick("greens", alt.profs.Enchanting),
    recipes = pick("recipes", next(alt.profs) ~= nil),
    post = (function() if cfg.post ~= nil then return cfg.post and true or false end return alt.bankAlt and true or false end)(),
  }, cfg
end

---------------------------------------------------------------------------
-- the route of one item
---------------------------------------------------------------------------
local RECIPE_PROF = { [1] = "Leatherworking", [2] = "Tailoring", [3] = "Engineering", [4] = "Blacksmithing", [5] = "Cooking",
  [6] = "Alchemy", [7] = "First Aid", [8] = "Enchanting", [9] = "Fishing", [10] = "Jewelcrafting" }
AM.RECIPE_PROF = RECIPE_PROF
local PREFIX = { "Pattern: ", "Plans: ", "Recipe: ", "Formula: ", "Schematic: ", "Manual: ", "Design: ", "Book: " }
local function recipeName(name)
  if type(name) ~= "string" then return nil end
  for _, p in ipairs(PREFIX) do if name:sub(1, #p) == p then return name:sub(#p + 1) end end
  return name
end

-- the alts an item came from (the ledger: it was mailed to this character by them): never sent back.
-- #1258: -> {[the sender's address, an alt's `to`] = true}, {[name] = true} for entries saved without a name tag (every such name)
local function senders(id)
  local out, names = {}, {}
  local B = DR.Bank
  if not (B and B.Ledger and B.IsMe) then return out, names end
  local okL, L = pcall(B.Ledger, B)
  if not okL or type(L) ~= "table" then return out, names end
  for _, e in ipairs(L) do
    if e.id == id and e.from and e.kind ~= "buy" and B.IsMe(e.to, e.toTag) then -- (#248: an errand came from nobody)
      if e.fromTag then out[B.Addr(e.from, e.fromTag)] = true else names[e.from] = true end
    end
  end
  return out, names
end
AM.Senders = senders

-- f = {id, class, sub, quality, bound, name, net (copper after the AH, optional)}. The caller has already applied
-- the keep rules (recipe reagents, chains, First Aid, tools, an equipment set, the gear scorer). Returns
-- {to, key, kind = "cloth" | "disenchant" | "recipe" | "post" | "item", why, post = true | nil} or nil.
function AM.RouteFor(f)
  if type(f) ~= "table" or f.bound or not f.id then return nil end
  local alts = AM.Alts()
  if #alts == 0 then return nil end
  local mine = AM.MyProfs()
  local from, fromName = senders(f.id)
  local r = routes() or {}
  local function eligible()
    local out = {}
    for _, a in ipairs(alts) do
      local k, cfg = AM.Kinds(a)
      if not (from[a.to] or fromName[a.name]) then out[#out + 1] = { alt = a, kinds = k, cfg = cfg or {} } end
    end
    return out
  end
  local list = eligible()
  -- an item you named for an alt
  for _, e in ipairs(list) do
    if type(e.cfg.ids) == "table" and e.cfg.ids[f.id] then
      return { to = e.alt.to, key = e.alt.key, kind = "item", why = "you set it for " .. tostring(e.alt.name) }
    end
  end
  local function postAlt()
    for _, e in ipairs(list) do if e.kinds.post then return e end end
  end
  local function post(why)
    local e = postAlt()
    if not e then return nil end
    return { to = e.alt.to, key = e.alt.key, kind = "post", post = true,
      why = why or ("post on AH" .. (f.net and f.net > 0 and format(" (~%s)", AM.Money(f.net)) or "")) }
  end
  if f.class == 7 and f.sub == 5 then -- cloth
    if mine.Tailoring then return nil end
    for _, e in ipairs(list) do
      if e.kinds.cloth then return { to = e.alt.to, key = e.alt.key, kind = "cloth", why = "cloth: Tailoring" } end
    end
    return nil
  end
  if (f.class == 2 or f.class == 4) then
    local q = tonumber(f.quality) or 0
    if q >= 2 and q <= 3 and not mine.Enchanting then
      for _, e in ipairs(list) do
        if e.kinds.greens then return { to = e.alt.to, key = e.alt.key, kind = "disenchant", why = "disenchant: Enchanting" } end
      end
    end
    -- a post only when the AH pays more than a vendor (the caller passes the net then)
    return f.net and post() or nil
  end
  if f.class == 9 then -- a recipe
    local prof = RECIPE_PROF[tonumber(f.sub) or -1]
    if not prof or mine[prof] then return nil end
    local rn = recipeName(f.name)
    for _, e in ipairs(list) do
      if e.kinds.recipes and e.alt.profs[prof] then
        if rn and e.alt.known[prof] and e.alt.known[prof][rn] then
          return post(format("recipe: %s already known, post on AH", prof)) -- it knows it: another buyer
        end
        return { to = e.alt.to, key = e.alt.key, kind = "recipe", why = format("recipe: learn (%s)", prof) }
      end
    end
    return post("recipe: post on AH")
  end
  return nil
end

function AM.Money(c)
  local N = DR.Nav
  if N and N.FmtMoney then return N.FmtMoney(c) end
  return tostring(floor(tonumber(c) or 0)) .. "c"
end

-- The price a post asks: the lowest buyout less 1 copper, or nil without a price source. -> price, lowest, source
function AM.PostPrice(id, link)
  local C = DR.Craft
  if not (C and C.AHLowest) then return nil end
  local ok, low, src = pcall(C.AHLowest, id, link)
  low = ok and tonumber(low) or nil
  if not (low and low > 0) then return nil end
  return max(1, floor(low) - 1), low, src
end

local function bucketOf(id)
  local f = C_Item and C_Item.GetItemInfoInstant
  if not (f and id) then return "other" end
  local ok, _, _, _, _, _, class, sub = pcall(f, id)
  class = ok and tonumber(class) or nil
  if not class then return "other" end
  if class == 2 or class == 4 then
    local q = C_Item.GetItemQualityByID and select(2, pcall(C_Item.GetItemQualityByID, id)) or nil
    return "gear" .. tostring(tonumber(q) or "")
  end
  return tostring(class) .. ":" .. tostring(tonumber(sub) or 0)
end
AM.Bucket = bucketOf

-- The share of an item class's posts that sold, from the mailbox; nil below K.MIN_SAMPLES (the value then has no guess in it).
function AM.SellThrough(id)
  local t = ah()
  local s = t and t.stat[bucketOf(id)]
  if type(s) ~= "table" then return nil end
  local n = (s.sold or 0) + (s.returned or 0)
  if n < K.MIN_SAMPLES then return nil end
  return (s.sold or 0) / n
end

-- the net of one posted item, copper: (price) after the cut, less the 2 h deposit; with a known sell-through
-- p * gross - (1 - p) * deposit. -> net, price, lowest
function AM.Net(id, link, vendor, cut)
  local price, low = AM.PostPrice(id, link)
  if not price then return nil end
  local gross = floor(price * (1 - (cut or 0.05)))
  local dep = (vendor or 0) * K.DEPOSIT_2H
  local p = AM.SellThrough(id)
  local net
  if p then net = floor(p * gross - (1 - p) * dep) else net = floor(gross - dep) end
  return net, price, low
end

---------------------------------------------------------------------------
-- the sale record: the letters of the auction house, once each
---------------------------------------------------------------------------
local patterns
-- the Lua pattern of a mail subject global ("Auction won: %s" -> "^Auction won: "), the fallback without the global
local function pat(global, fallback)
  local g = _G[global]
  if type(g) ~= "string" then g = fallback end
  local head = g:match("^(.-)%%s") or g
  return "^" .. head:gsub("([%^%$%(%)%.%[%]%*%+%-%?%%])", "%%%1")
end
AM.Pattern = pat -- #247: Account's inbox reads the auction house's letters with it
local function patterns_()
  if not patterns then
    patterns = { sold = pat("AUCTION_SOLD_MAIL_SUBJECT", "Auction successful: "),
      expired = pat("AUCTION_EXPIRED_MAIL_SUBJECT", "Auction expired: "),
      cancelled = pat("AUCTION_REMOVED_MAIL_SUBJECT", "Auction cancelled: "),
      won = pat("AUCTION_WON_MAIL_SUBJECT", "Auction won: ") }
  end
  return patterns
end
AM.Patterns = patterns_
local function itemOfSubject(subject)
  return (subject:gsub("^[^:]*:%s*", ""))
end
AM.ItemOfSubject = itemOfSubject

-- A post (the alt lists something): remembered by item name for the letter that comes back.
-- price: copper each (the listing), name: the posted item's own name (a random-suffix green's is "... of the Eagle").
function AM.NotePost(id, count, price, name)
  local t = ah()
  if not (t and id) then return end
  if type(name) ~= "string" or name == "" then
    if C_Item and C_Item.GetItemNameByID then
      local ok, n = pcall(C_Item.GetItemNameByID, id)
      name = ok and type(n) == "string" and n or nil
    end
  end
  if name then t.posted[name] = { id = id, n = count or 1, price = price, t = now(), bucket = bucketOf(id) } end
  -- #247 (Fable MUST 12): the post of an item a main mailed here closes its ledger entry (sent -> listed)
  local B = DR.Bank
  if B and B.Posted then pcall(B.Posted, B, id, count or 1) end
end

-- #247: the classic StartAuction names no item: the sell slot's item, remembered when it changes (NEW_AUCTION_UPDATE)
function AM.ReadSellSlot()
  if not GetAuctionSellItemInfo then return nil end
  local ok, name, _, count, _, _, _, _, _, _, id = pcall(GetAuctionSellItemInfo)
  name, id = ok and plain(name) or nil, ok and num(id) or nil
  if not id and type(name) == "string" and C_Item and C_Item.GetItemInfoInstant then
    local okI, v = pcall(C_Item.GetItemInfoInstant, name)
    id = okI and num(v) or nil
  end
  AM.sellSlot = id and { id = id, name = type(name) == "string" and name or nil, n = num(count) or 1, t = clock() } or nil
  return AM.sellSlot
end
-- StartAuction(minBid, buyout, runTime, stackSize, numStacks): the remembered slot's item, its buyout each
function AM.NotePostClassic(_, buyout, _, stack, stacks)
  local s = AM.sellSlot or AM.ReadSellSlot()
  if not (s and s.id) then return false end
  stack = num(stack)
  local n = (stack or s.n or 1) * max(1, num(stacks) or 1)
  local each = num(buyout) and stack and stack > 0 and floor(num(buyout) / stack) or nil
  AM.NotePost(s.id, n, each, s.name)
  return true
end
DR:On("NEW_AUCTION_UPDATE", function() pcall(AM.ReadSellSlot) end)

-- The game calls' arguments (RecorderAdvice's secure hooks pass them on): PostItem(loc, duration, qty, bid, buyout: for the
-- one item), PostCommodity(loc, duration, qty, unitPrice); classic StartAuction has no item location, nothing noted.
-- kind = "item" | "commodity". -> true when it noted a post
function AM.NotePostCall(kind, loc, _, qty, a4, a5)
  if not loc then return false end
  local id, name
  local fid = C_Item and C_Item.GetItemID
  if fid then
    local ok, v = pcall(fid, loc)
    v = ok and num(v) or nil
    id = v
  end
  if not id then return false end
  local fname = C_Item and C_Item.GetItemName
  if fname then
    local ok, n = pcall(fname, loc)
    n = ok and plain(n) or nil
    if type(n) == "string" and n ~= "" then name = n end
  end
  qty = num(qty) or 1
  local price
  if kind == "commodity" then price = num(a4)
  else
    local buyout = num(a5)
    -- (PostItem is for a unique item: its buyout is per item, never divided by the quantity)
    if buyout and buyout > 0 then price = buyout else price = num(a4) end
  end
  AM.NotePost(id, qty, price, name)
  return true
end

-- One read of the open mailbox. A letter has no id and its days-left shrink, so its key is the rounded expiry + subject + money;
-- the same key several times is a multiset (only those above the recorded count are new). Cancelled is not counted. -> sold, expired
function AM.ReadAhInbox()
  local t = ah()
  if not (t and GetInboxNumItems and GetInboxHeaderInfo) then return 0, 0 end
  local okN, n = pcall(GetInboxNumItems)
  n = okN and num(n) or 0
  local P = patterns_()
  local at = now()
  local reads = {}
  for i = 1, n do
    local ok, _, _, sender, subject, money, _, days, hasItem = pcall(GetInboxHeaderInfo, i)
    subject = ok and plain(subject) or nil
    if type(subject) == "string" then
      local kind = subject:find(P.sold) and "sold" or subject:find(P.expired) and "expired"
        or subject:find(P.cancelled) and "cancelled" or nil
      if kind then
        money, days = num(money) or 0, num(days) or 0
        local expiry = floor((at + days * 86400) / K.EXPIRY_ROUND + 0.5)
        local key = format("%s|%d|%d", subject, expiry, money)
        local r = reads[key]
        if not r then r = { n = 0, kind = kind, subject = subject, money = money, expiry = expiry * K.EXPIRY_ROUND, first = i }; reads[key] = r end
        r.n = r.n + 1
      end
    end
  end
  local sold, expired = 0, 0
  for key, r in pairs(reads) do
    local have = tonumber(t.seen[key] and t.seen[key].n) or 0
    local new = r.n - have
    if new > 0 then
      t.seen[key] = { n = r.n, expiry = r.expiry }
      local name = itemOfSubject(r.subject)
      local post = t.posted[name]
      local bucket = post and post.bucket or "other"
      local s = t.stat[bucket]
      if type(s) ~= "table" then s = { sold = 0, returned = 0 }; t.stat[bucket] = s end
      if r.kind == "sold" then
        s.sold = (s.sold or 0) + new
        sold = sold + new
        local sale = { name = name, net = r.money, t = at, listed = post and post.price or nil, bucket = bucket }
        local okI, invType, _, _, bid, buyout, deposit, cut = pcall(function() return GetInboxInvoiceInfo and GetInboxInvoiceInfo(r.first) end)
        if okI and invType == "seller" then sale.deposit, sale.cut = num(deposit), num(cut) end
        for _ = 1, new do t.sales[#t.sales + 1] = sale end
        while #t.sales > K.SALES_MAX do table.remove(t.sales, 1) end
      elseif r.kind == "expired" then
        s.returned = (s.returned or 0) + new
        expired = expired + new
      end
    end
  end
  for name, p in pairs(t.posted) do -- posts nobody wrote back about
    if type(p) ~= "table" or (tonumber(p.t) or 0) < at - 35 * 86400 then t.posted[name] = nil end
  end
  for key, v in pairs(t.seen) do -- letters long gone
    if type(v) ~= "table" or (tonumber(v.expiry) or 0) < at - 86400 then t.seen[key] = nil end
  end
  if sold + expired > 0 and DR.RecUI then DR:RecUI("ah-mail", sold + expired) end
  return sold, expired
end

local readPending = false
local function scheduleRead()
  if readPending then return end
  readPending = true
  local function run()
    readPending = false
    if DR.Account and DR.Account.atMailbox == false then return end
    local ok, err = pcall(AM.ReadAhInbox)
    if not ok and DR.Error then DR:Error("altmail inbox", err) end
  end
  if C_Timer and C_Timer.After then C_Timer.After(0.3, DR.Safe and DR.Safe("altmail inbox", run) or run) else run() end
end
DR:On("MAIL_INBOX_UPDATE", scheduleRead)
DR:On("MAIL_SHOW", scheduleRead)

-- RecorderAdvice's post hooks note the posts (AM.NotePostCall); no hook on the protected calls here.

---------------------------------------------------------------------------
-- the alt switch's seconds
---------------------------------------------------------------------------
function AM.SwitchSec()
  local d = acct()
  local v = d and tonumber(d.altSec)
  return v and min(K.SWITCH_MAX, max(K.SWITCH_MIN, v)) or K.SWITCH_SEC
end

-- One logout and the next login of the same character, gap seconds apart: a sample only when another character of
-- the account was seen in between (a /reload logs out and in with nobody in between). seen = {time, ...}.
-- -> true when it counted
function AM.LearnSwitch(logoutT, loginT, seen)
  local d = acct()
  logoutT, loginT = tonumber(logoutT), tonumber(loginT)
  if not (d and logoutT and loginT) then return false end
  local gap = loginT - logoutT
  if gap <= 0 or gap > K.SWITCH_GAP then return false end
  local between = false
  for _, s in ipairs(seen or {}) do
    s = tonumber(s)
    if s and s > logoutT and s < loginT then between = true break end
  end
  if not between then return false end
  local old = tonumber(d.altSec) or K.SWITCH_SEC
  d.altSec = min(K.SWITCH_MAX, max(K.SWITCH_MIN, old + K.SWITCH_EMA * (gap - old)))
  return true
end

local function othersSeen()
  local out = {}
  local ch = type(DingRushDB) == "table" and DingRushDB.chars
  local me = DR.CharKey and DR.CharKey()
  for key, r in pairs(type(ch) == "table" and ch or {}) do
    if key ~= me and type(r) == "table" and tonumber(r.seen) then out[#out + 1] = tonumber(r.seen) end
  end
  return out
end
-- a logout record per character: the main's, the alt's own and the main's again must not wipe each other
DR:On("PLAYER_LOGOUT", function()
  local d = acct()
  if not (d and DR.CharKey) then return end
  if type(d.logouts) ~= "table" then d.logouts = {} end
  d.logouts[DR.CharKey()] = now()
end)
DR:On("PLAYER_LOGIN", function()
  local d = acct()
  if not (d and DR.CharKey and type(d.logouts) == "table") then return end
  local key = DR.CharKey()
  local t = d.logouts[key]
  d.logouts[key] = nil
  if t then pcall(AM.LearnSwitch, t, now(), othersSeen()) end
end)

-- TSM's own Mailing sends when it is loaded (we never move items then) unless the setting "own" asks for ours.
-- No write API into its Send list: the marks stay, the tip row points to it.
function AM.TsmLoaded()
  local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or _G.IsAddOnLoaded
  if not f then return false end
  local ok, v = pcall(f, "TradeSkillMaster")
  return ok and plain(v) and true or false
end
function AM.OwnSend() return AM.Pref("own") or not AM.TsmLoaded() end

local function stackMax(id)
  local f = C_Item and C_Item.GetItemMaxStackSizeByID
  if f then
    local ok, v = pcall(f, id)
    v = ok and num(v)
    if v and v > 0 then return v end
  end
  local g = C_Item and C_Item.GetItemInfo or _G.GetItemInfo
  if g then
    local ok, _, _, _, _, _, _, _, stack = pcall(g, id)
    stack = ok and num(stack)
    if stack and stack > 0 then return stack end
  end
  return 1
end

local function cursorBusy()
  if CursorHasItem and CursorHasItem() then return true end
  if GetCursorInfo then
    local ok, v = pcall(GetCursorInfo)
    if ok and v ~= nil then return true end
  end
  return false
end

local function slotInfo(bag, slot)
  local f = (C_Container and C_Container.GetContainerItemInfo) or _G.GetContainerItemInfo
  if not f then return nil end
  local ok, info = pcall(f, bag, slot)
  if not (ok and type(info) == "table") then return nil end
  if DR.Live and DR.Live.Bound then DR.Live.Bound(bag, slot, info) end -- #765
  return info
end

-- The next merge of two partial stacks of an item that goes to the same recipient: {src = {bag, slot}, dst = {bag, slot}}
-- or nil. cands = Live:MailCandidates() entries ({bag, slot, itemID, to}); the smallest partial moves onto the largest.
function AM.NextMerge(cands)
  local groups, order = {}, {}
  for _, c in ipairs(cands or {}) do
    local info = slotInfo(c.bag, c.slot)
    if info and not info.isBound and not info.isLocked and num(info.itemID) == c.itemID then
      local k = tostring(c.itemID) .. "|" .. tostring(c.to or "")
      local g = groups[k]
      if not g then g = { max = stackMax(c.itemID), list = {} }; groups[k] = g; order[#order + 1] = k end
      local n = num(info.stackCount) or 1
      if n < g.max then g.list[#g.list + 1] = { bag = c.bag, slot = c.slot, n = n } end
    end
  end
  for _, k in ipairs(order) do
    local g = groups[k]
    if #g.list >= 2 then
      table.sort(g.list, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.bag * 100 + a.slot < b.bag * 100 + b.slot end)
      local dst, src = g.list[1], g.list[#g.list]
      return { src = { src.bag, src.slot }, dst = { dst.bag, dst.slot } }
    end
  end
  return nil
end

local MERGE_STEPS = 24
-- Merge the partial stacks of the mailbox's items, one merge a step (0.4 s apart), then call done(). Not while an item
-- is on the cursor, a letter run or the helper's take is going, or TSM sends (unless "own"). The candidates are built
-- again at the end (Live.mailSet, Bank.cand dropped): the slots changed.
function AM.StartMerge(done)
  local L = DR.Live
  local function finish()
    AM.merging = nil
    if L then L.mailSet, L.routeT = nil, nil end
    local B = DR.Bank
    if B and type(B.cand) == "table" then B.cand.stale = true end
    -- the candidates as the mailbox opened: what a letter of TSM's may carry (AM.NoteSend)
    local okM, list = pcall(function() return L and L:MailCandidates() end)
    AM.sendMap = okM and type(list) == "table" and list or nil
    if done then pcall(done) end
  end
  if AM.merging then return end
  local N, A = DR.Nav, DR.Account
  if (N and N.mailRun) or (A and A.q) or not AM.OwnSend() or AM.TsmLoaded() or not (L and L.MailCandidates) then return finish() end
  local pickup = (C_Container and C_Container.PickupContainerItem) or _G.PickupContainerItem
  if not pickup then return finish() end
  AM.merging = { steps = 0 }
  local function step()
    local m = AM.merging
    if not m then return end
    if m.steps >= MERGE_STEPS or (N and N.atMailbox == false) or cursorBusy() then return finish() end
    if (N and N.mailRun) or (A and A.q) then return finish() end
    local okC, cands = pcall(function() return L:MailCandidates() end)
    local mv = okC and AM.NextMerge(cands) or nil
    if not mv then return finish() end
    m.steps = m.steps + 1
    local ok1 = pcall(pickup, mv.src[1], mv.src[2])
    local ok2 = ok1 and pcall(pickup, mv.dst[1], mv.dst[2])
    if not (ok1 and ok2) or cursorBusy() then
      if ClearCursor then pcall(ClearCursor) end
      return finish()
    end
    if L then L.mailSet, L.routeT = nil, nil end
    if C_Timer and C_Timer.After then C_Timer.After(0.4, DR.Safe and DR.Safe("altmail merge", step) or step) else step() end
  end
  step()
end

---------------------------------------------------------------------------
-- plain words for the profile's categories, and what TSM sent
---------------------------------------------------------------------------
local CATEGORY = { cloth = { "cloth", "Tailoring" }, enchanting = { "enchanting materials", "Enchanting" },
  disenchant_greens = { "disenchant", "Enchanting" }, metal = { "metal" }, ore = { "ore" }, stone = { "stone" }, bars = { "bars" } }
-- "cloth: Tailoring" when the recipient has the profession, else "cloth"; never a raw id like disenchant_greens
function AM.CategoryWhy(cat, to)
  local e = CATEGORY[cat]
  if not e then return (tostring(cat):gsub("_", " ")) end
  if not e[2] then return e[1] end
  local bare = type(to) == "string" and to:gsub("%-.*$", "") or nil
  for _, a in ipairs(AM.Alts()) do
    if (a.to == to or a.name == to or a.name == bare) and a.profs[e[2]] then return e[1] .. ": " .. e[2] end
  end
  return e[1]
end

-- A letter that is not ours (TSM's Mailing; RecorderAdvice's SendMail hook says to whom): to one of your characters it writes
-- the bank ledger as for our own send. items = {{id, name, count}}; only a mail candidate, else the entry never closes.
function AM.NoteSend(to, items)
  if AM.ownLetter then AM.ownLetter = false AM.lastSend = nil return end
  local L, B = DR.Live, DR.Bank
  local known = {}
  local function add(c)
    if type(c) == "table" and c.itemID and not known[c.itemID] then known[c.itemID] = c end
  end
  for _, c in ipairs(AM.sendMap or {}) do add(c) end
  for _, c in ipairs(L and L.routeCache or {}) do add(c) end
  for _, c in ipairs(B and type(B.cand) == "table" and B.cand.list or {}) do add(c) end
  local out = {}
  for _, it in ipairs(type(items) == "table" and items or {}) do
    local c = known[it.id]
    if c then
      out[#out + 1] = { id = it.id, name = it.name, count = it.count, why = c.why or c.reason or "sent with TSM",
        kind = c.kind or "route", need = c.need }
    end
  end
  AM.lastSend = #out > 0 and { to = to, items = out } or nil
end
local function sentOk()
  local s = AM.lastSend
  AM.lastSend = nil
  if not (s and type(s.items) == "table" and #s.items > 0) then return end
  local A, B, L = DR.Account, DR.Bank, DR.Live
  if not (B and B.Sent and A and A.IsOwn and A.IsOwn(s.to)) then return end
  pcall(B.Sent, B, s.to, s.items)
end
DR:On("MAIL_SEND_SUCCESS", sentOk)
DR:On("MAIL_FAILED", function() AM.lastSend = nil end)
