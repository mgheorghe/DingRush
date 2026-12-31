-- Recorder, part 2/5 (#437, second half): crafts, money, the trainer, mail and auction losses.
local _, DR = ...
local Recorder = DR.Recorder
local tonumber, GetTime = tonumber, GetTime
local floor = math.floor
-- the earlier parts' locals (Recorder._)
local Rec, npcID, HEARTHSTONE_SPELL = Recorder._.Rec, Recorder._.npcID, Recorder._.HEARTHSTONE_SPELL
local cut, clean, errandOf = Recorder._.cut, Recorder._.clean, Recorder._.errandOf
local K = Recorder.K

---------------------------------------------------------------------------
-- Crafts (#43): one cr per batch (same profession and item), written after CRAFT_IDLE s.
---------------------------------------------------------------------------
local craft                       -- {prof, spell, item, count, before, after, last}
local tsOpen, tsProf, tsCloseT = false, nil, -100
local lastSpell, lastSpellT = nil, -100
local profSkill, early = {}, nil  -- profession -> last known rank; a skill-up seen before its item

local function profInfo()
  local T = C_TradeSkillUI
  if T and T.GetBaseProfessionInfo then
    local ok, info = pcall(T.GetBaseProfessionInfo)
    if ok and type(info) == "table" then
      local name = DR.Plain(info.professionName)
      if type(name) == "string" and name ~= "" then return name, tonumber(DR.Plain(info.skillLevel)) end
    end
  end
  if GetTradeSkillLine then
    local ok, name, rank = pcall(GetTradeSkillLine)
    name = ok and DR.Plain(name)
    if type(name) == "string" and name ~= "" and name ~= "UNKNOWN" then return name, tonumber(DR.Plain(rank)) end
  end
  return nil
end
local function readProf()
  local name, rank = profInfo()
  if name then
    tsProf = name
    if rank then profSkill[name] = rank end
  end
end

local function flushCraft()
  local c = craft
  if not c then return end
  craft = nil
  Rec("cr", c.prof, c.spell, c.item, c.count, c.before, c.after or c.before)
  if c.prof then DR:AdviceDone("craft:" .. c.prof, "followed") end
end

DR:On("TRADE_SKILL_SHOW", function() tsOpen = true; readProf() end)
DR:On("TRADE_SKILL_LIST_UPDATE", function() if tsOpen then readProf() end end)
DR:On("TRADE_SKILL_CLOSE", function() tsOpen, tsCloseT = false, GetTime() end)
DR:On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  unit, spellID = DR.Plain(unit), DR.Plain(spellID)
  if unit ~= "player" or spellID == HEARTHSTONE_SPELL then return end
  if tsOpen or GetTime() - tsCloseT < 30 then lastSpell, lastSpellT = tonumber(spellID), GetTime() end
end)

-- "You create" (the Recorder's CHAT_MSG_LOOT handler): true when it was a craft.
function DR:CraftMade(item, count)
  local now = GetTime()
  if not (tsOpen or now - lastSpellT < 5) then return false end
  local prof = tsProf
  if craft and (craft.item ~= item or craft.prof ~= prof) then flushCraft() end
  if not craft then
    craft = { prof = prof, spell = lastSpell, item = item, count = 0, before = prof and profSkill[prof] }
    if early and early.prof == prof and now - early.t < 5 then craft.before, craft.after = early.old, early.new end
    early = nil
  end
  craft.count = craft.count + (count or 1)
  craft.last = now
  return true
end

function DR:CraftSkill(skill, value)
  if not value then return end
  local old = profSkill[skill]
  profSkill[skill] = value
  if craft and craft.prof == skill then
    craft.after = value
    if not craft.before then craft.before = old or value - 1 end
  elseif skill == tsProf and GetTime() - lastSpellT < 3 then
    early = { prof = skill, old = old or value - 1, new = value, t = GetTime() }
  end
end

---------------------------------------------------------------------------
-- Economy (#43, #81): PLAYER_MONEY deltas with what was open at the time.
---------------------------------------------------------------------------
local money
local shown = {}           -- merchant, trainer, mail, taxi, ah, loot -> true while open
local lootT = -100         -- GetTime() the loot window closed
local lootSrc, lootKind, lootSpawn, lootMixed, lootSeen
local lootBy = {}          -- #267, #666: itemID -> {src, kind, spawn} of the open window's slots
local repairCost, repairOwed, repairT = 0, 0, -100
local turnin = { t = -100 }
local buyItem, sellItem, trainName, mailItems
local mailSrc, mailCod, mailT = nil, false, -100
local ahKind, ahItem, ahT = nil, nil, -100
local credit = {}          -- CHAT_MSG_MONEY amounts not yet matched with a PLAYER_MONEY gain
local pend = {}            -- bucket -> {kind, copper, n, ids, first, last}

-- sub keeps different sources of one kind apart (mail-in per source) so each record is exact.
local function econ(kind, copper, id, n, sub)
  local key = sub and (kind .. "|" .. sub) or kind
  local p = pend[key]
  local now = GetTime()
  if not p then p = { kind = kind, copper = 0, n = 0, ids = {}, first = now }; pend[key] = p end
  p.copper = p.copper + (copper or 0)
  p.n = p.n + (n or 1)
  if id ~= nil and #p.ids < 8 then p.ids[#p.ids + 1] = clean(id) end
  p.last = now
end

local function flushEcon(all)
  local now = GetTime()
  for key, p in pairs(pend) do
    local looted = p.kind == "loot-money"
    local due = looted and (now - p.first >= K.LOOT_SUM) or (not looted and now - p.last >= K.ECON_QUIET)
    if all or due then
      pend[key] = nil
      Rec("ec", p.kind, p.copper, p.n, #p.ids > 0 and table.concat(p.ids, ";") or nil)
    end
  end
end

local function repairNow()
  if not (CanMerchantRepair and GetRepairAllCost) then return nil end
  local ok, can = pcall(CanMerchantRepair)
  if not ok or not DR.Plain(can) then return nil end
  return DR.Num(GetRepairAllCost)
end

-- Vendor sell price per unit (copper) and quality of an item, nil when it is not cached yet.
function DR.ItemSellQuality(id)
  if type(id) ~= "number" then return nil, nil end
  local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not f then return nil, nil end
  local ok, _, _, quality, _, _, _, _, _, _, _, sell = pcall(f, id)
  if not ok then return nil, nil end
  quality, sell = DR.Plain(quality), DR.Plain(sell)
  if type(quality) ~= "number" then quality = nil end
  if type(sell) ~= "number" then sell = nil end
  return sell, quality
end

function DR:EconStart() money = DR.Num(GetMoney) end
function DR:EconTurnin(q) turnin.t, turnin.q = GetTime(), q end

-- Copper in a CHAT_MSG_MONEY text: "You loot 3 Silver, 20 Copper", "Your share of the loot is 1 Gold."
local function coinPattern(global, fallback)
  local g = _G[global]
  if type(g) ~= "string" or not g:find("%%d") then g = fallback end
  return (g:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%d", "(%%d+)"))
end
local GOLD_P, SILVER_P, COPPER_P
local function coinOf(msg)
  msg = DR.Plain(msg)
  if type(msg) ~= "string" then return nil end
  GOLD_P = GOLD_P or coinPattern("GOLD_AMOUNT", "%d Gold")
  SILVER_P = SILVER_P or coinPattern("SILVER_AMOUNT", "%d Silver")
  COPPER_P = COPPER_P or coinPattern("COPPER_AMOUNT", "%d Copper")
  local g, s, c = tonumber(msg:match(GOLD_P)), tonumber(msg:match(SILVER_P)), tonumber(msg:match(COPPER_P))
  if not (g or s or c) then return nil end
  return (g or 0) * 10000 + (s or 0) * 100 + (c or 0)
end

-- How much of a PLAYER_MONEY gain a CHAT_MSG_MONEY already wrote (order of the two events varies).
local function takeCredit(d)
  local now = GetTime()
  local left = d
  for i = #credit, 1, -1 do
    local c = credit[i]
    if now - c.t > K.CREDIT_LIFE or c.copper <= 0 then
      table.remove(credit, i)
    elseif left > 0 then
      local take = math.min(left, c.copper)
      c.copper, left = c.copper - take, left - take
    end
  end
  return left
end

-- A gain outside a vendor waits a moment: QUEST_TURNED_IN and CHAT_MSG_MONEY can come after its money.
-- rest: the kind of a gain nothing else explains (an open mailbox's late money is mail-in).
local function classifyGain(d, t, looting, rest)
  C_Timer.After(1, DR.Safe("econ gain", function()
    d = takeCredit(d)               -- loot coin the chat message already recorded exactly
    if d <= 0 then return end
    if math.abs(turnin.t - t) <= K.QUEST_WINDOW then econ("quest-money", d, turnin.q, 1)
    elseif looting then econ("loot-money", d, nil, 1)
    else econ(rest or "other", d, nil, 1) end
  end))
end

DR:On("CHAT_MSG_MONEY", function(_, msg)
  local c = coinOf(msg)
  if not c or c <= 0 then return end
  local src = DR:LootSource()
  econ("loot-money", c, src, 1)
  credit[#credit + 1] = { copper = c, t = GetTime() }
end)

DR:On("PLAYER_MONEY", function()
  local m = DR.Num(GetMoney)
  if not m then return end
  local d = money and (m - money) or 0
  money = m
  if d == 0 then return end
  local now = GetTime()
  if d < 0 and now - Recorder._.taxiT <= K.TAXI_WINDOW then econ("taxi", d, Recorder._.pendingTaxi, 1)   -- charged after the map closed
  elseif shown.merchant then
    if d > 0 then econ("vendor-sell", d, sellItem, 1); sellItem = nil return end
    local cost = repairNow()
    local fitsRepair = now - repairT <= K.REPAIR_WINDOW and repairOwed > 0 and -d <= repairOwed
    if fitsRepair or (repairCost > 0 and (-d == repairCost or (cost and cost < repairCost))) then
      econ("repair", d, nil, 1)
      repairOwed = math.max(0, repairOwed + d)
      repairCost = cost or 0
    else
      econ("vendor-buy", d, buyItem, 1)
    end
  elseif d < 0 and now - repairT <= K.REPAIR_WINDOW and repairOwed > 0 and -d <= repairOwed then
    econ("repair", d, nil, 1)       -- the merchant window closed before the money arrived
    repairOwed = math.max(0, repairOwed + d)
  elseif shown.trainer and d < 0 then econ("train", d, trainName, 1)
  elseif shown.mail then
    -- #172: only money right after TakeInboxMoney is surely the mail's; a kill's coin (MAIL_CLOSED missed) is loot
    local fresh = now - mailT <= K.MAIL_WINDOW
    if d > 0 and fresh then econ("mail-in", d, mailSrc, 1, mailSrc)
    elseif d > 0 then classifyGain(d, now, shown.loot or now - lootT < K.LOOT_GRACE, "mail-in")
    elseif fresh and mailCod then econ("mail-cod", d, mailSrc, 1)
    else econ("mail-sent", d, nil, 0) end
  elseif shown.ah and d < 0 then
    local fresh = now - ahT <= K.AH_WINDOW
    econ(fresh and ahKind or "ah-other", d, fresh and ahItem or nil, 1)
  elseif shown.taxi and d < 0 then econ("taxi", d, Recorder._.pendingTaxi, 1)
  elseif d > 0 then classifyGain(d, now, shown.loot or now - lootT < K.LOOT_GRACE)
  else econ("other", d, nil, 1) end
end)

-- Mean durability of the equipped gear, whole percent (nil when unreadable).
local function meanDurability()
  if not GetInventoryItemDurability then return nil end
  local sum, n = 0, 0
  for slot = 1, 19 do
    local ok, cur, mx = pcall(GetInventoryItemDurability, slot)
    cur, mx = DR.Plain(cur), DR.Plain(mx)
    if ok and type(cur) == "number" and type(mx) == "number" and mx > 0 then
      sum, n = sum + cur / mx, n + 1
    end
  end
  if n == 0 then return nil end
  return math.floor(sum / n * 100 + 0.5)
end

-- tc: a price seen, once per kind, name and cost per session.
local tcSeen = {}
local function recPrice(kind, name, cost, npc)
  if type(name) ~= "string" or type(cost) ~= "number" or cost <= 0 then return end
  local key = kind .. ":" .. name .. ":" .. cost
  if tcSeen[key] then return end
  tcSeen[key] = true
  Rec("tc", kind, name, cost, npc)
end

-- Mount items in the merchant's list (class 15 Miscellaneous, subclass 5 Mount).
local function scanMounts(npc)
  if not (GetMerchantNumItems and GetMerchantItemLink) then return end
  local info = C_Item and C_Item.GetItemInfoInstant
  if not info then return end
  local n = DR.Num(GetMerchantNumItems) or 0
  for i = 1, math.min(n, 150) do
    local link = DR.Plain(GetMerchantItemLink(i))
    if type(link) == "string" then
      local ok, _, _, _, _, _, classID, subID = pcall(info, link)
      if ok and DR.Plain(classID) == 15 and DR.Plain(subID) == 5 then
        local name, price = DR.U.merchantItem(i)
        recPrice("mount", name, price, npc)
      end
    end
  end
end

DR:On("MERCHANT_SHOW", function()
  shown.merchant = true
  repairCost = repairNow() or 0
  repairOwed = repairCost
  Rec("rc", repairNow(), meanDurability())
  local npc = npcID("npc")
  C_Timer.After(1, DR.Safe("mount prices", function() scanMounts(npc) end))
end)
DR:On("MERCHANT_CLOSED", function() shown.merchant = false end)
DR:On("UPDATE_INVENTORY_DURABILITY", function()
  if shown.merchant then
    local c = repairNow()
    if c and c > repairCost then repairCost = c end
  end
end)

-- The trainer: what was on offer at the start, what was bought, riding and dual spec prices.
local trainerNpc, trainerAvail, trainerCost, trainerBought
local function trainerCount()
  if GetNumTrainerServices then return DR.Num(GetNumTrainerServices) end
  if C_Trainer and C_Trainer.GetNumTrainerServices then return DR.Num(C_Trainer.GetNumTrainerServices) end
end
local function trainerInfo(i)
  local f = GetTrainerServiceInfo or (C_Trainer and C_Trainer.GetTrainerServiceInfo)
  if not f then return nil end
  local ok, a, b, c, d, e = pcall(f, i)
  if not ok then return nil end
  local name, category = DR.U.trainerService(a, b, c, d, e)
  return name, category
end
local function trainerPrice(i)
  local f = GetTrainerServiceCost or (C_Trainer and C_Trainer.GetTrainerServiceCost)
  return f and DR.Num(f, i) or nil
end
local function scanTrainer()
  local n = trainerCount()
  if not n then return end
  local avail, total = 0, 0
  for i = 1, math.min(n, 300) do
    local name, category = trainerInfo(i)
    local cost = trainerPrice(i)
    if type(name) == "string" then
      if category == "available" then avail, total = avail + 1, total + (cost or 0) end
      if name:find("Riding") then recPrice("riding", name, cost, trainerNpc)
      elseif name:find("Secondary Talents") or name:find("Dual Talent") or name:find("Dual Spec") then
        recPrice("dualspec", name, cost, trainerNpc)
      end
    end
  end
  trainerAvail, trainerCost = avail, total
end
DR:On("TRAINER_SHOW", function()
  shown.trainer = true
  trainerNpc, trainerAvail, trainerCost, trainerBought = npcID("npc"), nil, nil, nil
  C_Timer.After(1, DR.Safe("trainer scan", function()
    if shown.trainer and not trainerAvail then scanTrainer() end
  end))
end)
DR:On("TRAINER_CLOSED", function()
  if not shown.trainer then return end
  shown.trainer = false
  if trainerBought then Recorder._.stepTrained = true end
  if trainerAvail or trainerBought then
    Rec("tr", trainerNpc, trainerAvail, trainerCost, trainerBought and table.concat(trainerBought, ";") or nil)
  end
  trainerAvail, trainerCost, trainerBought = nil, nil, nil
end)
DR:On("MAIL_SHOW", function() shown.mail = true end)
DR:On("MAIL_CLOSED", function() shown.mail = false end)
-- #172: the interaction manager's hide also closes the mailbox (17 = Enum.PlayerInteractionType.MailInfo)
DR:On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
  local mi = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.MailInfo or 17
  if DR.Plain(kind) == mi then shown.mail = false end
end)
DR:On("AUCTION_HOUSE_SHOW", function() shown.ah = true end)
DR:On("AUCTION_HOUSE_CLOSED", function() shown.ah = false end)
DR:On("TAXIMAP_OPENED", function() shown.taxi = true end)
DR:On("TAXIMAP_CLOSED", function() shown.taxi = false end)
DR:On("MAIL_SEND_SUCCESS", function()
  econ("mail-sent", 0, nil, 1)
  for _, id in ipairs(mailItems or {}) do econ("mail-sent", 0, id, 0) end
  mailItems = nil
end)

-- Loot source (#666): each slot's own corpse or node (GetLootSourceInfo), never the last target on a client that has it.
local function guidSource(g)
  g = DR.Plain(g)
  if type(g) ~= "string" then return nil end
  local kind, _, _, _, _, id = strsplit("-", g)
  if kind == "Creature" or kind == "Vehicle" then return tonumber(id), "npc" end
  if kind == "GameObject" then return tonumber(id), "obj" end
  if kind == "Item" then return nil, "item" end
  return nil
end
-- every slot's own source (#267 adds its spawn number), so an area loot names each corpse
local function slotSource(slot, S)
  local link = GetLootSlotLink and DR.Plain(GetLootSlotLink(slot))
  local item = type(link) == "string" and tonumber(link:match("item:(%d+)"))
  local ok, g = pcall(GetLootSourceInfo, slot)
  if not ok then return end
  local src, kind = guidSource(g)
  if not kind then return end
  local spawn = S and S.SpawnOf(g) or nil
  if not lootKind then lootSrc, lootKind, lootSpawn = src, kind, spawn
  elseif src ~= lootSrc or spawn ~= lootSpawn then lootMixed = true end
  if item and not lootBy[item] then lootBy[item] = { src, kind, spawn } end
end
local function forget() lootSrc, lootKind, lootSpawn, lootMixed = nil, nil, nil, nil; lootBy = {} end
local function readSlots()
  forget()
  local S = DR.Survey and DR.Survey.On("loot") and DR.Survey or nil
  if GetLootSourceInfo then
    for slot = 1, DR.Num(GetNumLootItems) or 0 do slotSource(slot, S) end
  elseif UnitExists and DR.Plain(UnitExists("target")) and DR.Plain(UnitIsDead("target")) then
    lootSrc, lootKind = guidSource(UnitGUID("target")) -- an old client: no slot sources, the dead target
    lootSpawn = S and S.SpawnOf(UnitGUID("target")) or nil
  end
end
-- LOOT_READY comes first (autoloot can empty the slots before LOOT_OPENED); a window seen by neither keeps no source
local function lootOpen()
  shown.loot = true
  if not (lootSeen and lootKind) then readSlots() end
  lootSeen = true
end
DR:On("LOOT_READY", lootOpen)
DR:On("LOOT_OPENED", lootOpen)
DR:On("LOOT_CLOSED", function()
  if not lootSeen then forget() end
  shown.loot, lootSeen, lootT = false, false, GetTime()
end)
-- the open (or just closed) loot window's source: id, kind, spawn number (#267); item picks that item's own slot,
-- else the window's one source (none when its slots came from several corpses)
function DR:LootSource(item)
  if shown.loot or GetTime() - lootT < K.LOOT_GRACE then
    local b = item and lootBy[item]
    if b then return b[1], b[2], b[3] end
    if item and lootMixed then return nil end
    return lootSrc, lootKind, lootSpawn
  end
  return nil
end

-- Item IDs and names for the batches above (post-hooks; nothing is changed).
local function hook(tbl, name, fn)
  if tbl and type(tbl[name]) == "function" then
    pcall(hooksecurefunc, tbl, name, DR.Safe("econ " .. name, fn))
  elseif not tbl and type(_G[name]) == "function" then
    pcall(hooksecurefunc, name, DR.Safe("econ " .. name, fn))
  end
end
hook(nil, "BuyMerchantItem", function(i)
  buyItem = GetMerchantItemID and DR.Plain(GetMerchantItemID(i)) or nil
end)
local function onUse(bag, slot)
  if not shown.merchant then return end
  local f = C_Container and C_Container.GetContainerItemID
  local id = f and DR.Plain(f(bag, slot)) or nil
  sellItem = id
  if type(id) ~= "number" then return end
  -- "itemIDxcount:copper" (copper = sell price x count; omitted when the price is not cached)
  local count = 1
  if C_Container and C_Container.GetContainerItemInfo then
    local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
    local n = ok and type(info) == "table" and DR.Plain(info.stackCount)
    if type(n) == "number" then count = n end
  end
  local sell = DR.ItemSellQuality(id)
  sellItem = id .. "x" .. count .. (sell and (":" .. sell * count) or "")
end
hook(C_Container, "UseContainerItem", onUse)
hook(nil, "UseContainerItem", onUse)
hook(nil, "BuyTrainerService", function(i)
  local name = trainerInfo(i)
  trainName = name
  if type(name) == "string" and shown.trainer then
    trainerBought = trainerBought or {}
    trainerBought[#trainerBought + 1] = name .. ":" .. (trainerPrice(i) or 0)
  end
end)
hook(nil, "RepairAllItems", function()
  repairT = GetTime()
  repairOwed = math.max(repairNow() or 0, repairCost, repairOwed)
end)
hook(nil, "SendMail", function(to)
  mailItems = {}
  if not GetSendMailItem then return end
  local list = {}
  for i = 1, (ATTACHMENTS_MAX_SEND or 12) do
    local ok, name, id, _, count = pcall(GetSendMailItem, i)
    id = ok and DR.Plain(id)
    if type(id) == "number" then
      mailItems[#mailItems + 1] = id
      local n = ok and DR.Plain(name)
      local c = ok and DR.Plain(count)
      list[#list + 1] = { id = id, name = type(n) == "string" and n or nil, count = type(c) == "number" and c or 1 }
    end
  end
    -- #115: a letter that is not ours (TSM's Mailing) still writes the bank ledger when it goes to one of your characters
  local recipient = DR.Plain(to)
  if DR.AltMail and DR.AltMail.NoteSend and type(recipient) == "string" then pcall(DR.AltMail.NoteSend, recipient, list) end
  -- #248: a letter that carries what a main asked this alt to buy
  if DR.Market and DR.Market.NoteSend and type(recipient) == "string" then pcall(DR.Market.NoteSend, recipient, list) end
end)

-- Mail money: who it came from, read from the header just before it is taken.
local function mailPattern(global, fallback)
  local g = _G[global]
  if type(g) ~= "string" then g = fallback end
  local head = g:match("^(.-)%%s") or g
  return "^" .. head:gsub("([%^%$%(%)%.%[%]%*%+%-%?%%])", "%%%1")
end
-- #1511: only your own characters' names are kept; anyone else's sender is "?".
local function ownSender(sender)
  for _, n in ipairs(DR.Text.OwnNames()) do if n == sender then return n end end
  return "?"
end
local function onTakeMail(i)
  mailSrc, mailCod, mailT = nil, false, GetTime()
  if not GetInboxHeaderInfo then return end
  local ok, _, _, sender, subject, gold, cod = pcall(GetInboxHeaderInfo, i)
  if not ok then return end
  sender, subject, gold, cod = DR.Plain(sender), DR.Plain(subject), DR.Plain(gold), DR.Plain(cod)
  subject = type(subject) == "string" and subject or ""
  mailCod = type(cod) == "number" and cod > 0
  if mailCod then mailSrc = "cod"
  elseif subject:find(mailPattern("AUCTION_SOLD_MAIL_SUBJECT", "Auction successful: ")) then mailSrc = "ah-sale"
  elseif subject:find(mailPattern("AUCTION_OUTBID_MAIL_SUBJECT", "Outbid on ")) then mailSrc = "ah-outbid"
  elseif subject:find(mailPattern("AUCTION_REMOVED_MAIL_SUBJECT", "Auction cancelled: "))
      or subject:find(mailPattern("AUCTION_EXPIRED_MAIL_SUBJECT", "Auction expired: ")) then mailSrc = "ah-cancel"
  elseif subject:find("^COD Payment") then mailSrc = "cod"
  else mailSrc = "alt:" .. ownSender(sender) end
end
hook(nil, "TakeInboxMoney", onTakeMail)
hook(nil, "AutoLootMailItem", onTakeMail)

-- Auction house losses: a post is a deposit, a bid or buyout a purchase.
local function ahPost(loc)
  ahKind, ahT, ahItem = "ah-deposit", GetTime(), nil
  local f = C_Item and C_Item.GetItemID
  if loc and f then
    local ok, id = pcall(f, loc)
    id = ok and DR.Plain(id)
    if type(id) == "number" then ahItem = id end
  end
end
-- #115: the alt's sell-through record names what was listed, at what price (DR.AltMail.NotePostCall reads the arguments)
local function ahPostItem(loc, duration, qty, bid, buyout)
  ahPost(loc)
  if DR.AltMail and DR.AltMail.NotePostCall then pcall(DR.AltMail.NotePostCall, "item", loc, duration, qty, bid, buyout) end
end
local function ahPostCommodity(loc, duration, qty, unitPrice)
  ahPost(loc)
  if DR.AltMail and DR.AltMail.NotePostCall then pcall(DR.AltMail.NotePostCall, "commodity", loc, duration, qty, unitPrice) end
end
local function ahBuy(itemID)
  ahKind, ahT, ahItem = "ah-buy", GetTime(), type(itemID) == "number" and itemID or nil
end
hook(C_AuctionHouse, "PostItem", ahPostItem)
hook(C_AuctionHouse, "PostCommodity", ahPostCommodity)
hook(nil, "StartAuction", function(...) -- #247: the classic post names its item through the sell slot
  ahPost(nil)
  if DR.AltMail and DR.AltMail.NotePostClassic then pcall(DR.AltMail.NotePostClassic, ...) end
end)
hook(C_AuctionHouse, "PlaceBid", function() ahBuy(nil) end)
hook(C_AuctionHouse, "ConfirmCommoditiesPurchase", ahBuy) -- (itemID, quantity)
hook(nil, "PlaceAuctionBid", function() ahBuy(nil) end)

-- mo: money, bag vendor value, bag AH value; not in combat (bag and price calls may be secret there).
-- -> vendor, ah, items seen (0 items = the bags are unreadable, e.g. at logout).
local function bagValues()
  local C = DR.Craft
  local vendor, ah, n = 0, 0, 0
  local slots = C_Container and C_Container.GetContainerNumSlots
  local get = C_Container and C_Container.GetContainerItemInfo
  if not (slots and get) then return 0, 0, 0 end
  for bag = 0, 4 do
    for slot = 1, (DR.Num(slots, bag) or 0) do
      local ok, info = pcall(get, bag, slot)
      if ok and type(info) == "table" then
        local id, count = DR.Plain(info.itemID), DR.Plain(info.stackCount)
        if type(id) == "number" then
          n = n + 1
          count = type(count) == "number" and count or 1
          local sell = DR.ItemSellQuality(id)
          if sell then vendor = vendor + sell * count end
          local ok2, price = false, nil
          if C and C.AHPrice then ok2, price = pcall(C.AHPrice, id) end
          if ok2 and type(price) == "number" then ah = ah + price * count end
        end
      end
    end
  end
  return vendor, ah, n
end
-- #87: by PLAYER_LOGOUT GetMoney and the bags can read 0 (the client has let go of them), so the logout mo uses the
-- last good values: the money PLAYER_MONEY tracked (`money` above) and the bags as last read out of combat (every
-- 15 min, after bag changes, and when the logout countdown starts). With no good value the record is skipped, not 0.
local moBags = {}           -- vendor, ah of the last readable bag scan
local function readBags()
  local vendor, ah, n = bagValues()
  if n > 0 then moBags.vendor, moBags.ah = vendor, ah end
  return vendor, ah, n
end
local function recMoney(force)
  if not DR.session then return end
  if not force and DR.Plain(UnitAffectingCombat("player")) then return end
  local m = DR.Num(GetMoney)
  local vendor, ah, n = bagValues()
  if force then                     -- logout: a 0 here is the client letting go, not the character
    if (not m or m == 0) and type(money) == "number" then m = money end
    if n == 0 then vendor, ah = moBags.vendor, moBags.ah end
    if not m then return end
  elseif n > 0 then
    moBags.vendor, moBags.ah = vendor, ah
  end
  Rec("mo", m, vendor, ah)
end
C_Timer.NewTicker(K.MO_EVERY, DR.Safe("money snapshot", function() recMoney(false) end))
do
  local dirty = false
  DR:On("BAG_UPDATE_DELAYED", function() dirty = true end)
  C_Timer.NewTicker(30, DR.Safe("bag value", function()
    if not dirty or not DR.session or DR.Plain(UnitAffectingCombat("player")) then return end
    dirty = false
    readBags()
  end))
  DR:On("PLAYER_CAMPING", DR.Safe("bag value at camping", function()
    if not DR.Plain(UnitAffectingCombat("player")) then readBags() end
  end))
end

-- Batches and idle crafts are written from one slow ticker; logout (and /reload) writes the rest.
C_Timer.NewTicker(2, DR.Safe("action flush", function()
  if not DR.session then return end
  flushEcon(false)
  if craft and GetTime() - (craft.last or 0) >= K.CRAFT_IDLE then flushCraft() end
end))
DR:On("PLAYER_LOGOUT", function()
  if not DR.session then return end
  flushEcon(true)
  flushCraft()
  recMoney(true)
end)
