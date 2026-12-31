-- The attack-table caps (#393). The numbers are the Classic table.
-- Which taunt rolls spell hit is from SpellCategories on Forever build 1.60.1.71619, not a guess.
-- The Gear page reads Lines at show time. Caps() is the same math on a sheet the tests pass in.
local _, DR = ...

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local GT = {}
DR.GearTable = GT

-- Taunts whose defense type is magic on that build. Mocking Blow is melee, so it is not here.
local TAUNT = {
  PALADIN = "Judgement of Fury (spell 20232)",
  WARRIOR = "Taunt (spell 355)",
  DRUID = "Growl (spell 6795)",
}

function GT.Taunt(class) return TAUNT[class] end

local function K()
  return (DR.GearMath and DR.GearMath.K) or {}
end

local function more(need, have)
  local n = need - have
  if n <= 1e-6 then return 0 end
  return ceil(n - 1e-6)
end

function GT.CritDefense(mob, k)
  k = k or K()
  return 5 * mob + k.MOB_CRIT_BASE / k.DEFENSE_PER_POINT
end

function GT.SpellHit(level, target, hit)
  local ld = target - level
  local h = ld < 3 and (96 - ld) or (94 - (ld - 2) * 11)
  h = max(22, h) + (hit or 0)
  if h < 1 then h = 1 elseif h > 99 then h = 99 end
  return h
end

function GT.SpellHitCap(level, target)
  for hit = 0, 100 do
    if GT.SpellHit(level, target, hit) >= 99 - 1e-6 then return hit end
  end
  return 100
end

function GT.MeleeMiss(level, target, hit, skill)
  local d = 5 * target - skill
  local miss = 5 + (d > 10 and 0.2 * d or 0.1 * d)
  local eff = (d > 10 and hit > 0) and (hit - 1) or hit
  local low = target < 10 and (target / 10) or 1
  return min(60, max(0, miss * low - eff))
end

function GT.MeleeHitCap(level, target, skill)
  for hit = 0, 60 do
    if GT.MeleeMiss(level, target, hit, skill) <= 1e-6 then return hit end
  end
  return 60
end

function GT.ArmorFor(attacker, k)
  k = k or K()
  local den = k.ARMOR_CONST + k.ARMOR_PER_LEVEL * attacker
  return k.ARMOR_CAP * den / (1 - k.ARMOR_CAP)
end

function GT.Fight(level, k)
  k = k or K()
  if level >= k.DUNGEON60_FROM then
    local boss = k.USE_RAID >= 0.5 and (level + k.RAID_BOSS_ABOVE) or (level + k.DUNGEON60_BOSS_ABOVE)
    return level + k.DUNGEON60_PACK_ABOVE, boss, level + k.RAID_BOSS_ABOVE
  end
  return level + k.LEVELING_PACK_ABOVE, level + k.LEVELING_BOSS_ABOVE, nil
end

local function settle(parts)
  local left, out = 100, {}
  for i = 1, #parts do
    local take = min(max(parts[i][2], 0), left)
    out[parts[i][1]] = take
    left = left - take
  end
  out.hit = left
  return out
end

function GT.Mob(sh, mob, k)
  k = k or K()
  local skill = 5 * mob
  local gap = skill - sh.defense
  local per = k.DEFENSE_PER_POINT
  local miss = max(0, k.MOB_MISS_BASE - per * gap)
  -- parry_base / block_base are the computed sheet's; parry / block are the same numbers from the client.
  local parry0 = sh.parry_base or sh.parry or 0
  local block0 = sh.block_base or sh.block or 0
  local dodge = max(0, (sh.dodge or 0) - per * gap)
  local parry = sh.can_parry and max(0, parry0 - per * gap) or 0
  local block = sh.can_block and max(0, block0 - per * gap) or 0
  local crit = max(0, k.MOB_CRIT_BASE + per * gap)
  local capped = skill - min(sh.defense, sh.level * 5)
  local crush = 0
  if capped >= k.CRUSH_AT then crush = max(0, k.CRUSH_PER * capped - k.CRUSH_BASE) end
  local out = settle({
    { "miss", miss }, { "dodge", dodge }, { "parry", parry }, { "block", block },
    { "crit", crit }, { "crush", crush },
  })
  out.raw_avoid = miss + dodge + parry + block
  out.crush_raw = crush
  return out
end

local function crit_line(sh, mob, k)
  local need = GT.CritDefense(mob, k)
  local left = more(need, sh.defense)
  local text = left == 0 and ("a level-" .. mob .. " mob cannot crit you")
    or (left .. " more Defense and a level-" .. mob .. " mob cannot crit you")
  return { id = "crit", mob = mob, more = left, met = left == 0, text = text, src = "classic" }
end

local function crush_line(sh, mob, k)
  local tab = GT.Mob(sh, mob, k)
  if tab.crush_raw <= 0 then
    return { id = "crush", mob = mob, more = 0, met = true,
      text = "a level-" .. mob .. " mob does not crush", src = "classic" }
  end
  local short = max(0, 100 - tab.raw_avoid)
  local channels = 2 + (sh.can_parry and 1 or 0) + (sh.can_block and 1 or 0)
  local per = k.DEFENSE_PER_POINT * channels
  local pts = (per > 0 and short > 1e-6) and ceil(short / per - 1e-9) or 0
  local text
  if short <= 1e-6 then
    pts = 0
    text = "a level-" .. mob .. " mob's crushing blows are off the table"
  else
    text = "a level-" .. mob .. " mob crushes; " .. pts .. " more Defense pushes it off the table"
  end
  return { id = "crush", mob = mob, more = pts, met = pts == 0, text = text, src = "classic" }
end

local function table_line(sh, boss, k)
  local avoid = GT.Mob(sh, boss, k).raw_avoid
  local short = max(0, 100 - avoid)
  local text = short <= 1e-6 and ("the table against a level-" .. boss .. " mob is full")
    or ("miss, dodge, parry and block are " .. floor(avoid + 0.5) .. "% of 100% against a level-" .. boss .. " mob")
  return { id = "table", mob = boss, more = short > 1e-6 and ceil(short - 1e-9) or 0,
    met = short <= 1e-6, text = text, src = "classic" }
end

function GT.Lines(sh, k)
  k = k or K()
  local pack, boss, raid = GT.Fight(sh.level, k)
  local mobs = { pack }
  if boss ~= pack then mobs[#mobs + 1] = boss end
  if raid and raid ~= pack and raid ~= boss then mobs[#mobs + 1] = raid end
  local out = {}
  for i = 1, #mobs do
    out[#out + 1] = crit_line(sh, mobs[i], k)
    out[#out + 1] = crush_line(sh, mobs[i], k)
  end
  out[#out + 1] = table_line(sh, boss, k)
  local skill = sh.skill or (sh.level * 5)
  local hit_need = GT.MeleeHitCap(sh.level, boss, skill)
  local hit_left = more(hit_need, sh.hit or 0)
  local hit_text = hit_left == 0 and ("melee hit is at its " .. hit_need .. "% cap against a level-" .. boss .. " mob")
    or ("melee hit " .. floor((sh.hit or 0) + 0.5) .. "% of " .. hit_need .. "% against a level-" .. boss .. " mob")
  out[#out + 1] = { id = "melee_hit", mob = boss, more = hit_left, met = hit_left == 0, text = hit_text, src = "classic" }
  local spell_need = GT.SpellHitCap(sh.level, boss)
  local spell_left = more(spell_need, sh.spell_hit or 0)
  local who = sh.taunt
  local spell_text
  if who then
    spell_text = spell_left == 0 and ("spell hit is at its " .. spell_need .. "% cap; " .. who .. " rolls spell hit")
      or ("spell hit " .. floor((sh.spell_hit or 0) + 0.5) .. "% of " .. spell_need
        .. "% against a level-" .. boss .. " mob; " .. who .. " rolls spell hit")
  else
    spell_text = spell_left == 0 and ("spell hit is at its " .. spell_need .. "% cap against a level-" .. boss .. " mob")
      or ("spell hit " .. floor((sh.spell_hit or 0) + 0.5) .. "% of " .. spell_need
        .. "% against a level-" .. boss .. " mob")
  end
  out[#out + 1] = { id = "spell_hit", mob = boss, more = spell_left, met = spell_left == 0,
    text = spell_text, src = who and "game" or "classic" }
  local armor_need = GT.ArmorFor(boss, k)
  local armor_left = more(armor_need, sh.armor or 0)
  local armor_text = armor_left == 0 and ("armor is at the " .. floor(k.ARMOR_CAP * 100 + 0.5) .. "% cap against a level-" .. boss .. " mob")
    or ("armor " .. floor((sh.armor or 0) + 0.5) .. " of " .. floor(armor_need + 0.5)
      .. " against a level-" .. boss .. " mob")
  out[#out + 1] = { id = "armor", mob = boss, more = armor_left, met = armor_left == 0, text = armor_text, src = "classic" }
  return out, boss
end

-- What the player is wearing, when the client will say. Dodge, parry and block from the client already
-- include defense against an even-level mob; the table adds defense itself, so that part is taken back out.
-- In combat the client hides some of these (secret values, #1409): the last number read stands in.
local seen = {}
function GT.Player()
  if not UnitExists or not UnitExists("player") or not UnitLevel then return nil end
  local level = UnitLevel("player")
  if not level or level <= 0 then return nil end
  local hidden = false
  local function read(key, v)
    if issecretvalue and issecretvalue(v) then
      if seen[key] == nil then hidden = true end
      return seen[key]
    end
    seen[key] = tonumber(v)
    return seen[key]
  end
  local defense = level * 5
  if UnitDefense then
    local a, b = UnitDefense("player")
    local total = (read("defense", a) or 0) + (read("defense_mod", b) or 0)
    if total > 0 then defense = total end
  end
  local per = (K().DEFENSE_PER_POINT) or 0.04
  local from_def = (defense - level * 5) * per
  local function chance(key, fn)
    if not fn then return 0 end
    return max(0, (read(key, (fn())) or 0) - from_def)
  end
  local dodge = chance("dodge", GetDodgeChance)
  local parry = chance("parry", GetParryChance)
  local block = chance("block", GetBlockChance)
  local armor = 0
  if UnitArmor then
    local base, eff = UnitArmor("player")
    base, eff = read("armor_base", base), read("armor", eff)
    armor = eff or base or 0
  end
  local _, token = nil, nil
  if UnitClass then _, token = UnitClass("player") end
  return {
    level = level, defense = defense, dodge = dodge, parry = parry, block = block,
    can_parry = parry > 0, can_block = block > 0, armor = armor,
    hit = GetHitModifier and read("hit", (GetHitModifier())) or 0,
    spell_hit = GetSpellHitModifier and read("spell_hit", (GetSpellHitModifier())) or 0,
    skill = level * 5, taunt = TAUNT[token],
    hidden = hidden or nil, -- a number was never readable yet: not a sheet to show
  }
end

function GT.Caps(sh)
  return GT.Lines(sh)
end

-- A cast's seconds when landed hits (rate a second) push it back (#564).
function GT.Pushed(c, rate, k)
  local p = k.PUSHBACK_S or 0
  if c <= 0 or rate <= 0 or p <= 0 then return c end
  local each = c >= p and p - p * p / (2 * c) or c / 2
  return c / (1 - min(each * rate, 0.5))
end

-- The casts in the order they go out; a bolt is a cast-time spell with a number of uses
local FIGHT_GROUPS = { "dot", "cd", "bolt", "filler" }
local FIGHT_ROLE = { dot = true, cd = true, bolt = true, filler = true }

-- The cast row the push back costs most: the mob runs in during its unpushed cast (#564).
function GT.Opener(meta)
  local best
  for _, m in ipairs(meta) do
    if FIGHT_ROLE[m.role or ""] and m.c and m.c > 0 then
      if not best or m.c - (m.c_raw or m.c) > best.c - (best.c_raw or best.c) then best = m end
    end
  end
  return best
end

-- Seconds the mob is not on the caster (#591): one cast, longer when it slows the mob, and a root's seconds.
function GT.Away(meta, root)
  local m = GT.Opener(meta)
  if not m then return 0 end
  return (m.c_raw or m.c) / max(1 - (m.slow or 0), 0.1) + (root or 0)
end

-- Casts are not pushed back while the mob is away (#564, #591); a root takes a global cooldown. m: GT.Opener's, when known.
function GT.Pull(meta, root, k, t, m)
  m = m or GT.Opener(meta)
  if not m then return 0 end
  local raw = m.c_raw or m.c
  local run = raw / max(1 - (m.slow or 0), 0.1) -- GT.Away without a root
  root = root or 0
  if t and t <= run then root = 0 end
  local window = run + root
  if t then window = min(window, max(t, raw)) end
  local gain = raw > 0 and (m.c - raw) * window / raw or 0
  if root > 0 and k then gain = gain - k.GCD_S end
  return gain
end

-- A caster's leveling fight as a timeline (#441): DoTs, cooldown spells, a bolt, then the
-- filler while the mana lasts; the wand or the swings fill the rest. skip: the rows not cast ({[index] = true}).
local BISECT, HI_S = 48, 3600

local function clip(m, n, t)
  local dot = m.dot_s or 0
  if dot <= 0 or n <= 0 then return 1 end
  local s = m.dot_share or 0
  return (1 - s) + s * min(1, t / (max(n, 1) * dot))
end

-- skip.nuke: the mana the caster's bolt may count on, less what the other spells took of it (#1282).
local function fight_plan(meta, t, mana, mp5, root, k, skip, opener)
  local gain = GT.Pull(meta, root, k, t, opener)
  local leftT, leftM, casts = t + gain, mana + mp5 / 5 * t, {}
  local spare = skip and skip.nuke and leftM - skip.nuke or 0
  for _, group in ipairs(FIGHT_GROUPS) do
    for i, m in ipairs(meta) do
      if m.role == group then
        local cap = m.c > 0 and leftT / m.c or HI_S
        if m.cost > 0 then cap = min(cap, max(m.nuke and leftM - spare or leftM, 0) / m.cost) end
        local want = group == "filler" and cap or max(1, t * m.per)
        if skip and skip[i] then want = 0 end
        local n = max(0, min(want, cap))
        casts[i], leftT, leftM = n, leftT - n * m.c, leftM - n * m.cost
      end
    end
  end
  local cast = false
  for _, n in pairs(casts) do if n > 0 then cast = true end end
  if not cast then leftT = leftT - gain end
  return casts, max(min(leftT, t), 0)
end

local function fight_dealt(rows, meta, t, mana, mp5, root, k, skip, opener)
  local total = 0
  local casts, free = fight_plan(meta, t, mana, mp5, root, k, skip, opener)
  for i, m in ipairs(meta) do
    if casts[i] then total = total + casts[i] * m.each * clip(m, casts[i], t)
    elseif m.role == "white" then total = total + m.base * free
    else total = total + rows[i].dps * t end
  end
  return total, casts, free
end

function GT.Timeline(rows, meta, hp, mana, mp5, root, k, skip)
  local any = false
  for _, m in ipairs(meta) do if FIGHT_ROLE[m.role or ""] then any = true end end
  if hp <= 0 or not any then return nil end
  local lo, hi, opener = 0, HI_S, GT.Opener(meta)
  for _ = 1, BISECT do
    local mid = (lo + hi) / 2
    if fight_dealt(rows, meta, mid, mana, mp5, root, k, skip, opener) >= hp then hi = mid else lo = mid end
  end
  local t = hi
  local _, casts, free = fight_dealt(rows, meta, t, mana, mp5, root, k, skip, opener)
  for i, m in ipairs(meta) do
    local row, dps, mps = rows[i], nil, nil
    if casts[i] then dps, mps = casts[i] * m.each * clip(m, casts[i], t) / t, casts[i] * m.cost / t
    elseif m.role == "white" then dps, mps = m.base * free / t, row.mps end
    if dps then row.dps, row.mps, row.threat = dps, mps, dps * m.tmult end
  end
  return t
end

-- The seconds away of the shortest kill cycle (`cycle(br)`), its rates left in `rows`: over every choice of the spells cast, so a better
-- wand (#604), spell damage (#898) or mana (#1282) never makes it longer; without a wand the cast-time spell stays in every choice, and a
-- choice spends the bare mana at most, or that much on the bolt. No choice for a swing only out of mana (`last`). br: the fixed fields.
function GT.Shortest(sh, rows, meta, hp, root, k, caster, br, cycle)
  local keep, spells, wand, swung, held, best, awayS = {}, {}, false, false, false, nil, 0
  for _, m in ipairs(meta) do if m.role == "white" and not m.last then wand, swung = wand or m.base > 0, swung or m.swung end end
  for i, m in ipairs(meta) do
    if swung and m.nuke then held = true
    elseif m.role and m.role ~= "white" and not m.always then spells[#spells + 1] = i end
  end
  br.abilities = rows
  local plans = wand and 2 ^ #spells or 1
  for n = 0, (held and 3 or 1) * plans - 1 do -- the bits of n: the spells left out, the last one lowest; then with the bare mana
    local skip = { nuke = n >= 2 * plans and sh.mana_bare or nil }
    for j, i in ipairs(spells) do skip[i] = floor(n / 2 ^ (#spells - j)) % 2 == 1 end
    local all = n < plans or n >= 2 * plans
    local t, away = GT.Timeline(rows, meta, hp, all and sh.mana or min(sh.mana_bare, sh.mana), all and sh.mp5 or 0, root, k, skip), 0
    if not t then break end
    if caster then away = min(t, GT.Away(meta, t > GT.Away(meta, 0) and root or 0)) end
    br.dps, br.hps, br.mps, br.away_s = 0, 0, 0, away
    for _, r in ipairs(rows) do br.dps, br.hps, br.mps = br.dps + r.dps, br.hps + r.hps, br.mps + r.mps end
    local secs = cycle(br)
    if not best or secs <= best then
      best, awayS = secs, away
      for i, r in ipairs(rows) do keep[i] = { r.dps, r.mps, r.threat } end
    end
  end
  for i, r in ipairs(best and rows or {}) do r.dps, r.mps, r.threat = keep[i][1], keep[i][2], keep[i][3] end
  return awayS
end

-- #898: Life Tap, mana a point of health and health a cast at the rank of the level; 0, 0 without it.
function GT.LifeTap(abilities, level)
  for _, a in ipairs(abilities) do
    local best
    if a.kind == "mana_from_health" then
      for _, r in ipairs(a.tap_ranks or {}) do if level >= r[1] then best = r end end
    end
    if best then return tonumber(a.ratio) or 1, best[2] + (tonumber(a.per_level) or 0) * (level - best[1]) end
  end
  return 0, 0
end

-- The share of a fight the pet holds the mob (#569): a voidwalker or a hunter's pet from its `holds` level.
function GT.PetHold(abilities, level, k)
  for _, a in ipairs(abilities) do
    if a.kind == "pet" and tonumber(a.holds) and level >= tonumber(a.holds) then return k.PET_HOLD or 0 end
  end
  return 0
end

-- A hunter whose pet does not hold the mob shoots while it runs in, then melees (#564); with a pet holding, melee rows drop.
function GT.Alone(abilities, hold, k)
  local melee = false
  for _, a in ipairs(abilities) do if a.alone == "melee" then melee = true end end
  local out = {}
  for _, a in ipairs(abilities) do
    local side = a.alone
    if not (side == "melee" and hold > 0) then
      if side and melee and hold <= 0 then
        local part = side == "ranged" and k.ALONE_RANGED_SHARE or 1 - k.ALONE_RANGED_SHARE
        local b = {}
        for key, v in pairs(a) do b[key] = v end
        b.alone_part = part
        if b.kind ~= "white" and type(a.uses) == "table" then
          b.uses = {}
          for p, v in pairs(a.uses) do b.uses[p] = (tonumber(v) or 0) * part end
        end
        a = b
      end
      out[#out + 1] = a
    end
  end
  return out
end

-- Effects.RowRate (#1197): hits a second and the share of the time hitting; gs: shots and wands too (client proc flags)
function GT.HitRate(row, often, land, speed, shot, ranged)
  local swing, sp = row.g and (ranged and often.shoot or often.swing) or 1, row.gs and not ranged and tonumber(shot) or 0
  if sp <= 0 then return speed > 0 and land / speed or 0, swing end
  local a, b = speed > 0 and often.swing or 0, often.shoot
  return a + b > 0 and (a * land / max(speed, 1e-9) + b * land / sp) / (a + b) or 0, min(1, often.swing + b)
end

-- The share of a mob's swings that land (hit, crit, crush, block): each pushes a cast back (#564).
function GT.MobLand(sh, level, k)
  local tab = GT.Mob(sh, level, k)
  return ((tab.hit or 0) + (tab.block or 0) + (tab.crit or 0) + (tab.crush or 0)) / 100
end
