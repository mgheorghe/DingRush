-- The code modules loaded on demand (#1116 DingRush_Dungeons, #1118 DingRush_Tuning): DR.LoadModule loads one once.
-- What its files register with DR:On while it loads, for PLAYER_LOGIN and PLAYER_ENTERING_WORLD, runs at once after a
-- load in the middle of a session, so a late module starts as at a login.
local _, DR = ...
local pcall, ipairs, type, tostring = pcall, ipairs, type, tostring

local Mods = { seen = { login = false, world = nil }, failed = {}, told = {} } -- seen: the session's login, the last world's two flags
DR.Modules = Mods
local seen = Mods.seen

local function addonApi(name)
  local C = _G.C_AddOns
  local f = C and C[name] or _G[name]
  return type(f) == "function" and f or nil
end

local function replay(addon, added)
  if not seen.login then return end
  local w = seen.world
  for _, ev in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD" }) do
    for _, a in ipairs(added) do
      if a[1] == ev then
        local ok, err
        if ev == "PLAYER_ENTERING_WORLD" then ok, err = pcall(a[2], ev, w and w[1], w and w[2])
        else ok, err = pcall(a[2], ev) end
        if not ok then DR:Error(addon .. " " .. ev, err) end
      end
    end
  end
end

-- #1528: what the player reads when a module did not load, by the client's reason (DISABLED, MISSING, ...)
function Mods.Text(addon)
  local why, name = tostring(Mods.failed[addon] or "not loaded"), tostring(addon):gsub("_", " ")
  if why == "DISABLED" then return name .. " is turned off: turn it on in the AddOns list, then /reload." end
  if why == "MISSING" then return name .. " is missing: reinstall DingRush, then exit and restart the game." end
  return name .. " did not load (" .. why .. "): reinstall DingRush, then exit and restart the game."
end
-- Said in chat, once a moment: a command that just made the load fail does not say it twice
function Mods.Tell(addon)
  local now = GetTime and GetTime() or 0
  if Mods.told[addon] == now then return end
  Mods.told[addon] = now
  if DR.Print then DR.Print(Mods.Text(addon)) end
end
local function fail(addon, why)
  Mods.failed[addon] = tostring(why)
  Mods.Tell(addon)
  return false, Mods.failed[addon]
end

-- DR.LoadModule(addon, isIn) -> true once isIn() says its files ran, or false and why. A failed load is said once in
-- chat and not tried again.
function DR.LoadModule(addon, isIn)
  if isIn() then return true end
  if Mods.failed[addon] then return false, Mods.failed[addon] end
  local load = addonApi("LoadAddOn")
  if not load then return fail(addon, "no LoadAddOn") end
  local on, added = DR.On, {}
  DR.On = function(self, event, fn) added[#added + 1] = { event, fn }; return on(self, event, fn) end
  local ok, loaded, why = DR.Perf.Load(load, addon)
  DR.On = on
  if not (ok and loaded and isIn()) then
    return fail(addon, why or loaded or "not loaded")
  end
  replay(addon, added)
  return true
end

DR:On("PLAYER_LOGIN", function() seen.login = true end)
DR:On("PLAYER_ENTERING_WORLD", function(_, login, reload) seen.world = { DR.Plain(login), DR.Plain(reload) } end)
