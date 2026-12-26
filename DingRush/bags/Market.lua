-- DingRush market (#115 items 10, 11): the capital's auction house as a plan stop. What the bags would sell there,
-- whether a capital is on the plan's way, the choice between the city, the alt and a trip, and the marks of the items
-- the route's AH stop sells. Nodes.Market (route/nav/NodesStops.lua) places the stop; nothing here posts or buys.
local _, DR = ...
local format, floor, max, min = string.format, math.floor, math.max, math.min
local tonumber, tostring, type, ipairs, pairs, pcall = tonumber, tostring, type, ipairs, pairs, pcall

local M = {}
DR.Market = M

M.K = {
  CITY_STEPS = 12,      -- a capital counts as on the way within this many plan items ...
  CITY_SEC = 900,       -- ... and this many seconds of plan time
  AH_STOP_SEC = 90,     -- the walk to the auctioneer and the first clicks (ESTIMATE)
  POST_SEC = 6,         -- each item listed (ESTIMATE)
  CITY_PREF_SEC = 60,   -- the owner's rule: through a capital anyway, sell in person unless the alt is this much cheaper
  SCAN_MS = 2,          -- the sales job's slice
  SOON_SEC = 1,         -- a bag change starts the job this much later (the changes of one loot come together)
  WORLD_SEC = 5,        -- ... and a loading screen this much later
  NAMES = 2,            -- items named in a line, then "+N more"
}
local K = M.K

-- the capitals by side (Live.CITY names them)
local CAP_SIDE = { [1453] = "A", [1455] = "A", [1457] = "A", [1454] = "H", [1456] = "H", [1458] = "H" }
M.CAP_SIDE = CAP_SIDE

local num = DR.U.num
local function clockMs() return debugprofilestop and debugprofilestop() or nil end
local function money(c) local AM = DR.AltMail return AM and AM.Money and AM.Money(c) or (tostring(floor(c or 0)) .. "c") end
M.Money = money
local function cityName(map) local L = DR.Live return L and L.CITY and L.CITY[map] or nil end
local function itemCount(id)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  if not (f and id) then return 0 end
  local ok, n = pcall(f, id)
  return ok and num(n) or 0
end
M.ItemCount = itemCount
local function classOf(id)
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not (f and id) then return nil end
  local ok, _, _, _, _, _, classID = pcall(f, id)
  return ok and num(classID) or nil
end

-- The sale list: bag items the AH pays more for than a vendor. Needs a price source (TSM, Auctionator, our scan or Naowh's prices).
local function priced()
  local C = DR.Craft
  if not (C and C.PriceSource) then return false end
  local ok, src = pcall(C.PriceSource)
  return ok and type(src) == "string" and src ~= "vendor only"
end
M.Priced = priced

-- What one slot's raw advice (Live:ItemAdviceRaw) sells: the "AH it" coin (no alt takes it), a routed post (the alt
-- posts it) or the bank alt's "to sell on the AH". Never a green or better piece of gear, whoever takes it, nor gear
-- of a quality not known yet; never what an alt learns, disenchants or tailors (the owner: the alt decides on those).
function M.Sellable(a, classID, quality)
  if type(a) ~= "table" then return false end
  if classID == 2 or classID == 4 then
    local q = tonumber(quality)
    if not q or q >= 2 then return false end
  end
  if a.kind == "ah" then return true end
  if a.kind ~= "mail" then return false end
  if a.routed then return a.post and a.rkind == "post" or false end
  return a.bkind == "ah"
end

-- One entry of the list, or nil: {bag, slot, id, name, n, net (each), vendor (each), gain (copper over vendoring)}
function M.Entry(bag, slot, info, a)
  if type(info) ~= "table" or info.isBound or not info.itemID then return nil end
  local L = DR.Live
  local id = info.itemID
  local q = info.quality
  if q == nil and DR.ItemInfo then q = select(3, DR.ItemInfo(info.hyperlink or id)) end
  if M.Sellable(a, classOf(id), q) ~= true then return nil end
  local C = DR.Craft
  local okV, vendor = pcall(function() return C and C.SellPrice and C.SellPrice(id) end)
  vendor = okV and tonumber(vendor) or 0
  local net = L and L.AHNet and L:AHNet(id, vendor, info.hyperlink) or nil
  if not (net and net > vendor) then return nil end
  local n = tonumber(info.stackCount) or 1
  local name = type(info.hyperlink) == "string" and info.hyperlink:match("%[(.-)%]") or nil
  return { bag = bag, slot = slot, id = id, name = name or ("item " .. tostring(id)), n = n, net = net, vendor = vendor,
    gain = (net - vendor) * n, to = a.to }
end

M.sales, M.job, M.queued, M.scans, M.dirty = nil, nil, false, 0, 0
local EMPTY = {}
local function salesKey()
  local G = DR.Gen
  return (G and G.Key and G.Key("bag", "equip", "level", "skills") or "0") .. ":" .. M.dirty
end
-- the routes or the bank alt changed (AltMail, Bank): the list is read again
function M.Dirty() M.dirty = M.dirty + 1 end

-- The list as last read, or nil before the first read. Never builds: a stale list queues the job (outside any plan
-- build, on a timer) and the caller gets the old one. -> list, value (copper)
function M.SalesCached()
  if not priced() then return EMPTY, 0 end
  local c = M.sales
  if not (c and c.key == salesKey()) then M.Start() end
  if not c then return nil, 0 end
  return c.list, c.value
end

function M.Start(delay)
  if M.queued or not (C_Timer and C_Timer.After) then return end
  M.queued = true
  local function go() M.queued = false; M.Step() end
  C_Timer.After(delay or 0, DR.Safe and DR.Safe("market sales", go) or go)
end

-- One slice of the job: the bags' slots from where it stopped, each slot's raw advice (Live:ItemAdviceRaw).
function M.Step()
  if not priced() then M.job = nil return end
  local R, L = DR.Replan, DR.Live
  if not (L and L.ItemAdviceRaw and DR.Bags) then return end
  if R and R.InPlan and R.InPlan() then return M.Start(K.SOON_SEC) end -- (never inside a plan's coroutine)
  local key = salesKey()
  local job = M.job
  if not job and M.sales and M.sales.key == key then return end -- (the list is current: nothing to read)
  if not (job and job.key == key) then
    job = { key = key, i = 1, slots = DR.Bags(4), list = {}, value = 0 }
    M.job = job
  end
  local t0 = clockMs()
  while job.i <= #job.slots do
    local e = job.slots[job.i]
    job.i = job.i + 1
    M.scans = M.scans + 1
    local ok, a = pcall(L.ItemAdviceRaw, L, e.bag, e.slot)
    if ok then
      local okE, entry = pcall(M.Entry, e.bag, e.slot, e.info, a)
      if okE and entry then
        job.list[#job.list + 1] = entry
        job.value = job.value + entry.gain
      end
    elseif DR.Error then
      DR:Error("market sales", a)
    end
    local t1 = clockMs()
    if t0 and t1 and t1 - t0 >= K.SCAN_MS and job.i <= #job.slots then return M.Start() end
  end
  M.job = nil
  M.sales = { key = key, list = job.list, value = job.value }
end

if DR.On then
  DR:On("BAG_UPDATE_DELAYED", function() if priced() then M.Start(K.SOON_SEC) end end)
  -- (every loading screen fires it: a current list is not read again, M.Step)
  DR:On("PLAYER_ENTERING_WORLD", function() if priced() then M.Start(K.WORLD_SEC) end end)
end

-- The first plan item on a capital of `side` ("A" | "H") within CITY_STEPS items and CITY_SEC seconds (TT: the seconds
-- before each item, Nodes.Walk's): {k, map, pos, name} or nil. A Hearthstone or a flight into it counts.
function M.CityIn(seq, TT, side)
  for k = 1, min(#(seq or {}), K.CITY_STEPS) do
    if TT and (TT[k] or 0) > K.CITY_SEC then break end
    local it = seq[k]
    for j = 1, 2 do
      local p = j == 1 and it.pos or it.tp
      if type(p) == "table" and p.map and CAP_SIDE[p.map] == side then
        return { k = k, map = p.map, pos = p, name = cityName(p.map) or "the capital" }
      end
    end
  end
  return nil
end

-- The auctioneers of the services index (Live:BuildServices, the ah flag) by map, kept per index.
local ahFor, ahList = nil, {}
function M.Auctioneers(map)
  local L = DR.Live
  local svc = L and type(L.services) == "table" and L.services or nil
  if svc ~= ahFor then ahFor, ahList = svc, {} end
  if not (svc and map) then return {} end
  local l = ahList[map]
  if l then return l end
  l = {}
  for _, n in ipairs(type(svc[map]) == "table" and svc[map] or {}) do
    if n.ah and n.x and n.y then l[#l + 1] = { npc = n.id, name = n.name, map = map, x = n.x, y = n.y } end
  end
  ahList[map] = l
  return l
end

-- The auctioneer on map nearest to pos ({map, x, y}), or nil.
function M.Auctioneer(map, pos)
  local PD = DR.Nav and DR.Nav.PointDistance
  local best, bd
  for _, n in ipairs(M.Auctioneers(map)) do
    local d = (PD and pos) and PD(pos, n) or 0
    if d and (not bd or d < bd) then best, bd = n, d end
  end
  return best
end

local function sameChar(a, b)
  if type(a) ~= "string" or type(b) ~= "string" then return false end
  return a:gsub("%-.*$", "") == b:gsub("%-.*$", "")
end
M.SameChar = sameChar

-- The entries a letter to `alt` may carry: those whose own letter goes to it (e.to: the route or the bank alt; an
-- "AH it" coin has none) and that did not come from it (AltMail's ledger rule). -> list, value (copper)
function M.ForAlt(items, alt)
  local out, v = {}, 0
  if type(alt) ~= "table" then return out, v end
  local AM = DR.AltMail
  for _, e in ipairs(items or {}) do
    local from, fromName = {}, {}
    if AM and AM.Senders then from, fromName = AM.Senders(e.id) end
    if sameChar(e.to, alt.to) and not (from[alt.to] or (fromName and fromName[alt.name])) then
      out[#out + 1] = e
      v = v + (e.gain or 0)
    end
  end
  return out, v
end

-- The alt that posts (AltMail's post route) with the most of the items' value its letter may carry (M.ForAlt), or
-- nil; and whether any alt is known.
function M.PostAlt(items)
  local AM = DR.AltMail
  if not (AM and AM.Alts and AM.Kinds) then return nil, false end
  local alts = AM.Alts()
  local best, bestV
  for _, a in ipairs(alts) do
    if AM.Kinds(a).post then
      local _, v = M.ForAlt(items, a)
      if v > 0 and (not bestV or v > bestV) then best, bestV = a, v end
    end
  end
  return best, #alts > 0
end

-- The choice by the gains (P:Best's units) of the city stop (gC, nil with no capital on the way) and the alt's (gA): the city
-- when it pays, unless the alt is CITY_PREF_SEC cheaper; else the alt; else, with neither, a trip. need: P.hc.lam x Nodes.K.MARGIN_SEC.
-- -> "city" | "alt" | "trip" | nil
function M.Pick(gC, gA, need, lam, anyAlt)
  if gC and gC >= need then
    if gA and gA > gC + K.CITY_PREF_SEC * (lam or 0) then return "alt" end
    return "city"
  end
  if gA and gA >= need then return "alt" end
  if gC == nil and not anyAlt then return "trip" end
  return nil
end

-- "Silver Bar x4, Pattern: Red Mageweave Headband +2 more"
function M.Names(items)
  local agg, order = {}, {}
  for _, e in ipairs(items or {}) do
    if not agg[e.id] then agg[e.id] = { name = e.name, n = 0 }; order[#order + 1] = e.id end
    agg[e.id].n = agg[e.id].n + (e.n or 1)
  end
  local parts = {}
  for i, id in ipairs(order) do
    if i > K.NAMES then parts[#parts + 1] = format("+%d more", #order - K.NAMES) break end
    local a = agg[id]
    parts[#parts + 1] = a.n > 1 and format("%s x%d", tostring(a.name), a.n) or tostring(a.name)
  end
  local s = table.concat(parts, ", ")
  return (s:gsub(", (%+%d+ more)$", " %1"))
end

-- What the stop leaves in the bags of each item it takes away: {{id, keep}} (the done rule's counts).
function M.Keeps(items)
  local want, order = {}, {}
  for _, e in ipairs(items or {}) do
    if not want[e.id] then want[e.id] = 0; order[#order + 1] = e.id end
    want[e.id] = want[e.id] + (e.n or 1)
  end
  local out = {}
  for _, id in ipairs(order) do out[#out + 1] = { id = id, keep = max(0, itemCount(id) - want[id]) } end
  return out
end

-- Each item of list ({id, want}) is in the bags at least `want` times (a buy or a pick-up came in)
local function gotAll(list)
  for _, e in ipairs(list) do
    if itemCount(e.id) < (tonumber(e.want) or 1) then return false end
  end
  return true
end
M.GotAll = gotAll

-- An AH stop (and the alt's mailbox stop, s.alt) is done when each item is down to the count it leaves and each piece it buys
-- is in the bags, or (the AH stop) its window closed by it (flags.ahDone); s.alt.buys also waits for the ledger's errands. A
-- pick-up stop (s.take) is done when what it takes is in the bags. Step and bag counts only, never the sale list; an empty list is not done.
function M.StopDone(s, flags)
  if type(s) ~= "table" then return false end
  if s.type == "AH" and type(flags) == "table" and flags.ahDone then return true end
  if type(s.take) == "table" then
    local t = type(s.take.ids) == "table" and s.take.ids or {}
    return #t > 0 and gotAll(t)
  end
  local list = (s.type == "AH" and s.ids) or (type(s.alt) == "table" and s.alt.ids) or nil
  local got = s.type == "AH" and type(s.got) == "table" and s.got or nil
  local asks = type(s.alt) == "table" and type(s.alt.buys) == "table" and s.alt.buys or nil
  list = type(list) == "table" and list or EMPTY
  if #list == 0 and not (got and #got > 0) and not (asks and #asks > 0) then return false end
  for _, e in ipairs(list) do
    if itemCount(e.id) > (tonumber(e.keep) or 0) then return false end
  end
  if got and not gotAll(got) then return false end
  if asks and M.Asked and not M.Asked(asks) then return false end
  return true
end

-- The route's AH stop from the current step on, with its items by bag and slot: {s, i, by = {["bag:slot"] = entry}}
-- or nil. Kept while the steps, the current step and the step counter stay.
local ip = {}
function M.InPerson()
  local N = DR.Nav
  local steps = N and N.steps
  local n = DingRushLog and DingRushLog.nav
  local i0 = n and tonumber(n.step) or 1
  if type(steps) ~= "table" then return nil end
  local gen = DR.Gen and DR.Gen.step or 0
  if ip.steps == steps and ip.i0 == i0 and ip.gen == gen and ip.n == #steps then return ip.v end
  local v
  for i = max(1, i0), #steps do
    local s = steps[i]
    if type(s) == "table" and s.type == "AH" and type(s.sells) == "table" then
      local by = {}
      for _, e in ipairs(s.sells) do by[tostring(e.bag) .. ":" .. tostring(e.slot)] = e end
      v = { s = s, i = i, by = by, adv = {} }
      break
    end
  end
  ip = { steps = steps, i0 = i0, gen = gen, n = #steps, v = v }
  return v
end

-- the entry of the route's AH stop for this slot (the same item), or nil
function M.SellsHere(bag, slot, id)
  local v = M.InPerson()
  local e = v and v.by[tostring(bag) .. ":" .. tostring(slot)]
  if e and e.id == id then return e, v.s end
  return nil
end

-- The mark of an item the route's AH stop sells: the coin and where, in place of the letter; nil otherwise.
function M.InPersonAdvice(bag, slot, id)
  local e, s = M.SellsHere(bag, slot, id)
  if not e then return nil end
  local v = M.InPerson()
  local adv = v.adv[e]
  if not adv then -- (one advice table per item of the stop, kept with the stop's index)
    local text = format("Sell at the %s AH: ~%s (the plan stops there)", tostring(s.city or "capital's"),
      money((e.net or 0) * (e.n or 1)))
    adv = { kind = "ah", why = text, text = text, market = true }
    v.adv[e] = adv
  end
  return adv
end

-- The auction house writes as "<City> Auction House": a localized name, so the AH button's word (else English).
-- PLAY-CHECKLIST 4i checks the sender's name on the client.
function M.AhSender(name)
  local w = type(_G.BUTTON_LAG_AUCTIONHOUSE) == "string" and _G.BUTTON_LAG_AUCTIONHOUSE or "Auction House"
  return type(name) == "string" and name:find(w, 1, true) ~= nil
end

-- HasNewMail and GetLatestThreeSenders (unread mail only), read at login and on UPDATE_PENDING_MAIL
M.mail = { new = false, senders = {} }
function M.ReadPending()
  local plain = DR.Plain or function(v) return v end
  local new, senders = false, {}
  if HasNewMail then
    local ok, v = pcall(HasNewMail)
    new = ok and plain(v) and true or false
  end
  if new and GetLatestThreeSenders then
    local ok, a, b, c = pcall(GetLatestThreeSenders)
    if ok then
      for _, s in ipairs({ plain(a) or false, plain(b) or false, plain(c) or false }) do
        if type(s) == "string" and s ~= "" then senders[#senders + 1] = s end
      end
    end
  end
  M.mail = { new = new, senders = senders }
  return M.mail
end

-- What the inbox held when it was last read open (seen letters are not "new" any more): saved per character.
local function leftDb()
  local A = DR.Account
  local d = A and A.DB and A.DB()
  if not d then return nil end
  if type(d.mailLeft) ~= "table" then d.mailLeft = {} end
  return d.mailLeft
end
function M.ReadLeft()
  local A = DR.Account
  local d, key = leftDb(), DR.CharKey and DR.CharKey()
  if not (A and A.Inbox and d and key) then return nil end
  local list = A.Inbox(true)
  local snap = { own = {}, ah = 0, t = time and time() or 0 }
  for _, L in ipairs(list) do
    if L.ah then snap.ah = snap.ah + 1
    else
      local bare = tostring(L.from):gsub("%-.*$", "")
      local dup = false
      for _, f in ipairs(snap.own) do if f == bare then dup = true end end
      if not dup then snap.own[#snap.own + 1] = bare end
    end
  end
  d[key] = (#snap.own > 0 or snap.ah > 0) and snap or nil
  return d[key]
end
local LEFT_DAYS = 30 -- a letter is returned or gone after this

-- {own = {names}, ah = true | false, buys = {mailed buy errands}} or nil when nothing waits
function M.Waiting()
  local A = DR.Account
  local own, seen, ah = {}, {}, false
  local function addOwn(n)
    n = tostring(n):gsub("%-.*$", "")
    if not seen[n] then seen[n] = true; own[#own + 1] = n end
  end
  local m = M.mail
  if m and m.new then
    for _, s in ipairs(m.senders) do
      if M.AhSender(s) then ah = true elseif A and A.IsOwn and A.IsOwn(s) then addOwn(s) end
    end
  end
  local acct = type(DingRushDB) == "table" and DingRushDB.account -- (read only: a plan build writes nothing)
  local d, key = type(acct) == "table" and type(acct.mailLeft) == "table" and acct.mailLeft or nil, DR.CharKey and DR.CharKey()
  local left = d and key and d[key]
  if type(left) == "table" and (time and time() or 0) - (tonumber(left.t) or 0) < LEFT_DAYS * 86400 then
    if (tonumber(left.ah) or 0) > 0 then ah = true end
    for _, f in ipairs(type(left.own) == "table" and left.own or {}) do addOwn(f) end
  end
  local buys = M.MailedBuys and M.MailedBuys() or {}
  if #own == 0 and not ah and #buys == 0 then return nil end
  return { own = own, ah = ah, buys = buys }
end

-- "Scarlet Gauntlets from Testbank, the auction house's letters, a letter from Helper"
function M.WaitingText(w)
  if type(w) ~= "table" then return nil end
  local parts, from = {}, {}
  for _, b in ipairs(w.buys or {}) do
    local who = tostring(b.to):gsub("%-.*$", "")
    from[who] = true
    parts[#parts + 1] = format("%s from %s", tostring(b.name or ("item " .. tostring(b.id))), who)
  end
  if w.ah then parts[#parts + 1] = "the auction house's letters" end
  for _, n in ipairs(w.own or {}) do
    if not from[n] then parts[#parts + 1] = "a letter from " .. n end
  end
  return #parts > 0 and table.concat(parts, ", ") or nil
end

if DR.On then
  local function pending() pcall(M.ReadPending) end
  DR:On("UPDATE_PENDING_MAIL", pending)
  DR:On("PLAYER_ENTERING_WORLD", function()
    if C_Timer and C_Timer.After then C_Timer.After(K.WORLD_SEC, DR.Safe and DR.Safe("market mail", pending) or pending) end
  end)
  -- the inbox as it stands, while it is open (debounced: a take fires many updates)
  local leftT -- (a timer that never came must not block it for good)
  local function readLeft()
    local t = GetTime and GetTime() or 0
    if (leftT and t - leftT < 2) or not (C_Timer and C_Timer.After) then return end
    leftT = t
    C_Timer.After(0.5, DR.Safe and DR.Safe("market mail", function()
      leftT = nil
      local A = DR.Account
      if A and A.atMailbox then M.ReadLeft() end
    end) or function() leftT = nil end)
  end
  DR:On("MAIL_SHOW", function() M.mail = { new = false, senders = {} }; readLeft() end)
  DR:On("MAIL_INBOX_UPDATE", readLeft)
end
