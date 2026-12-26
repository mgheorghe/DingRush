-- Energy and combo points (#604, the cat #898): builder and finisher as the energy pays.
local _, DR = ...

local max = math.max
local OPEN_S = 60 -- an opener's nominal cooldown before Pooled makes it once a fight

local GE = {}
DR.GearEnergy = GE

local function rank(doc, name, level)
  local best
  for _, r in ipairs((doc and doc.abilities and doc.abilities[name]) or {}) do
    local at = tonumber(r.level) or 0
    if at <= level and (not best or at > (tonumber(best.level) or 0)
        or (at == (tonumber(best.level) or 0) and (tonumber(r.rank) or 0) > (tonumber(best.rank) or 0))) then
      best = r
    end
  end
  return best
end

local function effect(r, kind)
  for _, e in ipairs((r and r.effects) or {}) do if e.kind == kind then return e end end
  return nil
end

local function avg(e)
  return e and ((tonumber(e.min) or 0) + (tonumber(e.max) or 0)) / 2 or 0
end

local function copy(a, extra)
  local b = {}
  for key, v in pairs(a) do b[key] = v end
  for key, v in pairs(extra) do b[key] = v end
  return b
end

-- A poison row's damage per landed main-hand swing: its newest rank's hit times the enchant's chance.
function GE.Poison(doc, ab, level)
  local best
  for _, name in ipairs(ab.ranks or {}) do
    local r = rank(doc, name, level)
    if r and (not best or (tonumber(r.level) or 0) > (tonumber(best.level) or 0)) then best = r end
  end
  local e = effect(best, "proc_damage")
  return e and avg(e) * ((tonumber(e.chance) or 0) + (ab.chance_add or 0)) / 100 or 0
end

-- The rank's energy with what an item or a racial takes off it (`energy_add`, #961; `energy_mult`, #1317).
local function energy(r, ab)
  local n = tonumber(r and r.energy) or 0
  return n > 0 and max(n * (ab.energy_mult or 1) + (ab.energy_add or 0), 0) or 0
end

-- A combo row's damage at `pts` points: its hit, else its bleed's ticks (Rip, `longer` seconds more of them, #961).
local function hit(r, pts, longer)
  local combo = (tonumber(r and r.combo) or 0) * pts
  local e = effect(r, "damage")
  if e then return avg(e) + combo end
  e = effect(r, "periodic_damage")
  return e and (avg(e) + combo) * (tonumber(e.ticks) or 1) * (1 + (longer or 0) / (tonumber(e.duration_s) or 12)) or 0
end

-- An upkeep row (Rake, #898): its hit and its bleed, which ignores armor and never crits, once per bleed.
local function kept(out, a, r, dur)
  local h, dot = effect(r, "damage"), effect(r, "periodic_damage")
  out[#out + 1] = copy(a, { cooldown = dur, flat = avg(h), ap_coeff = tonumber(h and h.ap_coef) or 0, energy = true })
  if dot then
    local ticks = tonumber(dot.ticks) or 1
    out[#out + 1] = copy(a, { name = a.name .. " bleed", cooldown = dur, flat = avg(dot) * ticks,
      ap_coeff = (tonumber(dot.ap_coef) or 0) * ticks, armor = "ignore", crit = false, energy = true })
  end
end

-- The builder strikes and the finisher (at its `points`) as often as ENERGY_PER_S pays for them; an upkeep
-- builder (Rake) once per bleed in the builder's place, an opener (Ravage) once a fight from the pool (#898).
function GE.Rotate(doc, abilities, level, k)
  local build, fin
  for _, a in ipairs(abilities) do
    if a.combo == "build" and not build then build = a end
    if a.combo == "finish" and not fin then fin = a end
  end
  if not build then return abilities end
  local bRank = rank(doc, build.name, level)
  local fRank = fin and rank(doc, fin.name, level)
  local pts = fRank and (tonumber(fin.points) or 5) or 0
  local cb = energy(bRank, build)
  local ups, save, per = {}, 0, 0
  for _, a in ipairs(abilities) do
    local r = a.combo == "upkeep" and rank(doc, a.name, level) or nil
    local dot = effect(r, "periodic_damage")
    local d = dot and tonumber(dot.duration_s)
    if d and d > 0 then
      ups[a.name] = { r, d }
      -- each upkeep's combo point stands in for a builder's when a finisher spends them, else it is extra energy
      save = save + ((fRank and cb or 0) - energy(r, a)) / d
      per = per + 1 / d
    end
  end
  local cycle = max(pts, 1) * cb + (fRank and energy(fRank, fin) or 0)
  local rate = k.ENERGY_PER_S + save
  local every = (cycle > 0 and rate > 0) and cycle / rate or 0 -- seconds per finisher (or per builder alone)
  local builds = max(pts, 1) - (fRank and every * per or 0)
  local out = {}
  for _, a in ipairs(abilities) do
    if a == build and every > 0 then
      out[#out + 1] = copy(a, { cooldown = every / max(builds, 0.01), flat = avg(effect(bRank, "weapon")), energy = true })
    elseif a == fin then
      if fRank and every > 0 then
        out[#out + 1] = copy(a, { cooldown = every, flat = hit(fRank, pts, a.dot_add), energy = true })
      end
    elseif a.combo == "upkeep" then
      if ups[a.name] and every > 0 then kept(out, a, ups[a.name][1], ups[a.name][2]) end
    elseif a.combo == "open" then
      local oRank = rank(doc, a.name, level)
      if oRank and every > 0 then
        -- once a fight: a nominal OPEN_S cooldown that Pooled turns into the kill's; its combo point saves a builder
        out[#out + 1] = copy(a, { cooldown = OPEN_S, flat = avg(effect(oRank, "weapon")), energy = true,
          open = energy(oRank, a) - (fRank and cb or 0) })
      end
    elseif a.ranks then
      out[#out + 1] = copy(a, { flat = GE.Poison(doc, a, level) })
    else
      out[#out + 1] = a
    end
  end
  return out
end

-- A leveling fight starts at ENERGY_POOL: the energy rows' damage scales by the energy the kill's seconds give;
-- an opener lands once a fight and takes its energy from the pool (#898).
function GE.Pooled(rows, meta, hp, k)
  local spent, rest, first, pool = 0, 0, 0, k.ENERGY_POOL
  for i, r in ipairs(rows) do
    local m = meta[i]
    if m.open then
      first, pool = first + r.dps * OPEN_S, pool - m.open -- the openers' hits
    elseif m.energy then spent = spent + r.dps else rest = rest + r.dps end
  end
  if spent <= 0 then return end
  pool = max(pool, 0)
  local per = spent / k.ENERGY_PER_S -- damage an energy point buys
  local t = max((hp - pool * per - first) / (rest + spent), 1) -- the kill's seconds, at least one
  local scale = 1 + pool / (k.ENERGY_PER_S * t)
  for i, r in ipairs(rows) do
    local m = meta[i]
    local f = m.open and OPEN_S / t or (m.energy and scale or 1)
    r.dps, r.threat = r.dps * f, r.threat * f
  end
end
