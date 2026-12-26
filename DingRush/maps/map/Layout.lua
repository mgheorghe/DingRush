-- DingRush on the world map (#121): the next legs of the route as dotted lines along known ways, a pin per stop,
-- the alternative (Replan:Alt) fainter; the minimap gets the same legs (#162). Own pooled frame: the map's pools taint.
local _, DR = ...

local Map = {}
DR.Map = Map

local floor, min, max, sqrt, cos, sin = math.floor, math.min, math.max, math.sqrt, math.cos, math.sin
local atan2 = math.atan2 or math.atan -- 5.1: atan2; 5.4+: atan(y, x)
local format, type, ipairs, tostring, tonumber = string.format, type, ipairs, tostring, tonumber

local C = { MAIN = 8, ALT = 5, FAR_YD = 2500, TICK = 1, MOVED = 0.4, PIN = 0.02, PIN_NEXT = 0.028, PIN_ALT = 0.016,
  W = 1002, H = 668,
    -- #137, #155 (fractions of the canvas width): the arrow (about 1.7 dots wide; ARROW_R of it is art), the number's
    -- spot (BADGE_R) and font; a leg shorter than SHORT gets no arrow; TRY: where to try one
  ARROW = 0.021, ARROW_ALT = 0.016, ARROW_R = 0.33, BADGE = 0.014, BADGE_R = 0.5, FONT = 0.011, GAP = 0.001,
  SHORT = 0.035, ALT_ALPHA = 0.45, TRY = { 0.5, 0.42, 0.58, 0.34, 0.66, 0.26, 0.74 },
  -- #145, in fractions of the canvas width: a dot, the alternative's, the space between two; dots per draw at most
  DOT = 0.0075, DOT_ALT = 0.0055, DOT_STEP = 0.0135, MAX_DOTS = 1500 }
Map.C = C
Map._ = {} -- locals shared with the later parts
-- #145: the legs' colours in order (1 green, 2 blue, 3 yellow, 4 orange, then red)
local LEG_RGB = { { 0.2, 0.9, 0.3 }, { 0.25, 0.62, 1 }, { 1, 0.86, 0.15 }, { 1, 0.55, 0.1 }, { 1, 0.22, 0.2 } }
Map.LEG_RGB = LEG_RGB
Map.LEG_COLORS = LEG_RGB -- #155: the one shared table (#150's NEXT card uses it too)
DR.LegColors = LEG_RGB
function Map.LegColor(n)
  n = floor(tonumber(n) or 1)
  return LEG_RGB[min(#LEG_RGB, max(1, n))]
end
local ART = { arrow = "Interface\\AddOns\\DingRush\\media\\MapArrow", badge = "Interface\\AddOns\\DingRush\\media\\MapBadge",
  dot = "Interface\\AddOns\\DingRush\\media\\MapDot" }
Map.ART = ART
local ICON = {
  giver = "Interface\\GossipFrame\\AvailableQuestIcon",
  turnin = "Interface\\GossipFrame\\ActiveQuestIcon",
  objective = "Interface\\GossipFrame\\BattleMasterGossipIcon",
  trainer = "Interface\\GossipFrame\\TrainerGossipIcon",
  vendor = "Interface\\GossipFrame\\VendorGossipIcon",
  flight = "Interface\\GossipFrame\\TaxiGossipIcon",
  inn = "Interface\\GossipFrame\\BinderGossipIcon",
  stop = "Interface\\GossipFrame\\GossipGossipIcon",
  explore = "Interface\\Icons\\INV_Misc_Spyglass_02", -- #115: an explore objective (walk there)
  cave = "Interface\\Icons\\INV_Pick_02", -- #134: a cave's entrance on the way in or out
}
Map.ICON = ICON
local KIND = { ACCEPT = "giver", COMPLETE = "objective", GRIND = "objective", DUNGEON = "objective", TURNIN = "turnin",
  TRAIN = "trainer", BUY = "vendor", FLY = "flight", GETFP = "flight", BIND = "inn", HEARTH = "inn", LOGOFF = "inn",
  MAIL = "inn", -- #172: the mailbox by the inn
  AH = "vendor" } -- new #115: the auctioneer
local VERB = { ACCEPT = "Accept", COMPLETE = "Do", GRIND = "Grind", DUNGEON = "Dungeon", TURNIN = "Turn in",
  TRAIN = "Trainer", BUY = "Buy", FLY = "Fly", GETFP = "Get the flight path", BIND = "Set your Hearthstone",
  HEARTH = "Hearthstone", LOGOFF = "Log off here", MAIL = "Mail", AH = "Auction house" }

local settings = DR.U.settings
function Map.On() return settings().mapRoute ~= false end
-- #155: the direction arrows and number badges (settings.mapArrows: "small" (default) or "off"; the dots stay)
function Map.ArrowsOn() return settings().mapArrows ~= "off" end

local function zoneName(map)
  local ok, info = pcall(function() return C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map) end)
  return ok and type(info) == "table" and info.name or nil
end

---------------------------------------------------------------------------
-- The stops of a route (no game frames: tested headless)
---------------------------------------------------------------------------
local function label(N, s)
  local t = tostring(s.type or "")
  local name = s.name or (s.q and N.QuestName and N.QuestName(s.q)) or nil
  if t == "COMPLETE" and s.explore then
    return "Explore " .. tostring(s.explore) .. (name and (" (" .. tostring(name) .. ")") or "")
  end
  if s.q and name and N.ChatName then name = N.ChatName(s.q, name) end -- #143: "[26] Name", as everywhere
  local verb = VERB[t] or (t:sub(1, 1) .. t:sub(2):lower())
  return name and (verb .. ": " .. tostring(name)) or verb
end

-- The next stops of `steps` from `from` (at most `most`): {map, x, y, kind, labels, leg}; one pin per place. Left out:
-- steps without a place, turned-in quests, accepts in the log, objectives done (the current step always counts). leg:
-- why no line leads there. #134: Caves:MapStops adds a cave's entrance or way out. numOf: numOf[step] = its stop.
function Map.Points(steps, from, most, numOf)
  local N = DR.Nav
  local out = {}
  if not (N and type(steps) == "table") then return out end
  from = max(1, tonumber(from) or 1)
  local Cv = DR.Caves
  local inCave
  if Cv and Cv.PlayerCave then
    local okP, k = pcall(Cv.PlayerCave, Cv)
    inCave = okP and k or nil
  end
  local Wy, prevStep = DR.Ways, nil -- #1220: the links of a way before a stop
  local pending -- the leg of the stop that comes after a flight, a boat or the Hearthstone
  for j = from, #steps do
    if #out >= (most or C.MAIN) then break end
    local s = steps[j]
    local q, t = s.q, s.type
    local gone = false
    if j > from and q then
      if N.TurnedIn(q) then gone = true
      elseif t == "ACCEPT" then gone = N.InLog(q) and true or false
      elseif t == "COMPLETE" and s.explore and N.ExploreDone then gone = N.ExploreDone(q) and true or false -- #115
      elseif t == "COMPLETE" then gone = N.ObjectivesDone(q) and true or false end
    end
    if not gone and N.HasPos(s) then
      local last = out[#out]
      local text = label(N, s)
      if last and last.map == s.map and last.x == s.x and last.y == s.y and not pending then
        last.labels[#last.labels + 1] = text
        if numOf then numOf[s] = #out end
      else
        local kind = (t == "COMPLETE" and s.explore) and "explore" or KIND[t] or "stop" -- #115: its own pin
        local okW, wy = false, nil
        if Wy then okW, wy = pcall(Wy.MapStops, prevStep, s) end
        if okW and wy then
          inCave = wy.cave
          for _, e in ipairs(wy.stops) do
            e.leg, pending = pending or e.leg, nil
            out[#out + 1] = e
          end
          pending = pending or wy.leg
        elseif Cv and Cv.MapStops then
          local okM, add, now = pcall(Cv.MapStops, Cv, last, inCave, s)
          if okM then
            inCave = now
            for _, e in ipairs(type(add) == "table" and add or {}) do
              e.leg, pending = pending, nil
              out[#out + 1] = e
            end
          end
        end
        local p = { map = s.map, x = s.x, y = s.y, kind = kind, labels = { text }, leg = pending }
        pending = nil
        if t == "HEARTH" then p.leg = "hearth" end
        out[#out + 1] = p
        if numOf then numOf[s] = #out end
        if t == "FLY" and type(s.dest) == "table" and N.HasPos(s.dest) then
          local boat = s.mode == "boat"
          local zn = zoneName(s.dest.map)
          p.labels[1] = (boat and "Boat" or "Fly") .. (zn and (" to " .. zn) or "")
          out[#out + 1] = { map = s.dest.map, x = s.dest.x, y = s.dest.y, kind = boat and "stop" or "flight",
            labels = { (boat and "The boat lands here" or "The flight lands here") }, leg = boat and "boat" or "flight" }
        end
      end
      prevStep = s
    end
  end
  return out
end

-- map, x, y (percent) on the shown map as fractions 0..1 (may be outside); nil on another continent or unknown.
function Map.Project(map, x, y, shown)
  if not (map and x and y and shown) then return nil end
  if map == shown then return x / 100, y / 100 end
    -- #181: DR.Geo's cached map transforms; C_Map only where Geo can't say (the world map)
  local gx, gy, ask = DR.Geo.Project(map, x, y, shown)
  if not ask then return gx, gy end
  if not (C_Map and C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos and CreateVector2D) then return nil end
  local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x / 100, y / 100))
  if not (ok and cont and world) then return nil end
  local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, world, shown)
  if not (ok2 and pos) then return nil end
  local fx, fy = pos.x, pos.y
  if fx == nil and pos.GetXY then fx, fy = pos:GetXY() end
  if type(fx) ~= "number" or type(fy) ~= "number" then return nil end
  return fx, fy
end

local LEG_SAYS = {
  continent = "On another continent: by boat, zeppelin or portal (no line: the way isn't known)",
  boat = "By boat",
  flight = "By flight",
  zeppelin = "By zeppelin", -- #129: the travel network's rides (DR.TravelNet.Rides)
  tram = "By the Deeprun Tram",
  portal = "Through a portal",
  hearth = "With the Hearthstone",
  rune = "By the rune: step on it", -- #1220: a way's rune (DR.Ways)
  far = "Far off, in another zone: the line would not be the way there",
}
Map.LEG_SAYS = LEG_SAYS

local function inside(fx, fy) return fx and fx >= 0 and fx <= 1 and fy >= 0 and fy <= 1 end

-- A way that is worth its dots: along roads (ours or Naowh's walking maps) or the travel network's.
local function knownWay(how) return how == "road" or how == "net" or how == "naowh" end

-- The way from a to b: points {map, x, y[, gap]} and how ("naowh", "road", "net", "straight"); nil, nil without Roads.
-- #162: Naowh's walking maps first (Roads.NW, cached per leg; a.player marks the leg from you), else Roads' graph, else straight.
function Map.Way(a, b)
  local R = DR.Roads
  if type(R) ~= "table" then return nil, nil end
  local NW = R.NW
  if type(NW) == "table" and type(NW.Way) == "function" then
    local okN, npts = pcall(NW.Way, a, b)
    if okN and type(npts) == "table" and npts[2] then return npts, "naowh" end
  end
  if type(R.Path) ~= "function" then return nil, nil end
  local ok, pts, how = pcall(R.Path, R, a, b)
  if ok and type(pts) == "table" and pts[2] then return pts, how end
  return nil, nil
end

-- The way's points on map `shown`, as fractions {x, y[, gap]}; a point that can't be placed leaves a gap.
local projected = setmetatable({}, { __mode = "k" })
function Map.ProjectPath(pts, shown)
  if type(pts) ~= "table" then return nil end
  local hit = projected[pts]
  if hit and hit.shown == shown then return hit.out end
  local out, gap = {}, false
  for _, p in ipairs(pts) do
    local fx, fy = Map.Project(p.map, p.x, p.y, shown)
    if fx then
      out[#out + 1] = { x = fx, y = fy, gap = ((gap or p.gap) and #out > 0) or nil }
      gap = false
    else
      gap = true
    end
  end
  if #out < 2 then out = nil end
  projected[pts] = { shown = shown, out = out }
  return out
end

-- Why the leg prev -> p gets no line, and how it is travelled; nil: it can be walked. p.leg (flight, boat, hearth), a
-- ride of the travel network (DR.TravelNet.Rides), "continent" or "far" (FAR_YD or more into another zone). Shared with the minimap route.
function Map.LegOf(prev, p)
  local N = DR.Nav
  local leg, how = p.leg, nil
  if not leg and prev and N then
    local T = DR.TravelNet
    local modes, says, way, ride
    if T and T.Rides then modes, says, way, ride = T.Rides(prev, p) end
    local d = N.PointDistance(prev, p)
    if modes then leg, how = ride or modes[1], says
    elseif d == nil then leg = "continent"
    elseif d >= C.FAR_YD and prev.map ~= p.map then leg = "far" end
  end
  return leg, how
end

-- What to draw on map `shown`: {pins = {{x, y, kind, alt, next, labels, leg, how, note}}, segs = {{x1, y1, x2, y2,
-- alt, n, pts, how}}} in fractions of the map; n: the leg's place (1: from you). A walkable leg gets a line when an
-- end or its way is on the map; a pin shows when it is on the map.
function Map.Layout(shown, here, main, alt)
  local N = DR.Nav
  local out = { pins = {}, segs = {} }
  if not (shown and N) then return out end
  local function walk(pts, isAlt)
    local prev = here
    for k, p in ipairs(pts or {}) do
      local leg, how = Map.LegOf(prev, p)
      local way, wayHow -- a far leg gets its line when a way is known
      if prev and (not leg or leg == "far") then
        way, wayHow = Map.Way(prev, p)
        if leg == "far" and knownWay(wayHow) then leg = nil end
      end
      local fx, fy = Map.Project(p.map, p.x, p.y, shown)
      if fx and not leg and prev then
        local ax, ay = Map.Project(prev.map, prev.x, prev.y, shown)
        local pts = knownWay(wayHow) and Map.ProjectPath(way, shown) or nil
        local seen = ax and (inside(fx, fy) or inside(ax, ay))
        if ax and pts and not seen then
          for _, q in ipairs(pts) do if inside(q.x, q.y) then seen = true; break end end
        end
        if seen then
          out.segs[#out.segs + 1] = { x1 = ax, y1 = ay, x2 = fx, y2 = fy, alt = isAlt or nil, n = k, pts = pts, how = wayHow }
        end
      end
      if inside(fx, fy) then
        out.pins[#out.pins + 1] = { x = fx, y = fy, kind = p.kind, alt = isAlt or nil, next = (k == 1 and not isAlt) or nil,
          labels = p.labels, leg = leg, how = how, note = p.note }
      end
      prev = p
    end
  end
  walk(alt, true) -- first: the main route is drawn over it
  walk(main, false)
  return out
end

-- A pin's size on a canvas w wide.
function Map.PinSize(p, w)
  return w * (p.alt and C.PIN_ALT or (p.next and C.PIN_NEXT or C.PIN))
end

-- The part of the leg a..b (canvas pixels) inside the box [m, w - m] x [m, h - m], as t0, t1 (Liang-Barsky), or nil.
local function clip(x1, y1, x2, y2, w, h, m)
  local t0, t1 = 0, 1
  local dx, dy = x2 - x1, y2 - y1
  local function edge(p, q)
    if p == 0 then return q >= 0 end
    local r = q / p
    if p < 0 then
      if r > t1 then return false end
      if r > t0 then t0 = r end
    else
      if r < t0 then return false end
      if r < t1 then t1 = r end
    end
    return true
  end
  if edge(-dx, x1 - m) and edge(dx, (w - m) - x1) and edge(-dy, y1 - m) and edge(dy, (h - m) - y1) and t1 > t0 then
    return t0, t1
  end
  return nil
end

-- Where the arrows go (#137, #155) for layout `lay` on a canvas w x h: {{x, y, angle, size, alt, n, r, text, bx, by,
-- bsize, rb}}, main route first. Each sits mid-leg on the part on the map (else a C.TRY spot), clear of the pins, you
-- and the others; from leg 2 its number beside it. A leg too short (SHORT) or crowded gets neither. No alt numbers.
function Map.Arrows(lay, w, h)
  local out = {}
  if type(lay) ~= "table" or type(lay.segs) ~= "table" or not (w and h and w > 0 and h > 0) then return out end
  local taken = {} -- circles {x, y, r}
  for _, p in ipairs(lay.pins or {}) do
    taken[#taken + 1] = { x = p.x * w, y = p.y * h, r = Map.PinSize(p, w) / 2 }
  end
  local function clear(x, y, r)
    for _, c in ipairs(taken) do
      local dx, dy = x - c.x, y - c.y
      if dx * dx + dy * dy < (r + c.r) * (r + c.r) then return false end
    end
    return true
  end
    -- #145: the pieces of leg s (its way, else straight) on the map, inside margin m: {{x, y, ux, uy, len}} and their
    -- total length; a gap (a tram, a boat) is no piece
  local function pieces(s, m)
    local pts = s.pts
    if type(pts) ~= "table" or not pts[2] then pts = { { x = s.x1, y = s.y1 }, { x = s.x2, y = s.y2 } } end
    local out, total = {}, 0
    for i = 2, #pts do
      local p, q = pts[i - 1], pts[i]
      if not q.gap then
        local x1, y1, x2, y2 = p.x * w, p.y * h, q.x * w, q.y * h
        local dx, dy = x2 - x1, y2 - y1
        local len = sqrt(dx * dx + dy * dy)
        local t0, t1
        if len > 0 then t0, t1 = clip(x1, y1, x2, y2, w, h, m) end
        if t0 then
          out[#out + 1] = { x1 + dx * t0, y1 + dy * t0, dx / len, dy / len, (t1 - t0) * len }
          total = total + (t1 - t0) * len
        end
      end
    end
    return out, total
  end
  local function place(s)
    local alt = s.alt and true or false
    s.num = not alt and (tonumber(s.n) or 1) > 1 -- #155: leg 1 (now) has no number
    local size = w * (alt and C.ARROW_ALT or C.ARROW)
    local ra = size * C.ARROW_R
    local ps, total = pieces(s, ra)
    if not ps[1] or total < w * C.SHORT then return nil end
    local bsize = w * C.BADGE
    local rb = bsize * C.BADGE_R
    local off = ra + rb + w * C.GAP
    for _, f in ipairs(C.TRY) do
      -- the spot f of the way along the part on the map, and the way's direction there
      local want, x, y, ux, uy = total * f, nil, nil, nil, nil
      for k, pc in ipairs(ps) do
        if want <= pc[5] or k == #ps then
          local d = min(want, pc[5])
          x, y, ux, uy = pc[1] + pc[3] * d, pc[2] + pc[4] * d, pc[3], pc[4]
          break
        end
        want = want - pc[5]
      end
      -- the badge's side: up on the screen (y down), or right for a leg straight up or down
      local nx, ny = uy, -ux
      if ny > 0 or (ny == 0 and nx < 0) then nx, ny = -nx, -ny end
      if clear(x, y, ra) then
        local a = { x = x, y = y, angle = atan2(-uy, ux), size = size, alt = alt or nil, n = s.n, r = ra }
        if alt or not s.num then return a end
        for _, side in ipairs({ 1, -1 }) do
          local bx, by = x + nx * off * side, y + ny * off * side
          if bx - rb >= 0 and bx + rb <= w and by - rb >= 0 and by + rb <= h and clear(bx, by, rb) then
            a.bx, a.by, a.bsize, a.rb = bx, by, bsize, rb
            return a
          end
        end
      end
    end
    return nil
  end
  local function take(a)
    out[#out + 1] = a
    taken[#taken + 1] = { x = a.x, y = a.y, r = a.r }
    if a.bx then taken[#taken + 1] = { x = a.bx, y = a.by, r = a.rb } end
  end
  -- where you stand: the start of the main route's first leg
  for _, s in ipairs(lay.segs) do
    if not s.alt and s.n == 1 then taken[#taken + 1] = { x = s.x1 * w, y = s.y1 * h, r = w * C.PIN / 2 } end
  end
  for _, s in ipairs(lay.segs) do
    if not s.alt then
      local n = tonumber(s.n)
      local a = place(s) -- a leg with no room (too short, or crowded) gets nothing: the nearer leg's number stays
      if a then
        a.text = s.num and tostring(n) or nil
        take(a)
      end
    end
  end
  for _, s in ipairs(lay.segs) do
    if s.alt then
      local a = place(s)
      if a then take(a) end
    end
  end
  return out
end

-- #121: the stop each step ahead is drawn at (the NEXT badges): numOf[step] = its number in Map:Routes' main list.
-- Cached on the line, step, quest log, errand's place and cave; asked at most once a second (the position API makes a table).
do
  local cache = { numOf = {} }
  local caveT, caveK = -1e9, false
  local function caveNow()
    local now = GetTime and GetTime() or 0
    if now - caveT >= 1 then
      caveT = now
      local Cv = DR.Caves
      local okC, k = false, nil
      if Cv and Cv.PlayerCave then okC, k = pcall(Cv.PlayerCave, Cv) end
      caveK = okC and k or false
    end
    return caveK
  end
  function Map.StopNums(N, from, errand)
    local steps = N and N.steps
    if type(steps) ~= "table" then return cache.numOf end
    from = max(1, tonumber(from) or 1)
    local shift = (type(errand) == "table" and N.HasPos and N.HasPos(errand)) and 1 or 0
    local ex, ey = shift > 0 and errand.x or nil, shift > 0 and errand.y or nil
    local gen = DR.Craft and DR.Craft.StepGen and DR.Craft.StepGen() or 0
    local qg = DR.Gen and DR.Gen.quest or 0
    local cave = caveNow()
    local wg = DR.Ways and DR.Ways.gen
    local c = cache
    if c.steps == steps and c.n == #steps and c.from == from and c.gen == gen and c.qg == qg and c.shift == shift
      and c.ex == ex and c.ey == ey and c.cave == cave and c.wg == wg then
      return c.numOf
    end
    local numOf = {}
    Map.Points(steps, from, C.MAIN, numOf)
    if shift > 0 then for k, v in pairs(numOf) do numOf[k] = v + shift end end
    cache = { steps = steps, n = #steps, from = from, gen = gen, qg = qg, shift = shift, ex = ex, ey = ey, cave = cave, wg = wg,
      numOf = numOf }
    return numOf
  end
  function Map.StopNumsReset() cache, caveT = { numOf = {} }, -1e9 end
end

-- The two lists of stops for the route you are on: main (the arrow's errand first) and the alternative's (not with
-- noAlt: the minimap route, #162).
function Map:Routes(noAlt)
  local N = DR.Nav
  local n = DingRushLog and DingRushLog.nav
  if not (N and N.route and n) then return nil, nil end
  local main = Map.Points(N.steps, n.step, C.MAIN)
  local ok, e = pcall(function() return DR.UI and DR.UI.Errand and DR.UI.Errand(N, N.steps[n.step]) end)
  if ok and type(e) == "table" and N.HasPos(e) then
    local vendor = type(e.kind) == "string" and (e.kind == "town" or e.kind:find("vendor", 1, true) or e.kind:find("repair", 1, true))
    local pin = e.kind == "setup" and DR.Setup and DR.Setup.PinKind and DR.Setup:PinKind() or nil -- #148
    local g, at = e, 1
    if e.wayLink and e.goal then -- #1220: the way out first (Map.Points has it), then the errand's own place
      while main[at] and main[at].way do at = at + 1 end
      if at > 1 then g = e.goal end
    end
    table.insert(main, at, { map = g.map, x = g.x, y = g.y, kind = pin or (vendor and "vendor" or "stop"),
      labels = { tostring(e.head or e.title or "On the way") } })
  end
  local alt
  if noAlt then return main, nil end
  local okA, a = pcall(function() return DR.Replan and DR.Replan.Alt and DR.Replan:Alt() end)
  if okA and type(a) == "table" and type(a.route) == "table" then
    alt = Map.Points(a.route.steps, 1, C.ALT)
    if alt[1] then
      local line = DR.Replan.AltLine and DR.Replan:AltLine()
      for _, p in ipairs(alt) do p.note = line end
    end
  end
  return main, alt
end

-- the locals the later parts use (Map._)
Map._.ART, Map._.ICON, Map._.settings, Map._.LEG_SAYS, Map._.knownWay, Map._.clip = ART, ICON, settings, LEG_SAYS, knownWay, clip
