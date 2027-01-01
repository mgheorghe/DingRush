-- Travel network, part 4/4: TN.Path / Rides / Way, the Hearthstone, flights taken and the taxi map.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local TN = DR.TravelNet
local S = TN._
local pairs, ipairs, type, tonumber, format, tinsert = pairs, ipairs, type, tonumber, string.format, table.insert
local K, SAYS, now, PD, side, here = S.K, S.SAYS, S.now, S.PD, S.side, S.here
local known, flyDB, flyK, row, graph, cellKey = S.known, S.flyDB, S.flyK, S.row, S.graph, S.cellKey
local solve, hasPos, jobGen, keptOk = S.solve, S.hasPos, S.jobGen, S.keptOk

local function pt(n) return { map = n.map, x = n.x, y = n.y } end

-- The way from a to b: { sec, legs = { {mode, from, to, sec, name} }, direct, how, danger }, walks merged; nil when none.
-- danger (#1504): the seconds of sec that price the camps on the way, not walked; a walk leg's own in its danger.
-- mode: "walk", "boat", "zeppelin", "tram", "portal", "flight", "trick" (#486: with its words); TN.Way's also "hearth".
function TN.Path(a, b)
  if not (hasPos(a) and hasPos(b)) then return nil end
  local sec, bi, bj, direct, how, ydA, secA, ydB, secB, sg, xA, xB = solve(a, b)
  if not sec then return nil end
  local legs = {}
    -- yd: yards walked on the leg; a ride leg also has fromName and npc; a merged walk has via (border crossings, drawn by Roads.Net)
  local danger = 0
  local function add(mode, from, to, s, name, extra, yd, x)
    local last = legs[#legs]
    yd = mode == "walk" and (yd or 0) or 0
    if mode == "walk" and last and last.mode == "walk" then
      last.via = last.via or {}
      last.via[#last.via + 1] = from
      last.to, last.sec, last.yd = to, last.sec + s, (last.yd or 0) + yd
    else
      local l = { mode = mode, from = from, to = to, sec = s, name = name, yd = yd }
      if extra then for k, v in pairs(extra) do l[k] = v end end
      legs[#legs + 1] = l
    end
    if x and x > 0 then
      last = legs[#legs]
      last.danger, danger = (last.danger or 0) + x, danger + x
    end
  end
  if direct or not bi then
    add("walk", a, b, sec, nil, nil, ydA)
    return { sec = sec, legs = legs, direct = true, how = how or "straight" }
  end
  local g = sg or S.G -- (#114: the graph solve used)
  local r = row(g, bi)
  local chain, j = {}, bj
  while j and j ~= bi do
    tinsert(chain, 1, j)
    j = r.prev[j]
  end
  local first = g.nodes[bi]
  add("walk", a, pt(first), secA, nil, nil, ydA, xA)
  local at = first
  local i0 = bi
  for _, k in ipairs(chain) do
    local e, nd = r.via[k], g.nodes[k]
    local mode = e and e[3] or "walk"
    local x = g.danger and mode == "walk" and g.danger[i0][k] or nil
    i0 = k
    add(mode, pt(at), pt(nd), e and e[2] or 0, mode ~= "walk" and (nd.name or e[4]) or nil,
      mode ~= "walk" and { fromName = at.name, npc = at.npc, words = e and e[6] or nil } or nil, e and e[5] or nil, x)
    at = nd
  end
  add("walk", pt(at), b, secB, nil, nil, ydB, xB)
  return { sec = sec, legs = legs, danger = danger }
end

-- The rides of the way a -> b (not walking), as a line ("zeppelin to Dalaran, then portal to ..."), the path, and the
-- mode of the longest ride; nil when all on foot or unknown.
function TN.Rides(a, b)
  if not (hasPos(a) and hasPos(b) and graph()) then return nil end
  local key = cellKey(a, b)
  local hit = S.rcache[key]
  if hit and hit.gen and not keptOk(hit.gen, hit.genT) then hit = nil end
  if hit ~= nil then
    if hit and hit.gen then S.skipN = S.skipN + 1 end
    if not hit then return nil end
    return hit[1], hit[2], hit[3], hit[4]
  end
  if S.nR >= K.CACHE_MAX then S.rcache, S.nR = {}, 0 end
  S.nR = S.nR + 1
  S.rcache[key] = false
  -- (#114: priced in a frame with a walk not worked out yet: kept with the job's gen, nothing kept when there is none)
  local s0 = S.skipN
  local p = TN.Path(a, b)
  local jg = S.skipN ~= s0 and jobGen() or nil
  if jg then S.rcache[key] = nil end
  if not p then return nil end
  local modes, parts, main, mainSec = {}, {}, nil, -1
  for _, l in ipairs(p.legs) do
    if l.mode ~= "walk" then
      modes[#modes + 1] = l.mode
      parts[#parts + 1] = l.words or ((SAYS[l.mode] or l.mode) .. (l.name and (" to " .. l.name) or ""))
      if l.sec > mainSec then main, mainSec = l.mode, l.sec end
    end
  end
  if #modes == 0 then return nil end
  local says = table.concat(parts, ", then ")
  S.rcache[key] = { modes, says, p, main, gen = jg, genT = jg and now() or nil }
  return modes, says, p, main
end

-- #169: where the Hearthstone lands and when it is ready (DR.Nodes.HearthState: {map, x, y, name, cd}), or nil
local function hearthState()
  local Nd = DR.Nodes
  if not (Nd and Nd.HearthState) then return nil end
  local ok, h = pcall(Nd.HearthState)
  if ok and type(h) == "table" and hasPos(h) and tonumber(h.cd) then return h end
  return nil
end
TN.HearthState = hearthState

-- the way p summed up for the step window (TN.Way), in the time it takes: a leg's danger is a price, not time (#1504);
-- red: its first walk is among mobs far above you (TN.RedWalk)
local function summed(p)
  local w = { sec = p.sec, legs = p.legs, yd = 0, direct = p.direct and true or false, how = p.how, walkTo = 0 }
  local parts = {}
  w.red = TN.RedWalk and TN.RedWalk(p.legs) or nil
  for _, l in ipairs(p.legs) do
    if l.danger then w.sec, l.sec, l.danger = w.sec - l.danger, l.sec - l.danger, nil end
    w.yd = w.yd + (l.yd or 0)
    if l.mode ~= "walk" then
      if not w.ride then w.ride = l end
      parts[#parts + 1] = l.words or ((SAYS[l.mode] or l.mode) .. (l.name and (" to " .. l.name) or ""))
    elseif not w.ride then
      w.walkTo = w.walkTo + (l.sec or 0)
    end
  end
  if #parts > 0 then w.says = table.concat(parts, ", then ") end
  return w
end

-- #750: the way a -> b on foot: path p when it takes no ride, else the walk in one go; nil when none
local function onFoot(a, b, p)
  if p then
    local ride = false
    for _, l in ipairs(p.legs) do if l.mode ~= "walk" then ride = true break end end
    if not ride then return p end
  end
  local d = PD(a, b)
  if not d then return nil end
  local yd, sec, how
  if a.player then yd, sec, how = S.terrainOf(a, b, d) end
  if not yd then yd, sec, how = S.walkOf(a, b, d, S.ramp(d)) end
  return { sec = sec, legs = { { mode = "walk", from = a, to = b, sec = sec, yd = yd } }, direct = true, how = how }
end

-- #165: the way a -> b as the step window says it, cached by cell: { sec, yd, direct, ride, walkTo, says }; nil when none.
-- #169: the Hearthstone off cooldown (mode "hearth") is taken when it beats the way without it by K.HEARTH_GAIN; on
-- cooldown a way it would have beaten has hearthAt. off: true no Hearthstone, "all" no ride at all (#750: an escort).
local wcache, nW, wsig = {}, 0, nil
-- (#114: a way priced in a frame with a walk not worked out yet is kept until the roads job lands something: w.gen)
local function keepW(w, s0)
  if S.skipN == s0 then return w end
  local jg = jobGen()
  if not jg then return w end
  w.gen, w.genT = jg, now()
  return w
end
local wayOf
function TN.Way(a, b, off)
  if not (hasPos(a) and hasPos(b)) then return nil end
  local c, ws, wyd, ps, pyd = S.viaWay(a, b, S.footRun(S.cost()))
  if not c then return wayOf(a, b, off) end
  -- #1220: the chain out of a, the way between, the chain in to b
  if not c.from then return { sec = ws, yd = wyd, how = "way", direct = false, walkTo = ws } end
  local m = wayOf(c.from, c.to, off)
  local h = ps > 0 and not off and not (m and m.hearth) and hearthState() or nil
  if h and h.cd <= 0 then -- (cast on the spot the Hearthstone also saves the way out)
    local inn = { map = h.map, x = h.x, y = h.y }
    local on = TN.Path(inn, c.to)
    if on and (not m or K.HEARTH_CAST + on.sec + K.HEARTH_GAIN < ps + m.sec) then
      local legs = { { mode = "hearth", from = { map = a.map, x = a.x, y = a.y }, to = inn, sec = K.HEARTH_CAST, name = h.name,
        fromName = "Hearthstone", yd = 0 } }
      for _, l in ipairs(on.legs) do legs[#legs + 1] = l end
      m = summed({ sec = K.HEARTH_CAST + on.sec, legs = legs })
      m.hearth = true
    end
  end
  if not m then return nil end
  local w = {}
  for k, v in pairs(m) do w[k] = v end
  if m.hearth then ws, wyd, ps = ws - ps, wyd - pyd, 0 end
  w.sec, w.yd, w.walkTo, w.direct, w.how = m.sec + ws, (m.yd or 0) + wyd, (m.walkTo or 0) + ps, false, "way"
  return w
end
function wayOf(a, b, off)
  local g = graph()
  if not g then return nil end
  local h = (not off) and hearthState() or nil
  local hsig = h and (tostring(h.name) .. (h.cd <= 0 and ":ready" or ":cd") .. format(":%.0f:%.0f", h.x * 10, h.y * 10))
    or (off == "all" and "all") or (off and "off" or "-")
  local sig = g.sig .. "|" .. hsig
  if wsig ~= sig then wcache, nW, wsig = {}, 0, sig end
  local key = cellKey(a, b)
  local hit = wcache[key]
  if hit ~= nil and not (hit and hit.gen and not keptOk(hit.gen, hit.genT)) then
    if hit and hit.gen then S.skipN = S.skipN + 1 end
    return hit or nil
  end
  if nW >= K.CACHE_MAX then wcache, nW = {}, 0 end
  nW = nW + 1
  wcache[key] = false
  local s0 = S.skipN
  local p = TN.Path(a, b)
  if off == "all" then p = onFoot(a, b, p) end
  if h then
    local inn = { map = h.map, x = h.x, y = h.y }
    local on = TN.Path(inn, b)
    local hsec = on and (K.HEARTH_CAST + on.sec) or nil
    if hsec and (not p or hsec + K.HEARTH_GAIN < p.sec) then
      if h.cd <= 0 then
        local legs = { { mode = "hearth", from = { map = a.map, x = a.x, y = a.y }, to = inn, sec = K.HEARTH_CAST,
          name = h.name, fromName = "Hearthstone", yd = 0 } }
        for _, l in ipairs(on.legs) do legs[#legs + 1] = l end
        local w = summed({ sec = hsec, legs = legs })
        w.hearth = true
        wcache[key] = keepW(w, s0)
        return w
      elseif p then
        local w = summed(p)
        w.hearthAt = now() + h.cd
        wcache[key] = keepW(w, s0)
        return w
      end
    end
  end
  if not p then
    if S.skipN ~= s0 and jobGen() then wcache[key] = nil end -- (asked again once the walk is in)
    return nil
  end
  local w = summed(p)
  wcache[key] = keepW(w, s0)
  return w
end

-- Forget the cached answers (not the graph): a walk worked out since (Journeys' walking map) prices them again.
function TN.Forget()
  S.cache, S.nCache, S.rcache, S.nR, wcache, nW = {}, 0, {}, 0, {}, 0
  S.pcache, S.nP = {}, 0
end

-- The flight master of a taxi node name, your faction's: {map, x, y, npc, name}; nil when the data has none.
function TN.NodeNamed(name)
  local D = DR.TRAVEL_DATA
  if not (type(D) == "table" and type(name) == "string") then return nil end
  local mySide = side()
  for _, f in ipairs(D.fms or NO_LIST) do
    if f[6] == name and type(f[5]) == "string" and f[5]:find(mySide, 1, true) then
      return { map = f[2], x = f[3], y = f[4], npc = f[1], name = f[6] }
    end
  end
  return nil
end

-- #169: your faction's flight master nearest point p, within yd (default K.LAND_YD): {map, x, y, npc, name} or nil
function TN.NearestNode(p, yd)
  local D = DR.TRAVEL_DATA
  if not (type(D) == "table" and hasPos(p)) then return nil end
  local mySide = side()
  local best, bd = nil, nil
  for _, f in ipairs(D.fms or NO_LIST) do
    if type(f[5]) == "string" and f[5]:find(mySide, 1, true) then
      local d = PD(p, { map = f[2], x = f[3], y = f[4] })
      if d and (not bd or d < bd) then best, bd = f, d end
    end
  end
  if best and bd <= (yd or K.LAND_YD) then
    return { map = best[2], x = best[3], y = best[4], npc = best[1], name = best[6] }
  end
  return nil
end

-- #165: the flight you took (hooksecurefunc on TakeTaxiNode, no taint): TN.taxi = {name, t, eta, to, from, src}.
-- TN.Landing() -> that while you are on the taxi (UnitOnTaxi), else nil.
function TN.TookTaxi(name, from, t)
  if type(name) ~= "string" or name == "" then return nil end
  t = t or now()
  local to = TN.NodeNamed(name)
  local at = TN.atNode
  local fromNode = (type(at) == "table" and now() - (at.t or -1e9) <= K.AT_NODE_SEC) and TN.NodeNamed(at.name) or nil
  if fromNode and from and (PD(from, fromNode) or 1e9) > K.LAND_YD * 2 then fromNode = nil end -- not there any more
  fromNode = fromNode or (from and TN.NearestNode(from)) or nil
  local sec, src
  if to and fromNode then sec, src = TN.FlightSec(fromNode, to) end
  if not sec and to and from then
    local d = PD(from, to)
    if d then sec, src = flyK("over") + d * flyK("curve") / flyK("speed"), "prior" end
  end
  TN.taxi = { name = name, t = t, eta = sec and (t + sec) or nil, to = to, from = fromNode, src = src }
  -- #170: a flight the route did not ask for is labelled as yours (Nav:FlightAsked false; nil: unknown)
  local N = DR.Nav
  if N and N.FlightAsked then
    local ok, asked = pcall(N.FlightAsked, N, TN.taxi, from)
    TN.taxi.mine = (ok and asked == false) or nil
  end
  return TN.taxi
end
function TN.Landing()
  local x = TN.taxi
  if type(x) ~= "table" then return nil end
  local N = DR.Nav
  if not (N and N.Flag and N.Flag(UnitOnTaxi)) then return nil end
  if now() - (x.t or 0) > 3600 then return nil end
  return x
end
-- #169: control back after a flight (PLAYER_CONTROL_GAINED; here = where you are): landed at its destination, the
-- route's time is learned (TN.LearnFlight) and the flight forgotten. -> the learned record, or nil (cut short, not a
-- flight, still in the air).
function TN.Landed(here, t)
  local x = TN.taxi
  if type(x) ~= "table" or type(x.to) ~= "table" then return nil end
  t = t or now()
  local sec = t - (x.t or t)
  if sec > K.FLY_MAX then TN.taxi = nil return nil end
  if sec < 10 or not hasPos(here) then return nil end
  local d = PD(here, x.to)
  if not (d and d <= K.LAND_YD) then return nil end -- not there: cut short, or not landed yet
  TN.taxi = nil
  if not (type(x.from) == "table" and x.from.name) then return nil end
  return TN.LearnFlight(x.from.name, x.to.name, sec)
end
if type(TakeTaxiNode) == "function" and type(hooksecurefunc) == "function" then
  hooksecurefunc("TakeTaxiNode", function(i)
    local ok, name = pcall(function() return TaxiNodeName and TaxiNodeName(i) end)
    name = ok and DR.Plain(name) or nil
    local m, x, y = DR.Pos()
    TN.TookTaxi(type(name) == "string" and name or nil, (m and x and y) and { map = m, x = x, y = y } or nil)
  end)
end

-- #169: what a taxi map shows (nodes = {{name, state, slot}}; hops(slot) -> slots): the node you stand at (TN.atNode)
-- and the hop chain to each node you can fly to (DingRushDB.flights.r["Here>There"]). -> how many chains changed.
function TN.SawTaxiMap(nodes, hops)
  if type(nodes) ~= "table" then return 0 end
  local cur, bySlot = nil, {}
  for _, n in ipairs(nodes) do
    if type(n.name) == "string" then
      if n.slot then bySlot[n.slot] = n.name end
      if n.state == 0 then cur = n.name end
    end
  end
  TN.atNode = cur and { name = cur, t = now() } or nil
  if not (cur and type(hops) == "function") then return 0 end
  local f = flyDB(true)
  if not f then return 0 end
  local changed = 0
  for _, n in ipairs(nodes) do
    if n.state == 1 and n.slot and type(n.name) == "string" then
      local ok, slots = pcall(hops, n.slot)
      if ok and type(slots) == "table" and #slots >= 1 and #slots <= 12 then
        local chain = { cur }
        for _, sl in ipairs(slots) do
          local nm = bySlot[sl]
          if not nm then chain = nil break end
          chain[#chain + 1] = nm
        end
        if chain and chain[#chain] == n.name then
          local s, key = table.concat(chain, ";"), cur .. ">" .. n.name
          if f.r[key] ~= s then f.r[key], changed = s, changed + 1 end
        end
      end
    end
  end
  if changed > 0 then TN.flyVer = TN.flyVer + 1 end
  return changed
end

-- the open taxi map, read through the client (C_TaxiMap.GetAllTaxiNodes; GetNumRoutes / TaxiGetNodeSlot): read only
local function readTaxiMap()
  if not (C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and GetTaxiMapID) then return end
  local ok, raw = pcall(function() return C_TaxiMap.GetAllTaxiNodes(GetTaxiMapID()) end)
  if not ok or type(raw) ~= "table" then return end
  local nodes = {}
  for _, n in ipairs(raw) do
    if type(n) == "table" then
      nodes[#nodes + 1] = { name = DR.Plain(n.name), state = DR.Plain(n.state), slot = DR.Plain(n.slotIndex) }
    end
  end
  local hops
  if type(GetNumRoutes) == "function" and type(TaxiGetNodeSlot) == "function" then
    hops = function(slot)
      local k = tonumber(DR.Plain(GetNumRoutes(slot)))
      if not k then return nil end
      local out = {}
      for h = 1, k do out[#out + 1] = DR.Plain(TaxiGetNodeSlot(slot, h, false)) end
      return out
    end
  end
  TN.SawTaxiMap(nodes, hops)
end

-- How many nodes and edges, and how many flight points you know (/dr router, tests).
function TN.Info()
  local g = graph()
  if not g then return nil end
  local ne, nk = 0, 0
  for _, list in pairs(g.adj) do ne = ne + #list end
  for _, nd in ipairs(g.nodes) do if nd.known then nk = nk + 1 end end
  return { nodes = #g.nodes, edges = ne, known = nk, side = g.side }
end

-- new #102: the links the tables know (linkRows' rows, with the other side's and those missing a dock spot: no edge),
-- as the graph was built from them; nil without data
function TN.Links()
  local g = graph()
  return g and g.links or nil
end

-- a taxi map you opened may know a new node: read them again at the next query, with the node you stand at and the
-- hop chains; control back after a flight: its time
if DR.On then
  DR:On("TAXIMAP_OPENED", function()
    S.sigNow = nil
    local ok, err = pcall(readTaxiMap)
    if not ok and DR.Error then DR:Error("travelnet taxi map", err) end
  end)
  DR:On("PLAYER_CONTROL_GAINED", function()
    if type(TN.taxi) ~= "table" then return end
    local ok, err = pcall(function()
      local m, x, y = DR.Pos()
      TN.Landed((m and x and y) and { map = m, x = x, y = y } or nil)
    end)
    if not ok and DR.Error then DR:Error("travelnet landed", err) end
  end)
end
