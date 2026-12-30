-- The model on catalog rows (#1045): a row of data/gear/items.json as the model's item, and the calls the website and
-- the tools make through tools/gearlua.py. The only reader of a catalog row; the game's own items come from gear/Live.lua.
local _, DR = ...
local M = DR.GearMath
local G = M._
local abs, max, ipairs, pairs = math.abs, math.max, ipairs, pairs

M.CATALOG_STAT = { heal = "healing" } -- catalog `heal` is the healing total (#898 W1)
local SKILL = { axe2h = "axe", mace2h = "mace", sword2h = "sword" }
local RANGED = { bow = true, gun = true, crossbow = true, thrown = true, wand = true }

-- The swing the model scores from a row's damage, speed and type; a built `weapon` wins.
local function weapon(row)
  if type(row.weapon) == "table" and (tonumber(row.weapon.speed) or 0) > 0 then return row.weapon end
  local speed, dmg = tonumber(row.speed) or 0, row.dmg
  if row.kind ~= "weapon" or speed <= 0 or not (dmg and dmg[1]) then return nil end
  local d
  for _, x in ipairs(dmg) do if not d and (x.school == nil or x.school == "physical") then d = x end end
  d = d or dmg[1]
  return { min = d.min, max = d.max, speed = speed, dps = row.dps, skill = SKILL[row.type] or row.type or "sword",
    ranged = RANGED[row.type] }
end

-- "+N Attack Power" has a melee aura (ap) and a ranged one (rap); rap counts only above ap (#898 H1)
function M.RapAboveAp(st)
  local ap, rap = st.ap or 0, st.rap or 0
  if ap == 0 or rap == 0 or (ap > 0) ~= (rap > 0) then return st end
  st.rap = abs(rap) > abs(ap) and rap - ap or nil
  return st
end

function M.CatalogStats(stats)
  local out = {}
  for k, v in pairs(stats or {}) do
    k = M.CATALOG_STAT[k] or k
    out[k] = (out[k] or 0) + (tonumber(v) or 0)
  end
  return out
end

-- A catalog row as the model's item. Changes and returns `row`, the caller's own copy; a model item stays as it is.
function M.FromCatalog(row)
  row.weapon = weapon(row)
  row.stats = M.RapAboveAp(M.CatalogStats(row.stats))
  if row.slot == "shield" then row.shield = true end
  if row.shield and (tonumber(row.block_value) or 0) == 0 then row.block_value = row.block end
  if type(row.proc) == "table" and row.proc[1] then row.procs, row.proc = row.proc, nil end -- priced by id (EffectData)
  if type(row.proc) == "table" and next(row.proc) == nil then row.proc = nil end -- an empty list is no proc, as in the game
  return row
end

-- ------------------------------------------------------------------ where an item goes
local EQUIP = { off = "offhand", shield = "offhand", holdable = "offhand", thrown = "ranged", relic = "ranged",
  weapon = "mainhand", twohand = "mainhand" }
M.PAIRED = { "finger", "trinket" }
local PAIRED = { finger = true, trinket = true }

function M.EquipSlot(item, default)
  local slot = item.slot or default
  return item.shield and "offhand" or EQUIP[slot] or slot
end

-- The places in char.items that stay when `item` is worn (#908): a two-hander and an off-hand clear each other; a third
-- ring or trinket replaces the worn one the goal misses least.
-- ctx.kept holds the answer for a ring and a trinket: the same for every one of a list.
function M.Kept(char, item, ctx)
  local slot, two = M.EquipSlot(item, "mainhand"), M.TwoHander(item)
  local memo = PAIRED[slot] and not two and ctx and ctx.kept
  if memo and memo[slot] and memo.char == char then return memo[slot] end
  local kept, pair = {}, {}
  for i, it in ipairs(char.items or {}) do
    local s = M.EquipSlot(it)
    if not ((s == slot and not PAIRED[slot]) or (two and s == "offhand") or (slot == "offhand" and M.TwoHander(it))) then
      kept[#kept + 1] = i
      if PAIRED[slot] and s == slot then pair[#pair + 1] = #kept end
    end
  end
  if #pair >= 2 then
    local best, at
    for _, p in ipairs(pair) do
      local probe = G.copy_char(char)
      probe.items = {}
      for q, i in ipairs(kept) do if q ~= p then probe.items[#probe.items + 1] = char.items[i] end end
      local g = M.Goal(probe, ctx)
      if not best or g > best then best, at = g, p end
    end
    table.remove(kept, at)
  end
  if memo then
    if memo.char ~= char then ctx.kept = { char = char }; memo = ctx.kept end
    memo[slot] = kept
  end
  return kept
end

-- M.Wear for a catalog: a ring or trinket beside the other one (the game's M.Wear is told which one goes, gear/Live.lua).
function M.Put(char, item, ctx)
  local nxt = G.copy_char(char)
  local items = {}
  for n, i in ipairs(M.Kept(char, item, ctx)) do items[n] = nxt.items[i] end
  items[#items + 1] = item
  nxt.items = items
  return nxt
end

-- ------------------------------------------------------------------ the calls
-- over: {k, spec, talents, builds}; k holds every constant or only the changed ones.
function M.CatalogCtx(over)
  local ctx = M.Ctx(over)
  ctx.wear, ctx.kept, ctx.fx = M.Put, {}, {}
  return ctx
end

-- The worn rows and loose points of `char` as the model reads them, in place.
function M.CatalogChar(char)
  for _, it in ipairs(char.items) do M.FromCatalog(it) end
  char.stats = M.CatalogStats(char.stats)
  return char
end

-- race, spec, PvP type and role of the character, as the class data spells them; an unknown name is an error.
function M.Names(race, class, spec, pvpType)
  local doc = M.Ensure(class)
  local raceName = G.race_row(doc, race)
  if not raceName then error("no race " .. tostring(race)) end
  local specName = G.spec_row(doc, spec)
  if not specName then error("no spec " .. tostring(spec) .. " for " .. tostring(class)) end
  return raceName, specName, M.PvpType(pvpType)
end

-- The goal of each row worn, in order; `partner` is the one-hander that goes with an off-hand over a two-hander.
function M.Goals(char, rows, ctx, partner)
  local out = {}
  for i, row in ipairs(rows) do out[i] = M.Goal((M.WearLoadout(char, row, partner, ctx)), ctx) end
  return out
end

-- An enchant's effect rows with a share of the wearer's own sheet as points: `x` {stat = share}, `hp` of the health (#1264).
local function ownShare(rows, sheet)
  local out = {}
  for i, row in ipairs(rows) do
    local r = {}
    for key, v in pairs(row) do r[key] = v end
    if row.x then
      r.x, r.st = nil, {}
      for stat, share in pairs(row.x) do r.st[stat] = share * (tonumber(sheet().stats[stat]) or 0) end
    end
    if row.hp then r.hp, r.shield = nil, row.hp * sheet().health end
    out[i] = r
  end
  return out
end

-- The goal with each enchant on the slot, in order; `rows` are effects as an item's (E.Rows), `dmg` is damage a swing of the weapon there. One that adds nothing
-- the model reads gives false.
function M.EnchantGoals(char, slot, rows, ctx)
  local out, ranged, sh = {}, slot == "ranged", nil
  local function sheet() sh = sh or M.Run(char, ctx).sheet; return sh end
  for i, row in ipairs(rows) do
    local worn = (row.stats or row.rows) and M.FromCatalog({ slot = "enchant_" .. slot, stats = row.stats or {} })
    if row.rows then worn.rows, worn.bare = ownShare(row.rows, sheet), true end -- bare: no tie-break mark
    local nxt = worn and M.Put(char, worn, ctx) or char
    local at = row.dmg and G.main_weapon(nxt.items, ranged)
    local speed = at and tonumber(nxt.items[at].weapon.speed) or 0
    if speed > 0 then nxt = G.weapon_bump(nxt, row.dmg / speed, 0, ranged) end
    out[i] = nxt ~= char and M.Goal(nxt, ctx)
  end
  return out
end

-- The hit, crit, crush and armor caps of a run: {id, mob, more, need, text, src}.
function M.Caps(char, done, ctx)
  if G.Pvp.PURPOSES[done.purpose] then return M.PvpCaps(done.sheet) end
  local sh, flat = done.sheet, {}
  for k, v in pairs(sh) do flat[k] = v end
  flat.skill = G.weapon_skill(sh, (sh.weapons or {}).main)
  flat.taunt = DR.GearTable.Taunt(char.class)
  return (DR.GearTable.Lines(flat, G.kn(ctx)))
end

-- A run for a reader outside the model: the leveling goal's seconds and the PvP numbers beside the sheet.
function M.Answer(char, ctx, full)
  local done = full and M.Report(char, ctx) or M.Run(char, ctx)
  local k = G.kn(ctx)
  done.sources = done.sources or {}
  if done.purpose == "leveling" then
    done.leveling = {}
    G.cycle_s(done.sheet, done.breakdown, k, done.leveling)
  end
  if done.pvp then done.utility, done.pvp.utility, done.pvp.type = done.pvp.utility, nil, M.PvpType(char.pvp_type) end
  if full then
    done.caps = M.Caps(char, done, ctx)
    for _, row in ipairs(done.caps) do done.sources[row.src] = true end
    done.weakest = G.weakest(done.sources)
  end
  return done
end

-- Agility and Intellect for one percent of crit, dodge and spell crit at the level; a class without one has none.
function M.ClassRates(class, level)
  local row, out = M.Ensure(class).class or {}, {}
  for _, key in ipairs({ "agi_per_crit", "agi_per_dodge", "int_per_spell_crit" }) do out[key] = (G.per(row, key, level)) end
  return out
end

-- What a `mob` of that level asks of a character with no gear (the Gear page's caps): skills = weapon skill over level x 5.
function M.CapsAt(level, mob, skills, k)
  local GT = DR.GearTable
  local tab = GT.Mob({ level = level, defense = 5 * level }, mob, k)
  local out = { melee_hit = GT.MeleeHitCap(level, mob, 5 * level), spell_hit = GT.SpellHitCap(level, mob),
    crit_defense = GT.CritDefense(mob, k), crit = tab.crit, crush = tab.crush_raw, skill = {} }
  for i, s in ipairs(skills) do out.skill[i] = GT.MeleeHitCap(level, mob, 5 * level + s) end
  return out
end

-- The set bonuses each row breaks or completes worn the way its score wears it (#1052), false for none and for a row worn
-- already. weights, goal, pvpType: as Sets.Worth's.
function M.SetSwaps(char, rows, weights, goal, pvpType, ctx)
  local S, before, has, out = DR.GearSets, {}, {}, {}
  for n, it in ipairs(char.items) do before[n], has[it.id or 0] = it.id or 0, true end
  for i, row in ipairs(rows) do
    local after = { row.id }
    for _, n in ipairs(has[row.id] and {} or M.Kept(char, row, ctx)) do after[#after + 1] = before[n] end
    local ch = has[row.id] and {} or S.Change(before, after, pvpType ~= nil)
    S.Worth(ch, weights, goal, pvpType)
    out[i] = #ch > 0 and ch
  end
  return out
end

-- ------------------------------------------------------------------ the owned gear (#1052)
-- A candidate is GearRank's {key, where, id, loc, item, score}; hand: a worn hand piece's, "main" or "off".
local SLOT = { cloak = "back", mainhand = "weapon" }
local HELD = { INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }
local function sc(c) return c and c.score or 0 end
-- #1385: the margin (score percent) a piece must be beaten by: a share of what it adds. nil: not known, the fixed margin.
-- No piece: a free place, none once the candidates say what they add (`relative`).
local relative = false
local function edge(p)
  if not p then return relative and 0 or nil end
  local Ed = DR.GearEdge
  if not (Ed and p.adds) then return nil end
  return Ed.Margin(p.adds / 100, p.enchanted) * 100
end
-- past the margin `m` (nil: the fixed tie margin); a score is percent
local function ahead(d, m)
  if m == nil then return DR.GearPair.Side(d / 100) > 0 end
  return d > 0 and d >= m
end
local function up(a, b) if a.score ~= b.score then return a.score > b.score end return a.n < b.n end -- better first, then as given
local function list(...) local out = {}; for i = 1, select("#", ...) do out[#out + 1] = (select(i, ...)) end return out end

-- The pieces GearRank marked best as the hands to wear: main (a two-hander too) and off. A worn piece keeps its hand, unless
-- the other one fits the main hand only.
local HAND_RANK = { INVTYPE_WEAPONMAINHAND = 9, INVTYPE_WEAPONOFFHAND = -9 }
local function hands(all)
  local two, main, off, held
  local function rank(c) return (c.hand == "main" and 4 or c.hand == "off" and 0 or 2) + (HAND_RANK[c.loc] or 0) end
  for _, c in ipairs(all) do
    if not c.best then -- not worn
    elseif c.loc == "INVTYPE_2HWEAPON" then two = c
    elseif HELD[c.loc] then held = c
    elseif DR.GearRank.GroupOf(c.loc, true) == "onehand" then
      if not main or rank(c) > rank(main) or (rank(c) == rank(main) and c.score > main.score) then main, off = c, main else off = c end
    end
  end
  if main and rank(main) < 0 then main, off = nil, main end
  if held and (not off or held.score > off.score) then off = held end
  if two and two.score > sc(main) + sc(off) then return two, nil, true end -- (an off-hand with no main hand to go with it)
  return main, off, false
end

-- on[key] = the worn piece it replaces (true: a free place) for each of `new` that is not worn and past the tie margin.
-- cands: its group; #1253: over an off-spec piece it is measured against the best other one owned.
local function change(on, worn, new, places, cands)
  local out, come, stay = {}, {}, {}
  for _, c in ipairs(new) do stay[c] = true; if c.where ~= "worn" then come[#come + 1] = c end end
  for _, c in ipairs(worn) do if not stay[c] then out[#out + 1] = c end end
  table.sort(out, function(a, b) return up(b, a) end)
  table.sort(come, up)
  for i, c in ipairs(come) do
    local over = out[i - max(0, places - #worn)]
    if over and over.offSpec and cands then over = DR.GearOffSpec.Baseline(cands, c) end
    if c.resWin or c.domWin or ahead(c.score - sc(over), edge(over)) then on[c.key] = over or true end
  end
end

-- Two worn rings or trinkets, the better first: {keys, gap}; tie: neither is the weaker one.
local function pairOf(some)
  table.sort(some, up)
  local a, b = some[1], some[2]
  if not a then return nil end
  return { keys = list(a.key, b and b.key), gap = b and a.score - b.score or nil,
    tie = b and not ahead(a.score - b.score, edge(b)) or nil }
end

-- The owned gear for one spec: doll = the set to wear as {key, slot}, base = the score a new piece of each slot must beat
-- (the weaker of two; a weapon swap brings or drops its partner; no offhand: none goes with the two-hander), up = the
-- pieces to put on (tie: equal but for more resistance), pairs = the worn rings and trinkets and the doll's. dual: two one-handers worn. sets, who: gear/OffSpec.lua IsOff's (#1253).
function M.Owned(all, dual, sets, who)
  local R, S, hand = DR.GearRank, DR.GearSituational, {}
  for i, c in ipairs(all) do
    c.n, c.unit, c.tie = i, "%", S.Points(c.item) * S.K.RES_TIE
    c.offSpec = sets and who and c.where == "worn" and DR.GearOffSpec.IsOff(sets, c.id, who) or nil
    if c.hand then hand[c.loc == "INVTYPE_2HWEAPON" and "two" or c.hand] = c end
  end
  relative = false
  for _, c in ipairs(all) do relative = relative or c.adds ~= nil end
  local groups = R.Groups(all, dual)
  R.Best(all, groups, dual)
  local out = { doll = {}, base = {}, up = {}, pairs = {}, margin = R.Margin() * 100, margins = relative and {} or nil }
  local on, tied = {}, {}
  for _, c in ipairs(all) do tied[c.key] = c.resWin end
  for g, cands in pairs(groups) do
    if g ~= "mainhand" and g ~= "onehand" and g ~= "offhand" then
      local worn, best, slot, low, lowC = {}, {}, SLOT[g] or g, nil, nil
      for _, c in ipairs(cands) do
        if c.where == "worn" then worn[#worn + 1] = c end
        if c.best then best[#best + 1], low = c, math.min(low or c.score, c.score); out.doll[#out.doll + 1] = { key = c.key, slot = slot } end
        if c.best and c.score == low then lowC = c end
      end
      change(on, worn, best, cands.cap, cands)
      out.base[slot] = #best == cands.cap and low or 0
      if relative then -- #1385: the slot's margin is its weakest best piece's; one to put on adds what it replaces does, and its gain
        local over = lowC and on[lowC.key]
        if over == true then lowC.adds = max(0, lowC.score)
        elseif over and over.adds then lowC.adds = max(0, over.adds + lowC.score - over.score) end
        out.margins[slot] = #best == cands.cap and (edge(lowC) or out.margin) or 0
      end
      if cands.cap == 2 then out.pairs[slot] = { now = pairOf(worn), doll = pairOf(best) } end
    end
  end
  local main, off, two = hands(all)
  if main then out.doll[#out.doll + 1] = { key = main.key, slot = "weapon" } end
  if off then out.doll[#out.doll + 1] = { key = off.key, slot = "offhand" } end
  local was = list(hand.two or hand.main, hand.off)
  if #was > 0 and two ~= (hand.two ~= nil) then -- a two-hander for a pair, or a pair for it: one change
    if ahead(sc(main) + sc(off) - sc(was[1]) - sc(was[2])) then
      for _, c in ipairs(list(main, off)) do
        local over = was[1].offSpec and DR.GearOffSpec.Baseline(groups[(R.GroupOf(c.loc, dual))], c, was[1])
        if c.where ~= "worn" and (not over or ahead(c.score - over.score, edge(over))) then on[c.key] = over or true end
      end
    end
  elseif dual then change(on, was, list(main, off), 2, groups.onehand)
  else
    change(on, list(hand.two or hand.main), list(main), 1, groups.mainhand)
    change(on, list(hand.off), list(off), 1, groups.offhand)
  end
  local base, with = out.base, two and R.Hands(all, dual) or { main = main, off = off }
  if two then
    base.twohand, base.weapon, out.two = main.score, main.score - sc(with.off), main.key
    base.offhand = with.main and main.score - with.main.score or nil
  else
    local pairOfOnes = dual and main and off and not HELD[off.loc]
    base.twohand, base.offhand = sc(main) + sc(off), sc(off)
    base.weapon = pairOfOnes and math.min(main.score, off.score) or sc(main)
  end
  for key, over in pairs(on) do out.up[#out.up + 1] = { key = key, over = over ~= true and over.key or nil, tie = tied[key] } end
  return out
end

-- The situational part of the same candidates, unscored ones too: {lines = {[key] = line}, listed = {[key] = true}, sets =
-- {{id, name, stat, total, pieces = {{key, n}}, fights}}} (gear/Situational.lua).
function M.Situational(all, dual, role, cls)
  local S, out = DR.GearSituational, { sets = {} }
  out.lines, out.listed = S.Keep(all, dual, role, cls)
  for i, set in ipairs(S.Sets(all, dual, cls)) do
    local row = { id = set.def.id, name = set.def.name, stat = set.def.stat, total = 0, pieces = {}, fights = S.Fights(set.def, role, cls) }
    for n, p in ipairs(set.pieces) do row.pieces[n], row.total = { key = p.c.key, n = p.n }, row.total + p.n end
    out.sets[i] = row
  end
  return out
end

-- ------------------------------------------------------------------ the Gear page's stat sheet
local DEFENSES = { dodge = "dodge", parry = "parry_base", block = "block_base" }

-- The defenses for the caps: the armory's own numbers win. They count defense already, which GT.Mob adds, so it goes.
local function defenses(sh, shown, k)
  local d = { level = sh.level, defense = shown.defense or sh.defense, can_parry = sh.can_parry, can_block = sh.can_block }
  local counted = k.DEFENSE_PER_POINT * (d.defense - 5 * sh.level)
  for name, field in pairs(DEFENSES) do
    d[field] = shown[name] and shown[name] - counted or sh[field]
    if shown[name] and name ~= "dodge" then d["can_" .. name] = shown[name] > 0 end
  end
  return d
end

-- What each mob level asks: the need, what the character has and what is missing, per cap.
local function pageCaps(sh, shown, mobs, k)
  local GT, d, skill, out = DR.GearTable, defenses(sh, shown, k), G.weapon_skill(sh, sh.weapons.main), {}
  local avoid = GT.Mob(d, sh.level, k).raw_avoid
  local function row(cap, mob, have, need, whole)
    local gap = max(0, need - have)
    if gap <= 1e-6 then gap = 0 elseif whole then gap = math.ceil(gap - 1e-6) end
    out[#out + 1] = { cap = cap, level = mob, have = have, need = need, gap = gap }
    return out[#out]
  end
  for _, mob in ipairs(mobs) do
    local tab = GT.Mob(d, mob, k)
    row("uncrittable", mob, d.defense, GT.CritDefense(mob, k), true).chance = tab.crit
    row("crush", mob, avoid, tab.crush_raw > 0 and avoid + 100 - tab.raw_avoid or 0).chance = tab.crush_raw
    row("hit", mob, sh.hit, GT.MeleeHitCap(sh.level, mob, skill)).bare = GT.MeleeHitCap(sh.level, mob, 5 * sh.level)
    row("spell_hit", mob, sh.spell_hit, GT.SpellHitCap(sh.level, mob))
  end
  local even = GT.Mob(d, sh.level, k)
  return out, { miss = even.miss, dodge = even.dodge, parry = even.parry, block = even.block, skill = skill - 5 * sh.level }
end

-- What the caps count (#1262, #1265): Defense, the swing a mob of the level loses to miss, dodge, parry and block, and hit.
local RAW = { "defense", "dodge", "parry_base", "block_base", "hit", "spell_hit" }
local ADDS = { "agi", "defense", "dodge", "parry", "block", "hit", "spell_hit" }

-- The rows of the talents taken without what is up only part of the time (Redoubt): the caps count what always holds.
local function standing(class, build)
  local out = {}
  for _, row in ipairs(M.Ensure(class).talents or {}) do
    if build[row.name] then
      local kept = {}
      for _, e in ipairs(row.effect or {}) do if not e.uptime then kept[#kept + 1] = e end end
      out[#out + 1] = { name = row.name, gear = row.gear, src = row.src, effect = kept }
    end
  end
  return out
end

-- Each source alone against the bare character, as {defense, avoid, hit, spell_hit}: `from`, a worn item {id}, a set bonus
-- {set, count}, an enchant {enchant, slot} or a talent of the character's own build (`build`: ranks by name) {talent, rank}; `bare`, with none of them;
-- `adds`, one point of each item stat; `talents`, what the talents add to the sheet's own fields.
local function capSources(char, ctx, items, build, k)
  local worn, from, own, rows, blank = char.items, {}, {}, ctx.talents, nil
  for _, it in ipairs(items) do
    if it.shield or it.slot == "shield" then blank = { slot = it.slot, shield = it.shield, stats = {} } end
  end
  local function sheet(it, talents)
    char.items, char.talents = { it or blank, it and blank }, talents or {}
    return (G.sheet(char, ctx))
  end
  local function caps(sh)
    return { defense = sh.defense, avoid = DR.GearTable.Mob(sh, sh.level, k).raw_avoid, hit = sh.hit, spell_hit = sh.spell_hit }
  end
  local bareSheet = sheet()
  local bare, adds = caps(bareSheet), {}
  local function over(sh)
    local out, any = {}, false
    for name, n in pairs(caps(sh)) do
      n = math.floor((n - bare[name]) * 1e6 + 0.5) / 1e6
      if n ~= 0 then out[name], any = n, true end
    end
    return any and out
  end
  local function add(e, sh) e.adds = over(sh); if e.adds then from[#from + 1] = e end end
  for i, it in ipairs(items) do
    local b = worn[i].bonus
    local set = b and DR.GearSets.Get(b[1])
    add(set and { set = set.name, count = set.bonuses[b[2]].count } or worn[i].enchant and { enchant = worn[i].enchant, slot = it.slot:gsub("^enchant_", "") .. "" }
      or { id = worn[i].id }, sheet(it))
  end
  for _, stat in ipairs(ADDS) do adds[stat] = over(sheet({ slot = "neck", stats = { [stat] = 1 } })) or {} end
  ctx.talents = standing(char.class, build or {})
  for _, row in ipairs(ctx.talents) do
    local sh = sheet(nil, { [row.name] = build[row.name] })
    for _, field in ipairs(RAW) do own[field] = (own[field] or 0) + sh[field] - bareSheet[field] end
    add({ talent = row.name, rank = build[row.name] }, sh)
  end
  ctx.talents, char.items, char.talents = rows, items, {}
  return { from = from, bare = bare, adds = adds, talents = own }
end

-- The character's own sheet (#1052): naked stats, worn items and set bonuses that always hold; only the caps' stats count
-- `build`, the talents taken (#1262, #1265). gives = what a stat adds: the sheet against the same one without the stat.
-- mobs: the levels to show caps for; shown: the armory's defense, dodge, parry and block.
function M.PageSheet(char, mobs, shown, ctx, build)
  local k, GT, items = G.kn(ctx), DR.GearTable, {}
  ctx.talents, ctx.builds, char.owned, char.form, char.talents, char.standing = {}, {}, nil, "none", {}, true
  local worn = DR.GearSets.With(char.items)
  for i, it in ipairs(worn) do -- no id: the bonuses and the effects are named here, once
    local rows = M.Effects.Rows(it)
    local always = rows and {}
    for _, r in ipairs(rows or {}) do if r.on == "equip" and (r.w or 1) >= 1 then always[#always + 1] = r end end
    items[i] = { slot = it.slot, hands = it.hands, shield = it.shield, stats = it.stats, armor = it.armor, block_value = it.block_value,
      weapon = it.weapon, equip = it.equip, rows = always }
  end
  char.items = worn
  local sources = capSources(char, ctx, items, build, k)
  local function run(stats)
    char.stats = stats or {}
    local sh, _, gear = G.sheet(char, ctx)
    for field, n in pairs(sources.talents) do sh[field] = sh[field] + n end
    sh.regen, sh.even = G.spirit_regen(sh, k) * 5, GT.Mob(sh, sh.level, k)
    return sh, gear
  end
  local sh, gear = run()
  local out = { level = sh.level, stats = sh.stats, base = {}, gear = gear, gives = {}, ap = sh.ap, crit = sh.melee_crit, armor = sh.armor,
    defense = sh.defense, sources = sources, dodge = sh.even.dodge, parry = sh.can_parry and sh.even.parry or nil, block = sh.can_block and sh.even.block or nil,
    block_value = sh.shield and sh.block_value or nil, health = sh.health, mana = sh.mana, spell_crit = sh.spell_crit, regen = sh.regen,
    mp5 = sh.mp5, sp = sh.sp, healing = sh.healing, from_defense = k.DEFENSE_PER_POINT * (sh.defense - 5 * sh.level),
    reduction = { [60] = G.armor_reduction(sh.armor, 60, k), [63] = G.armor_reduction(sh.armor, 63, k) } }
  local main = sh.weapons.main
  if main and (tonumber(main.dps) or 0) > 0 then out.mh_dps, out.mh_skill = main.dps + sh.ap / k.AP_PER_DPS, main.skill end
  for _, s in ipairs(G.FIVE) do
    local mult = run({ [s] = 1 }).stats[s] - sh.stats[s]
    out.base[s] = sh.stats[s] - gear[s] * mult
    local no = run({ [s] = -sh.stats[s] / mult })
    out.gives[s] = { ap = sh.ap - no.ap, crit = sh.melee_crit - no.melee_crit, dodge = sh.dodge - no.dodge, armor = sh.armor - no.armor,
      block_value = sh.shield and sh.block_value - no.block_value or 0, health = sh.health - no.health, mana = sh.mana - no.mana,
      spell_crit = sh.spell_crit - no.spell_crit, regen = sh.regen - no.regen }
  end
  out.caps, out.even = pageCaps(sh, shown, mobs, k)
  return out
end
