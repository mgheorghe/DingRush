-- Freed once uploaded (#1026, docs/RECORDS.md): at login the sessions the website holds whole leave
-- DingRushLog.sessions. The uploader says which in DingRushAck (its DingRush_Ack addon); a small summary stays.
local _, DR = ...

local Ack = DR.UploadAck or {}
DR.UploadAck = Ack

local type, tonumber, tostring, match = type, tonumber, tostring, string.match
local R = DR.Recs
local maxn = table.maxn or function(t) return #t end

Ack.K = {
  VERSION = 1,      -- the DingRushAck.v this addon reads; another frees nothing
  KEEP = 2,         -- the newest sessions never freed (the plan, nav and audit read them)
  SUMMARIES = 500,  -- freed sessions' summaries kept in DingRushLog.sent.list, newest last
}
local K = Ack.K

-- The ack entry of session s, or nil: the same GUID and start, as many records and the same last record.
function Ack.Match(mine, s, guid)
  if type(mine) ~= "table" or not R.Has(s) or s.guid ~= guid then return nil end
  local start, n = tonumber(s.start), R.Count(s)
  local a = start and mine[start]
  if n == 0 or type(a) ~= "table" or a[1] ~= n or type(a[2]) ~= "string" or a[2] ~= R.Last(s) then return nil end
  return a
end

-- This character's entries of ack, or nil when ack is missing, of another version or names no such GUID.
function Ack.Mine(ack, guid)
  if type(ack) ~= "table" or ack.v ~= K.VERSION or type(ack.chars) ~= "table" or type(guid) ~= "string" then
    return nil
  end
  local mine = ack.chars[guid]
  return type(mine) == "table" and mine or nil
end

-- What a reader still needs of a freed session: its span, records and level, and its stay (sy) records.
function Ack.Summary(s)
  local sy = R.Prefix(s, "sy,")
  local t = tonumber(match(tostring(R.Last(s)), "^[^,]*,([%d%.]+)")) or 0
  return { start = s.start, stop = s.start + t, n = R.Count(s), level = s.level, sy = #sy > 0 and sy or nil }
end

-- Frees log's acknowledged sessions, never current nor the newest KEEP; returns sessions and records freed.
-- DingRushLog.sent keeps the counts, when the last ack was written (ackAt) and this character's last upload (at).
function Ack.Free(log, ack, guid, current)
  local mine = Ack.Mine(ack, guid)
  if type(log) ~= "table" or type(log.sessions) ~= "table" or not mine then return 0, 0 end
  local list = log.sessions
  local n = maxn(list)
  local keep, freed, nrec = {}, {}, 0
  for i = 1, n do
    local s = list[i]
    if s ~= nil then
      if i <= n - K.KEEP and s ~= current and Ack.Match(mine, s, guid) then
        freed[#freed + 1] = s
        nrec = nrec + R.Count(s)
      else
        keep[#keep + 1] = s
      end
    end
  end
  local sent = type(log.sent) == "table" and log.sent or {}
  log.sent = sent
  sent.ackAt, sent.at = tonumber(ack.made) or sent.ackAt, tonumber(mine.at) or sent.at
  if #freed == 0 then return 0, 0 end
  local sums = type(sent.list) == "table" and sent.list or {}
  for _, s in ipairs(freed) do sums[#sums + 1] = Ack.Summary(s) end
  if #sums > K.SUMMARIES then
    local cut = {}
    for i = #sums - K.SUMMARIES + 1, #sums do cut[#cut + 1] = sums[i] end
    sums = cut
  end
  sent.list = sums
  sent.sessions, sent.records = (sent.sessions or 0) + #freed, (sent.records or 0) + nrec
  log.sessions = keep
  log.upload = nil -- its parts hold the freed sessions too; data/text/Upload.lua builds it again from what is left
  return #freed, nrec
end

-- Records of log the ack does not name (what the "please upload" notice counts), and the sessions they are in.
function Ack.Unsent(log, ack, guid)
  local mine = Ack.Mine(ack, guid)
  local recs, sessions = 0, 0
  for _, s in ipairs(type(log) == "table" and type(log.sessions) == "table" and log.sessions or {}) do
    if R.Count(s) > 0 and not Ack.Match(mine, s, guid) then
      recs, sessions = recs + R.Count(s), sessions + 1
    end
  end
  return recs, sessions
end

-- PLAYER_LOGIN (core/Saved.lua), before the new session starts.
function Ack.Login()
  local guid = DR.Plain and DR.Plain(UnitGUID and UnitGUID("player")) or nil
  local s, n = Ack.Free(DingRushLog, _G.DingRushAck, guid, DR.session)
  if s > 0 then
    DR.Print(string.format("%d uploaded session%s (%d records) freed from the saved file: the website keeps them", s,
      s == 1 and "" or "s", n))
  end
  return s, n
end
