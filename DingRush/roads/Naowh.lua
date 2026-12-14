-- Roads, part 3/3: Roads.NW, Naowh Forever Journeys' walking maps (navmesh), and the learning ticker.
local _, DR = ...
local Roads = DR.Roads
local C = Roads.C
local min, max, type, ipairs, tonumber, format, pcall = math.min, math.max, type, ipairs, tonumber, string.format, pcall

-- #162: Roads.NW.Way(a, b): the way a -> b over Naowh Journeys' walking maps (navmesh tiles joined by crossings), as
-- points on a's map; nil until known. Only documented public pieces of NaowhForever.Journeys.Walk are used; the path
-- is put together here as Walk.lua does (crossing chain, funnel algorithm per tile).
do
  local NW = { C = { BUDGET = 3, REACHES = 16, CACHE = 64, MOVED = 25, MIN_YD = 30, MAX_YD = 6000, THIN = 5,
    RETRY = 10, DATA = "NaowhForever_JourneysData" } }
  Roads.NW = NW
  local NC = NW.C
  NW.cache, NW.nCache, NW.reaches, NW.reachList, NW.queue = {}, 0, {}, {}, {}
  local SIDES = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
  local NEED = { "From", "Tile", "TileOf", "StandOn", "Spread", "StartBudget", "Ready" }

  local function ms()
    if debugprofilestop then return debugprofilestop() end
    return os and os.clock and os.clock() * 1000 or 0
  end
  local function combat() return InCombatLockdown and InCombatLockdown() and true or false end

  -- NaowhForever.Journeys and its Walk, when every piece used here is there.
  function NW.Api()
    local ns = _G.NaowhForever
    local Jy = type(ns) == "table" and ns.Journeys
    local W = type(Jy) == "table" and Jy.Walk
    if type(W) ~= "table" then return nil end
    for _, k in ipairs(NEED) do if type(W[k]) ~= "function" then return nil end end
    return W, Jy, ns
  end

  -- Walk, once its data is loaded (Ready loads it: out of combat, with the Journeys module on or the data loaded).
  function NW.Usable()
    if NW.broken then return nil end
    local W, Jy, ns = NW.Api()
    if not W then return nil end
    if NW.ready and NW.W == W then return W end
    local now = GetTime and GetTime() or 0
    if NW.triedAt and now - NW.triedAt < NC.RETRY then return nil end
    if combat() then return nil end
    local loaded = ns.JourneyData ~= nil
    if not loaded then
      local okL, isL = pcall(function() return C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(NC.DATA) end)
      loaded = okL and isL and true or false
    end
    if not loaded then
      local okO, on = pcall(function() return type(Jy.On) == "function" and Jy.On() end)
      if not (okO and on) then NW.triedAt = now return nil end
    end
    local ok, r = pcall(W.Ready)
    if ok and r == true then
      NW.ready, NW.W = true, W
      return W
    end
    NW.triedAt = now
    return nil
  end

  -- our {map, x, y} as Journeys' spot {c, x = world X (north), y = world Y (west)}
  local function spotOf(p)
    local wx, wy, inst = Roads.World(p.map, p.x, p.y)
    if not wx then return nil end
    return { c = inst, x = wy, y = wx }
  end
  -- world X, Y as percent on map m (may be outside 0..100)
  local function onMap(m, X, Y)
    local b = Roads.Bounds(m)
    if not b or b[3] == b[1] or b[4] == b[2] then return nil end
    return (Y - b[1]) / (b[3] - b[1]) * 100, (X - b[2]) / (b[4] - b[2]) * 100
  end

  local function sets() return { cost = {}, done = {}, heap = {}, prev = {} } end
  local setB, setMid = sets(), sets()
  local function pause()
    local co = coroutine.running()
    if co and co == NW.co and ms() > (NW.deadline or 0) then coroutine.yield() end
  end

  -- the funnel over a tile's polygon chain (Walk.lua's Portal and Funnel): the corners after (fx, fy), up to (tx, ty)
  local function area2(ax, ay, bx, by, cx, cy) return (cx - ax) * (by - ay) - (bx - ax) * (cy - ay) end
  local function portal(tile, p, q, fromX, fromY, toX, toY)
    local poly = tile.polys[p]
    for k = 1, #poly do
      if tile.nbr[p][k] == q then
        local a, b = poly[k], poly[k % #poly + 1]
        local ax, ay, bx, by = tile.vx[a], tile.vy[a], tile.vx[b], tile.vy[b]
        if area2(fromX, fromY, toX, toY, ax, ay) > 0 then ax, ay, bx, by = bx, by, ax, ay end
        return ax, ay, bx, by
      end
    end
  end
  local function funnel(lx, ly, rx, ry, out)
    local n = #lx
    local apx, apy = lx[1], ly[1]
    local flx, fly, frx, fry = lx[1], ly[1], rx[1], ry[1]
    local apex
    local left, right = 1, 1
    local i, guard = 2, 0
    while i <= n do
      guard = guard + 1
      if guard > 20 * n + 100 then break end
      local nlx, nly, nrx, nry = lx[i], ly[i], rx[i], ry[i]
      local restart = false
      if area2(apx, apy, frx, fry, nrx, nry) <= 0 then
        if (apx == frx and apy == fry) or area2(apx, apy, flx, fly, nrx, nry) > 0 then
          frx, fry, right = nrx, nry, i
        else
          out[#out + 1], out[#out + 2] = flx, fly
          apx, apy, apex = flx, fly, left
          frx, fry, right = apx, apy, apex
          i, restart = apex + 1, true
        end
      end
      if not restart and area2(apx, apy, flx, fly, nlx, nly) >= 0 then
        if (apx == flx and apy == fly) or area2(apx, apy, frx, fry, nlx, nly) < 0 then
          flx, fly, left = nlx, nly, i
        else
          out[#out + 1], out[#out + 2] = frx, fry
          apx, apy, apex = frx, fry, right
          flx, fly, left = apx, apy, apex
          i, restart = apex + 1, true
        end
      end
      if not restart then i = i + 1 end
    end
    out[#out + 1], out[#out + 2] = lx[n], ly[n]
  end
  -- the corners along polygon chain `chain` of tile from (fx, fy) to (tx, ty), added to out
  local function segment(tile, chain, fx, fy, tx, ty, out)
    local lx, ly, rx, ry = { fx }, { fy }, { fx }, { fy }
    for k = 1, #chain - 1 do
      local a, b = chain[k], chain[k + 1]
      local ax, ay, bx, by = portal(tile, a, b, tile.cx[a], tile.cy[a], tile.cx[b], tile.cy[b])
      if not ax then return false end
      lx[#lx + 1], ly[#ly + 1], rx[#rx + 1], ry[#ry + 1] = ax, ay, bx, by
    end
    lx[#lx + 1], ly[#ly + 1], rx[#rx + 1], ry[#ry + 1] = tx, ty, tx, ty
    funnel(lx, ly, rx, ry, out)
    pause()
    return true
  end
  -- polygons from `from` to `to` along prev (a walk spread from `from`)
  local function chainTo(prev, from, to)
    local chain, p, guard = {}, to, 0
    while p and p ~= from do
      guard = guard + 1
      if guard > 100000 then return nil end
      table.insert(chain, 1, p)
      p = prev[p]
    end
    if not p then return nil end
    table.insert(chain, 1, from)
    return chain
  end
  local function polyFor(tile, id)
    for _, c in ipairs(tile.cross or {}) do if c[1] == id then return c[2] end end
  end

  -- where a spot stands (its tile and polygon, the nearest of the 3 x 3 tiles round it) and the walk over that tile
  local function nearOf(W, spot, into)
    local tx, ty = W.TileOf(spot.x, spot.y)
    local tile = W.Tile(spot.c, tx, ty)
    local poly, extra
    if tile then poly, extra = W.StandOn(tile, spot.x, spot.y, nil, true) end
    if not poly then
      local x0, y0 = tx, ty
      for dx = -1, 1 do
        for dy = -1, 1 do
          local t = W.Tile(spot.c, x0 + dx, y0 + dy)
          if t then
            local p, e = W.StandOn(t, spot.x, spot.y, nil, true)
            if p and (not poly or e < extra) then poly, extra, tile, tx, ty = p, e, t, x0 + dx, y0 + dy end
          end
        end
      end
    end
    if not poly then return nil end
    local near, prev = W.Spread(tile, poly, extra or 0, into)
    return { map = spot.c, tx = tx, ty = ty, poly = poly, tile = tile, near = near, nearPrev = prev }
  end

  -- The walk from reach A (Walk.From) to B (nearOf), as world corners {x1, y1, x2, y2, ...} from A's spot to B's.
  local function walkPath(W, A, B, fromSpot, toSpot)
    local tileA, tileB = W.Tile(A.map, A.tx, A.ty), B.tile
    if not (tileA and tileB) then return nil end
    local best, via
    if A.tx == B.tx and A.ty == B.ty and A.near[B.poly] then best = A.near[B.poly] end
    for _, c in ipairs(tileB.cross or {}) do
      local far, back = A.far[c[1]], B.near[c[2]]
      if far and back and (not best or far + back < best) then best, via = far + back, c[1] end
    end
    if not best then return nil end
    local out = { fromSpot.x, fromSpot.y }
    local fx, fy = tonumber(A.x) or fromSpot.x, tonumber(A.y) or fromSpot.y
    if not via then
      local chain = chainTo(A.nearPrev, A.poly, B.poly)
      if not (chain and segment(tileA, chain, fx, fy, toSpot.x, toSpot.y, out)) then return nil end
      return out
    end
    local ids, c, guard = {}, via, 0
    while c do
      guard = guard + 1
      if guard > 100000 then return nil end
      table.insert(ids, 1, c)
      c = A.farPrev[c]
    end
    local tile, tx, ty, fromPoly = tileA, A.tx, A.ty, A.poly
    for k, id in ipairs(ids) do
      local toPoly = polyFor(tile, id)
      if not toPoly then return nil end
      local prev
      if k == 1 then prev = A.nearPrev else
        local _, p2 = W.Spread(tile, fromPoly, 0, setMid)
        prev = p2
      end
      local nextTile, npoly, ntx, nty
      for _, s in ipairs(SIDES) do
        local t = W.Tile(A.map, tx + s[1], ty + s[2])
        local p = t and polyFor(t, id)
        if p then nextTile, npoly, ntx, nty = t, p, tx + s[1], ty + s[2] break end
      end
      if not nextTile then return nil end
      -- the crossing: between the two polygons it joins
      local cx, cy = (tile.cx[toPoly] + nextTile.cx[npoly]) / 2, (tile.cy[toPoly] + nextTile.cy[npoly]) / 2
      local chain = chainTo(prev, fromPoly, toPoly)
      if not (chain and segment(tile, chain, fx, fy, cx, cy, out)) then return nil end
      tile, tx, ty, fromPoly, fx, fy = nextTile, ntx, nty, npoly, cx, cy
    end
    if tx ~= B.tx or ty ~= B.ty then return nil end
    local back = chainTo(B.nearPrev, B.poly, fromPoly) -- B.poly .. fromPoly: turned round
    if not back then return nil end
    local chain = {}
    for i = #back, 1, -1 do chain[#chain + 1] = back[i] end
    if not segment(tile, chain, fx, fy, toSpot.x, toSpot.y, out) then return nil end
    return out
  end

  -- a spot's reach (Walk.From), cached; false: no walk there
  local function reachOf(W, spot)
    local k = format("%d:%.0f:%.0f", spot.c, spot.x, spot.y)
    local r = NW.reaches[k]
    if r ~= nil then return r or nil end
    r = W.From({ c = spot.c, x = spot.x, y = spot.y })
    if type(r) ~= "table" or type(r.far) ~= "table" or type(r.near) ~= "table" or type(r.farPrev) ~= "table"
      or type(r.nearPrev) ~= "table" then r = false end
    local list = NW.reachList
    list[#list + 1] = k
    if #list > NC.REACHES then NW.reaches[table.remove(list, 1)] = nil end
    NW.reaches[k] = r
    return r or nil
  end

  local function legKey(a, b)
    if a.player then return format("@>%d:%.1f:%.1f", b.map, b.x, b.y) end
    return format("%d:%.1f:%.1f>%d:%.1f:%.1f", a.map, a.x, a.y, b.map, b.x, b.y)
  end

  -- corners (world, from b to a) as our points from a to b on a's map, thinned
  local function toPoints(corners, a, b)
    if type(corners) ~= "table" or #corners < 4 then return nil end
    local pts = { { map = a.map, x = a.x, y = a.y } }
    local lastX, lastY = corners[#corners - 1], corners[#corners]
    for i = #corners - 3, 3, -2 do
      local X, Y = corners[i], corners[i + 1]
      if (X - lastX) ^ 2 + (Y - lastY) ^ 2 >= NC.THIN * NC.THIN then
        local x, y = onMap(a.map, X, Y)
        if not x then return nil end
        pts[#pts + 1] = { map = a.map, x = x, y = y }
        lastX, lastY = X, Y
      end
    end
    pts[#pts + 1] = { map = b.map, x = b.x, y = b.y }
    return pts
  end

  local function finish(job, pts)
    local e = job.entry
    e.state, e.from = pts and "ready" or "none", job.from -- from: where the leg from you was worked out from
    if pts then e.pts = pts end
    -- the travel network's cached times may have walked this leg straight: priced again at the next query
    if pts and DR.TravelNet and DR.TravelNet.Forget then DR.TravelNet.Forget() end
    if DR.Map and DR.Map.Mark then DR.Map:Mark() end
    if DR.MiniRoute and DR.MiniRoute.Mark then DR.MiniRoute:Mark() end
  end

    -- one leg's work (coroutine): b's reach (cached per spot, C.REACHES), a's tile walk, the path between. A fixed end
    -- means a moving start (you) costs one tile's walk.
  local function work(job)
    local W = NW.W
    local A = reachOf(W, job.to)
    if not A then return finish(job, nil) end
    local B = nearOf(W, job.fromSpot, setB)
    if not B then return finish(job, nil) end
    pause()
    local corners = walkPath(W, A, B, job.to, job.fromSpot)
    finish(job, toPoints(corners, job.a, job.b))
  end

    -- One step of the queue (OnUpdate): resumes the current leg within C.BUDGET ms a frame, never in combat. An error
    -- (Journeys' tables not as expected) turns NW off for the session: the road graph, else straight, answers.
  function NW.Drive()
    if NW.broken or (not NW.co and not NW.queue[1]) then
      if NW.frame then NW.frame:SetScript("OnUpdate", nil) end
      NW.running = false
      return false
    end
    if combat() then return true end
    local W = NW.W
    if not W then
      NW.queue, NW.running = {}, false
      if NW.frame then NW.frame:SetScript("OnUpdate", nil) end
      return false
    end
    if not NW.co then
      NW.job = table.remove(NW.queue, 1)
      NW.co = coroutine.create(work)
    end
    W.StartBudget()
    NW.deadline = ms() + NC.BUDGET
    local ok, err = coroutine.resume(NW.co, NW.job)
    if not ok then
      NW.broken, NW.co = true, nil
      if NW.job then NW.job.entry.state = "none" end
      DR:Error("naowh walk", err)
      return false
    end
    if coroutine.status(NW.co) == "dead" then NW.co, NW.job = nil, nil end
    return true
  end

  local function kick()
    if NW.running then return end
    NW.running = true
    if not NW.frame and CreateFrame then NW.frame = CreateFrame("Frame") end
    if NW.frame then NW.frame:SetScript("OnUpdate", DR.Safe("naowh walk", function() NW.Drive() end)) end
  end

  -- Run the queue to its end at once (tests).
  function NW.RunAll(most)
    for _ = 1, most or 100000 do
      if not NW.Drive() then return end
      if not NW.co and not NW.queue[1] then return end
    end
  end

  -- The leg from you, from where you stand now: the way from the nearest of its first pieces on.
  local function fromHere(pts, a)
    local ax, ay = a.x, a.y
    local best, bestJ = nil, 1
    for j = 1, math.min(#pts - 1, 8) do
      local p, q = pts[j], pts[j + 1]
      if p.map == a.map and q.map == a.map then
        local dx, dy = q.x - p.x, q.y - p.y
        local l2 = dx * dx + dy * dy
        local t = l2 > 0 and max(0, min(1, ((ax - p.x) * dx + (ay - p.y) * dy) / l2)) or 0
        local d = (p.x + dx * t - ax) ^ 2 + (p.y + dy * t - ay) ^ 2
        if not best or d < best then best, bestJ = d, j end
      end
    end
    local out = { { map = a.map, x = a.x, y = a.y } }
    for j = bestJ + 1, #pts do out[#out + 1] = pts[j] end
    if #out < 2 then out[2] = pts[#pts] end
    return out
  end

    -- The way a -> b over Journeys' walking maps, or nil. A leg is queued once and cached (C.CACHE); the leg from you is
    -- worked out again after C.MOVED yd (old way meanwhile). A leg done marks the world map and the minimap route.
  function NW.Way(a, b)
    if not (a and b and tonumber(a.map) and tonumber(b.map) and a.x and a.y and b.x and b.y) then return nil end
    local W = NW.Usable()
    if not W then return nil end
    local k = legKey(a, b)
    local e = NW.cache[k]
    if e and not a.player then return e.state == "ready" and e.pts or nil end
    local here = a.player and { map = a.map, x = a.x, y = a.y } or nil
    if e then
      local moved = e.from and Roads.Dist(e.from, a)
      if e.state ~= "queued" and (not moved or moved >= NC.MOVED) then
        -- worked out from too far back: again from here (the old way meanwhile)
        e.state = "queued"
        local fs = spotOf(a)
        if fs then
          NW.queue[#NW.queue + 1] = { entry = e, a = here, b = { map = b.map, x = b.x, y = b.y }, to = spotOf(b), fromSpot = fs,
            from = here }
          kick()
        else
          e.state = "none"
        end
      end
      return e.pts and fromHere(e.pts, a) or nil
    end
    local d = Roads.Dist(a, b)
    if not d or d < NC.MIN_YD or d > NC.MAX_YD then return nil end
    local fs, ts = spotOf(a), spotOf(b)
    if not (fs and ts) or fs.c ~= ts.c then return nil end
    if NW.nCache >= NC.CACHE then NW.cache, NW.nCache = {}, 0 end
    e = { state = "queued" }
    NW.cache[k], NW.nCache = e, NW.nCache + 1
    local a2 = { map = a.map, x = a.x, y = a.y }
    NW.queue[#NW.queue + 1] = { entry = e, a = a2, b = { map = b.map, x = b.x, y = b.y }, to = ts, fromSpot = fs,
      from = a.player and a2 or nil }
    kick()
    return nil
  end

    -- the yards of the way a -> b when that leg is already worked out, else nil. Never queues work; the leg from you is
    -- measured from where you stand.
  local function ptsYards(pts)
    local yd = 0
    for i = 2, #pts do
      local d = Roads.Dist(pts[i - 1], pts[i])
      if not d then return nil end
      yd = yd + d
    end
    return yd
  end
  -- A leg from where you stand that is not marked as yours (the live plan's first leg) is the leg from you too.
  function NW.PeekYards(a, b)
    if NW.broken or not next(NW.cache) then return nil end
    local e = NW.cache[legKey(a, b)]
    local mine = a.player
    if not e and not mine then
      e = NW.cache[legKey({ player = true }, b)]
      if not (e and DR.Pos) then return nil end
      local m, x, y = DR.Pos()
      local d = (m and x and y) and Roads.Dist({ map = m, x = x, y = y }, a) or nil
      if not (d and d <= NC.MOVED) then return nil end
      mine = true
    end
    local pts = e and e.pts
    if type(pts) ~= "table" or not pts[2] then return nil end
    if mine then return ptsYards(fromHere(pts, a)) end
    if e.ydOf ~= pts then e.ydOf, e.yd = pts, ptsYards(pts) end
    return e.yd
  end

  -- Forget everything (tests; Journeys reloaded).
  function NW.Reset()
    NW.cache, NW.nCache, NW.reaches, NW.reachList, NW.queue = {}, 0, {}, {}, {}
    NW.co, NW.job, NW.ready, NW.W, NW.triedAt, NW.broken, NW.running = nil, nil, nil, nil, nil, nil, false
    if NW.frame then NW.frame:SetScript("OnUpdate", nil) end
  end
end

DR:On("PLAYER_LOGIN", function()
  if C_Timer and C_Timer.NewTicker and not Roads.ticker then
    Roads.ticker = C_Timer.NewTicker(C.LEARN_TICK, DR.Safe("roads learn", function() Roads:LearnTick() end))
  end
end)
