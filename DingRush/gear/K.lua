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
  GAP_S = 15,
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
  ADD_SHARE = 0.1,
  ADD_SPAN = 1.5,
  REST_SIT_S = 9,
  REST_POOL = 0.7,
  ALONE_RANGED_SHARE = 0.25,
  ROOT_AWAY_S = 4,
  KIT_2H_DPS = 1.33,
  ENERGY_PER_S = 10,
  ENERGY_POOL = 100,
  CAST_REGEN_LOSS = 0.8,
  HEAL_REGEN_LOSS_RAID = 0.95,
  HEAL_REGEN_LOSS_DUNGEON = 0.85,
  HEAL_RAID_BUFFS = 1,
  HEAL_PARTY_SHARE = 0.4,
  HEAL_POTIONS_RAID = 1,
  HEAL_POTIONS_DUNGEON = 0,
  POTION_COOLDOWN_S = 120,
  HEAL_SWING_SHARE = 0.1,
  HEAL_WISDOM_PROC = 0.4,
  THREAT_SHARE = 0.3,
  HEAL_BURST_SHARE = 0.5,
  HEAL_HEALTH_POWER = 0.08,
  MANA_SOFTNESS = 0.5,
  FIGHT_LENGTH_S = 150,
  RAID_FIGHT_S = 300,
  TIE_MARGIN = 0.003,
  TIE_SHARE = 0.1,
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
  GROUP_PARRY_SHARE = 0,
  BOSS_PARRY = 16.5,
  MOB_RESIST_SHARE = 0.05,
  VULNERABLE_RATE = 0.5,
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
  PVP_RUN_S = 34, -- #1198: seconds on foot of a fight and its gap; keeps 8% run speed at its PvP worth
  PVP_FC_RUN_S = 90, -- a flag carrier runs the flag home on foot
  PVP_TARGET_RES = 14, -- #1276: Mark of the Wild gives 27 at 60 (client), on half of the players (assumed)
}
-- What each PvP type changes in K_PVP (docs/gear/pvp.md): a battleground nothing.
DR.GearMath.PVP_TYPES = {
  bg = {},
  duel = { PVP_BURST_S = 15, PVP_FOCUS_S = 16, PVP_HEAL_OTHERS = 0, PVP_RUN_S = 35, PVP_TARGET_RES = 5 },
  world = { PVP_KILL_SHARE = 0.4, PVP_BURST_S = 20, PVP_FIGHT_S = 60, PVP_FOCUS_S = 12, PVP_LEATHER = 3, PVP_HEAL_OTHERS = 0,
    PVP_RUN_S = 60, PVP_TARGET_RES = 5 },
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

-- #1203: seconds one player of `who` moves in a kill, the mean of the bosses of a kind whose move is known (BossData.lua)
local moveMean = {}
function DR.GearMath.move_s(kind, who)
  local key = kind .. who
  if moveMean[key] then return moveMean[key] end
  local sum, n = 0, 0
  for _, b in ipairs(DR.GearBossData or {}) do
    if b.kind == kind and b.move_s then
      sum, n = sum + ((b.move_who[who] or b.move_who.all) and b.move_s or 0), n + 1
    end
  end
  moveMean[key] = n > 0 and sum / n or 0
  return moveMean[key]
end

-- #1203: the goal's share run speed gives back in boss fights: of the seconds moving, those it saves become fighting.
-- Trash (TRASH_SHARE) has no moves in the data. A group role moves as the mean of melee and ranged (no range in the model).
local MOVE_WHO = { tank = { "tank" }, heal = { "ranged" }, group = { "melee", "ranged" } }
function DR.GearMath.moving(sh, k, purpose)
  local r, who = sh.run_speed or 0, MOVE_WHO[purpose]
  if r <= 0 or not who or k.TARGET_PLAYER then return 1 end
  local fight = DR.GearMath.fight_s(sh, k)
  local kind = fight == k.RAID_FIGHT_S and k.USE_RAID >= 0.5 and "raid" or "dungeon" -- as fight_s picks it
  local m = 0
  for _, w in ipairs(who) do m = m + DR.GearMath.move_s(kind, w) / #who end
  if m <= 0 then return 1 + (k.EFFECT_MARK or 0) end -- the data says no moving: the mark (#1086)
  m = math.min(m, fight / 2)
  return 1 + (1 - (k.TRASH_SHARE or 0)) * (m - m / (1 + r)) / (fight - m)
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

-- #1202: the bosses' mean school shares, per kind (gear/BossData.lua); a boss with unknown schools is left out
local bossMix = {}
function DR.GearMath.BossSchools(kind)
  if bossMix[kind] then return bossMix[kind] end
  local sum, n = {}, 0
  for _, b in pairs(DR.GearBossData or {}) do
    if b.kind == kind and b.schools then
      n = n + 1
      for s, v in pairs(b.schools) do sum[s] = (sum[s] or 0) + v end
    end
  end
  for s, v in pairs(sum) do sum[s] = v / math.max(n, 1) end
  bossMix[kind] = sum
  return sum
end

-- #1202: the share of the judged boss fight's damage that lands through sh.res: the open raids' known bosses with USE_RAID
-- at 60, else the level 55-60 dungeons' (from level 50 they stand in); under 50 no boss is known: 1, the mark prices it.
-- spells: the spells' damage alone (a healer: the boss's melee is on the tank, a named estimate)
function DR.GearMath.school_taken(sh, level, k, spells)
  if not sh.res or (sh.level or 0) < 50 then return 1 end
  local mix = DR.GearMath.BossSchools((sh.level >= k.DUNGEON60_FROM and k.USE_RAID >= 0.5) and "raid" or "dungeon")
  local all = spells and 1 - (mix.physical or 0) or 1
  if all <= 0 then return 1 end
  return 1 - DR.GearMath.resisted(sh, level, mix) / all
end

-- Health a second the items' absorbs and heals save: a proc at its rate, a when-struck one by the mob's swings that land (#898).
function DR.GearMath.absorbed(sh, mob, k)
  local sum = sh.shield_ps or 0
  for _, e in ipairs(sh.struck or {}) do
    local row = e.struck
    if row.fight then -- #1163: the first physical hit of a fight, taken off before armor (cMaNGOS MeleeDamageBonusTaken)
      local secs = k.TARGET_PLAYER and k.PVP_FIGHT_S or DR.GearMath.fight_s(sh, k)
      sum = sum + row.abs * (1 - DR.GearMath._.armor_reduction(sh.armor, mob.level, k)) / secs * e.uptime
    elseif row.blow then -- #1205: so much less a physical blow, before armor: the struck rate's blows that land
      sum = sum + row.blow * e.blows * DR.GearMath.landed(sh, mob.level, k)
        * (1 - DR.GearMath._.armor_reduction(sh.armor, mob.level, k)) * e.uptime
    else
      local weapon = e.item and e.item.weapon or (sh.weapons or {}).main
      local r = DR.GearMath.Effects.RowRate(row, e.item or {}, weapon, k, e.often, 1, mob.count / mob.swing * DR.GearMath.landed(sh, mob.level, k),
        sh.weapons and sh.weapons.ranged and tonumber(sh.weapons.ranged.speed))
      local dur = row.dur or 0
      sum = sum + row.abs * (dur > 0 and math.min(r, 1 / dur) or r) * e.uptime
    end
  end
  return sum
end

-- #1200: the share of a mob's damage the resistances (sh.res, by school) take off: each school's share of the mob's damage
-- (shares; nil: questing mobs by level, gear/MobSchools.lua) x its mean resisted part, 0.75 x R / (5 x mob level), at most 75%.
local MAGIC = { "fire", "nature", "frost", "shadow", "arcane" } -- holy is never resisted
function DR.GearMath.resisted(sh, level, shares)
  local res = sh.res
  if not res then return 0 end
  if not shares then
    for _, band in ipairs(DR.GearMobSchools or {}) do
      shares = band
      if level <= band.to then break end
    end
  end
  local sum = 0
  for _, s in ipairs(MAGIC) do
    local r, w = res[s] or 0, shares and shares[s] or 0
    if r > 0 and w > 0 then sum = sum + w * math.min(0.75, 0.75 * r / (5 * math.max(level, 1))) end
  end
  return sum
end

-- #1276: a point of expertise is 1% off the target's dodge and 1% off its parry, melee alone (client: "Reduces chance to be
-- Dodged or Parried by 1.0%"). #1283: a damage dealer in a group stands behind the mob, with or without expertise: no parry, no
-- block (GROUP_PARRY_SHARE of the swings from the front). {percent, share from the front}, or nil when neither changes the table.
function DR.GearMath.Expertise(sh, purpose, k)
  local n = math.max(0, sh.expertise or 0)
  local front = purpose == "group" and not k.TARGET_PLAYER and k.GROUP_PARRY_SHARE or 1
  if n <= 0 and front == 1 then return nil end
  return { n, front }
end

-- #1276: what spell piercing makes of a spell's damage: 0.75 / (5 x level) a point of resistance it takes off, and VULNERABLE_RATE
-- of that under 0 on a creature (client: PaperDollFrame_SetSpellPenetration). A player's resistance stops at 0.
function DR.GearMath.pierced(sh, school, k)
  local pen = sh.spell_pen or 0
  if pen <= 0 or school == "holy" then return 1 end
  local level = math.max(sh.level, 1)
  if k.TARGET_PLAYER then return 1 + 0.75 * math.min(pen, k.PVP_TARGET_RES * level / 60) / (5 * level) end
  return 1 + math.min(0.75, 0.75 * pen / (5 * level)) * (k.MOB_RESIST_SHARE + (1 - k.MOB_RESIST_SHARE) * k.VULNERABLE_RATE)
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

