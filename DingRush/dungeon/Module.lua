-- The map inside a dungeon is its own addon, DingRush_Dungeons (#1116): loaded the first time it is needed (entering an
-- instance, /dr dungeon map | minimap | big, the dungeon card's M button), never at login. The core works without it.
local _, DR = ...
local D = DR.Dungeon
local pcall, ipairs, tostring = pcall, ipairs, tostring

D.MAP_ADDON = "DingRush_Dungeons"
D.moduleSeen = DR.Modules.seen

function D.MapLoaded() return D.mapModule == true end

-- D.LoadMap(): the module in, once (core/Modules.lua); true when it is
function D.LoadMap()
  local ok, why = DR.LoadModule(D.MAP_ADDON, D.MapLoaded)
  if not ok then D.mapLoadFailed = why end
  return ok
end

-- Inside an instance (not a battleground or an arena) the module loads.
local function inside()
  if not IsInInstance then return false end
  local ok, inst, kind = pcall(IsInInstance)
  if not ok or not DR.Plain(inst) then return false end
  kind = DR.Plain(kind)
  return kind ~= "pvp" and kind ~= "arena"
end
D.MapNeeded = inside

DR:On("PLAYER_ENTERING_WORLD", DR.Safe("dungeon module", function() if inside() then D.LoadMap() end end))
DR:On("ZONE_CHANGED_NEW_AREA", DR.Safe("dungeon module", function() if inside() then D.LoadMap() end end))

-- /dr dungeon map | minimap | big load the module and then go to it; memo is the core's (#845)
local NEEDS = { map = true, minimap = true, big = true }
local base = DR.commands.dungeon
DR.commands.dungeon = function(rest, mode)
  local cmd = tostring(rest or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if cmd == "memo" then
    for _, l in ipairs(D.MemoLines and D.MemoLines() or {}) do DR.Print(l) end
    return
  end
  local word = cmd:match("^(%a+)")
  if word and NEEDS[word] and not D.mapModule then
    if D.LoadMap() then return DR.commands.dungeon(rest, mode) end
    DR.Print("the dungeon map did not load: is DingRush_Dungeons on in the AddOns list?")
    return
  end
  return base(rest, mode)
end
