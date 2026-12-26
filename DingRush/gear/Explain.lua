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

local function purpose_of(char, ctx)
  return G.purpose(char, ctx.spec or select(2, G.spec_row(M.Ensure(char.class), char.spec)))
end

-- #1310: the rows that only add to stats the item has, under a named condition (Dawnbloom's day): the stat's line holds
-- them. {stat -> {n, when, share}}, and the rows as a set. Crit and hit stay out: a row's is not the stat's (ONE_STAT).
local function folds(char, item, ctx)
  local by, set = {}, {}
  local st, purpose = item.stats or {}, nil
  local k = G.kn(ctx)
  for _, row in ipairs(M.Effects.Rows(item) or {}) do
    local ok = row.when and row.on == "equip" and row.st and next(row.st) ~= nil
    for stat in pairs(ok and row.st or {}) do
      if n0(st[stat]) == 0 or by[stat] or M.ONE_STAT[stat] then ok = false end
    end
    if ok then
      if not purpose then
        purpose = purpose_of(char, ctx)
        if G.Pvp.PURPOSES[purpose] then k = G.kn(G.Pvp.ctx(ctx, char.pvp_type)) end
      end
      local share = M.Effects.Counts(row, char.class, purpose) and M.Effects.Share(row, k, purpose, tonumber(char.level)) or 0
      set[row] = true
      for stat, n in pairs(row.st) do by[stat] = { n = n, when = row.when, share = share } end
    end
  end
  return by, set
end

-- `item`'s rows less one folded stat
local function unfold(item, set, stat)
  local list = {}
  for _, row in ipairs(M.Effects.Rows(item)) do
    if set[row] and row.st[stat] then
      row = G.copy(row)
      row.st = G.copy(row.st)
      row.st[stat] = nil
    end
    if not row.st or next(row.st) ~= nil then list[#list + 1] = row end
  end
  return list
end

-- The item's effects that are no plain stat, each with a key and a way to add it to or take it from a copy of an item.
-- folded: the rows its stat lines hold
local function effects(item, folded)
  local out = {}
  for i, rec in ipairs(item.equip or {}) do
    if not M.Effects.Plain(rec) then out[#out + 1] = { key = "equip:" .. tostring(rec.spell or i), field = "equip", rec = rec, name = rec.name } end
  end
  for i, rec in ipairs(item.use or {}) do
    out[#out + 1] = { key = "use:" .. tostring(rec.spell or i), field = "use", rec = rec, name = rec.name }
  end
  if item.proc or item.procs then out[#out + 1] = { key = "proc", field = "proc", proc = item.proc, procs = item.procs } end
  local rows = {}
  for _, row in ipairs(M.Effects.Rows(item) or {}) do if not row.own and not folded[row] then rows[#rows + 1] = row end end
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
    local list, gone = {}, {}
    for _, row in ipairs(fx.rows) do gone[row] = true end
    for _, row in ipairs(M.Effects.Rows(worn) or {}) do if add or not gone[row] then list[#list + 1] = row end end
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

-- #1310: what each effect line of a healer equals in healing, MP5 or Intellect: its worth over one point's on `worn`.
-- One worth the mark alone (#1086) has no price, so it equals nothing.
local EQUALS, POINTS = { "healing", "mp5", "int" }, 10
local function equals(char, worn, ctx, lines, worth)
  local per
  local mark = (G.kn(ctx).EFFECT_MARK or 0) * 100 * (1 + 1e-6)
  for _, l in ipairs(lines) do
    if l.kind == "effect" and abs(l.worth) > mark then
      if not per then
        local purpose = purpose_of(char, ctx)
        if purpose ~= "heal" and purpose ~= "pvp_heal" then return end
        per = {}
        for _, stat in ipairs(EQUALS) do
          local h = G.copy(worn)
          h.stats = G.copy(worn.stats or {})
          h.stats[stat] = n0(h.stats[stat]) + POINTS
          per[stat] = worth(h) / POINTS
        end
      end
      l.equals = {}
      for _, stat in ipairs(EQUALS) do if per[stat] > 0 then l.equals[stat] = l.worth / per[stat] end end
    end
  end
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
  -- a conditional part of a stat (#1310) goes with it: the values are the plain ones, the worth is of both
  local fa, foldedA = folds(char, worn, ctx)
  local fb, foldedB = folds(char, item, ctx)
  local function under(v, f)
    return f and { when = f.when, label = (DR.Names and DR.Names.CONDITIONS or {})[f.when], value = v + f.n, share = f.share } or nil
  end
  for _, key in ipairs(keys_of(worn.stats, item.stats)) do
    local a, b = n0((worn.stats or {})[key]), n0((item.stats or {})[key])
    local x, y = fa[key], fb[key]
    if a ~= b or (x and x.when) ~= (y and y.when) or (x and x.n) ~= (y and y.n) then
      local h = G.copy(worn)
      h.stats = G.copy(worn.stats or {})
      h.stats[key] = (item.stats or {})[key]
      if y then h.stats[key] = b + y.n * y.share end
      if x then h.rows = unfold(worn, foldedA, key) end
      line(key, "stat", a, b, h, { worn_when = under(a, x), item_when = under(b, y) })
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
  local mine, theirs, has = effects(worn, foldedA), effects(item, foldedB), {}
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
  equals(char, worn, ctx, lines, worth)
  local whole, sum = cmp.delta_pct * 100, 0
  for _, row in ipairs(lines) do sum = sum + row.worth end
  -- the goal's parts with each item
  local ta, sa, ga, purpose = parts_of(wear(char, worn, ctx), ctx)
  local tb, sb, gb = parts_of(wear(char, item, ctx), ctx)
  local terms = {}
  for i, t in ipairs(ta) do
    local o = tb[i]
    terms[i] = { id = t.id, label = (DR.Names and DR.Names.TERMS or {})[t.id], unit = t.unit, counts = t.counts, of = t.of, fact = t.fact, worn = t.value, item = o.value,
      change_pct = (t.value ~= 0 and not t.fact) and (o.value / t.value - 1) * 100 or nil }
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

-- #1274: what each part of `item` adds to the goal when it is worn, as steps from the same slot with a blank item in it, so
-- two items' parts differ by exactly what their goals differ by. Goal units; `slot` is the blank's own goal (what else comes
-- off or stays on). The weapon goes first, so the stats are priced with it in hand; effects (procs, uses, rows) go last.
function M.Split(char, item, partner, ctx)
  ctx = ctx or M.Ctx()
  local on = M.WearLoadout(char, item, partner, ctx)
  local function goal(h)
    local c, list = {}, {}
    for key, v in pairs(on) do c[key] = v end
    for i, it in ipairs(on.items) do list[i] = it end
    list[#list] = h
    c.items = list
    return M.Goal(c, ctx)
  end
  local h = G.copy(item)
  h.id, h.weapon, h.set, h.proc, h.procs, h.res, h.armor, h.block_value, h.block = nil, nil, nil, nil, nil, nil, nil, nil, nil
  h.stats, h.equip, h.use, h.rows = {}, {}, {}, {}
  local last = goal(h)
  local parts = { slot = last }
  local function step(key)
    local now = goal(h)
    if now ~= last then parts[key] = (parts[key] or 0) + now - last end
    last = now
  end
  if item.weapon then h.weapon = item.weapon; step("weapon") end
  for _, key in ipairs(keys_of(item.stats)) do h.stats[key] = item.stats[key]; step(key) end
  for _, key in ipairs({ "armor", "block_value", "block" }) do
    if item[key] then h[key] = item[key]; step(key) end
  end
  for _, school in ipairs(keys_of(item.res)) do
    h.res = h.res or {}
    h.res[school] = item.res[school]
    step(school .. "_res")
  end
  if item.set then h.set = item.set; step("set") end
  h = item
  step("effects")
  return parts
end
