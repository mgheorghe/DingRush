-- Live gear weights (#383): the character's sheet, both specs, and a sliced bag scan.
local _, DR = ...
local M = DR.GearMath
M.Live = { SCAN_PER = 16, DELAY = 1 }
local G = M._
G.linkCache = G.linkCache or {}

local STAT_KEY = {
  ITEM_MOD_STRENGTH_SHORT = "str", ITEM_MOD_AGILITY_SHORT = "agi", ITEM_MOD_STAMINA_SHORT = "sta",
  ITEM_MOD_INTELLECT_SHORT = "int", ITEM_MOD_SPIRIT_SHORT = "spi",
  ITEM_MOD_ATTACK_POWER_SHORT = "ap", ITEM_MOD_RANGED_ATTACK_POWER_SHORT = "rap",
  ITEM_MOD_SPELL_POWER_SHORT = "sp", ITEM_MOD_SPELL_HEALING_DONE_SHORT = "healing",
  ITEM_MOD_CRIT_RATING_SHORT = "crit", ITEM_MOD_HIT_RATING_SHORT = "hit",
  ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = "defense", ITEM_MOD_DODGE_RATING_SHORT = "dodge",
  ITEM_MOD_PARRY_RATING_SHORT = "parry", ITEM_MOD_BLOCK_RATING_SHORT = "block",
  ITEM_MOD_BLOCK_VALUE_SHORT = "block_value", ITEM_MOD_MANA_REGENERATION_SHORT = "mp5",
  RESISTANCE0_NAME = "armor", ITEM_MOD_DAMAGE_PER_SECOND_SHORT = "weapon_dps",
}
local SKILL = {
  sword = "sword", axe = "axe", mace = "mace", dagger = "dagger", fist = "fist",
  polearm = "polearm", staff = "staff", bow = "bow", gun = "gun", crossbow = "crossbow", wand = "wand",
}
local TWO_HAND = { polearm = true, staff = true }
-- The same slot names Advise.Read uses, so wearing a piece replaces that slot and not the rest of the set.
local INV_SLOT = {
  [1] = "head", [2] = "neck", [3] = "shoulder", [5] = "chest", [6] = "waist", [7] = "legs",
  [8] = "feet", [9] = "wrist", [10] = "hands", [11] = "finger", [12] = "finger", [13] = "trinket",
  [14] = "trinket", [15] = "cloak", [16] = "mainhand", [17] = "offhand", [18] = "ranged",
}

local function plain(v)
  if DR.Plain then return DR.Plain(v) end
  return v
end

local function combat()
  return type(InCombatLockdown) == "function" and InCombatLockdown()
end

local function strip(s)
  s = tostring(s or "")
  s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  return s
end

local function lineText(row)
  if type(row) == "string" then return row, "" end
  if type(row) ~= "table" then return "", "" end
  return strip(row.left or row.leftText or ""), strip(row.right or row.rightText or "")
end

local function statName(key)
  if STAT_KEY[key] then return STAT_KEY[key] end
  for name, stat in pairs(STAT_KEY) do
    if _G[name] == key then return stat end
  end
end

function M.ClearCache()
  G.linkCache = {}
  G.scanCursor = nil
end

function M.ReadItem(link, stats, lines, slot)
  local item = { slot = slot or "gear", src = "game", link = link, stats = {} }
  for key, value in pairs(stats or {}) do
    local stat = statName(key)
    local n = tonumber(value)
    if stat == "armor" and n then item.armor = (item.armor or 0) + n
    elseif stat == "block_value" and n then item.block_value = (item.block_value or 0) + n
    elseif stat == "weapon_dps" and n then item._dps = n
    elseif stat and n then item.stats[stat] = (item.stats[stat] or 0) + n end
  end
  local speed, dps, minD, maxD, skill, hands, proc
  for _, row in ipairs(lines or {}) do
    local left, right = lineText(row)
    speed = speed or tonumber(right:match("^%s*Speed%s+(%d+%.?%d*)") or left:match("^%s*Speed%s+(%d+%.?%d*)"))
    dps = dps or tonumber(left:match("%((%d+%.?%d*)%s+damage per second%)"))
    local lo, hi = left:match("(%d+)%s*%-%s*(%d+)%s*[Dd]amage")
    if lo then minD, maxD = tonumber(lo), tonumber(hi) end
    local low = left:lower()
    if low:find("two%-hand", 1, false) or low:find("two hand", 1, true) then hands = "2h" end
    for word, name in pairs(SKILL) do
      if low:find(word, 1, true) then skill = name end
    end
    if low == "shield" or low:find("^shield%s") then item.shield = true end
    local pmin, pmax, school = left:match("[Cc]hance on hit:%s*(%d+)%s*to%s*(%d+)%s*(%a+)")
    if pmin then
      proc = { name = "Proc", min = tonumber(pmin), max = tonumber(pmax), school = school:lower(), src = "game" }
      if low:find("mechanical", 1, true) and (low:find("2x", 1, true) or low:find("twice", 1, true)) then
        proc.vs = { mechanical = 2 }
      end
    end
    local on = low:find("every time you block", 1, true) and "block" or (low:find("when struck", 1, true) and "struck")
    local dlo, dhi, dsch = left:match("(%d+)%s+to%s+(%d+)%s+(%a+)%s+[Dd]amage")
    if on and dlo then -- #775: priced by blocks or hits taken a second
      proc = { name = "Proc", min = tonumber(dlo), max = tonumber(dhi), school = dsch:lower(), src = "game", on = on,
        chance = tonumber(low:match("(%d+%.?%d*)%%%s+chance")) }
    end
  end
  if hands == "2h" or (skill and TWO_HAND[skill]) then item.hands = "2h" end
  dps = dps or item._dps
  if speed and speed > 0 then
    local avg
    if dps then avg = dps * speed
    elseif minD and maxD then avg = (minD + maxD) / 2; dps = avg / speed end
    item.weapon = { speed = speed, dps = dps, min = minD or (avg and avg * 0.85), max = maxD or (avg and avg * 1.15),
      skill = skill or "sword" }
  end
  item._dps = nil
  if proc then item.proc = proc end
  item.effects = M.Effects.Read(lines) -- Use and Equip lines (#693)
  if not next(item.stats) then item.stats = nil end
  return item
end

function M.CacheItem(link, stats, lines, slot)
  if not link then return nil end
  local hit = G.linkCache[link]
  if hit then return hit end
  local item = M.ReadItem(link, stats, lines, slot)
  G.linkCache[link] = item
  return item
end

local function itemStats(link)
  local f = type(C_Item) == "table" and C_Item.GetItemStats or _G.GetItemStats
  if type(f) ~= "function" or not link then return nil end
  local ok, stats = pcall(f, link)
  if ok and type(stats) == "table" then return stats end
end

local function tipRows(data)
  if type(data) ~= "table" then return nil end
  return data.lines or data
end

local function bagLines(bag, slot)
  local T = C_TooltipInfo
  if type(T) ~= "table" or type(T.GetBagItem) ~= "function" then return nil end
  local ok, data = pcall(T.GetBagItem, bag, slot)
  if ok then return tipRows(data) end
end

local function invLines(slot)
  local T = C_TooltipInfo
  if type(T) ~= "table" or type(T.GetInventoryItem) ~= "function" then return nil end
  local ok, data = pcall(T.GetInventoryItem, "player", slot)
  if ok then return tipRows(data) end
end

local function numSlots(bag)
  local C = C_Container
  local f = type(C) == "table" and C.GetContainerNumSlots or _G.GetContainerNumSlots
  if type(f) ~= "function" then return 0 end
  local ok, n = pcall(f, bag)
  return ok and tonumber(n) or 0
end

local function bagLink(bag, slot)
  local C = C_Container
  if type(C) == "table" and type(C.GetContainerItemInfo) == "function" then
    local ok, info = pcall(C.GetContainerItemInfo, bag, slot)
    if ok and type(info) == "table" then return info.hyperlink end
  end
  if type(GetContainerItemLink) == "function" then
    local ok, link = pcall(GetContainerItemLink, bag, slot)
    if ok then return link end
  end
end

-- #844: only gear is read (a junk or reagent link costs no tooltip)
local function wearable(link)
  local f = type(C_Item) == "table" and C_Item.GetItemInfoInstant or _G.GetItemInfoInstant
  if type(f) ~= "function" then return true end
  local ok, _, _, _, loc, _, cls = pcall(f, link)
  if not ok then return true end
  return (cls == 2 or cls == 4) and type(loc) == "string" and loc ~= "" and loc ~= "INVTYPE_NON_EQUIP_IGNORE"
end

function M.ScanBags()
  if combat() then return nil end
  local per = tonumber(M.Live.SCAN_PER) or 16
  G.scanCursor = G.scanCursor or { bag = 0, slot = 1 }
  local cur, reads = G.scanCursor, 0
  while reads < per and cur.bag <= 4 do
    local n = numSlots(cur.bag)
    if cur.slot > n then
      cur.bag, cur.slot = cur.bag + 1, 1
    else
      local link = bagLink(cur.bag, cur.slot)
      if link and not G.linkCache[link] and wearable(link) then
        M.CacheItem(link, itemStats(link), bagLines(cur.bag, cur.slot), "gear")
        reads = reads + 1
      end
      cur.slot = cur.slot + 1
    end
  end
  if cur.bag > 4 then G.scanCursor = { bag = 0, slot = 1 } end
  return reads
end

local function worn()
  local items = {}
  if type(GetInventoryItemLink) ~= "function" then return items end
  for slot = 1, 18 do
    local ok, link = pcall(GetInventoryItemLink, "player", slot)
    if ok and link then
      local where = INV_SLOT[slot]
      if where then
        local item = G.linkCache[link]
        if not item then item = M.CacheItem(link, itemStats(link), invLines(slot), where) end
        if item then
          item = G.copy(item)
          item.slot = where
          if slot == 17 and item.shield then item.slot = "offhand" end
          items[#items + 1] = item
        end
      end
    end
  end
  return items
end

local function hasWeapon(items)
  for _, it in ipairs(items) do if it.weapon then return true end end
end

local function withWeapon(items, class, spec, level)
  if hasWeapon(items) then return items end
  local defs = M.DefaultItems({ class = class, spec = spec, level = level })
  for _, it in ipairs(defs) do
    if it.weapon then items[#items + 1] = it end
  end
  return items
end

local function tabInfo(tab, group) return DR.Talents.Tab(tab, group) end

local function talentRanks(group) return DR.Talents.Ranks(group) end

local function matchSpec(doc, tab)
  if type(tab) ~= "string" then return nil end
  local want = tab:lower():gsub("[%s%-_]+", "")
  for _, name in ipairs(doc.spec_order or {}) do
    local n = name:lower():gsub("[%s%-_]+", "")
    if n == want or want:find(n, 1, true) then return name end
  end
end

local function groups(doc)
  if type(GetTalentTabInfo) ~= "function" then
    return { { group = 1, spec = (doc.spec_order or {})[1], talents = {} } }
  end
  local nGroups = 1
  if type(GetNumTalentGroups) == "function" then nGroups = tonumber(GetNumTalentGroups()) or 1
  elseif type(GetNumSpecGroups) == "function" then nGroups = tonumber(GetNumSpecGroups()) or 1 end
  nGroups = math.max(1, math.min(2, nGroups))
  local tabs = tonumber(type(GetNumTalentTabs) == "function" and GetNumTalentTabs()) or 3
  local out = {}
  for g = 1, nGroups do
    local best, pts = nil, 0
    for tab = 1, math.min(tabs, 4) do
      local name, p = tabInfo(tab, g)
      if name and p > pts then best, pts = name, p end
    end
    if best and pts > 0 then
      out[#out + 1] = { group = g, spec = matchSpec(doc, best), talents = talentRanks(g), points = pts }
    else
      out[#out + 1] = { group = g, spec = nil, talents = {}, points = 0 }
    end
  end
  return out
end

local function liveSheet()
  if type(UnitStat) ~= "function" then return nil end
  local map = { str = 1, agi = 2, sta = 3, int = 4, spi = 5 }
  local stats = {}
  local live = { stats = stats }
  for stat, i in pairs(map) do
    local _, v = UnitStat("player", i)
    v = DR.Plain(v)
    if type(v) == "number" then stats[stat] = v end
  end
  if type(UnitAttackPower) == "function" then
    local base, pos, neg = UnitAttackPower("player")
    base, pos, neg = DR.Plain(base), DR.Plain(pos), DR.Plain(neg)
    if type(base) == "number" then live.ap = base + (tonumber(pos) or 0) + (tonumber(neg) or 0) end
  end
  if type(UnitHealthMax) == "function" then
    local h = DR.Plain(UnitHealthMax("player"))
    if type(h) == "number" then live.health = h end
  end
  if type(UnitArmor) == "function" then
    local base, eff = UnitArmor("player")
    base, eff = DR.Plain(base), DR.Plain(eff)
    local n = type(eff) == "number" and eff or base
    if type(n) == "number" then live.armor = n end
  end
  if type(GetCritChance) == "function" then
    local n = GetCritChance()
    if type(n) == "number" then live.melee_crit = n end
  end
  if type(GetSpellCritChance) == "function" then
    local n = GetSpellCritChance(2)
    if type(n) == "number" then live.spell_crit = n end
  end
  if type(GetDodgeChance) == "function" then
    local n = GetDodgeChance()
    if type(n) == "number" then live.dodge = n end
  end
  if type(UnitDefense) == "function" then
    local base, mod = UnitDefense("player")
    if type(base) == "number" then live.defense = base + (tonumber(mod) or 0) end
  end
  return live
end

M.Sheet = liveSheet -- shared with core/RecorderStats.lua (#495)

local function fmt(n)
  n = tonumber(n) or 0
  local a = math.abs(n)
  if a == 0 then return "0" end
  if a >= 100 then return string.format("%.2f", n) end
  if a >= 1 then return string.format("%.4f", n) end
  return string.format("%.6f", n)
end

local function join(list, weights)
  if not list or #list == 0 then return "-" end
  local parts = {}
  for _, stat in ipairs(list) do
    parts[#parts + 1] = stat .. " " .. fmt(weights[stat])
  end
  return table.concat(parts, ", ")
end

function M.WeightsCommand()
  if combat() then
    DR.Print("gear weights: not while in combat")
    return
  end
  M.ScanBags()
  local _, class = UnitClass("player")
  class = plain(class)
  local _, race = UnitRace("player")
  race = plain(race)
  local level = type(UnitLevel) == "function" and UnitLevel("player") or 1
  local ok, err = pcall(function()
    local doc = M.Ensure(class)
    local live = liveSheet()
    local items = worn()
    if #items == 0 and not live then items = nil end
    for _, g in ipairs(groups(doc)) do
      if not g.spec then
        DR.Print(string.format("spec %d: no talent points", g.group))
      else
        local use = items and G.copy(items) or nil
        if use and not hasWeapon(use) then withWeapon(use, class, g.spec, level) end
        local char = M.Character(race, class, g.spec, level, {
          items = use, talents = g.talents, live = live, defaults = use == nil,
        })
        local done = M.Report(char)
        DR.Print(string.format("%s (spec %d) level %d purpose %s", g.spec, g.group, char.level, done.purpose))
        DR.Print("main: " .. join(done.main, done.weights))
        DR.Print("secondary: " .. join(done.secondary, done.weights))
      end
    end
  end)
  if not ok then DR.Print("gear weights: " .. tostring(err)) end
end

local prev = DR.commands and DR.commands.gear
DR.commands = DR.commands or {}
function DR.commands.gear(rest)
  if type(rest) == "string" and rest:lower():match("^%s*weights") then return M.WeightsCommand() end
  if prev then return prev(rest) end
end

if DR.On then
  local function clear() M.ClearCache() end
  for _, ev in ipairs({ "PLAYER_LEVEL_UP", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED",
    "CHARACTER_POINTS_CHANGED" }) do
    DR:On(ev, clear)
  end
  local function slice()
    G.bagDue = nil
    if not combat() then M.ScanBags() end
  end
  -- #844: a loot burst is one slice M.Live.DELAY s after its first bag update, not one per update
  local function soon()
    if G.bagDue or not (C_Timer and C_Timer.After) then return end
    G.bagDue = true
    C_Timer.After(tonumber(M.Live.DELAY) or 1, DR.Safe and DR.Safe("gear bag slice", slice) or slice)
  end
  DR:On("BAG_UPDATE_DELAYED", soon)
  DR:On("PLAYER_REGEN_ENABLED", soon)
end

-- What #384's advisor calls. Compare and Loadout wear the piece in this model; Kept is both talent sets.
-- Scan: the bag scan (Equip X) uses this model; false keeps the WEIGHTS fallback for a test or an opt-out.
local GM = { Scan = true }
DR.GearModel = GM
local ICON = { tank = "shield", dps = "sword", healer = "cross", heal = "cross" }

local function playerBits()
  if type(UnitClass) ~= "function" or type(UnitRace) ~= "function" then return end
  local _, class = UnitClass("player")
  local _, race = UnitRace("player")
  class, race = plain(class), plain(race)
  if type(class) ~= "string" or type(race) ~= "string" then return end
  local level = type(UnitLevel) == "function" and UnitLevel("player") or 1
  return class, race, level
end

function GM:Kept()
  local class = playerBits()
  if not class then return {} end
  local ok, doc = pcall(M.Ensure, class)
  if not (ok and doc) then return {} end
  local out = {}
  for _, g in ipairs(groups(doc)) do
    if g.spec then
      local _, row = G.spec_row(doc, g.spec)
      local role = (row and row.role) or "dps"
      out[#out + 1] = { name = g.spec, key = g.spec, role = role, icon = ICON[role] or "sword",
        group = g.group, talents = g.talents }
    end
  end
  return out
end

local function liveChar(spec)
  local class, race, level = playerBits()
  if not class then return nil end
  local specName, talents
  if type(spec) == "table" then specName, talents = spec.key or spec.name, spec.talents
  elseif type(spec) == "string" then specName = spec end
  local doc = M.Ensure(class)
  if not (specName and G.spec_row(doc, specName)) then
    local g = groups(doc)[1]
    specName = g and g.spec
    talents = talents or (g and g.talents)
  end
  if not specName then return nil end
  if talents == nil then
    for _, g in ipairs(groups(doc)) do
      if g.spec == specName then talents = g.talents break end
    end
  end
  local items = worn()
  if #items == 0 then items = nil end
  return M.Character(race, class, specName, level, {
    items = items, talents = talents, live = liveSheet(), defaults = items == nil,
  })
end

local function wearOr(char, item)
  if item then return M.Wear(char, item) end
  return G.copy_char(char)
end

local function only(item, keep)
  if not item then return nil end
  local out = G.copy(item)
  if keep == "stats" then
    if out.weapon then out.slot = "stats_part" end    -- beside the worn weapon (#604)
    out.weapon, out.proc = nil, nil
  elseif keep == "weapon" then out.proc, out.stats, out.armor = nil, nil, 0 end
  return out
end

local function verdict(char, left, right, item, wornItem, ctx)
  local gb = M.GoalOn(char, right, ctx)
  local den = (gb ~= nil and gb ~= 0) and gb or 1
  local delta = (M.GoalOn(char, left, ctx) - gb) / den
  local function gap(a, b)
    local g0 = M.GoalOn(char, wearOr(char, b), ctx)
    local d = (g0 ~= nil and g0 ~= 0) and g0 or 1
    return (M.GoalOn(char, wearOr(char, a), ctx) - g0) / d
  end
  local function procWorth(it)
    if not (it and it.proc) then return 0 end
    local bare = G.copy(it)
    bare.proc = nil
    return M.GoalOn(char, M.Wear(char, it), ctx) - M.GoalOn(char, M.Wear(char, bare), ctx)
  end
  return { delta_pct = delta, margin = M.K.TIE_MARGIN, parts = {
    stats = gap(only(item, "stats"), wornItem and only(wornItem, "stats") or nil),
    weapon = gap(only(item, "weapon"), wornItem and only(wornItem, "weapon") or nil),
    proc = (procWorth(item) - procWorth(wornItem)) / den } }
end

-- #824: the gear page's mix (DR.GearSettings.Mix) and its words; mix overrides it (a test, a second opinion)
local function mixNow(mix)
  local GS = DR.GearSettings
  mix = mix or (GS and GS.Mix and GS.Mix()) or { { priority = "questing", w = 1 } }
  return mix, GS and GS.MixLabel and GS.MixLabel(mix) or mix[1].priority
end
GM.MixNow = mixNow
local function blended(char, mix, fn)
  local list, label = mixNow(mix)
  local got = M.Blend(char, list, nil, fn)
  if got then got.label = label end
  return got
end

function GM:Compare(spec, item, wornItem, mix)
  if type(item) ~= "table" then return nil end
  local char = liveChar(spec)
  if not char then return nil end
  local E = M.Effects
  if not (E.Rides(item) and E.Rides(wornItem)) then -- mount speed is ride-only: no combat worth (#775)
    item, wornItem = E.Unmounted(item), wornItem and E.Unmounted(wornItem)
  end
  return blended(char, mix, function(c, ctx)
    return verdict(c, wearOr(c, item), wearOr(c, wornItem), item, wornItem, ctx)
  end)
end

-- #684: each item's gain as /api/gear/rank scores it (percent of the goal, one sheet), and the goal now.
-- The base sheet is computed once for all the items (#688).
-- #824: the character at one share of the mix; main: the largest share (Worth and the goal go with it)
local function atShare(spec, m)
  local char = liveChar(spec)
  if not char then return nil end
  if not m then
    for _, x in ipairs((mixNow())) do if not m or x.w > m.w then m = x end end
  end
  char.purpose = M.PriorityPurpose(m.priority, M.RoleOf(char))
  return char, M.PriorityCtx(m.priority), m
end

-- The gains are the mix's weighted sum (#824); the goal is the main share's.
function GM:Gains(spec, items)
  local list = mixNow()
  local main = list[1]
  for _, x in ipairs(list) do if x.w > main.w then main = x end end
  local out, goal = {}, nil
  for _, m in ipairs(list) do
    local char, ctx = atShare(spec, m)
    if not char then return nil end
    local s0 = type(char.live) == "table" and M.BaseSheet(char, ctx) or nil
    local base = M.GoalOn(char, G.copy_char(char), ctx, s0)
    local den = (base ~= nil and base ~= 0) and base or 1
    for i, it in ipairs(items or {}) do
      out[i] = (out[i] or 0) + m.w * (M.GoalOn(char, M.Wear(char, it), ctx, s0) - base) / den * 100
    end
    if m == main then goal = base end
  end
  return out, goal
end

-- #684: the model's weights on the live sheet (goal per point), for the worth of each stat change
function GM:Worth(spec)
  local char, ctx = atShare(spec)
  if not char then return nil end
  return M.Weights(char, ctx)
end

local function dropWeapons(char)
  local nxt = G.copy_char(char)
  local kept = {}
  for _, it in ipairs(nxt.items or {}) do
    local s = it.slot
    if not (it.weapon or it.shield or s == "mainhand" or s == "offhand" or s == "off" or s == "shield"
      or s == "twohand") then kept[#kept + 1] = it end
  end
  nxt.items = kept
  return nxt
end

local function put(char, item, slot)
  if not item then return char end
  local it = G.copy(item)
  it.slot = it.hands == "2h" and "mainhand" or (slot or it.slot or "mainhand")
  return M.Wear(char, it)
end

local function offhandItem(item)
  if item.shield or item.slot == "offhand" or item.slot == "off" then return true end
  local loc = item.equipLoc
  return loc == "INVTYPE_SHIELD" or loc == "INVTYPE_WEAPONOFFHAND" or loc == "INVTYPE_HOLDABLE"
end

local function loadoutAt(char, item, loadout, ctx)
  local bare = dropWeapons(char)
  local main, off = loadout.main, loadout.off
  local base = put(bare, main, "mainhand")
  if off and not (main and main.hands == "2h") then base = put(base, off, "offhand") end
  local cand
  if item.hands == "2h" then cand = put(bare, item, "mainhand")
  elseif offhandItem(item) then
    local mh = (main and main.hands == "2h") and nil or main
    cand = put(put(bare, mh, "mainhand"), item, "offhand")
  else
    cand = put(bare, item, "mainhand")
    if off and not (main and main.hands == "2h") then cand = put(cand, off, "offhand") end
  end
  local gb = M.GoalOn(char, base, ctx)
  local den = (gb ~= nil and gb ~= 0) and gb or 1
  local delta = (M.GoalOn(char, cand, ctx) - gb) / den
  local function quiet(c)
    local n = G.copy_char(c)
    for _, it in ipairs(n.items or {}) do
      it.proc = nil
      if it.weapon then it.weapon = { speed = it.weapon.speed or 2, dps = 0, min = 0, max = 0, skill = it.weapon.skill } end
    end
    return n
  end
  local function noProc(c)
    local n = G.copy_char(c)
    for _, it in ipairs(n.items or {}) do it.proc = nil end
    return n
  end
  local stats = (M.GoalOn(char, quiet(cand), ctx) - M.GoalOn(char, quiet(base), ctx)) / den
  local proc = ((M.GoalOn(char, cand, ctx) - M.GoalOn(char, noProc(cand), ctx))
    - (M.GoalOn(char, base, ctx) - M.GoalOn(char, noProc(base), ctx))) / den
  return { delta_pct = delta, margin = M.K.TIE_MARGIN,
    parts = { stats = stats, weapon = delta - proc - stats, proc = proc } }
end

function GM:Loadout(spec, item, loadout, mix)
  if type(item) ~= "table" or type(loadout) ~= "table" then return nil end
  local char = liveChar(spec)
  if not char then return nil end
  return blended(char, mix, function(c, ctx) return loadoutAt(c, item, loadout, ctx) end)
end
