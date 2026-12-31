-- Dungeon route on the minimap (#1088): inside an instance, the walk to the dungeon card's next boss as dots on the
-- minimap, placed from the position estimate (Pos.lua: the client gives no position or facing there).
-- Off: settings.dungeonMinimap = false. A minimap that turns shows none: there is no facing to turn the dots by.
local DR = DingRush
local D = DR.Dungeon
local Pos = D.Pos

local sqrt, floor, min, max, abs, cos, sin = math.sqrt, math.floor, math.min, math.max, math.abs, math.cos, math.sin
local type, tonumber, tostring, lower = type, tonumber, tostring, string.lower
local atan2 = math.atan2 or math.atan

local Mini = { K = { TICK = 0.05, IDLE = 0.25, PATH = 0.5, GAP = 8, DOT = 5, CHEVRON = 4, ARROW = 11, RING = 14,
  EDGE = 0.93, NEAR = 8, MAX = 400, LEVEL_YD = 9, OTHER_A = 0.4, SURE_YD = 30, WIDE_YD = 80, WIDE_A = 0.45, LEAD = 0.75,
  LATER_A = 0.75, WHEEL_YD = 3, DRAG_MIN = 3, RIM = 16, STRIP_SEC = 0.5, STRIP_Y = 16, STRIP_W = 70,
  BIG = 2.4, BIG_X = 24, BIG_Y = 70, BIG_BOSSES = 6, BIG_LEGS = 2, BIG_RING = 18, BIG_STEPS = 3, BIG_BTN = 18,
  ZOOM_SEC = 0.5, ZOOM_OUT = 0.85, ZOOM_IN = 0.75, ZOOM_MIN_YD = 60, ZOOM_TURN = 35, ZOOM_NEAR = 8, ZOOM_MARGIN = 10,
  ZOOM_HAND_SEC = 20, ZOOM_RATIO = 0.75, ZOOM_CALM = 20, COLOR = { 1, 0.85, 0.1 }, LATER = { 0.8, 0.8, 0.82 } } } -- docs: Loaded.lua
D.Mini = Mini
local K = Mini.K
local MOVE, TURN, SHAPE_SEC = 0.3, 0.01, 5 -- a redraw past this many yards or radians; the minimap's shape is read this often

local function settings() return DR.U and DR.U.settings and DR.U.settings() or {} end
function Mini.On() return settings().dungeonMinimap ~= false end

-- Leg f (Pos.Leg) from s yards on into P (x1, y1, ...) and Z (heights): where you are, then its later corners; had: the
-- count P held before. Returns the count.
local function ahead(f, s, P, Z, had)
  local pts, zs, n, d = f.pts, f.z, 0, max(0, s)
  for i = 1, #pts - 3, 2 do
    local ax, ay, bx, by = pts[i], pts[i + 1], pts[i + 2], pts[i + 3]
    if n == 0 then
      local l = sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
      if d <= l then
        local t, k = l > 0 and d / l or 0, (i + 1) / 2
        local za, zb = zs[k], zs[k + 1]
        n = 1
        P[1], P[2], Z[1] = ax + (bx - ax) * t, ay + (by - ay) * t, za and zb and (za + (zb - za) * t) or za or zb
      else
        d = d - l
      end
    end
    if n > 0 then
      n = n + 1
      P[2 * n - 1], P[2 * n], Z[n] = bx, by, zs[(i + 3) / 2]
    end
  end
  for k = n + 1, had or 0 do P[2 * k - 1], P[2 * k], Z[k] = nil, nil, nil end
  return n
end
Mini.Ahead = ahead

local function inside(x, y, lim, square)
  if square then return abs(x) <= lim and abs(y) <= lim end
  return x * x + y * y <= lim * lim
end

-- The walk's two marks (px from the centre): the boss (rx, ry) when it is in view, and where the walk first leaves the
-- view (ex, ey, on the edge: #1093); nil for the one that is not there.
local function marks(P, np, cs, sn, ppy, lim, square, hx, hy)
  local ax, ay, bx, by, ex, ey = 0, 0, 0, 0, nil, nil
  for i = 2, np do
    local north, east = P[2 * i - 1] - hx, hy - P[2 * i]
    bx, by = (east * cs + north * sn) * ppy, (north * cs - east * sn) * ppy
    if not ex and not inside(bx, by, lim, square) then
      local lo, hi = 0, 1 -- the first point outside, between the corner still inside and this one
      for _ = 1, 12 do
        local m = (lo + hi) / 2
        if inside(ax + (bx - ax) * m, ay + (by - ay) * m, lim, square) then lo = m else hi = m end
      end
      ex, ey = ax + (bx - ax) * hi, ay + (by - ay) * hi
    end
    ax, ay = bx, by
  end
  if inside(bx, by, lim, square) then return bx, by, ex, ey end
  return nil, nil, ex, ey
end

-- Fills list[n0 + 1..n] and returns n, ring x, ring y, exit x, exit y: the dots {x, y, a, ang} (px from the centre, y up;
-- a = alpha, ang = a chevron's turn) of the walk P / Z (np points) on a minimap of half px / radius yd centred on hx, hy,
-- hz (the walk's start when not given: you). Counted from the walk's end back, so they hold still as you walk.
local function dotsInto(list, P, Z, np, radius, half, facing, square, n0, hx, hy, hz)
  local n = n0 or 0
  if not (np and np >= 2 and radius and radius > 0 and half and half > 0) then return n end
  local ppy = half / radius
  local step, lim, near = K.GAP / ppy, half * K.EDGE, K.NEAR
  local cs, sn = cos(facing or 0), sin(facing or 0)
  if not hx then hx, hy, hz = P[1], P[2], Z[1] end
  local rx, ry, ex, ey = marks(P, np, cs, sn, ppy, lim, square, hx, hy)
  local reach, len = radius * 1.5 + step, 0
  for i = 1, np - 1 do len = len + sqrt((P[2 * i + 1] - P[2 * i - 1]) ^ 2 + (P[2 * i + 2] - P[2 * i]) ^ 2) end
  local k = floor(len / step) -- this dot's number from the boss: it stands k steps before it
  local d, pos = len - k * step, 0
  for i = 1, np - 1 do
    local ax, ay = P[2 * i - 1], P[2 * i]
    local dx, dy = P[2 * i + 1] - ax, P[2 * i + 2] - ay
    local l = sqrt(dx * dx + dy * dy)
    if l > 0 and d <= pos + l and k >= 1 then
      -- a piece far from you shows no dot: only the count goes on
      local t = max(0, min(1, ((hx - ax) * dx + (hy - ay) * dy) / (l * l)))
      local cx, cy = ax + dx * t - hx, ay + dy * t - hy
      if cx * cx + cy * cy > reach * reach then
        local skip = floor((pos + l - d) / step) + 1
        d, k = d + skip * step, k - skip
      else
        local ang = atan2(dy * sn + dx * cs, dx * sn - dy * cs)
        local za, zb = Z[i], Z[i + 1]
        while d <= pos + l and k >= 1 do
          local u = (d - pos) / l
          local north, east = ax + dx * u - hx, hy - (ay + dy * u)
          local x, y = (east * cs + north * sn) * ppy, (north * cs - east * sn) * ppy
          local r2 = x * x + y * y
          if inside(x, y, lim, square) and r2 >= near * near then
            n = n + 1
            local s = list[n]
            if not s then s = {}; list[n] = s end
            local z = za and zb and (za + (zb - za) * u) or za or zb
            s.x, s.y, s.ang = x, y, (k % K.CHEVRON == 0) and ang or nil
            s.a = (hz and z and abs(z - hz) > K.LEVEL_YD) and K.OTHER_A or 1
            if n >= K.MAX then return n, rx, ry, ex, ey end
          end
          d, k = d + step, k - 1
        end
      end
    end
    pos = pos + l
  end
  return n, rx, ry, ex, ey
end

-- Mini.Dots(P, Z, np, radius, half, facing, square) -> a new list of the dots, the ring's x, y, the exit's x, y (the
-- tests' entry).
function Mini.Dots(P, Z, np, radius, half, facing, square)
  local list = {}
  local n, rx, ry, ex, ey = dotsInto(list, P, Z, np, radius, half, facing, square)
  for k = #list, n + 1, -1 do list[k] = nil end
  return list, rx, ry, ex, ey
end

-- How loud the line is for an estimate within r yards: 1 up to SURE_YD, down to WIDE_A at WIDE_YD.
function Mini.Sure(r)
  r = tonumber(r) or 0
  if r <= K.SURE_YD then return 1 end
  if r >= K.WIDE_YD then return K.WIDE_A end
  return 1 - (1 - K.WIDE_A) * (r - K.SURE_YD) / (K.WIDE_YD - K.SURE_YD)
end

-- The leg to draw and how far along it you are: the estimate's own while it follows one, else ours from where it
-- stands; between the estimate's ticks your speed carries you on (at most LEAD s). Returns leg, yards, estimate; nil, why.
function Mini:Leg(now)
  if now - (self.seenAt or -1e9) >= K.PATH or now < (self.seenAt or 0) then
    self.seenAt = now
    local e = D.Here and D:Here()
    local map = e and tonumber(e.instance) or nil
    local _, b = Pos.Goal(map, e)
    self.e, self.map, self.who = e, map, b and b.name or false
    self.left = not b and e and D.NextBoss and D:NextBoss(e) and true or false -- a boss is left, but none has a place
  end
  local e, map, S = self.e, self.map, Pos.state
  local st = map and S.map == map and S.st or nil
  if not st then return nil, map and "pos" or "out" end
  if not (DR.DungeonWalk and DR.DungeonWalk[map]) then return nil, "nograph" end
  local f = st.follow
  if not (type(f) == "table" and st.src == "route" and f.who == self.who) then
    if self.legSt ~= st or self.legX ~= st.x or self.legY ~= st.y or self.legWho ~= self.who then
      self.leg = self.who and Pos.Leg(map, e, st.x, st.y, st.z) or false
      self.legSt, self.legX, self.legY, self.legWho = st, st.x, st.y, self.who
    end
    f = self.leg
    if not f then return nil, self.who and "noway" or (self.left and "noplace" or "done") end
  end
  local s = f.at or 0
  local sp = DR.Speed and DR.Speed()
  if Pos.Fight then sp = (Pos.Fight.Speed(sp) or 0) * Pos.Fight.Factor() end -- in a fight the game hides the speed
  sp = sp or 0
  if sp > 0 and not Pos.facing and st.src ~= "area" and st.src ~= "game" and (st.r or 0) <= Pos.K.ROUTE_MAX then
    s = s + min(max(0, now - (S.t or now)), K.LEAD) * sp
  end
  if s >= f.len then return nil, "there" end
  return f, s, st
end

function Mini:Mark() self.seenAt, self.sLeg = nil, nil end

-- Texture t off, or on at x, y (px from the minimap's centre) in colour c, alpha a; only what changed goes to the game.
local function put(t, f, x, y, a, c)
  if not x then
    if t.drOn then t.drOn = false; t:Hide() end
    return
  end
  if t.drA ~= a or t.drC ~= c then
    t.drA, t.drC = a, c
    t:SetVertexColor(c[1], c[2], c[3], a)
  end
  if t.drX ~= x or t.drY ~= y then
    t.drX, t.drY = x, y
    t:SetPoint("CENTER", f, "CENTER", x, y) -- one anchor: SetPoint replaces it
  end
  if not t.drOn then t.drOn = true; t:Show() end
end

function Mini:Hide()
  local dots, arrows = self.dotTex, self.arrowTex
  for k = 1, self.nd or 0 do put(dots[k]) end
  for k = 1, self.na or 0 do put(arrows[k]) end
  if self.ring then put(self.ring) end
  if self.rim then put(self.rim) end
  if Mini.Big and Mini.Big.Hide then Mini.Big.Hide() end
  self.nd, self.na, self.n, self.sLeg, self.ringX, self.ringY, self.later = 0, 0, 0, nil, nil, nil, nil -- then a full draw
end

-- Once a session: why a turning minimap shows no route.
function Mini.TellTurns()
  if Mini.told then return end
  Mini.told = true
  DR.Print("the dungeon route needs a minimap that does not turn: untick Rotate Minimap in the game's options (or /dr dungeon minimap off)")
end

-- The frame over the minimap (its OnUpdate is the tick, idle outside an instance); nil when there is no minimap.
function Mini:Setup()
  if self.frame ~= nil then return self.frame end
  local mm = _G.Minimap
  if type(mm) ~= "table" or not CreateFrame then return nil end
  local f = CreateFrame("Frame", "DingRushDungeonMinimap", mm)
  f:SetAllPoints(mm)
  local lvl = mm.GetFrameLevel and tonumber(mm:GetFrameLevel()) or 0
  if f.SetFrameLevel then f:SetFrameLevel(lvl + 3) end
  if f.EnableMouse then f:EnableMouse(false) end
  self.frame, self.mm, self.dotTex, self.arrowTex, self.list, self.P, self.Z = f, mm, {}, {}, {}, {}, {}
  self.nd, self.na, self.n, self.np, self.acc, self.idle = 0, 0, 0, 0, 0, true
  local ring = f:CreateTexture(nil, "OVERLAY")
  ring:SetTexture(D.ART_MARK and D.ART_MARK.RING_TEX or "Interface\\AddOns\\DingRush\\media\\MapBadge")
  ring:SetSize(K.RING, K.RING)
  ring:Hide()
  ring.drOn = false
  self.ring = ring
  local rim = f:CreateTexture(nil, "OVERLAY", nil, 3)
  rim:SetTexture(D.ROUTE.ARROW_TEX)
  rim:SetSize(K.RIM, K.RIM)
  rim:Hide()
  rim.drOn = false
  self.rim = rim
  local tick = DR.Safe("dungeon minimap tick", function() Mini:Draw() end)
  f:SetScript("OnUpdate", function(_, dt)
    if not Mini.inside then return end
    local acc = (Mini.acc or 0) + (tonumber(dt) or 0)
    Mini.acc = acc
    if acc < (Mini.idle and K.IDLE or K.TICK) then return end
    Mini.acc = 0
    tick()
  end)
  return f
end

-- A pooled texture of kind tex and size px.
local function texture(f, pool, k, tex, size)
  local t = pool[k]
  if not t then
    t = f:CreateTexture(nil, "OVERLAY")
    t:SetTexture(tex)
    t:SetSize(size, size)
    t:Hide()
    t.drOn = false
    pool[k] = t
  end
  return t
end

-- Place the dots. Returns the list ({x, y, a, ang}, reused: read, don't keep) and its count; nil with Mini.why when
-- there is nothing to draw. With nothing moved since the last draw it returns early and the tick slows to IDLE.
function Mini:Draw(now)
  local f = self.frame
  if not f then return nil end
  now = now or (GetTime and GetTime()) or 0
  self.idle = true
  if not Mini.On() then self.why = "off"; self:Hide(); return nil end
  local leg, s, st = self:Leg(now)
  if not leg then self.why = s; self:Hide(); return nil end
  local MR = DR.MiniRoute
  local facing = MR and MR.Facing()
  if not facing then self.why = "turns"; self:Hide(); Mini.TellTurns(); return nil end
  self.why = nil
  local mm = self.mm
  if not self.half or now - (self.shapeAt or -1e9) >= SHAPE_SEC or now < (self.shapeAt or 0) then
    self.shapeAt = now
    local w = f.GetWidth and tonumber(f:GetWidth()) or nil -- the route frame's own px (a big minimap scales only itself)
    if not w or w <= 0 then w = mm.GetWidth and tonumber(mm:GetWidth()) or 140 end
    self.half = w / 2
    local okS, shape = false, nil
    if GetMinimapShape then okS, shape = pcall(GetMinimapShape) end
    self.square = okS and shape == "SQUARE" or false
  end
  local half, square, radius, a = self.half, self.square, MR.Radius(mm), Mini.Sure(st.r)
  local c = K.COLOR
  if not leg.direct then a, c = a * K.LATER_A, K.LATER end -- the card's next boss has no place: a later one, in grey
  local ox, oy = self.dragX or 0, self.dragY or 0 -- a drag by hand (MiniFix.lua) carries the dots with the cursor
  if self.sLeg == leg and self.sH == half and self.sQ == square and self.sR == radius and self.sA == a
    and abs(s - self.sS) <= MOVE and abs(facing - self.sF) <= TURN and self.sOx == ox and self.sOy == oy then
    return self.list, self.n
  end
  self.idle = false
  self.sLeg, self.sH, self.sQ, self.sR, self.sA, self.sS, self.sF = leg, half, square, radius, a, s, facing
  self.sOx, self.sOy = ox, oy
  self.np = ahead(leg, s, self.P, self.Z, self.np)
  self.np, self.floor, self.cut = D.PaintCut(self.map, leg, self.P, self.Z, self.np) -- #1259: to the stairs
  local list = self.list
  local n, rx, ry, ex, ey = dotsInto(list, self.P, self.Z, self.np, radius, half, facing, square)
  if self.cut then rx, ry = nil, nil end -- it ends at the stairs: no boss ring there
  local RS = D.ROUTE
  local dots, arrows, nd, na = self.dotTex, self.arrowTex, 0, 0
  local turn = DR.Map and DR.Map.Turn
  for k = 1, n do
    local d = list[k]
    local t
    if d.ang then
      na = na + 1
      t = texture(f, arrows, na, RS.ARROW_TEX, K.ARROW)
      if t.drAng ~= d.ang then
        t.drAng = d.ang
        if turn then turn(t, d.ang) elseif t.SetRotation then t:SetRotation(d.ang) end
      end
    else
      nd = nd + 1
      t = texture(f, dots, nd, RS.DOT_TEX, K.DOT)
    end
    put(t, f, d.x + ox, d.y + oy, d.a * a, c)
  end
  for k = nd + 1, self.nd or 0 do put(dots[k]) end
  for k = na + 1, self.na or 0 do put(arrows[k]) end
  self.nd, self.na, self.n, self.ringX, self.ringY = nd, na, n, rx, ry
  local Big = Mini.Big
  local big = Big and Big.on -- #1096: the big minimap draws its own numbered ring at every boss
  put(self.ring, f, not big and rx and rx + ox or nil, ry and ry + oy, a, c)
  local rim = self.rim -- #1093: where the walk leaves the view, a wedge pointing out
  if ex then
    local ang = atan2(ey, ex)
    if rim.drAng ~= ang then
      rim.drAng = ang
      if turn then turn(rim, ang) elseif rim.SetRotation then rim:SetRotation(ang) end
    end
  end
  put(rim, f, ex and ex + ox, ey and ey + oy, a, c)
  self.rimX, self.rimY = ex, ey
  self.later = (not leg.direct) and leg.who or nil
  if big then Big.Draw(self, leg, s, radius, half, facing, square, a, ox, oy) end
  return list, n
end

Mini._ = { put = put, texture = texture, dotsInto = dotsInto, inside = inside }

-- Why there is no route on the minimap now, in words, or that it leads to a later boss; nil while it shows the next.
local WHY = { off = "It is off.", out = "You are not in a dungeon.", nograph = "This dungeon has no walking map yet.",
  noway = "No way found from your place to the next boss.", done = "No boss is left on the dungeon card's list.",
  noplace = "No boss left on the card has a known place yet.",
  there = "You are at the boss.", turns = "The minimap turns: untick Rotate Minimap in the game's options." }
function Mini.Reason(why)
  if why == "pos" then return D.MapPosWhy and D.MapPosWhy() or "No position yet." end
  return why and WHY[why] or nil
end
function Mini.Words()
  if not Mini.why and Mini.later then
    return "The next boss has no known place yet: the grey dots lead to " .. tostring(Mini.later) .. "."
  end
  if Mini.why == "done" then -- #1508: no next boss named is not "none left"
    local e = D:Here()
    local text = e and D.LeftText(e)
    if text then return text end
  end
  return Mini.Reason(Mini.why)
end

-- Inside an instance the tick runs; outside it costs one test a frame.
function Mini.Zone()
  Mini.inside = (IsInInstance and IsInInstance()) and true or false
  Mini:Mark()
  if not Mini.inside and Mini.frame then Mini:Hide() end
end

local safe = function(fn) return DR.Safe("dungeon minimap", fn) end
DR:On("PLAYER_LOGIN", function()
  if C_Timer and C_Timer.After then C_Timer.After(0, safe(function() Mini:Setup() end)) end
end)
DR:On("PLAYER_ENTERING_WORLD", safe(Mini.Zone))
DR:On("ZONE_CHANGED_NEW_AREA", safe(Mini.Zone))

-- /dr dungeon minimap [on | off]: the route on the minimap on or off, and why it shows nothing.
local base = DR.commands.dungeon
DR.commands.dungeon = function(rest, mode)
  local cmd = lower(tostring(rest or "")):gsub("^%s+", ""):gsub("%s+$", "")
  local arg = cmd:match("^minimap%s*(.*)$")
  if not arg then return base(rest, mode) end
  local on = not Mini.On()
  if arg == "on" or arg == "off" then on = arg == "on" end
  local S = DR.Settings
  if S and S.Set and S.byKey and S.byKey.dungeonMinimap then S.Set("dungeonMinimap", on)
  else settings().dungeonMinimap = (not on) and false or nil end
  Mini:Mark()
  if Mini.frame then Mini:Draw() end
  local words = on and Mini.Words() or nil
  DR.Print("the dungeon route on the minimap is " .. (on and "on" or "off") .. (words and (". " .. words) or ""))
end
