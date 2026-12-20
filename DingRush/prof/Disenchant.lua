-- Craft: what disenchanting an item is worth without TradeSkillMaster (#1074). The table is the data plugin's
-- (DingRush_Data/Disenchant.lua, tools/disenchant.py): materials, chances and mean counts per class, quality and item level.
local _, DR = ...
local Craft = DR.Craft
local K = Craft.K
local floor, type = math.floor, type

-- is id in the sorted runs { lo, hi, lo, hi ... }?
local function inRuns(t, id)
  local a, b = 1, #t / 2
  while a <= b do
    local m = floor((a + b) / 2)
    if id < t[2 * m - 1] then b = m - 1
    elseif id > t[2 * m] then a = m + 1
    else return true end
  end
  return false
end

-- { lowest level, highest, item, chance %, mean count, ... } of what the item gives, nil when it can't be disenchanted or it is not known.
local function rowOf(id)
  local T = DR.Data and DR.Data.World("disenchant")
  if type(T) ~= "table" then return nil end
  local name, _, quality, ilvl, _, _, _, _, loc, _, _, class = DR.ItemInfo(id)
  if not name then return nil end
  if class == 4 and T.like[loc] then class = T.like[loc] end
  local rows = T.loot[class] and T.loot[class][quality]
  if not rows or type(ilvl) ~= "number" or inRuns(T.none, id) then return nil end
  for i = 1, #rows do
    local r = rows[i]
    if ilvl >= r[1] and ilvl <= r[2] then return r end
  end
  return nil
end

-- The expected AH value (copper) of disenchanting one of item id: chance x mean count x price over its materials. nil
-- when a material has no price, unless its chance is under K.DE_RARE_PCT: then it counts as nothing.
function Craft.DisenchantValue(id)
  local r = rowOf(id)
  if not r then return nil end
  local v = 0
  for i = 3, #r, 3 do
    local price = Craft.AHPrice(r[i])
    if price then v = v + r[i + 1] * r[i + 2] * price
    elseif r[i + 1] >= K.DE_RARE_PCT then return nil end
  end
  v = floor(v / 100 + 0.5)
  return v > 0 and v or nil
end

-- What disenchanting one yields on the AH and whose value it is: TSM's Destroy value (#765), else ours; nil without one.
function Craft.DEPrice(id)
  local v = Craft.TSMDestroy(id)
  if v then return v, "TSM" end
  v = Craft.DisenchantValue(id)
  if v then return v, "DingRush" end
  return nil
end
