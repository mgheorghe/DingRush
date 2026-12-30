-- After a loading screen the game reads your login level and no XP for about a second (#1393): DR.Loading holds the last true ones.
local _, DR = ...
local GetTime = GetTime
local SETTLE = 10 -- s after the screen: a lower read later is believed
local held

local function read()
  return DR.U.num(UnitLevel and UnitLevel("player")), DR.U.num(UnitXP and UnitXP("player")),
    DR.U.num(UnitXPMax and UnitXPMax("player"))
end

-- What you had before the loading screen (key "level", "xp" or "max") while the game reads less, else nil.
function DR.Loading(key)
  if not held then return nil end
  if GetTime() > (held.till or math.huge) then held = nil return nil end
  local lv, xp = read()
  if lv and xp and (lv > held.level or (lv == held.level and xp >= held.xp)) then return nil end
  return held[key]
end

local level = DR.U.level
function DR.U.level() return DR.Loading("level") or level() end

DR:On("PLAYER_LEAVING_WORLD", function()
  local lv, xp, mx = read()
  held = lv and xp and mx and { level = lv, xp = xp, max = mx } or nil
end)
DR:On("PLAYER_ENTERING_WORLD", function() if held then held.till = GetTime() + SETTLE end end)
