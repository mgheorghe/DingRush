-- Item Use and Equip effects in the gear model (#693): the tooltip lines read as spell auras and priced as
-- tools/gear_effects.py does it for an item spell (#691): absorbs, speed, stuns and stats by cooldown and uptime.
local _, DR = ...
local M = DR.GearMath
local E = {}
M.Effects = E
local max, min = math.max, math.min

-- not a client aura: a druid's "+N Attack Power in Cat, Bear ... forms only" line (#898 D1)
local FERAL_AP = 1099
local AURA_STAT = { [FERAL_AP] = "ap_feral", [85] = "mp5", [99] = "ap", [124] = "rap", [13] = "sp", [135] = "healing", [34] = "health", [49] = "dodge",
  [47] = "parry", [51] = "block", [54] = "hit", [52] = "crit", [55] = "spell_hit", [57] = "spell_crit", [71] = "spell_crit", [290] = "crit", [158] = "block_value" }
-- #897: an Equip "your chance to ... by X%" line by its words (gear_effects_build.py: 1 = 1 %)
local CHANCE = { ["dodge an attack"] = 49, dodge = 49, ["parry an attack"] = 47, parry = 47,
  ["block attacks with a shield"] = 51, block = 51, hit = 54,
  ["get a critical strike"] = 52, ["hit with spells"] = 55, ["get a critical strike with spells"] = 57,
  ["get a critical strike with melee attacks"] = 52, ["get a critical strike with melee and ranged attacks"] = 52 }
-- a stat GetItemStats may give for the same Equip line: E.Settle keeps the tooltip's (#897, #898 G3)
local GIVEN = { dodge = true, parry = true, block = true, hit = true, crit = true, spell_hit = true, spell_crit = true,
  ap = true, ap_feral = true, rap = true, sp = true, healing = true, mp5 = true, defense = true, block_value = true }
-- a catalog row's stats already hold these Equip auras; a tooltip's line is the stat itself (#898 G3)
local EQUIP_FOLDED = { [FERAL_AP] = true, [85] = true, [99] = true, [124] = true, [13] = true, [135] = true }
-- aura 13 with one school's mask is that school's spell damage (#898 B1); no mask, every school's ("sp")
local SCHOOL_SP = { [1] = "physical_sp", [2] = "holy_sp", [4] = "fire_sp", [8] = "nature_sp", [16] = "frost_sp",
  [32] = "shadow_sp", [64] = "arcane_sp" }
local MASK = { physical = 1, holy = 2, fire = 4, nature = 8, frost = 16, shadow = 32, arcane = 64 }
for _, s in pairs(SCHOOL_SP) do GIVEN[s] = true end
local function auraStat(ex)
  local a = ex.kind == "aura" and ex.aura or nil
  if a == 13 and ex.misc then return SCHOOL_SP[tonumber(ex.misc)] or "sp" end
  return AURA_STAT[a]
end
local MODS = { health = true, shield_ps = true, run_speed = true, mount_speed = true, threat_pct = true,
  haste = true, ranged_haste = true, done_pct = true, spell_done_pct = true, heal_pct = true, self_taken_pct = true, pet_pct = true, -- #962
  slow = true, armor_down = true, -- on the target (#898)
  goal_pct = true } -- a researched share of the goal (#1086)
-- a priced stat as GetItemStats names it, for the stat-table scores (#775)
local KEY = DR.Names.KEY
-- one school's spell damage has no GetItemStats name: ours (#898 B1)
local SCHOOL_KEY = {}
for _, s in pairs(SCHOOL_SP) do SCHOOL_KEY[KEY[s]] = s:gsub("_sp$", "") end
-- A random suffix's tooltip line ("+14 Attack Power") by its words (#684, #688, #898 W5)
local LINE_STAT = { Strength = "str", Agility = "agi", Stamina = "sta", Intellect = "int", Spirit = "spi",
  ["Attack Power"] = "ap", ["Healing Spells"] = "healing", ["Spell Power"] = "sp", ["Spell Damage"] = "sp",
  ["Damage and Healing Spells"] = "sp", Defense = "defense", ["Holy Resistance"] = "holy_res",
  ["Fire Resistance"] = "fire_res", ["Nature Resistance"] = "nature_res", ["Frost Resistance"] = "frost_res",
  ["Shadow Resistance"] = "shadow_res", ["Arcane Resistance"] = "arcane_res",
  ["Holy Spell Damage"] = "holy_sp", ["Fire Spell Damage"] = "fire_sp", ["Nature Spell Damage"] = "nature_sp", -- #898 B1
  ["Frost Spell Damage"] = "frost_sp", ["Shadow Spell Damage"] = "shadow_sp", ["Arcane Spell Damage"] = "arcane_sp",
  ["Ranged Attack Power"] = "rap", ["mana every 5 sec"] = "mp5", ["health every 5 sec"] = "hp5", -- #898 W5
  ["Resist Shadow"] = "shadow_res",
}
local ALL_RES = { "fire_res", "nature_res", "frost_res", "shadow_res", "arcane_res" }
local REST = 0.99 -- 1.4 - 0.4 is a hair under 1
local PURPOSE = { tank = "tank", healer = "heal", dps = "leveling" }
-- #949: a PvP run also counts what is no stat (DR.GearPvPData, as tools/gear_pvp_effects.py); of BEST kinds only the best
local BEST = { cc_break = true, speed = true }

local function bare(text) return (text:lower():gsub("%s*%([^()]*cooldown%)", ""):gsub("[%s.]+$", "")) end

local pvpByText
local function pvpSpell(body)
  if not pvpByText then
    pvpByText = {}
    for spell, row in pairs(DR.GearPvPData and DR.GearPvPData.effects or {}) do pvpByText[bare(row.text)] = spell end
  end
  return pvpByText[bare(body)]
end

-- Adds a worn record's worth to the run's k.UTILITY by kind; only CastPvP's k has that table.
local function addUtility(rec, k)
  local row = DR.GearPvPData and DR.GearPvPData.effects[rec.spell or rec.pvp]
  if not (row or rec.worth) then return end
  local t, w, kind = k.UTILITY, (rec.worth or row.worth)[k.PVP_TYPE], row and row.kind or "cooldown"
  t[kind] = BEST[kind] and max(t[kind] or 0, w) or (t[kind] or 0) + w
end

-- A set bonus's PvP worth {bg, duel, world} as a worn record; its text gives the kind (a speed bonus and fast boots: the best).
function E.Bonus(text, worth) return { trigger = "equip", pvp = pvpSpell(text or ""), worth = worth } end

-- The share of the goal the worn effects add.
function E.Utility(k)
  local sum = 0
  for _, w in pairs(k.UTILITY or {}) do sum = sum + w end
  return sum
end

-- The chance a use is off cooldown when a fight starts: the seconds between fights over its cooldown.
local function ready(cd, pk) return min(1, (DR.GearPvPData and DR.GearPvPData.gap_s[pk.PVP_TYPE] or 0) / cd) end

-- Seconds a use: its cooldown, in PvP once in `window` seconds when it is ready.
local function useEvery(cd, window, pk)
  if pk and pk.boss then return 1 / M.BossUp(cd, 0, pk) end -- #1164: at each boss pull
  return pk and pk[window] / ready(cd, pk) or cd
end

local function avg(lo, hi)
  lo = tonumber(lo) or 0
  return (lo + (tonumber(hi) or lo)) / 2
end

local function aura(id, lo, hi) return { kind = "aura", aura = id, min = tonumber(lo), max = tonumber(hi or lo) } end

-- "(3 Min Cooldown)", "(30 Sec Cooldown)", "(1 Hour Cooldown)", "1 min cooldown" in seconds.
local function cooldown(low)
  local n, unit = low:match("(%d+%.?%d*)%s*(%a+)%s+cooldown")
  n = tonumber(n)
  if not n then return nil end
  if unit:find("^hour") then return n * 3600 elseif unit:find("^min") then return n * 60 end
  return n
end

local function duration(low)
  local n, unit = low:match("lasts%s+(%d+%.?%d*)%s*(%a+)")
  if not n then n, unit = low:match("for%s+(%d+%.?%d*)%s*(%a+)") end
  n = tonumber(n)
  if not n or not unit then return nil end
  if unit:find("^min") then return n * 60 elseif unit:find("^sec") then return n end
  return nil
end

-- One "Use:" or "Equip:" line as a spell record of the catalog's shape (gear_forever.py), or nil.
-- pvp: also a line only a PvP goal prices; without it, it stays unread, so a PvE advice never judges (or sells) an Insignia.
function E.ReadLine(text, pvp)
  local trig, body = tostring(text or ""):match("^%s*(%a+):%s*(.*)$")
  local on, chance
  if not trig then -- "Chance on hit: ..." (#775)
    body = tostring(text or ""):match("^%s*[Cc]hance on hit:%s*(.*)$")
    trig, on = body and "equip", body and "hit"
  end
  trig = trig and trig:lower()
  if trig ~= "use" and trig ~= "equip" then return nil end
  local low = body:lower()
  -- #898: a line that counts in some areas or at some hours is priced by item id; its plain half is read here
  local base = low:gsub("%s*this effect is .*$", "")
  local whole = base:match("^(.-)%.%s") or base
  local part = trig == "equip" and (whole:find("%f[%a]areas?%f[%A]") or whole:find("grassland", 1, true)
    or whole:find("stronghold", 1, true) or low:find("^reduces the target"))
  local extra = {}
  if trig == "equip" then -- procs (#775): when struck, on hit, on block
    chance = tonumber(low:match("(%d+%.?%d*)%%%s+chance"))
    if low:find("when struck", 1, true) then on = "struck"
    elseif low:find("chance on %a*%s*hit") then on = "hit"
    elseif low:find("every time you block", 1, true) then on = "block" end
  end
  local all = low:match("all%s+stats%s+by%s+(%d+)")
  if all then
    local n = tonumber(all)
    extra[#extra + 1] = { kind = "stats", stats = { str = n, agi = n, sta = n, int = n, spi = n } }
  else
    for _, s in ipairs(M._.FIVE) do
      local n = low:match(DR.Names.WORD[s]:lower() .. "%s+by%s+(%d+)")
      if n then extra[#extra + 1] = { kind = "stats", stats = { [s] = tonumber(n) } } end
    end
  end
  if on == "block" then
    local dlo, dhi = low:match("(%d+)%s+to%s+(%d+)%s+%a*%s*damage")
    if dlo then extra[#extra + 1] = { kind = "damage", min = tonumber(dlo), max = tonumber(dhi) } end
  end
  local said = low:gsub("%s+physical%s+damage", " damage") -- the client's "Absorbs 442 to 538 physical damage" (#960)
  local lo, hi = said:match("absorb%a*%s+(%d+)%s+to%s+(%d+)%s+damage")
  if not lo then lo = said:match("absorb%a*%s+(%d+)%s+damage") end
  if not lo then lo, hi = low:match("^shields?%s+.-from%s+(%d+)%s+to%s+(%d+)%s+%a*%s*damage") end -- Jang'thraze (#893)
  if lo then extra[#extra + 1] = aura(69, lo, hi) end
  lo, hi = low:match("heals?%s+%a*%s*%a*%s*(%d+)%s+to%s+(%d+)")
  if not lo then lo, hi = low:match("restores%s+(%d+)%s+to%s+(%d+)%s+health") end
  if lo and (trig == "use" or on == "hit" or on == "struck") then
    extra[#extra + 1] = { kind = "heal", min = tonumber(lo), max = tonumber(hi) }
  end
  lo, hi = low:match("restores%s+(%d+)%s+to%s+(%d+)%s+mana")
  if lo and trig == "use" then extra[#extra + 1] = { kind = "mana", min = tonumber(lo), max = tonumber(hi) } end
  local pct = low:match("mount%a*%s+%a*%s*speed%s+by%s+(%d+)%%") -- "mounted speed", "mount speed" (#775)
  if pct then extra[#extra + 1] = aura(130, pct)
  else
    pct = low:match("run%s+speed%s+by%s+(%d+)%%") or low:match("movement%s+speed%s+by%s+(%d+)%%")
    if pct and not (low:find("slow", 1, true) or low:find("reduc", 1, true)) then -- not a slow on the enemies (#962)
      extra[#extra + 1] = aura(33, pct)
    end
  end
  if (low:find("^stuns?%s") or low:find("stuns?%s+%a*%s*target")) and not low:find("resist", 1, true) then
    extra[#extra + 1] = aura(12, 1)
  end
  local ap = low:match("attack%s+power%s+by%s+(%d+)") or low:match("^%+(%d+)%s+attack%s+power")
  local feral = low:find("forms only", 1, true) and FERAL_AP or 99 -- counts in cat and bear form only
  local versus = low:find("attack%s+power%s+against%s") -- against one creature type: priced by item id (#898)
  if ap and not versus and not low:find("ranged attack power", 1, true) then extra[#extra + 1] = aura(feral, ap) end
  local rap = low:match("ranged%s+attack%s+power%s+by%s+(%d+)") or low:match("^%+(%d+)%s+ranged%s+attack%s+power")
  if rap and not versus then extra[#extra + 1] = aura(124, rap) end
  local sp = low:match("damage%s+and%s+healing%s+done%s+by%s+magical%s+spells%s+and%s+effects%s+by%s+up%s+to%s+(%d+)")
  if sp then extra[#extra + 1] = aura(13, sp); extra[#extra + 1] = aura(135, sp) end -- Classic: both (#898)
  -- the client's other wordings of the two (#898)
  local up, down = low:match("^increases healing done by up to (%d+) and damage done by up to (%d+) for all magical")
  if not up then down, up = low:match("^increases your spell damage by up to (%d+) and your healing by up to (%d+)") end
  if not up then up = low:match("^increases damage and healing done by up to (%d+) for all magical")
    or low:match("^increases spell damage and healing by up to (%d+)"); down = up end
  if up then extra[#extra + 1] = aura(13, down); extra[#extra + 1] = aura(135, up) end
  local dmg = low:match("^increases%s+damage%s+done%s+by%s+magical%s+spells%s+and%s+effects%s+by%s+up%s+to%s+(%d+)")
  if dmg then extra[#extra + 1] = aura(13, dmg) end -- the client's spell damage only (Forever stat 42)
  local school, sd = low:match("^increases%s+damage%s+done%s+by%s+(%a+)%s+spells%s+and%s+effects%s+by%s+up%s+to%s+(%d+)")
  if school and MASK[school] then -- one school's spell damage (#898 B1)
    extra[#extra + 1] = { kind = "aura", aura = 13, misc = MASK[school], min = tonumber(sd), max = tonumber(sd) }
  end
  local heal = low:match("^increases%s+healing%s+done%s+by%s+spells%s+and%s+effects%s+by%s+up%s+to%s+(%d+)")
  if heal then extra[#extra + 1] = aura(135, heal) end
  local def = low:match("^increased%s+defense%s+%+(%d+)")
  if def then extra[#extra + 1] = { kind = "aura", aura = 30, misc = 95, min = tonumber(def), max = tonumber(def) } end
  local mp5 = not low:find("to your ", 1, true) and low:match("(%d+)%s+mana%s+per%s+5%s+sec") -- "to your Imp" is not yours
  if mp5 then extra[#extra + 1] = aura(85, mp5) end
  local hp = low:match("maximum%s+health%s+by%s+(%d+)")
  if hp then extra[#extra + 1] = aura(34, hp) end
  local armor = low:match("increases%s+armor%s+by%s+(%d+)") or low:match("increases%s+your%s+armor%s+by%s+(%d+)")
  if armor then extra[#extra + 1] = { kind = "aura", aura = 22, misc = 1, min = tonumber(armor), max = tonumber(armor) } end
  local what, n = low:match("your%s+chance%s+to%s+(.-)%s+by%s+(%-?%d+%.?%d*)%%")
  if what and CHANCE[what] and not on then
    local ex = aura(CHANCE[what], low:find("^decreases your") and -tonumber(n) or n)
    ex.melee = what:find("melee", 1, true) and true or nil -- no spell crit beside it
    extra[#extra + 1] = ex
  end
  local bv, share = low:match("block%s+value%s+of%s+your%s+shield%s+by%s+(%d+)(%%?)") -- "by 30%" is Ability.lua's
  if bv and share == "" then extra[#extra + 1] = aura(158, bv) end
  for i = part and #extra or 0, 1, -1 do -- a speed keeps its line: the item's row gives its share
    if extra[i].kind == "stats" or auraStat(extra[i]) then table.remove(extra, i) end
  end
  local spell = pvpSpell(body)
  if #extra == 0 and not (pvp and spell) then return nil end
  local dur = duration(low)
  if not dur and trig == "equip" then dur = -1 end
  return { trigger = trig, extra = extra, cooldown = cooldown(low), duration = dur, text = text, on = on, chance = chance,
    tooltip = true, pvp = spell }
end

-- The item's effect spells from its tooltip rows ({left=...} or strings). pvp: as E.ReadLine, for a PvP score.
function E.Read(lines, pvp)
  local out
  for _, row in ipairs(lines or {}) do
    local text = type(row) == "table" and (row.left or row.leftText) or row
    local rec = type(text) == "string" and E.ReadLine(text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), pvp)
    if rec then out = out or {}; out[#out + 1] = rec end
  end
  return out
end

-- The item's `effects` as PvE reads them, and `pvpEffects` when it has a line only a PvP goal prices.
function E.Attach(item, lines)
  local all, only = E.Read(lines, true), false
  item.effects = nil
  for _, rec in ipairs(all or {}) do
    if #rec.extra == 0 then only = true
    else item.effects = item.effects or {}; item.effects[#item.effects + 1] = rec end
  end
  item.pvpEffects = only and all or nil
end

-- The item as a PvP score reads it
function E.ForPvp(item)
  if not (item and item.pvpEffects) then return item end
  local out = {}
  for key, v in pairs(item) do out[key] = v end
  out.effects = item.pvpEffects
  return out
end

local function situational(when, k)
  if when ~= "use" then return 1 end
  return max(0, min(1, tonumber(k.USE_SITUATIONAL) or 0.7))
end

-- gear_effects._uptime for a use or equip spell; nil when the cooldown is missing. pk: the PvP constants of a PvP run.
local function uptime(when, cd, dur, pk)
  if when == "equip" or (dur and dur < 0) then return 1 end
  if dur == nil then return nil end
  if cd <= 0 then return nil end
  if pk and pk.boss then return select(2, M.BossUp(cd, dur, pk)) end
  if pk then return ready(cd, pk) * min(1, dur / pk.PVP_BURST_S) end
  return dur ~= 0 and min(1, dur / cd) or 0
end

-- Mob swings a second at the character, by purpose: Cast's defense mob (a tank holds PACK_SIZE), off the tank
-- in a group STRUCK_OFF_TANK of one mob's (#775).
function E.StruckPerS(purpose, k)
  local per = 1 / k.MOB_SWING_S
  if purpose == "tank" then return per * M.tank_mobs(k) end
  if purpose == "heal" or purpose == "group" then return per * k.STRUCK_OFF_TANK end
  return per
end

-- A proc's rate a second (gear_effects.per_second): a "Chance on hit:" line is the default weapon proc.
local function rate(rec, k, opt)
  local chance = tonumber(rec.chance)
  if rec.on == "struck" then return chance and chance / 100 * E.StruckPerS(opt.purpose, k) or 0 end
  if rec.on == "block" then return E.StruckPerS(opt.purpose, k) * k.BLOCK_SHARE end
  if chance then return opt.speed and chance / 100 / opt.speed or 0 end
  return k.PROC_CHANCE_PER_SPEED
end

-- A proc's stats by its uptime, dur / (dur + the mean wait); its damage only for the stat table (opt.dps).
-- An absorb or self heal is health a second (#893): its amount at the proc rate, at most one per its duration.
local function priceProc(rec, k, out, opt)
  local r, dur = rate(rec, k, opt), tonumber(rec.duration) or 0
  local stats, stun = {}, false
  for _, ex in ipairs(rec.extra or {}) do
    local a = ex.kind == "aura" and ex.aura or nil
    if (ex.kind == "heal" or a == 69) and r > 0 then
      out[#out + 1] = { stats = { shield_ps = avg(ex.min, ex.max) * (dur > 0 and min(r, 1 / dur) or r) }, uptime = 1 }
    elseif ex.kind == "stats" then
      for s, n in pairs(ex.stats) do stats[s] = (stats[s] or 0) + n end
    elseif ex.kind == "damage" and opt.dps then
      out[#out + 1] = { stats = { dps = avg(ex.min, ex.max) * r }, uptime = 1 }
    elseif auraStat(ex) or (a == 22 and ex.misc == 1) then
      local s = auraStat(ex) or "armor"
      stats[s] = (stats[s] or 0) + avg(ex.min, ex.max)
    elseif a == 12 then stun = true end
  end
  if r <= 0 or dur <= 0 then return end
  local up = min(1, dur / (dur + 1 / r))
  if next(stats) then out[#out + 1] = { stats = stats, uptime = up } end
  if stun then out[#out + 1] = { stun = up } end
end

-- A catalog record's aura that is melee and spells: hit, and 290. Aura 52 says "with melee attacks" in the client (#1045).
local BOTH = { [54] = true, [290] = true }
-- Whether a catalog record names the stat itself (a hit spell with both auras counts each once).
local function lists(rec, stat)
  for _, ex in ipairs(rec.extra or {}) do if auraStat(ex) == stat then return true end end
  return false
end

-- The payloads of one spell record (gear_effects._item_auras) as resolved effects: {stats, uptime} or {stun}.
-- have: the stats of a catalog row: an equip aura whose stat the row holds is that stat (#898 X2).
local function price(rec, k, out, opt, pk, have)
  if rec.on then return priceProc(rec, k, out, opt or {}) end
  local when = rec.trigger == "use" and "use" or "equip"
  local equip = when == "equip"
  local cd, dur = tonumber(rec.cooldown) or 0, rec.duration
  if dur == nil then dur = 0 end
  local sit = situational(when, k)
  local stunned = false
  for _, ex in ipairs(rec.extra or {}) do
    local a = ex.kind == "aura" and ex.aura or nil
    local amt = avg(ex.min, ex.max)
    if ex.kind == "heal" or a == 69 or a == 8 then
      local ticks = (a == 8 and dur > 0) and max(1, dur / 3) or 1
      local per = (when == "use" and cd > 0) and 1 / useEvery(cd, "PVP_BURST_S", pk) or 0 -- an equip absorb has no rate: not valued
      if per > 0 then out[#out + 1] = { stats = { shield_ps = amt * ticks * per * sit }, uptime = 1 } end
    elseif ex.kind == "mana" then
      if when == "use" and cd > 0 then out[#out + 1] = { stats = { mp5 = amt / useEvery(cd, "PVP_FIGHT_S", pk) * 5 * sit }, uptime = 1 } end
    elseif a == 33 and amt < 0 then -- a slow on the enemies, or the price of a stealth: not the wearer's speed (#960)
    elseif a == 33 or a == 130 then
      local up = uptime(when, cd, dur, pk)
      if up then out[#out + 1] = { stats = { [a == 33 and "run_speed" or "mount_speed"] = amt / 100 * up * sit }, uptime = 1 } end
    elseif a == 12 then
      local up = uptime(when, cd, dur, pk)
      if not stunned and up then out[#out + 1] = { stun = up * sit } end
      stunned = true
    elseif (auraStat(ex) or (a == 30 and ex.misc == 95)) and not (equip and EQUIP_FOLDED[a] and not rec.tooltip) then
      local up = uptime(when, cd, dur, pk)
      local s = auraStat(ex) or "defense"
      local folded = equip and (rec.stats and rec.stats[s] or not rec.tooltip and have and have[s]) -- a tooltip line's stat was settled (E.Settle)
      if up and not folded then
        local eff = { stats = { [s] = amt }, uptime = up * sit, row = equip and not rec.tooltip }
        local spell = equip and not ex.melee and M.ONE_STAT[s] -- the plain Equip line is melee and spells (#965)
        if spell and (rec.tooltip or BOTH[a] and not (have and have[spell] or lists(rec, spell))) then eff.stats[spell] = amt end
        out[#out + 1] = eff
      end
    elseif ex.kind == "stats" and not equip then
      local up = uptime(when, cd, dur, pk)
      if up then out[#out + 1] = { stats = ex.stats, uptime = up * sit } end
    elseif a == 22 and ex.misc == 1 and not equip then
      local up = uptime(when, cd, dur, pk)
      if up then out[#out + 1] = { stats = { armor = amt }, uptime = up * sit } end
    end
  end
end

-- An equip spell whose whole effect the item's stats already carry (gear_effects.is_plain_equip).
local function plain(rec)
  return rec.trigger == "equip" and not rec.extra and rec.min == nil and rec.stats ~= nil
end
E.Plain = plain

-- A use a PvP run leaves out (#954): it burns its wearer, or needs a seat or a cast (`ignored` of data/gear/pvp_effects.json).
local function ignored(rec, pk)
  return pk and not pk.boss and DR.GearPvPData and DR.GearPvPData.ignored[rec.spell] or false
end

-- #962: the effects neither the tooltip's words nor its numbers can say (a spell proc, threat, a condition's share, a
-- channel), by item id: EffectData.lua, from tools/gear_client.py. They stand for all the item's effects but its plain stats.
E.rows = {}
function E.Rows(item)
  if item.rows then return item.rows end -- a set bonus (Sets.With)
  local id = item.id or (type(item.link) == "string" and item.link:match("item:(%d+)"))
  return E.rows[tonumber(id) or 0]
end

-- gear_effects.per_second. often: G.often's rates; land: the share of swings that land; swings: blows taken a second
function E.RowRate(row, item, weapon, k, often, land, swings)
  local on, c = row.on, (row.c or 0) / 100
  if on == "use" then return (row.cd or 0) > 0 and 1 / useEvery(row.cd, "PVP_BURST_S", k.TARGET_PLAYER and k) or 0 end
  if row.per then return 1 / row.per end
  local speed = weapon and tonumber(weapon.speed) or 0
  local r, swing = 0, row.g and ((item.weapon and (item.slot == "ranged" or item.slot == "thrown")) and often.shoot or often.swing) or 1
  if on == "heal" and not row.p then r = c * often.heal -- #962
  elseif (on == "cast" or on == "any") and not row.p then
    r = c * (often.cast + (row.h and often.heal or 0))
    if on == "any" and speed > 0 then r = r + c * land / speed * swing end
  elseif row.p then r = row.p / 60 * land
  elseif on == "struck" then r = (row.c and c or 1) * swings
  elseif row.c then r = speed > 0 and c * land / speed or 0
  elseif row.df then r = speed > 0 and k.PROC_CHANCE_PER_SPEED * land or 1.08 / 60 * land end
  if on == "hit" then r = r * swing end
  if row.icd and r > 0 then r = r / (1 + r * row.icd) end
  return r
end

-- The share of a row that counts: in PvP no target is undead or a dragon (wp), a dungeon or raid is no forest (wd); a
-- dungeon from DUNGEON_MIX_FROM fights the creature types measured on its bosses and trash (wm, gear_client.mixes).
local INDOORS = { tank = true, heal = true, group = true }
function E.Share(row, k, purpose, level)
  if k.TARGET_PLAYER then return row.wp or row.w or 1 end
  if not INDOORS[purpose or ""] then return row.w or 1 end
  if (k.USE_RAID or 0) < 0.5 and level and level >= (k.DUNGEON_MIX_FROM or level + 1) then return row.wm or row.wd or row.w or 1 end
  return row.wd or row.w or 1
end

-- The time a use row is up, in PvP of the burst window (gear_pvp_effects.retime).
function E.UseUp(row, k, dur, purpose)
  dur = dur or row.dur or 0
  local b = not row.pve and M.BossUse(k, purpose)
  if b then return select(2, M.BossUp(row.cd, dur, b)) end
  if not k.TARGET_PLAYER then return dur / row.cd end
  return uptime("use", row.cd, dur, k) * situational("use", k)
end

-- Seconds a row's buff is up when its charges (ch, of the events `by`) run out first (gear_client.lasts, #898).
function E.Lasts(row, k, often, speed, purpose)
  local dur, by = row.dur or 0, row.by
  if not row.ch then return dur end
  local swings = (speed or 0) > 0 and often.swing / speed or 0
  local r = by == "struck" and E.StruckPerS(purpose, k) or by == "heal" and often.heal or by == "hit" and swings
    or often.cast + (by == "any" and swings or 0)
  return r > 0 and min(dur, row.ch / r) or dur
end

-- Whether a researched row counts for the class and the purpose (tools/gear_scored.py applies).
local PVP = { pvp = "group", pvp_heal = "heal", pvp_fc = "tank" } -- gear_scored.PVP
function E.Counts(row, cls, purpose)
  if PVP[purpose or ""] then
    if row.pve then return false end
    purpose = PVP[purpose]
  end
  return (not row.cls or cls == nil or (" " .. row.cls .. " "):find(" " .. cls .. " ", 1, true) ~= nil)
    and (not row.who or purpose == nil or (" " .. row.who .. " "):find(" " .. purpose .. " ", 1, true) ~= nil)
end

-- The rows that are stats, absorbs or stuns; a row with damage is the rotation's (Cast.lua own_rows).
local function priceRows(rows, item, k, out, opt, pk)
  local often = opt.often or { cast = 0, heal = 0, swing = 1, shoot = 0 }
  for _, row in ipairs(rows) do
    local w, dur, sit = E.Counts(row, opt.class, opt.purpose) and E.Share(row, k, opt.purpose, opt.level) or 0,
      E.Lasts(row, k, often, (item.weapon or opt).speed, opt.purpose), situational(row.on, k)
    if row.f then w = w * often.shoot end
    local whom = row.stun and opt.purpose == "tank" and "leveling" or opt.purpose -- only the attacker is stunned, not the pack
    local r = E.RowRate(row, item, item.weapon or { speed = opt.speed }, k, often, 1, E.StruckPerS(whom, k))
    local up = row.on == "equip" and 1 or min(1, r * dur) * sit
    if pk and row.on == "use" and not (pk.boss and row.pve) then -- a mob-counted (pve) row keeps its cooldown
      up = row.cd and E.UseUp(row, k, dur, opt.purpose) * (pk.boss and sit or 1) or 0
      if row.mana or pk.boss then r = row.cd and 1 / useEvery(row.cd, "PVP_FIGHT_S", pk) or 0 end
    end
    if w == 0 then r = 0
    elseif row.abs then out[#out + 1] = { struck = row, uptime = w, item = item, often = often } -- M.absorbed, at the swings of the form worn
    elseif row.shield then out[#out + 1] = { stats = { shield_ps = row.shield * r * sit }, uptime = w }
    elseif row.mana then out[#out + 1] = { stats = { mp5 = row.mana * r * 5 * sit }, uptime = w }
    elseif row.stun then out[#out + 1] = { stun = up * w }
    elseif row.st and not (item.unmounted and row.st.mount_speed) then
      local st = {}
      for s, n in pairs(row.st) do st[s] = n end
      out[#out + 1] = { stats = st, uptime = up * w, row = row.on == "equip" } -- Sheet.lua drops what the stats hold (#965)
    end
  end
end

-- What an item with rows is worth to a PvP goal beyond its stats (#949): no row says it.
local function rowUtility(item, k)
  local any = false
  for _, key in ipairs({ "use", "equip" }) do
    for _, rec in ipairs(type(item[key]) == "table" and item[key] or {}) do any = true; addUtility(rec, k) end
  end
  for _, rec in ipairs(not any and item.effects or {}) do addUtility(rec, k) end
end

-- The tooltip's plain Equip stats of an item with rows, but the ones a row gives already.
local function plainStats(rec, rows)
  local extra = {}
  for _, ex in ipairs(rec.trigger == "equip" and not rec.on and rec.tooltip and rec.extra or {}) do
    local s = auraStat(ex) or (ex.aura == 30 and ex.misc == 95 and "defense") or nil
    local given = not (s and GIVEN[s])
    for _, row in ipairs(rows) do
      if s and row.on == "equip" and (row.w or 1) >= 1 and row.st and row.st[s] == avg(ex.min, ex.max) then given = true end
    end
    if not given then extra[#extra + 1] = ex end
  end
  return { trigger = "equip", tooltip = true, extra = extra, duration = -1 }
end

-- Health regeneration as health saved a second: the stat on the item, unless its row by id gives it ("of Regeneration", #1045).
local function regen(item, rows)
  for _, row in ipairs(rows or {}) do if row.on == "equip" and row.st and row.st.shield_ps then return 0 end end
  return max(0, tonumber((item.stats or {}).hp5) or 0) / 5
end

-- Every priced effect of one item: its catalog `use`/`equip` records, else the ones its tooltip gave (`effects`).
-- opt: {purpose, speed} for the procs (#775), {often} for the rows by id (#962). A PvP run's k has TARGET_PLAYER and
-- times the uses for its type.
function E.Of(item, k, opt)
  local out = {}
  local pk = k.TARGET_PLAYER and k or M.BossUse(k, (opt or {}).purpose)
  local rows = E.Rows(item)
  local hps = regen(item, rows)
  if hps > 0 then out[1] = { stats = { shield_ps = hps }, uptime = 1 } end
  local own = #out
  if rows then
    priceRows(rows, item, k, out, opt or {}, pk)
    if k.UTILITY then rowUtility(item, k) end
    for _, rec in ipairs(item.effects or {}) do price(plainStats(rec, rows), k, out, opt) end
    out.n = #out - own
    return out
  end
  local any = false
  for _, key in ipairs({ "use", "equip" }) do
    for _, rec in ipairs(type(item[key]) == "table" and item[key] or {}) do
      any = true
      if k.UTILITY then addUtility(rec, k) end
      if not plain(rec) and not ignored(rec, pk) then price(rec, k, out, nil, pk, item.stats) end
    end
  end
  if not any then
    for _, rec in ipairs(item.effects or {}) do
      if k.UTILITY then addUtility(rec, k) end
      price(rec, k, out, opt, pk)
    end
  end
  out.n = #out - own
  return out
end

-- Whether a PvP run prices one of the item's lines (DR.GearPvPData): the item counts no mark then.
local function pvpPriced(item)
  local fx = DR.GearPvPData and DR.GearPvPData.effects or {}
  for _, key in ipairs({ "use", "equip", "effects" }) do
    for _, rec in ipairs(type(item[key]) == "table" and item[key] or {}) do
      if rec.worth or fx[rec.spell or rec.pvp or 0] then return true end
    end
  end
  return false
end

-- #1086: no bonus is worth 0. The marks an item counts (K.EFFECT_MARK of the goal each): its effect lines no role has a
-- price for (E.marks, by id), and one when it is a set bonus or has rows and nothing of it counts for this class and purpose.
-- got: E.Of's; mine: the rows that count (Sheet.lua collect); pvp: a PvP run, whose bonuses are one item (Sets.PvpItem).
E.marks = {}
function E.Marks(item, got, mine, class, pvp, purpose)
  if item.marks or item.alone then
    local n = item.marks or 0
    for _, rows in ipairs(item.alone or {}) do -- a bonus of rows alone none of which counts here (#1185)
      local any = false
      for _, row in ipairs(rows) do any = any or E.Counts(row, class, purpose) end
      if not any then n = n + 1 end
    end
    return n
  end
  if item.bare or (pvp and pvpPriced(item)) then return 0 end -- bare: a comparison's stats alone
  local id = item.id or (type(item.link) == "string" and item.link:match("item:(%d+)"))
  local n = E.marks[tonumber(id) or 0] or 0
  local rows = E.Rows(item)
  if not (item.mark or (rows and rows[1])) or (got.n or 0) > 0 or (mine and mine[1]) or item.proc then return n end
  if M.Ability and M.Ability.Of(item, class) then return n end
  return n + 1
end

-- The stats the tooltip's plain Equip lines give ({ap = 44}), the ones GetItemStats may also give.
function E.EquipStats(recs)
  local sum = {}
  for _, rec in ipairs(recs or {}) do
    if rec.tooltip and rec.trigger == "equip" and not rec.on then
      for _, ex in ipairs(rec.extra or {}) do
        local s = ex.kind == "aura" and (auraStat(ex) or (ex.aura == 30 and ex.misc == 95 and "defense"))
        for _, key in ipairs({ s and GIVEN[s] and s or false, not ex.melee and M.ONE_STAT[s or ""] or nil }) do
          if key then sum[key] = (sum[key] or 0) + avg(ex.min, ex.max) end
        end
      end
    end
  end
  return sum
end

-- The stats a catalog row's Equip spell gives beside the row's own (#1046): what `price` adds when the stats lack them
function E.AuraStats(rec)
  local sum = {}
  for _, ex in ipairs(rec.extra or {}) do
    local a = ex.kind == "aura" and not EQUIP_FOLDED[ex.aura] and ex.aura or nil
    local s = a and (auraStat(ex) or (a == 30 and ex.misc == 95 and "defense"))
    if s then sum[s] = (sum[s] or 0) + avg(ex.min, ex.max) end
  end
  return sum
end

-- #898 G3: the tooltip is the truth. A DR.ItemStats stat (chances in percent, #1043) its Equip line also gives keeps
-- only what is left over (a suffix's share, 1 or more; less is rounding), and the line prices the rest.
function E.Settle(stats, recs)
  for s, t in pairs(E.EquipStats(recs)) do
    local n = stats and tonumber(stats[s])
    if n then
      local rest = n - t
      stats[s] = rest >= REST and rest or nil
    end
  end
end

-- A shield's block value: its "NN Block" line, else GetItemStats' value less the Equip lines (they price their own).
function E.BlockValue(given, line, recs)
  if line then return line end
  local n = tonumber(given)
  if not n then return nil end
  local rest = n - (E.EquipStats(recs).block_value or 0)
  return rest >= 1 and rest or nil
end

-- An effect on the sheet: stats into the gear totals, the rest into mods.
function E.Apply(g, mods, eff)
  if eff.stun then mods.stun = mods.stun + eff.stun end
  if eff.struck then mods.struck[#mods.struck + 1] = eff end
  local up = tonumber(eff.uptime) or 0
  for stat, amt in pairs(eff.stats or {}) do
    if MODS[stat] then mods[stat] = mods[stat] + amt * up
    elseif stat:find("^skill2?_") then mods.skill[stat] = (mods.skill[stat] or 0) + amt * up
    elseif g[stat] ~= nil then g[stat] = g[stat] + amt * up end
  end
end

-- The random suffix lines' stats (model keys) that `seen` (a set of model keys: the link's own stats) lacks:
-- Advise.Read and E.Fold read them alike (#898 W5)
function E.LineStats(lines, seen)
  local out = {}
  for _, row in ipairs(lines or {}) do
    local t = type(row) == "table" and (row.left or row.leftText) or row
    t = type(t) == "string" and t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") or ""
    local n, words = t:match("^%s*%+(%d+)%s+([%a ]-)%s*$")
    if not n then n, words = t:match("^%s*%+(%d+)%s+(%a+ every 5 sec)%.?%s*$") end -- of Concentration
    if not n then n = t:match("^%s*Critical Hit %+(%d+)%%%s*$"); words = n and "crit" end -- of Critical Strike
    for i = 1, words == "All Resistances" and #ALL_RES or 1 do
      local k = words == "All Resistances" and ALL_RES[i] or (words == "crit" and "crit") or LINE_STAT[words or ""]
      if k and not (seen and seen[k]) then out[k] = (out[k] or 0) + tonumber(n) end
    end
  end
  return out
end

-- #898 B1: a point of one school's spell damage in the stat-table score: spell power's weight times the share of
-- the class's damage spells (one per ability) in that school; a healer's none (heals take none)
local shares = {}
function E.SchoolWeight(key, spw, cls, role)
  local school = SCHOOL_KEY[key]
  if not school then return nil end
  if role == "healer" or not spw or spw == 0 then return 0 end
  cls = tostring(cls or ""):upper()
  local t = shares[cls]
  if not t then
    local ok, doc = pcall(M.Ensure, cls)
    if not (ok and type(doc) == "table" and type(doc.abilities) == "table") then return 0 end
    local n
    t, n = {}, 0
    for _, ranks in pairs(doc.abilities) do
      local s
      for _, ef in ipairs(type(ranks) == "table" and type(ranks[1]) == "table" and ranks[1].effects or {}) do
        if not s and tostring(ef.kind):find("damage", 1, true) and ef.school and ef.school ~= "physical" then s = ef.school end
      end
      if s then t[s], n = (t[s] or 0) + 1, n + 1 end
    end
    for s, c in pairs(t) do t[s] = c / n end
    shares[cls] = t
  end
  return spw * (t[school] or 0)
end

-- A stat table (GetItemStats keys) plus the tooltip lines' effects as average stats, for a role (#775: the bag
-- scan's and the tooltip's scores). Mount and run speed are no stats; a block proc's damage is weapon DPS; an
-- absorb a second is the Stamina that lives as long (#893: ABSORB_STA_S).
function E.Fold(stats, lines, role, k)
  local recs = E.Read(lines)
  local seen = {}
  for s, key in pairs(KEY) do if stats and stats[key] then seen[s] = true end end
  local sfx = E.LineStats(lines, seen) -- #898: a suffix's stats GetItemStats left out
  if not recs and not next(sfx) then return stats end
  local out = {}
  for key, v in pairs(stats or {}) do out[key] = v end
  for s, n in pairs(sfx) do if KEY[s] then out[KEY[s]] = (out[KEY[s]] or 0) + n end end
  if not recs then return out end
  local got = {}
  k = k or M.K
  for s, t in pairs(E.EquipStats(recs)) do -- #898 G3: the tooltip's line, plus what GetItemStats has beyond it
    local n = tonumber(out[KEY[s]])
    if n then out[KEY[s]] = (n - t >= REST) and (n - t) or nil end
  end
  for _, rec in ipairs(recs) do price(rec, k, got, { purpose = PURPOSE[role] or "leveling", dps = true }) end
  for _, eff in ipairs(got) do
    for stat, amt in pairs(eff.stats or {}) do
      local s, n = stat, amt * (tonumber(eff.uptime) or 0)
      if s == "shield_ps" then s, n = "sta", n * k.ABSORB_STA_S / k.HEALTH_PER_STA end
      if KEY[s] then out[KEY[s]] = (out[KEY[s]] or 0) + n end
    end
  end
  return out
end

-- A tooltip line read as an absorb or self heal (#893): never a damage proc.
function E.Absorbs(text)
  local rec = E.ReadLine(text)
  for _, ex in ipairs(rec and rec.extra or {}) do
    if ex.kind == "heal" or ex.aura == 69 then return true end
  end
  return false
end

-- An item with a mount speed effect (#775: ride-only, swapped on to ride).
function E.Rides(item)
  for _, key in ipairs({ "use", "equip", "effects" }) do
    for _, rec in ipairs(type(item) == "table" and type(item[key]) == "table" and item[key] or {}) do
      for _, ex in ipairs(rec.extra or {}) do if ex.aura == 130 then return true end end
    end
  end
  return false
end

-- The item without its mount speed: a combat comparison against a ride-only trinket (#775).
function E.Unmounted(item)
  if not E.Rides(item) then return item end
  local out = {}
  for key, v in pairs(item) do out[key] = v end
  out.unmounted = true -- its rows by id (#962)
  for _, key in ipairs({ "use", "equip", "effects" }) do
    if type(item[key]) == "table" then
      local recs = {}
      for _, rec in ipairs(item[key]) do
        local r, extra = {}, {}
        for f, v in pairs(rec) do r[f] = v end
        for _, ex in ipairs(rec.extra or {}) do if ex.aura ~= 130 then extra[#extra + 1] = ex end end
        r.extra = extra
        recs[#recs + 1] = r
      end
      out[key] = recs
    end
  end
  return out
end

function E.Mods()
  local out = { stun = 0, slow = 0, skill = {}, struck = {}, marks = 0 }
  for stat in pairs(MODS) do out[stat] = 0 end
  return out
end

-- The race's weapon skill and the items', a two-handed kind's only with a two-handed weapon (gear_scored.skills).
function E.Skills(racial, mods, twohand)
  local out = {}
  for kind, n in pairs(racial or {}) do out[kind] = n end
  for name, n in pairs(mods.skill) do
    local two, kind = name:match("^skill(2?)_(%w+)$")
    if kind == "feral" or (two == "2") == (twohand and true or false) then out[kind] = (out[kind] or 0) + n end
  end
  return out
end

-- The sheet's share of the mob's damage still landing after stuns and slows; immune: the share a stun misses (a boss).
function E.Stopped(mods, immune)
  return max(0.2, 1 - min(mods.stun * (1 - (immune or 0)), 0.8)) * max(0.2, 1 - min(mods.slow, 0.8))
end
