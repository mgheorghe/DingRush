-- Train, part 1/2 (#153): what the class trainer teaches you, the want list that weighs it (new #59), what it
-- costs, and whether a class TRAIN step goes, waits or skips.
local _, DR = ...

local Train = {}
DR.Train = Train

local floor, max, min = math.floor, math.max, math.min
local format, tonumber, type, ipairs = string.format, tonumber, type, ipairs

local WK = {
  SOON_FRAC = 0.25,  -- something to train now: wait for the next level only when this share of the level is left
  SOON_STEPS = 6,  -- ... and these many steps ahead cover it
  AHEAD = 25,  -- steps looked at for the XP that reaches the level
  LOOK_LEVELS = 4,  -- levels looked at for the next spells
  LEAVE_YD = 800,  -- a step this far from the trainer leaves the area
  MAX_WAITS = 4,  -- moves of one TRAIN step at one level
  SEEN_SEC = 7200,  -- a trainer window read counts this long, at the level it was read at
}
Train.WaitK = WK
local CACHE_SEC = 5
local GAIN = { TURNIN = true, COMPLETE = true, GRIND = true, DUNGEON = true }
local LEAVE = { FLY = true, HEARTH = true }

local cache = {}
Train.cache = cache

local num = DR.U.num
local function call(f, ...)
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, ...)
  if not ok then return nil end
  return DR.Plain(v)
end
local function nav() return DingRushLog and DingRushLog.nav end
local function clock() return GetTime and GetTime() or 0 end

-- Is spell `id` in your spellbook? (C_SpellBook first: Forever's Mainline API)
local function known(id)
  id = num(id)
  if not id then return false end
  local SB = C_SpellBook
  if SB and call(SB.IsSpellKnown, id) == true then return true end
  if call(IsSpellKnown, id) == true then return true end
  return call(IsPlayerSpell, id) == true
end
Train.Known = known

local function classInfo()
  if not UnitClass then return nil, nil end
  local ok, name, token, id = pcall(UnitClass, "player")
  if not ok then return nil, nil end
  return DR.Plain(token), num(id), DR.Plain(name)
end
local function raceID()
  if not UnitRace then return nil end
  local ok, _, _, id = pcall(UnitRace, "player")
  return ok and num(id) or nil
end

local function naowh()
  local ns = _G.NaowhForever
  return type(ns) == "table" and ns or nil
end

-- A class TRAIN step: no profession on it, and its NPC teaches none.
function Train:IsClassStep(s)
  if type(s) ~= "table" or s.type ~= "TRAIN" or s.prof then return false end
  local note = type(s.note) == "string" and s.note or ""
  if s.trainLevel or note:find("trainer: level %d+ spells") then return true end
  local L = DR.Live
  if s.npc and L and L.TrainerProfession then
    local ok, p = pcall(L.TrainerProfession, L, s.npc)
    if ok and p then return false end
  end
  return note == "" or not note:find(":")
end

-- The level the planner wrote on the step (trainLevel, else its note "level 8 spells").
function Train.StepLevel(s)
  if type(s) ~= "table" then return nil end
  local l = num(s.trainLevel)
  if l then return l end
  return tonumber((type(s.note) == "string" and s.note or ""):match("[Ll]evel (%d+) spells"))
end

---------------------------------------------------------------------------
-- What you can train at a level
---------------------------------------------------------------------------
local function seen()
  local s = DingRushLog and DingRushLog.trainSeen
  if type(s) ~= "table" or not num(s.level) then return nil end
  if type(s.services) == "table" and #s.services == 0 then return nil end -- #323: an empty list is no read
  if time and num(s.t) and time() - s.t > WK.SEEN_SEC then return nil end
  return s
end
Train.Seen = seen

local function raceOK(e, race)
  if type(e.races) ~= "table" or not race then return true end
  for _, r in ipairs(e.races) do if r == race then return true end end
  return false
end

-- The spells of a spell ID: name and rank ("Rank 3" -> 3), when the client says (C_Spell, GetSpellInfo).
local function spellName(id)
  id = num(id)
  if not id then return nil, nil end
  local S = C_Spell
  local n = S and call(S.GetSpellName, id)
  if type(n) ~= "string" then n = call(GetSpellInfo, id) end
  local sub = (S and call(S.GetSpellSubtext, id)) or call(GetSpellSubtext, id)
  return type(n) == "string" and n or nil, type(sub) == "string" and tonumber(sub:match("(%d+)")) or nil
end

-- Naowh's TrainingData for your class, read here: {level, spell, cost, needs=, quest=, talent=, races=}.
-- Returns the services you lack at `level`: {spell, name, rank, level, cost}.
local function fromData(rows, level)
  local race = raceID()
  local inList, after = {}, {}
  for _, e in ipairs(rows) do
    if type(e) == "table" and num(e[2]) then
      inList[e[2]] = true
      if num(e.needs) then after[e.needs] = e[2] end
    end
  end
  local out = {}
  for _, e in ipairs(rows) do
    local lv, id = type(e) == "table" and num(e[1]), type(e) == "table" and num(e[2])
    if lv and id and lv <= level and not e.quest and raceOK(e, race) and not (e.talent and not known(e.talent))
      and not known(id) and not (after[id] and known(after[id]))
      and not (num(e.needs) and not inList[e.needs] and not known(e.needs)) then
      local name, rank = spellName(id)
      out[#out + 1] = { spell = id, name = name, rank = rank, level = lv, cost = num(e[3]) or num(e.cost) or 0 }
    end
  end
  return out
end

-- The want list: each service weighed for your class, talent tree, role and your own picks (they win) as high / normal / skip;
-- only wanted spells count, cost and quicken kills. Short of gold the most valuable go first (docs/DESIGN-V6.md "Train want list").
local K = {
  HIGH_GAIN = 0.02,   -- a power rank adding this share of a kill or more is high value
  CORE_GAIN = 0.03,   -- a core spell of the tree (no damage share of its own)
  KEEP_GAIN = 0.015,  -- any other wanted spell
  ANY_GAIN = 0.03,    -- a service without a name (count only): the old flat value of a spell
  MIN_GAIN = 0.003,   -- a power rank's floor
  FREE_SEC = 60,      -- a skipped trainer this many seconds off the plan's way is a free visit
  NEAR_YD = 400,      -- ... or you stand this close to it
  FREE_AFTER = 600,   -- ... but not right after the skip (you just said no there)
  SHOW = 4,           -- names on the step line per list
  -- new #65: utility priced (Train.PRICE): seconds a rank saves per level of play, over the levels it is used
  UTIL_GAIN = 0.002,  -- a utility spell whose price can't be worked out: kept, at this low value
  LOW_GAIN = 0.004,   -- a rule's "normal" with little leveling value (rule.gain overrides)
  UTIL_LIFE = 10,     -- levels a utility rank is used (at most the levels left to 60)
  CITY_TRIPS = 1,     -- city trips per level a teleport replaces (trainer, bank, auction house; ESTIMATE)
  TELEPORT_SEC = 30,  -- a teleport's cast and loading screen
  FIGHT_SHARE = 0.25, -- Nodes.K.FIGHT_SHARE when Nodes isn't loaded: a gain's seconds are this share of a level
}
Train.K = K

-- tools/power.py SPELLS: rank levels and values (ESTIMATE; values nil = the Shadow Bolt CURVE at the level)
local CURVE = { { 1, 15.5 }, { 6, 29.0 }, { 12, 56.5 }, { 20, 98.0 }, { 28, 160.0 }, { 36, 226.5 }, { 44, 309.5 },
  { 52, 394.0 }, { 60, 481.0 } }
Train.POWER = {
  PALADIN = {
    ["Seal of Righteousness"] = { levels = { 1, 10, 18, 26, 34, 42, 50, 58 } },
    ["Blessing of Might"] = { levels = { 4, 12, 22, 32, 42, 52, 60 }, values = { 20, 35, 55, 85, 115, 155, 185 } },
    ["Consecration"] = { levels = { 20, 30, 40, 50, 60 }, values = { 64, 120, 192, 280, 384 } },
    ["Holy Strike"] = { levels = { 6, 12, 20, 28, 36, 44, 52, 60 } },
    ["Exorcism"] = { levels = { 20, 28, 36, 44, 52, 60 }, values = { 95, 165, 249, 345, 457, 577 } },
    ["Retribution Aura"] = { levels = { 16, 26, 36, 46, 56 }, values = { 5, 10, 15, 20, 25 } },
    ["Holy Shield"] = { levels = { 40, 50, 60 }, values = { 65, 95, 130 } },
  },
  WARLOCK = {
    ["Shadow Bolt"] = { levels = { 1, 6, 12, 20, 28, 36, 44, 52, 60 } },
    ["Corruption"] = { levels = { 4, 14, 24, 34, 44, 54, 60 }, values = { 40, 90, 222, 324, 486, 666, 822 } },
    ["Immolate"] = { levels = { 1, 10, 20, 30, 40, 50, 60 }, values = { 28, 59, 135, 255, 389, 557, 743 } },
    ["Bane of Agony"] = { levels = { 8, 18, 28, 38, 48, 58 }, values = { 84, 180, 324, 504, 780, 1044 } },
    ["Drain Life"] = { levels = { 14, 22, 30, 38, 46, 54 }, values = { 50, 85, 145, 205, 275, 355 } },
  },
  PRIEST = {
    ["Shadow Word: Pain"] = { levels = { 4, 10, 18, 26, 34, 42, 50, 58 }, values = { 30, 66, 132, 234, 366, 510, 672, 852 } },
    ["Mind Blast"] = { levels = { 10, 16, 22, 28, 34, 40, 46, 52, 58 }, values = { 41, 75, 116, 172, 224, 288, 356, 437, 517 } },
    ["Smite"] = { levels = { 1, 6, 14, 22, 30, 38, 46, 54 }, values = { 15, 28, 58, 98, 160, 226, 305, 393 } },
    ["Mind Flay"] = { levels = { 20, 28, 36, 44, 52, 60 }, values = { 75, 126, 186, 261, 330, 426 } },
  },
  WARRIOR = {
    ["Heroic Strike"] = { levels = { 1, 8, 16, 24, 32, 40, 48, 56 }, values = { 11, 21, 32, 44, 58, 80, 111, 138 } },
    ["Battle Shout"] = { levels = { 1, 12, 22, 32, 42, 52, 60 }, values = { 20, 40, 57, 93, 138, 193, 232 } },
    ["Rend"] = { levels = { 4, 10, 20, 30, 40, 50, 60 } },
  },
  ROGUE = {
    ["Sinister Strike"] = { levels = { 1, 6, 14, 22, 30, 38, 46, 54 }, values = { 3, 6, 10, 15, 22, 33, 52, 68 } },
    ["Eviscerate"] = { levels = { 1, 8, 16, 24, 32, 40, 48, 56, 60 } },
  },
  MAGE = {
    ["Frostbolt"] = { levels = { 4, 8, 14, 20, 26, 32, 38, 44, 50, 56 } },
    ["Fire Blast"] = { levels = { 6, 14, 22, 30, 38, 46, 54 } },
    ["Arcane Missiles"] = { levels = { 8, 16, 24, 32, 40, 48, 56 } },
  },
  HUNTER = {
    ["Serpent Sting"] = { levels = { 4, 10, 18, 26, 34, 42, 50, 58 } },
    ["Arcane Shot"] = { levels = { 6, 12, 20, 28, 36, 44, 52, 60 } },
    ["Aspect of the Hawk"] = { levels = { 10, 18, 28, 38, 48, 58 }, values = { 20, 35, 50, 70, 90, 120 } },
  },
  SHAMAN = {
    ["Lightning Bolt"] = { levels = { 1, 8, 14, 20, 26, 32, 38, 44, 50, 56 } },
    ["Earth Shock"] = { levels = { 4, 8, 14, 24, 36, 48, 60 } },
    ["Rockbiter Weapon"] = { levels = { 1, 8, 16, 24, 34, 44, 54 } },
  },
  DRUID = {
    ["Wrath"] = { levels = { 1, 6, 14, 22, 30, 38, 46, 54 } },
    ["Claw"] = { levels = { 20, 28, 38, 48, 58 } },
    ["Maul"] = { levels = { 10, 18, 26, 34, 42, 50, 58 } },
    ["Rip"] = { levels = { 20, 28, 36, 44, 52, 60 } },
  },
}
-- tools/power.py SHARES: the share of a kill's damage each spell deals, by class and tree (_ = any tree)
Train.SHARES = {
  PALADIN = {
    Protection = { ["Seal of Righteousness"] = 0.25, ["Blessing of Might"] = 0.07, ["Consecration"] = 0.10,
      ["Holy Strike"] = 0.05, ["Retribution Aura"] = 0.03, ["Exorcism"] = 0.02, ["Holy Shield"] = 0.05 },
    _ = { ["Seal of Righteousness"] = 0.27, ["Blessing of Might"] = 0.08, ["Consecration"] = 0.05,
      ["Holy Strike"] = 0.06, ["Retribution Aura"] = 0.02, ["Exorcism"] = 0.02 },
  },
  WARLOCK = { _ = { ["Shadow Bolt"] = 0.25, ["Corruption"] = 0.17, ["Immolate"] = 0.08, ["Bane of Agony"] = 0.12,
    ["Drain Life"] = 0.05 } },
  PRIEST = { _ = { ["Shadow Word: Pain"] = 0.25, ["Mind Blast"] = 0.25, ["Smite"] = 0.05, ["Mind Flay"] = 0.15 } },
  WARRIOR = { _ = { ["Heroic Strike"] = 0.15, ["Battle Shout"] = 0.06, ["Rend"] = 0.04 } },
  ROGUE = { _ = { ["Sinister Strike"] = 0.25, ["Eviscerate"] = 0.20 } },
  MAGE = { _ = { ["Frostbolt"] = 0.65, ["Fire Blast"] = 0.10, ["Arcane Missiles"] = 0.05 } },
  HUNTER = { _ = { ["Serpent Sting"] = 0.10, ["Arcane Shot"] = 0.10, ["Aspect of the Hawk"] = 0.08 } },
  SHAMAN = { _ = { ["Lightning Bolt"] = 0.20, ["Earth Shock"] = 0.15, ["Rockbiter Weapon"] = 0.15 } },
  DRUID = { _ = { ["Wrath"] = 0.10, ["Claw"] = 0.20, ["Maul"] = 0.10, ["Rip"] = 0.10 } },
}
-- The want rules by class token, talent tree and role (TrainRules.lua: data only; row fields in docs/DESIGN-V6.md). The most
-- specific row wins: the tree's role list, the tree's rows, every tree's role list, every tree's rows.
Train.RULES = Train.RULES or {}

local function key(s)
  if type(s) ~= "string" then return nil end
  local k = s:lower():gsub("[^%a]", "")
  return k ~= "" and k or nil
end
Train.Key = key
-- RULES[cls] as { [tree key] = { [role or "_"] = { [spell name] = { rows } } } }, rebuilt when the data changes
local ruleIdx = {}
local function rulesOf(cls)
  local src = Train.RULES[cls]
  if type(src) ~= "table" then return nil end
  local c = ruleIdx[cls]
  if c and c.src == src then return c.idx end
  local idx = {}
  for tree, t in pairs(src) do
    local tk = tree == "_" and "_" or key(tree)
    local byRole = {}
    local function add(role, rows)
      local by = byRole[role] or {}
      byRole[role] = by
      for _, row in ipairs(type(rows) == "table" and rows or {}) do
        for _, name in ipairs(row) do
          by[name] = by[name] or {}
          by[name][#by[name] + 1] = row
        end
      end
    end
    if tk and type(t) == "table" then
      add("_", t)
      for role, rows in pairs(t) do if type(role) == "string" then add(role, rows) end end
      idx[tk] = byRole
    end
  end
  ruleIdx[cls] = { src = src, idx = idx }
  return idx
end

-- The rule for one service: the row, its tier ("skip", "high", "normal") and why; nil when no row covers it.
function Train.Rule(cls, spec, role, name, rank)
  local I = type(name) == "string" and rulesOf(cls)
  if not I then return nil end
  local tree, any = I[key(spec) or "?"], I._
  local lists = { tree and role and tree[role], tree and tree._, any and role and any[role], any and any._ }
  local r = num(rank) or 1
  for i = 1, 4 do
    for _, row in ipairs(lists[i] and lists[i][name] or {}) do
      if r >= (num(row.from) or 1) and r <= (num(row.upto) or math.huge) then
        local tier = row.skip and "skip" or row.high and "high" or "normal"
        return row, tier, row.skip or row.high or row.normal
      end
    end
  end
  return nil
end

-- The tree the want list weighs for: the picked leveling build's (#1455), else your talents'.
local function picked() return DR.GearBuild and DR.GearBuild.Pick() end
function Train.WantSpec()
  local pick = picked()
  local t = pick and pick.tree
  return t and t:sub(1, 1):upper() .. t:sub(2):lower() or Train.Spec()
end

-- Your talent tree ("Protection"): the tree you have points in, else the route's spec, else nil.
function Train.Spec()
  local L = DR.Live
  local t = L and L.ActiveTree and L.ActiveTree()
  if type(t) ~= "string" or t == "" then
    local N = DR.Nav
    t = N and type(N.route) == "table" and N.route.spec or nil
  end
  if type(t) ~= "string" or t == "" then return nil end
  return t:sub(1, 1):upper() .. t:sub(2):lower()
end

-- new #65: the role the want list weighs for ("tank", "healer", "dps"): the picked build's, else the settings page's (else
-- the route's, DR.Role), else the one role of your tree (DR.RoleWait.SpecRoles); nil when the tree has two (Feral) or none.
function Train.Role(cls, spec)
  local pick = picked()
  if pick then return pick.role end
  local r = DR.Role and DR.Role(DR.Nav and DR.Nav.route)
  if r == "tank" or r == "healer" or r == "dps" then return r end
  local R = DR.RoleWait
  if not (R and R.SpecRoles and spec) then return nil end
  local ok, set = pcall(R.SpecRoles, cls, spec)
  local one, n = nil, 0
  for k in pairs(ok and type(set) == "table" and set or {}) do one, n = k, n + 1 end
  return n == 1 and one or nil
end

local function curve(level)
  if level <= CURVE[1][1] then return CURVE[1][2] end
  for i = 2, #CURVE do
    local a, b = CURVE[i - 1], CURVE[i]
    if level <= b[1] then return a[2] + (b[2] - a[2]) * (level - a[1]) / (b[1] - a[1]) end
  end
  return CURVE[#CURVE][2]
end
local function rankValue(sp, r)
  if not r or r < 1 then return 0 end
  r = min(r, #sp.levels)
  return sp.values and sp.values[r] or curve(sp.levels[r])
end
-- The share of a kill a power rank adds: share x (1 - the rank before's value / this rank's).
function Train.PowerGain(cls, name, level, rank, share)
  local sp = Train.POWER[cls] and Train.POWER[cls][name]
  if not (sp and share and share > 0) then return nil end
  local r
  for i, l in ipairs(sp.levels) do if l == level then r = i end end
  r = r or num(rank)
  if not r then return share * 0.25 end -- a rank we can't place: a quarter of a new spell
  local v1, v0 = rankValue(sp, r), rankValue(sp, r - 1)
  return v1 > 0 and share * (1 - v0 / v1) or 0
end

local function treeOf(t, spec)
  if type(t) ~= "table" then return nil end
  return spec and t[spec] or nil
end
local function budgetSkip(e)
  local N = DR.Nav
  local b = N and type(N.route) == "table" and type(N.route.budget) == "table" and N.route.budget or nil
  for _, s in ipairs(b and type(b.skips) == "table" and b.skips or {}) do
    if type(s) == "table" and s.name == e.name and (num(s.rank) == e.rank or (num(s.level) and num(s.level) == e.level)) then
      return tostring(s.why or "the gold plan")
    end
  end
  return nil
end

-- Utility is priced, not banned: a row with price = is worth the seconds it saves per level of play (Train.PRICE[kind](e, row,
-- level) -> seconds) over the levels the rank is used (UTIL_LIFE); less than its fee at the price of gold is a skip, else a normal
-- spell with that gain. No price: normal at UTIL_GAIN, never a skip. Kinds sec, copper, travel: docs/DESIGN-V6.md.
Train.PRICE = {
  sec = function(_, row) return num(row.sec) end,
  copper = function(_, row, L)
    local cps = num((DR.Plan.CopperPerSec(L, "buys")))
    local c = num(row.copper)
    return c and cps and cps > 0 and c / cps or nil
  end,
  travel = function(_, row)
    local TN = DR.TravelNet
    if not (TN and TN.Seconds and DR.Pos) then return nil end
    local dest = row.dest
    if type(dest) == "string" then dest = TN.NodeNamed and TN.NodeNamed(dest) or nil end
    local m, x, y = DR.Pos()
    if not (type(dest) == "table" and m and x and y) then return nil end
    local s = num(TN.Seconds({ map = m, x = x, y = y }, dest))
    if not s then return nil end
    return K.CITY_TRIPS * max(0, s - K.TELEPORT_SEC)
  end,
}

local function secText(s)
  s = floor(s + 0.5)
  if s >= 120 then return format("%d min", floor(s / 60 + 0.5)) end
  return format("%d s", s)
end

-- A utility service priced: tier, gain (as of the fight, to rank it), why, the share of the play it saves.
function Train.Price(e, row, why)
  why = why or "utility"
  local L = num(e.level) or (DR.Nav and DR.Nav.MyLevel and DR.Nav.MyLevel()) or 30
  local f = Train.PRICE[row.price]
  local ok, sec = false, nil
  if f then ok, sec = pcall(f, e, row, L) end
  sec = ok and num(sec) or nil
  if not sec then return "normal", K.UTIL_GAIN, why .. " (no price: kept at a low value)" end
  local V = DR.Value
  local life = min(K.UTIL_LIFE, max(1, 60 - L))
  local total = sec * life
  local cps = num((DR.Plan.CopperPerSec(L, "buys")))
  if cps and cps > 0 and (num(e.cost) or 0) / cps > total then
    return "skip", 0, format("worth less than its gold: %s, about %s saved over %d levels", why, secText(total), life)
  end
  local levelSec = V and V.LevelSec and num(V.LevelSec(L)) or 3600
  local NK = DR.Nodes and DR.Nodes.K
  local share = NK and num(NK.FIGHT_SHARE) or K.FIGHT_SHARE
  local gain = max(K.MIN_GAIN, sec / (levelSec * share))
  return "normal", gain, format("%s: about %s a level", why, secText(sec)), gain * share
end

-- Your own pick per spell: right-click a service in the class trainer window to train or skip (every rank, this character:
-- DingRushLog.trainPick[name]); it wins over the rules. Right-click again: back to the want list.
local function picks()
  local p = DingRushLog and DingRushLog.trainPick
  return type(p) == "table" and p or nil
end
function Train.Pick(name)
  local p = picks()
  local v = p and type(name) == "string" and p[name] or nil
  return (v == "train" or v == "skip") and v or nil
end
local function changed(why)
  for k in pairs(cache) do cache[k] = nil end
  local R = DR.Replan
  if R and R.LiveWant then pcall(R.LiveWant, R, why, true) end
  local N = DR.Nav
  if N and N.StepChanged and N.route then pcall(N.StepChanged, N) end
  if DR.UI and DR.UI.Refresh then pcall(DR.UI.Refresh, DR.UI) end
end
-- Mark spell `name` "train" or "skip"; nil: back to the want list.
function Train.SetPick(name, v)
  if type(name) ~= "string" or type(DingRushLog) ~= "table" then return nil end
  if v ~= "train" and v ~= "skip" then v = nil end
  local p = picks()
  if not p then
    if not v then return nil end
    p = {}
    DingRushLog.trainPick = p
  end
  p[name] = v
  if not next(p) then DingRushLog.trainPick = nil end
  changed(v and format("you marked %s %s at the trainer", name, v) or format("%s is back on the want list", name))
  return v
end
-- Your picks, sorted: { {name, pick} }.
function Train.Picks()
  local out = {}
  for name, v in pairs(picks() or {}) do
    if type(name) == "string" and (v == "train" or v == "skip") then out[#out + 1] = { name = name, pick = v } end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end
-- The leveling build changed (GearBuild.Changed): the want list again, and the marks of an open trainer window
function Train.BuildChanged()
  changed("you picked another leveling build")
  if Train.classWindow and Train.Window then Train.Window.PaintAll() end
end
function Train.ClearPicks()
  if type(DingRushLog) ~= "table" or not DingRushLog.trainPick then return end
  DingRushLog.trainPick = nil
  changed("you cleared your trainer picks")
end

-- One service weighed for cls, spec and role: tier ("high", "normal", "skip", "any" without a name), its gain and why (the
-- hover text). In order: your pick, the rules' skip, the gold plan's skips, a power rank (a rule's high keeps it high), the
-- rules' high and normal rows (utility priced: Train.Price), else normal.
function Train.Want(e, cls, spec, role)
  if type(e) ~= "table" or type(e.name) ~= "string" then return "any", K.ANY_GAIN end
  local sh = treeOf(Train.SHARES[cls], spec) or (Train.SHARES[cls] and Train.SHARES[cls]._) or {}
  local g = Train.PowerGain(cls, e.name, e.level, e.rank, sh[e.name])
  local pick = Train.Pick(e.name)
  if pick == "skip" then return "skip", 0, "you marked it skip" end
  if pick == "train" then return "high", max(g or 0, K.CORE_GAIN), "you marked it train" end
  local row, tier, why = Train.Rule(cls, spec, role, e.name, e.rank)
  if tier == "skip" then return "skip", 0, why end
  local bwhy = budgetSkip(e)
  if bwhy then return "skip", 0, bwhy end
  if g then
    if tier == "high" then return "high", max(g, K.CORE_GAIN), why end
    return g >= K.HIGH_GAIN and "high" or "normal", max(g, K.MIN_GAIN), why or "kill speed"
  end
  if tier == "high" then return "high", K.CORE_GAIN, why end
  if row and row.price then return Train.Price(e, row, why) end
  if row then return "normal", num(row.gain) or (row.low and K.LOW_GAIN) or K.KEEP_GAIN, why end
  return "normal", K.KEEP_GAIN, nil
end

-- The gold the trainer may spend: your money less what the plan's other buys hold back (Nodes.Reserve), and
-- whether the gold plan is behind or short (DR.Budget:Status). room nil: unknown.
function Train.GoldRoom()
  local have = num(call(GetMoney))
  local other = 0
  local Nd = DR.Nodes
  if Nd and Nd.Reserve then
    local ok, _, parts = pcall(Nd.Reserve)
    for _, p in ipairs(ok and type(parts) == "table" and parts or {}) do
      if p.node ~= "train" then other = other + (num(p.cost) or 0) end
    end
  end
  local B, N = DR.Budget, DR.Nav
  local tight = false
  if B and B.Status and N and N.route then
    local ok, st = pcall(B.Status, B, N.route)
    tight = ok and type(st) == "table" and (st.status == "behind" or st.status == "short") or false
  end
  return have and max(0, have - other) or nil, tight
end

local function sig(e) return e.name and (e.name .. (e.rank and (" r" .. e.rank) or "")) or ("#" .. tostring(e.spell or e.level)) end
Train.Sig = sig

-- The last trainer window of this character (kept: the book of what you lack, unavailable ranks with their
-- levels when the window listed them). An empty book is no read (#323): the trainer data answers, and a saved one heals.
local function book()
  local b = DingRushLog and DingRushLog.trainBook
  if type(b) ~= "table" or not num(b.level) or type(b.services) ~= "table" or #b.services == 0 then return nil end
  return b
end
Train.Book = book

-- Riding and dual spec at the class trainer (the Recorder's tc prices) are milestones of the gold plan
-- (tools/budget_costs.py), not spells: the want list leaves them out.
local function milestone(e)
  local n = type(e) == "table" and e.name
  return type(n) == "string" and (n:find("Riding", 1, true) or n:find("Secondary Talents", 1, true)
    or n:find("Dual Talent", 1, true) or n:find("Dual Spec", 1, true)) and true or false
end

-- The services the class trainer teaches you at `level` that you lack: a list ({name, rank, level, cost, spell}) and its source,
-- or nil, the source and a count when only a count is known. Sources in order: this level's window (within SEEN_SEC), the book
-- (DingRushLog.trainBook), Naowh Forever when installed. noWindow: not the window.
function Train:Services(level, noWindow)
  local w = seen()
  local cur = DR.Nav and DR.Nav.MyLevel and DR.Nav.MyLevel()
  if not noWindow and w and w.level == level and level == cur then
    if type(w.services) == "table" then
      local out = {}
      for _, e in ipairs(w.services) do if e.kind == "available" and not milestone(e) then out[#out + 1] = e end end
      return out, "window"
    end
    if num(w.avail) then return nil, "window", w.avail end
  end
  local b = book()
  if b and (level <= b.level or b.unavail) then
    local out = {}
    for _, e in ipairs(b.services) do
      local lv = num(e.level) or b.level
      -- unavailable at the read with its level met: a talent or a quest it needs, not the level
      if lv <= level and (e.kind == "available" or (e.kind == "unavailable" and lv > b.level)) and not milestone(e) then
        out[#out + 1] = e
      end
    end
    -- #323: past its level a book answers with what it lists; its "nothing" there is the trainer data's to say
    if #out > 0 or level <= b.level or not naowh() then return out, "book" end
  end
  local ns = naowh()
  if ns and type(ns.Training) == "table" and type(ns.Training.Plan) == "function" then
    local ok, plan = pcall(ns.Training.Plan, level)
    if ok and type(plan) == "table" and type(plan.now) == "table" then
      local out = {}
      for _, e in ipairs(plan.now) do
        if type(e) == "table" and not e.quest then
          local id = num(e.spell) or num(e.id) or num(e[2])
          local name, rank = spellName(id)
          out[#out + 1] = { spell = id, name = name, rank = rank, level = num(e.level) or num(e[1]) or level,
            cost = num(e.cost) or num(e[3]) }
        end
      end
      return out, "naowh"
    end
  end
  if ns and type(ns.TrainingData) == "table" then
    local _, id = classInfo()
    local rows = id and ns.TrainingData[id]
    if type(rows) == "table" then return fromData(rows, level), "data" end
  end
  return nil
end

-- What to train at `level`: {train, skip, want (wanted before the gold), n, cost, src, named, spec}; nil when
-- no source says. train: the wanted ones the gold allows, the most valuable first; skip: the rest, each with
-- why. n: #train (noWindow: #want, so levels compare alike). A count-only source: {n, src} (no lists).
function Train:Plan(level, noWindow)
  level = num(level)
  if not level then return nil end
  local ck = "p" .. level .. (noWindow and "d" or "")
  local c = cache[ck]
  if c and clock() - c.t < CACHE_SEC then return c.plan end
  local list, src, raw = self:Services(level, noWindow)
  local plan
  if list then
    local cls = classInfo()
    local spec = Train.WantSpec()
    local role = Train.Role(cls, spec)
    local want, skips = {}, {}
    local named = false
    for _, e in ipairs(list) do
      local tier, gain, why, play = Train.Want(e, cls, spec, role)
      local x = { name = e.name, rank = num(e.rank), level = num(e.level), cost = num(e.cost) or 0, spell = e.spell,
        tier = tier, gain = gain, why = why, play = play }
      if e.name then named = true end
      if tier == "skip" then skips[#skips + 1] = x else want[#want + 1] = x end
    end
    local order = { high = 1, any = 2, normal = 3 }
    table.sort(want, function(a, b)
      if order[a.tier] ~= order[b.tier] then return order[a.tier] < order[b.tier] end
      if a.gain ~= b.gain then return a.gain > b.gain end
      return sig(a) < sig(b)
    end)
    local room, tight = Train.GoldRoom()
    local train, spent = {}, 0
    for _, e in ipairs(want) do
      if e.tier == "normal" and tight then
        e.why = "the gold plan is behind"
        skips[#skips + 1] = e
      elseif e.tier == "normal" and room and spent + e.cost > room then
        e.why = "gold"
        skips[#skips + 1] = e
      else
        train[#train + 1] = e
        spent = spent + e.cost
      end
    end
    plan = { train = train, skip = skips, want = want, cost = spent, src = src, named = named, spec = spec,
      role = role, n = noWindow and #want or #train }
  elseif raw ~= nil then
    plan = { n = raw, src = src }
  end
  cache[ck] = { plan = plan, t = clock() }
  return plan
end

-- Wanted spells the class trainer teaches you at `level` that you don't know: count, source; nil when no
-- source says (no window read at this level, no book, no Naowh). noWindow: levels compared alike.
function Train:Count(level, noWindow)
  local p = self:Plan(level, noWindow)
  if not p then return nil end
  return p.n, p.src
end

-- #146: what the wanted spells at `level` cost, copper (the gold the live plan holds back for the trainer);
-- a count-only window read: its total. nil when no source says.
function Train:Cost(level)
  level = num(level)
  if not level then return nil end
  local p = self:Plan(level)
  if p and p.train then return p.cost end
  local w = seen()
  local cur = DR.Nav and DR.Nav.MyLevel and DR.Nav.MyLevel()
  if w and w.level == level and level == cur and num(w.cost) then return w.cost end
  return nil
end

-- #779: copper of the wanted spells (before the gold) taught above level `from` up to `to`; nil when no source says.
function Train:Owed(from, to)
  local p = self:Plan(num(to), true)
  if not (p and p.want) then return nil end
  local c = 0
  from = num(from) or 0
  for _, e in ipairs(p.want) do if (e.level or 0) > from then c = c + (e.cost or 0) end end
  return c
end

local function money(c)
  local B = DR.Budget
  if B and B.Money then return B.Money(c) end
  return tostring(floor(num(c) or 0)) .. "c"
end
local function names(list)
  local out = {}
  for i, e in ipairs(list) do
    if i > K.SHOW then out[#out] = out[#out] .. ", \226\128\166" break end
    out[#out + 1] = e.name and (e.name .. (e.rank and (" r" .. e.rank) or "")) or nil
  end
  return table.concat(out, ", ")
end
-- "Train Holy Strike r5, Seal of Righteousness r5 (1g 20s) - skip Exorcism r3": the plan's lists, nil without names.
function Train.SpellText(plan)
  if not (type(plan) == "table" and plan.named and plan.train) then return nil end
  local tr, sk = {}, {}
  for _, e in ipairs(plan.train) do if e.name then tr[#tr + 1] = e end end
  for _, e in ipairs(plan.skip) do if e.name then sk[#sk + 1] = e end end
  local out
  if #tr > 0 then
    out = format("Train %s", names(tr)) .. ((plan.cost or 0) > 0 and format(" (%s)", money(plan.cost)) or "")
  else
    out = "Nothing to train"
  end
  if #sk > 0 then out = out .. " \194\183 skip " .. names(sk) end
  return out
end

-- The TRAIN step's spells, live: the plan at the step's level (yours, or the level it waits for).
function Train:StepText(s)
  if not self:IsClassStep(s) then return nil end
  local lvl = DR.Nav.MyLevel()
  local L = max(lvl, Train.StepLevel(s) or lvl)
  return Train.SpellText(self:Plan(L, L > lvl))
end

-- The skip on record still holds at `level`: the record, else nil (another character, a wanted spell
-- that wasn't on offer at the skip).
function Train:SkipHolds(level, noWindow)
  local r = DingRushLog and DingRushLog.trainSkip
  if type(r) ~= "table" or r.key ~= DR.CharKey() then return nil end
  level = num(level) or DR.Nav.MyLevel()
  local p = self:Plan(level, noWindow)
  if not p then return level <= (num(r.level) or 0) and r or nil end
  if p.want and p.named then
    local had = type(r.want) == "table" and r.want or {}
    for _, e in ipairs(p.want) do if not had[sig(e)] then return nil end end
    return r
  end
  return (p.n or 0) <= (num(r.n) or 0) and r or nil
end

-- A free visit despite the skip: some time after it, with the trainer sec seconds off the plan's way (or yd
-- yards from you).
function Train.FreeVisit(r, sec, yd)
  if type(r) ~= "table" then return true end
  if time and num(r.t) and time() - r.t < K.FREE_AFTER then return false end
  return (sec ~= nil and sec <= K.FREE_SEC) or (yd ~= nil and yd <= K.NEAR_YD)
end

-- Nav:Go("skip") on a class TRAIN step: remember it with the wanted spells on offer from your level to the step's
-- (DingRushLog.trainSkip = {key, level, want = {[sig] = true}, n, t, npc}). While it holds (SkipHolds, FreeVisit)
-- no trainer stop is planned (Nodes.Train) and a route's TRAIN step passes (Guard); money spent at the window ends it.
function Train:RememberSkip(s)
  if not self:IsClassStep(s) or type(DingRushLog) ~= "table" then return nil end
  local lvl = DR.Nav.MyLevel()
  local L = max(lvl, Train.StepLevel(s) or lvl)
  local want, n = {}, 0
  for l = lvl, min(60, L) do
    local p = self:Plan(l, l > lvl)
    if p then
      for _, e in ipairs(p.want or {}) do want[sig(e)] = true end
      n = max(n, p.n or 0)
    end
  end
  local r = { key = DR.CharKey(), level = lvl, want = want, n = n, t = time and time() or 0, npc = s.npc }
  DingRushLog.trainSkip = r
  if DR.Gen then DR.Gen.Bump("skills") end -- (new #125, #182: the town memo reads the skip)
  return r
end

-- The first level above `level` (at most LOOK_LEVELS on) that brings wanted spells: the book or Naowh (Count), else
-- the window's next level, else the step's own level. nil when none is known.
function Train:NextLevel(level, s)
  local n0 = self:Count(level, true) or 0
  for L = level + 1, min(60, level + WK.LOOK_LEVELS) do
    local n = self:Count(L, true)
    if n == nil then break end
    if n > n0 then return L end
  end
  local w = seen()
  if w and w.level == level and num(w.next) and w.next > level then return w.next end
  local want = Train.StepLevel(s)
  if want and want > level and self:Count(level + 1) == nil then return want end
  return nil
end

-- XP from where you stand to the start of level L.
function Train.XPTo(L)
  local N = DR.Nav
  local lvl = N.MyLevel()
  if not L or L <= lvl then return 0 end
  local left = max(0, N.MyXPMax() - N.MyXP())
  for l = lvl + 1, L - 1 do left = left + (N.XPForLevel(l) or 0) end
  return left
end

local function xpText(x)
  if x >= 10000 then return DR.Nav.FmtK(x) end
  if x >= 1000 then return tostring(floor(x / 100 + 0.5) * 100) end
  return tostring(max(10, floor(x / 10 + 0.5) * 10))
end
function Train.WaitText(L, xp)
  return format("Train after level %d: about %s XP to go", L, xpText(xp or 0))
end
-- #663: the wait's text: the copper short ("needs 10c") or the XP to the level
function Train.WaitTextD(d)
  if d and d.gold then return "needs " .. money(d.need) end
  return Train.WaitText(d.level, d.xp)
end

-- #663: the copper the route's sales (steps with .sale) bring before step s, from the current step on.
function Train.SalesBefore(s)
  local N = DR.Nav
  local steps = N and N.steps
  if type(steps) ~= "table" then return 0 end
  local n = DingRushLog and DingRushLog.nav
  local sum = 0
  for i = max(1, tonumber(n and n.step) or 1), #steps do
    local t = steps[i]
    if t == s then break end
    sum = sum + (type(t) == "table" and tonumber(t.sale) or 0)
  end
  return sum
end

-- What to do with class TRAIN step s now (#111): nil (go); {kind = "wait", level, xp, soon}: nothing to train yet
-- but the next level (or the step's) brings spells, or something now and SOON_FRAC of the level or less to go;
-- {kind = "skip", level, next, skipped = the skip on record (new #59)}: nothing now or soon.
function Train:Decide(s)
  if not self:IsClassStep(s) then return nil end
  local N = DR.Nav
  local lvl = N.MyLevel()
  local now = self:Count(lvl)
  local want = Train.StepLevel(s)
  -- new #59: a trainer you skipped stays skipped until a level brings a wanted spell or you stand by it
  local L = max(lvl, want or lvl)
  local held = self:SkipHolds(L, L > lvl)
  if held and not Train.FreeVisit(held, nil, N.StepDistance(s)) then
    return { kind = "skip", level = lvl, next = self:NextLevel(lvl, s), skipped = held }
  end
  if now == nil then -- nothing to read: the planner's level
    if want and want > lvl then return { kind = "wait", level = want, xp = Train.XPTo(want) } end
    return nil
  end
  local nextL = self:NextLevel(lvl, s)
  if now > 0 then
    local plan = self:Plan(lvl)
    local have = num(call(GetMoney))
    local cheapest
    for _, e in ipairs(type(plan) == "table" and type(plan.train) == "table" and plan.train or {}) do
      local c = num(e.cost) or 0
      if not cheapest or c < cheapest then cheapest = c end
    end
    if have and cheapest and have + Train.SalesBefore(s) < cheapest then -- #663: the copper isn't there yet
      return { kind = "wait", gold = true, level = lvl, xp = 0, need = cheapest - have - Train.SalesBefore(s) }
    end
    if nextL == lvl + 1 then
      local left = Train.XPTo(nextL)
      if left <= WK.SOON_FRAC * N.MyXPMax() then return { kind = "wait", level = nextL, xp = left, soon = true } end
    end
    return nil
  end
  if nextL and (nextL == lvl + 1 or (want and nextL <= want)) then
    return { kind = "wait", level = nextL, xp = Train.XPTo(nextL) }
  end
  return { kind = "skip", level = lvl, next = nextL }
end

-- #153: the locals the later parts use (Train._)
Train._ = {}
Train._.GAIN, Train._.LEAVE, Train._.cache, Train._.num = GAIN, LEAVE, cache, num
Train._.call, Train._.nav, Train._.classInfo, Train._.book, Train._.milestone = call, nav, classInfo, book, milestone
Train._.names, Train._.clock, Train._.CACHE_SEC = names, clock, CACHE_SEC
