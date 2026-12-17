-- Live, part 8/13 (#153): the gear advisor (spec ranks in tooltips, else a stat score).
local _, DR = ...
local Live = DR.Live
local floor = math.floor
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
-- #153: the earlier parts' locals (Live._)
local COLOR, okv, saved, inCombat, bagInfo = Live._.COLOR, Live._.okv, Live._.saved, Live._.inCombat, Live._.bagInfo
local numSlots, itemInstant, itemFull = Live._.numSlots, Live._.itemInstant, Live._.itemFull
---------------------------------------------------------------------------
-- Feature: gear advisor (Naowh Forever spec ranks in tooltips, else a stat score)
---------------------------------------------------------------------------
local EQUIP_SLOTS = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_BODY = { 4 },
  INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 },
  INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 },
  INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16, 17 },
  INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 },
  INVTYPE_SHIELD = { 17 }, INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 },
  INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
}
Live.EQUIP_SLOTS = EQUIP_SLOTS -- new #115: GearReview.lua
-- #384: DR.GearAdvise decides from DR.GearModel. These tables are the fallback when the model cannot
-- read a piece (or is not loaded).
local WEIGHTS = {
  tank = { ITEM_MOD_STAMINA_SHORT = 1, RESISTANCE0_NAME = 0.1, ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 1.5,
    ITEM_MOD_AGILITY_SHORT = 0.6, ITEM_MOD_STRENGTH_SHORT = 0.5, ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 1.5 },
  dps = { ITEM_MOD_STRENGTH_SHORT = 1, ITEM_MOD_AGILITY_SHORT = 1, ITEM_MOD_STAMINA_SHORT = 0.5,
    ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 3, RESISTANCE0_NAME = 0.02, ITEM_MOD_ATTACK_POWER_SHORT = 0.5 },
  caster = { ITEM_MOD_SPELL_POWER_SHORT = 1, ITEM_MOD_INTELLECT_SHORT = 0.5, ITEM_MOD_STAMINA_SHORT = 0.5,
    ITEM_MOD_SPIRIT_SHORT = 0.3, RESISTANCE0_NAME = 0.02 },
  -- #157: by class and talent tree, where the role's table is off. Ret levels on Strength, Agility (crit)
  -- clearly above Stamina, some Intellect for the mana, a little Spirit.
  PALADIN = {
    retribution = { ITEM_MOD_STRENGTH_SHORT = 1, ITEM_MOD_AGILITY_SHORT = 0.7, ITEM_MOD_STAMINA_SHORT = 0.5,
      ITEM_MOD_INTELLECT_SHORT = 0.35, ITEM_MOD_SPIRIT_SHORT = 0.15, ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 3,
      ITEM_MOD_ATTACK_POWER_SHORT = 0.5, RESISTANCE0_NAME = 0.02 },
  },
}
-- #261: registered as LiveGear (the upgrade margin is the Gear page's setting, #387)
local K = { GEAR_THROTTLE = 2, TIP_MEMO_SEC = 60, PROC_SHARE = 0.1 }
Live.GearK = K
local CASTER_DPS = { MAGE = true, WARLOCK = true, PRIEST = true }
local CASTER_TREE = { balance = true, elemental = true }
-- new #115: the stat weights of a role ("tank", "dps", "healer") and a stat table scored with a weights table
-- (a healer weighs healing done as much as spell power; #768: mp5 twice that, Stamina below a caster's)
local HEALER = {}
for k, v in pairs(WEIGHTS.caster) do HEALER[k] = v end
HEALER.ITEM_MOD_SPELL_HEALING_DONE_SHORT, HEALER.ITEM_MOD_SPELL_HEALING_DONE = 1, 1
HEALER.ITEM_MOD_MANA_REGENERATION_SHORT, HEALER.ITEM_MOD_STAMINA_SHORT = 2, 0.3
local PALADIN_HEALER = {} -- #774: a paladin healer's Spirit is 0.25 (regen only outside the 5-second rule, no Spirit talents)
for k, v in pairs(HEALER) do PALADIN_HEALER[k] = v end
PALADIN_HEALER.ITEM_MOD_SPIRIT_SHORT = 0.25
function Live.RoleWeights(role, cls)
  if role == "healer" then return cls == "PALADIN" and PALADIN_HEALER or HEALER end
  return WEIGHTS[role]
end
function Live.StatScoreWith(stats, w)
  local score = 0
  for k, v in pairs(type(stats) == "table" and stats or {}) do
    if type(v) == "number" and w and w[k] then score = score + w[k] * v end
  end
  return score
end

-- #125: selling gear and goods nothing needs (Live:GearSellAdvice, Live:QuestUse). One table: the
-- main chunk is near Lua's 200-locals limit.
local SELL = {
  -- weapon (classID 2) and armor (classID 4) subclasses a class can ever use in Classic (a trainer
  -- included); Miscellaneous (2/14, 4/0) and fishing poles (2/20) are anyone's
  WEAPONS = {
    WARRIOR = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 15, 16, 18 }, PALADIN = { 0, 1, 4, 5, 6, 7, 8 },
    HUNTER = { 0, 1, 2, 3, 6, 7, 8, 10, 13, 15, 16, 18 }, ROGUE = { 2, 3, 4, 7, 13, 15, 16, 18 },
    PRIEST = { 4, 10, 15, 19 }, SHAMAN = { 0, 1, 4, 5, 10, 13, 15 }, MAGE = { 7, 10, 15, 19 },
    WARLOCK = { 7, 10, 15, 19 }, DRUID = { 4, 5, 10, 13, 15 },
  },
  ARMOR = {
    WARRIOR = { 1, 2, 3, 4, 6 }, PALADIN = { 1, 2, 3, 4, 6, 7 }, HUNTER = { 1, 2, 3 }, ROGUE = { 1, 2 },
    PRIEST = { 1 }, SHAMAN = { 1, 2, 3, 6, 9 }, MAGE = { 1 }, WARLOCK = { 1 }, DRUID = { 1, 2, 8 },
  },
  -- armor a class wears only from level 40 (mail for hunters and shamans, plate for warriors and
  -- paladins): below 40 it's red but not dead weight, so it gets no mark
  ARMOR_AT_40 = { HUNTER = 3, SHAMAN = 3, WARRIOR = 4, PALADIN = 4 },
  -- profession tools, never sold: fishing poles, Mining Pick, Skinning Knife, Blacksmith Hammer,
  -- Arclight Spanner, Gyromatic Micro-Adjustor, the runed enchanting rods, Philosopher's Stone
  TOOLS = { [6256] = true, [6365] = true, [6366] = true, [6367] = true, [12225] = true, [19022] = true,
    [19970] = true, [25978] = true, [2901] = true, [7005] = true, [5956] = true, [6219] = true, [10498] = true,
    [6218] = true, [6339] = true, [11130] = true, [11145] = true, [16207] = true, [9149] = true },
  KEEP_LOOKS = { INVTYPE_BODY = true, INVTYPE_TABARD = true }, -- shirts and tabards: looks, not gear
  AH_CUT = 0.05,          -- the auction house's cut of a sale
  AH_DEPOSIT = 0.15,      -- the deposit, as a share of the vendor price (lost when it doesn't sell)
  AH_OWNER_POST = true, -- new #115: value a post as the owner posts (lowest buyout - 1c, 2 h; DR.AltMail.Net); false: the market-price formula
  AH_RATIO = 1.5,         -- "AH it" when the AH net is at least 1.5x the vendor price ...
  AH_MIN_GAIN = 2000,     -- ... and at least 20s more: a smaller gain isn't worth the trip and the wait
  QUEST_SEC = 5,          -- the quest-use answer per item is cached this long
}
Live.SELL = SELL

-- #398: id is a fishing pole, and a different pole you own has a higher Fishing bonus (Darkwood replaces Strong).
-- The only pole, and the best one, are not replaced. An unknown bonus is not treated as worse.
function Live:PoleReplaced(id)
  local F = DR.Fishing
  if not (id and F and F.IsPole and F.OwnedPole) then return false end
  local okP, isP = pcall(F.IsPole, id)
  if not (okP and isP) then return false end
  local info = F.POLE_INFO and F.POLE_INFO[id]
  local mine = info and tonumber(info.bonus)
  if not mine then return false end
  local ok, own, best, bonus = pcall(F.OwnedPole)
  if not (ok and own and type(best) == "number" and best ~= id) then return false end
  return (tonumber(bonus) or 0) > mine
end

-- #398: a profession tool stays in the bags (SELL.TOOLS, any fishing pole, ProfPick.IsTool). False when id is a
-- pole a better pole you own replaces: that one may be mailed or sold. Never the only pole, or the best.
function Live:KeepTool(id, classID, sub)
  if not id then return false end
  if classID == nil then classID, sub = itemInstant(id) end
  local tool = SELL.TOOLS[id] or (classID == 2 and sub == 20)
  -- a known non-weapon outside SELL.TOOLS is not a tool (the pick and the knife are in the table; poles are class 2)
  if not tool and classID ~= nil and classID ~= 2 then return false end
  if not tool and DR.ProfPick and DR.ProfPick.IsTool then
    local ok, v = pcall(DR.ProfPick.IsTool, id)
    tool = ok and v == true
  end
  if not tool then return false end
  return not self:PoleReplaced(id)
end

local scanTip
-- #177: a bag or worn item's tooltip lines (a costly call) are kept by its link until your level, talents or skills
-- change, or TIP_MEMO_SEC. Only a full read (more than the name line) is kept.
local tipMemo, tipMemoT = {}, 0
local function tipMemoClear() tipMemo, tipMemoT = {}, GetTime and GetTime() or 0 end
Live.TipMemoClear = tipMemoClear
for _, ev in ipairs({ "PLAYER_LEVEL_UP", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "CHARACTER_POINTS_CHANGED",
  "SKILL_LINES_CHANGED", "TRAINER_CLOSED" }) do
  DR:On(ev, tipMemoClear)
end
-- #386: a spec swap or a talent change: the gear is read again and no held mark outlives it (the role marks follow)
local function specChanged() Live.gearDirty, Live.adviceHold = true, nil end
for _, ev in ipairs({ "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "CHARACTER_POINTS_CHANGED" }) do
  DR:On(ev, specChanged)
end
local tipRead
local function tipLines(kind, a, b, link)
  if type(link) ~= "string" then return tipRead(kind, a, b) end
  local now = GetTime and GetTime() or 0
  if now - tipMemoT > K.TIP_MEMO_SEC then tipMemoClear() end
  local k = kind .. link
  local got = tipMemo[k]
  if got then return got end
  got = tipRead(kind, a, b)
  if #got > 1 then tipMemo[k] = got end
  return got
end
Live.TipLines = tipLines -- #765: Live.Bound reads the Soulbound line from the same memo
function tipRead(kind, a, b)
  local lines = {}
  local api = C_TooltipInfo and (kind == "bag" and C_TooltipInfo.GetBagItem or C_TooltipInfo.GetInventoryItem)
  if api then
    local ok, data = pcall(api, a, b)
    if ok and type(data) == "table" and type(data.lines) == "table" then
      for _, l in ipairs(data.lines) do
        if type(l) == "table" then
          lines[#lines + 1] = { left = okv(l.leftText) and l.leftText or "", right = okv(l.rightText) and l.rightText or "",
            lc = l.leftColor, rc = l.rightColor }
        end
      end
      return lines
    end
  end
  -- hidden GameTooltip, like GearSnapshot
  if not CreateFrame then return lines end
  if not scanTip then
    scanTip = CreateFrame("GameTooltip", "DingRushScanTip", nil, "GameTooltipTemplate")
  end
  if not (scanTip and scanTip.SetOwner) then return lines end
  scanTip:SetOwner(WorldFrame or UIParent, "ANCHOR_NONE")
  scanTip:ClearLines()
  if kind == "bag" then scanTip:SetBagItem(a, b) else scanTip:SetInventoryItem(a, b) end
  for i = 1, scanTip:NumLines() or 0 do
    local L, R = _G["DingRushScanTipTextLeft" .. i], _G["DingRushScanTipTextRight" .. i]
    local lr, lg, lb = L and L:GetTextColor()
    local rr, rg, rb = R and R:GetTextColor()
    lines[#lines + 1] = { left = L and L:GetText() or "", right = R and R:GetText() or "",
      lc = lr and { r = lr, g = lg, b = lb }, rc = rr and { r = rr, g = rg, b = rb } }
  end
  scanTip:Hide()
  return lines
end

local function isRed(c) return type(c) == "table" and (c.r or 0) > 0.9 and (c.g or 1) < 0.2 and (c.b or 1) < 0.2 end
local function stripCodes(t) return (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")) end

-- Naowh Forever lines in an item tooltip, for your spec: "<Spec>: Rank #N for your level" or (#157, GearQuest) "Rank #N for your level": rank;
-- "Not ranked ...": unranked; "#N on your BiS list": bis. Equipped items show only the BiS line, so ranks are cached per itemID from any
-- tooltip read (DingRushLog.live.gearRanks[spec][itemID]). Returns {rank, unranked, bis, red}; nil fields when unsaid.
function Live:ReadRanks(lines, spec, itemID)
  local r = { red = false }
  local specL = spec and spec:lower()
  local anyRankLine = false
  local own -- #157: GearQuest writes your current spec's rank with no "<Spec>:" in front
  for _, l in ipairs(lines) do
    if isRed(l.lc) or isRed(l.rc) then r.red = true end
    local t = stripCodes(l.left or "")
    local n0 = t:match("^%s*Rank #(%d+) for your level")
    if n0 then anyRankLine, own = true, own or tonumber(n0) end
    local s, n = t:match("^%s*(.-):%s*Rank #(%d+) for your level")
    if s then
      anyRankLine = true
      if specL and s:lower() == specL then r.rank = tonumber(n) end
    end
    local s2 = t:match("^%s*(.-):%s*Not ranked for your level")
    if s2 then
      anyRankLine = true
      if specL and s2:lower() == specL then r.unranked = true end
    end
    local nr = t:match("^%s*Not ranked for (.-)%.?%s*$")
    if nr and nr ~= "your level" then
      anyRankLine = true
      if specL and nr:lower() == specL then r.unranked = true end
    end
    local bis = t:match("#(%d+) on your BiS list")
    if bis then r.bis = tonumber(bis) end
  end
  if own then r.rank = own end
  -- Naowh ranked this item for other specs and not yours: unranked for you
  if anyRankLine and not r.rank then r.unranked = true end
  if r.rank then r.unranked = nil end
  -- cache, and fill what this tooltip doesn't say from the cache
  local lg = saved()
  if lg and spec and itemID then
    lg.gearRanks = lg.gearRanks or {}
    local bySpec = lg.gearRanks[spec] or {}
    lg.gearRanks[spec] = bySpec
    local c = bySpec[itemID]
    if r.rank or r.unranked or r.bis then
      c = c or {}
      if r.rank or r.unranked then c.rank, c.unranked = r.rank, r.unranked end
      if r.bis then c.bis = r.bis end
      c.seen = time()
      bySpec[itemID] = c
    end
    if c then
      if not (r.rank or r.unranked) then r.rank, r.unranked = c.rank, c.unranked end
      r.bis = r.bis or c.bis
    end
  end
  return r
end

local function naowh(r) return r.rank ~= nil or r.bis ~= nil or r.unranked == true end

-- #157: the talent tree you have points in ("Retribution"), or nil (no talents, no API).
function Live.ActiveTree()
  local R = DR.RoleWait
  if not (R and R.ActiveTree) then return nil end
  local ok, t = pcall(R.ActiveTree)
  return ok and type(t) == "string" and t ~= "" and t or nil
end

-- The spec the gear advisor reads ranks for: your talents (GearQuest ranks for them too), else the profile's.
function Live:GearSpec()
  return Live.ActiveTree() or (self.route and self.route.spec)
end

-- The stock weights of a class's talent tree in a role; treeRole: the tree's one role, when it has one (#754: any spec)
function Live.SpecWeights(cls, tree, role, treeRole)
  local byTree = tree and type(cls) == "string" and WEIGHTS[cls] and WEIGHTS[cls][tree:lower()]
  if byTree and treeRole == role then return byTree end
  -- #173: a damage caster (warlock, mage, priest; a balance druid or elemental shaman) has no use for a weapon's DPS
  if role == "dps" and (CASTER_DPS[cls] or (tree and CASTER_TREE[tree:lower()])) then return WEIGHTS.caster end
  if role == "healer" then return cls == "PALADIN" and PALADIN_HEALER or HEALER end -- #768: the main spec heals on the same table
  return WEIGHTS[role] or WEIGHTS.tank
end
-- The stat weights and the role they are for: #119 the settings page's role, else #157 the role of the
-- talent tree you have points in (a Ret paladin whose profile says Protection gears as Ret), else the
-- profile's. A tree with its own table (WEIGHTS.PALADIN.retribution) uses it when the role is its role.
local function baseWeights(self)
  local cls = select(2, UnitClass("player"))
  local tree = Live.ActiveTree()
  local R, treeRole = DR.RoleWait, nil
  if tree and R and R.SpecRoles then
    local ok, rs = pcall(R.SpecRoles, cls, tree)
    local n = 0
    for r in pairs(ok and type(rs) == "table" and rs or {}) do n, treeRole = n + 1, r end
    if n ~= 1 then treeRole = nil end -- a Feral druid tanks or deals damage: the profile says which
  end
  local role = (DR.Role and DR.Role(nil)) or treeRole or (DR.Role and DR.Role(self.route)) or "tank"
  return Live.SpecWeights(cls, tree, role, treeRole), role, cls
end
-- #387: the table with the Gear page's tank or healer slider applied, and with the character's own numbers for the
-- main spec (DR.GearSettings) when it chose them
function Live:GearWeightsModel()
  local w, role, cls = baseWeights(self)
  local GS = DR.GearSettings
  return GS and GS.Adjust(w, role) or w, role, cls
end
function Live:GearWeights()
  local w, role, cls = self:GearWeightsModel()
  local GS = DR.GearSettings
  return GS and GS.Own(1) or w, role, cls
end

-- The score of a GetItemStats table at your weights, and the weight of a point of weapon DPS (#159: Nodes.Weapon
-- prices loadouts with it; no DPS weight, the caster's, counts DPS at 1). hybridSP: a point of spell power for a
-- paladin or shaman whose table leaves it out (#159: seals and shocks scale with it); nil for the advisor's score.
function Live:StatScore(stats, hybridSP)
  if type(stats) ~= "table" then return 0, 1 end
  return Live.ScoreAt(stats, hybridSP, self:GearWeights())
end

-- The same score at any weights, role and class (#754: the tooltip scores each spec with it)
function Live.ScoreAt(stats, hybridSP, w, role, cls)
  local paladinTank = role == "tank" and cls == "PALADIN"
  local hybrid = hybridSP and (cls == "PALADIN" or cls == "SHAMAN")
  local score = 0
  for k, v in pairs(stats) do
    if type(v) == "number" then
      local wk = w[k]
      if not wk and paladinTank and k == "ITEM_MOD_SPELL_POWER_SHORT" then wk = 0.6 end -- Forever prot scales with it
      if not wk and hybrid and k == "ITEM_MOD_SPELL_POWER_SHORT" then wk = hybridSP end
      if wk then score = score + wk * v end
    end
  end
  return score, w.ITEM_MOD_DAMAGE_PER_SECOND_SHORT or 1
end

function Live:GearScore(link)
  local f = (C_Item and C_Item.GetItemStats) or GetItemStats
  if not (f and link) then return 0 end
  local ok, stats = pcall(f, link)
  if not ok or type(stats) ~= "table" then return 0 end
  return (self:StatScore(stats))
end

-- Equip and Use lines (procs, on-use stats) as average stats at your weights (#775)
local function effectScore(self, lines)
  local E = DR.GearMath and DR.GearMath.Effects
  if not (E and E.Fold) then return 0 end
  local w, role, cls = self:GearWeights()
  return (Live.ScoreAt(E.Fold({}, lines, role), nil, w, role, cls))
end

-- #753: a weapon's "Chance on hit" line, which the stat score can't see, priced as K.PROC_SHARE of its DPS score;
-- #775: plus the Equip and Use effects
function Live:ProcScore(link, lines)
  local eff = effectScore(self, lines)
  local proc = false
  for _, l in ipairs(lines or {}) do
    if stripCodes(l.left or ""):find("^%s*Chance on hit:") then proc = true break end
  end
  local f = proc and link and ((C_Item and C_Item.GetItemStats) or GetItemStats)
  if not f then return eff end
  local ok, stats = pcall(f, link)
  local dps = ok and type(stats) == "table" and tonumber(stats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT) or 0
  return eff + (dps > 0 and K.PROC_SHARE * (self:StatScore({ ITEM_MOD_DAMAGE_PER_SECOND_SHORT = dps })) or 0)
end

-- One equipped slot's item: link, ranks, score (a proc priced in, #753).
function Live:EquippedEval(slot, spec)
  local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
  if not link then return nil end
  local id = tonumber(link:match("item:(%d+)"))
  local lines = tipLines("inv", "player", slot, link)
  local ranks = self:ReadRanks(lines, spec, id)
  return { slot = slot, link = link, ranks = ranks, score = self:GearScore(link) + self:ProcScore(link, lines), lines = lines }
end

-- the margin a piece must beat what is worn by (#387: the Gear page's, 10% by default)
local function margin()
  local GS = DR.GearSettings
  return GS and GS.Margin() or 1.10
end
Live.GearMargin = margin

-- #132: an identical piece: the same rounded score, rank and BiS place (worded "same as your ...").
local function tied(b, e)
  if not (b and e and b.ranks and e.ranks) then return false end
  return floor(b.score + 0.5) == floor(e.score + 0.5) and b.ranks.rank == e.ranks.rank and b.ranks.bis == e.ranks.bis
end
Live.GearTied = tied

-- Is bag item `b` better than equipped `e`? upgrade, better-or-equal (inside the margin: a tie, #753), reason
local function compare(b, e, spec)
  local tag = spec or "rank"
  if not e then return true, true, "empty slot" end
  local br, er = b.ranks, e.ranks
  local bN, eN = naowh(br), naowh(er)
  local function score()
    -- #111: an upgrade by score must show in the rounded scores it names: a few points of armor on
    -- two stat-less items ("score 0 vs 0") compare nothing, so no tip
    local bs, es = floor(b.score + 0.5), floor(e.score + 0.5)
    local up = bs >= 1 and bs > es and (e.score <= 0 or b.score >= e.score * margin())
    return up, b.score >= e.score and b.score > 0,
      up and format("score %d vs %d, no Naowh rank", bs, es) or nil
  end
  -- #157: a rank or BiS place against an unranked equipped item wins only when the stats agree, within
  -- the margin (the rank knows what the score can't: a proc, a set, the weapon's speed). First Mate
  -- Band (4 Str 5 Sta, rank #24) is no upgrade over Ring of Ruin (4 Str 6 Agi, not ranked) for Ret.
  local function overUnranked(reason)
    if e.score <= 0 or b.score * margin() >= e.score then return true, true, reason end
    return false, b.score >= e.score, nil
  end
  if not bN and not eN then return score() end
  if bN and not eN then
    -- equipped has no Naowh info at all: a ranked or BiS bag item wins, the stats permitting
    if br.rank then return overUnranked(format("%s #%d vs unranked", tag, br.rank)) end
    if br.bis then return overUnranked(format("BiS #%d vs unranked", br.bis)) end
    return false, b.score >= e.score, nil
  end
  if not bN then return false, false, nil end -- equipped is Naowh-known, the bag item isn't
  if br.rank and er.rank then
    if br.rank < er.rank then return true, true, format("%s #%d vs #%d", tag, br.rank, er.rank) end
    return false, br.rank <= er.rank, nil
  end
  if br.rank and er.unranked and not er.bis then return overUnranked(format("%s #%d vs unranked", tag, br.rank)) end
  if er.bis and not br.bis then
    -- the equipped item is on your BiS list: only a better rank than its BiS position beats it
    if br.rank and br.rank < er.bis then return true, true, format("%s #%d vs BiS #%d", tag, br.rank, er.bis) end
    return false, false, nil
  end
  if br.bis and not er.bis then
    if er.rank and er.rank < br.bis then return false, false, nil end
    if er.rank then return true, true, format("BiS #%d vs %s #%d", br.bis, tag, er.rank) end
    return overUnranked(format("BiS #%d vs unranked", br.bis))
  end
  if br.bis and er.bis then
    if br.bis < er.bis then return true, true, format("BiS #%d vs BiS #%d", br.bis, er.bis) end
    return false, br.bis <= er.bis, nil
  end
  if br.rank and er.unranked then return overUnranked(format("%s #%d vs unranked", tag, br.rank)) end
  return false, false, nil -- bag item unranked (or ranked worse) against a Naowh-known equipped item
end

-- #125: a "Held In Off-hand" item with no stats and no Use/Equip effect (a 10 Pound Mud Snapper,
-- a fishing catch): a novelty, nothing to wear for the stats.
function Live:Novelty(link, equipLoc, ranks, lines)
  if equipLoc ~= "INVTYPE_HOLDABLE" or naowh(ranks or {}) then return false end
  local f = (C_Item and C_Item.GetItemStats) or GetItemStats
  local stats
  if f and link then
    local ok, v = pcall(f, link)
    if ok and type(v) == "table" then stats = v end
  end
  for _, v in pairs(stats or {}) do
    if type(v) == "number" and v ~= 0 then return false end
  end
  for _, l in ipairs(lines or {}) do
    local t = stripCodes(l.left or "")
    if t:find("^%s*Use:") or t:find("^%s*Equip:") or t:find("^%s*Chance on hit:") then return false end
  end
  return true
end

-- #125, new #115: why an item the main spec doesn't keep is kept for the character's other spec. GearReview.lua decides
-- (the other spec's stats, and a real upgrade over what that spec would wear from everything you own: worn, bags
-- and bank); this answers from its last scan by item id. nil when there is none.
function Live:OffspecWhy(id)
  local GR = DR.GearReview
  return GR and GR.OffspecWhyOf and GR.OffspecWhyOf(id) or nil
end

-- new #115: the item set a bag piece belongs to, from the set line of its tooltip ("Chain of the Scarlet Crusade
-- (1/4)"): name, pieces worn
local function setOfLines(lines)
  for _, l in ipairs(lines or {}) do
    local name, have = stripCodes(l.left or ""):match("^%s*(.-)%s*%((%d+)/%d+%)%s*$")
    if name and name ~= "" and not name:find("^Rank #") then return name, tonumber(have) or 0 end
  end
  return nil
end

-- #177: timed as "gear: scan" with /dr debug on (the tooltips of the gear in your bags)
local scanGear
function Live:ScanGear(now)
  if DR.Perf then return DR.Perf.Time("gear: scan", scanGear, self, now) end
  return scanGear(self, now)
end
function scanGear(self, now)
  self.gearT = now
  self.gearDirty = false
  local spec = self:GearSpec()
  local eval, best = {}, nil
  local level = UnitLevel("player") or 0
  local eqCache = {}
  local function eq(slot)
    if eqCache[slot] == nil then eqCache[slot] = self:EquippedEval(slot, spec) or false end
    return eqCache[slot] or nil
  end
  local pieces = {} -- new #115: the weapons and armour in the bags, for GearReview.lua
  self.gearRetry = false
  for bag = 0, 4 do
    for slot = 1, numSlots(bag) do
      local info = bagInfo(bag, slot)
      if info then
        local classID, _, equipLoc = itemInstant(info.itemID)
        local slots = (classID == 2 or classID == 4) and EQUIP_SLOTS[equipLoc]
        if slots then
          local link = info.hyperlink
          local key = bag .. ":" .. slot
          local name, _, _, minLevel = itemFull(link or info.itemID)
          local lines = tipLines("bag", bag, slot, link)
          if not name then -- new #115: not loaded yet (after a /reload): ask (3 times at most), look again when it comes
            self.gearRetry = true
            self.gearAsk = self.gearAsk or {}
            local tries = self.gearAsk[info.itemID] or 0
            if tries < 3 then
              self.gearAsk[info.itemID] = tries + 1
              if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, info.itemID) end
            end
          end
          pieces[#pieces + 1] = { key = key, bag = bag, slot = slot, id = info.itemID, link = link, name = name,
            minLevel = minLevel, equipLoc = equipLoc, slots = slots, quality = info.quality, bound = info.isBound,
            lines = lines, classID = classID, info = info }
          local ranks = self:ReadRanks(lines, spec, info.itemID)
          local future = minLevel and minLevel > level or nil
          local usable = not ranks.red and not future
          if usable and C_PlayerInfo and C_PlayerInfo.CanUseItem then
            local ok, can = pcall(C_PlayerInfo.CanUseItem, info.itemID)
            if ok and can == false then usable = false end
          end
          -- #125: what can't be worn is known too (Live:GearSellAdvice): a level to reach, or never
          if not usable then
            eval[key] = { upgrade = false, unusable = true, future = future, unsure = not name or nil,
              red = self.RedWhy(lines, self.SubTypeName(info.itemID)), minLevel = minLevel }
            -- #172: a piece for a level to reach that beats what you wear in its slot then (the stats at your
            -- weights, the weaker of two slots): held for that level (the bank alt keeps it until then)
            local ev = eval[key]
            local cls, sub = itemInstant(info.itemID)
            if future and name and ev.red ~= "other" and self:ClassCanUse(cls, sub) ~= false then
              local sc = self:GearScore(link)
              local worst, worstE
              for _, sl in ipairs(slots) do
                local e = eq(sl)
                local s2 = e and e.score or 0
                if not worst or s2 < worst then worst, worstE = s2, e end
              end
              if sc > 0 and sc > (worst or 0) * margin() then
                ev.later = minLevel
                ev.laterVs = worstE and (itemFull(worstE.link)) or nil -- new #115: what it will beat, by name
              end
            end
          elseif self:Novelty(link, equipLoc, ranks, lines) then
            -- a stat-less "Held In Off-hand" item (a 10 Pound Mud Snapper): no upgrade, even for an empty hand
            eval[key] = { upgrade = false, novelty = true, unsure = not name or nil }
            usable = false
          end
          if usable then
            -- #384: the bag scan decides from the model when it can score the piece (GearModel.Scan, on by
            -- default). Tests of the WEIGHTS fallback set Scan false. Else the WEIGHTS path below.
            local A = DR.GearAdvise
            local M = A and A.Model and A.Model()
            if A and A.Fill and M and M.Scan then
              local e = A.Fill(self, { link = link, lines = lines, name = name, equipLoc = equipLoc,
                id = info.itemID, slots = slots, minLevel = minLevel })
              if e then
                e.set, e.setHave = setOfLines(lines)
                eval[key] = e
                if e.upgrade then
                  local d = e.model and tonumber(e.model.delta) or 0
                  if not best or d > (best.delta or -1) then
                    best = { bag = bag, slot = slot, link = link, name = name or "item", equipSlot = e.into,
                      reason = e.model and e.model.rule, rank = 0, delta = d }
                  end
                end
              end
            end
          end
          if usable and not eval[key] then
            local b = { ranks = ranks, score = self:GearScore(link) + self:ProcScore(link, lines) }
            -- the slot to compare with: the weaker of two (rings, trinkets, a one-hander vs two weapons)
            local target
            if equipLoc == "INVTYPE_WEAPON" then
              local off = eq(17)
              local offLoc = off and select(3, itemInstant(off.link))
              if off and (offLoc == "INVTYPE_WEAPON" or offLoc == "INVTYPE_WEAPONOFFHAND") then target = { 16, 17 }
              else target = { 16 } end
            else
              target = slots
            end
            local up, better, reason, into = false, false, nil, nil
            local tie = false -- #132: no better than an identical piece worn
            local skip, skipWorse = false, false
            if equipLoc == "INVTYPE_2HWEAPON" and eq(17) then
              -- two-hander vs main + off hand: only when both ranks are known
              local m, o = eq(16), eq(17)
              if not (ranks.rank and m and m.ranks.rank and o.ranks.rank) then
                skip = true
                -- new #115: a two-hander that scores no more than the main hand and the off hand together is plainly worse
                skipWorse = m and o and b.score <= m.score + o.score or false
              end
            end
            if not eq(17) and (equipLoc == "INVTYPE_SHIELD" or equipLoc == "INVTYPE_HOLDABLE" or equipLoc == "INVTYPE_WEAPONOFFHAND") then
              -- #665: a two-hander in the main hand fills the off hand: not an empty slot
              local m = eq(16)
              if m and select(3, itemInstant(m.link)) == "INVTYPE_2HWEAPON" then skip, skipWorse = true, true end
            end
            if not skip then
              -- against the weakest of the target slots; an empty slot wins at once
              local weakest
              for _, sl in ipairs(target) do
                local e = eq(sl)
                -- #125: an empty slot wins at once, but only for an item that adds something for you
                if not e and b.score <= 0 and not naowh(ranks) then break end
                local u, bt, why = compare(b, e, spec)
                if bt and not u and e and tied(b, e) then bt, tie = false, true end -- (#132: the tie is not "better")
                if bt then better = true end
                if not e then up, reason, into = true, why, sl break end
                local weak = (e.ranks.rank and -e.ranks.rank or -1000) * 10000 + e.score
                if u and (not weakest or weak < weakest) then weakest, up, reason, into = weak, true, why, sl end
              end
            end
            local e = { upgrade = up, unsure = ((skip and not skipWorse) or not name) or nil, minLevel = minLevel }
            e.set, e.setHave = setOfLines(lines)
            if tie and not better and not up then e.same = true end -- #132: the wording says "same as your ..."
            if better and not up then e.tie = true end -- #753: inside the margin: the worn one stays, this one is sold
            -- #125: not kept for this spec: kept for the other one (GearReview.Scan fills e.off after the scan)
            if not up then
              -- new #40: what it lost to, for the sale reasons: the weaker worn item of its slots, both scores,
              -- ranks and item levels
              local vs
              for _, sl in ipairs(target) do
                local w = eq(sl)
                if w and (not vs or w.score < vs.score) then vs = w end
              end
              local _, _, ilvl = itemFull(link or info.itemID)
              e.cmp = { score = b.score, rank = ranks.rank, ilvl = ilvl, spec = spec, req = minLevel, same = e.same, tie = e.tie }
              if vs then
                local vn, _, vl, vreq = itemFull(vs.link)
                e.cmp.vs = { slot = vs.slot, name = vn, score = vs.score, rank = vs.ranks and vs.ranks.rank, ilvl = vl, req = vreq }
                if skipWorse then -- the main hand and the off hand together are what a two-hander replaces
                  local o = eq(17)
                  e.cmp.vs.score = vs.score + (o and o.score or 0)
                end
              end
            end
            eval[key] = e
            if up then
              local rank = ranks.rank or 99
              if not best or rank < best.rank then
                best = { bag = bag, slot = slot, link = link, name = name or "item", equipSlot = into,
                  reason = reason, rank = rank }
              end
            end
          end
        end
      end
    end
  end
  self.gearEval = eval
  local seen = {} -- #844: the gear read, by place (Live:GearStale)
  for _, p in ipairs(pieces) do seen[p.bag * 1000 + p.slot] = p.link or p.id end
  self.gearSeen, self.gearBags = seen, nil
  if best then best.rank = nil end
  self.gearOffer = best
  -- new #115: the review of everything you own (the other spec's keeps, the surplus soulbound copies, the sets)
  local GR = DR.GearReview
  if GR and GR.Scan then
    local okG, errG = pcall(GR.Scan, self, pieces, eq, eval, level)
    if not okG then DR:Error("gear review", errG) end
  end
  local MS = DR.MountSwap -- #776: the mount trinket and the one it swapped out: kept, never offered
  if MS then MS.Guard(self, eval, pieces) end
end

-- an item that was not loaded when the gear was last read is loaded now: read it again
DR:On("GET_ITEM_INFO_RECEIVED", function(_, itemID)
  local ask = Live.gearAsk
  if ask and ask[tonumber(itemID) or -1] then Live.gearDirty = true end
end)

-- Any item tooltip you look at (mouseover, links) feeds the Naowh rank cache.
function Live:HookItemTooltips()
  local TDP = _G.TooltipDataProcessor
  local types = Enum and Enum.TooltipDataType
  if self.itemHooked or not (TDP and TDP.AddTooltipPostCall and types and types.Item) then return end
  self.itemHooked = true
  TDP.AddTooltipPostCall(types.Item, DR.Safe("live item tooltip", function(tt, data)
    local spec = Live:GearSpec()
    if not (spec and type(data) == "table" and type(data.lines) == "table") then return end
    local id = okv(data.id) and data.id or nil
    if type(id) ~= "number" then return end
    local lines = {}
    for _, l in ipairs(data.lines) do
      if type(l) == "table" then
        lines[#lines + 1] = { left = okv(l.leftText) and l.leftText or "", right = okv(l.rightText) and l.rightText or "" }
      end
    end
    Live:ReadRanks(lines, spec, id)
    local A = DR.GearAdvise
    if A and A.Hover and A.Model and A.Model() and not inCombat() then A.Hover(Live, tt, id, lines) end
    if DR.GearTip and not inCombat() then DR.GearTip.Paint(tt, id, lines) end
  end))
end

-- {bag, slot, link, name, equipSlot (inventory slot id), reason} or nil
function Live:GearOffer()
  return self.gearOffer
end

-- #844: a bag update reads the gear again only when a piece of gear came, went or moved (junk and loot do not)
local function bagLink(bag, slot)
  local C = C_Container
  local f = C and C.GetContainerItemLink or _G.GetContainerItemLink
  if f then return f(bag, slot) end
  local info = bagInfo(bag, slot)
  return info and info.hyperlink
end
local function gearMoved(self)
  local seen = self.gearSeen
  if not seen then return true end
  local n = 0
  for bag = 0, 4 do
    for slot = 1, numSlots(bag) do
      local k, link = bag * 1000 + slot, bagLink(bag, slot)
      local was = seen[k]
      if was then
        n = n + 1
        if link ~= was and not (type(was) == "number" and link) then return true end
      elseif link then
        local classID, _, equipLoc = itemInstant(link)
        if (classID == 2 or classID == 4) and EQUIP_SLOTS[equipLoc] then return true end
      end
    end
  end
  for _ in pairs(seen) do n = n - 1 end
  return n ~= 0
end
function Live:GearStale()
  if self.gearDirty ~= false then return true end
  if not self.gearBags then return false end
  if gearMoved(self) then self.gearDirty = true return true end
  self.gearBags = nil
  return false
end

function Live:TickGear(out, now)
  if inCombat() then return end
  if self:GearStale() or (self.gearT and now - self.gearT > 60) then
    if not self.gearT or now - self.gearT >= K.GEAR_THROTTLE then self:ScanGear(now) end
  end
  local g = self.gearOffer
  if g then
    out[#out + 1] = { text = format("Equip %s (%s)", g.name, g.reason), c = COLOR.gather, prio = 62 }
  end
end

-- #753: an item the gear advisor wants kept: an upgrade, or a piece of a set you are collecting. A tie is sold.
function Live:KeepGear(bag, slot)
  local e = self.gearEval and self.gearEval[bag .. ":" .. slot]
  -- (new #115: a piece of a set you are collecting is kept, so no profile's mail category takes it)
  local GRk = DR.GearReview
  if e and GRk and GRk.SetKeep and GRk.SetKeep(e) then return true end
  if e and e.mountSwap then return true end -- #776: a mount trinket, or the trinket swapped out for one
  return e and e.upgrade or false
end

-- #153: the locals the later parts of Live use (each re-localizes them from Live._)
Live._.EQUIP_SLOTS, Live._.SELL, Live._.isRed, Live._.stripCodes = EQUIP_SLOTS, SELL, isRed, stripCodes
Live._.tied, Live._.compare = tied, compare
