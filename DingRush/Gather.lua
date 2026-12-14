-- DingRush gathering (new #90; docs/DESIGN-V6.md 5.8, 5.12): where in this zone the nodes that still give skill are,
-- whether taking them along your quest path pays, and a loop to the best place off it. Mining and Herbalism; the
-- professions tile's rows read it (Craft's gathering branch; new #109's Mining row calls the same API).
local _, DR = ...

local G = { cache = {}, spots = {} }
DR.Gather = G

local floor, ceil, min, max, sqrt = math.floor, math.ceil, math.min, math.max, math.sqrt
local format, tostring, tonumber, type, pairs, ipairs = string.format, tostring, tonumber, type, pairs, ipairs
local tsort = table.sort

G.K = {
  danger = true,      -- new #115: the camp rule at a place (G.Danger), asked in the job's slices (#123)
  STRIP = 150,        -- yd: the band along your path whose nodes you take (75 yd each side). ESTIMATE
  OCC = 0.25,         -- the share of spots that hold a node when you pass. ESTIMATE, not learned
  CELL = 5,           -- percent: a place's cell (one cell a place: Stranglethorn's are 319 x 213 yd)
  MIN_SPOTS = 3,      -- a place has at least this many useful spots
  NAME_SHARE = 0.5,   -- a place takes a sub-zone's name when this share of its spots resolve to it
  DEDUPE = 0.5,       -- percent: spots on one cell of this size are one
  STEPS = 40,         -- route steps ahead read for your path
  AREAS = 4,          -- places in the digest
  LOOPS = 3,          -- off-path places priced for a loop (the nearest to your path)
  NEAR_YD = 300,      -- a place's size counts against its distance: n x NEAR_YD / (NEAR_YD + yd away)
  SOON = 10,          -- a node type this many points away is "Gold at 155 (2 more)" (Live.GatherText)
  MAX_SEC = 120, MOVE_SEC = 30, MOVE_YD = 200,
  READY_GAP = 25,     -- an arrive-ready offer when this close to the skill the next rank needs (G.RankReq)
  TRIP_SEC = 600,     -- a second trip to the profession trainer, in play seconds (#235: the marathon's median trip)
  STOP_YD = 300,      -- a trainer this close to the plan's stop (outside a capital) is at the stop (G.PlanStop)
  LAST_SEC = 300,     -- Gather.Last gives a result at most this old
  PAUSE_EVERY = 20,   -- spots between two pauses (the loop's tour: 40 x this distance sums)
  RARE = { [204] = true, [205] = true, [208] = true, [209] = true, [210] = true, [211] = true }, -- Silver, Gold, Truesilver
}
local K = G.K

local function Live() return DR.Live end
local function profOf(key)
  local L = Live()
  for _, g in ipairs(L and L.GATHER_PROFS or {}) do if g.key == key or g.gm == key then return g end end
  return nil
end
local function size(map)
  local Geo = DR.Geo
  if not (Geo and Geo.Size and map) then return nil end
  return Geo.Size(map)
end
local function nopause() end
local function now0() return GetTime and GetTime() or 0 end

-- Forget every cache (Live.ResetNodes calls it).
function G.Reset()
  G.cache, G.spots = {}, {}
end

-- The node spots of a map, or nil: {n, x = {}, y = {} (0-1), req = {}, id = {}} from Live:Nodes. Spots on one DEDUPE % cell
-- are one; a cell of several types drops the rare veins (K.RARE) if another is there, then keeps the lowest req.
function G.Spots(prof, map, pause)
  pause = pause or nopause
  local L, g = Live(), profOf(prof)
  if not (L and L.Nodes and g and map) then return nil end
  local ok, c = pcall(L.Nodes, L, g, map)
  if not ok or type(c) ~= "table" or (c.n or 0) == 0 then return nil end
  local ck = g.gm .. map
  local s = G.spots[ck]
  if s and s.src == c then return s end
  local reqs = L.REQ and L.REQ[g.gm] or {}
  local cells, order = {}, {}
  local q = K.DEDUPE / 100
  for i = 1, c.n do
    local id = c.id[i]
    if reqs[id] then
      local key = floor(c.x[i] / q) * 100000 + floor(c.y[i] / q)
      local e = cells[key]
      if not e then e = { x = c.x[i], y = c.y[i], ids = {} }; cells[key] = e; order[#order + 1] = key end
      e.ids[id] = true
    end
    if i % (K.PAUSE_EVERY * 4) == 0 then pause() end
  end
  tsort(order)
  pause()
  s = { src = c, n = 0, x = {}, y = {}, req = {}, id = {} }
  for k, key in ipairs(order) do
    local e = cells[key]
    local common = false
    for id in pairs(e.ids) do if not K.RARE[id] then common = true end end
    local best, bestReq
    for id in pairs(e.ids) do
      if not (common and K.RARE[id]) then
        local r = reqs[id]
        if not bestReq or r < bestReq or (r == bestReq and id < best) then best, bestReq = id, r end
      end
    end
    local n = s.n + 1
    s.n, s.x[n], s.y[n], s.req[n], s.id[n] = n, e.x, e.y, bestReq, best
    if k % (K.PAUSE_EVERY * 4) == 0 then pause() end
  end
  G.spots[ck] = s
  return s
end

-- One danger rule for the router and gathering: Replan.LIVE_GUARD.PlaceGate(pt, level, pause) -> gate, mob, else nothing.
-- Dark unless K.danger and Plan.K.placeGate are on; asks at a place's centre. Without a pause it asks only once the guard's
-- indexes are built (GUARD.Built).
function G.Danger(map, x, y, level, pause)
  if not G.K.danger then return nil end
  local Pl = DR.Plan
  if not (Pl and type(Pl.K) == "table" and Pl.K.placeGate) then return nil end
  local RP = DR.Replan
  local GU = RP and RP.LIVE_GUARD
  local f = type(GU) == "table" and GU.PlaceGate
  if type(f) ~= "function" then return nil end
  if not pause and not (type(GU.Built) == "function" and GU.Built()) then return nil end
  local RL = RP.live -- (the indexes are built for your side: set it as the plan does when no plan ran yet)
  if type(RL) == "table" and not RL.side and UnitFactionGroup then
    RL.side = UnitFactionGroup("player") == "Horde" and "H" or "A"
  end
  local C = DR.Craft
  local ok, gate, mob = (C and C.PCall or pcall)(f, { map = map, x = x, y = y }, level, pause)
  if not (ok and gate) then return nil end
  local name, lv
  if type(mob) == "table" then
    name = mob.name
    lv = tonumber(mob.level) or tonumber(mob.hi) or tonumber(mob.ml) or tonumber(mob.lo)
  elseif type(mob) == "string" then
    name = mob
  end
  if type(gate) == "table" then
    name = name or gate.name
    lv = lv or tonumber(gate.level) or tonumber(gate.ml)
  end
  name = type(name) == "string" and name ~= "" and name or "a camp"
  return format("%s%s near them: 3+ above you", name, lv and format(" (%d)", lv) or "")
end

---------------------------------------------------------------------------------------------------- geometry
-- distance in yards from point (px, py) to segment a-b, all in yards
local function segDist(px, py, ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  local l2 = dx * dx + dy * dy
  local t = 0
  if l2 > 0 then t = max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / l2)) end
  local cx, cy = ax + t * dx - px, ay + t * dy - py
  return sqrt(cx * cx + cy * cy)
end

-- the steps ahead: the navigator's (its steps in the order it shows them, from the current one), else Live's route
local function stepsAhead()
  local N = DR.Nav
  local nav = type(DingRushLog) == "table" and DingRushLog.nav or nil
  local steps, i0 = N and N.steps, type(nav) == "table" and tonumber(nav.step) or nil
  if type(steps) == "table" and i0 then return steps, i0 end
  local L = Live()
  local r = L and L.route
  if type(r) == "table" and type(r.steps) == "table" and L.stepIndex then return r.steps, L.stepIndex end
  return nil
end

-- your path on this map in yards: {pts = {{x, y}...}, disks = {{x, y, r}}} from you and the steps ahead
local function pathOf(map, x, y, w, h)
  local pts, disks = { { x / 100 * w, y / 100 * h } }, {}
  local steps, i0 = stepsAhead()
  if steps then
    for i = i0, min(#steps, i0 + K.STEPS - 1) do
      local s = steps[i]
      if type(s) == "table" and s.map and s.map ~= map then break end
      if type(s) == "table" and s.map == map and tonumber(s.x) and tonumber(s.y) then
        local px, py = s.x / 100 * w, s.y / 100 * h
        pts[#pts + 1] = { px, py }
        if (s.type == "COMPLETE" or s.type == "GRIND") and tonumber(s.radius) then
          disks[#disks + 1] = { px, py, tonumber(s.radius) }
        end
      end
    end
  end
  return { pts = pts, disks = disks }
end

-- the distance in yards from a spot (yards) to the path
local function offPath(P, sx, sy)
  local pts = P.pts
  local best = sqrt((sx - pts[1][1]) ^ 2 + (sy - pts[1][2]) ^ 2)
  for i = 2, #pts do
    local d = segDist(sx, sy, pts[i - 1][1], pts[i - 1][2], pts[i][1], pts[i][2])
    if d < best then best = d end
  end
  for _, c in ipairs(P.disks) do
    local d = max(0, sqrt((sx - c[1]) ^ 2 + (sy - c[2]) ^ 2) - c[3])
    if d < best then best = d end
  end
  return best
end

-- Places: the useful spots on one K.CELL % cell, at least K.MIN_SPOTS, never merged: merging chained Stranglethorn's 113
-- spots into one place 2,971 yd wide; single cells give 18 places of at most 323 yd.
local function cluster(list, pause)
  local cs = K.CELL / 100
  local cell, keys = {}, {}
  for i, u in ipairs(list) do
    local key = floor(u.x / cs) * 1000 + floor(u.y / cs)
    local c = cell[key]
    if not c then c = {}; cell[key] = c; keys[#keys + 1] = key end
    c[#c + 1] = i
    if i % K.PAUSE_EVERY == 0 then pause() end
  end
  tsort(keys)
  local out = {}
  for _, k in ipairs(keys) do
    if #cell[k] >= K.MIN_SPOTS then out[#out + 1] = cell[k] end
  end
  return out
end

-- A place's name: the sub-zone (Nav.SubzoneAt, learned in play) of NAME_SHARE of its spots or more, else
-- "around 45, 45" (its centre), so the row always says where. -> name, named, cx, cy
local function nameOf(map, list, members)
  local N = DR.Nav
  local count, sx, sy = {}, 0, 0
  for _, i in ipairs(members) do
    local u = list[i]
    sx, sy = sx + u.x, sy + u.y
    if N and N.SubzoneAt then
      local ok, v = pcall(N.SubzoneAt, map, u.x * 100, u.y * 100)
      if ok and type(v) == "string" and v ~= "" then count[v] = (count[v] or 0) + 1 end
    end
  end
  local n = #members
  local cx, cy = sx / n * 100, sy / n * 100
  local bestN, best = 0, nil
  for name, c in pairs(count) do
    if c > bestN or (c == bestN and best and name < best) then bestN, best = c, name end
  end
  if best and bestN >= K.NAME_SHARE * n then return best, true, cx, cy end
  return format("around %d, %d", floor(cx + 0.5), floor(cy + 0.5)), false, cx, cy
end

---------------------------------------------------------------------------------------------------- the compute
local function speed()
  local V = DR.Value
  local mounted = IsMounted and DR.Plain and DR.Plain(IsMounted()) and true or false
  return mounted and V.OFFER.RIDE or V.OFFER.WALK, mounted
end

-- the point's context: a skill gate ahead binds it (Live:TickGather's rule)
local function pointCtx(g, rank, maxRank, mounted)
  local L = Live()
  local gate = L and type(L.gates) == "table" and L.gates[g.key]
  local on = gate and (gate.gap or 0) > 0 and gate.gap <= 25 and (not maxRank or (gate.req or 0) <= maxRank)
  return { mounted = mounted, binding = on and true or nil }
end
G.PointCtx = pointCtx

local function routeSig()
  local steps, i0 = stepsAhead()
  return tostring(steps) .. ":" .. tostring(i0)
end

-- Is cached result c still good? Not after a new map, skill, cap, route or step, at MAX_SEC old, or MOVE_SEC old and
-- MOVE_YD from where it was made.
function G.Fresh(c, prof, rank, maxRank, map, x, y, now)
  if type(c) ~= "table" or c.prof ~= prof or c.rank ~= rank or c.max ~= maxRank or c.map ~= map then return false end
  if c.route ~= routeSig() then return false end
  local age = now - (c.t or -1e9)
  if age < 0 or age >= K.MAX_SEC then return false end
  if age < K.MOVE_SEC then return true end
  local w, h = size(map)
  if not (w and x and y and c.x and c.y) then return true end
  local dx, dy = (x - c.x) / 100 * w, (y - c.y) / 100 * h
  return sqrt(dx * dx + dy * dy) < K.MOVE_YD
end

-- The last result for the map (any map when nil), at most LAST_SEC old, or nil.
function G.Last(prof, map)
  local g = profOf(prof)
  local c = g and G.cache[g.key]
  if c and (map == nil or c.map == map) and now0() - (c.t or -1e9) <= K.LAST_SEC then return c end
  return nil
end

-- E expected points as a Value.Offer of n = ceil(E) points at chance E / n (Offer sums chance x Point over n), so the
-- hover and /dr why agree
local function offer(g, rank, level, E, nodes, work, detour, loot, ctx, now, name)
  local V = DR.Value
  local n = max(1, ceil(E - 1e-9))
  local ok, r = pcall(V.Offer, { kind = "gather", prof = g.key, skill = rank, level = level, chance = E > 0 and E / n or 0,
    points = n, work = nodes * work, detour = detour, loot = loot, ctx = ctx, now = now, name = name, explain = false })
  return ok and r or nil
end

-- The result for prof at rank/max (cached while Gather.Fresh), or nil. opts = {map, x, y, level, now, pause, force}. Only the
-- tile's advice and /dr gather compute; the rest read Gather.Last. A yielding pause: call directly or via Craft.PCall, NEVER
-- pcall (Lua 5.1 can't yield across it).
function G.Where(prof, rank, maxRank, opts)
  opts = opts or {}
  local g = profOf(prof)
  rank = tonumber(rank)
  if not (g and rank) then return nil end
  local map, x, y = opts.map, opts.x, opts.y
  if not map then map, x, y = DR.Pos() end
  if not (map and x and y) then return nil end
  local now = opts.now or now0()
  local c = G.cache[g.key]
  if not opts.force and G.Fresh(c, g.key, rank, maxRank, map, x, y, now) then return c end
  local res = G.Compute(g, rank, maxRank, map, x, y, now, opts)
  G.cache[g.key] = res
  return res
end

-- res = {prof, rank, max, map, x, y, t, level, useful, total, nodata | none, clusters = {{name, named, x, y, n, on, near,
-- reach, width, dist, danger}} (safe first, then on your path, then size/distance), best, path = {nodes, points, sec, detour,
-- offer}, loop = {c, nodes, points, sec, walk, offer}, pointSec (Value.Point)}
function G.Compute(g, rank, maxRank, map, x, y, now, opts)
  local L, V = Live(), DR.Value
  local pause = opts.pause or nopause
  local res = { prof = g.key, rank = rank, max = maxRank, map = map, x = x, y = y, t = now, route = routeSig(),
    useful = 0, total = 0, clusters = {} }
  local s = G.Spots(g.key, map, pause)
  local w, h = size(map)
  if not (w and h and L and L.Band and V) then res.nodata = true return res end
  if not s then
    -- GatherInfo's rule (Live's): no node map only without the dump's table; else this map has no spot
    if type(_G[g.data]) == "table" then res.none = true else res.nodata = true end
    return res
  end
  res.total = s.n
  local level = tonumber(opts.level) or (DR.U and DR.U.level and DR.U.level()) or 1
  res.level = level
  local spd, mounted = speed()
  local P = pathOf(map, x, y, w, h)
  local half = K.STRIP / 2
  local px, py = x / 100 * w, y / 100 * h
  local list = {}
  local loots = {}
  local function lootOf(id, req)
    local l = loots[id]
    if l == nil then
      local okL, v = pcall(V.Loot, g.key, L.NODE_ITEM and L.NODE_ITEM[id], req, level)
      l = okL and tonumber(v) or 0
      loots[id] = l
    end
    return l
  end
  for i = 1, s.n do
    local req = s.req[i]
    local band = L.Band(rank, maxRank, req)
    if band == "orange" or band == "yellow" or band == "green" then
      local sx, sy = s.x[i] * w, s.y[i] * h
      list[#list + 1] = { x = s.x[i], y = s.y[i], req = req, id = s.id[i], yx = sx, yy = sy,
        d = offPath(P, sx, sy), chance = V.NodeChance(rank, req) }
    end
    if i % K.PAUSE_EVERY == 0 then pause() end
  end
  res.useful = #list
  -- the places
  for _, members in ipairs(cluster(list, pause)) do
    local name, named, cx, cy = nameOf(map, list, members)
    local cl = { name = name, named = named, x = cx, y = cy, n = #members, on = 0, members = members }
    cl.danger = G.Danger(map, cx, cy, level, opts.pause)
    local nd, ni, sd
    local ccx, ccy, width = cx / 100 * w, cy / 100 * h, 0
    for _, i in ipairs(members) do
      local u = list[i]
      if u.d <= half then cl.on = cl.on + 1 end
      local d = sqrt((u.yx - px) ^ 2 + (u.yy - py) ^ 2)
      if not nd or d < nd.d then nd, ni = { x = u.x * 100, y = u.y * 100, d = d }, i end
      if not sd or u.d < sd then sd = u.d end
      width = max(width, 2 * sqrt((u.yx - ccx) ^ 2 + (u.yy - ccy) ^ 2))
      if cl.danger then u.danger = true end
    end
    local reach = 0
    for _, i in ipairs(members) do
      local u, a = list[i], list[ni]
      reach = max(reach, sqrt((u.yx - a.yx) ^ 2 + (u.yy - a.yy) ^ 2))
    end
    cl.near, cl.dist, cl.reach, cl.width, cl.off = nd, nd.d, reach, width, sd
    cl.score = cl.n * K.NEAR_YD / (K.NEAR_YD + nd.d)
    res.clusters[#res.clusters + 1] = cl
    pause()
  end
  tsort(res.clusters, function(a, b)
    if (a.danger and true or false) ~= (b.danger and true or false) then return not a.danger end
    if a.on ~= b.on then return a.on > b.on end
    if a.score ~= b.score then return a.score > b.score end
    return a.name < b.name
  end)
  local b1 = res.clusters[1]
  res.best = (b1 and not b1.danger) and b1 or nil
  -- a point's worth now (the words "a point is worth ~N s to you now")
  local pctx = pointCtx(g, rank, maxRank, mounted)
  local okP, pt = pcall(V.Point, g.key, rank, level, pctx)
  res.pointSec = okP and tonumber(pt) or nil
  local cap = maxRank and maxRank > 0 and (maxRank - rank) or 300
  local work = V.OFFER.WORK[g.key] or 0
  -- on your path: the useful spots within STRIP / 2 (a COMPLETE or GRIND step's area is a disk of its radius); OCC of
  -- them hold a node (ESTIMATE), each NodeChance; detour 2 d x OFFER.PATH at your speed, OFFER.WORK a node
  local nodes, points, detour, loot = 0, 0, 0, 0
  for k, u in ipairs(list) do
    if u.d <= half and not u.danger then
      nodes = nodes + K.OCC
      points = points + K.OCC * u.chance
      detour = detour + K.OCC * 2 * u.d * V.OFFER.PATH / spd
      loot = loot + K.OCC * lootOf(u.id, u.req)
    end
    if k % K.PAUSE_EVERY == 0 then pause() end
  end
  points = min(points, cap)
  if nodes > 0 then
    local r = offer(g, rank, level, points, nodes, work, detour, loot, pctx, now, "your quest path")
    res.path = { nodes = nodes, points = points, detour = detour, sec = nodes * work + detour, offer = r }
  end
  -- a loop: the K.LOOPS safe places off your path nearest to it, each priced; the best net
  local cands = {}
  for _, cl in ipairs(res.clusters) do
    if cl.on == 0 and not cl.danger then cands[#cands + 1] = cl end
  end
  tsort(cands, function(a, b) if a.off ~= b.off then return a.off < b.off end return a.name < b.name end)
  for c = 1, min(K.LOOPS, #cands) do
    local pick = cands[c]
    local m = pick.members
    -- in at the spot nearest your path, a nearest-neighbour tour, out from the last spot back to your path
    local start, sd = nil, nil
    for _, i in ipairs(m) do
      local u = list[i]
      if not sd or u.d < sd then start, sd = i, u.d end
    end
    local left, tour, cur, ops = {}, 0, start, 0
    for _, i in ipairs(m) do if i ~= start then left[#left + 1] = i end end
    while #left > 0 do
      local bi, bd
      for k, i in ipairs(left) do
        local a, b = list[cur], list[i]
        local d = sqrt((a.yx - b.yx) ^ 2 + (a.yy - b.yy) ^ 2)
        if not bd or d < bd then bi, bd = k, d end
      end
      tour = tour + bd
      cur = table.remove(left, bi)
      ops = ops + #left
      if ops >= K.PAUSE_EVERY * 40 then ops = 0; pause() end
    end
    local lnodes, lpoints, lloot = 0, 0, 0
    for _, i in ipairs(m) do
      local u = list[i]
      lnodes = lnodes + K.OCC
      lpoints = lpoints + K.OCC * u.chance
      lloot = lloot + K.OCC * lootOf(u.id, u.req)
    end
    lpoints = min(lpoints, cap)
    local walk = (sd + tour + list[cur].d) * V.OFFER.PATH / spd
    local r = offer(g, rank, level, lpoints, lnodes, work, walk, lloot, pctx, now, pick.name)
    local lp = { c = pick, nodes = lnodes, points = lpoints, walk = walk, sec = walk + lnodes * work, offer = r }
    if r and (not res.loop or r.net > res.loop.offer.net) then res.loop = lp end
    pause()
  end
  return res
end

-- The seconds of play the gathering here adds to the arrival (#90): for Mining and Herbalism, the last result's quest-path
-- nodes and its loop, each counted only when Value.Offer says take. Reads Gather.Last (no compute). -> sec, {prof = sec}
function G.ExtraSec()
  local total, by = 0, {}
  for _, prof in ipairs({ "Mining", "Herbalism" }) do
    local c = G.Last(prof)
    if type(c) == "table" and not c.none and not c.nodata then
      local sec = 0
      local p, l = c.path, c.loop
      if p and p.offer and p.offer.take then sec = sec + (tonumber(p.sec) or 0) end
      if l and l.offer and l.offer.take then sec = sec + (tonumber(l.sec) or 0) end
      if sec > 0 then by[prof] = sec; total = total + sec end
    end
  end
  return total, by
end

---------------------------------------------------------------------------------------------------- the words
local function mins(sec)
  local m = (tonumber(sec) or 0) / 60
  if m < 1 then return "under 1 min" end
  return format("~%d min", floor(m + 0.5))
end
local function about(x)
  x = tonumber(x) or 0
  if x < 1 then return format("%.1f", floor(x * 10 + 0.5) / 10) end
  return tostring(floor(x + 0.5))
end

-- "Nesingwary's Expedition" | "the spots around 45, 45"
function G.PlaceName(c)
  if type(c) ~= "table" then return nil end
  return c.named and c.name or ("the spots " .. tostring(c.name))
end

-- "most at Nesingwary's Expedition" | "most around 45, 45" | nil (no safe place)
function G.RowSuffix(res)
  local b = type(res) == "table" and res.best
  if not b then return nil end
  return (b.named and "most at " or "most ") .. b.name
end

-- The skill the trainer's next rank needs at this cap: Craft.NEXT_RANK's (50, 125, 200), else 25 under the cap.
function G.RankReq(cap)
  local CN = DR.Craft and DR.Craft.NEXT_RANK
  local e = cap and CN and CN[cap]
  return e and tonumber(e[2]) or (cap and cap - 25)
end

-- The arrive-ready offer: short of the skill the next rank needs (G.RankReq) by gap points, the nodes taken first let the
-- trainer teach it in the same stop. Prices the cheaper of path and loop per point. -> {gap, req, nodes, sec, saves, take, rank,
-- city, where} or nil (no next rank, level too low, trainable already, far, or the spots can't give gap points).
function G.Ready(res, level, city)
  if type(res) ~= "table" or res.none or res.nodata then return nil end
  local cap, rank = tonumber(res.max), tonumber(res.rank)
  local NR = DR.Live and DR.Live._ and DR.Live._.NEXT_RANK
  local nr = cap and NR and NR[cap]
  if not (nr and rank) then return nil end
  local req = G.RankReq(cap)
  local gap = req - rank
  if gap <= 0 or gap > K.READY_GAP then return nil end
  if (tonumber(level) or tonumber(res.level) or 1) < nr[2] then return nil end
  local pick
  for _, src in ipairs({ res.path or false, res.loop or false }) do
    if src and src.offer and (tonumber(src.points) or 0) >= gap and (tonumber(src.nodes) or 0) > 0
      and (not pick or src.sec / src.points < pick.sec / pick.points) then
      pick = src
    end
  end
  if not pick then return nil end
  local sec = pick.sec * gap / pick.points
  return { gap = gap, req = req, nodes = ceil(pick.nodes * gap / pick.points - 1e-9), sec = sec, saves = K.TRIP_SEC,
    take = sec < K.TRIP_SEC, rank = nr[1], city = city, where = pick.c and ("at " .. G.PlaceName(pick.c)) or "on your quest path" }
end

-- "Mining 120 of 125: 5 more nodes on your quest path (~2 min) before Ironforge, then Expert Mining in the same stop
-- (saves a trip, ~10 min)"; nil unless taking them beats the trip.
function G.ReadyLine(res, r)
  if type(r) ~= "table" or not r.take then return nil end
  local n = format("%d more node%s", r.nodes, r.nodes == 1 and "" or "s")
  return format("%s %d of %d: %s %s (%s) before %s, then %s %s in the same stop (saves a trip, %s)", res.prof, res.rank,
    r.req or res.max, n, r.where, mins(r.sec), r.city or "the trainer", r.rank, res.prof, mins(r.saves))
end

-- The plan's next stop (Moves.NextStop) when a trainer of prof's next rank stands there (a capital: on its map; else within
-- K.STOP_YD of the stop's NPC): {name, at, npc, level}, else nil. Memoised on the stop and Live's services index.
local stopMemo = {}
function G.PlanStop(prof, cap)
  local Pl, MV, L = DR.Plan, DR.Moves, Live()
  local p = Pl and Pl.Get and Pl.Get()
  cap = tonumber(cap)
  if not (p and cap and MV and MV.NextStop and MV.NpcAt and L and L.TrainMatch) then return nil end
  local st = MV.NextStop(p, p.cur)
  if type(st) ~= "table" or not st.town then return nil end
  local key = tostring(prof) .. ":" .. cap
  local m = stopMemo[key]
  if m and m.st == st and m.svc == L.services then return m.v or nil end
  local v = false
  local at = MV.NpcAt(st.town)
  local NR = L._ and L._.NEXT_RANK
  local nr = NR and NR[cap]
  local list = at and nr and type(L.services) == "table" and L.services[at.map]
  if type(list) == "table" then
    local CITY, PD = L.CITY or {}, DR.Nav and DR.Nav.PointDistance
    local okM, match = pcall(L.TrainMatch, L, { name = prof, max = cap }, nr[1])
    for _, n in ipairs(okM and list or {}) do
      local okT, hit = pcall(match, n)
      if okT and hit then
        local d = not CITY[at.map] and PD and PD(at, { map = at.map, x = n.x, y = n.y })
        if CITY[at.map] or (d and d <= K.STOP_YD) then
          local N = DR.Nav
          local okS, sub = pcall(function() return N and N.SubzoneAt and N.SubzoneAt(at.map, at.x, at.y) end)
          local name = CITY[at.map] or (okS and type(sub) == "string" and sub ~= "" and sub) or DR.ZoneName(at.map)
          v = { name = name, at = at, npc = tonumber(st.town), level = tonumber(st.at), trainer = n.name }
          break
        end
      end
    end
  end
  stopMemo[key] = { st = st, svc = L.services, v = v }
  return v or nil
end

-- The arrive-ready offers worth taking before the plan's next stop, from Gather.Last (never a compute): a list of
-- {prof, r (G.Ready's), line, stop}; {} for none. The level is the plan's at the stop when it is higher than yours.
local READY_PROFS, readyMemo = { "Mining", "Herbalism" }, {}
function G.StopReady()
  local same, got = true, {}
  for k, prof in ipairs(READY_PROFS) do
    local c = G.Last(prof)
    local s = c and not c.none and not c.nodata and G.PlanStop(c.prof, c.max) or nil
    got[k * 2 - 1], got[k * 2] = c or false, s or false
    if readyMemo[k * 2 - 1] ~= got[k * 2 - 1] or readyMemo[k * 2] ~= got[k * 2] then same = false end
  end
  if same and readyMemo.out then return readyMemo.out end
  local out = {}
  for k = 1, #READY_PROFS do
    local c, s = got[k * 2 - 1], got[k * 2]
    if c and s then
      local lv = max(tonumber(c.level) or 1, floor(tonumber(s.level) or 0))
      local r = G.Ready(c, lv, s.name)
      local line = r and G.ReadyLine(c, r)
      if line then out[#out + 1] = { prof = c.prof, r = r, line = line, stop = s } end
    end
  end
  readyMemo = got
  readyMemo.out = out
  return out
end

-- The digest (the hover's block and /dr gather where); {} for res.none.
function G.Lines(res)
  if type(res) ~= "table" or res.none then return {} end
  local out = {}
  if res.nodata then
    out[1] = "No node map for this zone (GatherMate2 with its data shows where the nodes are)."
    return out
  end
  out[#out + 1] = format("Where on this map (%d spots that give skill at %d, of %d):", res.useful, res.rank, res.total)
  if #res.clusters == 0 then out[#out + 1] = "  no place with 3 or more of them" end
  for i = 1, min(K.AREAS, #res.clusters) do
    local c = res.clusters[i]
    local t = format("  %s: %d spots", c.name:gsub("^%l", string.upper), c.n)
    if c.on > 0 then t = t .. format(" \194\183 %d on your quest path", c.on) end
    if c.danger then t = t .. " \194\183 " .. tostring(c.danger) end
    out[#out + 1] = t
  end
  local verb = res.prof
  local p = res.path
  if p and p.nodes > 0 and p.offer then
    local nn = about(p.nodes)
    out[#out + 1] = format("On your quest path: ~%s node%s (%s), about +%s %s: %s", nn, nn == "1" and "" or "s",
      mins(p.sec), about(p.points), verb, p.offer.take and "worth it" or "not worth the detours (take the ones right on your path)")
  else
    out[#out + 1] = "On your quest path: no spots that give skill"
  end
  local l = res.loop
  if l and l.offer then
    local per = (l.points > 0) and l.sec / l.points or nil
    local why = ""
    if not l.offer.take and res.pointSec and per then
      why = format(" (~%d s a point; a point is worth ~%d s to you now)", floor(per + 0.5), floor(res.pointSec + 0.5))
    end
    out[#out + 1] = format("A loop %s %s: %s for ~%s points: %s%s", l.c.named and "at" or "to the spots", l.c.name,
      mins(l.sec), about(l.points), l.offer.take and "worth it" or "not worth it now", why)
  end
  local L = Live()
  local okC, city = pcall(function() return L and L.CityAhead and L:CityAhead() end)
  city = okC and city or nil
  if not city then -- (#202: no capital on the route ahead: the plan's next stop when its trainer teaches the rank)
    local s = G.PlanStop(res.prof, res.max)
    city = s and s.name
  end
  local line = G.ReadyLine(res, G.Ready(res, res.level, city))
  if line then out[#out + 1] = line end
  return out
end

-- The digest on a tooltip (DR.Tip rows).
function G.Tooltip(tt, res)
  local T = DR.Tip
  if not (tt and tt.AddLine and T and type(res) == "table") then return end
  local lines = G.Lines(res)
  if #lines == 0 then return end
  T.Gap(tt)
  T.Head(tt, (lines[1]:gsub(":$", "")))
  for i = 2, #lines do T.Note(tt, (lines[i]:gsub("^  ", ""))) end
end

-- The row's click with no confirmed node: a waypoint to the best place's nearest spot (arrive: the place's reach,
-- Craft:Waypoint's wp.arrive; wp.said its chat line), or nil.
function G.Target(res)
  local b = type(res) == "table" and res.best
  if not (b and b.near) then return nil end
  local place = G.PlaceName(b)
  local head = format("%s: %s", res.prof == "Herbalism" and "Pick" or "Mine", place)
  -- arrived once you are among its spots: the farthest of them from the one the arrow takes, 40 to 150 yd
  local r = min(150, max(40, tonumber(b.reach) or 40))
  local what = format("%d spots that give skill (none confirmed yet)", b.n)
  return { map = res.map, x = b.near.x, y = b.near.y, arrive = r,
    key = format("prof:%s:place:%d:%d:%d", res.prof, res.map, floor(b.x + 0.5), floor(b.y + 0.5)),
    title = head, head = head, act = format("%s: %s", place:gsub("^%l", string.upper), what), place = place,
    said = format("Heading to %s: %s", place, what) }
end

-- Spots within r yd (a field cluster's "+ 3 Iron spots here").
function G.SpotsNear(prof, map, x, y, r)
  local s = G.Spots(prof, map)
  local w, h = size(map)
  if not (s and w and x and y) then return 0 end
  local n = 0
  for i = 1, s.n do
    local dx, dy = (s.x[i] - x / 100) * w, (s.y[i] - y / 100) * h
    if dx * dx + dy * dy <= r * r then n = n + 1 end
  end
  return n
end

-- /dr gather where (the last result while it is fresh; made again only when stale)
function G.Print(say)
  say = say or DR.Print
  local L = Live()
  local any = false
  for _, g in ipairs(L and L.GATHER_PROFS or {}) do
    local sk = L.skills and L.skills[g.key]
    if sk and sk.rank then
      any = true
      local res = G.Where(g.key, sk.rank, sk.max, {})
      if not res then say(g.key .. ": no position")
      elseif res.none then say(format("%s %d/%d: no veins or herbs of it on this map", g.key, sk.rank, sk.max or 0))
      else
        say(format("%s %d/%d:", g.key, sk.rank, sk.max or 0))
        for _, line in ipairs(G.Lines(res)) do say("  " .. line) end
      end
    end
  end
  if not any then say("gather where: no Mining or Herbalism skill read yet") end
end
