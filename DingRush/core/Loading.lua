-- Around a loading screen the game reads your login level and no XP: for about a second after it (#1393) and already
-- when it starts (#1442). DR.Loading holds the last true read.
local _, DR = ...
local GetTime = GetTime
local SETTLE = 10 -- s after the screen: a lower read later is believed
local seen = {} -- the last true read: level, xp, max
local held -- a screen is up or just over: { till = its end + SETTLE }

local function read()
  return DR.U.num(UnitLevel and UnitLevel("player")), DR.U.num(UnitXP and UnitXP("player")),
    DR.U.num(UnitXPMax and UnitXPMax("player"))
end
-- A read that is not lower than the last true one.
local function ok(lv, xp)
  return lv and xp and (not seen.level or lv > seen.level or (lv == seen.level and xp >= seen.xp))
end
-- Takes the game's read as the last true one: at each XP gain, and during a hold only one that is not lower.
local function note()
  local lv, xp, mx = read()
  if lv and xp and mx and (not held or ok(lv, xp)) then seen.level, seen.xp, seen.max = lv, xp, mx end
end

-- What you had before the loading screen (key "level", "xp" or "max") while the game reads less, else nil.
function DR.Loading(key)
  if not held then
    if not seen.level then note() end -- the session's first read
    return nil
  end
  if GetTime() > (held.till or math.huge) then held = nil note() return nil end
  local lv, xp, mx = read()
  if not ok(lv, xp) then return seen[key] end
  if mx then seen.level, seen.xp, seen.max = lv, xp, mx end
  return nil
end

local level = DR.U.level
function DR.U.level() return DR.Loading("level") or level() end
-- Ends the hold: the test runner's, between blocks (its clock stands still, so a hold would never end).
function DR.LoadingEnd() held, seen.level, seen.xp, seen.max = nil, nil, nil, nil end

-- The screen's own events too: a hearth's read is low by PLAYER_LEAVING_WORLD, so the one from before is kept.
local function start() held = {} note() end
local function stop() if held then held.till = GetTime() + SETTLE end end
for _, ev in ipairs({ "LOADING_SCREEN_ENABLED", "PLAYER_LEAVING_WORLD" }) do DR:On(ev, start) end
for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "LOADING_SCREEN_DISABLED" }) do DR:On(ev, stop) end
DR:On("PLAYER_XP_UPDATE", note)
DR:On("PLAYER_LEVEL_UP", function(_, lv)
  note()
  lv = DR.U.num(lv)
  if lv and seen.level and lv > seen.level then seen.level, seen.xp = lv, 0 end -- (UnitLevel may lag the event)
end)
