-- Gear model abilities and goals (#383): damage, threat, healing and the four purposes.
local _, DR = ...
local M = DR.GearMath
local G = M._
local max, min, sqrt = math.max, math.min, math.sqrt

-- Python treats 0, false and "" as missing. Lua does not.
local function on(v)
  return not (v == nil or v == false or v == 0 or v == "")
end
local flat, rank_of, casts_spell, by_level = G.flat, G.rank_of, G.casts_spell, G.by_level -- gear/Rotation.lua
local replaced, apply_edits, rotation = G.replaced, G.apply_edits, G.rotation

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

-- TARGET_PLAYER is set only in a PvP run's k (gear/CastPvP.lua), so a PvE run has none of the G.Pvp hooks below.
local function versus_player(k)
  return (k.TARGET_PLAYER or 0) >= 0.5
end

local function mob_armor(level, k)
  if versus_player(k) then return k.TARGET_ARMOR end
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

-- The player's swing, the same formulas as tools/combat.py (#393) but a boss's parry (#1283). A mob's block
-- keeps about half the swing.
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
  -- #1283: a raid boss is 15 points up and parries BOSS_PARRY (the client's tooltip); 0.6 a point around it is cMaNGOS's
  if not behind then parry = max(0, (dmax > 10 and M.K.BOSS_PARRY + 0.6 * (dmax - 15) or 5 + 0.2 * dmax) * low) end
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

-- pierce: {expertise in percent, share of the swings from the front} (GearMath.Expertise); from behind nothing parries or blocks
local function melee_row(level, target, crit, hit, skill, extra, behind, white, pierce)
  local t = player_table(level, target, crit, hit, skill, behind)
  if pierce then
    t.dodge, t.parry, t.block = max(0, t.dodge - pierce[1]), max(0, t.parry - pierce[1]) * pierce[2], t.block * pierce[2]
  end
  local missV = miss_extra(level, target, hit, skill, extra)
  local glance = (white and not behind) and t.glance or 0
  return t, missV, glance
end

local function melee_factor(level, target, crit, hit, skill, extra, white, k, pierce)
  local t, missV, glance = melee_row(level, target, crit, hit, skill, extra or 0, false, white ~= false and not versus_player(k), pierce)
  local room = max(0, 100 - missV - t.dodge - t.parry - glance - t.block)
  local c = min(t.crit, room)
  local bonus = (k and k.CRIT_BONUS) or 1
  return (room - c + glance * t.glance_dmg + t.block * BLOCK_KEPT + c * (1 + bonus)) / 100
end

local function melee_land(level, target, hit, skill, extra, pierce)
  local t, missV = melee_row(level, target, 0, hit, skill, extra or 0, false, true, pierce)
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
    local crit = weapon.skill == "wand" and sh.spell_crit or sh.melee_crit -- the client's own ranged crit with a wand on (#1422)
    factor = ranged_factor(sh.level, target, crit, sh.hit, k)
    local t = player_table(sh.level, target, 0, sh.hit, 5 * sh.level, true)
    landF = max(0, 100 - t.miss - t.dodge) / 100
  else
    local skill = weapon_skill(sh, weapon)
    local extra = offhand and k.DW_MISS or 0
    factor = melee_factor(sh.level, target, sh.melee_crit, sh.hit, skill, extra, true, k, sh.pierce)
    landF = melee_land(sh.level, target, sh.hit, skill, extra, sh.pierce)
  end
  return hit * factor / speed, landF / speed, speed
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

local function physical(school)
  return (school or "physical") == "physical"
end

-- general spell power, the ability's own school's spell damage (#898 B1) and an item's for this ability (#961)
local function spellPower(sh, ab)
  return (sh.sp or 0) + ((sh.sp_school or {})[ab.school or "physical"] or 0) + (ab.sp_add or 0)
end

local function dealt(amount, ab, target, sh, k)
  if not amount or amount == 0 then return 0 end
  if not physical(ab.school) then return ab.kind == "pet" and amount or amount * M.pierced(sh, ab.school, k) end
  if ab.armor == "ignore" then return amount end
  local armor = max(0, mob_armor(target, k) - (sh.target_armor or 0)) * max(0, 1 - (sh.armor_ignore or 0))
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
        local amount = flat(ab, sh) + (tonumber(ab.sp_coeff) or 0) * spellPower(sh, ab)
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
  local connect = melee_land(sh.level, target, sh.hit, skill, 0, sh.pierce)
  local per
  if on(ab.ppm) then per = tonumber(ab.ppm) / 60 * connect
  else per = k.PROC_CHANCE_PER_SPEED * connect end
  if ab.swings then -- Windfury: extra white swings roll the attack table, crit and glance included (#709)
    return tonumber(ab.swings) * hit * melee_factor(sh.level, target, sh.melee_crit, sh.hit, skill, 0, true, k, sh.pierce) * per
  end
  local amount = (tonumber(ab.weapon_coeff) or 0) * hit + flat(ab, sh) + (tonumber(ab.sp_coeff) or 0) * spellPower(sh, ab)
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
    local weapon = weapons.main
    if ranged then weapon = weapons.ranged end -- no bow, no shot: never the melee weapon
    local hit = swing(weapon, ap, k, false)
    amount = (tonumber(ab.weapon_coeff) or 0) * hit + (tonumber(ab.ap_coeff) or 0) * ap
      + (tonumber(ab.sp_coeff) or 0) * spellPower(sh, ab) + flat(ab, sh)
    spellish = spellish and not on(ab.weapon_coeff)
  else
    amount = flat(ab, sh) + (tonumber(ab.sp_coeff) or 0) * spellPower(sh, ab)
  end
  local mana = per * cost(ab, sh)
  local which = table_of(ab, spellish)
  local dot = (tonumber(ab.dot_flat) or 0) + (tonumber(ab.dot_sp) or 0) * spellPower(sh, ab)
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
  local crit = ab.crit == false and 0 or sh.melee_crit -- a bleed's ticks do not crit (#898)
  return amount * melee_factor(sh.level, target, crit, sh.hit, skill, 0, false, k, sh.pierce) * per, mana
end

local function heal(sh, ab, purpose, k)
  local per = uses(ab, purpose) / 60
  if per <= 0 then return 0, 0 end
  local amount = flat(ab, sh) + (tonumber(ab.healing_coeff) or 0) * (sh.healing + (ab.sp_add or 0))
  amount = amount + (tonumber(ab.sp_coeff) or 0) * sh.sp
  return expect(amount, 1, sh.spell_crit, k, "SPELL_CRIT_BONUS") * per, per * (tonumber(ab.cost) or 0)
end

local function one_mob(level, k, elite, count, boss)
  level = clamp_level(level)
  local dps = mob_dps(level, k)
  if elite then dps = dps * k.ELITE_DPS end
  if boss then dps = dps * k.BOSS_DPS end
  dps = dps * M.hotfix_dps(level, k, elite or boss) -- an elite or boss is a dungeon's, the rest outdoor
  return { dps = dps, count = count or 1, swing = k.MOB_SWING_S, level = level }
end

local function fight_levels(level, k)
  local GT = DR.GearTable
  if GT and GT.Fight then return GT.Fight(level, k) end
  return level + (k.LEVELING_PACK_ABOVE or 1), level + (k.LEVELING_BOSS_ABOVE or 2)
end

local function defense_mob(sh, purpose, k)
  if versus_player(k) then return G.Pvp.foe(sh, k) end
  local _, boss = fight_levels(sh.level, k)
  if purpose == "tank" then return one_mob(boss, k, false, M.tank_mobs(k), true) end -- #1164: mostly the boss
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
  taken = taken - min(M.absorbed(sh, mob, k), taken * 0.8) -- an item's absorb or heal, never most of the hits
  return max(taken, 0)
end

local function on_block(sh, ab, purpose, k)
  if not sh.can_block then return 0 end
  local mob = defense_mob(sh, purpose, k)
  local GT = DR.GearTable
  local tab = GT and GT.Mob and GT.Mob(sh, mob.level, k) or { block = 0 }
  local block = (tab.block or 0) / 100
  local swings = mob.count / mob.swing
  local amount = flat(ab, sh) + (tonumber(ab.sp_coeff) or 0) * spellPower(sh, ab)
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
  local connect = melee_land(sh.level, target, sh.hit, weapon_skill(sh, weapon), 0, sh.pierce)
  local per
  if on(proc.ppm) then per = tonumber(proc.ppm) / 60 * connect
  elseif weapon then per = k.PROC_CHANCE_PER_SPEED * connect
  else per = (tonumber(proc.ppm) or 1) / 60 end
  return avg * per
end

-- The speed of the ranged weapon worn: its shots set off a row's procs on dealing damage (#1197)
local function shot_speed(sh)
  local r = (sh.weapons or {}).ranged
  return r and tonumber(r.speed) or nil
end

-- Blows a second that land on the character, off the tank a share of them (#775).
local function hits_taken(sh, purpose, k)
  local mob = defense_mob(sh, purpose, k)
  local off = (purpose == "heal" or purpose == "group") and not versus_player(k) and k.STRUCK_OFF_TANK or 1
  return mob.count / mob.swing * M.landed(sh, mob.level, k) * off
end

-- The damage (and healing) a second of one item's row by id (#962). `own`: the
-- wearer's damage a second, which the time a channelled or cast use takes costs.
local function own_row(sh, row, item, target, k, purpose, own)
  local w = item.weapon or sh.weapons.main
  local skill = w and weapon_skill(sh, w) or sh.level * 5
  local scale, taken = M.Effects.Share(row, k, purpose, sh.level), (row.refl or row.on == "struck") and hits_taken(sh, purpose, k) or 0
  if row.refl then -- a proc's thorns for its uptime; standing ones always
    local up = 1
    if row.on ~= "equip" then
      local per = M.Effects.RowRate(row, item, w, k, sh.own_rows.often, 1, M.Effects.StruckPerS(versus_player(k) and "pvp" or purpose, k), shot_speed(sh))
      up = row.on == "use" and M.Effects.UseUp(row, k, nil, purpose) or min(1, per * (row.dur or 0))
    end
    return row.refl * taken * up * scale, 0
  end
  local rate = M.Effects.RowRate(row, item, w, k, sh.own_rows.often, melee_land(sh.level, target, sh.hit, skill, 0, sh.pierce), taken, shot_speed(sh)) * scale
  if row.on == "use" and versus_player(k) then rate = rate * k.USE_SITUATIONAL end -- gear_pvp_effects.retime
  local b = row.on == "use" and not row.pve and (row.cd or 0) > 0 and M.BossUse(k, purpose)
  if b then rate = rate * row.cd * M.BossUp(row.cd, 0, b) end -- #1164: pressed at each boss pull
  if row.att then
    if not w then return 0, 0 end
    return row.att * swing(w, sh.ap, k) * melee_factor(sh.level, target, sh.melee_crit, sh.hit, skill, 0, true, k, sh.pierce) * rate, 0
  end
  if row.hl then return 0, row.hl * rate end -- healing done to the party
  local avg = (row.dmg or sh.health * row.hp / 100) + (row.sp or 0) * spellPower(sh, { school = row.s })
  if row.b then avg = max(0, avg - own * row.b) end
  if row.on == "block" then return on_block(sh, { flat = avg, max_per_s = row.icd and 1 / row.icd }, purpose, k) * scale, 0 end
  if row.hits and w then
    local one = swing(w, sh.ap, k) + avg / row.hits
    return one * melee_factor(sh.level, target, sh.melee_crit, sh.hit, skill, 0, false, k, sh.pierce) * row.hits * rate, 0
  end
  return avg * rate, avg * rate * (row.back or 0)
end

-- One ability as the talents see it (#378): crit, hit and crit damage by school, its own multipliers, refunds.
local function matches(s, school, name)
  if s.only and not s.only[name or ""] then return false end -- the client's spell list (#1175)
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
    if matches(s, school, ab.name) then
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

-- The class's classic spirit regeneration, mana a second while not casting (#432); more: Spirit on top (a buff, #1309)
local function spirit_regen(sh, k, more)
  local row = sh.spirit_regen or {}
  return ((tonumber(row.base) or 0) + (sh.spi + (more or 0)) * (tonumber(row.per_spi) or 0)) * k.MANA_REGEN_SCALE
end

local function food_rate(level, tbl)
  local best = tbl[1]
  for _, row in ipairs(tbl) do
    if level >= row[1] then best = row end
  end
  return best[2] / best[3]
end

-- A spell's place in the caster's fight: damage and mana a cast, its cast time, and a DoT's share.
local function fight_row(m, row, ab, doc, sh, caster, k, cast_dps, rate)
  local per = uses(ab, "leveling") / 60
  local castsIt = caster and casts_spell(ab)
  if per <= 0 or not (on(ab.dot_s) or castsIt) then return end
  m.per, m.each, m.cost = per, row.dps / per, row.mps / per
  m.always = ab.always -- a DoT every player of the class keeps up: no choice leaves it out (#1422)
  local u = type(ab.uses) == "table" and ab.uses.leveling or nil -- false is not nil: no uses table is a filler (#898 M1)
  if on(ab.dot_s) then m.role = "dot"
  else m.role = ab.cast ~= "rank" and "cd" or u == nil and "filler" or "bolt" end
  if not castsIt then m.c = 0 -- an instant shot beside the auto shot takes none of its time
  else
    local raw
    if ab.cast == "rank" then raw = tonumber(ab.cooldown) or 0
    else
      local rank = rank_of(doc, ab, sh.level)
      raw = tonumber(ab.cast_s) or (rank and tonumber(rank.cast_s)) or 0 -- the row's own cast_s wins (#1468)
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

local function breakdown(char, sh, ctx, purpose, target)
  local doc = M.Ensure(char.class)
  local _, spec = G.spec_row(doc, char.spec)
  spec = (ctx and ctx.spec) or spec
  if not spec then error("no spec " .. tostring(char.spec)) end
  local k = G.kn(ctx)
  sh.pierce = M.Expertise(sh, purpose, k)
  local set = rotation(char, sh, doc, spec, k)
  local abilities = set.all
  local threatMult = (tonumber(spec.threat_mult) or 1) * (sh.threat_mult or 1)
  local rows, meta, bySchool = {}, {}, {}
  local caster = purpose == "leveling" and set.cast
  local nukes = false -- a caster spec: a wand, or a cast-time spell that is no stopgap (`before`), as a Feral druid's Wrath is
  for _, a in ipairs(caster and spec.abilities or {}) do
    if a.kind == "white" and a.hands == "ranged" or casts_spell(a) and a.cast == "rank" and not a.before then nukes = true end
  end
  local hold, tap = set.hold, set.tap
  local hitRate = caster and DR.GearTable.MobLand(sh, target, k) / k.MOB_SWING_S * (1 - hold) or 0
  local function add(ab, dps, hps, mps, threat, scale)
    scale = scale or 1
    dps, hps = (dps or 0) * scale * (sh.done_mult or 1), (hps or 0) * scale
    if not physical(ab.school) then dps = dps * (sh.spell_done or 1) end
    if threat ~= nil and ab.kind == "heal" then threat = threat * scale end
    local dealtD = dealt(dps, ab, target, sh, k)
    if threat == nil then threat = dealtD * (tonumber(ab.threat_mult) or 1) * threatMult end
    local school = ab.school or "physical"
    rows[#rows + 1] = { name = ab.name or "Proc", dps = dealtD, threat = threat or 0, hps = hps or 0,
      mps = mps or 0, src = ab.src or "assumed", free = (ab.kind == nil or M.FREE_KINDS[ab.kind]) and not (mps and mps ~= 0) }
    meta[#meta + 1] = { school = school, tmult = (tonumber(ab.threat_mult) or 1) * threatMult }
  end
  local weapons = sh.weapons
  for _, ab in ipairs(set.dealing) do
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
        meta[#meta].role, meta[#meta].swung = "white", base ~= ab or ab.hands ~= "ranged" -- the weapon's swings before a wand
        meta[#meta].last = ab.last -- swings only once the mana is gone (#1282)
        local mult = scale * (sh.done_mult or 1) * (physical(base.school) and 1 or sh.spell_done or 1)
        meta[#meta].base = dealt(white(shx, weapons, base, target, kx) * mult, base, target, sh, k)
      end
    elseif kind == "per_swing" then add(ab, per_swing(shx, weapons, ab, target, kx) * share(ab, purpose), 0, recast, nil, scale)
    elseif kind == "weapon_proc" then add(ab, weapon_proc(shx, weapons, ab, target, kx), 0, recast, nil, scale)
    elseif kind == "strike" or kind == "ap" or kind == "spell" then
      local dps, mps = cast(shx, weapons, ab, target, kx, purpose)
      add(ab, dps, 0, mps * keep, nil, scale)
      meta[#meta].energy = ab.energy and true or false
      meta[#meta].open = tonumber(ab.open) -- an opener's pool energy (#898)
      if versus_player(k) then meta[#meta].ready = G.Pvp.ready(ab, uses(ab, purpose) / 60) end
      if purpose == "leveling" then
        fight_row(meta[#meta], rows[#rows], ab, doc, sh, caster, k,
          function(x) return (cast(shx, weapons, x, target, kx, purpose)) end, hitRate)
        meta[#meta].nuke = nukes and ab.cast == "rank"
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
      local up = share(ab, purpose) -- the part of the time it is up (#1470)
      add(ab, on_block(shx, ab, purpose, kx) * up, 0, recast * up, nil, scale)
    end
    local row, per = rows[#rows], uses(ab, purpose) / 60 * (kind == "on_block" and share(ab, purpose) or 1)
    if purpose == "leveling" and row.mps > 0 and per > 0 then row.mana_each = row.mps / per end -- #1470
  end
  local swung = purpose == "solo" and 0 or 1 -- a healing spec alone gets its weapon's procs only while it swings (#954)
  if swung == 0 then
    for _, ab in ipairs(abilities) do if ab.kind == "white" then swung = min(1, swung + share(ab, purpose)) end end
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
        dps = mid * (tonumber(proc.chance) or 0) / 100 * M.Effects.StruckPerS(versus_player(k) and "pvp" or purpose, k)
      else dps = item_proc(sh, proc, weapon, target, k) * swung end
      add(ab, dps, 0, 0)
    end
  end
  local own = 0
  for _, r in ipairs(rows) do own = own + r.dps end
  for _, pair in ipairs(sh.own_rows or {}) do -- #962
    for _, row in ipairs(pair[1]) do
      if row.dmg or row.hp or row.refl or row.att or row.hl then
        local dps, hps = own_row(sh, row, pair[2], target, k, purpose, own)
        if row.on == "hit" and pair[2].weapon and not row.g then dps, hps = dps * swung, hps * swung end
        add({ name = row.n or "Proc", school = row.s or "physical", src = "classic", threat_mult = 1 }, dps, hps, 0)
      end
    end
  end
  local awayS = 0
  if purpose == "leveling" then
    -- a caster's root (Frost Nova) keeps the mob off ROOT_AWAY_S once a fight, from its level (#591)
    local root = (caster and spec.root and sh.level >= (tonumber(spec.root.level) or 1)) and k.ROOT_AWAY_S or 0
    local hp = mob_hp(target, k)
    DR.GearEnergy.Pooled(rows, meta, hp, k)
    awayS = DR.GearTable.Shortest(sh, rows, meta, hp, root, k, caster, { pet_hold = hold, tap = tap },
      function(br) return G.cycle_s(sh, br, k) end)
  end
  if versus_player(k) then G.Pvp.opening(rows, meta, k) end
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
    dps_free = dFree, tps_free = tFree, pet_hold = hold, away_s = awayS, tap = tap }
end


-- gear_client.rates (#962): harmful spells and heals cast a second, and the part of the time it swings and shoots.
function G.often(char, ctx, purpose)
  local doc = M.Ensure(char.class)
  local _, spec = G.spec_row(doc, char.spec)
  spec = (ctx and ctx.spec) or spec
  if G.Pvp.PURPOSES[purpose] then purpose = G.Pvp.uses(purpose, G.kn(ctx)) end
  local learned, k, out = {}, G.kn(ctx), { cast = 0, heal = 0, swing = 0, shoot = 0 }
  local rows, at = by_level(doc, spec.abilities or {}, char.level)
  local key = purpose .. char.level .. ":" .. k.GCD_S .. ":" .. (k.PET_HOLD or 0) .. ":" .. k.ALONE_RANGED_SHARE
  if at.often[key] then return at.often[key] end
  at.often[key] = out
  for _, a in ipairs(rows) do
    if a.enabled ~= false then learned[#learned + 1] = a end
  end
  learned = replaced(learned)
  -- the rotation's own time at range and in melee (#1197): a hunter whose pet holds never swings, else Table.Alone's shares
  for _, a in ipairs(DR.GearTable.Alone(learned, DR.GearTable.PetHold(learned, char.level, k), k)) do
    local per = uses(a, purpose) / 60
    if casts_spell(a) then out.cast = out.cast + per elseif a.kind == "heal" then out.heal = out.heal + per end
    if a.kind == "white" then
      local side = a.hands == "ranged" and "shoot" or "swing"
      out[side] = max(out[side], share(a, purpose) * (a.alone_part or 1))
    end
  end
  out.cast, out.heal = min(out.cast, 1 / k.GCD_S), min(out.heal, 1 / k.GCD_S)
  return out
end

-- Casts a second of `name` ("Judgement": both Judgements) in the rotation, after the talents and the gear (#961).
function G.casts_per_s(char, sh, ctx, purpose, name)
  local doc = M.Ensure(char.class)
  local _, spec = G.spec_row(doc, char.spec)
  spec = (ctx and ctx.spec) or spec
  local learned, n = by_level(doc, spec.abilities or {}, sh.level), 0
  for _, a in ipairs(replaced(apply_edits(learned, sh.edits or {}, sh.enabled or {}))) do
    if a.name == name or a.name == "Swift " .. name then n = n + uses(a, purpose) end
  end
  return n / 60
end

G.breakdown, G.armor_reduction = breakdown, armor_reduction
G.on, G.mob_hp, G.spirit_regen, G.food_rate = on, mob_hp, spirit_regen, food_rate
G.incoming, G.one_mob, G.fight_levels = incoming, one_mob, fight_levels
G.mob_factor, G.weapon_skill, G.player_table = mob_factor, weapon_skill, player_table
