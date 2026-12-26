-- Item sets (#694): the bonuses a swap breaks or completes and their worth, the rule of tools/gear_sets.py (#686).
local _, DR = ...

local Sets = {}
DR.GearSets = Sets

local format, abs, tsort = string.format, math.abs, table.sort
local KEY = { heal = "healing" } -- a bonus stat's name in the model's weights

-- pvpOf: the pieces of the PvP sets, which only a PvP score counts (#949, DR.GearPvPData)
local byId, pieceOf, pvpOf
local function index()
  if pieceOf then return end
  byId, pieceOf, pvpOf = {}, {}, {}
  local function add(sets, of)
    for _, s in ipairs(sets or {}) do
      byId[s.id] = s
      for _, i in ipairs(s.items or {}) do if not of[i] then of[i] = s.id end end
    end
  end
  add(DR.GearSetData, pieceOf)
  add(DR.GearPvPData and DR.GearPvPData.sets, pvpOf)
end

-- Sets with bonuses the model has no price for, by {id, name, items, bonuses}: a swap says what it breaks or completes of them
-- too, and no score counts them. The website's (#1052); the game has none.
local said, saidOf = {}, {}
function Sets.Say(sets)
  said, saidOf = {}, {}
  for _, s in ipairs(sets) do
    said[s.id] = s
    for _, i in ipairs(s.items) do saidOf[i] = s.id end
  end
end

function Sets.Of(itemId) index() return pieceOf[tonumber(itemId) or -1] end
function Sets.Get(sid) index() return byId[sid] end

-- {[set id] = pieces} among the item ids (an id worn twice counts once); pvp: the PvP sets too; all: Sets.Say's too
function Sets.Counts(ids, pvp, all)
  index()
  local seen, out = {}, {}
  for _, x in ipairs(ids or {}) do
    local i = tonumber(x)
    if i and not seen[i] then
      seen[i] = true
      local sid = pieceOf[i] or (pvp and pvpOf[i]) or (all and saidOf[i])
      if sid then out[sid] = (out[sid] or 0) + 1 end
    end
  end
  return out
end

local function idsOf(items, owned)
  local ids = {}
  for _, it in ipairs(items) do ids[#ids + 1] = it.id or tostring(it.link or ""):match("item:(%d+)") end
  for _, id in ipairs(owned or {}) do ids[#ids + 1] = id end
  return ids
end

-- The model's items and, after them, each set bonus they complete as one more item with its priced rows (#898 G4).
-- owned: bag item ids, which count as pieces. pvp: with the PvP sets and worths, unless the caller put its own PvpItem
-- among them (gear/Live.lua). skip: {[set id] = {[bonus index] = true}}, bonuses left out (gear/SetMix.lua).
function Sets.With(items, owned, pvp, skip)
  local ids, out = idsOf(items, owned), items
  local function add(item)
    if out == items then
      out = {}
      for i, it in ipairs(items) do out[i] = it end
    end
    out[#out + 1] = item
  end
  if pvp then
    for _, it in ipairs(items) do if it.slot == "set" then return items end end
    local item = Sets.PvpItem(ids, skip)
    if item then add(item) end
    return out
  end
  for sid, n in pairs(Sets.Counts(ids)) do
    local no = skip and skip[sid]
    for i, b in ipairs(n > 1 and byId[sid].bonuses or {}) do
      if n >= b.count and not (no and no[i]) then -- a bonus with no price is a mark (#1086, Effects.Marks)
        add((b.rows or b.ab) and { slot = "set", src = "classic", stats = {}, rows = b.rows or {}, ab = b.ab, abc = b.abc,
          bonus = { sid, i } } or { slot = "set", src = "classic", stats = {}, mark = true })
      end
    end
  end
  return out
end

-- What the worn ids' set bonuses give in PvP as one more item for the model: {slot, stats, rows, effects} or nil. A swap's
-- goal, worn with its own ids' item, then loses a broken bonus and gains a completed one, each once.
function Sets.PvpItem(ids, skip)
  local more, out = DR.GearPvPData and DR.GearPvPData.more or {}, nil
  for sid, n in pairs(Sets.Counts(ids, true)) do
    local no = skip and skip[sid]
    for i, b in ipairs(byId[sid].bonuses or {}) do
      if n >= b.count and not (no and no[i]) then
        out = out or { slot = "set", src = "classic", stats = {}, rows = {}, effects = {} }
        for _, row in ipairs(b.rows or {}) do out.rows[#out.rows + 1] = row end
        for _, e in ipairs(b.ab or {}) do
          out.ab, out.abc = out.ab or {}, b.abc
          out.ab[#out.ab + 1] = e
        end
        for k, v in pairs(not b.rows and b.stats or {}) do
          if k == "rap" then v = v - (b.stats.ap or 0) end -- "+40 Attack Power" names both; ap counts for both
          k = KEY[k] or k
          out.stats[k] = (out.stats[k] or 0) + v
        end
        local worth = b.pvp or (more[sid] or {})[b.spell]
        if worth then out.effects[#out.effects + 1] = DR.GearMath.Effects.Bonus(b.text, worth) end
        if not (worth or b.rows or b.ab or (b.stats and next(b.stats))) then out.marks = (out.marks or 0) + 1 end -- #1086
        if not worth and (b.rows or b.ab or (b.stats and next(b.stats))) then -- #1185: Effects.Marks weighs it alone
          out.alone, out.aloneOf = out.alone or {}, out.aloneOf or {}
          out.alone[#out.alone + 1], out.aloneOf[#out.alone + 1] = b.rows or {}, { sid, i, stats = not b.rows, ab = b.ab and b.abc }
        end
      end
    end
  end
  return out
end

-- Every set the model counts, with each bonus's PvP worth (`pvp`) when asked: the website's Sets view.
function Sets.All(pvp)
  index()
  local more, out = DR.GearPvPData and DR.GearPvPData.more or {}, {}
  for _, s in pairs(byId) do
    if pvp or pieceOf[s.items[1]] == s.id or not pvpOf[s.items[1]] then
      local rows = {}
      for i, b in ipairs(s.bonuses or {}) do
        rows[i] = { count = b.count, spell = b.spell, text = b.text, stats = b.stats, none = b.none, why = b.why,
          pvp = pvp and (b.pvp or (more[s.id] or {})[b.spell]) or nil }
      end
      out[#out + 1] = { id = s.id, name = s.name, items = s.items, bonuses = rows }
    end
  end
  return out
end

-- What the model makes of a bonus, by its spell: "stat" for priced effects, "ability" for edits of the class's abilities
-- (#1083), "unvalued" for a part without a price, "none" for one with no combat value.
function Sets.Kinds(spell)
  index()
  for _, s in pairs(byId) do
    for _, b in ipairs(s.bonuses or {}) do
      if b.spell == spell then
        local out = b.rows and { "stat" } or {}
        if b.ab then out[#out + 1] = "ability" end
        if b.part then out[#out + 1] = "unvalued" end
        if b.none then out[#out + 1] = "none" end
        return out
      end
    end
  end
  return {}
end

-- A bonus's stats: its own, else those of its rows that always hold for everyone ("Increases Defense by 7.", #1262).
local function statsOf(b)
  if b.stats then return b.stats end
  local st = {}
  for _, r in ipairs(b.rows or {}) do
    if r.on == "equip" and not (r.cls or r.who or r.pve) and (r.w or 1) >= 1 then
      for k, n in pairs(r.st or {}) do st[k] = (st[k] or 0) + n end
    end
  end
  return st
end

-- The bonuses lost ("breaks") and gained ("completes") going from the item ids `before` to `after`, by set id.
-- pvp: with the PvP sets, and each change's share of the PvP goal by type (`pvp`) when it has one
function Sets.Change(before, after, pvp)
  local was, now = Sets.Counts(before, pvp, true), Sets.Counts(after, pvp, true)
  local more = pvp and DR.GearPvPData and DR.GearPvPData.more or {}
  local sids = {}
  for sid in pairs(was) do sids[#sids + 1] = sid end
  for sid in pairs(now) do if not was[sid] then sids[#sids + 1] = sid end end
  tsort(sids)
  local out = {}
  for _, sid in ipairs(sids) do
    local s = not pvp and said[sid] or byId[sid] or said[sid]
    for _, b in ipairs(s and s.bonuses or {}) do
      local had, has = (was[sid] or 0) >= b.count, (now[sid] or 0) >= b.count
      if had ~= has then
        out[#out + 1] = { kind = has and "completes" or "breaks", set = sid, name = s.name, count = b.count,
          text = b.text or "", stats = statsOf(b), pvp = pvp and (b.pvp or (more[sid] or {})[b.spell]) or nil }
      end
    end
  end
  return out
end

-- The score the changes add or take, in percent of the goal (weights: goal per point, as Rank.Diff). Each change
-- gets its own worth. No weights or goal: 0 and no worth. pvpType: also the worth of a bonus that is no stat (#949).
function Sets.Worth(changes, weights, goal, pvpType)
  if not (weights and goal and goal ~= 0) then return 0 end
  local total = 0
  for _, c in ipairs(changes or {}) do
    local v = 0
    local st, only = c.stats or {}, DR.GearMath and DR.GearMath.SpellOnly
    for k, n in pairs(st) do
      if only then n = only(st, k) end -- "chance to hit" lists hit and spell hit, one stat (#965)
      v = v + n * (tonumber(weights[KEY[k] or k]) or 0)
    end
    v = v / goal + (pvpType and c.pvp and c.pvp[pvpType] or 0)
    c.worth = (c.kind == "completes" and v or -v) * 100
    total = total + c.worth
  end
  return total
end

-- The best swap of item `id` into one of `slots` (slot 0 or none: added): its changes and worth. worn: {[slot] = id}.
-- pvpType (bg, duel, world): the weights and the goal are a PvP purpose's.
function Sets.Swap(worn, slots, id, weights, goal, pvpType)
  local before = {}
  for _, i in pairs(worn or {}) do before[#before + 1] = i end
  local best, bestW
  for _, sl in ipairs((slots and #slots > 0) and slots or { 0 }) do
    local after = { id }
    for s, i in pairs(worn or {}) do if s ~= sl then after[#after + 1] = i end end
    local ch = Sets.Change(before, after, pvpType ~= nil)
    local w = Sets.Worth(ch, weights, goal, pvpType)
    if not best or w > bestW then best, bestW = ch, w end
  end
  return best, bestW
end

-- "Breaks (4) Set: ... -0.21%" / "Completes (5) Set: ... +0.25%", the site's line (no worth when 0 or unknown)
function Sets.Text(c)
  local w = ""
  if c.worth and abs(c.worth) >= 0.005 then w = " " .. (c.worth > 0 and "+" or "-") .. format("%.2f%%", abs(c.worth)) end
  return format("%s (%d) Set: %s%s", c.kind == "breaks" and "Breaks" or "Completes", c.count, c.text, w)
end
