-- Nav, part 7/9 (#153): town errands, the quest item, the Questie focus, the trainer look-ahead.
local _, DR = ...
local Nav = DR.Nav
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local concat = table.concat
-- #153: the earlier parts' locals (Nav._)
local say, myLevel, flag = Nav._.say, Nav._.myLevel, Nav._.flag
local settings, state, inLog, QUESTSTEP = Nav._.settings, Nav._.state, Nav._.inLog, Nav._.QUESTSTEP
local condFails, liveCall = Nav._.condFails, Nav._.liveCall
-- Town: sell junk + repair at a merchant, buy food/drink, mail mats to the alt, equip upgrades. Shift held when the
-- merchant opens skips the automation. Offers appear on the tip row.
local SELL_PER_FRAME = 12

function Nav.FmtMoney(c)
  c = floor(tonumber(c) or 0)
  local g, s, cc = floor(c / 10000), floor(c % 10000 / 100), c % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = g .. "g" end
  if s > 0 then parts[#parts + 1] = s .. "s" end
  if cc > 0 or #parts == 0 then parts[#parts + 1] = cc .. "c" end
  return concat(parts, " ")
end

local function containerInfo(bag, slot)
  local f = C_Container and C_Container.GetContainerItemInfo
  if not f then return nil end
  local ok, info = pcall(f, bag, slot)
  if not (ok and type(info) == "table") then return nil end
  if DR.Live and DR.Live.Bound then DR.Live.Bound(bag, slot, info) end -- #765
  return info
end

local function numSlots(bag)
  local f = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  if not f then return 0 end
  local ok, n = pcall(f, bag)
  return ok and tonumber(n) or 0
end

local function useItem(bag, slot)
  if InCombatLockdown and InCombatLockdown() then return false end -- #104: protected in combat
  local f = (C_Container and C_Container.UseContainerItem) or UseContainerItem
  if not f then return false end
  return pcall(f, bag, slot)
end

local function itemInfo(id)
  local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not f or not id then return nil end
  return DR.ItemInfo(id) -- #177: kept per item
end

-- "drink" or "food" for a consumable, from its use spell (Drink / Food / Refreshment).
function Nav.ConsumableKind(id)
  local f = (C_Item and C_Item.GetItemSpell) or GetItemSpell
  local name = f and id and f(id)
  if type(name) ~= "string" then return nil end
  name = name:lower()
  if name:find("drink") then return "drink" end
  if name:find("food") or name:find("refreshment") then return "food" end
  return nil
end

local function bagCount(kind)
  local n = 0
  for _, it in ipairs(DR.Bags(4)) do -- #186: the bags snapshot
    local info = it.info
    if info.itemID and Nav.ConsumableKind(info.itemID) == kind then n = n + (info.stackCount or 1) end
  end
  return n
end

-- How many drinks / food to buy: DR.Live:TownNeeds() when it exists, else route.town.
function Nav:FoodNeeds()
  local t = liveCall("TownNeeds")
  if type(t) == "table" then return tonumber(t.drink) or 0, tonumber(t.food) or 0 end
  local town = self.route and self.route.town
  if type(town) ~= "table" then return 0, 0 end
  local drink, food = 0, 0
  if town.drink and liveCall("SupplyWanted", "drink") ~= false then drink = max(0, (tonumber(town.min_drinks) or 20) - bagCount("drink")) end
  if town.food and liveCall("SupplyWanted", "food") ~= false then food = max(0, (tonumber(town.min_food) or 10) - bagCount("food")) end
  return drink, food
end

-- #756: a grey goes only with its vendor mark (red X): a grey kept or mailed stays
local function greySells(bag, slot)
  local L = DR.Live
  if not (L and type(L.ItemAdvice) == "function") then return true end
  local a = liveCall("ItemAdvice", bag, slot)
  return type(a) == "table" and a.kind == "vendor"
end

-- Sell greys a few per frame, then repair, then one summary line.
function Nav:SellAndRepair()
  local s = settings()
  local junk = {}
  if s.autoSellJunk ~= false then
    for bag = 0, 4 do
      for slot = 1, numSlots(bag) do
        local info = containerInfo(bag, slot)
        -- a grey a quest needs stays (DR.Marks, #53)
        if info and info.quality == 0 and not info.hasNoValue and not info.isLocked
          and not (DR.Marks and DR.Marks:IsQuestSlot(bag, slot, info)) and greySells(bag, slot) then
          local price = select(11, itemInfo(info.itemID or info.hyperlink)) or 0
          junk[#junk + 1] = { bag = bag, slot = slot, value = price * (info.stackCount or 1) }
        end
      end
    end
  end
  local run = { sold = 0, value = 0 }
  self.selling = run
  local k = 1
  local function finish()
    if self.selling ~= run then return end
    self.selling = nil
    local parts = {}
    if run.sold > 0 then
      parts[#parts + 1] = format("Sold %d grey%s (%s)", run.sold, run.sold == 1 and "" or "s", Nav.FmtMoney(run.value))
    end
    if s.autoRepair ~= false and CanMerchantRepair and CanMerchantRepair() and GetRepairAllCost then
      local cost, can = GetRepairAllCost()
      cost = tonumber(cost) or 0
      if cost > 0 and can ~= false and cost <= (GetMoney() or 0) then
        -- #135: what a full repair costs at this level prices the spirit healer's 25%
        local D, L = DR.Death, DR.Live
        if D and D.NoteRepair and L then pcall(D.NoteRepair, D, cost, L.durabilityAvg, myLevel()) end
        RepairAllItems()
        parts[#parts + 1] = format("repaired (%s)", Nav.FmtMoney(cost))
      elseif cost > 0 then
        parts[#parts + 1] = format("repair costs %s: not enough money", Nav.FmtMoney(cost))
      end
    end
    if #parts > 0 then say(concat(parts, ", ")) end
    if run.sold > 0 then -- #1426: the greys made room: a bag fits now
      C_Timer.After(0.5, DR.Safe("nav buy offer", function()
        if Nav.atMerchant then Nav.buyOffer = Nav:BuyOffer() end
      end))
    end
  end
  local function step()
    if self.selling ~= run then return end
    for _ = 1, SELL_PER_FRAME do
      local j = junk[k]
      if not j then return finish() end
      k = k + 1
      if useItem(j.bag, j.slot) then
        run.sold = run.sold + 1
        run.value = run.value + j.value
      end
    end
    C_Timer.After(0.2, DR.Safe("nav sell", step))
  end
  step()
end

-- #124: the class supply (DR.Supply: ammo, pet food, reagents, poisons) this merchant sells that the route runs
-- short of, as a buy offer; nil when none.
function Nav:SupplyOffer()
  local ok, o = pcall(function() return DR.Supply and DR.Supply:MerchantOffer() end)
  if not ok then DR:Error("nav supply offer", o) return nil end
  return o
end

-- The best food or drink this merchant sells that you can use (highest required level); else a supply.
function Nav:BuyOffer()
  if DR.Only and DR.Only.Active() then return nil end -- #839: no food, drink or supply errand under /dr only
  local okQ, qo = pcall(function() return DR.Supply and DR.Supply.QuestOffer and DR.Supply:QuestOffer() end)
  if not okQ then DR:Error("nav quest offer", qo) elseif qo then return qo end -- #1427
  -- new #128: a bag first (one purchase at a time; the food and drink offer would starve it)
  local okB, bo = false, nil
  if not self.bagBought then -- (one bag per visit)
    okB, bo = pcall(function() return DR.Supply and DR.Supply.BagOffer and DR.Supply:BagOffer() end)
  end
  if okB and bo and not (DR.AdviceRefused and DR.AdviceRefused("buy:" .. tostring(bo.name))) then return bo end
  local drinkNeed, foodNeed = self:FoodNeeds()
  if drinkNeed <= 0 and foodNeed <= 0 then return self:SupplyOffer() end
  local n = GetMerchantNumItems and GetMerchantNumItems() or 0
  local lvl = myLevel()
  local best = {}
  for i = 1, n do
    local name, price, qty, avail, usable, id
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
      local t = C_MerchantFrame.GetItemInfo(i)
      if type(t) == "table" then
        name, price, qty, avail, usable = t.name, t.price, t.stackCount, t.numAvailable, t.isUsable
      end
    end
    if not name and GetMerchantItemInfo then
      local _
      name, _, price, qty, avail, _, usable = GetMerchantItemInfo(i)
    end
    id = GetMerchantItemID and GetMerchantItemID(i)
    if not id and GetMerchantItemLink then
      local link = GetMerchantItemLink(i)
      id = link and tonumber(link:match("item:(%d+)"))
    end
    local kind = id and Nav.ConsumableKind(id)
    if name and kind and usable ~= false and (avail == nil or avail == -1 or avail > 0) then
      local req = tonumber((select(5, itemInfo(id)))) or 1
      if req <= lvl and (not best[kind] or req > best[kind].req) then
        local maxStack = (GetMerchantItemMaxStack and GetMerchantItemMaxStack(i)) or select(8, itemInfo(id)) or 20
        best[kind] = { index = i, id = id, name = name, kind = kind, req = req,
          unit = (tonumber(price) or 0) / max(1, tonumber(qty) or 1), maxStack = max(1, tonumber(maxStack) or 20) }
      end
    end
  end
  local power = UnitPowerType and DR.Plain(UnitPowerType("player"))
  local pick, need
  if drinkNeed > 0 and best.drink and (power == nil or power == 0) then pick, need = best.drink, drinkNeed
  elseif foodNeed > 0 and best.food then pick, need = best.food, foodNeed end
  if not pick then return self:SupplyOffer() end
  local money = GetMoney and GetMoney() or 0
  if pick.unit > 0 then
    -- #146: the gold the plan holds back for its buys ahead (a weapon master's fee, the trainer) stays,
    -- unless that leaves less than half of what is needed
    local spare = DR.Spendable and DR.Spendable(money) or money
    need = min(need, max(floor(spare / pick.unit), min(ceil(need / 2), floor(money / pick.unit))))
  end
  if need <= 0 then return nil end
  pick.count, pick.cost = need, pick.unit * need
  return pick
end

function Nav:Buy(offer)
  if not (offer and BuyMerchantItem) then return end
  if (offer.per or 1) > 1 then
    -- #124: sold in bundles (200 ammo): one plain purchase per bundle, as a right-click buys
    for _ = 1, floor(offer.count / offer.per) do BuyMerchantItem(offer.index) end
  else
    local left = offer.count
    while left > 0 do
      local n = min(left, offer.maxStack)
      BuyMerchantItem(offer.index, n)
      left = left - n
    end
  end
  say(format("Bought %d %s (%s)", offer.count, offer.name, Nav.FmtMoney(offer.cost)))
  if DR.RecUI then DR:RecUI("buy", offer.name) end
  self.buyOffer = nil
  if offer.bag then
    self.bagBought = true
    self:WatchBag(offer.id)
  end
  if offer.bag or offer.quest then
    -- the food and drink offer follows the bag, at the same counter
    C_Timer.After(0.5, DR.Safe("nav buy offer", function()
      if Nav.atMerchant then Nav.buyOffer = Nav:BuyOffer() end
    end))
  end
end

-- new #128: a bag bought here goes on an empty bag slot: PickupContainerItem + PutItemInBag, out of combat only.
-- NEVER UseContainerItem: with the merchant window open it sells the item. Retried every 0.6 s (the purchase
-- arrives a moment later), up to 8 tries.
function Nav:WatchBag(id, tries)
  if not id then return end
  self.bagWatch = { id = id, tries = tries or 0 }
  C_Timer.After(0.6, DR.Safe("nav bag equip", function() Nav:EquipBag() end))
end

function Nav:EquipBag()
  local w = self.bagWatch
  if not w then return false end
  local function again()
    w.tries = w.tries + 1
    if w.tries >= 8 then self.bagWatch = nil return false end
    C_Timer.After(0.6, DR.Safe("nav bag equip", function() Nav:EquipBag() end))
    return false
  end
  if InCombatLockdown and InCombatLockdown() then return again() end
  if CursorHasItem and CursorHasItem() then return again() end
  local sup = DR.Supply
  local slot = sup and sup.EmptyBagSlot and sup:EmptyBagSlot()
  if not slot then self.bagWatch = nil return false end
  local pick = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem
  local put = PutItemInBag or (C_Container and C_Container.PutItemInBag)
  if not (pick and put) then self.bagWatch = nil return false end
  for bag = 0, 4 do
    for sl = 1, numSlots(bag) do
      local info = containerInfo(bag, sl)
      if info and info.itemID == w.id and not info.isLocked then
        pick(bag, sl)
        put(sup.BagInvSlot(slot))
        if CursorHasItem and CursorHasItem() and ClearCursor then ClearCursor() end -- the put failed: back to its slot
        self.bagWatch = nil
        say("Put the new bag in a bag slot")
        return true
      end
    end
  end
  return again()
end

DR:On("MERCHANT_SHOW", function()
  Nav.atMerchant = true
  if not (IsShiftKeyDown and IsShiftKeyDown()) then Nav:SellAndRepair() end
  C_Timer.After(0.5, DR.Safe("nav buy offer", function()
    if Nav.atMerchant then Nav.buyOffer = Nav:BuyOffer() end
  end))
end)
DR:On("MERCHANT_CLOSED", function()
  Nav.atMerchant, Nav.buyOffer, Nav.selling, Nav.bagBought = false, nil, nil, nil
end)

-- Mail to the alt (#172: DR.Bank's bank alt, else route.mail.to): DR.Live:MailCandidates() entries ({bag, slot} or item
-- IDs); soulbound items are skipped. SendMail needs a click: one letter of ATTACHMENTS_MAX_SEND per click,
-- MAIL_SEND_SUCCESS records it (DR.Bank:Sent) and the tip row offers the next (Nav:MailNext); MAIL_FAILED stops.
function Nav:MailList()
  local list = liveCall("MailCandidates")
  if type(list) ~= "table" then return {} end
  local out, seen = {}, {}
  local function add(bag, slot, e)
    local key = bag * 100 + slot
    if seen[key] then return end
    local info = containerInfo(bag, slot)
    if info and not info.isBound and not info.isLocked and (type(e) ~= "table" or not e.itemID or e.itemID == info.itemID) then
      seen[key] = true
      local name = info.hyperlink and info.hyperlink:match("%[(.-)%]") or (info.itemID and itemInfo(info.itemID)) or "?"
      out[#out + 1] = { bag = bag, slot = slot, id = info.itemID, name = name, count = info.stackCount or 1,
        why = type(e) == "table" and e.why or nil, kind = type(e) == "table" and e.kind or nil,
        need = type(e) == "table" and e.need or nil, to = type(e) == "table" and e.to or nil }
    end
  end
  for _, e in ipairs(list) do
    if type(e) == "table" and e.bag and e.slot then
      add(e.bag, e.slot, e)
    else
      local id = tonumber(type(e) == "table" and (e.itemID or e.id) or e)
      if id then
        for bag = 0, 4 do
          for slot = 1, numSlots(bag) do
            local info = containerInfo(bag, slot)
            if info and info.itemID == id then add(bag, slot, e) end
          end
        end
      end
    end
  end
  return out
end

-- {to = the first recipient, items (each with its own `to`, grouped by recipient), recipients = {names}} or nil.
-- new #115: items for several alts go in one run (one confirm names them all), one letter per recipient and per 12
-- attachments. With TSM loaded its Mailing sends (DR.AltMail.OwnSend): no offer; Nav.mailTsm counts for the tip row.
function Nav:MailOffer()
  if DR.Only and DR.Only.Active() then return nil end -- #839: no mail errand under /dr only
  local B = DR.Bank
  self.mailTsm, self.mailKey = nil, nil
  if B and B.IsBankAlt and B:IsBankAlt() then return nil end -- the bank alt's panel sends its own
  local _, to = liveCall("MailCandidates")
  local m = self.route and self.route.mail
  to = to or (B and B.Alt and B:Alt()) or (type(m) == "table" and m.to) or nil
  if not to then return nil end
  local items = self:MailList()
  if #items == 0 then return nil end
  local order, by = {}, {}
  for _, it in ipairs(items) do
    it.to = it.to or to
    if not by[it.to] then by[it.to] = {}; order[#order + 1] = it.to end
    local l = by[it.to]
    l[#l + 1] = it
  end
  local sorted = {}
  for _, who in ipairs(order) do for _, it in ipairs(by[who]) do sorted[#sorted + 1] = it end end
  local AM = DR.AltMail
  if AM and AM.OwnSend and not AM.OwnSend() then
    self.mailTsm = { n = #sorted, to = order }
    return nil
  end
  return { to = order[1], items = sorted, recipients = order }
end

-- The postage of an offer (#172: 30c an item).
function Nav.MailPostage(offer)
  local K = DR.Bank and DR.Bank.K
  return (K and K.POSTAGE or 30) * (type(offer) == "table" and type(offer.items) == "table" and #offer.items or 0)
end

-- "Testalt" or "Testalt, Testbank": every recipient of an offer or a run, in order (new #115)
function Nav.MailWho(o)
  if type(o) ~= "table" then return "?" end
  if type(o.recipients) == "table" and #o.recipients > 1 then return table.concat(o.recipients, ", ") end
  return tostring(o.to)
end

-- Called from a click only (the confirm's Yes, the bank alt panel's button): the first letter goes now.
function Nav:MailStart(offer)
  if not (offer and type(offer.items) == "table") then return end
  if DR.RecUI then DR:RecUI("mail", #offer.items) end
  self.mailRun = { to = offer.to, items = offer.items, idx = 1, sent = 0, letters = 0, kind = offer.kind,
    subject = offer.subject, recipients = offer.recipients }
  self.mailOffer, self.mailKey = nil, nil
  self:MailBatch()
end

-- The tip row's "next letter" click.
function Nav:MailNext()
  local m = self.mailRun
  if not (m and m.ready) then return end
  m.ready = nil
  if DR.RecUI then DR:RecUI("mail", #m.items - m.idx + 1) end
  self:MailBatch()
end

-- Items still to go in the run (the next letter's tip).
function Nav.MailLeft(m)
  return (type(m) == "table" and type(m.items) == "table") and max(0, #m.items - m.idx + 1) or 0
end

-- One letter: its items into the send form, then SendMail. Runs only inside a click (Nav:MailStart, Nav:MailNext).
function Nav:MailBatch()
  local m = self.mailRun
  if not m then return end
  if m.idx > #m.items then
    say(format("Mailed %d item%s to %s in %d letter%s", m.sent, m.sent == 1 and "" or "s", Nav.MailWho(m),
      m.letters, m.letters == 1 and "" or "s"))
    self.mailRun = nil
    return
  end
  if not SendMail then self.mailRun = nil return end
  if MailFrameTab_OnClick then pcall(MailFrameTab_OnClick, nil, 2) end
  if ClearSendMail then pcall(ClearSendMail) end
  local pickup = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem
  local maxAttach = ATTACHMENTS_MAX_SEND or 12
  local slot = 1
  m.batch = {}
  m.curTo = m.items[m.idx] and m.items[m.idx].to or m.to -- new #115: one recipient per letter
  while slot <= maxAttach and m.idx <= #m.items do
    local it = m.items[m.idx]
    if (it.to or m.to) ~= m.curTo then break end
    m.idx = m.idx + 1
    local info = containerInfo(it.bag, it.slot)
    if info and info.itemID == it.id and not info.isBound and not info.isLocked then
      pickup(it.bag, it.slot)
      ClickSendMailItemButton(slot)
      if CursorHasItem and CursorHasItem() then
        ClearCursor() -- didn't attach (bound, quest item...)
      else
        slot = slot + 1
        m.batch[#m.batch + 1] = { id = it.id, name = it.name, count = info.stackCount or it.count or 1, why = it.why,
          kind = it.kind, need = it.need }
      end
    end
  end
  m.pending = slot - 1
  if m.pending == 0 then return self:MailBatch() end
  if DR.AltMail then DR.AltMail.ownLetter = true end -- (Recorder's SendMail hook: not a TSM letter, Bank:Sent writes this one)
  SendMail(m.curTo or m.to, m.subject or "DingRush: mats", "")
end

DR:On("MAIL_SHOW", function()
  Nav.atMailbox = true
  C_Timer.After(0.5, DR.Safe("nav mail offer", function()
    if not (Nav.atMailbox and not Nav.mailRun) then return end
    -- new #115: partial stacks of what goes are merged first; the offer is built after (its slots changed)
    local AM = DR.AltMail
    local function build() if Nav.atMailbox and not Nav.mailRun then Nav:MailRemake() end end
    if AM and AM.StartMerge then AM.StartMerge(build) else build() end
  end))
end)
-- #1021: what Nav:MailOffer reads, as one number: each slot (item, count, bound, locked, link), the TSM switch, the alts,
-- the bank alt and its candidates, the advice settings, the route and the counters. The TSM row is made again when it
-- moves, or after MAIL_KEEP s. sid numbers strings and tables (weak: a gone table's number is never reused).
local MAIL_KEEP, GEAR_TRIES, GENS, NONE = 30, 20, { "quest", "equip", "skills", "level", "step" }, {}
local sids, sidN, sidAt = setmetatable({}, { __mode = "k" }), 0, 0
local function sid(x)
  if x == nil then return 0 end
  local n = sids[x]
  if n then return n end
  if sidN - sidAt > 4000 then sids, sidAt, Nav.mailKey = setmetatable({}, { __mode = "k" }), sidN, nil end
  sidN = sidN + 1
  sids[x] = sidN
  return sidN
end
local function mix(h, v) return (h * 31 + (tonumber(v) or 0)) % 140737488355213 end
function Nav.MailInputs()
  local h = 7
  for _, it in ipairs(DR.Bags(4)) do
    local i = it.info
    h = mix(mix(mix(h, it.bag * 100 + it.slot), i.itemID), i.stackCount or 1)
    h = mix(mix(h, (i.isBound and 1 or 0) + (i.isLocked and 2 or 0)), sid(i.hyperlink))
  end
  local AM, B, L, G = DR.AltMail, DR.Bank, DR.Live, DR.Gen or {}
  h = mix(h, AM and AM.OwnSend and AM.OwnSend() and 1 or 2)
  h = mix(h, DR.Only and DR.Only.Active() and 1 or 2)
  for _, a in ipairs(AM and AM.Alts and AM.Alts() or NONE) do -- (the list is made again every few s: its content)
    h = mix(mix(mix(mix(h, sid(a.key)), sid(a.to)), a.level), (a.bankAlt and 1 or 2) + (tonumber(a.money) or 0) * 4)
    for p in pairs(a.profs or NONE) do h = h + sid(p) end
    for p, names in pairs(a.known or NONE) do h = h + sid(p) * 7 + sid(names) end -- (the saved list itself)
  end
  local c = B and B.cand
  h = mix(mix(h, sid(B and B.Alt and B:Alt())), sid(c and c.to))
  for _, e in ipairs(c and c.list or NONE) do
    h = mix(mix(mix(mix(h, (e.bag or 0) * 100 + (e.slot or 0)), e.itemID), sid(e.kind)), sid(e.why))
  end
  h = mix(mix(mix(h, sid(L and L.adviceHold)), sid(L and L.route)), sid(L and L.gearEval))
  h = mix(mix(h, sid(Nav.route)), sid(type(Nav.route) == "table" and Nav.route.mail or nil))
  for _, k in ipairs(GENS) do h = mix(h, G[k]) end
  return h
end
-- new #115: the TSM row's count follows the bags (TSM sent them, or you moved them). #1021: a gear scan the bag change
-- needs runs in slices first (the mail list would run it at once); the offer is made only when its inputs moved.
local function mailTsm(tries)
  Nav.mailTsmT = nil
  if not (Nav.atMailbox and not Nav.mailRun) then return end
  local L = DR.Live
  if tries < GEAR_TRIES and L and L.ScanGearSliced and L.GearStale and L:GearStale() then
    L:ScanGearSliced(GetTime())
    if L.gearJob then
      Nav.mailTsmT = true
      C_Timer.After(0.1, DR.Safe("nav mail tsm", function() mailTsm(tries + 1) end))
      return
    end
  end
  if Nav.mailKey and Nav.mailKey == Nav.MailInputs() and GetTime() - (Nav.mailKeyT or 0) < MAIL_KEEP then return end
  Nav:MailRemake()
end
-- the offer made now, with the inputs it read (the key is taken after: the bank alt's candidates may land in it)
function Nav:MailRemake()
  self.mailOffer = self:MailOffer()
  self.mailKey, self.mailKeyT = Nav.MailInputs(), GetTime()
end
DR:On("BAG_UPDATE_DELAYED", function()
  if not (Nav.atMailbox and Nav.mailTsm and C_Timer and C_Timer.After) then return end
  if Nav.mailTsmT then return end
  Nav.mailTsmT = true
  C_Timer.After(0.5, DR.Safe("nav mail tsm", function() mailTsm(0) end))
end)
DR:On("MAIL_CLOSED", function()
  local m = Nav.mailRun
  if m then say(format("Mailbox closed: %d item%s sent", m.sent, m.sent == 1 and "" or "s")) end
  Nav.atMailbox, Nav.mailOffer, Nav.mailRun, Nav.mailKey = false, nil, nil, nil
  Nav.mailClosedT = GetTime() -- #201
  local s = Nav:Current()
  if s and s.type == "MAIL" then
    -- #248: the alt's stop asks the alt for its buys (the ledger's errands) as it closes
    if DR.Market and DR.Market.Ask then pcall(DR.Market.Ask, s) end
    Nav.flags.mailed = true; Nav:SoonCheck() -- #172: the mailbox stop is done
  end
end)
-- new #115: the AH stop is done when its window closes by it (an auction house in another city leaves it open)
Nav.AH_NEAR_YD = 150
DR:On("AUCTION_HOUSE_CLOSED", function()
  local s = Nav:Current()
  if not (s and s.type == "AH") then return end
  local d = Nav.StepDistance and Nav.StepDistance(s)
  if d and d <= Nav.AH_NEAR_YD then Nav.flags.ahDone = true; Nav:SoonCheck() end
end)
DR:On("MAIL_SEND_SUCCESS", function()
  local m = Nav.mailRun
  if not m then return end
  m.sent = m.sent + (m.pending or 0)
  m.letters = m.letters + 1
  m.pending = 0
  local B = DR.Bank
  if B and B.Sent then
    local ok, err = pcall(B.Sent, B, m.curTo or m.to, m.batch, m.kind)
    if not ok then DR:Error("bank sent", err) end
  end
  m.batch = nil
  if m.idx > #m.items then
    say(format("Mailed %d item%s to %s in %d letter%s", m.sent, m.sent == 1 and "" or "s", Nav.MailWho(m),
      m.letters, m.letters == 1 and "" or "s"))
    Nav.mailRun = nil
    local s = Nav:Current()
    if s and s.type == "MAIL" then Nav.flags.mailed = true; Nav:SoonCheck() end
  else
    m.ready = true -- the next letter waits for the player's click (the tip row)
  end
  if DR.UI and DR.UI.Refresh then pcall(DR.UI.Refresh, DR.UI) end
end)
DR:On("MAIL_FAILED", function()
  local m = Nav.mailRun
  if not m then return end
  say(format("Mail to %s failed after %d item%s; stopped", m.to, m.sent, m.sent == 1 and "" or "s"))
  Nav.mailRun = nil
end)

-- Gear upgrade from DR.Live:GearOffer() -> {bag, slot, link, name, equipSlot, reason}.
function Nav:GearOffer()
  local g = liveCall("GearOffer")
  return type(g) == "table" and (g.link or g.name) and g or nil
end

local MAIN_OR_OFF = { INVTYPE_WEAPONMAINHAND = 16, INVTYPE_2HWEAPON = 16, INVTYPE_WEAPONOFFHAND = 17,
  INVTYPE_SHIELD = 17, INVTYPE_HOLDABLE = 17 }
function Nav:EquipOffer(g)
  if not g then return end
  if flag(UnitAffectingCombat) then say("Equip " .. tostring(g.name or g.link) .. " after combat") return end
  if DR.RecUI then DR:RecUI("equip", tonumber(tostring(g.link or ""):match("item:(%d+)")) or g.name) end
  local equip = (C_Item and C_Item.EquipItemByName) or EquipItemByName
  if equip and g.link then
    equip(g.link, MAIN_OR_OFF[g.equipSlot or ""])
  elseif g.bag and g.slot then
    useItem(g.bag, g.slot)
  end
  -- A bind-on-equip confirm, if any, is the game's own popup.
end
-- #1012: a swap fires once per slot: one refresh in slices after it, never a whole one inside each fire (48 ms here)
DR:On("PLAYER_EQUIPMENT_CHANGED", function() if DR.UI then DR.UI:Soon() end end)

---------------------------------------------------------------------------
-- Quest item: the item to use for the current step.
---------------------------------------------------------------------------
local NO_NOTE = {}
local function useText(s, q)
  if s.note and s.note ~= "" then return s.note end
  for _, o in ipairs(DR.LogObjectives(q) or {}) do
    if not o.finished and o.text and o.text ~= "" then return o.text end
  end
  local QD = DR.Data.Quests()
  local qt = QD and QD.Get and select(2, pcall(QD.Get, q, "objectivesText"))
  if type(qt) == "table" and type(qt[1]) == "string" then return qt[1] end
  return nil
end

local function itemRec(id, s, q, link, icon)
  local name = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)) or (GetItemInfo and GetItemInfo(id))
  icon = icon or (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)) or (GetItemIcon and GetItemIcon(id))
  return name and { id = id, name = name, link = link, icon = icon, text = useText(s, q) } or nil
end

-- The step's quest item: the log's special item, else Actions.UseItem (sourceItemId / requiredSourceItems in your bags).
local function stepItem(s)
  local q = s.q
  if not inLog(q) then return nil end -- an ACCEPT whose quest isn't taken yet has nothing to use
  local special = GetQuestLogSpecialItemInfo or (C_QuestLog and C_QuestLog.GetQuestLogSpecialItemInfo)
  local idx = C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(q)
  if special and idx then
    local ok, link, icon = pcall(special, idx)
    if ok and link then
      local name = type(link) == "string" and link:match("%[(.-)%]") or tostring(link)
      local id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
      local lacks = id and DR.Actions and DR.Actions.Lacks and DR.Actions.Lacks(id) -- #1326
      if not lacks then return { id = id, name = name, link = link, icon = icon, text = useText(s, q) } end
    end
  end
  local A = DR.Actions
  local id = A and A.UseItem and A.UseItem(q)
  return id and itemRec(id, s, q) or nil
end

-- The NOW step's quest item, else (#740) the item of a log quest whose use place you stand at.
-- -> {id?, name, link?, icon, text} (text: where/how, from the step note or the objective).
function Nav:QuestItem()
  local s = self:Current()
  if s and s.type == "BUFF" then -- #77: the XP-buff item, on the same secure button
    local XB = DR.XPBuff
    local ok, it = pcall(function() return XB and XB:StepItem(s) end)
    return ok and it or nil
  end
  if s and s.q and (s.type == "COMPLETE" or s.type == "TURNIN" or s.type == "ACCEPT") then
    local it = stepItem(s)
    if it then return it end
  end
  local A, K = DR.Actions, DR.UI and DR.UI.BigItemK
  local a = A and A.ReadyUse and A.ReadyUse() or A and A.SpotUse and K and A.SpotUse(K.SHOW_YD, A.NowQuest(s))
  a = a or A and A.DungeonUse and A.DungeonUse() -- #1327
  return a and itemRec(a.item, NO_NOTE, a.q) or nil
end

-- Questie focus: the current step's quest is focused (and watched) in Questie's tracker as its own menu does
-- (TrackerUtils:FocusQuest + QuestieQuest.ToggleQuestNotes(false), undone by UnFocus + ToggleQuestNotes(true)).
-- Changes only when the quest changes; a focus set by hand holds MANUAL_HOLD (2 min).
local TK = {
  MANUAL_HOLD = 120,
}
Nav.TownK = TK

local function questieModules()
  local loader = _G.QuestieLoader
  if not (loader and loader.ImportModule and _G.Questie) then return nil end
  local ok, TU = pcall(loader.ImportModule, loader, "TrackerUtils")
  if not ok or type(TU) ~= "table" or type(TU.FocusQuest) ~= "function" then return nil end
  local _, QQ = pcall(loader.ImportModule, loader, "QuestieQuest")
  local _, QC = pcall(loader.ImportModule, loader, "QuestieCompat")
  local _, QT = pcall(loader.ImportModule, loader, "QuestieTracker")
  return TU, type(QQ) == "table" and QQ or nil, type(QC) == "table" and QC or nil, type(QT) == "table" and QT or nil
end

local function questieFocused()
  local db = _G.Questie and _G.Questie.db and _G.Questie.db.char
  return db and db.TrackerFocus or nil
end

-- The quest the window wants focused (nil: none).
function Nav:FocusTarget()
  local s = self:Current()
  if not (s and s.q) then return nil end
  if s.type == "ACCEPT" and not inLog(s.q) then return nil end
  if not inLog(s.q) then return nil end
  return s.q
end

-- Notice a focus the player changed by hand (polled from the tick).
function Nav:WatchQuestieFocus()
  local mine = self.qfocus
  if mine == nil then return end
  local now = questieFocused()
  if now ~= mine and now ~= self.qfocusSeen then
    self.qfocusManualT = GetTime()
    if DR.Override then DR:Override("focus", now) end -- ov record (#43)
  end
  self.qfocusSeen = now
end

local function ensureWatched(q, QT)
  if C_QuestLog.GetQuestWatchType and C_QuestLog.GetQuestWatchType(q) == nil and C_QuestLog.AddQuestWatch then
    pcall(C_QuestLog.AddQuestWatch, q)
  end
  local db = _G.Questie and _G.Questie.db and _G.Questie.db.char
  if db and db.AutoUntrackedQuests and db.AutoUntrackedQuests[q] then
    db.AutoUntrackedQuests[q] = nil
    if QT and QT.Update then pcall(QT.Update, QT) end
  end
end

-- #104: Questie's FocusQuest / UnFocus / tracker update, run from our (tainted) call, touch frames protected in
-- combat ("Interface action failed because of an AddOn"): never in combat; PLAYER_REGEN_ENABLED re-applies them.
local function lockedDown()
  return (InCombatLockdown and InCombatLockdown()) or flag(UnitAffectingCombat) or false
end

function Nav:ApplyQuestieFocus()
  if lockedDown() then self.qfocusCombat = true return end
  self.qfocusCombat = nil
  local want = settings().questieFocus ~= false and self:FocusTarget() or nil
  if want == self.qfocusWant then return end
  if self.qfocusManualT and GetTime() - self.qfocusManualT < TK.MANUAL_HOLD then return end -- the player's choice
  self.qfocusWant = want
  local TU, QQ, QC, QT = questieModules()
  local pinned = self.pin ~= nil and self:PinIsOurs()
  if not want then
    if TU and self.qfocus and questieFocused() == self.qfocus then
      pcall(TU.UnFocus, TU)
      if QQ and QQ.ToggleQuestNotes then pcall(QQ.ToggleQuestNotes, true) end
    end
    self.qfocus, self.qfocusSeen = nil, nil
    return
  end
  ensureWatched(want, QT)
  local focused = false
  -- FocusQuest super-tracks, and Naowh Journeys turns a super-tracked far quest into its own journey (to the quest's
  -- marker, not our spot): the super-track is held back while our pin is the arrow (PinIsOurs) and in every mode but tomtom
  -- (#48); StrayJourney clears one the game made, GuardPin restores the pin. In tomtom mode without a pin the quest is super-tracked.
  local journeys = Nav.ArrowMode() ~= "tomtom"
  if TU then
    local hold = (pinned or journeys) and QC and QC.SetSuperTrackedQuestID
    if hold then QC.SetSuperTrackedQuestID = function() end end -- keep our pin super-tracked
    local ok, res = pcall(TU.FocusQuest, TU, want)
    if hold then QC.SetSuperTrackedQuestID = hold end
    focused = ok and res and true or false
    if focused and QQ and QQ.ToggleQuestNotes then pcall(QQ.ToggleQuestNotes, false) end
  end
  if not pinned and not journeys and not focused and C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
    pcall(C_SuperTrack.SetSuperTrackedQuestID, want)
  end
  self.qfocus = focused and want or nil
  self.qfocusSeen = questieFocused()
end

-- Shift-click on a Here row (UI): focus quest q in Questie, held like a focus set by hand.
function Nav:FocusQuestInQuestie(q)
  local TU, QQ, _, QT = questieModules()
  if not (TU and q) then return false end
  if lockedDown() then say("Focus in Questie after combat") return false end
  ensureWatched(q, QT)
  local ok = pcall(TU.FocusQuest, TU, q)
  if ok and QQ and QQ.ToggleQuestNotes then pcall(QQ.ToggleQuestNotes, false) end
  self.qfocusManualT = GetTime() -- the window's own focus waits MANUAL_HOLD
  if DR.Override then DR:Override("focus", q) end -- ov record (#43)
  return ok
end

-- After the arrow (and any pin) is set for the new step.
local focusPending = false
function Nav:QueueQuestieFocus()
  if focusPending then return end
  focusPending = true
  C_Timer.After(0.5, DR.Safe("nav questie focus", function()
    focusPending = false
    Nav:ApplyQuestieFocus()
  end))
end

DR.commands.focus = function(rest)
  local m = (rest or ""):lower()
  if m == "on" or m == "off" then
    DingRushDB.settings.questieFocus = (m == "on")
    Nav.qfocusWant, Nav.qfocusManualT = -1, nil -- re-apply now
    Nav:ApplyQuestieFocus()
  elseif m ~= "" then
    say("usage: /dr focus on | off")
    return
  end
  say("Questie focus on the current quest: " .. (settings().questieFocus ~= false and "on" or "off"))
end

-- Trainer look-ahead for the profession rows: the first TRAIN stop ahead per profession (step.prof, else the note's
-- "Blacksmithing: ..." prefix, else the NPC's QuestieDB subName via DR.Live:TrainerProfession).
do
  local PROF_NAMES = {
    Blacksmithing = true, Leatherworking = true, Alchemy = true, Herbalism = true, Cooking = true,
    Mining = true, Tailoring = true, Engineering = true, Enchanting = true, Fishing = true,
    Skinning = true, ["First Aid"] = true,
  }
  local function trainProf(s)
    if type(s.prof) == "string" and s.prof ~= "" then return s.prof end
    local note = type(s.note) == "string" and s.note or ""
    local p = note:match("^%s*([%a ]-)%s*:")
    if p and PROF_NAMES[p] then return p end
    if s.npc then
      local tp = liveCall("TrainerProfession", s.npc)
      if type(tp) == "string" then return tp end
    end
    return nil
  end

  -- prof -> {current, here, quests, minutes, level, step}: the quest steps and planned minutes before the stop, its
  -- predicted level (step.lvl); a profession without a stop is absent. Cached 5 s (and per current step).
  function Nav:TrainerStops()
    local n = state()
    if not (n and self.route) then return nil end
    local now = GetTime()
    local c = self.trainCache
    if c and now - c.t < 5 and c.step == n.step and c.len == #self.steps then return c.stops end
    -- #177: not again inside itself (a step's Satisfied can come back here through DR.Bank and Craft:KeepIndex)
    if self.trainBuilding then return c and c.stops or nil end
    self.trainBuilding = true
    local okT, res = pcall(DR.Perf.Time, "nav: trainer stops", self.TrainerStopsBuild, self, n, now)
    self.trainBuilding = false
    if not okT then DR:Error("nav trainer stops", res) return c and c.stops or nil end
    return res
  end

  function Nav:TrainerStopsBuild(n, now)
    local stops, quests, minutes = {}, 0, 0
    for j = n.step, #self.steps do
      local s = self.steps[j]
      local cur = j == n.step
      local p = s.type == "TRAIN" and trainProf(s) or nil
      if p and not stops[p] and not (cur and self.flags.trained) then
        stops[p] = { current = cur, quests = quests, minutes = minutes, level = tonumber(s.lvl), step = s }
      end
      if not condFails(s.cond) and not self:Satisfied(s, cur, j) and not self:Dead(s, j) then
        if QUESTSTEP[s.type] then quests = quests + 1 end
        minutes = minutes + (tonumber(s.minutes) or 0)
      end
    end
    -- Standing at that trainer: the step's spot, or any trainer of the profession close by.
    for p, info in pairs(stops) do
      local d = Nav.StepDistance(info.step)
      info.here = (d ~= nil and d <= Nav.CoreK.TRAINER_YARDS) or (liveCall("NearTrainer", p, Nav.CoreK.TRAINER_YARDS) and true) or false
    end
    self.trainCache = { t = now, step = n.step, len = #self.steps, stops = stops }
    return stops
  end
end

