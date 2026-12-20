-- The "please upload" notice (#1026, docs/RECORDS.md): when recorded play is not reaching the website, one chat
-- line a while after login, and a line in /dr status and on the Data page. Other reasons call UploadNote.Tell.
local _, DR = ...

local N = DR.UploadNote or {}
DR.UploadNote = N

local type, tonumber, tostring, format, floor, pairs = type, tonumber, tostring, string.format, math.floor, pairs

N.K = {
  RATE = 650,         -- records an hour of play at most (the largest real save): records / RATE never overstates
  FIRST_HOURS = 2,    -- unsent play (RATE records an hour) before any notice
  STALE_DAYS = 3,     -- an upload this old, with FIRST_HOURS unsent, is a stopped upload
  REPEAT = 72000,     -- s between two chat lines of one reason for a character (a second login that day: none)
  DELAY = 45,         -- s after login before the chat line
  AFTER_FIGHT = 3,    -- s after a fight before a held line
}
local K = N.K

N.said, N.pending = {}, {} -- this login: the reasons told, and those held for the delay or a fight

local function now() return type(time) == "function" and time() or 0 end
local function inCombat()
  return (InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and UnitAffectingCombat("player")) or false
end
local function grouped(n)
  local s, k = tostring(floor(tonumber(n) or 0)), 0
  repeat s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2") until k == 0
  return s
end
local function plural(n, word) return format("%d %s%s", n, word, n == 1 and "" or "s") end
local function day(t) return date and date("%m-%d", t) or "?" end

-- What the notice knows: why (nil, "none" no ack ever, "stale"), recs and sessions unsent, last (this character's
-- last upload) and made (the last ack written), from the ack, DingRushLog.sent and UploadAck.Unsent only.
function N.State(log, ack, guid, t)
  t = t or now()
  local Ack = DR.UploadAck
  local sent = type(log) == "table" and type(log.sent) == "table" and log.sent or {}
  local okAck = type(ack) == "table" and type(ack.chars) == "table"
  local mine = Ack and Ack.Mine(ack, guid)
  local recs, sessions = 0, 0
  if Ack then recs, sessions = Ack.Unsent(log, ack, guid) end
  local st = { recs = recs, sessions = sessions, t = t,
    last = mine and tonumber(mine.at) or tonumber(sent.at), made = okAck and tonumber(ack.made) or tonumber(sent.ackAt) }
  if recs < K.FIRST_HOURS * K.RATE then return st end
  if not (okAck or st.made) then
    st.why = "none"
  elseif not st.last or t - st.last >= K.STALE_DAYS * 86400 then
    st.why = "stale"
  end
  return st
end

-- The chat lines, by reason (st from State, or a caller's own table). DR.Print puts "DingRush" in front.
-- "at least 3 hours", and the verb for it (records / RATE never overstates the play)
local function hours(st)
  local h = math.max(1, floor((st.recs or 0) / K.RATE))
  return "at least " .. plural(h, "hour"), h == 1 and "is" or "are", h == 1 and "waits" or "wait"
end
N.TEXT = {
  none = function(st)
    local h, is = hours(st)
    return "A" .. h:sub(2) .. " of this character's play " .. is .. " not uploaded. Run the DingRush Uploader, or "
      .. "update it: an older one does not confirm uploads, so DingRush keeps all play in the saved file."
  end,
  stale = function(st)
    local h, _, wait = hours(st)
    if not st.last then
      return "The DingRush Uploader has not uploaded this character yet: " .. h .. " of play " .. wait .. ". Start it "
        .. "to send it."
    end
    return format("No upload of this character since %s (%s): %s of play %s. Start the DingRush Uploader to send "
      .. "it.", day(st.last), plural(floor((st.t - st.last) / 86400), "day"), h, wait)
  end,
}

-- The upload state in one line (/dr status, the Data page), or nil with nothing recorded and no upload.
function N.Line(st)
  local wait = format("%s (%s records)", plural(st.sessions, "session"), grouped(st.recs))
  local last = st.last and (date and date("%m-%d %H:%M", st.last) or "?")
  if st.why == "none" then return "Upload: " .. wait .. " not uploaded. Run the DingRush Uploader." end
  if st.why == "stale" then
    return "Upload: " .. (last and ("last " .. last) or "none of this character yet") .. "; " .. wait
      .. " wait. Start the DingRush Uploader."
  end
  if last then
    return "Upload: last " .. last .. (st.recs > 0 and ("; " .. wait .. " wait for the next one") or "; all sent")
  end
  return st.recs > 0 and ("Upload: " .. wait .. " not uploaded yet") or nil
end

-- This character's state now.
function N.Now()
  local guid = DR.Plain and DR.Plain(UnitGUID and UnitGUID("player")) or nil
  return N.State(DingRushLog, _G.DingRushAck, guid)
end

-- The switch (/dr uploadnote, settings page): DingRushDB.settings.uploadNote, nil = on. Off silences none and stale.
local SILENCED = { none = true, stale = true } -- "dropped" says play was lost: never silenced
function N.On()
  local db = type(DingRushDB) == "table" and DingRushDB.settings
  return not (type(db) == "table" and db.uploadNote == false)
end
local HINT = " Turn this off: /dr uploadnote off."

local function told()
  local log = DingRushLog
  if type(log) ~= "table" then return {} end
  if type(log.uploadTold) ~= "table" then log.uploadTold = {} end
  return log.uploadTold
end

-- Says N.TEXT[why](st) once a login, never in a fight or before DELAY, and not again within REPEAT for this
-- character; held otherwise until it may. Returns true when it said it.
function N.Tell(why, st)
  local text = N.TEXT[why]
  if not text or N.said[why] or (SILENCED[why] and not N.On()) then N.pending[why] = nil return false end
  if not N.ready or inCombat() then N.pending[why] = st or {} return false end
  N.pending[why] = nil
  local seen, t = told(), now()
  N.said[why] = true
  if tonumber(seen[why]) and t - seen[why] < K.REPEAT then return false end
  local first = SILENCED[why] and not (seen.none or seen.stale) -- the first notice for this character tells how to stop it
  seen[why] = t
  DR.Print(text(st or {}) .. (first and HINT or ""))
  return true
end

-- The login's check, and what was held.
function N.Flush()
  N.ready = true
  N.pending.none, N.pending.stale = nil, nil -- the state is read again now
  local st = N.Now()
  if st.why then N.Tell(st.why, st) end
  for why, held in pairs(N.pending) do
    if why ~= st.why then N.Tell(why, held) end
  end
end

function N.OnLogin()
  if C_Timer and C_Timer.After then C_Timer.After(K.DELAY, DR.Safe("upload note", N.Flush)) end
end

function N.OnFightEnd()
  if N.ready and next(N.pending) and C_Timer and C_Timer.After then
    C_Timer.After(K.AFTER_FIGHT, DR.Safe("upload note", N.Flush))
  end
end

-- /dr uploadnote [on | off]
if DR.commands then
  DR.commands.uploadnote = function(rest)
    local what = tostring(rest or ""):lower():match("^%s*(%S*)") or ""
    if (what == "on" or what == "off") and type(DingRushDB) == "table" then
      DingRushDB.settings = DingRushDB.settings or {}
      if what == "off" then DingRushDB.settings.uploadNote = false else DingRushDB.settings.uploadNote = nil end
    end
    DR.Print("upload notice " .. (N.On() and "on" or "off"))
    if what ~= "on" and what ~= "off" then DR.Print("/dr uploadnote on | off: the chat line when play is not uploaded") end
  end
end

if DR.On then
  DR:On("PLAYER_LOGIN", N.OnLogin)
  DR:On("PLAYER_REGEN_ENABLED", N.OnFightEnd)
end
