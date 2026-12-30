-- The upgrade margin and the strictly-better rule (#1385): one answer for the bag verdict, the rank of owned pieces
-- and the site. No game API.
local _, DR = ...

local Edge = {}
DR.GearEdge = Edge

local min, max, pairs, ipairs, tonumber, type, next = math.min, math.max, pairs, ipairs, tonumber, type, next
local format, tsort = string.format, table.sort
local EFFECTS = { "effects", "pvpEffects", "procs", "use", "equip" }

-- The share of its own worth a worn piece must be beaten by: the Gear setting, K's where the game is not (the site)
function Edge.Share()
  local GS = DR.GearSettings
  if GS and GS.Margin then return max(0, GS.Margin() - 1) end
  return DR.GearMath.K.TIE_SHARE
end

-- The margin over a worn piece that adds `adds` of the goal (a fraction; an empty slot adds 0): its share, at most
-- TIE_MARGIN. Not known, or an enchanted piece: TIE_MARGIN.
function Edge.Margin(adds, enchanted)
  local cap = DR.GearMath.K.TIE_MARGIN
  if adds == nil or enchanted then return cap end
  return min(cap, Edge.Share() * max(0, adds))
end

-- A worn link with an enchant: the swap loses it, so the fixed margin and the model decide
function Edge.Enchanted(link)
  local K = DR.GearKnown
  local how = K and K.Made and link and K.Made(link)
  return how == "enchant" or how == "both"
end

-- A piece the rule reads number by number: no weapon, proc, Use or Equip effect, and no gear set (its bonus is not a number)
local function plain(it)
  if type(it) ~= "table" or it.weapon or it.proc then return false end
  local S = DR.GearSets
  if S and S.Of and it.id and S.Of(it.id) then return false end
  for _, k in ipairs(EFFECTS) do
    if type(it[k]) == "table" and next(it[k]) ~= nil then return false end
  end
  return true
end

-- Each number of `a` against `b`'s (armor, block, every stat), as fn(key, a's, b's)
local function each(a, b, fn)
  local as, bs = a.stats or {}, b and b.stats or {}
  fn("armor", tonumber(a.armor) or 0, tonumber(b and b.armor) or 0)
  fn("block", tonumber(a.block_value) or 0, tonumber(b and b.block_value) or 0)
  for k, v in pairs(as) do fn(k, tonumber(v) or 0, tonumber(bs[k]) or 0) end
  for k, v in pairs(bs) do if as[k] == nil then fn(k, 0, tonumber(v) or 0) end end
end

-- 1: `a` has at least as much of every number as `b` and more of one (b nil: an empty slot); -1: the other way;
-- 0: neither, or a piece that is not plain
function Edge.Beats(a, b)
  if not plain(a) or (b ~= nil and not plain(b)) then return 0 end
  local up, down = false, false
  each(a, b, function(_, x, y)
    if x > y then up = true elseif x < y then down = true end
  end)
  return up and not down and 1 or down and not up and -1 or 0
end

-- "+2 armor, +1 sta": what `item` has more of, when it beats the worn piece (never an enchanted one); else nil
function Edge.Wins(item, worn)
  if Edge.Beats(item, worn) <= 0 or (worn and Edge.Enchanted(worn.link)) then return nil end
  local out = {}
  each(item, worn, function(k, x, y)
    if x > y then out[#out + 1] = format("+%g %s", x - y, (k:gsub("_", " "))) end
  end)
  tsort(out)
  return table.concat(out, ", ")
end

-- How much a piece carries, for the order among equal scores: its stat points, an armor point a thousandth of one
function Edge.Size(it)
  local n = (tonumber(it and it.armor) or 0) / 1000
  for _, v in pairs(it and it.stats or {}) do n = n + (tonumber(v) or 0) end
  return n
end
