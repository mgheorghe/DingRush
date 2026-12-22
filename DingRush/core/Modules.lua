-- The code modules loaded on demand (#1116 DingRush_Dungeons, #1118 DingRush_Tuning): DR.LoadModule loads one once.
-- What its files register with DR:On while it loads, for PLAYER_LOGIN and PLAYER_ENTERING_WORLD, runs at once after a
-- load in the middle of a session, so a late module starts as at a login.
local _, DR = ...
local pcall, ipairs, type, tostring = pcall, ipairs, type, tostring

local Mods = { seen = { login = false, world = nil }, failed = {} } -- seen: the session's login, the last world's two flags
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

-- DR.LoadModule(addon, isIn) -> true once isIn() says its files ran, or false and why. A failed load is said once in
-- debug mode and not tried again.
function DR.LoadModule(addon, isIn)
  if isIn() then return true end
  if Mods.failed[addon] then return false, Mods.failed[addon] end
  local load = addonApi("LoadAddOn")
  if not load then Mods.failed[addon] = "no LoadAddOn"; return false, Mods.failed[addon] end
  local on, added = DR.On, {}
  DR.On = function(self, event, fn) added[#added + 1] = { event, fn }; return on(self, event, fn) end
  local ok, loaded, why = DR.Perf.Load(load, addon)
  DR.On = on
  if not (ok and loaded and isIn()) then
    Mods.failed[addon] = tostring(why or loaded or "not loaded")
    DR:Debug(addon .. " is not loaded: " .. Mods.failed[addon])
    return false, Mods.failed[addon]
  end
  replay(addon, added)
  return true
end

DR:On("PLAYER_LOGIN", function() seen.login = true end)
DR:On("PLAYER_ENTERING_WORLD", function(_, login, reload) seen.world = { DR.Plain(login), DR.Plain(reload) } end)
