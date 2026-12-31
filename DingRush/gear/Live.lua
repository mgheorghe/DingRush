-- Live gear weights (#383): the character's sheet, both specs, and a sliced bag scan.
local _, DR = ...
local M = DR.GearMath
M.Live = { SCAN_PER = 16, DELAY = 1 }
local G = M._
G.linkCache = G.linkCache or {}

local STAT_KEY = DR.Names.API
local SKILL = {
  sword = "sword", axe = "axe", mace = "mace", dagger = "dagger", fist = "fist", ["fist weapon"] = "fist",
  polearm = "polearm", staff = "staff", bow = "bow", gun = "gun", crossbow = "crossbow", wand = "wand", thrown = "thrown",
}
local TWO_HAND = { polearm = true, staff = true }
local HAND = { ["one-hand"] = true, ["one-handed"] = true, ["two-hand"] = "2h", ["two-handed"] = "2h",
  ["main hand"] = true, ["off hand"] = true, ranged = true, thrown = true, [""] = true }
-- GetItemInfoInstant's weapon subclass (#898 G2): the skill, and "2h" for a two-hander
local SUBCLASS = { [0] = { "axe" }, { "axe", "2h" }, { "bow" }, { "gun" }, { "mace" }, { "mace", "2h" },
  { "polearm", "2h" }, { "sword" }, { "sword", "2h" }, [10] = { "staff", "2h" }, [13] = { "fist" },
  [15] = { "dagger" }, [16] = { "thrown" }, [18] = { "crossbow" }, [19] = { "wand" } }
-- The same slot names Advise.Read uses, so wearing a piece replaces that slot and not the rest of the set.
local INV_SLOT = DR.Names.INV_SLOT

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
  G.linkCache, G.addsMemo = {}, nil
  G.scanCursor = nil
end

-- A weapon's skill and hands from its type line ("One-Hand" | "Mace", or "Two-Handed Sword"); one reader for the
-- worn piece and the one judged (#898 G2).
function M.WeaponKind(lines)
  local skill, hands
  for _, row in ipairs(lines or {}) do
    local left, right = lineText(row)
    local l, r = left:lower():gsub("^%s+", ""):gsub("%s+$", ""), right:lower():gsub("^%s+", ""):gsub("%s+$", "")
    local hw, tw = l, r
    if r == "" then hw, tw = l:match("^(.-)%s*(%a+)s?$") end
    if hw and HAND[hw] and SKILL[tw or ""] and not skill then
      skill = SKILL[tw]
      if HAND[hw] == "2h" then hands = "2h" end
    elseif HAND[l] == "2h" then hands = "2h" end
  end
  if skill and TWO_HAND[skill] then hands = "2h" end
  return skill, hands
end

-- The same from GetItemInfoInstant's class and subclass, when the client gives them.
function M.WeaponSubclass(classID, sub)
  local s = classID == 2 and SUBCLASS[tonumber(sub) or -1]
  if s then return s[1], s[2] end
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
  local speed, dps, minD, maxD, proc, block
  local skill, hands = M.WeaponKind(lines)
  for _, row in ipairs(lines or {}) do
    local left, right = lineText(row)
    speed = speed or tonumber(right:match("^%s*Speed%s+(%d+%.?%d*)") or left:match("^%s*Speed%s+(%d+%.?%d*)"))
    dps = dps or tonumber(left:match("%((%d+%.?%d*)%s+damage per second%)"))
    local lo, hi = left:match("^%s*(%d+)%s*%-%s*(%d+)%s*%a*%s*[Dd]amage") -- (a wand's "20 - 38 Arcane Damage", #1046)
    if lo and not minD then minD, maxD = tonumber(lo), tonumber(hi) end
    local low = left:lower()
    if low == "shield" or low:find("^shield%s") or right:lower():find("^%s*shield%s*$") then item.shield = true end
    block = block or tonumber(left:match("^%s*(%d+)%s+Block%s*$")) -- #897: a shield's block value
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
  M.Effects.Attach(item, lines) -- Use and Equip lines (#693)
  M.Effects.Settle(item.stats, item.effects) -- #898 G3: as Advise.Read
  item.block_value = M.Effects.BlockValue(item.block_value, block, item.effects)
  if not next(item.stats) then item.stats = nil end
  return item
end

function M.CacheItem(link, stats, lines, slot)
  if not link then return nil end
  local hit = G.linkCache[link]
  if hit then return hit end
  local item = DR.GearKnown.Apply(M.ReadItem(link, stats, lines, slot), link, stats, lines) -- (#1046)
  G.linkCache[link] = item
  return item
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

local function invLines(slot, link)
  local T = C_TooltipInfo
  if link then -- #1048: the trinket a swap took off isn't in the slot: read by its link
    local ok, data = pcall(function() return T.GetHyperlink(link) end)
    return ok and data and tipRows(data) or nil
  end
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
        M.CacheItem(link, DR.ItemStats(link), bagLines(cur.bag, cur.slot), "gear")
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
    local ok, link, off = pcall(DR.WornLink, slot)
    if ok and link then
      local where = INV_SLOT[slot]
      if where then
        local item = G.linkCache[link]
        if not item then item = M.CacheItem(link, DR.ItemStats(link), invLines(slot, off and link), where) end
        if item then
          item = G.copy(item)
          item.slot, item.inv = where, slot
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

local function matchSpec(doc, tab)
  if type(tab) ~= "string" then return nil end
  local want = tab:lower():gsub("[%s%-_]+", "")
  for _, name in ipairs(doc.spec_order or {}) do
    local n = name:lower():gsub("[%s%-_]+", "")
    if n == want or want:find(n, 1, true) then return name end
  end
end

-- Each talent group's spec and ranks; no spec for a group with no points, no points either for one that can't be read.
-- A client without the old talent API and no spec known yet: the class's first spec, the one it levels as.
local function groupsOf(doc)
  local T = DR.Talents
  local out, known = {}, false
  for g = 1, T.Groups() do
    local best, pts = T.Tree(g)
    known = known or best ~= nil
    out[g] = { group = g, spec = matchSpec(doc, best), talents = best and T.Ranks(g) or {}, points = pts }
  end
  if not known and (T.Traits() or type(GetTalentTabInfo) ~= "function") then
    return { { group = T.Group(), spec = (doc.spec_order or {})[1], talents = {} } }
  end
  return out
end

-- #1415: the same with the picked leveling build as the main group's spec: its own points when they are in the build's
-- tree, else none (gear/Sheet.lua then fills in the standard build). real: what the talents said.
local function groups(doc)
  local out, B = groupsOf(doc), DR.GearBuild
  local pick = B and B.Pick()
  if not (pick and G.spec_row(doc, pick.key)) then return out end
  local at, own = B.Group()
  for _, g in ipairs(out) do
    if g.group == at then
      g.real, g.picked = { spec = g.spec, talents = g.talents }, pick
      g.spec, g.talents = pick.key, own and g.talents or {}
    end
  end
  return out
end
local function mainOf(list)
  for _, g in ipairs(list) do if g.picked then return g end end
  return list[1]
end
local function talentsOf(list, name)
  for _, g in ipairs(list) do if g.spec == name then return g.talents end end
  for _, g in ipairs(list) do if g.real and g.real.spec == name then return g.real.talents end end
end

local function liveSheet()
  if type(UnitStat) ~= "function" then return nil end
  local map = { str = 1, agi = 2, sta = 3, int = 4, spi = 5 }
  local stats = {}
  local live = { stats = stats }
  local function plain(v)
    if issecretvalue and issecretvalue(v) then live.secret = true return nil end
    return v
  end
  for stat, i in pairs(map) do
    local _, v = UnitStat("player", i)
    v = plain(v)
    if type(v) == "number" then stats[stat] = v end
  end
  if type(UnitAttackPower) == "function" then
    local base, pos, neg = UnitAttackPower("player")
    base, pos, neg = plain(base), plain(pos), plain(neg)
    if type(base) == "number" then live.ap = base + (tonumber(pos) or 0) + (tonumber(neg) or 0) end
  end
  if type(UnitHealthMax) == "function" then
    local h = plain(UnitHealthMax("player"))
    if type(h) == "number" then live.health = h end
  end
  if type(UnitArmor) == "function" then
    local base, eff = UnitArmor("player")
    base, eff = plain(base), plain(eff)
    local n = type(eff) == "number" and eff or base
    if type(n) == "number" then live.armor = n end
  end
  if type(GetCritChance) == "function" then
    local n = plain(GetCritChance())
    if type(n) == "number" then live.melee_crit = n end
  end
  if type(GetSpellCritChance) == "function" then
    local n = plain(GetSpellCritChance(2))
    if type(n) == "number" then live.spell_crit = n end
  end
  if type(GetDodgeChance) == "function" then
    local n = plain(GetDodgeChance())
    if type(n) == "number" then live.dodge = n end
  end
  if type(UnitDefense) == "function" then
    local base, mod = UnitDefense("player")
    base, mod = plain(base), plain(mod)
    if type(base) == "number" then live.defense = base + (tonumber(mod) or 0) end
  end
  return live
end

M.Sheet = liveSheet -- shared with data/RecorderStats.lua (#495)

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
        DR.Print(string.format(g.points and "spec %d: no talent points" or "spec %d: its talents can't be read now", g.group))
      else
        local use = items and G.copy(items) or nil
        if use and not hasWeapon(use) then withWeapon(use, class, g.spec, level) end
        local char = M.Character(race, class, g.spec, level, {
          items = use, talents = g.talents, live = live, defaults = use == nil,
        })
        local GS = DR.GearSettings
        local done = M.Report(char, M.Ctx({ k = GS and GS.ModelK and GS.ModelK() })) -- (the sliders' shares)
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
-- Scan: the bag scan (Equip X) uses this model; false keeps the stand-in weights (gear/StandIn.lua) for a test or an opt-out.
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
      local role = g.picked and g.picked.role or (row and row.role) or "dps"
      out[#out + 1] = { name = g.picked and g.picked.label or g.spec, picked = g.picked, key = g.spec, role = role, icon = ICON[role] or "sword",
        group = g.group, talents = g.talents }
    end
  end
  return out
end

local function liveChar(spec)
  local class, race, level = playerBits()
  if not class then return nil end
  local specName, talents, picked
  if type(spec) == "table" then specName, talents, picked = spec.key or spec.name, spec.talents, spec.picked
  elseif type(spec) == "string" then specName = spec end
  local doc = M.Ensure(class)
  if not (specName and G.spec_row(doc, specName)) then
    local g = mainOf(groups(doc))
    specName, picked = g and g.spec, g and g.picked
    talents = talents or (g and g.talents)
  end
  if not specName then return nil end
  if talents == nil then talents = talentsOf(groups(doc), specName) end
  local items = worn()
  if #items == 0 then items = nil end
  local char = M.Character(race, class, specName, level, {
    items = items, talents = talents, live = liveSheet(), defaults = items == nil,
    pvp_type = DR.GearSettings and DR.GearSettings.PvpType and DR.GearSettings.PvpType() or nil,
  })
  char.picked = picked
  return char
end

-- #1047: the model's spec of a talent tree ("Feral Combat", "beast_mastery") with its group's talents, none when no
-- group has it; a tank's Feral is the Bear. Without a tree the picked build's (#1415), else the first group's. nil: no gear data for the class.
function GM.SpecOf(tree, role)
  local class = playerBits()
  if not class then return nil end
  local ok, doc = pcall(M.Ensure, class)
  if not (ok and doc) then return nil end
  local list = groups(doc)
  local name, main = matchSpec(doc, tree), mainOf(list)
  local pick = main and main.picked
  for _, n in ipairs(not name and doc.spec_order or {}) do -- (a tree the data lacks: the role's first spec)
    if not name and tree and role and doc.specs[n].role == role then name = n end
  end
  name = name or (main and main.spec) or (doc.spec_order or {})[1]
  if not name then return nil end
  if pick and not role and (name == pick.key or name == matchSpec(doc, pick.tree)) then role = pick.role end
  local tree1 = name
  if role == "tank" and name == "Feral" and G.spec_row(doc, "Bear") then name = "Bear" end
  role = role or (doc.specs[name] or {}).role
  return { name = name, key = name, role = role, talents = talentsOf(list, name) or talentsOf(list, tree1) or {},
    picked = pick and name == pick.key and role == pick.role and pick or nil }
end

-- The sliders' shares in the model's constants (#1047); nil at the defaults: the model's own
local function ctxNow()
  local GS = DR.GearSettings
  local k = GS and GS.ModelK and GS.ModelK()
  return k and M.Ctx({ k = k }) or nil
end

local function wearOr(char, item)
  if item then return M.Wear(char, item) end
  return G.copy_char(char)
end

-- #1046: a known item's procs, uses and riders are its catalog row's, a live-read one has its `proc`
local function fights(it) return it and (it.proc or it.known and G.combat(it)) and true or false end
local function unarmed(it)
  local bare = it.known and G.bare(it) or G.copy(it)
  bare.proc = nil
  return bare
end

local function only(item, keep)
  if not item then return nil end
  if item.known then return G.part(item, keep) end
  local out = G.copy(item)
  if keep == "stats" then
    if out.weapon then out.slot = "stats_part" end    -- beside the worn weapon (#604)
    out.weapon, out.proc = nil, nil
  elseif keep == "weapon" then out.proc, out.stats, out.armor = nil, nil, 0 end
  return out
end

-- #1012: one goal, then the caller's pause (the gear scan job's yield; nil: none)
local function goalP(pause, char, alt, ctx, s0)
  local g = M.GoalOn(char, alt, ctx, s0)
  if pause then pause() end
  return g
end
local function sheetP(pause, char, ctx)
  local s0 = type(char.live) == "table" and M.BaseSheet(char, ctx) or nil -- (#1012: the sheet now once, not a goal)
  if pause then pause() end
  return s0
end

-- quick: the change alone, without its parts (2 goals of up to 10); pause: called after each goal
local function verdict(char, left, right, item, wornItem, ctx, quick, pause)
  local s0 = sheetP(pause, char, ctx)
  local gb = goalP(pause, char, right, ctx, s0)
  local den = (gb ~= nil and gb ~= 0) and gb or 1
  local delta = (goalP(pause, char, left, ctx, s0) - gb) / den
  if quick then return { delta_pct = delta } end
  local function gap(a, b)
    local g0 = goalP(pause, char, wearOr(char, b), ctx, s0)
    local d = (g0 ~= nil and g0 ~= 0) and g0 or 1
    return (goalP(pause, char, wearOr(char, a), ctx, s0) - g0) / d
  end
  local function procWorth(it)
    if not fights(it) then return 0 end
    local bare = unarmed(it)
    return goalP(pause, char, M.Wear(char, it), ctx, s0) - goalP(pause, char, M.Wear(char, bare), ctx, s0)
  end
  -- no weapon and no proc on either side: the stats part wears the same pieces as the delta (#1010: 2 of 6 goals)
  local bare = not (item and item.weapon or fights(item)) and not (wornItem and wornItem.weapon or fights(wornItem))
  return { delta_pct = delta, margin = M.K.TIE_MARGIN, parts = {
    stats = bare and delta or gap(only(item, "stats"), wornItem and only(wornItem, "stats") or nil),
    weapon = gap(only(item, "weapon"), wornItem and only(wornItem, "weapon") or nil),
    proc = (procWorth(item) - procWorth(wornItem)) / den } }
end

-- #824: the gear page's mix (DR.GearSettings.Mix) and its words; mix overrides it (a test, a second opinion).
-- who: the spec or character scored; a picked tank or healer build is scored for its role (GS.Mix, #1415)
local function mixNow(mix, who)
  local GS = DR.GearSettings
  mix = mix or (GS and GS.Mix and GS.Mix(who and who.picked)) or { { priority = "questing", w = 1 } }
  return mix, GS and GS.MixLabel and GS.MixLabel(mix) or mix[1].priority
end
GM.MixNow = mixNow
local function blended(char, mix, fn)
  local list, label = mixNow(mix, char)
  local got = M.Blend(char, list, ctxNow(), fn)
  if got then got.label = label end
  return got
end

-- #971: M.Wear empties every slot of the item's kind, so the other worn ring or trinket is set aside first. With
-- wornItem nil the new piece goes in the empty slot beside a single worn one.
local PAIRED = { finger = true, trinket = true }
local function besidePartner(char, item, wornItem)
  local slot = (wornItem or item).slot
  if not PAIRED[slot] or (wornItem and not wornItem.inv) then return end
  local mates = {}
  for _, it in ipairs(char.items) do
    if it.slot == slot and not (wornItem and it.inv == wornItem.inv) then mates[#mates + 1] = it end
  end
  if #mates == 1 then mates[1].slot = "partner" end
end

-- pause: the gear scan job's, after each goal (#1012); the caller runs this under GearRank.PcallY then
function GM:Compare(spec, item, wornItem, mix, quick, pause)
  if type(item) ~= "table" then return nil end
  local char = liveChar(spec)
  if not char then return nil end
  if pause then pause() end
  besidePartner(char, item, wornItem)
  local E = M.Effects
  if not (E.Rides(item) and E.Rides(wornItem)) then -- mount speed is ride-only: no combat worth (#775)
    item, wornItem = E.Unmounted(item), wornItem and E.Unmounted(wornItem)
  end
  local got = blended(char, mix, function(c, ctx)
    return verdict(c, wearOr(c, item), wearOr(c, wornItem), item, wornItem, ctx, quick, pause)
  end)
  -- #1385: the margin is a share of what the worn piece adds, asked only inside the fixed one; an empty slot has none
  local Ed, d = DR.GearEdge, got and tonumber(got.delta_pct)
  if Ed and d and not quick and math.abs(d) < M.K.TIE_MARGIN then
    if wornItem == nil then got.margin = 0
    elseif wornItem.inv and d ~= 0 then -- (an equal piece needs no margin: strictly better or the same)
      got.margin = Ed.Margin(self:AddsNow(spec, wornItem.inv), Ed.Enchanted(wornItem.link))
    end
  end
  return got
end

-- #1047: what the piece worn in an inventory slot adds over that slot empty, as a share of the goal now; nil: none there
function GM:Adds(spec, inv)
  local char, E = liveChar(spec), M.Effects
  if not char then return nil end
  local bare, found = {}, false
  for i, it in ipairs(char.items) do
    if it.inv == inv then char.items[i], found = E.Unmounted(it), true else bare[#bare + 1] = it end
  end
  if not found then return nil end
  local got = blended(char, nil, function(c, ctx)
    local without = G.copy_char(c)
    without.items = bare
    local s0 = type(c.live) == "table" and M.BaseSheet(c, ctx) or nil
    local now = M.GoalOn(c, c, ctx, s0)
    return { delta_pct = (now - M.GoalOn(c, without, ctx, s0)) / (now ~= 0 and now or 1) }
  end)
  return got and got.delta_pct or nil
end

-- GM:Adds, kept while the verdict's inputs stay the same (gear/Tip.lua T.Inputs: level, talents, worn gear, settings)
function GM:AddsNow(spec, inv)
  local T, name = DR.GearTip, type(spec) == "table" and (spec.key or spec.name) or spec
  if not (T and T.Inputs) then return self:Adds(spec, inv) end
  local t = T.Inputs(name, {})
  for i = 1, 10 do t[i] = tostring(t[i]) end
  local sig, key = table.concat(t, ";", 1, 10), tostring(name) .. ":" .. inv
  if not G.addsMemo or G.addsMemo.sig ~= sig then G.addsMemo = { sig = sig } end
  if G.addsMemo[key] == nil then G.addsMemo[key] = self:Adds(spec, inv) or false end
  return G.addsMemo[key] or nil
end

-- #684: each item's gain as /api/gear/rank scores it (percent of the goal, one sheet), and the goal now.
-- The base sheet is computed once for all the items (#688).
-- #824: the character at one share of the mix; main: the largest share (Worth and the goal go with it)
local function atShare(spec, m, role)
  local char = liveChar(spec)
  if not char then return nil end
  char.role = role or char.role
  if not m then
    for _, x in ipairs((mixNow(nil, char))) do if not m or x.w > m.w then m = x end end
  end
  char.purpose = M.PriorityPurpose(m.priority, M.RoleOf(char), char.pvp_type)
  if m.priority == "pvp" then for i, it in ipairs(char.items) do char.items[i] = M.Effects.ForPvp(it) end end
  return char, M.PriorityCtx(m.priority, m.priority ~= "pvp" and ctxNow() or nil), m
end

-- The gains are the mix's weighted sum (#824); the goal is the main share's. mix: another one than the settings' (#950).
-- pause: the gear scan job's, after each goal (#1012)
function GM:Gains(spec, items, mix, pause)
  local list = mixNow(mix, type(spec) == "table" and spec or nil)
  local main = list[1]
  for _, x in ipairs(list) do if x.w > main.w then main = x end end
  local out, goal = {}, nil
  for _, m in ipairs(list) do
    local char, ctx = atShare(spec, m)
    if not char then return nil end
    local s0 = type(char.live) == "table" and M.BaseSheet(char, ctx) or nil
    local base = M.GoalOn(char, G.copy_char(char), ctx, s0)
    local den = (base ~= nil and base ~= 0) and base or 1
    local partner, top = nil, nil
    local cands = items or {}
    if m.priority == "pvp" then
      cands = {}
      for i, it in ipairs(items or {}) do cands[i] = M.Effects.ForPvp(it) end
    end
    for _, it in ipairs(cands) do -- #898 X1: the best owned one-hander goes with an off-hand judged over a worn two-hander
      if it.weapon and it.slot == "mainhand" and it.hands ~= "2h" then
        local g = M.GoalOn(char, M.Wear(char, it), ctx, s0)
        if not top or g > top then partner, top = it, g end
        if pause then pause() end
      end
    end
    for i, it in ipairs(cands) do
      local worn, loadout = M.WearLoadout(char, it, partner)
      local b = loadout and math.max(base, top) or base
      out[i] = (out[i] or 0) + m.w * (M.GoalOn(char, worn, ctx, s0) - b) / (b ~= 0 and b or 1) * 100
      if pause then pause() end
    end
    if m == main then goal = base end
  end
  return out, goal
end

-- #684: the model's weights on the live sheet (goal per point), for the worth of each stat change. role: another one
-- than the spec's (gear/StandIn.lua, which wants the goal now too).
function GM:Worth(spec, share, pause, role)
  local char, ctx = atShare(spec, share, role)
  if not char then return nil end
  return M.Weights(char, ctx, pause), role and M.Goal(char, ctx) or nil
end

-- #950: a piece's PvP score for one spec and what it changes against the worn gear. The character, its base sheet and its
-- goal now are worked out once per spec and kept until PvpClear (a setting, a talent, the level or the worn gear changed).
local PVP = { priority = "pvp", w = 1 }
local PVP_PER = 100 -- percent of your PvP goal now, the website's unit
local pvpBase = {}
GM.PVP_MIX = { PVP }
function GM.PvpClear() pvpBase = {} end

-- The set bonuses of `items`, as one more item among them (#949)
local function withSets(items)
  local ids = {}
  for i, it in ipairs(items) do ids[i] = it.id end
  items[#items + 1] = DR.GearSets and DR.GearSets.PvpItem(ids) or nil
end

local function pvpFor(tree, role)
  local b = pvpBase[tree]
  if b ~= nil then return b end
  pvpBase[tree] = false
  local ok, doc = pcall(M.Ensure, (playerBits())) -- (no gear data for the class: no score)
  local name = ok and doc and G.spec_row(doc, tree)
  if not name then return false end
  local list, tree1 = groups(doc), name
  if role == "tank" and G.spec_row(doc, "Bear") == "Bear" and name == "Feral" then name = "Bear" end
  local talents = talentsOf(list, name) or talentsOf(list, tree1) or {}
  local char, ctx = atShare({ key = name, talents = talents }, PVP)
  if not char then return false end
  for _, it in ipairs(char.items) do it.id = it.id or tonumber(tostring(it.link):match("item:(%d+)")) or 0 end
  withSets(char.items)
  b = { char = char, ctx = ctx, s0 = type(char.live) == "table" and M.BaseSheet(char, ctx) or nil, bare = {}, hand = {} }
  for _, it in ipairs(char.items) do if it.inv then b.hand[it.inv] = it end end
  b.now = M.GoalOn(char, char, ctx, b.s0)
  pvpBase[tree] = type(b.now) == "number" and b.now > 0 and b or false
  return pvpBase[tree]
end

-- The worn set without the inventory slots in `drop`, with the item in slot `into`; nil item: those slots empty
local function pvpSet(b, drop, into, item)
  local n, kept = G.copy_char(b.char), {}
  for _, it in ipairs(n.items) do
    if it.slot ~= "set" and not (it.inv and drop[it.inv]) and (it.inv or it.slot ~= INV_SLOT[into]) then kept[#kept + 1] = it end
  end
  if item then
    local c = G.copy(item)
    c.slot = INV_SLOT[into]
    kept[#kept + 1] = c
  end
  withSets(kept)
  n.items = kept
  return M.GoalOn(b.char, n, b.ctx, b.s0)
end

local PVP_OFF = { INVTYPE_WEAPONOFFHAND = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }
-- Where the piece would go: {into, drop = {[inventory slot] = true}}; a two-hander takes both hands, an off-hand ends one
local function pvpPlaces(b, item, loc, slots)
  local main, off = b.hand[16], b.hand[17]
  if item.hands == "2h" and loc ~= "INVTYPE_RANGED" and loc ~= "INVTYPE_RANGEDRIGHT" then return { { 16, drop = { [16] = true, [17] = true } } } end
  if PVP_OFF[loc] then return { { 17, drop = { [17] = true, [16] = main and main.hands == "2h" or nil } } } end
  local out = {}
  for _, s in ipairs(slots or {}) do
    if s ~= 17 or (off and off.weapon) then out[#out + 1] = { s, drop = { [s] = true } } end
  end
  return out
end

-- spec: {tree, role}. {score, gain (both in percent), vs = {the replaced pieces' links}, worn}; nil: the model has no answer.
-- all: try every slot it fits and take the best (two rings), else the first.
function GM:PvpScore(spec, item, loc, slots, all)
  local b = pvpFor(spec.tree, spec.role)
  if not b then return nil end
  item = M.Effects.Unmounted(M.Effects.ForPvp(item))
  local best
  for i, p in ipairs(pvpPlaces(b, item, loc, slots)) do
    if i > 1 and not all then break end
    local into, drop = p[1], p.drop
    local at = into * 2 + (drop[16] and drop[17] and 1 or 0)
    b.bare[at] = b.bare[at] or pvpSet(b, drop, into)
    local goal = pvpSet(b, drop, into, item)
    if not best or goal > best.goal then
      best = { goal = goal, score = (goal - b.bare[at]) / b.now * PVP_PER, gain = (goal - b.now) / b.now * PVP_PER, vs = {} }
      for s = 1, 18 do if drop[s] and b.hand[s] then best.vs[#best.vs + 1] = b.hand[s].link end end
    end
  end
  for _, s in ipairs(best and slots or {}) do
    if item.link and b.hand[s] and b.hand[s].link == item.link then best.worn = true end
  end
  return best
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

local function loadoutAt(char, item, loadout, ctx, quick, pause)
  local bare = dropWeapons(char)
  local s0 = sheetP(pause, char, ctx)
  local main, off = loadout.main, loadout.off
  local base = put(bare, main, "mainhand")
  if off and not (main and main.hands == "2h") then base = put(base, off, "offhand") end
  local gb = goalP(pause, char, base, ctx, s0)
  local cand
  if item.hands == "2h" then cand = put(bare, item, "mainhand")
  elseif offhandItem(item) then
    local over = main and main.hands == "2h"
    local with, top = over and bare or put(bare, main, "mainhand"), nil
    for _, one in ipairs(over and loadout.partners or {}) do -- as the site: beside the best one-hander you own
      local c = put(bare, one, "mainhand")
      local g = goalP(pause, char, c, ctx, s0)
      if not top or g > top then with, top = c, g end
    end
    if top and top > gb then base, gb = with, top end -- judged against the best without it
    cand = put(with, item, "offhand")
  else
    cand = put(bare, item, "mainhand")
    if off and not (main and main.hands == "2h") then cand = put(cand, off, "offhand") end
  end
  local den = (gb ~= nil and gb ~= 0) and gb or 1
  local delta = (goalP(pause, char, cand, ctx, s0) - gb) / den
  if quick then return { delta_pct = delta } end
  local function noProc(c, quiet) -- quiet: no weapon damage either
    local n = G.copy_char(c)
    for i, it in ipairs(n.items) do
      it = unarmed(it)
      if quiet and it.weapon then it.weapon = { speed = it.weapon.speed or 2, dps = 0, min = 0, max = 0, skill = it.weapon.skill } end
      n.items[i] = it
    end
    return n
  end
  local stats = (goalP(pause, char, noProc(cand, true), ctx, s0) - goalP(pause, char, noProc(base, true), ctx, s0)) / den
  local proc = ((goalP(pause, char, cand, ctx, s0) - goalP(pause, char, noProc(cand), ctx, s0))
    - (goalP(pause, char, base, ctx, s0) - goalP(pause, char, noProc(base), ctx, s0))) / den
  return { delta_pct = delta, margin = M.K.TIE_MARGIN,
    parts = { stats = stats, weapon = delta - proc - stats, proc = proc } }
end

function GM:Loadout(spec, item, loadout, mix, quick, pause)
  if type(item) ~= "table" or type(loadout) ~= "table" then return nil end
  local char = liveChar(spec)
  if not char then return nil end
  if pause then pause() end
  return blended(char, mix, function(c, ctx) return loadoutAt(c, item, loadout, ctx, quick, pause) end)
end
