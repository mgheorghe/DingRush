-- Map, part 2/3: drawing the route on the world map: the frame on the canvas, pins, dotted legs, arrows, /dr map.
local _, DR = ...
local Map = DR.Map
local C = Map.C
local floor, min, max, sqrt, cos, sin, type, ipairs, tostring, tonumber = math.floor, math.min, math.max, math.sqrt, math.cos, math.sin, type, ipairs, tostring, tonumber
local ART, ICON, LEG_SAYS, clip = Map._.ART, Map._.ICON, Map._.LEG_SAYS, Map._.clip

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local function worldMap() return _G.WorldMapFrame end
local function canvasOf(wm)
  local c
  if type(wm.GetCanvas) == "function" then
    local ok, v = pcall(wm.GetCanvas, wm)
    c = ok and v or nil
  end
  if not c and type(wm.ScrollContainer) == "table" then c = wm.ScrollContainer.Child end
  return type(c) == "table" and c or nil
end
local function shownMap(wm)
  local id
  if type(wm.GetMapID) == "function" then
    local ok, v = pcall(wm.GetMapID, wm)
    id = ok and v or nil
  end
  return tonumber(id or wm.mapID)
end

-- The frame on the map's canvas; false when this client's map has no canvas.
function Map:Setup()
  if self.frame ~= nil then return self.frame end
  local wm = worldMap()
  if type(wm) ~= "table" then return nil end -- not loaded yet
  local canvas = canvasOf(wm)
  if not canvas then
    self.frame = false
    return false
  end
  local f = CreateFrame("Frame", "DingRushMapRoute", canvas)
  f:SetAllPoints(canvas)
  local lvl = canvas.GetFrameLevel and tonumber(canvas:GetFrameLevel()) or 0
  if f.SetFrameLevel then f:SetFrameLevel(min(9000, lvl + 2200)) end
  if f.EnableMouse then f:EnableMouse(false) end
  self.frame, self.canvas = f, canvas
  self.lines, self.dots, self.pins = {}, {}, {}
  self.nLines, self.nDots, self.nPins = 0, 0, 0
  self.dirty, self.acc = true, 0
  -- runs only while the map is open (the frame is the canvas's child); Map:Mark() only sets the flag it reads
  -- the per-frame part is plain (no Safe wrapper: a string and a pcall every frame); the tick is the Safe one
  local tick = DR.Safe("map route tick", function() Map:Tick() end)
  f:SetScript("OnUpdate", function(_, dt)
    local acc = (Map.acc or 0) + (tonumber(dt) or 0)
    Map.acc = acc
    if acc < C.TICK then return end
    Map.acc = 0
    tick()
  end)
  f:SetScript("OnShow", DR.Safe("map route show", function() Map:Draw() end))
  if type(wm.OnMapChanged) == "function" and hooksecurefunc then
    hooksecurefunc(wm, "OnMapChanged", DR.Safe("map route changed", function() Map:Draw() end))
  end
  return f
end

-- Once a second with the map open: draw again when marked, another map is shown or you moved (MOVED); never per frame.
function Map:Tick()
  local wm = worldMap()
  if not (self.frame and wm) then return end
  if wm.IsShown and not wm:IsShown() then return end -- hidden: no position read; Draw runs when it opens (dirty / OnShow)
  local moved = false
  local m, x, y = DR.Pos()
  local at = self.at
  if m and x and y and (not at or at.map ~= m or math.abs(at.x - x) + math.abs(at.y - y) >= C.MOVED) then moved = true end
  if self.dirty or moved or shownMap(wm) ~= self.shown then self:Draw() end
end

function Map:Mark()
  self.dirty = true
end

local function hideFrom(list, from)
  if not list then return end
  for k = from, #list do list[k]:Hide() end
end

function Map:Clear()
  if not self.frame then return end
  hideFrom(self.lines, 1)
  hideFrom(self.dots, 1)
  hideFrom(self.pins, 1)
  hideFrom(self.arrowTex, 1)
  hideFrom(self.nums, 1)
  self.nLines, self.nDots, self.nPins, self.nArrows, self.nBadges = 0, 0, 0, 0, 0
  self.drawn = {}
end

local function pinTip(pin)
  local d = pin.data
  if not (d and GameTooltip) then return end
  GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
  local labels = type(d.labels) == "table" and d.labels or {}
  GameTooltip:SetText(tostring(labels[1] or "DingRush"), 1, 1, 1)
  for k = 2, #labels do GameTooltip:AddLine(tostring(labels[k]), 1, 1, 1) end
  if d.leg and LEG_SAYS[d.leg] then GameTooltip:AddLine(LEG_SAYS[d.leg], 1, 0.7, 0.3, true) end
  if d.how then GameTooltip:AddLine("The way: " .. d.how, 1, 0.7, 0.3, true) end
  if d.alt then
    GameTooltip:AddLine(tostring(d.note or "The alternative route"), 0.5, 0.75, 1, true)
    GameTooltip:AddLine("/dr alt takes it", 0.6, 0.6, 0.6)
  else
    GameTooltip:AddLine(d.next and "DingRush: your next stop" or "DingRush: on your route", 0.6, 0.6, 0.6)
  end
  GameTooltip:Show()
end

function Map:Pin(k)
  local pin = self.pins[k]
  if pin then return pin end
  pin = CreateFrame("Frame", nil, self.frame)
  pin.icon = pin:CreateTexture(nil, "OVERLAY")
  pin.icon:SetAllPoints(pin)
  -- hover only: a click goes to the map under it
  if pin.EnableMouse then pin:EnableMouse(true) end
  if pin.SetMouseClickEnabled then pcall(pin.SetMouseClickEnabled, pin, false) end
  pin:SetScript("OnEnter", DR.Safe("map pin tip", function(self) pinTip(self) end))
  pin:SetScript("OnLeave", DR.Safe("map pin tip", function() if GameTooltip then GameTooltip:Hide() end end))
  self.pins[k] = pin
  return pin
end

-- One leg (#145): a row of dots along its way (else the straight leg), evenly spaced across pieces, in the leg's
-- colour; only dots on the canvas are placed, C.MAX_DOTS per draw. No dots along a gap. Records go in self.drawn.
function Map:Seg(s, w, h)
  local f = self.frame
  local c = Map.LegColor(s.n)
  local alpha = s.alt and C.ALT_ALPHA or 1
  local size = max(2, w * (s.alt and C.DOT_ALT or C.DOT))
  local step = max(3, w * C.DOT_STEP)
  local pts = s.pts
  if type(pts) ~= "table" or not pts[2] then pts = { { x = s.x1, y = s.y1 }, { x = s.x2, y = s.y2 } } end
  local drawn, carry = 0, step * 0.5 -- the first dot half a step from the start (you, or the pin there)
  for i = 2, #pts do
    local p, q = pts[i - 1], pts[i]
    local x1, y1 = p.x * w, p.y * h
    local dx, dy = q.x * w - x1, q.y * h - y1
    local len = sqrt(dx * dx + dy * dy)
    if q.gap then
      carry = step * 0.5
    elseif len > 0 then
      local t0, t1 = clip(x1, y1, x1 + dx, y1 + dy, w, h, -size)
      local d = carry
      if t0 and t0 * len > d then d = d + math.ceil((t0 * len - d) / step) * step end
      local stop = t0 and t1 * len or -1
      while d <= stop and self.nDots < C.MAX_DOTS do
        local k = self.nDots + 1
        local t = self.dots[k]
        if not t then
          t = f:CreateTexture(nil, "ARTWORK")
          self.dots[k] = t
        end
        self.nDots = k
        t:SetTexture(ART.dot)
        if t.SetDrawLayer then t:SetDrawLayer("ARTWORK", s.alt and 1 or 2) end -- the main route over the alternative
        t:SetVertexColor(c[1], c[2], c[3])
        t:SetAlpha(alpha)
        t:SetSize(size, size)
        t:ClearAllPoints()
        t:SetPoint("CENTER", f, "TOPLEFT", x1 + dx * d / len, -(y1 + dy * d / len))
        t:Show()
        drawn = drawn + 1
        d = d + step
      end
      -- where the next dot falls past this piece
      if carry > len then carry = carry - len
      else carry = carry + math.ceil((len - carry) / step + 1e-9) * step - len end
      if carry <= 0 then carry = carry + step end
    end
  end
  self.drawn = self.drawn or {}
  self.drawn[#self.drawn + 1] = { n = s.n, alt = s.alt, dots = drawn, x1 = s.x1 * w, y1 = -s.y1 * h, alpha = alpha, color = c }
  return drawn
end

-- Turn texture t by angle (radians, counter-clockwise): SetRotation, else via texture coordinates.
local function turn(t, angle)
  if type(t.SetRotation) == "function" then
    t:SetRotation(angle)
    return
  end
  local c, s = cos(angle), sin(angle)
  local function tc(x, y) -- the texture point shown at corner x, y (y up, from the centre)
    return 0.5 + x * c + y * s, 0.5 - (-x * s + y * c)
  end
  local ulx, uly = tc(-0.5, 0.5)
  local llx, lly = tc(-0.5, -0.5)
  local urx, ury = tc(0.5, 0.5)
  local lrx, lry = tc(0.5, -0.5)
  t:SetTexCoord(ulx, uly, llx, lly, urx, ury, lrx, lry)
end
Map.Turn = turn

-- Arrow k of Map.Arrows (art by tools/map_arrow.py) and, on the main route from leg 2, its number in the leg's colour.
function Map:Arrow(k, a, w)
  local f = self.frame
  self.arrowTex, self.nums = self.arrowTex or {}, self.nums or {}
  local t = self.arrowTex[k]
  if not t then
    t = f:CreateTexture(nil, "ARTWORK", nil, 5) -- over the lines (ARTWORK 0), under the pins (child frames)
    self.arrowTex[k] = t
  end
  t:SetTexture(ART.arrow)
  t:SetSize(a.size, a.size)
  t:ClearAllPoints()
  t:SetPoint("CENTER", f, "TOPLEFT", a.x, -a.y)
  turn(t, a.angle)
  local c = Map.LegColor(a.n) -- #145: the leg's colour (the art is white)
  t:SetVertexColor(c[1], c[2], c[3])
  t:SetAlpha(a.alt and C.ALT_ALPHA or 1)
  t:Show()
  self.nArrows = k
  if not (a.text and a.bx) then return end
  local b = (self.nBadges or 0) + 1
  local num = self.nums[b]
  if not num then
    num = f:CreateFontString(nil, "OVERLAY")
    self.nums[b] = num
  end
  local text = tostring(a.text)
  local size = max(6, floor(w * C.FONT * 1 + 0.5))
  local font = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
  if num:SetFont(font, size, "OUTLINE") == false and GameFontHighlightSmall then num:SetFontObject(GameFontHighlightSmall) end
  num:SetTextColor(c[1], c[2], c[3], 1) -- #155: plain text in the leg's colour, no badge
  num:ClearAllPoints()
  num:SetPoint("CENTER", f, "TOPLEFT", a.bx, -a.by)
  num:SetText(text)
  num:Show()
  self.nBadges = b
end

-- Draw the route on the map that is shown now. Returns the layout drawn (nil: nothing to do).
function Map:Draw()
  local wm = worldMap()
  if type(wm) ~= "table" then return nil end
  local f = self:Setup()
  if not f then return nil end
  if InCombatLockdown and InCombatLockdown() then -- after the fight (PLAYER_REGEN_ENABLED marks it)
    self.dirty = true
    return nil
  end
  if not (wm.IsShown and wm:IsShown()) then return nil end -- stays marked for when it opens
  self.dirty = false
  Map.draws = (Map.draws or 0) + 1 -- the count the perf block reads
  local shown = shownMap(wm)
  self.shown = shown
  local m, x, y = DR.Pos()
  self.at = (m and x and y) and { map = m, x = x, y = y, player = true } or nil -- player: the leg from you (#162)
  self:Clear()
  if not Map.On() or not shown then -- the frame itself stays shown: its OnUpdate is the tick
    self.layout = nil
    return nil
  end
  local main, alt = self:Routes()
  if not main then
    self.layout = nil
    return nil
  end
  local lay = Map.Layout(shown, self.at, main, alt)
  local canvas = self.canvas
  local w = canvas.GetWidth and tonumber(canvas:GetWidth()) or 0
  local h = canvas.GetHeight and tonumber(canvas:GetHeight()) or 0
  if w <= 0 or h <= 0 then w, h = C.W, C.H end
  self.drawn = {}
  for _, s in ipairs(lay.segs) do self:Seg(s, w, h) end
  hideFrom(self.lines, self.nLines + 1)
  hideFrom(self.dots, self.nDots + 1)
  for k, p in ipairs(lay.pins) do
    local pin = self:Pin(k)
    local size = Map.PinSize(p, w)
    pin.data = p
    pin:SetSize(size, size)
    pin:ClearAllPoints()
    pin:SetPoint("CENTER", f, "TOPLEFT", p.x * w, -p.y * h)
    pin.icon:SetTexture(ICON[p.kind] or ICON.stop)
    pin:SetAlpha(p.alt and 0.55 or 1)
    pin:Show()
    self.nPins = k
  end
  hideFrom(self.pins, self.nPins + 1)
  -- #137: the arrows and the leg numbers
  lay.arrows = Map.ArrowsOn() and Map.Arrows(lay, w, h) or {}
  for k, a in ipairs(lay.arrows) do self:Arrow(k, a, w) end
  hideFrom(self.arrowTex, (self.nArrows or 0) + 1)
  hideFrom(self.nums, (self.nBadges or 0) + 1)
  self.layout = lay
  return lay
end

DR:On("PLAYER_LOGIN", function()
  C_Timer.After(0, DR.Safe("map route setup", function() Map:Setup() end))
end)
DR:On("ADDON_LOADED", function(_, name)
  if name == "Blizzard_WorldMap" then Map:Setup() end
end)
DR:On("PLAYER_REGEN_ENABLED", function() Map:Mark() end)
DR:On("ZONE_CHANGED_NEW_AREA", function() Map:Mark() end)

-- /dr map [on|off]: the route on the world map (settings.mapRoute, default on); /dr map dungeon: the dungeon map (#783)
DR.commands.map = function(rest)
  local st = DingRushDB and DingRushDB.settings
  if not st then return end
  rest = tostring(rest or ""):lower()
  if rest:match("^%s*dungeon") and DR.commands.dungeon then return DR.commands.dungeon("map") end -- #783
  if rest == "on" then st.mapRoute = true
  elseif rest == "off" then st.mapRoute = false
  else st.mapRoute = not Map.On() end
  DR.Print("the route on the world map is " .. (Map.On() and "on" or "off"))
  Map:Mark()
  Map:Draw()
end

