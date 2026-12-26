-- DingRush settings, part 4: the page hooks and /dr settings.
local _, DR = ...
local S = DR.Settings
local format, tostring, tonumber, ipairs = string.format, tostring, tonumber, ipairs
local say = S._.say

DR:On("PLAYER_LOGIN", function() S:Register() end)
DR:On("PLAYER_REGEN_ENABLED", function()
  if S.openAfterCombat then
    S.openAfterCombat = nil
    S:Open()
  end
end)
DR.OnPrefChange(function() if S.panel and S.panel:IsShown() then S:Refresh() end end)

-- /dr settings
local function onOff(w) if w == "on" then return true elseif w == "off" then return false end return nil end

function S.FindProf(text)
  local t = tostring(text or ""):lower()
  for _, n in ipairs(S.PRIMARY) do if n:lower() == t then return n end end
  for _, n in ipairs(S.SECONDARY) do if n:lower() == t then return n end end
  return nil
end

DR.commands.settings = function(rest)
  rest = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local cmd, arg = rest:match("^(%S*)%s*(.-)$")
  cmd = (cmd or ""):lower()
  if cmd == "" then S:Open() return end
  if cmd == "gear" then -- /dr settings gear ...: the Gear pages' words (DingRush_Options/ui/GearPage.lua)
    local O = DR.Options
    if O and O.Load() and DR.GearPage and DR.GearPage.Command then return DR.GearPage.Command(arg) end
    say("the Gear pages did not load: is DingRush Options on in the AddOns list?")
    return
  end
  if arg == "" and S.PageNames(cmd) then S.OpenPage(cmd) return end -- a page: /dr settings maps
  if cmd == "show" then say(S.Summary()) return end
  if cmd == "logfree" or cmd == "free" then -- #144
    local v = tonumber(arg)
    if not (v and DR.SetPref("logFree", math.floor(v))) then say("usage: /dr settings logfree 1-5") return end
    say(S.Summary())
    return
  end
  if cmd == "solo" or cmd == "group" or cmd == "party" then DR.SetPref("group", cmd) say(S.Summary()) return end
  if cmd == "elite" then -- #233 (M5): the group tip's elite-only quests
    if not DR.SetPref("elite", arg:lower()) then say("usage: /dr settings elite groups | solo") return end
    say(S.Summary())
    return
  end
  if cmd == "role" then
    local r, r2 = arg:lower():match("^(%S*)%s*(%S*)")
    if not DR.ROLES[r or ""] or (r2 ~= "" and not DR.ROLES2[r2]) then
      say("usage: /dr settings role auto | tank | healer | dps [none | tank | healer | dps]")
      return
    end
    DR.SetPref("role", r)
    if r2 ~= "" then DR.SetPref("role2", r2) end
    say(S.Summary())
    return
  end
  if cmd == "objective" then -- #481
    if not DR.SetPref("objective", arg:lower()) then say("usage: /dr settings objective play | race") return end
    say(S.Summary())
    return
  end
  -- #779: the goals at 60 (epic, priority, ah, mailin)
  local GOAL_CMD = { epic = "epicMount", priority = "goldPriority", ah = "ah", mailin = "mailIn" }
  if GOAL_CMD[cmd] then
    local a, v = arg:lower(), nil
    if cmd == "epic" then v = (a == "on" and true) or (a == "off" and false) or nil
    elseif cmd == "mailin" then v = tonumber(a) else v = a end
    if v == nil or not DR.SetPref(GOAL_CMD[cmd], v) then
      say("usage: /dr settings epic on|off | priority fast|balanced|gold | ah both|buy|none | mailin <gold>")
      return
    end
    say(S.Summary())
    return
  end
  if cmd == "appetite" then
    if not DR.SetPref("appetite", arg:lower()) then say("usage: /dr settings appetite only | level | balanced | complete") return end
    say(S.Summary())
    return
  end
  if cmd == "mount" then -- the mount goal's level
    local w = arg:lower()
    local v = tonumber(w)
    if w == "none" or w == "off" then DR.SetObjective("mount", nil, nil)
    elseif not (v and v >= 1 and v <= 60 and DR.SetObjective("mount", nil, { by = v })) then
      say("usage: /dr settings mount <level> | none")
      return
    end
    say(S.Summary())
    return
  end
  if cmd == "dungeons" or cmd == "dungeon" then
    if arg == "" then S.OpenPage("dungeons") return end
    local v = onOff(arg:lower())
    if v ~= nil then DR.SetPref("dungeons", v) say(S.Summary()) return end
    if arg:lower() == "once" then DR.SetDungeonMode("once") say(S.Summary()) return end
    local name, w = arg:match("^(.-)%s+(%S+)$")
    v = onOff((w or ""):lower())
    local e = name and DR.Dungeon and DR.Dungeon.Find and DR.Dungeon.Find(name)
    if not (e and v ~= nil) then say("usage: /dr settings dungeons on | off, or /dr settings dungeons <name> on | off") return end
    DR.SetPrefMember("dungeonSkip", e.key, (not v) and (tonumber(e.area) or true) or nil)
    say(S.Summary())
    return
  end
  if cmd == "professions" or cmd == "profession" or cmd == "profs" then
    local v = onOff(arg:lower())
    if v ~= nil then DR.SetPref("professions", v) say(S.Summary()) return end
    local name, lvl = arg:match("^(.-)%s+[bB][yY]%s+(%d+)$") -- <name> by <level>
    local w = name and "by" or nil
    if not name then name, w = arg:match("^(.-)%s+(%S+)$") end
    w = (w or ""):lower()
    v = onOff(w)
    local p = S.FindProf(name)
    local pace = ({ curve = "curve", by = "by", eventually = "eventually", someday = "eventually", none = "none" })[w]
    if p and pace then DR.SetProfPace(p, pace, tonumber(lvl)) say(S.Summary()) return end
    if not (p and v ~= nil) then
      say("usage: /dr settings professions on | off, or /dr settings professions <name> on | off | curve | by <level> | eventually | none")
      return
    end
    DR.SetPrefMember("profs", p, v)
    say(S.Summary())
    return
  end
  if cmd == "classquests" then DR.Plan.ClassQuestCmd(arg, onOff, say) return end
  if cmd == "bankalt" or cmd == "bank" then -- #172
    local B = DR.Bank
    if not B then say("no bank alt module") return end
    if arg ~= "" then S.Set("bankAlt", arg:lower() == "me" and B.Full(B.Me(), B.Tag()) or arg) end
    local a = B:Setting()
    local alt, src = B:Alt()
    say(a and format("bank alt (%s): %s", B.Key(), a)
      or alt and format("bank alt (%s): %s (%s, not set: the first letter makes it the setting)", B.Key(), alt, src)
      or format("no bank alt for %s (/dr settings bankalt <name> | me | clear)", B.Key()))
    return
  end
  local zoneCmd = { prefer = { "preferZones", true }, avoid = { "avoidZones", true },
    unprefer = { "preferZones", false }, unavoid = { "avoidZones", false } }
  local z = zoneCmd[cmd]
  if z then
    local id, name
    if arg == "" or arg:lower() == "here" then id, name = S.HereZone() else id, name = S.FindZone(arg) end
    if not id then say("no zone called \"" .. arg .. "\"") return end
    S.SetZone(z[1], id, name, z[2])
    say(S.Summary())
    return
  end
  say("/dr settings - open the settings page; maps | dungeons (pages) | show | solo | group | party | role <r> [<r2>] | dungeons [<name>] on|off|once | "
    .. "professions [<name>] on|off|curve|by <level>|eventually|none | appetite level|balanced|complete | mount <level>|none | objective play|race | "
    .. "epic on|off | priority fast|balanced|gold | ah both|buy|none | mailin <gold> | "
    .. "prefer | avoid | unprefer | unavoid [here | <zone>] | bankalt <name> | me | clear")
end
