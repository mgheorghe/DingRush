-- DingRush: version check (#652, #1159). "V <version>" goes to the guild, party, raid and a hidden temporary channel;
-- one chat line per session when a newer version is seen. Nothing else is sent: no whisper, no character data.

local _, DR = ...

local VC = {}
DR.VersionCheck = VC

local K = {
  THROTTLE_SEC = 600,  -- s: one send per channel at most this often
  LOGIN_SEC = 20,  -- s: after login the first send waits (chat is not ready, the roster is not in)
  CHAN_SEC = 30,  -- s: after login the channel join waits for the default channels to take their numbers
  CHAN_TRIES = 3,  -- looks at the channel list, CHAN_SEC apart, while slot 1 (General) is still empty
  SLOTS = 10,  -- channels a character can be in
  KEEP_FREE = 2,  -- slots that must be free to join: one is ours, one stays for the player
  REPLY_MIN = 5,  -- s: an older version heard on the channel is answered after a random wait in this range
  REPLY_MAX = 60,
  ECHO_SEC = 10,  -- s: a channel send not heard back by then is a miss
  MISSES = 2,  -- channel sends in a row with no echo: leave the channel for the session
  BLOCK_SEC = 1,  -- s: a blocked action this soon after a channel call is that call, whatever name it gets
}
VC.K = K
VC.PREFIX = "DingRush"
VC.CHAN = "DingRushVer"
VC.sentAt = {}  -- channel -> GetTime() of the last send
VC.told = false  -- the newer-version line was printed this session
VC.ch = { miss = 0 }  -- the channel: stop (why it is off this session), wait (a send not heard back), reply, heard

local CHANNELS = { GUILD = true, PARTY = true, RAID = true, INSTANCE_CHAT = true }
local tonumber, type, pcall, select, ipairs = tonumber, type, pcall, select, ipairs

-- "0.6.10.1" -> { 0, 6, 10, 1 }; nil unless dotted numbers
local function parts(v)
  if type(v) ~= "string" or not v:match("^%d+[%.%d]*$") or v:find("%.%.") or v:sub(-1) == "." then return nil end
  local t = {}
  for n in v:gmatch("%d+") do t[#t + 1] = tonumber(n) end
  return t
end

-- 1 when a is newer than b, -1 when older, 0 when equal (a missing part is 0); nil when either is not a version
function VC.Cmp(a, b)
  local pa, pb = parts(a), parts(b)
  if not (pa and pb) then return nil end
  for i = 1, math.max(#pa, #pb) do
    local x, y = pa[i] or 0, pb[i] or 0
    if x ~= y then return x > y and 1 or -1 end
  end
  return 0
end

function VC.Parse(text)
  local v = type(text) == "string" and text:match("^V (%S+)$")
  return v and parts(v) and v or nil
end

-- True when the prefix is registered or the API is absent (a send then fails quietly)
function VC.Register()
  local C = C_ChatInfo
  if not (C and C.RegisterAddonMessagePrefix) then return false end
  return (pcall(C.RegisterAddonMessagePrefix, VC.PREFIX))
end

local function throttled(channel, t)
  local last = VC.sentAt[channel]
  return last and t - last < K.THROTTLE_SEC
end

-- One "V <version>" to a channel, at most once per THROTTLE_SEC; true when sent
function VC.Send(channel)
  if not CHANNELS[channel] then return false end
  local C, t = C_ChatInfo, GetTime()
  if not (C and C.SendAddonMessage and DR.VERSION) or throttled(channel, t) then return false end
  VC.sentAt[channel] = t
  return (pcall(C.SendAddonMessage, VC.PREFIX, "V " .. DR.VERSION, channel))
end

-- The channels this character can send to now
function VC.SendAll()
  if IsInGuild and IsInGuild() then VC.Send("GUILD") end
  if IsInRaid and IsInRaid() then VC.Send("RAID")
  elseif IsInGroup and IsInGroup() then VC.Send("PARTY") end
end

------------------------------------------------------------------------------------------- the hidden channel (#1159)
local function st()
  if type(DingRushDB) ~= "table" then return {} end
  DingRushDB.settings = DingRushDB.settings or {}
  return DingRushDB.settings
end
function VC.ChanOn() return st().verChannel ~= false end

-- "5. DingRushVer" or "DingRushVer" is ours, any case
function VC.Ours(name)
  name = DR.Plain(name)
  if type(name) ~= "string" then return false end
  return name:gsub("^%d+%.%s*", ""):lower() == VC.CHAN:lower()
end

function VC.ChanId() return DR.Stream and DR.Stream.IdOf(VC.CHAN) or nil end

-- Channel slots in use, and whether slot 1 (General) is taken
function VC.Slots()
  if type(GetChannelName) ~= "function" then return K.SLOTS, false end
  local n, first = 0, false
  for i = 1, K.SLOTS do
    local id = tonumber(DR.Plain((GetChannelName(i))))
    if id and id > 0 then
      n = n + 1
      if i == 1 then first = true end
    end
  end
  return n, first
end

-- The chat windows never show it: out of every frame, its notices and lines filtered
local filtered = false
function VC.Filter(_, _, ...) return VC.Ours((select(9, ...))) or VC.Ours((select(4, ...))) end
VC.NOTICES = { "CHAT_MSG_CHANNEL_NOTICE", "CHAT_MSG_CHANNEL_NOTICE_USER", "CHAT_MSG_CHANNEL", "CHAT_MSG_CHANNEL_JOIN",
  "CHAT_MSG_CHANNEL_LEAVE" }
function VC.Hide()
  if not filtered and type(ChatFrame_AddMessageEventFilter) == "function" then
    for _, ev in ipairs(VC.NOTICES) do ChatFrame_AddMessageEventFilter(ev, VC.Filter) end
    filtered = true
  end
  local remove = ChatFrame_RemoveChannel
  if type(remove) ~= "function" then return filtered end
  for i = 1, NUM_CHAT_WINDOWS or 10 do
    local f = _G["ChatFrame" .. i]
    if f then pcall(remove, f, VC.CHAN) end
  end
  return filtered
end

-- Joins once the default channels are in; nil: look again later, false: not this session
function VC.Join()
  local ch = VC.ch
  if not (ch.stop or VC.ChanOn()) then ch.stop = "off" end -- (off at login: the switch turned on joins, VC.SetChan)
  if ch.stop then return false end
  if VC.ChanId() then VC.Hide() return true end
  local n, first = VC.Slots()
  if n > K.SLOTS - K.KEEP_FREE then ch.stop = "full" return false end
  ch.tries = (ch.tries or 0) + 1
  if not first and ch.tries < K.CHAN_TRIES then return nil end
  VC.Hide()
  ch.at = GetTime()
  if not (DR.Stream and DR.Stream.JoinName(VC.CHAN)) then ch.stop = "no join" return false end
  return true
end

function VC.Leave(why)
  local ch = VC.ch
  ch.stop, ch.wait, ch.reply = why, nil, nil
  if VC.ChanId() and type(LeaveChannelByName) == "function" then pcall(LeaveChannelByName, VC.CHAN) end
end

-- "V <version>" to the channel under the throttle; force: the retry of a send that did not come back
function VC.SendChan(force)
  local ch, C, t = VC.ch, C_ChatInfo, GetTime()
  if ch.stop or not VC.ChanOn() or not (C and C.SendAddonMessage and DR.VERSION) then return false end
  if not force and throttled("CHANNEL", t) then return false end
  local id = VC.ChanId()
  if not id then return false end
  VC.sentAt.CHANNEL, ch.at, ch.wait = t, t, t
  if not pcall(C.SendAddonMessage, VC.PREFIX, "V " .. DR.VERSION, "CHANNEL", id) then VC.Leave("send failed") return false end
  if C_Timer and C_Timer.After then C_Timer.After(K.ECHO_SEC, DR.Safe("version check", function() VC.EchoDue(t) end)) end
  return true
end

-- No echo of the send at t: a miss; MISSES in a row leave the channel, else one retry
function VC.EchoDue(t)
  local ch = VC.ch
  if ch.stop or ch.wait ~= t then return end
  ch.wait, ch.miss = nil, ch.miss + 1
  if ch.miss >= K.MISSES then VC.Leave("no echo") else VC.SendChan(true) end
end

local function me(sender)
  sender = DR.Plain(sender)
  local name = UnitName and DR.Plain(UnitName("player"))
  return type(sender) == "string" and type(name) == "string" and (sender == name or sender:match("^([^%-]+)") == name)
end

-- A version heard on the channel: our echo, one as new as ours, or an older one answered after a random wait
function VC.OnChan(v, sender)
  local ch = VC.ch
  if ch.stop then return end
  if me(sender) then
    if v == DR.VERSION then ch.wait, ch.miss = nil, 0 end
    return
  end
  local c = VC.Cmp(v, DR.VERSION)
  if c and c >= 0 then ch.heard = true return end
  if c ~= -1 or ch.reply or not (C_Timer and C_Timer.After) then return end
  ch.reply, ch.heard = true, false
  C_Timer.After(math.random(K.REPLY_MIN, K.REPLY_MAX), DR.Safe("version check", function()
    if not ch.reply then return end
    ch.reply = nil
    if not ch.heard then VC.SendChan() end
  end))
end

-- Our join or a number change came in: hide it, then the first send (or leave, when stopped meanwhile)
function VC.OnNotice(text, ...)
  if not (VC.Ours((select(8, ...))) or VC.Ours((select(3, ...)))) then return false end
  if VC.ch.stop then VC.Leave(VC.ch.stop) return true end
  VC.Hide()
  if text == "YOU_JOINED" or text == "YOU_CHANGED" then VC.SendChan() end
  return true
end

-- An addon message arrived; the one line when it carries a newer version
function VC.OnMsg(prefix, text, channel, sender, chanName)
  if prefix ~= VC.PREFIX then return false end
  local v = VC.Parse(text)
  if channel == "CHANNEL" then
    if not v or not VC.Ours(chanName) then return false end
    VC.OnChan(v, sender)
  elseif not CHANNELS[channel] then return false end
  if VC.told or not v or VC.Cmp(v, DR.VERSION) ~= 1 then return false end
  VC.told = true
  if DR.Print then DR.Print(string.format("A newer DingRush exists (%s); you have %s", v, tostring(DR.VERSION))) end
  return true
end

-- The client blocked a channel call of ours (Forever names it UNKNOWN()): leave, stop for the session, save it quietly
function VC.Blocked(fn)
  local ch = VC.ch
  if ch.stop or not ch.at or GetTime() - ch.at > K.BLOCK_SEC then return false end
  VC.Leave("blocked")
  DR:Error("version channel", "blocked: " .. tostring(DR.Plain(fn) or "?"), true)
  return true
end

-- The setting: off leaves the channel, on joins it again (unless the client stopped it this session)
function VC.SetChan(on)
  if on then st().verChannel = nil else st().verChannel = false end
  local ch = VC.ch
  if not on then
    if not ch.stop then VC.Leave("off") end
  elseif ch.stop == "off" then
    ch.stop, ch.tries = nil, K.CHAN_TRIES
    if VC.Join() then VC.SendChan() end
  end
end

-- After login: join when the default channels are in (CHAN_SEC apart, CHAN_TRIES looks), then one send
function VC.StartChan()
  local r = VC.Join()
  if r then VC.SendChan()
  elseif r == nil and C_Timer and C_Timer.After then C_Timer.After(K.CHAN_SEC, DR.Safe("version check", VC.StartChan)) end
  return r
end

DR:On("CHAT_MSG_ADDON", DR.Safe("version check", function(_, prefix, text, channel, sender, _, _, _, chanName)
  VC.OnMsg(prefix, text, channel, sender, chanName)
end))
DR:On("CHAT_MSG_CHANNEL_NOTICE", DR.Safe("version check", function(_, text, ...) VC.OnNotice(text, ...) end))
DR:On("GROUP_ROSTER_UPDATE", DR.Safe("version check", function() VC.SendAll() end))
DR:On("PLAYER_LOGIN", function()
  VC.Register()
  if C_Timer and C_Timer.After then
    C_Timer.After(K.LOGIN_SEC, DR.Safe("version check", function() VC.SendAll() end))
    C_Timer.After(K.CHAN_SEC, DR.Safe("version check", VC.StartChan))
  end
end)
