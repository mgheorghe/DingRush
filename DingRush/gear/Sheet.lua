-- Gear model sheet (#383): stats, weapons, talents and the classic conversions.
local _, DR = ...
local M = DR.GearMath
local G = M._
local floor, max, min = math.floor, math.max, math.min

local API_FIELDS = { "ap", "rap", "sp", "healing", "melee_crit", "spell_crit", "hit", "spell_hit",
  "dodge", "parry_base", "block_base", "defense", "health", "mana", "armor", "block_value", "mp5" }

M.SCHOOLS = { "physical", "holy", "fire", "nature", "frost", "shadow", "arcane" }

local function blank()
  local g = { ap = 0, ap_feral = 0, rap = 0, sp = 0, healing = 0, crit = 0, hit = 0, spell_crit = 0, spell_hit = 0,
    defense = 0, dodge = 0, parry = 0, block = 0, armor = 0, mp5 = 0, block_value = 0, weapon_skill = 0 }
  for _, s in ipairs(G.FIVE) do g[s] = 0 end
  for _, s in ipairs(M.SCHOOLS) do g[s .. "_sp"] = 0 end
  return g
end

-- Forever's crit and hit on gear are one stat for melee and spells (#965); tools/gear_rows.py ONE_STAT has the why.
M.ONE_STAT = { crit = "spell_crit", hit = "spell_hit" }

-- What a spell stat adds beside the plain one, which already gives it: an item that lists both counts once.
function M.SpellOnly(stats, spell)
  local v = tonumber(stats[spell]) or 0
  for both, sp in pairs(M.ONE_STAT) do
    if sp == spell then return max(0, v - (tonumber(stats[both]) or 0)) end
  end
  return v
end

local function add_item(g, it)
  local st = it.stats or {}
  local enchant = tostring(it.slot or ""):find("^enchant_") -- its spell names its own kind
  for k, v in pairs(st) do
    local n = tonumber(v) or 0
    if not enchant then
      n = (k == "spell_crit" or k == "spell_hit") and M.SpellOnly(st, k) or n
      local spell = M.ONE_STAT[k]
      if spell then g[spell] = g[spell] + n end
    end
    g[k] = (g[k] or 0) + n
  end
end

local function collect(char, sources, ctx, purpose)
  local g = blank()
  local weapons = { main = nil, off = nil, ranged = nil, twohand = false }
  local shield, procs, own, mineOf = nil, {}, {}, {}
  local items = char.items or {}
  if DR.GearSets then items = DR.GearSets.With(items, char.owned, G.kn(ctx).TARGET_PLAYER, char.noBonus) end
  for _, it in ipairs(items) do
    sources[it.src or "assumed"] = true
    add_item(g, it)
    g.armor = g.armor + (tonumber(it.armor) or 0)
    g.block_value = g.block_value + (tonumber(it.block_value) or 0)
    if it.shield or it.slot == "shield" then shield = it end
    local rows = M.Effects.Rows(it) -- #962: an item's effects by its id, in place of the tooltip's proc
    if rows then
      local mine = {}
      for _, row in ipairs(rows) do
        if M.Effects.Counts(row, char.class, purpose) then mine[#mine + 1] = row end
      end
      own[#own + 1] = { mine, it }
      mineOf[it] = mine
    end
    if it.proc and not rows then procs[#procs + 1] = { it.proc, it.weapon, it.src or "assumed" } end
    local w = it.weapon
    if w then
      local slot = it.slot or "mainhand"
      if slot == "offhand" or slot == "off" then weapons.off = w
      elseif slot == "ranged" or slot == "thrown" then weapons.ranged = w
      else
        weapons.main = w
        if it.hands == "2h" or slot == "twohand" then weapons.twohand = true end
      end
    end
  end
  if weapons.twohand then weapons.off = nil end
  for k, v in pairs(char.stats or {}) do g[k] = (g[k] or 0) + (tonumber(v) or 0) end
  for both, spell in pairs(M.ONE_STAT) do g[spell] = g[spell] + (tonumber((char.stats or {})[both]) or 0) end
  for _, row in ipairs(procs) do
    local proc = row[1]
    if proc.kind == "stat" or proc.stat then
      local uptime = min(1, (tonumber(proc.ppm) or 1) / 60 * (tonumber(proc.duration) or 15))
      local stat = G.stat(proc.stat)
      if stat then g[stat] = (g[stat] or 0) + (tonumber(proc.amount) or 0) * uptime end
      sources[proc.src or "assumed"] = true
    end
  end
  local E, mods = M.Effects, M.Effects.Mods()
  local opt = { purpose = purpose, class = char.class, level = tonumber(char.level), speed = weapons.main and tonumber(weapons.main.speed) or 2, -- procs (#775)
    often = own[1] and G.often(char, ctx, purpose) }
  own.often = opt.often
  local k, kept = G.kn(ctx), ctx and ctx.fx -- a catalog's ctx keeps the worn items' effects over its list (#1045)
  if k.UTILITY then kept = nil end -- (a PvP run counts them as it reads them)
  for _, it in ipairs(items) do -- Use and Equip effects (#693), and the set bonuses
    local got = kept and kept[it]
    if not got or got.speed ~= opt.speed or got.often ~= opt.often or got.purpose ~= purpose then
      got = E.Of(it, k, opt)
      if kept then got.speed, got.often, got.purpose = opt.speed, opt.often, purpose; kept[it] = got end
    end
    for _, eff in ipairs(got) do
      local st = it.stats or {}
      for both, spell in pairs(M.ONE_STAT) do -- a catalog row's crit already holds its spell's (#965)
        if eff.row and (tonumber(st[both]) or 0) ~= 0 then eff.stats[spell] = nil end
      end
      E.Apply(g, mods, eff)
    end
    mods.marks = mods.marks + E.Marks(it, got, mineOf[it], char.class, k.TARGET_PLAYER, purpose) -- #1086
  end
  return g, weapons, shield, procs, mods, own
end

local function points_at(level)
  return max(0, min(51, floor(level) - 10 + 1))
end

-- Talent rows (#378): what data/gear/talents.json changes.
local SCOPED = { crit = true, spell_crit = true, hit = true, spell_hit = true }
local OUTPUT = { damage = true, crit_bonus = true }

local function schools(e)
  local s = e.school
  if s == nil then return nil end
  if type(s) == "string" then return { s } end
  return s
end

local function only(names)
  if type(names) ~= "table" then return nil end
  local set = {}
  for _, n in ipairs(names) do set[n] = true end
  return set
end

local function when_ok(cond, w)
  if cond == nil or cond == "" then return true end
  local kind, vals = tostring(cond):match("^([^:]+):?(.*)$")
  local allowed = {}
  for v in (vals or ""):gmatch("[^,]+") do allowed[v] = true end
  if kind == "2h" then return w.twohand
  elseif kind == "1h" then return w.main and not w.twohand
  elseif kind == "shield" then return w.shield
  elseif kind == "dw" then return w.dw
  elseif kind == "pet" then return w.pet
  elseif kind == "no_pet" then return not w.pet
  elseif kind == "form" then return w.form ~= nil and allowed[w.form] == true
  elseif kind == "skill" then return w.skill ~= nil and allowed[w.skill] == true end
  return false
end

local function worn(weapons, shield, form, spec)
  local pet = false
  for _, a in ipairs((spec and spec.abilities) or {}) do
    if a.kind == "pet" and a.enabled ~= false then pet = true end
  end
  return { twohand = weapons.twohand == true, main = weapons.main ~= nil, skill = weapons.main and weapons.main.skill,
    shield = shield ~= nil, dw = weapons.off ~= nil, form = form, pet = pet }
end

local function talent_ranks(char, doc, ctx)
  local ranks, any = {}, false
  for name, n in pairs(char.talents or {}) do
    ranks[name] = tonumber(n) or 0
    if ranks[name] > 0 then any = true end
  end
  if not any then
    local builds = (ctx and ctx.builds) or doc.builds or {}
    local b = builds[char.spec]
    local order = b and b.order
    if order then
      for i = 1, min(points_at(char.level), #order) do
        local name = order[i]
        ranks[name] = (ranks[name] or 0) + 1
      end
    end
  end
  return ranks
end

local function talent_add(t, e, v)
  local kind = e.kind
  if kind == "stat_mult" then
    local stat = G.stat(e.stat)
    if OUTPUT[stat] then t.scoped[#t.scoped + 1] = { stat = stat, school = schools(e), heal = e.heal == true, value = v }
    else t.mult[stat] = (t.mult[stat] or 1) * (1 + v) end
  elseif kind == "rating" then
    local stat = G.stat(e.stat)
    if SCOPED[stat] and e.school then
      t.scoped[#t.scoped + 1] = { stat = stat, school = schools(e), heal = false, value = v, only = only(e.abilities) }
    else t.rating[stat] = (t.rating[stat] or 0) + v end
  elseif kind == "ability" then t.edits[#t.edits + 1] = { e.ability, e.field, e.mode, v }
  elseif kind == "convert" then t.convert[#t.convert + 1] = { e.from, e.to, v }
  elseif kind == "on_crit" then
    t.on_crit[#t.on_crit + 1] = { stat = e.stat, value = v, school = schools(e), stacks = tonumber(e.stacks) or 1,
      swings = tonumber(e.swings), seconds = tonumber(e.seconds) }
  elseif kind == "crit_refund" then t.refund[#t.refund + 1] = { value = v, school = schools(e), heal = e.heal == true }
  end
end

local function talent_state(char, doc, ctx, sources, w)
  local rows = (ctx and ctx.talents) or doc.talents or {}
  local ranks = talent_ranks(char, doc, ctx)
  local t = { mult = {}, rating = {}, scoped = {}, convert = {}, edits = {}, enabled = {}, on_crit = {}, refund = {},
    rows = rows, ranks = ranks }
  for _, row in ipairs(rows) do
    local n = tonumber(ranks[row.name]) or 0
    if n > 0 and row.gear == "model" then
      sources[row.src or "assumed"] = true
      for _, e in ipairs(row.effect or {}) do
        if when_ok(e.when, w) then
          if e.kind == "enables" then t.enabled[e.ability] = true
          else talent_add(t, e, (tonumber(e.per_rank) or 0) * n * (tonumber(e.uptime) or 1)) end
        end
      end
    end
  end
  return t
end

-- Buffs after a melee crit: up 1 - (1 - crit)^swings of the time.
local function talent_finish(sh, t, weapons)
  local crit = min(max((sh.melee_crit or 0) / 100, 0), 1)
  local main = weapons.main or {}
  local speed = (tonumber(main.speed) or 2) / (1 + (sh.haste or 0))
  for _, oc in ipairs(t.on_crit) do
    local swings = oc.swings or (oc.seconds or 0) / max(speed, 0.5)
    local up = 1 - (1 - crit) ^ max(swings, 1)
    if oc.stat == "haste" then sh.haste = (sh.haste or 0) + oc.value * up
    else
      sh.talent_scoped[#sh.talent_scoped + 1] = { stat = "damage", school = oc.school, heal = false,
        value = oc.value * oc.stacks * up }
    end
  end
end

local function applies(entry, class)
  local c = entry.classes
  if c == "all" then return true end
  if type(c) ~= "table" then return false end
  for _, name in ipairs(c) do if name == class then return true end end
  return false
end

local function racial(row, class)
  local m = { stat_mult = {}, health_mult = 1, dodge_pct = 0, skill = {}, pet_damage_mult = 1 }
  for _, e in ipairs((row and row.racials) or {}) do
    if e.gear and applies(e, class) then
      local k, v = e.kind, tonumber(e.value) or 0
      if k == "stat_pct" and e.stat then
        m.stat_mult[e.stat] = (m.stat_mult[e.stat] or 1) * (1 + v / 100)
      elseif k == "health_pct" then m.health_mult = m.health_mult * (1 + v / 100)
      elseif k == "dodge_pct" then m.dodge_pct = m.dodge_pct + v
      elseif k == "skill" and e.skill then m.skill[e.skill] = (m.skill[e.skill] or 0) + v
      elseif k == "pet_damage_pct" then m.pet_damage_mult = m.pet_damage_mult * (1 + v / 100)
      end
    end
  end
  return m
end

local function per(row, key, level)
  local anchor = row[key]
  if not anchor or anchor == 0 then return nil end
  local tab = row[key .. "_level"] -- the Classic per-level rates set to the level-60 figure (#564)
  if tab and #tab > 0 then
    return anchor * tab[min(max(floor(level), 1), #tab)] / tab[#tab], "classic"
  end
  local rule = G.agiScale or "level/60"
  if rule == "level/60" and floor(level) ~= 60 then
    return anchor * (max(floor(level), 1) / 60), "derived"
  end
  return anchor, "classic"
end
G.per = per

local function overlay(sh, live)
  if type(live) ~= "table" then return end
  if type(live.stats) == "table" then
    for k, v in pairs(live.stats) do
      if type(v) == "number" then sh.stats[k] = v end
    end
  end
  for _, k in ipairs(API_FIELDS) do
    if type(live[k]) == "number" then sh[k] = live[k] end
  end
end

-- the form worn at a level: a spec's `forms` list (Feral: bear from 10, cat from 20, #898 D4) or form from form_level
local function formOf(spec, level)
  if spec.forms then
    local name
    for _, f in ipairs(spec.forms) do if level >= f[1] then name = f[2] end end
    return name
  end
  if level >= (tonumber(spec.form_level) or 0) then return spec.form end
end

-- Bear Form x2.8, Dire Bear Form x4.6 from 40 (Classic spells 5487 and 9634, #898 D3)
local function armorMultOf(form, level)
  local m = form.armor_mult
  if type(m) ~= "table" then return tonumber(m) or 1 end
  local out = 1
  for _, step in ipairs(m) do if level >= step[1] then out = step[2] end end
  return out
end

-- a cat or bear swings its paws: level x 1.05 a second of the form's swing, level capped at 60 (#898 D2)
local function paws(form, level)
  local paw = form.paw
  if not paw then return nil end
  local lvl = min(level, tonumber(paw.max_level) or 60)
  return { main = { speed = paw.speed, dps = lvl * paw.dps_per_level, skill = "feral", src = "classic" },
    twohand = true }
end

local function sheet(char, ctx)
  local doc = M.Ensure(char.class)
  local _, spec = G.spec_row(doc, char.spec)
  spec = (ctx and ctx.spec) or spec
  if not spec then error("no spec " .. tostring(char.spec) .. " for " .. tostring(char.class)) end
  local raceName, race = G.race_row(doc, char.race)
  if not race then error("no race " .. tostring(char.race)) end
  char.race, char.spec = raceName, (G.spec_row(doc, char.spec))
  local row = doc.class or {}
  local formName = char.form or formOf(spec, tonumber(char.level) or 60)
  local form = (row.forms or {})[formName] or {}
  local apRow = form.ap or row.ap or {}
  local sources = {}
  local gear, weapons, shield, procs, emods, own = collect(char, sources, ctx, G.purpose(char, spec))
  sources[race.src or "assumed"] = true
  local tal = talent_state(char, doc, ctx, sources, worn(weapons, shield, formName, spec))
  local mult, rating = tal.mult, tal.rating
  local mods = racial(race, char.class)
  local level = floor(tonumber(char.level) or 1)
  local idx = min(max(level, 1), 60)
  local base = race.base or {}
  local stats = {}
  for _, s in ipairs(G.FIVE) do
    local col = base[s]
    local b = col and col[idx] or 0
    stats[s] = b + (gear[s] or 0) * (mods.stat_mult[s] or 1)
    if mult[s] then
      stats[s] = stats[s] * mult[s]
      sources.classic = true
    end
  end
  local conv = {}
  for _, c in ipairs(tal.convert) do
    local base = (c[1] == "level") and level or (stats[c[1]] or 0)
    conv[c[2]] = (conv[c[2]] or 0) + base * c[3]
  end
  local ap = (tonumber(apRow.level) or 0) * level + (tonumber(apRow.str) or 0) * stats.str
    + (tonumber(apRow.agi) or 0) * stats.agi + (tonumber(apRow.const) or 0) + (gear.ap or 0)
    + ((formName == "cat" or formName == "bear") and (gear.ap_feral or 0) or 0) + (rating.ap or 0) + (conv.ap or 0)
  if mult.ap then ap = ap * mult.ap end
  local rapRow = row.ranged_ap or apRow
  local rap = (tonumber(rapRow.level) or 0) * level + (tonumber(rapRow.str) or 0) * stats.str
    + (tonumber(rapRow.agi) or 0) * stats.agi + (tonumber(rapRow.const) or 0) + (gear.ap or 0) + (gear.rap or 0)
    + (rating.rap or 0) + (conv.rap or 0)
  if mult.rap then rap = rap * mult.rap end
  sources.classic = true
  local perCrit, critSrc = per(row, "agi_per_crit", level)
  local perDodge, dodgeSrc = per(row, "agi_per_dodge", level)
  if critSrc then sources[critSrc] = true end
  if dodgeSrc then sources[dodgeSrc] = true end
  local baseCrit = tonumber(row.base_crit) or 0 -- the class's base, melee crit and dodge alike
  local meleeCrit = baseCrit + (gear.crit or 0) + (rating.crit or 0) + (perCrit and stats.agi / perCrit or 0)
  local dodge = baseCrit + (perDodge and stats.agi / perDodge or 0) + (gear.dodge or 0) + (rating.dodge or 0) + (mods.dodge_pct or 0)
  local perSc, scSrc = per(row, "int_per_spell_crit", level)
  if scSrc then sources[scSrc] = true end
  local spellCrit = (tonumber(row.spell_crit_base) or 0) + (gear.spell_crit or 0) + (rating.spell_crit or 0) + (perSc and stats.int / perSc or 0)
  local pools = doc.pools or {}
  local hpCol, manaCol = pools.hp or {}, pools.mana or {}
  -- the first 20 stamina give 1 health each (https://warcraft.wiki.gg/wiki/Attributes_(pre-6.0), #563)
  local health = ((hpCol[idx] or 0) + min(stats.sta, 20) + max(stats.sta - 20, 0) * G.kn(ctx).HEALTH_PER_STA) * mods.health_mult
    + emods.health
  -- the first 20 intellect give 1 mana each (https://warcraft.wiki.gg/wiki/Base_mana, #441)
  local mana = (manaCol[idx] or 0) + min(stats.int, 20) + max(stats.int - 20, 0) * G.kn(ctx).MANA_PER_INT
  if mult.health then health = health * mult.health end
  if mult.mana then mana = mana * mult.mana end
  local armorMult = armorMultOf(form, level)
  -- `or {}` is always true in the reference, so a missing form still records classic.
  sources[form.src or "classic"] = true
  -- Bear Form's bonus is on item armor only, not Agility's (#898 D3)
  local armor = (gear.armor or 0) * armorMult + stats.agi * (tonumber(row.armor_per_agi) or 0) + (conv.armor or 0)
  if mult.armor then armor = armor * mult.armor end
  local defense = level * 5 + (gear.defense or 0) + (rating.defense or 0)
  local canParry = (tonumber(row.parry) or 0) > 0
  local canBlock = (tonumber(row.block) or 0) > 0 and shield ~= nil
  local spSchool = {} -- one school's spell damage, "Increases damage done by Shadow spells" (#898 B1)
  for _, sc in ipairs(M.SCHOOLS) do
    local n = tonumber(gear[sc .. "_sp"]) or 0
    if n ~= 0 then spSchool[sc] = n end
  end
  local sh = {
    level = level, stats = stats, ap = ap, rap = rap, sp = (gear.sp or 0) + (conv.sp or 0), sp_school = spSchool,
    healing = (gear.healing or 0) + (conv.healing or 0),
    melee_crit = meleeCrit, spell_crit = spellCrit, hit = (gear.hit or 0) + (rating.hit or 0),
    spell_hit = (gear.spell_hit or 0) + (rating.spell_hit or 0),
    dodge = dodge, parry_base = (tonumber(row.parry) or 0) + (gear.parry or 0) + (rating.parry or 0),
    block_base = (canBlock and ((tonumber(row.block) or 0) + (gear.block or 0) + (rating.block or 0)) or 0),
    can_parry = canParry, can_block = canBlock, defense = defense,
    health = health, mana = mana, mana_bare = (manaCol[idx] or 0) + 20, armor = armor, block_value = shield and max(0, (gear.block_value or 0) + stats.str / 20 - 1) * (mult.block_value or 1) or 0,
    mp5 = gear.mp5 or 0, spi = stats.spi, int = stats.int, spirit_regen = row.spirit_regen,
    threat_mult = (tonumber(form.threat_mult) or 1) * (mult.threat or 1) * (1 + emods.threat_pct / 100),
    own_rows = own, pet_mult = (mods.pet_damage_mult or 1) * (1 + emods.pet_pct / 100),
    skill = M.Effects.Skills(mods.skill, emods, weapons.twohand), weapons = paws(form, level) or weapons, shield = shield, procs = procs,
    edits = tal.edits, enabled = tal.enabled, form = formName,
    haste = ((rating.haste or 0) + emods.haste) / 100, ranged_haste = ((rating.ranged_haste or 0) + emods.ranged_haste) / 100,
    done_mult = 1 + emods.done_pct / 100, spell_done = 1 + emods.spell_done_pct / 100, -- #962
    talent_scoped = tal.scoped, talent_refund = tal.refund, heal_mult = (mult.healing or 1) * (1 + emods.heal_pct / 100),
    self_taken = (mult.taken or 1) * (1 + emods.self_taken_pct / 100), offhand_mult = mult.offhand or 1, armor_ignore = (rating.armor_ignore or 0) / 100,
    cast_regen = min(rating.cast_regen or 0, 1),
    stopped = M.Effects.Stopped(emods), stopped_boss = M.Effects.Stopped(emods, M.stun_immune(G.kn(ctx))), shield_ps = emods.shield_ps, struck = emods.struck, run_speed = emods.run_speed,
    mount_speed = emods.mount_speed, target_armor = emods.armor_down,
    goal_pct = emods.goal_pct, marks = emods.marks, -- #1086
  }
  overlay(sh, char.live)
  talent_finish(sh, tal, sh.weapons)
  if M.Ability then M.Ability.Apply(sh, char, ctx, G.purpose(char, spec), tal.rows, tal.ranks) end -- #961
  return sh, sources, gear
end

G.sheet = sheet
G.API_FIELDS = API_FIELDS
