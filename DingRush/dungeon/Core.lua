-- Dungeon mode (#99): the data access, item upgrades and the roll advice (NEED / GREED, never a roll for you).
-- Data: DingRushDungeons (DungeonData.lua) merged with the data plugin's bosses and loot; shape in SPEC.md.

local _, DR = ...

local D = { rolls = {} }
DR.Dungeon = D

local floor, min, max, abs = math.floor, math.min, math.max, math.abs
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tinsert, tconcat, tsort = table.insert, table.concat, table.sort

local K = {
  PREF_PARTY = 0.5,  -- #119: a dungeon you left out counts this much in a party (you grouped anyway), 0 solo
  MAX_RUNS = 5,
  QUEST_LEFT = 0.15,  -- share of the quest XP still open after the first run (tools/dungeon.py)
  AFTER_RUN_SEC = 300,  -- the run line holds the tip row this long after you leave
  RUN_GAP_SEC = 3600,  -- back inside after this long without the last boss down: a new run
  ROLL_SEC = 180,  -- CANCEL_LOOT_ROLL ends it sooner
  OFFER_OFF_SEC = 1800,  -- the offer stays away this long after a right-click
  OFFER_GAIN = 1.1,  -- #120: a dungeon is offered when it beats the route's XP/h by this factor
  BIND_SAME_YD = 100,  -- #789: a guide BIND this near your bind is done; a HEARTH lands at the bind this near
}
D.K = K
local DOT = " \194\183 "

-- INVTYPE number -> inventory slots; inventory slot -> GearQuest slot name
local INV_SLOTS = { [1] = { 1 }, [2] = { 2 }, [3] = { 3 }, [5] = { 5 }, [20] = { 5 }, [6] = { 6 }, [7] = { 7 },
  [8] = { 8 }, [9] = { 9 }, [10] = { 10 }, [11] = { 11, 12 }, [12] = { 13, 14 }, [16] = { 15 }, [13] = { 16, 17 },
  [17] = { 16 }, [21] = { 16 }, [14] = { 17 }, [22] = { 17 }, [23] = { 17 }, [15] = { 18 }, [25] = { 18 },
  [26] = { 18 }, [28] = { 18 } }
local SLOT_NAME = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [5] = "Chest", [6] = "Waist", [7] = "Legs",
  [8] = "Feet", [9] = "Wrist", [10] = "Hands", [11] = "Finger", [12] = "Finger", [13] = "Trinket", [14] = "Trinket",
  [15] = "Back", [16] = "MainHand", [17] = "SecondaryHand", [18] = "Ranged" }
local SLOT_LABEL = { MainHand = "main hand", SecondaryHand = "off hand" }
local EQUIP_LOC = { INVTYPE_HEAD = 1, INVTYPE_NECK = 2, INVTYPE_SHOULDER = 3, INVTYPE_CHEST = 5, INVTYPE_ROBE = 20,
  INVTYPE_WAIST = 6, INVTYPE_LEGS = 7, INVTYPE_FEET = 8, INVTYPE_WRIST = 9, INVTYPE_HAND = 10, INVTYPE_FINGER = 11,
  INVTYPE_TRINKET = 12, INVTYPE_CLOAK = 16, INVTYPE_WEAPON = 13, INVTYPE_2HWEAPON = 17, INVTYPE_WEAPONMAINHAND = 21,
  INVTYPE_SHIELD = 14, INVTYPE_WEAPONOFFHAND = 22, INVTYPE_HOLDABLE = 23, INVTYPE_RANGED = 15, INVTYPE_THROWN = 25,
  INVTYPE_RANGEDRIGHT = 26, INVTYPE_RELIC = 28 }
local DUAL_WIELD = { WARRIOR = true, ROGUE = true, HUNTER = true }
-- Group Finder names that differ from the Journal's
local ALIAS = { ["stormwind stockades"] = "Stockade", ["the stockade"] = "Stockade", ["stockades"] = "Stockade",
  ["scarlet graveyard"] = "ScarletMonasteryGraveyard", ["scarlet library"] = "ScarletMonasteryLibrary",
  ["scarlet armory"] = "ScarletMonasteryArmory", ["scarlet cathedral"] = "ScarletMonasteryCathedral",
  ["dalaran"] = "Dalaran", ["excavation site"] = "ExcavationSite", ["bfd"] = "BlackfathomDeeps",
  ["gnomer"] = "Gnomeregan", ["rfk"] = "RazorfenKraul", ["sm gy"] = "ScarletMonasteryGraveyard",
  ["sm lib"] = "ScarletMonasteryLibrary", ["sfk"] = "ShadowfangKeep", ["dm"] = "Deadmines", ["wc"] = "WailingCaverns" }
local WORDS = { "one", "two", "three", "four", "five" }

local function say(msg) DR.Print(msg) end
local function now() return GetTime and GetTime() or 0 end
local num, myLevel = DR.U.num, DR.U.level
local function classFile() local _, c = UnitClass("player"); return type(c) == "string" and c or nil end
local function fmtK(n)
  n = tonumber(n) or 0
  if n >= 10000 then return format("%.0fk", n / 1000) end
  if n >= 1000 then return format("%.1fk", n / 1000) end
  return tostring(floor(n + 0.5))
end
local function fmtGain(g)
  g = tonumber(g) or 0
  return g >= 10 and format("%.0f", g) or format("%.1f", g)
end
local function norm(s) return (tostring(s or ""):lower():gsub("^the ", ""):gsub("[%p%s]+", " "):gsub("^ ", ""):gsub(" $", "")) end
local function slotLabel(s) return SLOT_LABEL[s] or (s and s:lower()) or "?" end
local function specLabel(s)
  s = tostring(s or ""):gsub("_", " ")
  return (s:gsub("^%l", string.upper))
end

---------------------------------------------------------------------------
-- Data
---------------------------------------------------------------------------
function D.Data()
  local d = _G.DingRushDungeons
  return type(d) == "table" and type(d.list) == "table" and d or nil
end

function D.Char()
  local d = D.Data()
  local tbl = d and d.chars
  if type(tbl) ~= "table" then return nil end
  -- #109: this character's exact Name-Realm key only
  local v, key = DR.ForChar(tbl)
  if type(v) == "table" then return v, key end
  return nil
end

function D.Entry(key)
  local d = D.Data()
  if not (d and key) then return nil end
  for _, e in ipairs(d.list) do if e.key == key then return e end end
  return nil
end

function D.Guide(key)
  local c = D.Char()
  local g = c and type(c.guides) == "table" and c.guides[key]
  return type(g) == "table" and g or nil
end

-- A dungeon by key, name, Group Finder name or a piece of one ("gnomer", "scarlet library", "dalaran").
function D.Find(text)
  local d = D.Data()
  if not d then return nil end
  local t = norm(text)
  if t == "" then return nil end
  local alias = ALIAS[t]
  for _, e in ipairs(d.list) do
    if e.key == alias or norm(e.key) == t or norm(e.name) == t then return e end
  end
  for _, e in ipairs(d.list) do
    local n = norm(e.name)
    if n:find(t, 1, true) or norm(e.key):find(t:gsub(" ", ""), 1, true) then return e end
  end
  -- "scarlet library": every word somewhere in the name
  for _, e in ipairs(d.list) do
    local n, ok = norm(e.name), true
    for w in t:gmatch("%S+") do if not n:find(w, 1, true) then ok = false break end end
    if ok then return e end
  end
  return nil
end

function D.ItemName(item)
  local d = D.Data()
  local it = d and d.items and d.items[item]
  if type(it) == "table" and it.name then return it.name end
  local nm = C_Item and C_Item.GetItemNameByID and DR.Plain(C_Item.GetItemNameByID(item))
  if type(nm) == "string" and nm ~= "" then return nm end
  local gi = GetItemInfo and DR.Plain(GetItemInfo(item))
  return type(gi) == "string" and gi or ("item " .. tostring(item))
end

-- The Group Finder's own windows when the client has them (name -> {lo, hi}); else nil.
function D.FinderLevels()
  if not (GetLFDChoiceOrder and GetLFGDungeonInfo) then return nil end
  local ok, list = pcall(GetLFDChoiceOrder)
  if not ok or type(list) ~= "table" then return nil end
  local out = {}
  for _, id in ipairs(list) do
    local okI, name, _, _, lo, hi = pcall(GetLFGDungeonInfo, id)
    name, lo, hi = DR.Plain(name), num(lo), num(hi)
    if okI and type(name) == "string" then
      local e = D.Find(name)
      if e then out[e.key] = { lo = lo, hi = hi, name = name } end
    end
  end
  return next(out) and out or nil
end

---------------------------------------------------------------------------
-- Gear: upgrades and roll advice
---------------------------------------------------------------------------
local function invType(item)
  local d = D.Data()
  local it = d and d.items and d.items[item]
  if type(it) == "table" and tonumber(it.inv) then return tonumber(it.inv) end
  if C_Item and C_Item.GetItemInfoInstant then
    local ok, _, _, _, loc = pcall(C_Item.GetItemInfoInstant, item)
    if ok then return EQUIP_LOC[DR.Plain(loc)] end
  end
  return nil
end

-- #177: inside a D.Memo build (D.scope set) the equipped items are read once, not 18 times per item
local function equippedSet()
  local sc = D.scope
  if sc and sc.eq then return sc.eq end
  local eq = {}
  for inv = 1, 18 do
    local id = GetInventoryItemID and num(GetInventoryItemID("player", inv))
    if id then eq[id] = true end
  end
  if sc then sc.eq = eq end
  return eq
end

local function owned(item)
  local n = (C_Item and C_Item.GetItemCount and num(C_Item.GetItemCount(item, true)))
    or (GetItemCount and num(GetItemCount(item, true))) or 0
  if n > 0 then return true end
  if D.scope then return equippedSet()[item] == true end
  for inv = 1, 18 do
    if GetInventoryItemID and num(GetInventoryItemID("player", inv)) == item then return true end
  end
  return false
end

-- An item's GearQuest score at your level from Gear.lua's live index (current spec), for items the shipped
-- tables lack (a world drop, a quest reward). nil while it indexes.
local gqMap, gqKey
local function liveScore(item)
  local G = DR.Gear
  if not (G and G.Index and item) then return nil end
  local ok, idx = pcall(G.Index, G)
  if not ok or type(idx) ~= "table" or type(idx.out) ~= "table" then return nil end
  if gqKey ~= idx.key then
    gqMap, gqKey = {}, idx.key
    local level = myLevel()
    for _, rows in pairs(idx.out) do
      for _, r in ipairs(rows) do
        if r.lo <= level and r.hi >= level and (not gqMap[r.item] or r.score > gqMap[r.item]) then gqMap[r.item] = r.score end
      end
    end
  end
  return gqMap[item]
end

-- #175: the talent tree you have points in now ("retribution", from Role.lua), or nil.
function D.ActiveTree()
  local R = DR.RoleWait
  if not (R and R.ActiveTree) then return nil end
  local ok, t = pcall(R.ActiveTree)
  t = ok and DR.Plain(t) or nil
  if type(t) ~= "string" or t == "" then return nil end
  return (t:lower():gsub("%s+", "_"))
end

-- Is GearQuest's live index there with rows? Without it only an item's own stats score it (new #27).
local function gqIndexed()
  local G = DR.Gear
  if not (G and G.Index) then return false end
  local ok, idx = pcall(G.Index, G)
  return ok and type(idx) == "table" and type(idx.out) == "table" and next(idx.out) ~= nil
end

-- An item's own stat score at your gear weights (Live:GearScore), from a link (keeps an equipped item's suffix)
-- or an item ID; nil until the client has its stats.
local function statScore(item)
  local L = DR.Live
  if not (L and L.GearScore and item) then return nil end
  local ok, s = pcall(L.GearScore, L, type(item) == "string" and item or ("item:" .. tostring(item)))
  s = ok and tonumber(s) or nil
  return s and s > 0 and s or nil
end
D.StatScore = statScore

-- An item's class and subclass: the data plugin's item row, else the client's.
local function itemClass(item)
  local d = D.Data()
  local it = d and d.items and d.items[item]
  local cls = type(it) == "table" and tonumber(it.cls) or nil
  local sub = type(it) == "table" and tonumber(it.sub) or nil
  if cls == nil and C_Item and C_Item.GetItemInfoInstant then
    local ok, _, _, _, _, _, c2, s2 = pcall(C_Item.GetItemInfoInstant, item)
    if ok then cls, sub = num(DR.Plain(c2)), num(DR.Plain(s2)) end
  end
  return cls, sub
end

-- An item's armour type ("leather") or nil: a cloak (cloth) is everybody's, a shield or a ring has none.
local function armorOf(item, inv)
  local cls, sub = itemClass(item)
  if cls ~= 4 or not sub or inv == 16 then return nil end
  return D.ROLL.ARMOR[sub]
end

-- new #41: never an upgrade, whatever it scores: armour below your own type (now or at level + SOON) for any spec,
-- or a two-hander for the tank spec of a class that carries a shield.
function D.NeverUpgrade(item, inv, spec, c)
  local cls = classFile()
  local R = D.ROLL
  local row = R.CLASS[cls or ""]
  if not row then return false end
  local a = armorOf(item, inv)
  if a then
    local level = myLevel()
    local mine, soon = D.OwnArmor(cls, level), D.OwnArmor(cls, level + R.SOON)
    if a ~= mine and a ~= soon and mine and R.RANK[a] < R.RANK[mine] then return true end
  end
  if inv == 17 and row.shield then
    c = c or D.Char() or {}
    local tank = spec == "protection" or (spec ~= nil and spec == c.spec and c.role == "tank")
    if tank then return true end
  end
  return false
end

-- {gain, slot, eq, score, src, req} when the item beats the weakest equipped item of its slot for `spec` by Gear.K.SCORE_GAIN,
-- else nil. live (#175, the talent spec): both sides scored by Gear.lua's live index only. Without a score and
-- without GearQuest (optional), both sides are scored by their own stats for your talent spec (src = "stats").
function D.Upgrade(item, spec, live)
  local c = D.Char() or {}
  item = tonumber(item)
  if not item then return nil end
  -- #384: the gear model, when it is loaded. false means it said no; a table is the upgrade.
  local A = DR.GearAdvise
  if A and A.Dungeon and A.Model and A.Model() then
    local card = A.Dungeon(item, spec)
    if card == false then return nil end
    if type(card) == "table" then
      local inv = invType(item)
      if inv and D.NeverUpgrade(item, inv, spec or c.spec, c) then return nil end
      if owned(item) then return nil end
      return card
    end
  end
  spec = spec or c.spec
  local inv = invType(item)
  local slots = inv and INV_SLOTS[inv]
  if not slots then return nil end
  if D.NeverUpgrade(item, inv, spec, c) then return nil end
  local scores = type(c.score) == "table" and type(c.score[spec]) == "table" and c.score[spec] or {}
  local tree = D.ActiveTree()
  local main = c.spec == nil or (tree == nil and spec == c.spec) or (tree ~= nil and tree == spec)
  if live then scores, main = {}, true end
  local sc = tonumber(scores[item]) or (main and liveScore(item)) or nil
  local byStats = false
  if not sc and main and not gqIndexed() then
    sc = statScore(item)
    byStats = sc ~= nil
  end
  if not sc then return nil end
  if inv == 13 and not DUAL_WIELD[classFile() or ""] then slots = { 16 } end
  local slot = SLOT_NAME[slots[1]]
  if owned(item) then return nil end
  local floors = type(c.floor) == "table" and c.floor[spec] or {}
  local weak
  for _, i in ipairs(slots) do
    local eq = GetInventoryItemID and num(GetInventoryItemID("player", i))
    local s = 0
    if eq and byStats then s = statScore(GetInventoryItemLink and GetInventoryItemLink("player", i) or eq) or 0
    elseif eq and live then s = liveScore(eq) or 0
    elseif eq then s = tonumber(scores[eq]) or (main and liveScore(eq)) or tonumber(floors[slot]) or 0 end
    if not weak or s < weak then weak = s end
  end
  weak = weak or 0
  if sc <= weak * DR.Gear.K.SCORE_GAIN or sc <= weak then return nil end
  local d = D.Data()
  local it = d and d.items and d.items[item]
  return { gain = sc - weak, slot = slot, eq = weak, score = sc, src = byStats and "stats" or nil,
    req = type(it) == "table" and it.req or nil }
end

-- Roll etiquette (#175): who in the party uses an item as main spec (class, role, armour), and your verdict.
-- A main-spec upgrade is NEED, anything else GREED. Advice only: nothing here ever rolls.
D.ROLL = {
  SOON = 10, -- a member's own armour: the best type its class wears at its level + this
  ITEMS_PER_BOSS = 3, -- items per boss on the gear card: NEED first, then GREED, biggest gain first
  NEED = "4ade80", GREED = "ffd24a",
  ARMOR = { [1] = "cloth", [2] = "leather", [3] = "mail", [4] = "plate" }, -- item cls 4 (armour) subclass -> type
  RANK = { cloth = 1, leather = 2, mail = 3, plate = 4 },
  SHIELD_SUB = 6,
  -- the item's kind: the first match (stats are GetItemStats keys as Gear.lua reads them)
  KINDS = {
    -- #768: a shield with caster or healer stats (spell power, healing, mp5) is not a tank shield
    { kind = "tank", test = function(s, p) return (s.defense or 0) > 0 or (p.shield and (s.int or 0) <= 0
      and (s.damageDone or 0) <= 0 and (s.heal or 0) <= 0 and (s.mp5 or 0) <= 0) end },
    { kind = "heal", test = function(s) return (s.heal or 0) > 0 or ((s.int or 0) > 0 and (s.spi or 0) > 0) end },
    { kind = "caster", test = function(s) return (s.int or 0) > 0 or (s.damageDone or 0) > 0 end },
    { kind = "str", test = function(s) return (s.str or 0) > 0 and (s.str or 0) >= (s.agi or 0) end },
    { kind = "agi", test = function(s) return (s.agi or 0) > 0 or (s.ap or 0) > 0 end },
  },
  -- the kind in words, for the hover
  KIND_WORDS = { tank = "defense", heal = "intellect and spirit", caster = "intellect", str = "strength",
    agi = "agility" },
  -- main-spec use per class: own armour {type, from level}, the kinds each role takes, shields
  CLASS_ORDER = { "WARRIOR", "PALADIN", "HUNTER", "SHAMAN", "ROGUE", "DRUID", "PRIEST", "MAGE", "WARLOCK" },
  CLASS = {
    WARRIOR = { armor = { { "mail", 1 }, { "plate", 40 } }, shield = true,
      tank = { tank = true, str = true }, dps = { str = true, agi = true } },
    PALADIN = { armor = { { "mail", 1 }, { "plate", 40 } }, shield = true,
      tank = { tank = true, str = true }, healer = { heal = true, caster = true }, dps = { str = true } },
    HUNTER = { armor = { { "leather", 1 }, { "mail", 40 } }, dps = { agi = true } },
    SHAMAN = { armor = { { "leather", 1 }, { "mail", 40 } }, shield = true,
      healer = { heal = true, caster = true }, dps = { agi = true, str = true, caster = true } },
    ROGUE = { armor = { { "leather", 1 } }, dps = { agi = true } },
    DRUID = { armor = { { "leather", 1 } }, tank = { tank = true, agi = true }, healer = { heal = true, caster = true },
      dps = { agi = true, caster = true } },
    PRIEST = { armor = { { "cloth", 1 } }, healer = { heal = true, caster = true }, dps = { caster = true, heal = true } },
    MAGE = { armor = { { "cloth", 1 } }, dps = { caster = true } },
    WARLOCK = { armor = { { "cloth", 1 } }, dps = { caster = true } },
  },
  ROLES = { "tank", "healer", "dps" },
  GROUP_ROLE = { TANK = "tank", HEALER = "healer", DAMAGER = "dps" },
  -- GetItemStats keys (Gear.lua's STAT_KEY, plus healing)
  STAT_KEY = { ITEM_MOD_STAMINA_SHORT = "sta", ITEM_MOD_STRENGTH_SHORT = "str", ITEM_MOD_AGILITY_SHORT = "agi",
    ITEM_MOD_INTELLECT_SHORT = "int", ITEM_MOD_SPIRIT_SHORT = "spi", ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = "defense",
    ITEM_MOD_SPELL_POWER_SHORT = "damageDone", ITEM_MOD_ATTACK_POWER_SHORT = "ap",
    ITEM_MOD_SPELL_HEALING_DONE_SHORT = "heal", ITEM_MOD_SPELL_HEALING_DONE = "heal",
    ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = "damageDone", ITEM_MOD_SPELL_DAMAGE_DONE = "damageDone",
    ITEM_MOD_MANA_REGENERATION_SHORT = "mp5" },
  -- the hover sentences, by verdict row
  SAY = {
    [1] = "The game doesn't let you need this.",
    [2] = "Not an upgrade for you.",
    [3] = "Need: %s upgrade, +%s %s.",
    -- rows 4 and 5 are gone: armour below yours is no upgrade at all (new #41, D.NeverUpgrade)
    [6] = "Greed: %s (%s, %s) uses it as main spec.",
    [7] = "Greed: there is %s in the group (%s is theirs).",
    [8] = "Greed: %s upgrade, nobody here uses it as main spec.",
    [9] = "Greed: %s upgrade, not your main spec.",
    UNKNOWN = "Stats not loaded yet.",
  },
}

do
  local R = D.ROLL

  -- The best armour type a class wears at a level ("mail" for a level-40 shaman).
  function D.OwnArmor(class, level)
    local c = R.CLASS[class or ""]
    if not c then return nil end
    local best
    for _, a in ipairs(c.armor) do if (tonumber(level) or 1) >= a[2] then best = a[1] end end
    return best
  end

  -- The party (party1..4): {name, class, role, level, unit}; {} solo. Cached until GROUP_ROSTER_UPDATE.
  function D.Party()
    if D.party then return D.party end
    local out = {}
    for k = 1, 4 do
      local u = "party" .. k
      local okE, ex = pcall(UnitExists, u)
      if okE and DR.Plain(ex) then
        local okC, _, cls = pcall(UnitClass, u)
        cls = okC and DR.Plain(cls) or nil
        local okN, name = pcall(UnitName, u)
        name = okN and DR.Plain(name) or nil
        local okL, lv = pcall(UnitLevel, u)
        lv = okL and num(lv) or nil
        local role
        if UnitGroupRolesAssigned then
          local okR, r = pcall(UnitGroupRolesAssigned, u)
          role = okR and R.GROUP_ROLE[DR.Plain(r) or ""] or nil
        end
        out[#out + 1] = { name = type(name) == "string" and name or u, class = type(cls) == "string" and cls or nil,
          role = role, level = lv and lv > 0 and lv or nil, unit = u }
      end
    end
    D.party = out
    return out
  end
  DR:On("GROUP_ROSTER_UPDATE", function() D.party = nil end)

  -- An item as a roll sees it: {armor, kind, shield, slot, known, stats}. known = false: stats not in the client
  -- yet (requested; the card repaints): armour type only, kind "any".
  local profiles = {}
  D.profiles = profiles
  -- #845: item data asked of the client. An item still without data after ITEMS.TRIES answers (not on this server) is
  -- left alone for the session: asked again on every rebuild, its answers kept the tiles rebuilding for good.
  D.ITEMS = D.ITEMS or { TRIES = 2 }
  local waits, answers = {}, {}
  D.itemWaits, D.itemAnswers = waits, answers
  -- Ask for item's data once per answer -> true while an answer is worth waiting for.
  function D.ItemAsk(item)
    item = tonumber(item)
    if not item or (answers[item] or 0) >= (tonumber(D.ITEMS.TRIES) or 2) then return false end
    if not waits[item] then
      waits[item] = true
      if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, item) end
    end
    return true
  end
  -- The client answered for item -> true when the tiles waited for it (they rebuild).
  function D.ItemAnswer(item)
    item = tonumber(item)
    if not (item and waits[item]) then return false end
    waits[item], answers[item] = nil, (answers[item] or 0) + 1
    return true
  end
  function D.ItemProfile(item)
    item = tonumber(item)
    if not item then return { kind = "any", known = false } end
    if profiles[item] then return profiles[item] end
    local cls, sub = itemClass(item)
    local inv = invType(item)
    local p = { known = false, kind = "any" }
    p.armor = armorOf(item, inv)
    p.shield = ((cls == 4 and sub == R.SHIELD_SUB) or inv == 14) or nil
    local slots = inv and INV_SLOTS[inv]
    p.slot = slots and SLOT_NAME[slots[1]] or nil
    local f = C_Item and C_Item.GetItemStats or GetItemStats
    local t
    if f then
      local ok, v = pcall(f, "item:" .. item)
      t = ok and DR.Plain(v) or nil
    end
    local cached = true
    if C_Item and C_Item.IsItemDataCachedByID then
      local ok, v = pcall(C_Item.IsItemDataCachedByID, item)
      if ok and DR.Plain(v) == false then cached = false end
    end
    if type(t) ~= "table" or not cached then
      if not D.ItemAsk(item) then profiles[item] = p end -- #177: the tiles rebuild when it arrives; #845: or never
      return p
    end
    local s = {}
    for k, v in pairs(t) do
      local key, n = R.STAT_KEY[k], num(v)
      if key and n then s[key] = (s[key] or 0) + n end
    end
    p.stats, p.known = s, true
    for _, k in ipairs(R.KINDS) do
      if k.test(s, p) then p.kind = k.kind break end
    end
    profiles[item] = p
    return p
  end

  -- The roles of a class whose row takes a kind ({} for none); "any" fits every role the class has.
  local function rolesFor(class, kind)
    local c = R.CLASS[class or ""]
    local out = {}
    if not c then return out end
    for _, r in ipairs(R.ROLES) do
      if c[r] and (kind == "any" or c[r][kind]) then out[#out + 1] = r end
    end
    return out
  end

  -- Does the item's armour (or shield) suit a class at a level? Own armour = the best type it wears now or at
  -- level + SOON (a level-33 paladin counts for mail and plate).
  local function armorFits(profile, class, level)
    local c = R.CLASS[class or ""]
    if not c then return false end
    if profile.shield and not c.shield then return false end
    level = tonumber(level) or 1
    return profile.armor == nil or profile.armor == D.OwnArmor(class, level)
      or profile.armor == D.OwnArmor(class, level + R.SOON)
  end

  -- The members who use the item as main spec: sure (role known, its row takes the kind), maybe (role unknown,
  -- some row of the class takes it). "any" fits every row.
  function D.Contenders(profile, party, me)
    local sure, maybe = {}, {}
    if type(profile) ~= "table" then return sure, maybe end
    local lv0 = me and tonumber(me.level) or myLevel()
    for _, m in ipairs(party or {}) do
      if m.class and not (me and me.name and m.name == me.name) and armorFits(profile, m.class, m.level or lv0) then
        local c = R.CLASS[m.class]
        if m.role then
          if c[m.role] and (profile.kind == "any" or c[m.role][profile.kind]) then sure[#sure + 1] = m end
        elseif #rolesFor(m.class, profile.kind) > 0 then
          maybe[#maybe + 1] = m
        end
      end
    end
    return sure, maybe
  end

  -- "mail with intellect and spirit", "a shield", "gear with strength"
  local function itemWords(p)
    local s = p.stats or {}
    local w = R.KIND_WORDS[p.kind]
    if p.kind == "heal" and (s.heal or 0) > 0 then w = "healing"
    elseif p.kind == "caster" and (s.int or 0) <= 0 then w = "spell power"
    elseif p.kind == "agi" and (s.agi or 0) <= 0 then w = "attack power"
    elseif p.kind == "tank" and (s.defense or 0) <= 0 then w = nil end
    if p.armor then return w and (p.armor .. " with " .. w) or p.armor end
    if p.shield then return w and ("a shield with " .. w) or "a shield" end
    return "gear with " .. (w or "these stats")
  end

  local function whoAmI()
    local okN, n = pcall(UnitName, "player")
    return { name = okN and DR.Plain(n) or nil, class = classFile(), level = myLevel() }
  end

  -- The verdict: {roll = "NEED" | "GREED", kind = "main" | "off" | "talent" | "none", spec, up, rule (1-3, 6-9),
  -- why (the hover sentence), more, rivals, profile}. Pure given its arguments, the character data, your gear.
  function D.RollEtiquette(item, party, canNeed)
    party = party or {}
    local c = D.Char()
    local me = whoAmI()
    local p = D.ItemProfile(item)
    local et = { roll = "GREED", kind = "none", rivals = {}, profile = p }
    if c then
      local up = D.Upgrade(item, c.spec)
      if up then et.kind, et.spec, et.up = "main", c.spec, up end
      if not up and c.off and c.off ~= c.spec then
        up = D.Upgrade(item, c.off)
        if up then et.kind, et.spec, et.up = "off", c.off, up end
      end
      local tree = D.ActiveTree()
      if not up and tree and tree ~= c.spec and tree ~= c.off then
        up = D.Upgrade(item, tree, true)
        if up then et.kind, et.spec, et.up = "talent", tree, up end
      end
    else
      -- no per-character data (a release install): score for the spec your talents are in (new #27)
      local tree = D.ActiveTree()
      local up = D.Upgrade(item, tree)
      if up then et.kind, et.spec, et.up = "main", tree, up end
    end
    local S = R.SAY
    local label = specLabel(et.spec)
    if et.kind == "main" then
      -- a main-spec upgrade is always NEED (new #41)
      et.rule, et.roll = 3, "NEED"
      et.why = format(S[3], label, fmtGain(et.up.gain), slotLabel(et.up.slot))
    elseif et.kind == "off" or et.kind == "talent" then
      -- anything else is GREED; the sentence says who else wants it
      local sure, maybe = {}, {}
      if p.kind ~= "any" then sure, maybe = D.Contenders(p, party, me) end
      local head = label .. (et.kind == "off" and " off-spec" or " talents")
      if #sure > 0 then
        local m = sure[1]
        et.rule, et.rivals = 6, sure
        et.why = format(S[6], tostring(m.name), tostring(m.class):lower(), tostring(m.role))
      elseif #maybe > 0 then
        local seen, cls = {}, {}
        for _, m in ipairs(maybe) do
          local n = tostring(m.class):lower()
          if not seen[n] then seen[n] = true; cls[#cls + 1] = "a " .. n end
        end
        et.rule, et.rivals = 7, maybe
        et.why = format(S[7], tconcat(cls, " and "), itemWords(p))
      elseif #party > 0 then
        et.rule, et.why = 8, format(S[8], head)
      else
        et.rule, et.why = 9, format(S[9], head)
      end
    else
      et.rule, et.why = 2, S[2]
    end
    if D.SetRule then D.SetRule(et, item, p) end -- new #115: a piece of a gear set
    if canNeed == false then et.rule, et.roll, et.why, et.more = 1, "GREED", S[1], nil end
    if not p.known and et.kind ~= "none" then et.more = et.more and (et.more .. " " .. S.UNKNOWN) or S.UNKNOWN end
    return et
  end
end

-- roll, why, upgrade, et: D.RollEtiquette with your party (#175); the glow, chat line and gear card agree.
-- why: the hover sentence without "Need: " / "Greed: ", plus et.more.
function D.RollAdvice(item, canNeed)
  -- without per-character data the etiquette still runs, by the item's own stats (new #27)
  local et = D.RollEtiquette(item, D.Party(), canNeed)
  if not D.Char() and not et.up then return "GREED", "no dungeon data for this character", nil, et end
  local why = tostring(et.why or ""):gsub("^Need: ", ""):gsub("^Greed: ", ""):gsub("^%l", string.upper)
  if et.more then why = why .. " " .. et.more end
  return et.roll, why, et.up, et
end

-- #845: an item's roll advice kept between tile builds. One verdict reads the item's tooltip and scores it against the worn
-- slots; all of Dire Maul's loot on every build was ~1 s a paint. D.AdviceDirty() ends them all, D.AdviceDirty(item) one.
D.ADVICE = D.ADVICE or { SLICE_MS = 6 }
local advice, adviceGen, pickGen = {}, 0, 0
D.advice = advice
function D.AdviceDirty(item)
  if item then advice[tonumber(item) or 0], pickGen = nil, pickGen + 1 else adviceGen = adviceGen + 1 end
end
function D.AdviceGen() return adviceGen end
-- worn gear or the level changed with no event seen: the kept advice goes (18 cheap reads, nothing allocated)
local worn = {}
function D.AdviceCheck()
  local changed = false
  for inv = 1, 18 do
    local id = GetInventoryItemID and num(GetInventoryItemID("player", inv)) or 0
    if worn[inv] ~= id then worn[inv], changed = id, true end
  end
  local lv = myLevel()
  if worn.level ~= lv then worn.level, changed = lv, true end
  if changed then adviceGen = adviceGen + 1 end
end
function D.PickGen() return adviceGen * 1048576 + pickGen end -- the quest reward picks': one item's data ends them too
-- item's kept advice {gen, roll, why, up, et}, made now when stale. lazy: the kept one of any age, nil when none.
function D.Advised(item, lazy)
  local a = advice[item]
  if a and (lazy or a.gen == adviceGen) then return a end
  if lazy then return nil end
  local gen = adviceGen
  local roll, why, up, et = D.RollAdvice(item)
  a = { gen = gen, roll = roll, why = why, up = up, et = et }
  advice[item] = a
  return a
end

-- #153: the locals the later parts use (each re-localizes them from D._)
D._ = {}
D._.DOT, D._.WORDS = DOT, WORDS
D._.say, D._.now, D._.num, D._.myLevel, D._.classFile, D._.fmtK = say, now, num, myLevel, classFile, fmtK
D._.fmtGain, D._.norm, D._.slotLabel, D._.invType, D._.equippedSet = fmtGain, norm, slotLabel, invType, equippedSet
D._.owned, D._.armorOf = owned, armorOf
