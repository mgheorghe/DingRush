-- Live, part 9/13 (1/3): mailbox candidates, recipes, the bag advice entry point (ItemAdvice).
local _, DR = ...
local Live = DR.Live
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- the earlier parts' locals
local PROF_LINE, PROF_TRAINER, COLOR, saved = Live._.PROF_LINE, Live._.PROF_TRAINER, Live._.COLOR, Live._.saved
local npcIDFromGUID, mapName, inCombat, qdb = Live._.npcIDFromGUID, Live._.mapName, Live._.inCombat, Live._.qdb
local areaUi, bagInfo, numSlots, itemInstant = Live._.areaUi, Live._.bagInfo, Live._.numSlots, Live._.itemInstant
local itemFull, EQUIP_SLOTS, SELL, isRed = Live._.itemFull, Live._.EQUIP_SLOTS, Live._.SELL, Live._.isRed
-- Mailbox: what to send to the alt (route.mail = {to, send = {categories}, keep = {...}})
local ENCHANT_MATS = {}
for _, id in ipairs({ 10940, 11083, 11137, 11176, 16204, 10938, 10939, 10998, 11082, 11134, 11135, 11174, 11175,
  16202, 16203, 10978, 11084, 11138, 11139, 11177, 11178, 14343, 14344, 20725 }) do ENCHANT_MATS[id] = true end

-- Categories an item belongs to: cloth, enchanting, ore, stone, bars, metal, disenchant_greens.
function Live:ItemCategories(info, bag, slot)
  local cats = {}
  local classID, sub = itemInstant(info.itemID)
  local name, quality = itemFull(info.hyperlink or info.itemID)
  quality = info.quality or quality
  if classID == 7 and sub == 5 then cats.cloth = true end
  if ENCHANT_MATS[info.itemID] or (classID == 7 and sub == 12) then cats.enchanting = true end
  if classID == 7 and sub == 7 then
    cats.metal = true
    local n = name or ""
    if n:find(" Ore$") then cats.ore = true
    elseif n:find(" Stone$") then cats.stone = true
    elseif n:find(" Bar$") then cats.bars = true end
  end
  if quality == 2 and (classID == 2 or classID == 4) and not info.isBound and not self:KeepGear(bag, slot) then
    cats.disenchant_greens = true
  end
  return cats, classID, name
end

-- a class reagent of yours (Soul Shard) is always kept: never mailed, sold or marked (#169)
local function classReagent(id) local S = DR.Supply return S and S.ClassReagent and S.ClassReagent(id) or false end
-- The bank alt's list is kept a while: an entry whose slot now holds another or a bound item is not sent (the bags moved, #169).
local function stillThere(c)
  local info = bagInfo(c.bag, c.slot)
  return info and info.itemID == c.itemID and not info.isBound and not classReagent(c.itemID)
end

-- {bag, slot, itemID, link, count, reason} for every bag item route.mail sends; and the recipient.
-- The bank alt (DR.Bank: the settings' name, else mail.to) gets them, plus what Bank:Decide holds or sends to the AH (#172).
function Live:MailCandidatesBase()
  local mail = self.route and self.route.mail
  local out = {}
  local B = DR.Bank
  local to = B and B.Alt and B:Alt() or (type(mail) == "table" and mail.to) or nil
  if type(mail) ~= "table" or type(mail.send) ~= "table" then
    if B and B.Candidates and to then
      local okB, list = pcall(B.Candidates, B)
      if okB and type(list) == "table" then for _, c in ipairs(list) do if stillThere(c) then out[#out + 1] = c end end
      elseif not okB then DR:Error("live bank", list) end
    end
    return out, (#out > 0 or (B and B.Setting and B:Setting())) and to or nil
  end
  local keepCat, keepID, keepName = {}, {}, {}
  for _, k in ipairs(mail.keep or {}) do
    if type(k) == "number" then keepID[k] = true
    elseif type(k) == "string" then keepCat[k] = true; keepName[k:lower()] = true end
  end
  local unread = self:GearStale() -- (#1012: no scan here: gear the job has not read yet is no letter until it lands)
  local rodSent
  for _, it in ipairs(DR.Bags(4)) do -- #1021: the shared bags snapshot (the game makes a table per slot read)
    local bag, slot, info = it.bag, it.slot, it.info
    do
      if info.itemID and not info.isBound and not keepID[info.itemID] and not classReagent(info.itemID)
        and not self:KeepTool(info.itemID) and not self:KeepGear(bag, slot)
        and not (unread and self:GearUnread(bag, slot, info)) then
        local cats, classID, name = self:ItemCategories(info, bag, slot)
        if classID ~= 12 and not (name and keepName[name:lower()]) then
          local kept = false
          for c in pairs(cats) do if keepCat[c] then kept = true end end
          if not kept then
            for _, c in ipairs(mail.send) do
              if cats[c] then
                -- #100: the alt needs one rod per tier, not all you make (the rest sell)
                local cap = DR.Craft and DR.Craft.ALT_NEED and DR.Craft.ALT_NEED[info.itemID]
                  and DR.Craft.AltNeed(info.itemID)
                if cap then
                  rodSent = rodSent or {}
                  local got = rodSent[info.itemID] or 0
                  if got >= cap then break end
                  rodSent[info.itemID] = got + (info.stackCount or 1)
                end
                out[#out + 1] = { bag = bag, slot = slot, itemID = info.itemID, link = info.hyperlink,
                  count = info.stackCount or 1, reason = c, kind = "mats", why = c }
                break
              end
            end
          end
        end
      end
    end
  end
  -- #172: what the bank alt holds for later or sells, past the profile's categories
  if B and B.Candidates and to then
    local okB, list = pcall(B.Candidates, B)
    if okB and type(list) == "table" then
      local taken = {}
      for _, c in ipairs(out) do taken[c.bag .. ":" .. c.slot] = true end
      for _, c in ipairs(list) do if not taken[c.bag .. ":" .. c.slot] and stillThere(c) then out[#out + 1] = c end end
    elseif not okB then DR:Error("live bank", list) end
  end
  return out, to
end

-- the profile's and the bank alt's candidates, plus what DR.AltMail routes to the other alts (new #115: each with its `to`)
function Live:MailCandidates()
  local out, to = self:MailCandidatesBase()
  local routed = self:RouteScan()
  if #routed > 0 then
    local taken = {}
    for _, c in ipairs(out) do taken[c.bag .. ":" .. c.slot] = true end
    for _, c in ipairs(routed) do
      if not taken[c.bag .. ":" .. c.slot] then out[#out + 1] = c end
    end
    to = to or routed[1].to
  end
  -- #115: what the route's AH stop sells in person is no letter (DR.Market: one owner per item)
  local M = DR.Market
  if M and M.InPerson and M.InPerson() then
    local keep = {}
    for _, c in ipairs(out) do if not M.SellsHere(c.bag, c.slot, c.itemID) then keep[#keep + 1] = c end end
    out = keep
  end
  return out, to
end

function Live:TickMail(out)
  if not self.mailOpen then return end
  local list, to = self:MailCandidates()
  if #list == 0 or not to then return end
  local B = DR.Bank
  local ph = B and B.MailPhrase and B.MailPhrase(list, to)
  if not ph then return end
  out[#out + 1] = { text = ph[1], short = { ph[2], ph[3] }, c = COLOR.gate, prio = 63 }
end

DR:On("MAIL_SHOW", function() Live.mailOpen = true end)
DR:On("MAIL_CLOSED", function() Live.mailOpen = false end)
local function bagsChanged() Live.foodT, Live.upkeepT, Live.gearBags, Live.routeT = nil, nil, true, nil end -- (#844: Live:GearStale)
DR:On("BAG_UPDATE_DELAYED", bagsChanged)
DR:On("MERCHANT_CLOSED", bagsChanged)
-- #103: any merchant window (auto-sell addons too) finishes the sell / supply errand
DR:On("MERCHANT_SHOW", function() Live.merchantT = GetTime() end)
DR:On("MERCHANT_CLOSED", function() Live.merchantT = GetTime() end)
DR:On("UPDATE_INVENTORY_DURABILITY", function() Live.upkeepT = nil end)
DR:On("PLAYER_EQUIPMENT_CHANGED", function() Live.gearDirty = true end)

-- Recipes (Cooking, First Aid, any profession window you open) and what bag items are for
local DIFF_COLOR = { [0] = "orange", [1] = "yellow", [2] = "green", [3] = "gray" } -- Enum.TradeskillRelativeDifficulty
local DIFF_NAME = { optimal = "orange", medium = "yellow", easy = "green", trivial = "gray", difficult = "red" }
local COLOR_RANK = { orange = 1, yellow = 2, green = 3, gray = 4, red = 5 }
local K = {
  SECONDARY_TRAIN_QUIET = 7200,  -- s: after visiting a trainer, don't suggest a low-skill visit again for 2 h
  HOLD_SEC = 60,
  CHAIN_DEPTH = 4,
}
Live.BagsK = K

-- Which profession's window is open: canonical name, rank.
local function openProfession()
  local T = C_TradeSkillUI
  if T and T.GetBaseProfessionInfo then
    local ok, info = pcall(T.GetBaseProfessionInfo)
    if ok and type(info) == "table" and (info.professionID or info.professionName) then
      return PROF_LINE[info.professionID] or info.professionName, info.skillLevel
    end
  end
  if T and T.GetTradeSkillLine then
    local ok, id, name, rank = pcall(T.GetTradeSkillLine)
    if ok and (id or name) then
      if type(id) == "number" then return PROF_LINE[id] or name, rank end
      return id, name -- Classic shape: name, rank
    end
  end
  if GetTradeSkillLine then
    local name, rank = GetTradeSkillLine()
    if name and name ~= "UNKNOWN" then return name, rank end
  end
  return nil
end

local EMPTY = {}
-- two books with the same recipe names, reagents and products (the colors may differ)
local function sameRecipes(a, b)
  if type(a) ~= "table" then return false end
  for name, r in pairs(b) do
    local o = a[name]
    if type(o) ~= "table" or o.product ~= r.product then return false end
    for id, c in pairs(r.reagents) do if o.reagents == nil or o.reagents[id] ~= c then return false end end
    for id in pairs(o.reagents or {}) do if r.reagents[id] == nil then return false end end
  end
  for name in pairs(a) do if b[name] == nil then return false end end
  return true
end

-- one recipe of Live's book from a DR.TradeList row
local function bookRec(row)
  local reagents = {}
  if row.slots then
    for k = 1, row.ns do
      local item = row.si[k]
      if item then reagents[item] = row.sq[k] or 1 end
    end
  end
  return { id = row.id, color = DIFF_COLOR[row.rd] or DIFF_NAME[row.df] or "unknown", reagents = reagents,
    product = row.sch and tonumber(DR.Plain(row.out)) or nil }
end

-- #1022: the last book read from DR.TradeList: a list update that moved nothing keeps it; moved rows get new tables
local listed = { book = nil, gen = nil, ver = {} }
Live._.listed = listed

function Live:RecordRecipes()
  local prof, rank = openProfession()
  local lg = saved()
  if not (prof and lg) then return end
  local book = {}
  local n = 0
  local T = C_TradeSkillUI
  if T and T.GetAllRecipeIDs and T.GetRecipeInfo then
    local L = DR.TradeList.Read()
    if not L then return end
    local cur = type(lg.recipes) == "table" and lg.recipes[prof] or nil
    if listed.book ~= nil and listed.book == cur and listed.gen == L.gen then
      lg.recipesRank = lg.recipesRank or {}
      lg.recipesRank[prof] = rank
      return
    end
    local keep, ver = listed.book == cur and cur or nil, listed.ver
    for i = 1, L.n do
      local rid = L.ids[i]
      local row = L.rows[rid]
      if row.info and row.name and row.learned then
        local old = keep and keep[row.name]
        book[row.name] = (old and old.id == rid and ver[rid] == row.ver) and old or bookRec(row)
        ver[rid] = row.ver
        n = n + 1
      end
    end
    if n > 0 then listed.book, listed.gen = book, L.gen end
  elseif GetNumTradeSkills and GetTradeSkillInfo then
    for i = 1, GetNumTradeSkills() or 0 do
      local name, kind = GetTradeSkillInfo(i)
      if name and kind and kind ~= "header" and kind ~= "subheader" then
        local reagents = {}
        for r = 1, (GetTradeSkillNumReagents and GetTradeSkillNumReagents(i) or 0) do
          local link = GetTradeSkillReagentItemLink and GetTradeSkillReagentItemLink(i, r)
          local id = link and tonumber(link:match("item:(%d+)"))
          local _, _, count = GetTradeSkillReagentInfo(i, r)
          if id then reagents[id] = count or 1 end
        end
        local plink = GetTradeSkillItemLink and GetTradeSkillItemLink(i)
        book[name] = { color = DIFF_NAME[kind] or "unknown", reagents = reagents,
          product = type(plink) == "string" and tonumber(plink:match("item:(%d+)")) or nil }
        n = n + 1
      end
    end
  end
  if n == 0 then return end
  lg.recipes = lg.recipes or {}
  local old = lg.recipes[prof]
  lg.recipes[prof] = book
  lg.recipesRank = lg.recipesRank or {}
  lg.recipesRank[prof] = rank
  -- #1021: the window re-lists on every cast; the same recipes (reagents, products) keep the indexes, colors patched in.
  -- recipeVer moves only when a recipe or a color did (the bag census keys on it, not on Gen.skills)
  if sameRecipes(old, book) then
    local moved = false
    for name, r in pairs(book) do if old[name].color ~= r.color then moved = true end end
    if moved then
      for _, rows in pairs(self.reagentIndex or EMPTY) do
        for _, row in ipairs(rows) do if row.prof == prof then row.color = book[row.recipe].color end end
      end
      self.chainFor, self.recipeVer = nil, (self.recipeVer or 0) + 1 -- (ChainKeep reads the colors)
    end
  else
    self.reagentIndex, self.productIndex, self.recipeVer = nil, nil, (self.recipeVer or 0) + 1
  end
end

function Live:ScheduleRecipes()
  if self.recipeTimer then return end
  self.recipeTimer = true
  C_Timer.After(0.5, DR.Safe("live recipes", function()
    Live.recipeTimer = nil
    if inCombat() then return end
    Live:RecordRecipes()
  end))
end

-- itemID -> list of {prof, recipe, color, count}
function Live:ReagentIndex()
  if self.reagentIndex then return self.reagentIndex end
  local idx = {}
  local lg = saved()
  for prof, book in pairs(lg and lg.recipes or {}) do
    for name, r in pairs(book) do
      for id, count in pairs(r.reagents or {}) do
        local l = idx[id] or {}
        idx[id] = l
        l[#l + 1] = { prof = prof, recipe = name, color = r.color, count = count }
      end
    end
  end
  self.reagentIndex = idx
  return idx
end

-- bag:slot -> mail reason, cached for 2 s (ItemAdvice is called for every slot)
function Live:MailSet()
  local now = GetTime()
  if self.mailSet and now - self.mailSetT < 2 and self.mailSetG == self.gearLanded then return self.mailSet, self.mailSetTo, self.mailSetKind or {}, self.mailSetTos or {} end
  local set, kinds, tos = {}, {}, {}
  -- MailCandidatesBase, not MailCandidates: its routed part asks every slot's advice, which asks this set
  local list, to = self:MailCandidatesBase()
  for _, c in ipairs(list) do
    -- #115: a route of DR.AltMail (RouteScan) is marked by its own check in ItemAdviceNow, after the keep rules
    if c.kind ~= "route" and not (c.kind == "ah" and c.rkind) then
      local key = c.bag .. ":" .. c.slot
      -- #172: the bank alt's reason ("held for later (an upgrade at level 14)", "to sell on the AH (~1s 20c)")
      set[key] = (c.kind == "hold" and c.why and format("held for later (%s)", c.why))
        or (c.kind == "ah" and c.why)
        or (DR.AltMail and DR.AltMail.CategoryWhy and DR.AltMail.CategoryWhy(c.reason, c.to or to)) or c.reason
      kinds[key], tos[key] = c.kind, c.to
    end
  end
  self.mailSet, self.mailSetT, self.mailSetTo, self.mailSetKind, self.mailSetTos = set, now, to, kinds, tos
  self.mailSetG = self.gearLanded -- (#1012: a scan that lands makes the set again)
  return set, to, kinds, tos
end

-- #115: bag items DR.AltMail routes to an alt, found by the same advice the bag marks use (a mail advice with
-- .routed). {bag, slot, itemID, link, count, reason, why, kind = "route" | "ah", rkind, to}; cached 2 s (and until the
-- routes change).
function Live:RouteScan()
  local c = self.routeCache
  local now = GetTime()
  if c and self.routeT and now - self.routeT < 2 then return c end
  if self.routeScanning then return {} end
  self.routeScanning = true
  local list = {}
  local ok, err = pcall(function()
    for bag = 0, 4 do
      for slot = 1, numSlots(bag) do
        local info = bagInfo(bag, slot)
        if info and not info.isBound then
          local a = self:ItemAdviceNow(bag, slot)
          if type(a) == "table" and a.kind == "mail" and a.routed then
            list[#list + 1] = { bag = bag, slot = slot, itemID = info.itemID, link = info.hyperlink, count = info.stackCount or 1,
              reason = a.why, why = a.why, kind = a.post and "ah" or "route", rkind = a.rkind, to = a.to }
          end
        end
      end
    end
  end)
  self.routeScanning = false
  if not ok then DR:Error("live route scan", err) end
  self.routeCache, self.routeT = list, now
  return list
end

-- #115: the advice of an item DR.AltMail routes: {kind = "mail", to, why, text = "Mail to <alt>: <why>", routed = true}
function Live:RouteAdvice(info, classID, sub, net)
  local AM = DR.AltMail
  if not (AM and AM.RouteFor) then return nil end
  local name, q = itemFull(info.hyperlink or info.itemID)
  q = info.quality or q
  local ok, r = pcall(AM.RouteFor, { id = info.itemID, class = classID, sub = sub, quality = q, bound = info.isBound, name = name, net = net })
  if not ok then DR:Error("live route", r) return nil end
  if type(r) ~= "table" then return nil end
  return { kind = "mail", to = r.to, why = r.why, text = format("Mail to %s: %s", tostring(r.to), tostring(r.why)),
    routed = true, rkind = r.kind, post = r.post }
end

-- nil, or {kind = "keep" | "vendor", why, text = full tooltip line (optional)} for the item in bag, slot.
-- #54: a decision holds HOLD_SEC per item (Live:HoldAdvice) so a mark doesn't flip on every refresh.
function Live:ItemAdvice(bag, slot)
  local a = self:ItemAdviceNow(bag, slot)
  if a and a.special then return a end -- #1445: no hold, no merchant decline, no role icon
  local info = bagInfo(bag, slot)
  -- #115: two copies of one item hold their own advice (keep one, vendor the other); gear is held by its slot.
  -- Held by the item, not the advice: a mark that goes to or from "no advice" keeps its hold.
  local hold = info and info.itemID
  if hold then
    local cls = itemInstant(hold)
    if cls == 2 or cls == 4 then hold = hold .. ":" .. bag .. ":" .. slot end
    if info.isBound then hold = hold .. ":bound" end -- #765: a mail or AH mark held from before it bound ends at once
  end
  a = self:HoldAdvice(hold, a)
  a = self:DeclineAdvice(info and info.itemID, a) -- #40: what you kept at the merchant
  local GR = DR.GearReview
  if a and a.kind == "keep" and GR and GR.WithRoles then a = GR.WithRoles(self, bag, slot, info, a) end -- #386: the sets
  return a
end

-- The sale list remembers what you keep (DingRushLog.sellDecline[itemID] = {n, t, lv}, per character) (#40).
-- Declines 1-2: not offered until above level lv AND DECLINE_SEC after t (at the cap, the hour alone); decline 3: never again (keep).
-- A sale clears the record; /dr sell reset clears all.
SELL.DECLINE_SEC, SELL.DECLINE_NEVER, SELL.MAX_LEVEL = 3600, 3, 60
Live._.COLOR_RANK, Live._.bagsK, Live._.classReagent = COLOR_RANK, K, classReagent
