-- Live, part 9/13 (3/3): selling what nothing needs (#125), the reward pick, quest use of items.
local _, DR = ...
local Live = DR.Live
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- the earlier parts' locals
local PROF_LINE, PROF_TRAINER, COLOR, saved = Live._.PROF_LINE, Live._.PROF_TRAINER, Live._.COLOR, Live._.saved
local npcIDFromGUID, mapName, inCombat, qdb = Live._.npcIDFromGUID, Live._.mapName, Live._.inCombat, Live._.qdb
local areaUi, bagInfo, numSlots, itemInstant = Live._.areaUi, Live._.bagInfo, Live._.numSlots, Live._.itemInstant
local itemFull, EQUIP_SLOTS, SELL, isRed = Live._.itemFull, Live._.EQUIP_SLOTS, Live._.SELL, Live._.isRed
local stripCodes, tied, compare = Live._.stripCodes, Live._.tied, Live._.compare
local K = Live._.bagsK
-- #125: the AH net of one item: its AH price (TSM, Auctionator, Naowh) after the cut and the deposit; second result the lowest buyout.
-- #115 SELL.AH_OWNER_POST: with a lowest buyout, the owner's post (lowest - 1c) less the cut and the 2 h deposit, adjusted by the
-- recorded sell-through once sampled (DR.AltMail.Net).
function Live:AHNet(id, vendor, link)
  local C = DR.Craft
  local AM = DR.AltMail
  if SELL.AH_OWNER_POST and AM and AM.Net then
    local ok, net, _, low = pcall(AM.Net, id, link, vendor, SELL.AH_CUT)
    if ok and net then return net, low end
  end
  if not (C and C.AHPrice) then return nil end
  local ok, ah = pcall(C.AHPrice, id)
  if not (ok and type(ah) == "number" and ah > 0) then return nil end
  return floor(ah * (1 - SELL.AH_CUT) - (vendor or 0) * SELL.AH_DEPOSIT), ah
end

-- The AH net when it's clearly above the vendor price (AH_RATIO and AH_MIN_GAIN), else nil.
function Live:AHWorthIt(id, vendor)
  local net = self:AHNet(id, vendor)
  vendor = vendor or 0
  if net and net >= vendor * SELL.AH_RATIO and net - vendor >= SELL.AH_MIN_GAIN then return net end
  return nil
end

-- true / false: can your class ever use this weapon or armor subclass (weapons: gear/ClassUse.lua; armor: SELL.ARMOR);
-- nil when unknown.
function Live:ClassCanUse(classID, sub)
  local ok, _, file = pcall(UnitClass, "player")
  file = ok and type(file) == "string" and file:upper() or nil
  local CU = DR.GearClassUse
  if classID == 2 and CU then return CU.Can(file, 2, sub) end
  local t = (classID == 4 and SELL.ARMOR) or nil
  local list = t and file and t[file]
  if not list or type(sub) ~= "number" then return nil end
  if (classID == 2 and (sub == 14 or sub == 20)) or (classID == 4 and sub == 0) then return true end
  for _, s in ipairs(list) do if s == sub then return true end end
  return false
end

-- The item's subclass name ("Staff", "Mail"), or nil.
function Live.SubTypeName(id)
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not (f and id) then return nil end
  local ok, _, _, subType = pcall(f, id)
  return ok and type(subType) == "string" and subType ~= "" and subType or nil
end

-- Why a bag item's tooltip has red text: "other" (a profession, a reputation, broken: unsure), "level" (Requires
-- Level N) or "skill" (its subclass in red: a weapon skill or armor you don't have), or nil.
function Live.RedWhy(lines, subType)
  local level, skill, other
  for _, l in ipairs(lines or {}) do
    for side = 1, 2 do
      local text, c = l.left, l.lc
      if side == 2 then text, c = l.right, l.rc end
      if isRed(c) then
        local t = stripCodes(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if t:find("^Requires Level") then level = true
        elseif subType and t == subType then skill = true
        elseif t ~= "" then other = true end
      end
    end
  end
  return (other and "other") or (level and "level") or (skill and "skill") or nil
end

-- #40: the slot names the sale reasons use ("worse than your Chest")
SELL.SLOT_NAMES = DR.Names.INV_SALE

-- The character's other spec (the dual-spec target, D.Char().off) as "survival", or nil.
function Live:OffspecName()
  local D = DR.Dungeon
  local ok, c = pcall(function() return D and D.Char and D.Char() end)
  c = ok and type(c) == "table" and c or nil
  local off = c and type(c.off) == "string" and c.off ~= "" and c.off ~= c.spec and c.off or nil
  return off and (off:gsub("_", " ")) or nil
end

-- #40: what a weapon or armor piece the gear advisor doesn't keep lost to (ge.cmp): short and full reason, e.g. "worse
-- than your Chest (ilvl 12 vs 18)": ranks, else higher worn item levels, else scores. off: the other spec. lost: the
-- other spec's hands loadout line it lost by (#777), said instead of "no other spec wants it".
function Live.GearWorseText(cmp, off, lost)
  cmp = type(cmp) == "table" and cmp or {}
  if type(cmp.rule) == "string" and cmp.rule ~= "" then
    if lost then return cmp.rule .. "; " .. lost, format("%s. For your %s spec, %s.", cmp.rule, off or "other", lost) end
    return cmp.rule, cmp.rule
  end
  local vs = cmp.vs
  local function sc(v) return floor((tonumber(v) or 0) + 0.5) end
  local function il(v) return tonumber(v) and tonumber(v) > 0 and tonumber(v) or nil end
  local short, full
  if vs then
    local slot = SELL.SLOT_NAMES[vs.slot] or "gear"
    local metric
    if cmp.rank and vs.rank then
      metric = format("rank #%d vs #%d", cmp.rank, vs.rank)
    elseif il(cmp.ilvl) and il(vs.ilvl) and il(cmp.ilvl) < il(vs.ilvl) then
      metric = format("ilvl %d vs %d", il(cmp.ilvl), il(vs.ilvl))
    else
      metric = format("score %d vs %d", sc(cmp.score), sc(vs.score))
    end
    short = format(cmp.tie and "no upgrade over your %s (%s, inside the margin): the worn one stays" or "worse than your %s (%s)",
      slot, metric)
    -- #115: a piece that asks for a lower level than the one you wear in its slot is outgrown
    local req, vreq = tonumber(cmp.req), tonumber(vs.req)
    if req and vreq and req > 0 and req < vreq then
      short = format("outgrown: a level %d piece, you wear level %d in your %s", req, vreq, slot)
    end
    local function desc(t)
      local parts = {}
      if il(t.ilvl) then parts[#parts + 1] = format("ilvl %d", il(t.ilvl)) end
      parts[#parts + 1] = t.rank and format("rank #%d", t.rank) or format("score %d", sc(t.score))
      return table.concat(parts, ", ")
    end
    if cmp.same then -- #132: an identical piece: say so (it is sold, not kept)
      short = format("same as your %s (%s)", slot, desc(cmp))
      full = format("Compared with your %s, %s (%s): this one is the same at your %s weights, so it adds nothing; "
        .. "the bag slot is worth more.", slot, tostring(vs.name or "the worn item"), desc(vs), cmp.spec and tostring(cmp.spec) or "stat")
      return short, full
    end
    full = format("Compared with your %s, %s (%s): this one is %s at your %s weights, %s.",
      slot, tostring(vs.name or "the worn item"), desc(vs), desc(cmp), cmp.spec and tostring(cmp.spec) or "stat",
      cmp.tie and "inside the upgrade margin, so the worn one stays and this one goes" or "so it is no upgrade and not as good")
  else
    short = format("adds nothing at your stat weights (score %d)", sc(cmp.score))
    full = format("It adds nothing at your %s weights (score %d), even in an empty slot.",
      cmp.spec and tostring(cmp.spec) or "stat", sc(cmp.score))
  end
  if lost then
    short = short .. "; " .. lost
    full = full .. format(" For your %s spec, %s.", off or "other", lost)
  elseif off then
    short = short .. ", no other spec wants it"
    full = full .. format(" Your %s spec doesn't rank it either.", off)
  else
    full = full .. " No other spec is set to keep it for."
  end
  return short, full
end

-- #753: "in your Tank set: update the set" for a bag piece in a Blizzard equipment set, else nil
function Live.EquipSetNote(bag, slot)
  local list = DR.SetLetters and DR.SetLetters.List(bag, slot)
  if not list then return nil end
  if list ~= "" then return format("in your %s set: update the set", list) end
  return "in an equipment set: update the set"
end

-- #1290: the piece is in an equipment set, and not only in sets of a second spec you keep no gear for: the sale list
-- shows it unticked. A set whose name tells no spec counts as kept.
function Live.EquipSetKept(bag, slot)
  local list = DR.SetLetters and DR.SetLetters.List(bag, slot)
  local GR = DR.GearReview
  return list ~= nil and not (GR and GR.DroppedSets and GR.DroppedSets(list))
end

-- #1377: a soulbound piece with more Defense than a worn one in its slot, for a tank whose Defense is under the cap (no
-- crit from the highest boss of the level: 440 at 60): the sale list shows it unticked. Item Defense is skill points (#977).
local function defenseOf(link, lines)
  local E, stats = DR.GearMath and DR.GearMath.Effects, DR.ItemStats(link)
  if E and E.Fold and lines then stats = E.Fold(stats or {}, lines, "tank") end
  return stats and tonumber(stats[DR.Names.KEY.defense]) or 0
end

function Live:DefenseKept(bag, slot)
  local get = C_Container and C_Container.GetContainerItemInfo
  local info = get and get(bag, slot)
  if not (info and info.isBound and info.hyperlink) or select(2, self:GearRole()) ~= "tank" then return false end
  local _, _, equipLoc = itemInstant(info.itemID)
  local slots, GT = EQUIP_SLOTS[equipLoc], DR.GearTable
  local me = slots and GT and GT.Player and GT.Player()
  if not me then return false end
  local _, boss, raid = GT.Fight(me.level)
  if me.defense >= GT.CritDefense(raid or boss) then return false end
  local A = DR.GearAdvise
  local own = defenseOf(info.hyperlink, A and A.ChoiceLines and A.ChoiceLines(info.hyperlink))
  if own <= 0 then return false end
  for _, sl in ipairs(slots) do
    local e = self:EquippedEval(sl, self:GearSpec())
    if e and own > defenseOf(e.link, e.lines) then return true end
  end
  return false
end

-- nil, or {kind = "vendor" | "ah" | "keep" | "disenchant", why, text, full} for a weapon or armor piece in bag, slot the gear advisor (ge = gearEval entry)
-- doesn't keep: no upgrade (a tie too, #753), not for the other spec, not mailed, wrong class or skill, or a stat-less novelty.
-- An equipment set keeps nothing (the sale list leaves its tick off, #1290). Unbound items worth more on the AH say "AH it"; else, bound or not, ones Enchanting pays more for say "disenchant it" (#1456).
function Live:GearSellAdvice(bag, slot, info, ge)
  local id = info.itemID
  local classID, sub, equipLoc = itemInstant(id)
  if self:KeepTool(id, classID, sub) then return nil end -- #398: a profession tool is never vendor or AH
  if Live.SpecialItem(id) then return nil end -- #1445: nor what opens a dungeon or a raid
  if not (classID == 2 or classID == 4) or not EQUIP_SLOTS[equipLoc] or SELL.KEEP_LOOKS[equipLoc] then return nil end
  if self:QuestKeep(id) then return nil end -- #936: nor gear a quest wants, wearable or not
  local _, q = itemFull(info.hyperlink or id)
  q = info.quality or q
  if type(q) ~= "number" or q < 1 then return nil end -- greys: the junk sale
  if not ge or ge.unsure or ge.upgrade then return nil end
  -- #115: a piece of a set you are collecting is no sale and no AH (Bank:Decide asks here too)
  local GRs = DR.GearReview
  local sk = GRs and GRs.SetKeep and GRs.SetKeep(ge)
  if sk then return sk end
  -- #1312: epics and up are never sold by a mark (your call); another spec's keep still shows
  if q > 3 and (ge.novelty or ge.unusable or not ge.off) then return nil end
  local why, full
  if ge.novelty then
    why = "no stats: a novelty item"
    full = "A Held In Off-hand item with no stats and no Use or Equip effect: nothing to wear it for."
  elseif ge.unusable then
    local sn = self.SubTypeName(id)
    local can = self:ClassCanUse(classID, sub)
    if can == false then
      local okC, cname, file = pcall(UnitClass, "player")
      local cls = tostring(okC and cname or file or "character"):lower()
      why = format("a %s can't use %s", cls, sn or "it")
      full = format("A %s can't use %s at any level, so it is nothing to wear.", cls, sn or "this item")
    elseif ge.red == "skill" then
      local okC, _, file = pcall(UnitClass, "player")
      file = okC and type(file) == "string" and file:upper() or nil
      if classID == 4 and file and SELL.ARMOR_AT_40[file] == sub and (UnitLevel("player") or 0) < 40 then return nil end
      why = format("no %s skill, and you won't train it", sn or "weapon")
      full = format("You have no %s skill (the tooltip shows it in red) and your class doesn't train it.", sn or "weapon")
    else
      return nil -- a level to reach, or a red line we can't read: no mark
    end
  elseif ge.off then
    return { kind = "keep", why = ge.off }
  elseif ge.outranked and DR.GearRank then -- #684: not the slot's best of all you own
    why = DR.GearRank.BelowText(ge.outranked, DR.GearRank.SlotOf(equipLoc))
    full = "Another piece you own is better for this slot: " .. why .. "."
  else
    why, full = Live.GearWorseText(ge.cmp, self:OffspecName(), ge.offLost)
  end
  local setNote = Live.EquipSetNote(bag, slot)
  local C = DR.Craft
  local okV, vendor = pcall(function() return C and C.SellPrice and C.SellPrice(id) end)
  vendor = okV and type(vendor) == "number" and vendor or 0
  if info.hasNoValue or vendor <= 0 then return nil end
  local GS = DR.GearSettings
  local fm = (DR.Nav and DR.Nav.FmtMoney) or tostring
  local tail = setNote and ("; " .. setNote) or ""
  if not info.isBound and (not GS or GS.Rule("auction")) then -- #387: rule 3; the AH comes first
    local net = self:AHWorthIt(id, vendor)
    if net then
      local text = format("AH it: about %s on the AH after the cut and deposit, %s at a vendor", fm(net), fm(vendor)) .. tail
      return { kind = "ah", why = text, text = text }
    end
  end
  local de = self:DisenchantNet(id, q, vendor) -- #1456: unbound too
  if de then
    local text = format("disenchant it: about %s in mats on the AH, %s at a vendor", fm(de), fm(vendor))
      .. (info.isBound and " (soulbound)" or "") .. tail
    return { kind = "disenchant", why = text, text = text }
  end
  if info.isBound then
    why = why .. " (soulbound)"
    full = full .. " Soulbound: it can't go to the AH, the mail or another character."
  else
    full = full .. " " .. self:AHNote(id, vendor)
  end
  if setNote then why, full = why .. "; " .. setNote, full .. " It is " .. setNote .. "." end
  if GS and not GS.Rule("vendor") then -- #387: rule 4 is off: kept, no mark to sell
    return { kind = "keep", why = "kept: the vendor rule is off in the Gear settings (" .. why .. ")" }
  end
  if self:DefenseKept(bag, slot) then
    why = why .. "; more Defense than you wear, and you are under the cap"
    full = full .. " It has more Defense than the piece you wear, and your Defense is under the cap."
  end
  return { kind = "vendor", why = why, full = full }
end

-- #765: a green or blue your Enchanting can disenchant: its mats' AH net when that beats the vendor price, else nil.
function Live:DisenchantNet(id, q, vendor)
  local C = DR.Craft
  local rank = (q == 2 or q == 3) and C and C.ProfRank and C.ProfRank("Enchanting")
  if not (rank and C.DEPrice) then return nil end -- any skill will do: the client's ItemDisenchantLoot asks for 0 in every row
  local de = C.DEPrice(id)
  local net = de and floor(de * (1 - SELL.AH_CUT))
  if net and net > (vendor or 0) then return net end
  return nil
end

-- The reward to suggest, never to take (#1328): the choices scored by link, no tooltips (#132). linkAt(i) -> link.
-- Order: an empty slot, an upgrade over the weaker slot, the best vendor price. -> {index, name, why, verdict = "empty" | "upgrade" | "value", sure} or nil.
-- sure (all item data loaded, an empty slot or an upgrade): a clear verdict, still only named to the player.
function Live:RewardPick(n, linkAt)
  local spec = self:GearSpec()
  local level = UnitLevel and UnitLevel("player") or 0
  local C = DR.Craft
  local best, loaded = nil, true
  local rank = { empty = 3, upgrade = 2, value = 1 }
  for i = 1, tonumber(n) or 0 do
    local link = linkAt(i)
    local id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
    local name, _, _, minLevel = itemFull(link or id)
    if not (id and name) then
      loaded = false
      if id and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
    else
      local classID, sub, equipLoc = itemInstant(id)
      local slots = (classID == 2 or classID == 4) and EQUIP_SLOTS[equipLoc] or nil
      local usable = slots and (not minLevel or minLevel <= level) and not SELL.KEEP_LOOKS[equipLoc]
      -- the class can't wear it (a Mail chest for a druid), whatever the optional CanUseItem says
      if usable and self:ClassCanUse(classID, sub) == false then usable = false end
      -- a weapon of a kind you don't wield yet: its skill is unlearned (the list can't say): named, not taken by itself
      local unsure = false
      if usable and classID == 2 and sub ~= 14 and sub ~= 20 then
        unsure = true
        for _, sl in ipairs({ 16, 17, 18 }) do
          local wl = GetInventoryItemLink and GetInventoryItemLink("player", sl)
          if wl then
            local _, wsub = itemInstant(tonumber(wl:match("item:(%d+)")))
            if wsub == sub then unsure = false break end
          end
        end
      end
      if usable and C_PlayerInfo and C_PlayerInfo.CanUseItem then
        local ok, can = pcall(C_PlayerInfo.CanUseItem, id)
        if ok and can == false then usable = false end
      end
      local c = { index = i, name = name, verdict = "value", gain = 0, unsure = unsure }
      local okV, vendor = pcall(function() return C and C.SellPrice and C.SellPrice(id) end)
      c.vendor = okV and tonumber(vendor) or 0
      if usable then
        -- #384: the model when it can score the piece; otherwise the stand-in weights' score (empty slots beat a matching cape).
        local A = DR.GearAdvise
        local used = false
        if A and A.Model and A.Model() and A.Judge and A.Piece then
          local item = A.Piece(link, A.ChoiceLines(link), equipLoc, name)
          local v = A.Judge(self, item, equipLoc, slots)
          if v and not v.stub then
            used, c.model = true, v
            if v.upgrade then
              local fills = false
              for _, row in ipairs(v.rows or {}) do if row.empty then fills = true break end end
              c.verdict = fills and "empty" or "upgrade"
              c.gain, c.why = v.delta or 0, v.rule
            elseif v.tie or v.same then
              c.why = v.rule
            elseif v.rule then
              c.why = v.rule
            end
          end
        end
        if not used then
          local sc = self:GearScore(link)
          local empty, weakest
          for _, sl in ipairs(slots) do
            local e = self:EquippedEval(sl, spec)
            if not e then empty = true break end
            if not weakest or e.score < weakest.score then weakest = e end
          end
          if empty and sc > 0 then
            c.verdict, c.gain, c.why = "empty", sc, "fills an empty slot"
          elseif weakest then
            local up = compare({ ranks = {}, score = sc }, weakest, spec)
            if up and not tied({ ranks = {}, score = sc }, weakest) then
              c.verdict, c.gain, c.why = "upgrade", sc - weakest.score, "an upgrade over what you wear"
            end
          end
        end
      end
      if not c.why then c.why = c.vendor > 0 and "sells for the most" or "the best of the choices" end
      if not best or rank[c.verdict] > rank[best.verdict]
        or (rank[c.verdict] == rank[best.verdict] and (c.gain > best.gain or (c.gain == best.gain and c.vendor > best.vendor))) then
        best = c
      end
    end
  end
  if not best then return nil end
  best.sure = loaded and best.verdict ~= "value" and not best.unsure
  return best
end

-- #40: what the AH would pay over a vendor, for the full sale reason ("The AH would only fetch ~2s more than the
-- vendor's 1s, after the cut and the deposit."), or that it pays no more, or that no AH price is known.
function Live:AHNote(id, vendor)
  local fm = (DR.Nav and DR.Nav.FmtMoney) or tostring
  vendor = vendor or 0
  local net = self:AHNet(id, vendor)
  if not net then return format("No AH price known; a vendor pays %s.", fm(vendor)) end
  if net > vendor then
    return format("The AH would only fetch ~%s more than the vendor's %s, after the cut and the deposit.", fm(net - vendor), fm(vendor))
  end
  return format("The AH pays no more than the vendor's %s, after the cut and the deposit.", fm(vendor))
end

-- #173: the emergency kit (bandages, potions, healthstones) and what your recipes make are never "not needed"
local KIT_SUB = { [1] = "a potion", [2] = "an elixir", [3] = "a flask", [7] = "a bandage" }
function Live:SellKeepWhy(id)
  local classID, sub = itemInstant(id)
  if classID == 0 then
    if KIT_SUB[sub] then return "emergency kit: " .. KIT_SUB[sub] end
    local name = itemFull(id)
    if type(name) == "string" and name:find("Healthstone", 1, true) then return "emergency kit: a healthstone" end
  end
  local idx = self.productIndex
  if not idx then
    idx = {}
    local lg = saved()
    for prof, book in pairs(lg and lg.recipes or {}) do
      for name, r in pairs(book) do
        if type(r) == "table" and r.product then idx[r.product] = format("you make it (%s: %s)", prof, name) end
      end
    end
    self.productIndex = idx
  end
  return idx[id]
end

-- A raw material's vendor advice after the quest check: kept for a quest in the log or on the route, else sold
-- with the quest named ("...; Thelsamar Blood Sausages wants it, not on your route"). new #40: full adds the AH's pay.
function Live:SellGoods(id, why)
  local kit = self:SellKeepWhy(id)
  if kit then return { kind = "keep", why = kit } end
  local qu = self:QuestUse(id)
  if qu and qu.keep then return { kind = "keep", why = qu.why } end
  why = qu and qu.note and (why .. "; " .. qu.note) or why
  local C = DR.Craft
  local okV, vendor = pcall(function() return C and C.SellPrice and C.SellPrice(id) end)
  vendor = okV and type(vendor) == "number" and vendor or 0
  return { kind = "vendor", why = why, full = why:sub(1, 1):upper() .. why:sub(2) .. ". " .. self:AHNote(id, vendor) }
end

-- Does quest q (QuestieDB) need item id: an item objective or a required source item?
function Live:QuestNeedsItem(q, id)
  local objs = qdb("QuestDB", q, "objectives")
  if type(objs) == "table" and type(objs[3]) == "table" then
    for _, e in pairs(objs[3]) do
      if type(e) == "table" and tonumber(e[1]) == id then return true end
    end
  end
  local req = qdb("QuestDB", q, "requiredSourceItems")
  if type(req) == "table" then
    for _, x in pairs(req) do if tonumber(x) == id then return true end end
  end
  return false
end

-- The quests of the route from the current step on: q -> {maps = {[map] = true}, complete = {...}}
-- (complete: the maps of its COMPLETE steps, where the objectives are done).
function Live:RouteQuestMaps()
  local N = DR.Nav
  local out = {}
  if not (N and type(N.steps) == "table" and N.Current) then return out end
  local okC, _, cur = pcall(N.Current, N)
  cur = okC and tonumber(cur) or 1
  for i = cur, #N.steps do
    local s = N.steps[i]
    local q = type(s) == "table" and tonumber(s.q)
    if q then
      local r = out[q] or { maps = {}, complete = {} }
      out[q] = r
      local m = tonumber(s.map)
      if m then
        r.maps[m] = true
        if s.type == "COMPLETE" then r.complete[m] = true end
      end
    end
  end
  return out
end

-- The name of a map in `maps` where item id drops (QuestieDB npcDrops / objectDrops spawns), or nil.
function Live:DropsOn(id, maps)
  for _, src in ipairs({ { "npcDrops", "NpcDB" }, { "objectDrops", "ObjectDB" } }) do
    local list = qdb("ItemDB", id, src[1])
    for _, e in pairs(type(list) == "table" and list or {}) do
      local sp = qdb(src[2], tonumber(e), "spawns")
      for area in pairs(type(sp) == "table" and sp or {}) do
        local ui = areaUi(area)
        if ui and maps[ui] then return mapName(ui) end
      end
    end
  end
  return nil
end

-- nil (no open quest wants the item), {keep = true, why} (a quest in the log, or on the route where the item
-- doesn't drop anyway), or {keep = false, note} (off the route, or it drops there). QuestieDB's ItemDB
-- relatedQuests, confirmed by the quest's objectives.
function Live:QuestUseNow(id)
  local rel = qdb("ItemDB", id, "relatedQuests")
  if type(rel) ~= "table" then return nil end
  local N = DR.Nav
  local route, offRoute, dropsThere
  for _, q in ipairs(rel) do
    q = tonumber(q)
    local okD, done = pcall(function() return N and N.TurnedIn and N.TurnedIn(q) end)
    if q and not (okD and done) and self:QuestNeedsItem(q, id) then
      local name = qdb("QuestDB", q, "name")
      name = type(name) == "string" and name or ("quest " .. q)
      local okL, inLog = pcall(function() return N and N.InLog and N.InLog(q) end)
      if okL and inLog then return { keep = true, why = "quest: " .. name } end
      route = route or self:RouteQuestMaps()
      local r = route[q]
      if r then
        local where = self:DropsOn(id, next(r.complete) and r.complete or r.maps)
        if not where then return { keep = true, why = "quest on your route: " .. name } end
        dropsThere = dropsThere or format("%s wants it, but it drops in %s, where that quest is", name, where)
      else
        offRoute = offRoute or format("%s wants it, not on your route", name)
      end
    end
  end
  local note = dropsThere or offRoute
  return note and { keep = false, note = note } or nil
end

-- Live:QuestUseNow, cached per item for SELL.QUEST_SEC (the bag marks ask for every slot).
function Live:QuestUse(id)
  if not id then return nil end
  local now = GetTime()
  self.questUse = self.questUse or {}
  local c = self.questUse[id]
  if c and now - c.t < SELL.QUEST_SEC then return c.v end
  local v = self:QuestUseNow(id)
  self.questUse[id] = { t = now, v = v }
  return v
end

-- #936: why item id stays for a quest (in the log, or on the route), or nil.
function Live:QuestKeep(id)
  local qu = self:QuestUse(id)
  return type(qu) == "table" and qu.keep and qu.why or nil
end

-- Secondary professions: a trainer visit when no orange/yellow recipe is left below 75.
function Live:SecondaryTrainWanted(p)
  if not (p.name == "Cooking" or p.name == "First Aid" or p.name == "Fishing") then return false end
  if p.rank >= 75 then return false end
  local lg = saved()
  local visited = lg and lg.trainVisit and lg.trainVisit[p.name]
  if visited and time() - visited < K.SECONDARY_TRAIN_QUIET then return false end
  if p.name == "Fishing" then return p.rank == 0 end
  local book = lg and lg.recipes and lg.recipes[p.name]
  for _, r in pairs(book or {}) do
    if r.color == "orange" or r.color == "yellow" then return false end
  end
  return true
end

DR:On("TRADE_SKILL_SHOW", function() Live:ScheduleRecipes() end)
DR:On("TRADE_SKILL_LIST_UPDATE", function() Live:ScheduleRecipes() end)
DR:On("TRADE_SKILL_UPDATE", function() Live:ScheduleRecipes() end)
DR:On("TRAINER_SHOW", function()
  local lg = saved()
  local unit = UnitExists and UnitExists("npc") and "npc"
  local id = unit and npcIDFromGUID(UnitGUID(unit))
  local sub = id and qdb("NpcDB", id, "subName")
  if not (lg and type(sub) == "string") then return end
  for prof, pats in pairs(PROF_TRAINER) do
    for _, pat in ipairs(pats) do
      if sub:find(pat, 1, true) then
        lg.trainVisit = lg.trainVisit or {}
        lg.trainVisit[prof] = time()
      end
    end
  end
end)

