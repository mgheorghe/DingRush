-- UI: the legs of a way in words (#1526): NOW's travel line, the ride on a NEXT zone header, the NEXT rows' times.
-- Every leg is TN.Way's own. A route HEARTH, FLY or BOAT is that ride, then the way on from where it lands.
local _, DR = ...
local UI = DR.UI
local format, floor, max = string.format, math.floor, math.max
local ipairs, type, tonumber, tostring, pcall, concat = ipairs, type, tonumber, tostring, pcall, table.concat
local DOT = UI._.DOT
local clock, groundWord, limits, destText = UI._.travelClock, UI._.groundWord, UI._.travelLimits, UI._.travelDest

local WALK_SEC = 60 -- a shorter walk is not a leg of its own
local RIDE_STEP = { HEARTH = true, FLY = true, BOAT = true }
local WORD = { flight = "fly", boat = "boat", zeppelin = "zeppelin", tram = "tram", portal = "portal", hearth = "Hearthstone" }

local hasPos = DR.U.hasPos
local function spot(p) return { map = p.map, x = p.x, y = p.y } end
local function here()
  local m, x, y = DR.Pos()
  return m and x and y and { map = m, x = x, y = y, player = true } or nil
end

-- "Stormwind City, Elwynn (north)" -> "Stormwind City"
local function short(name)
  return (tostring(name or "?"):gsub("%s*%b()", ""):match("^([^,]+)")) or "?"
end
UI.ShortPlace = short

local function wayOf(a, b, off)
  local T = DR.TravelNet
  if not (T and T.Way and hasPos(a) and hasPos(b)) then return nil end
  local ok, w = pcall(T.Way, a, spot(b), off)
  if not ok then DR:Error("ui legs way", w) return nil end
  return type(w) == "table" and tonumber(w.sec) and w or nil
end
local function rideOff(Nav) return Nav.HearthRideOff and Nav:HearthRideOff() or false end

---------------------------------------------------------------- the legs of a route ride
local function modeOf(s)
  if s.type == "HEARTH" then return "hearth" end
  if s.mode == "boat" or s.mode == "zeppelin" then return s.mode end
  return s.type == "BOAT" and "boat" or "flight"
end

-- way w's legs after those of `into` (two walks in a row are one); false when there is no way
local function join(into, w)
  if not w then return false end
  for _, l in ipairs(w.legs or {}) do
    local last = into.legs[#into.legs]
    if last and last.mode == "walk" and l.mode == "walk" then
      into.legs[#into.legs] = { mode = "walk", from = last.from, to = l.to, sec = (last.sec or 0) + (l.sec or 0) }
    else
      into.legs[#into.legs + 1] = l
    end
  end
  into.sec = into.sec and into.sec + w.sec
  return true
end

-- the inn HEARTH step s lands at; nil when it is not known, or the step names another one
local function innOf(Nav, s)
  local ok, b = pcall(Nav.BindSpot or function() end, Nav)
  if not (ok and hasPos(b)) then return nil end
  if s.to and b.name and short(s.to):lower() ~= short(b.name):lower() then return nil end
  return b
end

-- Ride step s from `from`, then the way to `to` (nil: to where it lands) -> { legs, sec (nil: not known), ride }
local function rideWay(Nav, s, from, to)
  local T, mode = DR.TravelNet, modeOf(s)
  local out = { legs = {}, sec = 0 }
  local own, land = { mode = mode, name = s.to }, nil
  if mode == "hearth" then
    land = innOf(Nav, s)
    own.sec = T and T.K and tonumber(T.K.HEARTH_CAST) or 10
  else
    land = hasPos(s.dest) and s.dest or nil
    local at = from
    if hasPos(s) then join(out, wayOf(from, s, true)); at = spot(s) end -- (to its flight master or dock)
    local w = wayOf(at, land or to, true)
    local l = w and w.ride
    if l and l.mode == mode and (not s.to or short(l.name):lower() == short(s.to):lower()) then
      join(out, w)
      own = nil
      out.ride = l
      if not land then return out end
    else -- the net has no such ride: the step's own seconds, never another ride's
      own.sec = (tonumber(s.ride) or 0) >= 1 and tonumber(s.ride) or nil
    end
  end
  if own then
    out.legs[#out.legs + 1], out.ride = own, own
    out.sec = own.sec and out.sec + own.sec
  end
  if hasPos(to) and not (land and join(out, wayOf(spot(land), to, true))) then out.sec = nil end
  return out
end

-- Ride step s from `from` to `to`, the Hearthstone ready in `left` s (#1572): a stone not ready is waited out (w.wait), or
-- the way goes without it when that is the faster
local function rideIn(Nav, s, from, to, left)
  local w = rideWay(Nav, s, from, to)
  if s.type ~= "HEARTH" or not (left and left > 0) then return w end
  local sec, on = w.sec and w.sec + left, wayOf(from, to, true)
  if on and not (sec and sec < on.sec) then return on end
  w.sec, w.wait, w.ride.wait = sec, left, left
  return w
end
local function stoneIn(Nav) return Nav.HearthCooldown and tonumber(Nav.HearthCooldown()) or 0 end

-- The step a ride serves: the first one after route step j that is no way there itself
local function servedBy(Nav, j)
  local s
  for _ = 1, 8 do
    local nj
    if Nav.NextOpen then
      local ok, a, b = pcall(Nav.NextOpen, Nav, j)
      if ok then s, nj = a, b else s = nil end
    else
      nj = j + 1
      s = Nav.steps and Nav.steps[nj]
    end
    if type(s) ~= "table" then return nil end
    if not (RIDE_STEP[s.type] or s.type == "RUN") or not nj or nj <= j then return s end
    j = nj
  end
  return s
end

-- NOW's own way to `to` while NOW is a route HEARTH, FLY or BOAT, as TN.Way gives one; nil else
function UI.NowWay(Nav, to)
  local n = DingRushLog and DingRushLog.nav
  local s = n and n.step and Nav and Nav.steps and Nav.steps[n.step]
  if not (type(s) == "table" and RIDE_STEP[s.type]) then return nil end
  local w = rideIn(Nav, s, here(), to, stoneIn(Nav))
  return w.sec and (w.ride or w.sec >= limits()) and w or nil -- (a short walk is not said)
end

-- A route FLY, BOAT, HEARTH or a run over TRAVEL_SHOW_SEC: { mode, legs, sec }, where it delivers you, the step it serves.
function UI.TravelRide(Nav, step)
  if type(step) ~= "table" or not Nav then return nil end
  if not (step.type == "RUN" or RIDE_STEP[step.type]) then return nil end
  local n = DingRushLog and DingRushLog.nav
  local served = n and n.step and servedBy(Nav, n.step) or step
  if step.type == "RUN" then
    local w = wayOf(here(), step, rideOff(Nav))
    if not (w and not w.ride and w.sec >= limits()) then return nil end
    return { mode = groundWord(), sec = w.sec, rideSec = w.sec, walkTo = 0, after = 0 }, step, served
  end
  local to = served ~= step and hasPos(served) and served or nil
  local w = rideWay(Nav, step, here(), to)
  return { mode = modeOf(step), legs = w.legs, sec = w.sec }, to or step.dest or step, served
end
UI.TravelRide = UI.PosDep(UI.TravelRide)

-- the Hearthstone ride Nav:RideTarget makes has no legs: its cast, then the way from the inn to the step
function UI.ErrandRide(Nav, ride, step)
  if ride.legs or ride.mode ~= "hearth" or not hasPos(ride.to) or not hasPos(step) then return ride end
  local w = wayOf(spot(ride.to), step, true)
  if not w then return ride end
  local out = { legs = { { mode = "hearth", name = ride.toName or ride.short, sec = ride.rideSec } }, sec = 0 }
  join(out, w)
  return { mode = "hearth", legs = out.legs, sec = ride.sec, short = ride.short }
end

---------------------------------------------------------------- the words
-- The legs in order, longest form first: with the places, without them, the rides alone and one time. {} when none is long enough.
function UI.LegForms(legs, sec)
  local full, bare, words = {}, {}, {}
  for _, l in ipairs(legs or {}) do
    local walk = l.mode == "walk"
    if not walk or (l.sec or 0) >= WALK_SEC then
      local word = walk and groundWord() or WORD[l.mode] or tostring(l.mode)
      local time = l.mode ~= "hearth" and (l.sec or 0) >= 1 and (" " .. clock(l.sec)) or "" -- (the cast is no trip)
      if l.wait then time = " in " .. clock(l.wait) end -- (#1572: the Hearthstone is not ready yet)
      full[#full + 1] = (not walk and (l.words or l.name and (word .. " to " .. short(l.name))) or word) .. time
      bare[#bare + 1] = word .. time
      if not walk then words[#words + 1] = word end
    end
  end
  if #full == 0 then return {} end
  local out = { concat(full, ", ") }
  local b, w = concat(bare, ", "), concat(words, ", ") .. (sec and (" " .. clock(sec)) or "")
  if b ~= out[1] then out[2] = b end
  if #words > 0 and #w < #b then out[#out + 1] = w end
  return out, full
end

local function capital(t) return (t:gsub("^%l", string.upper)) end

-- NOW's travel line -> the text, its shorter forms, the hover (a line a leg, then the whole time and the place)
function UI.TravelHow(ride, at)
  if type(ride) ~= "table" then return nil end
  local dest = destText(at)
  if ride.mode == "walk" or ride.mode == "ride" then
    local sec = tonumber(ride.sec) or 0
    if sec < limits() then return nil end
    local line = ride.mode .. " " .. clock(sec)
    return dest and (line .. " to " .. dest) or line, { line }
  end
  if not WORD[ride.mode] then return nil end
  local legs = ride.legs
  if not legs then
    local rideSec, walkTo = tonumber(ride.rideSec) or 0, tonumber(ride.walkTo) or 0
    local after = tonumber(ride.after) or max(0, (tonumber(ride.sec) or rideSec) - walkTo - rideSec)
    legs = { { mode = "walk", sec = walkTo }, { mode = ride.mode, name = ride.short, sec = rideSec }, { mode = "walk", sec = after } }
  end
  local forms, full = UI.LegForms(legs, ride.sec)
  if not full then return nil end
  local tip = { { title = "The way there" } }
  for i, t in ipairs(full) do tip[i + 1] = capital(t) end
  if dest then tip[#tip + 1] = (ride.sec and (clock(ride.sec) .. " in all, to ") or "To ") .. dest end
  if #full == 2 then forms[1] = full[1] .. ", then " .. full[2] end
  for i, f in ipairs(forms) do forms[i] = capital(f) end
  return table.remove(forms, 1), forms, tip
end

---------------------------------------------------------------- the NEXT rows: when, and by what ride
-- The way between two steps, kept by the later step until the first spot, the graph or the Hearthstone's use changes
-- (the window builds often, the spots stay); not while a walk of it is still being worked out (w.gen).
local KEEP_SEC = 60
local kept = setmetatable({}, { __mode = "k" })
local function between(a, s, off)
  if a.player then return wayOf(a, s, off) end
  local g, t, k = DR.TravelNet and DR.TravelNet.Current and DR.TravelNet.Current(), GetTime(), kept[s]
  if k and k.g == g and k.off == off and t - k.t < KEEP_SEC and k.map == a.map and k.x == a.x and k.y == a.y
    and k.tm == s.map and k.tx == s.x and k.ty == s.y then return k.w end
  local w = wayOf(a, s, off)
  if w and not w.gen then
    kept[s] = { g = DR.TravelNet.Current and DR.TravelNet.Current(), off = off, t = t, map = a.map, x = a.x, y = a.y, tm = s.map,
      tx = s.x, ty = s.y, w = w }
  end
  return w
end

-- the seconds spent at step s, as Setup.WalkClock counts them: between two visits of it
local function stayAt(s, now)
  local S = DR.Setup
  local two = now and { s, s } or { false, s, s }
  local b, a = S.WalkClock(two, #two), S.WalkClock(two, #two - 1)
  return a and b and b - a or 0
end

-- UI.Walk list `walk` priced to place k: t[k] the seconds until it starts, way[k] the way from the place before when it
-- is another zone's or a ride step's. Setup.WalkClock's times, moved by what TN.Way says of the legs between zones.
local function price(walk, k)
  local c = walk._legs
  if not c then
    c = { n = 0, t = {}, way = {}, shift = 0, from = here(), ready = stoneIn(DR.Nav) } -- ready: when the stone is (#1572)
    walk._legs = c
  end
  local Nav = DR.Nav
  while c.n < k do
    c.n = c.n + 1
    local i, s = c.n, walk[c.n]
    local base = DR.Setup.WalkClock(walk, i)
    if type(s) == "table" then
      local placed, own, last = hasPos(s), RIDE_STEP[s.type], c.last
      local was = last and c.t[c.lastAt] or (not last and 0) or nil
      local w, want
      if last and RIDE_STEP[last.type] then
        if placed then
          w = rideIn(Nav, last, c.from, s, was and c.ready - was)
          want = was and w.sec and was + w.sec
        end
      elseif placed and c.from and c.from.map ~= s.map then
        w = between(c.from, s, rideOff(Nav) or c.hearthed or false)
        want = w and was and was + (last and stayAt(last, c.lastAt == 1) or 0) + w.sec
      elseif own and not placed then
        want = was and was + (last and stayAt(last, c.lastAt == 1) or 0)
      end
      if base and want then c.shift = want - base end
      if want and w and (w.hearth or w.ride and w.ride.mode == "hearth") then -- used on the way: its cooldown starts
        c.ready = want - w.sec + (w.wait or 0) + (Nav.HearthCDLength and Nav:HearthCDLength() or 3600)
      end
      c.t[i], c.way[i] = base and base + c.shift, w
      if s.type == "HEARTH" or (w and w.hearth) then c.hearthed = true end -- (one Hearthstone in the rows)
      -- a step with no place leaves you where you were: after a ride, still on it
      if placed then c.from = spot(s) end
      if placed or own or not (last and RIDE_STEP[last.type]) then c.last, c.lastAt = s, i end
    end
  end
  return c
end

-- seconds until place k of the walk starts (Core's whenAhead)
function UI.StepTime(walk, k) return price(walk, k).t[k] end

local worded = setmetatable({}, { __mode = "k" }) -- a way's words, kept with it
-- The ride to place k's zone in words, longest first; nil for a short walk or the same zone
function UI.StepRide(walk, k)
  local w = price(walk, k).way[k]
  if not (w and w.sec) or (not w.ride and w.sec < limits()) then return nil end
  local f, word = worded[w], groundWord()
  if not (f and f.word == word) then
    f = UI.LegForms(w.legs, w.sec)
    f.word, worded[w] = word, f
  end
  return f[1] and f or nil
end
UI.StepRide = UI.PosDep(UI.StepRide)

-- is s the first step after a route ride that is NOW? Its time counts from where the ride lands.
function UI.AfterRide(s)
  local walk = UI.walkNow
  if type(walk) ~= "table" or not (walk[1] and RIDE_STEP[walk[1].type]) then return false end
  return walk[2] == s
end
