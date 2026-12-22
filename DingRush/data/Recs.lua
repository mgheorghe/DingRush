-- A session's play records, in both forms (#1026, docs/RECORDS.md "Storage"): s.recs (the session being recorded) or,
-- once closed, s.blocks (records joined by "\n"), s.bn (records a block), s.n and s.last. Lua 5.1 loads a saved file
-- as one chunk of at most 262,143 distinct constants: a packed session costs a few, not one a record.
local _, DR = ...

local R = DR.Recs or {}
DR.Recs = R

local type, tonumber, find, sub, concat = type, tonumber, string.find, string.sub, table.concat

R.K = {
  BLOCK = 256 * 1024,  -- bytes a packed block at most (one string constant; 460 KB upload parts load in the client)
  PACK_SLICE = 20000,  -- records packed a frame after login (the first slice at PLAYER_LOGIN)
  PLAY_BYTES = 100 * 1024 * 1024, -- the play records' budget in the saved file: every session's text + the upload field
  KEEP = 2,            -- the newest sessions the budget never drops
  ARRAY_MAX = 150000,  -- closed records still in arrays past this (packing failed) drop oldest first: the constants
}
local K = R.K

local function packed(s)
  return type(s) == "table" and type(s.recs) ~= "table" and type(s.blocks) == "table" and tonumber(s.n) ~= nil
end
R.IsPacked = packed

-- True for a session with records in either form.
function R.Has(s)
  return type(s) == "table" and (type(s.recs) == "table" or packed(s))
end

function R.Count(s)
  if type(s) ~= "table" then return 0 end
  if type(s.recs) == "table" then return #s.recs end
  return packed(s) and s.n or 0
end

function R.Last(s)
  if type(s) ~= "table" then return nil end
  if type(s.recs) == "table" then return s.recs[#s.recs] end
  if packed(s) and s.n > 0 then return s.last end
  return nil
end

-- Bytes of the record text: each record and one separator (the same in both forms).
function R.Bytes(s)
  local n = 0
  if type(s) ~= "table" then return 0 end
  if type(s.recs) == "table" then
    for i = 1, #s.recs do n = n + #tostring(s.recs[i]) + 1 end
  elseif packed(s) then
    for i = 1, #s.blocks do n = n + #s.blocks[i] + 1 end
  end
  return n
end

-- Block k of s and the index of its first record.
local function blockOf(s, i)
  local base, bn = 0, s.bn
  for k = 1, #s.blocks do
    local c = tonumber(bn[k]) or 0
    if i <= base + c then return k, base end
    base = base + c
  end
  return nil, base
end

-- for i, rec in R.Iter(s, from, to): records from..to (default all), oldest first.
function R.Iter(s, from, to)
  from = from or 1
  if type(s) == "table" and type(s.recs) == "table" then
    local recs, i = s.recs, from - 1
    to = to or #recs
    return function()
      i = i + 1
      if i <= to then return i, recs[i] end
    end
  end
  if not packed(s) then return function() end end
  to = math.min(to or s.n, s.n)
  local k, base = blockOf(s, from)
  if not k then return function() end end
  local blocks, bn = s.blocks, s.bn
  local text, c, li, pos, i = blocks[k], tonumber(bn[k]), 0, 1, from - 1
  while li < from - base - 1 do -- skip to record `from` in block k
    pos = find(text, "\n", pos, true) + 1
    li = li + 1
  end
  return function()
    i = i + 1
    if i > to then return nil end
    while li >= c do
      k, base, li, pos = k + 1, base + c, 0, 1
      text, c = blocks[k], tonumber(bn[k])
      if not text then return nil end
    end
    li = li + 1
    if li == c then return i, sub(text, pos) end
    local j = find(text, "\n", pos, true)
    local rec = sub(text, pos, j - 1)
    pos = j + 1
    return i, rec
  end
end

-- for i, rec in R.Back(s): every record, newest first (a block's line starts at a time, never all records).
function R.Back(s)
  if type(s) == "table" and type(s.recs) == "table" then
    local recs, i = s.recs, #s.recs + 1
    return function()
      i = i - 1
      if i >= 1 then return i, recs[i] end
    end
  end
  if not packed(s) then return function() end end
  local blocks, bn, k, i, starts, li, text = s.blocks, s.bn, #s.blocks + 1, s.n + 1, {}, 0, nil
  return function()
    while li <= 1 do
      k = k - 1
      text = blocks[k]
      if not text then return nil end
      local c, pos = tonumber(bn[k]) or 0, 1
      for x = 1, c do
        starts[x] = pos
        if x < c then pos = find(text, "\n", pos, true) + 1 end
      end
      starts[c + 1], li = #text + 2, c + 1
    end
    li, i = li - 1, i - 1
    return i, sub(text, starts[li], starts[li + 1] - 2)
  end
end

-- Record i of s, or nil.
function R.At(s, i)
  local _, rec = R.Iter(s, i, i)()
  return rec
end

-- Records from..to as a table (the caller bounds the range).
function R.Slice(s, from, to)
  local out = {}
  for _, rec in R.Iter(s, from, to) do out[#out + 1] = rec end
  return out
end

-- The records of s that start with prefix (plain), oldest first. A packed session never changes: kept per prefix.
local memo = setmetatable({}, { __mode = "k" })
function R.Prefix(s, prefix)
  local out = {}
  if type(s) == "table" and type(s.recs) == "table" then
    local m = #prefix
    for _, r in ipairs(s.recs) do
      if type(r) == "string" and sub(r, 1, m) == prefix then out[#out + 1] = r end
    end
    return out
  end
  if not packed(s) then return out end
  local m = memo[s]
  if m and m.blocks == s.blocks and m[prefix] then return m[prefix] end
  if not m or m.blocks ~= s.blocks then m = { blocks = s.blocks } memo[s] = m end
  m[prefix] = out
  local needle = "\n" .. prefix
  for _, text in ipairs(s.blocks) do
    local a = sub(text, 1, #prefix) == prefix and 1 or nil
    if not a then
      local j = find(text, needle, 1, true)
      a = j and j + 1
    end
    while a do
      local e = find(text, "\n", a, true)
      out[#out + 1] = sub(text, a, e and e - 1 or -1)
      if not e then break end
      local j = find(text, needle, e, true)
      a = j and j + 1
    end
  end
  return out
end

-- Records of s whose kind (the text before the first comma) is a key of kinds; a packed session is counted once.
local kindMemo = setmetatable({}, { __mode = "k" })
function R.KindCount(s, kinds)
  local n = 0
  if type(s) == "table" and type(s.recs) == "table" then
    for _, r in ipairs(s.recs) do
      local k = type(r) == "string" and r:match("^([^,]*),")
      if k and kinds[k] then n = n + 1 end
    end
    return n
  end
  if not packed(s) then return 0 end
  local m = kindMemo[s]
  if m and m.blocks == s.blocks and m[kinds] then return m[kinds] end
  for _, text in ipairs(s.blocks) do
    for k in pairs(kinds) do
      local head = k .. ","
      if sub(text, 1, #head) == head then n = n + 1 end
      local needle, pos = "\n" .. head, 1
      while true do
        local j = find(text, needle, pos, true)
        if not j then break end
        n, pos = n + 1, j + #needle
      end
    end
  end
  if not m or m.blocks ~= s.blocks then m = { blocks = s.blocks } kindMemo[s] = m end
  m[kinds] = n
  return n
end

-- Packs array session s (#1026): true once s holds blocks that split back into every record, in order; false and why
-- when it stays an array (no records, a record that is no string or holds a "\n", a hole, a failed check).
function R.Pack(s)
  if type(s) ~= "table" or type(s.recs) ~= "table" then return false, "no array" end
  local recs = s.recs
  local n = #recs
  if n == 0 then return false, "empty" end
  if (table.maxn and table.maxn(recs) or n) ~= n then return false, "hole" end
  local blocks, bn, cur, bytes, c = {}, {}, {}, 0, 0
  for i = 1, n do
    local r = recs[i]
    if type(r) ~= "string" or find(r, "\n", 1, true) then return false, "record " .. i end
    if c > 0 and bytes + 1 + #r > K.BLOCK then
      blocks[#blocks + 1], bn[#bn + 1] = concat(cur, "\n"), c
      cur, bytes, c = {}, 0, 0
    end
    c = c + 1
    cur[c], bytes = r, bytes + (c > 1 and 1 or 0) + #r
  end
  blocks[#blocks + 1], bn[#bn + 1] = concat(cur, "\n"), c
  local p = { blocks = blocks, bn = bn, n = n, last = recs[n] }
  local seen = 0
  for i, rec in R.Iter(p) do
    if rec ~= recs[i] then return false, "check " .. i end
    seen = i
  end
  if seen ~= n or R.Last(p) ~= recs[n] then return false, "check count" end
  s.blocks, s.bn, s.n, s.last, s.recs = blocks, bn, n, recs[n], nil
  return true
end

-- Packs the log's closed array sessions, oldest first, never `current`, until budget records are packed; returns
-- the records packed and the array records left for later (a session that cannot be packed stays an array).
function R.PackLog(log, current, budget)
  budget = budget or math.huge
  local done, left = 0, 0
  for _, s in ipairs(type(log) == "table" and type(log.sessions) == "table" and log.sessions or {}) do
    if s ~= current and type(s) == "table" and type(s.recs) == "table" and #s.recs > 0 then
      local n = #s.recs
      if done >= budget then
        left = left + n
      elseif R.Pack(s) then
        done = done + n
      end
    end
  end
  return done, left
end

-- Bytes of the upload field (data/text/Upload.lua): its parts hold the unsent records a second time.
local function uploadBytes(up)
  local n = 0
  for _, p in ipairs(type(up) == "table" and type(up.parts) == "table" and up.parts or {}) do
    n = n + (type(p) == "string" and #p or 0)
  end
  return n
end
R.UploadBytes = uploadBytes

-- The budget (#1026): over K.PLAY_BYTES of play records (sessions + upload field), or over K.ARRAY_MAX closed records
-- in arrays, the oldest sessions go, never `current` nor the newest K.KEEP. Returns the sessions and bytes dropped.
function R.Cap(log, current)
  local list = type(log) == "table" and log.sessions
  if type(list) ~= "table" then return 0, 0 end
  local n, total, arr = #list, uploadBytes(log.upload), 0
  for _, s in ipairs(list) do
    total = total + R.Bytes(s)
    if s ~= current and type(s) == "table" and type(s.recs) == "table" then arr = arr + #s.recs end
  end
  if total <= K.PLAY_BYTES and arr <= K.ARRAY_MAX then return 0, 0 end
  local keep, drop, bytes = {}, 0, 0
  for i, s in ipairs(list) do
    local isArr = type(s) == "table" and type(s.recs) == "table"
    if (total > K.PLAY_BYTES or arr > K.ARRAY_MAX and isArr) and i <= n - K.KEEP and s ~= current then
      local b = R.Bytes(s)
      total, bytes, drop = total - b, bytes + b, drop + 1
      if isArr then arr = arr - #s.recs end
    else
      keep[#keep + 1] = s
    end
  end
  if drop == 0 then return 0, 0 end
  log.sessions = keep
  log.rotated = (log.rotated or 0) + drop
  log.capped = { sessions = (type(log.capped) == "table" and log.capped.sessions or 0) + drop, at = time and time() }
  return drop, bytes
end

-- The line the player gets once (data/text/UploadNote.lua says it once a day, out of a fight; else the chat at once).
local function dropText(st)
  return string.format("%d oldest play session%s (%.1f MB) dropped from the saved file: play is kept up to %d MB. "
    .. "Upload to keep it (the DingRush uploader).", st.sessions, st.sessions == 1 and "" or "s", st.bytes / 1048576,
    math.floor(st.cap / 1048576 + 0.5))
end
R.DropText = dropText

-- OnSessionStart (data/Recorder.lua): the budget applied, the player told.
function R.CapLog()
  local drop, bytes = R.Cap(DingRushLog, DR.session)
  if drop == 0 then return 0 end
  local st = { sessions = drop, bytes = bytes, cap = K.PLAY_BYTES }
  local Note = DR.UploadNote
  if type(Note) == "table" and type(Note.Tell) == "function" and type(Note.TEXT) == "table" then
    Note.TEXT.dropped = Note.TEXT.dropped or dropText
    Note.Tell("dropped", st)
  elseif not R.said then
    R.said = true
    DR.Print(dropText(st))
  end
  return drop
end

-- PLAYER_LOGIN (core/Saved.lua, before the new session): a slice now, the rest a slice a frame.
function R.Login()
  local function slice()
    local ok, left = pcall(function()
      local _, l = R.PackLog(DingRushLog, DR.session, K.PACK_SLICE)
      return l
    end)
    if not ok then DR:Error("pack sessions", left) return end
    if left > 0 and C_Timer then C_Timer.After(0, slice) end
  end
  slice()
end
