-- Gear model abilities and goals (#383): damage, threat, healing and the four purposes.
local _, DR = ...
local M = DR.GearMath
local G = M._
local max, min, sqrt = math.max, math.min, math.sqrt

-- Python treats 0, false and "" as missing. Lua does not.
local function on(v)
  return not (v == nil or v == false or v == 0 or v == "")
end

local function clamp_level(level)
  return max(1, min(63, math.floor(tonumber(level) or 1)))
end

local function mob_hp(level, k)
  return (G.mobs.hp[clamp_level(level)] or 0) * k.MOB_HP_SCALE
end

local function mob_dps(level, k)
  local mobs = G.mobs
  level = clamp_level(level)
  local swing = (mobs.swing[level] or 0) + (mobs.ap[level] or 0) / mobs.ap_per * mobs.swing_s
  return swing / mobs.swing_s * k.MOB_DPS_SCALE
end

local function mob_armor(level, k)
  local armor = G.mobs.armor
  local i = max(1, min(math.floor(tonumber(level) or 1), #armor))
  return (armor[i] or 0) * k.MOB_ARMOR_SCALE
end

local function armor_reduction(armor, attacker, k)
  if not armor or armor <= 0 then return 0 end
  local den = armor + k.ARMOR_CONST + k.ARMOR_PER_LEVEL * attacker
  if den <= 0 then return 0 end
  return min(armor / den, k.ARMOR_CAP or 0.75)
end

-- The player's swing, the same formulas as tools/combat.py and tools/geartable.py (#393). A mob's block
-- keeps about half the swing; that 0.5 is geartable's _BLOCK_KEPT.
local BLOCK_KEPT = 0.5

local function player_table(level, target, crit, hit, skill, behind)
  skill = skill or (5 * level)
  local defense = 5 * target
  local d = defense - skill
  local dmax = defense - min(skill, 5 * level)
  local missV = 5 + (d > 10 and 0.2 * d or 0.1 * d)
  local eff = (d > 10 and hit > 0) and (hit - 1) or hit
  local low = target < 10 and (target / 10) or 1
  missV = min(60, max(0, missV * low - eff))
  local dodge = max(0, (5 + 0.1 * d) * low)
  local parry = 0
  if not behind then parry = max(0, (5 + (dmax > 10 and 0.6 * dmax or 0.2 * dmax)) * low) end
  local block = behind and 0 or max(0, min(5, 5 + 0.1 * d) * low)
  local glance = max(0, min(40, 10 + 2 * dmax))
  local lo = min(0.91, max(0.01, 1.3 - 0.05 * d))
  local hi = min(0.99, max(0.2, 1.2 - 0.03 * d))
  local sk = skill - defense
  local c = crit + (sk > 0 and 0.04 * sk or -0.2 * dmax)
  return { miss = missV, dodge = dodge, parry = parry, glance = glance, block = block,
    crit = max(0, c), glance_dmg = (lo + hi) / 2 }
end

local function miss_extra(level, target, hit, skill, extra)
  if not extra or extra <= 0 then return player_table(level, target, 0, hit, skill, false).miss end
  local bare = player_table(level, target, 0, 0, skill, false).miss
  local gap = 5 * target - skill
  local eff = (gap > 10 and hit > 0) and (hit - 1) or hit
  return min(60, max(0, bare + extra - eff))
end

local function melee_row(level, target, crit, hit, skill, extra, behind, white)
  local t = player_table(level, target, crit, hit, skill, behind)
  local missV = miss_extra(level, target, hit, skill, extra)
  local glance = (white and not behind) and t.glance or 0
  return t, missV, glance
end

local function melee_factor(level, target, crit, hit, skill, extra, white, k)
  local t, missV, glance = melee_row(level, target, crit, hit, skill, extra or 0, false, white ~= false)
  local room = max(0, 100 - missV - t.dodge - t.parry - glance - t.block)
  local c = min(t.crit, room)
  local bonus = (k and k.CRIT_BONUS) or 1
  return (room - c + glance * t.glance_dmg + t.block * BLOCK_KEPT + c * (1 + bonus)) / 100
end

local function melee_land(level, target, hit, skill, extra)
  local t, missV = melee_row(level, target, 0, hit, skill, extra or 0, false, true)
  return max(0, 100 - missV - t.dodge - t.parry) / 100
end

local function ranged_factor(level, target, crit, hit, k)
  local t, missV = melee_row(level, target, crit, hit, 5 * level, 0, true, false)
  local room = max(0, 100 - missV - t.dodge)
  local c = min(t.crit, room)
  local bonus = (k and k.CRIT_BONUS) or 1
  return (room - c + c * (1 + bonus)) / 100
end

local function spell_land(level, target, hit)
  local GT = DR.GearTable
  if GT and GT.SpellHit then return GT.SpellHit(level, target, hit or 0) / 100 end
  local ld = target - level
  local h = ld < 3 and (96 - ld) or (94 - (ld - 2) * 11)
  h = max(22, h) + (hit or 0)
  if h < 1 then h = 1 elseif h > 99 then h = 99 end
  return h / 100
end

local function defense_of(ab)
  local sid = tonumber(ab and ab.spell)
  local map = G.attack
  if not (sid and map) then return nil end
  return map[sid]
end

local function weapon_skill(sh, weapon)
  local kind = (weapon and weapon.skill) or "sword"
  return sh.level * 5 + (sh.skill[kind] or 0) + (tonumber(weapon and weapon.skill_bonus) or 0)
end

local function expect(damage, landP, critPct, k, bonus)
  local crit = min(landP, max(0, critPct / 100))
  return damage * (max(0, landP - crit) + crit * (1 + k[bonus or "CRIT_BONUS"]))
end

local function uses(ab, purpose)
  local u = ab.uses
  if type(u) == "table" and u[purpose] ~= nil then return tonumber(u[purpose]) or 0 end
  if on(ab.cooldown) then return 60 / tonumber(ab.cooldown) end
  if on(ab.dot_s) then return 60 / tonumber(ab.dot_s) end -- a DoT with no uses is kept up (#441)
  return 0
end

local function swing(weapon, ap, k, offhand)
  if not weapon then return 0, 0 end
  local speed = tonumber(weapon.speed) or 0
  if speed <= 0 then return 0, 0 end
  local dps = weapon.dps
  if dps == nil then dps = ((tonumber(weapon.min) or 0) + (tonumber(weapon.max) or 0)) / (2 * speed) end
  local hit = (tonumber(dps) + ap / k.AP_PER_DPS) * speed
  if offhand then hit = hit * k.OFFHAND_MULT end
  return hit, speed
end

local function hand(sh, weapon, target, k, offhand)
  if not weapon then return 0, 0, 0 end
  local ap = weapon.ranged and sh.rap or sh.ap
  if weapon.skill == "wand" then ap = 0 end -- a wand takes no attack power (#588)
  local hit, speed = swing(weapon, ap, k, offhand)
  if speed <= 0 then return 0, 0, 0 end
  local haste = weapon.ranged and sh.ranged_haste or sh.haste
  speed = speed / (1 + max(tonumber(haste) or 0, -0.5))
  local factor, landF
  if weapon.ranged then
    factor = ranged_factor(sh.level, target, sh.melee_crit, sh.hit, k)
    local t = player_table(sh.level, target, 0, sh.hit, 5 * sh.level, true)
    landF = max(0, 100 - t.miss - t.dodge) / 100
  else
    local skill = weapon_skill(sh, weapon)
    local extra = offhand and k.DW_MISS or 0
    factor = melee_factor(sh.level, target, sh.melee_crit, sh.hit, skill, extra, true, k)
    landF = melee_land(sh.level, target, sh.hit, skill, extra)
  end
  return hit * factor / speed, landF / speed, speed
end

local function flat(ab, sh)
  return (tonumber(ab.flat) or 0) + (tonumber(ab.flat_per_level) or 0) * sh.level
end

-- Attack power an imbue adds (#709): ap_ranks {learned, at learning, at 60} grows with the level.
local function rank_ap(ab, level)
  local got = 0
  for _, r in ipairs(ab.ap_ranks or {}) do
    if level >= r[1] then
      got = r[1] >= 60 and r[3] or r[2] + (r[3] - r[2]) * (min(level, 60) - r[1]) / (60 - r[1])
    end
  end
  return got * (tonumber(ab.ap_mult) or 1) -- Elemental Weapons
end

local function cost(ab, sh)
  return (tonumber(ab.cost) or 0) + (tonumber(ab.cost_per_level) or 0) * sh.level
end

-- The client's rank of this level (#379): flat and the coefficient replace flat_per_level when present.
local function rank_of(doc, ab, level)
  local bag = doc and doc.abilities
  if not bag then return nil end
  local ranks = bag[ab.rank_of or ab.name]
  if not ranks then return nil end
  local best
  for _, r in ipairs(ranks) do
    local learned = tonumber(r.level) or 0
    if learned <= level then
      if not best or learned > (tonumber(best.level) or 0)
          or (learned == (tonumber(best.level) or 0) and (tonumber(r.rank) or 0) > (tonumber(best.rank) or 0)) then
        best = r
      end
    end
  end
  return best
end

local function pick_effect(rank, kind)
  local effects = rank and rank.effects
  if not effects then return nil end
  if kind == "per_swing" then
    for _, e in ipairs(effects) do if e.part == "per_swing" then return e end end
  elseif kind == "spell" then
    for _, e in ipairs(effects) do if e.kind == "damage" then return e end end
  elseif kind == "on_block" then
    for _, e in ipairs(effects) do if e.kind == "proc_damage" then return e end end
  elseif kind == "heal" then
    for _, e in ipairs(effects) do if e.kind == "heal" then return e end end
  end
  return nil
end

local function scaled_flat(e, rank, level)
  local lo, hi = tonumber(e.min) or 0, tonumber(e.max) or 0
  local per = tonumber(e.per_level) or 0
  if per ~= 0 then
    local base = tonumber(rank.level) or 0
    local cap = tonumber(rank.client_max_level) or tonumber(rank.max_level) or level
    local span = max(0, min(level, cap) - base)
    lo, hi = lo + per * span, hi + per * span
  end
  return (lo + hi) / 2
end

-- The lowest rank's damage at its own level: the floor of a flat_per_level guess (#564).
local function first_flat(doc, ab)
  local ranks = doc and doc.abilities and doc.abilities[ab.rank_of or ab.name]
  for _, r in ipairs(ranks or {}) do
    local e = pick_effect(r, ab.kind)
    if e then return scaled_flat(e, r, tonumber(r.level) or 0) end
  end
  return nil
end

local function with_rank(char, sh, ab)
  local doc = M.Ensure(char.class)
  local rank = rank_of(doc, ab, sh.level)
  local e = pick_effect(rank, ab.kind)
  local out = {}
  for k, v in pairs(ab) do out[k] = v end
  if not e then
    local low = ab.flat_per_level and first_flat(doc, ab)
    if not low or flat(ab, sh) >= low then return ab end
    out.flat_per_level, out.flat = nil, low
    return out
  end
  out.flat_per_level = nil
  local n = e.kind == "damage" and tonumber(e.ticks) or 1 -- a channel: one hit a tick (#596)
  out.flat = scaled_flat(e, rank, sh.level) * n
  local sp = (tonumber(e.sp_coef) or 0) * n
  if ab.kind == "heal" then
    if sp ~= 0 then out.healing_coeff = sp end
  elseif sp ~= 0 then
    out.sp_coeff = sp
  end
  out.src, out.rank_flat = rank.classic and "classic" or "game", true
  local cd = tonumber(rank.client_cooldown_s) or tonumber(rank.cooldown_s) or (n > 1 and n * (tonumber(e.every_s) or 1))
  if cd and (ab.kind == "spell" or ab.kind == "on_block") then out.cooldown = cd end
  return out
end

-- A `dot` row (#441): its ticks from the rank, else the row's flat over `dot` seconds, spell power duration / 15 at most 1.
local function with_dot(char, sh, ab, k)
  if not ab.dot or ab.kind ~= "spell" then return ab end
  local out, direct = {}, false
  for key, v in pairs(ab) do out[key] = v end
  local rank = rank_of(M.Ensure(char.class), ab, sh.level)
  local e
  for _, x in ipairs((rank and rank.effects) or {}) do
    if x.kind == "periodic_damage" and on(x.ticks) and not e then e = x end
    if x.kind == "damage" then direct = true end
  end
  if e then
    local ticks = tonumber(e.ticks)
    out.dot_flat, out.dot_sp = scaled_flat(e, rank, sh.level) * ticks, (tonumber(e.sp_coef) or 0) * ticks
    out.dot_s = tonumber(e.duration_s) or tonumber(ab.dot)
  else
    local dur = tonumber(ab.dot)
    out.dot_flat, out.dot_s, direct = flat(ab, sh), dur, false
    out.dot_sp = ab.sp_coeff ~= nil and tonumber(ab.sp_coeff) or min(1, dur / k.DOT_SP_SPAN_S)
  end
  if not direct or not out.rank_flat then out.flat, out.flat_per_level, out.sp_coeff = 0, 0, 0 end
  return out
end

local function physical(school)
  return (school or "physical") == "physical"
end

local function dealt(amount, ab, target, sh, k)
  if not amount or amount == 0 then return 0 end
  if ab.armor == "ignore" or not physical(ab.school) then return amount end
  local armor = mob_armor(target, k) * max(0, 1 - (sh.armor_ignore or 0))
  return amount * (1 - armor_reduction(armor, sh.level, k))
end

local function white(sh, weapons, ab, target, k)
  local hands = ab.hands or "main"
  local dps = 0
  if hands == "main" or hands == "both" or hands == "any" then
    dps = dps + hand(sh, weapons.main, target, k, false)
  end
  if (hands == "off" or hands == "both") and weapons.off then
    dps = dps + hand(sh, weapons.off, target, k, true)
  end
  if hands == "ranged" then
    local w = weapons.ranged
    if w then
      w = G.copy(w)
      w.ranged = true
    end
    dps = dps + hand(sh, w, target, k, false)
  end
  return dps
end

-- The part of the fight an auto attack runs: a caster's wand fills the time between casts (#441).
local function share(ab, purpose)
  local s = ab.share
  if s == nil then return 1 end
  if type(s) == "table" then return tonumber(s[purpose]) or 0 end
  return tonumber(s) or 1
end

local function per_swing(sh, weapons, ab, target, k)
  local total, hands = 0, ab.hands or "main"
  for _, pair in ipairs({ { weapons.main, false }, { weapons.off, true } }) do
    local weapon, off = pair[1], pair[2]
    if weapon then
      local skip = (off and hands ~= "off" and hands ~= "both") or (not off and hands == "off")
      if not skip then
        local _, landed = hand(sh, weapon, target, k, off)
        local amount = flat(ab, sh) + (tonumber(ab.sp_coeff) or 0) * sh.sp
          + rank_ap(ab, sh.level) / k.AP_PER_DPS * tonumber(weapon.speed) -- Rockbiter (#709)
        if ab.per_speed then amount = amount * tonumber(weapon.speed) / k.SEAL_REF_SPEED_S end -- a seal's hit (#558)
        local crit = (ab.crit == nil or ab.crit) and sh.melee_crit or 0
        total = total + expect(amount, 1, crit, k) * landed
      end
    end
  end
  return total
end

local function weapon_proc(sh, weapons, ab, target, k)
  local weapon = weapons.main
  if not weapon then return 0 end
  local hit = swing(weapon, sh.ap + rank_ap(ab, sh.level), k, false)
  local skill = weapon_skill(sh, weapon)
  local connect = melee_land(sh.level, target, sh.hit, skill)
  local per
  if on(ab.ppm) then per = tonumber(ab.ppm) / 60 * connect
  else per = k.PROC_CHANCE_PER_SPEED * connect end
  if ab.swings then -- Windfury: extra white swings roll the attack table, crit and glance included (#709)
    return tonumber(ab.swings) * hit * melee_factor(sh.level, target, sh.melee_crit, sh.hit, skill, 0, true, k) * per
  end
  local amount = (tonumber(ab.weapon_coeff) or 0) * hit + flat(ab, sh) + (tonumber(ab.sp_coeff) or 0) * sh.sp
  local crit = ab.crit and sh.melee_crit or 0
  return expect(amount, 1, crit, k) * per
end

local function table_of(ab, spellish)
  local defense = defense_of(ab)
  if defense == "magic" then return "spell" end
  if defense == "ranged" then return "ranged" end
  if defense == "none" then return "none" end
  if defense == "melee" then return "melee" end
  if ab.hands == "ranged" then return "ranged" end
  return spellish and "spell" or "melee"
end

local function threat_land(sh, ab, target)
  if defense_of(ab) ~= "magic" then return 1 end
  return spell_land(sh.level, target, sh.spell_hit)
end

local function cast(sh, weapons, ab, target, k, purpose)
  local per = uses(ab, purpose) / 60
  if per <= 0 then return 0, 0 end
  local spellish = ab.kind == "spell" or not physical(ab.school)
  local amount
  if ab.kind == "ap" then
    amount = (tonumber(ab.ap_coeff) or 0) * sh.ap + flat(ab, sh)
    spellish = false
  elseif ab.kind == "strike" then
    local ranged = ab.hands == "ranged"
    local ap = ranged and sh.rap or sh.ap
    local hit = swing(ranged and weapons.ranged or weapons.main, ap, k, false)
    amount = (tonumber(ab.weapon_coeff) or 0) * hit + (tonumber(ab.ap_coeff) or 0) * ap
      + (tonumber(ab.sp_coeff) or 0) * sh.sp + flat(ab, sh)
    spellish = spellish and not on(ab.weapon_coeff)
  else
    amount = flat(ab, sh) + (tonumber(ab.sp_coeff) or 0) * sh.sp
  end
  local mana = per * cost(ab, sh)
  local which = table_of(ab, spellish)
  local dot = (tonumber(ab.dot_flat) or 0) + (tonumber(ab.dot_sp) or 0) * sh.sp
  if which == "spell" then
    local land = spell_land(sh.level, target, sh.spell_hit) -- a DoT's ticks do not crit in Classic
    return (expect(amount, land, sh.spell_crit, k, "SPELL_CRIT_BONUS") + dot * land) * per, mana
  end
  amount = amount + dot
  if which == "ranged" then
    local crit = ab.crit == false and 0 or sh.melee_crit -- a sting's ticks do not crit
    return amount * ranged_factor(sh.level, target, crit, sh.hit, k) * per, mana
  end
  if which == "none" then
    local crit = spellish and sh.spell_crit or sh.melee_crit
    return expect(amount, 1, crit, k, spellish and "SPELL_CRIT_BONUS" or "CRIT_BONUS") * per, mana
  end
  local skill = weapon_skill(sh, weapons.main)
  return amount * melee_factor(sh.level, target, sh.melee_crit, sh.hit, skill, 0, false, k) * per, mana
end

local function heal(sh, ab, purpose, k)
  local per = uses(ab, purpose) / 60
  if per <= 0 then return 0, 0 end
  local amount = flat(ab, sh) + (tonumber(ab.healing_coeff) or 0) * sh.healing
  amount = amount + (tonumber(ab.sp_coeff) or 0) * sh.sp
  return expect(amount, 1, sh.spell_crit, k, "SPELL_CRIT_BONUS") * per, per * (tonumber(ab.cost) or 0)
end

local function one_mob(level, k, elite, count, boss)
  level = clamp_level(level)
  local dps = mob_dps(level, k)
  if elite then dps = dps * k.ELITE_DPS end
  if boss then dps = dps * k.BOSS_DPS end
  return { dps = dps, count = count or 1, swing = k.MOB_SWING_S, level = level }
end

local function fight_levels(level, k)
  local GT = DR.GearTable
  if GT and GT.Fight then return GT.Fight(level, k) end
  return level + (k.LEVELING_PACK_ABOVE or 1), level + (k.LEVELING_BOSS_ABOVE or 2)
end

local function defense_mob(sh, purpose, k)
  local pack, boss = fight_levels(sh.level, k)
  if purpose == "tank" then return one_mob(pack, k, true, k.PACK_SIZE, false) end
  if purpose == "group" then return one_mob(boss, k, false, 1, true) end
  return one_mob(sh.level, k, false, 1, false)
end

local function mob_factor(sh, mob, k)
  local GT = DR.GearTable
  local tab = GT and GT.Mob and GT.Mob(sh, mob.level, k) or { hit = 100, block = 0, crit = 0, crush = 0 }
  local swingD = mob.dps * mob.swing
  local kept = 1
  if swingD > 0 and sh.block_value > 0 then kept = max(0, swingD - sh.block_value) / swingD end
  local dealtN = (tab.hit or 0) + (tab.block or 0) * kept + (tab.crit or 0) * (1 + (k.CRIT_BONUS or 1))
    + (tab.crush or 0) * (k.CRUSH_MULT or 1.5)
  return dealtN / 100
end

local function incoming(sh, mob, k)
  local taken = mob.dps * mob.count * mob_factor(sh, mob, k) * (1 - armor_reduction(sh.armor, mob.level, k))
  taken = taken * (sh.self_taken or 1) * (sh.stopped or 1) -- stuns and slows on the mob (#693)
  taken = taken - min(sh.shield_ps or 0, taken * 0.8) -- an item's absorb or heal, never most of the hits
  return max(taken, 0)
end

local function on_block(sh, ab, purpose, k)
  if not sh.can_block then return 0 end
  local mob = defense_mob(sh, purpose, k)
  local GT = DR.GearTable
  local tab = GT and GT.Mob and GT.Mob(sh, mob.level, k) or { block = 0 }
  local block = (tab.block or 0) / 100
  local swings = mob.count / mob.swing
  local amount = flat(ab, sh) + (tonumber(ab.sp_coeff) or 0) * sh.sp
  local per = swings * max(block, 0) -- max_per_s: charges that run out (Holy Shield, #378)
  return expect(amount, 1, sh.spell_crit, k, "SPELL_CRIT_BONUS") * min(per, tonumber(ab.max_per_s) or per)
end

local function item_proc(sh, proc, weapon, target, k)
  local avg = proc.avg
  if avg == nil then avg = ((tonumber(proc.min) or 0) + (tonumber(proc.max) or 0)) / 2 end
  local vs = proc.vs or {}
  if vs.mechanical ~= nil then
    local share = k.MECHANICAL_SHARE
    avg = tonumber(avg) * ((1 - share) + share * tonumber(vs.mechanical))
  else
    avg = tonumber(avg)
  end
  if weapon and proc.weapon_coeff then
    local hit = swing(weapon, sh.ap, k, false)
    avg = avg + tonumber(proc.weapon_coeff) * hit
  end
  local connect = melee_land(sh.level, target, sh.hit, weapon_skill(sh, weapon))
  local per
  if on(proc.ppm) then per = tonumber(proc.ppm) / 60 * connect
  elseif weapon then per = k.PROC_CHANCE_PER_SPEED * connect
  else per = (tonumber(proc.ppm) or 1) / 60 end
  return avg * per
end

local function apply_edits(abilities, edits, enabled)
  local out = {}
  for _, raw in ipairs(abilities) do
    if not (raw.enabled == false and not enabled[raw.name]) then
      local ab = {}
      for k, v in pairs(raw) do ab[k] = v end
      for _, e in ipairs(edits) do
        if e[1] == ab.name then
          local field, mode, amount = e[2], e[3], e[4]
          local has = ab[field] ~= nil
          local cur = tonumber(ab[field]) or 0
          if mode == "mult" then
            local base = 1
            if has then base = cur end
            ab[field] = base * (1 + amount)
          elseif mode == "add" then ab[field] = cur + amount end
        end
      end
      if enabled[ab.name] then ab.enabled = true end
      out[#out + 1] = ab
    end
  end
  return out
end

-- One ability as the talents see it (#378): crit, hit and crit damage by school, its own multipliers, refunds.
local function matches(s, school)
  if not s.school then return true end
  for _, x in ipairs(s.school) do if x == school then return true end end
  return false
end

local function view(sh, ab, k)
  local school = ab.school or "physical"
  local isHeal = ab.kind == "heal"
  local add = { crit = 0, spell_crit = 0, hit = 0, spell_hit = 0 }
  local out, bonus = 1, 1
  for _, s in ipairs(sh.talent_scoped or {}) do
    if matches(s, school) then
      if s.stat == "damage" then
        if not isHeal then out = out * (1 + s.value) end
      elseif s.stat == "crit_bonus" then
        if s.heal == isHeal then bonus = bonus * (1 + s.value) end
      else add[s.stat] = add[s.stat] + s.value end
    end
  end
  if isHeal then out = out * (sh.heal_mult or 1) end
  out = out * (tonumber(ab.damage) or 1)
  bonus = bonus * (tonumber(ab.crit_bonus) or 1)
  local own = tonumber(ab.crit_chance) or 0
  local shx = sh
  if own ~= 0 or add.crit ~= 0 or add.spell_crit ~= 0 or add.hit ~= 0 or add.spell_hit ~= 0 then
    shx = {}
    for key, v in pairs(sh) do shx[key] = v end
    shx.melee_crit = sh.melee_crit + add.crit + own
    shx.spell_crit = sh.spell_crit + add.spell_crit + own
    shx.hit = sh.hit + add.hit
    shx.spell_hit = sh.spell_hit + add.spell_hit
  end
  local off = sh.offhand_mult or 1
  local kx = k
  if bonus ~= 1 or off ~= 1 then
    kx = setmetatable({ CRIT_BONUS = k.CRIT_BONUS * bonus,
      SPELL_CRIT_BONUS = k.SPELL_CRIT_BONUS * bonus, OFFHAND_MULT = k.OFFHAND_MULT * off }, { __index = k })
  end
  local share = 0
  for _, r in ipairs(sh.talent_refund or {}) do
    if matches(r, school) and (isHeal or not r.heal) then share = share + r.value end
  end
  local keep = 1 - min(share, 1) * min(max(shx.spell_crit / 100, 0), 1)
  return shx, kx, out, keep
end

local COSTED = { spell = true, heal = true, per_swing = true, on_block = true }

-- Before the talent edits, so they apply (#441): rows not learned yet are dropped, cast "rank" takes the rank's
-- cast time, cost "rank" its mana; a costed kind takes the client's cost when read.
local function by_level(doc, abilities, level)
  local out = {}
  for _, raw in ipairs(abilities) do
    if (tonumber(raw.level) or 0) <= level then
      local ab, rank = {}, rank_of(doc, raw, level)
      for key, v in pairs(raw) do ab[key] = v end
      local secs = raw.cast == "rank" and rank and tonumber(rank.cast_s)
      if secs and secs > 0 then ab.cooldown = secs end
      if raw.cost == "rank" then
        ab.cost = rank and (tonumber(rank.client_cost) or tonumber(rank.mana)) or 0
      elseif rank and rank.client_cost ~= nil and COSTED[raw.kind] then
        ab.cost = rank.client_cost
      end
      out[#out + 1] = ab
    end
  end
  return out
end

-- After the talent edits: `before` X is off once X is on, `needs` X is on only while X is (#441).
local function replaced(abilities)
  local names, out = {}, {}
  for _, a in ipairs(abilities) do names[a.name or ""] = true end
  for _, a in ipairs(abilities) do
    if not ((a.before and names[a.before]) or (a.needs and not names[a.needs])) then out[#out + 1] = a end
  end
  return out
end

-- The class's classic spirit regeneration, mana a second while not casting (#432)
local function spirit_regen(sh, k)
  local row = sh.spirit_regen or {}
  return ((tonumber(row.base) or 0) + sh.spi * (tonumber(row.per_spi) or 0)) * k.MANA_REGEN_SCALE
end

local function food_rate(level, tbl)
  local best = tbl[1]
  for _, row in ipairs(tbl) do
    if level >= row[1] then best = row end
  end
  return best[2] / best[3]
end

-- A spell the caster stands and casts; a leveling fight with a cast-time one is a timeline (#441).
local function casts_spell(ab)
  return ab.kind == "spell" and ab.hands ~= "ranged"
end

-- A spell's place in the caster's fight: damage and mana a cast, its cast time, and a DoT's share.
local function fight_row(m, row, ab, doc, sh, caster, k, cast_dps, rate)
  local per = uses(ab, "leveling") / 60
  local castsIt = caster and casts_spell(ab)
  if per <= 0 or not (on(ab.dot_s) or castsIt) then return end
  m.per, m.each, m.cost = per, row.dps / per, row.mps / per
  local u = type(ab.uses) == "table" and ab.uses.leveling
  if on(ab.dot_s) then m.role = "dot"
  elseif ab.cast == "rank" and u == nil then m.role = "filler"
  else m.role = "cd" end
  if not castsIt then m.c = 0 -- an instant shot beside the auto shot takes none of its time
  else
    local raw
    if ab.cast == "rank" then raw = tonumber(ab.cooldown) or 0
    else
      local rank = rank_of(doc, ab, sh.level)
      raw = (rank and tonumber(rank.cast_s)) or 0
    end
    m.c_raw, m.c = max(raw, k.GCD_S), max(DR.GearTable.Pushed(raw, rate or 0, k), k.GCD_S)
    m.slow = tonumber(ab.slow) or 0 -- the mob runs in slowed (Frostbolt's chill, #591)
  end
  if on(ab.dot_s) then
    m.dot_s = tonumber(ab.dot_s)
    local full = cast_dps(ab)
    local bare = {}
    for key, v in pairs(ab) do bare[key] = v end
    bare.dot_flat, bare.dot_sp = 0, 0
    m.dot_share = full > 0 and 1 - cast_dps(bare) / full or 1
  end
end

local cycle_s -- the kill cycle's seconds, below

local function breakdown(char, sh, ctx, purpose, target)
  local doc = M.Ensure(char.class)
  local _, spec = G.spec_row(doc, char.spec)
  spec = (ctx and ctx.spec) or spec
  if not spec then error("no spec " .. tostring(char.spec)) end
  local learned = by_level(doc, spec.abilities or {}, sh.level)
  local abilities = replaced(apply_edits(learned, sh.edits or {}, sh.enabled or {}))
  local k = G.kn(ctx)
  local threatMult = (tonumber(spec.threat_mult) or 1) * (sh.threat_mult or 1)
  local rows, meta, bySchool = {}, {}, {}
  local caster = false
  if purpose == "leveling" then
    for _, a in ipairs(abilities) do if casts_spell(a) and a.cast == "rank" then caster = true end end
  end
  local hold = DR.GearTable.PetHold(abilities, sh.level, k)
  abilities = DR.GearEnergy.Rotate(doc, DR.GearTable.Alone(abilities, hold, k), sh.level, k)
  local hitRate = caster and DR.GearTable.MobLand(sh, target, k) / k.MOB_SWING_S * (1 - hold) or 0
  local function add(ab, dps, hps, mps, threat, scale)
    scale = scale or 1
    dps, hps = (dps or 0) * scale, (hps or 0) * scale
    if threat ~= nil and ab.kind == "heal" then threat = threat * scale end
    local dealtD = dealt(dps, ab, target, sh, k)
    if threat == nil then threat = dealtD * (tonumber(ab.threat_mult) or 1) * threatMult end
    local school = ab.school or "physical"
    rows[#rows + 1] = { name = ab.name or "Proc", dps = dealtD, threat = threat or 0, hps = hps or 0,
      mps = mps or 0, src = ab.src or "assumed", free = (ab.kind == nil or M.FREE_KINDS[ab.kind]) and not (mps and mps ~= 0) }
    meta[#meta + 1] = { school = school, tmult = (tonumber(ab.threat_mult) or 1) * threatMult }
  end
  local weapons = sh.weapons
  for _, raw in ipairs(abilities) do
    local ab = with_dot(char, sh, with_rank(char, sh, raw), k)
    local kind = ab.kind
    if not G.KINDS[kind] then error("ability " .. tostring(ab.name) .. " has kind " .. tostring(kind)) end
    local shx, kx, scale, keep = view(sh, ab, k)
    -- a seal or a block buff recast `uses` times a minute (or on its cooldown) spends its cost (#441)
    local recast = uses(ab, purpose) / 60 * (tonumber(ab.cost) or 0) * keep
    if kind == "white" then
      add(ab, white(shx, weapons, ab, target, kx) * share(ab, purpose) * (ab.alone_part or 1), 0, 0, nil, scale)
      if caster then
        local base = ab
        if ab.hands == "ranged" and not weapons.ranged then base = { hands = "main", school = "physical" } end
        meta[#meta].role = "white" -- the weapon's swings before a wand
        meta[#meta].base = dealt(white(shx, weapons, base, target, kx) * scale, base, target, sh, k)
      end
    elseif kind == "per_swing" then add(ab, per_swing(shx, weapons, ab, target, kx), 0, recast, nil, scale)
    elseif kind == "weapon_proc" then add(ab, weapon_proc(shx, weapons, ab, target, kx), 0, recast, nil, scale)
    elseif kind == "strike" or kind == "ap" or kind == "spell" then
      local dps, mps = cast(shx, weapons, ab, target, kx, purpose)
      add(ab, dps, 0, mps * keep, nil, scale)
      meta[#meta].energy = ab.energy and true or false
      if purpose == "leveling" then
        fight_row(meta[#meta], rows[#rows], ab, doc, sh, caster, k,
          function(x) return (cast(shx, weapons, x, target, kx, purpose)) end, hitRate)
      end
    elseif kind == "threat_only" then
      local per = uses(ab, purpose) / 60 * (tonumber(ab.threat) or 0) * threatMult * threat_land(shx, ab, target)
      local mps = uses(ab, purpose) / 60 * (tonumber(ab.cost) or 0)
      add(ab, 0, 0, mps, per)
    elseif kind == "heal" then
      local hps, mps = heal(shx, ab, purpose, kx)
      local tm = ab.threat_mult
      if tm == nil then tm = 0.5 end
      add(ab, 0, hps, mps * keep, hps * tm * threatMult, scale)
      local per = uses(ab, purpose) / 60
      rows[#rows].each = per > 0 and rows[#rows].hps / per or 0 -- one cast, for the rest (#430)
      rows[#rows].cast_s = tonumber(ab.cooldown) or 0 -- a heal's cooldown is its cast time
    elseif kind == "pet" then
      -- mob_coeff: the pet's own damage, a share of a normal mob of the level's (#439)
      local pet = (tonumber(ab.coeff) or 0) * sh.rap / k.AP_PER_DPS + (tonumber(ab.mob_coeff) or 0) * mob_dps(sh.level, k)
      add(ab, pet * (sh.pet_mult or 1), 0, 0, nil, scale)
    elseif kind == "on_block" then
      add(ab, on_block(shx, ab, purpose, kx), 0, recast, nil, scale)
    end
  end
  for _, row in ipairs(sh.procs or {}) do
    local proc, weapon, src = row[1], row[2], row[3]
    if not (proc.stat or proc.kind == "stat") then
      local ab = { name = proc.name or "Proc", school = proc.school or "physical", armor = proc.armor,
        src = proc.src or src, threat_mult = 1 }
      local dps, mid = 0, ((tonumber(proc.min) or 0) + (tonumber(proc.max) or 0)) / 2
      if proc.on == "block" then -- the sheet's blocks a second (#775)
        dps = on_block(sh, { flat = mid }, purpose, k)
      elseif proc.on == "struck" then
        dps = mid * (tonumber(proc.chance) or 0) / 100 * M.Effects.StruckPerS(purpose, k)
      else dps = item_proc(sh, proc, weapon, target, k) end
      add(ab, dps, 0, 0)
    end
  end
  local awayS = 0
  if purpose == "leveling" then
    local drink = sh.mp5 / 5 + spirit_regen(sh, k) + food_rate(sh.level, G.mobs.drink) * k.REST_FOOD_SCALE
    -- a caster's root (Frost Nova) keeps the mob off ROOT_AWAY_S once a fight, from its level (#591)
    local root = (caster and spec.root and sh.level >= (tonumber(spec.root.level) or 1)) and k.ROOT_AWAY_S or 0
    -- the wand takes a spell's time only when that gives the shorter kill cycle (#604)
    local GT, hp = DR.GearTable, mob_hp(target, k)
    DR.GearEnergy.Pooled(rows, meta, hp, k)
    local function once(every)
      local t, away = GT.Timeline(rows, meta, hp, sh.mana, sh.mp5, drink, root, k, every), 0
      if caster and t then away = min(t, GT.Away(meta, t > GT.Away(meta, 0) and root or 0)) end
      local br = { abilities = rows, dps = 0, hps = 0, mps = 0, pet_hold = hold, away_s = away }
      for _, r in ipairs(rows) do br.dps, br.hps, br.mps = br.dps + r.dps, br.hps + r.hps, br.mps + r.mps end
      return t, away, t and cycle_s(sh, br, k) or 0
    end
    local tE, awayE, cE = once(true)
    local keep = {}
    for i, r in ipairs(rows) do keep[i] = { r.dps, r.mps, r.threat } end
    local _, awayW, cW = once(false)
    awayS = awayW
    if tE and cE < cW then
      awayS = awayE
      for i, r in ipairs(rows) do r.dps, r.mps, r.threat = keep[i][1], keep[i][2], keep[i][3] end
    end
  end
  for i, r in ipairs(rows) do
    local school = meta[i].school
    if r.dps ~= 0 then bySchool[school] = (bySchool[school] or 0) + r.dps end
  end
  local dps, tps, hps, mps, dFree, tFree = 0, 0, 0, 0, 0, 0
  for _, r in ipairs(rows) do
    dps, tps, hps, mps = dps + r.dps, tps + r.threat, hps + r.hps, mps + r.mps
    if r.free then dFree, tFree = dFree + r.dps, tFree + r.threat end
  end
  return { abilities = rows, dps = dps, tps = tps, hps = hps, mps = mps, by_school = bySchool,
    dps_free = dFree, tps_free = tFree, pet_hold = hold, away_s = awayS }
end

local function hp_regen(sh, k)
  return max(0.5, k.HP_REGEN_BASE + sh.spi * k.HP_REGEN_PER_SPI)
end

local function mana_regen(sh, k)
  return sh.mp5 / 5 + spirit_regen(sh, k)
end

-- E[(X - cut)+] for X ~ N(mean, sd), the normal share by Abramowitz-Stegun 26.2.17 as tools/gearmath.py (#430).
local function over(mean, sd, cut)
  if sd <= 1e-9 then return max(0, mean - cut) end
  local z = (mean - cut) / sd
  local pdf = math.exp(-0.5 * z * z) / sqrt(2 * math.pi)
  local t = 1 / (1 + 0.2316419 * math.abs(z))
  local tail = pdf * t * (0.319381530 + t * (-0.356563782 + t * (1.781477937 + t * (-1.821255978 + t * 1.330274429))))
  return (mean - cut) * (z >= 0 and 1 - tail or tail) + sd * pdf
end

-- Eat and drink at the level's vendor rate, or heal with the spec's own heal and drink it back (#430).
-- Eating runs beside drinking: health costs time past the drink, q a second; a pull's damage spreads (REST_SPREAD).
local function rest(sh, br, k, lost, spent)
  local hpR, manaR, walk = hp_regen(sh, k), mana_regen(sh, k), k.TRAVEL_S
  spent = max(0, spent - (sh.mp5 / 5 * walk + spirit_regen(sh, k) * max(0, walk - k.REGEN_PAUSE_S)))
  local eat = hpR + food_rate(sh.level, G.mobs.food) * k.REST_FOOD_SCALE
  local drink = max(manaR + food_rate(sh.level, G.mobs.drink) * k.REST_FOOD_SCALE, 0.5)
  local q = 1
  for _, row in ipairs(br.abilities) do
    if row.hps > 0 and row.mps > 0 and (row.each or 0) > 0 then
      local cast = (on(row.cast_s) and row.cast_s or k.REST_CAST_S) / row.each
      local mana = row.mps / row.hps
      -- heal until eating and drinking end together: each healed point costs its cast and its drink
      if cast < 1 / eat then q = min(q, (cast + mana / drink) / (1 / eat + mana / drink)) end
    end
  end
  local sat = spent / drink
  return sat + q * over((lost - hpR * walk) / eat, (k.REST_SPREAD or 0) * lost / eat, sat)
end

-- #430: the in-fight heal heals only what a pull puts past FIGHT_HEAL_AT of health, up to what it can do; its mana
-- follows what it healed. Free heals (procs) first. As tools/gearmath.py _fight_heal.
local function fight_heal(sh, br, k, ttk, taken)
  local free, hps, mps = 0, 0, 0
  for _, r in ipairs(br.abilities) do
    if r.hps > 0 and on(r.mps) then hps, mps = hps + r.hps, mps + r.mps elseif r.hps > 0 then free = free + r.hps end
  end
  local left = max(0, taken - free * ttk)
  local can = hps * ttk
  local healed = max(0, min(can, over(left, k.REST_SPREAD * left, k.FIGHT_HEAL_AT * sh.health)))
  return left, healed, hps > 0 and mps / hps * healed or 0, mps, can
end

-- #430: a pull kills with chance 0.5 (taken/cut)^DEATH_SPAN past cut, the fat tail counted once.
local function death_chance(taken, cut, k)
  if taken <= 0 then return 0 end
  local x = taken / max(cut, 1)
  if x <= 1 then return 0.5 * x ^ k.DEATH_SPAN end
  return 1 - 0.5 * x ^ -k.DEATH_SPAN
end

-- The kill cycle's seconds (and deaths an hour): kill, walk, rest and the death risk's share.
cycle_s = function(sh, br, k)
  local hp = mob_hp(sh.level, k)
  local dps = max(br.dps, 0.05)
  local ttk = hp / dps
  local inc = incoming(sh, one_mob(sh.level, k, false, 1, false), k) * (1 - (br.pet_hold or 0)) -- the pet's share (#569)
  local taken = inc * max(0, ttk - (br.away_s or 0)) -- no hits while the mob runs in or is rooted (#591)
  local left, healed, healMana, healMps, can = fight_heal(sh, br, k, ttk, taken)
  local sat = rest(sh, br, k, left - healed, (br.mps - healMps) * ttk + healMana)
  local risk = death_chance(left, k.DEATH_SAFE * sh.health + can, k)
  local walk = k.TRAVEL_S / (1 + (sh.run_speed or 0))
  local mount = sh.mount_speed or 0 -- a faster mount shortens the mounted share of the cycle (#693)
  local cycle = (ttk + walk + sat + risk * k.DEATH_COST_S) * (1 - (k.MOUNT_SHARE or 0) * mount / (1 + mount))
  return cycle, risk * 3600 / max(cycle, 0.05)
end

local function goal_leveling(sh, br, k, sources)
  sources.classic, sources.assumed = true, true
  return 3600 / max(cycle_s(sh, br, k), 0.05)
end

local function alive(sh, mob, k)
  return sh.health / max(incoming(sh, mob, k), 0.05)
end

-- A long fight: casting stops CAST_REGEN_LOSS of the spirit regeneration; cast_regen talents keep a share.
local function fight_regen(sh, k)
  local lost = k.CAST_REGEN_LOSS * (1 - (sh.cast_regen or 0))
  return sh.mp5 / 5 + spirit_regen(sh, k) * (1 - lost)
end

-- The boss fight the mana must last: a raid boss with USE_RAID at the level-60 dungeons, else a dungeon's
local function fight_s(sh, k)
  if sh.level >= k.DUNGEON60_FROM and k.USE_RAID >= 0.5 then return k.RAID_FIGHT_S end
  return k.FIGHT_LENGTH_S
end

local function uptime(sh, br, k)
  local secs = fight_s(sh, k)
  local need = br.mps * secs
  if need <= 0 then return 1 end
  local have = sh.mana + fight_regen(sh, k) * secs
  return min(1, max(0, have / need))
end

local function goal_tank(sh, br, k, sources)
  sources.assumed, sources.classic = true, true
  local a = min(max(k.THREAT_SHARE, 0), 1)
  local tps = max(M.kept(br.tps, br.tps_free or 0, uptime(sh, br, k), k), 0.05)
  local packL, bossL = fight_levels(sh.level, k)
  local pack = alive(sh, one_mob(packL, k, true, k.PACK_SIZE, false), k)
  local boss = alive(sh, one_mob(bossL, k, false, 1, true), k)
  local span = sqrt(max(pack, 0.05) * max(boss, 0.05))
  return (tps ^ a) * (span ^ (1 - a))
end

local function goal_group(sh, br, k, sources)
  sources.assumed = true
  return M.kept(br.dps, br.dps_free or 0, uptime(sh, br, k), k)
end

local function goal_heal(sh, br, k, sources)
  sources.assumed = true
  local a = min(max(k.HEAL_BURST_SHARE, 0), 1)
  local burst = max(br.hps, 0.05)
  local sustained = max(burst * uptime(sh, br, k), 0.05)
  return (burst ^ a) * (sustained ^ (1 - a)) * (max(sh.health, 1) ^ k.HEAL_HEALTH_POWER)
end

local GOALS = { leveling = goal_leveling, tank = goal_tank, group = goal_group, heal = goal_heal }

local function purpose_of(char, spec)
  local p = char.purpose or (spec and spec.purpose)
  if G.PURPOSES[p] then return p end
  local role = char.role or (spec and spec.role)
  if role == "tank" then return "tank" end
  if role == "healer" then return "heal" end
  if role == "dps" then return "leveling" end
  return "leveling"
end

local function target_of(purpose, level, k)
  local pack, boss = fight_levels(level, k)
  if purpose == "group" then return boss end
  if purpose == "tank" then return pack end
  return level
end

G.breakdown, G.purpose, G.target, G.goals = breakdown, purpose_of, target_of, GOALS
G.armor_reduction = armor_reduction
