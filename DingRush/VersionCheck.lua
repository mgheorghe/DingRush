-- DingRush: version check (#652). "V <version>" goes to the guild, party and raid on login and when a group forms;
-- one chat line per session when a newer version is seen. Nothing else is sent: no whisper, no public channel.

local _, DR = ...

local VC = {}
DR.VersionCheck = VC

local K = {
  THROTTLE_SEC = 600,  -- s: one send per channel at most this often
  LOGIN_SEC = 20,  -- s: after login the first send waits (chat is not ready, the roster is not in)
}
VC.K = K
VC.PREFIX = "DingRush"
VC.sentAt = {}  -- channel -> GetTime() of the last send
VC.told = false  -- the newer-version line was printed this session

local CHANNELS = { GUILD = true, PARTY = true, RAID = true, INSTANCE_CHAT = true }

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

-- One "V <version>" to a channel, at most once per THROTTLE_SEC; true when sent
function VC.Send(channel)
  if not CHANNELS[channel] then return false end
  local C, t = C_ChatInfo, GetTime()
  if not (C and C.SendAddonMessage and DR.VERSION) then return false end
  local last = VC.sentAt[channel]
  if last and t - last < K.THROTTLE_SEC then return false end
  VC.sentAt[channel] = t
  return (pcall(C.SendAddonMessage, VC.PREFIX, "V " .. DR.VERSION, channel))
end

-- The channels this character can send to now
function VC.SendAll()
  if IsInGuild and IsInGuild() then VC.Send("GUILD") end
  if IsInRaid and IsInRaid() then VC.Send("RAID")
  elseif IsInGroup and IsInGroup() then VC.Send("PARTY") end
end

-- An addon message arrived; the one line when it carries a newer version
function VC.OnMsg(prefix, text, channel)
  if prefix ~= VC.PREFIX or not CHANNELS[channel] or VC.told then return false end
  local v = VC.Parse(text)
  if not v or VC.Cmp(v, DR.VERSION) ~= 1 then return false end
  VC.told = true
  if DR.Print then DR.Print(string.format("A newer DingRush exists (%s); you have %s", v, tostring(DR.VERSION))) end
  return true
end

DR:On("CHAT_MSG_ADDON", DR.Safe("version check", function(_, prefix, text, channel) VC.OnMsg(prefix, text, channel) end))
DR:On("GROUP_ROSTER_UPDATE", DR.Safe("version check", function() VC.SendAll() end))
DR:On("PLAYER_LOGIN", function()
  VC.Register()
  if C_Timer and C_Timer.After then C_Timer.After(K.LOGIN_SEC, DR.Safe("version check", function() VC.SendAll() end)) end
end)
