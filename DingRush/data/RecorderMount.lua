-- Recorder, mount factor: what Nav:MountFactor answered and what said so, at login and on change (record mf: #1434).
local _, DR = ...
local Rec = DR.Recorder._.Rec
local format = string.format
local last -- the newest mf of this login

local function line(f, src, what) return format("mount: x%s from %s%s", f, src, what and format(" (%s)", what) or "") end

function DR:MountNote(f, src, what, rank)
  if not self.session then return end
  local key = format("%s,%s,%s,%s", f, src, tostring(what), tostring(rank))
  if key == last then return end
  last = key
  Rec("mf", UnitLevel("player"), f, src, what, rank)
  self:Debug(line(f, src, what))
end

local function read()
  if not (DR.session and DR.Nav and DR.Nav.MountFactor) then return end
  DR.Nav.mountF = nil
  DR.Nav:MountFactor()
end

function DR:MountLogin() last = nil; read() end

-- /dr debug turned on: the factor now
function DR:MountLine()
  local f, src = self.Nav:MountFactor()
  local c = self.Nav.mountF
  self:Debug(line(f, src, c and c.what))
end

DR:On("SKILL_LINES_CHANGED", read)
DR:On("LEARNED_SPELL_IN_TAB", read)
