-- Gear model goals (#383): rest, fight healing, the kill cycle and each purpose's goal function.
local _, DR = ...
local M = DR.GearMath
local G = M._
local max, min, sqrt = math.max, math.min, math.sqrt
local on, mob_hp, spirit_regen, food_rate = G.on, G.mob_hp, G.spirit_regen, G.food_rate
local incoming, one_mob, fight_levels, armor_reduction = G.incoming, G.one_mob, G.fight_levels, G.armor_reduction
local cycle_s

-- #1128: one part of a goal for GearMath.Explain: what it counts is its power in the goal (nil: a share of another part)
-- fact (#1310): a number beside the goal's parts, which counts nothing
local function term(out, id, value, unit, counts, of, fact)
  out[#out + 1] = { id = id, value = value, unit = unit, counts = counts, of = of, fact = fact }
end
G.term = term

-- #1310: a healer's mana in the game's unit, all casting (what a cast-regen talent keeps) and 5 s after the last cast
function G.mp5_terms(out, sh, k)
  local spirit = spirit_regen(sh, k) * 5
  term(out, "mp5_cast", sh.mp5 + spirit * (sh.cast_regen or 0), "mp5", nil, nil, true)
  term(out, "mp5_idle", sh.mp5 + spirit, "mp5", nil, nil, true)
end

local function hp_regen(sh, k)
  return max(0.5, k.HP_REGEN_BASE + sh.spi * k.HP_REGEN_PER_SPI)
end

local function mana_regen(sh, k)
  return sh.mp5 / 5 + spirit_regen(sh, k)
end

-- E[(X - cut)+] for X ~ N(mean, sd), the normal share by Abramowitz-Stegun 26.2.17 (#430).
local function over(mean, sd, cut)
  if sd <= 1e-9 then return max(0, mean - cut) end
  local z = (mean - cut) / sd
  local pdf = math.exp(-0.5 * z * z) / sqrt(2 * math.pi)
  local t = 1 / (1 + 0.2316419 * math.abs(z))
  local tail = pdf * t * (0.319381530 + t * (-0.356563782 + t * (1.781477937 + t * (-1.821255978 + t * 1.330274429))))
  return (mean - cut) * (z >= 0 and 1 - tail or tail) + sd * pdf
end

-- What the time to the next mob (GAP_S) leaves of a pull's health and mana spent.
local function unwalked(sh, k, lost, spent)
  local gap = k.GAP_S
  return lost - hp_regen(sh, k) * gap,
    max(0, spent - (sh.mp5 / 5 * gap + spirit_regen(sh, k) * max(0, gap - k.REGEN_PAUSE_S)))
end

-- #1470: mana that comes back in the fight: mp5, and spirit's while no paid cast fell in the last REGEN_PAUSE_S, the casts
-- falling at random. mana_each: one cast's mana; healing: the share of its heals the fight casts.
local function fight_mana(sh, br, k, ttk, healing)
  local casts = 0
  for _, r in ipairs(br.abilities) do
    if r.mps > 0 and (r.mana_each or 0) > 0 then casts = casts + r.mps / r.mana_each * (r.hps > 0 and healing or 1) end
  end
  return ttk * (sh.mp5 / 5 + spirit_regen(sh, k) * math.exp(-k.REGEN_PAUSE_S * casts))
end

-- Eat and drink at the level's vendor rate, or heal with the spec's own heal and drink it back (#430).
-- Eating runs beside drinking: health costs time past the drink, q a second; a pull's damage spreads (REST_SPREAD).
local function rest(sh, br, k, lost, spent)
  local hpR, manaR = hp_regen(sh, k), mana_regen(sh, k)
  local missing
  missing, spent = unwalked(sh, k, lost, spent)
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
  return sat + q * over(missing / eat, (k.REST_SPREAD or 0) * lost / eat, sat)
end

-- #898: a warlock turns health into mana (Life Tap, a GCD a cast) and eats it back: of TAP_STEPS + 1 shares of
-- the spent mana tapped, the one that sits the least.
local TAP_STEPS = 4
local function tapped(sh, br, k, lost, spent)
  local ratio, each = (br.tap or {})[1] or 0, (br.tap or {})[2] or 0
  local best = rest(sh, br, k, lost, spent)
  if ratio <= 0 or each <= 0 or spent <= 0 then return best end
  for i = 1, TAP_STEPS do
    local x = spent * i / TAP_STEPS / ratio -- health tapped
    best = min(best, rest(sh, br, k, lost + x, spent - x * ratio) + x / each * k.GCD_S)
  end
  return best
end

-- #430: the in-fight heal heals only what a pull puts past FIGHT_HEAL_AT of health, up to what it can do; its mana
-- follows what it healed. Free heals (procs) first. #1469: its casts take time too (casting), as the heal after the fight does;
-- free of time, a smaller health pool rested less than a bigger one.
local function fight_heal(sh, br, k, ttk, taken)
  local free, hps, mps, casting = 0, 0, 0, 0
  for _, r in ipairs(br.abilities) do
    if r.hps > 0 and on(r.mps) then
      hps, mps = hps + r.hps, mps + r.mps
      if (r.each or 0) > 0 then casting = casting + r.hps / r.each * (on(r.cast_s) and r.cast_s or k.REST_CAST_S) end
    elseif r.hps > 0 then free = free + r.hps end
  end
  local left = max(0, taken - free * ttk)
  local can = hps * ttk
  local healed = max(0, min(can, over(left, k.REST_SPREAD * left, k.FIGHT_HEAL_AT * sh.health)))
  return left, healed, hps > 0 and mps / hps * healed or 0, mps, can, hps > 0 and casting / hps * healed or 0
end

-- #430: a pull kills with chance 0.5 (taken/cut)^DEATH_SPAN past cut, the fat tail counted once.
local function death_chance(taken, cut, k, span)
  if taken <= 0 then return 0 end
  span = span or k.DEATH_SPAN
  local x = taken / max(cut, 1)
  if x <= 1 then return 0.5 * x ^ span end
  return 1 - 0.5 * x ^ -span
end

-- #1422: the death risk of a pull. In ADD_SHARE of them a second mob joins: the pet holds one of the two, the other hits
-- until both are dead. raw: a mob's damage a second before the pet's share; can: what the fight's heals give in one ttk.
local function pull_risk(sh, br, k, left, raw, ttk, can)
  local cut = k.DEATH_SAFE * sh.health
  local one, share = death_chance(left, cut + can, k), k.ADD_SHARE or 0
  if share <= 0 then return one end
  return (1 - share) * one + share * death_chance(left + raw * 2 * ttk, cut + 2 * can, k, k.ADD_SPAN)
end

-- #1422: stops to eat or drink a kill, REST_SIT_S each beside the meal; a bigger pool makes them fewer. The gap regrows the same
-- share of the wounds (left) whether the fight healed some or not (#1469), so more health is never more stops. A spec with a heal
-- may heal the wounds left and stop only to drink (#1470).
local function stops(sh, br, k, left, healed, spent)
  local still, dry = unwalked(sh, k, left, spent)
  local wounds = left > 0 and (left - healed) * over(still, k.REST_SPREAD * left, 0) / left or 0
  local n = max(wounds / max(sh.health, 1), dry / max(sh.mana, 1))
  if wounds > 0 then
    for _, r in ipairs(br.abilities) do
      if r.hps > 0 and r.mps > 0 and (r.each or 0) > 0 then
        local _, drier = unwalked(sh, k, left, spent + wounds * r.mps / r.hps)
        n = min(n, drier / max(sh.mana, 1))
      end
    end
  end
  return n / (k.REST_POOL or 1)
end

-- The kill cycle's seconds (and deaths an hour): kill, walk, rest and the death risk's share. out: a table for the parts.
cycle_s = function(sh, br, k, out)
  local hp = mob_hp(sh.level, k)
  local dps = max(br.dps, 0.05)
  local ttk = hp / dps
  local raw = incoming(sh, one_mob(sh.level, k, false, 1, false), k)
  raw = raw * (1 - M.resisted(sh, sh.level)) -- the mobs' spells the resistances take off (#1200)
  local inc = raw * (1 - (br.pet_hold or 0)) -- the pet's share (#569)
  local taken = inc * max(0, ttk - (br.away_s or 0)) -- no hits while the mob runs in or is rooted (#591)
  local left, healed, healMana, healMps, can, casting = fight_heal(sh, br, k, ttk, taken)
  local spent = max(0, (br.mps - healMps) * ttk + healMana - fight_mana(sh, br, k, ttk, can > 0 and healed / can or 0))
  local rests = stops(sh, br, k, left, healed, spent)
  local sat = casting + tapped(sh, br, k, left - healed, spent) + rests * (k.REST_SIT_S or 0)
  local risk = pull_risk(sh, br, k, left, raw, ttk, can)
  local walk = k.GAP_S - k.TRAVEL_S * (1 - 1 / (1 + (sh.run_speed or 0))) -- run speed shortens the walked part of the gap
  local mount = sh.mount_speed or 0 -- a faster mount shortens the mounted share of the cycle (#693)
  local cycle = (ttk + walk + sat + risk * k.DEATH_COST_S) * (1 - (k.MOUNT_SHARE or 0) * mount / (1 + mount))
  if out then
    out.ttk, out.walk, out.rest, out.death, out.healed, out.lost = ttk, walk, sat, risk * k.DEATH_COST_S, healed, left - healed
    out.stops = rests -- a kill, for the check against the recordings (#1470)
    out.cycle, out.deaths_h = cycle, risk * 3600 / max(cycle, 0.05)
  end
  return cycle, risk * 3600 / max(cycle, 0.05)
end

local function goal_leveling(sh, br, k, sources, out)
  sources.classic, sources.assumed = true, true
  if not out then return 3600 / max(cycle_s(sh, br, k), 0.05) end
  local c = {}
  local cycle = cycle_s(sh, br, k, c)
  term(out, "cycle", max(cycle, 0.05), "s", -1)
  for _, id in ipairs({ "ttk", "walk", "rest", "death" }) do term(out, id, c[id], "s", nil, "cycle") end
  term(out, "mount", cycle - (c.ttk + c.walk + c.rest + c.death), "s", nil, "cycle")
  return 3600 / max(cycle, 0.05)
end

local function alive(sh, mob, k)
  return sh.health / max(incoming(sh, mob, k), 0.05)
end

-- #904: the boss term of the tank goal: health over the DEATH_SPAN-power mean of a heal window's damage, in
-- seconds (the plain mean is alive), so a crit or a crushing blow weighs by its size; cMaNGOS's swing from level 60.
local function safe(sh, mob, k)
  local GT = DR.GearTable
  local tab = GT and GT.Mob and GT.Mob(sh, mob.level, k) or { hit = 100 }
  local raw = mob.dps * mob.swing -- under level 60 the model's estimate: the raid priority starts at level 1
  if mob.level >= 63 and k.USE_RAID >= 0.5 then raw = k.RAID_BOSS_SWING elseif mob.level >= 60 then raw = k.DUNGEON60_BOSS_SWING * (k.DUNGEON50_DPS or 1) end
  local hit = raw * (1 - armor_reduction(sh.armor, mob.level, k)) * (sh.self_taken or 1) * (sh.stopped_boss or sh.stopped or 1)
  hit = hit * M.school_taken(sh, mob.level, k) -- #1202: the bosses' spell schools through resistance
  local risk = max(M.burst_risk(sh, tab, hit, mob.swing, k, death_chance, mob), 1e-12)
  return k.HEAL_WINDOW_S * (0.5 / risk) ^ (1 / k.DEATH_SPAN), hit, tab
end

-- #1128: a mob's attack table as Explain shows it
local function swing_table(tab)
  return { miss = tab.miss or 0, dodge = tab.dodge or 0, parry = tab.parry or 0, block = tab.block or 0,
    crit = tab.crit or 0, crush = tab.crush or 0, hit = tab.hit or 0 }
end

-- A long fight: casting stops CAST_REGEN_LOSS of the spirit regeneration; cast_regen talents keep a share.
local function fight_regen(sh, k)
  local lost = k.CAST_REGEN_LOSS * (1 - (sh.cast_regen or 0))
  return sh.mp5 / 5 + spirit_regen(sh, k) * (1 - lost)
end

local fight_s = M.fight_s -- the boss fight the mana must last (gear/K.lua)

-- have: a healer's mana for the fight (gear/HealMana.lua); a tank and a damage dealer count their own alone
local function uptime(sh, br, k, have)
  if br.tap and (br.tap[1] or 0) > 0 then return 1 end -- Life Tap: in a group the healers pay the health (#898)
  local secs = fight_s(sh, k)
  local need = br.mps * secs
  if need <= 0 then return 1 end
  have = have or sh.mana + fight_regen(sh, k) * secs
  return min(1, max(0, have / need))
end

-- #896/#1196: a tank's mana pays the best threat per mana first, the last row in part (linear: continuous in the stats);
-- the funded share of the paid threat is then cut as a whole, as kept does.
local function funded_tps(sh, br, k)
  if not br.abilities or (br.tap and (br.tap[1] or 0) > 0) then
    return M.kept(br.tps, br.tps_free or 0, uptime(sh, br, k), k)
  end
  local secs = fight_s(sh, k)
  local left = sh.mana + fight_regen(sh, k) * secs
  local free, paid, all, funded = br.tps_free or 0, {}, 0, 0
  for _, r in ipairs(br.abilities) do
    if not r.free and r.threat > 0 then paid[#paid + 1], all = r, all + r.threat end
  end
  if all <= 0 then return free end
  table.sort(paid, function(a, b) return a.threat / max(a.mps, 1e-9) > b.threat / max(b.mps, 1e-9) end)
  for _, r in ipairs(paid) do
    local need = r.mps * secs
    funded = funded + r.threat * (need <= 0 and 1 or min(1, max(0, left / need)))
    left = max(0, left - need)
  end
  return M.kept(free + all, free, funded / all, k)
end

local function goal_tank(sh, br, k, sources, out)
  sources.assumed, sources.classic = true, true
  local a = min(max(k.THREAT_SHARE, 0), 1)
  local tps = max(funded_tps(sh, br, k), 0.05)
  local packL, bossL = fight_levels(sh.level, k)
  local packMob, bossMob = one_mob(packL, k, true, k.PACK_SIZE, false), one_mob(bossL, k, false, 1, true)
  local pack = alive(sh, packMob, k)
  local boss, hit, tab = safe(sh, bossMob, k)
  local t = min(max(k.TRASH_SHARE or 0, 0), 1) -- #1164: boss fights first
  local span = max(pack, 0.05) ^ t * max(boss, 0.05) ^ (1 - t)
  if out then
    term(out, "threat", tps, "threat_s", a)
    term(out, "pack_alive", max(pack, 0.05), "s", (1 - a) * t)
    term(out, "boss_safe", max(boss, 0.05), "s", (1 - a) * (1 - t))
    local GT = DR.GearTable
    out.swings = { health = sh.health,
      pack = { level = packMob.level, table = swing_table(GT.Mob(sh, packMob.level, k)), dps_taken = incoming(sh, packMob, k) },
      boss = { level = bossMob.level, table = swing_table(tab), hit = hit, blocked = max(0, hit - sh.block_value),
        crit = hit * (1 + (k.CRIT_BONUS or 1)), crush = hit * (k.CRUSH_MULT or 1.5) } }
  end
  local moving = M.moving(sh, k, "tank") -- #1203: the threat of the seconds run speed saves
  if out and moving ~= 1 then term(out, "moving", moving, "x", a) end
  return ((tps * moving) ^ a) * (span ^ (1 - a))
end

local function goal_group(sh, br, k, sources, out)
  sources.assumed = true
  local dps = M.kept(br.dps, br.dps_free or 0, uptime(sh, br, k), k)
  local moving = M.moving(sh, k, "group") -- #1203
  if out then
    term(out, "dps_paid", dps, "dmg_s", 1)
    if moving ~= 1 then term(out, "moving", moving, "x", 1) end
  end
  return dps * moving
end

local function goal_heal(sh, br, k, sources, out)
  sources.assumed = true
  local a = min(max(k.HEAL_BURST_SHARE, 0), 1)
  local burst = max(br.hps, 0.05)
  local sustained = max(burst * uptime(sh, br, k, G.heal_mana(sh, k, fight_s(sh, k))), 0.05)
  local health = max(sh.health, 1)
  if (k.TARGET_PLAYER or 0) < 0.5 then -- #1202: health against the boss's spells, through resistance
    health = health / max(M.school_taken(sh, select(2, fight_levels(sh.level, k)), k, true), 0.25)
  end
  if out then
    term(out, "hps", burst, "heal_s", a)
    term(out, "hps_paid", sustained, "heal_s", 1 - a)
    term(out, "health", health, "hp", k.HEAL_HEALTH_POWER)
    G.mp5_terms(out, sh, k)
  end
  local moving = M.moving(sh, k, "heal") -- #1203: both healing terms gain the seconds run speed saves
  if out and moving ~= 1 then term(out, "moving", moving, "x", 1) end
  return (burst ^ a) * (sustained ^ (1 - a)) * moving * (health ^ k.HEAL_HEALTH_POWER)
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
  local _, boss = fight_levels(level, k)
  if purpose == "group" then return boss end
  if purpose == "tank" then return boss end -- #1164: the threat that counts is on the boss
  return level
end


G.purpose, G.target, G.goals, G.cycle_s, G.fight_regen = purpose_of, target_of, GOALS, cycle_s, fight_regen
