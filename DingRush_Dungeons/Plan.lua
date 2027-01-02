-- Dungeon floor plan (#996, #998): the plan table of DR.DungeonPlanSrc, the plan-oblique projection (flat at tilt 0,
-- stacked levels when tilted), the level of a height and the draw list as plain tables, culled to the window.
local DR = DingRush
local D = DR.Dungeon

local cos, sin, abs, min, max, type, pcall, pairs, ipairs = math.cos, math.sin, math.abs, math.min, math.max, type,
  pcall, pairs, ipairs
local floor, ceil, sqrt = math.floor, math.ceil, math.sqrt
local loadstr, setenv = loadstring or load, setfenv

-- Styles (#998): yours full, below dimmed (x BELOW_STEP each), above ghost outlines; amber only for your stairs.
-- NEXT_*, OTHER_*, MASK_PX, OCC_Z, MIN_RUN_PX, EDGE_STEPS, BIG_*: the calm tilted plan (#1061, #1080); LEVEL_CELL:
-- PlanLevelAt's grid; SOFT_*: an outdoor area's quiet edge (#1068); WET_*: water, darker grey (#1076); LAND_DZ: yd.
D.PLAN = { FILL_R = 0.80, FILL_G = 0.82, FILL_B = 0.85, FILL_A = 0.14, LINE_R = 0.90, LINE_G = 0.91, LINE_B = 0.92,
  LINE_A = 0.85, LINE_W = 1.5, BELOW_FILL_A = 0.07, BELOW_LINE_A = 0.38, BELOW_LINE_W = 1, BELOW_STEP = 0.6,
  ABOVE_LINE_A = 0.2, ABOVE_LINE_W = 1, LINK_R = 0.96, LINK_G = 0.76, LINK_B = 0.36, LINK_A = 0, LINK_OTHER_A = 0,
  LINK_W = 2, LINK_SIZE = 9, DOOR_A = 0, DOOR_SIZE = 3, LABEL_A = 0.8, LABEL_OTHER_A = 0, LIFT = 2, PAD = 4,
  NEXT_FILL_A = 0.06, NEXT_LINE_A = 0.5, NEXT_LINE_W = 1, OTHER_LINE_A = 0.14, OTHER_LINE_W = 1, MASK_PX = 8,
  OCC_Z = 1, MIN_RUN_PX = 6, EDGE_STEPS = 4, BIG_LEVELS = 5, BIG_YD = 1200, NEXT_STEP_Z = 3, LEVEL_CELL = 32,
  SOFT_R = 0.62, SOFT_G = 0.63, SOFT_B = 0.65, SOFT_K = 0.45, SOFT_W = 1, SOFT_MIN_A = 0.1, WET_R = 0.46, WET_G = 0.47,
  WET_B = 0.48, WET_K = 0.9, LAND_DZ = 60 }
local PS = D.PLAN

-- Each map's plan is its own LoadOnDemand addon DingRush_Maps_Dungeons_<map> (#1078); its .toc names the map.
local PA = { PREFIX = "DingRush_Maps_Dungeons_", FIELD = "X-DingRush-Instances", maps = {}, tried = {} }
D.planAddon = PA

local function addonApi(name)
  local C = _G.C_AddOns
  return type(C) == "table" and C[name] or _G[name]
end

local function memo(key) -- PA.maps / PA.tried, a fresh table after a reset
  if type(PA[key]) ~= "table" then PA[key] = {} end
  return PA[key]
end

function PA.Name(map) return PA.PREFIX .. tostring(map) end

-- True when map's addon is installed (its .toc read once, no load); false for a missing folder or no map.
function PA.Has(map)
  if type(map) ~= "number" then return false end
  local maps = memo("maps")
  if maps[map] == nil then
    local ok, s = pcall(addonApi("GetAddOnMetadata"), PA.Name(map), PA.FIELD)
    maps[map] = ok and type(s) == "string" and tonumber(s:match("%d+")) == map or false
  end
  return maps[map]
end

-- Loads map's addon, one try a session per map: a failed one leaves that map's tile map (Pos.Tick asks every step).
function PA.Load(map)
  local tried = memo("tried")
  if tried[map] then return end
  tried[map] = true
  local ok, loaded, why = DR.Perf.Load(addonApi("LoadAddOn"), PA.Name(map))
  if ok and loaded then return end
  DR:Debug("no floor plan: " .. PA.Name(map) .. " did not load (" .. tostring(why or loaded) .. ")")
end

-- True while map's addon is still to be loaded.
local function toLoad(map) return not memo("tried")[map] and PA.Has(map) end

local function srcOf(map)
  local all = DR.DungeonPlanSrc
  return type(all) == "table" and all[map] or nil
end

local cache = { map = nil, src = nil, plan = nil } -- the last dungeon's decoded plan only
PA.cache = cache

-- The plan of instance map `map`, decoded once from its source string (its own addon loaded the first time);
-- nil without data or on a bad string.
function D.PlanOf(map)
  local src = srcOf(map)
  if not src and toLoad(map) then
    PA.Load(map)
    src = srcOf(map)
  end
  if type(src) ~= "string" then return nil end
  if cache.map == map and cache.src == src then return cache.plan or nil end
  local plan = false
  local f = loadstr and loadstr("return " .. src)
  if f then
    if setenv then setenv(f, {}) end
    local ok, t = pcall(f)
    if ok and type(t) == "table" and type(t.levels) == "table" then plan = t end
  end
  cache.map, cache.src, cache.plan = map, src, plan
  return plan or nil
end

local function lift(view) return view.lift or PS.LIFT end

-- World yards (x north, y west, z up) to pixels from the window centre (px right = east, py up = north).
function D.PlanProject(view, x, y, z)
  local s, t = view.scale, view.tilt or 0
  return (view.cy - y) * s, ((x - view.cx) * cos(t) + ((z or view.cz) - view.cz) * lift(view) * sin(t)) * s
end

-- The inverse at height z: the world x, y under pixel px, py.
function D.PlanUnproject(view, px, py, z)
  local s, t = view.scale, view.tilt or 0
  local c = cos(t)
  if abs(c) < 1e-6 then c = 1e-6 end
  return view.cx + (py / s - ((z or view.cz) - view.cz) * lift(view) * sin(t)) / c, view.cy - px / s
end

-- The level whose lo..hi holds z, else the nearest by its z.
function D.PlanLevel(plan, z)
  local lv = plan and plan.levels
  if type(lv) ~= "table" or not z then return nil end
  local best, bd
  for i = 1, #lv do
    local l = lv[i]
    if l.lo and l.hi and z >= l.lo and z <= l.hi then return i end
    local d = abs(z - (l.z or 0))
    if not bd or d < bd then best, bd = i, d end
  end
  return best
end

-- The plan's main level (#1068), the ground of an outdoor dungeon: plan.main when it names a level, else nil.
function D.PlanMain(plan)
  local m, lv = plan and plan.main, plan and plan.levels
  if type(m) ~= "number" or type(lv) ~= "table" or not lv[m] then return nil end
  return m
end

-- The box {x0, y0, x1, y1} of the main level's floor and edges (#1068), else plan.box.
function D.PlanMainBox(plan)
  local m = D.PlanMain(plan)
  if not m then return plan and plan.box end
  if plan.levels[m].box then return plan.levels[m].box end -- #1557: an open-air part has no floor to measure
  local x0, y0, x1, y1
  for _, part in ipairs({ plan.fill, plan.line, plan.soft }) do
    local q = type(part) == "table" and part[m]
    for i = 1, q and #q - 2 or 0, 3 do
      local x, y = q[i], q[i + 1]
      x0, x1, y0, y1 = min(x0 or x, x), max(x1 or x, x), min(y0 or y, y), max(y1 or y, y)
    end
  end
  if not x0 then return plan.box end
  return { x0, y0, x1, y1 }
end

-- The fill and water (#1076) quads' boxes {ax, bx, ay, by, mean z, L} on a LEVEL_CELL yd grid, once per plan
-- (#1067), floor first (ties keep the first).
local grids = setmetatable({}, { __mode = "k" })
local NONE = {}
local function fileQuads(g, C, part)
  for L, q in pairs(part) do
    for i = 1, #q - 11, 12 do
      local ax, bx = min(q[i], q[i + 3], q[i + 6], q[i + 9]), max(q[i], q[i + 3], q[i + 6], q[i + 9])
      local ay, by = min(q[i + 1], q[i + 4], q[i + 7], q[i + 10]), max(q[i + 1], q[i + 4], q[i + 7], q[i + 10])
      local r = { ax, bx, ay, by, (q[i + 2] + q[i + 5] + q[i + 8] + q[i + 11]) / 4, L }
      for gx = floor(ax / C), floor(bx / C) do
        local col = g[gx]
        if not col then col = {}; g[gx] = col end
        for gy = floor(ay / C), floor(by / C) do
          local cell = col[gy]
          if not cell then cell = {}; col[gy] = cell end
          cell[#cell + 1] = r
        end
      end
    end
  end
end

local function gridOf(plan, fills)
  local g = grids[plan]
  if g and g.fills == fills then return g end
  local C = PS.LEVEL_CELL
  g = { fills = fills, C = C }
  fileQuads(g, C, fills)
  fileQuads(g, C, type(plan.wet) == "table" and plan.wet or NONE)
  grids[plan] = g
  return g
end

-- The level at x, y, z (#1000): the level of the fill quad whose box holds x, y with the nearest mean height, else
-- the level of the height alone.
function D.PlanLevelAt(plan, x, y, z)
  local fills = plan and plan.fill
  if type(fills) ~= "table" or not (x and y and z) then return D.PlanLevel(plan, z) end
  local g = gridOf(plan, fills)
  local col = g[floor(x / g.C)]
  local cell = col and col[floor(y / g.C)]
  local best, bd
  for k = 1, cell and #cell or 0 do
    local r = cell[k]
    if x >= r[1] and x <= r[2] and y >= r[3] and y <= r[4] then
      local d = abs(z - r[5])
      if not bd or d < bd then best, bd = r[6], d end
    end
  end
  for i, l in ipairs(plan.levels) do -- #1557: open ground has no quads: no floor here, or one far over or under z
    local b = l.land and l.box
    if b and (not bd or bd > PS.LAND_DZ) and x >= b[1] and x <= b[3] and y >= b[2] and y <= b[4] then return i end
  end
  return best or D.PlanLevel(plan, z)
end

-- What the first paint of map's plan still needs (#1067): "load" (map's plan addon), "decode", "grid" (the level
-- grid), else nil.
function D.PlanCold(map)
  local src = srcOf(map)
  if src == nil then return toLoad(map) and "load" or nil end
  if type(src) ~= "string" then return nil end
  if cache.map ~= map or cache.src ~= src then return "decode" end
  local p = cache.plan
  if not p or type(p.fill) ~= "table" or grids[p] then return nil end
  return "grid"
end

-- One step of that work, one per frame for the map window's opening (Map.lua); returns the step done.
function D.PlanWarm(map)
  local need = D.PlanCold(map)
  if need == "load" then
    PA.Load(map)
  elseif need == "decode" then
    D.PlanOf(map)
  elseif need == "grid" then
    local plan = D.PlanOf(map)
    gridOf(plan, plan.fill)
  end
  return need
end

-- Reused records per kind (the list is rebuilt on every repaint): valid until the next PlanList call.
local list, pools, used = {}, { quad = {}, line = {}, link = {}, label = {}, door = {} }, {}
local function rec(kind)
  local n = (used[kind] or 0) + 1
  used[kind] = n
  local r = pools[kind][n]
  if not r then r = { kind = kind }; pools[kind][n] = r end
  list[#list + 1] = r
  return r
end

local function inside(px, py, hw, hh) return px >= -hw and px <= hw and py >= -hh and py <= hh end

-- Per-level style: fill rgba (fa 0: none), line rgba and width, s = -1 below, 0 yours, 1 above.
local function style(L, active)
  if L == active then return PS.FILL_A, PS.LINE_A, PS.LINE_W, 0 end
  if L > active then return 0, PS.ABOVE_LINE_A, PS.ABOVE_LINE_W, 1 end
  local k = PS.BELOW_STEP ^ (active - L - 1)
  return PS.BELOW_FILL_A * k, PS.BELOW_LINE_A * k, PS.BELOW_LINE_W, -1
end

-- True for a plan the tilted view calms (#1061): BIG_LEVELS levels or more, or 2+ levels over BIG_YD yards across.
function D.PlanBig(plan)
  local lv, b = plan and plan.levels, plan and plan.box
  if type(lv) ~= "table" or #lv < 2 then return false end
  if #lv >= PS.BIG_LEVELS then return true end
  if type(b) ~= "table" or not b[4] then return false end
  local dx, dy = b[3] - b[1], b[4] - b[2]
  return sqrt(dx * dx + dy * dy) >= PS.BIG_YD
end

-- The calm style (#1061): as style() plus cut: 0 yours (hidden only under a higher part of yours), 1 the next level
-- (also hidden over or under yours), 2 any other (hidden over or under yours or the next one).
function D.PlanCalm(L, active, nxt)
  local st = L == active and 0 or (L > active and 1 or -1)
  if L == active then return PS.FILL_A, PS.LINE_A, PS.LINE_W, 0, 0 end
  if L == nxt then return PS.NEXT_FILL_A, PS.NEXT_LINE_A, PS.NEXT_LINE_W, st, 1 end
  return 0, PS.OTHER_LINE_A, PS.OTHER_LINE_W, st, 2
end

-- The picture of your level (owner 1) and the next one (2): their quads projected (QB, 17 numbers each: the owner, the
-- box x0 x1 y0 y1, then x, y, z per corner), binned per MASK_PX cell (bin[k] the quads' offsets, bn[k] their count;
-- lo[k] the lowest owner, zm[v][k] owner v's highest corner: the quick no).
local QB, bin, bn, bkeys, M = {}, {}, {}, {}, { cols = 0, rows = 0, hw = 0, hh = 0, n = 0, q = 0 }
local lo, zm = {}, { {}, {} }
-- The view the mask was built for (#1067): a follow ease frame (view.ease) reuses it, shifted to the new view.
local MV = {}
local function maskClear()
  for i = 1, M.n do local k = bkeys[i]; bn[k], lo[k], zm[1][k], zm[2][k], bkeys[i] = nil, nil, nil, nil, nil end
  M.n, M.q = 0, 0
end

local function maskQuad(v, x1, y1, z1, x2, y2, z2, x3, y3, z3, x4, y4, z4)
  local c, hw, hh, cols = PS.MASK_PX, M.hw, M.hh, M.cols
  local a, b, d, e = min(x1, x2, x3, x4), max(x1, x2, x3, x4), min(y1, y2, y3, y4), max(y1, y2, y3, y4)
  local i0, i1 = max(0, floor((a + hw) / c)), min(cols - 1, floor((b + hw) / c))
  local j0, j1 = max(0, floor((d + hh) / c)), min(M.rows - 1, floor((e + hh) / c))
  if i0 > i1 or j0 > j1 then return end
  local o = M.q
  QB[o + 1], QB[o + 2], QB[o + 3], QB[o + 4], QB[o + 5] = v, a, b, d, e
  QB[o + 6], QB[o + 7], QB[o + 8], QB[o + 9], QB[o + 10], QB[o + 11] = x1, y1, z1, x2, y2, z2
  QB[o + 12], QB[o + 13], QB[o + 14], QB[o + 15], QB[o + 16], QB[o + 17] = x3, y3, z3, x4, y4, z4
  M.q = o + 17
  local top, zv = max(z1, z2, z3, z4), zm[v]
  for j = j0, j1 do
    for i = i0, i1 do
      local k = j * cols + i
      local n, b = bn[k], bin[k]
      if not n then n = 0; M.n = M.n + 1; bkeys[M.n] = k end
      if not b then b = {}; bin[k] = b end
      b[n + 1], bn[k] = o, n + 1
      if not lo[k] or lo[k] > v then lo[k] = v end
      if not zv[k] or zv[k] < top then zv[k] = top end
    end
  end
end

-- The height at px, py of triangle a b c (x, y, z each), nil outside it.
local function triZ(ax, ay, az, bx, by, bz, cx, cy, cz, px, py)
  local d = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
  if d == 0 then return nil end
  local l1 = ((by - cy) * (px - cx) + (cx - bx) * (py - cy)) / d
  local l2 = ((cy - ay) * (px - cx) + (ax - cx) * (py - cy)) / d
  if l1 < 0 or l2 < 0 or l1 + l2 > 1 then return nil end
  return l1 * az + l2 * bz + (1 - l1 - l2) * cz
end

-- True when a line of style cut at height z is hidden at px, py: under a quad of an owner up to cut, or under its own
-- level's quad more than OCC_Z higher right there (#1080: at one spot of the picture the higher floor is in front).
local function masked(px, py, cut, z)
  local c = PS.MASK_PX
  local sh = MV.shift
  if sh then px, py = (px / sh[1] + sh[2]) * sh[3], (py / sh[1] + sh[4]) * sh[3] end
  local i, j = floor((px + M.hw) / c), floor((py + M.hh) / c)
  if i < 0 or j < 0 or i >= M.cols or j >= M.rows then return false end
  local k = j * M.cols + i
  local n, occ = bn[k], z + PS.OCC_Z
  if not n or lo[k] > cut and not ((zm[cut + 1] and zm[cut + 1][k] or occ) > occ) then return false end
  local b = bin[k]
  for e = 1, n do
    local o = b[e]
    local v = QB[o + 1]
    if v <= cut + 1 and px >= QB[o + 2] and px <= QB[o + 3] and py >= QB[o + 4] and py <= QB[o + 5] then
      local x1, y1, z1, x3, y3, z3 = QB[o + 6], QB[o + 7], QB[o + 8], QB[o + 12], QB[o + 13], QB[o + 14]
      local t = triZ(x1, y1, z1, QB[o + 9], QB[o + 10], QB[o + 11], x3, y3, z3, px, py)
        or triZ(x1, y1, z1, x3, y3, z3, QB[o + 15], QB[o + 16], QB[o + 17], px, py)
      if t and (v <= cut or t > occ) then return true end
    end
  end
  return false
end

local function addLine(x1, y1, x2, y2, lw, la, L, st, soft)
  local r = rec("line")
  r.x1, r.y1, r.x2, r.y2, r.w, r.soft = x1, y1, x2, y2, lw, soft
  if soft then r.r, r.g, r.b = PS.SOFT_R, PS.SOFT_G, PS.SOFT_B else r.r, r.g, r.b = PS.LINE_R, PS.LINE_G, PS.LINE_B end
  r.a, r.L, r.s = la, L, st
end

-- Where along the line (a fraction) the cover's edge lies between a and b, one shown, one hidden: EDGE_STEPS halvings.
local function edgeAt(x1, y1, z1, dx, dy, dz, cut, a, b)
  for _ = 1, PS.EDGE_STEPS do
    local m = (a + b) / 2
    if masked(x1 + dx * m, y1 + dy * m, cut, z1 + dz * m) then b = m else a = m end
  end
  return (a + b) / 2
end

-- A line (heights z1..z2) with its hidden stretches left out: sampled every half cell, ends included, each visible run
-- one line ending at the cover's edge (#1080; a cut-off stub under MIN_RUN_PX dropped).
local function cutLine(x1, y1, x2, y2, z1, z2, lw, la, L, st, cut, soft)
  local dx, dy, dz = x2 - x1, y2 - y1, z2 - z1
  local len = sqrt(dx * dx + dy * dy)
  local n = max(1, ceil(len * 2 / PS.MASK_PX))
  local run
  for i = 0, n + 1 do
    local f = i / n
    local hid = i > n or masked(x1 + dx * f, y1 + dy * f, cut, z1 + dz * f)
    if hid and run then
      local b = i > n and 1 or edgeAt(x1, y1, z1, dx, dy, dz, cut, f - 1 / n, f)
      if (b - run) * len >= PS.MIN_RUN_PX or (run == 0 and b == 1) then
        addLine(x1 + dx * run, y1 + dy * run, x1 + dx * b, y1 + dy * b, lw, la, L, st, soft)
      end
      run = nil
    elseif not hid and not run then
      run = i == 0 and 0 or edgeAt(x1, y1, z1, dx, dy, dz, cut, f, f - 1 / n)
    end
  end
end

-- The quads of q (12 numbers each) projected through view and culled to hw x hh; wet: water's colour (#1076).
local function addQuads(q, view, hw, hh, fa, L, st, wet, tr, tg, tb)
  if not q then return end
  local s, t, cx, cy, cz = view.scale, view.tilt or 0, view.cx, view.cy, view.cz
  local kx, kz = cos(t) * s, lift(view) * sin(t) * s
  local cr, cg, cb = PS.FILL_R, PS.FILL_G, PS.FILL_B
  if wet then cr, cg, cb = PS.WET_R, PS.WET_G, PS.WET_B elseif tr then cr, cg, cb = tr, tg, tb end -- #1080: the floor's tone over the terrain picture
  for i = 1, #q - 11, 12 do
    local x1, y1 = (cy - q[i + 1]) * s, (q[i] - cx) * kx + (q[i + 2] - cz) * kz
    local x2, y2 = (cy - q[i + 4]) * s, (q[i + 3] - cx) * kx + (q[i + 5] - cz) * kz
    local x3, y3 = (cy - q[i + 7]) * s, (q[i + 6] - cx) * kx + (q[i + 8] - cz) * kz
    local x4, y4 = (cy - q[i + 10]) * s, (q[i + 9] - cx) * kx + (q[i + 11] - cz) * kz
    if max(x1, x2, x3, x4) >= -hw and min(x1, x2, x3, x4) <= hw and max(y1, y2, y3, y4) >= -hh
      and min(y1, y2, y3, y4) <= hh then
      local r = rec("quad")
      r.x1, r.y1, r.x2, r.y2, r.x3, r.y3, r.x4, r.y4 = x1, y1, x2, y2, x3, y3, x4, y4
      r.r, r.g, r.b, r.a, r.L, r.s, r.wet = cr, cg, cb, fa, L, st, wet
    end
  end
end

-- The draw list of `plan` seen through `view` with level `active` loud, culled to a w x h window: quads, lines, then
-- links, doors and labels, bottom level first (pixels from the window centre, py up). Tilted and big: calm (#1061),
-- view.next the level the next leg leads to.
function D.PlanList(plan, view, active, w, h)
  for i = #list, 1, -1 do list[i] = nil end
  for k in pairs(used) do used[k] = 0 end
  MV.shift = nil
  if not (plan and view and view.scale) then maskClear(); MV.plan = nil; return list end
  local lv = plan.levels or {}
  active = active or D.PlanLevel(plan, view.cz) or 1
  local s, t, cx, cy, cz = view.scale, view.tilt or 0, view.cx, view.cy, view.cz
  local kx, kz = cos(t) * s, lift(view) * sin(t) * s
  local hw, hh = (w or 0) / 2 + PS.PAD, (h or 0) / 2 + PS.PAD
  local fills, lines, softs = plan.fill or {}, plan.line or {}, type(plan.soft) == "table" and plan.soft or NONE
  local wets = type(plan.wet) == "table" and plan.wet or NONE
  local calm, nxt = t ~= 0 and D.PlanBig(plan), view.next
  if not calm then maskClear(); MV.plan = nil end
  local keep = calm and view.ease and MV.plan == plan and MV.active == active and MV.nxt == nxt and MV.t == t
    and MV.kz == lift(view) and MV.w == w and MV.h == h
  if keep then -- the old mask, its pixels reached through the projection's shift (exact, only the edges are stale)
    MV.sv = MV.sv or {}
    local sv = MV.sv
    sv[1], sv[2], sv[3], sv[4] = s, MV.cy - cy, MV.s, (cx - MV.cx) * cos(t) + (cz - MV.cz) * lift(view) * sin(t)
    MV.shift = sv
  elseif calm then
    maskClear()
    MV.plan, MV.active, MV.nxt, MV.t, MV.kz, MV.w, MV.h = plan, active, nxt, t, lift(view), w, h
    MV.cx, MV.cy, MV.cz, MV.s = cx, cy, cz, s
    M.hw, M.hh = hw, hh
    M.cols, M.rows = ceil(2 * hw / PS.MASK_PX), ceil(2 * hh / PS.MASK_PX)
    for v = 1, (nxt and nxt ~= active) and 2 or 1 do for _, part in ipairs({ fills, wets }) do
      local q = part[v == 1 and active or nxt] or NONE
      for i = 1, #q - 11, 12 do
        maskQuad(v, (cy - q[i + 1]) * s, (q[i] - cx) * kx + (q[i + 2] - cz) * kz, q[i + 2],
          (cy - q[i + 4]) * s, (q[i + 3] - cx) * kx + (q[i + 5] - cz) * kz, q[i + 5],
          (cy - q[i + 7]) * s, (q[i + 6] - cx) * kx + (q[i + 8] - cz) * kz, q[i + 8],
          (cy - q[i + 10]) * s, (q[i + 9] - cx) * kx + (q[i + 11] - cz) * kz, q[i + 11])
      end
    end end
  end
  local tr, tg, tb -- #1080: the floor's tone over the terrain picture (all three values: no "and" shortcut)
  if D.PlanGroundTone then tr, tg, tb = D.PlanGroundTone(plan, view) end
  for L = 1, #lv do
    local fa, la, lw, st, cut
    if calm then fa, la, lw, st, cut = D.PlanCalm(L, active, nxt) else fa, la, lw, st = style(L, active) end
    if D.PlanGroundFill then fa = D.PlanGroundFill(plan, view, fa) end -- #1068: thin over the terrain picture
    if fa > 0 then -- the water first (#1076): darker, under the floor (a bridge over it)
      addQuads(wets[L], view, hw, hh, fa * PS.WET_K, L, st, true)
      addQuads(fills[L], view, hw, hh, fa, L, st, nil, tr, tg, tb)
    end
    for pass = 1, 2 do -- pass 1 the soft edges (#1068): grey, thinner, la x SOFT_K, none under SOFT_MIN_A
      local g, a, wd, soft = lines[L], la, lw, nil
      if pass == 1 then g, a, wd, soft = softs[L], la * PS.SOFT_K, min(lw, PS.SOFT_W), true end
      if g and a > 0 and (not soft or a >= PS.SOFT_MIN_A) then
        for i = 1, #g - 5, 6 do
          local x1, y1 = (cy - g[i + 1]) * s, (g[i] - cx) * kx + (g[i + 2] - cz) * kz
          local x2, y2 = (cy - g[i + 4]) * s, (g[i + 3] - cx) * kx + (g[i + 5] - cz) * kz
          if max(x1, x2) >= -hw and min(x1, x2) <= hw and max(y1, y2) >= -hh and min(y1, y2) <= hh then
            if cut then cutLine(x1, y1, x2, y2, g[i + 2], g[i + 5], wd, a, L, st, cut, soft)
            else addLine(x1, y1, x2, y2, wd, a, L, st, soft) end
          end
        end
      end
    end
  end
  for _, k in ipairs(plan.link or {}) do
    local here = k.to == active and not (k.from == active)
    local z0, z1 = k[3] or cz, k[4] or cz
    if here then z0, z1 = z1, z0 end
    local a = (k.from == active or k.to == active) and PS.LINK_A or PS.LINK_OTHER_A
    local px, py = (cy - k[2]) * s, (k[1] - cx) * kx + (z0 - cz) * kz
    if a > 0 and inside(px, py, hw, hh) then
      local r = rec("link")
      r.x, r.y, r.dir, r.how, r.name, r.L = px, py, z1 >= z0 and 1 or -1, k.kind, k.name, here and k.to or k.from
      r.r, r.g, r.b, r.a, r.w, r.size = PS.LINK_R, PS.LINK_G, PS.LINK_B, a, PS.LINK_W, PS.LINK_SIZE
      if a < PS.LINK_A then r.r, r.g, r.b = PS.LINE_R, PS.LINE_G, PS.LINE_B end
    end
  end
  for _, d in ipairs(plan.doors or {}) do
    local L = D.PlanLevel(plan, d[3])
    local px, py = (cy - d[2]) * s, (d[1] - cx) * kx + ((d[3] or cz) - cz) * kz
    if PS.DOOR_A > 0 and L == active and inside(px, py, hw, hh) then
      local r = rec("door")
      r.x, r.y, r.L, r.size = px, py, L, PS.DOOR_SIZE
      r.r, r.g, r.b, r.a = PS.LINE_R, PS.LINE_G, PS.LINE_B, PS.DOOR_A
    end
  end
  for _, m in ipairs(plan.rooms or {}) do
    local a = m.L == active and PS.LABEL_A or PS.LABEL_OTHER_A
    local px, py = (cy - m[2]) * s, (m[1] - cx) * kx + ((m[3] or cz) - cz) * kz
    if a > 0 and m.name and inside(px, py, hw, hh) then
      local r = rec("label")
      r.x, r.y, r.text, r.a, r.L = px, py, m.name, a, m.L
    end
  end
  return list
end
