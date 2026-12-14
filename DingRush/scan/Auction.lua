-- Auction house scan (#711): one C_AuctionHouse.ReplicateItems snapshot read in batches; each wearable item's lowest
-- buyout, auctions and quantity go to DingRushDB.ahScan. /dr ahscan [status] at an open auction house.
local _, DR = ...
local Scan = DR.Scan
local pcall, type, pairs, tostring, format, floor, min = pcall, type, pairs, tostring, string.format, math.floor, math.min

-- the server allows one replicate per COOLDOWN seconds; READ auctions are read per step of STEP seconds
Scan.K.AH = { COOLDOWN = 900, READ = 200, STEP = 0.05, WAIT = 60 }
local K = Scan.K.AH
local AH = { open = false, K = K }
Scan.AH = AH

local function say(msg) DR.Print("auction scan: " .. msg) end

function AH.State()
  local d = DingRushDB
  if type(d) ~= "table" then return nil end
  local s = d.ahScan
  if type(s) ~= "table" then s = {}; d.ahScan = s end
  if type(s.scans) ~= "table" then s.scans = {} end
  return s
end

-- the auction house a scan belongs to: realm and faction (tools/item_scan.py keeps the faction only)
function AH.Key()
  local realm = GetRealmName and GetRealmName() or "?"
  local fac = UnitFactionGroup and UnitFactionGroup("player") or "?"
  return tostring(realm) .. "|" .. tostring(fac)
end

-- weapons and armor with an equip slot (rings, trinkets and cloaks are armor too)
function AH.Wearable(id)
  local w = AH.wear[id]
  if w ~= nil then return w end
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  w = false
  if type(f) == "function" then
    local ok, _, _, _, loc, _, cls = pcall(f, id)
    w = ok and (cls == 2 or cls == 4) and type(loc) == "string" and loc ~= "" and loc ~= "INVTYPE_NON_EQUIP_IGNORE"
      or false
  end
  AH.wear[id] = w
  return w
end
AH.wear = {}

function AH.Left()
  local s = AH.State()
  return s and floor((s.last or 0) + K.COOLDOWN - time()) or 0
end

local function finish(partial)
  local s, found = AH.State(), AH.found
  AH.state, AH.found = nil, nil
  if not (s and found) then return end
  local key, now, gear, priced = AH.Key(), time(), 0, 0
  local sc = s.scans[key]
  if type(sc) ~= "table" then sc = {}; s.scans[key] = sc end
  if type(sc.items) ~= "table" then sc.items = {} end
  sc.at, sc.auctions, sc.partial = now, AH.read or 0, partial or nil
  for id, f in pairs(found) do
    gear = gear + 1
    if f.min then priced = priced + 1 end
    f.at = now
    sc.items[id] = f
  end
  say(format("%d auctions read%s, %d gear items, %d with a buyout. /reload, then py -3.14 tools/item_scan.py import",
    AH.read or 0, partial and " (the auction house closed first)" or "", gear, priced))
end

local tick
local function readStep()
  if AH.state ~= "read" then return end
  if not AH.open then finish(true) return end
  local get = C_AuctionHouse.GetReplicateItemInfo
  local found, last = AH.found, min(AH.i + K.READ, AH.n) - 1
  for i = AH.i, last do
    local ok, _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, id = pcall(get, i)
    if ok and type(id) == "number" and AH.Wearable(id) then
      local f = found[id]
      if not f then f = { n = 0, q = 0 }; found[id] = f end
      count = (type(count) == "number" and count > 0) and count or 1
      f.n, f.q = f.n + 1, f.q + count
      if type(buyout) == "number" and buyout > 0 then
        local each = floor(buyout / count)
        if not f.min or each < f.min then f.min = each end
      end
    end
  end
  AH.read, AH.i = last + 1, last + 1
  if AH.i >= AH.n then finish(false) return end
  C_Timer.After(K.STEP, tick)
end
tick = DR.Safe("auction scan", readStep)

local function onList()
  if AH.state ~= "wait" then return end
  local f = C_AuctionHouse and C_AuctionHouse.GetNumReplicateItems
  local ok, n = pcall(f)
  AH.state, AH.i, AH.read, AH.found, AH.wear = "read", 0, 0, {}, {}
  AH.n = ok and type(n) == "number" and n or 0
  say(format("reading %d auctions", AH.n))
  readStep()
end

-- asks the server for every auction; false and why when it cannot
function AH.Start()
  if not AH.open then return false, "open the auction house first (talk to an auctioneer)" end
  if AH.state then return false, "a scan is already running" end
  local f = C_AuctionHouse and C_AuctionHouse.ReplicateItems
  if type(f) ~= "function" then return false, "this client has no C_AuctionHouse.ReplicateItems" end
  local s, left = AH.State(), AH.Left()
  if not s then return false, "the saved variables are not loaded yet" end
  if left > 0 then
    return false, format("one full scan per 15 minutes: %d:%02d left", floor(left / 60), left % 60)
  end
  s.last, AH.state, AH.asked = time(), "wait", GetTime()
  pcall(f)
  C_Timer.After(K.WAIT, DR.Safe("auction scan wait", function()
    if AH.state == "wait" and GetTime() - AH.asked >= K.WAIT then
      AH.state = nil
      say("no answer from the auction house; try again when the 15 minutes are up")
    end
  end))
  return true
end

DR:On("AUCTION_HOUSE_SHOW", function() AH.open = true end)
DR:On("AUCTION_HOUSE_CLOSED", function() AH.open = false end)
DR:On("REPLICATE_ITEM_LIST_UPDATE", DR.Safe("auction scan list", onList))

local function status()
  local s = AH.State()
  local n = 0
  for key, sc in pairs(s and s.scans or {}) do
    local items = 0
    for _ in pairs(type(sc.items) == "table" and sc.items or {}) do items = items + 1 end
    n = n + 1
    say(format("%s: %d gear items, last scan %s", tostring(key):match("|(.*)$") or "?", items,
      sc.at and date("%Y-%m-%d %H:%M", sc.at) or "never"))
  end
  if n == 0 then say("no scan yet") end
  local left = AH.Left()
  say(left > 0 and format("next full scan in %d:%02d", floor(left / 60), left % 60) or "a full scan is allowed now")
end

local function command(rest)
  if tostring(rest or ""):lower():match("^%s*status") then status() return end
  local ok, why = AH.Start()
  say(ok and "asked the auction house for every auction (stay at the auctioneer until it is read)" or why)
end

DR.commands.ahscan = command
DR.COMMAND_HELP.ahscan = "[status] - at an open auction house: the lowest buyout of every gear item on it (#711)"
DR.COMMAND_ARGS.ahscan = { words = { "status" }, usage = "status" }
