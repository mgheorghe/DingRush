-- The best mix of a set over the worn gear (#1084): which of its pieces to wear while the other slots keep what is
-- worn, and what each bonus is worth. The model's goal judges every step; the website and the game ask the same rule.
local _, DR = ...
local M = DR.GearMath
local G = M._

local Mix = {}
DR.GearSetMix = Mix

local ipairs, pairs, tsort = ipairs, pairs, table.sort
local PAIRED = { finger = true, trinket = true }
local EPS = 1e-9 -- of the goal: a gain under it is rounding

-- `char` with every row worn: a second one-hander goes in the off hand; a ring or trinket pair takes both places; one
-- alone goes where M.Put puts it (the place missed least), unless it is worn already.
function Mix.Wear(char, rows, ctx)
  local pair, main = {}, false
  for _, row in ipairs(rows) do
    local slot = M.EquipSlot(row)
    if slot == "mainhand" then
      if main then row = G.copy(row); row.slot = "offhand" end
      main = true
    end
    if PAIRED[slot] then
      pair[slot] = pair[slot] or {}
      pair[slot][#pair[slot] + 1] = row
    else
      char = M.Put(char, row, ctx)
    end
  end
  for _, slot in ipairs(M.PAIRED) do
    local mine = pair[slot]
    if mine and #mine == 1 then
      local worn = false
      for _, it in ipairs(char.items) do worn = worn or (it.id ~= nil and it.id == mine[1].id) end
      if not worn then char = M.Put(char, mine[1], ctx) end
    elseif mine then
      local nxt, items = G.copy_char(char), {}
      for _, it in ipairs(char.items) do if M.EquipSlot(it) ~= slot then items[#items + 1] = it end end
      for _, row in ipairs(mine) do items[#items + 1] = row end
      nxt.items = items
      char = nxt
    end
  end
  return char
end

-- Every way to take `room` of the rows, in order: one row each, a pair of them, or all of them.
local function choices(rows, room)
  local out = {}
  if room >= #rows then return { rows } end
  for i = 1, #rows do
    if room == 1 then out[#out + 1] = { rows[i] }
    else for j = i + 1, #rows do out[#out + 1] = { rows[i], rows[j] } end end
  end
  return out
end

local function flat(pick)
  local out = {}
  for _, rows in ipairs(pick) do for _, row in ipairs(rows) do out[#out + 1] = row end end
  return out
end

local function idsOf(rows)
  local out = {}
  for i, row in ipairs(rows) do out[i] = row.id end
  return out
end

-- The whole set: of two pieces for one place the one the goal likes more. places: {{room = n, rows = {item, ...}}, ...}.
-- Returns the rows and their goal.
local function whole(char, places, ctx)
  local pick = {}
  for p, place in ipairs(places) do
    place.options = choices(place.rows, place.room)
    pick[p] = place.options[1]
  end
  local top = M.Goal(Mix.Wear(char, flat(pick), ctx), ctx)
  for p, place in ipairs(places) do
    for o = 2, #place.options do
      local was = pick[p]
      pick[p] = place.options[o]
      local got = M.Goal(Mix.Wear(char, flat(pick), ctx), ctx)
      if got > top then top = got else pick[p] = was end
    end
  end
  return flat(pick), top
end

-- True for a character scored against players: the PvP sets and worths count (as M.Run).
local function isPvp(char, ctx)
  local _, spec = G.spec_row(M.Ensure(char.class), char.spec)
  return G.Pvp.PURPOSES[G.purpose(char, ctx.spec or spec)] ~= nil
end

-- What each bonus of set `sid` adds to the goal with `rows` worn, in percent of `base`: false for one the pieces do not
-- reach. Never 0 (#1086): the least is a mark, K.EFFECT_MARK; the second list says which bonuses are worth only that.
local function worths(char, sid, rows, top, base, ctx)
  local out, marks, pvp = {}, {}, isPvp(char, ctx)
  local set = DR.GearSets.Get(sid)
  if not set then return out, marks end
  local n = DR.GearSets.Counts(idsOf(rows), pvp)[sid] or 0
  local on = Mix.Wear(char, rows, ctx)
  local mark = (G.kn(ctx).EFFECT_MARK or 0) * 100
  for i, b in ipairs(set.bonuses or {}) do
    out[i], marks[i] = false, false
    if n >= b.count then
      local off = G.copy_char(on)
      off.noBonus = { [sid] = { [i] = true } }
      local worth = (top - M.Goal(off, ctx)) / base * 100
      out[i] = (worth > -mark and worth < mark) and mark or worth
      marks[i] = out[i] >= 0 and out[i] <= mark * top / base * 1.001
      if marks[i] then out[i] = mark end -- one mark of the goal it sits in (top), not read against base
    end
  end
  return out, marks
end

-- The best mix of set `sid` over `char`; places: as `whole`, only rows the character can wear now. Returns {base, full =
-- {goal, ids}, best = {goal, ids, n}, bonuses, marks}: `full` is every piece on, `best` the pieces worn already and each
-- other one that gains (n: how many); `bonuses` and `marks` are `worths`' lists, in the set's order.
function Mix.Best(char, sid, places, ctx)
  local base = M.Goal(char, ctx)
  local rows, top = whole(char, places, ctx)
  local worn, have, cand = {}, {}, {}
  for _, it in ipairs(char.items) do if it.id then worn[it.id] = true end end
  for _, row in ipairs(rows) do
    if worn[row.id] then have[#have + 1] = row else cand[#cand + 1] = row end
  end
  local function goalOf(on)
    local take = {}
    for i, row in ipairs(cand) do if on[i] then take[#take + 1] = row end end
    return #take == 0 and base or M.Goal(Mix.Wear(char, take, ctx), ctx)
  end
  -- each piece alone orders them; then the goal once per count, best first
  local order, solo = {}, {}
  for i in ipairs(cand) do
    order[i] = i
    solo[i] = goalOf({ [i] = true })
  end
  tsort(order, function(a, b) if solo[a] ~= solo[b] then return solo[a] > solo[b] end return a < b end)
  local on, best, bestOn = {}, base, {}
  for _, i in ipairs(order) do
    on[i] = true
    local got = goalOf(on)
    if got > best + EPS * base then
      best, bestOn = got, {}
      for k, v in pairs(on) do bestOn[k] = v end
    end
  end
  -- one piece in or out at a time until none gains (the model is not a sum of its parts)
  local moved = #cand > 1
  for _ = 1, #cand do
    if not moved then break end
    moved = false
    for i in ipairs(cand) do
      bestOn[i] = not bestOn[i] or nil
      local got = goalOf(bestOn)
      if got > best + EPS * base then best, moved = got, true else bestOn[i] = not bestOn[i] or nil end
    end
  end
  local ids = idsOf(have)
  for i, row in ipairs(cand) do if bestOn[i] then ids[#ids + 1] = row.id end end
  local worth, marks = worths(char, sid, rows, top, base, ctx)
  return { base = base, full = { goal = top, ids = idsOf(rows) }, best = { goal = best, ids = ids, n = #ids },
    bonuses = worth, marks = marks }
end
