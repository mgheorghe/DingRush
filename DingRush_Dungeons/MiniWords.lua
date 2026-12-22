-- The way in words under the minimap (#1094): one line, the next boss with its yards and a compass word (#1102: the
-- rooms line was too much text). Built from the leg of MiniRoute.lua, so it also shows when the dots cannot (a turning
-- minimap). Shown with the dungeon route and its own switch; drag it to move it.
local DR = DingRush
local D = DR.Dungeon
local Pos, Mini = D.Pos, D.Mini
local K = Mini.K
local along = Pos._.along

local floor, min, pi, type, tostring, tonumber = math.floor, math.min, math.pi, type, tostring, tonumber
local atan2 = math.atan2 or math.atan
local WIND = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }

local Strip = { text1 = nil, acc = 0 }
Mini.Strip = Strip

local function settings() return DR.U and DR.U.settings and DR.U.settings() or {} end
-- The line's own switch (settings.dungeonMiniWords, nil = on): off hides the line, the dots stay.
function Strip.On() return settings().dungeonMiniWords ~= false end

-- The compass word of the way: from s yards along leg f to LOOK yards further (the corridor's way, not the boss
-- through walls); nil at the leg's end.
function Strip.Wind(f, s)
  local look = D.GUIDE and D.GUIDE.LOOK or 30
  local ax, ay = along(f, s)
  local bx, by = along(f, min(f.len, s + look))
  if ax == bx and ay == by then return nil end
  local b = atan2(-(by - ay), bx - ax) -- east over north (y runs west)
  if b < 0 then b = b + 2 * pi end
  return WIND[floor(b / (pi / 4) + 0.5) % 8 + 1]
end

-- Strip.Text(now) -> the line (nil for none): "Gerstahn: 310 yd, NE"; with no leg, why not, when that is worth a line
-- (no position yet, no place for any boss).
function Strip.Text(now)
  if not (Mini.inside and Mini.On() and Strip.On()) then return nil end
  local f, s, st = Mini:Leg(now)
  if not f then
    if s == "pos" or s == "noplace" or s == "there" then return Mini.Reason(s) end
    return nil
  end
  local yd = f.len - s
  yd = yd > 30 and floor(yd / 5 + 0.5) * 5 or floor(yd + 0.5)
  local wind = (st.r or 0) <= (D.GUIDE and D.GUIDE.MAX_R or 60) and Strip.Wind(f, s) or nil
  return (f.direct and "|cffffd100" or "|cffb0b0b0") .. tostring(f.who) .. "|r: " .. yd .. " yd" .. (wind and (", " .. wind) or "")
end

-- The strip's frame: under the minimap until dragged; the place it was dropped is kept (settings.dungeonStripPos).
function Strip.Setup()
  if Strip.frame ~= nil then return Strip.frame end
  local mm = _G.Minimap
  if type(mm) ~= "table" or not CreateFrame then return nil end
  local f = CreateFrame("Frame", "DingRushDungeonStrip", UIParent)
  local w = (mm.GetWidth and tonumber(mm:GetWidth()) or 140) + K.STRIP_W
  f:SetSize(w, 18)
  f:SetFrameStrata("LOW")
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(f)
  bg:SetColorTexture(0, 0, 0, 0.55)
  f.l1 = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.l1:SetPoint("TOP", f, "TOP", 0, -3)
  f.l1:SetWidth(w - 8)
  f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", DR.Safe("dungeon strip drop", function(self)
    self:StopMovingOrSizing()
    local p, _, rp, x, y = self:GetPoint(1)
    if p then settings().dungeonStripPos = { p, rp or p, floor((tonumber(x) or 0) + 0.5), floor((tonumber(y) or 0) + 0.5) } end
  end))
  -- the tick has its own frame: a hidden strip must still come back
  CreateFrame("Frame"):SetScript("OnUpdate", function(_, dt)
    if not Mini.inside then return end
    Strip.acc = Strip.acc + (tonumber(dt) or 0)
    if Strip.acc < K.STRIP_SEC then return end
    Strip.acc = 0
    Strip.tick()
  end)
  f:Hide()
  Strip.frame = f
  Strip.Place()
  return f
end

-- Where it was dropped, else under the minimap.
function Strip.Place()
  local f = Strip.frame
  if not f then return end
  local p = settings().dungeonStripPos
  f:ClearAllPoints()
  if type(p) == "table" and p[1] then f:SetPoint(p[1], UIParent, p[2] or p[1], tonumber(p[3]) or 0, tonumber(p[4]) or 0)
  else f:SetPoint("TOP", _G.Minimap, "BOTTOM", 0, -K.STRIP_Y) end
end

-- The line now; the frame only changes when it does. Returns the line.
function Strip.Draw(now)
  local f = Strip.frame
  if not f then return nil end
  local l1 = Strip.Text(now or (GetTime and GetTime()) or 0)
  if l1 ~= Strip.text1 then
    Strip.text1 = l1
    f.l1:SetText(l1 or "")
    if l1 then
      f:SetHeight(6 + (tonumber(f.l1:GetStringHeight()) or 12))
      f:Show()
    else
      f:Hide()
    end
  end
  return l1
end
Strip.tick = DR.Safe("dungeon strip", function() Strip.Draw() end)

local safe = function(fn) return DR.Safe("dungeon strip", fn) end
DR:On("PLAYER_LOGIN", function()
  if C_Timer and C_Timer.After then C_Timer.After(0, safe(function() Strip.Setup() end)) end
end)
local redraw = safe(function() if Strip.frame then Strip.Draw() end end)
DR:On("PLAYER_ENTERING_WORLD", redraw)
DR:On("ZONE_CHANGED_NEW_AREA", redraw)
