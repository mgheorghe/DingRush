-- Situational gear (#938): resistance as the score's tie-break, and the bag pieces kept for a raid fight: the best
-- per slot of each set (gear/SituationalData.lua), fear breakers and undead slaying. The website runs this file too (gear/Catalog.lua M.Situational).
local _, DR = ...

local Situ = {}
DR.GearSituational = Situ

local format, min, max, tsort = string.format, math.min, math.max, table.sort

Situ.K = { RES_TIE = 1e-6, RES_CAP = 100, NAMES = 3 }
local K = Situ.K
local SCHOOLS = { "holy_res", "fire_res", "nature_res", "frost_res", "shadow_res", "arcane_res" }
local WHERE = { worn = 0, bag = 1, bank = 2 }
local MELEE = { WARRIOR = true, ROGUE = true, PALADIN = true, SHAMAN = true, DRUID = true }
local WHO_NAME = { heal = "healer" }

-- The piece's resistance over all schools, at most RES_CAP
function Situ.Points(item)
  local st, n = item and item.stats or {}, 0
  for _, k in ipairs(SCHOOLS) do n = n + (tonumber(st[k]) or 0) end
  return max(0, min(K.RES_CAP, n + 5 * (tonumber(st.all_res) or 0)))
end

-- Who a role is in the fights' list: "tank", "heal", "melee" or "ranged"
function Situ.WhoOf(role, cls)
  if role == "tank" then return "tank" end
  if role == "healer" then return "heal" end
  return MELEE[cls] and "melee" or "ranged"
end

-- The fights of a set the role is in
function Situ.Fights(def, role, cls)
  local who, out = Situ.WhoOf(role, cls), {}
  for _, f in ipairs(def.fights) do if f.who == who or f.who == "all" then out[#out + 1] = f end end
  return out
end

-- "Fire resist set: Ragnaros (tank 315), Vaelastrasz (tank 315)": the role's fights, at most NAMES, then "+N"
function Situ.Line(def, role, cls)
  local parts, more = {}, 0
  for _, f in ipairs(Situ.Fights(def, role, cls)) do
    if #parts < K.NAMES then
      parts[#parts + 1] = f.target and format("%s (%s %d)", f.name, WHO_NAME[f.who] or f.who, f.target) or f.name
    else
      more = more + 1
    end
  end
  if #parts == 0 then return def.name .. ": no fight for this role" end
  return def.name .. ": " .. table.concat(parts, ", ") .. (more > 0 and format(" +%d", more) or "")
end

-- How much a piece brings to a set, or nil when it is no member
function Situ.Amount(def, id, stats)
  if def.items then return def.items[id] and 1 or nil end
  local n = (tonumber(stats and stats[def.stat]) or 0) + (tonumber(stats and stats.all_res) or 0)
  return n >= def.min and n or nil
end

local function forClass(def, cls) return not def.classes or def.classes[cls] end

-- The lines of every set an item fits, else of its keep reasons
function Situ.Lines(id, stats, role, cls)
  for _, list in ipairs({ DR.GearSituationalData.sets, DR.GearSituationalData.keeps }) do
    local out = {}
    for _, def in ipairs(list) do
      if forClass(def, cls) and Situ.Amount(def, id, stats) then out[#out + 1] = Situ.Line(def, role, cls) end
    end
    if #out > 0 then return out end
  end
  return {}
end

-- Per set the pieces of GearRank's {key, where, id, loc, item, score} to keep for it: the most resistance of each slot (two
-- rings, trinkets), then the everyday score. Returns {{def, pieces = {{c, n}}}}; a set without a piece is left out.
function Situ.Sets(cands, dual, cls)
  local D, R, out = DR.GearSituationalData, DR.GearRank, {}
  for _, def in ipairs(D.sets) do
    local pieces = {}
    local groups = {}
    for _, c in ipairs(forClass(def, cls) and cands or {}) do
      local n = Situ.Amount(def, c.id, c.item and c.item.stats)
      local g, cap = R.GroupOf(c.loc, dual)
      if n and g then
        groups[g] = groups[g] or { cap = cap }
        local list = groups[g]
        list[#list + 1] = { c = c, n = n }
      end
    end
    for _, list in pairs(groups) do
      tsort(list, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        if (a.c.score or 0) ~= (b.c.score or 0) then return (a.c.score or 0) > (b.c.score or 0) end
        if a.c.where ~= b.c.where then return (WHERE[a.c.where] or 3) < (WHERE[b.c.where] or 3) end
        return tostring(a.c.key) < tostring(b.c.key)
      end)
      for i = 1, min(list.cap, #list) do pieces[#pieces + 1] = list[i] end
    end
    if #pieces > 0 then out[#out + 1] = { def = def, pieces = pieces } end
  end
  return out
end

-- {[key] = line} of the pieces to keep, the sets' and then the keep list's items; the second answer names the latter's keys.
function Situ.Keep(cands, dual, role, cls)
  local D, out, listed = DR.GearSituationalData, {}, {}
  if not (D and DR.GearRank) then return out, listed end
  for _, set in ipairs(Situ.Sets(cands, dual, cls)) do
    local line = Situ.Line(set.def, role, cls)
    for _, p in ipairs(set.pieces) do out[p.c.key] = out[p.c.key] and (out[p.c.key] .. "; " .. line) or line end
  end
  local seen = {}
  for _, def in ipairs(D.keeps) do
    for _, c in ipairs(cands) do
      if def.items[c.id] and not seen[c.id] then
        seen[c.id] = true
        if not out[c.key] then out[c.key], listed[c.key] = Situ.Line(def, role, cls), true end
      end
    end
  end
  return out, listed
end

-- After GearRank's scan: each bag piece's eval entry says what it is kept for (GearReview.SetKeep reads it)
function Situ.Mark(cands, dual, eval, spec)
  local ok, _, cls = pcall(UnitClass, "player")
  local keep = Situ.Keep(cands, dual, spec and spec.role or "dps", ok and cls or nil)
  for key, ev in pairs(eval or {}) do ev.situ = keep[key] end
end
