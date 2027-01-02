-- Stream, Go live (#504): a status line every K.EVERY s into the game's own log (C_Log, Logs\General.log) with filler,
-- so the game writes it at once (#1323); the uploader tails it. Without C_Log: a whisper to yourself. Off by default.
-- A line holds no "|" (chat's escape character) and no name: "DR1" and space-separated key=value (docs/LIVE.md).
local _, DR = ...

local Stream = { _ = {} }
DR.Stream = Stream

local K = {
  EVERY = 5,      -- s: one status line this often
  LOGIN_SEC = 8,  -- s: after login the stream waits for the chat system
  JOIN_SEC = 15,  -- s: no channel after this long: the lines go as whispers
  MISSES = 2,     -- channel lines in a row with no echo: the lines go as whispers
  EVENTS = 6,     -- events one line carries at most
  QUEUE = 24,     -- events kept for the next lines
  MAXLEN = 250,   -- characters of a line; chat takes 255
  BLOCK_SEC = 1,  -- s: a blocked action this soon after a channel call is that call, whatever name it gets
  HOLD_SEC = 30,  -- s: no lines after one was blocked out of a fight, or after the log refused one
  IDLE = 15,      -- s: the log path's line this often while nothing changed
  HELD = 49152,   -- bytes of a log the game holds before it writes them all (#1323, measured)
  PAD = 4000,     -- characters of one filler line; the client cuts a line at 4,089
  OVER = 31,      -- bytes the client adds to a log line: the stamp, "[N][Lua] ", the line end
  SLACK = 256,    -- bytes of filler past HELD
  REC_MAX = 400,  -- characters of a record the feed takes; a longer one is left out (#1411)
  REC_QUEUE = 300, -- records waiting for the next write; past it the oldest is dropped
  SYS_SEC = 2,    -- s: a "no player named" reply this soon after a whisper of ours is its answer
}
Stream.K = K
Stream.HEAD, Stream.TEST_HEAD, Stream.PREFIX, Stream.PAD_HEAD, Stream.REC_HEAD = "DR1", "DRT1", "DRLIVE", "DR0", "DR2"

local floor, min, format, tostring, tonumber, type, pcall, ipairs = math.floor, math.min, string.format, tostring,
  tonumber, type, pcall, ipairs
local tconcat, tremove, ceil, rep = table.concat, table.remove, math.ceil, string.rep

Stream.path = nil   -- "log", "channel" or "whisper": where the lines go now
Stream.why = nil    -- why they are whispers
Stream.seq = 0      -- lines sent this session
Stream.wait = nil   -- the channel line whose echo has not come
Stream.miss = 0
Stream.events = {}  -- { s = "T123", left = lines it still rides }
Stream.recs = {}    -- the feed's record lines waiting for the next write (#1411)
Stream.recN = 0     -- records queued since the stream started
-- Kinds the feed leaves out: places (the status line has the place) and the bulky snapshots.
Stream.NO_REC = { p = true, bs = true, cs = true, tb = true, rk = true }

local function st()
  if type(DingRushDB) ~= "table" then return {} end
  DingRushDB.settings = DingRushDB.settings or {}
  return DingRushDB.settings
end
function Stream.On() return st().stream == true end

local function word(n)
  local t = {}
  for i = 1, n do
    local k = math.random(1, 26)
    t[i] = ("abcdefghijklmnopqrstuvwxyz"):sub(k, k)
  end
  return tconcat(t)
end
Stream._.word = word

-- The account's own store: the private channel (a random name and password, made once), what the test found.
function Stream.Store()
  if type(DingRushDB) ~= "table" then return nil end
  local id = DingRushDB.stream
  if type(id) ~= "table" or type(id.chan) ~= "string" or type(id.pass) ~= "string" then
    id = { chan = "dr" .. word(10), pass = word(12) }
    DingRushDB.stream = id
  end
  return id
end
function Stream.Ident()
  local id = Stream.Store()
  if not id then return nil end
  return id.chan, id.pass
end

-- A custom channel's number, nil when not in it (also VersionCheck's, #1159)
function Stream.IdOf(chan)
  if type(chan) ~= "string" or type(GetChannelName) ~= "function" then return nil end
  local id = tonumber(DR.Plain((GetChannelName(chan))))
  return id and id > 0 and id or nil
end
function Stream.ChannelId() return Stream.IdOf((Stream.Ident())) end

-- Joined temporary (not saved) and without a chat frame, so its lines show in no window.
function Stream.JoinName(chan, pass)
  local join = JoinTemporaryChannel or JoinChannelByName
  if type(chan) ~= "string" or type(join) ~= "function" then return false end
  return (pcall(join, chan, pass))
end
function Stream.Join()
  local chan, pass = Stream.Ident()
  if not chan then return false end
  Stream.chanAt = GetTime()
  return Stream.JoinName(chan, pass)
end

local function chatSend(msg, kind, target)
  local f = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
  if type(f) ~= "function" then return false end
  local ok, err = pcall(f, msg, kind, nil, target)
  if not ok then DR:Error("stream send", err, true) end
  return ok
end

-- The whisper target: Name-Realm (spaces dropped), the realm from UnitFullName, else GetNormalizedRealmName.
function Stream.Me()
  local name, realm
  if UnitFullName then name, realm = UnitFullName("player") end
  name, realm = DR.Plain(name), DR.Plain(realm)
  if type(name) ~= "string" or name == "" then name = DR.Plain(UnitName and UnitName("player")) end
  if type(name) ~= "string" or name == "" then return nil end
  if type(realm) ~= "string" or realm == "" then realm = DR.Plain(GetNormalizedRealmName and GetNormalizedRealmName()) end
  if type(realm) == "string" and realm ~= "" then return name .. "-" .. realm:gsub("%s", "") end
  return name
end

-- One line over a path; the character's name goes to the whisper call only, never into a line.
function Stream.Send(line, path)
  if path == "channel" then
    local id = Stream.ChannelId()
    if id ~= nil then Stream.chanAt = GetTime() end
    return id ~= nil and chatSend(line, "CHANNEL", id)
  elseif path == "whisper" then
    local me = Stream.Me()
    if not me then return false end
    Stream.whisperAt = GetTime()
    return chatSend(line, "WHISPER", me)
  end
  return false
end

local function ours(text)
  text = DR.Plain(text)
  return type(text) == "string" and (text:sub(1, 4) == "DR1 " or text:sub(1, 5) == "DRT1 ")
end
Stream.Ours = ours

-- The system reply to a whisper to a name this client does not know, as a pattern from the game's own format.
function Stream.NotFoundPattern()
  local fmt = type(ERR_CHAT_PLAYER_NOT_FOUND_S) == "string" and ERR_CHAT_PLAYER_NOT_FOUND_S
    or "No player named '%s' is currently playing."
  return "^" .. fmt:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%s", "(.+)") .. "$"
end

-- True for that reply within K.SYS_SEC of a whisper of ours.
function Stream.NotFound(text)
  text = DR.Plain(text)
  if type(text) ~= "string" or not Stream.whisperAt or GetTime() - Stream.whisperAt > K.SYS_SEC then return false end
  return text:find(Stream.NotFoundPattern()) ~= nil
end
function Stream.SysFilter(_, _, text) return Stream.NotFound(text) end

-- Our whisper to ourselves was answered "no player named": say it once, stop Go live, report it to the test.
function Stream.NoWhisper()
  local T = Stream.Test
  if T and T.busy and T.run then T.run.noWhisper = true end
  if Stream.dead then return end
  if Stream.On() and Stream.path == "whisper" then
    Stream.dead = true
    Stream.Set(false)
    DR.Print("live: this client can't whisper to you either; Live is stopped (/dr stream on to try again)")
  end
end

-- The whispers to yourself stay out of the chat windows (the game logs them all the same).
local hidden = false
function Stream.Hide()
  if hidden or type(ChatFrame_AddMessageEventFilter) ~= "function" then return hidden end
  local f = function(_, _, text) return ours(text) end
  ChatFrame_AddMessageEventFilter("CHAT_MSG_WHISPER", f)
  ChatFrame_AddMessageEventFilter("CHAT_MSG_WHISPER_INFORM", f)
  ChatFrame_AddMessageEventFilter("CHAT_MSG_SYSTEM", Stream.SysFilter)
  hidden = true
  return true
end

-- Chat logging on while the stream runs; off again only when the stream turned it on.
function Stream.Logging(on)
  local id = Stream.Store()
  if type(LoggingChat) ~= "function" or not id then return false end
  if on then
    local ok, was = pcall(LoggingChat)
    if ok and not was then
      id.logOurs = true
      pcall(LoggingChat, true)
    end
  elseif id.logOurs then
    id.logOurs = nil
    pcall(LoggingChat, false)
  end
  return true
end

---------------------------------------------------------------------------------------------------- the game's own log
-- #1323: C_Log.LogMessage writes "<stamp>  [N][Lua] <text>" to Logs\General.log: no chat, no server, nothing a fight
-- blocks. The game holds a log's lines and writes them all once they reach K.HELD bytes, so filler follows each line.
local function logFn()
  local L = C_Log
  local f = type(L) == "table" and L.LogMessage
  return type(f) == "function" and f or nil
end
function Stream.CanLog() return logFn() ~= nil end

function Stream.Log(text)
  local f = logFn()
  if not f then return false end
  local ok, err = pcall(f, text)
  if not ok then DR:Error("stream log", err, true) end
  return ok
end

-- Filler after `written` characters of ours: the held text passes K.HELD and the game writes the file now.
-- Returns the filler lines written, false when the client refused one.
local filler
function Stream.Pad(written)
  if not filler or #filler ~= K.PAD then
    local head = Stream.PAD_HEAD .. " filler: the game writes this log once it holds 48 KB (DingRush Go live) "
    filler = head .. rep(".", K.PAD - #head)
  end
  local n = ceil((K.HELD + K.SLACK - written - K.OVER) / (K.PAD + K.OVER))
  for _ = 1, n do
    if not Stream.Log(filler) then return false end
  end
  return n
end

-- The combat log with positions (advanced logging): the uploader's map dot while you fight.
function Stream.Combat(on)
  if type(LoggingCombat) ~= "function" then return false end
  local get = (C_CVar and C_CVar.GetCVar) or GetCVar
  local set = (C_CVar and C_CVar.SetCVar) or SetCVar
  if on and type(get) == "function" and type(set) == "function" and get("advancedCombatLogging") ~= "1" then
    pcall(set, "advancedCombatLogging", "1")
  end
  return (pcall(LoggingCombat, on and true or false))
end

-- Unix milliseconds, exact once Stream.Sync caught time()'s tick against GetTime(); else whole seconds, false.
function Stream.NowMs()
  if Stream.clock then return floor(GetTime() * 1000 + Stream.clock + 0.5), true end
  return time() * 1000, false
end

---------------------------------------------------------------------------------------------------- the line
local function clean(s, n)
  s = tostring(s):gsub("[^%w:_%.%-/,]", "_")
  return s:sub(1, n or 24)
end
local function int(v)
  v = tonumber(DR.Plain(v))
  return v and floor(v + 0.5) or nil
end
local function pct(a, b)
  a, b = tonumber(DR.Plain(a)), tonumber(DR.Plain(b))
  if not a or not b or b <= 0 then return nil end
  return floor(a / b * 100 + 0.5)
end

local parts = {}
local function put(k, v) if v ~= nil then parts[#parts + 1] = k .. "=" .. tostring(v) end end

-- A quest's objectives summed: done, needed; nil when the log has none.
local function progress(q)
  local get = DR.LogObjectives
  if not q or type(get) ~= "function" then return nil end
  local ok, list = pcall(get, q)
  if not ok or type(list) ~= "table" then return nil end
  local have, need = 0, 0
  for _, o in ipairs(list) do
    local h, n = tonumber(DR.Plain(o.numFulfilled)), tonumber(DR.Plain(o.numRequired))
    if h and n and n > 0 then have, need = have + min(h, n), need + n end
  end
  if need == 0 then return nil end
  return have, need
end

local function putStep()
  local Nav = DR.Nav
  if not (Nav and Nav.Current) then return end
  local s, i = Nav:Current()
  if i then put("s", i .. "/" .. #Nav.steps) end
  if type(s) == "table" then
    local q = tonumber(s.q)
    put("k", clean(s.type or "?", 12) .. (q and (":" .. q) or ""))
    local have, need = progress(q)
    if have then put("q", have .. "/" .. need) end
  end
  if Nav.NowId then
    local ok, id = pcall(Nav.NowId, Nav, Nav.arrow)
    if ok and id and id ~= "step" then put("n", clean(id, 24)) end
  end
end

-- Stream.Line(): the status line now; nil without a character id. Fields: docs/LIVE.md.
function Stream.Line()
  local guid = DR.Plain(UnitGUID and UnitGUID("player"))
  if type(guid) ~= "string" or guid == "" then return nil end
  for i = #parts, 1, -1 do parts[i] = nil end
  parts[1] = Stream.HEAD
  put("g", clean(guid, 40))
  put("t", time())
  put("l", int(UnitLevel("player")))
  local xp, xpMax = int(UnitXP("player")), int(UnitXPMax("player"))
  if xp and xpMax then put("x", xp .. "/" .. xpMax) end
  put("r", int(GetXPExhaustion and GetXPExhaustion() or 0))
  local map, x, y = DR.Pos()
  put("m", int(map))
  if x and y then put("p", format("%.2f,%.2f", x, y)) end
  putStep()
  local p = DR.Plan and DR.Plan.Get and DR.Plan.Get()
  if p and tonumber(p.cur) and p.stays[p.cur] then
    put("y", p.cur .. "/" .. #p.stays .. ":" .. (int(p.stays[p.cur].map) or 0))
  end
  local Dg = DR.Dungeon
  if Dg and Dg.LiveFields then Dg.LiveFields(put, clean) end -- #783: u, ua, ub, un, uo
  put("h", pct(UnitHealth("player"), UnitHealthMax("player")))
  put("w", pct(UnitPower("player"), UnitPowerMax("player")))
  put("d", int(DR.Nav and DR.Nav.DriftNow and DR.Nav.DriftNow()))
  if UnitAffectingCombat and DR.Plain(UnitAffectingCombat("player")) then put("c", 1) end
  local ev = Stream.events
  if #ev > 0 then
    local t = {}
    for j = 1, min(#ev, K.EVENTS) do t[j] = ev[j].s end
    put("e", tconcat(t, ","))
  end
  -- radians counter-clockwise from north; nil inside an instance. Last, so a full line drops it first (#1544).
  local facing = GetPlayerFacing and DR.Plain(GetPlayerFacing())
  if type(facing) == "number" then put("f", format("%.2f", facing)) end
  local line = tconcat(parts, " ")
  while #line > K.MAXLEN and #parts > 3 do
    parts[#parts] = nil
    line = tconcat(parts, " ")
  end
  return line
end

-- An event for the next lines: T<quest> handed in, A<quest> accepted, L<level>, D died. Each rides two lines.
function Stream.Event(code)
  if not Stream.On() then return false end
  local ev = Stream.events
  ev[#ev + 1] = { s = code, left = 2 }
  while #ev > K.QUEUE do tremove(ev, 1) end
  return true
end

local function rode()
  local ev = Stream.events
  for j = min(#ev, K.EVENTS), 1, -1 do
    ev[j].left = ev[j].left - 1
    if ev[j].left <= 0 then tremove(ev, j) end
  end
end

---------------------------------------------------------------------------------------------------- the ticker
local function whisper(why)
  if Stream.path == "whisper" then return end
  Stream.path, Stream.why, Stream.wait = "whisper", why, nil
  DR.Print("live: " .. why .. "; the lines go as whispers to yourself (hidden)")
end

-- The path the owner forced (/dr stream path), else the game's own log where the client has it (#1323), else the
-- channel where a test proved it, else whispers: trying the channel first got the addon blocked on Forever.
-- Second value: true when forced.
function Stream.Forced()
  local id = Stream.Store()
  if not id then return nil end
  if id.path == "log" and Stream.CanLog() then return "log", true end
  if id.path == "channel" or id.path == "whisper" then return id.path, true end
  if Stream.CanLog() then return "log", false end
  local w = id.works
  if type(w) == "table" and w.channel == true then return "channel", false end
  return "whisper", false
end

local function fighting()
  if InCombatLockdown and InCombatLockdown() then return true end
  return UnitAffectingCombat and DR.Plain(UnitAffectingCombat("player")) and true or false
end
local function inside() return IsInInstance and DR.Plain((IsInInstance())) and true or false end

-- #1323: the game blocked a line in a fight: none in later fights there ("inside" instances or "all"), so it never asks
-- the player to disable the addon again.
local function learnBlock()
  local id = Stream.Store()
  if not fighting() then
    Stream.holdTo = GetTime() + K.HOLD_SEC
    return
  end
  Stream.hold = true
  if id then id.quiet = (id.quiet == "all" or not inside()) and "all" or "inside" end
end

-- #786: true while the client locks addon chat down (a boss fight) or a send of ours was just blocked.
function Stream.Locked()
  local f = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
  if type(f) == "function" then
    local ok, v = pcall(f)
    if ok and DR.Plain(v) then return true end
  end
  if Stream.enc == true or Stream.hold == true or GetTime() < (Stream.holdTo or 0) then return true end
  local id = Stream.Store()
  local quiet = id and id.quiet
  return quiet ~= nil and fighting() and (quiet == "all" or inside())
end

-- #1411: a record for the feed, as DR:Rec wrote it: "DR2 g=<id> n=<number> t=<unix s> <record>", sent before the
-- next status line. Log path only: a chat line is too short and goes through the server.
function Stream.Rec(kind, text)
  if Stream.path ~= "log" or Stream.NO_REC[kind] or type(text) ~= "string" or #text > K.REC_MAX then return false end
  local guid = DR.Plain(UnitGUID and UnitGUID("player"))
  if type(guid) ~= "string" or guid == "" then return false end
  local q = Stream.recs
  Stream.recN = Stream.recN + 1
  q[#q + 1] = format("%s g=%s n=%d t=%d %s", Stream.REC_HEAD, guid:gsub("[^%w:_%.%-/,]", "_"):sub(1, 40), Stream.recN, time(), text)
  if #q > K.REC_QUEUE then tremove(q, 1) end
  return true
end

-- The log path's turn: the waiting records, then the line, when a record waits, what the line says changed or
-- K.IDLE s passed; then the filler. Clock, rested XP, health, power, drift and facing alone are no change.
local function logTick(now)
  local line = Stream.Line()
  if not line then return false end
  local body = line:gsub(" [trhwdf]=%S+", "")
  local q = Stream.recs
  if #q == 0 and body == Stream.body and Stream.last and now - Stream.last < K.IDLE then return false end
  local ok = true
  for i = 1, #q do ok = ok and Stream.Log(q[i]) end
  if not (ok and Stream.Log(line) and Stream.Pad(#line)) then
    Stream.nextAt = now + K.HOLD_SEC -- the client refused it: again later, never every tick; the records wait
    return false
  end
  for i = #q, 1, -1 do q[i] = nil end
  Stream.seq, Stream.last, Stream.body = Stream.seq + 1, now, body
  rode()
  return true
end

-- Sends the line when one is due; true when it went out.
function Stream.Tick()
  if not Stream.On() then return false end
  local now = GetTime()
  if Stream.nextAt and now < Stream.nextAt then return false end
  Stream.nextAt = now + K.EVERY
  if Stream.path == "log" then return logTick(now) end
  if Stream.Locked() then return false end -- #786: the events stay queued for the next line
  local _, hard = Stream.Forced()
  if Stream.path ~= "whisper" then
    Stream.path = "channel"
    if not Stream.ChannelId() then
      if hard or now - (Stream.since or now) < K.JOIN_SEC then
        Stream.Join()
        return false
      end
      whisper("the private channel could not be joined")
    elseif Stream.wait and not hard then
      Stream.miss = Stream.miss + 1
      if Stream.miss >= K.MISSES then whisper("this client does not pass an addon's lines to a channel") end
    end
  end
  local line = Stream.Line()
  if not line then return false end
  local ok = Stream.Send(line, Stream.path)
  if Stream.path == "channel" then
    if ok then
      Stream.wait = line
    elseif not hard then
      whisper("the channel refused the line")
      ok = Stream.Send(line, "whisper")
    end
  end
  if ok then
    Stream.seq, Stream.last = Stream.seq + 1, now
    rode()
  end
  return ok
end

-- A line of ours came back: the channel works.
function Stream.Echo(text, kind)
  text = DR.Plain(text)
  if type(text) ~= "string" then return end
  if kind == "channel" and Stream.wait and text == Stream.wait then Stream.wait, Stream.miss = nil, 0 end
  local T = Stream.Test
  if T and T.Echo and text:sub(1, 5) == "DRT1 " then T.Echo(text, kind) end
end

-- The client blocked a chat send of ours as a protected action: no more channel lines, now or in later sessions.
-- Forever names it UNKNOWN(), so a block within K.BLOCK_SEC of a channel join or send counts whatever it is called.
function Stream.Blocked(addon, func)
  addon, func = DR.Plain(addon), DR.Plain(func)
  if addon ~= "DingRush" then return false end
  if DR.VersionCheck and DR.VersionCheck.Blocked and DR.VersionCheck.Blocked(func) then return true end -- #1159: its channel
  local soon = Stream.chanAt and GetTime() - Stream.chanAt <= K.BLOCK_SEC
  if not soon and Stream.whisperAt and GetTime() - Stream.whisperAt <= K.BLOCK_SEC then
    learnBlock() -- #786: Go live's own whisper, blocked by a chat lockdown: pause, whispers still work outside it
    return true
  end
  if not soon and not (type(func) == "string" and func:find("SendChatMessage", 1, true)) then return false end
  local id = Stream.Store()
  if id then id.works = { channel = false, whisper = true } end
  if Stream.Test then Stream.Test.blocked = true end
  if Stream.On() and Stream.path == "channel" then whisper("this client blocks an addon's channel lines") end
  return true
end

function Stream.Start()
  if not Stream.Store() then return false end
  Stream.since, Stream.miss, Stream.wait, Stream.nextAt, Stream.dead = GetTime(), 0, nil, nil, nil
  Stream.path, Stream.why, Stream.hold, Stream.holdTo, Stream.body = Stream.Forced(), nil, nil, nil, nil
  for i = #Stream.recs, 1, -1 do Stream.recs[i] = nil end
  Stream.recN = 0
  if Stream.path == "log" then
    Stream.Logging(false) -- the chat logging an earlier chat path turned on is not needed
  else
    Stream.Logging(true)
    Stream.Hide()
    if Stream.path == "channel" then Stream.Join() end
  end
  if st().streamCombat == true then Stream.Combat(true) end
  if not Stream.ticker and C_Timer and C_Timer.NewTicker then
    Stream.ticker = C_Timer.NewTicker(1, DR.Safe("stream", function() Stream.Tick() end))
  end
  return true
end

function Stream.Stop()
  local t = Stream.ticker
  if t and t.Cancel then t:Cancel() end
  Stream.ticker, Stream.path, Stream.wait, Stream.body = nil, nil, nil, nil
  for i = #Stream.events, 1, -1 do Stream.events[i] = nil end
  for i = #Stream.recs, 1, -1 do Stream.recs[i] = nil end
  local chan = Stream.Ident()
  if chan and Stream.ChannelId() and type(LeaveChannelByName) == "function" then pcall(LeaveChannelByName, chan) end
  Stream.Logging(false)
  if st().streamCombat == true then Stream.Combat(false) end
end

function Stream.Set(on)
  st().stream = on and true or nil
  if on then Stream.Start() else Stream.Stop() end
end

---------------------------------------------------------------------------------------------------- events, /dr stream
-- #1411: the feed takes each record as the writer made it (wrapped here: core/Core.lua is at its size cap).
local rec0 = DR.Rec
function DR:Rec(kind, ...)
  local s = Stream.path == "log" and self.session
  local r = s and s.recs
  local n = r and #r
  rec0(self, kind, ...)
  if n and r[n + 1] ~= nil then Stream.Rec(kind, r[n + 1]) end
end

local safe = function(fn) return DR.Safe("stream", fn) end
DR:On("CHAT_MSG_CHANNEL", safe(function(_, text) if Stream.wait or (Stream.Test and Stream.Test.busy) then Stream.Echo(text, "channel") end end))
DR:On("CHAT_MSG_WHISPER", safe(function(_, text) if Stream.Test and Stream.Test.busy then Stream.Echo(text, "whisper") end end))
DR:On("CHAT_MSG_ADDON", safe(function(_, prefix, text) if DR.Plain(prefix) == Stream.PREFIX then Stream.Echo(text, "addon") end end))
DR:On("CHAT_MSG_SYSTEM", safe(function(_, text) if Stream.NotFound(text) then Stream.NoWhisper() end end))
DR:On("QUEST_TURNED_IN", safe(function(_, q)
  q = tonumber(DR.Plain(q))
  if q then Stream.Event("T" .. q) end
end))
DR:On("QUEST_ACCEPTED", safe(function(_, a, b)
  local q = tonumber(DR.Plain(b or a))
  if q then Stream.Event("A" .. q) end
end))
DR:On("PLAYER_LEVEL_UP", safe(function(_, level)
  level = tonumber(DR.Plain(level))
  if level then Stream.Event("L" .. level) end
end))
DR:On("ENCOUNTER_START", function() Stream.enc = true end)
DR:On("ENCOUNTER_END", function() Stream.enc, Stream.hold, Stream.holdTo = nil, nil, nil end)
DR:On("PLAYER_REGEN_ENABLED", function() Stream.hold = nil end)
DR:On("PLAYER_DEAD", safe(function() Stream.Event("D") end))
DR:On("PLAYER_LOGIN", function()
  if Stream.On() and C_Timer and C_Timer.After then C_Timer.After(K.LOGIN_SEC, safe(function() if Stream.On() then Stream.Start() end end)) end
end)

local PATH_WORDS = { log = "the game's own log", channel = "the private channel", whisper = "whispers to yourself" }
function Stream.StatusText()
  if not Stream.On() then return "live: off (/dr stream on; /dr stream test checks it)" end
  local how = PATH_WORDS[Stream.path or ""] or "not started"
  local ago = Stream.last and format(", last %d s ago", floor(GetTime() - Stream.last)) or ""
  return format("live: on, a line every %d s over %s (%d sent%s)%s", K.EVERY, how, Stream.seq, ago,
    st().streamCombat == true and ", combat log on" or "")
end

DR.commands.stream = function(rest)
  local say = DR.Print
  local a, b = tostring(rest or ""):lower():match("^(%S*)%s*(%S*)")
  if a == "on" or a == "off" then
    Stream.Set(a == "on")
    say(a == "on" and "live: on, your page on the website follows you while the DingRush Uploader runs" or "live: off")
  elseif a == "test" then
    if Stream.Test then Stream.Test.Run() end
  elseif a == "combat" and (b == "on" or b == "off") then
    st().streamCombat = b == "on" or nil
    if Stream.On() then Stream.Combat(b == "on") end
    say("live: combat log positions " .. b)
  elseif a == "path" and (b == "auto" or b == "log" or b == "channel" or b == "whisper") then
    local id = Stream.Store()
    if id then id.path = b ~= "auto" and b or nil end
    if Stream.On() then
      Stream.Stop()
      Stream.Start()
    end
    say("live: path " .. b)
  else
    say(Stream.StatusText())
    if a ~= "" and a ~= "status" then say("usage: /dr stream on | off | test | combat on|off | path auto|log|channel|whisper") end
  end
end
