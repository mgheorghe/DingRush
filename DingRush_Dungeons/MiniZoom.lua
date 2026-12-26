-- The dungeon minimap zooms by itself (#1095): inside a dungeon with the route shown, the minimap zooms out when the
-- next turn of the way or the boss leaves the view, and in again only once a closer level has fit for ZOOM_CALM seconds
-- (#1102). A zoom set by hand wins for ZOOM_HAND_SEC; your own zoom comes back on leaving. Off: dungeonMiniZoom = false.
local DR = DingRush
local D = DR.Dungeon
local Mini = D.Mini
local K = Mini.K

local sqrt, abs, pi, max, type, tonumber, pcall = math.sqrt, math.abs, math.pi, math.max, type, tonumber, pcall
local atan2 = math.atan2 or math.atan

local Zoom = { own = {}, set = {}, seen = { [true] = {}, [false] = {} }, handUntil = 0, acc = 0, P = {}, Z = {}, np = 0 }
Mini.Zoom = Zoom

local function settings() return DR.U and DR.U.settings and DR.U.settings() or {} end
function Zoom.On() return settings().dungeonMiniZoom ~= false end

-- Zoom.Need(P, np) -> the yards from you (P's first point) to the next turn of the walk P: the first corner at least
-- ZOOM_NEAR yd away where the way has turned ZOOM_TURN degrees from its heading (a nearer corner is behind you: the
-- heading starts over there); the walk's end without one.
function Zoom.Need(P, np)
  if not (np and np >= 2) then return nil end
  local hx, hy, h0 = P[1], P[2], nil
  local turn = K.ZOOM_TURN * pi / 180
  for i = 1, np - 1 do
    local ax, ay, bx, by = P[2 * i - 1], P[2 * i], P[2 * i + 1], P[2 * i + 2]
    if (bx - ax) ^ 2 + (by - ay) ^ 2 > 1 then
      local h = atan2(by - ay, bx - ax)
      if not h0 then
        h0 = h
      else
        local d = abs(h - h0)
        if d > pi then d = 2 * pi - d end
        local away = sqrt((ax - hx) ^ 2 + (ay - hy) ^ 2)
        if d >= turn then
          if away >= K.ZOOM_NEAR then return away end
          h0 = h
        end
      end
    end
  end
  return sqrt((P[2 * np - 1] - hx) ^ 2 + (P[2 * np] - hy) ^ 2)
end

-- Zoom.Fits(need, zoom, levels, inner) -> true when need (+ ZOOM_MARGIN) fits ZOOM_IN of the next level's view (inner
-- yd, never under ZOOM_MIN_YD) and there is such a level.
function Zoom.Fits(need, zoom, levels, inner)
  return need ~= nil and zoom < (levels or 1) - 1 and inner ~= nil and inner >= K.ZOOM_MIN_YD
    and need + K.ZOOM_MARGIN < K.ZOOM_IN * inner * K.EDGE
end

-- Zoom.Step(need, radius, zoom, levels, inner, calm) -> the zoom level to have: one out as soon as need (+ ZOOM_MARGIN)
-- passes ZOOM_OUT of the view; one in when the next level fits (Zoom.Fits) and has done so for calm seconds, ZOOM_CALM
-- at least (no calm given: it has).
function Zoom.Step(need, radius, zoom, levels, inner, calm)
  if not (need and radius and radius > 0 and zoom) then return zoom end
  if need + K.ZOOM_MARGIN > K.ZOOM_OUT * radius * K.EDGE then return zoom > 0 and zoom - 1 or zoom end
  if Zoom.Fits(need, zoom, levels, inner) and (calm == nil or calm >= K.ZOOM_CALM) then return zoom + 1 end
  return zoom
end

-- The view radius one level further in: the one seen there before, else by the old tables' ratio, else ZOOM_RATIO.
function Zoom.Inner(radius, zoom, indoors)
  local seen = Zoom.seen[indoors][zoom + 1]
  if seen then return seen end
  local MR = DR.MiniRoute
  local t = MR and MR.RADIUS and (indoors and MR.RADIUS.indoor or MR.RADIUS.outdoor)
  if t and t[zoom] and t[zoom + 1] then return radius * t[zoom + 1] / t[zoom] end
  return radius * K.ZOOM_RATIO
end

local function indoorsNow()
  if type(IsIndoors) ~= "function" then return false end
  local ok, v = pcall(IsIndoors)
  return ok and DR.Plain(v) and true or false
end

-- Your own zoom back, for the minimap's mode you are in (indoors or outdoors: the game keeps one zoom for each).
function Zoom.Restore()
  local mm = Mini.mm
  local indoors = indoorsNow()
  local own = Zoom.own[indoors]
  if mm and own ~= nil and mm.SetZoom then mm:SetZoom(own) end
  Zoom.own, Zoom.set, Zoom.handUntil, Zoom.fitAt = {}, {}, 0, nil
end

-- One look (now): a zoom you changed by hand pauses it; else one level toward what Zoom.Step wants. Returns the level.
function Zoom.Tick(now)
  local mm = Mini.mm
  if not (mm and mm.GetZoom and mm.SetZoom) then return nil end
  if not (Mini.inside and Mini.On() and Zoom.On()) then
    if next(Zoom.own) then Zoom.Restore() end
    return nil
  end
  local cur, indoors = tonumber(DR.Plain(mm:GetZoom())), indoorsNow()
  if not cur then return nil end
  if Zoom.set[indoors] ~= nil and Zoom.set[indoors] ~= cur then Zoom.handUntil = now + K.ZOOM_HAND_SEC end
  Zoom.set[indoors] = cur
  local MR = DR.MiniRoute
  local radius = MR and MR.Radius(mm)
  if radius then Zoom.seen[indoors][cur] = radius end
  if now < Zoom.handUntil then return cur end
  local f, s = Mini:Leg(now)
  if not f then return cur end
  Zoom.np = Mini.Ahead(f, s, Zoom.P, Zoom.Z, Zoom.np)
  Zoom.np = D.PaintCut(Mini.map, f, Zoom.P, Zoom.Z, Zoom.np) -- #1259: the dots shown, to the stairs
  local levels = mm.GetZoomLevels and tonumber(DR.Plain(mm:GetZoomLevels())) or 6
  local need, inner = Zoom.Need(Zoom.P, Zoom.np), Zoom.Inner(radius or 0, cur, indoors)
  if Zoom.Fits(need, cur, levels, inner) then Zoom.fitAt = Zoom.fitAt or now else Zoom.fitAt = nil end -- since when it fits
  local want = Zoom.Step(need, radius, cur, levels, inner, Zoom.fitAt and now - Zoom.fitAt or 0)
  if Mini.Big and Mini.Big.on then want = cur > 0 and cur - 1 or 0 end -- #1096: the big minimap shows the widest view
  if want ~= cur then
    if Zoom.own[indoors] == nil then Zoom.own[indoors] = cur end
    mm:SetZoom(want)
    Zoom.set[indoors], Zoom.fitAt = want, nil
    Mini:Mark()
  end
  return want
end

local tick = DR.Safe("dungeon minimap zoom", function() Zoom.Tick((GetTime and GetTime()) or 0) end)
if type(CreateFrame) == "function" then
  CreateFrame("Frame"):SetScript("OnUpdate", function(_, dt)
    if not Mini.inside and not next(Zoom.own) then return end
    Zoom.acc = Zoom.acc + (tonumber(dt) or 0)
    if Zoom.acc < K.ZOOM_SEC then return end
    Zoom.acc = 0
    tick()
  end)
end
DR:On("PLAYER_LEAVING_WORLD", DR.Safe("dungeon minimap zoom", function() if next(Zoom.own) then Zoom.Restore() end end))
