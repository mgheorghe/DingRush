-- Text, the play-data string (DRD1, DRD2: #341, #458, docs/WEBSITE.md): the character, the versions, the settings in
-- use, the gear it holds (#681) and the recorder's sessions as they are ("kind,t,..." records joined by new lines),
-- each from the record after the last export. Never in it: other players' names, chat, the account, its chars' names.
local _, DR = ...

local Text = DR.Text

local type, pairs, ipairs, tostring, tonumber, pcall = type, pairs, ipairs, tostring, tonumber, pcall
local find, gsub, sub, gmatch = string.find, string.gsub, string.sub, string.gmatch
local concat, sort, min = table.concat, table.sort, math.min

Text.DATA_VERSION = 1      -- the payload's "v"
Text.SETTINGS_VERSION = 1  -- a DRS1 payload's "v"
-- The session fields sent as "meta" (an allow-list: a field the recorder adds later stays home until named here).
local META_KEEP = { addon = true, addons = true, bind = true, build = true, class = true, classID = true, client = true,
  doneAdd = true, doneDel = true, faction = true, level = true, log = true, maxQuests = true, race = true,
  raceID = true, ranks = true, skills = true, start = true, tocv = true }

-- A dd record's killer (field 6; DR:Rec turns commas in a value into spaces) that reads as a player's name (one word
-- of letters) is blanked: a hostile player can kill you, and the record keeps only UnitName. One-word creature names
-- (Hogger) are blanked with them.
local function scrubDeath(rec)
  local f = {}
  for v in gmatch(rec .. ",", "([^,]*),") do f[#f + 1] = v end
  if #f < 6 or not find(f[6], "^[%a\128-\255]+$") then return rec end
  f[6] = ""
  return concat(f, ",")
end

local function scrub(rec)
  rec = gsub(tostring(rec), "[\r\n]", " ")
  if sub(rec, 1, 3) == "dd," then rec = scrubDeath(rec) end
  return rec
end
Text._scrub = scrub

local NAME_START, NAME_END = "%f[%w\128-\255]", "%f[^%w\128-\255]"

-- The account's character names in a session's record text become <char> (advice, errands and decisions name the
-- alt you mail to); a mail's sender (ec "alt:<sender>") that is not one of them becomes "?", as it can be anyone.
local function hideNames(text, names)
  for _, n in ipairs(names or {}) do
    text = gsub(text, NAME_START .. gsub(n, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0") .. NAME_END, "<char>")
  end
  return text
end

local function scrubNames(text, names)
  return (gsub(hideNames(text, names), "alt:([^,;\n]*)", function(x)
    if sub(x, 1, 6) ~= "<char>" then return "alt:?" end
  end))
end
Text._scrubNames = scrubNames

-- A copy of a settings object with the account's names hidden in its strings (the bank alt is a setting).
local function hideInValue(v, names, depth)
  if type(v) == "string" then return hideNames(v, names) end
  if type(v) ~= "table" or depth > 8 then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = hideInValue(x, names, depth + 1) end
  return out
end
Text._hideInValue = hideInValue

-- The names to hide: every character of the account the addon knows, by key and by name, "Name-Realm" before
-- "Name", longest first: the roster and snapshots (DingRushDB.chars, .stock), the bank alts (.bank.alts), the gold
-- requests between characters (.account.requests), the route profile's mail.to and this character.
function Text.OwnNames()
  local set = {}
  local function add(key)
    if type(key) ~= "string" then return end
    if #key >= 2 then set[key] = true end
    local name = key:match("^([^-]+)%-")
    if name and #name >= 2 then set[name] = true end
  end
  local db = type(DingRushDB) == "table" and DingRushDB or {}
  for _, t in ipairs({ db.chars, db.stock }) do
    if type(t) == "table" then
      for k, v in pairs(t) do
        add(k)
        if type(v) == "table" then add(v.name) end
      end
    end
  end
  local bank = type(db.bank) == "table" and db.bank.alts
  if type(bank) == "table" then
    for _, v in pairs(bank) do add(v) end
  end
  local req = type(db.account) == "table" and db.account.requests
  if type(req) == "table" then
    for k, v in pairs(req) do
      add(k)
      if type(v) == "table" then add(v.from); add(v.to); add(v.fromKey) end
    end
  end
  local routes = { DR.Live and DR.Live.route }
  if type(DingRushRoutes) == "table" and DR.CharKey then routes[#routes + 1] = DingRushRoutes[DR.CharKey()] end
  for _, r in pairs(routes) do
    if type(r) == "table" and type(r.mail) == "table" then add(r.mail.to) end
  end
  if DR.CharKey then add(DR.CharKey()) end
  if UnitName then add(DR.Plain(UnitName("player"))) end
  local out = {}
  for k in pairs(set) do out[#out + 1] = k end
  sort(out, function(a, b) return #a > #b or #a == #b and a < b end)
  return out
end

-- The records an export takes (no copy made): {s, start, from, to} per session, the newest first, at most maxRecords
-- (default K.MAX_RECORDS) records in at most maxSessions sessions; the marks before them ({[start] = records sent}) and
-- the records waiting in all. Also the Data page's preview (#342).
function Text.Pending(log, marks, maxRecords, maxSessions)
  marks = type(marks) == "table" and marks or {}
  local list = type(log) == "table" and type(log.sessions) == "table" and log.sessions or {}
  local pending, newMarks, waiting = {}, {}, 0
  for _, s in ipairs(list) do
    local recs, start = type(s) == "table" and s.recs, type(s) == "table" and tonumber(s.start)
    if type(recs) == "table" and start then
      local from = min((tonumber(marks[start]) or 0) + 1, #recs + 1)
      newMarks[start] = from - 1
      if from <= #recs then
        pending[#pending + 1] = { s = s, start = start, from = from, to = #recs }
        waiting = waiting + #recs - from + 1
      end
    end
  end
  local budget, chosen = maxRecords or Text.K.MAX_RECORDS, {}
  for i = #pending, 1, -1 do
    if budget <= 0 or maxSessions and #chosen >= maxSessions then break end
    local p = pending[i]
    p.to = min(p.to, p.from + budget - 1)
    budget = budget - (p.to - p.from + 1)
    chosen[#chosen + 1] = p
  end
  return chosen, newMarks, waiting
end

-- A session's entry in a payload: records p.from..p.to of p.s (a Pending item), scrubbed. The scrub never spans a
-- line, so the entries of consecutive ranges joined by a new line are the entry of the whole range (#456).
function Text.SessionEntry(p, names)
  return { start = p.start, from = p.from, n = p.to - p.from + 1, meta = Text.SessionMeta(p.s),
    recs = Text.ScrubRecs(p.s, p.from, p.to, names) }
end

-- Records from..to of session s, scrubbed, joined by new lines (one line a record: the scrub drops theirs).
function Text.ScrubRecs(s, from, to, names)
  local lines = {}
  for r = from, to do lines[#lines + 1] = scrub(s.recs[r]) end
  return scrubNames(concat(lines, "\n"), names)
end

-- A session's meta: its fields on META_KEEP.
function Text.SessionMeta(s)
  local meta = {}
  for k, v in pairs(s) do
    if META_KEEP[k] then meta[k] = v end
  end
  return meta
end

-- The payload around its sessions (oldest first); opts.scope (default by opts.all), opts.names; left: records still
-- to send after it.
function Text.PayloadOf(log, info, opts, sessions, left)
  return {
    v = Text.DATA_VERSION,
    scope = opts.scope or (opts.all and "all" or "new"),
    made = info.made,
    char = info.char,
    addon = info.addon, data = info.data, client = info.client, build = info.build, tocv = info.tocv,
    settings = info.settings and hideInValue(info.settings, opts.names, 0),
    done = type(log) == "table" and type(log.done) == "table" and log.done or nil,
    held = info.held,
    left = left,
    sessions = sessions,
  }
end

-- Play-data payload of log for info. opts.all: start over, else each session after opts.marks[start]; opts.maxRecords
-- (default K.MAX_RECORDS), opts.maxSessions: newest first, a big one sends its oldest unsent; opts.names: names to hide.
-- Returns the payload, the new marks ({[session start] = records sent}), the records in it and the number left.
function Text.DataPayload(log, info, opts)
  opts, info = opts or {}, info or {}
  local marks = (not opts.all and type(opts.marks) == "table") and opts.marks or {}
  local chosen, newMarks, waiting = Text.Pending(log, marks, opts.maxRecords, opts.maxSessions)
  local sessions, nrec = {}, 0
  for i = #chosen, 1, -1 do
    local p = chosen[i]
    sessions[#sessions + 1] = Text.SessionEntry(p, opts.names)
    nrec = nrec + p.to - p.from + 1
    newMarks[p.start] = p.to
  end
  return Text.PayloadOf(log, info, opts, sessions, waiting - nrec), newMarks, nrec, waiting - nrec
end

-- The settings in use: the schema's settings object, every entry (#334: DR.SettingsObject(true)) when the addon has
-- it, else the character's preferences as saved (DingRushLog.prefs).
function Text.SettingsInUse()
  if type(DR.SettingsObject) == "function" then
    local ok, v = pcall(DR.SettingsObject, true)
    if ok and type(v) == "table" then return v end
  end
  local p = type(DingRushLog) == "table" and DingRushLog.prefs
  return { prefs = type(p) == "table" and p or {} }
end

local function addonMeta(addon, field)
  local C = _G.C_AddOns
  local f = type(C) == "table" and C.GetAddOnMetadata or _G.GetAddOnMetadata
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, addon, field)
  return ok and v or nil
end

-- The gear (weapons, armour: item class 2 or 4) this character holds, from DingRushDB.stock (#681):
-- {bags = {{id, n}}, bagsAt, bank = {{id, n}}, bankAt}, ids ascending, at most HELD_MAX each; nil with no snapshot.
local HELD_MAX = 300
local function heldList(counts)
  local ids = {}
  for id in pairs(counts) do ids[#ids + 1] = id end
  sort(ids)
  local out = {}
  for i = 1, min(#ids, HELD_MAX) do out[i] = { ids[i], counts[ids[i]] } end
  return out
end
function Text.HeldGear()
  local st = type(DingRushDB) == "table" and DingRushDB.stock
  if not DR.CharKey then return nil end
  local ok, key = pcall(DR.CharKey)
  local e = ok and type(st) == "table" and st[key]
  if type(e) ~= "table" then return nil end
  local info = _G.C_Item and _G.C_Item.GetItemInfoInstant or _G.GetItemInfoInstant
  local out, bags, bank = {}, {}, {}
  if type(e.bags) == "table" and info then
    for k, v in pairs(e.bags) do
      local id, n = tonumber(k), tonumber(v)
      local okI, _, _, _, _, _, classID = pcall(info, id)
      if id and n and n > 0 and okI and (classID == 2 or classID == 4) then bags[id] = n end
    end
    out.bags, out.bagsAt = heldList(bags), tonumber(e.t)
  end
  if type(e.bankGear) == "table" then
    for _, b in ipairs(e.bankGear) do
      local id = type(b) == "table" and tonumber(b.id)
      if id then bank[id] = (bank[id] or 0) + 1 end
    end
    out.bank, out.bankAt = heldList(bank), tonumber(e.bankGearT)
  end
  if not (out.bags or out.bank) then return nil end
  return out
end

-- The character and versions, from the game.
function Text.GameInfo()
  local _, class, classID = UnitClass("player")
  local _, race, raceID = UnitRace("player")
  local client, build, _, tocv
  if GetBuildInfo then client, build, _, tocv = GetBuildInfo() end
  return {
    made = time(),
    char = { guid = DR.Plain(UnitGUID and UnitGUID("player")), class = class, classID = classID, race = race,
      raceID = raceID, faction = (UnitFactionGroup("player")), level = UnitLevel("player") },
    addon = DR.version,
    data = { atlas = DR.ATLAS_BUILD, plugin = addonMeta("DingRush_Data", "Version") },
    client = client, build = build, tocv = tocv,
    settings = Text.SettingsInUse(),
    held = Text.HeldGear(),
  }
end

-- The play-data strings for the export box (one, or the parts) and a summary {sessions, records, left, chars, json,
-- marks}. opts.all: from the first record, else new since Text.MarkExported; opts.maxRecords, opts.partMax as
-- DataPayload, Pack; opts.kind (default DATA_KIND): DRD1 or DRD2. Nil and an error code without LibDeflate.
function Text.ExportData(opts)
  opts = opts or {}
  local p, newMarks, nrec, left = Text.ExportPayload(opts)
  local parts, jsonLen = Text.Pack(opts.kind or Text.DATA_KIND, p, opts.partMax)
  if not parts then return nil, jsonLen end
  return parts, Text.ExportSummary(parts, p, newMarks, nrec, left, jsonLen)
end

-- ExportData's halves, for the Data page's job (#342: one step a frame): the payload of this character's log
-- (DataPayload's results; opts.marks in place of the log's: the page's "Make the last text again"), and the summary
-- of the strings packed from it.
function Text.ExportPayload(opts)
  opts = opts or {}
  local log = DingRushLog
  local marks = type(opts.marks) == "table" and opts.marks
    or type(log) == "table" and type(log.textMarks) == "table" and log.textMarks or {}
  return Text.DataPayload(log, Text.GameInfo(),
    { all = opts.all, marks = marks, names = Text.OwnNames(), maxRecords = opts.maxRecords })
end
-- The payload's play for the copy window (#828): hours (as DataPage's preview), quests turned in, levels lo..hi.
function Text.PlayStats(p)
  local secs, turned, lo, hi = 0, 0, nil, nil
  local function lv(n)
    n = tonumber(n)
    if n then lo, hi = min(lo or n, n), math.max(hi or n, n) end
  end
  for _, s in ipairs(p.sessions or {}) do
    lv(type(s.meta) == "table" and s.meta.level)
    local first, last
    for line in gmatch(s.recs or "", "[^\n]+") do
      local kind, t, rest = line:match("^([^,]*),([%d%.%-]+)(.*)")
      t = tonumber(t)
      if t then first, last = first or t, t end
      if kind == "qt" then turned = turned + 1 elseif kind == "lv" then lv(rest:match("^,(%d+)")) end
    end
    if last then secs = secs + math.max(0, last - ((tonumber(s.from) or 1) > 1 and first or 0)) end
  end
  return { hours = secs / 3600, turnedIn = turned, levelLo = lo, levelHi = hi }
end

function Text.ExportSummary(parts, p, newMarks, nrec, left, jsonLen)
  local chars = 0
  for _, s in ipairs(parts) do chars = chars + #s end
  local st = Text.PlayStats(p)
  return { sessions = #p.sessions, records = nrec, left = left, chars = chars, json = jsonLen, marks = newMarks,
    hours = st.hours, turnedIn = st.turnedIn, levelLo = st.levelLo, levelHi = st.levelHi }
end

-- Remember an export as done (the summary's marks): the next "new" export starts after it.
function Text.MarkExported(marks)
  if type(DingRushLog) == "table" and type(marks) == "table" then DingRushLog.textMarks = marks end
end

-- The DRS1 payload of a pasted settings text ({v, settings, ...}), or nil, error code, message.
function Text.ReadSettings(s)
  local v, code, msg = Text.Unpack(s, "DRS1")
  if v == nil then return nil, code, msg end
  if type(v) ~= "table" or type(v.settings) ~= "table" then return nil, "json", Text.MESSAGES.json end
  return v
end
