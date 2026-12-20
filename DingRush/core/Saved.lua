-- Core, part 2/3 (#153): the character key, the plan save, saved variables, commands. Preferences: SavedPrefs.lua.
local _, DR = ...
local format, select, tostring, type = string.format, select, tostring, type
-- the earlier parts' locals (DR._)
local ADDON, say = DR._.ADDON, DR._.say
-- Character key, e.g. "Testchar-Realm". Forever can return "" from GetRealmName at login, so try the others, then the
-- realm of last time. Per-character tables match it exactly, never by name alone (#109, DR.ForChar).
-- #177: called dozens of times a second, so once the realm is known the key is cached per DingRushLog (DR.CharKeyReset() drops it).
do
  local kept, keptLog
  function DR.CharKeyReset() kept, keptLog = nil, nil end
  function DR.CharKey()
    if kept and keptLog == DingRushLog then return kept end
    local realm = GetRealmName and GetRealmName() or ""
    if realm == "" and GetNormalizedRealmName then realm = GetNormalizedRealmName() or "" end
    if realm == "" then realm = select(2, UnitFullName("player")) or "" end
    realm = type(realm) == "string" and realm:gsub("%s", "") or ""
    local log = type(DingRushLog) == "table" and DingRushLog or nil
    local known = realm ~= ""
    if known then
      if log and log.realm ~= realm then log.realm = realm end
    elseif log and type(log.realm) == "string" then
      realm = log.realm
    end
    local name = UnitName("player")
    local key = (name or "?") .. "-" .. realm
    if known and log and type(name) == "string" and name ~= "" then kept, keptLog = key, log end
    return key
  end
end

local DEFAULTS = {
  debug = false,
  autoQuest = true, -- accept and hand in route quests; Shift bypasses
  posMoving = 5,    -- seconds between position records while moving
  posIdle = 60,     -- seconds between position records while standing still
}

-- Keep the plan record only when its plan version and Atlas build are this build's, else drop it and stamp this build's
-- (#73). True when kept. A plan made from a route ("route" or "warm") ignores the Atlas build (#83); a dropped one
-- leaves DingRushLog.planCarry = {log, learn, played, driftC} for the next plan (Plan.Ensure).
function DR.CheckPlanSave(log)
  if type(log) ~= "table" then return false end
  local atlas = DR.ATLAS_BUILD
  if atlas == nil then atlas = "none" end
  local ok = log.planVersion == DR.PLAN_VERSION and log.atlasBuild == atlas
  if not ok then
    local p = log.plan
    local route = type(p) == "table" and (p.source == "route" or p.source == "warm")
    if not (route and log.planVersion == DR.PLAN_VERSION) then
      if type(p) == "table" and (type(p.learn) == "table" or tonumber(p.played)) then
        log.planCarry = { log = type(p.log) == "table" and p.log or nil, learn = type(p.learn) == "table" and p.learn or nil,
          played = tonumber(p.played), driftC = p.source == "atlas" and type(p.eta) == "table"
          and (tonumber(p.driftC) or 0) + (tonumber(p.eta.drift) or 0) or nil }
      end
      log.plan = nil
    end
    log.planVersion = DR.PLAN_VERSION
    log.atlasBuild = atlas
  end
  return ok
end

local function initSaved()
  DingRushDB = DingRushDB or {}
  DingRushDB.settings = DingRushDB.settings or {}
  for k, v in pairs(DEFAULTS) do
    if DingRushDB.settings[k] == nil then DingRushDB.settings[k] = v end
  end
    -- v6 is the only router: a save's old router choice is dropped (#95)
  DingRushDB.settings.router = nil
  DingRushDB.taxi = DingRushDB.taxi or {}
  -- the account-wide export of v0.1.0 (it is per character now)
  DingRushDB.export = nil
  DingRushLog = DingRushLog or {}
  DingRushLog.version = DR.LOG_VERSION
  DingRushLog.sessions = DingRushLog.sessions or {}
  DingRushLog.errors = DingRushLog.errors or {}
  local early = DR.earlyErrors -- #852
  DR.earlyErrors = nil
  for _, e in ipairs(early or {}) do DR:Error(e[1], e[2], e[3]) end
  DR.ATLAS_BUILD = DR.AtlasBuildMeta() -- -- #83
  DR.CheckPlanSave(DingRushLog)
end

DR.SETTING_DEFAULTS = DEFAULTS
DR:On("ADDON_LOADED", function(_, name)
  if name ~= ADDON then return end
  initSaved()
end)

-- SavedVariables size: sessions the planner has ingested are dropped from DingRushLog,
-- always keeping the last two. DingRushRoutes[char].ingested = start (epoch) of the newest session ingest.py read
-- (emit.py writes it); no such field: nothing is dropped.
local KEEP_SESSIONS = 2
function DR:RotateSessions()
  local list = DingRushLog and DingRushLog.sessions
  local r = DingRushRoutes and DingRushRoutes[DR.CharKey()]
  local cut = type(r) == "table" and tonumber(r.ingested)
  if not (list and cut) then return 0 end
  local keep, dropped, n = {}, 0, #list
  for i, s in ipairs(list) do
    if i <= n - KEEP_SESSIONS and type(s) == "table" and tonumber(s.start) and s.start <= cut then
      dropped = dropped + 1
    else
      keep[#keep + 1] = s
    end
  end
  if dropped > 0 then
    DingRushLog.sessions = keep
    DingRushLog.rotated = (DingRushLog.rotated or 0) + dropped
    DingRushLog.rotatedTo = cut
  end
  return dropped
end

-- #96: the quest export is almost all of the per-character file (6 MB for a level-30 main), written on every reload.
-- Once the planner ingested a session that began after it was made, it is in data/raw (ingest.py keeps the whole
-- file): it is dropped, with a one-line summary kept for /dr status.
function DR:RotateExport()
  local ex = DingRushLog and DingRushLog.export
  local r = DingRushRoutes and DingRushRoutes[DR.CharKey()]
  local cut = type(r) == "table" and tonumber(r.ingested)
  if not (type(ex) == "table" and cut and tonumber(ex.made) and ex.made <= cut) then return false end
  DingRushLog.exportInfo = { made = ex.made, scope = ex.scope, min = ex.min, max = ex.max,
    quests = ex.counts and ex.counts.quests, npcs = ex.counts and ex.counts.npcs }
  DingRushLog.export = nil
  return true
end

-- A new session on every login and /reload; ingest.py joins sessions less than two minutes apart.
DR:On("PLAYER_LOGIN", function()
  initSaved()
  local step = DR.Perf.Step -- #1012: each step timed in debug mode
  local ok, err = pcall(step, "RotateSessions", DR.RotateSessions, DR)
  if not ok then DR:Error("rotate sessions", err) end
  if DR.ExportStore then -- #1026: to DingRush_Export, before any drop
    ok, err = pcall(step, "MoveExport", DR.ExportStore.Migrate)
    if not ok then DR:Error("move export", err) end
  end
  ok, err = pcall(step, "RotateExport", DR.RotateExport, DR)
  if not ok then DR:Error("rotate export", err) end
  if DR.UploadAck then -- #1026: what the website holds leaves the file
    ok, err = pcall(step, "UploadAck", DR.UploadAck.Login)
    if not ok then DR:Error("upload ack", err) end
  end
  if DR.Recs then -- #1026: closed sessions to text blocks
    ok, err = pcall(step, "PackSessions", DR.Recs.Login)
    if not ok then DR:Error("pack sessions", err) end
  end
  DR.CapList(DingRushLog.asks, DR.MAX_ASKS)
  DR.CapKeyed(DingRushLog.errors, DR.MAX_ERRORS, "last")
  DR.CapKeyed(DingRushLog.blocks, DR.MAX_BLOCKS, "t")
  DR.t0 = GetTime()
  local _, class, classID = UnitClass("player")
  local _, race, raceID = UnitRace("player")
  local session = {
    start = time(),
    char = DR.CharKey(),
    guid = DR.Plain(UnitGUID and UnitGUID("player")), -- #109: a route may carry it (DR.ForChar)
    class = class, classID = classID,
    race = race, raceID = raceID,
    faction = (UnitFactionGroup("player")),
    level = UnitLevel("player"),
    build = (select(2, GetBuildInfo())),
    addon = DR.version,
    recs = {},
  }
  DingRushLog.sessions[#DingRushLog.sessions + 1] = session
  DR.session = session
  if DR.OnSessionStart then step("OnSessionStart", DR.OnSessionStart, DR) end
end)

local function countRecs()
  local n = 0
  for _, s in ipairs(DingRushLog.sessions) do n = n + DR.Recs.Count(s) end
  return n
end

local commands = {}
DR.commands = commands

commands.status = function()
  say(format("v%s  sessions: %d  records: %d  this session: %d",
    DR.version, #DingRushLog.sessions, countRecs(), DR.Recs.Count(DR.session)))
  if (DingRushLog.rotated or 0) > 0 then
    say(format("%d ingested session%s dropped from the log so far", DingRushLog.rotated,
      DingRushLog.rotated == 1 and "" or "s"))
  end
  local ex = DingRushLog.export
  if ex then
    say(format("export: levels %d-%d, %d quests, %d NPCs, made %s", ex.min, ex.max,
      ex.counts and ex.counts.quests or 0, ex.counts and ex.counts.npcs or 0, date("%Y-%m-%d %H:%M", ex.made)))
    say("export scope: " .. tostring(ex.scope or "mine"))
  elseif DingRushLog.exportInfo then
    local i = DingRushLog.exportInfo
    local where = i.at and ("kept in the " .. tostring(i.at) .. " addon, loaded only by /dr export")
      or "ingested by the planner and dropped from this file" -- #1026: the summary alone, nothing loaded
    say(format("export: %s (levels %s-%s, %s quests, made %s)", where,
      tostring(i.min or "?"), tostring(i.max or "?"), tostring(i.quests or "?"), date("%Y-%m-%d %H:%M", tonumber(i.made) or 0)))
  else
    say("no quest export yet: /dr export")
  end
  local up = DR.UploadNote and DR.UploadNote.Line(DR.UploadNote.Now()) -- #1026: what reached the website
  if up then say(up) end
  say("Data reaches disk on /reload or logout.")
end

-- #177: /dr perf [all | reset | chat]: the slowest ticks timed in debug mode
commands.perf = function(rest)
  if tostring(rest or ""):lower():find("chat", 1, true) then -- #132: this session only
    DR.Perf.chat = not DR.Perf.chat
    say("perf: slow ticks in chat " .. (DR.Perf.chat and "on" or "off") .. " (this session)")
    return
  end
  if tostring(rest or ""):lower():find("reset", 1, true) then
    if type(DingRushLog) == "table" then DingRushLog.perf, DingRushLog.roadsJob, DingRushLog.perfLogin, DingRushLog.perfWhy = nil, nil, nil, nil end
    say("perf: cleared")
    return
  end
  local lines = DR.Perf.Lines()
  if #lines == 0 and #DR.Perf.LoginLines() == 0 and #DR.Perf.WhyLines() == 0 then
    say(DR.Perf.On() and "perf: nothing timed yet" or "perf: timing is on in debug mode only (/dr debug)")
    return
  end
  -- #180: the 20 slowest; /dr perf all says every one
  local all = tostring(rest or ""):lower():find("all", 1, true)
  for k = 1, all and #lines or math.min(20, #lines) do say("perf: " .. lines[k]) end
  local RJ = DR.Roads and DR.Roads.JOB -- (#1008: the roads job's counts)
  for _, line in ipairs(RJ and RJ.Lines and RJ.Lines() or {}) do say("perf: " .. line) end
  for _, line in ipairs(DR.Perf.LoginLines()) do say("perf: " .. line) end -- #1012: the login's steps, all
  if all then for _, line in ipairs(DR.Perf.WhyLines()) do say("perf: " .. line) end end -- #1079: counts by reason
end

commands.debug = function()
  DingRushDB.settings.debug = not DingRushDB.settings.debug
  say("debug " .. (DingRushDB.settings.debug and "on" or "off"))
end

commands.mark = function(rest)
  DR:Rec("note", rest ~= "" and rest or "mark", DR.Pos())
  say("noted: " .. (rest ~= "" and rest or "mark"))
end

-- The /dr help, built from DR.commands (a new command is listed at once); DR.COMMAND_HELP gives a command's
-- "<args> - <what>", one line each; a command without one is listed by its name.
DR.COMMAND_HELP = {
  status = "- what's recorded", version = "- the addon version", help = "[command] - this list, or one command",
  window = "- show or hide the step window", settings = "[show | solo | group | role | dungeons | ...] - the settings page",
  next = "- move on to the next step", back = "- back to the step before", skip = "- skip this step",
  ["goto"] = "<n> | <place or NPC> [x y] | here | quest <q> | objective <q> | turnin <q> | clear - jump to step n, or "
    .. "make a place (here: the world map's cursor or your map pin) or a quest's giver (with the quests before it), "
    .. "objectives or hand-in NOW", route = "- the route in chat",
  only = "[<id>,+<id>,... | clear] - work only on these quests (up to 30; +id: pick it up only): no live plan, errand "
    .. "or offer until they're done; alone: the list and each quest's state; clear: back to the planned route (also "
    .. "/dr plan <id>,<id>,...)",
  rep = "[<faction> [standing] | clear] - your standings; with a faction (name or id): work only on its reputation "
    .. "(the quests that reward it, through /dr only, and the mobs that give it) up to the standing (default: the next)",
  sync = "- re-read your quest log",
  reroute = "- put the closer steps first", ask = "<question> - save a snapshot for Claude and reload",
  pace = "- XP/h against the plan", auto = "- toggle auto accept and hand-in (Shift bypasses)",
  arrow = "auto | journeys | tomtom | both - how the way is shown", focus = "on | off - Questie focus on the current quest",
  leave = "- put the current quest off, come back later", why = "- what NOW and NEXT are worth, the last decisions",
  plan = "[n | tail [n] | status | stays | log [n] | values | set <name> <value> | perf | dungeon [set <NAME> <value>]] - the "
    .. "plan: its stays, or stay n's quests, grinds and hand-ins, the tail table of the next n stays, its status, decisions, "
    .. "values, the Atlas's costs in this client, the dungeon offer and its values"
    .. "; paste | saved | run <n> | rename <n> <name> | delete <n> | export | stop: plan codes (#857), a whole custom plan "
    .. "pasted in a window and run in its order",
  plans = "[all | select <n> | add | range <from> <to> | rename <n> <name> | delete <n> | export <n> | open] - every plan "
    .. "you can choose, by number or name: your planned route with and without dungeon runs, a part of it between two levels, "
    .. "the dungeons, your own plan codes; open: the Plans page",
  rebuild = "- make the plan again (keeps its log and your pins)",
  dungeon = "[name | off | runs | next | newrun] - dungeons for your level; start a dungeon's guide",
  ["dungeon!"] = "<name> - that dungeon alone", class = "[<class> | off] - class mode: every class quest, by chain, with your state", role = "[auto | tank | healer | dps | tank+healer] - the role you group as",
  sell = "[reset] - the items you kept at a merchant", cleanup = "[reset] - quests worth dropping",
  prof = "[on | off | smart | all] - the professions tile", here = "[on | off] - the Here tile", lock = "[on | off] - lock the window",
  live = "[on | off] - live hints and their status", stream = "[on | off | test | combat on|off | path auto|channel|whisper] - Go live: status lines through the chat log for the uploader; test: which lines reach the log",
  gather = "[where | soft|nudge|sound|track on | off] - where to gather here, gathering helpers and status",
  profession = "mining|herbalism [<node>] | skinning [<leather>] | off - profession mode: node to node (or beast to beast) for the most skill (or that node/leather and up)",
  radar = "[on | off | add <name> | remove <name>] - the named-mob radar", skin = "[on | off] - skinning marks",
  uploadnote = "[on | off] - the chat line to upload your play",
  bank = "[show | <name> | me] - the bank alt of this realm", market = "- the AH: what sells, the set pieces to buy, the mail that waits", account = "[send | take | helper] - your other characters as last seen, the helper's list", map = "[on | off] - the route on the world map",
  setup = "[back] - what a fresh character still needs", overrides = "[clear] - what you told the router",
  replan = "[clear | blocks] - plan again from here, forget blocked quests", alt = "- the other hub you can choose",
  audit = "[last | stays] - the router's plan against what you did; the plan's stays priced against played",
  report = "- the last steps you called wrong, and what you did next",
  splits = "[levels | stays] - each level and stay: plan, took, best of your account",
  ledger = "[zone | n] - each stay's quests by verdict (in plan, reserve, skip, locked, unverified, done) and its verified share",
  pin = "[next | never | smaller | larger | clear] [zone | n] - your wish for a zone: the plan is solved under it at its next build (never for good, the others once)",
  advice = "[reset] - the offers you blocked with the x (not offered again); reset forgets them and the skips", export = "[min max] [mine] | clear - save QuestieDB quests for the planner; data [all | check] - your play data as text for the website (check: the deflate self-test)",
  data = "[quests] - which quest data is loaded, and the Data page (play data to the website, settings from it); quests: no page",
  import = "<settings text> | undo - apply settings from the website (a long text: the Data page)", gear = "[review | weights] - gear upgrades; review: what to wear, bank or sell; weights: both specs", mark = "<text> - put a note in the log here",
  selftest = "[marks] - which optional game APIs this client has", perf = "[all | reset | chat] - the slowest ticks (debug mode); chat says new slow ticks in chat",
  debug = "- toggle debug messages", router = "- what the live router is working with",
}
-- A command's first words, checked before it runs (a word not in the list prints what it takes): words = the allowed
-- first words, num = a number too, list = a list of numbers ("4128,+4126"), second = the allowed second words (after
-- those in `with`, when it is given).
DR.COMMAND_ARGS = {
  map = { words = { "on", "off" }, usage = "on | off" }, skin = { words = { "on", "off" }, usage = "on | off" },
  live = { words = { "on", "off", "test" }, usage = "on | off | test" }, perf = { words = { "all", "reset", "chat" }, usage = "all | reset | chat" },
  overrides = { words = { "clear" }, usage = "clear" }, setup = { words = { "back" }, usage = "back" },
  sell = { words = { "reset" }, usage = "reset" }, gear = { words = { "review", "weights" }, usage = "review | weights" }, cleanup = { words = { "reset" }, usage = "reset" },
  audit = { words = { "last", "stays" }, usage = "last | stays" },
  splits = { words = { "levels", "stays" }, usage = "levels | stays" }, advice = { words = { "reset" }, usage = "reset" }, selftest = { words = { "marks", "mark" }, usage = "marks" },
  replan = { words = { "clear", "blocks" }, usage = "clear | blocks" },
  only = { words = { "clear", "off" }, list = true, usage = "<id>,+<id>,... | clear" },
  export = { words = { "clear", "mine", "data" }, num = true, usage = "[min max] [mine] | clear | data [all | check]",
    second = { "all", "check" }, with = { data = true } },
  data = { words = { "quests" }, usage = "quests" },
  radar = { words = { "on", "off", "add", "remove", "sound", "skull", "rares" }, with = { sound = true, skull = true, rares = true },
    second = { "on", "off" }, usage = "on | off | add <name> | remove <name> | sound | skull | rares, then on | off" },
  gather = { words = { "where", "soft", "nudge", "sound", "track" }, second = { "on", "off" },
    with = { soft = true, nudge = true, sound = true, track = true }, usage = "where | soft | nudge | sound | track, then on | off" },
}
-- The command names for the list, sorted: every registered command, and the ones DR.COMMAND_HELP describes ("dungeon!"
-- is dungeon's other spelling).
function DR.CommandNames()
  local out, seen = {}, {}
  for k, v in pairs(commands) do if type(v) == "function" and not k:find("!$") then out[#out + 1], seen[k] = k, true end end
  for k in pairs(DR.COMMAND_HELP) do if not seen[k] and not k:find("!$") then out[#out + 1] = k end end
  table.sort(out)
  return out
end
local function helpLine(name)
  local h = DR.COMMAND_HELP[name]
  return "/dr " .. name .. (h and (" " .. h) or "")
end
function DR.PrintHelp(only)
  if only and only ~= "" and commands[only] then DR.Print(helpLine(only)) return end
  DR.Print("v" .. tostring(DR.version) .. " commands (/dr <command>):") -- DR.Print puts "DingRush" in front
  for _, n in ipairs(DR.CommandNames()) do DR.Print("  " .. helpLine(n)) end
end
commands.version = function() DR.Print("v" .. tostring(DR.version)) end -- DR.Print puts "DingRush" in front
commands.help = function(rest) DR.PrintHelp((tostring(rest or ""):lower():match("^%S+"))) end
-- A command word that is not one: the closest ones, else all of them.
function DR.UnknownCommand(word)
  DR.Print(format("Unknown command '%s'.", tostring(word)))
  local w, close = tostring(word):lower(), {}
  local function dist(a, b)
    local prev = {}
    for j = 0, #b do prev[j] = j end
    for i = 1, #a do
      local cur = { [0] = i }
      for j = 1, #b do
        cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a:byte(i) == b:byte(j) and 0 or 1))
      end
      prev = cur
    end
    return prev[#b]
  end
  for _, n in ipairs(DR.CommandNames()) do
    if n:find(w, 1, true) or w:find(n, 1, true) or dist(w, n) <= 2 then close[#close + 1] = n end
  end
  if #close > 0 then
    for _, n in ipairs(close) do DR.Print("  " .. helpLine(n)) end
    DR.Print("/dr help lists all the commands.")
  else
    DR.PrintHelp()
  end
end
-- false (after saying what it takes) when the command's first word is not one it accepts.
function DR.CheckCommandArgs(name, rest)
  local spec = DR.COMMAND_ARGS[name]
  rest = tostring(rest or ""):lower()
  local first, second = rest:match("^%s*(%S+)%s*(%S*)")
  if not (spec and first) then return true end
  local ok = (spec.num and first:match("^%d+$") ~= nil) or (spec.list and first:match("^[%d,+]+$") ~= nil) -- #839
  for _, w in ipairs(spec.words) do if first == w then ok = true end end
  if not ok then
    DR.Print(format("/dr %s: '%s' is not something it takes. Use: /dr %s %s", name, first, name, spec.usage))
    return false
  end
  if spec.second and second ~= "" and (not spec.with or spec.with[first]) then
    local ok2 = false
    for _, w in ipairs(spec.second) do if second == w then ok2 = true end end
    if not ok2 then
      DR.Print(format("/dr %s %s: '%s' is not something it takes. Use: /dr %s %s", name, first, second, name, spec.usage))
      return false
    end
  end
  return true
end

SLASH_DINGRUSH1 = "/dr"
SLASH_DINGRUSH2 = "/dingrush"
-- #752: /ding only when no other addon holds it at login.
DR.SLASH_OPTIONAL = { { key = "DINGRUSH_DING", cmd = "/ding" } }
local function slashTaken(G, cmd)
  local hash = G.hash_SlashCmdList
  if type(hash) == "table" and hash[cmd:upper()] then return true end
  for name in pairs(G.SlashCmdList or {}) do
    local i, s = 1, G["SLASH_" .. name .. "1"]
    while s do
      if type(s) == "string" and s:lower() == cmd then return true end
      i = i + 1
      s = G["SLASH_" .. name .. i]
    end
  end
  return false
end
-- Registers the free optional commands; returns {cmd = true} of those it took.
function DR.RegisterOptionalSlash(G)
  G = G or _G
  local took, n = {}, {}
  for _, o in ipairs(DR.SLASH_OPTIONAL) do
    if not slashTaken(G, o.cmd) then
      n[o.key] = (n[o.key] or 0) + 1
      G["SLASH_" .. o.key .. n[o.key]] = o.cmd
      took[o.cmd] = true
    end
  end
  if n.DINGRUSH_DING then G.SlashCmdList.DINGRUSH_DING = function(msg) G.SlashCmdList.DINGRUSH(msg) end end
  return took
end
DR:On("PLAYER_LOGIN", function() DR.RegisterOptionalSlash(_G) end)
SlashCmdList.DINGRUSH = function(msg)
  local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  if DR.RecUI then DR:RecUI("slash", cmd ~= "" and cmd or "status") end -- the command name only (#43)
  local name = cmd ~= "" and cmd or "status"
  local fn = commands[name]
  if not fn then DR.UnknownCommand(cmd) return end
  if not DR.CheckCommandArgs(name, rest) then return end
  fn(rest or "")
end
