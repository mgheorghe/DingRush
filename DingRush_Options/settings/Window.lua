-- DingRush settings, part 8: the Window and alerts page (Esc > Options > AddOns > DingRush > Window and alerts, /dr settings window).
local DR = DingRush
local S = DR.Settings

local function st() return DingRushDB and DingRushDB.settings or {} end
-- A check row that goes through the slash command's code (same side effects); not-key: shown the other way round.
local function viaCmd(entry, label, tip, cmd, get, put)
  return { kind = "check", entry = entry, label = label, tip = tip, scope = "account", get = get,
    set = function(v)
      local c = DR.commands and DR.commands[cmd]
      if c then c(put(v)) end
    end }
end
local function on(v) return v and "on" or "off" end
local function sub(word) return function(v) return word .. " " .. on(v) end end

S.AddPage({ id = "window", name = "Window and alerts", area = "window", rows = {
  { head = "Window" },
  { kind = "check", entry = "navHidden", label = "Show the step window", scope = "account",
    tip = "The step window with its tiles. Same as /dr window.",
    get = function() return not st().navHidden end,
    set = function(v)
      if DR.UI and DR.UI.SetShown then DR.UI:SetShown(v and true or false) else st().navHidden = (not v) or nil end
    end },
  viaCmd("navLocked", "Lock the window", "Stops dragging the window. Same as /dr lock.", "lock",
    function() return st().navLocked == true end, on),
  viaCmd("hereHidden", "Show the Here tile", "The tile that lists the quests around you when there are two or more. Same as /dr here.", "here",
    function() return not st().hereHidden end, on),
  viaCmd("bigItemOff", "Big quest item button", "A large button for the quest item the step needs. Same as /dr useitem.", "useitem",
    function() return not st().bigItemOff end, on),
  { key = "minimapButton", label = "Minimap button" },
  viaCmd("live", "Live hints (nodes, hunt, town, gear, mail)", "Hints from what you see and carry. Same as /dr live.", "live",
    function() return st().live ~= false end, on),
  { key = "dropTip", label = "Drop rates on a mob's tooltip" },
  { head = "Radar" },
  viaCmd("radar", "Named-mob radar", "Tells you when a named mob of your quests, or one you added, shows up. Same as /dr radar.", "radar",
    function() return st().radar ~= false end, on),
  viaCmd("radarSound", "Sound on a sighting", "A sound when the radar sees one. Same as /dr radar sound.", "radar",
    function() return st().radarSound ~= false end, sub("sound")),
  viaCmd("radarRares", "Rares of the client", "Also the rares the game itself lists. Same as /dr radar rares.", "radar",
    function() return st().radarRares ~= false end, sub("rares")),
  { key = "radarSkull", label = "Skull button on a sighting" },
  { key = "radarNames", label = "Names to watch for" },
} })
