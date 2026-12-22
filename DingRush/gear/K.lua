-- GearMath: the world constants of the gear model (#376). The website and the
-- tools read this table too (tools/gearmath_data.py, #1045). DR.GearTable reads it for the caps (#393). Registered as DR.Tunables "GearMath".
local _, DR = ...

DR.GearMath = DR.GearMath or {}
DR.GearMath.K = {
  MOB_HP_SCALE = 1,
  MOB_DPS_SCALE = 1,
  MOB_ARMOR_SCALE = 1,
  ELITE_HP = 2.8,
  ELITE_DPS = 3,
  BOSS_HP = 6,
  BOSS_DPS = 2,
  LEVELING_PACK_ABOVE = 1,
  LEVELING_BOSS_ABOVE = 2,
  DUNGEON60_FROM = 60,
  DUNGEON60_PACK_ABOVE = 1,
  DUNGEON60_BOSS_ABOVE = 2,
  RAID_BOSS_ABOVE = 3,
  USE_RAID = 0,
  PACK_SIZE = 3,
  MOB_SWING_S = 2,
  TRAVEL_S = 8,
  DEATH_COST_S = 240,
  DEATH_SAFE = 1.8,
  DEATH_SPAN = 5,
  FIGHT_HEAL_AT = 0.75,
  HP_REGEN_BASE = 2,
  HP_REGEN_PER_SPI = 0.15,
  MANA_REGEN_SCALE = 1,
  REST_FOOD_SCALE = 1,
  REST_CAST_S = 2.5,
  REST_SPREAD = 0.5,
  REGEN_PAUSE_S = 5,
  GCD_S = 1.5,
  DOT_SP_SPAN_S = 15,
  SEAL_REF_SPEED_S = 2.2,
  PUSHBACK_S = 1,
  PET_HOLD = 0.85,
  ALONE_RANGED_SHARE = 0.25,
  ROOT_AWAY_S = 4,
  KIT_2H_DPS = 1.33,
  ENERGY_PER_S = 10,
  ENERGY_POOL = 100,
  CAST_REGEN_LOSS = 0.8,
  THREAT_SHARE = 0.3,
  HEAL_BURST_SHARE = 0.5,
  HEAL_HEALTH_POWER = 0.08,
  MANA_SOFTNESS = 0.5,
  FIGHT_LENGTH_S = 150,
  RAID_FIGHT_S = 300,
  TIE_MARGIN = 0.003,
  TIER_MAIN = 0.5,
  TIER_SECONDARY = 0.2,
  TIER_MINOR = 0.05,
  FASTER_SWING_S = 0.4,
  HIT_WEIGHT_SPAN = 3,
  PROC_CHANCE_PER_SPEED = 0.018,
  MECHANICAL_SHARE = 0,
  USE_SITUATIONAL = 0.7,
  EFFECT_MARK = 0.0001,
  MOUNT_SHARE = 0.15,
  STRUCK_OFF_TANK = 0.25,
  BLOCK_SHARE = 0.1,
  ABSORB_STA_S = 28,
  AP_PER_DPS = 14,
  HEALTH_PER_STA = 15,
  MANA_PER_INT = 15,
  ARMOR_CONST = 400,
  ARMOR_PER_LEVEL = 85,
  DEFENSE_PER_POINT = 0.04,
  OFFHAND_MULT = 0.5,
  DW_MISS = 19,
  CRIT_BONUS = 1,
  SPELL_CRIT_BONUS = 0.5,
  ARMOR_CAP = 0.75,
  MOB_MISS_BASE = 5,
  MOB_CRIT_BASE = 5,
  CRUSH_AT = 15,
  CRUSH_PER = 2,
  CRUSH_BASE = 15,
  CRUSH_MULT = 1.5,
  RAID_FROM = 1,
  HEAL_WINDOW_S = 2.5,
  RAID_BOSS_SWING = 2071,
  DUNGEON60_BOSS_SWING = 580,
  TRASH_SHARE = 0.1,
  BOSS_STUN_IMMUNE = 0.2,
  RAID_STUN_IMMUNE = 0.98,
  BOSS_GAP_S = 360,
  RAID_BOSS_GAP_S = 900,
  OUTDOOR_DPS = 1.2,
  DUNGEON50_DPS = 1.1,
  DUNGEON_MIX_FROM = 50,
}

-- #947: the PvP purposes' own constants, never in K: a type's table would lose to them.
DR.GearMath.K_PVP = {
  PVP_KILL_SHARE = 0.5,
  PVP_BURST_S = 10,
  PVP_FIGHT_S = 45,
  PVP_FOCUS_S = 8,
  PVP_PHYS_SHARE = 0.5,
  PVP_ENEMY_CRIT = 20,
  PVP_SPELL_MISS = 4,
  PVP_CLOTH = 3,
  PVP_LEATHER = 2,
  PVP_MAIL = 2,
  PVP_PLATE = 2,
  PVP_FC_KILL_SHARE = 0.2,
  PVP_HEAL_OTHERS = 1,
  PVP_SELF_HEAL = 0.5,
}
-- What each PvP type changes in K_PVP (docs/gear/pvp.md): a battleground nothing.
DR.GearMath.PVP_TYPES = {
  bg = {},
  duel = { PVP_BURST_S = 15, PVP_FOCUS_S = 16, PVP_HEAL_OTHERS = 0 },
  world = { PVP_KILL_SHARE = 0.4, PVP_BURST_S = 20, PVP_FIGHT_S = 60, PVP_FOCUS_S = 12, PVP_LEATHER = 3, PVP_HEAL_OTHERS = 0 },
}
-- A player by armor class: {level, health, armor}, read straight between the levels.
DR.GearMath.PVP_TARGET = {
  PVP_CLOTH = { { 5, 237, 43 }, { 15, 637, 156 }, { 25, 1052, 267 }, { 35, 1554, 326 }, { 45, 2156, 402 }, { 55, 2855, 478 },
    { 60, 3246, 516 } },
  PVP_LEATHER = { { 5, 255, 114 }, { 15, 675, 338 }, { 25, 1141, 558 }, { 35, 1706, 655 }, { 45, 2371, 787 }, { 55, 3136, 920 },
    { 60, 3556, 986 } },
  PVP_MAIL = { { 5, 264, 114 }, { 15, 686, 338 }, { 25, 1166, 558 }, { 35, 1746, 655 }, { 45, 2426, 1576 }, { 55, 3206, 1885 },
    { 60, 3633, 2040 } },
  PVP_PLATE = { { 5, 269, 385 }, { 15, 706, 706 }, { 25, 1211, 1162 }, { 35, 1816, 1348 }, { 45, 2544, 2652 }, { 55, 3421, 3283 },
    { 60, 3916, 3598 } },
}

-- Forever's 1 Dec 2026 hotfix (Kaivax): outdoor enemies deal 20% more, enemies in level 50+ dungeons 10%; raids as Classic.
function DR.GearMath.hotfix_dps(level, k, indoor)
  if not indoor then return k.OUTDOOR_DPS or 1 end
  return (k.USE_RAID < 0.5 and level >= 50) and (k.DUNGEON50_DPS or 1) or 1
end

-- #1164: the mobs on a tank: a boss alone, for TRASH_SHARE of the fighting a pack of PACK_SIZE.
function DR.GearMath.tank_mobs(k)
  local t = k.TRASH_SHARE or 0
  return t * k.PACK_SIZE + 1 - t
end

-- #1164: the share of the bosses a stun does not hold (cMaNGOS MechanicImmuneMask).
function DR.GearMath.stun_immune(k)
  return k.USE_RAID >= 0.5 and k.RAID_STUN_IMMUNE or k.BOSS_STUN_IMMUNE
end

-- #1164: in a dungeon or raid a use is pressed at each boss pull, when its cooldown came back since the last one.
function DR.GearMath.BossUse(k, purpose)
  if k.TARGET_PLAYER or not (purpose == "tank" or purpose == "heal" or purpose == "group") then return nil end
  local raid = k.USE_RAID >= 0.5
  return { boss = true, t = k.TRASH_SHARE or 0, fight = raid and k.RAID_FIGHT_S or k.FIGHT_LENGTH_S,
    gap = raid and k.RAID_BOSS_GAP_S or k.BOSS_GAP_S }
end

-- #1164: (uses a second, share of the time up) of a use with cooldown cd and buff dur; the trash share at cd apart.
function DR.GearMath.BossUp(cd, dur, b)
  if cd <= 0 then return 0, 0 end
  local n, up, at = 0, 0, 0
  while at < b.fight do n, up, at = n + 1, up + math.min(dur, b.fight - at), at + cd end
  local ready = math.min(1, b.gap / cd) * (1 - b.t) / b.fight
  return ready * n + b.t / cd, ready * up + b.t * math.min(1, dur / cd)
end

-- Running dry of mana cuts only what costs it: swings, pets, taunts and item procs go on (#558).
DR.GearMath.FREE_KINDS = { white = true, pet = true, threat_only = true }
function DR.GearMath.kept(total, free, up, k)
  return free + (total - free) * up ^ k.MANA_SOFTNESS
end

-- The share of a mob's swings that land.
function DR.GearMath.landed(sh, level, k)
  local gap = (sh.defense - level * 5) * k.DEFENSE_PER_POINT
  return math.max(0, 1 - (sh.dodge + gap + (sh.can_parry and sh.parry_base + gap or 0) + math.max(0, gap)) / 100)
end

-- The boss fight a goal is judged on: a raid boss with USE_RAID at the level-60 dungeons, else a dungeon's
function DR.GearMath.fight_s(sh, k)
  if sh.level >= k.DUNGEON60_FROM and k.USE_RAID >= 0.5 then return k.RAID_FIGHT_S end
  return k.FIGHT_LENGTH_S
end

-- Health a second the items' absorbs and heals save: a proc at its rate, a when-struck one by the mob's swings that land (#898).
function DR.GearMath.absorbed(sh, mob, k)
  local sum = sh.shield_ps or 0
  for _, e in ipairs(sh.struck or {}) do
    local row = e.struck
    if row.fight then -- #1163: the first physical hit of a fight, taken off before armor (cMaNGOS MeleeDamageBonusTaken)
      local secs = k.TARGET_PLAYER and k.PVP_FIGHT_S or DR.GearMath.fight_s(sh, k)
      sum = sum + row.abs * (1 - DR.GearMath._.armor_reduction(sh.armor, mob.level, k)) / secs * e.uptime
    else
      local weapon = e.item and e.item.weapon or (sh.weapons or {}).main
      local r = DR.GearMath.Effects.RowRate(row, e.item or {}, weapon, k, e.often, 1, mob.count / mob.swing * DR.GearMath.landed(sh, mob.level, k))
      local dur = row.dur or 0
      sum = sum + row.abs * (dur > 0 and math.min(r, 1 / dur) or r) * e.uptime
    end
  end
  return sum
end

-- #904: the chance one heal window kills the tank. The boss's swings in it each roll the table (tab, percents);
-- die(damage, health, k) prices each sum, so a crit or a crushing blow costs far more than its mean. hit: after armor.
function DR.GearMath.burst_risk(sh, tab, hit, swing_s, k, die, mob)
  local absorb = DR.GearMath.absorbed(sh, mob, k) * k.HEAL_WINDOW_S -- an item's absorb or heal, as on the mean: never most of it
  local ps = { (tab.miss or 0) + (tab.dodge or 0) + (tab.parry or 0), tab.block or 0, tab.hit or 0, tab.crit or 0, tab.crush or 0 }
  local ds = { 0, math.max(0, hit - sh.block_value), hit, hit * (1 + (k.CRIT_BONUS or 1)), hit * (k.CRUSH_MULT or 1.5) }
  local swings = k.HEAL_WINDOW_S / math.max(swing_s, 0.1)
  local whole = math.floor(swings)
  local risk, sp, sd = 0, { 1 }, { 0 }
  for n = 1, whole + 1 do
    local np, nd, c = {}, {}, 0
    for i = 1, #sp do
      for j = 1, 5 do
        if ps[j] > 0 then
          c = c + 1
          np[c], nd[c] = sp[i] * (ps[j] / 100), sd[i] + ds[j]
        end
      end
    end
    sp, sd = np, nd
    local share = (n == whole) and (1 - (swings - whole)) or (n == whole + 1) and (swings - whole) or 0
    if share > 0 then
      local sum = 0
      for i = 1, c do sum = sum + sp[i] * die(sd[i] - math.min(absorb, sd[i] * 0.8), sh.health, k) end
      risk = risk + share * sum
    end
  end
  return risk
end

