-- Dungeon map plan mode (#1002): the floor plan (Plan.lua) in place of the tiles, one projection with height for the
-- route, the marks and you, your level loud, the follow camera and the 2D/3D and Recentre buttons.
local DR = DingRush
local D = DR.Dungeon

local type, pcall, tonumber, tostring, ipairs, pairs = type, pcall, tonumber, tostring, ipairs, pairs
local min, max, abs, cos, sin, exp, floor, sqrt, huge = math.min, math.max, math.abs, math.cos, math.sin, math.exp,
  math.floor, math.sqrt, math.huge
local lower = string.lower

-- TILT: the 3D view's tilt (rad); FOLLOW_*: the follow camera (yd ahead on the next leg, px per yd range, margin share,
-- s without input before it comes back, s of the ease); BTN_*: header button widths and gap.
local PS = D.PLAN
PS.TILT, PS.FOLLOW_AHEAD, PS.FOLLOW_MIN, PS.FOLLOW_MAX, PS.FOLLOW_MARGIN = 0.9, 120, 1, 6, 0.15
PS.FOLLOW_BACK, PS.FOLLOW_EASE, PS.BTN_VIEW_W, PS.BTN_BACK_W, PS.BTN_GAP = 8, 0.3, 50, 56, 6

D.planUi = D.planUi or { follow = true } -- the session's choices; broken: the plan failed once
local U = D.planUi
local TIGHT = { kill = true, pull = true, plates = true, entry = true, you = true, game = true, door = true } -- fixes with a height

local function now() return type(GetTime) == "function" and GetTime() or 0 end
local function settings() return DR.U and DR.U.settings and DR.U.settings() or {} end
-- The view's tilt: 3D (PS.TILT) when settings.dungeonMapTilt is set (all characters; the Maps page's row too), else 0.
function D.PlanTilt() return settings().dungeonMapTilt and PS.TILT or 0 end
local function levelZ(plan, L) local l = plan.levels[L or 1] or plan.levels[1]; return l and l.z or 0 end

-- The plan to show for map state st: style "plan" (the default), data for its instance, no earlier error; else nil.
function D.PlanFor(st)
  if U.broken or type(st) ~= "table" or st.outer then return nil end
  if settings().dungeonMapStyle == "tiles" then return nil end
  local map = st.e and tonumber(st.e.instance)
  local plan = map and D.PlanOf(map)
  return plan and type(plan.levels) == "table" and #plan.levels > 0 and plan or nil
end

-- A place {x, y, z} by PlanLevelAt (levels overlap in height, never in plan), or a bare z by PlanLevel.
local function levelAt(plan, p)
  if type(p) == "table" then return D.PlanLevelAt(plan, p[1], p[2], p[3]) end
  return D.PlanLevel(plan, p)
end

-- Your level (#1002): the level button's pick (a level index), else the level at a tight fix, else the
-- sub-zone's room, else the level at the next leg's first node, else the plan's main level, else 1.
function D.PlanActive(plan, pick, pos, room, legStart)
  local n = plan and plan.levels and #plan.levels or 0
  if n == 0 then return 1 end
  if type(pick) == "number" then return max(1, min(n, floor(pick))) end
  if pick == "low" then return 1 elseif pick == "high" then return n elseif pick == "mid" then return floor((n + 1) / 2) end
  if pos then return levelAt(plan, pos) or 1 end
  if type(room) == "string" and room ~= "" then
    local r = lower(room)
    for _, m in ipairs(plan.rooms or {}) do if m.name and m.L and lower(m.name) == r then return m.L end end
  end
  if legStart then return levelAt(plan, legStart) or 1 end
  return D.PlanMain(plan) or 1
end

-- The follow camera: cx, cy, scale centred between me and goal ({x, y[, z]}) with both inside the margin, scale
-- clamped; cz their mid height when both have one (the tilted view centres on it), else nil.
function D.PlanFollow(me, goal, w, h, tilt)
  me, goal = me or goal, goal or me
  if not me then return nil end
  local k, t = 1 - 2 * PS.FOLLOW_MARGIN, tilt or 0
  local dz = (me[3] and goal[3]) and (me[3] - goal[3]) or 0
  local ew, ns = abs(me[2] - goal[2]), abs((me[1] - goal[1]) * cos(t) + dz * PS.LIFT * sin(t))
  local s = min(ew > 0 and (w or 0) * k / ew or huge, ns > 0 and (h or 0) * k / ns or huge)
  local cz = (me[3] and goal[3]) and (me[3] + goal[3]) / 2 or nil
  return (me[1] + goal[1]) / 2, (me[2] + goal[2]) / 2, max(PS.FOLLOW_MIN, min(PS.FOLLOW_MAX, s)), cz
end

-- The point yd yards along walk nodes (the last node when the path is shorter): x, y, z.
function D.PlanAhead(g, nodes, yd)
  local n, gz = g.n, g.z or {}
  local a = nodes[1]
  if not (a and n[2 * a]) then return nil end
  local left = yd
  for q = 2, #nodes do
    local b = nodes[q]
    local dx, dy = n[2 * b - 1] - n[2 * a - 1], n[2 * b] - n[2 * a]
    local d = sqrt(dx * dx + dy * dy)
    if d >= left and d > 0 then
      local t, za = left / d, gz[a] or 0
      return n[2 * a - 1] + dx * t, n[2 * a] + dy * t, za + ((gz[b] or za) - za) * t
    end
    left, a = left - d, b
  end
  return n[2 * a - 1], n[2 * a], gz[a]
end

-- The level the next leg leads to (#1061): the first level not yours along its nodes, sampled where the height moved
-- NEXT_STEP_Z and at the end; nil when it stays on yours. Kept for the same leg and level.
local nx = {}
function D.PlanNext(plan, g, nodes, active)
  if not (plan and g and g.n and type(nodes) == "table" and active) then return nil end
  if nx.plan == plan and nx.nodes == nodes and nx.active == active and nx.n == #nodes then return nx.L end
  local n, gz, L, zl = g.n, g.z or {}, nil, nil
  for i = 1, #nodes do
    local a = nodes[i]
    local z = gz[a]
    if n[2 * a] and z and (i == #nodes or not zl or abs(z - zl) >= PS.NEXT_STEP_Z) then
      zl = z
      local l = D.PlanLevelAt(plan, n[2 * a - 1], n[2 * a], z)
      if l and l ~= active then L = l; break end
    end
  end
  nx.plan, nx.nodes, nx.active, nx.n, nx.L = plan, nodes, active, #nodes, L
  return L
end

local function nextLeg(st)
  for _, leg in ipairs(st.route and st.route.legs or {}) do if leg.kind == "next" then return leg end end
  return nil
end

-- The view's fields for Plan.lua (one reused table).
local pv = {}
local function viewOf(v)
  pv.cx, pv.cy, pv.cz, pv.scale, pv.tilt, pv.lift, pv.w, pv.h = v.cx, v.cy, v.cz or 0, v.s, v.tilt or 0, v.lift, v.w, v.h
  pv.next, pv.ease, pv.dark, pv.land = v.next, U.easing, v.dark, v.land
  return pv
end

---------------------------------------------------------------------------------------------------- one projection
local tileToPx, tileToMap, tileZoom, tilePan, tileFit, tileArtOf = D.MapToPx, D.PxToMap, D.ArtZoom, D.ArtPan, D.ArtFit,
  D.ArtOf

-- D.MapToPx(x, y, z): on the plan its projection (z nil: your level's height), px right, py down from the top-left.
function D.MapToPx(x, y, z)
  local v = D.artView
  if not (v and v.plan) then return tileToPx(x, y) end
  if type(x) ~= "number" or type(y) ~= "number" then return nil end
  local px, py = D.PlanProject(viewOf(v), x, y, z or v.lz)
  return v.w / 2 + px, v.h / 2 - py
end

function D.PxToMap(px, py)
  local v = D.artView
  if not (v and v.plan) then return tileToMap(px, py) end
  return D.PlanUnproject(viewOf(v), px - v.w / 2, v.h / 2 - py, v.lz)
end

-- Moves the view so that world x, y (at your level) sits at pixel px, py.
local function anchor(v, x, y, px, py)
  local t = v.tilt or 0
  local c = cos(t)
  if abs(c) < 1e-6 then c = 1e-6 end
  local dz = ((v.lz or 0) - (v.cz or 0)) * (v.lift or PS.LIFT) * sin(t)
  v.cy = y + (px - v.w / 2) / v.s
  v.cx = x - ((v.h / 2 - py) / v.s - dz) / c
end

-- A drag, wheel turn or fit: follow waits FOLLOW_BACK seconds.
function D.PlanInput()
  U.follow, U.input = false, now()
  if D.mapFrame and D.PlanButtons then D.PlanButtons(D.mapFrame, true) end
end

function D.ArtZoom(steps, px, py)
  local v = D.artView
  if not (v and v.plan) then return tileZoom(steps, px, py) end
  D.PlanInput()
  px, py = px or v.w / 2, py or v.h / 2
  local x, y = D.PxToMap(px, py)
  local s = tileZoom(steps, px, py)
  anchor(v, x, y, px, py)
  return s
end

function D.ArtPan(dx, dy)
  local v = D.artView
  if not (v and v.plan) then return tilePan(dx, dy) end
  D.PlanInput()
  v.cy, v.cx = v.cy + dx / v.s, v.cx + dy / (v.s * max(1e-6, abs(cos(v.tilt or 0))))
end

-- The plan's fields on a tile view (a fit makes a new one).
local cur = {} -- this draw's plan, key, active level, follow target
local function tiltNow() return cur.floor and 0 or D.PlanTilt() end -- #1259: a painted floor lies flat
local function attach(v)
  v.plan, v.tilt, v.active, v.next = cur.plan, tiltNow(), cur.active, cur.next
  v.paint, v.floor, v.mine = cur.paint, cur.floor, cur.mine
  v.lz = levelZ(cur.plan, cur.active)
  v.cz = v.cz or v.lz
  v.posZ = cur.posZ
  local lv = cur.plan.levels[cur.active]
  v.land = lv and lv.land or nil -- #1557: open ground: the picture is the map; a cave under it: none
  v.dark = lv and lv.box and not lv.land or nil
end

function D.ArtFit(key, w, h, lz, fx, fy, r)
  local v = tileFit(key, w, h, lz, fx, fy, r)
  if v and cur.plan and cur.key == key then
    attach(v)
    if not cur.drawing then D.PlanInput() end -- the right-click fit
  end
  return v
end

-- A dungeon with a plan and no tiles: one stub tile over the plan's box, so the view and its fit work; the bosses at
-- their walk graph nodes. With a main level (#1068) the tile is centred on that level's box, cliff tops left out.
local stubs = setmetatable({}, { __mode = "k" })
function D.PlanStub(p)
  local s = stubs[p]
  if not s then
    local m = D.PlanMain(p)
    local b = (m and D.PlanMainBox(p)) or p.box or { 0, 0, 1, 1 }
    local sz = max(1, b[3] - b[1], b[4] - b[2])
    s = { size = sz, t = { 0, b[3], b[4], levelZ(p, 1) }, bosses = {} }
    if m then s.t[2], s.t[3], s.t[4] = (b[1] + b[3] + sz) / 2, (b[2] + b[4] + sz) / 2, levelZ(p, m) end
    if m then s.whole = p.levels[m].box or p.box end
    local g = DR.DungeonWalk and DR.DungeonWalk[tonumber(p.map)]
    for npc, n in pairs(g and g.b or {}) do
      local x, y = g.n[2 * n - 1], g.n[2 * n]
      if x and y then s.bosses[npc] = { x, y, g.z and g.z[n] or levelZ(p, 1) } end
    end
    stubs[p] = s
  end
  return s
end

function D.ArtOf(key)
  local a = tileArtOf(key)
  if a or not (cur.plan and cur.key == key) then return a end
  return D.PlanStub(cur.plan)
end

-- #1068: the first draw of a dungeon with a plan and no tiles sizes the window as art too (it took the boxes' size,
-- fitted there, and the next draw's larger window kept that small zoom).
local tileSize = D.MapSize
function D.MapSize(f, st)
  local plan = st and D.PlanFor(st)
  if not plan or (cur.plan == plan and cur.key == st.key) then return tileSize(f, st) end
  local p, k = cur.plan, cur.key
  cur.plan, cur.key = plan, st.key
  local ok, w, h = pcall(tileSize, f, st)
  cur.plan, cur.key = p, k
  if not ok then error(w, 0) end
  return w, h
end

---------------------------------------------------------------------------------------------------- drawing
-- The plan failed (err): the tiles for the rest of the session, one line in chat.
function D.PlanBroke(err)
  if U.broken then return end
  U.broken = true
  local v = D.artView
  if v then v.plan, v.floor = nil, nil end
  for _, w in pairs(D.artViews or {}) do w.plan, w.floor = nil, nil end
  cur.plan = nil
  if DR.Print then DR.Print("dungeon map: the floor plan failed, back to the tiles (" .. tostring(err) .. ")") end
end

-- ArtLayout's first step: the plan painted under the route (or its regions hidden in tile mode).
function D.PlanLayout(c, v)
  if v and v.plan and v.floor then -- #1259: the game's painting of the floor; a tile that fails leaves the plan
    local ok, shown = pcall(D.PaintLayout, c, v)
    if ok and shown then
      local P = rawget(c, "drPlan") -- cleared once, not every frame
      if P and P.key and P.key.plan then D.PlanPaint(c, nil, nil) end
      if rawget(c, "drGround") then D.PlanGround(c, nil) end
      return
    end
    D.paintBroken[tonumber(v.plan.map) or 0] = true
    cur.floor, cur.paint, v.floor, v.paint = nil, nil, nil, nil
    v.tilt = D.PlanTilt()
  end
  D.PaintHide(c)
  if not (v and v.plan) then
    if rawget(c, "drPlan") then D.PlanPaint(c, nil, nil) end
    if rawget(c, "drGround") then D.PlanGround(c, nil) end
    return
  end
  local ok, err = pcall(function()
    v.lz, v.only = levelZ(v.plan, v.active), nil
    D.PlanPaint(c, v.plan, viewOf(v), v.active)
    if D.PlanGround then D.PlanGround(c, v.plan, viewOf(v)) end -- #1068: the terrain picture under it
  end)
  if not ok then D.PlanBroke(err); D.PlanLayout(c, nil) end -- hides the plan and its ground
end

-- One step of the ease (dt seconds): the view toward the follow target (when following; cz to its height) else cz to
-- your level's height; true when it moved. Follow comes back FOLLOW_BACK seconds after the last input.
function D.PlanStep(v, dt)
  if not (v and v.plan) then return false end
  if not U.follow and U.input and now() - U.input >= PS.FOLLOW_BACK then
    U.follow = true
    if D.mapFrame and D.PlanButtons then D.PlanButtons(D.mapFrame, true) end
  end
  local a = 1 - exp(-3 * (dt or 0) / PS.FOLLOW_EASE)
  local t, moved = U.follow and v.goal, false
  local function ease(k, to, eps)
    local d = to - (v[k] or to)
    if abs(d) <= eps then
      if d ~= 0 then v[k] = to; moved = true end
    else
      v[k] = v[k] + d * a; moved = true
    end
  end
  ease("cz", t and t[4] or v.lz or 0, 0.05)
  if t then ease("cx", t[1], 0.05); ease("cy", t[2], 0.05); ease("s", t[3], 0.002) end
  return moved
end

local function easer(f, c)
  if rawget(c, "planEase") or type(CreateFrame) ~= "function" then return end
  local e = CreateFrame("Frame", nil, c)
  if e.SetScript then
    e:SetScript("OnUpdate", function(_, dt)
      local v = D.artView
      if v and v.plan and D.PlanStep(v, dt) then -- #1067: an ease frame keeps the tilted mask, the last one rebuilds it
        U.easing, c.eased = true, true
        local ok, err = pcall(D.ArtLayout, f)
        U.easing = nil
        if not ok then error(err, 0) end
      elseif c.eased then
        c.eased = nil
        if v and v.plan then D.ArtLayout(f) end
      end
    end)
  end
  c.planEase = e
end

-- #1557: a raid in pieces far apart (its levels have boxes): true when the leg does not start on level L; and the
-- view that fits box b at height z.
function D.PlanOffPart(plan, g, leg, L)
  local a = leg and g and leg.nodes and #leg.nodes > 1 and leg.nodes[1]
  return not (a and g.n[2 * a] and D.PlanLevelAt(plan, g.n[2 * a - 1], g.n[2 * a], g.z and g.z[a]) == L)
end

function D.PlanBoxGoal(b, z, w, h)
  local s = min((w or 0) / max(1, b[4] - b[2]), (h or 0) / max(1, b[3] - b[1]))
  return { (b[1] + b[3]) / 2, (b[2] + b[4]) / 2, min(s, PS.FOLLOW_MAX), z }
end

-- The height of the plan level being drawn, or nil.
function D.PlanShownZ() return cur.plan and levelZ(cur.plan, cur.active) or nil end

local atPos, atLeg = {}, {}
local function spot(t, x, y, z) t[1], t[2], t[3] = x, y, z; return t end

-- What the draw needs from the run: your level, the height of a tight fix, the follow target.
local function gather(st, plan, w, h)
  local map = st.e and tonumber(st.e.instance)
  local g = map and DR.DungeonWalk and DR.DungeonWalk[map]
  local ok, wx, wy, _, src, hz = pcall(D.MapPos or function() end)
  if not ok then wx = nil end
  local posZ, meZ, here, start
  if wx and type(hz) == "number" then
    meZ = hz
  elseif wx and g and g.z and D.WalkNearest then
    local node = D.WalkNearest(map, wx, wy)
    meZ = node and g.z[node]
  end
  if wx and TIGHT[src] and meZ then posZ, here = meZ, spot(atPos, wx, wy, meZ) end
  local leg = nextLeg(st)
  local a0 = leg and g and leg.nodes and leg.nodes[1]
  if a0 and g.n[2 * a0] then start = spot(atLeg, g.n[2 * a0 - 1], g.n[2 * a0], g.z and g.z[a0]) end
  cur.active = D.PlanActive(plan, D.levelPick and D.levelPick[st.key], here, st.zone, start)
  cur.posZ = posZ
  cur.next = leg and D.PlanNext(plan, g, leg.nodes, cur.active) or nil
  local F = D.PaintPick(cur, st, wx, wy, type(hz) == "number" and hz or nil, a0)
  local me = wx and { wx, wy, meZ } or nil
  local goal
  if leg and g and leg.nodes then
    local way = leg.nodes
    if F then -- #1259: not past the stairs
      local a, b = D.PaintRun(cur.paint, g, way, F)
      way = {}
      for q = a or 1, b or 0 do way[#way + 1] = leg.nodes[q] end
    end
    local gx, gy, gz
    if way[1] then gx, gy, gz = D.PlanAhead(g, way, PS.FOLLOW_AHEAD) end
    goal = gx and { gx, gy, gz } or nil
    local a = leg.nodes[1]
    if not me and g.n[2 * a] then me = { g.n[2 * a - 1], g.n[2 * a], g.z and g.z[a] } end
  end
  local cx, cy, s, cz = D.PlanFollow(me, goal, w, h, tiltNow())
  if F and s then s = min(s, D.PaintZoom(cur.paint, F)) end
  cur.goal = cx and { cx, cy, s, cz } or nil
  local lv = plan.levels[cur.active]
  if lv and lv.box and not wx and D.PlanOffPart(plan, g, leg, cur.active) then
    cur.goal = D.PlanBoxGoal(lv.box, lv.z, w, h)
  elseif st.e.raid and not (wx or D.levelPick and D.levelPick[st.key]) then -- no place of yours: the room you are in
    local b = D.MapAreaBoxes(map, st.zone)
    local _, x0, y0, x1, y1 = D.Pos.AreaR(b or {})
    if x0 then cur.goal = D.PlanBoxGoal({ x0, y0, x1, y1 }, lv and lv.z, w, h) end
  end
  if F and g and (F ~= cur.mine or not cur.goal) then cur.goal = D.PaintFit(cur.paint, g, F, w, h) or cur.goal end
end

local function planDraw(f, st, w, h, plan, tileDraw)
  cur.plan, cur.key, cur.drawing = plan, st.key, true
  gather(st, plan, w, h)
  local v = D.artViews[st.key]
  if v then attach(v) end
  local fresh = not v
  local ok, res = pcall(tileDraw, f, st, w, h)
  cur.drawing = nil
  if not ok then error(res, 0) end
  v = D.artView
  if res and v then
    attach(v)
    v.goal = cur.goal
    local c = rawget(f, "art")
    if c then easer(f, c) end
    if U.follow and v.goal and fresh then
      v.cx, v.cy, v.s, v.cz = v.goal[1], v.goal[2], v.goal[3], v.goal[4] or v.cz
      D.ArtLayout(f)
    end
  end
  return res
end

-- The header's small buttons in plan mode: "View: 2D | 3D" and, while follow waits, "Recentre".
local function button(f, name, wd, x, onClick)
  local b = rawget(f, name)
  if b or type(CreateFrame) ~= "function" then return b end
  b = CreateFrame("Button", nil, f)
  b:SetSize(wd, 16)
  b:SetPoint("TOPRIGHT", f, "TOPRIGHT", x, -7)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("RIGHT", b, "RIGHT", 0, 0)
  b:SetScript("OnClick", onClick)
  f[name] = b
  return b
end

function D.PlanTiltToggle()
  local s = settings()
  s.dungeonMapTilt = not s.dungeonMapTilt or nil
  local v = D.artView
  if v and v.plan then v.tilt = tiltNow() end
  if D.MapDraw then D.MapDraw() end
  local S = DR.Settings
  if S and S.Refresh then S:Refresh() end -- the Maps page's row follows the button
  return D.PlanTilt()
end

function D.PlanRecentre()
  U.follow, U.input = true, nil
  if D.MapDraw then D.MapDraw() end
end

-- The 2D/3D and Recentre buttons sit left of the level button, or in its place while it is hidden (#1062).
function D.PlanRow(f)
  local vb, rb = rawget(f, "planViewBtn"), rawget(f, "planBackBtn")
  if not (vb and rb) then return end
  local lb = rawget(f, "levelBtn")
  local gx = -28
  if lb and lb:IsShown() then gx = gx - ((D.GUIDE and D.GUIDE.BTN_W) or 84) - PS.BTN_GAP end
  local bx = (D.artView and D.artView.floor) and gx or gx - PS.BTN_VIEW_W - PS.BTN_GAP -- no View button on a painting
  vb.gx = gx
  vb:ClearAllPoints()
  vb:SetPoint("TOPRIGHT", f, "TOPRIGHT", gx, -7)
  rb:ClearAllPoints()
  rb:SetPoint("TOPRIGHT", f, "TOPRIGHT", bx, -7)
end

function D.PlanButtons(f, on)
  if not on and not rawget(f, "planViewBtn") then return end
  local vb = button(f, "planViewBtn", PS.BTN_VIEW_W, -28, function() D.PlanTiltToggle() end)
  local rb = button(f, "planBackBtn", PS.BTN_BACK_W, -28, function() D.PlanRecentre() end)
  D.PlanRow(f)
  if vb then
    vb.text:SetText("|cffb0b0b0View:|r " .. (D.PlanTilt() > 0 and "3D" or "2D"))
    if on and not (D.artView and D.artView.floor) then vb:Show() else vb:Hide() end
  end
  if rb then
    rb.text:SetText("Recentre")
    if on and not U.follow then rb:Show() else rb:Hide() end
  end
end

-- The window's draw: the plan when D.PlanFor gives one (under pcall: an error falls back to the tiles), else the tiles.
local wrapped = D.ArtDraw
function D.ArtDraw(f, st, w, h)
  local plan = D.PlanFor(st)
  if not plan then
    cur.plan, cur.key = nil, nil
    local v = st and st.key and D.artViews[st.key]
    if v then v.plan, v.goal, v.posZ, v.floor, v.paint = nil, nil, nil, nil, nil end
    D.PlanButtons(f, false)
    return wrapped(f, st, w, h)
  end
  local ok, res = pcall(planDraw, f, st, w, h, plan, wrapped)
  if ok then D.PlanButtons(f, res and D.artView and D.artView.plan and true or false); return res end
  D.PlanBroke(res)
  D.PlanButtons(f, false)
  local c = rawget(f, "art")
  if c and rawget(c, "drPlan") then D.PlanPaint(c, nil, nil) end
  if c then D.PaintHide(c) end
  return wrapped(f, st, w, h)
end
