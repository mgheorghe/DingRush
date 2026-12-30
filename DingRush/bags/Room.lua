-- Live, part (#160): full bags in the field: what the step needs a slot for, what makes room and what it costs in
-- seconds (destroy, sell, mail to the alts), the bag tip's rounds, and the mail a character's bags can't hold.
local _, DR = ...
local Live = DR.Live
local floor, huge = math.floor, math.huge
local format, tonumber, tostring, type, select, ipairs = string.format, tonumber, tostring, type, select, ipairs
-- #153: the earlier parts' locals (Live._)
local COLOR, qdb, numSlots, itemInstant = Live._.COLOR, Live._.qdb, Live._.numSlots, Live._.itemInstant

local ROOM = {
  DESTROY_SEC = 5,  -- a destroy takes this long (pick it up, drop it, confirm)
  MAIL_EARLY = 10,  -- this many slots marked for an alt: the mailbox is a planned stop before the bags are short
  BAG_NOW_SHARE = 0.5, BAG_NOW_SEC = 180, BAG_REACH_YD = 1200, -- this share of the stop's mark left: a bag vendor
                                                                -- this close (detour, yd) takes NOW
  LAZY_SEC = 30,     -- bags not short: the census is read again at most this often (it asks every slot's advice)
  BAG_ROUND_SEC = 600, BAG_REST_SEC = 1800, BAG_ROUNDS = 3, -- the bag tip: shown a round, rests; off after the rounds
}
Live.ROOM = ROOM

local function count(id)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  return f and tonumber(f(id)) or 0
end

-- Why the current step needs a free slot: "accept" (the quest hands you an item you don't hold) or "loot" (a kill or
-- collect step); nil otherwise.
function Live:RoomNeed(s)
  if type(s) ~= "table" then return nil end
  if s.type == "COMPLETE" or s.type == "GRIND" then return "loot" end
  if s.type == "ACCEPT" and s.q then
    local src = tonumber(qdb("QuestDB", s.q, "sourceItemId"))
    if src and src > 0 and count(src) == 0 then return "accept" end
  end
  return nil
end

-- #1021: DR.Gen.learn, the skills counter but TRADE_SKILL_LIST_UPDATE (the window re-lists on every cast: Live.recipeVer
-- moves when its recipes do)
local LEARN = { "SKILL_LINES_CHANGED", "CHAT_MSG_SKILL", "NEW_RECIPE_LEARNED", "LEARNED_SPELL_IN_TAB", "SPELLS_CHANGED" }
do
  local G = DR.Gen
  local bump = G.Bump
  G.learn, G.LEARN = 0, LEARN
  function G.Bump(k) bump(k); if k == "skills" then G.learn = G.learn + 1 end end
  for _, ev in ipairs(LEARN) do DR:On(ev, function() G.learn = G.learn + 1 end) end
end

-- #1021: a slot's judgement {gen, link, n, locked, skip, kind, to, mr} (bag, slot), good while gen is judgedGen (the
-- tables are reused), and the item totals of the last census
local judged, totals, lastTotals, judgedGen, infos = {}, {}, {}, 0, {}
local function wipe(t) for k in pairs(t) do t[k] = nil end end
local SK = {} -- "bag:slot", the mail set's keys, made once
local function slotKey(bag, slot)
  local r = SK[bag] or {}
  SK[bag] = r
  r[slot] = r[slot] or (bag .. ":" .. slot)
  return r[slot]
end

-- what the marks read but the bags (#756): quests, gear, real skill changes and recipes (not the window's re-list), level,
-- the settings
local function setVer() return DR.Settings and DR.Settings.ver end
local function sameBase(c, G, L)
  return c.q == G.quest and c.e == G.equip and c.l == G.level and c.r == L.recipeVer and c.o == setVer()
end
-- the last built keep index (Craft:KeepIndex: a rank change builds it again; in the game in a job): read here, never built
local function keepIdx() local C = DR.Craft; local k = C and C.keepIdx return k and k.idx or false end
-- two keep-index entries alike for a mark: kept or not, and what a held keep reads (the profession, its grey); its text
-- (the source's distance) is no mark
local function sameEntry(a, b)
  if a == b then return true end
  if not (a and b) then return false end
  return a.prof == b.prof and a.greyAt == b.greyAt and a.rid == b.rid and a.learned == b.learned
end
-- the professions' names in a reused list; their generation moves when one came or went (the mail routes and First Aid
-- read them)
local profNames, namesGen = {}, 0
local function profsGen(L)
  local list, moved, n = type(L.profs) == "table" and L.profs or nil, false, 0
  if not list then return namesGen end
  for i, p in ipairs(list) do
    n = i
    if profNames[i] ~= p.name then profNames[i], moved = p.name, true end
  end
  for i = #profNames, n + 1, -1 do profNames[i], moved = nil, true end
  if moved then namesGen = namesGen + 1 end
  return namesGen
end

-- A slot's judgement is kept while its item, count and lock, its item's total in the bags, its mail-set reason and the
-- rest above did not move; gear (it is judged against the other pieces) and a held advice are judged again. A rank
-- change alone (#1021) reaches a slot only through its keep-index entry (or a recipe item, routed by your professions).
local function keptJudgement(e, info, cls, mail, sk, ki)
  return e and e.gen == judgedGen and e.link == info.hyperlink and e.n == info.stackCount and e.locked == (info.isLocked and true or false)
    and not e.held and cls ~= 2 and cls ~= 4 and totals[info.itemID] == lastTotals[info.itemID] and mail[sk] == e.mr
    and (ki == nil or (cls ~= 9 and sameEntry(e.kt, ki and ki[info.itemID] or false)))
end

-- The bags when they are short, kept per bag, quest, gear, skill and level change: {vendor = slots with a vendor mark (red X, greys
-- included, #756), mail = slots marked for an alt, to = that alt, cheap = {name, v} the cheapest grey or no-value item}.
-- lazy (the bags are not short): a census up to LAZY_SEC old will do.
function Live:RoomScan(now, lazy)
  local G = DR.Gen
  local c = self.roomScan
  local pn = profsGen(self)
  local base = c and sameBase(c, G, self) and c.pn == pn
  local rest = base and c.s == G.learn
  if c and ((rest and c.b == G.bag) or (lazy and now - c.t < ROOM.LAZY_SEC)) then return c end
  if not base then judgedGen = judgedGen + 1 end
  -- #1021: a rank change (or a keep index built since) compares each slot's keep entry; nil: not asked
  local ki
  if base and not rest then
    local C = DR.Craft
    if C and C.KeepIndex then pcall(C.KeepIndex, C) end
    ki = keepIdx()
  elseif base and c.k ~= keepIdx() then
    ki = keepIdx()
  end
  c = { t = now, vendor = 0, mail = 0, q = G.quest, e = G.equip, s = G.learn, l = G.level, r = self.recipeVer, b = G.bag,
    o = setVer(), pn = pn }
  totals, lastTotals = lastTotals, totals
  wipe(totals)
  for bag = 0, 4 do
    local row = infos[bag] or {}
    infos[bag] = row
    for slot = 1, numSlots(bag) do row[slot] = false end
  end
  -- #1021: the shared bags snapshot (DR.Bags, kept per bag change): the game makes a table per slot read
  for _, it in ipairs(DR.Bags(4)) do
    local info, row = it.info, infos[it.bag]
    local id = info.itemID
    if id and row then
      row[it.slot] = info
      totals[id] = (totals[id] or 0) + (info.stackCount or 1)
    end
  end
  local mail = base and self:MailSet() or SK -- (no judgement kept: each slot's own advice asks the set)
  local M = DR.Marks
  for bag = 0, 4 do
    local seen = infos[bag]
    for slot = 1, numSlots(bag) do
      local info = seen[slot] or nil
      seen[slot] = false
      local row = judged[bag] or {}
      judged[bag] = row
      local e = row[slot]
      local cls = info and itemInstant(info.itemID)
      local sk = slotKey(bag, slot)
      if info and not keptJudgement(e, info, cls, mail, sk, ki) then
        e = e or {}
        row[slot] = e
        e.gen, e.link, e.n, e.held = judgedGen, info.hyperlink, info.stackCount, nil
        e.locked = info.isLocked and true or false
        e.skip = info.isLocked or cls == 12 or (M and M.IsQuestSlot and M:IsQuestSlot(bag, slot, info)) or false
        e.kind, e.to, e.v, e.name = nil, nil, nil, nil
        if not e.skip then
          self.adviceHeld = nil
          local a = self:ItemAdvice(bag, slot)
          e.kind = type(a) == "table" and a.kind or nil
          e.to, e.held, e.mr = e.kind == "mail" and a.to or nil, self.adviceHeld, (self.mailSet or SK)[sk]
        end
        local k2 = keepIdx() -- (the entry its advice read)
        e.kt = k2 and k2[info.itemID] or false
      elseif not info and e then
        e.link = nil
      end
      if info and not e.skip then
        local kind = e.kind
        local grey = info.quality == 0
        if kind == "mail" then
          c.mail, c.to = c.mail + 1, c.to or e.to
        elseif kind == "vendor" then
          c.vendor = c.vendor + 1
        end
        -- only a grey goes: a no-value item may be a class reagent, the Hearthstone, a key
        if grey and kind ~= "keep" and kind ~= "mail" then
          if not e.v then -- (kept with the judgement: the link and count are in it)
            local price = tonumber((select(11, DR.ItemInfo(info.itemID or info.hyperlink)))) or 0
            local name = info.hyperlink and info.hyperlink:match("%[(.-)%]") or DR.ItemInfo(info.itemID)
            e.v, e.name = info.hasNoValue and 0 or price * (info.stackCount or 1), type(name) == "string" and name or "a grey item"
          end
          if not c.cheap or e.v < c.cheap.v then c.cheap = e end
        end
      end
    end
  end
  -- #169: Soul Shards past the setting go first (as Live:MakeRoomText)
  local extra, keep = self:ExtraShards()
  if extra > 0 then
    c.cheap = { v = 0, name = format("%d Soul Shard%s", extra, extra == 1 and "" or "s"),
      text = format("Make room: destroy %d Soul Shard%s (you keep %d)", extra, extra == 1 and "" or "s", keep) }
  end
  c.k = keepIdx()
  self.roomScan = c
  return c
end

-- The cheapest way to make room now, of the destroy and the bag groups (sell, mail) that have an NPC in reach:
-- "destroy", nil (with its seconds) or the group, seconds. The destroy costs DESTROY_SEC and the item's worth.
function Live:RoomPick(groups, scan, level)
  local best, bestSec
  if scan and scan.cheap then
    best, bestSec = "destroy", ROOM.DESTROY_SEC + DR.Plan.CopperSec(scan.cheap.v, level, "room") -- (#262)
  end
  for _, g in ipairs(groups) do
    if g.bagsy and not g.rests and g.best and g.bestSec and (not bestSec or g.bestSec < bestSec) then best, bestSec = g, g.bestSec end
  end
  return best, bestSec or huge
end

-- The town stop's group for the slots marked for an alt (a letter at the mailbox by the inn): once they are
-- MAIL_EARLY or the bags are short; nil otherwise.
function Live:RoomMailGroup(scan, urgent, early, slots)
  if not (scan.mail > 0 and scan.to and (scan.mail >= ROOM.MAIL_EARLY or self.bagShort)) then return nil end
  local n = scan.mail
  local what = format("Mail %d item%s to %s", n, n == 1 and "" or "s", tostring(scan.to))
  -- #370: the NOW card's what row names the mailbox (the title says what to mail), the why row the bags
  return { kind = "mail", what = what, detail = slots or "", urgent = urgent, rank = urgent and 2 or 4,
    bagsy = true, noFar = true, early = not urgent and early or nil, match = function(n2) return n2.inn end,
    whyNow = slots and ("bags: " .. slots) or format("%d bag slot%s marked for %s", n, n == 1 and "" or "s", tostring(scan.to)),
    actFor = function(n2) return format("Mailbox by %s", tostring(n2.name or "the inn")) end }
end

-- The line that says what to destroy (self.makeRoom); its money text back, nil with nothing cheap.
function Live:RoomTip(out, scan)
  local c = scan and scan.cheap
  if not c then return nil end
  local money = DR.Nav and DR.Nav.FmtMoney and DR.Nav.FmtMoney(c.v) or tostring(c.v)
  self.makeRoom = c.text or format("Make room: destroy %s (%s)", c.name, money)
  out[#out + 1] = { text = self.makeRoom, c = COLOR.urgent, prio = 66, kind = "makeroom" }
  return money
end

-- No slot left and the step needs one: the cheapest way to make room takes NOW whatever the objective hold. A destroy is
-- a waypoint where you stand (returned, its line in out; the player destroys it); a vendor or mailbox group joins nowG
-- (out of deferred). held (#1395): the destroy has NOW already and keeps it, whatever the vendor costs from here.
function Live:RoomNow(out, groups, nowG, deferred, scan, need, level, map, px, py, held)
  local pick = held and scan and scan.cheap and "destroy" or self:RoomPick(groups, scan, level)
  if pick == "destroy" then
    local ic = Live._.inCombat
    if ic and ic() then return nil end -- #223: a destroy never takes NOW mid-pull; it comes up when combat ends
    local c = scan.cheap
    local money = self:RoomTip(out, scan)
    local why = need == "accept" and "the quest hands you an item" or "the loot needs the slot"
    local wp = { map = map, x = px, y = py, prio = 58, kind = "town", room = true,
      title = self.makeRoom, key = "room:destroy",
      head = format("Make room: destroy %s", c.name),
      act = format("Destroy %s (%s): the bags are full and %s", c.name, money, why) }
    return wp
  end
  if not pick then return nil end
  for _, g in ipairs(nowG) do if g == pick then return nil end end
  for k = #deferred, 1, -1 do if deferred[k] == pick then table.remove(deferred, k) end end
  pick.npc, pick.d, pick.sec, pick.urgent, pick.rank = pick.best, pick.bestD, pick.bestSec, true, 0
  if pick.whatFor then pick.what = pick.whatFor(pick.best) end
  nowG[#nowG + 1] = pick
  return nil
end

-- The bag tip's rounds (DR.Supply's db): shown BAG_ROUND_SEC (or left on the counter) without a buy is a round,
-- then it rests BAG_REST_SEC; after BAG_ROUNDS it is off until the next level, and says so once.
local function bagDb()
  local S = DR.Supply
  local db = S and S.Db and S:Db()
  if type(db) ~= "table" then return nil end
  local empty = S.EmptyBagSlot and S:EmptyBagSlot() or 0
  local b = db.bagTip
  -- a new bag (the first empty bag slot moved) starts over
  if type(b) ~= "table" or b.empty ~= empty then b = { empty = empty, rounds = 0, shown = 0 }; db.bagTip = b end
  return b
end

local function level()
  return UnitLevel and tonumber(DR.Plain(UnitLevel("player"))) or 0
end

local function bagRound(b, now, why)
  b.rounds, b.shown, b.last = b.rounds + 1, 0, nil
  b.restUntil = now + ROOM.BAG_REST_SEC
  if b.rounds >= ROOM.BAG_ROUNDS then
    b.offLevel = level()
    DR.Print(format("Bag tip off until level %d: %s %d times without a buy. Buy a bag when you like.",
      b.offLevel + 1, why, b.rounds))
  end
end

-- true while the bag tip rests or is off
function Live.BagTipQuiet(now)
  local b = bagDb()
  if not b then return false end
  if b.offLevel then
    if level() <= b.offLevel then return true end
    b.offLevel, b.rounds = nil, 0
  end
  return b.restUntil ~= nil and now < b.restUntil
end

-- the bag errand was on screen (NOW or a tip) at now
function Live.BagTipShown(now)
  local b = bagDb()
  if not b then return end
  if b.last then b.shown = b.shown + math.min(Live.MEMO_SEC or 10, math.max(0, now - b.last)) end
  b.last = now
  if b.shown >= ROOM.BAG_ROUND_SEC then bagRound(b, now, "shown") end
end

-- a vendor with a bag was opened and closed without a buy
function Live.BagTipLeft(now)
  local b = bagDb()
  if b then bagRound(b, now, "left at the vendor") end
end

---------------------------------------------------------------------------
-- The mail your bags can't hold: at the mailbox, the account's letters carry more items than you have free slots
---------------------------------------------------------------------------
function Live:MailRoomCheck()
  local A = DR.Account
  if not (A and A.Inbox) then return nil end
  local _, _, items = A.Inbox()
  self.upkeepT = nil
  self:RefreshUpkeep(GetTime())
  local free = tonumber(self.freeSlots)
  self.mailRoom = nil
  if not free or (items or 0) <= free then return nil end
  local text = format("The mail holds %d item%s, your bags have %d free: make room before you take it all",
    items, items == 1 and "" or "s", free)
  self.mailRoom = text
  DR.Print(text)
  return text
end

function Live:TickMailRoom(out)
  if self.mailOpen and self.mailRoom then
    out[#out + 1] = { text = self.mailRoom, c = COLOR.urgent, prio = 64, kind = "mailroom" }
  end
end

DR:On("MAIL_SHOW", function()
  if C_Timer and C_Timer.After then
    C_Timer.After(0.5, DR.Safe("live mail room", function() Live:MailRoomCheck() end))
  end
end)
DR:On("MAIL_CLOSED", function() Live.mailRoom = nil end)
