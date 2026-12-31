-- DingRush settings, part 7: the Maps page (Esc > Options > AddOns > DingRush > Maps, /dr settings maps).
local DR = DingRush
local S = DR.Settings

local function st() return DingRushDB and DingRushDB.settings or {} end
local function arrowShown() return not st().arrowHidden end
local function reset()
  local D = DR.Dungeon
  if D and D.MapReset then D.MapReset() return end
  local s = DR.U and DR.U.settings and DR.U.settings() or {}
  s.dungeonMapSize, s.dungeonStripPos = nil, nil
end

S.AddPage({ id = "maps", name = "Maps", area = "maps", rows = {
  { head = "Open world" },
  { kind = "check", entry = "arrowHidden", label = "Show the arrow to the current step", scope = "account",
    tip = "Off: no DingRush arrow, TomTom waypoint or game waypoint. Same as /dr arrow show | hide and the minimap button's menu.",
    get = arrowShown,
    set = function(v)
      local c = DR.commands and DR.commands.arrow
      if c then c(v and "show" or "hide") end
    end },
  { key = "arrow", label = "Which arrow", indent = true, shownIf = arrowShown },
  { key = "mapRoute", label = "Route on the world map" },
  { key = "mapArrows", label = "Direction arrows on the route", indent = true, shownIf = "mapRoute" },
  { key = "minimapRoute", label = "Route dots on the minimap" },
  { key = "questieFocus", label = "Questie shows only the current quest" },
  { head = "Dungeons" },
  { key = "dungeonMapAuto", label = "Open the map window when I enter a dungeon" },
  { key = "dungeonMapStyle", label = "Map style", indent = true },
  { key = "dungeonMapTilt", label = "3D view of the floor plan", indent = true },
  { key = "dungeonMinimap", label = "Route to the next boss on the minimap" },
  { key = "dungeonMiniWords", label = "One line under the minimap: boss, yards, direction", indent = true,
    shownIf = "dungeonMinimap" },
  { key = "dungeonMiniZoom", label = "The minimap zooms by itself", indent = true, shownIf = "dungeonMinimap" },
  { key = "dungeonBig", label = "Big minimap inside dungeons" },
  { button = "Reset the map window and the line's place", fn = reset,
    tip = "The dungeon map window goes back to its first size and place, and the line under the minimap back under the minimap." },
} })
