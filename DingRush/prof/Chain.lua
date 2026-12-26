-- Craft, part 8/8 (#153): a quest item you make (new #29, DR.Chain).
local _, DR = ...
local Craft = DR.Craft
local floor, min, max = math.floor, math.min, math.max
local format, tostring, type, pairs, ipairs, pcall = string.format, tostring, type, pairs, ipairs, pcall
local tsort = table.sort
-- #153: the earlier parts' locals (Craft._)
local DOT, TIMES, num, money, itemName = Craft._.DOT, Craft._.TIMES, Craft._.num, Craft._.money, Craft._.itemName
local mapName = Craft._.mapName
-- A quest item you make shows its chain on NOW, never "In the area" of a zone where no mob drops it (#29). DR.Chain.
-- Held, options (in seconds of play) and the why row: docs/PROF-NOTES.md (Chain).
do
  local Chain = { K = {
    NODE_SEC = 60,      -- s to find and mine one common ore on a levelling route. ESTIMATE
    RARE_SEC = 240,     -- ... a rare one (it spawns on a common type's spots). ESTIMATE
    CRAFT_SEC = 5, -- a smelt or a craft (the router's CRAFT.SEC)
    BANK_SEC = 20,      -- at the banker: open, take
    MAIL_SEC = 15,      -- at a mailbox: open, take
    ALT_SEC = 180,      -- log over to the alt, mail it, log back. ESTIMATE
    AH_SEC = 45,        -- at the auction house: search, buy
    LEARN_SEC = 300, -- to a trainer for a recipe you lack (the router's CRAFT.LEARN_SEC)
    FAR_SEC = 900,      -- a place on another continent, or none known
    POSTAGE = 30,       -- copper a letter
    MEMO_SEC = 5, MOVE_YD = 25, RECORD_SEC = 5,
    STALE_DAYS = 3,     -- an alt's snapshot this old says when it was seen
    -- what the auction house asks for one when no price addon says (copper; ESTIMATE: Classic's usual)
    PRICE = { [2770] = 40, [2840] = 60, [2771] = 50, [3576] = 80, [2841] = 100, [2775] = 120, [2842] = 150,
      [2772] = 150, [3575] = 200, [2776] = 600, [3577] = 800, [3859] = 400, [3858] = 300, [3860] = 450,
      [7911] = 2000, [6037] = 2500, [10620] = 400, [12359] = 500 },
  } }
  DR.Chain = Chain
  local K = Chain.K
  Chain.ver = 0 -- moves with every snapshot (the memo's key)
  -- the ores: item -> its vein (name, GatherMate2 node ids, the Mining it needs; on: the common types whose spots
  -- it spawns on, Live.RARE_WITH)
  Chain.ORE = {
    [2770] = { name = "Copper Vein", nodes = { 201 }, req = 1 },
    [2771] = { name = "Tin Vein", nodes = { 202 }, req = 65 },
    [2775] = { name = "Silver Vein", nodes = { 204, 209 }, req = 75, on = { 202 } },
    [2772] = { name = "Iron Deposit", nodes = { 203 }, req = 125 },
    [2776] = { name = "Gold Vein", nodes = { 205, 210 }, req = 155, on = { 203 } },
    [3858] = { name = "Mithril Deposit", nodes = { 206, 207 }, req = 175 },
    [7911] = { name = "Truesilver Deposit", nodes = { 208, 211 }, req = 230, on = { 206 } },
    [10620] = { name = "Small Thorium Vein", nodes = { 214, 213, 215, 212 }, req = 245 },
  }
  local GM_MINE = { gm = "Mining", data = "GatherMateData2MineDB" } -- (Live:Nodes reads these two)

  local function plain(v) if DR.Plain then return DR.Plain(v) end return v end
  local function getCount(id, bank)
    local f = (C_Item and C_Item.GetItemCount) or GetItemCount
    if not (f and id) then return 0 end
    local ok, n = pcall(f, id, bank and true or false)
    n = ok and num(n) or 0
    DR.Craft.Watch(id, bank, n) -- (#1023: the bag mark watches it)
    return n
  end
  local function dbGet(db, id, field)
    local D = DR.Data.DB(db)
    if not (type(D) == "table" and D.Get and id) then return nil end
    local ok, v = pcall(D.Get, id, field)
    if ok then return v end
    return nil
  end
  local function nameOf(id)
    local n = itemName(id)
    if n then return n end
    n = dbGet("ItemDB", id, "name")
    return type(n) == "string" and n or ("item " .. tostring(id))
  end
  local function now0() return time and time() or 0 end
  local myLevel = DR.U.level
  local function myFac()
    local ok, f = pcall(function() return UnitFactionGroup and UnitFactionGroup("player") end)
    f = ok and plain(f) or nil
    return type(f) == "string" and f or nil
  end
  local function myWorld() local B = DR.Bank; return B and B.World and B.World() or nil end
  local function myName() local B = DR.Bank; return B and B.Me and B.Me() or nil end
  -- the bank alt's name and name tag (#1258; no tag in the address: this character's own)
  local function bankAlt()
    local B = DR.Bank
    if not (B and B.Alt) then return nil end
    local ok, to = pcall(B.Alt, B)
    to = ok and to or nil
    if not (to and B.Split) then return to end
    local n, t = B.Split(to)
    return n, t or (B.Tag and B.Tag()) or nil
  end

  ---------------------------------------------------------------- the snapshots (DingRushDB.stock[CharKey])
  -- the bags (DR.Bags: 0-4), or the bank (its bags 5-10 through DR.Bags, and the bank's own slots)
  local function readBags(bank)
    local C = C_Container
    if not (C and C.GetContainerItemInfo) then return nil end
    local t = {}
    local function put(info)
      local id = type(info) == "table" and num(info.itemID)
      if id then t[id] = (t[id] or 0) + (num(info.stackCount) or 1) end
    end
    for _, it in ipairs(DR.Bags(bank and 10 or 4)) do
      if (it.bag >= 5) == (bank and true or false) then put(it.info) end
    end
    if bank then
      for slot = 1, num(_G.NUM_BANKGENERIC_SLOTS) or 24 do
        local ok, info = pcall(C.GetContainerItemInfo, -1, slot)
        if ok then put(info) end
      end
    end
    return t
  end
  local function readMail()
    if not (GetInboxNumItems and GetInboxItem) then return nil end
    local ok, n = pcall(GetInboxNumItems)
    n = ok and num(n) or 0
    local per = num(_G.ATTACHMENTS_MAX_RECEIVE) or 12
    local t = {}
    for i = 1, n do
      for a = 1, per do
        local okI, _, id, _, c = pcall(GetInboxItem, i, a)
        id = okI and num(id)
        if id then t[id] = (t[id] or 0) + (num(c) or 1) end
      end
    end
    return t
  end
  local function stockDB()
    if type(DingRushDB) ~= "table" then return nil end
    if type(DingRushDB.stock) ~= "table" then DingRushDB.stock = {} end
    return DingRushDB.stock
  end
  -- what = "bags" (default), "bank" (while the bank is open) or "mail" (while the mailbox is open)
  function Chain.Record(what)
    local db = stockDB()
    if not (db and DR.CharKey) then return end
    local key = DR.CharKey()
    local e = db[key]
    if type(e) ~= "table" then e = {}; db[key] = e end
    e.name, e.world, e.faction = myName() or e.name, myWorld() or e.world, myFac() or e.faction
    local t
    if what == "bank" then
      t = readBags(true)
      if t then e.bank, e.bankT = t, now0() end
    elseif what == "mail" then
      t = readMail()
      if t then e.mail, e.mailT = t, now0() end
    else
      t = readBags(false)
      if t then e.bags, e.t = t, now0() end
    end
    if t then Chain.ver = Chain.ver + 1 end
        -- new #109: the bank or mail as last seen moved: the profession rows count them (Craft:Advise's memo key)
    if t and (what == "bank" or what == "mail") then
      -- stacks, units, an id sum and an id x count sum: moving units between ids still changes it (#197)
      local ns, units, a, b = 0, 0, 0, 0
      for id0, n0 in pairs(t) do
        local id, n = num(id0) or 0, num(n0) or 0
        ns, units = ns + 1, units + n
        a, b = (a + id) % 2147483647, (b + id * n) % 2147483647
      end
      local sig = ns .. ":" .. units .. ":" .. a .. ":" .. b
      e.holdSig = type(e.holdSig) == "table" and e.holdSig or {}
      if e.holdSig[what] ~= sig then e.holdSig[what] = sig; Craft.holdVer = (Craft.holdVer or 0) + 1 end
    end
  end
  do
    local pending, bankOpen = false, false
    local function soon()
      if pending or not (C_Timer and C_Timer.After) then return end
      pending = true
      C_Timer.After(K.RECORD_SEC, DR.Safe("chain stock", function()
        pending = false
        Chain.Record("bags")
        if bankOpen then Chain.Record("bank") end
      end))
    end
    DR:On("BAG_UPDATE_DELAYED", DR.Safe("chain stock", soon))
        -- new #115: nothing is read at logout (the game has emptied its APIs by then: the cached bag list outlives them)
    DR:On("BANKFRAME_OPENED", DR.Safe("chain stock", function() bankOpen = true; Chain.Record("bank") end))
    DR:On("PLAYERBANKSLOTS_CHANGED", DR.Safe("chain stock", function() if bankOpen then Chain.Record("bank") end end))
    DR:On("BANKFRAME_CLOSED", DR.Safe("chain stock", function() bankOpen = false end))
        -- new #115: the inbox is read only while the mailbox is open (it is also updated at login, empty)
    local mailOpen = false
    DR:On("MAIL_SHOW", DR.Safe("chain stock", function() mailOpen = true end))
    DR:On("MAIL_CLOSED", DR.Safe("chain stock", function() mailOpen = false end))
    DR:On("MAIL_INBOX_UPDATE", DR.Safe("chain stock", function() if mailOpen then Chain.Record("mail") end end))
  end

  -- Chain.Held(item, cache) -> {bags, bank, mail, alts = {{name, n, bankAlt, t}} (most first, the bank alt first on a tie), total}.
  -- cache (#109, optional): one table per caller's build, so what doesn't depend on the item (your key, world and faction, the bank alt,
  -- the other characters, the ledger) is read once, not once per item
  function Chain.Held(item, cache)
    item = num(item)
    local h = { bags = 0, bank = 0, mail = 0, alts = {}, total = 0 }
    if not item then return h end
    h.bags = getCount(item)
    h.bank = max(0, getCount(item, true) - h.bags)
    local c = cache
    if not (c and c.ready) then
      c = c or {}
      c.db = type(DingRushDB) == "table" and type(DingRushDB.stock) == "table" and DingRushDB.stock or {}
      c.key = DR.CharKey and DR.CharKey()
      c.mine = c.key and c.db[c.key]
      c.me = myName()
      c.alt, c.altTag = bankAlt()
      c.w, c.f = myWorld(), myFac()
      local B = DR.Bank
      c.tag = B and B.Tag and B.Tag() or nil
      local okL, Lg = pcall(function() return B and B.Ledger and B:Ledger() end)
      c.ledger = okL and type(Lg) == "table" and Lg or {}
      c.ready = true
    end
    local db, key, mine = c.db, c.key, c.mine
    if type(mine) == "table" then
      if type(mine.bank) == "table" then h.bank = max(h.bank, num(mine.bank[item]) or 0) end
      if type(mine.mail) == "table" then h.mail = num(mine.mail[item]) or 0 end
    end
    local me, alt, altTag, myTag = c.me, c.alt, c.altTag, c.tag
    local w, f = c.w, c.f
    -- #1258: a character is its name and its name tag: one row per character, shown by its mail address
    local all, byKey, byName = {}, {}, {}
    local function isAlt(name, tag) return alt ~= nil and name == alt and (altTag == nil or tag == nil or tag == altTag) end
    local function row(name, tag, n, t)
      local a = { name = (tag == nil or tag == myTag) and name or (name .. "-" .. tag), n = n, t = t, bankAlt = isAlt(name, tag) }
      all[#all + 1] = a
      if tag then byKey[name .. "-" .. tag] = a end
      if not (byName[name] and byName[name].bankAlt) then byName[name] = a end
      return a
    end
    for k, e in pairs(db) do
      if k ~= key and type(e) == "table" and (not (w and e.world) or e.world == w) and (not (f and e.faction) or e.faction == f) then
        local n = (type(e.bags) == "table" and num(e.bags[item]) or 0) + (type(e.bank) == "table" and num(e.bank[item]) or 0)
        local tag = tostring(k):match("^[^-]*%-(.+)$")
        row(e.name or (tostring(k):gsub("%-.*$", "")), tag, n, num(e.t) or num(e.bankT))
      end
    end
    -- the ledger: what went to the bank alt after it was last seen, and what it mailed back since you read your mail
    for _, e in ipairs(c.ledger) do
      if type(e) == "table" and num(e.id) == item and e.from == me and (e.fromTag == nil or myTag == nil or e.fromTag == myTag) then
        local n = num(e.n) or 1
        if e.state == "back" then
          if (num(e.backT) or 0) > (type(mine) == "table" and num(mine.mailT) or 0) then h.mail = h.mail + n end
        elseif e.state ~= "listed" and e.kind ~= "ah" and e.kind ~= "buy" and e.to then -- (#248: an errand is no stock)
          local a
          if e.toTag then a = byKey[e.to .. "-" .. e.toTag] else a = byName[e.to] end
          a = a or row(e.to, e.toTag, 0)
          if (num(e.t) or 0) > (a.t or 0) then a.n = a.n + n end
        end
      end
    end
    for _, a in ipairs(all) do if a.n > 0 then h.alts[#h.alts + 1] = a end end
    tsort(h.alts, function(a, b)
      if a.n ~= b.n then return a.n > b.n end
      if a.bankAlt ~= b.bankAlt then return a.bankAlt end
      return tostring(a.name) < tostring(b.name)
    end)
    h.total = h.bags + h.bank + h.mail
    for _, a in ipairs(h.alts) do h.total = h.total + a.n end
    return h
  end

  ---------------------------------------------------------------- places
  local function dist(a, b)
    local N = DR.Nav
    if not (a and b and N and N.PointDistance) then return nil end
    return N.PointDistance(a, b)
  end
  local function walk(d) if not d then return K.FAR_SEC end return DR.Value.DetourSec(d) end
  local function nearestOf(list, from)
    local best, bd
    for _, p in ipairs(list or {}) do
      local d = dist(from, p)
      if d and (not bd or d < bd) then best, bd = p, d end
    end
    return best, bd
  end
  local function placeOf(p)
    if not p then return nil end
    local U = DR.UI
    if U and U.PlaceName then
      local ok, _, sub, zone = pcall(U.PlaceName, DR.Nav, p.map, p.x, p.y)
      if ok and (sub or zone) then return sub or zone end
    end
    return mapName(p.map)
  end
  -- bankers and auctioneers of the services index (Live:BuildServices), kept per index
  local svcFor, svcList = nil, {}
  local function services(flag)
    local L = DR.Live
    local svc = L and type(L.services) == "table" and L.services or nil
    if svc ~= svcFor then svcFor, svcList = svc, {} end
    if not svc then return {} end
    local l = svcList[flag]
    if l then return l end
    l = {}
    for ui, list in pairs(svc) do
      for _, n in ipairs(type(list) == "table" and list or {}) do
        if n[flag] and n.x and n.y then l[#l + 1] = { map = ui, x = n.x, y = n.y, name = n.name, npc = n.id } end
      end
    end
    svcList[flag] = l
    return l
  end
  local function mailboxNear(from)
    local p, d = nearestOf(Craft.Stations("Mailbox"), from)
    if p then return p, d end
    local L = DR.Live
    if L and L.NearestInn and from then -- the mailbox by the inn (Map.lua)
      local ok, inn = pcall(L.NearestInn, L, from.map, from.x, from.y)
      if ok and type(inn) == "table" then return { map = inn.map, x = inn.x, y = inn.y }, dist(from, inn) end
    end
    return nil
  end
  -- the nearest known vein of an ore: GatherMate2's on your map (an actual vein first, a common type's spot where it
  -- spawns next), else the world data's spawns; {map, x, y, name}, yards
  local function veinNear(ore, from)
    local o = Chain.ORE[ore]
    if not (o and from) then return nil end
    local L = DR.Live
    if L and L.Nodes then
      local okN, c = pcall(L.Nodes, L, GM_MINE, from.map)
      if okN and type(c) == "table" and (c.n or 0) > 0 then
        local want = {}
        for _, id in ipairs(o.nodes) do want[id] = 1 end
        for _, id in ipairs(o.on or {}) do want[id] = want[id] or 2 end
        local t = GetTime and GetTime() or 0
        for pass = 1, 2 do
          local best, bd
          for i = 1, c.n do
            if want[c.id[i]] == pass then
              local key = from.map .. ":" .. tostring(c.key[i])
              local gone = ((L.visited and L.visited[key]) or 0) > t or (L.NearMined and L:NearMined(from.map, c.x[i], c.y[i], t))
              if not gone then
                local p = { map = from.map, x = c.x[i] * 100, y = c.y[i] * 100, name = o.name, spot = pass == 2 }
                local d = dist(from, p)
                if d and (not bd or d < bd) then best, bd = p, d end
              end
            end
          end
          if best then return best, bd end
        end
      end
    end
    local p, d = nearestOf(Craft.Stations(o.name), from)
    if p then return { map = p.map, x = p.x, y = p.y, name = o.name }, d end
    return nil
  end
    -- new #109: the place finders, shared with the profession rows (Mats.lua): one resolver for quest chains and rows
  --   Chain.Places.Bank(from) / .AH(from) / .Mailbox(from) / .Forge(from) / .Vein(ore, from) -> {map, x, y, name}, yd
  --   Chain.Places.Name(p) -> "Ironforge bank"-style place name (the subzone, else the zone)
  Chain.Places = {
    Bank = function(from) return nearestOf(services("bank"), from) end,
    AH = function(from) return nearestOf(services("ah"), from) end,
    Mailbox = function(from) return mailboxNear(from) end,
    Forge = function(from) return nearestOf(Craft.Stations("Forge"), from) end,
    Vein = function(ore, from) return veinNear(ore, from) end,
    Name = function(p0) return placeOf(p0) end,
  }

  ---------------------------------------------------------------- prices and seconds
    -- The auction price of one (Craft.AHPrice, else K.PRICE as "estimate"); the router's CRAFT.Of reads it.
  function Chain.BuyPrice(item)
    item = num(item)
    if not item then return nil end
    local v, from = Craft.AHPrice(item)
    if num(v) and num(v) > 0 then return num(v), from end
    if K.PRICE[item] then return K.PRICE[item], "estimate" end
    return nil
  end
    -- seconds to gather n of a mat you can gather (an ore, your Mining at its vein's), else nil (the router's CRAFT.Of)
  function Chain.GatherSec(item, n)
    local o = Chain.ORE[num(item) or 0]
    if not o then return nil end
    local rank = Craft.ProfRank("Mining")
    if not (rank and rank >= o.req) then return nil end
    return max(1, num(n) or 1) * (o.on and K.RARE_SEC or K.NODE_SEC)
  end
  local function priced(copper, level) return (DR.Value.Of({ copper = copper or 0 }, { level = level })) end
  local function fmtT(sec) local N = DR.Nav; return (N and N.FmtTime and N.FmtTime(sec)) or (floor(sec + 0.5) .. "s") end

  -- the ways to get n of `item` that the account holds: the bank, the mail, an alt. {kind, of, n, sec, wp, title, act,
  -- why}; act is what to do ("You have 1 Silver Bar in your bank · Ironforge bank").
  local function holdWays(ways, item, nm, n, h, from, level)
    if h.bank > 0 then
      local p, d = nearestOf(services("bank"), from)
      local zone = p and mapName(p.map)
      local sec = walk(d) + K.BANK_SEC
      ways[#ways + 1] = { kind = "bank", of = item, n = min(n, h.bank), sec = sec, wp = p,
        title = "Bank: " .. tostring(zone or "a banker"),
        act = format("You have %d %s in your bank%s%s", h.bank, nm, DOT, zone and (zone .. " bank") or "any bank"),
        why = format("%d %s in your bank ~%s", h.bank, nm, fmtT(sec)) }
    end
    if h.mail > 0 then
      local p, d = mailboxNear(from)
      local place = p and placeOf(p)
      local sec = walk(d) + K.MAIL_SEC
      ways[#ways + 1] = { kind = "mail", of = item, n = min(n, h.mail), sec = sec, wp = p,
        title = "Mailbox: " .. tostring(place or "the nearest"),
        act = format("%d %s in your mail%smailbox%s", h.mail, nm, DOT, place and (", " .. place) or ""),
        why = format("%d %s in your mail ~%s", h.mail, nm, fmtT(sec)) }
    end
    local a = h.alts[1]
    if a then
      local p, d = mailboxNear(from)
      local who = a.bankAlt and "your bank alt" or tostring(a.name)
      local age = a.t and (now0() - a.t) / 86400 or 0
      local seen = age >= K.STALE_DAYS and format(" (seen %d days ago)", floor(age)) or ""
      local sec = K.ALT_SEC + walk(d) + K.MAIL_SEC + priced(K.POSTAGE, level)
      ways[#ways + 1] = { kind = "alt", of = item, n = min(n, a.n), sec = sec, wp = p, alt = a.name,
        title = "Mailbox: " .. tostring(p and placeOf(p) or "the nearest"),
        act = format("%s %s%d on %s%s: mail it", nm, TIMES, a.n, who, seen),
        why = format("%d %s on %s ~%s", a.n, nm, who, fmtT(sec)) }
    end
  end
  -- what the account holds is used first (NOW says so first): a way that starts with something held (the bank, the
  -- mail, an alt) or the craft with every mat in the bags, the cheapest of those; else the cheapest way
  local HELD = { bank = true, mail = true, alt = true, ready = true }
  local function cheapest(ways)
    local best, held
    for _, w in ipairs(ways) do
      if not best or w.sec < best.sec then best = w end
      if HELD[w.kind] or w.ready then
        if not held or w.sec < held.sec then held = w end
      end
    end
    return held or best
  end
  local function auctionWalk(from, q)
    local ah, d = nearestOf(services("ah"), from)
    local N = DR.Nav
    local tj = N and N.turninAt and q and N.turninAt[q]
    local ts = tj and type(N.steps) == "table" and N.steps[tj]
    if ah and type(ts) == "table" then -- (on the way to the turn-in: the walk from there)
      local dt = dist(ts, ah)
      if dt and (not d or dt < d) then d = dt end
    end
    return ah, d
  end
  local function andList(t)
    if #t <= 1 then return t[1] or "" end
    return table.concat(t, ", ", 1, #t - 1) .. " and " .. t[#t]
  end
  local function upper1(t) return (t:gsub("^%l", string.upper)) end

  -- The chain for `need` of `item` (quest q) when the bags hold fewer: {phase, line, short, tip, wp, title, how, none,
  -- ways, why}, or nil (the bags hold them, or nothing makes it). cs: the craft step's facts (CRAFT.Step) when it is one.
  function Chain:Plan(item, need, q, name, from, cs)
    local level = myLevel()
    local nm = (type(name) == "string" and name ~= "") and name or nameOf(item)
    local h = Chain.Held(item)
    if h.bags >= need then return nil end
    local miss = need - h.bags
    local r = Craft.MadeBy(item, cs and cs.prof)
    local c = r and Craft.QuestCraft(item, miss, cs and cs.prof, nm)
    if not c then return nil end
    local smelt = c.prof == "Mining"
    local recipe = r.recipe or (smelt and ("Smelt " .. nm:gsub(" Bar$", ""))) or nm
    local ways, none = {}, h.total == 0
    holdWays(ways, item, nm, miss, h, from, level)
    -- the craft: its mats (held, gathered, bought), then the station
    local station = c.station
    local st, sd
    if station then st, sd = nearestOf(Craft.Stations(station), from) end
    local stPlace = st and placeOf(st)
    local matNames, matHave, first, chainSec, craftWay = {}, {}, nil, 0, nil
    if not c.can then
      for _, m in ipairs(c.mats or {}) do
        local mn = m.name or nameOf(m.item)
        matNames[#matNames + 1] = mn
        local mh = Chain.Held(m.item)
        if mh.bags > 0 then matHave[#matHave + 1] = format("you have %d %s", mh.bags, mn) end
        if mh.total > 0 then none = false end
        local mlack = (m.need or 0) - mh.bags
        if mlack > 0 then
          local mways = {}
          holdWays(mways, m.item, mn, mlack, mh, from, level)
          local g = Chain.GatherSec(m.item, mlack)
          if g then
            local o = Chain.ORE[m.item]
            local p = veinNear(m.item, from)
            mways[#mways + 1] = { kind = "gather", of = m.item, n = mlack, sec = g, wp = p, title = "Mine: " .. o.name,
              act = format("Mine a %s for %s", o.name, mn), noNode = p == nil,
              why = format("mine %d %s ~%s", mlack, mn, fmtT(g)) }
          end
          local vend = Craft.VendorPrice(m.item)
          -- (a mat you can gather is mined, or the item bought whole: not its ore at the auction house)
          local each = vend or (not g and Chain.BuyPrice(m.item)) or nil
          if each then
            local ah, d = nil, nil
            if not vend then ah, d = auctionWalk(from, q) end
            local sec = priced(each * mlack, level) + (vend and K.MAIL_SEC or (walk(d) + K.AH_SEC))
            mways[#mways + 1] = { kind = "buy", of = m.item, n = mlack, sec = sec, wp = ah,
              title = ah and ("Auction house: " .. tostring(mapName(ah.map))) or nil,
              act = format("Buy %d %s%s", mlack, mn, vend and " at a vendor" or " at the auction house"),
              why = format("buy %d %s ~%s (~%s)", mlack, mn, money(each * mlack), fmtT(sec)), copper = each * mlack }
          end
          local best = cheapest(mways)
          if not best then chainSec = nil break end
          chainSec = chainSec + best.sec
          first = first or best
        end
      end
    end
    if not c.can and chainSec then
      local sec = chainSec + walk(sd) + (c.crafts or 1) * K.CRAFT_SEC + (c.learned == false and K.LEARN_SEC or 0)
      local act, short
      if smelt then
        -- "Smelt Silver Ore into a Silver Bar at a forge · you have 4 Silver Ore · forge: Lakeshire"
        local into = miss > 1 and format("%d %ss", miss, nm) or ("a " .. nm)
        act = format("Smelt %s into %s at %s", andList(matNames), into, st and "a forge" or "any forge (blacksmith)")
        short = act
        if #matHave > 0 then act = act .. DOT .. table.concat(matHave, ", ") end
        if st and stPlace then act = act .. DOT .. "forge: " .. stPlace end
      else
        act = Craft.CraftLine(cs or c) .. ((station and not st) and format(" at any %s", tostring(station):lower()) or "")
        short = act
      end
      if c.learned == false then act = format("Learn %s at a %s trainer, then: %s", recipe, tostring(c.prof), act) end
      craftWay = { kind = "craft", of = item, n = miss, sec = sec, wp = st, short = short, ready = not first,
        title = st and format("%s: %s", tostring(station), tostring(stPlace or mapName(st.map) or "")) or nil,
        act = act, why = format("%s%s ~%s", smelt and "smelt" or "craft", first and (" after: " .. first.why) or "", fmtT(sec)) }
      if first then
        -- NOW is the first mat's way; the craft follows ("Mine a Silver Vein for Silver Ore, then smelt it at a forge")
        local then0 = smelt and "then smelt it at a forge" or ("then " .. tostring(c.verb or "craft"):lower() .. " it")
        local act1 = first.act .. ", " .. then0 .. (first.noNode and (DOT .. "no vein known nearby") or "")
        ways[#ways + 1] = { kind = first.kind, of = first.of, n = first.n, sec = sec, wp = first.wp, title = first.title,
          act = act1, short = first.act, why = craftWay.why, copper = first.copper, chain = true }
      else
        ways[#ways + 1] = craftWay
      end
    end
    -- buy the item itself at the auction house
    local buy
    local each, src = Chain.BuyPrice(item)
    if each then
      local ah, d = auctionWalk(from, q)
      local copper = each * miss
      local sec = priced(copper, level) + walk(d) + K.AH_SEC
      buy = { kind = "buy", of = item, n = miss, sec = sec, wp = ah, copper = copper, src = src,
        title = ah and ("Auction house: " .. tostring(mapName(ah.map))) or nil,
        act = format("Buy %d %s at the auction house%s~%s", miss, nm, DOT, money(copper)),
        short = format("Buy %d %s at the auction house", miss, nm),
        why = format("buy %d %s at the auction house ~%s%s (~%s with the walk)", miss, nm, money(copper),
          src == "estimate" and " (an estimate)" or "", fmtT(sec)) }
    end
    -- you can't make it: say why, and price learning it against buying it
    local learn
    if c.can then
      local gap = max(0, (r.skill or c.skill or 1) - (c.rank or 0))
      local tau = DR.Value.POINT and DR.Value.POINT.TAU and DR.Value.POINT.TAU[c.prof]
      local per = type(tau) == "table" and tau[1] or 60
      learn = { kind = "learn", sec = gap * per + K.LEARN_SEC, to = r.skill or c.skill,
        why = format("train %s to %d ~%s", tostring(c.prof), r.skill or c.skill or 0, fmtT(gap * per + K.LEARN_SEC)) }
      local can = (c.rank and r.skill) and format("%s needs %s %d (you have %d)", recipe, tostring(c.prof), r.skill, c.rank)
        or format("%s: %s", recipe, tostring(c.can))
      if buy and buy.sec <= learn.sec then
        ways[#ways + 1] = { kind = "buy", of = item, n = miss, sec = buy.sec, wp = buy.wp, title = buy.title,
          act = can .. ": " .. buy.act:gsub("^Buy", "buy"), short = buy.short, why = buy.why, copper = buy.copper }
      else
        ways[#ways + 1] = { kind = "learn", sec = learn.sec, act = format("%s: train %s to %d first", can, tostring(c.prof),
          learn.to or 0), short = can, why = learn.why }
      end
    elseif buy and not chainSec and #ways == 0 then
      ways[#ways + 1] = buy -- (a mat nothing gives: buy the item)
    end
    local pick = cheapest(ways)
    if not pick then return nil end
    -- the what row: "Silver Bar 0/1 · <what to do>" (a plain craft step keeps its own "Craft 4 X (Blacksmithing)")
    local head = format("%s %d/%d", nm, h.bags, need)
    local line, short
    if pick == craftWay and not smelt then
      line, short = pick.act, { pick.short }
    else
      line = head .. DOT .. pick.act
      short = { head .. DOT .. (pick.short or pick.act), pick.short or pick.act }
    end
    local out = { item = item, name = nm, need = need, miss = miss, q = q, phase = pick.kind, line = line, short = short,
      wp = pick.wp, title = pick.title, none = none, ways = ways, pick = pick, buy = buy }
    -- the card's how row: nothing held anywhere (so you know it was looked for), and the auction house
    local parts = {}
    if none then parts[#parts + 1] = "none in bags, bank or alts" end
    if buy and pick.kind ~= "buy" then
      parts[#parts + 1] = format("or buy %d %s at the auction house, ~%s%s", miss, nm, money(buy.copper),
        buy.sec < pick.sec and " (cheaper)" or "")
      out.buyCheaper = buy.sec < pick.sec
    elseif learn and pick.kind == "buy" then
      parts[#parts + 1] = format("or train %s to %d, ~%s", tostring(c.prof), learn.to or 0, fmtT(learn.sec))
    end
    if #parts > 0 then out.how = upper1(table.concat(parts, DOT)) end
    -- the hover and /dr why
    local qn = tostring(q and DR.Nav and DR.Nav.QuestName and DR.Nav.QuestName(q) or "the quest")
    local tip = { { title = format("%s for %s", nm, qn) } }
    tip[#tip + 1] = { "Now", pick.act }
    if pick.chain and craftWay then tip[#tip + 1] = { "Then", craftWay.act } end
    tip[#tip + 1] = { "Held", none and "none in bags, bank or alts" or (h.total > 0 and format("%d %s on the account", h.total, nm))
      or "the materials" }
    tip[#tip + 1] = { "Recipe", format("%s (%s %d%s)", recipe, tostring(c.prof), r.skill or c.skill or 0,
      c.rank and format(", you have %d", c.rank) or "") }
    if buy then tip[#tip + 1] = { "Buy", format("~%s at the auction house (%s)", money(buy.copper), tostring(buy.src)) } end
    local opts = {}
    for _, w in ipairs(ways) do opts[#opts + 1] = w.why or w.kind end
    if buy and pick.kind ~= "buy" then opts[#opts + 1] = buy.why end
    local verdict = (pick.kind == "gather" and "mine") or (pick.kind == "craft" and (smelt and "smelt" or "craft"))
      or (pick.kind == "bank" and "take it from the bank") or (pick.kind == "mail" and "take it from the mail")
      or (pick.kind == "alt" and "mail it from the alt") or pick.kind
    out.why = format("%s for %s: %s: %s%s", nm, qn, table.concat(opts, " vs "), verdict,
      none and "; none in bags, bank or alts" or "")
    tip[#tip + 1] = { "Why", out.why }
    out.tip = tip
    return out
  end

  -- The objective's item (its id: Live's, else the quest data's item of that name).
  local function itemOf(q, ob)
    local id = num(ob.item)
    if id then return id end
    local objs = dbGet("QuestDB", q, "objectives")
    local lab = type(ob.label) == "string" and ob.label:lower() or nil
    for _, e in pairs(type(objs) == "table" and type(objs[3]) == "table" and objs[3] or {}) do
      local it = type(e) == "table" and num(e[1])
      local n = it and dbGet("ItemDB", it, "name")
      if type(n) == "string" and lab and n:lower() == lab then return it end
    end
    return nil
  end
  local function mobDrop(item)
    local d = dbGet("ItemDB", item, "npcDrops")
    return type(d) == "table" and next(d) ~= nil
  end
  -- what the log still wants of the objective naming `name` (nil: the log can't say)
  local function logLeft(q, name)
    local QL = C_QuestLog
    if not (q and type(name) == "string" and QL and QL.GetQuestObjectives) then return nil end
    local ok, objs = pcall(QL.GetQuestObjectives, q)
    for _, o in ipairs(ok and type(objs) == "table" and objs or {}) do
      local text = type(o) == "table" and plain(o.text)
      if type(text) == "string" and text:find(name, 1, true) then
        if plain(o.finished) == true then return 0 end
        local have, need = num(o.numFulfilled) or 0, num(o.numRequired)
        if need then return max(0, need - have), need end
      end
    end
    return nil
  end

  local memo = {}
  -- Live:TickObjective: the step's chain, when it is a craft step (s.craft) or ob is an item objective no mob drops
  -- that a recipe makes. Sets Chain.cur for Chain:Waypoint and Chain:HowTip.
  function Chain:ForStep(s, ob, map, px, py, now)
    if type(s) ~= "table" then return nil end
    local item, need, name, cs
    if type(s.craft) == "table" then
      cs = s.craft
      item, name = num(cs.item), cs.name
      local left, total = logLeft(s.q, name)
      need = total or num(cs.n) or 1
      if left == 0 then return nil end
      if not total then need = (num(cs.n) or 1) end
    elseif type(ob) == "table" then
      item = itemOf(s.q, ob)
      if not item or mobDrop(item) then return nil end
      local r = Craft.MadeBy(item)
      if not (r and r.prof and r.src ~= "quest") then return nil end
      name, need = ob.label, num(ob.need) or 1
    end
    if not (item and need and need > 0) then return nil end
    now = now or (GetTime and GetTime() or 0)
    local from = (map and px and py) and { map = map, x = px, y = py } or (DR.U.hasPos(s) and s or nil)
    local G = DR.Gen
    local key = table.concat({ item, need, tostring(s.q), G and G.Key("bag", "quest", "skills") or "", Chain.ver,
      tostring(DR.Live and DR.Live.services), map or 0 }, ":")
    local m = memo
    local moved = m.from and from and (dist(m.from, from) or 1e9) > K.MOVE_YD
    if not (m.key == key and m.s == s and now - (m.t or 0) < K.MEMO_SEC and not moved) then
      local st = self:Plan(item, need, s.q, name, from, cs)
      m.key, m.s, m.t, m.from, m.st = key, s, now, from, st
      if st and st.why and DR.Value and DR.Value.Noted then DR.Value.Noted("chain", { text = st.why, take = true }, now) end
    end
    local st = m.st
    if st then st.step = s end
    self.cur = st
    return st
  end
  function Chain.Reset() memo = {}; Chain.cur = nil; svcFor, svcList = nil, {} end

    -- Chain:Waypoint(), Live:TickParts: the arrow for this tick's chain (the hunt's slot, so the step stays NOW).
  function Chain:Waypoint()
    local st = self.cur
    local p = st and st.wp
    if not (p and p.map and p.x and p.y) then return nil end
    return { map = p.map, x = p.x, y = p.y, prio = 55, kind = "hunt", q = st.q,
      key = format("chain:%s:%s:%d:%.1f:%.1f", tostring(st.phase), tostring(st.item), p.map, p.x, p.y),
      title = st.title or ("Go: " .. tostring(st.name)), head = st.title, act = st.line, actShort = st.short, actTip = st.tip }
  end

  -- UI.HowTip: the card's line under the objective ("None in bags, bank or alts · or buy 1 at the auction house, ~1s
  -- 50c"), for the step whose chain this is.
  function Chain:HowTip(Nav, s, errand)
    if errand then return nil end
    local st = self.cur
    if not (type(s) == "table" and st and st.step == s and st.how) then return nil end
    return { text = st.how, plain = st.how, kind = "chain", q = num(s.q), count = 0, tips = st.tip }
  end
  -- The mats an open quest's chain will use (Silver Ore for the Silver Bar of a quest in the log whose objective is
  -- not done yet): item -> "keep for <quest> (<item>)". Marks.lua puts them with the quest items: never sold, never
  -- mailed away.
  function Chain.Reagents()
    local out = {}
    local infos = DR.QuestLogInfos and DR.QuestLogInfos() or { n = 0 }
    for i = 1, infos.n or 0 do
      local info = infos[i]
      local q = type(info) == "table" and not info.isHeader and num(info.questID)
      local objs = q and dbGet("QuestDB", q, "objectives")
      for _, e in pairs(type(objs) == "table" and type(objs[3]) == "table" and objs[3] or {}) do
        local it = type(e) == "table" and num(e[1])
        local r = it and not mobDrop(it) and Craft.MadeBy(it)
        if type(r) == "table" and r.src ~= "quest" and type(r.reagents) == "table" then
          local nm = nameOf(it)
          if logLeft(q, nm) ~= 0 then
            local title = (type(info.title) == "string" and info.title ~= "" and info.title)
              or (DR.Nav and DR.Nav.QuestName and DR.Nav.QuestName(q)) or ("quest " .. q)
            for m in pairs(r.reagents) do
              if num(m) and not out[num(m)] then out[num(m)] = format("keep for %s (%s)", title, nm) end
            end
          end
        end
      end
    end
    return out
  end
end
