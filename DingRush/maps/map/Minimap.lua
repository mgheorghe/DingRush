-- Map, part 3/3: the route on the minimap (#162): the current leg and the next as dots on a frame over it.
local _, DR = ...
local Map = DR.Map
local C = Map.C
local floor, min, max, sqrt, cos, sin, type, ipairs, tonumber = math.floor, math.min, math.max, math.sqrt, math.cos, math.sin, type, ipairs, tonumber
local ART, settings, knownWay = Map._.ART, Map._.settings, Map._.knownWay

-- #162: the route on the minimap: the current leg and the next C.LEGS - 1 as dots in the leg colours on a frame over
-- it with pooled textures (nothing protected, so it draws in combat too). Ways are looked up once a second out of
-- combat. Off: settings.minimapRoute = false.
do
  local MR = { C = { LEGS = 3, TICK = 0.1, TICK_ROT = 0.067, IDLE = 0.25, WAYS = 1, WAYS_MOVE = 20, WAYS_IDLE = 3, GAP = 9, EDGE = 0.95, MAX = 300,
    SIZE = { 6, 5, 4 }, ALPHA = { 1, 0.85, 0.7 } } }
  DR.MiniRoute = MR
  local MC = MR.C
  local EMPTY = {}
  -- the view radius in yards by zoom, when C_Minimap.GetViewRadius is missing
  MR.RADIUS = { outdoor = { [0] = 233.33, 200, 166.67, 133.33, 100, 66.67 }, indoor = { [0] = 150, 120, 90, 60, 40, 25 } }

  function MR.On() return settings().minimapRoute ~= false end

  local function plain(v)
    if DR.Plain then return DR.Plain(v) end
    return v
  end

  -- Yards from the minimap's centre to its edge.
  function MR.Radius(mm)
    if C_Minimap and C_Minimap.GetViewRadius then
      local ok, r = pcall(C_Minimap.GetViewRadius)
      r = ok and plain(r) or nil
      if type(r) == "number" and r > 0 then return r end
    end
    local zoom = mm and mm.GetZoom and plain(mm:GetZoom()) or 0
    local okI, indoors = false, nil
    if IsIndoors then okI, indoors = pcall(IsIndoors) end
    local t = (okI and plain(indoors)) and MR.RADIUS.indoor or MR.RADIUS.outdoor
    return t[tonumber(zoom) or 0] or t[0]
  end

  -- The minimap's turn: 0 when it does not rotate, your facing when it does; nil when it rotates and the facing
  -- can't be read (then no dots: they would be wrong).
  function MR.Facing()
    local rotate = false
    if C_CVar and C_CVar.GetCVarBool then
      local ok, v = pcall(C_CVar.GetCVarBool, "rotateMinimap")
      rotate = ok and plain(v) and true or false
    elseif GetCVar then
      local ok, v = pcall(GetCVar, "rotateMinimap")
      rotate = ok and plain(v) == "1"
    end
    if not rotate then return 0 end
    local ok, f = false, nil
    if GetPlayerFacing then ok, f = pcall(GetPlayerFacing) end
    f = ok and plain(f) or nil
    if type(f) == "number" then return f end
    return nil
  end

    -- Pixels from the minimap's centre (right, up) of a point north and west yards from you.
  function MR.Project(north, west, facing, ppy)
    local east = -west
    local cs, sn = cos(facing or 0), sin(facing or 0)
    return (east * cs + north * sn) * ppy, (-east * sn + north * cs) * ppy
  end

  local function trim(out, n)
    for k = #out, n + 1, -1 do out[k] = nil end
    return n
  end
    -- Fills out[1..n] and returns n: the dots {x, y, n} (pixels from the centre, y up; pooled) of legs {{n, pts}} seen
    -- from here on a minimap of `half` px / `radius` yd; at most C.MAX, none on a gap or past C.EDGE, spaced C.GAP px
    -- from each leg's end back so they hold still as you walk.
  local function dotsInto(out, pool, here, legs, radius, half, facing, square)
    if not (here and radius and radius > 0 and half and half > 0) then return trim(out, 0) end
    local n = 0
    local ppy = half / radius
    local lim = half * MC.EDGE
    local step = MC.GAP / ppy
    local reach = radius * 1.5 + step
    local abs = math.abs
    for li = 1, #legs do
      local L = legs[li]
      local pts = L.pts or EMPTY
      local carry = step * 0.5
      for i = #pts, 2, -1 do
        local p, q = pts[i], pts[i - 1]
        local dx, dy = q.wx - p.wx, q.wy - p.wy
        local len = sqrt(dx * dx + dy * dy)
        if p.gap then
          carry = step * 0.5
        elseif len > 0 then
          -- far from you: no dot of it can show, only the spacing goes on
          local t = max(0, min(1, ((here.wx - p.wx) * dx + (here.wy - p.wy) * dy) / (len * len)))
          local cx, cy = p.wx + dx * t - here.wx, p.wy + dy * t - here.wy
          local d = carry
          if cx * cx + cy * cy <= reach * reach then
            while d <= len do
              local wx, wy = p.wx + dx * d / len, p.wy + dy * d / len
              local x, y = MR.Project(wy - here.wy, wx - here.wx, facing, ppy)
              local ok
              if square then ok = abs(x) <= lim and abs(y) <= lim else ok = x * x + y * y <= lim * lim end
              if ok then
                n = n + 1
                local slot = pool[n]
                if not slot then slot = {}; pool[n] = slot end
                slot.x, slot.y, slot.n = x, y, L.n
                out[n] = slot
                if n >= MC.MAX then return trim(out, n) end
              end
              d = d + step
            end
          elseif d <= len then
            d = d + (floor((len - d) / step) + 1) * step
          end
          carry = d - len
        end
      end
    end
    return trim(out, n)
  end
  MR.DotsInto = dotsInto

  function MR.Dots(here, legs, radius, half, facing, square)
    local out = {}
    dotsInto(out, {}, here, legs or EMPTY, radius, half, facing, square)
    return out
  end

  -- a way's points {map, x, y[, gap]} as Roads.World yards {wx, wy[, gap]} on one instance; nil with fewer than 2
  local function toWorld(pts)
    local R = DR.Roads
    if not (R and R.World) then return nil end
    local out, inst, gap = {}, nil, false
    for _, p in ipairs(pts) do
      local wx, wy, i = R.World(p.map, p.x, p.y)
      if wx and (inst == nil or i == inst) then
        inst = i
        out[#out + 1] = { wx = wx, wy = wy, gap = ((p.gap or gap) and #out > 0) or nil }
        gap = false
      else
        gap = true
      end
    end
    if #out < 2 then return nil end
    return out, inst
  end

  -- Does Journeys draw the journey to our pin on the minimap now? Then our first leg is its.
  function MR.JourneyHasLeg1()
    local ok, yes = pcall(function()
      local ns = _G.NaowhForever
      local Jy = type(ns) == "table" and ns.Journeys
      local N = DR.Nav
      local pin = N and N.pin
      if not (type(Jy) == "table" and pin and pin.details and type(ns.JourneyDetails) == "function") then return false end
      if ns.JourneyDetails() ~= pin.details then return false end
      if type(Jy.On) == "function" and not Jy.On() then return false end
      local S = Jy.Settings
      if type(S) == "table" and type(S.Get) == "function" and not S.Get("minimapRoute") then return false end
      local G = Jy.Guide
      if type(G) == "table" and type(G.Points) == "function" then return G.Points() ~= nil end
      return true
    end)
    return ok and yes and true or false
  end

  -- The legs to draw from here {map, x, y}: {{n, pts (world), inst}}; the first starts at you.
  function MR:Ways(here)
    local legs = {}
    local okR, main = pcall(Map.Routes, Map, true)
    if not (okR and type(main) == "table" and here) then return legs end
    local prev = { map = here.map, x = here.x, y = here.y, player = true }
    local skip1 = MR.JourneyHasLeg1()
    for k, p in ipairs(main) do
      if k > MC.LEGS then break end
      local leg = Map.LegOf(prev, p)
      if not leg or leg == "far" then
        local way, how = Map.Way(prev, p)
        if not leg or knownWay(how) then
          local pts = knownWay(how) and way or { prev, p }
          local w, inst = toWorld(pts)
          if w and not (k == 1 and skip1) then legs[#legs + 1] = { n = k, pts = w, inst = inst } end
        end
      end
      prev = p
    end
    return legs
  end

  function MR:Mark() self.dirty = true end

  function MR:Hide()
    local dots = self.dots
    if dots then
      for k = 1, self.nDots or 0 do
        local t = dots[k]
        if t then t:Hide(); t.lpShown = false end
      end
    end
    self.nDots, self.sl = 0, nil -- nothing drawn: the next draw is a full one
  end

  -- The frame over the minimap (its OnUpdate is the tick); false when there is no minimap.
  function MR:Setup()
    if self.frame ~= nil then return self.frame end
    local mm = _G.Minimap
    if type(mm) ~= "table" or not CreateFrame then return nil end
    local f = CreateFrame("Frame", "DingRushMinimapRoute", mm)
    f:SetAllPoints(mm)
    local lvl = mm.GetFrameLevel and tonumber(mm:GetFrameLevel()) or 0
    if f.SetFrameLevel then f:SetFrameLevel(lvl + 2) end
    if f.EnableMouse then f:EnableMouse(false) end
    self.frame, self.mm, self.dots, self.nDots, self.acc, self.dirty = f, mm, {}, 0, 0, true
    self.out, self.pool, self.lw, self.here, self.p1 = {}, {}, {}, {}, { n = 1, pts = { {} } }
    -- the per-frame part is plain (no Safe wrapper: it would make a string and a pcall every frame); the tick is the Safe one
    local tick = DR.Safe("minimap route tick", function() MR:Draw() end)
    f:SetScript("OnUpdate", function(_, dt)
      local acc = (MR.acc or 0) + (tonumber(dt) or 0)
      MR.acc = acc
      -- TICK_ROT caps placements at 15 a second while the minimap turns; standing still it asks only every IDLE s
      if acc < (MR.rotating and MC.TICK_ROT or MR.idle and MC.IDLE or MC.TICK) then return end
      MR.acc = 0
      tick()
    end)
    return f
  end

    -- Place the dots (ways again once a second, out of combat). Returns the dots ({x, y, n}, reused: read, don't keep).
    -- With nothing moved since the last draw it returns early; a dot's colour, alpha and size change only with its leg.
  local MOVE, TURN, SHAPE_SEC = 0.5, 0.01, 5
  function MR:Draw()
    local f = self.frame
    if not f then return nil end
    local m, x, y = DR.Pos()
    x, y = plain(x), plain(y)
    self.idle = true
    if not (MR.On() and m and type(x) == "number" and type(y) == "number") then self:Hide() return nil end
    local now = GetTime and GetTime() or 0
    local fight = InCombatLockdown and InCombatLockdown()
    local R = DR.Roads
    local hx, hy, hi
    if R and R.World then hx, hy, hi = R.World(m, x, y) end
    -- ways again (they make tables): when marked, the route moved on, you walked WAYS_MOVE yd (at most once a WAYS s) or
    -- WAYS_IDLE s passed (the errand has no mark)
    if not fight then
      local N, n = DR.Nav, DingRushLog and DingRushLog.nav
      local rt, st, qg = N and N.route, N and N.steps, DR.Gen and DR.Gen.quest
      local step = n and n.step
      local age = now - (self.waysAt or -1e9)
      local far = hx and self.wsX and (self.wSet and math.abs(hx - self.wsX) + math.abs(hy - self.wsY) >= MC.WAYS_MOVE) and age >= MC.WAYS
      local moved = self.wSet and (self.wRt ~= rt or self.wSt ~= st or self.wStep ~= step or self.wQg ~= qg)
      if self.dirty or not self.legs or age >= MC.WAYS_IDLE or far or moved then
        self.dirty, self.waysAt = false, now
        self.wSet, self.wsX, self.wsY, self.wRt, self.wSt, self.wStep, self.wQg = true, hx, hy, rt, st, step, qg
        self.legs = self:Ways({ map = m, x = x, y = y })
      end
    end
    local facing = MR.Facing()
    self.rotating = facing ~= 0
    local legs = self.legs
    if not (hx and facing and legs and legs[1]) then self:Hide() return nil end
    local mm = self.mm
    -- the minimap's width and shape change next to never: read them every SHAPE_SEC seconds
    if not self.half or now - (self.shapeAt or -1e9) >= SHAPE_SEC or now < (self.shapeAt or 0) then
      self.shapeAt = now
      self.half = (mm.GetWidth and tonumber(mm:GetWidth()) or 140) / 2
      local square = false
      if GetMinimapShape then
        local okS, shape = pcall(GetMinimapShape)
        square = okS and shape == "SQUARE"
      end
      self.square = square
    end
    local half, square = self.half, self.square
    local radius = MR.Radius(mm)
    local out = self.out
    if self.sl == legs and self.sinst == hi and self.sh == half and self.sq == square and self.sr == radius
      and math.abs(hx - self.sx) <= MOVE and math.abs(hy - self.sy) <= MOVE and math.abs(facing - self.sf) <= TURN then
      return out -- idle stays true: the tick asks less often
    end
    self.idle = false
    MR.placed = (MR.placed or 0) + 1 -- the count the perf block reads
    self.sl, self.sinst, self.sh, self.sq, self.sr, self.sx, self.sy, self.sf = legs, hi, half, square, radius, hx, hy, facing
    -- the legs on your instance; the first starts where you stand now (reused tables)
    local lw, p1 = self.lw, self.p1
    local nl = 0
    for i = 1, #legs do
      local L = legs[i]
      if L.inst == hi then
        nl = nl + 1
        if L.n == 1 then
          local pts = p1.pts
          local head = pts[1]
          head.wx, head.wy = hx, hy
          local np = #L.pts
          for k = 2, np do pts[k] = L.pts[k] end
          for k = #pts, np + 1, -1 do pts[k] = nil end
          lw[nl] = p1
        else
          lw[nl] = L
        end
      end
    end
    for k = #lw, nl + 1, -1 do lw[k] = nil end
    local here = self.here
    here.wx, here.wy = hx, hy
    local n = MR.DotsInto(out, self.pool, here, lw, radius, half, facing, square)
    local dots, old = self.dots, self.nDots or 0
    for k = 1, n do
      local d = out[k]
      local t = dots[k]
      if not t then
        t = f:CreateTexture(nil, "OVERLAY")
        t:SetTexture(ART.dot)
        dots[k] = t
      end
      if t.lpN ~= d.n then
        t.lpN = d.n
        local c = Map.LegColor(d.n)
        local rank = min(#MC.SIZE, max(1, tonumber(d.n) or 1))
        t:SetVertexColor(c[1], c[2], c[3])
        t:SetAlpha(MC.ALPHA[rank])
        t:SetSize(MC.SIZE[rank], MC.SIZE[rank])
      end
      -- one anchor: SetPoint replaces it (no ClearAllPoints)
      if t.lpX ~= d.x or t.lpY ~= d.y then
        t.lpX, t.lpY = d.x, d.y
        t:SetPoint("CENTER", f, "CENTER", d.x, d.y)
      end
      if not t.lpShown then t.lpShown = true; t:Show() end
    end
    for k = n + 1, old do
      local t = dots[k]
      if t and t.lpShown then t.lpShown = false; t:Hide() end
    end
    self.nDots = n
    return out
  end

  DR:On("PLAYER_LOGIN", function()
    if C_Timer and C_Timer.After then C_Timer.After(0, DR.Safe("minimap route setup", function() MR:Setup() end)) end
  end)
  DR:On("ZONE_CHANGED_NEW_AREA", function() MR:Mark() end)
  DR:On("PLAYER_REGEN_ENABLED", function() MR:Mark() end)
end
