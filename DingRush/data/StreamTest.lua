-- Stream, the spike as a command (#504): /dr stream test posts timed marker lines over the path Go live is on (#1485):
-- the game's own log, else every chat path; the uploader's card shows which arrived, and how late (docs/LIVE.md).
local _, DR = ...
local Stream = DR.Stream

local T = { K = {
  ROUNDS = 5,   -- marker lines per path
  GAP = 2,      -- s between rounds
  SYNC = 0.02,  -- s between looks at time() while its tick is caught
  WAIT = 3,     -- s after the last round before the summary
} }
Stream.Test = T
local K = T.K

-- ch: the channel inside the typed command (a hardware event); ct: the channel from a timer; wh: a whisper to
-- yourself; pr: print(); am: the chat frame's AddMessage; ad: an addon message whispered to yourself.
T.PATHS = { "ch", "ct", "wh", "pr", "am", "ad" }
T.WORDS = { ch = "channel, typed", ct = "channel, timer", wh = "whisper to yourself", pr = "print", am = "AddMessage",
  ad = "addon message", lg = "the game's own log" }
local TIMED = { "ct", "wh", "pr", "am", "ad" }

local format, tconcat, floor, pcall, type, ipairs = string.format, table.concat, math.floor, pcall, type, ipairs

-- Catches time()'s tick against GetTime() (Stream.clock), then calls done.
function Stream.Sync(done)
  local t0 = time()
  local function look()
    local t = time()
    if t ~= t0 then
      Stream.clock = t * 1000 - GetTime() * 1000
      if done then done() end
    else
      C_Timer.After(K.SYNC, look)
    end
  end
  C_Timer.After(K.SYNC, look)
end

local function addonSend(line)
  local C = C_ChatInfo
  local me = Stream.Me()
  if not (C and C.SendAddonMessage) or not me then return false end
  if C.RegisterAddonMessagePrefix then pcall(C.RegisterAddonMessagePrefix, Stream.PREFIX) end
  return (pcall(C.SendAddonMessage, Stream.PREFIX, line, "WHISPER", me))
end

-- T.Marker(run, path, i, n): "DRT1 r=<run> p=<path> i=<n> n=<of> u=<unix ms> [a=1] ps=<paths>"; a=1: whole seconds.
function T.Marker(run, path, i, n)
  local ms, exact = Stream.NowMs()
  return format("%s r=%s p=%s i=%d n=%d u=%.0f%s ps=%s", Stream.TEST_HEAD, run, path, i, n, ms, exact and "" or " a=1",
    path == "lg" and "lg" or tconcat(T.PATHS, ","))
end

function T.Post(path, i, n)
  local r = T.run
  if not r then return false end
  local line = T.Marker(r.id, path, i, n)
  local ok = false
  if path == "lg" then ok = Stream.Log(line) and Stream.Pad(#line) and true or false -- the filler gets it written
  elseif path == "ch" or path == "ct" then ok = not T.blocked and Stream.Send(line, "channel")
  elseif path == "wh" then ok = Stream.Send(line, "whisper")
  elseif path == "pr" then ok = (pcall(print, line))
  elseif path == "am" then ok = DEFAULT_CHAT_FRAME ~= nil and (pcall(DEFAULT_CHAT_FRAME.AddMessage, DEFAULT_CHAT_FRAME, line))
  elseif path == "ad" then ok = addonSend(line) end
  if ok then r.sent[path] = (r.sent[path] or 0) + 1 end
  return ok
end

-- A marker of this run came back from the server (channel, whisper, addon message).
function T.Echo(text)
  local r = T.run
  if not r then return end
  local run, path = text:match("^[DL][RP]T1 r=(%a+) p=(%a+) ")
  if not run then run, path = text:match("^DRT1 r=(%a+) p=(%a+) ") end
  if run == r.id and path then r.seen[path] = (r.seen[path] or 0) + 1 end
end

function T.Done()
  local r = T.run
  if not r then return end
  T.busy = false
  local say = DR.Print
  if r.log then
    say(format("live test %s, %s: %d of %d lines written", r.id, T.WORDS.lg, r.sent.lg or 0, K.ROUNDS))
    say("live test: the uploader's test card shows which arrived in Logs\\General.log, and how late")
    return
  end
  for _, p in ipairs(T.PATHS) do
    local n = p == "ch" and 1 or K.ROUNDS
    local echo = (p == "pr" or p == "am") and "local, no echo" or format("%d came back", r.seen[p] or 0)
    say(format("live test %s, %s: %d of %d sent, %s", r.id, T.WORDS[p], r.sent[p] or 0, n, echo))
  end
  local id = Stream.Store()
  local chan, wh = (r.seen.ct or 0) > 0, (r.seen.wh or 0) > 0
  if r.noWhisper then
    wh = false
    say("live test: the whisper path failed: this client can't whisper to you (\"no player named\")")
  end
  if id then id.works = { channel = chan, whisper = wh } end
  if not chan and wh then say("live test: a timer's channel lines do not come back here, so Live will whisper")
  elseif not chan and not wh then say("live test: no line came back; run it again out of combat, after a minute in the world") end
  if (r.sent.ch or 0) == 0 then say("live test: the channel was not joined yet when you typed; run /dr stream test once more") end
  say("live test: the uploader's Live test shows which lines reached the chat log, and how late")
  if not Stream.On() then say("live test: chat logging stays on until /dr stream off or you leave the game") end
end

-- /dr stream test: on the log path K.ROUNDS marker lines into the game's own log; else one typed channel line at once,
-- then K.ROUNDS rounds of every other path from timers.
function T.Run()
  local say = DR.Print
  if T.busy then
    say("live test: already running")
    return false
  end
  if not (Stream.Store() and C_Timer and C_Timer.After) then return false end
  local log = Stream.Forced() == "log" -- #1485: test the path Go live is on
  T.busy, T.blocked, T.run = true, false, { id = Stream._.word(4), sent = {}, seen = {}, log = log }
  local paths = TIMED
  if log then
    paths = { "lg" }
    say(format("live test %s: %d lines into the game's own log over %d s; click Watch for a test in the uploader",
      T.run.id, K.ROUNDS, floor(K.ROUNDS * K.GAP)))
  else
    Stream.Logging(true)
    Stream.Hide()
    if not Stream.ChannelId() then Stream.Join() end
    T.Post("ch", 1, 1)
    say(format("live test %s: %d lines per path over %d s; open Live test in the uploader", T.run.id, K.ROUNDS,
      floor(K.ROUNDS * K.GAP)))
  end
  Stream.Sync(DR.Safe("stream test", function()
    for i = 1, K.ROUNDS do
      C_Timer.After((i - 1) * K.GAP, DR.Safe("stream test", function()
        for _, p in ipairs(paths) do T.Post(p, i, K.ROUNDS) end
      end))
    end
    C_Timer.After((K.ROUNDS - 1) * K.GAP + K.WAIT, DR.Safe("stream test", T.Done))
  end))
  return true
end
