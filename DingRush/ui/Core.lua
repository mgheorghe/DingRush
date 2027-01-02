-- UI, part 1/12 (#153): the step window and its row texts. Tiles of one width (340) stack and move as one: main
-- (the XP, NOW and NEXT cards, #142), dungeon, here, professions. UI.BuildRows(Nav) makes the texts (pure, tested
-- headless); UI:Refresh draws them. Each row is one line in a fixed box (#47), the full text on hover.

local _, DR = ...

local UI = {}
DR.UI = UI
UI._ = {}

-- #1009 (d): a text that follows the player's position, recorded (args and results) while the rows build, so the
-- window's signature can run it again as the player moves (UI.SigRows; a read of DR.Pos outside one: `loose`)
local posT = { on = false, depth = 0, list = false, loose = false }
UI._.posT = posT
local function posDone(rec, ...)
  posT.depth = posT.depth - 1
  local n = select("#", ...)
  rec.nr = n
  for i = 1, n do rec[rec.na + i] = (select(i, ...)) end
  return ...
end
function UI.PosDep(fn)
  return function(...)
    if not posT.on or posT.depth > 0 then return fn(...) end
    posT.depth = 1
    local rec = { fn = fn, na = select("#", ...), ... }
    local l = posT.list
    if #l < 200 then l[#l + 1] = rec else posT.loose = true end -- (a build that never ended: the raw x, y again)
    return posDone(rec, fn(...))
  end
end

local format, floor, max, min = string.format, math.floor, math.max, math.min
local WIDTH, HEIGHT = 340, 144
local OBJECTIVE_COLOR = "ff4db8ff" -- objective row: blue
local INNER = WIDTH - 20
local DOT = " \194\183 " -- " · "
local EM, EN = "\226\128\148", "\226\128\147" -- em dash, en dash
local TIP_ROTATE = 10
local K = {
  NEAR_YD = 30,  -- a target this close is "here": the where row names your own subzone
  OBJECT_NEAR = 60,  -- an object farther than this gets its place in the objective
  NEXT_STEPS = 5, -- #317: step rows on the NEXT card (2nd to 6th), one step a row; at most 7
  OBJ_ROWS = 5, -- #317: objective rows on the NOW card; a longer list sums up the rest on the last; at most 6
  TRAVEL_SHOW_SEC = 120, -- #395: a walk or a ride this long is a travel leg on the NOW card
  TRAVEL_AFTER_SEC = 60, -- #395: the run after a flight, boat or hearth is said from this long
  RIDE_NEAR = 15,  -- #261: yd: the ride rows say "here" this close to the master
  ADVICE_FRESH = 120,  -- s: the router's decisions shown in the tip row are at most this old
  LEVELUP_EVERY = 10,  -- s: the level-up estimate is recomputed at most this often
  LEVELUP_OWN_MIN = 20,  -- active minutes over which the plan's rate blends into yours
}
UI.CoreK = K
local ERRAND_COLOR = { town = "ffd060", gather = "40ff80", hunt = "ff9040", gear = "ff9020", fish = "60c0ff", prof = "ffc080",
  setup = "ffd060", -- #148: a NEXT item you made the NOW action
  room = "ffb000", -- #161: the hand-in or drop that makes room in the quest log
  ride = "80c0ff" } -- #165: the flight, boat, zeppelin, tram or portal the way to the step starts with

local TYPE_COLOR = {
  ACCEPT = "ffff40", COMPLETE = "ff9040", TURNIN = "40ff40", RUN = "80c0ff", FLY = "80c0ff",
  HEARTH = "c080ff", BIND = "c080ff", TRAIN = "ffffff", GRIND = "ff5050", DUNGEON = "ff8000",
  CRAFT = "c0c0c0", BUY = "c0c0c0", NOTE = "c0c0c0", SHUT = "ff5050", GETFP = "80c0ff", BOAT = "80c0ff", LOGOFF = "a0c0ff",
  BUFF = "80ff80", -- #77: an XP buff (Boiled Clams, the sleeping bag)
  COOK = "ffc080", -- #78: cook XP food at a fire
  DEATHWARP = "a0a0a0", -- #123: die on purpose: the spirit healer is the quicker way
  MAIL = "80c0ff", -- #172: mail to the bank alt (bag space)
  AH = "ffd100", -- new #115: sell at a capital's auction house
}
local TYPE_LABEL = {
  ACCEPT = "Accept", COMPLETE = "Do", TURNIN = "Turn in", RUN = "Run", FLY = "Fly",
  HEARTH = "Hearth", BIND = "Bind", TRAIN = "Train", GRIND = "Grind", DUNGEON = "Dungeon",
  CRAFT = "Craft", BUY = "Buy", NOTE = "Note", SHUT = "Waiting", GETFP = "Flight point", BOAT = "Boat", LOGOFF = "Log off",
  BUFF = "Buff",
  COOK = "Cook",
  DEATHWARP = "Deathwarp",
  MAIL = "Mail", -- #172
  AH = "AH", -- new #115
}
UI.TYPE_LABEL = TYPE_LABEL
-- new #115: the label of a COMPLETE step's title by its current action (Actions.lua kinds); [Do] where none says more
UI.ACTION_LABEL = { go = "Go", use = "Use", kill = "Kill", talk = "Talk", loot = "Loot", click = "Click", deliver = "Hand in",
  collect = "Collect", bring = "Deliver" }

local settings = DR.U.settings

local function label(t, dim)
  local c = dim and "808080" or (TYPE_COLOR[t] or "ffffff")
  return "|cff" .. c .. "[" .. (TYPE_LABEL[t] or tostring(t)) .. "]|r"
end

local function fmtK(n)
  if not n then return "-" end
  if n >= 1000 then return format("%.1fk", n / 1000) end
  return tostring(floor(n + 0.5))
end

-- Lookups
local nameCache = {}
local function dbName(db, id)
  if not (db and db.Get and id) then return nil end
  local key = tostring(db) .. id
  if nameCache[key] == nil then
    local ok, v = pcall(db.Get, id, "name")
    nameCache[key] = (ok and type(v) == "string") and v or false
  end
  return nameCache[key] or nil
end
local function npcName(id) return dbName(_G.NpcDB, id) end
local function objectName(id) return dbName(_G.ObjectDB, id) end

local zoneName = DR.ZoneName -- new #115: never "map N"

-- A quest's level (and the route's grey level for it): the route's quest table, else your quest log, else
-- Questie's database (#143: a quest the route doesn't list). nil when none knows it.
local function questLevel(Nav, q)
  q = tonumber(q)
  if not q then return nil end
  local r = Nav and Nav.route
  local qi = r and r.quests and r.quests[q]
  if qi and tonumber(qi.level) then return tonumber(qi.level), tonumber(qi.gray) end
  if C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetInfo then
    local ok, idx = pcall(C_QuestLog.GetLogIndexForQuestID, q)
    idx = ok and tonumber(DR.Plain(idx)) or nil
    local okI, info = false, nil
    if idx then okI, info = pcall(C_QuestLog.GetInfo, idx) end
    local lv = okI and type(info) == "table" and tonumber(DR.Plain(info.level)) or nil
    if lv and lv > 0 then return lv, nil end
  end
  local DB = DR.Data.Quests()
  if type(DB) == "table" and type(DB.Get) == "function" then
    local ok, v = pcall(DB.Get, q, "questLevel")
    v = ok and tonumber(v) or nil
    if v and v > 0 then return v, nil end
  end
  return nil
end
UI.QuestLevel = questLevel

-- #143: Questie's colours: red 5+ levels above you, orange 3-4, yellow within 2, then green, grey below. The route's grey
-- level wins, else GetQuestDifficultyColor, GetQuestGreenRange, the classic grey level.
local function hexOf(c)
  local r, g, b = tonumber(c.r), tonumber(c.g), tonumber(c.b)
  if not (r and g and b) then return nil end
  return format("%02x%02x%02x", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5))
end
-- #1482: no open objective needs a fight (all hand-ins or talks; none at all only for a quest in your log)
local function noFight(q)
  local objs = DR.LogObjectives(q)
  if type(objs) ~= "table" then return false end
  if #objs == 0 then
    local QL = C_QuestLog
    local idx = QL.GetLogIndexForQuestID and tonumber(DR.Plain(QL.GetLogIndexForQuestID(q)))
    return (idx or 0) > 0
  end
  local open = DR.Live and type(DR.Live.logOpen) == "table" and DR.Live.logOpen[q] or {}
  for i, o in ipairs(objs) do
    if not DR.Plain(o.finished) then
      local npc
      for _, ob in ipairs(open) do
        if ob.i == i and type(ob.npcs) == "table" then npc = ob.npcs[1] end
      end
      local kind = DR.ObjectiveKind(DR.Plain(o.type), DR.Plain(o.text), npc)
      if kind ~= "deliver" and kind ~= "talk" then return false end
    end
  end
  return true
end
-- #1482: a quest with no fight left is never red or orange (both say "too strong for you"), whatever its level
local function difficultyColor(ql, pl, gray, q)
  local d = ql - pl
  if q and d >= 3 and noFight(q) then return "ffffff" end
  if not gray and type(GetQuestDifficultyColor) == "function" and UnitLevel and pl == tonumber(DR.Plain(UnitLevel("player"))) then
    local ok, c = pcall(GetQuestDifficultyColor, ql)
    local hex = ok and type(c) == "table" and hexOf(c) or nil
    if hex then return hex end
  end
  if d >= 5 then return "ff2020" end
  if d >= 3 then return "ff8040" end
  if d >= -2 then return "ffff00" end
  local isGray
  if gray then
    isGray = pl >= gray
  else
    local ok, range = false, nil
    if type(GetQuestGreenRange) == "function" then ok, range = pcall(GetQuestGreenRange, "player") end
    range = ok and tonumber(DR.Plain(range)) or nil
    if range then isGray = -d > range
    else -- the classic grey level: none to 5, then level - 5 - level/10 to 39, level - 1 - level/5 from 40
      local g = pl <= 5 and 0 or (pl < 40 and (pl - 5 - floor(pl / 10)) or (pl - 1 - floor(pl / 5)))
      isGray = ql <= g
    end
  end
  return isGray and "909090" or "40c040"
end
UI.DifficultyColor = difficultyColor

-- #143: "[26] Retrieval for Mauren", the level tag in the quest's difficulty colour against your level; whole: the name
-- too (the NOW card's title). The name alone without a known level. DR.QuestLabel is the same for the other files.
function UI.QuestLabel(Nav, q, name, whole)
  Nav = Nav or DR.Nav
  if name == nil or name == "" then name = Nav and Nav.QuestName and q and Nav.QuestName(q) or ("quest " .. tostring(q)) end
  name = tostring(name)
  local ql, gray = questLevel(Nav, q)
  if not ql then return name end
  local pl = Nav and Nav.MyLevel and Nav.MyLevel() or nil
  pl = tonumber(pl) or ql
  local c = difficultyColor(ql, pl, gray, q)
  if whole then return format("|cff%s[%d] %s|r", c, ql, name) end
  return format("|cff%s[%d]|r %s", c, ql, name)
end
function DR.QuestLabel(q, name, whole) return UI.QuestLabel(DR.Nav, q, name, whole) end

-- Objective text without the quest name or the "keep killing X here" prose.
local function cleanObjective(text, qname)
  text = tostring(text or "")
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  if qname and qname ~= "" and text:lower():sub(1, #qname + 2) == qname:lower() .. ": " then
    text = text:sub(#qname + 3)
  end
  text = text:gsub("[Kk]eep killing [^,%(]- here,?%s*", "")
  text = text:gsub(",?%s*keep killing%s*%((.-)%)", ", %1")
  text = text:gsub(",?%s*keep killing", "")
  text = text:gsub(" %- ", DOT)
  text = text:gsub("%s+", " "):gsub("^%s+", ""):gsub("[%s,]+$", "")
  return text
end
UI.CleanObjective = cleanObjective

-- Row texts
-- "14 yd", or "1.4 km" from 1000 yd on.
local function fmtDist(d)
  if d >= 1000 then return format("%.1f km", d * 0.0009144) end
  return format("%d yd", floor(d + 0.5))
end
UI.FmtDist = fmtDist

-- #165: the way's part of a where row: "~4m by flight", or the yards walked (the travel network's estimate) and the time;
-- nil for a straight walk with no road known. Also returns the way. "~3m by Hearthstone"; on cooldown it says so (#169).
local RIDE_SAYS = { flight = "flight", boat = "boat", zeppelin = "zeppelin", tram = "tram", portal = "portal",
  hearth = "Hearthstone" }
-- The way to a target when it is more than a straight walk -> its text, the TravelNet way (nil riding), its seconds.
local function wayPart(Nav, map, x, y)
  local T = DR.TravelNet
  if not (T and T.Way and map and x and y) then return nil end
  -- in the air or on board: from where the ride arrives
  local a = Nav.arrow
  local r = type(a) == "table" and a.kind == "ride" and type(a.ride) == "table" and a.ride.riding and a.ride or nil
  if r and a.map and a.x and a.y then
    local okR, sec = pcall(T.Seconds, { map = a.map, x = a.x, y = a.y }, { map = map, x = x, y = y })
    if okR and tonumber(sec) then
      return format("%s~%s from %s", DOT, Nav.FmtTime(sec), tostring(r.short or "there")), nil, tonumber(sec)
    end
    return nil
  end
  local pm, px, py = DR.Pos()
  if not (pm and px and py) then return nil end
  local off = Nav.HearthRideOff and Nav:HearthRideOff() or false
  -- player: the leg from you, so Journeys' walking map counts (new #60)
  local ok, w = pcall(T.Way, { map = pm, x = px, y = py, player = true }, { map = map, x = x, y = y }, off)
  if not ok then DR:Error("ui way", w) return nil end
  if type(w) ~= "table" or not tonumber(w.sec) then return nil end
  local cd = tonumber(w.hearthAt) and (tonumber(w.hearthAt) - GetTime()) or nil
  local note = (cd and cd > 0) and format("%sHearth is on cooldown (%d min)", DOT, math.ceil(cd / 60)) or ""
  if w.direct and (w.how or "straight") == "straight" and note == "" then return nil end
  -- #171: a ride hidden with Next/Skip: the straight walk (the caller's distance and walking time)
  if w.ride and Nav.RideDismissed and Nav.RideDismissed({ wkey = "ride:" .. tostring(w.ride.mode) .. ":" .. tostring(w.ride.name) }) then
    return nil
  end
  if w.ride then
    return format("%s~%s by %s%s", DOT, Nav.FmtTime(w.sec), RIDE_SAYS[w.ride.mode] or tostring(w.ride.mode), note), w, tonumber(w.sec)
  end
  local _, dx, dy = Nav.Vector(map, x, y)
  local compass = Nav.Direction(dx, dy)
  return format("%s%s%s%s~%s%s", DOT, fmtDist(w.yd or 0), compass and (" " .. compass) or "", DOT, Nav.FmtEta(w.sec),
    note), w, tonumber(w.sec)
end
UI.WayPart = wayPart

-- The distance (close by, a cave's entrance, a live target) and its time: walked over the walk grid when the target
-- (map, x, y) is given and the grid has both ends (#669), else straight at the travel network's path factor (new #60).
local toPt = {}
local function distPart(Nav, d, dx, dy, map, x, y)
  if not d then return "" end
  local compass = Nav.Direction(dx, dy)
  local speed = DR.Speed and DR.Speed() or nil
  if not speed or speed < 7 then speed = 7 end
  if d < 5 then return DOT .. "here" end
  local W = DR.Walk
  if map and x and y and W and W.FromYou then
    toPt.map, toPt.x, toPt.y = map, x, y
    local wy = W.FromYou(toPt)
    if wy then
      return format("%s%s%s%s~%s", DOT, fmtDist(wy), compass and (" " .. compass) or "", DOT, Nav.FmtEta(W.Sec(wy, speed)))
    end
  end
  local T = DR.TravelNet
  local f = (T and T.PathFactor) and tonumber(T.PathFactor(d)) or 1.3
  return format("%s%s%s%s~%s", DOT, fmtDist(d), compass and (" " .. compass) or "", DOT, Nav.FmtEta(d * f / speed))
end

-- The subzone at a target: the route's own name for it (step.sub), else learned in play
-- (Nav.SubzoneAt), else a child map at that spot (a city inside a zone); nil when unknown.
local function targetSub(Nav, map, x, y, s, zone)
  local sub = s and type(s.sub) == "string" and s.sub ~= "" and s.sub or nil
  -- #1165: an NPC inside an instance, placed at its entrance: "Blackrock Spire entrance", never the zone next door
  local ins = not sub and s and Nav.StepInside and Nav.StepInside(s)
  if ins and ins.e and tonumber(ins.e.map) == map then sub = ins.name .. " entrance" end
  if not sub and Nav.SubzoneAt then sub = Nav.SubzoneAt(map, x, y) end
  if not sub and C_Map and C_Map.GetMapInfoAtPosition and x and y then
    local ok, info = pcall(C_Map.GetMapInfoAtPosition, map, x / 100, y / 100)
    if ok and type(info) == "table" and info.mapID ~= map and type(info.name) == "string"
      and (info.mapType == 3 or info.mapType == 5) then sub = info.name end
  end
  if sub == zone then sub = nil end
  return sub
end

-- A target's place by name: "Westbrook Garrison, Elwynn Forest" when its subzone is known,
-- else "Elwynn Forest 25, 78". Also returns the subzone (or nil) and the zone.
local function placeName(Nav, map, x, y, s)
  local zone = zoneName(map)
  local sub = targetSub(Nav, map, x, y, s, zone)
  if sub then return sub .. ", " .. zone, sub, zone end
  return format("%s %.0f, %.0f", zone, x, y), nil, zone
end
UI.PlaceName = placeName

-- new #115: a place with x, y always ("Southshore, Hillsbrad Foothills 49, 59"): the subzone is learned in play, so the
-- coordinates keep a place the same without it. -> the long form, the zone and x, y, the subzone (or nil), the zone
local function placeXY(Nav, map, x, y, s)
  local zone = zoneName(map)
  local sub = targetSub(Nav, map, x, y, s, zone)
  local xy = format("%s %.0f, %.0f", zone, x, y)
  return sub and (sub .. ", " .. xy) or xy, xy, sub, zone
end
UI.PlaceXY = placeXY

-- A place for the NEXT and Then rows (#132): the subzone (when known) and the zone, never x, y. -> the long form, the
-- zone, the subzone (or nil)
local function placeNice(Nav, map, x, y, s)
  local zone = zoneName(map)
  local sub = targetSub(Nav, map, x, y, s, zone)
  return sub and (sub .. ", " .. zone) or zone, zone, sub
end
UI.PlaceNice = placeNice

-- When you reach a step on the NEXT and Then rows ("in ~12 min", #132): the time along UI.Walk, never a solve per row
-- (a TravelNet Way per row is a hitch, #114; UI.StepTime asks one only between two zones). Off the walk: a straight one.
local function whenAhead(Nav, s)
  local walk, sec = UI.walkNow, nil
  local S = DR.Setup
  if type(walk) == "table" and S and S.WalkClock then
    for i = 1, 16 do
      if walk[i] == s then sec = UI.StepTime(walk, i) break end
    end
  end
  if not sec then
    local d = Nav.StepDistance and Nav.StepDistance(s)
    if d then
      local speed = DR.Speed and DR.Speed() or nil
      if not speed or speed < 7 then speed = 7 end
      local T, W = DR.TravelNet, DR.Walk
      local f = (T and T.PathFactor) and tonumber(T.PathFactor(d)) or 1.3
      sec = d * f / speed
      local wy = W and W.FromYou and W.FromYou(s) -- #669: walked over the walk grid
      if wy then sec = W.Sec(wy, speed) end
    end
  end
  if not sec then return nil end
  return "in " .. (S and S.FmtMin and S.FmtMin(sec) or format("~%d min", max(1, floor(sec / 60 + 0.5))))
end
UI.WhenAhead = whenAhead

-- Where row for a spot: your own subzone when it's close, else the target's place, then the
-- distance, direction and walking time.
local function whereAt(Nav, map, x, y, s)
  local d, dx, dy = Nav.Vector(map, x, y)
  local place
  if d and d <= K.NEAR_YD then
    local zone = zoneName(map)
    local sub = GetSubZoneText and DR.Plain(GetSubZoneText())
    place = (type(sub) == "string" and sub ~= "" and sub ~= zone) and (sub .. ", " .. zone) or zone
  else
    place = placeNice(Nav, map, x, y, s) -- new #132: the place by name, never x, y (they are in the hover)
    local way = wayPart(Nav, map, x, y) -- #165: the way's length and time, not the straight line
    if way then return place .. way end
  end
  return place .. distPart(Nav, d, dx, dy)
end
whereAt = UI.PosDep(whereAt)

local function whereText(Nav, s)
  local t = Nav.arrow
  if type(t) == "table" and t.wayLink then -- #1220: the link of the target's way you are on
    local d, dx, dy = Nav.Vector(t.map, t.x, t.y)
    return t.wayLink.title .. distPart(Nav, d, dx, dy, t.map, t.x, t.y)
  end
  -- #110: a target in a cave: the entrance with its distance, or "find the entrance" (no yard count)
  local okC, cv = pcall(function() return DR.Caves and DR.Caves:Where(Nav) end)
  if not okC then DR:Error("ui caves where", cv)
  elseif type(cv) == "table" then
    if cv.kind == "entrance" then
      local d, dx, dy = Nav.Vector(cv.map, cv.x, cv.y)
      return cv.text .. distPart(Nav, d, dx, dy, cv.map, cv.x, cv.y)
    elseif t and t.live then -- (no arrow at all: the step's own cave, below)
      return (tostring(t.title or ""):gsub("%s*%(.*%)%s*$", "")) .. DOT .. "inside a cave: find the entrance"
    end
    return cv.text .. DOT .. "find the entrance"
  end
  if t and t.live then
    local name = tostring(t.title or ""):gsub("%s*%(.*%)%s*$", "")
    local d, dx, dy = Nav.Vector(t.map, t.x, t.y)
    return name .. distPart(Nav, d, dx, dy, t.map, t.x, t.y)
  end
  if not s then return "" end
  local here = GetRealZoneText and GetRealZoneText() or ""
  -- new #115: "Around here" only for a step stamped where you stood (an objective focused by hand) while you are on
  -- that map within AROUND_YD of it; else the zone, x, y and distance like any step
  if s.here and Nav.HasPos(s) then
    local d = Nav.StepDistance(s)
    if d and d <= UI.AROUND_YD then return "Around here" .. DOT .. zoneName(s.map) end
  end
  if Nav:InsideArea(s) then return "|cff40ff40In the area|r" .. DOT .. zoneName(s.map) end
  if Nav.Flag and Nav.Flag(UnitOnTaxi) then
    return "In flight" .. (Nav.HasPos(s) and (DOT .. "to " .. zoneName(s.map)) or "")
  end
  if not Nav.HasPos(s) then
    -- new #13: a warm step whose place could not be resolved here (no Questie, no data plugin): say so plainly
    if s.noPos then return "|cffff8040" .. tostring(s.noPos) .. "|r" end
    if s.type == "HEARTH" then
      local cd = Nav.HearthCooldown and Nav.HearthCooldown()
      return "Anywhere" .. DOT .. "Hearthstone " .. ((cd and cd > 0) and ("in " .. Nav.FmtTime(cd)) or "ready")
    end
    if type(s.craft) == "table" then -- #160: made, not hunted: where you stand, or at the profession's station
      return s.craft.station and ("At any " .. tostring(s.craft.station):lower()) or ("Anywhere" .. DOT .. "no station needed")
    end
    -- new #115: a step with no place says so, never "Around here"
    if s.unplaced or s.type == "COMPLETE" then
      -- a collection (Green Hills: pages from any humanoid) says what drops from where, not that a place is missing
      local okA, a = pcall(function() return DR.Actions and DR.Actions.Current(s) end)
      if okA and a and a.kind == "collect" and a.where then return a.where end
      return "|cffff8040Place not known|r" .. DOT .. ((s.zoneMap and zoneName(s.zoneMap)) or here)
    end
    if s.type == "GRIND" then return "Where you fight" .. DOT .. here end
    return here
  end
  return whereAt(Nav, s.map, s.x, s.y, s)
end
whereText = UI.PosDep(whereText)
UI.WhereText = whereText -- (tests, #160)
UI.AROUND_YD = 100 -- new #115

-- "at Westbrook Garrison", "in Elwynn Forest" (another zone) or "at 25, 78": where an object is.
local function objectPlace(Nav, s)
  local _, sub, zone = placeName(Nav, s.map, s.x, s.y, s)
  if sub then return "at " .. sub end
  local pm = DR.Pos()
  if pm ~= s.map then return "in " .. zone end
  return format("at %.0f, %.0f", s.x, s.y)
end

-- Live's lines by kind: objective (prio 69-70), urgent upkeep (65), the rest. The tip row rotates: urgent upkeep (red)
-- > offers (#70) > Claude's answer > router advice > adjuster > tips.
local function sortLive(Nav)
  local live = Nav.LiveCall and Nav.LiveCall("GetLines")
  local obj, urgent, rest, objLine = nil, nil, {}, nil
  if type(live) == "table" then
    for _, l in ipairs(live) do
      if type(l) == "table" and l.text and l.text ~= "" then
        local p = tonumber(l.prio) or 0
        if p >= 70 and not obj then obj, objLine = l.text, l
        elseif p == 65 and not urgent then urgent = l.text
        elseif p < 69 then rest[#rest + 1] = l.text end
      end
    end
  end
  return obj, urgent, rest, objLine
end

local function giver(s)
  if s.object then return objectName(s.object), true end
  if s.npc then return npcName(s.npc), false end
  return nil
end

-- new #115: inside a dungeon NOW is the dungeon's own action (D.HudView().now), never "Route finished"
function UI.DungeonNow()
  local D = DR.Dungeon
  if not (D and D.HudView) then return nil end
  local ok, v = pcall(D.HudView)
  if not ok then DR:Error("ui dungeon now", v) return nil end
  return type(v) == "table" and type(v.now) == "table" and v or nil
end

-- new #115: inside a free run (not dungeon mode, which keeps its own NOW) NOW is the dungeon, whatever the route's
-- step. -> the view or nil.
function UI.DungeonNowActive()
  local D = DR.Dungeon
  if not (D and D.HudView and D.Here and D.Active) then return nil end
  local okH, here = pcall(D.Here, D)
  if not (okH and here) then return nil end
  local okA, mode = pcall(D.Active, D)
  if okA and mode then return nil end
  local v = UI.DungeonNow()
  return v and v.now.kind ~= "hold" and v or nil
end

local function wingShort(name) return (tostring(name or ""):gsub("^.- %- ", "")) end

-- the NOW rows of the dungeon view, for 318 px: where = the wing and the boss count, what = the roll that matters,
-- hint = the quest (the log's own count), each with its shorter forms
function UI.DungeonNowRows(rows, v)
  local n = v.now
  local E = DR.Dungeon and DR.Dungeon.Entry and DR.Dungeon.Entry(v.key)
  local wing = wingShort(E and E.name or v.name)
  local C = "|cffff8000"
  rows.errand, rows.titleQ, rows.risk = nil, nil, ""
  rows.dungeonNow = n.kind
  if n.kind == "boss" then
    rows.title = C .. "[Dungeon]|r Kill " .. tostring(n.boss and n.boss.name or "")
    rows.where = format("%s%sboss %d of %d", wing, DOT, tonumber(n.index) or 1, tonumber(n.total) or 1)
    rows.short.where = { format("%s%s%d of %d", wing, DOT, tonumber(n.index) or 1, tonumber(n.total) or 1), wing }
  elseif n.kind == "turnin" then
    rows.title = "|cff40ff40[Turn in]|r " .. tostring(n.text or ""):gsub("^Hand in ", "")
    rows.where = wing
    rows.short.where = nil
  else
    rows.title = C .. "[Dungeon]|r " .. tostring(n.text or "")
    rows.short.title = n.short and { C .. "[Dungeon]|r " .. n.short } or nil -- #1508: the names go first
    rows.where = wing
  end
  if n.need then
    rows.what = "|cff4ade80Roll NEED on " .. tostring(n.need) .. "|r"
    rows.short.what = { "|cff4ade80NEED " .. tostring(n.need) .. "|r" }
  else
    rows.what, rows.short.what = "", nil
  end
  local q = v.quests and v.quests[1]
  if q then
    local more = (v.quests.more or 0) + #v.quests - 1
    local full = format("|cffff9040[Quest]|r %s%s%s", tostring(q.name), q.obj and (" " .. q.obj) or (q.status == "turnin" and ": turn in" or ""),
      more > 0 and format("%s+%d more", DOT, more) or "")
    rows.hint = full
    rows.short.hint = { format("%s%s", tostring(q.name), q.obj and (" " .. q.obj) or ""), tostring(q.name) }
  else
    rows.hint, rows.short.hint = "", nil
  end
end

local function whatText(Nav, s, liveObj)
  local dn = not s and UI.DungeonNow()
  if dn then
    local n = dn.now
    local bits = {}
    if n.kind == "boss" then
      bits[1] = format("%s%sboss %d of %d", tostring(n.wing or ""), DOT, tonumber(n.index) or 1, tonumber(n.total) or 1)
      if n.need then bits[#bits + 1] = "roll NEED on " .. tostring(n.need) end
    end
    local q = dn.quests and dn.quests[1]
    if q then
      bits[#bits + 1] = format("%s%s", tostring(q.name), q.obj and (" " .. tostring(q.obj)) or (q.status == "turnin" and ": turn in" or ""))
      if (dn.quests.more or 0) + #dn.quests > 1 then bits[#bits + 1] = format("+%d more", (dn.quests.more or 0) + #dn.quests - 1) end
    end
    return #bits > 0 and table.concat(bits, DOT) or ""
  end
  if not s then return "Planning the next leg" end
  local t = s.type
  local qname = s.q and (s.name or Nav.QuestName(s.q))
  if t == "COMPLETE" or t == "GRIND" then
    if s.v6 == "killmore" and DR.Plan.KillMoreText then -- #463: the shortfall in XP
      local _, why = DR.Plan.KillMoreText(s)
      if why then return why end
    end
    local more = s.more and (DOT .. s.more) or "" -- #1391: the grind's kills past the quest's
    if liveObj then return cleanObjective(liveObj, qname) .. more end
    local p = Nav:Progress(s)
    if p then return p .. more end
    if t == "GRIND" then local _, what = Nav:StepTitle(s); return "Kill here: " .. what end
    return s.note or ""
  end
  if t == "ACCEPT" or t == "TURNIN" then
    local who, isObject = giver(s)
    local act = t == "ACCEPT" and "Accept" or "Turn in"
    if DR.Hints and DR.Hints.Summon then -- #1570: nobody there to talk to yet
      local _, _, call = DR.Hints.Summon(s)
      if call then return call end
    end
    if who and isObject and Nav.HasPos(s) then
      -- a far object (a poster, a chest) says where it is: there's no NPC name to look for
      local d = Nav.StepDistance(s)
      if not (d and d <= K.OBJECT_NEAR) then return format("Click the %s %s", who, objectPlace(Nav, s)) end
    end
    if who then return format("%s %s (%s)", isObject and "Click" or "Talk to", who, act) end
    return (s.note and s.note ~= "") and s.note or format("%s at the quest giver", act)
  end
  if t == "FLY" and s.mode == "boat" then
    -- #64: the dock, then the crossing; Nav.BoatCrossed ends the step on the far side
    local d = Nav.StepDistance(s)
    if d and d > 40 then return format("Go to the %s dock for the boat to %s", tostring(s.at or "boat"), tostring(s.to or "?")) end
    return format("Take the boat to %s", tostring(s.to or "?"))
  end
  if t == "FLY" then return "Fly to " .. tostring(s.to or "?") end
  if t == "HEARTH" then
    local cd = Nav.HearthCooldown and Nav.HearthCooldown()
    if cd and cd > 0 then
      return format("Hearthstone ready in %s; meanwhile: %s", Nav.FmtTime(cd), tostring(s.fallback or "run or fly"))
    end
    return "Hearth to " .. tostring(s.to or (GetBindLocation and GetBindLocation()) or "your inn")
  end
  if t == "RUN" then return "Run to " .. tostring(s.name or s.note or "the waypoint") end
  if t == "LOGOFF" then -- #60: the planned end of this session
    return "Log off at the inn" .. (s.to and (" in " .. tostring(s.to)) or "") .. ": rested XP for next session"
  end
  if t == "BIND" then
    local who = s.npc and npcName(s.npc)
    if who then return format("Talk to %s: Make this inn your home", who) end
    return "Talk to the innkeeper" .. (s.at and (" in " .. tostring(s.at)) or "") .. ": Make this inn your home"
  end
  if t == "GETFP" then return format("Talk to %s (flight point)", npcName(s.npc) or "the flight master") end
  if t == "TRAIN" then
    -- a class trainer names the spells to train and to skip, and the cost (Train:StepText, the want list, live)
    local T = DR.Train
    if not s._wait and T and T.StepText then
      local ok, txt = pcall(T.StepText, T, s)
      if ok and type(txt) == "string" and txt ~= "" then return txt end
    end
    local why = s._wait or s.note -- #111: "Train after level 8: about 300 XP to go" while it waits (Train.lua)
    return "Train" .. (s.npc and npcName(s.npc) and (" at " .. npcName(s.npc)) or "") .. (why and (DOT .. why) or "")
  end
  if t == "BUY" then
    local item = s.item and ((C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(s.item))
      or (GetItemInfo and GetItemInfo(s.item))) or (s.name or "item")
    local count = tonumber(s.count) or 1
    return format("Buy: %s%s%s", count > 1 and (count .. "x ") or "", item,
      s.npc and npcName(s.npc) and (" from " .. npcName(s.npc)) or "")
  end
  if t == "COOK" then -- #78: "Cook 6 Boiled Clams at the fire ahead (+5% for 90 min)"
    local XB = DR.XPBuff
    return s.note or (XB and XB.CookText and XB:CookText(s)) or ("Cook " .. tostring(s.name or "food"))
  end
  if t == "BUFF" then -- #77: "Eat Boiled Clams: +5% kill XP for 15 min" (the Use row has its button)
    return s.note or ("Use " .. tostring(s.name or "the item"))
  end
  if t == "DUNGEON" then
    -- #175: in dungeon mode for this dungeon the quests' states, live: "Gnomeregan · 2 to turn in · 2 to do · 1 to
    -- accept", "Gnomeregan · all quests done" (states, not a step counter)
    local sum = UI.DungeonSummary and UI.DungeonSummary(s)
    if sum then return tostring(s.name or "Dungeon") .. DOT .. sum end
    local nq = type(s.quests) == "table" and #s.quests or 0
    return tostring(s.name or "Dungeon") .. (nq > 0 and format("%s%d quest%s", DOT, nq, nq == 1 and "" or "s") or "")
  end
  local _, what = Nav:StepTitle(s)
  return s.note or what or ""
end

-- ahead: a step after the current one: its first open action, never "Go" (no write to Current's cache)
local function titleText(Nav, s, ahead)
  local dn = not s and UI.DungeonNow()
  if dn then return "|cffff8000[Dungeon]|r " .. tostring(dn.now.text or dn.name or "") end
  if not s then return "|cff40ff40Planning the next leg|r" end
  local t, what = Nav:StepTitle(s)
  -- #143: "[Do] [26] Retrieval for Mauren", the level and the name in the quest's difficulty colour
  if s.q then
    local name = s.name or Nav.QuestName(s.q)
    -- new #115: a chain that keeps one name over several parts says which part: "The Bloodsail Buccaneers 2/5"
    local i, n
    if Nav.ChainPart then i, n = Nav.ChainPart(s.q) end
    if i and n and n > 1 then name = tostring(name) .. format(" %d/%d", i, n) end
    -- new #115: the label is the current action's verb when there is one ("[Use] ...", "[Kill] ..."), [Do] when not
    local lbl = label(t)
    if t == "COMPLETE" and DR.Actions then
      local ok, a = pcall(ahead and DR.Actions.FirstOpen or DR.Actions.Current, s)
      local v = ok and a and UI.ACTION_LABEL[a.kind]
      if v then lbl = "|cff" .. (TYPE_COLOR.COMPLETE or "ffffff") .. "[" .. v .. "]|r" end
    end
    return lbl .. " " .. UI.QuestLabel(Nav, s.q, name, true)
  end
  if s.v6 == "killmore" and DR.Plan.KillMoreText then what = DR.Plan.KillMoreText(s) or what end -- #463
  if s.verb then return "|cff" .. TYPE_COLOR.COMPLETE .. "[" .. tostring(s.verb) .. "]|r " .. (what or "") end -- #747
  return label(t) .. " " .. (what or "")
end
titleText = UI.PosDep(titleText)

-- after (new #43): the step in the 2nd place when UI.Walk says (inside a run), false for none
local function nextText(Nav, n, after)
  local s = Nav.steps[n.step + 1]
  if Nav.NextOpen then s = Nav:NextOpen(n.step) end -- #139: not a quest handed in meanwhile
  if after ~= nil then s = after or nil end
  if not s then return "" end
  local t, what = Nav:StepTitle(s)
  local name = s.q and UI.QuestLabel(Nav, s.q, s.name or Nav.QuestName(s.q)) or what -- #143: "[26] Name"
  if not name or name == "" then name = TYPE_LABEL[t] or t end
  return format("Next: %s (%s)", name, s.verb or TYPE_LABEL[t] or t)
end

-- Errands (#40): while Live's arrow points at something other than the step, rows 2-4 describe it and this row has the
-- route step, its place and distance; title, where, what and the arrow point at one target.
local function thenText(Nav, s)
  if not s then return "" end
  local parts = { "Then: " .. titleText(Nav, s, true) }
  if Nav:InsideArea(s) then
    parts[#parts + 1] = "in the area"
  elseif Nav.HasPos(s) then
    local d = Nav.StepDistance(s)
    if d and d <= K.NEAR_YD then
      parts[#parts + 1] = "here"
    else
      parts[#parts + 1] = (placeNice(Nav, s.map, s.x, s.y, s)) -- new #132: the place by name and the minutes, no x, y
      local away = whenAhead(Nav, s)
      if away then parts[#parts + 1] = away end
    end
  end
  return table.concat(parts, DOT)
end
thenText = UI.PosDep(thenText)
UI.ThenText = thenText


-- the locals the later parts use (UI._)
UI._.WIDTH, UI._.HEIGHT, UI._.OBJECTIVE_COLOR, UI._.INNER, UI._.DOT = WIDTH, HEIGHT, OBJECTIVE_COLOR, INNER, DOT
UI._.EM, UI._.EN, UI._.TIP_ROTATE, UI._.K, UI._.ERRAND_COLOR = EM, EN, TIP_ROTATE, K, ERRAND_COLOR
UI._.TYPE_COLOR, UI._.settings, UI._.label, UI._.fmtK, UI._.npcName = TYPE_COLOR, settings, label, fmtK, npcName
UI._.questLevel, UI._.difficultyColor, UI._.cleanObjective, UI._.wayPart, UI._.distPart = questLevel, difficultyColor, cleanObjective, wayPart, distPart
UI._.placeNice, UI._.whenAhead, UI._.whereAt, UI._.whereText, UI._.sortLive = placeNice, whenAhead, whereAt, whereText, sortLive
UI._.whatText, UI._.titleText, UI._.nextText, UI._.thenText = whatText, titleText, nextText, thenText
