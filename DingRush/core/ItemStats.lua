-- Item stats (#1043): the one reader of GetItemStats. The client gives dodge, parry, block, hit and crit as rating
-- points; the addon counts percent, as the tooltip does. Defense is skill points, 1 for 1 (#977).
local _, DR = ...

local PER = DR.Names.RATING -- points per 1%

local floor, pairs, type, pcall = math.floor, pairs, type, pcall

-- The stats of a link or item string ({GetItemStats key = number}, percent for the chances), or nil when the client
-- has none. Only a table with a rating in it is copied.
function DR.ItemStats(link)
  local f = (C_Item and C_Item.GetItemStats) or _G.GetItemStats
  if not (f and link) then return nil end
  local ok, t = pcall(f, link)
  t = ok and DR.Plain(t) or nil
  if type(t) ~= "table" then return nil end
  local out
  for k, per in pairs(PER) do
    local v = DR.Plain(t[k])
    if type(v) == "number" then
      if not out then
        out = {}
        for k2, v2 in pairs(t) do out[k2] = v2 end
      end
      out[k] = floor(v / per * 10 + 0.5) / 10 -- one decimal, as the tooltip and the catalog
    end
  end
  return out or t
end
