-- Dungeon ground picture (#1068): the client's terrain minimap tiles (GroundData.lua, drawn by file id) under the floor
-- plan of an outdoor dungeon, placed through D.PlanProject. Tilted (#1080): each tile cut into n x n pieces whose
-- corners sit at the terrain's heights (SetTexCoord + SetVertexOffset); without those the picture is flat-only.
local DR = DingRush
local D = DR.Dungeon

local type, tonumber, ipairs, huge, min, max = type, tonumber, ipairs, math.huge, math.min, math.max

-- ALPHA and TINT dim the picture (the plan's lines stay loudest), SUB its BACKGROUND sublevel, SEAM px of overlap
-- between flat tiles, FILL_K the floor fill's alpha times this over a picture, TONE_* the floor fill's colour there
-- (#1080: light, over the terrain around it), LAND_* the picture of open ground that has no drawn floor (#1557).
D.GROUND = { ALPHA = 0.6, TINT = 0.55, SUB = -7, SEAM = 0.5, FILL_K = 0.8, TONE_R = 0.93, TONE_G = 0.92,
  TONE_B = 0.88, LAND_ALPHA = 0.9, LAND_TINT = 0.8 }
local G = D.GROUND
local no3D = false -- a texture without SetTexCoord or SetVertexOffset was seen: no tilted picture

-- The ground data {size, t = {fid, x, y, ...}, n, h} of a plan's map, or nil.
function D.PlanGroundOf(plan)
  local all, m = DR.DungeonGround, type(plan) == "table" and tonumber(plan.map)
  return type(all) == "table" and m and all[m] or nil
end

local function tilted(g) return type(g.n) == "number" and g.n > 0 and type(g.h) == "table" and not no3D end

-- True when the plan draws its ground picture at this tilt.
-- dark: the level shown is a cave under the open ground (#1557), no picture over it.
function D.PlanHasGround(plan, tilt, dark)
  local g = D.PlanGroundOf(plan)
  return g ~= nil and not dark and ((tilt or 0) == 0 or tilted(g))
end

-- Tests: forget (or set) that the client lacks the tilted picture's texture calls.
function D.PlanGroundNo3D(v) no3D = v and true or false end

-- Plan.lua's fill hook: the floor fill's alpha fa, lowered over a ground picture.
function D.PlanGroundFill(plan, view, fa)
  if fa and fa > 0 and D.PlanHasGround(plan, view and view.tilt, view and view.dark) then return fa * G.FILL_K end
  return fa
end

-- Plan.lua's floor colour over a ground picture (#1080): r, g, b, or nil without one (water keeps its own).
function D.PlanGroundTone(plan, view)
  if D.PlanHasGround(plan, view and view.tilt, view and view.dark) then return G.TONE_R, G.TONE_G, G.TONE_B end
  return nil
end

-- Flat: the tiles in the window {fid, left, top, right, bottom} (px from its centre, py up). Tilted: the pieces
-- {fid, u0, u1, v0, v1, x1, y1 .. x4, y4} (corners upper-left, lower-left, lower-right, upper-right). A reused list, n.
local rects, nR, gx, gy = {}, 0, {}, {}
local function add(...)
  nR = nR + 1
  local e = rects[nR] or {}
  rects[nR] = e
  for k = 1, select("#", ...) do e[k] = select(k, ...) end
  return e
end

local function pieces(view, t, S, g, hw, hh)
  local n, h = g.n, g.h
  local m, d = n + 1, S / n
  for i = 1, #t - 2, 3 do
    local X, Y, base = t[i + 1], t[i + 2], (i - 1) / 3 * m * m
    for a = 0, n do for b = 0, n do
      local k = a * m + b + 1
      gx[k], gy[k] = D.PlanProject(view, X - a * d, Y - b * d, h[base + k] or view.cz)
    end end
    for a = 0, n - 1 do for b = 0, n - 1 do
      local k1, k2 = a * m + b + 1, (a + 1) * m + b + 1
      local x1, y1, x2, y2, x3, y3, x4, y4 = gx[k1], gy[k1], gx[k2], gy[k2], gx[k2 + 1], gy[k2 + 1], gx[k1 + 1], gy[k1 + 1]
      if max(x1, x2, x3, x4) >= -hw and min(x1, x2, x3, x4) <= hw and max(y1, y2, y3, y4) >= -hh
        and min(y1, y2, y3, y4) <= hh then
        add(t[i], b / n, (b + 1) / n, a / n, (a + 1) / n, x1, y1, x2, y2, x3, y3, x4, y4)
      end
    end end
  end
end

function D.PlanGroundList(plan, view)
  nR = 0
  local g = view and view.scale and D.PlanHasGround(plan, view.tilt, view.dark) and D.PlanGroundOf(plan)
  local t, S = g and g.t, g and g.size
  local tilt = view and (view.tilt or 0) ~= 0
  if type(t) == "table" and type(S) == "number" then
    local hw, hh = view.w and view.w / 2 or huge, view.h and view.h / 2 or huge
    if tilt then pieces(view, t, S, g, hw, hh) else
      for i = 1, #t - 2, 3 do
        local l, top = D.PlanProject(view, t[i + 1], t[i + 2])
        local r, b = D.PlanProject(view, t[i + 1] - S, t[i + 2] - S)
        if r >= -hw and l <= hw and top >= -hh and b <= hh then add(t[i], l, top, r, b) end
      end
    end
  end
  for i = nR + 1, #rects do rects[i] = nil end
  return rects, nR, tilt
end

local KEYS = { "cx", "cy", "cz", "scale", "tilt", "lift", "w", "h", "dark", "land" }
local GK = { "ALPHA", "TINT", "SUB", "SEAM", "LAND_ALPHA", "LAND_TINT" }

-- the same plan, view and styles as the last paint
local function same(K, plan, view)
  if K.plan ~= plan or K.view ~= (view and true) or K.no3D ~= no3D then return false end
  for _, k in ipairs(KEYS) do if K[k] ~= (view and view[k]) then return false end end
  for _, k in ipairs(GK) do if K[k] ~= G[k] then return false end end
  return true
end

local function keep(K, plan, view)
  K.plan, K.view, K.no3D = plan, view and true, no3D
  for _, k in ipairs(KEYS) do K[k] = view and view[k] end
  for _, k in ipairs(GK) do K[k] = G[k] end
end

local function make(f, P, tilt)
  if P.noTex or type(f.CreateTexture) ~= "function" then return nil end
  local o = f:CreateTexture(nil, "BACKGROUND", nil, G.SUB)
  if not o then return nil end
  if type(o.SetTexture) ~= "function" then -- no game art here: never try again
    if type(o.Hide) == "function" then o:Hide() end
    P.noTex = true
    return nil
  end
  if type(o.SetSnapToPixelGrid) == "function" then o:SetSnapToPixelGrid(false) end
  if type(o.SetTexelSnappingBias) == "function" then o:SetTexelSnappingBias(0) end
  P.created = P.created + 1
  local e = { o = o, cut = type(o.SetTexCoord) == "function" and type(o.SetVertexOffset) == "function" }
  if tilt and not e.cut then no3D = true end
  return e
end

local function look(o, e, fid, land)
  local A, T = land and G.LAND_ALPHA or G.ALPHA, land and G.LAND_TINT or G.TINT
  if e.fid ~= fid then e.fid = fid; o:SetTexture(fid) end
  if e.a ~= A or e.k ~= T then
    e.a, e.k = A, T
    if type(o.SetVertexColor) == "function" then o:SetVertexColor(T, T, T, A) end
  end
  if e.sub ~= G.SUB then
    e.sub = G.SUB
    if type(o.SetDrawLayer) == "function" then o:SetDrawLayer("BACKGROUND", G.SUB) end
  end
end

local function place(f, e, r, land)
  local o, s = e.o, G.SEAM
  look(o, e, r[1], land)
  if e.pc then -- was a piece: the whole texture, square again
    e.pc, e.u0 = nil, nil
    o:SetTexCoord(0, 1, 0, 1)
    for k = 1, 4 do o:SetVertexOffset(k, 0, 0) end
  end
  o:ClearAllPoints()
  o:SetPoint("TOPLEFT", f, "CENTER", r[2] - s, r[3] + s)
  o:SetPoint("BOTTOMRIGHT", f, "CENTER", r[4] + s, r[5] - s)
  o:Show()
end

local function piece(f, e, r, land)
  local o = e.o
  look(o, e, r[1], land)
  e.pc = true
  if e.u0 ~= r[2] or e.u1 ~= r[3] or e.v0 ~= r[4] or e.v1 ~= r[5] then
    e.u0, e.u1, e.v0, e.v1 = r[2], r[3], r[4], r[5]
    o:SetTexCoord(r[2], r[3], r[4], r[5])
  end
  local x1, y1, x2, y2, x3, y3, x4, y4 = r[6], r[7], r[8], r[9], r[10], r[11], r[12], r[13]
  local x0, xm = min(x1, x2, x3, x4), max(x1, x2, x3, x4)
  local y0, ym = min(y1, y2, y3, y4), max(y1, y2, y3, y4)
  if xm - x0 < 1 then xm = x0 + 1 end
  if ym - y0 < 1 then ym = y0 + 1 end
  o:ClearAllPoints()
  o:SetPoint("BOTTOMLEFT", f, "CENTER", x0, y0)
  o:SetPoint("TOPRIGHT", f, "CENTER", xm, ym)
  -- vertices as PlanDraw's quads: 1 upper-left, 2 lower-left, 4 lower-right, 3 upper-right
  o:SetVertexOffset(1, x1 - x0, y1 - ym)
  o:SetVertexOffset(2, x2 - x0, y2 - y0)
  o:SetVertexOffset(4, x3 - xm, y3 - y0)
  o:SetVertexOffset(3, x4 - xm, y4 - ym)
  o:Show()
end

-- Paints the ground picture of `plan` through `view` into frame f (plan nil: hidden); returns the textures shown. The
-- same inputs again do nothing; textures are pooled.
function D.PlanGround(f, plan, view)
  if type(f) ~= "table" then return 0 end
  local P = rawget(f, "drGround")
  if not P then
    P = { tex = {}, shown = 0, key = {}, created = 0 }
    f.drGround = P
  end
  if P.done and same(P.key, plan, view) then return P.shown end
  P.created = 0
  local list, n, tilt = D.PlanGroundList(plan, view)
  local shown, used = 0, P.shown
  for i = 1, n do
    local e = P.tex[shown + 1]
    if not e then
      e = make(f, P, tilt)
      if not e then break end
      P.tex[shown + 1] = e
    end
    if tilt and not e.cut then no3D, shown = true, 0; break end
    shown = shown + 1
    if tilt then piece(f, e, list[i], view.land) else place(f, e, list[i], view.land) end
  end
  for i = shown + 1, max(used, n) do
    local e = P.tex[i]
    if e and type(e.o.Hide) == "function" then e.o:Hide() end
  end
  keep(P.key, plan, view)
  P.done, P.shown = true, shown
  return shown
end
