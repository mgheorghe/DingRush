-- DingRush: the account (new #89, V6 C6b): what the account's other characters own and can do, as last seen.
-- The client shows an addon only the logged-in character (the bank, mail and recipes only with their window open:
-- new #6, DESIGN-V6 5.9), so each keeps a snapshot. Gold and bags only, never to another player or across a faction.
local _, DR = ...
local format, floor, max, min = string.format, math.floor, math.max, math.min
local tonumber, tostring, type, ipairs, pairs, pcall = tonumber, tostring, type, ipairs, pairs, pcall
local tsort = table.sort

local A = {}
DR.Account = A
A._ = {}

A.K = {
  KEEP = 100,         -- copper a helper keeps back for postage and the next letter
  MIN_GOLD = 100,     -- the least gold worth a trip over (1 silver)
  ROUND_SEC = 180,    -- log over to the helper, mail, log back (Chain.K.ALT_SEC: ESTIMATE)
  ASK_SEC = 60,       -- the main checks the helpers' snapshots this often at most
  STALE_DAYS = 3,     -- a part this old is shown as old
  BAG_LEVEL = 10,     -- bags from a helper count for a main up to this level (section 5.9)
  BAG_SLOTS = 6,      -- slots of a spare bag the client does not tell (the smallest bag: ESTIMATE)
  NEAR_LEVELS = 5,    -- the budget's milestone (the mount) counts when it is this many levels ahead or less
  MAKE_SEC = 600,     -- to make a helper and walk it to the capital's mailbox (section 5.9, ESTIMATE)
  TRIP_SEC = 150,     -- a selling trip, there and back (ESTIMATE)
  TRIP_ITEMS = 16,    -- items one trip clears (ESTIMATE)
  HORIZON_LEVELS = 10,-- the trips a helper spares are counted over this many levels
  PAYBACK = 1,        -- the offer is made when it spares at least this many times what it costs to make
  OFFER_SEC = 300,    -- the helper's number is worked out this often at most
  TAKE_SEC = 0.5,     -- the inbox queue's timer fallback
  RECORD_SEC = 5, RECIPES_MAX = 300, REQ_DAYS = 7,
}
local K = A.K

local function plain(v) if DR.Plain then return DR.Plain(v) end return v end
local num = DR.U.num
local function now() return time and time() or 0 end
local function money(c)
  local N = DR.Nav
  if N and N.FmtMoney then return N.FmtMoney(c) end
  return tostring(floor(tonumber(c) or 0)) .. "c"
end
local function mins(sec)
  local N = DR.Nav
  if N and N.FmtTime then return N.FmtTime(sec) end
  return floor(sec / 60 + 0.5) .. " min"
end
local function say(t) if DR.Print then DR.Print(t) end end

-- who and where
local function myKey() return DR.CharKey and DR.CharKey() or nil end
local function myName() local B = DR.Bank return B and B.Me and B.Me() or nil end
local function myWorld() local B = DR.Bank return B and B.World and B.World() or nil end
local function myFaction()
  local ok, f = pcall(function() return UnitFactionGroup and UnitFactionGroup("player") end)
  f = ok and plain(f) or nil
  return type(f) == "string" and f or nil
end
local myLevel = DR.U.level
-- The ruleset the client reports; a Hardcore realm is its own world of characters. Anything else is "normal".
function A.Ruleset()
  local G = _G.C_GameRules
  if G and G.IsHardcoreActive then
    local ok, v = pcall(G.IsHardcoreActive)
    if ok and plain(v) then return "hardcore" end
  end
  return "normal"
end
local function tagOf(key) return tostring(key or ""):match("^[^-]*%-(.*)$") or "" end

-- DingRushDB.stock[CharKey]: one snapshot per character, each part timed (<part>T; the bags' is t): name, world, faction,
-- ruleset, level, class, money, slots, spare, bags, bank, mail, recipes, equipped, equippedStr, bagRolls, wornBags, kits (gear/Kits.lua), bankGear (bank and mail only
-- while that window is open). Counts only for a character of the same faction, world and ruleset.
local function stock()
  if type(DingRushDB) ~= "table" then return nil end
  if type(DingRushDB.stock) ~= "table" then DingRushDB.stock = {} end
  return DingRushDB.stock
end
-- DingRushDB.account = {v, requests = {[helperKey] = {fromKey, from, to, gold, bags, level, t, state (open, sent,
--   cannot, done), cannotT, sentT, sentGold, sentBags, doneT}}, offer = {["<world>-<faction>"] = {boot, no, t}}}
local function db()
  if type(DingRushDB) ~= "table" then return nil end
  local d = DingRushDB.account
  if type(d) ~= "table" then d = { v = 1 }; DingRushDB.account = d end
  if type(d.requests) ~= "table" then d.requests = {} end
  if type(d.offer) ~= "table" then d.offer = {} end
  return d
end
A.DB = db
local function groupKey() return format("%s-%s", tostring(myWorld() or "?"), tostring(myFaction() or "?")) end

-- the snapshot of this character
local function readSlots()
  local C = C_Container
  local getF = (C and C.GetContainerNumFreeSlots) or _G.GetContainerNumFreeSlots
  if not (getF and DR.Bags) then return nil end
  local last = num(_G.NUM_BAG_SLOTS) or 4
  local free, worn = 0, 0
  for bag = 0, last do
    local okF, f = pcall(getF, bag)
    free = free + ((okF and num(f)) or 0)
    if bag > 0 and GetInventoryItemID then
      local okI, id = pcall(GetInventoryItemID, "player", DR.BagInvSlot(bag))
      if okI and num(id) then worn = worn + 1 end
    end
  end
  -- the filled slots are Core's snapshot (DR.Bags); with the free ones that is every slot
  return { total = free + #DR.Bags(last), free = free, equipped = worn }
end
A.ReadSlots = readSlots

-- bags lying in the bags (not worn) that can be mailed: {[itemID] = {slots, n, list = {{bag, slot}}}}
local function readSpare()
  local out = {}
  if not (DR.Bags and C_Item and C_Item.GetItemInfoInstant) then return out end
  for _, it in ipairs(DR.Bags(4)) do
    local info = it.info
    local id = type(info) == "table" and num(info.itemID)
    if id and not info.isBound then
      local ok, _, _, _, _, _, classID, subID = pcall(C_Item.GetItemInfoInstant, id)
      if ok and num(classID) == 1 and (num(subID) or 0) == 0 then
        local slots = K.BAG_SLOTS
        local link = info.hyperlink
        local st = DR.ItemStats(link)
        if st then
          local v = st.NUMBER_OF_BAG_SLOTS or st.NUMBER_OF_CONTAINER_SLOTS
          if num(v) then slots = num(v) end
        end
        local e = out[id]
        if not e then e = { slots = slots, n = 0, list = {} }; out[id] = e end
        e.n = e.n + 1
        e.list[#e.list + 1] = { bag = it.bag, slot = it.slot }
      end
    end
  end
  return out
end
A.ReadSpare = readSpare
local function spareSave(sp)
  local t = {}
  for id, e in pairs(sp) do t[id] = { slots = e.slots, n = e.n } end
  return t
end

local function copyRecipes()
  local lg = type(DingRushLog) == "table" and DingRushLog.recipes
  if type(lg) ~= "table" then return nil end
  local out, n = {}, 0
  for prof, book in pairs(lg) do
    if type(book) == "table" then
      local names, c = {}, 0
      local list = type(book.recipes) == "table" and book.recipes or book
      for k, r in pairs(list) do
        if c < K.RECIPES_MAX then
          local nm = type(r) == "table" and (r.name or (type(k) == "string" and k)) or (type(k) == "string" and k) or nil
          if nm and (type(r) ~= "table" or r.learned ~= false) then names[nm] = true; c = c + 1 end
        end
      end
      out[prof] = { skill = num(book.skill), max = num(book.max), n = c, names = names, t = num(book.t) }
      n = n + 1
    end
  end
  return n > 0 and out or nil
end

-- The "item:..." part of an item link (it keeps the suffix).
local function itemString(link)
  return type(link) == "string" and link:match("(item:[%-%d:]+)") or nil
end
A.ItemString = itemString
-- new #115: the worn gear {[slot] = itemID}, {[slot] = item string}, or nil when nothing is read (a closed game at
-- logout): never an empty table that would wipe the snapshot.
local function readEquipped()
  if not GetInventoryItemID then return nil end
  local ids, strs, n = {}, {}, 0
  for slot = 1, 19 do
    local ok, id = pcall(GetInventoryItemID, "player", slot)
    id = ok and num(plain(id)) or nil
    if id then
      ids[slot], n = id, n + 1
      local okL, link = pcall(GetInventoryItemLink or function() end, "player", slot)
      strs[slot] = (okL and itemString(plain(link))) or ("item:" .. id)
    end
  end
  if n == 0 then return nil end
  return ids, strs
end
A.ReadEquipped = readEquipped

-- the weapons and armour (class 2 and 4) in the bank: {{id, str, bound}}; only meaningful while the bank is open
local function readBankGear()
  local C = C_Container
  if not (C and C.GetContainerItemInfo and C_Item and C_Item.GetItemInfoInstant and DR.Bags) then return nil end
  local out = {}
  local function put(info)
    local id = type(info) == "table" and num(info.itemID)
    if not id then return end
    local ok, _, _, _, _, _, classID = pcall(C_Item.GetItemInfoInstant, id)
    classID = ok and num(classID) or nil
    if classID == 2 or classID == 4 then
      out[#out + 1] = { id = id, str = itemString(plain(info.hyperlink)) or ("item:" .. id), bound = info.isBound and true or nil }
    end
  end
  for _, it in ipairs(DR.Bags(10)) do
    if it.bag >= 5 then put(it.info) end
  end
  for slot = 1, num(_G.NUM_BANKGENERIC_SLOTS) or 24 do
    local ok, info = pcall(C.GetContainerItemInfo, -1, slot)
    if ok then put(info) end
  end
  return out
end
A.ReadBankGear = readBankGear

-- #938: {[itemID] = {random suffix id, ...}} of the bags' weapons and armour (0: none); nil when the bags can't be read
local function readBagRolls()
  if not (C_Item and C_Item.GetItemInfoInstant and DR.Bags) then return nil end
  local out = {}
  for _, it in ipairs(DR.Bags(4)) do
    local info = it.info
    local id = type(info) == "table" and num(info.itemID)
    local ok, _, _, _, _, _, classID = pcall(C_Item.GetItemInfoInstant, id or 0)
    local str = ok and id and (num(classID) == 2 or num(classID) == 4) and itemString(plain(info.hyperlink))
    if str then
      out[id] = out[id] or {}
      out[id][#out[id] + 1] = DR.RollOf(str)
    end
  end
  return out
end
A.ReadBagRolls = readBagRolls

-- the windows that are open (set by their events below): a window's snapshot is only read while it is open
A.windows = A.windows or {}

-- what: "bags" (default: money, slots, bags), "slots" (the bag slots and spare bags alone), "money", "bank", "mail",
-- "recipes", "equipped", "all" (the bank and the mail only for a window that is open)
function A.Record(what)
  local st = stock()
  local key = myKey()
  if not (st and key) then return end
  what = what or "bags"
  local all = what == "all"
  local C = DR.Chain
  if C and C.Record and not A.leaving then
    if what == "bags" or all then pcall(C.Record, "bags") end
    if (what == "bank" or all) and A.windows.bank then pcall(C.Record, "bank") end
    if (what == "mail" or all) and A.windows.mail then pcall(C.Record, "mail") end
  end
  local e = st[key]
  if type(e) ~= "table" then e = {}; st[key] = e end
  local t = now()
  e.name, e.world, e.faction = myName() or e.name, myWorld() or e.world, myFaction() or e.faction
  e.ruleset, e.level = A.Ruleset(), myLevel()
  if not e.class and UnitClass then
    local ok, _, file = pcall(UnitClass, "player")
    file = ok and plain(file) or nil
    if type(file) == "string" then e.class = file:upper() end
  end
  if what == "bags" or what == "money" or all then
    local m = num(GetMoney and GetMoney())
    -- (nothing live is written at logout: the game has emptied its APIs, the cached bag list has not)
    if m and not A.leaving then e.money, e.moneyT = m, t end
  end
  if (what == "bags" or what == "slots" or all) and not A.leaving then
    local s = readSlots()
    if s then e.slots, e.slotsT = s, t end
    local wb = DR.WornBags() -- #968
    if wb then e.wornBags, e.wornBagsT = wb, t end
    e.spare = spareSave(readSpare())
    e.bagRolls = what ~= "slots" and readBagRolls() or e.bagRolls
  end
  if (what == "equipped" or all) and not A.leaving then
    local ids, strs = readEquipped()
    if ids then e.equipped, e.equippedStr, e.equippedT = ids, strs, t end
  end
  if (what == "bank" or all) and A.windows.bank and not A.leaving then
    local g = readBankGear()
    if g then e.bankGear, e.bankGearT = g, t end
  end
  if what == "recipes" or all then
    local r = copyRecipes()
    if r then e.recipes, e.recipesT = r, t end
  end
  A.cache = nil
end

-- A.Owned(item[, wornSet]) -> {{me, who, where = "worn" | "bags" | "bank" | "mail", n, age}}: this character live, the others
-- of this realm, faction and ruleset from their snapshot. An alt's worn gear is unknown until its snapshot has `equipped`.
function A.Owned(item, wornSet)
  item = tonumber(item)
  local out = {}
  if not item then return out end
  local worn = false
  if type(wornSet) == "table" then
    worn = wornSet[item] == true -- the caller read the worn items once (Dungeon's, per build)
  elseif GetInventoryItemID then
    for inv = 1, 19 do
      if num(GetInventoryItemID("player", inv)) == item then worn = true break end
    end
  end
  local total = (C_Item and C_Item.GetItemCount and num(C_Item.GetItemCount(item, true)))
    or (GetItemCount and num(GetItemCount(item, true))) or 0
  local inBags = (C_Item and C_Item.GetItemCount and num(C_Item.GetItemCount(item, false)))
    or (GetItemCount and num(GetItemCount(item, false))) or total
  if worn then out[#out + 1] = { me = true, where = "worn", n = 1 } end
  local carried = max(0, inBags - (worn and 1 or 0))
  if carried > 0 then out[#out + 1] = { me = true, where = "bags", n = carried } end
  if total - inBags > 0 then out[#out + 1] = { me = true, where = "bank", n = total - inBags } end
  local st = stock()
  if not st then return out end
  local me, w, f, r = myKey(), myWorld(), myFaction(), A.Ruleset()
  if not f then return out end
  for key, e in pairs(st) do
    if key ~= me and type(e) == "table" and e.faction == f and (e.ruleset or "normal") == r
      and (not (w and e.world) or e.world == w) then
      local who = e.name or tostring(key):gsub("%-.*$", "")
      local function row(where, n, t) if (n or 0) > 0 then out[#out + 1] = { me = false, who = who, where = where, n = n, age = tonumber(t) and max(0, now() - tonumber(t)) or nil } end end
      row("bags", type(e.bags) == "table" and num(e.bags[item]) or 0, e.t)
      row("bank", type(e.bank) == "table" and num(e.bank[item]) or 0, e.bankT)
      row("mail", type(e.mail) == "table" and num(e.mail[item]) or 0, e.mailT)
      if type(e.equipped) == "table" then
        for _, id in pairs(e.equipped) do if num(id) == item then row("worn", 1, e.equippedT) break end end
      end
    end
  end
  return out
end

-- the other characters, as last seen
-- "just now" / "12 min ago" / "3 h ago" / "2 d ago"; nil without a time
function A.AgeText(t, at)
  t = tonumber(t)
  if not t then return nil end
  local s = max(0, (at or now()) - t)
  if s < 90 then return "just now" end
  if s < 3600 then return format("%d min ago", floor(s / 60 + 0.5)) end
  if s < 86400 then return format("%d h ago", floor(s / 3600 + 0.5)) end
  return format("%d d ago", floor(s / 86400 + 0.5))
end
local function ageOf(t) t = tonumber(t) return t and max(0, now() - t) or nil end

-- the characters of this world, faction and ruleset other than this one: {key, name, to, level, class, money,
-- moneyAge, free, total, slotsAge, spareBags (how many), spareSlots, bagsAge, bankAge, mailAge, recipes, recipesAge,
-- isBankAlt}, the bank alt first, then the most gold
function A.Helpers()
  local st = stock()
  local out = {}
  if not st then return out end
  local me, w, f, r = myKey(), myWorld(), myFaction(), A.Ruleset()
  if not f then return out end
  local B = DR.Bank
  local okA, altTo = pcall(function() return B and B.Alt and B:Alt() end)
  local alt, altTag
  if okA and altTo and B.Split then alt, altTag = B.Split(altTo) end
  local mytag = tagOf(me)
  altTag = altTag or (mytag ~= "" and mytag or nil) -- (#1258: a name alone is under this character's tag)
  for key, e in pairs(st) do
    if key ~= me and type(e) == "table" and e.faction == f and (e.ruleset or "normal") == r
      and (not (w and e.world) or e.world == w) and (e.name or key) then
      local name = e.name or tostring(key):gsub("%-.*$", "")
      local tag = tagOf(key)
      local spareBags, spareSlots = 0, 0
      for _, s in pairs(type(e.spare) == "table" and e.spare or {}) do
        spareBags = spareBags + (num(s.n) or 0)
        spareSlots = spareSlots + (num(s.n) or 0) * (num(s.slots) or K.BAG_SLOTS)
      end
      local rec
      if type(e.recipes) == "table" then
        rec = {}
        for prof, b in pairs(e.recipes) do rec[#rec + 1] = { prof = prof, skill = b.skill, n = b.n } end
        tsort(rec, function(a, b2) return a.prof < b2.prof end)
      end
      out[#out + 1] = { key = key, name = name, to = (tag == "" or tag == mytag) and name or (name .. "-" .. tag),
        level = num(e.level), class = e.class, money = num(e.money), moneyAge = ageOf(e.moneyT),
        free = type(e.slots) == "table" and num(e.slots.free) or nil, total = type(e.slots) == "table" and num(e.slots.total) or nil,
        slotsAge = ageOf(e.slotsT), spareBags = spareBags, spareSlots = spareSlots, bagsAge = ageOf(e.t),
        bankAge = ageOf(e.bankT), mailAge = ageOf(e.mailT), recipes = rec, recipesAge = ageOf(e.recipesT),
        isBankAlt = alt ~= nil and name == alt and (altTag == nil or tag == "" or tag == altTag) }
    end
  end
  tsort(out, function(a, b)
    if a.isBankAlt ~= b.isBankAlt then return a.isBankAlt end
    if (a.money or 0) ~= (b.money or 0) then return (a.money or 0) > (b.money or 0) end
    return a.key < b.key
  end)
  return out
end

-- is this name one of the account's characters here (a letter goes to nobody else)
function A.IsOwn(name)
  if type(name) ~= "string" or name == "" then return false end
  local bare = name:gsub("%-.*$", "")
  for _, h in ipairs(A.Helpers()) do
    if h.to == name or h.name == name or h.name == bare then return true end
  end
  return false
end

local function ageSuffix(age)
  if not age then return "never seen" end
  local t = A.AgeText(now() - age)
  return age >= K.STALE_DAYS * 86400 and (t .. ", old") or t
end

-- One helper as the main reads it, a line each: "Helper-Realm: level 3 mage"; "gold 4g 20s (2 h ago)" ...
function A.Lines(h)
  local cls = type(h.class) == "string" and h.class:lower():gsub("_", " ") or "character"
  local out = { format("%s: %s%s%s", h.name, h.level and format("level %d ", h.level) or "", cls,
    h.isBankAlt and " (bank alt)" or "") }
  out[#out + 1] = format("  gold %s (%s)", h.money and money(h.money) or "?", ageSuffix(h.moneyAge))
  out[#out + 1] = format("  bags %s free of %s slots (%s)%s", h.free and tostring(h.free) or "?", h.total and tostring(h.total) or "?",
    ageSuffix(h.slotsAge), h.spareBags > 0 and format(", %d spare bag%s to send", h.spareBags, h.spareBags == 1 and "" or "s") or "")
  out[#out + 1] = format("  bank %s, mail %s", h.bankAge and ("seen " .. ageSuffix(h.bankAge)) or "not seen yet",
    h.mailAge and ("seen " .. ageSuffix(h.mailAge)) or "not seen yet")
  if h.recipes then
    local parts = {}
    for _, r in ipairs(h.recipes) do parts[#parts + 1] = format("%s %s", r.prof, r.skill and tostring(r.skill) or "?") end
    out[#out + 1] = format("  recipes %s (%s)", table.concat(parts, ", "), ageSuffix(h.recipesAge))
  end
  return out
end

A._.plain, A._.now, A._.money, A._.mins = plain, now, money, mins
A._.say, A._.myKey, A._.myName, A._.tagOf = say, myKey, myName, tagOf
A._.stock, A._.db, A._.groupKey, A._.readSlots = stock, db, groupKey, readSlots
A._.readSpare = readSpare
