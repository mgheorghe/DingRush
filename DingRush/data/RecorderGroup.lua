-- Recorder, group make-up: the other party members as class:level:role, never names or GUIDs (record gp: #499).
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local Plain, pcall, type = DR.Plain, pcall, type
local K = Recorder.K
K.GROUP_DEBOUNCE = 2 -- s after a change before the party is read

local SOLO = ",0"
local last, due = SOLO, nil

local function read(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b = pcall(fn, ...)
  if ok then return Plain(a), Plain(b) end
end

-- Writes gp when the members or the leader flag changed; raids are left out.
function DR:GroupSnapshot()
  if read(IsInRaid) then return false end
  local list, leader = {}, 0
  for k = 1, 4 do
    local u = "party" .. k
    if read(UnitExists, u) then
      local _, class = read(UnitClass, u)
      local level = read(UnitLevel, u)
      local role = read(UnitGroupRolesAssigned, u)
      list[#list + 1] = (class or "") .. ":" .. (type(level) == "number" and level > 0 and level or "") .. ":" ..
        (role and role ~= "NONE" and role or "")
      if read(UnitIsGroupLeader, u) then leader = 1 end
    end
  end
  table.sort(list) -- so a member cannot be followed by position across groups
  local members = table.concat(list, ";")
  local key = members .. "," .. leader
  if key == last then return false end
  last = key
  Rec("gp", members, leader)
  return true
end

local function queue()
  local now = GetTime()
  if due and now < due + K.GROUP_DEBOUNCE then return end -- a timer that never ran does not block later reads
  due = now + K.GROUP_DEBOUNCE
  C_Timer.After(K.GROUP_DEBOUNCE, DR.Safe("group make-up", function()
    due = nil
    DR:GroupSnapshot()
  end))
end
DR.GroupQueue = queue
function DR.GroupReset() last, due = SOLO, nil end -- a new session starts as solo

for _, ev in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_ROLES_ASSIGNED", "PARTY_LEADER_CHANGED" }) do DR:On(ev, queue) end
DR:On("UNIT_LEVEL", function(_, unit)
  unit = Plain(unit)
  if type(unit) == "string" and unit:match("^party%d$") then queue() end
end)
