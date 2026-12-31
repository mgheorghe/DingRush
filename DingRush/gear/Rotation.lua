-- The rotation's rows (#441, #564): a spec's abilities at a level with their rank's numbers, after the talents' and the items'
-- edits. gear/Cast.lua works out what each does. Split from it at #1045.
local _, DR = ...
local M = DR.GearMath
local G = M._
local min, max, ipairs, pairs = math.min, math.max, ipairs, pairs

-- Zero, false and "" are missing, as in the data's Python.
local function on(v)
  return not (v == nil or v == false or v == 0 or v == "")
end

local function flat(ab, sh)
  return (tonumber(ab.flat) or 0) + (tonumber(ab.flat_per_level) or 0) * sh.level
end

-- The client's rank of this level (#379): flat and the coefficient replace flat_per_level when present.
-- Kept by rank list, and by_level's rows by ability list: a ranking asks the same ones thousands of times (#1045). The
-- class data never changes once registered.
local WEAK = { __mode = "k" }
local ranksAt, rowsAt = setmetatable({}, WEAK), setmetatable({}, WEAK)

local function rank_of(doc, ab, level)
  local bag = doc and doc.abilities
  if not bag then return nil end
  local ranks = bag[ab.rank_of or ab.name]
  if not ranks then return nil end
  local at = ranksAt[ranks]
  if not at then at = {}; ranksAt[ranks] = at end
  if at[level] ~= nil then return at[level] or nil end
  local best
  for _, r in ipairs(ranks) do
    local learned = tonumber(r.level) or 0
    if learned <= level then
      if not best or learned > (tonumber(best.level) or 0)
          or (learned == (tonumber(best.level) or 0) and (tonumber(r.rank) or 0) > (tonumber(best.rank) or 0)) then
        best = r
      end
    end
  end
  at[level] = best or false
  return best
end

local function pick_effect(rank, kind)
  local effects = rank and rank.effects
  if not effects then return nil end
  if kind == "per_swing" then
    for _, e in ipairs(effects) do if e.part == "per_swing" then return e end end
  elseif kind == "spell" then
    for _, e in ipairs(effects) do if e.kind == "damage" then return e end end
  elseif kind == "on_block" then
    for _, e in ipairs(effects) do if e.kind == "proc_damage" then return e end end
  elseif kind == "strike" then
    for _, e in ipairs(effects) do if e.kind == "weapon" then return e end end
  elseif kind == "heal" then
    for _, e in ipairs(effects) do if e.kind == "heal" then return e end end
  end
  return nil
end

local function scaled_flat(e, rank, level)
  local lo, hi = tonumber(e.min) or 0, tonumber(e.max) or 0
  local per = tonumber(e.per_level) or 0
  if per ~= 0 then
    local base = tonumber(rank.level) or 0
    local cap = tonumber(rank.client_max_level) or tonumber(rank.max_level) or level
    local span = max(0, min(level, cap) - base)
    lo, hi = lo + per * span, hi + per * span
  end
  return (lo + hi) / 2
end

-- The lowest rank's damage at its own level: the floor of a flat_per_level guess (#564).
local function first_flat(doc, ab)
  local ranks = doc and doc.abilities and doc.abilities[ab.rank_of or ab.name]
  for _, r in ipairs(ranks or {}) do
    local e = pick_effect(r, ab.kind)
    if e then return scaled_flat(e, r, tonumber(r.level) or 0) end
  end
  return nil
end

local function with_rank(char, sh, ab)
  local doc = M.Ensure(char.class)
  if ab.kind == "strike" and ab.flat ~= "rank" then return ab end -- a strike says so when the client's ranks are read (#1509)
  local rank = rank_of(doc, ab, sh.level)
  local e = pick_effect(rank, ab.kind)
  local out = {}
  for k, v in pairs(ab) do out[k] = v end
  if not e then
    local low = ab.flat_per_level and first_flat(doc, ab)
    if not low or flat(ab, sh) >= low then return ab end
    out.flat_per_level, out.flat = nil, low
    return out
  end
  out.flat_per_level = nil
  local n = e.kind == "damage" and tonumber(e.ticks) or 1 -- a channel: one hit a tick (#596)
  out.flat = scaled_flat(e, rank, sh.level) * n
  local sp = (tonumber(e.sp_coef) or 0) * n
  if ab.kind == "heal" then
    if sp ~= 0 then out.healing_coeff = sp end
  elseif sp ~= 0 and ab.kind ~= "strike" then -- a weapon effect's 1 is the client's filler, no spell power
    out.sp_coeff = sp
  end
  out.src, out.rank_flat = rank.classic and "classic" or "game", true
  local cd = tonumber(rank.client_cooldown_s) or tonumber(rank.cooldown_s) or (n > 1 and n * (tonumber(e.every_s) or 1))
  if cd and (ab.kind == "spell" or ab.kind == "on_block") then out.cooldown = cd end
  return out
end

-- A `dot` row (#441): its ticks from the rank, else the row's flat over `dot` seconds, spell power duration / 15 at most 1.
local function with_dot(char, sh, ab, k)
  if not ab.dot or ab.kind ~= "spell" then return ab end
  local out, direct = {}, false
  for key, v in pairs(ab) do out[key] = v end
  local rank = rank_of(M.Ensure(char.class), ab, sh.level)
  local e
  for _, x in ipairs((rank and rank.effects) or {}) do
    if x.kind == "periodic_damage" and on(x.ticks) and not e then e = x end
    if x.kind == "damage" then direct = true end
  end
  if e then
    local ticks = tonumber(e.ticks)
    out.dot_flat, out.dot_sp = scaled_flat(e, rank, sh.level) * ticks, (tonumber(e.sp_coef) or 0) * ticks
    out.dot_s = tonumber(e.duration_s) or tonumber(ab.dot)
  else
    local dur = tonumber(ab.dot)
    out.dot_flat, out.dot_s, direct = flat(ab, sh), dur, false
    out.dot_sp = ab.sp_coeff ~= nil and tonumber(ab.sp_coeff) or min(1, dur / k.DOT_SP_SPAN_S)
  end
  if not direct or not out.rank_flat then out.flat, out.flat_per_level, out.sp_coeff = 0, 0, 0 end
  return out
end

local function apply_edits(abilities, edits, enabled)
  local out = {}
  for _, raw in ipairs(abilities) do
    if not (raw.enabled == false and not enabled[raw.name]) then
      local ab = {}
      for k, v in pairs(raw) do ab[k] = v end
      for _, e in ipairs(edits) do
        if e[1] == ab.name then
          local field, mode, amount = e[2], e[3], e[4]
          local has = ab[field] ~= nil
          local cur = tonumber(ab[field]) or 0
          if field == "cost" and cur <= 0 then mode = nil end -- a row without a cost stays free
          if mode == "mult" then
            local base = 1
            if has then base = cur end
            ab[field] = base * (1 + amount)
          elseif mode == "add" then ab[field] = cur + amount end
        end
      end
      if enabled[ab.name] then ab.enabled = true end
      out[#out + 1] = ab
    end
  end
  return out
end

-- A spell the caster stands and casts; a leveling fight with a cast-time one is a timeline (#441).
local function casts_spell(ab)
  return ab.kind == "spell" and ab.hands ~= "ranged"
end

local COSTED = { spell = true, heal = true, per_swing = true, on_block = true }

-- A cost in percent of the base mana (the client's PowerCostPct: Judgement 6%, Arcane Shot 11%), in mana at the level (#1201).
local function pct_cost(doc, rank, level)
  local pct = tonumber(rank.client_cost_pct)
  if not pct then return nil end
  local pool = doc.pools and doc.pools.mana or {}
  return pct / 100 * (tonumber(pool[min(max(level, 1), 60)]) or 0)
end

-- Before the talent edits, so they apply (#441): rows not learned yet are dropped, cast "rank" takes the rank's
-- cast time, cost "rank" its mana (cost_rank: another spell's); a costed kind takes the client's cost when read. The rows are shared: copy to change.
local function by_level(doc, abilities, level)
  local at = rowsAt[abilities]
  if not at or at.doc ~= doc then at = { doc = doc, often = {} }; rowsAt[abilities] = at end
  if at[level] then return at[level], at end
  local out = {}
  for _, raw in ipairs(abilities) do
    if (tonumber(raw.level) or 0) <= level then
      local ab, rank = {}, rank_of(doc, raw, level)
      for key, v in pairs(raw) do ab[key] = v end
      local secs = raw.cast == "rank" and rank and tonumber(rank.cast_s)
      if secs and secs > 0 then ab.cooldown = secs end
      if raw.cost == "rank" then
        local of = raw.cost_rank and rank_of(doc, { name = raw.cost_rank }, level) or rank -- Judgement's own cost (#1201)
        ab.cost = of and (pct_cost(doc, of, level) or tonumber(of.client_cost) or tonumber(of.mana)) or 0
      elseif rank and rank.client_cost ~= nil and COSTED[raw.kind] then
        ab.cost = rank.client_cost
      end
      out[#out + 1] = ab
    end
  end
  at[level] = out
  return out, at
end

-- After the talent edits: `before` X is off once X is on, `needs` X is on only while X is (#441).
local function replaced(abilities)
  local names, out = {}, {}
  for _, a in ipairs(abilities) do names[a.name or ""] = true end
  for _, a in ipairs(abilities) do
    if not ((a.before and names[a.before]) or (a.needs and not names[a.needs])) then out[#out + 1] = a end
  end
  return out
end

local SETS_MAX = 64
-- The rotation after the talents' and the items' edits: {cast (it has a cast-time spell), hold, tap, all, dealing (each with
-- its rank's numbers)}. Kept by those edits (#1045): only an item that changes an ability makes another. Read only.
local function rotation(char, sh, doc, spec, k)
  local learned, at = by_level(doc, spec.abilities or {}, sh.level)
  local key = { sh.level, k.PET_HOLD or 0, k.ALONE_RANGED_SHARE, k.ENERGY_PER_S, k.DOT_SP_SPAN_S }
  for _, e in ipairs(sh.edits or {}) do
    local n = #key
    key[n + 1], key[n + 2], key[n + 3], key[n + 4] = tostring(e[1]), tostring(e[2]), tostring(e[3]), e[4]
  end
  for name in pairs(sh.enabled or {}) do key[#key + 1] = name end
  key = table.concat(key, "\0")
  at.sets, at.n = at.sets or {}, at.n or 0
  if at.sets[key] then return at.sets[key] end
  local abilities = replaced(apply_edits(learned, sh.edits or {}, sh.enabled or {}))
  local out = { cast = false, dealing = {}, hold = DR.GearTable.PetHold(abilities, sh.level, k),
    tap = { DR.GearTable.LifeTap(abilities, sh.level) } }
  for _, a in ipairs(abilities) do if casts_spell(a) and a.cast == "rank" then out.cast = true end end
  out.all = DR.GearEnergy.Rotate(doc, DR.GearTable.Alone(abilities, out.hold, k), sh.level, k)
  for _, a in ipairs(out.all) do -- Life Tap deals nothing: the goals read it from br.tap (#898)
    if a.kind ~= "mana_from_health" then out.dealing[#out.dealing + 1] = with_dot(char, sh, with_rank(char, sh, a), k) end
  end
  if at.n >= SETS_MAX then at.sets, at.n = {}, 0 end
  at.sets[key], at.n = out, at.n + 1
  return out
end

G.flat, G.rank_of, G.casts_spell, G.by_level = flat, rank_of, casts_spell, by_level
G.replaced, G.apply_edits, G.rotation = replaced, apply_edits, rotation
