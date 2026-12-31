-- Fix the minimap route by hand (#1090): inside a dungeon, with Alt held over the minimap, the wheel slides your place
-- along the route and a drag moves the dotted line onto the corridor (your place moves by the same yards, the other way).
-- Both are fixes of source "you"; without Alt the minimap keeps its wheel and its clicks.
local DR = DingRush
local D = DR.Dungeon
local Pos, Mini = D.Pos, D.Mini
local K = Mini.K
local along, saved, learn = Pos._.along, Pos._.saved, Pos._.learn

local max, min, abs, type, tonumber = math.max, math.min, math.abs, type, tonumber

-- Pos.Nudge(yards) -> the estimate moved yards along its leg (back when negative; not past the leg's start or the boss):
-- a fix of source "you" that keeps the leg. nil without an estimate or a leg.
function Pos.Nudge(yards)
  local S = Pos.state
  local st, map = S.st, S.map
  local e = D.Here and D:Here()
  if not (st and map and e and type(yards) == "number") then return nil end
  local _, b = Pos.Goal(map, e)
  if not b then return nil end -- no line to slide along (#1462: a guessed leg is never drawn)
  local f = type(st.follow) == "table" and st.follow.who == b.name and st.follow or Pos.Leg(map, e, st.x, st.y, st.z)
  if not f then return nil end
  f.at = max(0, min(f.len, f.at + yards))
  local x, y, z = along(f, f.at)
  S.st = { x = x, y = y, z = z or st.z, r = Pos.K.YOU_YD, src = "you", follow = f, followWho = f.who }
  Pos.Count(saved(map), "hand")
  return S.st
end

-- Pos.MoveBy(north, west) -> the estimate moved by these yards, on the route or off it: a fix of source "you" that
-- teaches its sub-zone like any tight fix. nil without an estimate.
function Pos.MoveBy(north, west)
  local S = Pos.state
  local st, map = S.st, S.map
  if not (st and map and type(north) == "number" and type(west) == "number") then return nil end
  local x, y = st.x + north, st.y + west
  local _, z = Pos.WalkNode(map, x, y, st.z)
  S.st = { x = x, y = y, z = z or st.z, r = Pos.K.YOU_YD, src = "you" }
  local sv = saved(map)
  Pos.Count(sv, "hand")
  learn(sv, S.st, D.SubZone and D.SubZone() or "", {}, DR.DungeonSpawns and DR.DungeonSpawns[map] or {})
  return S.st
end

---------------------------------------------------------------------------------------------------- the overlay
local Fix = { armed = false, drag = false, x0 = 0, y0 = 0 }
Mini.Fix = Fix

-- The cursor in the overlay's own pixels.
local function cursor(f)
  local x, y = GetCursorPosition()
  local s = f.GetEffectiveScale and tonumber(f:GetEffectiveScale()) or 1
  if s <= 0 then s = 1 end
  return (tonumber(x) or 0) / s, (tonumber(y) or 0) / s
end

local function redraw()
  Mini:Mark()
  Mini:Draw()
end

-- The wheel: one notch is WHEEL_YD along the route, up is forward.
function Fix.Wheel(delta)
  if Pos.Nudge((tonumber(delta) or 0) * K.WHEEL_YD) then redraw() end
end

local function dragging()
  local f = Fix.frame
  local x, y = cursor(f)
  Mini.dragX, Mini.dragY = x - Fix.x0, y - Fix.y0
  Mini:Draw()
end

function Fix.Down()
  local f = Fix.frame
  if not (f and Fix.armed) then return end
  Fix.x0, Fix.y0 = cursor(f)
  Fix.drag = true
  f:SetScript("OnUpdate", dragging)
end

-- The drag ends: apply = the line stays where it was dropped (a move under DRAG_MIN px is a click: nothing). The dots
-- moved by dx, dy px on a north-up minimap, so you stand that far the other way.
function Fix.Drop(apply)
  local f = Fix.frame
  if not (f and Fix.drag) then return end
  f:SetScript("OnUpdate", nil)
  local dx, dy = Mini.dragX or 0, Mini.dragY or 0
  Fix.drag, Mini.dragX, Mini.dragY = false, nil, nil
  local MR = DR.MiniRoute
  local radius = Mini.sR or (MR and MR.Radius(Mini.mm))
  local half = Mini.half
  if apply and (abs(dx) >= K.DRAG_MIN or abs(dy) >= K.DRAG_MIN) and half and radius and radius > 0 and MR and MR.Facing() == 0 then
    local ppy = half / radius
    Pos.MoveBy(-dy / ppy, dx / ppy)
  end
  redraw()
end

-- Alt held inside a dungeon with an estimate: the overlay takes the wheel and the mouse; otherwise the minimap does.
function Fix.Arm()
  local f = Fix.frame
  if not f then return false end
  local on = (IsAltKeyDown and IsAltKeyDown()) and Mini.inside and Mini.On() and Pos.state.st ~= nil and true or false
  if Fix.drag and not on then Fix.Drop(false) end
  if on ~= Fix.armed then
    Fix.armed = on
    f:EnableMouse(on)
    f:EnableMouseWheel(on)
    if not on and GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(f) then GameTooltip:Hide() end
  end
  return on
end

function Fix.Setup()
  if Fix.frame ~= nil then return Fix.frame end
  local base = Mini:Setup()
  if not base then return nil end
  local f = CreateFrame("Frame", nil, base)
  f:SetAllPoints(base)
  f:SetFrameLevel((tonumber(base:GetFrameLevel()) or 0) + 1)
  f:EnableMouse(false)
  f:EnableMouseWheel(false)
  f:SetScript("OnMouseWheel", DR.Safe("dungeon minimap wheel", function(_, delta) Fix.Wheel(delta) end))
  f:SetScript("OnMouseDown", DR.Safe("dungeon minimap drag", function(_, button) if button == "LeftButton" then Fix.Down() end end))
  f:SetScript("OnMouseUp", DR.Safe("dungeon minimap drop", function(_, button) if button == "LeftButton" then Fix.Drop(true) end end))
  f:SetScript("OnEnter", DR.Safe("dungeon minimap tip", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine("Dungeon route", K.COLOR[1], K.COLOR[2], K.COLOR[3])
    GameTooltip:AddLine("Wheel: slide it along the way", 1, 1, 1)
    GameTooltip:AddLine("Drag: move the dotted line onto the corridor", 1, 1, 1)
    GameTooltip:Show()
  end))
  f:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  Fix.frame = f
  return f
end

local safe = function(fn) return DR.Safe("dungeon minimap fix", fn) end
DR:On("PLAYER_LOGIN", function()
  if C_Timer and C_Timer.After then C_Timer.After(0, safe(function() Fix.Setup() end)) end
end)
DR:On("MODIFIER_STATE_CHANGED", safe(function() Fix.Arm() end))
DR:On("PLAYER_ENTERING_WORLD", safe(function() Fix.Arm() end))
