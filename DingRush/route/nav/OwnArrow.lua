-- Nav, part 3c (#1210): DingRush's own turn arrow, for when neither TomTom nor Naowh's Waypoint Pin draws one.
local _, DR = ...
local Nav = DR.Nav
local floor, format, type, pcall, tostring, tonumber = math.floor, string.format, type, pcall, tostring, tonumber
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end
local PI2 = 2 * math.pi
local settings = Nav._.settings

local K = {
  RATE = 0.1,  -- s: the arrow turns and its distance updates this often
  SIZE = 48,  -- px: the arrow's art
  ARRIVE_OUT = 5,  -- yd: past the arrival radius by this before it shows again
}
Nav.OwnArrowK = K
local ART = "Interface\\AddOns\\DingRush\\media\\MapArrow" -- points right at rotation 0 (tools/map_arrow.py)

-- Is Naowh Forever's Waypoint Pin drawing the game's waypoint? (true/false, why); unknown counts as not drawing.
function Nav.NaowhPinDrawing()
  local ns = _G.NaowhForever
  if type(ns) ~= "table" then return false, "Naowh Forever is not loaded" end
  local on = ns.WaypointPinOn -- NaowhForever_QoL: settings "enabled" and "waypoints"
  if type(on) ~= "function" then return false, "Naowh's Waypoint Pin is not loaded" end
  local ok, v = pcall(on)
  if not ok or (issecretvalue and issecretvalue(v)) then return false, "Naowh's Waypoint Pin can't be read" end
  if not v then return false, "Naowh's Waypoint Pin is off" end
  if not C_Navigation then return false, "Naowh's Waypoint Pin has no game navigation here" end
  return true, "Naowh's Waypoint Pin is on"
end

local function arriveRadius(t)
  local r = tonumber(t.radius)
  if r then return r end
  local s = not t.live and Nav.Current and Nav:Current() or nil
  if s and s.radius and s.map == t.map and s.x == t.x and s.y == t.y then return s.radius end
  return Nav.CoreK.ARRIVE_YARDS
end

-- What the arrow shows for target t: the turn (radians counter-clockwise from ahead) and yards, or nil and why.
function Nav.OwnArrowView(t, arrived)
  if type(t) ~= "table" or not (t.map and t.x and t.y) then return nil, "no target" end
  local d, dx, dy = Nav.Vector(t.map, t.x, t.y)
  if not (d and dx and dy) then return nil, "no position" end
  local r = arriveRadius(t)
  if d <= r or (arrived and d <= r + K.ARRIVE_OUT) then return nil, "arrived", d end
  local facing = GetPlayerFacing and GetPlayerFacing()
  if issecretvalue and issecretvalue(facing) then return nil, "no facing", d end
  if type(facing) ~= "number" then return nil, "no facing", d end
  return (atan2(dx, dy) - facing) % PI2, nil, d
end

-- One pass: turn the art, set the texts only when they change; hide the art where nothing can be pointed at.
function Nav:OwnArrowDraw()
  local o, f = self.own, self.ownFrame
  if not (o and f) then return end
  local rel, why, d = Nav.OwnArrowView(o.target, o.arrived)
  o.arrived, o.why, o.angle = why == "arrived", why, rel
  local show = rel ~= nil
  if show ~= o.shown then
    o.shown = show
    f.art:SetShown(show); f.dist:SetShown(show); f.title:SetShown(show); f:EnableMouse(show)
  end
  if not show then return end
  f.art:SetRotation(rel + PI2 / 4)
  local yd = floor(d + 0.5)
  if yd ~= o.distYd then o.distYd = yd; f.dist:SetText(format("%d yd", yd)) end
  local tt = tostring(o.target.title or "")
  if tt ~= o.titleText then o.titleText = tt; f.title:SetText(tt) end
end

local function savePos(f)
  local p, _, rp, x, y = f:GetPoint()
  settings().arrowPos = { p, rp, x, y }
end

local function makeFrame()
  local f = CreateFrame("Frame", "DingRushArrow", UIParent)
  f:SetSize(K.SIZE * 2, K.SIZE + 34)
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) if not settings().navLocked then self:StartMoving() end end) -- /dr lock
  f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); savePos(self) end)
  local pos = settings().arrowPos
  f:ClearAllPoints()
  if type(pos) == "table" and pos[1] then
    f:SetPoint(pos[1], UIParent, pos[2] or pos[1], tonumber(pos[3]) or 0, tonumber(pos[4]) or 0)
  else
    f:SetPoint("TOP", UIParent, "TOP", 0, -120)
  end
  f.art = f:CreateTexture(nil, "ARTWORK")
  f.art:SetTexture(ART)
  f.art:SetSize(K.SIZE, K.SIZE)
  f.art:SetPoint("TOP", f, "TOP", 0, 0)
  f.art:SetVertexColor(1, 0.82, 0.2)
  f.dist = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.dist:SetPoint("TOP", f.art, "BOTTOM", 0, -2)
  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.title:SetPoint("TOP", f.dist, "BOTTOM", 0, -2)
  f.title:SetWidth(K.SIZE * 4)
  f.title:SetWordWrap(false)
  local wait = 0
  f:SetScript("OnUpdate", DR.Safe("own arrow", function(_, el)
    wait = wait - (el or 0)
    if wait > 0 then return end
    wait = K.RATE
    Nav:OwnArrowDraw()
  end))
  f:Hide()
  Nav.ownFrame = f
  return f
end

-- Point DingRush's arrow at target (nil: hide it; a hidden frame runs nothing).
function Nav:SetOwnArrow(target)
  local o = self.own
  if not o then o = {}; self.own = o end
  if target == o.target then return end
  o.arrived, o.distYd, o.titleText, o.shown = false, nil, nil, nil
  o.target = target
  if not target then
    o.shown, o.angle = nil, nil
    if self.ownFrame then self.ownFrame:Hide() end
    return
  end
  local f = self.ownFrame or makeFrame()
  f:Show()
  self:OwnArrowDraw()
end

-- /dr arrow: the setting, the mode now and why, and which arrows draw.
function Nav.ArrowWhy()
  local set, mode = settings().arrow or "auto", Nav.ArrowMode()
  if settings().arrowHidden then return format("arrow: hidden (%s, now %s); /dr arrow show brings it back", set, mode) end
  local why = "your choice"
  if set == "auto" then why = select(2, Nav.AutoArrow())
  elseif set ~= mode then why = "TomTom is not installed; auto: " .. select(2, Nav.AutoArrow()) end
  local live = {}
  if Nav.TomTomLoaded() and (mode == "tomtom" or mode == "both" or Nav.uid) then live[#live + 1] = "TomTom's arrow" end
  if Nav.pin and Nav.NaowhPinDrawing() then live[#live + 1] = "Naowh's Waypoint Pin" end
  local o = Nav.own
  if o and o.target then
    live[#live + 1] = "DingRush's arrow" .. (o.why and o.why ~= "" and (" (hidden: " .. o.why .. ")") or "")
  end
  if Nav.pin and #live == 0 then live[1] = "the game's waypoint (no turn arrow)" end
  return format("arrow: %s (now %s: %s); drawing: %s", set, mode, why, #live > 0 and table.concat(live, ", ") or "nothing")
end
