-- Recorder, gear: what gear dropped, was offered as a quest reward, was bought, what is worn, and where gear is seen
-- (records gi, qk, gb, gs, gx: docs/RECORDS.md, tools/ingest.py RECORD_FIELDS).
local _, DR = ...
local Recorder = DR.Recorder
local Rec, Pos = Recorder._.Rec, Recorder._.Pos
local tonumber, tostring, floor, max, GetTime = tonumber, tostring, math.floor, math.max, GetTime
local K = Recorder.K
K.GEAR_RECENT = 3 -- s after a quest reward or a purchase that a received item belongs to it

local NOT_GEAR = { INVTYPE_BAG = true, INVTYPE_AMMO = true, INVTYPE_QUIVER = true, INVTYPE_NON_EQUIP_IGNORE = true }
local lastQuestT, lastBuyT

local function getInfo(x)
  local f = C_Item and C_Item.GetItemInfo or GetItemInfo
  if not f or not x then return nil end
  local ok, name, _, quality, ilvl, req, _, _, _, loc = pcall(f, x)
  if not ok or not name then return nil end
  return quality, ilvl, req, loc
end

-- The item's quality, item level, level requirement and slot; loc is nil for what is not gear or not cached.
local function gearInfo(x)
  local quality, ilvl, req, loc = getInfo(x)
  if type(loc) ~= "string" or loc == "" or NOT_GEAR[loc] then return nil end
  return quality, ilvl, req, loc
end
DR.GearInfo = gearInfo

local function idOf(link)
  return type(link) == "string" and tonumber(link:match("|Hitem:(%d+)")) or nil
end

---------------------------------------------------------------------------
-- Received: a drop (the loot window's source), a quest reward or a purchase
---------------------------------------------------------------------------
DR:On("CHAT_MSG_LOOT", function(_, msg)
  msg = DR.Plain(msg)
  if type(msg) ~= "string" or not msg:find("^You receive") then return end
  local id = tonumber(msg:match("|Hitem:(%d+)"))
  if not id then return end
  local quality, ilvl, req, loc = gearInfo(id)
  if not loc then return end
  local src, srcKind = nil, nil
  if DR.LootSource then src, srcKind = DR:LootSource(id) end
  local now = GetTime()
  local how = "other"
  if src or srcKind then how = "drop"
  elseif lastQuestT and now - lastQuestT < K.GEAR_RECENT then how = "quest"
  elseif lastBuyT and now - lastBuyT < K.GEAR_RECENT then how = "buy" end
  Rec("gi", id, req, loc, ilvl, quality, src, srcKind, how, Pos())
end)

---------------------------------------------------------------------------
-- Quest reward: the choices offered and the one taken
---------------------------------------------------------------------------
local function offered()
  local n = GetNumQuestChoices and tonumber(GetNumQuestChoices()) or 0
  local out, ids = {}, {}
  for i = 1, n do
    local id = idOf(GetQuestItemLink and GetQuestItemLink("choice", i))
    ids[i] = id or 0
    local _, ilvl, req, loc = gearInfo(id)
    out[#out + 1] = (id or 0) .. ":" .. (loc or "") .. ":" .. (ilvl or "") .. ":" .. (req or "")
  end
  return table.concat(out, ";"), ids
end

local function onQuestReward(choice)
  lastQuestT = GetTime()
  local list, ids = offered()
  if list == "" then return end
  Rec("qk", GetQuestID and GetQuestID() or nil, ids[tonumber(choice) or 0] or 0, list)
end

---------------------------------------------------------------------------
-- Bought: vendor (BuyMerchantItem) and auction house (PlaceAuctionBid, the legacy house)
---------------------------------------------------------------------------
local function bought(how, link, count, copper, npc)
  lastBuyT = GetTime()
  local id = idOf(link)
  local quality, ilvl, req, loc = gearInfo(id or link)
  if loc then Rec("gb", how, id, count, copper, req, loc, ilvl, quality, npc) end
end

local function onBuy(i, qty)
  local link = GetMerchantItemLink and GetMerchantItemLink(i)
  local _, price, stack = DR.U.merchantItem(i)
  local n = tonumber(qty) or 1
  bought("vendor", link, n, floor((tonumber(price) or 0) * n / (tonumber(stack) or 1)), DR.NpcID and DR.NpcID("npc"))
end
local function onAuctionBid(kind, index, bid)
  local link = GetAuctionItemLink and GetAuctionItemLink(kind, index)
  local _, _, count = GetAuctionItemInfo and GetAuctionItemInfo(kind, index)
  bought("ah", link, tonumber(count) or 1, tonumber(bid) or 0)
end

-- Post-hooks on the game's functions, each once (a function the client lacks is skipped; callable again).
local hooked = {}
function DR.GearHooks()
  -- (names as strings: these are hooked after the player's own click, never called)
  for _, h in ipairs({ { "GetQuestReward", onQuestReward }, { "BuyMerchantItem", onBuy },
    { "PlaceAuctionBid", onAuctionBid } }) do
    local name, fn = h[1], h[2]
    if not hooked[name] and type(_G[name]) == "function" then
      hooked[name] = true
      hooksecurefunc(name, DR.Safe("gear " .. name, fn))
    end
  end
end
DR.GearHooks()

-- The random suffix of an item link or string (#971), 0 for none: the 1.60 client's bonus id (field 13 counts the bonus
-- ids after it), else the random property of field 7. SUFFIX: the range of data/gear/suffix_bonus.json.
K.SUFFIX_LO, K.SUFFIX_HI = 12688, 13784
function DR.RollOf(link)
  local s = tostring(link or ""):match("item:([%-%d:]+)")
  if not s then return 0 end
  local at, n = 0, nil
  for x in (s .. ":"):gmatch("([^:]*):") do
    at = at + 1
    local v = tonumber(x)
    if at == 7 and v and v ~= 0 then return v end
    if at == 13 then n = v or 0 end
    if at > 13 then
      if at > 13 + n then break end
      if v and v >= K.SUFFIX_LO and v <= K.SUFFIX_HI then return v end
    end
  end
  return 0
end

-- The enchantment id of an item link or string (#1263), 0 for none: field 2.
function DR.EnchantOf(link)
  return tonumber((tostring(link or ""):match("item:%d+:(%d+)"))) or 0
end

---------------------------------------------------------------------------
-- Worn gear: all slots at login and at each level
---------------------------------------------------------------------------

-- #1048: what you wear for real: a trinket gear/MountSwap.lua swapped out and true, else the slot as the game says.
local function swapped(slot, id)
  local s = (slot == 13 or slot == 14) and type(DingRushLog) == "table" and DingRushLog.mountSwap
  if not (id and type(s) == "table" and type(s.snap) == "table" and (id == s.carrot or id == s.prev)) then return nil end
  return s.snap[slot] or nil
end
function DR.WornId(slot)
  local id = GetInventoryItemID and tonumber(DR.Plain(GetInventoryItemID("player", slot))) or nil
  local sn = swapped(slot, id)
  if sn then return sn.id, true end
  return id
end
function DR.WornLink(slot)
  local link = GetInventoryItemLink and DR.Plain(GetInventoryItemLink("player", slot)) or nil
  local sn = link and swapped(slot, tonumber(tostring(link):match("item:(%d+)")))
  if sn and sn.link then return sn.link, true end
  return link
end
function DR:GearSnapshot(why, level)
  local parts = {}
  for slot = 1, 19 do
    local id = DR.WornId(slot)
    if id then
      local link = DR.WornLink(slot)
      local _, ilvl = getInfo(link or id)
      local roll = DR.RollOf(link) -- #898 W5
      parts[#parts + 1] = slot .. ":" .. id .. ":" .. (ilvl or "") .. ":" .. (roll ~= 0 and roll or "") .. ":" .. DR.EnchantOf(link)
    end
  end
  if #parts > 0 then Rec("gs", level or UnitLevel("player"), why, table.concat(parts, ";")) end
end
DR:On("PLAYER_LEVEL_UP", function(_, level) DR:GearSnapshot("level", tonumber(level)) end)

---------------------------------------------------------------------------
-- Where gear is seen (#710): record gx, once per (how, item, source) per character
---------------------------------------------------------------------------
K.GEARSRC_MAX = 3000 -- (how, item, source) keys kept in DingRushLog.gx; past it the oldest quarter goes
local gxMem = {}     -- the keys when DingRushLog is missing

local function gxSeen()
  if type(DingRushLog) ~= "table" then return gxMem end
  if type(DingRushLog.gx) ~= "table" then DingRushLog.gx = {} end
  return DingRushLog.gx
end

-- The oldest keys go once the set passes the cap, down to three quarters of it (so a trim is rare).
local function gxTrim(seen)
  local list = {}
  for k, v in pairs(seen) do list[#list + 1] = { k, tonumber(v) or 0 } end
  if #list <= K.GEARSRC_MAX then return end
  table.sort(list, function(a, b) return a[2] > b[2] end)
  for i = floor(K.GEARSRC_MAX * 3 / 4) + 1, #list do seen[list[i][1]] = nil end
end

-- The slot of gear, also for an item not cached yet (GetItemInfoInstant needs no server answer).
local function gearLoc(id)
  local _, _, _, loc = gearInfo(id)
  if loc then return loc end
  local f = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
  if not f then return nil end
  local ok, _, _, _, l = pcall(f, id)
  if ok and type(l) == "string" and l ~= "" and not NOT_GEAR[l] then return l end
  return nil
end

-- how: drop (src = npc or object), reward or choice (src = quest), vendor (src = npc; copper = the price of one).
local nGx = 0
local function gx(how, id, src, srcKind, copper)
  if not (id and src and gearLoc(id)) then return false end
  local seen, key = gxSeen(), how .. ":" .. id .. ":" .. src
  local now = type(time) == "function" and time() or GetTime()
  local known = seen[key] ~= nil
  seen[key] = now
  if known then return false end
  Rec("gx", how, id, src, srcKind, copper, Pos())
  nGx = nGx + 1
  if nGx % 100 == 0 then gxTrim(seen) end
  return true
end
Recorder._.gx, Recorder._.gxTrim = gx, gxTrim

local function guidSrc(g)
  g = DR.Plain(g)
  if type(g) ~= "string" then return nil end
  local kind, _, _, _, _, id = strsplit("-", g)
  if kind == "Creature" or kind == "Vehicle" then return tonumber(id), "npc" end
  if kind == "GameObject" then return tonumber(id), "obj" end
  return nil
end

-- Every gear slot of the loot window, by its own corpse or object (an old client: the window's one source).
local function onLoot()
  for slot = 1, DR.Num(GetNumLootItems) or 0 do
    local id = idOf(GetLootSlotLink and DR.Plain(GetLootSlotLink(slot)))
    if id then
      local src, kind
      if GetLootSourceInfo then
        local ok, g = pcall(GetLootSourceInfo, slot)
        if ok then src, kind = guidSrc(g) end
      elseif DR.LootSource then
        src, kind = DR:LootSource(id)
      end
      if kind == "npc" or kind == "obj" then gx("drop", id, src, kind) end
    end
  end
end
DR:On("LOOT_READY", DR.Safe("gear gx loot", onLoot))
DR:On("LOOT_OPENED", DR.Safe("gear gx loot", onLoot))

-- A quest's rewards and choices, on its detail and completion pages.
local function onQuest()
  local q = GetQuestID and tonumber(GetQuestID())
  if not q or q == 0 or not GetQuestItemLink then return end
  for _, p in ipairs({ { "reward", GetNumQuestRewards }, { "choice", GetNumQuestChoices } }) do
    for i = 1, p[2] and tonumber(p[2]()) or 0 do
      gx(p[1], idOf(GetQuestItemLink(p[1], i)), q, "quest")
    end
  end
end
DR:On("QUEST_DETAIL", DR.Safe("gear gx quest", onQuest))
DR:On("QUEST_COMPLETE", DR.Safe("gear gx quest", onQuest))

-- The merchant's gear, with the price of one (re-read on MERCHANT_UPDATE: links of uncached items come late).
local function onMerchant()
  local npc = DR.NpcID and DR.NpcID("npc")
  if not (npc and GetMerchantNumItems and GetMerchantItemLink) then return end
  for i = 1, tonumber(GetMerchantNumItems()) or 0 do
    local id = idOf(GetMerchantItemLink(i))
    if id then
      local _, price, stack = DR.U.merchantItem(i)
      gx("vendor", id, npc, "npc", price and floor(price / max(tonumber(stack) or 1, 1)) or nil)
    end
  end
end
DR:On("MERCHANT_SHOW", DR.Safe("gear gx merchant", onMerchant))
DR:On("MERCHANT_UPDATE", DR.Safe("gear gx merchant", onMerchant))
