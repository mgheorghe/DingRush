-- Waste, part 2/3: the drop popup (#73) and the log clean-up (#86).
local _, DR = ...
local Waste = DR.Waste
local floor, max, min = math.floor, math.max, math.min
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
-- the earlier parts' locals
local ROW_PITCH = Waste._.ROW_PITCH
local PAGE_SIZE, DOT, dbGet, questDB = Waste._.PAGE_SIZE, Waste._.DOT, Waste._.dbGet, Waste._.questDB
local baseXP, dungeonZone, listKey, fmtK = Waste._.baseXP, Waste._.dungeonZone, Waste._.listKey, Waste._.fmtK
local fmtMin, keepTable = Waste._.fmtMin, Waste._.keepTable
-- The drop popup (#73): a custom frame, five quests a page, a checkbox and a Drop button per quest; "Drop selected" abandons the page's checked
-- quests, "Skip page" moves on. Every abandon runs inside a button click (Nav:DropQuests): the hardware event it needs.
local REASON_SHORT = { chain = "no class/dungeon down the chain", class = "no class/prof", gear = "no gear", turnin = "not on route" }

-- One short line: the checks that passed as short words, exceptions in full.
function Waste.Reasons(e)
  if type(e) ~= "table" then return "not on your route" end
  if e.pvp then return format("PvP: needs %s queue, not on a PvE route", e.pvp == "a battleground" and "a battleground" or ("a " .. e.pvp)) end
  if e.offRoute then return "not on your route" end
  local by = {}
  for _, c in ipairs(e.checks or {}) do by[c.key] = c end
  local out = {}
  for _, k in ipairs({ "chain", "class", "gear" }) do
    local c = by[k]
    if c then
      local fine = c.ok == true and not c.text:find("^its follow%-up")
      out[#out + 1] = fine and REASON_SHORT[k] or c.text
    end
  end
  local d, w = by.dungeon, by.world
  if d and w and d.ok == true and w.ok == true then out[#out + 1] = "not dungeon/world"
  else
    for _, c in ipairs({ d or false, w or false }) do
      if c then out[#out + 1] = c.ok == true and (c.key == "dungeon" and "not dungeon" or "not world") or c.text end
    end
  end
  local t = by.turnin
  if t then out[#out + 1] = (t.ok == true and t.text == "turn-in not on your route") and REASON_SHORT.turnin or t.text end
  return table.concat(out, DOT)
end

-- The popup's items, one per quest of the offer (the whole list, no "and N more").
function Waste.PopupItems(offer)
  local items = {}
  if type(offer) ~= "table" then return items end
  local byQ = {}
  for _, e in ipairs(offer.entries or {}) do byQ[e.q] = e end
  local QL = C_QuestLog
  for k, q in ipairs(offer.ids or {}) do
    local e = (offer.wasteSet and offer.wasteSet[q]) or byQ[q]
    local zr = offer.zoneRows and offer.zoneRows[q]
    -- #63: complete when listed (a turn-in not worth the trip): the click-time re-check must not keep it for that
    local done = (QL and QL.IsComplete and QL.IsComplete(q)) and true or false
    if zr then
      -- #115: the stay or full-log offer: its own tick and why per row; an unticked row is the player's call (judge)
      items[#items + 1] = { q = q, name = zr.name, complete = done, tail = zr.tail or "", xpLine = zr.xpLine or "",
        reasons = zr.why, tick = zr.tick and true or false, judge = not zr.tick, zone = true }
    elseif e then
      items[#items + 1] = { q = q, name = e.name, complete = done,
        tail = e.level and (e.grey and format(" (%d, grey)", e.level) or format(" (%d)", e.level)) or "",
        xpLine = e.bid and Waste.PriceText(e) or format("~%d XP for %s" .. DOT .. "%s XP/h vs your %s", floor(e.xp + 0.5),
          fmtMin(e.sec), fmtK(e.rate * 3600), fmtK(e.lam * 3600)),
        reasons = Waste.Reasons(e), pvp = e.pvp, exempt = e.exempt,
        -- #95: only waste is pre-ticked (verified, nothing says keep); grey-only and unverified ones are the player's call
        tick = (e.waste and not e.unknown and not e.exempt) or (offer.offRoute and offer.offRoute[q] and not e.exempt) or false }
    else
      local nm = offer.names and offer.names[k]
      items[#items + 1] = { q = q, name = tostring(nm or ("quest " .. tostring(q))), complete = done, tail = "", xpLine = "",
        reasons = (type(offer.whys) == "table" and offer.whys[k]) or "not on your route", tick = true }
    end
  end
  return items
end

local pop = nil        -- the open popup's state: { items, pos, checked, dropped }
local pw = nil         -- widgets
local pending = nil    -- an offer waiting for the end of combat (no frames in combat)
Waste.popRows = {}

local function pageItems()
  local out = {}
  if not pop then return out end
  for k = pop.pos + 1, min(#pop.items, pop.pos + PAGE_SIZE) do out[#out + 1] = pop.items[k] end
  return out
end
Waste.PopupPage = pageItems
function Waste.PopupState() return pop end

local function pageHint()
  local x = pop and pop.page or 1
  local left = pop and max(0, #pop.items - pop.pos - PAGE_SIZE) or 0
  return format("page %d of %d", x, x + math.ceil(left / PAGE_SIZE))
end
Waste.PopupHint = function() return pop and pageHint() or nil end

local function render()
  if not (pop and pw) then return end
  local page = pageItems()
  for i = 1, PAGE_SIZE do
    local r, it = pw.rows[i], page[i]
    Waste.popRows[i] = it
    if it then
      r.name:SetText("|cffffffff" .. it.name .. "|r|cff909090" .. it.tail .. "|r")
      r.xp:SetText("|cffff9900" .. it.xpLine .. "|r")
      r.why:SetText(it.reasons)
      r.cb:SetChecked(pop.checked[it.q] and true or false)
      r.frame:Show()
    else
      r.frame:Hide()
    end
  end
  pw.hint:SetText(pageHint() .. ((pop.footer and pop.footer ~= "") and ("   " .. pop.footer) or ""))
  if pop.pos + PAGE_SIZE < #pop.items then pw.next:Show() else pw.next:Hide() end
  pw.frame:SetHeight(100 + max(1, #page) * ROW_PITCH)
end

local function finish()
  -- everything left in the list (skipped, unchecked, never shown) is quiet for a while
  local keep = {}
  local dropped = pop and pop.dropped or 0
  if pop then for _, it in ipairs(pop.items) do keep[#keep + 1] = it.q end end
  local proactive, pkind, pmark, pn = pop and pop.proactive, pop and pop.kind, pop and pop.mark, pop and pop.laterN
  pop = nil
  if proactive and dropped == 0 then
    -- #115: ESC or Close on an unprompted popup means "later": nothing is declined, and it comes once more in ten minutes
    if (pn or 0) < 1 then Waste.later = { t = GetTime() + 600, kind = pkind, mark = pmark, n = (pn or 0) + 1 } end
  elseif #keep > 0 then Waste:Decline(keep) end
  if dropped == 0 and DR.AdviceDone then DR:AdviceDone("drop", "dismissed") end
  if pw then pw.frame:Hide() end
end

local function advance(by)
  pop.pos = pop.pos + by
  pop.page = pop.page + 1
  if pop.pos >= #pop.items then return finish() end
  render()
end

-- #95: the log moves on while the popup is open. At the click, a quest that is now ready to turn in, or that a keep
-- rule now stands for (the list was made without it), stays. #63: one that was already complete when listed (its
-- turn-in is the waste) is dropped. Returns the ids still to drop.
function Waste.Recheck(Nav, ids, items)
  local out, kept = {}, {}
  local QL = C_QuestLog
  for _, q in ipairs(ids) do
    local why, it
    for _, x in ipairs(items or {}) do if x.q == q then it = x end end
    local idx = QL and QL.GetLogIndexForQuestID and QL.GetLogIndexForQuestID(q)
    if QL and QL.GetLogIndexForQuestID and not idx then
      why = nil -- already gone: Nav:DropQuests skips it
    elseif QL and QL.IsComplete and QL.IsComplete(q) and not (it and it.complete) then
      why = "ready to turn in"
    elseif Nav then
      local info = idx and QL.GetInfo and QL.GetInfo(idx) or nil
      local w = Waste:KeepWhy(Nav, q, info)
      if w and w ~= (it and it.exempt) then why = w end
    end
    if why then kept[#kept + 1] = { q = q, why = why } else out[#out + 1] = q end
  end
  return out, kept
end

local function dropIds(ids)
  if #ids == 0 then return end
  local all = ids
  local kept
  ids, kept = Waste.Recheck(DR.Nav, all, pop.items)
  for _, k in ipairs(kept) do
    local nm = (C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(k.q)) or ("quest " .. k.q)
    DR.Print(format("kept %s: %s", tostring(nm), k.why))
  end
  if #ids > 0 and DR.Nav then DR.Nav:DropQuests(ids) end
  pop.dropped = pop.dropped + #ids
  local gone = {}
  for _, q in ipairs(all) do gone[q] = true end
  local kept = {}
  for _, it in ipairs(pop.items) do if not gone[it.q] then kept[#kept + 1] = it end end
  pop.items = kept
end

function Waste.PopupToggle(q)
  if pop and q then pop.checked[q] = not pop.checked[q] end
  render()
end

-- "Drop selected": abandon this page's checked quests, then the next page.
function Waste.PopupDropSelected()
  if not pop then return end
  local page, ids, keep = pageItems(), {}, {}
  for _, it in ipairs(page) do
    if pop.checked[it.q] then ids[#ids + 1] = it.q elseif not it.judge then keep[#keep + 1] = it.q end
  end
  Waste:Keep(keep) -- #95: left unticked on a page you went through: kept, not asked again (#115: not a judgement row)
  dropIds(ids)
  advance(#page - #ids)
end

-- The row's own Drop button: that quest at once, the row goes.
function Waste.PopupDropOne(q)
  if not (pop and q) then return end
  dropIds({ q })
  if pop.pos >= #pop.items then return finish() end
  render()
end

function Waste.PopupSkip()
  if not pop then return end
  local keep = {}
  local n = 0
  for _, it in ipairs(pageItems()) do
    n = n + 1
    if not it.judge then keep[#keep + 1] = it.q end -- #115: a judgement row is not "kept" for 14 days by a skip
  end
  Waste:Keep(keep) -- #95
  advance(n)
end
function Waste.PopupNext() Waste.PopupSkip() end
function Waste.PopupClose() if pop then finish() end end

local function build()
  local f = CreateFrame("Frame", "DingRushDropFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  f:SetSize(470, 420)
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
  f:SetFrameStrata("DIALOG")
  f:EnableMouse(true)
  if f.SetBackdrop then
    f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
      tile = true, tileSize = 32, edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
  end
  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 20, -18)
  title:SetJustifyH("LEFT")
  title:SetText("DingRush: abandon these quests? Not worth the time now.")
  local w = { frame = f, rows = {}, title = title }
  for i = 1, PAGE_SIZE do
    local row = CreateFrame("Frame", nil, f)
    row:SetSize(430, ROW_PITCH - 4)
    row:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -44 - (i - 1) * ROW_PITCH)
    local cb = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 0, 0)
    cb:SetScript("OnClick", function() Waste.PopupToggle(Waste.popRows[i] and Waste.popRows[i].q) end)
    local name = row:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    name:SetPoint("TOPLEFT", 30, -2)
    name:SetWidth(330); name:SetJustifyH("LEFT")
    local xp = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    xp:SetPoint("TOPLEFT", 30, -22)
    xp:SetWidth(330); xp:SetJustifyH("LEFT"); xp:SetTextColor(1, 0.6, 0) -- the reason for the drop (#74)
    local why = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    why:SetPoint("TOPLEFT", 42, -40) -- indented 12 px under the XP line
    why:SetWidth(318); why:SetJustifyH("LEFT")
    local drop = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    drop:SetSize(56, 22)
    drop:SetPoint("TOPRIGHT", 0, -2)
    drop:SetText("Drop")
    drop:SetScript("OnClick", function() Waste.PopupDropOne(Waste.popRows[i] and Waste.popRows[i].q) end)
    w.rows[i] = { frame = row, cb = cb, name = name, xp = xp, why = why, drop = drop }
  end
  local function button(label, wd, x, fn)
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(wd, 24)
    b:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x, 16)
    b:SetText(label)
    b:SetScript("OnClick", fn)
    return b
  end
  w.dropSel = button("Drop selected", 110, 20, function() Waste.PopupDropSelected() end)
  w.skip = button("Skip page", 80, 136, function() Waste.PopupSkip() end)
  w.next = button("Next page", 80, 222, function() Waste.PopupNext() end)
  w.close = button("Close", 70, 380, function() Waste.PopupClose() end)
  w.hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  w.hint:SetPoint("BOTTOM", f, "BOTTOM", 30, 46)
  f:SetScript("OnHide", function() if pop then finish() end end)
  if _G.UISpecialFrames then table.insert(_G.UISpecialFrames, "DingRushDropFrame") end
  pw = w
end
Waste.popButtons = function() return pw end

local ev = CreateFrame and CreateFrame("Frame") or nil
local function open(offer)
  local items = Waste.PopupItems(offer)
  if #items == 0 then return false end
  if not pw then build() end
  pop = { items = items, pos = 0, page = 1, checked = {}, dropped = 0, footer = offer.footer,
    proactive = offer.proactive, kind = offer.kind, mark = offer.mark, laterN = offer.laterN }
  pw.title:SetText(offer.title or "DingRush: abandon these quests? Not worth the time now.")
  -- #115: an unprompted popup does nothing for a second: a click aimed at the game must not drop a quest
  if offer.proactive and C_Timer and C_Timer.After then
    local function setBtn(on)
      local list = { pw.dropSel, pw.skip, pw.next, pw.close }
      for _, r in ipairs(pw.rows) do list[#list + 1] = r.drop end
      for _, b in ipairs(list) do
        local fn = on and b.Enable or b.Disable
        if fn then fn(b) end
      end
    end
    setBtn(false)
    C_Timer.After(1, function() setBtn(true) end)
  end
  for _, it in ipairs(items) do pop.checked[it.q] = it.tick and true or false end -- #95: only waste is on by default
  pw.frame:Show()
  render()
  return true
end

-- Show the popup for an offer. Frames can't be made in combat: the first one waits for its end.
function Waste.PopupOpen(offer)
  if not CreateFrame then return false end
  if not pw and InCombatLockdown and InCombatLockdown() then
    pending = offer
    if ev and ev.RegisterEvent then
      ev:RegisterEvent("PLAYER_REGEN_ENABLED")
      ev:SetScript("OnEvent", DR.Safe("waste popup", function()
        ev:UnregisterEvent("PLAYER_REGEN_ENABLED")
        local o = pending; pending = nil
        if o then open(o) end
      end))
    end
    return true
  end
  return open(offer)
end

-- Quest log clean-up (#86): the title-bar button and /dr cleanup. Everything worth dropping now, asked for explicitly (no offer throttle, quiet timer or
-- decline): waste quests, quests the route doesn't use, grey quests not worth the time. Ordered by XP/h ascending.
local CLEAN_SEC = 10
local function offRouteSet(Nav)
  local set = {}
  local r = Nav and Nav.route
  if not (r and type(r.abandon) == "table" and C_QuestLog) then return set end
  local cur = Nav.Current and Nav:Current()
  for _, q in ipairs(r.abandon) do
    local inLog = C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(q)
    local busy = (Nav.progress and Nav.progress[q] and #Nav.progress[q] > 0) or (cur and cur.q == q)
    if inLog and not busy and not (C_QuestLog.IsComplete and C_QuestLog.IsComplete(q)) then set[q] = true end
  end
  return set
end

-- Returns offer (nil when nothing qualifies), have, cap.
-- #183: the badge asks every second: the list and log count are kept per Waste:List's counters until a keep or
-- Forget drops them, at most Craft.MEMO.SEC; fresh (a click, /dr cleanup) builds it anew.
function Waste:Cleanup(Nav, fresh)
  local now = GetTime()
  local key, M = listKey()
  if not fresh and Waste._.cleanCache.nav == Nav then
    if M and Waste._.cleanCache.k then
      if M.Hit(Waste._.cleanCache, key) then return Waste._.cleanCache.offer, Waste._.cleanCache.have, Waste._.cleanCache.cap end
    elseif now - Waste._.cleanCache.t < CLEAN_SEC then
      local have, cap = nil, nil
      if Nav and Nav.LogCount then have, cap = Nav.LogCount() end
      return Waste._.cleanCache.offer, have, cap
    end
  end
  local have, cap = nil, nil
  if Nav and Nav.LogCount then have, cap = Nav.LogCount() end
  local snap = M and M.Begin()
  local QL = C_QuestLog
  local rows = {}
  if Nav and Nav.route and QL and QL.GetInfo then
    local off = offRouteSet(Nav)
    local infos = DR.QuestLogInfos() -- #177: kept per quest log change
    for k = 1, infos.n do
      local info = infos[k]
      local q = info and tonumber(DR.Plain(info.questID))
      if q and q > 0 and not info.isHeader and not info.isHidden and not rows[q] and not self:Kept(q) then
        local ok, e = pcall(self.Eval, self, Nav, q, info)
        if not ok then DR:Error("waste eval", e); e = nil end
        -- #95: every keep rule applies (class, chain incl. downstream, gear, dungeon, world, nearly done)
        local keeps = off[q] and self:KeepWhy(Nav, q, info, e or false) ~= nil
        local isOff = off[q] and not keeps
        if isOff or (e and (e.waste or (e.grey and not e.exempt))) then
          if e and isOff and not e.waste then e.offRoute = true end
          rows[q] = { q = q, e = e, rate = e and e.rate or 0 }
        end
      end
    end
  end
  -- #95: "keep" for a quest that left the log is forgotten
  local kept = keepTable()
  if kept and QL and QL.GetLogIndexForQuestID then
    for q in pairs(kept) do if not QL.GetLogIndexForQuestID(q) then kept[q] = nil end end
  end
  local list = {}
  for _, row in pairs(rows) do list[#list + 1] = row end
  table.sort(list, function(a, b)
    if a.rate ~= b.rate then return a.rate < b.rate end
    return a.q < b.q
  end)
  local offer
  if #list > 0 then
    offer = { ids = {}, names = {}, blocks = {}, entries = {}, wasteSet = {}, have = have, cap = cap, extra = 0,
      cleanup = true, offRoute = {} }
    for _, row in ipairs(list) do
      local e = row.e
      offer.ids[#offer.ids + 1] = row.q
      if e then
        offer.names[#offer.names + 1] = Waste.Short(e)
        offer.blocks[#offer.blocks + 1] = Waste.Block(e)
        offer.entries[#offer.entries + 1] = e
        offer.wasteSet[row.q] = e
      else
        local name = (QL.GetTitleForQuestID and QL.GetTitleForQuestID(row.q)) or Nav.QuestName(row.q)
        offer.names[#offer.names + 1] = name
        offer.blocks[#offer.blocks + 1] = tostring(name) .. ": not on your route"
      end
      -- planner says abandon, and every keep rule has been looked at: pre-ticked in the popup
      if (e and e.offRoute) or not e then offer.offRoute[row.q] = true end
    end
  end
  Waste._.cleanCache = { t = now, nav = Nav, offer = offer, have = have, cap = cap }
  if M and key then M.Set(Waste._.cleanCache, key, false, "cleanup", snap) end
  return offer, have, cap
end

-- Count and whether the badge shows: 3+ candidates, or the log within 3 of its cap.
function Waste.CleanupBadge(Nav)
  local offer, have, cap = Waste:Cleanup(Nav)
  local n = offer and #offer.ids or 0
  local near = have and cap and have >= cap - 3
  return n, (n >= 3 or near) and true or false, have, cap
end

local cleanEv, cleanWait = nil, false
local function cleanOpen(Nav)
  local offer, have, cap = Waste:Cleanup(Nav, true)
  if not offer then
    DR.Print(format("Quest log is clean (%s/%s)", tostring(have or "?"), tostring(cap or "?")))
    return false
  end
  return Waste.PopupOpen(offer)
end

-- Click or /dr cleanup. In combat no frame is made: it opens when combat ends.
function Waste.CleanupOpen(Nav)
  Nav = Nav or DR.Nav
  if not (Nav and Nav.route) then DR.Print("no route loaded"); return false end
  if InCombatLockdown and InCombatLockdown() then
    if cleanWait then return true end
    cleanWait = true
    DR.Print("In combat: the clean-up list opens when it ends")
    if not cleanEv and CreateFrame then
      cleanEv = CreateFrame("Frame")
      cleanEv:SetScript("OnEvent", DR.Safe("waste cleanup", function()
        cleanEv:UnregisterEvent("PLAYER_REGEN_ENABLED")
        if cleanWait then cleanWait = false; cleanOpen(DR.Nav) end
      end))
    end
    if cleanEv then cleanEv:RegisterEvent("PLAYER_REGEN_ENABLED") end
    return true
  end
  return cleanOpen(Nav)
end
Waste.CleanupWaiting = function() return cleanWait end

-- Hover rows for the button.
function Waste.CleanupTip(tt, Nav)
  local n, _, have, cap = Waste.CleanupBadge(Nav or DR.Nav)
  if n == 0 then
    DR.Tip.Title(tt, format("Quest log is clean (%s/%s)", tostring(have or "?"), tostring(cap or "?")))
    return
  end
  DR.Tip.Title(tt, "Clean up quest log")
  DR.Tip.Row(tt, "Quest log", format("%s/%s", tostring(have or "?"), tostring(cap or "?")))
  DR.Tip.Row(tt, "Worth dropping", tostring(n))
end

DR.commands.cleanup = function(arg)
  if type(arg) == "string" and arg:lower():find("^%s*reset") then
    Waste:ClearKept()
    DR.Print("clean-up: the quests you chose to keep are offered again")
    return
  end
  Waste.CleanupOpen(DR.Nav)
end

Waste._.fmtMin = fmtMin
