-- Json: Lua tables to JSON text and back (docs/WEBSITE.md). Encode: keys sorted, an empty table is [], keys 1..n an array, NaN
-- and infinities null, U+FFFD for ill-formed UTF-8. Decode: null reads as nil, an integer-looking key as a number, numbers
-- strictly (no 01, 1. or .5); never throws: nil and a reason on bad text.
local _, DR = ...

local Json = {}
DR.Json = Json

local type, pairs, ipairs, tostring, tonumber, error, pcall = type, pairs, ipairs, tostring, tonumber, error, pcall
local format, byte, char, sub, find, gsub = string.format, string.byte, string.char, string.sub, string.find,
  string.gsub
local concat, sort = table.concat, table.sort
local floor, huge = math.floor, math.huge

Json.MAX_DEPTH = 64     -- deeper nesting is refused (a pasted string is untrusted)

local ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r",
  ["\t"] = "\\t" }
local function escChar(c)
  return ESC[c] or format("\\u%04x", byte(c))
end

local FFFD = "\239\191\189"
-- s with each ill-formed UTF-8 sequence (its maximal subpart, as Python and the WHATWG decoder count it) replaced by
-- U+FFFD, and the number replaced.
local function fixUtf8(s)
  if not find(s, "[\128-\255]") then return s, 0 end
  local out, n, i, from = {}, 0, 1, 1
  while true do
    local j = find(s, "[\128-\255]", i)
    if not j then break end
    local b = byte(s, j)
    local need, lo, hi = 0, 0x80, 0xBF
    if b >= 0xC2 and b <= 0xDF then need = 1
    elseif b == 0xE0 then need, lo = 2, 0xA0
    elseif b >= 0xE1 and b <= 0xEF then need, hi = 2, b == 0xED and 0x9F or 0xBF
    elseif b == 0xF0 then need, lo = 3, 0x90
    elseif b >= 0xF1 and b <= 0xF3 then need = 3
    elseif b == 0xF4 then need, hi = 3, 0x8F end
    local k, ok = j + 1, need > 0
    for m = 1, need do
      local c = byte(s, k)
      if not c or c < (m == 1 and lo or 0x80) or c > (m == 1 and hi or 0xBF) then ok = false; break end
      k = k + 1
    end
    if not ok then
      out[#out + 1] = sub(s, from, j - 1)
      out[#out + 1] = FFFD
      n, from = n + 1, k
    end
    i = k
  end
  if n == 0 then return s, 0 end
  out[#out + 1] = sub(s, from)
  return concat(out), n
end
Json.FixUtf8 = fixUtf8

-- A string's JSON text between its quotes.
local function escape(v)
  return (gsub((fixUtf8(v)), '[%c"\\]', escChar))
end
Json.Escape = escape

local function quote(v)
  return '"' .. escape(v) .. '"'
end

-- A value Encode writes as the JSON text given, unchanged (#477: the upload's cached records).
local RAW = {}
function Json.Raw(text) return { [RAW] = text } end

local function numText(v)
  if v ~= v or v == huge or v == -huge then return "null" end
  if v == floor(v) and v > -2 ^ 53 and v < 2 ^ 53 then
    if v == 0 then return "0" end
    return format("%.0f", v)      -- not %d: the game's Lua 5.1 %d is 32-bit on Windows
  end
  local s = format("%.14g", v)
  if tonumber(s) ~= v then s = format("%.17g", v) end
  return s
end

-- The keys of t as strings, sorted, and whether t is an array (keys exactly 1..n, n > 0).
local function keysOf(t)
  local n, ks, maxi = 0, {}, 0
  for k in pairs(t) do
    n = n + 1
    local tk = type(k)
    if tk == "number" then
      if k > 0 and k == floor(k) and k > maxi then maxi = k end
      ks[#ks + 1] = numText(k)
    elseif tk == "string" then
      ks[#ks + 1] = k
    end
  end
  if n > 0 and maxi == n and #ks == n then return nil, n end
  sort(ks)
  return ks, n
end

local encodeInto
encodeInto = function(v, buf, depth)
  local tv = type(v)
  if tv == "string" then
    buf[#buf + 1] = quote(v)
  elseif tv == "number" then
    buf[#buf + 1] = numText(v)
  elseif tv == "boolean" then
    buf[#buf + 1] = v and "true" or "false"
  elseif tv == "table" and v[RAW] then
    buf[#buf + 1] = v[RAW]
  elseif tv == "table" then
    if depth > Json.MAX_DEPTH then error("json: nested deeper than " .. Json.MAX_DEPTH) end
    local ks, n = keysOf(v)
    if n == 0 then
      buf[#buf + 1] = "[]"
    elseif not ks then
      buf[#buf + 1] = "["
      for i = 1, n do
        if i > 1 then buf[#buf + 1] = "," end
        encodeInto(v[i], buf, depth + 1)
      end
      buf[#buf + 1] = "]"
    else
      buf[#buf + 1] = "{"
      local first = true
      for _, k in ipairs(ks) do
        local val = v[k]
        if val == nil then val = v[tonumber(k)] end
        if not first then buf[#buf + 1] = "," end
        first = false
        buf[#buf + 1] = quote(k) .. ":"
        encodeInto(val, buf, depth + 1)
      end
      buf[#buf + 1] = "}"
    end
  else
    buf[#buf + 1] = "null"      -- functions, userdata, nil
  end
end

-- The JSON text of v. Throws only past MAX_DEPTH (a cycle ends there too).
function Json.Encode(v)
  local buf = {}
  encodeInto(v, buf, 0)
  return concat(buf)
end

---------------------------------------------------------------------------- decode
local function utf8(cp)
  if cp < 0x80 then return char(cp) end
  if cp < 0x800 then return char(0xC0 + floor(cp / 64), 0x80 + cp % 64) end
  if cp < 0x10000 then
    return char(0xE0 + floor(cp / 4096), 0x80 + floor(cp / 64) % 64, 0x80 + cp % 64)
  end
  return char(0xF0 + floor(cp / 262144), 0x80 + floor(cp / 4096) % 64, 0x80 + floor(cp / 64) % 64, 0x80 + cp % 64)
end

local UNESC = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

local function fail(why, pos)
  error({ json = why .. " at " .. pos }, 0)
end

local function skip(s, i)
  return (find(s, "[^ \t\r\n]", i)) or #s + 1
end

-- JSON's control characters are 0-31 only (DEL is text); a Lua 5.1 pattern cannot hold a zero byte.
local CTRL = _VERSION == "Lua 5.1" and '[%z\1-\31"\\]' or '[\0-\31"\\]'

local function readString(s, i)   -- i is after the opening quote
  local parts, from = {}, i
  while true do
    local j = find(s, CTRL, from)
    if not j then fail("unterminated string", i) end
    local c = sub(s, j, j)
    if c == '"' then
      parts[#parts + 1] = sub(s, from, j - 1)
      return concat(parts), j + 1
    elseif c ~= "\\" then
      fail("control character in string", j)
    end
    parts[#parts + 1] = sub(s, from, j - 1)
    local e = sub(s, j + 1, j + 1)
    if e == "u" then
      local hex = sub(s, j + 2, j + 5)
      local cp = #hex == 4 and find(hex, "^%x%x%x%x$") and tonumber(hex, 16)
      if not cp then fail("bad \\u escape", j) end
      local nextAt = j + 6
      if cp >= 0xD800 and cp <= 0xDBFF and sub(s, j + 6, j + 7) == "\\u" then
        local lo = tonumber(sub(s, j + 8, j + 11), 16)
        if lo and lo >= 0xDC00 and lo <= 0xDFFF then
          cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00)
          nextAt = j + 12
        end
      end
      if cp >= 0xD800 and cp <= 0xDFFF then cp = 0xFFFD end   -- a lone surrogate, as the browser reads it
      parts[#parts + 1] = utf8(cp)
      from = nextAt
    elseif UNESC[e] then
      parts[#parts + 1] = UNESC[e]
      from = j + 2
    else
      fail("bad escape", j)
    end
  end
end

local function objectKey(k)
  if find(k, "^%-?[1-9]%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?$") or k == "0" then return tonumber(k) end
  return k
end

local readValue
readValue = function(s, i, depth)
  i = skip(s, i)
  local c = sub(s, i, i)
  if c == "{" or c == "[" then
    if depth >= Json.MAX_DEPTH then fail("nested too deep", i) end
    local t, close = {}, c == "{" and "}" or "]"
    i = skip(s, i + 1)
    if sub(s, i, i) == close then return t, i + 1 end
    local n = 0
    while true do
      if c == "{" then
        if sub(s, i, i) ~= '"' then fail("object key expected", i) end
        local k
        k, i = readString(s, i + 1)
        i = skip(s, i)
        if sub(s, i, i) ~= ":" then fail("':' expected", i) end
        local v
        v, i = readValue(s, i + 1, depth + 1)
        t[objectKey(k)] = v
      else
        local v
        v, i = readValue(s, i, depth + 1)
        n = n + 1
        t[n] = v
      end
      i = skip(s, i)
      local d = sub(s, i, i)
      if d == close then return t, i + 1 end
      if d ~= "," then fail("',' or '" .. close .. "' expected", i) end
      i = skip(s, i + 1)
    end
  elseif c == '"' then
    return readString(s, i + 1)
  elseif c == "t" and sub(s, i, i + 3) == "true" then
    return true, i + 4
  elseif c == "f" and sub(s, i, i + 4) == "false" then
    return false, i + 5
  elseif c == "n" and sub(s, i, i + 3) == "null" then
    return nil, i + 4
  end
  local a, b = find(s, "^-?%d+", i)
  if not a then fail("value expected", i) end
  if find(s, "^-?0%d", a) then fail("leading zero", i) end
  local _, f = find(s, "^%.%d+", b + 1)
  b = f or b
  _, f = find(s, "^[eE][-+]?%d+", b + 1)
  b = f or b
  return tonumber(sub(s, a, b)), b + 1
end

-- The value of JSON text s, or nil and the reason ("json: ... at <pos>").
function Json.Decode(s)
  if type(s) ~= "string" then return nil, "json: not a string" end
  local ok, v, i = pcall(readValue, s, 1, 0)
  if not ok then
    return nil, type(v) == "table" and ("json: " .. tostring(v.json)) or ("json: " .. tostring(v))
  end
  if skip(s, i) <= #s then return nil, "json: text after the value at " .. i end
  return v
end
