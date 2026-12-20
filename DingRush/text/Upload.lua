-- Upload (#456, #477, docs/WEBSITE.md "The upload in the saved file"): keeps DingRushLog.upload, every record of the
-- log as payload JSON parts, fresh at every logout: each record is scrubbed once (a slice a frame while playing), the
-- parts are joined from those lines, and PLAYER_LOGOUT scrubs the small tail and joins them, so no /reload is needed.
local _, DR = ...

local Text, Json = DR.Text, DR.Json
local Up = DR.Upload or {}
DR.Upload = Up

local type, ipairs, pairs, pcall, tostring, tonumber, error = type, ipairs, pairs, pcall, tostring, tonumber, error
local concat, min, format, find, sub = table.concat, math.min, string.format, string.find, string.sub

Up.VERSION = 1  -- DingRushLog.upload.v
Up.K = {
  ON = true,              -- keep the upload in the saved file
  PART_RECORDS = 10000,   -- records a part: about 500 KB of JSON, 155,000 DRD1 characters (server: 20,000)
  PART_SESSIONS = 50,     -- sessions a part (server: 100)
  SLICE = 1000,           -- records scrubbed a frame: about 8 ms of Lua 5.1 on this PC
  CHECK = 30,             -- seconds between scrubbing the new records, out of combat (the first: a third of it)
  EVERY = 300,            -- seconds between rewrites of the field while the log grows (what a disconnect writes)
  WAIT = 2,               -- seconds between looks while a fight pauses the scrub
  LOGOUT_MAX = 10000,     -- records the logout scrubs at most (about 0.1 s here); past it the field stays as it was
  MAX = 60000,            -- records the field holds: the newest whole sessions until past it (#1026; the rest waits
                          -- for the ack to free these, so a big backlog never builds a big field at once)
}
local K = Up.K

local function inCombat()
  return (InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and UnitAffectingCombat("player")) or false
end

local function sessionsOf(log)
  return type(log) == "table" and type(log.sessions) == "table" and log.sessions or {}
end

local R = DR.Recs

local function startOf(s)
  return R.Has(s) and tonumber(s.start) or nil
end

-- The part of log the field takes (#1026): the newest sessions while under K.MAX records (the one crossing it whole),
-- with log.done and `outside`, the records left out.
function Up.View(log)
  local list, n, first = sessionsOf(log), 0, nil
  for i = #list, 1, -1 do
    if n >= K.MAX then break end
    first, n = i, n + R.Count(list[i])
  end
  local view, outside = { done = type(log) == "table" and log.done or nil }, 0
  view.sessions = {}
  for i = 1, #list do
    if first and i >= first then view.sessions[#view.sessions + 1] = list[i] else outside = outside + R.Count(list[i]) end
  end
  view.outside = outside
  return view
end

-- The log's shape: its records and its newest session.
local function sig(log)
  local n, list = 0, sessionsOf(log)
  for _, s in ipairs(list) do
    if startOf(s) then n = n + R.Count(s) end
  end
  local last = list[#list]
  return n .. ":" .. #list .. ":" .. tostring(type(last) == "table" and last.start)
end
Up.Sig = sig

-- The scrubbed records for names: {key, names, by = {[start] = {s, lines, raw}}}; lines[i] is record i of session s
-- scrubbed and escaped for JSON, raw[i] the record it was made from. A change of names starts it over.
function Up.Cache(names)
  local key = concat(names, "\1")
  local c = Up.cache
  if not c or c.key ~= key then
    c = { key = key, names = names, by = {} }
    Up.cache = c
  end
  return c
end

-- The cache follows the log: sessions gone (freed, the budget) are dropped, and the newest session's lines from its first
-- record changed in place (a hearth cast completes its record 1 s on) are made again.
local function sync(c, log)
  local list, keep = sessionsOf(log), {}
  for i, s in ipairs(list) do
    local start = startOf(s)
    if start then
      local e = c.by[start]
      if not e or e.s ~= s then e = { s = s, lines = {}, raw = {} } end
      keep[start] = e
      if i == #list and type(s.recs) == "table" then -- a packed session never changes
        local lines, raw, recs = e.lines, e.raw, s.recs
        for r = 1, #lines do
          if raw[r] ~= recs[r] then
            for j = #lines, r, -1 do lines[j], raw[j] = nil, nil end
            break
          end
        end
      end
    end
  end
  c.by = keep
end
Up.Sync = sync

-- Records the cache lacks.
function Up.Behind(c, log)
  local n = 0
  for _, s in ipairs(sessionsOf(log)) do
    local start = startOf(s)
    local e = start and c.by[start]
    if start then n = n + R.Count(s) - (e and e.s == s and #e.lines or 0) end
  end
  return n
end

-- Lines from a on of e, from their scrubbed text (one line a record).
local function add(e, text, a)
  local lines, raw, recs, i, pos = e.lines, e.raw, type(e.s.recs) == "table" and e.s.recs or {}, a, 1
  while true do
    local j = find(text, "\n", pos, true)
    local line = sub(text, pos, j and j - 1 or -1)
    if find(line, '[%c"\\\128-\255]') then line = Json.Escape(line) end
    lines[i], raw[i] = line, recs[i]
    if not j then return end
    i, pos = i + 1, j + 1
  end
end

-- Scrub up to budget records the cache lacks, oldest session first (after sync); returns how many.
function Up.Feed(c, log, budget)
  local done = 0
  for _, s in ipairs(sessionsOf(log)) do
    local e = c.by[startOf(s) or false]
    if e then
      local a, n = #e.lines + 1, R.Count(s)
      while a <= n and done < budget do
        local b = min(n, a + budget - done - 1)
        add(e, Text.ScrubRecs(s, a, b, c.names), a)
        done, a = done + b - a + 1, b + 1
      end
      if done >= budget then break end
    end
  end
  return done
end

-- The field of log for info, joined from the cache (every record in it), each part as Text.DataPayload makes it:
-- the newest sessions first, a session going on in the next part.
function Up.Assemble(c, log, info)
  local base = {}
  for k, v in pairs(info) do base[k] = v end
  base.settings = nil      -- encoded once, not per part
  local settings = info.settings and Json.Raw(Json.Encode(Text._hideInValue(info.settings, c.names, 0)))
  local done = type(log.done) == "table" and Json.Raw(Json.Encode(log.done)) or nil
  local parts, records, marks, opts = {}, 0, {}, { scope = "all", names = c.names }
  while true do
    local chosen, newMarks, waiting = Text.Pending(log, marks, K.PART_RECORDS, K.PART_SESSIONS)
    if #chosen == 0 then break end
    local sessions, nrec = {}, 0
    for i = #chosen, 1, -1 do
      local p = chosen[i]
      local n = p.to - p.from + 1
      sessions[#sessions + 1] = { start = p.start, from = p.from, n = n, meta = Text.SessionMeta(p.s),
        recs = Json.Raw('"' .. concat(c.by[p.start].lines, "\\n", p.from, p.to) .. '"') }
      nrec, newMarks[p.start] = nrec + n, p.to
    end
    local pay = Text.PayloadOf(log, base, opts, sessions, waiting - nrec + (log.outside or 0))
    pay.settings, pay.done = settings, done
    parts[#parts + 1] = Json.Encode(pay)
    records, marks = records + nrec, newMarks
  end
  return { v = Up.VERSION, made = info.made, parts = parts, records = records }
end

-- The whole field of log at once, from an empty cache (the fixture, tests).
function Up.Build(log, info, names)
  Up.cache = nil
  local c = Up.Cache(names or Text.OwnNames())
  local view = Up.View(log)
  sync(c, view)
  Up.Feed(c, view, math.huge)
  return Up.Assemble(c, view, info or Text.GameInfo())
end

-- DingRushLog.upload written from the cache, now.
local function write(c)
  DingRushLog.upload = Up.Assemble(c, Up.View(DingRushLog), Text.GameInfo())
  Up.built, Up.builtSig = time(), sig(DingRushLog)
  return DingRushLog.upload
end

local function finish(job, err)
  Up.job = nil
  local field
  if not err and job.write and type(DingRushLog) == "table" and job.log == DingRushLog then field = write(job.c) end
  if job.onDone then
    local ok, e = pcall(job.onDone, field, err)
    if not ok then DR:Error("upload done", e) end
  end
end

-- A slice of job scrubbed; true once none is left.
local function scrubSlice(job)
  if job.log ~= DingRushLog then error("the log changed") end
  local view = Up.View(job.log)
  sync(job.c, view)
  return Up.Feed(job.c, view, K.SLICE) < K.SLICE
end

-- One frame of a job: a slice scrubbed; once none is left, the field written when the job asks for it.
local function step()
  local job = Up.job
  if not job then return end
  if inCombat() then C_Timer.After(K.WAIT, step) return end  -- paused, not dropped
  local ok, res = pcall(scrubSlice, job)
  if not ok then
    DR:Error("upload scrub", res)
    finish(job, "error")
  elseif res then
    finish(job)
  else
    C_Timer.After(0, step)
  end
end

-- Scrub what the cache lacks in the next frames, then write the field when opts.write; false and why when it cannot
-- ("off", "busy", "log"). opts.onDone(field, err).
function Up.Start(opts)
  opts = opts or {}
  if not K.ON then return false, "off" end
  if Up.job then return false, "busy" end
  if type(DingRushLog) ~= "table" then return false, "log" end
  Up.job = { log = DingRushLog, c = Up.Cache(Text.OwnNames()), write = opts.write, onDone = opts.onDone }
  C_Timer.After(0, step)
  return true
end

-- The ticker: scrub the new records out of combat; rewrite the field when the log changed and EVERY passed (force:
-- at once).
local function tick(force)
  if not K.ON then
    if type(DingRushLog) == "table" then DingRushLog.upload = nil end
    return
  end
  if Up.job or type(DingRushLog) ~= "table" or inCombat() then return end
  local last = Up.built or (type(DingRushLog.upload) == "table" and tonumber(DingRushLog.upload.made)) or 0
  local due = sig(DingRushLog) ~= Up.builtSig and (force or time() - last >= K.EVERY)
  local c, view = Up.Cache(Text.OwnNames()), Up.View(DingRushLog)
  sync(c, view)
  if due or Up.Behind(c, view) > 0 then Up.Start({ write = due }) end
end
Up.Tick = tick

-- PLAYER_LOGOUT (a logout, a character switch, a /reload, quitting the game): the tail scrubbed and the field written
-- now, so the file the game writes next holds every record. Over LOGOUT_MAX left, the field stays as it was.
function Up.Logout()
  if not K.ON or type(DingRushLog) ~= "table" then return end
  Up.job = nil
  local c, view = Up.Cache(Text.OwnNames()), Up.View(DingRushLog)
  sync(c, view)
  if Up.Behind(c, view) > K.LOGOUT_MAX then return end
  Up.Feed(c, view, K.LOGOUT_MAX)
  write(c)
end

local function said(field, err)
  if not field then DR.Print("upload: not ready (" .. tostring(err) .. ")") return end
  DR.Print(format("upload: %d records in %d part%s, saved to the file when you log out or switch character; then "
    .. "Load from file on the website (/dr upload save: save now, with a reload)", field.records, #field.parts,
    #field.parts == 1 and "" or "s"))
end

-- /dr upload: what the file will hold and when it is saved; /dr upload save: save it now (the typed command is the
-- key press ReloadUI needs).
function Up.Command(rest)
  if not K.ON then DR.Print("upload: off (/dr k set Upload.ON true)") return end
  if (type(rest) == "string" and rest:match("^%s*(%S*)") or ""):lower() == "save" then
    if inCombat() then DR.Print("upload: not in combat (saving reloads the interface)") return end
    DR.Print("upload: saving the file now (reloading)")
    ReloadUI()
    return
  end
  if Up.job then
    Up.job.write, Up.job.onDone = true, Up.job.onDone or said
    return
  end
  if not Up.Start({ write = true, onDone = said }) then DR.Print("upload: no log yet") end
end

C_Timer.NewTicker(K.CHECK, DR.Safe("upload tick", function() tick(false) end))
-- The logout countdown scrubs ahead. PLAYER_LOGOUT is joined at login, after every file's own logout handler, so the
-- records they write at logout are in.
DR:On("PLAYER_CAMPING", DR.Safe("upload camping", function() tick(true) end))
DR:On("PLAYER_QUITING", DR.Safe("upload quitting", function() tick(true) end))
DR:On("PLAYER_LOGIN", function()
  if Up.onLogout then return end
  Up.onLogout = DR.Safe("upload logout", function() Up.Logout() end)
  DR:On("PLAYER_LOGOUT", Up.onLogout)
  C_Timer.After(K.CHECK / 3, DR.Safe("upload first", function() tick(false) end))
end)
if type(DR.commands) == "table" then DR.commands.upload = Up.Command end
if type(DR.COMMAND_HELP) == "table" then
  DR.COMMAND_HELP.upload = "- what the saved file holds for the website's Load from file (saved when you log out); "
    .. "save: save it now (a reload)"
end
