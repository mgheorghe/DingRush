-- Dungeon floor plan painting (#998): D.PlanList as pooled regions of a frame: a quad is one solid Texture bent to its
-- corners with SetVertexOffset, an outline a Line, a link a chevron of two Lines, a door a dot, a room a FontString.
local DR = DingRush
local D = DR.Dungeon

local min, max, type, tonumber = math.min, math.max, type, tonumber

-- Draw sublevels in BORDER (the route draws over them in ARTWORK): by kind and level state (-1 below, 0 yours, 1 above).
-- Water (#1076) under its level's floor.
local SUB = { quad = { [-1] = -6, [0] = -2 }, wet = { [-1] = -7, [0] = -3 }, line = { [-1] = -5, [0] = -1, [1] = 1 },
  link = 3, door = 4 }
local LAYER = "BORDER"

local function unsnap(o)
  if type(o.SetSnapToPixelGrid) == "function" then o:SetSnapToPixelGrid(false) end
  if type(o.SetTexelSnappingBias) == "function" then o:SetTexelSnappingBias(0) end
end

-- slot n of pool p (created on first use; P.created counts the new regions of this paint)
local function slot(P, p, n, make)
  local e = p[n]
  if not e then
    local o = make()
    if not o then return nil end
    unsnap(o)
    e = { o = o }
    p[n] = e
    P.created = P.created + 1
  end
  return e
end

-- colour and draw sublevel, set only when they change
local function paintStyle(e, r, g, b, a, sub)
  local o = e.o
  if e.r ~= r or e.g ~= g or e.b ~= b or e.a ~= a then
    e.r, e.g, e.b, e.a = r, g, b, a
    if type(o.SetColorTexture) == "function" then o:SetColorTexture(r, g, b, a) end
  end
  if e.sub ~= sub then
    e.sub = sub
    if type(o.SetDrawLayer) == "function" then o:SetDrawLayer(LAYER, sub) end
  end
end

local function hideFrom(p, n, shown)
  for i = n + 1, shown do local e = p[i]; if e and type(e.o.Hide) == "function" then e.o:Hide() end end
end

local function quad(f, e, q)
  local o = e.o
  local x0, x1 = min(q.x1, q.x2, q.x3, q.x4), max(q.x1, q.x2, q.x3, q.x4)
  local y0, y1 = min(q.y1, q.y2, q.y3, q.y4), max(q.y1, q.y2, q.y3, q.y4)
  if x1 - x0 < 1 then x1 = x0 + 1 end
  if y1 - y0 < 1 then y1 = y0 + 1 end
  o:ClearAllPoints()
  o:SetPoint("BOTTOMLEFT", f, "CENTER", x0, y0)
  o:SetPoint("TOPRIGHT", f, "CENTER", x1, y1)
  -- ring p1..p4 onto the vertices: 1 upper-left, 2 lower-left, 4 lower-right, 3 upper-right
  o:SetVertexOffset(1, q.x1 - x0, q.y1 - y1)
  o:SetVertexOffset(2, q.x2 - x0, q.y2 - y0)
  o:SetVertexOffset(4, q.x3 - x1, q.y3 - y0)
  o:SetVertexOffset(3, q.x4 - x1, q.y4 - y1)
  o:Show()
end

-- The inputs of the last paint (#1067): the same plan, level, size, view and styles again paint nothing.
local VK = { "cx", "cy", "cz", "scale", "tilt", "lift", "next", "ease" }
local function same(K, plan, view, active, w, h)
  if not (plan and K.plan == plan and K.active == active and K.w == w and K.h == h and K.view == (view and true)) then
    return false
  end
  for i = 1, #VK do if K[VK[i]] ~= (view and view[VK[i]]) then return false end end
  local n = 0
  for k, v in pairs(D.PLAN) do
    if K.ps[k] ~= v then return false end
    n = n + 1
  end
  return n == K.np
end

local function keep(K, plan, view, active, w, h)
  K.plan, K.active, K.w, K.h, K.view = plan, active, w, h, view and true
  for i = 1, #VK do K[VK[i]] = view and view[VK[i]] end
  K.ps, K.np = K.ps or {}, 0
  for k in pairs(K.ps) do K.ps[k] = nil end
  for k, v in pairs(D.PLAN) do K.ps[k], K.np = v, K.np + 1 end
end

local function line(f, e, x1, y1, x2, y2, w)
  local o = e.o
  o:SetStartPoint("CENTER", f, x1, y1)
  o:SetEndPoint("CENTER", f, x2, y2)
  o:SetThickness(w)
  o:Show()
end

-- Paint `plan` through `view` (level `active` loud) into frame f; returns the counts. A repaint of the same size
-- creates no region; the unused ones are hidden. Without SetVertexOffset only the outlines are drawn.
function D.PlanPaint(f, plan, view, active)
  if type(f) ~= "table" then return nil end
  local P = rawget(f, "drPlan")
  if not P then
    P = { quad = {}, line = {}, dot = {}, fs = {}, shown = { quad = 0, line = 0, dot = 0, fs = 0 } }
    f.drPlan = P
  end
  P.created = 0
  local w = view and view.w or (type(f.GetWidth) == "function" and f:GetWidth()) or 0
  local h = view and view.h or (type(f.GetHeight) == "function" and f:GetHeight()) or 0
  local canTex, canLine = type(f.CreateTexture) == "function", type(f.CreateLine) == "function"
  local canFs = type(f.CreateFontString) == "function"
  local can = (canTex and 1 or 0) + (canLine and 2 or 0) + (canFs and 4 or 0)
  P.key = P.key or {}
  if P.last and not P.short and P.can == can and same(P.key, plan, view, active, w, h) then
    local L = P.last
    return { quads = L.quads, lines = L.lines, links = L.links, doors = L.doors, labels = L.labels, created = 0,
      regions = L.regions, soft = L.soft, wet = L.wet }
  end
  keep(P.key, plan, view, active, w, h)
  P.can = can
  local list = D.PlanList(plan, view, active, w, h)
  local function mkTex() return canTex and f:CreateTexture(nil, LAYER) or nil end
  local function mkLine() return canLine and f:CreateLine(nil, LAYER) or nil end
  local function mkFs() return canFs and f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") or nil end
  local nq, nl, nd, nf, nk, ns, nw, want = 0, 0, 0, 0, 0, 0, 0, 0
  for i = 1, #list do
    local r = list[i]
    local kind = r.kind
    want = want + (kind == "link" and 2 or (kind == "quad" and P.noVO) and 0 or 1)
    if kind == "quad" then
      if P.noVO == nil then
        local e = slot(P, P.quad, 1, mkTex)
        P.noVO = not (e and type(e.o.SetVertexOffset) == "function")
      end
      if not P.noVO then
        local e = slot(P, P.quad, nq + 1, mkTex)
        if e then
          nq = nq + 1
          if r.wet then nw = nw + 1 end -- #1076: a water quad, counted apart
          paintStyle(e, r.r, r.g, r.b, r.a, (r.wet and SUB.wet or SUB.quad)[r.s] or 0)
          quad(f, e, r)
        end
      end
    elseif kind == "line" then
      local e = slot(P, P.line, nl + 1, mkLine)
      if e then
        nl = nl + 1
        if r.soft then ns = ns + 1 end -- #1068: a soft edge is a line, counted apart
        paintStyle(e, r.r, r.g, r.b, r.a, SUB.line[r.s] or 0)
        line(f, e, r.x1, r.y1, r.x2, r.y2, r.w)
      end
    elseif kind == "link" then
      local d, sz = r.dir, r.size / 2
      for side = -1, 1, 2 do
        local e = slot(P, P.line, nl + 1, mkLine)
        if e then
          nl = nl + 1
          paintStyle(e, r.r, r.g, r.b, r.a, SUB.link)
          line(f, e, r.x + side * sz, r.y - d * sz * 0.5, r.x, r.y + d * sz * 0.5, r.w)
        end
      end
      nk = nk + 1
    elseif kind == "door" then
      local e = slot(P, P.dot, nd + 1, mkTex)
      if e then
        nd = nd + 1
        local o = e.o
        paintStyle(e, r.r, r.g, r.b, r.a, SUB.door)
        o:ClearAllPoints()
        o:SetSize(r.size, r.size)
        o:SetPoint("CENTER", f, "CENTER", r.x, r.y)
        o:Show()
      end
    elseif kind == "label" then
      local e = slot(P, P.fs, nf + 1, mkFs)
      if e then
        nf = nf + 1
        local o = e.o
        if e.text ~= r.text then e.text = r.text; o:SetText(r.text) end
        if e.a ~= r.a then
          e.a = r.a
          if type(o.SetTextColor) == "function" then o:SetTextColor(0.9, 0.9, 0.88, r.a) end
        end
        local sw = type(o.GetStringWidth) == "function" and tonumber((o:GetStringWidth())) or #r.text * 6
        local lim = max(0, w / 2 - sw / 2 - 2) -- #1002: a label near the edge moves in, never cut by the clip
        o:ClearAllPoints()
        o:SetPoint("CENTER", f, "CENTER", max(-lim, min(lim, r.x)), r.y)
        o:Show()
      end
    end
  end
  P.short = nq + nl + nd + nf < want -- a region not made: the next paint does not skip
  local S = P.shown
  hideFrom(P.quad, nq, max(S.quad, P.noVO and 1 or 0)); hideFrom(P.line, nl, S.line)
  hideFrom(P.dot, nd, S.dot); hideFrom(P.fs, nf, S.fs)
  S.quad, S.line, S.dot, S.fs = nq, nl, nd, nf
  P.last = { quads = nq, lines = nl - 2 * nk, links = nk, doors = nd, labels = nf, created = P.created,
    regions = #P.quad + #P.line + #P.dot + #P.fs, soft = ns, wet = nw }
  return P.last
end
