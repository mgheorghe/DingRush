-- Fishing, the effective skill (#843): the game's Fishing skill-line modifier split into pole, lure and gear/buffs,
-- the zone band you are in, the catch chance and the casts and time, for the row and its hover.
local _, DR = ...
local Fish = DR.Fishing
local floor, max, min = math.floor, math.max, math.min
local format, ipairs, pcall, select = string.format, ipairs, pcall, select
local DOT, num, round5, mapName = Fish._.DOT, Fish._.num, Fish._.round5, Fish._.mapName
local LURES = Fish._.LURES

-- the lure bonuses, biggest first
local LURE_STEPS = {}
do
  local seen = {}
  for _, l in ipairs(LURES) do if not seen[l[2]] then seen[l[2]] = true; LURE_STEPS[#LURE_STEPS + 1] = l[2] end end
  table.sort(LURE_STEPS, function(a, b) return a > b end)
end

-- The Fishing skill line's modifier (Classic GetSkillLineInfo's 6th value: pole, lure, gear, buffs), nil without one.
function Fish.ReadMod()
  local now = GetTime and GetTime() or 0
  local c = Fish.modCache
  if c and now - c.t < Fish.K.MOD_SEC then return c.mod end
  local mod
  if GetNumSkillLines and GetSkillLineInfo then
    for i = 1, num(GetNumSkillLines()) or 0 do
      local ok, name, isHeader, _, _, _, m = pcall(GetSkillLineInfo, i)
      if ok and name == "Fishing" and not isHeader then mod = num(m) break end
    end
  end
  c = c or {}
  c.t, c.mod = now, mod
  Fish.modCache = c
  return mod
end

-- lure, gear: the modifier mod less the pole; a lure on the pole is the biggest lure step in what gear (last seen
-- without a lure, gearKnown) leaves. nil: no usable modifier (none, under the pole's bonus, or no lure in it).
function Fish.SplitMod(mod, pole, lureOn, gearKnown)
  if not mod or mod < (pole or 0) then return nil end
  local rest = mod - (pole or 0)
  if not lureOn then return 0, rest end
  local free = rest - max(0, min(rest, gearKnown or 0))
  for _, b in ipairs(LURE_STEPS) do
    if b <= free then return b, rest - b end
  end
  return nil
end

-- The effective skill of the plan's gear: rank + pole + gear/buffs + the lure on the pole.
function Fish.Eff(rank, g)
  return rank + (g and g.bonus or 0) + (g and g.lureOn and g.lureBonus or 0)
end

-- "below" (nothing caught), "getaway" (some get away) or "clear" (no getaways) at effective skill eff in zone z.
function Fish.Band(eff, z)
  if not z then return nil end
  if eff < z[1] then return "below" end
  if eff < z[2] then return "getaway" end
  return "clear"
end
local BAND_SAYS = { below = "below the minimum: nothing caught", getaway = "in the getaway band",
  clear = "no getaways" }

local function pct(c) return floor(c * 100 + 0.5) end

-- The water the row speaks of: the spot's zone, else the next or the nearest water's, else where you stand. z, map.
function Fish.PlanZone(plan)
  local o = plan.spot and plan.z and plan or plan.next and plan.next.z and plan.next or plan.nearest and plan.nearest.z
    and plan.nearest
  if o then return o.z, o.spot and o.spot.map end
  return plan.z or plan.zHere, nil
end

-- The row's short form: "233 eff · catch 78%".
function Fish.EffShort(plan)
  local eff = Fish.Eff(plan.rank, plan.gear)
  local z = Fish.PlanZone(plan)
  if not z then return format("%d eff", eff) end
  return format("%d eff%scatch %d%%", eff, DOT, pct(Fish.CatchChance(eff, z)))
end

-- The row text with the short form after its first part.
function Fish.WithEff(text, plan)
  local short = Fish.EffShort(plan)
  local a = text:find(DOT, 1, true)
  if not a then return text .. DOT .. short end
  return text:sub(1, a - 1) .. DOT .. short .. text:sub(a)
end

-- "153 skill + pole 5 + lure 75 + gear/buffs 0 = 233"; the estimate says so.
function Fish.EffText(rank, g)
  local s = format("%d skill + pole %d", rank, g.poleBonus or g.bonus or 0)
  if g.lureOn then s = s .. format(" + lure %d", g.lureBonus or 0) end
  if g.mod then s = s .. format(" + gear/buffs %d", g.gearBonus or 0) end
  return s .. format(" = %d%s", Fish.Eff(rank, g), g.mod and "" or " (estimate: no skill modifier from the game)")
end

-- "~1 h 40 m" or "~25 min"
local function hm(sec)
  local m = max(1, floor(sec / 60 + 0.5))
  if m < 60 then return format("~%d min", m) end
  return format("~%d h %d m", floor(m / 60), m % 60)
end

-- The best lure on hand and to buy at rank with gear g: {name, bonus} or nil each.
local function bestLures(rank, g)
  local own
  for _, l in ipairs(g.lures or {}) do if not own or l.bonus > own.bonus then own = l end end
  local buy = Fish.LuresFor(rank)[1]
  if own and buy and own.bonus >= buy.bonus then buy = nil end
  return own, buy
end

-- The hover's lines (DR.Tip): skill, zone band, catch chance, casts and time.
function Fish:SkillTip(tt, plan, T, here)
  local g, rank = plan.gear, plan.rank
  local eff = Fish.Eff(rank, g)
  T.Item(tt, "Skill", Fish.EffText(rank, g))
  local z, zoneMap = Fish.PlanZone(plan)
  zoneMap = zoneMap or here
  if not z then return end
  local zm = zoneMap and select(2, Fish.ZoneOf(zoneMap))
  T.Item(tt, "Zone", format("%s fish %d-%d%sno getaways at %d%syou: %s; %s", zm and mapName(zm) or "this zone", z[1],
    z[2], DOT, z[2], DOT, BAND_SAYS[Fish.Band(eff, z)], Fish.ZoneFactor(rank, z) < 1 and "slower skill-ups" or
    "good skill-ups"))
  local c = Fish.CatchChance(eff, z)
  local line = format("%d%% (%d%% get away)", pct(c), 100 - pct(c))
  if c < 1 then
    local own, buy = bestLures(rank, g)
    local base = rank + g.bonus
    if own and own.bonus > (g.lureOn and g.lureBonus or 0) then
      line = line .. format("%swith your %s (+%d): %d%%", DOT, own.name, own.bonus, pct(Fish.CatchChance(base + own.bonus, z)))
    end
    if buy then
      line = line .. format("%sbuy %s (+%d): %d%%", DOT, buy.name, buy.bonus, pct(Fish.CatchChance(base + buy.bonus, z)))
    end
  end
  T.Item(tt, "Catch", line)
  local to = plan.stop and plan.stop > rank and plan.stop or plan.to
  local catches = Fish.Catches(rank, to, z)
  local casts = Fish.Casts(rank, to, z, g.bonus + max(g.lureOn and g.lureBonus or 0, plan.lure and plan.lure.bonus or 0))
  T.Item(tt, "To " .. to, casts and format("~%d catches = ~%d casts = %s at ~%ds a cast", round5(catches), round5(casts),
    hm(casts * plan.spc), floor(plan.spc + 0.5)) or format("~%d catches; nothing caught at your skill", round5(catches)))
end
