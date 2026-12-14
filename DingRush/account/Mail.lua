-- DingRush account, part 3: the mail, the helper offer, the tip row, events and /dr account.
local _, DR = ...
local A = DR.Account
local format, tostring, type, ipairs = string.format, tostring, type, ipairs
local pairs, pcall, K, num, min = pairs, pcall, A.K, DR.U.num, math.min
local myLevel = DR.U.level
local plain, now, money, mins = A._.plain, A._.now, A._.money, A._.mins
local say, myKey, db, groupKey = A._.say, A._.myKey, A._.db, A._.groupKey
local readSlots, parts = A._.readSlots, A._.parts

-- mail: the helper sends (your click), the main takes (your click)
A.atMailbox = false
DR:On("MAIL_SHOW", function() A.atMailbox = true end)
DR:On("MAIL_CLOSED", function() A.atMailbox = false; A.sending = nil; A.q = nil end)

-- On the helper, from a click only: the letter (gold and the bags) goes to the main, one letter.
function A.Send()
  if not (A.atMailbox and SendMail) then return false end
  local req = A.Mine()
  local cr = A.CraftMine and A.CraftMine() -- #484: what this character made for its main goes in the same letter
  if cr and (#cr.items == 0 or (req and req.to ~= cr.to)) then cr = nil end
  if not req and cr then req = { to = cr.to, key = cr.key, gold = 0, items = {} } end
  if not (req and A.IsOwn(req.to)) then return false end
  if MailFrameTab_OnClick then pcall(MailFrameTab_OnClick, nil, 2) end
  if ClearSendMail then pcall(ClearSendMail) end
  local pickup = (C_Container and C_Container.PickupContainerItem) or _G.PickupContainerItem
  local slot, n = 1, 0
  local maxAttach = num(_G.ATTACHMENTS_MAX_SEND) or 12
  local all = {}
  for _, it in ipairs(req.items) do all[#all + 1] = it end
  for _, it in ipairs(cr and cr.items or {}) do all[#all + 1] = it end
  for _, it in ipairs(all) do
    if slot <= maxAttach and pickup and ClickSendMailItemButton then
      pickup(it.bag, it.slot)
      ClickSendMailItemButton(slot)
      if CursorHasItem and CursorHasItem() then
        if ClearCursor then ClearCursor() end
      else
        slot, n = slot + 1, n + 1
      end
    end
  end
  if req.gold > 0 and SetSendMailMoney then SetSendMailMoney(req.gold) end
  if n == 0 and req.gold == 0 then return false end
  A.sending = { key = req.key, gold = req.gold, bags = n - (cr and min(n, #cr.items) or 0), craft = cr and cr.key or nil }
  if DR.RecUI then DR:RecUI("account", "send") end
  SendMail(req.to, "DingRush: helper", "")
  return true
end
DR:On("MAIL_SEND_SUCCESS", function()
  local s, d = A.sending, db()
  A.sending = nil
  local r = s and d and d.requests[s.key]
  if r then r.state, r.sentT, r.sentGold, r.sentBags = "sent", now(), s.gold, s.bags end
  if s and s.craft and A.CraftSent then A.CraftSent(s.craft) end
  A.Record("bags")
end)
DR:On("MAIL_FAILED", function() A.sending = nil end)

-- #247: the auction house's letter a subject names: "won" (the item bought) or "sold" (the money), else nil
local function ahKind(subject)
  local AM = DR.AltMail
  local P = type(subject) == "string" and AM and AM.Patterns and AM.Patterns() or nil
  if not P then return nil end
  if subject:find(P.won) then return "won" end
  if subject:find(P.sold) then return "sold" end
  return nil
end
A.AhKind = ahKind

-- the letters in this inbox from the account's own characters: {{i, from, money, items}}, total money, total items.
-- withAH (#247): the auction house's won and sold letters too ({ah = "won" | "sold", item = the subject's item}).
function A.Inbox(withAH)
  local list, gold, items = {}, 0, 0
  if not (GetInboxNumItems and GetInboxHeaderInfo) then return list, 0, 0 end
  local okN, n = pcall(GetInboxNumItems)
  n = okN and num(n) or 0
  local per = num(_G.ATTACHMENTS_MAX_RECEIVE) or 12
  for i = 1, n do
    local ok, _, _, sender, subject, m, cod = pcall(GetInboxHeaderInfo, i)
    sender = ok and plain(sender) or nil
    local ah = withAH and ok and ahKind(plain(subject)) or nil
    if type(sender) == "string" and (ah or A.IsOwn(sender)) and (num(cod) or 0) == 0 then
      local c = 0
      if GetInboxItem then
        for a = 1, per do
          local okI, _, id = pcall(GetInboxItem, i, a)
          if okI and num(id) then c = c + 1 end
        end
      end
      m = num(m) or 0
      if m > 0 or c > 0 then
        local L = { i = i, from = sender, money = m, items = c }
        if ah then
          local AM = DR.AltMail
          L.ah, L.item = ah, AM and AM.ItemOfSubject and AM.ItemOfSubject(plain(subject)) or nil
        end
        list[#list + 1] = L
        gold, items = gold + m, items + c
      end
    end
  end
  return list, gold, items
end

-- A request is done when no letter from its helper still holds money or items (a partial take leaves it "sent").
local function takeFinish()
  A.q = nil
  local list = A.Inbox()
  local d, key = db(), myKey()
  if d then
    for _, r in pairs(d.requests) do
      if r.fromKey == key and r.state == "sent" then
        local left = false
        local rb = tostring(r.to):gsub("%-.*$", "")
        for _, L in ipairs(list) do
          if (L.from:gsub("%-.*$", "")) == rb then left = true end
        end
        if not left then r.state, r.doneT = "done", now() end
      end
    end
  end
  A.Record("mail")
end
local function takeStep()
  local q = A.q
  if not q then return end
  if not A.atMailbox then A.q = nil return end
  local list = A.Inbox(true)
  local L = list[#list]
  if not L then return takeFinish() end
  local sig = format("%d:%d:%d:%d", L.i, L.money, L.items, #list)
  if q.sig == sig then
    q.fails = q.fails + 1
    if q.last then q.skip[q.last] = (q.skip[q.last] or 0) + 1 end
  else q.fails = 0 end
  q.sig = sig
  local op
  if L.money > 0 and TakeInboxMoney and (q.skip["m"] or 0) < 2 then
    op = "m"
    pcall(TakeInboxMoney, L.i)
  elseif TakeInboxItem then
    local per = num(_G.ATTACHMENTS_MAX_RECEIVE) or 12
    for a = per, 1, -1 do
      local ok, _, id = pcall(GetInboxItem, L.i, a)
      if ok and num(id) and (q.skip[a] or 0) < 2 then op = a; pcall(TakeInboxItem, L.i, a) break end
    end
  end
  if not op then return takeFinish() end -- everything left was tried twice and stayed
  q.last = op
  q.tok = q.tok + 1
  local tok = q.tok
  if C_Timer and C_Timer.After then
    C_Timer.After(K.TAKE_SEC, DR.Safe("account take", function() if A.q == q and q.tok == tok then takeStep() end end))
  end
end
-- On the main, from a click only: take the gold and items of the account's own letters, queued because the client
-- runs one inbox call at a time (next on MAIL_INBOX_UPDATE / MAIL_SUCCESS, TAKE_SEC timer as fallback; a call that
-- changes nothing is tried once more, then skipped). Includes the AH's won/sold letters (#247).
function A.Take()
  if not A.atMailbox or A.q then return false end
  local list = A.Inbox(true)
  if #list == 0 then return false end
  for _, L in ipairs(list) do
    if L.ah then
      local AM = DR.AltMail
      if AM and AM.ReadAhInbox then
        local ok, err = pcall(AM.ReadAhInbox)
        if not ok then DR:Error("account ah read", err) end
      end
      break
    end
  end
  A.q = { fails = 0, tok = 0, skip = {} }
  if DR.RecUI then DR:RecUI("account", "take") end
  takeStep()
  return true
end
DR:On("MAIL_INBOX_UPDATE", DR.Safe("account take", function() if A.q then takeStep() end end))
DR:On("MAIL_SUCCESS", DR.Safe("account take", function() if A.q then takeStep() end end))

-- the mail errand of a stop: the line the main's mailbox stop carries, or nil. "Take 1g 20s and 2 bags from Helper".
-- #247: with the auction house's letters, "Take 2g 10s and Scarlet Gauntlets from the mailbox" (the won items by name).
function A.StopLine()
  local list, gold, items = A.Inbox(true)
  if #list == 0 then return nil end
  local from = list[1].from
  local won, order, own, anyAH = {}, {}, 0, false
  for _, L in ipairs(list) do
    if L.ah then anyAH = true end
    if L.ah == "won" and L.item and L.items > 0 then
      if not won[L.item] then won[L.item] = 0; order[#order + 1] = L.item end
      won[L.item] = won[L.item] + 1
    else
      own = own + L.items
    end
  end
  local p = {}
  if gold > 0 then p[#p + 1] = money(gold) end
  for i, name in ipairs(order) do
    if i > 2 then p[#p + 1] = format("%d more item%s", #order - 2, #order - 2 == 1 and "" or "s") break end
    p[#p + 1] = won[name] > 1 and format("%s x%d", name, won[name]) or name
  end
  if own > 0 then p[#p + 1] = format("%d item%s", own, own == 1 and "" or "s") end
  local what = #p > 1 and (table.concat(p, ", ", 1, #p - 1) .. " and " .. p[#p]) or (p[1] or "")
  if anyAH then return format("Take %s from the mailbox", what), list end
  return format("Take %s from %s", what, (from:gsub("%-.*$", ""))), list
end

-- the one-time offer: a helper, with its number
A.boot = tostring(time and time() or 0) .. ":" .. tostring(GetTime and GetTime() or 0)
local function offerKey() return "account:helper:" .. groupKey() end
A.OfferKey = offerKey

-- {minutes (the cost), saves (seconds over the next HORIZON_LEVELS), ratio, items, bags} or nil when it does not pay
function A.HelperNumber()
  local B = DR.Bank
  local okW, n = pcall(function() return B and B.WouldTake and B:WouldTake() end)
  n = okW and num(n) or 0
  local s = readSlots()
  local cap = num(_G.NUM_BAG_SLOTS) or 4
  local bagSlots = (myLevel() <= K.BAG_LEVEL and s and s.equipped < cap) and (cap - s.equipped) * K.BAG_SLOTS or 0
  local trips = (n + bagSlots) / K.TRIP_ITEMS
  local saves = trips * K.TRIP_SEC * K.HORIZON_LEVELS
  return { cost = K.MAKE_SEC, saves = saves, ratio = saves / K.MAKE_SEC, items = n, bagSlots = bagSlots }
end

-- The helper offer, once: with no helper on this world and faction and no bank alt set, unless turned off (the tip
-- row's X, DR:AdviceBlock, kept here for the whole account; "don't suggest a bank alt again" counts too), and only in
-- the first session it pays in. -> {text, key, number, gk} or nil
function A.Offer(force)
  local d = db()
  if not d then return nil end
  local gk, key = groupKey(), offerKey()
  local o = d.offer[gk]
  if type(o) ~= "table" then o = {}; d.offer[gk] = o end
  if not o.no and DR.AdviceBlocked and DR.AdviceBlocked(key) then o.no, o.t = true, now() end
  if o.no then return nil end
  local B = DR.Bank
  if B and B.Quiet and B:Quiet() then return nil end
  if #A.Helpers() > 0 then return nil end
  if B and B.Setting and B:Setting() then return nil end
  if not force then
    if DR.AdviceRefused and DR.AdviceRefused(key) then return nil end
    if o.boot and o.boot ~= A.boot then return nil end -- made once: not again in a later session
  end
  -- the number reads the bags (Bank:WouldTake decides every stack): once in OFFER_SEC, the tip row asks every refresh
  local at = GetTime and GetTime() or 0
  local c = A.numC
  local num_
  if c and not force and c.gk == gk and at - c.t < K.OFFER_SEC then num_ = c.v
  else
    num_ = A.HelperNumber()
    A.numC = { gk = gk, t = at, v = num_ }
  end
  if not force and num_.ratio < K.PAYBACK then return nil end
  local text = format("Make a helper: %s once (a new level-1 at the capital's mailbox), it spares ~%s of selling trips over "
    .. "the next %d levels (%.1fx) - click", mins(num_.cost), mins(num_.saves), K.HORIZON_LEVELS, num_.ratio)
  return { text = text, key = key, number = num_, gk = gk }
end
local function offerSeen(o) local d = db() if d and o and not d.offer[o.gk].boot then d.offer[o.gk].boot = A.boot; d.offer[o.gk].t = now() end end

-- the tip row, the click, the login list, /dr account
-- {text, color, key (a refusable offer's), kind} or nil: the main's mail errand at a mailbox, the helper's send at
-- a mailbox, then the offer. Called from UI tipText.
function A.Tip(Nav)
  local okAsk, errAsk = pcall(A.Ask)
  if not okAsk then DR:Error("account ask", errAsk) end
  if A.atMailbox then
    local line = A.StopLine()
    if line then return { text = line .. " - click", color = "80c0ff", kind = "take" } end
    local req = A.Mine()
    if req then return { text = format("Mail %s %s - click", tostring(req.from), parts(req.gold, req.bags)), color = "80c0ff", kind = "send" } end
  end
  local o = A.Offer()
  if o then
    offerSeen(o)
    return { text = o.text, color = "80c0ff", key = o.key, kind = "offer" }
  end
  return nil
end

function A.Click(Nav)
  local t = A.Tip(Nav)
  if not t then return end
  if t.kind == "take" then A.Take()
  elseif t.kind == "send" then A.Send()
  elseif t.kind == "offer" then
    say("Make a helper: create a character on this faction and world, walk it to the capital's mailbox and log out there. "
      .. "DingRush then lists on it what this character asked for, and sends nothing to anyone but your own characters.")
  end
end

-- the chat list when the helper logs in (once a session), the main's request after it
function A.Login()
  A.Record("all")
  if A.listed then return end
  A.listed = true
  local req, cannot = A.Mine()
  if req then
    for _, l in ipairs(req.lines) do say(l) end
  elseif cannot then
    say(cannot.text)
  end
  local cr = A.CraftMine and A.CraftMine() -- #484
  for _, l in ipairs(cr and cr.lines or {}) do say(l) end
  -- #248: what a main asked this character to buy for it
  local M = DR.Market
  if M and M.LoginLines then
    local ok, lines = pcall(M.LoginLines)
    for _, l in ipairs(ok and type(lines) == "table" and lines or {}) do say(l) end
  end
  pcall(A.Ask, nil, true)
end

DR:On("PLAYER_ENTERING_WORLD", function()
  if C_Timer and C_Timer.After then C_Timer.After(8, DR.Safe("account login", A.Login)) end
end)
DR:On("PLAYER_LOGOUT", DR.Safe("account", function() A.leaving = true; pcall(A.Record, "recipes"); A.leaving = false end))
-- new #115: the bank and the mailbox are read only while they are open; the worn gear at login and when it changes
DR:On("BANKFRAME_OPENED", DR.Safe("account", function() A.windows.bank = true; A.Record("bank") end))
-- the bank's gear is written at once at the moments the bank's counts are (no timer a closing window can cancel):
-- the window opens, a bank slot changes, a bag changes while it is open (a bank bag's change fires no slot event)
DR:On("PLAYERBANKSLOTS_CHANGED", DR.Safe("account", function() if A.windows.bank then A.Record("bank") end end))
DR:On("BANKFRAME_CLOSED", DR.Safe("account", function() A.windows.bank = false end))
DR:On("MAIL_SHOW", DR.Safe("account", function() A.windows.mail = true end))
DR:On("MAIL_CLOSED", DR.Safe("account", function() A.windows.mail = false end))
DR:On("PLAYER_LEVEL_UP", DR.Safe("account", function() A.Record("money") end))
do
  local pending = {}
  local function soon(what)
    if not (C_Timer and C_Timer.After) then return end
    local t0 = GetTime and GetTime() or 0
    -- (a timer that never came, a reload or a test's clock, must not block the record for good)
    if pending[what] and t0 - pending[what] < 3 * K.RECORD_SEC then return end
    pending[what] = t0
    C_Timer.After(K.RECORD_SEC, DR.Safe("account", function() pending[what] = false; A.Record(what) end))
  end
  A.Soon = soon
  DR:On("PLAYER_EQUIPMENT_CHANGED", DR.Safe("account", function()
    A.eqGen = (A.eqGen or 0) + 1
    soon("equipped")
  end))

  DR:On("PLAYER_MONEY", DR.Safe("account", function() soon("money") end))
  DR:On("BAG_UPDATE_DELAYED", DR.Safe("account", function()
    soon("slots") -- (Chain.Record keeps the items)
    if A.windows.bank then A.Record("bank") end
  end))
  for _, ev in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE" }) do
    DR:On(ev, DR.Safe("account", function()
      if C_Timer and C_Timer.After then C_Timer.After(4, DR.Safe("account", function() A.Record("recipes") end)) end
    end))
  end
end

-- /dr account [send | take | helper]
DR.commands.account = function(rest)
  rest = tostring(rest or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if rest == "send" then
    if not A.Send() then say("Nothing to send here: open a mailbox on the helper with a request waiting.") end
    return
  elseif rest == "take" then
    if not A.Take() then say("Nothing to take: open a mailbox with a letter from one of your characters.") end
    return
  elseif rest == "helper" then
    local o = A.Offer(true)
    say(o and o.text:gsub(" %- click$", "") or "You have a helper here already.")
    return
  end
  A.Record("bags")
  local hs = A.Helpers()
  if #hs == 0 then say("No other character of this faction, world and ruleset has been seen yet.") end
  for _, h in ipairs(hs) do for _, l in ipairs(A.Lines(h)) do say(l) end end
  local ask = A.Ask(nil, true)
  for _, a in ipairs(ask and ask.asked or {}) do
    say(format("  asked of %s: %s (%s)", tostring(a.to), parts(a.gold, a.bags), tostring(a.state)))
  end
  local req = A.Mine()
  if req then for _, l in ipairs(req.lines) do say(l) end end
end
