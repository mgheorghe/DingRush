-- Text, the LPD2 records (#458, docs/WEBSITE.md): the play data's records in columns before deflate, so one text
-- carries more: the payload's JSON without the recs, then per kind a column a field; times and decimals as steps, a
-- repeated value as a reference back. Text.Dense packs (or a job, a slice a frame), Text.Undense reads.
local _, DR = ...

local Text = DR.Text

local type, ipairs, pairs, tostring, tonumber, error = type, ipairs, pairs, tostring, tonumber, error
local find, sub, match, rep = string.find, string.sub, string.match, string.rep
local byte, format = string.byte, string.format
local concat, sort, abs = table.concat, table.sort, math.abs

local ALPHA = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789()"
local NUM_MAX = 16      -- a decimal of at most 16 characters is stepped (at most 15 digits: exact in a double)
local STEP_MAX = 1e15   -- a stepped value past this does not read (a valid text never has one)

local function int(x)
  if x < 1e14 and x > -1e14 then return tostring(x) end   -- Lua 5.1 writes %.14g
  return format("%.0f", x)
end

-- The value of v as an integer of d decimals (v = "-12.05", d = 2: -1205), when v is written as that integer
-- would be written back (no leading zero, no -0); else nil.
local function stepOf(v, d)
  if #v > NUM_MAX then return nil end
  local s, a, b = match(v, "^(%-?)(%d+)%.(%d+)$")
  if not a or #b ~= d or (#a > 1 and byte(a) == 48) then return nil end
  local n = tonumber(a .. b)
  if s == "" then return n end
  if n == 0 then return nil end
  return -n
end

-- n of d decimals as text (stepOf's inverse).
local function decimal(n, d)
  local s = int(abs(n))
  if #s <= d then s = rep("0", d + 1 - #s) .. s end
  return (n < 0 and "-" or "") .. sub(s, 1, #s - d) .. "." .. sub(s, #s - d + 1)
end
Text._stepOf, Text._decimal = stepOf, decimal

local function code(i)   -- a kind's index in the order line: 5 bits a character, the last one below 32
  local out = sub(ALPHA, i % 32 + 1, i % 32 + 1)
  i = (i - i % 32) / 32
  while i > 0 do
    out = sub(ALPHA, 33 + i % 32, 33 + i % 32) .. out
    i = (i - i % 32) / 32
  end
  return out
end

-- Pack ---------------------------------------------------------------------------------------------------------
-- The payload's JSON without the sessions' recs, and the recs.
local function header(p)
  local head, ss, recs = {}, {}, {}
  for k, v in pairs(p) do head[k] = v end
  for i, s in ipairs(type(p.sessions) == "table" and p.sessions or {}) do
    if type(s) ~= "table" or type(s.recs) ~= "string" then error("LPD2: a session without its recs") end
    local c = {}
    for k, v in pairs(s) do
      if k ~= "recs" then c[k] = v end
    end
    ss[i], recs[i] = c, s.recs
  end
  if type(p.sessions) == "table" then head.sessions = ss end
  return DR.Json.Encode(head), recs
end

-- A job that packs payload p: Text.DenseStep(job) until it returns true, then job.text is the text to deflate.
function Text.DenseJob(p)
  local json, recs = header(p)
  return { json = json, recs = recs, si = 1, pos = 1, prev = 0, counts = {}, blocks = {}, order = {}, seq = {} }
end

-- One record split into its kind's columns; the time (field 1) as a step from the record before.
local function split(job, line)
  local c = find(line, ",", 1, true)
  local kind = c and sub(line, 1, c - 1) or line
  local b = job.blocks[kind]
  if not b then
    b = { kind = kind, n = 0, w = {}, cols = {}, at = #job.order + 1 }
    job.blocks[kind] = b
    job.order[#job.order + 1] = b
  end
  local n = b.n + 1
  b.n = n
  job.seq[#job.seq + 1] = b
  local i, cols = 0, b.cols
  while c do
    local e = find(line, ",", c + 1, true)
    local v = sub(line, c + 1, e and e - 1 or -1)
    i = i + 1
    local col = cols[i]
    if not col then col = {}; cols[i] = col end
    if i == 1 then
      local t = stepOf(v, 1)
      if t then v, job.prev = t - job.prev, t end   -- a number: a step; a string: as it is
    end
    col[#col + 1] = v
    c = e
  end
  b.w[n] = i
end

-- The values of one column (the time column: the steps already in it); ref: the values seen (seen[v] = index, n).
local function column(col, mode, ref, out)
  local d = mode ~= "t" and mode or nil
  local prev = 0
  for k = 1, #col do
    local v = col[k]
    local step
    if type(v) == "number" then
      step = v
    elseif d then
      local x = stepOf(v, d)
      if x then step, prev = x - prev, x end
    end
    if step then
      out[k] = int(step)
    else
      local f = byte(v)
      local esc = (f == 39 or f == 35 or (mode and find(v, "^%-?%d+$"))) and 1 or 0   -- ' and #
      local j = ref.seen[v]
      local r = j and ("#" .. (ref.n - j + 1))
      if r and #r < #v + esc then
        out[k] = r
      else
        if not j then ref.n = ref.n + 1; ref.seen[v] = ref.n end
        out[k] = esc == 1 and ("'" .. v) or v
      end
    end
  end
  return concat(out, ",", 1, #col)
end

-- The column's decimals: those of its first value written with decimals (nil when none, or more than 9).
local function modeOf(col)
  for k = 1, #col do
    local b = match(col[k], "^%-?%d+%.(%d+)$")
    if b and #col[k] <= NUM_MAX then return #b <= 9 and #b or nil end
  end
  return nil
end

local function finish(job)
  local order = job.order
  sort(order, function(a, b) return a.n > b.n or a.n == b.n and a.at < b.at end)
  local names, codes = {}, {}
  for i, b in ipairs(order) do names[i], b.code = b.kind, code(i - 1) end
  for i, b in ipairs(job.seq) do codes[i] = b.code end
  local lines = { job.json, concat(job.counts, ","), concat(names, ","), concat(codes) }
  local ref, out = { n = 0, seen = {} }, {}
  for _, b in ipairs(order) do
    local w, wmax, same = b.w, 0, true
    for k = 1, b.n do
      if w[k] > wmax then wmax = w[k] end
      if w[k] ~= w[1] then same = false end
    end
    lines[#lines + 1] = same and tostring(w[1]) or concat(w, ",")
    for i = 1, wmax do
      if i == 1 then
        lines[#lines + 1] = column(b.cols[1], "t", ref, out)
      else
        local d = modeOf(b.cols[i])
        lines[#lines + 1] = (d or "") .. "," .. column(b.cols[i], d, ref, out)
      end
    end
  end
  job.text, job.blocks, job.order, job.seq, job.recs = concat(lines, "\n"), nil, nil, nil, nil
  return true
end

-- One slice: up to n records (default K.DENSE_SLICE) split, or the columns written. True once job.text is made.
function Text.DenseStep(job, n)
  if job.text then return true end
  local recs = job.recs
  local left = n or Text.K.DENSE_SLICE
  while job.si <= #recs do
    local pos = job.pos
    if pos == 1 then   -- UTF-8 made well-formed, as the JSON would
      recs[job.si], job.prev, job.counts[job.si] = (DR.Json.FixUtf8(recs[job.si])), 0, 0
    end
    local s = recs[job.si]
    while left > 0 do
      local e = find(s, "\n", pos, true)
      split(job, sub(s, pos, e and e - 1 or -1))
      job.counts[job.si] = job.counts[job.si] + 1
      left = left - 1
      if not e then pos = nil break end
      pos = e + 1
    end
    if pos then job.pos = pos return false end
    job.si, job.pos = job.si + 1, 1
    if left <= 0 then return false end
  end
  return finish(job)
end

-- The LPD2 text of payload p (before deflate), in one go.
function Text.Dense(p)
  local job = Text.DenseJob(p)
  while not Text.DenseStep(job, 1e9) do end
  return job.text
end

-- Read ---------------------------------------------------------------------------------------------------------
local function bad(why) error({ dense = why }, 0) end

local function fields(line)
  local out, pos = {}, 1
  while true do
    local c = find(line, ",", pos, true)
    out[#out + 1] = sub(line, pos, c and c - 1 or -1)
    if not c then return out end
    pos = c + 1
  end
end

local function count(s)
  if not find(s, "^%d+$") or #s > 9 then bad("a count") end
  return tonumber(s)
end

-- One column's values read: d (decimals) steps down the column; time ("t") steps kept as numbers.
local function readColumn(vals, from, n, mode, ref)
  if #vals - from + 1 ~= n then bad("a column's length") end
  local out, prev = {}, 0
  for k = 1, n do
    local v = vals[from + k - 1]
    local f = byte(v)
    if f == 35 then
      local dist = find(v, "^#[1-9]%d*$") and #v <= 10 and tonumber(sub(v, 2))
      if not dist or dist > ref.n then bad("a reference") end
      out[k] = ref.list[ref.n - dist + 1]
    elseif mode and f ~= 39 and find(v, "^%-?%d+$") then
      if #v > NUM_MAX then bad("a step") end
      local x = tonumber(v)
      if mode == "t" then
        out[k] = x
      else
        prev = prev + x
        if abs(prev) >= STEP_MAX then bad("a step") end
        out[k] = decimal(prev, mode)
      end
    else
      if f == 39 then v = sub(v, 2) end
      if not ref.seen[v] then
        ref.n = ref.n + 1
        ref.seen[v], ref.list[ref.n] = true, v
      end
      out[k] = v
    end
  end
  return out
end

-- The records part of an LPD2 text (from the line after the JSON): the recs string of each session.
local function records(text, at)
  local lines, pos = {}, at
  while true do
    local e = find(text, "\n", pos, true)
    lines[#lines + 1] = sub(text, pos, e and e - 1 or -1)
    if not e then break end
    pos = e + 1
  end
  if #lines < 3 then bad("too few lines") end
  local counts, total = {}, 0
  if lines[1] ~= "" then
    for i, c in ipairs(fields(lines[1])) do counts[i] = count(c); total = total + counts[i] end
  end
  local names = total > 0 and fields(lines[2]) or {}
  local seq, s, v, i = {}, lines[3], 0, 1
  for k = 1, #s do
    local x = find(ALPHA, sub(s, k, k), 1, true)
    if not x then bad("a kind") end
    v = v * 32 + (x - 1) % 32
    if x <= 32 then
      if v >= #names then bad("a kind") end
      seq[i], i, v = v + 1, i + 1, 0
    elseif v > 1e6 then bad("a kind") end
  end
  if v ~= 0 or #seq ~= total then bad("the kinds") end
  local per = {}
  for _, k in ipairs(seq) do per[k] = (per[k] or 0) + 1 end
  local ref, li, blocks = { n = 0, seen = {}, list = {} }, 4, {}
  for k = 1, #names do
    local n = per[k] or 0
    local wl = lines[li]
    if not wl then bad("a kind's widths") end
    li = li + 1
    local w, wmax = {}, 0
    if find(wl, ",", 1, true) then
      w = fields(wl)
      if #w ~= n then bad("a kind's widths") end
      for r = 1, n do
        w[r] = count(w[r])
        if w[r] > wmax then wmax = w[r] end
      end
    else
      wmax = count(wl)
      for r = 1, n do w[r] = wmax end
    end
    local cols = {}
    for c = 1, wmax do
      local have = 0
      for r = 1, n do
        if w[r] >= c then have = have + 1 end
      end
      local vals = fields(lines[li] or bad("a column"))
      li = li + 1
      if c == 1 then
        cols[1] = readColumn(vals, 1, have, "t", ref)
      else
        local m = vals[1]
        if m ~= "" and not find(m, "^[1-9]$") then bad("a column's mode") end
        cols[c] = readColumn(vals, 2, have, m ~= "" and tonumber(m) or nil, ref)
      end
    end
    blocks[k] = { name = names[k], w = w, cols = cols, row = 0, at = {} }
  end
  if li ~= #lines + 1 then bad("lines after the records") end
  local out, r0 = {}, 0
  for si, c in ipairs(counts) do
    local buf, prev = {}, 0
    for r = r0 + 1, r0 + c do
      local b = blocks[seq[r]]
      b.row = b.row + 1
      local parts = { b.name }
      for col = 1, b.w[b.row] do
        local at = (b.at[col] or 0) + 1
        b.at[col] = at
        local v = b.cols[col][at]
        if col == 1 and type(v) == "number" then
          prev = prev + v
          if abs(prev) >= STEP_MAX then bad("a step") end
          v = decimal(prev, 1)
        end
        parts[col + 1] = v
      end
      buf[#buf + 1] = concat(parts, ",")
    end
    out[si], r0 = concat(buf, "\n"), r0 + c
  end
  return out
end

-- The payload of an LPD2 text (Text.Dense's inverse), or nil and the reason.
function Text.Undense(text)
  local e = find(text, "\n", 1, true)
  if not e then return nil, "no records" end
  local p = DR.Json.Decode(sub(text, 1, e - 1))
  if p == nil then return nil, "the JSON" end
  local ok, recs = pcall(records, text, e + 1)
  if not ok then return nil, type(recs) == "table" and recs.dense or tostring(recs) end
  local ss = type(p) == "table" and p.sessions or nil
  if type(ss) ~= "table" and #recs == 0 then return p end
  if type(ss) ~= "table" or #ss ~= #recs then return nil, "the sessions" end
  for i, s in ipairs(ss) do
    if type(s) ~= "table" then return nil, "the sessions" end
    s.recs = recs[i]
  end
  return p
end
