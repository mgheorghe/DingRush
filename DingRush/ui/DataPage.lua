-- DataPage, part 1/2 (#342, W13): the Data page's logic: what an export of play data takes, the export job (one step
-- a frame, out of combat), the settings text from the website (preview, apply, undo) and /dr data, /dr export data,
-- /dr import. The frames are in DataPageView.lua; the text formats in text/ (docs/WEBSITE.md).
local _, DR = ...

local DP = DR.DataPage or {}
DR.DataPage = DP

local type, tostring, tonumber, ipairs, pairs, pcall = type, tostring, tonumber, ipairs, pairs, pcall
local format, gsub, match = string.format, string.gsub, string.match
local concat, min, floor = table.concat, math.min, math.floor

DP.LIST_MAX = 3     -- a list value shows this many items, then "+N more"
DP.CHAT_CUT = 240   -- a /dr import text this long may have been cut by the chat box (255 characters a line)

local function say(msg) DR.Print(msg) end
local function inCombat()
  return (InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and UnitAffectingCombat("player")) or false
end
DP.InCombat = inCombat

local function grouped(n)
  local s = tostring(floor(tonumber(n) or 0))
  local out
  repeat
    s, out = gsub(s, "^(%d+)(%d%d%d)", "%1,%2")
  until out == 0
  return s
end
DP.Grouped = grouped

-- #643: the age of the data every page may show: {atlasBuild, dataBuild, community = {date, chars} or nil}.
function DR.DataInfo()
  local meta
  for _, f in ipairs({ "Alliance", "Horde" }) do
    local a = DR.Plan and DR.Plan.atlas and DR.Plan.atlas[f]
    local c = a and type(a.meta) == "table" and a.meta.community
    if type(c) == "table" and c.date then meta = c break end
  end
  local C = _G.C_AddOns
  local get = type(C) == "table" and C.GetAddOnMetadata or _G.GetAddOnMetadata
  local ok, dv = pcall(type(get) == "function" and get or error, "DingRush_Data", "Version")
  return { atlasBuild = DR.ATLAS_BUILD, dataBuild = ok and dv or nil,
    community = meta and { date = tostring(meta.date), chars = tonumber(meta.chars) or 0 } or nil }
end

-- "Community data 2026-12-15, 1,240 characters", or "Community data: none yet" without the field.
function DP.CommunityLine()
  local c = DR.DataInfo().community
  if not c then return "Community data: none yet" end
  return format("Community data %s, %s character%s", c.date, grouped(c.chars), c.chars == 1 and "" or "s")
end

local function when(t)
  t = tonumber(t)
  return t and date and date("%m-%d %H:%M", t) or "?"
end

-- What the next export takes. A record's time (its second field: seconds since the session's start).
local function recT(rec)
  return tonumber(match(tostring(rec or ""), "^[^,]*,([%d%.%-]+)")) or 0
end

-- The next export ({all}: from the first record): sessions, records, hours of play, since (epoch s of its first
-- record), left (records for a later export) and last (DingRushLog.textLast). Reads the log only: no copy.
function DP.Preview(all)
  local log = DingRushLog
  local Text = DR.Text
  local out = { sessions = 0, records = 0, hours = 0, left = 0 }
  if type(log) ~= "table" or not (Text and Text.Pending) then return out end
  out.last = type(log.textLast) == "table" and log.textLast or nil
  local chosen, _, waiting = Text.Pending(log, not all and log.textMarks or nil)
  local secs = 0
  for _, p in ipairs(chosen) do
    local At = DR.Recs.At
    local t0 = p.from > 1 and recT(At(p.s, p.from - 1)) or 0
    secs = secs + math.max(0, recT(At(p.s, p.to)) - t0)
    out.records = out.records + p.to - p.from + 1
    local first = p.start + recT(At(p.s, p.from))
    if not out.since or first < out.since then out.since = first end
  end
  out.sessions, out.hours, out.left = #chosen, secs / 3600, waiting - out.records
  return out
end

-- The preview in words, one string per line.
function DP.PreviewLines(all)
  local pv = DP.Preview(all)
  local lines = {}
  if pv.records == 0 then
    lines[1] = pv.last and ("Nothing new since your last export (" .. when(pv.last.t) .. ").")
      or "No play recorded yet."
  else
    lines[1] = format("Ready: %d session%s, %.1f hours of play since %s (%s records).", pv.sessions,
      pv.sessions == 1 and "" or "s", pv.hours, when(pv.since), grouped(pv.records))
    if pv.left > 0 then
      lines[2] = format("Too much for one text: this one takes the newest %s records; export again for the other %s.",
        grouped(pv.records), grouped(pv.left))
    end
  end
  if pv.last and pv.records > 0 then
    lines[#lines + 1] = format("Last export: %s, %s records.", when(pv.last.t), grouped(pv.last.records))
  end
  if pv.last and type(pv.last.prev) == "table" then
    lines[#lines + 1] = "Lost the last text before you pasted it (a /reload)? \"Make the last text again\" builds it anew."
  end
  return lines, pv
end

-- #1026: the upload notice's line while recorded play is not reaching the website (DR.UploadNote), else nil.
function DP.UploadLine()
  local N = DR.UploadNote
  local st = N and N.Now()
  return st and st.why and N.Line(st) or nil
end

-- The export job: payload, columns (a slice a frame), deflate (#828: the client's in C where it has one, else
-- LibDeflate in one frame, about 0.2 s capped), print encoding a chunk a frame; one step a frame, stopped by combat.
DP.MESSAGES = {
  combat = "Not in combat: export after the fight.",
  busy = "An export is being built.",
  nothing = "Nothing new to export.",
  lib = "LibDeflate is not loaded: no export.",
  error = "The export failed (the error is saved in the log).",
  noagain = "No export to make again.",
}

-- The last export when it can be made again (its marks from before are kept).
function DP.CanAgain()
  local t = type(DingRushLog) == "table" and DingRushLog.textLast
  return type(t) == "table" and type(t.prev) == "table" and t or nil
end

local function copyMarks(m)
  local out = {}
  for k, v in pairs(type(m) == "table" and m or {}) do out[k] = v end
  return out
end

-- The marks after an export: never back (an "all" export of the newest records leaves the older sessions marked).
local function forward(old, new)
  local out = copyMarks(old)
  for k, v in pairs(new) do
    if (tonumber(out[k]) or 0) < v then out[k] = v end
  end
  return out
end

-- Made: the marks move once the text is shown; textLast.prev keeps the marks from before it, so the same records
-- can be made again after a /reload ("again").
local function finish(job, err)
  DP.job = nil
  local log = type(DingRushLog) == "table" and DingRushLog or nil
  if not err and log then
    local before = job.again and job.marks0 or copyMarks(log.textMarks)
    DR.Text.MarkExported(forward(log.textMarks, job.sum.marks))
    local pv = DP.Preview()
    job.sum.waiting = pv.records + pv.left
    DP.last = { parts = job.parts, sum = job.sum, all = job.all, t = time() }
    log.textLast = { t = time(), records = job.sum.records, sessions = job.sum.sessions, left = job.sum.waiting,
      chars = job.sum.chars, parts = #job.parts, all = job.all, prev = before }
  end
  if job.onDone then
    local ok, e = pcall(job.onDone, err == nil and DP.last or nil, err)
    if not ok then DR:Error("data export done", e) end
  end
end

local STEPS = {
  function(job)
    job.p, job.marks, job.nrec, job.left = DR.Text.ExportPayload({ all = job.all, marks = job.marks0,
      maxRecords = job.maxRecords })
    if job.nrec == 0 then return "nothing" end
  end,
  function(job)
    local T = DR.Text
    if T.DATA_KIND ~= "DRD2" then job.json = DR.Json.Encode(job.p) return end
    job.dense = job.dense or T.DenseJob(job.p)
    if not T.DenseStep(job.dense) then return "more" end
    job.json = job.dense.text
  end,
  function(job)
    local T = DR.Text
    job.sumHex, job.jsonLen = T.Checksum(job.json), #job.json
    job.raw, job.how = T.Deflate(job.json, job.sumHex)
    job.print, job.json, job.dense = T.PrintJob(job.raw), nil, nil
  end,
  function(job)
    local T = DR.Text
    if not T.PrintStep(job.print) then return "more" end
    -- one string unless a test asks for parts (#828: one single-line box takes it all)
    job.parts = T.Frame(T.DATA_KIND, job.sumHex, job.print.text, job.partMax or false)
    job.sum = T.ExportSummary(job.parts, job.p, job.marks, job.nrec, job.left, job.jsonLen)
    job.sum.how = job.how
    job.p, job.print, job.raw = nil, nil, nil
  end,
}

local step
step = function()
  local job = DP.job
  if not job then return end
  if inCombat() then finish(job, "combat") return end
  local ok, res = pcall(STEPS[job.i], job)
  if not ok then
    DR:Error("data export", res)
    finish(job, "error")
    return
  end
  if res == "more" then C_Timer.After(0, step) return end   -- the same step again next frame
  if res then finish(job, res) return end
  if job.i == #STEPS then finish(job) return end
  job.i = job.i + 1
  C_Timer.After(0, step)
end

-- Start building the play-data text: opts.all (from the first record), opts.again (the last text anew, from the
-- marks it started from), opts.partMax, opts.maxRecords; onDone(last, err) once it is made (last = {parts, sum, all,
-- t}; the marks moved) or stopped (err: a DP.MESSAGES key). false, err when it can not start.
function DP.StartExport(opts, onDone)
  opts = opts or {}
  if DP.job then return false, "busy" end
  if inCombat() then return false, "combat" end
  if not (DR.Text and DR.Text.Checksum and DR.Text.Checksum("")) then return false, "lib" end
  local job = { i = 1, all = opts.all and true or false, partMax = opts.partMax, maxRecords = opts.maxRecords,
    onDone = onDone }
  if opts.again then
    local last = DP.CanAgain()
    if not last then return false, "noagain" end
    job.again, job.all, job.marks0 = true, last.all and true or false, copyMarks(last.prev)
  end
  DP.job = job
  C_Timer.After(0, step)
  return true
end

-- The made text in words: "75,404 characters, one text" or "... in 3 parts".
function DP.MadeLine(last)
  if not last then return "" end
  local s = last.sum
  local n = #last.parts
  local wait = s.waiting or s.left
  local tail = wait > 0 and format(" %s records wait for the next export.", grouped(wait)) or ""
  return format("Made: %s records, %s characters, %s. Marked as exported.%s", grouped(s.records), grouped(s.chars),
    n == 1 and "one text" or format("in %d parts: copy each one", n), tail)
end

---------------------------------------------------------------------------
-- Import: the settings text from the website
---------------------------------------------------------------------------
local function schema() return DR.SettingsSchema end
local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

local function itemText(e, v)
  if e and e.kind == "zones" and type(v) == "number" and C_Map and C_Map.GetMapInfo then
    local ok, info = pcall(C_Map.GetMapInfo, v)
    if ok and type(info) == "table" and info.name then return info.name end
  end
  for _, o in ipairs(e and e.options or {}) do
    if o.value == v then return tostring(o.label) end
  end
  return tostring(v)
end

-- A setting's value in words (key: the schema entry's).
function DP.ValueText(key, v)
  if v == nil then return "not set" end
  if type(v) == "boolean" then return v and "on" or "off" end
  local Sch = schema()
  local e = Sch and Sch.Entry(key)
  if type(v) == "table" then
    if #v == 0 then return "none" end
    local out = {}
    for i = 1, min(#v, DP.LIST_MAX) do out[i] = itemText(e, v[i]) end
    if #v > DP.LIST_MAX then out[#out + 1] = format("+%d more", #v - DP.LIST_MAX) end
    return concat(out, ", ")
  end
  return itemText(e, v)
end

function DP.ChangeText(c)
  return format("%s: %s -> %s", tostring(c.label or c.key), DP.ValueText(c.key, c.from), DP.ValueText(c.key, c.to))
end

local WHY = {
  version = "made by another version of the site: nothing applies",
  other = "made for another character: nothing applies",
  spec = "another talent tree (a note: the rest applies)",
  unknown = "not a setting of this addon version: skipped",
  notsite = "set in the game only: skipped",
  locked = "locked: skipped",
}
function DP.ProblemText(p)
  local why = p.kind == "bad" and ("not taken: " .. tostring(p.why)) or WHY[p.kind] or tostring(p.why)
  if p.kind == "other" or p.kind == "spec" then why = why .. " (" .. tostring(p.why) .. ")" end
  return format("%s: %s", p.key ~= "" and tostring(p.key) or "the text", why)
end

-- A pasted text read: {obj, rows (Schema.Diff's), problems, blocking} or {msg} (a plain refusal).
function DP.ReadImport(text)
  local Text, Sch = DR.Text, schema()
  if not (Text and Sch) then return { msg = "the settings schema is not loaded" } end
  local v, code, msg = Text.ReadSettings(text)
  if not v then return { msg = msg or code, code = code } end
  local rows, problems = Sch.Diff(v.settings)
  local blocking
  for _, p in ipairs(problems) do
    if Sch.BLOCKING[p.kind] then blocking = p break end
  end
  return { obj = v.settings, rows = rows, problems = problems, blocking = blocking }
end

-- The read text in words: lines, and whether Apply would change something.
function DP.ImportLines(state, maxLines)
  local lines = {}
  if not state then return lines, false end
  if state.msg then return { "Not a settings text: " .. state.msg .. "." }, false end
  if state.blocking then return { "Not applied: " .. DP.ProblemText(state.blocking) .. "." }, false end
  if #state.rows == 0 then lines[1] = "Nothing to change: your settings are already these." end
  for _, r in ipairs(state.rows) do lines[#lines + 1] = DP.ChangeText(r) end
  for _, p in ipairs(state.problems) do lines[#lines + 1] = DP.ProblemText(p) end
  if maxLines and #lines > maxLines then
    local more = #lines - maxLines + 1
    for i = #lines, maxLines, -1 do lines[i] = nil end
    lines[maxLines] = format("... and %d more", more)
  end
  return lines, #state.rows > 0
end

-- Apply a read text (the router replans through each setter). Its undo replaces the last import's in the log: only
-- the settings that moved, each with its value before and after, so Undo keeps later hand changes.
-- -> changes, problems; nil and a message when nothing could apply.
function DP.ApplyImport(state)
  local Sch = schema()
  if not (state and state.obj and Sch) then return nil, "nothing to apply" end
  if state.blocking then return nil, DP.ProblemText(state.blocking) end
  local before = Sch.Read(true)
  local changes, problems, undo = Sch.Apply(state.obj)
  if not undo then return nil, problems[1] and DP.ProblemText(problems[1]) or "refused" end
  local after = Sch.Read(true)
  local was, now, n = { v = Sch.VERSION }, {}, 0
  for k, v in pairs(before) do
    local e = k ~= "v" and Sch.Entry(k)
    if e and not e.fixed and v ~= nil and not Sch.Same(v, after[k]) then
      was[k], now[k], n = copy(v), copy(after[k]), n + 1
    end
  end
  if n > 0 and type(DingRushLog) == "table" then
    DingRushLog.settingsUndo = { t = time(), n = n, v = Sch.VERSION, undo = was, applied = now }
  end
  return changes, problems
end

-- What an undo did, in words.
function DP.UndoLine(changes, kept)
  local s = format("undone: %d setting%s of the last import back", #changes, #changes == 1 and "" or "s")
  if kept and #kept > 0 then s = s .. "; left as you set them since: " .. concat(kept, ", ") end
  return s
end

function DP.CanUndo()
  local u = type(DingRushLog) == "table" and DingRushLog.settingsUndo
  return type(u) == "table" and type(u.undo) == "table" and u or nil
end

-- Put back what the last import changed, but not a setting changed by hand since (it is named in kept).
-- -> changes, problems, kept; nil and a message when there is nothing to undo.
function DP.UndoImport()
  local u, Sch = DP.CanUndo(), schema()
  if not (u and Sch) then return nil, "nothing to undo" end
  DingRushLog.settingsUndo = nil
  if u.v ~= Sch.VERSION or type(u.applied) ~= "table" then
    return nil, "the import was made by another version of the addon: it cannot be undone"
  end
  local now = Sch.Read(true)
  local obj, kept = { v = Sch.VERSION }, {}
  for k, v in pairs(u.undo) do
    if k ~= "v" then
      if Sch.Same(now[k], u.applied[k]) then obj[k] = v
      else kept[#kept + 1] = k end
    end
  end
  table.sort(kept)
  local changes, problems = Sch.Apply(obj, { all = true, force = true, exact = true })
  return changes, problems, kept
end

---------------------------------------------------------------------------
-- Commands: /dr data, /dr export data [all], /dr import <text> | undo
---------------------------------------------------------------------------
function DP.ExportCommand(rest)
  local all = false
  for w in tostring(rest or ""):lower():gmatch("%S+") do
    if w == "all" then all = true end
    if w == "check" then for _, l in ipairs(DP.DeflateCheck()) do say(l) end return end
  end
  local ok, err = DP.StartExport({ all = all }, function(last, e)
    if not last then
      say(DP.MESSAGES[e] or tostring(e))
      if DP.ShowCopy then DP.ShowCopy(nil, nil, DP.MESSAGES[e] or tostring(e)) end
      return
    end
    say(DP.MadeLine(last))
    if DP.ShowCopy then DP.ShowCopy(last.parts, last.sum) end
  end)
  if not ok then say(DP.MESSAGES[err] or tostring(err)) return end
  say("building the play-data text...")
  if DP.ShowCopy then DP.ShowCopy(nil, nil, "Building the text...") end
end

-- The copy window's stats rows (#828): {icon, text} from an export's summary.
DP.ICONS = { records = "Interface\\Icons\\INV_Misc_Note_02", sessions = "Interface\\Icons\\INV_Misc_Book_09",
  hours = "Interface\\Icons\\INV_Misc_PocketWatch_01", quests = "Interface\\GossipFrame\\ActiveQuestIcon",
  levels = "Interface\\GossipFrame\\AvailableQuestIcon", chars = "Interface\\Icons\\INV_Misc_Note_01" }
function DP.StatRows(s)
  local function n(v, one, many) v = tonumber(v) or 0 return grouped(v) .. " " .. (v == 1 and one or many) end
  local lo, hi = s.levelLo, s.levelHi
  local levels = not lo and "levels: none recorded" or lo == hi and ("level " .. lo) or format("levels %d to %d", lo, hi)
  return {
    { icon = DP.ICONS.records, text = n(s.records, "record", "records") },
    { icon = DP.ICONS.sessions, text = n(s.sessions, "session", "sessions") },
    { icon = DP.ICONS.hours, text = format("%.1f hours of play", tonumber(s.hours) or 0) },
    { icon = DP.ICONS.quests, text = n(s.turnedIn, "quest turned in", "quests turned in") },
    { icon = DP.ICONS.levels, text = levels },
    { icon = DP.ICONS.chars, text = n(s.chars, "character", "characters") },
  }
end

-- /dr export data check (#828): the client's deflate and LibDeflate on a sample; both must unpack in LibDeflate.
local function clock()
  if type(debugprofilestop) == "function" then return debugprofilestop() end
  return type(os) == "table" and os.clock and os.clock() * 1000 or 0
end
function DP.DeflateCheck()
  local T = DR.Text
  local L = T.Lib()
  if not L then return { "deflate check: LibDeflate is not loaded" } end
  local ok, text = pcall(function()
    return T.Dense((T.ExportPayload({ all = true, maxRecords = 3000 })))
  end)
  if not ok or type(text) ~= "string" or #text < 1000 then
    text = string.rep("p,1.5,1429,40.1,62.3\nqt,12.0,7,250,0,197,1429,41.2,65.0\n", 2000)
  end
  local sum = T.Checksum(text)
  local fn, m, lv = T.Native()
  if not fn then return { "deflate check: this client has no C_EncodingUtil.CompressString: LibDeflate only" } end
  local function unpacks(raw)
    local okI, out, rest = pcall(L.DecompressDeflate, L, raw)
    return okI and out == text and rest == 0
  end
  local t0 = clock()
  local okN, nat = pcall(fn, text, m, lv)
  local tN = clock() - t0
  t0 = clock()
  local lib = L:CompressDeflate(text, { level = T.LEVEL })
  local tL = clock() - t0
  if not (okN and type(nat) == "string") then return { "deflate check: the native deflate failed: " .. tostring(nat) } end
  local a, b = nat:byte(1, 2)
  local raw, how = T.Deflate(text, sum)
  local good = how == "native" and unpacks(raw) and unpacks(lib)
  return {
    format("deflate check: %s bytes of text; native %s bytes in %.1f ms, LibDeflate %s bytes in %.1f ms",
      grouped(#text), grouped(#nat), tN, grouped(#lib), tL),
    format("  native as it comes: %s; first bytes %02x %02x (zlib header: %s); export path: %s", unpacks(nat)
      and "match" or "no match", a or 0, b or 0, (a == 0x78 and (a * 256 + b) % 31 == 0) and "yes" or "no", how),
    good and "deflate check: MATCH (the export uses the native deflate)"
      or "deflate check: NO MATCH: send these lines to the developer",
  }
end

local function sayChanges(changes, problems)
  for i, c in ipairs(changes) do
    if i > 10 then say(format("  ... and %d more", #changes - 10)) break end
    say("  " .. DP.ChangeText(c))
  end
  for _, p in ipairs(problems or {}) do say("  " .. DP.ProblemText(p)) end
end

function DP.ImportCommand(rest)
  rest = tostring(rest or ""):match("^%s*(.-)%s*$")
  if rest == "" then
    if DP.Open then DP.Open() end
    return
  end
  if rest:lower() == "undo" then
    local changes, problems, kept = DP.UndoImport()
    if not changes then say("import: " .. tostring(problems)) return end
    say("import: " .. DP.UndoLine(changes, kept))
    sayChanges(changes, problems)
    return
  end
  local state = DP.ReadImport(rest)
  if state.msg then
    say("import: not a settings text: " .. state.msg .. (#rest >= DP.CHAT_CUT
      and " (chat cuts a line at 255 characters: paste a long text in the Data page, /dr data)" or ""))
    return
  end
  if #state.rows == 0 and not state.blocking then say("import: nothing to change") sayChanges({}, state.problems) return end
  local changes, why = DP.ApplyImport(state)
  if not changes then say("import: not applied: " .. tostring(why)) return end
  say(format("import: %d setting%s changed, the route plans again (/dr import undo puts them back)", #changes,
    #changes == 1 and "" or "s"))
  sayChanges(changes, why)
  if DP.Refresh then DP.Refresh() end
end

-- /dr data says which quest data is loaded (as before) and opens the page; /dr data quests only says.
local function install()
  local cmds = DR.commands
  if not cmds or DP.installed then return end
  DP.installed = true
  local quests, export = cmds.data, cmds.export
  cmds.data = function(rest)
    if quests then quests("") end
    local w = tostring(rest or ""):lower():match("^%s*(%S*)")
    if w ~= "quests" and DP.Open then DP.Open() end
  end
  cmds.export = function(rest)
    local w, more = tostring(rest or ""):match("^%s*(%S*)%s*(.-)%s*$")
    if w:lower() == "data" then return DP.ExportCommand(more) end
    if export then return export(rest) end
  end
  cmds.import = DP.ImportCommand
end
DP.Install = install
install()
