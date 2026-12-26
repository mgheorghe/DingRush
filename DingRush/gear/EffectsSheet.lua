-- Effects.lua's sheet-facing helpers: Equip stats, settling, mods, absorbs (split out for the file size cap).
local _, DR = ...
local M = DR.GearMath
local E = M.Effects
local max, min = math.max, math.min
local P = E._
local auraStat, GIVEN, avg, EQUIP_FOLDED, REST, MODS, ALL_RES = P.auraStat, P.GIVEN, P.avg, P.EQUIP_FOLDED, P.REST, P.MODS, P.ALL_RES
local LINE_STAT, SCHOOL_KEY, KEY, PURPOSE, price = P.LINE_STAT, P.SCHOOL_KEY, P.KEY, P.PURPOSE, P.price

-- The stats the tooltip's plain Equip lines give ({ap = 44}), the ones GetItemStats may also give.
function E.EquipStats(recs)
  local sum = {}
  for _, rec in ipairs(recs or {}) do
    if rec.tooltip and rec.trigger == "equip" and not rec.on then
      for _, ex in ipairs(rec.extra or {}) do
        local s = ex.kind == "aura" and (auraStat(ex) or (ex.aura == 30 and ex.misc == 95 and "defense"))
        for _, key in ipairs({ s and GIVEN[s] and s or false, not ex.melee and M.ONE_STAT[s or ""] or nil }) do
          if key then sum[key] = (sum[key] or 0) + avg(ex.min, ex.max) end
        end
      end
    end
  end
  return sum
end

-- The stats a catalog row's Equip spell gives beside the row's own (#1046): what `price` adds when the stats lack them
function E.AuraStats(rec)
  local sum = {}
  for _, ex in ipairs(rec.extra or {}) do
    local a = ex.kind == "aura" and not EQUIP_FOLDED[ex.aura] and ex.aura or nil
    local s = a and (auraStat(ex) or (a == 30 and ex.misc == 95 and "defense"))
    if s then sum[s] = (sum[s] or 0) + avg(ex.min, ex.max) end
  end
  return sum
end

-- #898 G3: the tooltip is the truth. A DR.ItemStats stat (chances in percent, #1043) its Equip line also gives keeps
-- only what is left over (a suffix's share, 1 or more; less is rounding), and the line prices the rest.
function E.Settle(stats, recs)
  for s, t in pairs(E.EquipStats(recs)) do
    local n = stats and tonumber(stats[s])
    if n then
      local rest = n - t
      stats[s] = rest >= REST and rest or nil
    end
  end
end

-- A shield's block value: its "NN Block" line, else GetItemStats' value less the Equip lines (they price their own).
function E.BlockValue(given, line, recs)
  if line then return line end
  local n = tonumber(given)
  if not n then return nil end
  local rest = n - (E.EquipStats(recs).block_value or 0)
  return rest >= 1 and rest or nil
end

-- An effect on the sheet: stats into the gear totals, the rest into mods.
function E.Apply(g, mods, eff)
  if eff.stun then mods.stun = mods.stun + eff.stun end
  if eff.struck then mods.struck[#mods.struck + 1] = eff end
  local up = tonumber(eff.uptime) or 0
  for stat, amt in pairs(eff.stats or {}) do
    if MODS[stat] then mods[stat] = mods[stat] + amt * up
    elseif stat:find("^skill2?_") then mods.skill[stat] = (mods.skill[stat] or 0) + amt * up
    elseif g[stat] ~= nil then g[stat] = g[stat] + amt * up end
  end
end

-- The random suffix lines' stats (model keys) that `seen` (a set of model keys: the link's own stats) lacks:
-- Advise.Read and E.Fold read them alike (#898 W5)
function E.LineStats(lines, seen)
  local out = {}
  for _, row in ipairs(lines or {}) do
    local t = type(row) == "table" and (row.left or row.leftText) or row
    t = type(t) == "string" and t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") or ""
    local n, words = t:match("^%s*%+(%d+)%s+([%a ]-)%s*$")
    if not n then n, words = t:match("^%s*%+(%d+)%s+(%a+ every 5 sec)%.?%s*$") end -- of Concentration
    if not n then n = t:match("^%s*Critical Hit %+(%d+)%%%s*$"); words = n and "crit" end -- of Critical Strike
    for i = 1, words == "All Resistances" and #ALL_RES or 1 do
      local k = words == "All Resistances" and ALL_RES[i] or (words == "crit" and "crit") or LINE_STAT[words or ""]
      if k and not (seen and seen[k]) then out[k] = (out[k] or 0) + tonumber(n) end
    end
  end
  return out
end

-- #898 B1: a point of one school's spell damage in the stat-table score: spell power's weight times the share of
-- the class's damage spells (one per ability) in that school; a healer's none (heals take none)
local shares = {}
function E.SchoolWeight(key, spw, cls, role)
  local school = SCHOOL_KEY[key]
  if not school then return nil end
  if role == "healer" or not spw or spw == 0 then return 0 end
  cls = tostring(cls or ""):upper()
  local t = shares[cls]
  if not t then
    local ok, doc = pcall(M.Ensure, cls)
    if not (ok and type(doc) == "table" and type(doc.abilities) == "table") then return 0 end
    local n
    t, n = {}, 0
    for _, ranks in pairs(doc.abilities) do
      local s
      for _, ef in ipairs(type(ranks) == "table" and type(ranks[1]) == "table" and ranks[1].effects or {}) do
        if not s and tostring(ef.kind):find("damage", 1, true) and ef.school and ef.school ~= "physical" then s = ef.school end
      end
      if s then t[s], n = (t[s] or 0) + 1, n + 1 end
    end
    for s, c in pairs(t) do t[s] = c / n end
    shares[cls] = t
  end
  return spw * (t[school] or 0)
end

-- A stat table (GetItemStats keys) plus the tooltip lines' effects as average stats, for a role (#775: the bag
-- scan's and the tooltip's scores). Mount and run speed are no stats; a block proc's damage is weapon DPS; an
-- absorb a second is the Stamina that lives as long (#893: ABSORB_STA_S).
function E.Fold(stats, lines, role, k)
  local recs = E.Read(lines)
  local seen = {}
  for s, key in pairs(KEY) do if stats and stats[key] then seen[s] = true end end
  local sfx = E.LineStats(lines, seen) -- #898: a suffix's stats GetItemStats left out
  if not recs and not next(sfx) then return stats end
  local out = {}
  for key, v in pairs(stats or {}) do out[key] = v end
  for s, n in pairs(sfx) do if KEY[s] then out[KEY[s]] = (out[KEY[s]] or 0) + n end end
  if not recs then return out end
  local got = {}
  k = k or M.K
  for s, t in pairs(E.EquipStats(recs)) do -- #898 G3: the tooltip's line, plus what GetItemStats has beyond it
    local n = tonumber(out[KEY[s]])
    if n then out[KEY[s]] = (n - t >= REST) and (n - t) or nil end
  end
  for _, rec in ipairs(recs) do price(rec, k, got, { purpose = PURPOSE[role] or "leveling", dps = true }) end
  for _, eff in ipairs(got) do
    for stat, amt in pairs(eff.stats or {}) do
      local s, n = stat, amt * (tonumber(eff.uptime) or 0)
      if s == "shield_ps" then s, n = "sta", n * k.ABSORB_STA_S / k.HEALTH_PER_STA end
      if KEY[s] then out[KEY[s]] = (out[KEY[s]] or 0) + n end
    end
  end
  return out
end

-- A tooltip line read as an absorb or self heal (#893): never a damage proc.
function E.Absorbs(text)
  local rec = E.ReadLine(text)
  for _, ex in ipairs(rec and rec.extra or {}) do
    if ex.kind == "heal" or ex.aura == 69 then return true end
  end
  return false
end

-- An item with a mount speed effect (#775: ride-only, swapped on to ride).
function E.Rides(item)
  for _, key in ipairs({ "use", "equip", "effects" }) do
    for _, rec in ipairs(type(item) == "table" and type(item[key]) == "table" and item[key] or {}) do
      for _, ex in ipairs(rec.extra or {}) do if ex.aura == 130 then return true end end
    end
  end
  return false
end

-- The item without its mount speed: a combat comparison against a ride-only trinket (#775).
function E.Unmounted(item)
  if not E.Rides(item) then return item end
  local out = {}
  for key, v in pairs(item) do out[key] = v end
  out.unmounted = true -- its rows by id (#962)
  for _, key in ipairs({ "use", "equip", "effects" }) do
    if type(item[key]) == "table" then
      local recs = {}
      for _, rec in ipairs(item[key]) do
        local r, extra = {}, {}
        for f, v in pairs(rec) do r[f] = v end
        for _, ex in ipairs(rec.extra or {}) do if ex.aura ~= 130 then extra[#extra + 1] = ex end end
        r.extra = extra
        recs[#recs + 1] = r
      end
      out[key] = recs
    end
  end
  return out
end

function E.Mods()
  local out = { stun = 0, slow = 0, skill = {}, struck = {}, marks = 0 }
  for stat in pairs(MODS) do out[stat] = 0 end
  return out
end

-- The race's weapon skill and the items', a two-handed kind's only with a two-handed weapon (gear_scored.skills).
function E.Skills(racial, mods, twohand)
  local out = {}
  for kind, n in pairs(racial or {}) do out[kind] = n end
  for name, n in pairs(mods.skill) do
    local two, kind = name:match("^skill(2?)_(%w+)$")
    if kind == "feral" or (two == "2") == (twohand and true or false) then out[kind] = (out[kind] or 0) + n end
  end
  return out
end

-- The sheet's share of the mob's damage still landing after stuns and slows; immune: the share a stun misses (a boss).
function E.Stopped(mods, immune)
  return max(0.2, 1 - min(mods.stun * (1 - (immune or 0)), 0.8)) * max(0.2, 1 - min(mods.slow, 0.8))
end
