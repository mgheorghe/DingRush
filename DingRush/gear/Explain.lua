-- Gear model, one comparison explained (#1128): the whole change, a line per thing that differs, the goal's parts, a tank's swings.
-- On demand only (the site's compare table): no tooltip or scan calls it. docs/gear/explain.md says what it returns.
local _, DR = ...
local M = DR.GearMath
local G = M._
local abs = math.abs

local function wear(char, item, ctx)
  return (ctx.wear or M.Wear)(char, item, ctx)
end

local function n0(v) return tonumber(v) or 0 end

-- The item's effects that are no plain stat, each with a key and a way to add it to or take it from a copy of an item.
local function effects(item)
  local out = {}
  for i, rec in ipairs(item.equip or {}) do
    if not M.Effects.Plain(rec) then out[#out + 1] = { key = "equip:" .. tostring(rec.spell or i), field = "equip", rec = rec, name = rec.name } end
  end
  for i, rec in ipairs(item.use or {}) do
    out[#out + 1] = { key = "use:" .. tostring(rec.spell or i), field = "use", rec = rec, name = rec.name }
  end
  if item.proc or item.procs then out[#out + 1] = { key = "proc", field = "proc", proc = item.proc, procs = item.procs } end
  local rows = {}
  for _, row in ipairs(M.Effects.Rows(item) or {}) do if not row.own then rows[#rows + 1] = row end end
  if rows[1] then out[#out + 1] = { key = "rows:" .. tostring(item.id or "?"), field = "rows", rows = rows } end
  return out
end

-- A copy of `worn` with one effect `fx` added (from the other item) or taken away (its own).
local function with_effect(worn, fx, add)
  local h = G.copy(worn)
  if fx.field == "equip" or fx.field == "use" then
    local list = {}
    for _, rec in ipairs(worn[fx.field] or {}) do if add or rec ~= fx.rec then list[#list + 1] = rec end end
    if add then list[#list + 1] = fx.rec end
    h[fx.field] = list
  elseif fx.field == "proc" then
    if add then h.proc, h.procs = fx.proc, fx.procs else h.proc, h.procs = nil, nil end
  else
    local list = {}
    for _, row in ipairs(M.Effects.Rows(worn) or {}) do if add or row.own then list[#list + 1] = row end end
    if add then for _, row in ipairs(fx.rows) do list[#list + 1] = row end end
    h.rows = list
  end
  return h
end

local function keys_of(a, b)
  local seen, out = {}, {}
  for _, t in ipairs({ a or {}, b or {} }) do
    for key in pairs(t) do if not seen[key] then seen[key], out[#out + 1] = true, key end end
  end
  table.sort(out, function(x, y) return tostring(x) < tostring(y) end)
  return out
end

-- The goal's parts of one run, the tank's swings beside them.
local function parts_of(char, ctx)
  local terms = {}
  local done = M.Run(char, ctx, terms)
  local swings = terms.swings
  terms.swings = nil
  return terms, swings, done.goal, done.purpose
end

local function side(sw, which)
  return { table = sw[which].table, dps_taken = sw[which].dps_taken, hit = sw[which].hit, blocked = sw[which].blocked,
    crit = sw[which].crit, crush = sw[which].crush }
end

-- char: the character; worn: the item worn in the slot; item: the other one. Percent throughout, of the goal with `worn`.
function M.Explain(char, worn, item, ctx)
  ctx = ctx or M.Ctx()
  local cmp = M.Compare(char, item, worn, ctx)
  local base = (cmp.goal_b ~= nil and cmp.goal_b ~= 0) and cmp.goal_b or 1
  local function worth(h) return (M.Goal(wear(char, h, ctx), ctx) - cmp.goal_b) / base * 100 end
  local lines = {}
  local function line(key, kind, a, b, h, extra)
    local row = { key = key, kind = kind, worn = a, item = b, change = (type(a) == "number" and type(b) == "number") and b - a or nil,
      worth = worth(h) }
    for name, v in pairs(extra or {}) do row[name] = v end
    lines[#lines + 1] = row
  end
  -- the stats, then armor, block value and block, then the resistances
  for _, key in ipairs(keys_of(worn.stats, item.stats)) do
    local a, b = n0((worn.stats or {})[key]), n0((item.stats or {})[key])
    if a ~= b then
      local h = G.copy(worn)
      h.stats = G.copy(worn.stats or {})
      h.stats[key] = (item.stats or {})[key]
      line(key, "stat", a, b, h)
    end
  end
  for _, key in ipairs({ "armor", "block_value", "block" }) do
    local a, b = n0(worn[key]), n0(item[key])
    if a ~= b then
      local h = G.copy(worn)
      h[key] = item[key]
      line(key, "stat", a, b, h)
    end
  end
  for _, school in ipairs(keys_of(worn.res, item.res)) do
    local a, b = n0((worn.res or {})[school]), n0((item.res or {})[school])
    if a ~= b then
      local h = G.copy(worn)
      h.res = G.copy(worn.res or {})
      h.res[school] = (item.res or {})[school]
      line(school .. "_res", "resistance", a, b, h)
    end
  end
  -- the weapon: damage and speed as one line, its dps as the values
  local wa, wb = worn.weapon, item.weapon
  if (wa or wb) and not (wa and wb and wa.min == wb.min and wa.max == wb.max and wa.speed == wb.speed) then
    local h = G.copy(worn)
    h.weapon = wb and G.copy(wb) or nil
    local function dps(w) return w and (n0(w.dps) > 0 and n0(w.dps) or (n0(w.min) + n0(w.max)) / (2 * math.max(n0(w.speed), 0.1))) or 0 end
    line("weapon", "weapon", dps(wa), dps(wb), h, { speed_worn = wa and wa.speed, speed_item = wb and wb.speed })
  end
  -- each effect that is no plain stat: 1 where the item has it
  -- an effect its item's own stats already carry (the Equip line of a stat the row lists) is that stat's line
  local function carried(it, fx)
    return M.Goal(wear(char, with_effect(it, fx, false), ctx), ctx) == M.Goal(wear(char, it, ctx), ctx)
  end
  local mine, theirs, has = effects(worn), effects(item), {}
  for _, fx in ipairs(mine) do has[fx.key] = fx end
  local other = {}
  for _, fx in ipairs(theirs) do other[fx.key] = true end
  for _, fx in ipairs(theirs) do
    if not has[fx.key] and not carried(item, fx) then line(fx.key, "effect", 0, 1, with_effect(worn, fx, true), { name = fx.name }) end
  end
  for _, fx in ipairs(mine) do
    if not other[fx.key] and not carried(worn, fx) then line(fx.key, "effect", 1, 0, with_effect(worn, fx, false), { name = fx.name }) end
  end
  -- the set: the worn item as a piece of the other one's set (or of none), when that completes or breaks a bonus
  if worn.set ~= item.set then
    local h = G.copy(worn)
    h.set = item.set
    line("set", "set", worn.set or 0, item.set or 0, h)
    if lines[#lines].worth == 0 then lines[#lines] = nil end
  end
  table.sort(lines, function(x, y)
    if abs(x.worth - y.worth) > 1e-12 then return abs(x.worth) > abs(y.worth) end
    return x.key < y.key
  end)
  local whole, sum = cmp.delta_pct * 100, 0
  for _, row in ipairs(lines) do sum = sum + row.worth end
  -- the goal's parts with each item
  local ta, sa, ga, purpose = parts_of(wear(char, worn, ctx), ctx)
  local tb, sb, gb = parts_of(wear(char, item, ctx), ctx)
  local terms = {}
  for i, t in ipairs(ta) do
    local o = tb[i]
    terms[i] = { id = t.id, label = (DR.Names and DR.Names.TERMS or {})[t.id], unit = t.unit, counts = t.counts, of = t.of, worn = t.value, item = o.value,
      change_pct = (t.value ~= 0) and (o.value / t.value - 1) * 100 or nil }
  end
  local out = { whole = whole, lines = lines, rest = whole - sum, terms = terms, purpose = purpose,
    goal_worn = ga, goal_item = gb }
  if sa and sb then
    out.swings = { health = { worn = sa.health, item = sb.health },
      pack = { level = sa.pack.level, worn = side(sa, "pack"), item = side(sb, "pack") },
      boss = { level = sa.boss.level, worn = side(sa, "boss"), item = side(sb, "boss") } }
  end
  return out
end
