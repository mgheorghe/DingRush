-- Item sets (#694): the bonuses a swap breaks or completes and their worth, the rule of tools/gear_sets.py (#686).
local _, DR = ...

local Sets = {}
DR.GearSets = Sets

local format, abs, tsort = string.format, math.abs, table.sort
local KEY = { heal = "healing" } -- a bonus stat's name in the model's weights

local byId, pieceOf
local function index()
  if pieceOf then return end
  byId, pieceOf = {}, {}
  for _, s in ipairs(DR.GearSetData or {}) do
    byId[s.id] = s
    for _, i in ipairs(s.items or {}) do if not pieceOf[i] then pieceOf[i] = s.id end end
  end
end

function Sets.Of(itemId) index() return pieceOf[tonumber(itemId) or -1] end

-- {[set id] = pieces} among the item ids (an id worn twice counts once)
function Sets.Counts(ids)
  index()
  local seen, out = {}, {}
  for _, x in ipairs(ids or {}) do
    local i = tonumber(x)
    if i and not seen[i] then
      seen[i] = true
      local sid = pieceOf[i]
      if sid then out[sid] = (out[sid] or 0) + 1 end
    end
  end
  return out
end

-- The bonuses lost ("breaks") and gained ("completes") going from the item ids `before` to `after`, by set id
function Sets.Change(before, after)
  local was, now = Sets.Counts(before), Sets.Counts(after)
  local sids = {}
  for sid in pairs(was) do sids[#sids + 1] = sid end
  for sid in pairs(now) do if not was[sid] then sids[#sids + 1] = sid end end
  tsort(sids)
  local out = {}
  for _, sid in ipairs(sids) do
    local s = byId[sid]
    for _, b in ipairs(s and s.bonuses or {}) do
      local had, has = (was[sid] or 0) >= b.count, (now[sid] or 0) >= b.count
      if had ~= has then
        out[#out + 1] = { kind = has and "completes" or "breaks", set = sid, name = s.name, count = b.count,
          text = b.text or "", stats = b.stats or {} }
      end
    end
  end
  return out
end

-- The score the changes add or take, in percent of the goal (weights: goal per point, as Rank.Diff). Each change
-- gets its own worth. No weights or goal: 0 and no worth.
function Sets.Worth(changes, weights, goal)
  if not (weights and goal and goal ~= 0) then return 0 end
  local total = 0
  for _, c in ipairs(changes or {}) do
    local v = 0
    for k, n in pairs(c.stats or {}) do v = v + n * (tonumber(weights[KEY[k] or k]) or 0) end
    c.worth = (c.kind == "completes" and v or -v) / goal * 100
    total = total + c.worth
  end
  return total
end

-- The best swap of item `id` into one of `slots` (slot 0 or none: added): its changes and worth. worn: {[slot] = id}.
function Sets.Swap(worn, slots, id, weights, goal)
  local before = {}
  for _, i in pairs(worn or {}) do before[#before + 1] = i end
  local best, bestW
  for _, sl in ipairs((slots and #slots > 0) and slots or { 0 }) do
    local after = { id }
    for s, i in pairs(worn or {}) do if s ~= sl then after[#after + 1] = i end end
    local ch = Sets.Change(before, after)
    local w = Sets.Worth(ch, weights, goal)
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
