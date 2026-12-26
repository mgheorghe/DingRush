-- Gear model PvP purposes (#947): the target and the attackers are players of the character's level.
-- docs/gear/pvp.md explains the model; the constants are K_PVP, PVP_TYPES and PVP_TARGET in gear/K.lua.
local _, DR = ...
local M = DR.GearMath
local G = M._
local max, min, pairs, ipairs = math.max, math.min, pairs, ipairs
local armor_reduction, mob_factor, fight_regen, on = G.armor_reduction, G.mob_factor, G.fight_regen, G.on

local P = { PURPOSES = { pvp = true, pvp_heal = true, pvp_fc = true } }
G.Pvp = P
local USES = { pvp = "group", pvp_heal = "heal", pvp_fc = "group" } -- whose `uses` the abilities take: there are no PvP ones
local CLASSES = { "PVP_CLOTH", "PVP_LEATHER", "PVP_MAIL", "PVP_PLATE" }

-- The PvP type's name, "bg" for nil; an unknown one is refused.
function M.PvpType(name)
  if name == nil then return "bg" end
  if not M.PVP_TYPES[name] then error("no PvP type " .. tostring(name)) end
  return name
end

function P.purpose_for(role, pvpType)
  local kind = M.PvpType(pvpType)
  if role == "healer" then return "pvp_heal" end
  return role == "tank" and kind == "bg" and "pvp_fc" or "pvp"
end

-- A new k over the caller's, which it never changes: the caller's PvP values, else the type's, else K_PVP's.
function P.k_for(k, pvpType)
  local out, over = {}, M.PVP_TYPES[M.PvpType(pvpType)]
  for name, v in pairs(M.K_PVP) do out[name] = k[name] or over[name] or v end
  out.MOB_CRIT_BASE, out.TARGET_PLAYER = out.PVP_ENEMY_CRIT, 1
  out.PVP_TYPE, out.UTILITY = M.PvpType(pvpType), {} -- this run's worn effects that are no stat (#949, Effects.lua)
  return setmetatable(out, { __index = k })
end

function P.ctx(ctx, pvpType)
  return { k = P.k_for(G.kn(ctx), pvpType), spec = ctx.spec, talents = ctx.talents, builds = ctx.builds, wear = ctx.wear }
end

local function heals_others(k)
  return k.PVP_HEAL_OTHERS >= 0.5
end

-- No row has "solo" uses, so a healing spec alone takes each ability by its cast, cooldown or duration.
function P.uses(purpose, k)
  return purpose == "pvp_heal" and not heals_others(k) and "solo" or USES[purpose]
end

local function at(rows, level)
  local lo = rows[1]
  for _, row in ipairs(rows) do
    if level <= row[1] then
      local part = row[1] > lo[1] and (level - lo[1]) / (row[1] - lo[1]) or 0
      return lo[2] + (row[2] - lo[2]) * part, lo[3] + (row[3] - lo[3]) * part
    end
    lo = row
  end
  return lo[2], lo[3]
end

-- health, armor of the typical enemy player: the armor classes by their shares. Run keeps them as k.TARGET_*.
function P.target(level, k)
  local total, health, armor = 0, 0, 0
  for _, name in ipairs(CLASSES) do
    local h, a = at(M.PVP_TARGET[name], level)
    total, health, armor = total + k[name], health + h * k[name], armor + a * k[name]
  end
  return health / total, armor / total
end

-- The physical part of the focus on the character, as the mob mob_factor and the blocks read.
function P.foe(sh, k)
  local dps = k.TARGET_HEALTH / max(k.PVP_FOCUS_S, 0.1)
  return { dps = dps * k.PVP_PHYS_SHARE, spell_dps = dps * (1 - k.PVP_PHYS_SHARE), count = 1, swing = k.MOB_SWING_S,
    level = sh.level }
end

-- The spell half of the focus by school (#1199): each attacker class's spells, weighted by its armor class's share and
-- by how much of its damage is spells. Assumed from each class's main damage spells; holy can't be resisted.
P.SCHOOLS = {
  MAGE = { "PVP_CLOTH", 1, frost = 0.7, fire = 0.3 }, -- Frostbolt, Fire Blast
  WARLOCK = { "PVP_CLOTH", 1, shadow = 0.8, fire = 0.2 }, -- Shadow Bolt, Corruption, Curse of Agony; Immolate
  PRIEST = { "PVP_CLOTH", 1, shadow = 0.8, holy = 0.2 }, -- Mind Blast, Shadow Word: Pain, Mind Flay; Smite
  DRUID = { "PVP_LEATHER", 0.6, nature = 0.5, arcane = 0.5 }, -- Wrath, Insect Swarm; Starfire, Moonfire
  ROGUE = { "PVP_LEATHER", 0.2, nature = 1 }, -- poisons
  SHAMAN = { "PVP_MAIL", 0.6, nature = 0.7, frost = 0.2, fire = 0.1 }, -- Lightning Bolt, Earth Shock; Frost Shock; Flame Shock
  HUNTER = { "PVP_MAIL", 0.2, nature = 0.5, arcane = 0.5 }, -- Serpent Sting; Arcane Shot
  PALADIN = { "PVP_PLATE", 0.3, holy = 1 }, -- seals, Judgement, Exorcism
  WARRIOR = { "PVP_PLATE", 0 },
}
local PER_ARMOR = {}
for _, row in pairs(P.SCHOOLS) do PER_ARMOR[row[1]] = (PER_ARMOR[row[1]] or 0) + 1 end

-- {school = share} of the spell half of the focus, for k's armor class shares.
function P.mix(k)
  local out, total = {}, 0
  for _, row in pairs(P.SCHOOLS) do
    local w = max(k[row[1]] or 0, 0) / PER_ARMOR[row[1]] * row[2]
    total = total + w
    for school, part in pairs(row) do
      if type(school) == "string" then out[school] = (out[school] or 0) + w * part end
    end
  end
  for school, n in pairs(out) do out[school] = total > 0 and n / total or 0 end
  return out
end

local MIXES = setmetatable({}, { __mode = "k" }) -- by run k: a run's armor shares don't change
-- The share of the spell half that gets through the sheet's resistances (GearMath.resisted, #1200); casters of the
-- character's level. Holy stays out of the shares: no resistance lowers it, All Resistances included.
function P.unresisted(sh, k)
  local shares = MIXES[k]
  if not shares then
    shares = P.mix(k)
    shares.holy = nil
    MIXES[k] = shares
  end
  return 1 - M.resisted(sh, sh.level, shares)
end

local function incoming(sh, k)
  local mob = P.foe(sh, k)
  local taken = mob.dps * mob_factor(sh, mob, k) * (1 - armor_reduction(sh.armor, mob.level, k))
  taken = taken * (sh.stopped or 1) -- a swing slowed or stunned; a slow does not touch a cast
  taken = taken + mob.spell_dps * (1 - k.PVP_SPELL_MISS / 100) * (1 + k.PVP_ENEMY_CRIT / 100 * k.SPELL_CRIT_BONUS)
    * P.unresisted(sh, k)
  taken = taken * (sh.self_taken or 1)
  taken = taken - min(M.absorbed(sh, mob, k), taken * 0.8)
  return max(taken, 0.05)
end

-- Uses a second of an ability that waits for a cooldown; nil for a cast, a DoT or a finisher's energy.
function P.ready(ab, per)
  local waits = on(ab.cooldown) and ab.cast ~= "rank" and not on(ab.dot_s)
  if waits and per > 0 and (ab.open ~= nil or not ab.energy) then return per end
end

-- The burst window starts ready: the full energy pool, and each cooldown lands at least once. The mana stays the steady rate.
function P.opening(rows, meta, k)
  local secs, pool = max(k.PVP_BURST_S, 0.1), k.ENERGY_POOL
  for _, m in ipairs(meta) do pool = pool - (m.open or 0) end
  pool = max(pool, 0)
  for i, m in ipairs(meta) do
    local f = 1
    if m.energy and not m.open then f = 1 + pool / (k.ENERGY_PER_S * secs)
    elseif m.ready then f = max(1, 1 / (m.ready * secs)) end
    rows[i].dps, rows[i].threat = rows[i].dps * f, rows[i].threat * f
  end
end

-- The share of the fight the mana lasts. Life Tap does not help: the focus takes the tapped health.
local function uptime(sh, mps, k)
  local need = mps * k.PVP_FIGHT_S
  if need <= 0 then return 1 end
  return min(1, max(0, (sh.mana + fight_regen(sh, k) * k.PVP_FIGHT_S) / need))
end

-- A healing spec on its own, a second: damage that costs no mana, all its damage, healing on itself, mana.
local function alone(br, k)
  local part, n, hps, heal_mps = min(max(k.PVP_SELF_HEAL, 0), 1), 0, 0, 0
  for _, r in ipairs(br.abilities) do -- its heals, each as if cast back to back: it casts one at a time
    if (r.each or 0) > 0 then n, hps, heal_mps = n + 1, hps + r.hps, heal_mps + r.mps end
  end
  local free = br.dps_free or 0
  n = max(n, 1)
  return free, free + (br.dps - free) * (1 - part), (hps / n + br.hps - hps) * part,
    heal_mps / n * part + (br.mps - heal_mps) * (1 - part)
end

-- The goal's two numbers (the burst and the seconds alive), and the burst over the target's health.
function P.parts(sh, br, k, purpose)
  local free, total, healed, mps = br.dps_free or 0, br.dps, 0, br.mps
  if purpose == "pvp_heal" then
    if heals_others(k) then free, total = 0, br.hps else free, total, healed, mps = alone(br, k) end
  end
  local up = uptime(sh, mps, k) ^ k.MANA_SOFTNESS
  local burst = max(free + (total - free) * up, 0.05) * k.PVP_BURST_S
  local taken = incoming(sh, k)
  local alive = sh.health / taken
  alive = alive + alive * healed * up / taken -- what it heals while its health lasts, once
  return { burst = burst, alive = alive, target_health = k.TARGET_HEALTH, target_armor = k.TARGET_ARMOR,
    kill = burst / k.TARGET_HEALTH }
end

-- #1198: run speed shortens the seconds on foot of a fight and the gap after it (gap_s); a slow lengthens them.
function P.run(sh, k, purpose)
  local s = max(sh.run_speed or 0, -0.9)
  if s == 0 then return 1 end
  local cycle = k.PVP_FIGHT_S + (DR.GearPvPData and DR.GearPvPData.gap_s[k.PVP_TYPE] or 0)
  local foot = min(purpose == "pvp_fc" and k.PVP_FC_RUN_S or k.PVP_RUN_S, cycle)
  return cycle / (cycle - foot * s / (1 + s))
end

local function goal(purpose, share)
  return function(sh, br, k, sources, out)
    sources.classic, sources.assumed = true, true
    local a, got = min(max(k[share], 0), 1), P.parts(sh, br, k, purpose)
    got.utility, got.run = M.Effects.Utility(k), P.run(sh, k, purpose)
    if out then -- #1128: Explain's parts
      G.term(out, "burst", got.burst, "dmg", a)
      G.term(out, "kill", got.kill, "share", nil, "burst")
      G.term(out, "alive_focus", got.alive, "s", 1 - a)
      G.term(out, "utility", 1 + got.utility, "x", 1)
      G.term(out, "run", got.run, "x", 1)
      if purpose == "pvp_heal" then G.mp5_terms(out, sh, k) end
    end
    return got.burst ^ a * got.alive ^ (1 - a) * (1 + got.utility) * got.run, got
  end
end
G.goals.pvp = goal("pvp", "PVP_KILL_SHARE")
G.goals.pvp_heal = goal("pvp_heal", "PVP_KILL_SHARE")
G.goals.pvp_fc = goal("pvp_fc", "PVP_FC_KILL_SHARE")

-- The hit caps against a player of the character's level: {id, mob, more, need, src} rows.
function M.PvpCaps(sh)
  local GT, level = DR.GearTable, sh.level
  local melee = GT.MeleeHitCap(level, level, G.weapon_skill(sh, (sh.weapons or {}).main))
  local spell = GT.SpellHitCap(level, level)
  return { { id = "melee_hit", mob = level, need = melee, more = max(0, melee - sh.hit), src = "classic" },
    { id = "spell_hit", mob = level, need = spell, more = max(0, spell - sh.spell_hit), src = "classic" } }
end
