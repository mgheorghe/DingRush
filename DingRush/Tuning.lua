-- The tunables registry (#261) is its own addon, DingRush_Tuning (#1118): loaded by /dr k and /dr plan values, never at
-- login. A saved value (/dr plan set, /dr plan dungeon set) is applied by the plan's own code at ADDON_LOADED, not here.
-- Until the module is in, a Register (DingRush_Dungeons's, when it loads) is kept with its values of that moment.
local _, DR = ...
local type, pairs = type, pairs

local Tn = { MODULE = "DingRush_Tuning", pending = {} }
DR.Tunables = Tn

function Tn.Register(mod, tbl, docs, refresh)
  if type(mod) ~= "string" or type(tbl) ~= "table" then return nil end
  local d = {}
  for k, v in pairs(tbl) do
    local t = type(v)
    if t == "number" or t == "boolean" or t == "string" then d[k] = v end
  end
  Tn.pending[#Tn.pending + 1] = { mod, tbl, docs, refresh, d }
end

function Tn.IsLoaded() return Tn.loaded == true end
-- Tn.Load() -> true once the registry is in (core/Modules.lua)
function Tn.Load() return DR.LoadModule(Tn.MODULE, Tn.IsLoaded) end

DR.commands = DR.commands or {}
DR.commands.k = function(rest)
  if Tn.Load() then return Tn.Command(rest) end
  if DR.Print then DR.Print("the constants did not load: is DingRush Tuning on in the AddOns list?") end
end
if DR.COMMAND_HELP then
  DR.COMMAND_HELP.k = "[<Module> | set <Module.NAME> <value> | reset [<Module.NAME>]] - the constants that decide, by module (this session)"
end
