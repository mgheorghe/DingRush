-- Gear model data (#383): one class at a time, from its DingRush_Gear_<CLASS> addon.
local _, DR = ...
local M = DR.GearMath
M._ = M._ or {}
local G = M._

G.docs = G.docs or {}
G.FIVE = { "str", "agi", "sta", "int", "spi" }
G.WEIGHT = { "str", "agi", "sta", "int", "spi", "ap", "rap", "sp", "healing", "crit", "hit",
  "spell_crit", "spell_hit", "defense", "dodge", "parry", "block", "armor", "mp5", "block_value",
  "weapon_dps", "faster_swing" }
G.PURPOSES = { leveling = true, tank = true, group = true, heal = true }
G.KINDS = { white = true, strike = true, per_swing = true, weapon_proc = true, spell = true, ap = true,
  threat_only = true, on_block = true, heal = true, pet = true }
-- measured best, assumed worst. The index is the rank (tools/gearmath.py SOURCE_RANK).
G.RANK = { measured = 1, game = 2, ["game-offset"] = 3, official = 4, classic = 5, calculator = 6,
  derived = 7, assumed = 8 }
G.alias = {
  strength = "str", agility = "agi", stamina = "sta", intellect = "int", spirit = "spi",
  str = "str", agi = "agi", sta = "sta", int = "int", spi = "spi",
  armor = "armor", health = "health", mana = "mana", ap = "ap", ["attack power"] = "ap",
  rap = "rap", sp = "sp", ["spell power"] = "sp", healing = "healing",
  hit = "hit", crit = "crit", spell_crit = "spell_crit", spell_hit = "spell_hit",
  defense = "defense", dodge = "dodge", parry = "parry", block = "block",
}

function M.Register(class, doc)
  if type(class) == "string" and type(doc) == "table" then G.docs[class] = doc end
end

local function addon_api(name)
  local C = _G.C_AddOns
  local f = type(C) == "table" and C[name]
  if type(f) == "function" then return f end
  f = _G[name]
  return type(f) == "function" and f or nil
end

-- The class's own file only. A second call is the table already in memory.
function M.Ensure(class)
  class = tostring(class or ""):upper()
  local doc = G.docs[class]
  if doc then return doc end
  local load = addon_api("LoadAddOn")
  if load then pcall(load, "DingRush_Gear_" .. class) end
  doc = G.docs[class]
  if not doc and type(G.load) == "function" then
    pcall(G.load, class)
    doc = G.docs[class]
  end
  if not doc then error("no gear data for " .. class) end
  return doc
end

function G.stat(name)
  if name == nil then return nil end
  local hit = G.alias[tostring(name):lower()]
  if hit then return hit end
  return name
end

function G.kn(ctx)
  return (ctx and ctx.k) or M.K
end

function G.copy(v)
  if type(v) ~= "table" then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = G.copy(x) end
  return o
end

function G.copy_char(c)
  local items = {}
  for i, it in ipairs(c.items or {}) do items[i] = G.copy(it) end
  local stats, talents = {}, {}
  for k, v in pairs(c.stats or {}) do stats[k] = v end
  for k, v in pairs(c.talents or {}) do talents[k] = v end
  return {
    race = c.race, class = c.class, spec = c.spec, level = c.level, purpose = c.purpose,
    items = items, stats = stats, talents = talents, form = c.form, role = c.role,
    live = c.live and G.copy(c.live) or nil,
  }
end

function G.weakest(sources)
  local worst, at = "classic", G.RANK.classic
  for name in pairs(sources or {}) do
    local s = name
    local i = G.RANK[s] or G.RANK.assumed
    if not G.RANK[name] then s = "assumed" end
    if i >= at then worst, at = s, i end
  end
  return worst
end

function G.spec_row(doc, spec)
  local specs = doc.specs or {}
  if specs[spec] then return spec, specs[spec] end
  local want = tostring(spec or ""):lower()
  for _, name in ipairs(doc.spec_order or {}) do
    if name:lower() == want then return name, specs[name] end
  end
  return nil
end

function G.race_row(doc, race)
  local races = doc.races or {}
  if races[race] then return race, races[race] end
  local raw = tostring(race or ""):gsub(" ", ""):lower()
  for name, row in pairs(races) do
    if name:gsub(" ", ""):lower() == raw then return name, row end
  end
  if raw == "scourge" and races.Undead then return "Undead", races.Undead end
  return nil
end
