-- Recorder, gear: what gear dropped, was offered as a quest reward, was bought, and what is worn (records gi, qk, gb, gs:
-- docs/RECORDS.md, tools/ingest.py RECORD_FIELDS).
local _, DR = ...
local Recorder = DR.Recorder
local Rec, Pos = Recorder._.Rec, Recorder._.Pos
local tonumber, tostring, floor, GetTime = tonumber, tostring, math.floor, GetTime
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

---------------------------------------------------------------------------
-- Worn gear: all slots at login and at each level
---------------------------------------------------------------------------
function DR:GearSnapshot(why, level)
  local parts = {}
  for slot = 1, 19 do
    local id = GetInventoryItemID("player", slot)
    if id then
      local link = GetInventoryItemLink("player", slot)
      local _, ilvl = getInfo(link or id)
      parts[#parts + 1] = slot .. ":" .. id .. ":" .. (ilvl or "")
    end
  end
  if #parts > 0 then Rec("gs", level or UnitLevel("player"), why, table.concat(parts, ";")) end
end
DR:On("PLAYER_LEVEL_UP", function(_, level) DR:GearSnapshot("level", tonumber(level)) end)
