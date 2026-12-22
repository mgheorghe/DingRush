-- The options pages are their own addon, DingRush_Options (#1117): loaded on a page's first show, /dr settings [<page>],
-- the minimap button, /dr data and the plan code window. The core keeps the settings, the commands and the empty panels
-- (settings/Pages.lua); a stand-in below loads the module, then runs its own function of the same name.
local _, DR = ...
local type = type

local Op = { MODULE = "DingRush_Options" }
DR.Options = Op
function Op.IsLoaded() return Op.loaded == true end
-- Op.Load() -> true once the pages are in (core/Modules.lua)
function Op.Load() return DR.LoadModule(Op.MODULE, Op.IsLoaded) end

-- t()[name] as a stand-in: load the module, then call what it put there (nothing when it did not load).
local function via(t, name)
  local stub
  stub = function(...)
    if not Op.Load() then
      if DR.Print then DR.Print("the options pages did not load: is DingRush Options on in the AddOns list?") end
      return nil
    end
    local fn = t()[name]
    if type(fn) == "function" and fn ~= stub then return fn(...) end
  end
  if type(t()[name]) ~= "function" then t()[name] = stub end
end
DR.PlansView = DR.PlansView or { Changed = function() end }
DR.PlanCodeView = DR.PlanCodeView or {}
DR.DataPage = DR.DataPage or {}
via(function() return DR.PlansView end, "Open")
via(function() return DR.PlanCodeView end, "Open")
via(function() return DR.DataPage end, "Open")
via(function() return DR.DataPage end, "ShowCopy")
