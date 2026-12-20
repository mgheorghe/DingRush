-- Dungeon ground picture (#1068): the client's terrain minimap tiles (GroundData.lua, drawn by file id) under the floor
-- plan of an outdoor dungeon, placed through D.PlanProject. Flat view only: a tilt lifts the plan by its own heights.
local _, DR = ...
local D = DR.Dungeon

local type, tonumber, ipairs, huge = type, tonumber, ipairs, math.huge

-- ALPHA and TINT dim the picture (the plan's lines stay loudest), SUB its BACKGROUND sublevel, SEAM px of overlap
-- between tiles, FILL_K the floor fill's alpha times this over a picture.
D.GROUND = { ALPHA = 0.6, TINT = 0.55, SUB = -7, SEAM = 0.5, FILL_K = 0.35 }
local G = D.GROUND

-- The ground data {size, t = {fid, x, y, ...}} of a plan's map, or nil.
function D.PlanGroundOf(plan)
  local all, m = DR.DungeonGround, type(plan) == "table" and tonumber(plan.map)
  return type(all) == "table" and m and all[m] or nil
end

-- True when the plan draws its ground picture at this tilt.
function D.PlanHasGround(plan, tilt)
  return (tilt or 0) == 0 and D.PlanGroundOf(plan) ~= nil
end

-- Plan.lua's fill hook: the floor fill's alpha fa, lowered over a ground picture.
function D.PlanGroundFill(plan, view, fa)
  if fa and fa > 0 and D.PlanHasGround(plan, view and view.tilt) then return fa * G.FILL_K end
  return fa
end

-- The tiles in the window: {fid, left, top, right, bottom} in pixels from its centre (py up), a reused list, and n.
local rects, nR = {}, 0
function D.PlanGroundList(plan, view)
  nR = 0
  local g = view and view.scale and D.PlanHasGround(plan, view.tilt) and D.PlanGroundOf(plan)
  local t, S = g and g.t, g and g.size
  if type(t) == "table" and type(S) == "number" then
    local hw, hh = view.w and view.w / 2 or huge, view.h and view.h / 2 or huge
    for i = 1, #t - 2, 3 do
      local l, top = D.PlanProject(view, t[i + 1], t[i + 2])
      local r, b = D.PlanProject(view, t[i + 1] - S, t[i + 2] - S)
      if r >= -hw and l <= hw and top >= -hh and b <= hh then
        nR = nR + 1
        local e = rects[nR] or {}
        rects[nR] = e
        e[1], e[2], e[3], e[4], e[5] = t[i], l, top, r, b
      end
    end
  end
  for i = nR + 1, #rects do rects[i] = nil end
  return rects, nR
end

local KEYS = { "cx", "cy", "scale", "tilt", "w", "h" }
local GK = { "ALPHA", "TINT", "SUB", "SEAM" }

-- the same plan, view and styles as the last paint
local function same(K, plan, view)
  if K.plan ~= plan or K.view ~= (view and true) then return false end
  for _, k in ipairs(KEYS) do if K[k] ~= (view and view[k]) then return false end end
  for _, k in ipairs(GK) do if K[k] ~= G[k] then return false end end
  return true
end

local function keep(K, plan, view)
  K.plan, K.view = plan, view and true
  for _, k in ipairs(KEYS) do K[k] = view and view[k] end
  for _, k in ipairs(GK) do K[k] = G[k] end
end

local function make(f, P)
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
  return { o = o }
end

local function place(f, e, r)
  local o, s = e.o, G.SEAM
  if e.fid ~= r[1] then e.fid = r[1]; o:SetTexture(r[1]) end
  if e.a ~= G.ALPHA or e.k ~= G.TINT then
    e.a, e.k = G.ALPHA, G.TINT
    if type(o.SetVertexColor) == "function" then o:SetVertexColor(G.TINT, G.TINT, G.TINT, G.ALPHA) end
  end
  if e.sub ~= G.SUB then
    e.sub = G.SUB
    if type(o.SetDrawLayer) == "function" then o:SetDrawLayer("BACKGROUND", G.SUB) end
  end
  o:ClearAllPoints()
  o:SetPoint("TOPLEFT", f, "CENTER", r[2] - s, r[3] + s)
  o:SetPoint("BOTTOMRIGHT", f, "CENTER", r[4] + s, r[5] - s)
  o:Show()
end

-- Paints the ground picture of `plan` through `view` into frame f (plan nil: hidden); returns the tiles shown. The same
-- inputs again do nothing; textures are pooled.
function D.PlanGround(f, plan, view)
  if type(f) ~= "table" then return 0 end
  local P = rawget(f, "drGround")
  if not P then
    P = { tex = {}, shown = 0, key = {}, created = 0 }
    f.drGround = P
  end
  if P.done and same(P.key, plan, view) then return P.shown end
  keep(P.key, plan, view)
  P.done, P.created = true, 0
  local list, n = D.PlanGroundList(plan, view)
  local shown = 0
  for i = 1, n do
    local e = P.tex[shown + 1]
    if not e then
      e = make(f, P)
      if not e then break end
      P.tex[shown + 1] = e
    end
    shown = shown + 1
    place(f, e, list[i])
  end
  for i = shown + 1, P.shown do
    local e = P.tex[i]
    if e and type(e.o.Hide) == "function" then e.o:Hide() end
  end
  P.shown = shown
  return shown
end
