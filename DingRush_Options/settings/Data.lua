-- DingRush settings, part 8: the Recording rows of the Data page (Esc > Options > AddOns > DingRush > Data, /dr settings data).
-- The page's two tools (export, import) are drawn by ui/DataPage*.lua, which calls S.BuildRows for these rows.
local DR = DingRush
local S = DR.Settings

local function command(name, arg)
  local c = DR.commands and DR.commands[name]
  return c and c(arg)
end

local rows = { { head = "Recording" }, { key = "uploadNote", label = "Chat notice to upload your play" } }
for _, r in ipairs(DR.Survey and DR.Survey.Rows and DR.Survey.Rows() or {}) do rows[#rows + 1] = r end
-- go live: /dr stream on | off and /dr stream combat on | off do the switching
rows[#rows + 1] = { key = "stream", label = "Go live: status lines for the uploader",
  set = function(v) command("stream", v and "on" or "off") end }
rows[#rows + 1] = { key = "streamCombat", label = "Go live: combat log positions", indent = true, shownIf = "stream",
  set = function(v) command("stream", v and "combat on" or "combat off") end }
rows[#rows + 1] = { key = "posMoving", label = "Seconds between position records while moving" }
rows[#rows + 1] = { key = "posIdle", label = "Seconds between position records standing still" }
rows[#rows + 1] = { key = "verChannel", label = "Version check channel" }
rows[#rows + 1] = { key = "debug", label = "Debug messages in chat" }

S.AddPage({ id = "data", name = "Data", area = "data", embed = true, rows = rows })
