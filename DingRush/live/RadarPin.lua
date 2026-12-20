-- Live, part 5/13 (1/3b): the radar's own pin on the world map, for a sighting when TomTom is missing (#1072).
local _, DR = ...
local Live = DR.Live
local Radar = Live.Radar
local tonumber, type, pcall = tonumber, type, pcall

-- Never the game's user waypoint (the step arrow's, #1035): a frame of ours on the map canvas, drawn by Map:Setup's canvas.
local ICON = "Interface\\Icons\\INV_Misc_Spyglass_02"
local pin

local function shownMap(wm)
  local ok, id = pcall(function() return wm:GetMapID() end)
  return tonumber(ok and id or wm.mapID)
end

local function frameOf()
  if pin then return pin end
  local Map, wm = DR.Map, _G.WorldMapFrame
  local parent = Map and type(wm) == "table" and Map.Setup and Map:Setup() or nil
  if not parent then return nil end
  pin = CreateFrame("Frame", nil, parent)
  pin:SetSize(18, 18)
  pin.icon = pin:CreateTexture(nil, "OVERLAY")
  pin.icon:SetAllPoints(pin)
  pin.icon:SetTexture(ICON)
  if pin.EnableMouse then pin:EnableMouse(true) end
  pin:SetScript("OnEnter", DR.Safe("radar pin tip", function(self)
    if not (GameTooltip and self.title) then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(self.title, 1, 1, 1)
    GameTooltip:AddLine("DingRush radar", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end))
  pin:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  if type(wm.OnMapChanged) == "function" and hooksecurefunc then
    hooksecurefunc(wm, "OnMapChanged", DR.Safe("radar pin map", function() Radar:DrawPin() end))
  end
  return pin
end

-- Shows the pin when the open map is the sighting's and there is one; hides it otherwise.
function Radar:DrawPin()
  local p, at = pin, self.pinAt
  if not p then return end
  local wm, canvas = _G.WorldMapFrame, DR.Map and DR.Map.canvas
  if not (at and type(wm) == "table" and canvas and shownMap(wm) == at.map) then p:Hide() return end
  local w = canvas.GetWidth and tonumber(canvas:GetWidth()) or 0
  local h = canvas.GetHeight and tonumber(canvas:GetHeight()) or 0
  if w <= 0 or h <= 0 then p:Hide() return end
  p.title = at.title
  p:ClearAllPoints()
  p:SetPoint("CENTER", DR.Map.frame, "TOPLEFT", at.x / 100 * w, -at.y / 100 * h)
  p:Show()
end

function Radar:SetPin(f)
  if not (f.map and f.x and f.y) or not frameOf() then return false end
  self.pinAt = { map = f.map, x = f.x, y = f.y, title = f.name .. " (seen here)" }
  self:DrawPin()
  return true
end

function Radar:ClearPin()
  self.pinAt = nil
  if pin then pin:Hide() end
end
