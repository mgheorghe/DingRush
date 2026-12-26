-- The bank alt, part 3/3: the panel by the mailbox and auction house, bag pressure, /dr bank.
local _, DR = ...
local Live = DR.Live
local floor, max = math.floor, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- the earlier parts' locals
local inCombat, qdb, bagInfo, numSlots = Live._.inCombat, Live._.qdb, Live._.bagInfo, Live._.numSlots
local Bank = DR.Bank
local K, plainv, trim, money, itemCount, nameOf = Bank._.K, Bank._.plainv, Bank._.trim, Bank._.money, Bank._.itemCount, Bank._.nameOf
local openEntry, itemList = Bank._.openEntry, Bank._.itemList
do
  -- On the bank alt, the panel by the mailbox and AH: send {to, entries, text = "Send to Testchar: Copper Ore x20 (Mining 65)"} per main
  -- with entries due; ah {entry, price, text = "Linen Cloth x20 at 1s 20c each (TSM)"} what came to be sold; arrived {from, entries, text}
  -- what came in since the last visit.
  function Bank:Panel()
    local out = { send = {}, ah = {}, arrived = {}, buy = {} }
    local addrs = {}
    -- #1258: who mailed an entry, as its address ("Name-Tag" under another tag; one saved without a tag: the account's only such name)
    local function whoOf(e)
      if e.fromTag then return Bank.Addr(e.from, e.fromTag) end
      local a = addrs[e.from or false]
      if a == nil then a = Bank.Addr(Bank.Asker(e)) or false; addrs[e.from or false] = a end
      return a or e.from
    end
    local sendBy, arrBy, sendOrder, arrOrder, buyBy, buyOrder = {}, {}, {}, {}, {}, {}
    local C = DR.Craft
    local okS, src = pcall(function() return C and C.PriceSource and C.PriceSource() end)
    src = okS and type(src) == "string" and src or nil
    for _, e in ipairs(self:Ledger()) do
      if e.kind == "buy" and e.state == "asked" and Bank.IsMe(e.to, e.toTag) then
        -- #248: a main's buy errand: to buy (the "Buy for" block), or bought and in the bags (it goes with the send)
        local by, order = buyBy, buyOrder
        if itemCount(e.id) > 0 then e.dueWhy, by, order = "bought for you", sendBy, sendOrder end
        local who = whoOf(e) -- (#1257: the asker's mail address, "Name-Tag" under another tag)
        if not by[who] then by[who] = {}; order[#order + 1] = who end
        local t = by[who]
        t[#t + 1] = e
      elseif e.kind ~= "buy" and e.state ~= "back" and e.state ~= "listed" and Bank.IsMe(e.to, e.toTag) then
        local who = whoOf(e)
        local have = itemCount(e.id)
        if have > 0 then e.had = true end
        if e.kind == "ah" and e.had and have == 0 then e.state = "listed" end -- posted (or sold) since
        local n = tonumber(e.n) or 1
        local nm = e.name or nameOf(e.id)
        if e.state == "due" then
          if not sendBy[who] then sendBy[who] = {}; sendOrder[#sendOrder + 1] = who end
          local t = sendBy[who]
          t[#t + 1] = e
        end
        if e.kind == "ah" and e.state ~= "listed" then
          -- the owner's post: one copper under the lowest buyout, else the market price (#115)
          local AM = DR.AltMail
          local okP, each = pcall(function()
            local p = AM and AM.PostPrice and AM.PostPrice(e.id)
            if p then return p end
            return C and C.AHPrice and C.AHPrice(e.id)
          end)
          each = okP and tonumber(each) or nil
          out.ah[#out.ah + 1] = { entry = e, price = each,
            text = each and format("%s%s at %s each%s", nm, n > 1 and (" x" .. n) or "", money(each), src and (" (" .. src .. ")") or "")
              or format("%s%s: no AH price known", nm, n > 1 and (" x" .. n) or "") }
        end
        if not e.seen then
          if not arrBy[who] then arrBy[who] = {}; arrOrder[#arrOrder + 1] = who end
          local t = arrBy[who]
          t[#t + 1] = e
        end
      end
    end
    for _, who in ipairs(sendOrder) do
      local list = sendBy[who]
      local whys, seen = {}, {}
      for _, e in ipairs(list) do
        if e.dueWhy and not seen[e.dueWhy] then seen[e.dueWhy] = true; whys[#whys + 1] = e.dueWhy end
      end
      out.send[#out.send + 1] = { to = who, entries = list,
        text = format("Send to %s: %s%s", tostring(who), itemList(list, 4), #whys > 0 and (" (" .. table.concat(whys, ", ") .. ")") or "") }
    end
    for _, who in ipairs(arrOrder) do
      out.arrived[#out.arrived + 1] = { from = who, entries = arrBy[who],
        text = format("Arrived from %s: %s", tostring(who), itemList(arrBy[who], 5)) }
    end
    for _, who in ipairs(buyOrder) do
      local rows = {}
      for _, e in ipairs(buyBy[who]) do
        rows[#rows + 1] = format("%s%s", e.name or nameOf(e.id), e.max and (" (up to " .. money(e.max) .. ")") or "")
      end
      out.buy[#out.buy + 1] = { from = who, entries = buyBy[who], rows = rows, text = format("Buy for %s:", tostring(who)) }
    end
    return out
  end

  -- The panel's lines in order (the frame and the tests).
  function Bank:PanelLines()
    local p = self:Panel()
    local lines = {}
    for i, s in ipairs(p.send) do if i <= K.SEND_ROWS then lines[#lines + 1] = s.text end end
    if #p.ah > 0 then
      lines[#lines + 1] = "List on the AH:"
      for i, a in ipairs(p.ah) do if i <= K.AH_ROWS then lines[#lines + 1] = "  " .. a.text end end
    end
    for i, a in ipairs(p.arrived) do if i <= K.ARRIVED_ROWS then lines[#lines + 1] = a.text end end
    for _, b in ipairs(p.buy) do -- #248
      lines[#lines + 1] = b.text
      for i, r in ipairs(b.rows) do if i <= K.AH_ROWS then lines[#lines + 1] = "  " .. r end end
    end
    return lines, p
  end

  -- Arrived entries taken from the mailbox (in the bags when it closes) leave "Arrived from".
  function Bank:Seen()
    for _, e in ipairs(self:Ledger()) do
      if e.kind ~= "buy" and not e.seen and Bank.IsMe(e.to, e.toTag) and itemCount(e.id) > 0 then e.seen = true end
    end
  end

  -- The mail back to `who` (nil: the first main with items due) for Nav:MailStart: the bag slots of the due
  -- entries' items, up to their counts.
  function Bank:SendOffer(who)
    local p = self:Panel()
    local row
    for _, s in ipairs(p.send) do if not who or s.to == who then row = s break end end
    if not row then return nil end
    local want = {}
    for _, e in ipairs(row.entries) do want[e.id] = (want[e.id] or 0) + (tonumber(e.n) or 1) end
    local items = {}
    for bag = 0, 4 do
      for slot = 1, numSlots(bag) do
        local info = bagInfo(bag, slot)
        local w = info and want[info.itemID]
        if w and w > 0 and not info.isBound then
          items[#items + 1] = { bag = bag, slot = slot, id = info.itemID, name = nameOf(info.itemID, info.hyperlink),
            count = info.stackCount or 1 }
          want[info.itemID] = w - (info.stackCount or 1)
        end
      end
    end
    if #items == 0 then return nil end
    return { to = row.to, items = items, kind = "back", subject = "DingRush: back to you" }
  end

  -- The panel's "Post next" button at the auction house (the player's click: posting needs it). Posts the first
  -- AH entry found in the bags at its AH price. true when it posted.
  function Bank:PostNext()
    local p = self:Panel()
    for _, a in ipairs(p.ah) do
      local e, price = a.entry, a.price
      if price and price > 0 then
        for bag = 0, 4 do
          for slot = 1, numSlots(bag) do
            local info = bagInfo(bag, slot)
            if info and info.itemID == e.id and not info.isBound then
              local n = info.stackCount or 1
              local ok, err
              if C_AuctionHouse and C_AuctionHouse.PostCommodity and ItemLocation and ItemLocation.CreateFromBagAndSlot then
                local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
                local isItem = C_AuctionHouse.GetItemCommodityStatus and Enum and Enum.ItemCommodityStatus
                  and C_AuctionHouse.GetItemCommodityStatus(loc) == Enum.ItemCommodityStatus.Item
                local dur = DR.AltMail and DR.AltMail.K.DURATION or 2 -- the owner's duration (PLAY-CHECKLIST, #115)
                if isItem then ok, err = pcall(C_AuctionHouse.PostItem, loc, dur, n, nil, price * n)
                else ok, err = pcall(C_AuctionHouse.PostCommodity, loc, dur, n, price) end
              elseif PostAuction then
                local pickup = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem
                pickup(bag, slot)
                if ClickAuctionSellItemButton then ClickAuctionSellItemButton() end
                if ClearCursor then ClearCursor() end
                ok, err = pcall(PostAuction, floor(price * n * 0.9), price * n, DR.AltMail and DR.AltMail.K.DURATION or 2, n, 1)
              else
                DR.Print("no auction house to post at")
                return false
              end
              if ok then
                e.state, e.listT = "listed", time()
                DR.Print(format("Posted %s x%d at %s each", e.name or nameOf(e.id), n, money(price)))
                if DR.RecUI then DR:RecUI("ah-post", e.id) end
              else
                DR.Print("posting failed: " .. tostring(err))
              end
              return ok and true or false
            end
          end
        end
      end
    end
    DR.Print("nothing to post")
    return false
  end

  -- Bag space (the router's Nodes.Bags)
  -- {free, total, n (slots a letter to the bank alt frees), value (copper: holding them, not selling them), to}
  -- or nil without a bank alt (or on it).
  function Bank:Pressure()
    local to = self:Alt()
    if not to or to == Bank.Me() then return nil end
    local getFree = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
    local free, total = 0, 0
    for bag = 0, 4 do
      local nf, bt = 0, 0
      if getFree then nf, bt = getFree(bag) end
      if bt == nil or bt == 0 then
        free = free + (tonumber(plainv(nf)) or 0)
        total = total + numSlots(bag)
      end
    end
    local list = self:Candidates() or {} -- #177: nil while the first build runs in slices
    local value = 0
    for _, c in ipairs(list) do value = value + max(0, tonumber(c.value) or 0) end
    return { free = free, total = total, n = #list, value = value, to = to, items = list }
  end

  -- The bank alt's panel by the mailbox / auction house
  function Bank:Frame()
    if self.frame then return self.frame end
    local f = CreateFrame("Frame", "DingRushBankPanel", UIParent, "BackdropTemplate")
    f:SetSize(300, 60)
    f:SetFrameStrata("HIGH")
    if f.SetBackdrop then
      pcall(f.SetBackdrop, f, { bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 } })
      if f.SetBackdropColor then f:SetBackdropColor(0, 0, 0, 0.85) end
    end
    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -8)
    title:SetText("DingRush: bank alt")
    f.title = title
    f.rows = {}
    for i = 1, K.SEND_ROWS + 2 * K.AH_ROWS + K.ARRIVED_ROWS + 2 do -- (#248: the "Buy for" block too)
      local r = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      r:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -10 - 14 * i)
      r:SetWidth(280)
      r:SetJustifyH("LEFT")
      f.rows[i] = r
    end
    local send = CreateFrame("Button", "DingRushBankSend", f, "UIPanelButtonTemplate")
    send:SetSize(136, 20)
    send:SetScript("OnClick", DR.Safe("bank send", function() Bank:ClickSend() end))
    f.send = send
    local post = CreateFrame("Button", "DingRushBankPost", f, "UIPanelButtonTemplate")
    post:SetSize(136, 20)
    post:SetText("Post next")
    post:SetScript("OnClick", DR.Safe("bank post", function() Bank:PostNext(); Bank:Refresh() end))
    f.post = post
    f:Hide()
    self.frame = f
    return f
  end

  -- The send button's click: the first main's items into the send form, and the letter goes (the click).
  function Bank:ClickSend()
    local offer = self:SendOffer()
    if not offer then DR.Print("nothing to send back") return false end
    if DR.RecUI then DR:RecUI("bank-send", #offer.items) end
    if DR.Nav and DR.Nav.MailStart then DR.Nav:MailStart(offer) end
    self:Refresh()
    return true
  end

  function Bank:Refresh()
    local f = self.frame
    if not (f and self.where) then return end
    local lines, p = self:PanelLines()
    local n = 0
    for i, r in ipairs(f.rows) do
      local t = lines[i]
      r:SetText(t or "")
      if t then n = i end
    end
    if n == 0 then f.rows[1]:SetText("Nothing to send, list or collect.") n = 1 end
    local y = -14 - 14 * (n + 1)
    local hasSend = #p.send > 0 and self.where == "mail"
    f.send:SetShown(hasSend)
    if hasSend then
      f.send:SetText("Mail to " .. tostring(p.send[1].to))
      f.send:ClearAllPoints()
      f.send:SetPoint("TOPLEFT", f, "TOPLEFT", 10, y)
    end
    local hasPost = #p.ah > 0 and self.where == "ah"
    f.post:SetShown(hasPost)
    if hasPost then
      f.post:ClearAllPoints()
      f.post:SetPoint("TOPLEFT", f, "TOPLEFT", 154, y)
    end
    f:SetHeight(-y + ((hasSend or hasPost) and 28 or 6))
  end

  -- where: "mail" | "ah" | nil (closed). Only on the bank alt.
  function Bank:Show(where)
    if where and not self:IsBankAlt() then return end
    if not where then
      if self.where == "mail" then self:Seen() end
      self.where = nil
      if self.frame then self.frame:Hide() end
      return
    end
    self.where = where
    local f = self:Frame()
    local anchor = where == "mail" and _G.MailFrame or _G.AuctionHouseFrame or _G.AuctionFrame
    f:ClearAllPoints()
    if anchor then f:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 4, 0) else f:SetPoint("CENTER", UIParent, "CENTER", 300, 0) end
    self:Refresh()
    f:Show()
  end

  DR:On("MAIL_SHOW", function() C_Timer.After(0.6, DR.Safe("bank panel", function() Bank:Show("mail") end)) end)
  DR:On("MAIL_CLOSED", function() Bank:Show(nil) end)
  DR:On("MAIL_INBOX_UPDATE", function() if Bank.where then Bank:Refresh() end end)
  DR:On("AUCTION_HOUSE_SHOW", function() Bank:Show("ah") end)
  DR:On("AUCTION_HOUSE_CLOSED", function() Bank:Show(nil) end)
  -- #177: the list again, the stacks' decisions kept (Bank:Candidates)
  DR:On("BAG_UPDATE_DELAYED", function() if Bank.cand then Bank.cand.stale = true end; if Bank.where then Bank:Refresh() end end)
  -- #247: the routed items used up here close, once a bag change settles
  local usedT -- (a timer that never came must not block it for good)
  DR:On("BAG_UPDATE_DELAYED", function()
    local t = GetTime and GetTime() or 0
    if (usedT and t - usedT < 6) or not (C_Timer and C_Timer.After) then return end
    usedT = t
    C_Timer.After(2, DR.Safe("bank used", function() usedT = nil; Bank:CloseUsed() end))
  end)

  -- /dr bank: the bank alt, what it holds for you, what is due; /dr bank <name> | me | clear sets it.
  DR.commands.bank = function(rest)
    rest = trim(rest)
    local w = rest:lower()
    if w ~= "" and w ~= "show" then
      local n = Bank:SetAlt(w == "me" and Bank.Full(Bank.Me(), Bank.Tag()) or rest)
      DR.Print(n and format("bank alt for %s: %s", Bank.Key(), n) or format("bank alt for %s cleared", Bank.Key()))
      return
    end
    local alt, src, ent = Bank:Alt()
    local srcText = { setting = "settings", profile = "route profile", roster = "your characters" }
    DR.Print(alt and format("bank alt: %s (%s)%s", alt, srcText[src] or tostring(src), ent and (" - " .. Bank.AltLine(ent)) or "")
      or "no bank alt: park a level-1 alt at a city mailbox and auction house, then /dr bank <name>")
    for _, e in ipairs(Bank:Alts()) do
      DR.Print(format("  %s%s: %s (%s)", e.to == alt and "> " or "", Bank.AltLine(e), e.auto and "picks itself" or "by hand only", e.why))
    end
    local held = {}
    for _, e in ipairs(Bank:Ledger()) do
      if e.kind ~= "buy" and openEntry(e) and Bank.IsMe(e.from, e.fromTag) then held[#held + 1] = e end
    end
    if #held > 0 then DR.Print(format("held on %s: %s", tostring(Bank.Addr(held[1].to, held[1].toTag)), itemList(held, 10))) end
    local dt, why = Bank:DueText()
    if dt then DR.Print(dt .. ((why and why ~= "") and (" (" .. why .. ")") or "")) end
    if Bank:IsBankAlt() then for _, l in ipairs((Bank:PanelLines())) do DR.Print(l) end end
  end
end
