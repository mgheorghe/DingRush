-- Text: the copy-and-paste strings between the addon and the website (#341, docs/WEBSITE.md): LPS1 (settings), LPD1
-- and LPD2 (play data), LPW1 (world facts, #268). A string is "<kind>:<adler32>:<body>" (or in parts); body = print
-- encoded raw deflate of the JSON (LPD2: text/Columns.lua's text), the checksum the Adler-32 of that text in hex.
local _, DR = ...

local Text = DR.Text or {}
DR.Text = Text

local type, tostring, tonumber, ipairs, pcall, select = type, tostring, tonumber, ipairs, pcall, select
local format, sub, find, gmatch = string.format, string.sub, string.find, string.gmatch
local concat, ceil = table.concat, math.ceil

-- The kinds this addon reads and writes, with their format version (the digit after the letters).
Text.KINDS = { LPS1 = "settings", LPD1 = "data", LPD2 = "data", LPW1 = "world", LPR1 = "report" }
Text.DATA_KIND = "LPD2"   -- the play-data kind the addon makes (#458: about 1.6 times the records a character)
-- The play-data export's limits (#458; registered in TunablesReg2.lua).
Text.K = {
  MAX_RECORDS = 12000,  -- records in one export: deflated in about the time 6,000 took as LPD1 (docs/WEBSITE.md)
  DENSE_SLICE = 4000,   -- LPD2 records put in columns a frame
}
-- The longest string one edit box gets (#342 shows the parts); a format limit, not a tuning value.
Text.PART_MAX = 100000
Text.LEVEL = 5          -- LibDeflate level: 4 Dec session 74.9 KB in 0.12 s (Lua 5.1, this PC); 9 is 74.0 KB in 0.24 s
-- An LPS1 is a few hundred characters: a longer body is refused before it is unpacked, a bigger JSON after (LibDeflate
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

-- Adler-32 of s as 8 lower-case hex digits.
function Text.Checksum(s)
  local L = lib()
  return L and format("%08x", L:Adler32(s)) or nil
end

-- The strings of value as kind ("LPS1", "LPD1", "LPD2"): one, or n parts of at most partMax (default PART_MAX)
-- characters. Returns the list of strings and the packed text's length; nil and an error code without LibDeflate.
function Text.Pack(kind, value, partMax)
  if not lib() then return nil, "lib" end
  assert(Text.KINDS[kind], "unknown text kind " .. tostring(kind))
  return Text.PackJson(kind, kind == "LPD2" and Text.Dense(value) or DR.Json.Encode(value), partMax)
end

-- The tag a kind is written with (#764): DR*, but LPS1 stays (older addons read the settings strings) until the cut-off.
function Text.Tag(kind)
  return kind == "LPS1" and kind or "DR" .. sub(kind, 3)
end

-- Pack's second half, from the text to deflate: the JSON, or Text.Dense's for an LPD2 (the Data page builds and
-- compresses in separate frames, #342).
function Text.PackJson(kind, json, partMax)
  local L = lib()
  if not L then return nil, "lib" end
  assert(Text.KINDS[kind], "unknown text kind " .. tostring(kind))
  local sum = format("%08x", L:Adler32(json))
  local body = L:EncodeForPrint(L:CompressDeflate(json, { level = Text.LEVEL }))
  partMax = partMax or Text.PART_MAX
  local head = Text.Tag(kind) .. ":" .. sum .. ":"
  if #head + #body <= partMax then return { head .. body }, #json end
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
      return out, #json
    end
    n = need
  end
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
    if (pre ~= "LP" and pre ~= "DR") or #ver > 9 then return err("prefix") end   -- DR* = the renamed tags (#752); a kind stays LP*
    local kd = "LP" .. k .. ver
    if not Text.KINDS[kd] then
      return err(Text.KINDS["LP" .. k .. "1"] and tonumber(ver) > 1 and "newer" or "prefix")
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
  local settings = kind == "LPS1"
  if settings and #body > Text.SETTINGS_BODY_MAX then return err("size") end
  local raw = L:DecodeForPrint(body)
  if not raw then return err("print") end
  local okI, json, rest = pcall(L.DecompressDeflate, L, raw)
  if not okI or type(json) ~= "string" or rest ~= 0 then return err("inflate") end   -- bytes after the stream too
  if settings and #json > Text.SETTINGS_JSON_MAX then return err("size") end
  if format("%08x", L:Adler32(json)) ~= sum:lower() then return err("checksum") end
  if select(2, DR.Json.FixUtf8(json)) > 0 then return err("json") end
  local v
  if kind == "LPD2" then v = Text.Undense(json) else v = DR.Json.Decode(json) end
  if v == nil then return err("json") end
  return v, kind
end

-- Is s (trimmed) one of our strings? (a quick test for a paste box: no decoding)
function Text.Looks(s)
  return type(s) == "string" and (find(s, "^%s*LP%u%d+:%x%x%x%x%x%x%x%x:") ~= nil or find(s, "^%s*DR%u%d+:%x%x%x%x%x%x%x%x:") ~= nil)
end
