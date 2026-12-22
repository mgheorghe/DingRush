-- Text: the copy-and-paste strings between the addon and the website (#341, docs/WEBSITE.md): DRS1, DRD1/DRD2,
-- DRW1, DRR1 and DRP1 (plan codes, #857). A string is "<kind>:<adler32>:<body>" (or in parts); body = print encoded
-- raw deflate of the JSON (DRD2: data/text/Columns.lua's text), the checksum the Adler-32 of that text in hex.
local _, DR = ...

local Text = DR.Text or {}
DR.Text = Text

local type, tostring, tonumber, ipairs, pcall, select = type, tostring, tonumber, ipairs, pcall, select
local format, sub, find, gmatch, byte = string.format, string.sub, string.find, string.gmatch, string.byte
local concat, ceil = table.concat, math.ceil

-- The kinds this addon reads and writes, with their format version (the digit after the letters).
Text.KINDS = { DRS1 = "settings", DRD1 = "data", DRD2 = "data", DRW1 = "world", DRR1 = "report", DRP1 = "plan" }
Text.DATA_KIND = "DRD2"   -- the play-data kind the addon makes (#458: about 1.6 times the records a character)
-- The play-data export's limits (#458; registered in TunablesReg2.lua).
Text.K = {
  MAX_RECORDS = 12000,  -- records in one export: deflated in about the time 6,000 took as DRD1 (docs/WEBSITE.md)
  DENSE_SLICE = 4000,   -- DRD2 records put in columns a frame
}
-- The default part length of Pack (settings, world texts); the play-data export is one string (#828: a single-line
-- box takes megabytes in this client, as QuestieTrace's export shows). A format limit, not a tuning value.
Text.PART_MAX = 100000
Text.PRINT_CHUNK = 30000  -- bytes EncodeForPrint takes a frame: a multiple of 3, so the pieces join to one text
Text.LEVEL = 5          -- LibDeflate level: 4 Dec session 74.9 KB in 0.12 s (Lua 5.1, this PC); 9 is 74.0 KB in 0.24 s
-- A DRS1 is a few hundred characters: a longer body is refused before it is unpacked, a bigger JSON after (LibDeflate
-- cannot stop part way), so a pasted text cannot make the game unpack megabytes.
Text.SETTINGS_BODY_MAX = 4096
Text.SETTINGS_JSON_MAX = 65536

local MESSAGES = {
  empty = "the text is empty",
  prefix = "this is not a DingRush text",
  newer = "this text was made by a newer version of DingRush or the site: update the addon",
  kind = "this is a different kind of DingRush text",
  parts = "the parts do not belong together",
  missing = "a part is missing",
  print = "the text is damaged (a character was lost or changed)",
  inflate = "the text is damaged (it does not unpack)",
  checksum = "the text is damaged (the checksum does not match)",
  json = "the text is damaged (its contents do not read)",
  size = "this is too long for a settings text",
  lib = "LibDeflate is not loaded",
}
Text.MESSAGES = MESSAGES

local function lib()
  local L = DR.LibDeflate
  if not L and type(LibStub) == "table" and LibStub.GetLibrary then
    L = LibStub:GetLibrary("LibDeflate", true)   -- another addon registered it first (libs/LibDeflate.lua returned early)
  end
  return L
end
Text.Lib = lib

-- Adler-32 of s as 8 lower-case hex digits.
function Text.Checksum(s)
  local L = lib()
  return L and format("%08x", L:Adler32(s)) or nil
end

-- The strings of value as kind ("DRS1", "DRD1", "DRD2"): one, or n parts of at most partMax (default PART_MAX,
-- false: one string) characters. Returns the list of strings and the packed text's length; nil and an error code without LibDeflate.
function Text.Pack(kind, value, partMax)
  if not lib() then return nil, "lib" end
  assert(Text.KINDS[kind], "unknown text kind " .. tostring(kind))
  return Text.PackJson(kind, kind == "DRD2" and Text.Dense(value) or DR.Json.Encode(value), partMax)
end

-- The client's own deflate (#828: C_EncodingUtil in C): the function, method and level; nil where it is missing.
function Text.Native()
  local C, E = _G.C_EncodingUtil, _G.Enum
  local m = type(E) == "table" and type(E.CompressionMethod) == "table" and E.CompressionMethod.Deflate
  if type(C) ~= "table" or type(C.CompressString) ~= "function" or m == nil then return nil end
  return C.CompressString, m, type(E.CompressionLevel) == "table" and E.CompressionLevel.Default or nil
end

-- Raw deflate from the native result: a zlib wrapper (header, and sum as its trailer) is cut off; nil for gzip.
function Text.Unwrap(raw, sum)
  local a, b = byte(raw, 1, 2)
  if a == 0x1f and b == 0x8b then return nil end
  if #raw < 7 or a ~= 0x78 or (a * 256 + b) % 31 ~= 0 then return raw end
  if format("%02x%02x%02x%02x", byte(raw, -4, -1)) ~= sum then return raw end
  return sub(raw, 3, -5)
end

-- The raw deflate of text (sum: its Adler-32 in hex) and how it was made: "native", else "lib" (LibDeflate).
function Text.Deflate(text, sum)
  local fn, m, lv = Text.Native()
  if fn then
    local ok, raw = pcall(fn, text, m, lv)
    raw = ok and type(raw) == "string" and raw ~= "" and Text.Unwrap(raw, sum) or nil
    if raw then return raw, "native" end
  end
  return lib():CompressDeflate(text, { level = Text.LEVEL }), "lib"
end

-- EncodeForPrint a chunk a call (#828): job = PrintJob(raw); PrintStep(job) is true once job.text is the whole.
function Text.PrintJob(raw) return { raw = raw, at = 1, out = {} } end
function Text.PrintStep(job)
  local last = job.at + Text.PRINT_CHUNK - 1
  job.out[#job.out + 1] = lib():EncodeForPrint(sub(job.raw, job.at, last))
  job.at = last + 1
  if job.at <= #job.raw then return false end
  job.text, job.out = concat(job.out), nil
  return true
end

-- The strings of a print-encoded body: one, or parts of at most partMax characters (false: one string always).
function Text.Frame(kind, sum, body, partMax)
  if partMax == nil then partMax = Text.PART_MAX end
  local head = kind .. ":" .. sum .. ":"
  if not partMax or #head + #body <= partMax then return { head .. body } end
  -- the part header grows with n: size the pieces for the longest header ("i/n:" with both at n's width)
  local n = ceil(#body / (partMax - #head - 4))
  while true do
    local per = partMax - #head - 2 * #tostring(n) - 2
    if per < 1 then error("Text.Pack: partMax too small") end
    local need = ceil(#body / per)
    if need <= n then
      local out = {}
      for i = 1, need do
        out[i] = head .. i .. "/" .. need .. ":" .. sub(body, (i - 1) * per + 1, i * per)
      end
      return out
    end
    n = need
  end
end

-- Pack's second half, from the text to deflate: the JSON, or Text.Dense's for a DRD2. Returns the strings, the
-- text's length and the deflate used ("native" or "lib").
function Text.PackJson(kind, json, partMax)
  local L = lib()
  if not L then return nil, "lib" end
  assert(Text.KINDS[kind], "unknown text kind " .. tostring(kind))
  local sum = format("%08x", L:Adler32(json))
  local raw, how = Text.Deflate(json, sum)
  return Text.Frame(kind, sum, L:EncodeForPrint(raw), partMax), #json, how
end

-- Split a pasted text (one string, several separated by spaces or new lines, or a list) into its strings.
local function tokens(input)
  local out = {}
  if type(input) == "table" then
    for _, s in ipairs(input) do
      for w in gmatch(tostring(s), "%S+") do out[#out + 1] = w end
    end
  elseif type(input) == "string" then
    for w in gmatch(input, "%S+") do out[#out + 1] = w end
  end
  return out
end

local function err(code)
  return nil, code, MESSAGES[code] or code
end

-- The value of a pasted text (a string, or the list of its parts in any order) and its kind:
-- value, kind; or nil, error code, message. expect (a kind, a set {[kind] = true} or nil) refuses any other kind.
function Text.Unpack(input, expect)
  local L = lib()
  if not L then return err("lib") end
  local toks = tokens(input)
  if #toks == 0 then return err("empty") end
  local kind, sum, n, pieces, have = nil, nil, nil, {}, 0
  for _, t in ipairs(toks) do
    local pre, k, ver, s, rest = t:match("^(%u%u)(%u)(%d+):(%x%x%x%x%x%x%x%x):(.+)$")
    if pre ~= "DR" or #ver > 9 then return err("prefix") end
    local kd = "DR" .. k .. ver
    if not Text.KINDS[kd] then
      return err(Text.KINDS["DR" .. k .. "1"] and tonumber(ver) > 1 and "newer" or "prefix")
    end
    if expect and kd ~= expect and not (type(expect) == "table" and expect[kd]) then return err("kind") end
    local i, of, piece = rest:match("^(%d+)/(%d+):(.+)$")
    if not i or #i > 9 or #of > 9 then i, of, piece = nil, nil, nil end   -- not a part header: all body
    i, of = tonumber(i) or 1, tonumber(of) or 1
    piece = piece or rest
    if kind and (kd ~= kind or s ~= sum or of ~= n) then return err("parts") end
    if i < 1 or i > of then return err("parts") end
    kind, sum, n = kd, s, of
    if not pieces[i] then have = have + 1 end
    pieces[i] = piece
  end
  if have ~= n then return err("missing") end
  local body = concat(pieces, "", 1, n)
  local settings = kind == "DRS1"
  if settings and #body > Text.SETTINGS_BODY_MAX then return err("size") end
  local raw = L:DecodeForPrint(body)
  if not raw then return err("print") end
  local okI, json, rest = pcall(L.DecompressDeflate, L, raw)
  if not okI or type(json) ~= "string" or rest ~= 0 then return err("inflate") end   -- bytes after the stream too
  if settings and #json > Text.SETTINGS_JSON_MAX then return err("size") end
  if format("%08x", L:Adler32(json)) ~= sum:lower() then return err("checksum") end
  if select(2, DR.Json.FixUtf8(json)) > 0 then return err("json") end
  local v
  if kind == "DRD2" then v = Text.Undense(json) else v = DR.Json.Decode(json) end
  if v == nil then return err("json") end
  return v, kind
end

-- Is s (trimmed) one of our strings? (a quick test for a paste box: no decoding)
function Text.Looks(s)
  return type(s) == "string" and find(s, "^%s*DR%u%d+:%x%x%x%x%x%x%x%x:") ~= nil
end
