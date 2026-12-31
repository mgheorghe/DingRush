-- Live, part 9/13 (2/3): the sale list's declines, held advice, recipe products and the raw bag advice.
local _, DR = ...
local Live = DR.Live
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- the earlier parts' locals
local PROF_LINE, PROF_TRAINER, COLOR, saved = Live._.PROF_LINE, Live._.PROF_TRAINER, Live._.COLOR, Live._.saved
local npcIDFromGUID, mapName, inCombat, qdb = Live._.npcIDFromGUID, Live._.mapName, Live._.inCombat, Live._.qdb
local areaUi, bagInfo, numSlots, itemInstant = Live._.areaUi, Live._.bagInfo, Live._.numSlots, Live._.itemInstant
local itemFull, EQUIP_SLOTS, SELL, isRed = Live._.itemFull, Live._.EQUIP_SLOTS, Live._.SELL, Live._.isRed
local classReagent, COLOR_RANK, K = Live._.classReagent, Live._.COLOR_RANK, Live._.bagsK

function Live.SellDeclines(create)
  local L = _G.DingRushLog
  if type(L) ~= "table" then return nil end
  if create and type(L.sellDecline) ~= "table" then L.sellDecline = {} end
  return type(L.sellDecline) == "table" and L.sellDecline or nil
end

function Live.SellCapLevel()
  local ok, m = pcall(function() return GetMaxPlayerLevel and GetMaxPlayerLevel() end)
  return ok and tonumber(m) or SELL.MAX_LEVEL
end

-- nil (offer it), "held" (declined 1 or 2 times, its wait not over) or "never" (declined 3 times); and the record.
function Live:SellDeclineState(id, level, now)
  local t = Live.SellDeclines()
  local r = t and id and t[id]
  if type(r) ~= "table" then return nil end
  local n = tonumber(r.n) or 0
  if n >= SELL.DECLINE_NEVER then return "never", r end
  if n <= 0 then return nil, r end
  level = level or UnitLevel("player") or 0
  now = now or time()
  local levelled = level > (tonumber(r.lv) or 0) or level >= Live.SellCapLevel()
  local aged = now - (tonumber(r.t) or 0) >= SELL.DECLINE_SEC
  if levelled and aged then return nil, r end
  return "held", r
end

-- One more decline for each item id of ids (each once, however many slots it has).
function Live:SellDecline(ids, level, now)
  local t = Live.SellDeclines(true)
  if not t then return end
  level = level or UnitLevel("player") or 0
  now = now or time()
  local seen = {}
  for _, id in ipairs(ids or {}) do
    id = tonumber(id)
    if id and not seen[id] then
      seen[id] = true
      local r = type(t[id]) == "table" and t[id] or { n = 0 }
      r.n, r.t, r.lv = min(SELL.DECLINE_NEVER, (tonumber(r.n) or 0) + 1), now, level
      t[id] = r
    end
  end
end

-- Sold: its record goes.
function Live:SellCleared(id)
  local t = Live.SellDeclines()
  if t and id then t[id] = nil end
  if t and next(t) == nil then _G.DingRushLog.sellDecline = nil end
end

-- /dr sell reset: every record goes. Returns how many were held back and how many were never offered.
function Live:SellReset()
  local t = Live.SellDeclines()
  local held, never = 0, 0
  for _, r in pairs(t or {}) do
    if type(r) == "table" and (tonumber(r.n) or 0) >= SELL.DECLINE_NEVER then never = never + 1 else held = held + 1 end
  end
  if type(_G.DingRushLog) == "table" then _G.DingRushLog.sellDecline = nil end
  return held, never
end

-- When a held item is asked about again: "at level 13", "in ~40 min", "at level 13, not before ~40 min".
function Live.SellHeldText(r, level, now)
  if type(r) ~= "table" then return "" end
  level = level or UnitLevel("player") or 0
  now = now or time()
  local lv = tonumber(r.lv) or 0
  local waitLevel = level <= lv and level < Live.SellCapLevel()
  local left = SELL.DECLINE_SEC - (now - (tonumber(r.t) or 0))
  local mins = max(1, floor(left / 60 + 0.5))
  if waitLevel and left > 0 then return format("at level %d, not before ~%d min", lv + 1, mins) end
  if waitLevel then return format("at level %d", lv + 1) end
  if left > 0 then return format("in ~%d min", mins) end
  return "at the next merchant"
end

-- The bag advice after the declines: a "vendor" item kept 3 times is a keep; one held back says until when.
function Live:DeclineAdvice(id, a)
  if not (id and type(a) == "table" and a.kind == "vendor") then return a end
  local st, r = self:SellDeclineState(id)
  if st == "never" then
    return { kind = "keep", why = "you kept it 3 times at the merchant: never offered for sale (/dr sell reset)", declined = true }
  end
  if st == "held" then
    local c = {}
    for k, v in pairs(a) do c[k] = v end
    c.held = true
    c.text = format("vendor - %s (you kept it: offered again %s)", tostring(a.why or ""), Live.SellHeldText(r))
    return c
  end
  return a
end

-- #54 hysteresis: a new decision replaces the held one only after HOLD_SEC. "keep" wins at once (never sell what a
-- recipe needs), and a held "keep" ends at once when your skill passes the recipe's grey.
function Live:HoldAdvice(id, a)
  if not id then return a end
  local now = GetTime()
  self.adviceHold = self.adviceHold or {}
  local h = self.adviceHold[id]
  local kind = a and a.kind or "none"
  -- #115: "mail" wins at once too: a held "vendor" would list the item at the merchant while it is meant for an alt
  if h and h.kind ~= kind and kind ~= "keep" and kind ~= "mail" and now - h.t < K.HOLD_SEC then
    local release = false
    local ha = h.a
    if h.kind == "keep" and ha and ha.prof and ha.greyAt and DR.Craft and DR.Craft.ProfRank then
      local ok, rank = pcall(DR.Craft.ProfRank, ha.prof)
      release = ok and rank ~= nil and rank >= ha.greyAt
    end
    if not release then self.adviceHeld = true; return ha end -- (the bag census judges a held slot again, #1021)
  end
  if h and h.kind == kind then h.a = a -- same decision: the newest text, its clock runs on
  else self.adviceHold[id] = { kind = kind, a = a, t = now } end
  return a
end

-- #71: the item a known recipe makes. Old saved books have no product: Naowh's recipe data (by spell), else the
-- item named like the recipe ("Bolt of Woolen Cloth").
function Live:ProductOf(r, name)
  if type(r) ~= "table" then return nil end
  if tonumber(r.product) then return tonumber(r.product) end
  local ns = _G.NaowhForever
  if r.id and type(ns) == "table" and type(ns.RecipeData) == "table" then
    for _, d in pairs(ns.RecipeData) do
      for _, e in ipairs(type(d) == "table" and d.recipes or {}) do
        if type(e) == "table" and e.spell == r.id and tonumber(e.item) then return tonumber(e.item) end
      end
    end
  end
  if type(name) == "string" and C_Item and C_Item.GetItemNameByID then
    for id in pairs(self:ReagentIndex()) do
      local ok, n = pcall(C_Item.GetItemNameByID, id)
      if ok and n == name then return id end
    end
  end
  return nil
end

-- #71: item -> nil, or {why, prof, recipe, color}: a known recipe (grey or not) makes a product that an orange,
-- yellow or green recipe (or Craft:KeepFor) uses, so the item is kept. The visited set cuts cycles.
function Live:ChainKeep(id, seen, depth)
  local idx = self:ReagentIndex()
  if self.chainFor ~= idx then self.chainFor, self.chainCache = idx, {} end
  if depth == nil and self.chainCache[id] ~= nil then return self.chainCache[id] or nil end
  seen, depth = seen or {}, depth or 0
  seen[id] = true
  local found
  local lg = saved()
  for _, u in ipairs(idx[id] or {}) do
    local book = lg and lg.recipes and lg.recipes[u.prof]
    local p = book and self:ProductOf(book[u.recipe], u.recipe)
    if p and not seen[p] then
      local best
      for _, v in ipairs(idx[p] or {}) do
        if (v.color == "orange" or v.color == "yellow" or v.color == "green")
          and (not best or COLOR_RANK[v.color] < COLOR_RANK[best.color]) then best = v end
      end
      if best then
        found = { prof = u.prof, why = format("%s: %s -> %s (%s)", u.prof, u.recipe, best.recipe, best.color) }
      elseif DR.Craft and DR.Craft.KeepFor then
        local ok, k = pcall(DR.Craft.KeepFor, DR.Craft, p)
        if ok and k then found = { prof = u.prof, why = format("%s: %s -> %s", u.prof, u.recipe, k.why) } end
      end
      if not found and depth < K.CHAIN_DEPTH then
        local sub = self:ChainKeep(p, seen, depth + 1)
        if sub then found = { prof = u.prof, why = format("%s: %s -> %s", u.prof, u.recipe, sub.why:gsub("^[^:]+: ", "")) } end
      end
      if found then break end
    end
  end
  if depth == 0 or depth == nil then self.chainCache[id] = found or false end
  return found
end

-- #71: worth more on the auction house than a merchant pays?
function Live:AHAboveVendor(id)
  local C = DR.Craft
  if not (C and C.AHPrice and C.SellPrice) then return false end
  local ok, ah = pcall(C.AHPrice, id)
  if not (ok and type(ah) == "number") then return false end
  local ok2, v = pcall(C.SellPrice, id)
  return ah > ((ok2 and type(v) == "number" and v) or 0)
end

-- #71: First Aid is known and still gives skill (or its book isn't recorded yet): cloth is bandages.
function Live:FirstAidWantsCloth()
  local known
  for _, p in ipairs(self.profs or {}) do if p.name == "First Aid" then known = true end end
  if not known then return false end
  local lg = saved()
  local book = lg and lg.recipes and lg.recipes["First Aid"]
  if type(book) ~= "table" or next(book) == nil then return true end
  for _, r in pairs(book) do
    if r.color == "orange" or r.color == "yellow" or r.color == "green" then return true end
  end
  return false
end

-- #115: the advice as the plan has it: an item the route's AH stop sells (DR.Market) shows the coin, not the letter
-- #1012: stale verdicts start (or kick) the scan job; the caller reads the last landed ones, never a whole scan here
function Live:GearWant()
  if inCombat() or not self:GearStale() then return end
  if self.gearJob or DR.FrameSide() then self:ScanGearSliced(GetTime()) end
end
-- #1012: stale, and the gear at bag, slot is not the piece the last landed scan read there: no verdict until it lands
function Live:GearUnread(bag, slot, info)
  if not self:GearStale() then return false end
  self:GearWant()
  info = info or bagInfo(bag, slot)
  if not (info and info.itemID) then return false end
  local classID, _, loc = itemInstant(info.itemID)
  if not ((classID == 2 or classID == 4) and EQUIP_SLOTS[loc]) then return false end
  local was = self.gearSeen and self.gearSeen[bag * 1000 + slot]
  return not (was == info.hyperlink or (was ~= nil and was == info.itemID))
end

-- #1445: an item that opens a dungeon or a raid (a key, an attunement: DingRushDungeons.maps[k].key) is special: always
-- kept, marked with what it opens. { item, name, word, opens = { names }, part, icon = client file ID or nil }, or nil.
local specials, specialsOf
function Live.SpecialItem(id)
  local D = _G.DingRushDungeons
  if specialsOf ~= D then
    specials, specialsOf = {}, D
    for _, m in pairs(type(D) == "table" and type(D.maps) == "table" and D.maps or {}) do
      local k = type(m) == "table" and m.key
      if type(k) == "table" and tonumber(k.item) then
        local e = specials[k.item] or { item = k.item, name = k.name, word = (k.word or "Key"):lower(), opens = {} }
        e.part, e.icon = e.part or k.part, e.icon or k.icon
        e.opens[#e.opens + 1] = m.name
        specials[k.item] = e
      end
    end
    for _, e in pairs(specials) do table.sort(e.opens) end
  end
  return specials[tonumber(id) or false]
end

-- A special item's keep advice ("your attunement for Onyxia's Lair: carry it, never sell it"), one table per item; or nil.
function Live.SpecialKeep(id)
  local e = Live.SpecialItem(id)
  if not e then return nil end
  if not e.keep then
    local what = table.concat(e.opens, " and ") .. (e.part and (" (" .. e.part .. ")") or "")
    e.keep = { kind = "keep", special = e,
      why = format("your %s %s %s: carry it, never sell it", e.word, e.word == "key" and "to" or "for", what) }
  end
  return e.keep
end

function Live:ItemAdviceNow(bag, slot)
  if self:GearUnread(bag, slot) then -- (#1445: a special item waits for no gear verdict)
    local info = bagInfo(bag, slot)
    return info and Live.SpecialKeep(info.itemID) or nil
  end
  local a = self:ItemAdviceRaw(bag, slot)
  if a == nil then return self:GreyAdvice(bag, slot) end
  local M = DR.Market
  -- (the slot is read again only while the route has an AH stop: M.InPerson is kept per step)
  if a and (a.kind == "mail" or a.kind == "ah") and M and M.InPerson and M.InPerson() then
    local info = bagInfo(bag, slot)
    local b = info and M.InPersonAdvice(bag, slot, info.itemID)
    if b then return b end
  end
  return a
end

-- #756: a grey with a vendor price that no rule keeps is junk: the red X, the sell errand's count, the merchant's sale
function Live:GreyAdvice(bag, slot)
  local info = bagInfo(bag, slot)
  if not (info and info.quality == 0 and not info.hasNoValue and info.itemID) then return nil end
  if itemInstant(info.itemID) == 12 or classReagent(info.itemID) then return nil end
  local ge = self.gearEval and self.gearEval[bag .. ":" .. slot]
  if ge and ge.unsure then return nil end -- #1385: gear without a verdict yet is not junk
  return { kind = "vendor", why = "grey junk, sold at the next vendor", grey = true }
end

-- the advice whatever the route plans (DR.Market's sale list reads this)
function Live:ItemAdviceRaw(bag, slot)
  local info = bagInfo(bag, slot)
  if not info then return nil end
  local sp = Live.SpecialKeep(info.itemID) -- #1445: a key or an attunement item, before every other rule
  if sp then return sp end
  local classID, sub = itemInstant(info.itemID)
  if classID == 12 then return nil end -- quest items: never vendor, nothing to say
  if classReagent(info.itemID) then return nil end -- #169: kept, no mark
  -- #77: an XP-buff item (Boiled Clams, the sleeping bag) is kept for the buff's uptime
  local okX, xw = pcall(function() return DR.XPBuff and DR.XPBuff:KeepWhy(info.itemID) end)
  if okX and xw then return { kind = "keep", why = xw } end
  if self:GearUnread(bag, slot, info) then return nil end -- (#1012: the job reads it; the last landed verdicts meanwhile)
  local ge = self.gearEval and self.gearEval[bag .. ":" .. slot]
  if ge and ge.mountSwap then return { kind = "keep", why = ge.mountSwap } end -- #776
  -- #398: before the mail list and the sell rules. A pole a better pole you own replaces falls through and may be sold.
  if self:KeepTool(info.itemID, classID, sub) then return { kind = "keep", why = "profession tool" } end
  local qk = (classID == 2 or classID == 4) and self:QuestKeep(info.itemID)
  if qk then return { kind = "keep", why = qk } end -- #936: before GearReview's surplus and the can't-use sale
  -- #115: GearReview.lua first: a soulbound copy beyond what you can wear is vendor, a piece for a level to reach
  -- is banked until then
  local GR = DR.GearReview
  if GR and GR.Pre and (classID == 2 or classID == 4) then
    local pre = GR.Pre(self, bag, slot, info, ge)
    if pre then return pre end
  end
  -- #753: only an upgrade keeps; a tie, a sidegrade or a weaker piece falls through to the sale rules
  if ge and ge.upgrade then
    local why = (ge.model and ge.model.rule) or "upgrade: equip it"
    return { kind = "keep", why = why, verdict = "wear", text = ge.model and ge.model.rule or nil }
  end
  -- #115: one mail check for every item in the letter list (profile categories, the bank alt's holds and sales):
  -- the mark follows the letter. A recipe's keep doesn't stop MailCandidatesBase, so it doesn't stop the mark either.
  local mail, to, mkind, mto = self:MailSet()
  local reason = mail[bag .. ":" .. slot]
  if reason then
    local dest = mto[bag .. ":" .. slot] or to or "alt"
    return { kind = "mail", to = dest, why = reason, text = format("Mail to %s: %s", dest, reason),
      bkind = mkind[bag .. ":" .. slot] }
  end
  -- reagent of a recipe you know
  local uses = self:ReagentIndex()[info.itemID]
  local best
  for _, u in ipairs(uses or {}) do
    if not best or (COLOR_RANK[u.color] or 9) < (COLOR_RANK[best.color] or 9) then best = u end
  end
  if best and (best.color == "orange" or best.color == "yellow" or best.color == "green") then
    return { kind = "keep", why = format("%s: %s (%s)", best.prof, best.recipe, best.color) }
  end
  -- #54: a recipe that still gives skill, known or soon got (a trainer of your rank, a vendor near or on the way)
  local C = DR.Craft
  if C and C.KeepFor then
    local ok, k = pcall(C.KeepFor, C, info.itemID)
    if not ok then DR:Error("live keep", k)
    elseif k then
      return { kind = "keep", why = k.why, text = k.text, prof = k.prof, recipe = k.recipe, greyAt = k.greyAt }
    end
  end
  -- #71: a grey recipe whose product feeds a skill-up recipe keeps its inputs
  local chain = self:ChainKeep(info.itemID)
  if chain then return { kind = "keep", why = chain.why } end
  if classID == 7 and sub == 5 and self:FirstAidWantsCloth() then
    return { kind = "keep", why = "First Aid: cloth makes bandages" }
  end
  -- #115: cloth, recipes and what the gear advice would sell go to the alt that takes them (DR.AltMail)
  if classID ~= 2 and classID ~= 4 then
    local ra = self:RouteAdvice(info, classID, sub)
    if ra then return ra end
  end
  -- #125: weapons and armor nothing above keeps: vendor them, or "AH it"
  if classID == 2 or classID == 4 then
    local r = self:GearSellAdvice(bag, slot, info, ge)
    -- GearReview.lua decides set and banked pieces; the route takes only what is still vendor / ah
    r = GR and GR.Post and GR.Post(self, bag, slot, info, ge, r) or r
    if r and (r.kind == "vendor" or r.kind == "ah" or r.kind == "disenchant") and not info.isBound then
      local net
      if r.kind == "ah" then
        local okV, vendor = pcall(function() return DR.Craft and DR.Craft.SellPrice and DR.Craft.SellPrice(info.itemID) end)
        net = self:AHNet(info.itemID, okV and tonumber(vendor) or 0, info.hyperlink)
      end
      local ra = self:RouteAdvice(info, classID, sub, net)
      if ra then return ra end
    end
    return r
  end
  local rawGoods = classID == 7 and sub ~= 4 and sub ~= 11 -- cloth, leather, ore, meat/fish, herbs, ...
  if best then -- only gray recipes use it
    if rawGoods or self:AHAboveVendor(info.itemID) then return nil end -- worth more than a vendor pays
    return self:SellGoods(info.itemID, format("only gray recipes use it (%s: %s)", tostring(best.prof), tostring(best.recipe)))
  end
  -- cooking meat you have no recipe for
  local lg = saved()
  if classID == 7 and sub == 8 and lg and lg.recipes and lg.recipes.Cooking then
    if self:AHAboveVendor(info.itemID) then return nil end
    return self:SellGoods(info.itemID, "no Cooking recipe you know or can get soon uses it")
  end
  return nil
end

