-- DingRush setup, part 3: "Do this now" (the NOW item), its events and /dr setup.
local _, DR = ...
local Setup = DR.Setup
local format, tonumber, tostring, type = string.format, tonumber, tostring, type
local ipairs, pcall, plain = ipairs, pcall, DR.Plain
local K, MASTERS, clock, myLevel = Setup._.K, Setup._.MASTERS, Setup._.clock, Setup._.myLevel
local knownProfs = Setup._.knownProfs

-- Do this now
local function refresh()
  if DR.Map and DR.Map.Mark then pcall(DR.Map.Mark, DR.Map) end
  local L = DR.Live
  if L and L.Tick then pcall(L.Tick, L) end
  local N = DR.Nav
  if N and N.UpdateArrow then pcall(N.UpdateArrow, N, true) end
  if DR.UI and DR.UI.Refresh then pcall(DR.UI.Refresh, DR.UI) end
end

-- The live router plans around it: Replan:Prefer holds the place (#121's L.prefer hold), Replan:LiveWant asks for
-- a plan.
local function askRouter(spot, why)
  local R = DR.Replan
  if not R then return end
  if R.Prefer then pcall(R.Prefer, R, spot, why) end
  if R.LiveWant then pcall(R.LiveWant, R, why, true) end
end

-- Make a setup item (from Setup:Items) the NOW action (Live's waypoint: the arrow, the NOW card, the map pin) until it
-- is done (Setup:Done) or dismissed (Next/Skip, "Back to the route", /dr setup back). true when it took.
function Setup:Promote(it)
  if type(it) ~= "table" or type(it.npc) ~= "table" or not (it.npc.map and it.npc.x and it.npc.y) then
    DR.Print("nothing to point at for that yet")
    return false
  end
  local c = it.npc
  self.promoted = { key = it.key, kind = it.kind, label = it.label, prof = it.prof, item = it.item, pin = it.pin,
    npc = { id = tonumber(c.id), name = c.name, map = c.map, x = c.x, y = c.y }, head = it.head, act = it.act,
    t = clock(), level = myLevel() }
  if DR.Live and DR.Live.dismissed then DR.Live.dismissed["setup:" .. it.key] = nil end
  askRouter({ map = c.map, x = c.x, y = c.y }, format("you chose to %s now", (it.head or it.label or "do this"):gsub(":.*$", ""):lower()))
  DR.Print(format("Now: %s (%s); the route plans around it", tostring(it.head or it.label), Setup.ZonePlace(c)))
  refresh()
  return true
end

-- The NOW item ends: done, dismissed or "Back to the route".
function Setup:Back(why, quiet)
  local p = self.promoted
  if not p then return false end
  self.promoted = nil
  local R = DR.Replan
  if R and R.Prefer then pcall(R.Prefer, R, nil) end
  if R and R.LiveWant then pcall(R.LiveWant, R, why == "done" and (tostring(p.label) .. " done") or "back to the route", true) end
  if why == "done" then
    DR.Print(format("%s: done, back to the route", tostring(p.head or p.label)))
  else
    DR.Print("Back to the route")
  end
  self.cache = nil
  if not quiet then refresh() elseif DR.Map and DR.Map.Mark then pcall(DR.Map.Mark, DR.Map) end
  return true
end

-- Is the promoted item done? (the profession learned, the pattern in the bags, its NPC's window closed)
function Setup:Done(p)
  if type(p) ~= "table" then return true end
  if p.closed and p.kind ~= "prof" then return true end -- new #115: a vendor window shut is not a purchase
  if p.kind == "prof" and DR.Craft and DR.Craft.GoDone then
    local why = DR.Craft.GoDone(p.go)
    if why then p.doneWhy = why return true end
  end
  if p.kind == "prof" and p.arrived and type(p.go) == "table" and not (p.go.recipe or p.go.rankMax or p.go.item) then
    p.doneWhy = "arrived" -- a stop with nothing to check (a forge, a fishing spot, a quest giver) ends on arrival
    return true
  end
  if p.kind == "learn" and p.prof and knownProfs()[p.prof] then return true end
  if p.kind == "pattern" and p.item then
    local f = C_Item and C_Item.GetItemCount or GetItemCount
    local ok, n = false, nil
    if f then ok, n = pcall(f, p.item) end
    n = ok and tonumber(plain(n)) or 0
    if n > 0 then return true end
  end
  return false
end

-- Live:Tick's waypoint for the NOW item (nil without one, or while a Here pick or a profession row you
-- clicked after it has the arrow).
function Setup:Waypoint(map, px, py, now)
  local p = self.promoted
  if not p then return nil end
  if self:Done(p) then
    self:Back("done", true) -- inside Live:Tick: the window follows on its next refresh
    return nil
  end
  local L, C = DR.Live, DR.Craft
  if L and type(L.pick) == "table" and (tonumber(L.pick.t) or 0) > p.t then return nil end
  if C and type(C.go) == "table" and (tonumber(C.go.t) or 0) > p.t then return nil end
  local c = p.npc
  if p.kind == "prof" and map and px and DR.Nav and DR.Nav.PointDistance then
    local dist = DR.Nav.PointDistance({ map = map, x = px, y = py }, c)
    if dist then
      if p.arrived and dist > K.LEAVE_YD then
        p.arrived = false
        DR.Print(format("Heading back: %s", tostring(p.head or p.label)))
      elseif not p.arrived and dist <= K.ARRIVE_YD then
        p.arrived = true
        DR.Print(format("You are there: %s", tostring(p.act or p.head or p.label)))
      end
    end
  end
  return { map = c.map, x = c.x, y = c.y, prio = K.PRIO, kind = "setup", key = "setup:" .. p.key,
    title = p.head, head = p.head, act = p.act, prof = p.prof, npc = c.id }
end

-- The world map's pin for the NOW item: "trainer" or "vendor".
function Setup:PinKind() return self.promoted and self.promoted.pin or nil end

-- A profession pane row's "Do this now" (#51: Craft.go has the arrow) as a NOW item (kind "prof", new #115): the NOW
-- card shows its act and the arrow stays on it through re-plans and the vendor window until Craft.GoDone says it
-- happened (learned, trained, bought) or it is cancelled (Back).
function Setup:PromoteProf(r)
  local UI, C = DR.UI, DR.Craft
  if not (r and r.p and UI and UI.ProfGo) then return false end
  local go = C and C.go
  if not (go and go.prof == r.p.name) then UI:ProfGo(r, false) end
  go = C and C.go
  local wp = type(go) == "table" and go.wp or nil
  if type(wp) == "table" and wp.map and wp.x and wp.y then
    self.promoted = { key = "prof:" .. tostring(r.p.name), kind = "prof", label = r.p.name, prof = r.p.name,
      head = wp.head, act = wp.act, go = { prof = go.prof, recipe = go.recipe, item = go.item, item0 = go.item0,
        rankMax = go.rankMax, wall = go.wall },
      npc = { id = tonumber(go.npc), name = wp.title, map = wp.map, x = wp.x, y = wp.y }, t = clock(), level = myLevel() }
    if C.ClearGo then pcall(C.ClearGo, C) end -- one clicked target at a time: the NOW item holds it now
    self.promoted.t = clock()
    askRouter({ map = wp.map, x = wp.x, y = wp.y }, format("you chose %s now", r.p.name))
    refresh()
    return true
  end
  return false
end

-- NPC windows: the NOW item's NPC opened and closed is done; a weapon master visited leaves the list.
local function npcID()
  local g = UnitGUID and plain(UnitGUID("npc"))
  if type(g) ~= "string" then return nil end
  local id = g:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
  return tonumber(id)
end
local function shown()
  local id = npcID()
  local p = Setup.promoted
  if p and id and p.npc and p.npc.id == id then p.met = true end
  if id then
    for _, m in ipairs(MASTERS) do
      if m[1] == id and type(DingRushLog) == "table" then
        DingRushLog.setupSeen = type(DingRushLog.setupSeen) == "table" and DingRushLog.setupSeen or {}
        DingRushLog.setupSeen.weapon = time and time() or 1
        Setup.cache = nil
      end
    end
  end
end
local function closed()
  local p = Setup.promoted
  if p and p.met and p.kind ~= "prof" then
    p.closed = true
    Setup:Back("done")
  end
end
Setup.OnShow, Setup.OnClosed = shown, closed
if DR.On then
  for _, ev in ipairs({ "TRAINER_SHOW", "MERCHANT_SHOW", "GOSSIP_SHOW" }) do DR:On(ev, DR.Safe("setup " .. ev, shown)) end
  for _, ev in ipairs({ "TRAINER_CLOSED", "MERCHANT_CLOSED", "GOSSIP_CLOSED" }) do DR:On(ev, DR.Safe("setup " .. ev, closed)) end
end

-- /dr setup: the list in chat; /dr setup back: the NOW item ends.
if DR.commands then
  DR.commands.setup = function(arg)
    if tostring(arg or ""):lower():find("back", 1, true) then
      if not Setup:Back("back") then DR.Print("no setup item is NOW") end
      return
    end
    local items = Setup:Items()
    if #items == 0 then DR.Print("setup: nothing left to set up") return end
    for _, it in ipairs(items) do DR.Print("setup: " .. tostring(it.text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  end
end
