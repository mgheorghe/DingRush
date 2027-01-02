-- Nav, part 3/9 (#153): the arrow: one waypoint for the current step, the arrow modes, the pin.
local _, DR = ...
local Nav = DR.Nav
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local concat, tremove = table.concat, table.remove
-- the earlier parts' locals (Nav._)
local say, flag, settings = Nav._.say, Nav._.flag, Nav._.settings
local state, hasPos, itemName, turnedIn = Nav._.state, Nav._.hasPos, Nav._.itemName, Nav._.turnedIn
local inLog, objectivesDone, grindLevel = Nav._.inLog, Nav._.objectivesDone, Nav._.grindLevel
---------------------------------------------------------------------------
-- Arrow: one TomTom waypoint for the current step
---------------------------------------------------------------------------
function Nav:StepTitle(s)
  if not s then return "Done", "" end
  local t = s.type
  local what
  if s.q then what = s.name or Nav.QuestName(s.q) end
  if t == "FLY" and s.mode == "boat" then t, what = "BOAT", "to " .. tostring(s.to or "?")
  elseif s.shut then t, what = "SHUT", s.name -- #1577: a plan that can't go on
  elseif t == "FLY" then what = "to " .. tostring(s.to or "?")
  elseif t == "HEARTH" then what = "to " .. tostring(s.to or (GetBindLocation and GetBindLocation()) or "?")
  elseif t == "BIND" then what = "at " .. tostring(s.at or "the inn")
  elseif t == "LOGOFF" then what = "at the inn in " .. tostring(s.to or "town")
  elseif t == "BUFF" then what = s.name or "XP buff"
  elseif t == "COOK" then what = format("%dx %s", tonumber(s.count) or 1, tostring(s.name or "food")) -- #78
  elseif t == "BUY" then what = format("%dx %s", s.count or 1, s.item and itemName(s.item) or "?")
  elseif t == "MAIL" and type(s.take) == "table" then -- #248: the pick-up stop
    what = format("take %s from %s", tostring(s.take.what or "your mail"), tostring(s.take.from or "the mailbox"))
  elseif t == "MAIL" and (tonumber(s.count) or 0) == 0 and type(s.alt) == "table" and type(s.alt.buys) == "table" then
    what = format("ask %s to buy %s", tostring(s.to or "your alt"), #s.alt.buys == 1 and tostring(s.alt.buys[1].name)
      or (#s.alt.buys .. " items")) -- #1421: nothing to mail
  elseif t == "MAIL" then what = format("%d item%s to %s", tonumber(s.count) or 0, tonumber(s.count) == 1 and "" or "s",
    tostring(s.to or "your bank alt")) -- the alt's stop names its alt and its items too
  elseif t == "AH" then
    local nb = type(s.buys) == "table" and #s.buys or 0 -- #248: and what it buys
    if (tonumber(s.count) or 0) == 0 and nb > 0 then
      what = format("%s: buy %d item%s", tostring(s.city or "auction house"), nb, nb == 1 and "" or "s")
    else
      what = format("%s: sell %d item%s%s", tostring(s.city or "auction house"), tonumber(s.count) or 0,
        tonumber(s.count) == 1 and "" or "s", nb > 0 and format(", buy %d", nb) or "") -- new #115
    end
  elseif t == "GRIND" and type(s.rep) == "table" then what = DR.Rep.GrindText(s) or s.name or "" -- #841
  elseif t == "GRIND" and s.till then what = format("%s, until %s", tostring(s.name or ""), tostring(DR.PlanCode.GoalText(s.till))) -- #1239
  elseif t == "GRIND" then
    local lvl = grindLevel(s)
    local left = Nav.GrindXPLeft(s) -- the XP left to the live target, not the plan's quota at its start
    local xp = left or s.xp
    local tg = Nav.GrindTarget(s)
    if tg then lvl = DR.Lv(tg) end
    what = (xp and (Nav.FmtK(xp) .. " XP") or "") .. (lvl and ((xp and ", " or "") .. "until " .. lvl) or "")
  elseif t == "DUNGEON" then what = DR.PlanGroup and DR.PlanGroup.Title(s) or s.name or "dungeon" -- #1233
  elseif t == "DEATHWARP" then what = "to " .. tostring(s.to or "the graveyard") -- #123
  elseif t == "TRAIN" then what = s.title or s.name or "trainer" -- #159: "Polearms at Woo Ping for Gutrender"
  elseif t == "RUN" then what = s.name or (hasPos(s) and format("to %.0f, %.0f", s.x, s.y)) or ""
  elseif t == "GETFP" then what = s.name or s.at or "flight master"
  elseif not what then what = s.name or "" end
  return t, what
end

-- DR.Live (optional) can ask for the arrow (a node, a mob, a vendor...): {map, x, y, title, prio, kind};
-- prio >= LIVE_ARROW_PRIO takes over from the step.
local K = {
  LIVE_ARROW_PRIO = 50,
  AREA_HYSTERESIS = 30,
  DOCK_YD = 40,  -- #261: yd: leaving a dock this close starts a boarding
  BOARD_YD = 80,  -- yd: still at the dock within this (there: three times this)
  BOARD_GRACE = 60,  -- s: a boarding is dropped this long after the ride's time
  ASK_AHEAD = 6,  -- steps: looked at for the route's next flight
  ASK_WAYS = 3,  -- placed steps whose way is asked about a flight
  PIN_MOVE_YARDS = 15,  -- re-place the pin only for a bigger move (Journeys re-plans per pin)
  HUNT_PIN_YARDS = 150,  -- a moving hunt target stays on TomTom unless it's this far
}
Nav.ArrowK = K

local function liveCall(method, ...)
  local L = DR.Live
  local fn = L and L[method]
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c = pcall(fn, L, ...)
  if not ok then DR:Error("live " .. method, a) return nil end
  return a, b, c
end
Nav.LiveCall = liveCall

-- Where the arrow points now: the base target, the link of its way you are on (#1220), or the entrance of its
-- cave (#110) or dungeon (#171) while you're outside.
function Nav:ArrowTarget()
  local t = self:BaseArrowTarget()
  local W, way = DR.Ways, false -- #1220: a target's way first; it knows its cave
  if W then
    local ok, w, on = pcall(W.Redirect, self, t)
    if not ok then DR:Error("ways arrow", w) else t, way = w, on end
  end
  local C = DR.Caves
  if C and not way then
    local ok, c = pcall(C.Redirect, C, self, t)
    if not ok then DR:Error("caves arrow", c) else t = c end
  end
  local D = DR.Dungeon
  if D and D.Redirect then
    local ok, e = pcall(D.Redirect, D, self, t)
    if not ok then DR:Error("dungeon arrow", e) elseif e then t = e end
  end
  return t
end

-- #165: the ride as NOW. When the way to the step (DR.TravelNet.Way) starts with a flight, boat, zeppelin, tram, portal
-- or the Hearthstone, the arrow and NOW show the ride and the step comes 2nd in NEXT (display only; an errand-like
-- target {live = true, kind = "ride"}). In the air NOW is the landing; after leaving a dock within the ride's time, the arrival.
do
  local RIDE = {
    flight = { label = "Fly", code = "F", verb = "Take the flight to %s" },
    boat = { label = "Boat", code = "BO", verb = "Take the boat to %s" },
    zeppelin = { label = "Zeppelin", code = "ZP", verb = "Take the zeppelin to %s" },
    tram = { label = "Tram", code = "TM", verb = "Take the Deeprun Tram to %s" },
    portal = { label = "Portal", code = "PO", verb = "Take the portal to %s" },
    hearth = { label = "Hearth", code = "H", verb = "Use the Hearthstone to %s" },
  }
  Nav.RIDE = RIDE

    -- TN.Way's off: "all" while an escort runs (#750: any ride leaves its NPC behind); #169: true when the plan uses the
    -- Hearthstone at a HEARTH step within the cooldown; else false (off cooldown it is a ride, the arrow at the inn).
  function Nav:HearthRideOff()
    local E = DR.Live and DR.Live.Escort
    if E and E.RunningQ and E.RunningQ() then return "all" end
    local n = DingRushLog and DingRushLog.nav
    local i = type(n) == "table" and tonumber(n.step) or nil
    if not (i and self.steps and self.PlannedHearthSoon) then return false end
    local ok, soon = pcall(self.PlannedHearthSoon, self, i)
    return ok and soon and true or false
  end
  -- steps that are a ride or a jump of their own
  local NO_RIDE = { FLY = true, BOAT = true, HEARTH = true, DEATHWARP = true }

  -- "Ironforge, Dun Morogh" -> "Ironforge"; "Ironforge (Deeprun Tram)" -> "Ironforge"
  local function shortName(name)
    name = tostring(name or "?")
    name = name:gsub("%s*%b()", "")
    return name:match("^([^,]+)") or name
  end

  local function npcField(id, field)
    local DB = _G.NpcDB
    if not (id and type(DB) == "table" and type(DB.Get) == "function") then return nil end
    local ok, v = pcall(DB.Get, id, field)
    return ok and type(v) == "string" and v ~= "" and v or nil
  end

    -- Where the ride leaves from, by name: the flight master and what he is, else the dock.
  local function placeOf(l)
    if l.mode == "flight" then
      local nm = npcField(l.npc, "name")
      local sub = npcField(l.npc, "subName")
      if nm then return nm .. ", " .. (sub and sub:lower() or "flight master") end
      return shortName(l.fromName) .. " flight master"
    end
    return shortName(l.fromName or "the dock")
  end

  local function herePt()
    local m, x, y = DR.Pos()
    if m and x and y then return { map = m, x = x, y = y } end
    return nil
  end

  local function arriving(mode, name, to, eta, extra)
    local R = RIDE[mode] or RIDE.flight
    local short = shortName(name)
    local head = (mode == "flight" and "Landing in " or "Arriving in ") .. short
    local title = R.label .. ": " .. short
    -- #170: a flight the route did not ask for is yours: "Your flight: Stormwind", never the route's "Fly: ..."
    if extra and extra.mine then title, head = "Your flight: " .. short, "Your flight: landing in " .. short end
    local t = { map = to.map, x = to.x, y = to.y, title = title, live = true, kind = "ride",
      head = head, act = (mode == "flight" and "In flight to " or "On the way to ") .. tostring(name),
      wkey = "ride:" .. mode .. ":" .. tostring(name),
      ride = { mode = mode, code = R.code, label = R.label, toName = name, short = short, riding = true, eta = eta } }
    if extra then for k, v in pairs(extra) do t.ride[k] = v end end
    return t
  end

  local MINE = { mine = true }
    -- #170: did the route ask for the flight you took? The steps up to the route's next FLY (ASK_AHEAD): a FLY to it, or
    -- a placed step whose way starts with that flight (ASK_WAYS). -> true, false, or nil (no route: unknown)
  function Nav:FlightAsked(x, from)
    local n, T = state(), DR.TravelNet
    if not (n and self.steps and type(x) == "table" and x.name) then return nil end
    local want, ways = shortName(x.name), 0
    for j = n.step, math.min(#self.steps, n.step + K.ASK_AHEAD - 1) do
      local s = self.steps[j]
      if s and s.type == "FLY" then
        local d = type(x.to) == "table" and hasPos(s) and Nav.PointDistance(s, x.to)
        return (shortName(s.to) == want or (d and d <= 200)) and true or false
      elseif s and hasPos(s) and from and T and T.Way and not NO_RIDE[s.type] and ways < K.ASK_WAYS then
        ways = ways + 1
        local ok, w = pcall(T.Way, from, s, self:HearthRideOff())
        local l = ok and w and w.ride
        if l and l.mode == "flight" and shortName(l.name) == want then return true end
      end
    end
    return false
  end

  -- On the way already (the taxi, a boat you boarded): the arrival target, else nil.
  function Nav:RidingTarget()
    local T = DR.TravelNet
    if not T then return nil end
    local land = T.Landing and T.Landing()
    if land and type(land.to) == "table" and hasPos(land.to) then
      return arriving("flight", land.name, land.to, land.eta, land.mine and MINE or nil)
    end
    local b = self.boarding
    if type(b) ~= "table" then return nil end
    local now = GetTime()
    if now - b.t > (b.sec or 0) + K.BOARD_GRACE then self.boarding = nil return nil end
    local here = herePt()
    local fromD = here and Nav.PointDistance(here, b.from) or nil
    if fromD and fromD <= K.BOARD_YD then return nil end -- still at the dock
    local toD = here and Nav.PointDistance(here, b.to) or nil
    if toD and toD <= K.BOARD_YD * 3 then self.boarding = nil return nil end -- there
    return arriving(b.mode, b.name, b.to, nil)
  end

    -- #171: is this ride hidden? Next/Skip on it (Live:DismissErrand) keeps it off NOW for Live.DISMISS_SEC; by wkey only.
  function Nav.RideDismissed(t)
    local L = DR.Live
    if not (type(t) == "table" and type(t.wkey) == "string" and L and L.Dismissed) then return false end
    local ok, v = pcall(L.Dismissed, L, { wkey = t.wkey })
    return ok and v and true or false
  end

  -- The ride the way to step s starts with: the target at the flight master or dock, else nil.
  function Nav:RideTarget(s)
    local T = DR.TravelNet
    if not (T and T.Way and s and hasPos(s)) or NO_RIDE[s.type] then return nil end
    local here = herePt()
    if not here then return nil end
    local w = T.Way(here, s, self:HearthRideOff())
    local l = w and w.ride
    local R = l and RIDE[l.mode]
    if not (R and hasPos(l.from)) then return nil end
    local short = shortName(l.name)
    if l.mode == "hearth" then
      -- cast where you stand; the arrow points at the inn it takes you to
      return { map = l.to.map, x = l.to.x, y = l.to.y, title = R.label .. ": " .. short, live = true, kind = "ride",
        head = "[" .. R.label .. "] " .. short, act = format(R.verb, tostring(l.name or short)),
        wkey = "ride:hearth:" .. tostring(l.name),
        ride = { mode = "hearth", code = R.code, label = R.label, toName = l.name, short = short, place = "Hearthstone",
          sec = w.sec, rideSec = l.sec, walkTo = 0, to = l.to, says = w.says, cast = l.sec } }
    end
    local dd = Nav.PointDistance(here, l.from)
    if l.mode ~= "flight" and l.mode ~= "portal" and dd and dd <= K.DOCK_YD then
      -- at the dock: leaving it within the ride's time is the ride (Nav:RidingTarget)
      self.boarding = { t = GetTime(), mode = l.mode, from = l.from, to = l.to, name = l.name, sec = l.sec }
    end
    return { map = l.from.map, x = l.from.x, y = l.from.y, title = R.label .. ": " .. short, live = true, kind = "ride",
      head = "[" .. R.label .. "] " .. short, act = format(R.verb, tostring(l.name or short)),
      wkey = "ride:" .. l.mode .. ":" .. tostring(l.name),
      ride = { mode = l.mode, code = R.code, label = R.label, toName = l.name, short = short, place = placeOf(l),
        npc = l.npc, legs = w.legs, sec = w.sec, rideSec = l.sec, walkTo = w.walkTo, to = l.to, says = w.says } }
  end
end

-- Live's waypoint when it's important enough, else the step. #135: dead or a ghost, the arrow shows the way back
-- to life (the corpse or the spirit healer; nothing while dead and not released) and the route waits.
function Nav:BaseArrowTarget()
  local D = DR.Death
  if D and D.ArrowTarget then
    local okD, dt, dead = pcall(D.ArrowTarget, D)
    if not okD then DR:Error("death arrow", dt)
    elseif dead then return dt end
  end
  -- #165: in the air or on board: the arrival
  local okR, rt = pcall(self.RidingTarget, self)
  if not okR then DR:Error("nav riding", rt) elseif rt then return rt end
  local w = liveCall("GetWaypoint")
  if type(w) == "table" and (tonumber(w.prio) or 0) >= K.LIVE_ARROW_PRIO then
    local map, x, y = tonumber(w.map), tonumber(w.x), tonumber(w.y)
    if map and x and y then
      local title = tostring(w.title or "")
      local k = w.kind and tostring(w.kind)
      -- A title that names its errand ("Hunt: X", "Repair + sell junk: Clarise") stays as it is.
      if k and not title:find(":") then title = k:sub(1, 1):upper() .. k:sub(2) .. ": " .. title end
      -- head/act/q: what the step window says while this errand has the arrow (UI.Errand)
      return { map = map, x = x, y = y, title = title, live = true, kind = k,
        head = type(w.head) == "string" and w.head or nil, act = type(w.act) == "string" and w.act or nil,
        q = tonumber(w.q), wkey = type(w.key) == "string" and w.key or nil,
        oq = tonumber(w.oq), oi = tonumber(w.oi) } -- a hunt's own objective (Nav:HoldLive)
    end
  end
  local s, i = self:Current()
    -- #115: a COMPLETE step's current action with a place has the arrow, titled with the action, also inside the area,
    -- where Live's hunt waypoint doesn't point. A ride there (#165) still comes first.
  local at
  if s and s.type == "COMPLETE" and DR.Actions and DR.Actions.Arrow then
    local okA, a = pcall(DR.Actions.Arrow, s)
    if not okA then DR:Error("nav action arrow", a) a = nil end
    if a and a.place then at = { map = a.place.map, x = a.place.x, y = a.place.y, title = a.title, action = a.kind } end
  end
  local ps = at or s
  if not hasPos(ps) then return nil end
    -- Inside a COMPLETE step's area there's nowhere to point (TomTom would clear a waypoint at your feet); Live's hunt does.
  if not at and self:InsideArea(s) then return nil end
  -- #165: a way there that starts with a ride makes the ride NOW; #171: unless hidden with Next/Skip
  local okT, ride = pcall(self.RideTarget, self, ps)
  if not okT then DR:Error("nav ride", ride) elseif ride and not Nav.RideDismissed(ride) then return ride end
  if at then return at end
  local t, what = self:StepTitle(s)
  local lbl = (DR.UI and DR.UI.TYPE_LABEL and DR.UI.TYPE_LABEL[t]) or t
  return { map = s.map, x = s.x, y = s.y, title = format("%s: %s", lbl, what or "") }
end

-- Subzone names by position, learned as you play (account-wide; the game has no position-to-subzone lookup):
-- DingRushDB.subzones = { names = {...}, n = cells, [uiMap] = { [cell] = name index, 0 = none } }, one cell per 1 % x 1 %.
local SUB_CELLS_MAX = 40000
local subIndex -- name -> index into DingRushDB.subzones.names (built on first use)
local function subDB(create)
  local db = DingRushDB
  if type(db) ~= "table" then return nil end
  local t = db.subzones
  if type(t) ~= "table" or type(t.names) ~= "table" then
    if not create then return nil end
    t = { names = {}, n = 0 }
    db.subzones, subIndex = t, nil
  end
  return t
end
local function subCell(x, y)
  return min(99, max(0, floor(y))) * 100 + min(99, max(0, floor(x)))
end

function Nav.LearnSubzone()
  local map, x, y = DR.Pos()
  if not (map and x and y) then return end
  local sub = GetSubZoneText and DR.Plain(GetSubZoneText())
  local zone = GetRealZoneText and DR.Plain(GetRealZoneText())
  if type(sub) ~= "string" then return end
  local t = subDB(true)
  if not t then return end
  local idx = 0
  if sub ~= "" and sub ~= zone then
    if not subIndex then
      subIndex = {}
      for i, nm in ipairs(t.names) do subIndex[nm] = i end
    end
    idx = subIndex[sub]
    if not idx then
      t.names[#t.names + 1] = sub
      idx = #t.names
      subIndex[sub] = idx
    end
  end
  local m = t[map]
  if type(m) ~= "table" then m = {}; t[map] = m end
  local cell = subCell(x, y)
  if m[cell] == idx then return end
  if m[cell] == nil then
    if (tonumber(t.n) or 0) >= SUB_CELLS_MAX then return end
    t.n = (tonumber(t.n) or 0) + 1
  end
  m[cell] = idx
end

-- The subzone at map/x/y (percent) from the learned cells: its own cell, else the nearest; nil when none.
function Nav.SubzoneAt(map, x, y)
  local t = subDB(false)
  local m = t and map and x and y and t[map]
  if type(m) ~= "table" then return nil end
  local cx, cy = min(99, max(0, floor(x))), min(99, max(0, floor(y)))
  local v = m[cy * 100 + cx]
  if v == nil then
    local bestD
    for dy = -1, 1 do
      for dx = -1, 1 do
        local nx, ny = cx + dx, cy + dy
        local w = nx >= 0 and nx <= 99 and ny >= 0 and ny <= 99 and m[ny * 100 + nx]
        if w and (not bestD or dx * dx + dy * dy < bestD) then v, bestD = w, dx * dx + dy * dy end
      end
    end
  end
  return (v and v > 0) and t.names[v] or nil
end

-- the locals the later parts use (Nav._)
Nav._.liveCall = liveCall
