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
local EQUIP_SLOTS = DR.Names.LOC_SLOTS
Live.EQUIP_SLOTS = EQUIP_SLOTS -- new #115: GearReview.lua
-- #1047: DR.GearAdvise decides from DR.GearModel; where it cannot read a piece, weights worked out from it stand in
-- (gear/StandIn.lua).
-- #261: registered as LiveGear (the upgrade margin is the Gear page's setting, #387)
local K = { GEAR_THROTTLE = 2, TIP_MEMO_SEC = 60, PROC_SHARE = 0.1 }
Live.GearK = K
-- #965: crit and hit are one stat for melee and spells; a table that lists both counts the point once
local PLAIN_OF = { [DR.Names.KEY.spell_hit] = DR.Names.KEY.hit, [DR.Names.KEY.spell_crit] = DR.Names.KEY.crit }
local function once(stats, w, k, v)
  local both = PLAIN_OF[k]
  return both and w[both] and math.max(0, v - (tonumber(stats[both]) or 0)) or v
end
-- #1290: a healer's stats with spell power's healing in them once: the healing a piece lists is what is left past its
-- spell power, or, where the weights pay healing more (a player's own), all of it is healing. The same for damage done.
local SP, HEAL = DR.Names.KEY.sp, DR.Names.KEY.healing
local HEAL_LONG, DAMAGE = HEAL:gsub("_SHORT$", ""), {} -- (DAMAGE: spell power's older keys, damage alone)
for k, stat in pairs(DR.Names.API) do if stat == "sp" and k ~= SP then DAMAGE[#DAMAGE + 1] = k end end
function Live.HealerStats(stats, w)
  local sp = tonumber(stats[SP]) or 0
  if sp <= 0 and not (stats[HEAL] and stats[HEAL_LONG]) then return stats end
  local heal = math.max(tonumber(stats[HEAL]) or 0, tonumber(stats[HEAL_LONG]) or 0)
  local out = {}
  for k, v in pairs(stats) do out[k] = v end
  for _, k in ipairs(DAMAGE) do if out[k] and sp > 0 then out[k] = math.max(0, out[k] - sp) end end
  out[HEAL_LONG] = nil
  if (w[SP] or 0) >= (w[HEAL] or 0) then out[HEAL] = heal > sp and heal - sp or nil
  else out[SP], out[HEAL] = nil, math.max(heal, sp) end
  return out
end

-- #125: selling gear and goods nothing needs (Live:GearSellAdvice, Live:QuestUse). One table: the
-- main chunk is near Lua's 200-locals limit.
local SELL = {
  -- armor (classID 4) subclasses a class can ever use; Miscellaneous (4/0) is anyone's. Weapons: gear/ClassUse.lua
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
  local api = C_TooltipInfo and (kind == "bag" and C_TooltipInfo.GetBagItem
    or kind == "link" and C_TooltipInfo.GetHyperlink or C_TooltipInfo.GetInventoryItem)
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
  if kind == "bag" then scanTip:SetBagItem(a, b) elseif kind == "link" then scanTip:SetHyperlink(a) else scanTip:SetInventoryItem(a, b) end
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

-- #1415: the talent tree of the main gear set: the picked leveling build's, else the one you have points in, or nil
function Live.MainTree()
  local pick = DR.GearBuild and DR.GearBuild.Pick()
  return pick and pick.tree or Live.ActiveTree()
end

-- The spec the gear advisor reads ranks for: your build or talents (GearQuest ranks for them too), else the profile's.
function Live:GearSpec()
  return Live.MainTree() or (self.route and self.route.spec)
end

-- #1047: the model's weights of a talent tree in a role, as a weights table; an empty one without the class's gear data.
-- set: a kept set's (a tank's or a healer's scores its role, whatever the main spec is scored for)
local NONE = {}
function Live.ModelWeights(tree, role, set)
  local S = DR.GearStandIn
  return S and S.For(tree, role, set) or NONE
end
-- The talent tree the stat weights are for and its role: the tree's own with dual spec or when it is a role set in the
-- settings (#1289), else the settings page's (#119), else the tree's (#157: Ret over a Protection profile), else the
-- profile's, else its spec's, else damage (#1408). A picked leveling build says both, whatever you queue as (#1415).
local function oneRole(cls, tree)
  local R, role, n = DR.RoleWait, nil, 0
  local ok, rs = pcall(function() return tree and R and R.SpecRoles and R.SpecRoles(cls, tree) end)
  for r in pairs(ok and type(rs) == "table" and rs or {}) do n, role = n + 1, r end
  return n == 1 and role or nil -- a Feral druid tanks or deals damage: the profile says which
end
function Live:GearRole()
  local cls = select(2, UnitClass("player"))
  local pick = DR.GearBuild and DR.GearBuild.Pick()
  if pick then return pick.tree, pick.role, cls end
  local tree = Live.ActiveTree()
  local treeRole = oneRole(cls, tree)
  local set = treeRole and DR.Roles and DR.Roles()
  local inUse = treeRole and ((set and set[treeRole]) or DR.Talents.Groups() >= 2) and treeRole or nil
  local role = inUse or (DR.Role and DR.Role(nil)) or treeRole or (DR.Role and DR.Role(self.route))
    or oneRole(cls, self.route and self.route.spec) or "dps"
  return tree or (self.route and self.route.spec), role, cls
end
local function baseWeights(self)
  local tree, role, cls = self:GearRole()
  return Live.ModelWeights(tree, role), role, cls
end
-- The worked-out weights (the Gear page's sliders are in the model), and the character's own numbers for the main spec
-- (DR.GearSettings) when it chose them
function Live:GearWeightsModel() return baseWeights(self) end
function Live:GearWeights()
  local GS = DR.GearSettings
  local w, role, cls = baseWeights(self)
  return GS and GS.Own(1) or w, role, cls
end
-- false: no weights to score with (the class's gear data is not there): nothing is judged by points then
function Live:HasWeights() return next((self:GearWeights())) ~= nil end

-- The score of a GetItemStats table at your weights, and the weight of a point of weapon DPS (#159: Nodes.Weapon
-- prices loadouts with it; no DPS weight, the caster's, counts DPS at 1)
function Live:StatScore(stats)
  if type(stats) ~= "table" then return 0, 1 end
  return Live.ScoreAt(stats, self:GearWeights())
end

-- The same score at any weights, role and class
function Live.ScoreAt(stats, w, role, cls)
  local E = DR.GearMath and DR.GearMath.Effects
  if role == "healer" then stats = Live.HealerStats(stats, w) end
  local score = 0
  for k, v in pairs(stats) do
    if type(v) == "number" then
      local wk = w[k]
      if not wk and E and E.SchoolWeight then -- #898 B1: one school's spell damage
        wk = E.SchoolWeight(k, w.ITEM_MOD_SPELL_POWER_SHORT, cls, role)
      end
      if wk then score = score + wk * once(stats, w, k, v) end
    end
  end
  return score, w.ITEM_MOD_DAMAGE_PER_SECOND_SHORT or 1
end

function Live:GearScore(link)
  return (self:StatScore(DR.ItemStats(link)))
end

-- Equip and Use lines (procs, on-use stats) and suffix stats the link lacks (#898) at your weights (#775)
local function effectScore(self, lines, link)
  local E = DR.GearMath and DR.GearMath.Effects
  if not (E and E.Fold) then return 0 end
  local w, role, cls = self:GearWeights()
  local st = DR.ItemStats(link) or {}
  return Live.ScoreAt(E.Fold(st, lines, role), w, role, cls) - Live.ScoreAt(st, w, role, cls)
end

-- #775: the Equip, Use and Chance on hit lines the model reads, as stats; #753: a "Chance on hit" line it can't
-- read (#893: none it prices) is K.PROC_SHARE of the weapon's DPS score
function Live:ProcScore(link, lines)
  local eff = effectScore(self, lines, link)
  local E = DR.GearMath and DR.GearMath.Effects
  local _, role = self:GearWeights()
  local proc = false
  for _, l in ipairs(lines or {}) do
    local text = stripCodes(l.left or "")
    if text:find("^%s*Chance on hit:") and not (E and E.Fold and next(E.Fold({}, { text }, role))) then
      proc = true
      break
    end
  end
  if not (proc and link) then return eff end
  local stats = DR.ItemStats(link)
  local dps = stats and tonumber(stats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT) or 0
  return eff + (dps > 0 and K.PROC_SHARE * (self:StatScore({ ITEM_MOD_DAMAGE_PER_SECOND_SHORT = dps })) or 0)
end

-- One equipped slot's item: link, ranks, lines, score (a proc priced in, #753), which is worked out when it is first read
-- (#1047: the model's own path never asks for the stand-in weights)
local LAZY = { __index = function(e, k)
  if k ~= "score" then return nil end
  local v = Live:GearScore(e.link) + Live:ProcScore(e.link, e.lines)
  rawset(e, "score", v)
  return v
end }
function Live:EquippedEval(slot, spec)
  local link, off = DR.WornLink(slot)
  if not link then return nil end
  local id = tonumber(link:match("item:(%d+)"))
  local lines = off and tipLines("link", link, nil, link) or tipLines("inv", "player", slot, link) -- #1048
  local ranks = self:ReadRanks(lines, spec, id)
  return setmetatable({ slot = slot, link = link, ranks = ranks, lines = lines }, LAZY)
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
  for _, v in pairs(DR.ItemStats(link) or {}) do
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


-- an item that was not loaded when the gear was last read is loaded now: read it again
DR:On("GET_ITEM_INFO_RECEIVED", function(_, itemID)
  local ask = Live.gearAsk
  if ask and ask[tonumber(itemID) or -1] then Live.gearDirty = true end
end)

-- Any item tooltip you look at (mouseover, links) feeds the Naowh rank cache; gear/Tip.lua's Hover draws the block.
function Live:HookItemTooltips()
  local TDP = _G.TooltipDataProcessor
  local types = Enum and Enum.TooltipDataType
  if self.itemHooked or not (TDP and TDP.AddTooltipPostCall and types and types.Item) then return end
  self.itemHooked = true
  TDP.AddTooltipPostCall(types.Item, DR.Safe("live item tooltip", function(tt, data)
    if DR.GearTip then DR.GearTip.Hover(Live, tt, data) end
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
  if self.gearJob or self.gearDirty ~= false then return true end -- (#1012: a scan in slices has not landed yet)
  if not self.gearBags then return false end
  if gearMoved(self) then self.gearDirty = true return true end
  self.gearBags = nil
  return false
end


-- #753: an item the gear advisor wants kept: an upgrade, or a piece of a set you are collecting. A tie is sold.
function Live:KeepGear(bag, slot)
  local e = self.gearEval and self.gearEval[bag .. ":" .. slot]
  -- (new #115: a piece of a set you are collecting is kept, so no profile's mail category takes it)
  local GRk = DR.GearReview
  if e and GRk and GRk.SetKeep and GRk.SetKeep(e) then return true end
  if e and e.mountSwap then return true end -- #776: a mount trinket, or the trinket swapped out for one
  local info = e and bagInfo(bag, slot)
  if info and self:QuestKeep(info.itemID) then return true end -- #936: gear a quest wants is not mailed away
  return e and e.upgrade or false
end

-- #153: the locals the later parts of Live use (each re-localizes them from Live._)
Live._.EQUIP_SLOTS, Live._.SELL, Live._.isRed, Live._.stripCodes = EQUIP_SLOTS, SELL, isRed, stripCodes
Live._.tied, Live._.compare = tied, compare
Live._.tipLines, Live._.naowh, Live._.margin, Live._.setOfLines = tipLines, naowh, margin, setOfLines
