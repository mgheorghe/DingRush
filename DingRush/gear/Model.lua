-- Gear model (#383): one evaluation, the weights and a worn item; the website and the tools run this file too (tools/gearmath.py, #1045).
local _, DR = ...
local M = DR.GearMath
local G = M._
local abs, floor, max = math.abs, math.floor, math.max

function M.Ctx(over)
  over = over or {}
  local k = M.K
  if type(over.k) == "table" then
    k = {}
    for name, v in pairs(M.K) do k[name] = v end
    for name, v in pairs(over.k) do k[name] = tonumber(v) or v end
  end
  return { k = k, spec = over.spec, talents = over.talents, builds = over.builds, wear = over.wear }
end

local function rnd(x)
  return floor(x + 0.5)
end

local function weapon(slot, dps, speed, skill, hands)
  local avg = dps * speed
  local item = { slot = slot, src = "assumed",
    weapon = { min = avg * 0.85, max = avg * 1.15, speed = speed, dps = dps, skill = skill } }
  if hands then item.hands = hands end
  return item
end

-- The typical kit's armor (#595): the class's kit_armor read straight between its levels, 12 a level without one.
function M.KitArmor(doc, level)
  local rows = doc and doc.class and doc.class.kit_armor
  if not rows or #rows < 2 then return 12 * level end
  local lo = { 0, 0 }
  for _, row in ipairs(rows) do
    if level <= row[1] then return lo[2] + (row[2] - lo[2]) * (level - lo[1]) / (row[1] - lo[1]) end
    lo = row
  end
  local a, b = rows[#rows - 1], rows[#rows]
  return b[2] + (b[2] - a[2]) * (level - b[1]) / (b[1] - a[1])
end

function M.DefaultItems(char)
  local doc = M.Ensure(char.class)
  local _, spec = G.spec_row(doc, char.spec)
  local level = tonumber(char.level) or 1
  local kind = (spec and spec.weapons) or "2h"
  local dps = 0.45 * level + 4
  local items = { { slot = "gear", armor = M.KitArmor(doc, level),
    stats = { sta = rnd(0.6 * level), str = rnd(0.4 * level) }, src = "assumed" } }
  if kind == "dw" then
    items[#items + 1] = weapon("mainhand", dps, 2.6, "sword")
    items[#items + 1] = weapon("offhand", dps * 0.75, 1.8, "sword")
  elseif kind == "1h+shield" then
    items[#items + 1] = weapon("mainhand", dps * 0.85, 2.2, "sword")
    items[#items + 1] = { slot = "offhand", shield = true, armor = 8 * level,
      block_value = 4 + 0.3 * level, src = "assumed" }
  elseif kind == "ranged" then
    local wand = char.class == "PRIEST" or char.class == "MAGE" or char.class == "WARLOCK" -- a caster shoots a wand (#588)
    items[#items + 1] = weapon("ranged", dps, 2.6, wand and "wand" or "bow")
  else
    items[#items + 1] = weapon("mainhand", dps * M.K.KIT_2H_DPS, 3.4, "sword", "2h")
  end
  return items
end

function M.Character(race, class, spec, level, opt)
  opt = opt or {}
  class = tostring(class or ""):upper()
  local doc = M.Ensure(class)
  local raceName = G.race_row(doc, race)
  if not raceName then error("no race " .. tostring(race)) end
  local specName = G.spec_row(doc, spec)
  if not specName then error("no spec " .. tostring(spec) .. " for " .. class) end
  local items = {}
  for i, it in ipairs(opt.items or {}) do items[i] = G.copy(it) end
  local stats, talents = {}, {}
  for k, v in pairs(opt.stats or {}) do stats[k] = tonumber(v) or 0 end
  for k, v in pairs(opt.talents or {}) do talents[k] = v end
  local char = {
    race = raceName, class = class, spec = specName, level = floor(tonumber(level) or 1),
    purpose = opt.purpose, items = items, stats = stats, talents = talents,
    form = opt.form, role = opt.role, live = opt.live and G.copy(opt.live) or nil,
    pvp_type = opt.pvp_type ~= nil and M.PvpType(opt.pvp_type) or nil,
    owned = opt.owned, -- item ids in the bags: a set piece counts toward its bonus before it is worn
  }
  if opt.defaults and #char.items == 0 then char.items = M.DefaultItems(char) end
  return char
end

-- terms: a list for the goal's parts (#1128, GearMath.Explain); nil on every scoring path
local function run(char, ctx, terms)
  local doc = M.Ensure(char.class)
  local _, spec = G.spec_row(doc, char.spec)
  spec = ctx.spec or spec
  if not spec then error("no spec " .. tostring(char.spec) .. " for " .. tostring(char.class)) end
  local purpose = G.purpose(char, spec)
  local pvp = G.Pvp.PURPOSES[purpose]
  if pvp then ctx = G.Pvp.ctx(ctx, char.pvp_type) end
  local sh, sources = G.sheet(char, ctx)
  local k = G.kn(ctx)
  if pvp then k.TARGET_HEALTH, k.TARGET_ARMOR = G.Pvp.target(sh.level, k) end
  local br = G.breakdown(char, sh, ctx, pvp and G.Pvp.uses(purpose, k) or purpose, G.target(purpose, sh.level, k))
  for _, row in ipairs(br.abilities) do
    if (row.dps or 0) ~= 0 or (row.threat or 0) ~= 0 or (row.hps or 0) ~= 0 or (row.mps or 0) ~= 0 then
      if row.src then sources[row.src] = true end
    end
  end
  local goal, parts = G.goals[purpose](sh, br, k, sources, terms)
  -- #1086: a researched share of the goal, and a mark for each bonus the model prices at nothing for the role
  local scale = 1 + (sh.goal_pct or 0) / 100 + (k.EFFECT_MARK or 0) * (sh.marks or 0)
  if terms then G.term(terms, "effects", scale, "x", 1) end
  goal = goal * scale
  return { sheet = sh, breakdown = br, goal = goal, purpose = purpose,
    sources = sources, weakest = G.weakest(sources), pvp = parts }
end

-- `char` with one field set, for one run: everything else is shared.
local function with(char, key, v)
  local out = {}
  for n, x in pairs(char) do out[n] = x end
  out[key] = v
  return out
end

-- A Use with a cost counts only when pressing it pays: per such item worn, the larger goal of pressed and not (#1195).
-- goal(variant) -> number; a variant's `unpressed` holds the items left unpressed. nil when no item has such a Use.
local function pressing(char, goal)
  if char.unpressed then return nil end
  local cur, best
  for _, it in ipairs(char.items or {}) do
    if M.Effects.CostlyUse(it) then
      if not cur then cur = with(char, "unpressed", {}); best = goal(cur) end
      local skip = { [it] = true }
      for x in pairs(cur.unpressed) do skip[x] = true end
      local alt = with(char, "unpressed", skip)
      local g = goal(alt)
      if g > best then cur, best = alt, g end
    end
  end
  return cur, best
end
G.pressing = pressing

function M.Run(char, ctx, terms)
  ctx = ctx or M.Ctx()
  local done = {}
  local cur = pressing(char, function(v) done[v] = run(v, ctx); return done[v].goal end)
  if cur and not terms then return done[cur] end
  return run(cur or char, ctx, terms)
end

function M.Goal(char, ctx)
  return M.Run(char, ctx).goal
end

-- The gear check's mark (#391) for a tree and a role: key, word. nil when the check has no such tree.
-- A purpose the check did not run for a tree it knows is Classic only.
local CHECKED_AS = { tank = "tank", healer = "heal", dps = "leveling" }
function M.Confidence(class, tree, role)
  local trees = G.confidence and G.confidence[class or ""]
  if not (trees and type(tree) == "string") then return nil end
  local want = tree:gsub("_", " "):lower()
  if want == "feral" or want == "bear" then want = "feral combat" end
  for name, by in pairs(trees) do
    if name:lower() == want then
      local mark = by[CHECKED_AS[role] or "leveling"]
      if not mark then mark = by.leveling == "no-model" and "no-model" or "classic-only" end
      return mark, (G.confidenceWord and G.confidenceWord[mark]) or mark
    end
  end
  return nil
end

-- The weapon the bump goes to: the ranged one for a spec that fights at range (#439).
local function main_weapon(items, ranged)
  for i, it in ipairs(items or {}) do
    local slot = it.slot
    if it.weapon and slot ~= "offhand" and slot ~= "off" and (slot == "ranged") == ranged then return i end
  end
end

local function weapon_bump(char, dpsAdd, faster, ranged)
  local nxt = G.copy_char(char)
  local i = main_weapon(nxt.items, ranged == true)
  if not i then return nxt end
  local it = G.copy(nxt.items[i])
  local w = it.weapon
  nxt.items[i] = it
  local speed = tonumber(w.speed) or 0
  local cur = w.dps
  if cur == nil and speed > 0 then
    cur = ((tonumber(w.min) or 0) + (tonumber(w.max) or 0)) / (2 * speed)
  end
  cur = (tonumber(cur) or 0) + (dpsAdd or 0)
  if faster and faster ~= 0 then speed = max(0.8, speed - faster) end
  w.dps, w.speed = cur, speed
  local avg = cur * speed
  w.min, w.max = avg * 0.85, avg * 1.15
  return nxt
end
G.main_weapon, G.weapon_bump = main_weapon, weapon_bump

local function add_delta(live, s0, s1)
  local out = G.copy(live)
  if type(out.stats) == "table" and s0.stats and s1.stats then
    for _, s in ipairs(G.FIVE) do
      if type(out.stats[s]) == "number" and type(s1.stats[s]) == "number" and type(s0.stats[s]) == "number" then
        out.stats[s] = out.stats[s] + (s1.stats[s] - s0.stats[s])
      end
    end
  end
  for _, key in ipairs(G.API_FIELDS) do
    if type(out[key]) == "number" and type(s0[key]) == "number" and type(s1[key]) == "number" then
      out[key] = out[key] + (s1[key] - s0[key])
    end
  end
  return out
end

-- The sheet under the constants its goal runs on: a PvP purpose times the use buffs for the character's type (#950)
local function sheet_of(char, ctx)
  if G.Pvp.PURPOSES[char.purpose] then ctx = G.Pvp.ctx(ctx, char.pvp_type) end
  return (G.sheet(char, ctx))
end

local function weights_of(char, ctx, pause)
  local base = M.Goal(char, ctx)
  local out = {}
  local bare = char.live and G.copy_char(char) or nil
  if bare then bare.live = nil end
  local s0 = bare and sheet_of(bare, ctx) or nil
  local k = G.kn(ctx)
  local function gain(stat, step)
    local nxt = G.copy_char(char)
    nxt.stats[stat] = (nxt.stats[stat] or 0) + step
    if s0 then
      local probe = G.copy_char(bare)
      probe.stats[stat] = (probe.stats[stat] or 0) + step
      nxt.live = add_delta(char.live, s0, sheet_of(probe, ctx))
    end
    if pause then pause() end
    return (M.Goal(nxt, ctx) - base) / step
  end
  for _, stat in ipairs(G.WEIGHT) do
    if stat ~= "weapon_dps" and stat ~= "faster_swing" then out[stat] = gain(stat, 1) end
  end
  -- Hit: the larger of one point and the average over the span (#428: a boss ignores the first percent).
  out.hit = math.max(out.hit, gain("hit", k.HIT_WEIGHT_SPAN))
  local _, spec = G.spec_row(M.Ensure(char.class), char.spec)
  spec = (ctx and ctx.spec) or spec
  local ranged = (spec and spec.weapons) == "ranged"
  out.weapon_dps = M.Goal(weapon_bump(char, 1, 0, ranged), ctx) - base
  out.faster_swing = M.Goal(weapon_bump(char, 0, k.FASTER_SWING_S, ranged), ctx) - base
  return out
end

-- pause: the gear scan job's, between goals (#1012)
function M.Weights(char, ctx, pause)
  return weights_of(char, ctx or M.Ctx(), pause)
end

-- `char` with other live totals, for one run: everything else is shared.
local function with_live(char, live)
  local out = {}
  for k, v in pairs(char) do out[k] = v end
  out.live = live
  return out
end

-- The computed sheet of `base` without its live totals: GoalOn's starting point, once per scan for many items (#688)
function M.BaseSheet(base, ctx)
  return sheet_of(with_live(base, nil), ctx or M.Ctx())
end

-- The live sheet already includes what is worn. `alt` is the same character in another set of items; its goal
-- moves the live totals by what the computed sheet moved, and keeps the weapons and procs from `alt`.
-- s0: M.BaseSheet(base, ctx) when the caller has it.
function M.GoalOn(base, alt, ctx, s0)
  ctx = ctx or M.Ctx()
  if not (base and type(base.live) == "table") then return M.Goal(alt, ctx) end
  s0 = s0 or M.BaseSheet(base, ctx)
  local function goal(v)
    local s1 = sheet_of(with_live(v, nil), ctx)
    return M.Goal(with_live(v, add_delta(base.live, s0, s1)), ctx)
  end
  local _, best = pressing(alt, goal)
  return best or goal(alt)
end

function M.Tiers(ws, ctx, budget)
  local costs, k = budget or G.budget or {}, G.kn(ctx)
  local value, best = {}, 0
  for stat, w in pairs(ws) do
    local cost, v = costs[stat], 0
    if cost and cost ~= 0 then v = (tonumber(w) or 0) / cost end
    value[stat] = v
    if v > best then best = v end
  end
  local out = {}
  for stat, v in pairs(value) do
    if best <= 0 or v <= 0 then out[stat] = "no use"
    elseif v >= best * k.TIER_MAIN then out[stat] = "main"
    elseif v >= best * k.TIER_SECONDARY then out[stat] = "secondary"
    elseif v >= best * k.TIER_MINOR then out[stat] = "minor"
    else out[stat] = "no use" end
  end
  return out, value
end

function M.Report(char, ctx)
  ctx = ctx or M.Ctx()
  local done = M.Run(char, ctx)
  local ws = M.Weights(char, ctx)
  local tier, per = M.Tiers(ws, ctx)
  local main, secondary = {}, {}
  for _, s in ipairs(G.WEIGHT) do
    if tier[s] == "main" then main[#main + 1] = s
    elseif tier[s] == "secondary" then secondary[#secondary + 1] = s end
  end
  done.weights, done.per_budget, done.tiers = ws, per, tier
  done.main, done.secondary = main, secondary
  return done
end

function M.TwoHander(it) return it.hands == "2h" or it.slot == "twohand" end

local function offHand(it)
  local s = it.slot
  return it.shield or s == "offhand" or s == "off" or s == "shield" or s == "holdable"
end

-- The character with `item` in place of all it wears there; a two-hander and an off-hand clear each other (#1045).
function M.Wear(char, item)
  local nxt = G.copy_char(char)
  local slot = item.slot or "mainhand"
  local main, off, two = slot == "mainhand" or slot == "twohand", offHand(item), M.TwoHander(item)
  local kept = {}
  for _, it in ipairs(nxt.items) do
    local s = it.slot
    local drop = s == slot or (two and offHand(it)) or (off and (offHand(it) or M.TwoHander(it)))
      or (main and (s == "mainhand" or s == "twohand"))
    if not drop then kept[#kept + 1] = it end
  end
  kept[#kept + 1] = item
  nxt.items = kept
  return nxt
end

-- How the ctx wears an item: a catalog's rule (gear/Catalog.lua M.Put) or the game's.
local function wear(char, item, ctx)
  return (ctx and ctx.wear or M.Wear)(char, item, ctx)
end

-- #898 X1: an off-hand over a worn two-hander is one hand + this off-hand (`partner` is the one-hander); without a
-- partner it is the two-hander's loss.
function M.WearLoadout(char, item, partner, ctx)
  local two = false
  for _, it in ipairs(char.items or {}) do two = two or M.TwoHander(it) end
  if not (partner and two and offHand(item)) then return wear(char, item, ctx), false end
  return wear(wear(char, partner, ctx), item, ctx), true
end

-- The item without its proc, its use and its Equip riders: plain Equip stats and what its own stats give (`own`) stay.
local function bare(item)
  local out, own, equip = G.copy(item), {}, {}
  for _, row in ipairs(M.Effects.Rows(item) or {}) do if row.own then own[#own + 1] = row end end
  for _, rec in ipairs(item.equip or {}) do if M.Effects.Plain(rec) then equip[#equip + 1] = rec end end
  out.proc, out.procs, out.use, out.equip, out.rows, out.bare = nil, nil, nil, equip, own, true
  return out
end

-- Whether a catalog row has anything `bare` takes away.
local function combat(item)
  if item.proc or item.procs or (item.use and item.use[1]) then return true end
  for _, rec in ipairs(item.equip or {}) do if not M.Effects.Plain(rec) then return true end end
  return false
end

local function part(item, keep)
  local out = bare(item)
  if keep == "stats" then
    if out.weapon then out.slot = "stats_part" end    -- beside the worn weapon (#604)
    out.weapon = nil
  else out.stats, out.armor, out.rows = nil, 0, {} end
  return out
end

G.bare, G.combat, G.part = bare, combat, part -- gear/Live.lua's known items (#1046)

-- #1086: whether an effect the role counts adds under the mark (0 <= gain < K.EFFECT_MARK), once per character and item:
-- an item worn on the model's kit with its effects and bare; a set bonus (Sets.With `bonus`) on and off in the loadout that
-- completes it. A cost (below 0) is not slight: it gets no mark.
local slight, probing = {}, false
local SIG_K = { "USE_RAID", "DUNGEON60_FROM", "THREAT_SHARE", "HEAL_BURST_SHARE", "PVP_HEAL_OTHERS", "EFFECT_MARK" }
local tkeys = setmetatable({}, { __mode = "k" })

-- A talent build's key (name=rank, sorted), once per talents table: two builds never share an answer.
local function talent_key(t)
  if not t then return "" end
  local got = tkeys[t]
  if got then return got end
  local parts = {}
  for name, rank in pairs(t) do parts[#parts + 1] = tostring(name) .. "=" .. tostring(rank) end
  table.sort(parts)
  got = table.concat(parts, ",")
  tkeys[t] = got
  return got
end

local function probe_goals(char, item, ctx, purpose)
  local cx = ctx and { k = ctx.k, spec = ctx.spec, talents = ctx.talents, builds = ctx.builds, wear = ctx.wear } or M.Ctx()
  local sid, i = item.bonus and item.bonus[1], item.bonus and item.bonus[2]
  if sid then
    local on, off = G.copy_char(char), G.copy_char(char)
    off.noBonus = {}
    for s, no in pairs(char.noBonus or {}) do off.noBonus[s] = no end
    local no = {}
    for j, v in pairs(off.noBonus[sid] or {}) do no[j] = v end
    no[i], off.noBonus[sid] = true, no
    return M.Goal(on, cx), M.Goal(off, cx)
  end
  local level = tonumber(char.level) or 1
  local kit = { race = char.race, class = char.class, spec = char.spec, level = level, purpose = purpose,
    pvp_type = char.pvp_type, form = char.form, role = char.role, stats = {}, talents = char.talents or {} }
  kit.items = M.DefaultItems(kit)
  local partner = weapon("mainhand", (0.45 * level + 4) * 0.85, 2.2, "sword")
  return M.Goal((M.WearLoadout(kit, item, partner, cx)), cx), M.Goal((M.WearLoadout(kit, bare(item), partner, cx)), cx)
end

-- The character's part of Slight's cache key: what the kit and the goal read (class to talents, the K that move it).
function M.SlightKey(char, ctx, purpose)
  local k = G.kn(ctx)
  local sig = { char.class, char.spec, char.race, tostring(char.level), tostring(purpose), tostring(char.pvp_type),
    tostring(ctx and ctx.spec), tostring(char.form), tostring(char.role), talent_key(char.talents),
    talent_key(ctx and ctx.talents) }
  for _, name in ipairs(SIG_K) do sig[#sig + 1] = tostring(k[name]) end
  return table.concat(sig, "|"), k
end

function M.Slight(char, item, ctx, purpose)
  if probing then return false end -- the probe's own goals count no slight effects
  local sig, k = M.SlightKey(char, ctx, purpose)
  local by = slight[sig]
  if not by then by = setmetatable({}, { __mode = "k" }); slight[sig] = by end
  local id = item.id or (type(item.link) == "string" and item.link:match("item:(%d+)"))
  local key = item.bonus and (item.bonus[1] .. "." .. item.bonus[2]) or tonumber(id) or item
  local got = by[key]
  if got ~= nil then return got end
  probing = true
  local ok, a, b = pcall(probe_goals, char, item, ctx, purpose)
  probing = false
  if not ok then error(a, 0) end
  got = b > 0 and a >= b and a < b * (1 + (k.EFFECT_MARK or 0))
  by[key] = got
  return got
end

function M.Compare(char, a, b, ctx)
  ctx = ctx or M.Ctx()
  local ga = M.Goal(wear(char, a, ctx), ctx)
  local gb = M.Goal(wear(char, b, ctx), ctx)
  local base = (gb ~= nil and gb ~= 0) and gb or 1
  local function gap(left, right)
    return (M.Goal(wear(char, left, ctx), ctx) - M.Goal(wear(char, right, ctx), ctx)) / base
  end
  local function proc_worth(item)
    if not combat(item) then return 0 end
    return M.Goal(wear(char, item, ctx), ctx) - M.Goal(wear(char, bare(item), ctx), ctx)
  end
  local parts = { stats = gap(part(a, "stats"), part(b, "stats")),
    weapon = gap(part(a, "weapon"), part(b, "weapon")),
    proc = (proc_worth(a) - proc_worth(b)) / base }
  local delta = (ga - gb) / base
  local margin, Ed = G.kn(ctx).TIE_MARGIN, DR.GearEdge
  if Ed and delta ~= 0 and abs(delta) < margin then -- #1385: a share of what the weaker of the two adds over its place empty
    local bare, low = wear(char, b, ctx), math.min(ga, gb)
    for i = #bare.items, 1, -1 do if bare.items[i] == b then table.remove(bare.items, i) break end end
    margin = Ed.Margin(low ~= 0 and (low - M.Goal(bare, ctx)) / low or 0)
  end
  local winner = "tie"
  if delta ~= 0 and abs(delta) >= margin then winner = delta > 0 and (a.name or "a") or (b.name or "b") end
  local beats = winner == "tie" and Ed and Ed.Beats(a, b) or 0 -- strictly better wins inside the margin, the model not against it
  if beats > 0 and delta > -1e-9 then winner = a.name or "a" elseif beats < 0 and delta < 1e-9 then winner = b.name or "b" end
  return { goal_a = ga, goal_b = gb, delta_pct = delta, parts = parts, winner = winner,
    tie = winner == "tie", margin = margin }
end

-- #824: the gear page's priority as the model's purpose and context:
-- questing is the solo model for every spec; dungeon, raid and PvP (with its type) score the role, a raid at raid targets.
local ROLE_PURPOSE = { tank = "tank", healer = "heal" }
function M.PriorityPurpose(priority, role, pvpType)
  if priority == "pvp" then return G.Pvp.purpose_for(role, pvpType) end
  if priority == "dungeon" or priority == "raid" then return ROLE_PURPOSE[role] or "group" end
  return "leveling"
end
function M.PriorityCtx(priority, ctx)
  ctx = ctx or M.Ctx()
  if priority ~= "raid" then return ctx end
  local k = {}
  for name, v in pairs(ctx.k or M.K) do k[name] = v end
  k.USE_RAID, k.DUNGEON60_FROM = 1, math.min(k.DUNGEON60_FROM, k.RAID_FROM or 1)
  return { k = k, spec = ctx.spec, talents = ctx.talents, builds = ctx.builds, wear = ctx.wear }
end
-- #1047: the Gear settings' sliders in percent (a tank's staying alive, a healer's healing per second) as the model's shares:
-- the constants they change and the sliders not at their default; nil, nil when both are. The game and the site ask here.
M.SLIDERS = { tank = 70, healer = 50 } -- K's THREAT_SHARE and HEAL_BURST_SHARE
function M.SliderK(tank, healer)
  local function moved(v, default)
    v = tonumber(v)
    return v and v >= 0 and v <= 100 and v ~= default and v or nil
  end
  local t, h = moved(tank, M.SLIDERS.tank), moved(healer, M.SLIDERS.healer)
  if not (t or h) then return nil, nil end
  return { THREAT_SHARE = t and 1 - t / 100, HEAL_BURST_SHARE = h and h / 100 }, { tank = t, healer = h }
end
function M.RoleOf(char)
  if char.role then return char.role end
  local _, row = G.spec_row(M.Ensure(char.class), char.spec)
  return row and row.role
end

-- #824: fn(char at one share's purpose, its ctx) -> {delta_pct, parts}; mix = {{priority, w}}: the weighted sum and
-- a row per share. nil when a share has no answer.
function M.Blend(char, mix, ctx, fn)
  local role = M.RoleOf(char)
  local delta, parts, rows = 0, { stats = 0, weapon = 0, proc = 0 }, {}
  local cap = (ctx and ctx.k or M.K).TIE_MARGIN
  local margin, weight, fixed = 0, 0, true -- #1385: the shares' own margins, weighed as their gains are
  for i, m in ipairs(mix) do
    local c = G.copy_char(char)
    c.purpose = M.PriorityPurpose(m.priority, role, char.pvp_type)
    local got = fn(c, M.PriorityCtx(m.priority, ctx))
    if type(got) ~= "table" or type(got.delta_pct) ~= "number" then return nil end
    local w = m.w or 1
    rows[i] = { priority = m.priority, purpose = c.purpose, share = w, delta_pct = got.delta_pct }
    delta = delta + w * got.delta_pct
    local own = tonumber(got.margin) or cap
    margin, weight, fixed = margin + w * own, weight + w, fixed and own == cap
    for key in pairs(parts) do parts[key] = parts[key] + w * (tonumber((got.parts or {})[key]) or 0) end
  end
  return { delta_pct = delta, parts = parts, mix = rows, margin = (fixed or weight == 0) and cap or margin / weight }
end
function M.MixCompare(char, a, b, mix, ctx)
  return M.Blend(char, mix, ctx, function(c, cx) return M.Compare(c, a, b, cx) end)
end

-- #614: the kill cycle's seconds (gear/Cast.lua cycle_s, the levelling goal = 3600 / cycle), and the cycle without and with an item.
function M.KillCycle(char, ctx, alt)
  local a = G.copy_char(alt or char)
  a.purpose = "leveling"
  local b = G.copy_char(char)
  b.purpose = "leveling"
  return 3600 / max(M.GoalOn(b, a, ctx), 0.05)
end
function M.ItemCycles(char, item, ctx)
  return M.KillCycle(char, ctx), M.KillCycle(char, ctx, wear(char, item, ctx))
end
