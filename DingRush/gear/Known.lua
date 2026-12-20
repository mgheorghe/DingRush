-- Known items (#1046): a piece the catalog has is scored from its catalog row, the website's own (gear/Catalog.lua). The live
-- reading gives a random suffix's or an enchant's extra and the unknown items; where it differs from the row, record ix says so.
local _, DR = ...
local M = DR.GearMath
local E = M.Effects
local K = { slices = {}, asked = {}, ADDON = "DingRush_Gear_Items_" }
DR.GearKnown = K
K.K = { NOTED_MAX = 500, STAT_OFF = 0.051, DAMAGE_OFF = 0.5 }

local find, match, gmatch, format, concat = string.find, string.match, string.gmatch, string.format, table.concat
local tonumber, tostring, type, pairs, ipairs, pcall, abs, floor = tonumber, tostring, type, pairs, ipairs, pcall, math.abs, math.floor
local KIND = { [""] = "aura", h = "heal", m = "mana" }
local TRIGGER = { u = "use", e = "equip", h = "hit" }
local LIST = { u = "use", e = "equip", h = "proc" }
local ARMOR = { "CLOTH", "LEATHER", "MAIL", "PLATE" } -- the client's armor subclasses 1-4
local SUFFIX = { lo = DR.Recorder and DR.Recorder.K.SUFFIX_LO or 0, hi = DR.Recorder and DR.Recorder.K.SUFFIX_HI or 0 }

-- ------------------------------------------------------------------ the catalog: DingRush_Gear_Items_*/Items.lua
local LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
local function names(words)
  local out, n = {}, 0
  for w in gmatch(words, "%S+") do
    n = n + 1
    out[n > 52 and "_" .. LETTERS:sub(n - 52, n - 52) or LETTERS:sub(n, n)] = w
  end
  return out
end

-- words: the slots, types and stats its letters stand for; chunks: { first id, lines } in id order (tools/gear_catalog_lua.py)
function K.Register(group, build, words, chunks)
  K.slices[group] = { build = build, slot = names(words.slot), type = names(words.type), stat = names(words.stat), chunks = chunks }
end

-- The slice, its addon loaded the first time it is asked for; nil: missing or off
function K.Slice(group)
  if not K.asked[group] then
    K.asked[group] = true
    local C = C_AddOns
    if not K.slices[group] and C and C.LoadAddOn then DR.Perf.Load(C.LoadAddOn, K.ADDON .. group) end
  end
  return K.slices[group]
end

-- The slice an item is in, by the client's class, subclass and slot: tools/gear_catalog_lua.py group
function K.Group(id)
  local f = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
  if not (f and id) then return nil end
  local ok, _, _, _, loc, _, class, sub = pcall(f, id)
  if not ok then return nil end
  if class == 2 then return "WEAPON" end
  if class ~= 4 then return nil end
  return loc ~= "INVTYPE_CLOAK" and ARMOR[sub] or "OTHER"
end

local function points(text, stat)
  local out
  for code, v in gmatch(text, "(_?%a)(%-?[%d%.]+)") do
    out = out or {}
    out[stat[code]] = tonumber(v)
  end
  return out
end

local function extra(text)
  local kind, aura, lo, hi, misc = match(text, "^(%a?)(%d*):(%-?[%d%.]*):?(%-?[%d%.]*):?(%-?%d*)$")
  if not kind then return { kind = "none" } end
  return { kind = KIND[kind], aura = tonumber(aura), min = tonumber(lo), max = tonumber(hi) or tonumber(lo), misc = tonumber(misc) }
end

local function spell(text, stat)
  local head, tail = match(text, "^([^!]*)!?(.*)$")
  local body, stats = match(head, "^([^|]*)|?(.*)$")
  local t, id, rest = match(body, "^(%a)(%d+)(.*)$")
  local rec = { trigger = TRIGGER[t], spell = tonumber(id), stats = points(stats, stat) }
  for c, v in gmatch(rest, "(%a)(%-?[%d%.]+)") do rec[c == "c" and "cooldown" or c == "d" and "duration" or "min"] = tonumber(v) end
  if #head < #text then
    rec.extra = {}
    for x in gmatch(tail .. ",", "([^,]*),") do rec.extra[#rec.extra + 1] = extra(x) end
  end
  return rec, LIST[t]
end

-- "id;slot;type;armor;block;speed;damage;dps;stats;spells" as the catalog row it was, without the fields no model reads
local field = {}
local function decode(line, s, weapon)
  local n = 0
  for f in gmatch(line .. ";", "([^;]*);") do n = n + 1; field[n] = f end
  for i = n + 1, 10 do field[i] = "" end
  local row = { id = tonumber(field[1]), slot = s.slot[field[2]], type = s.type[field[3]], kind = weapon and "weapon" or "armor",
    armor = tonumber(field[4]), block = tonumber(field[5]), speed = tonumber(field[6]), dps = tonumber(field[8]),
    stats = points(field[9], s.stat) }
  for lo, hi, school in gmatch(field[7], "([%d%.]+)%-([%d%.]+):?(%a*)") do
    row.dmg = row.dmg or {}
    row.dmg[#row.dmg + 1] = { min = tonumber(lo), max = tonumber(hi), school = school ~= "" and school or nil }
  end
  for text in gmatch(field[10], "[^/]+") do
    local rec, key = spell(text, s.stat)
    row[key] = row[key] or {}
    row[key][#row[key] + 1] = rec
  end
  return row
end

-- A new catalog row of an item id and the client build it was read from, or nil: an unknown item, or its addon is missing
function K.Row(id, group)
  id = tonumber(id)
  group = id and (group or K.Group(id))
  local s = group and K.Slice(group)
  if not s then return nil end
  local lo, hi, c = 1, #s.chunks, s.chunks
  while lo < hi do -- the last chunk that starts at or before id
    local mid = floor((lo + hi + 1) / 2)
    if c[mid][1] <= id then lo = mid else hi = mid - 1 end
  end
  local text = c[lo] and c[lo][2] or ""
  local at = find(text, "\n" .. id .. ";", 1, true)
  if not at then return nil end
  return decode(match(text, "[^\n]+", at + 1), s, group == "WEAPON"), s.build
end

-- ------------------------------------------------------------------ the live reading beside the row
local SEEN = { "str", "agi", "sta", "int", "spi", "ap", "ap_feral", "rap", "sp", "healing", "crit", "hit", "spell_crit", "spell_hit",
  "defense", "dodge", "parry", "block", "mp5", "block_value", "holy_sp", "fire_sp", "nature_sp", "frost_sp", "shadow_sp", "arcane_sp" }

-- crit and hit count for spells too, so only what a spell chance has beyond them is its own
local function settled(st)
  M.RapAboveAp(st)
  for _, s in pairs(M.ONE_STAT) do if st[s] then st[s] = M.SpellOnly(st, s) end end
  return st
end

local function add(st, more)
  for s, n in pairs(more or {}) do st[s] = (st[s] or 0) + n end
  return st
end

-- All a live-read piece gives: its own stats and its Equip lines'
local function liveStats(item) return settled(add(add({}, item.stats), E.EquipStats(item.effects))) end

-- All a row gives: its stats and the Equip auras they lack (as Effects.lua prices them)
local function rowStats(row)
  local st = add({}, row.stats)
  for _, rec in ipairs(row.equip or {}) do
    for s, n in pairs(rec.extra and E.AuraStats(rec) or {}) do if not st[s] then st[s] = n end end
  end
  return settled(st)
end

local function note(out, name, live, row, slack)
  live, row = tonumber(live) or 0, tonumber(row) or 0
  if abs(live - row) > (slack or K.K.STAT_OFF) then out[#out + 1] = format("%s:%s:%s", name, live, row) end
end

-- What the game's reading of a piece and its row differ in: { "parry:15:1", ... } (live, row), or nil.
-- plain: no suffix, so the stats are compared too (an enchant has a line of its own, which the live reading leaves out)
function K.Differs(item, row, plain)
  local out = {}
  note(out, "armor", item.armor, row.armor, K.K.DAMAGE_OFF)
  if row.shield then note(out, "block_base", item.block_value, row.block_value, K.K.DAMAGE_OFF) end
  local a, b = item.weapon or {}, row.weapon or {}
  for _, f in ipairs({ "min", "max", "speed" }) do note(out, "w" .. f, a[f], b[f], f == "speed" and 0.011 or K.K.DAMAGE_OFF) end
  if plain then
    local live, want = liveStats(item), rowStats(row)
    for _, s in ipairs(SEEN) do note(out, s, live[s], want[s]) end
  end
  return out[1] and out or nil
end

local function clientBuild()
  local ok, _, build = pcall(GetBuildInfo)
  return ok and tonumber(build) or 0
end

local mem = {} -- when DingRushLog is missing
local function noted()
  if type(DingRushLog) ~= "table" then return mem end
  if type(DingRushLog.ix) ~= "table" then DingRushLog.ix = {} end
  return DingRushLog.ix
end

-- Record ix: once per item and client build, at most NOTED_MAX items a character
function K.Note(id, roll, diff, build)
  local seen, now, n = noted(), clientBuild(), 0
  if seen[id] == now then return false end
  for k, b in pairs(seen) do if b ~= now then seen[k] = nil else n = n + 1 end end
  if n >= K.K.NOTED_MAX then return false end
  seen[id] = now
  if DR.Rec then DR:Rec("ix", id, roll, concat(diff, ";"), now, build) end
  return true
end

-- "suffix", "enchant", "both" or nil for a plain piece; "other": a bonus id that changes the item itself (its item level)
local function made(link)
  local s = match(tostring(link or ""), "item:([%-%d:]+)")
  local at, n, what = 0, 0, nil
  for x in gmatch((s or "") .. ":", "([^:]*):") do
    at = at + 1
    local v = tonumber(x) or 0
    if at >= 2 and at <= 6 and v ~= 0 then what = what or "enchant"
    elseif at == 7 and v ~= 0 then what = what and "both" or "suffix"
    elseif at == 13 then n = v
    elseif at > 13 and at <= 13 + n and v ~= 0 then
      if v < SUFFIX.lo or v > SUFFIX.hi then return "other" end
      what = what == "enchant" and "both" or what or "suffix"
    elseif at > 13 + n and at > 13 then break end
  end
  return what
end
K.Made = made

-- "Enchanted: Stamina +1 and Armor +8", the client's line of an enchant, as { sta = 1 }, 8
local function enchanted(lines)
  local rows, armor = {}, 0
  for _, l in ipairs(lines or {}) do
    local text = type(l) == "table" and (l.left or l.leftText) or l
    text = type(text) == "string" and match(text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), "^%s*Enchanted:%s*(.*)$") or ""
    for words, n in gmatch(text:gsub(" and ", ", "), "(%a[%a ]-)%s*%+(%d+)") do
      if words == "Armor" then armor = armor + tonumber(n) else rows[#rows + 1] = "+" .. n .. " " .. words end
    end
  end
  return E.LineStats(rows), armor
end

-- The stats a suffix or an enchant adds: what the tooltip says beyond the row (GetItemStats when there is no tooltip)
local function beyond(item, row, lines)
  local said, want, out = nil, rowStats(row), {}
  if lines and lines[1] then said = settled(add(E.LineStats(lines), E.EquipStats(E.Read(lines)))) else said = liveStats(item) end
  for s, n in pairs(said) do
    local more = n - (want[s] or 0)
    if more > K.K.STAT_OFF then out[s] = more end
  end
  return out
end

-- `item`, a piece as the game's tooltip and GetItemStats read it, with the catalog's numbers when the catalog has it.
-- stats: GetItemStats' table; nil: the client has not loaded the item, so nothing is compared
function K.Apply(item, link, stats, lines)
  local id = tonumber(match(tostring(link or ""), "item:(%d+)"))
  local row, build = K.Row(id)
  if not row then return item end
  M.FromCatalog(row)
  local how = made(link)
  if how == "other" then return item end
  local diff = stats and lines and lines[3] and K.Differs(item, row, not how or how == "enchant") or nil
  if diff then
    local roll = DR.RollOf and DR.RollOf(link) or 0
    K.Note(id, roll ~= 0 and roll or nil, diff, build)
    if clientBuild() > build then return item end -- a newer client may have changed the item: the game is right
  end
  local out = {}
  for k, v in pairs(item) do out[k] = v end
  out.effects, out.pvpEffects, out.proc = nil, nil, nil
  out.id, out.known, out.stats = id, true, (how == "suffix" or how == "both") and add(row.stats, beyond(item, row, lines)) or row.stats
  out.armor, out.block_value, out.shield, out.weapon = row.armor, row.block_value, row.shield, row.weapon
  if how == "enchant" or how == "both" then
    local st, armor = enchanted(lines)
    add(out.stats, st)
    out.armor = (out.armor or 0) + armor
  end
  out.hands, out.use, out.equip, out.procs = row.slot == "twohand" and "2h" or nil, row.use, row.equip, row.procs
  return out
end
