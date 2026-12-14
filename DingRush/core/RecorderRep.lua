-- Recorder, reputation: standings at login (rp) and each change (rq) (docs/RECORDS.md, tools/ingest_records.py).
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local tonumber, tostring = tonumber, tostring
local K = Recorder.K
K.REP_DEBOUNCE = 2 -- s after UPDATE_FACTION before the standings are read (a kill can fire several)

local last, pending = nil, false -- key -> { standing, value } of the last read

local function clean(s) return (tostring(s):gsub("[:;,]", " ")) end

-- Every faction with a standing: { key = id or name, standing, value }; a collapsed header is opened to read, then closed.
local function read()
  if type(GetNumFactions) ~= "function" or type(GetFactionInfo) ~= "function" then return nil end
  local out, order, opened = {}, {}, {}
  local i = 1
  while i <= (GetNumFactions() or 0) and i < 200 do
    local name, _, standing, _, _, value, _, _, isHeader, collapsed, hasRep, _, _, id = GetFactionInfo(i)
    if isHeader and collapsed and ExpandFactionHeader then
      ExpandFactionHeader(i); opened[name] = true
    end
    if name and (not isHeader or hasRep) and tonumber(standing) and tonumber(value) and tonumber(value) ~= 0 then
      local key = tonumber(id) and tostring(id) or clean(name)
      out[key] = { tonumber(standing), tonumber(value) }
      order[#order + 1] = key
    end
    i = i + 1
  end
  if CollapseFactionHeader then
    for j = (GetNumFactions() or 0), 1, -1 do
      local name, _, _, _, _, _, _, _, isHeader, collapsed = GetFactionInfo(j)
      if isHeader and not collapsed and opened[name] then CollapseFactionHeader(j) end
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
    for _, k in ipairs(order) do parts[#parts + 1] = k .. ":" .. cur[k][1] .. ":" .. cur[k][2] end
    if #parts > 0 then Rec("rp", lvl, why, table.concat(parts, ";")) end
    return #parts > 0
  end
  local n = 0
  for _, k in ipairs(order) do
    local was = last[k]
    if not was or was[2] ~= cur[k][2] then
      n = n + 1
      Rec("rq", lvl, k, cur[k][1], cur[k][2], cur[k][2] - (was and was[2] or 0))
    end
  end
  last = cur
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
