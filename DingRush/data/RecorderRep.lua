-- Recorder, reputation: standings at login (rp) and each change (rq) (docs/RECORDS.md, tools/ingest_records.py);
-- the current standings per character in DingRushLog.rep (#841).
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local tonumber, tostring, type = tonumber, tostring, type
local K = Recorder.K
K.REP_DEBOUNCE = 2 -- s after UPDATE_FACTION before the standings are read (a kill can fire several)

local last, pending = nil, false -- key -> { standing, value } of the last read

local function clean(s) return (tostring(s):gsub("[:;,]", " ")) end

-- The faction list API: C_Reputation (the 1.60 client, #841), else the old globals. -> backend or nil
local function api()
  local C = type(C_Reputation) == "table" and C_Reputation
  if C and type(C.GetNumFactions) == "function" and type(C.GetFactionDataByIndex) == "function" then
    return { name = "C_Reputation", n = C.GetNumFactions, row = function(i)
      local d = C.GetFactionDataByIndex(i)
      if type(d) ~= "table" then return nil end
      return d.name, d.reaction, d.currentReactionThreshold, d.nextReactionThreshold, d.currentStanding, d.isHeader,
        d.isCollapsed, d.isHeaderWithRep, d.factionID
    end, expand = C.ExpandFactionHeader or ExpandFactionHeader, collapse = C.CollapseFactionHeader or CollapseFactionHeader }
  end
  if type(GetNumFactions) == "function" and type(GetFactionInfo) == "function" then
    return { name = "GetFactionInfo", n = GetNumFactions, row = function(i)
      local name, _, standing, lo, hi, value, _, _, isHeader, collapsed, hasRep, _, _, id = GetFactionInfo(i)
      return name, standing, lo, hi, value, isHeader, collapsed, hasRep, id
    end, expand = ExpandFactionHeader, collapse = CollapseFactionHeader }
  end
  return nil
end
DR.RepApi = function() local A = api(); return A and A.name or nil end

-- Every faction with a standing: rows { key, id, name, standing, value, min, max }; a collapsed header is opened to
-- read, then closed. -> rows, the API's name; or nil
function DR.RepRows()
  local A = api()
  if not A then return nil end
  local rows, opened = {}, {}
  local i = 1
  while i <= (A.n() or 0) and i < 200 do
    local name, standing, lo, hi, value, isHeader, collapsed, hasRep, id = A.row(i)
    if isHeader and collapsed and A.expand then
      A.expand(i); opened[name or i] = true
    end
    if name and (not isHeader or hasRep) and tonumber(standing) then
      rows[#rows + 1] = { key = tonumber(id) and tostring(id) or clean(name), id = tonumber(id), name = name,
        standing = tonumber(standing), value = tonumber(value) or 0, min = tonumber(lo), max = tonumber(hi) }
    end
    i = i + 1
  end
  if A.collapse and next(opened) then
    for j = (A.n() or 0), 1, -1 do
      local name, _, _, _, _, isHeader, collapsed = A.row(j)
      if isHeader and not collapsed and opened[name or j] then A.collapse(j) end
    end
  end
  return rows, A.name
end

-- The standings kept per character: DingRushLog.rep = { t, api, f = { [key] = { name, standing, value, min, max } } }
local function keep(rows, apiName)
  if type(DingRushLog) ~= "table" then return end
  local f = {}
  for _, r in ipairs(rows) do f[r.key] = { r.name, r.standing, r.value, r.min, r.max } end
  DingRushLog.rep = { t = time(), api = apiName, f = f }
end

local function read()
  local rows, apiName = DR.RepRows()
  if not rows then return nil end
  keep(rows, apiName)
  local out, order = {}, {}
  for _, r in ipairs(rows) do
    if not out[r.key] then
      out[r.key] = { r.standing, r.value }
      order[#order + 1] = r.key
    end
  end
  table.sort(order)
  return out, order
end

-- rp (all standings) when none was written yet; later, one rq per faction whose value differs from the last read.
function DR:RepSnapshot(why)
  local cur, order = read()
  if not cur then return false end
  local lvl = UnitLevel("player")
  if not last then
    last = cur
    local parts = {}
    for _, k in ipairs(order) do
      if cur[k][2] ~= 0 then parts[#parts + 1] = k .. ":" .. cur[k][1] .. ":" .. cur[k][2] end
    end
    if #parts > 0 then Rec("rp", lvl, why, table.concat(parts, ";")) end
    return #parts > 0
  end
  local n = 0
  for _, k in ipairs(order) do
    local was = last[k]
    local v = cur[k][2]
    if was and was[2] ~= v or not was and v ~= 0 then
      n = n + 1
      -- a faction listed for the first time starts at 0, or below it (Timbermaw): then its gain can't be told
      Rec("rq", lvl, k, cur[k][1], v, was and v - was[2] or v > 0 and v or "")
    end
  end
  last = cur
  if DR.Rep and DR.Rep.OnChange then DR.Rep.OnChange() end -- a /dr rep target
  return n > 0
end

function DR.RepReset() last, pending = nil, false end

local function later()
  if pending or not last then return end
  pending = true
  C_Timer.After(K.REP_DEBOUNCE, DR.Safe("reputation", function()
    pending = false
    DR:RepSnapshot("change")
  end))
end
DR.RepQueue = later
DR:On("UPDATE_FACTION", later)
