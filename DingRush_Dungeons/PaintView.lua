-- The game's painted dungeon map (#1259): DR.DungeonPaint[map] (Paint<map>Data.lua beside the plan) says which of the
-- client's own tiles make each floor's picture, where it lies and on which floor each walk node is. The map window shows
-- the picture of your floor in place of the plan (PlanView.lua); the route there and on the minimap stops at the stairs.
local DR = DingRush
local D = DR.Dungeon

local type, tonumber, ipairs, pairs, pcall, max, min, floor, sqrt = type, tonumber, ipairs, pairs, pcall, math.max, math.min,
  math.floor, math.sqrt

-- TINT the picture's colour times this (the route and marks stay loudest), SUB its BACKGROUND sublevel, SEAM px the
-- tiles overlap, GAP yd: a shorter stay off the floor does not end the route's stretch, PAD yd round a picked floor,
-- PX window pixels a picture pixel at most while the view follows you.
D.PAINT = { TINT = 0.75, SUB = -6, SEAM = 0.5, GAP = 15, PAD = 25, PX = 2 }
local PT = D.PAINT
D.floorPick = D.floorPick or {} -- [dungeon key] = the floor picked by hand (1..n); nil = yours
D.paintBroken = D.paintBroken or {} -- [map] = true: a tile did not load this session, the plan stays

local function settings() return DR.U and DR.U.settings and DR.U.settings() or {} end

-- The painting's numbers for instance map `map`, or nil: none, or made for another walk graph (node counts differ).
function D.PaintData(map)
  local all, g = DR.DungeonPaint, map and DR.DungeonWalk and DR.DungeonWalk[map]
  local p = type(all) == "table" and map and all[map] or nil
  if not (type(p) == "table" and type(p.nodes) == "string" and type(p.floors) == "table" and g and g.n) then return nil end
  if #p.nodes ~= #g.n / 2 then return nil end
  return p
end

-- The painting the window may show: the style is not "plan" or "tiles" and no tile failed.
function D.PaintOf(map)
  local s = settings().dungeonMapStyle
  if s == "plan" or s == "tiles" or (map and D.paintBroken[map]) then return nil end
  return D.PaintData(map)
end

-- The floor of walk node i (1..n), nil where nothing is painted.
local function nodeFloor(p, i)
  local k = i and p.nodes:byte(i)
  k = k and k - 48 or 0
  return k > 0 and p.floors[k] and k or nil
end
D.PaintNode = nodeFloor

-- The floor at world x, y (and z): its nearest walk node's.
function D.PaintFloorAt(map, p, x, y, z)
  local near = D.Pos and D.Pos.WalkNode
  return near and nodeFloor(p, (near(map, x, y, z))) or nil
end

-- The first stretch of the walk `nodes` on floor F, from node number `from` on: first, last (numbers in nodes); a stay
-- off F shorter than GAP yd does not end it. nil when the walk never is on F.
function D.PaintRun(p, g, nodes, F, from)
  local a, b, off = nil, nil, 0
  local n = g.n
  for q = from or 1, #nodes do
    local i = nodes[q]
    if a then
      local h = nodes[q - 1]
      off = off + sqrt((n[2 * i - 1] - n[2 * h - 1]) ^ 2 + (n[2 * i] - n[2 * h]) ^ 2)
      if off > PT.GAP and nodeFloor(p, i) ~= F and b < q - 1 then return a, b end
    end
    if nodeFloor(p, i) == F then
      if a and off > PT.GAP and b < q - 1 then return a, b end
      a, b, off = a or q, q, 0
    end
  end
  return a, b
end

-- Your floor at wx, wy, z; #1375: when that is the estimate's place, the floor past stairs the yards you ran can have
-- carried you past (the estimate's pace is a mean).
function D.PaintMine(map, p, wx, wy, z)
  local mine = D.PaintFloorAt(map, p, wx, wy, z)
  local S = mine and D.Pos and D.Pos.Ahead and D.Pos.state
  local est = S and S.map == map and S.st
  local ahead = est and est.x == wx and est.y == wy and D.Pos.Ahead(est) or nil
  if ahead then
    local a, b = D.PaintRun(p, DR.DungeonWalk[map], ahead, mine)
    for q = a and b + 1 or 1, #ahead do
      local F = nodeFloor(p, ahead[q])
      if F and F ~= mine then return F end
    end
  end
  return mine
end

---------------------------------------------------------------------------------------------------- the window's floor
-- cur.paint, cur.mine (your floor), cur.floor (the one shown: the pick, else yours; nil: the plan is shown) for map
-- state st, from your place, else the next leg's first node (PlanView's gather calls it).
function D.PaintPick(cur, st, wx, wy, z, first)
  cur.paint, cur.floor, cur.mine = nil, nil, nil
  local map = st.e and tonumber(st.e.instance)
  local p = D.PaintOf(map)
  if not p then return nil end
  if wx then cur.mine = D.PaintMine(map, p, wx, wy, z) else cur.mine = nodeFloor(p, first) end
  local pick = D.floorPick[st.key]
  local F = p.floors[pick or 0] and pick or cur.mine
  if F then cur.paint, cur.floor = p, F end
  return F
end

-- The box of floor F's walk nodes as a follow target {cx, cy, scale} in a w x h map.
function D.PaintFit(p, g, F, w, h)
  local x0, x1, y0, y1
  for i = 1, #g.n / 2 do
    if nodeFloor(p, i) == F then
      local x, y = g.n[2 * i - 1], g.n[2 * i]
      x0, x1, y0, y1 = min(x0 or x, x), max(x1 or x, x), min(y0 or y, y), max(y1 or y, y)
    end
  end
  if not x0 then return nil end
  local s = min(w / (y1 - y0 + 2 * PT.PAD), h / (x1 - x0 + 2 * PT.PAD))
  return { (x0 + x1) / 2, (y0 + y1) / 2, max(0.1, min(D.PLAN.FOLLOW_MAX, s)) }
end

-- The closest follow zoom (px a yard) on floor F: past it the picture is only a blur.
function D.PaintZoom(p, F)
  local b = p.floors[F].box
  return PT.PX * p.w / (b[2] - b[4])
end

-- True when place t {x, y, z} is not on the floor view v shows (kept per place table).
local spots = setmetatable({}, { __mode = "k" })
function D.PaintOff(v, t)
  if not (v.floor and v.paint) then return false end
  local s = spots[t]
  if not s or s.p ~= v.paint then
    s = { p = v.paint, F = D.PaintFloorAt(tonumber(v.plan.map), v.paint, t[1], t[2], t[3]) }
    spots[t] = s
  end
  return s.F ~= v.floor
end

-- The stairs marks (D.LegSteps' form) of the walk on the floor shown: where its stretch ends, named after the next
-- floor, and the declared links (a jump, a dive) on it.
function D.PaintSteps(v, map, nodes)
  local g, out = DR.DungeonWalk[map], {}
  local a, b = D.PaintRun(v.paint, g, nodes, v.floor)
  if not a then return out end
  for _, s in ipairs(D.LegSteps(map, nodes, nil, v.plan)) do
    if s.how and not D.PaintOff(v, s) then out[#out + 1] = s end
  end
  local i, j = nodes[b], nodes[b + 1]
  if j then
    local z, F = g.z or {}, nil
    for q = b + 1, #nodes do F = F or nodeFloor(v.paint, nodes[q]) end
    out[#out + 1] = { (g.n[2 * i - 1] + g.n[2 * j - 1]) / 2, (g.n[2 * i] + g.n[2 * j]) / 2,
      (z[j] or 0) >= (z[i] or 0) and 1 or -1, z[i], name = F and F ~= v.floor and v.paint.floors[F].name or nil }
  end
  return out
end

---------------------------------------------------------------------------------------------------- the picture
-- Texture tx shows file fid; false when the client says it could not (a mock or an old client says nothing: true).
local function show(tx, fid)
  local ok, res = pcall(tx.SetTexture, tx, fid)
  if not ok or res == false then return false end
  return true
end

local function pool(c)
  local P = rawget(c, "drPaint")
  if not P then P = { tex = {}, key = {}, shown = 0 }; c.drPaint = P end
  return P
end

function D.PaintHide(c)
  local P = rawget(c, "drPaint")
  if not P or P.shown == 0 then return end
  for _, e in ipairs(P.tex) do e.o:Hide() end
  P.shown, P.key.floor = 0, nil
end

-- Draws view v's floor into canvas c: a few textures, kept and moved; nothing when nothing changed. False when a tile
-- does not load: the picture is hidden and the map marked broken.
function D.PaintLayout(c, v)
  local p, P = v.paint, pool(c)
  local fl, K = p.floors[v.floor], P.key
  if K.p == p and K.floor == v.floor and K.cx == v.cx and K.cy == v.cy and K.s == v.s and K.w == v.w and K.h == v.h
    and K.tint == PT.TINT then return true end
  local b, T, S = fl.box, p.tile, PT.SEAM
  local cols = floor((p.w + T - 1) / T)
  local sx, sy = (b[2] - b[4]) / p.w * v.s, (b[1] - b[3]) / p.h * v.s -- window px a picture px
  local ox, oy = v.w / 2 + (v.cy - b[2]) * v.s, v.h / 2 + (v.cx - b[1]) * v.s
  for i, fid in ipairs(fl.t) do
    local e = P.tex[i]
    if not e then
      e = { o = c:CreateTexture(nil, "BACKGROUND", nil, PT.SUB) }
      P.tex[i] = e
    end
    local o, col, row = e.o, (i - 1) % cols, floor((i - 1) / cols)
    if e.fid ~= fid then
      if not show(o, fid) then
        D.paintBroken[tonumber(v.plan.map) or 0] = true
        e.fid, P.shown = nil, #P.tex
        D.PaintHide(c)
        DR:Debug("no painted map: file " .. fid .. " did not load")
        return false
      end
      e.fid = fid
    end
    local tw, th = min(T, p.w - col * T), min(T, p.h - row * T) -- the last column and row are cut at the picture's edge
    if e.tw ~= tw or e.th ~= th then e.tw, e.th = tw, th; o:SetTexCoord(0, tw / T, 0, th / T) end
    if e.tint ~= PT.TINT then e.tint = PT.TINT; o:SetVertexColor(PT.TINT, PT.TINT, PT.TINT, 1) end
    local x, y, w, h = ox + col * T * sx, oy + row * T * sy, tw * sx, th * sy
    if x < v.w and y < v.h and x + w > 0 and y + h > 0 then
      o:ClearAllPoints()
      o:SetPoint("TOPLEFT", c, "TOPLEFT", x, -y)
      o:SetSize(w + S, h + S)
      o:Show()
    else
      o:Hide()
    end
  end
  for i = #fl.t + 1, #P.tex do P.tex[i].o:Hide() end
  P.shown = #fl.t
  K.p, K.floor, K.cx, K.cy, K.s, K.w, K.h, K.tint = p, v.floor, v.cx, v.cy, v.s, v.w, v.h, PT.TINT
  return true
end

---------------------------------------------------------------------------------------------------- the floor button
-- yours ("auto") -> 1 -> ... -> the last floor -> yours; the view goes to the floor picked.
function D.PaintNext(key, p)
  local k = (D.floorPick[key] or 0) + 1
  D.floorPick[key] = p.floors[k] and k or nil
  if D.planUi then D.planUi.follow, D.planUi.input = true, nil end
  return D.floorPick[key]
end

-- The level button b as the floor button of painting p.
function D.PaintButton(b, key, p)
  b.full = nil
  if #p.floors < 2 then b:Hide(); return b end
  local short, pick = "auto", D.floorPick[key]
  if pick then short, b.full = D.LevelWords({ levels = p.floors }, pick) end
  b.text:SetText("|cffb0b0b0Floor:|r " .. short)
  b:Show()
  return b
end

---------------------------------------------------------------------------------------------------- the minimap
-- The walk P (np points: you, then the later corners of leg f) cut where it leaves your floor: np, the floor, the yards
-- left on it (nil: it ends there anyway). Without a painted floor it stays whole: np alone. No heights: no dimmed dot.
function D.PaintCut(map, f, P, Z, np)
  local p = np >= 2 and f.nodes and D.PaintData(map)
  if not p then return np end
  local nodes, g = f.nodes, DR.DungeonWalk[map]
  local q = #nodes - np + 2 -- the node of P's second point
  if q < 1 or not nodes[q] then return np end
  local x, y = P[1], P[2]
  local function far(i) return (g.n[2 * i - 1] - x) ^ 2 + (g.n[2 * i] - y) ^ 2 end
  local from = (nodes[q - 1] and far(nodes[q - 1]) < far(nodes[q])) and q - 1 or q
  local F = nodeFloor(p, nodes[from])
  if not F then return np end
  local _, b = D.PaintRun(p, g, nodes, F, from)
  local cut
  if b < #nodes then
    local k, i, j = b - q + 2, nodes[b], nodes[b + 1] -- the last point on the floor (1: you), its node, the next one
    local bx, by = (g.n[2 * i - 1] + g.n[2 * j - 1]) / 2, (g.n[2 * i] + g.n[2 * j]) / 2 -- half way there: the stairs
    for i = k + 2, np do P[2 * i - 1], P[2 * i], Z[i] = nil, nil, nil end
    np, P[2 * k + 1], P[2 * k + 2], cut = k + 1, bx, by, 0
    for i = 1, k do cut = cut + sqrt((P[2 * i + 1] - P[2 * i - 1]) ^ 2 + (P[2 * i + 2] - P[2 * i]) ^ 2) end
  end
  for i = 1, np do Z[i] = nil end
  return np, F, cut
end

-- The part of walk path (nodes) on floor F from its first node, for the big minimap's later legs: its node count.
function D.PaintStay(map, path, F)
  local p = D.PaintData(map)
  if not (p and F) then return #path end
  if nodeFloor(p, path[1]) ~= F then return 0 end
  local _, b = D.PaintRun(p, DR.DungeonWalk[map], path, F)
  return b
end
