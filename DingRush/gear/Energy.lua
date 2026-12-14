-- The rogue's energy and combo points (#604), as tools/gearmath_energy.py: builder and finisher as the energy pays.
local _, DR = ...

local max = math.max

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
  return e and avg(e) * (tonumber(e.chance) or 0) / 100 or 0
end

-- The builder strikes and the finisher (at its `points`) as often as ENERGY_PER_S pays for them.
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
  local cycle = max(pts, 1) * (tonumber(bRank and bRank.energy) or 0) + (tonumber(fRank and fRank.energy) or 0)
  local every = cycle > 0 and cycle / k.ENERGY_PER_S or 0 -- seconds per finisher (or per builder alone)
  local out = {}
  for _, a in ipairs(abilities) do
    if a == build and every > 0 then
      out[#out + 1] = copy(a, { cooldown = every / max(pts, 1), flat = avg(effect(bRank, "weapon")), energy = true })
    elseif a == fin then
      if fRank and every > 0 then
        local flat = avg(effect(fRank, "damage")) + (tonumber(fRank.combo) or 0) * pts
        out[#out + 1] = copy(a, { cooldown = every, flat = flat, energy = true })
      end
    elseif a.ranks then
      out[#out + 1] = copy(a, { flat = GE.Poison(doc, a, level) })
    else
      out[#out + 1] = a
    end
  end
  return out
end

-- A leveling fight starts at ENERGY_POOL: the energy rows' damage scales by the energy the kill's seconds give.
function GE.Pooled(rows, meta, hp, k)
  local spent, rest = 0, 0
  for i, r in ipairs(rows) do
    if meta[i].energy then spent = spent + r.dps else rest = rest + r.dps end
  end
  if spent <= 0 then return end
  local per = spent / k.ENERGY_PER_S -- damage an energy point buys
  local t = max((hp - k.ENERGY_POOL * per) / (rest + spent), 1) -- the kill's seconds, at least one
  local scale = 1 + k.ENERGY_POOL / (k.ENERGY_PER_S * t)
  for i, r in ipairs(rows) do
    if meta[i].energy then r.dps, r.threat = r.dps * scale, r.threat * scale end
  end
end
