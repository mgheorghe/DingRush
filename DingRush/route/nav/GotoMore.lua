-- /dr goto, part 2 (#218): NPCs and hub blocks as places, the world map's cursor or pin as a place, a spot for a
-- step the data places nowhere (an item's quest, objectives with no spawns), and the goto's steps priced for a plan
-- (Goto.Ahead: the plan starts where they end, their time and XP count in it).
local _, DR = ...
local Nav, Goto = DR.Nav, DR.Goto
local abs, huge, floor = math.abs, math.huge, math.floor
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local hasPos, itemCount = Nav._.hasPos, Nav._.itemCount

local NPC_YD, HUB_YD, SPOT_YD, HUNT_YD, ZONE_YD = 20, 40, 20, 60, 150 -- arrival radii
local RANK = { npc = 1.5, hub = 0.5 } -- below a town (3), a dungeon (2); a hub below a zone (1)
-- the words for the world map's cursor (else your map pin)
Goto.PINS = { here = true, map = true, cursor = true, mouse = true, pin = true, ["map pin"] = true }

local function dbGet(db, id, field)
  if not (type(db) == "table" and db.Get and id) then return nil end
  local ok, v = pcall(db.Get, id, field)
  return ok and v or nil
end
local function herePt()
  local m, x, y = DR.Pos()
  if m and x and y then return { map = m, x = x, y = y } end
  return nil
end
local function areaUi(area)
  local Z = DR.Data and DR.Data.Questie and DR.Data.Questie("ZoneDB") or nil
  if not (Z and Z.GetUiMapIdByAreaId) then return nil end
  local ok, ui = pcall(Z.GetUiMapIdByAreaId, Z, area)
  return ok and tonumber(ui) or nil
end

-- fn({map, x, y, id}) for each spawn of the ids (NpcDB or ObjectDB)
local function eachSpawn(db, ids, fn)
  for _, id in pairs(type(ids) == "table" and ids or {}) do
    local spawns = type(id) == "number" and dbGet(db, id, "spawns")
    for area, pts in pairs(type(spawns) == "table" and spawns or {}) do
      local ui = type(pts) == "table" and areaUi(area)
      for _, p in ipairs(ui and pts or {}) do
        local x, y = tonumber(p[1]), tonumber(p[2])
        if x and y and x >= 0 and y >= 0 then
          fn({ map = ui, x = x, y = y, id = id })
        end
      end
    end
  end
end

-- The nearest spawn of the ids to ref (any one without ref or on another continent, that one is away: true), or nil
local function nearestSpawn(db, ids, ref)
  local best, bestD, any
  eachSpawn(db, ids, function(c)
    any = any or c
    local d = ref and Nav.PointDistance(ref, c)
    if d and (not bestD or d < bestD) then best, bestD = c, d end
  end)
  if any and not best then any.away = true end
  return best or any
end
Goto.NearestSpawn = nearestSpawn

-- NPCs and hub blocks as places
-- NpcDB's names, one entry per name: {name, n (Goto.Norm), ids}; made once per NpcDB
local npcIdx = {}
local function npcList()
  local DB = _G.NpcDB
  if not (type(DB) == "table" and DB.GetAllIds and DB.Get) then return {} end
  if npcIdx.db == DB then return npcIdx.list end
  local byName, list = {}, {}
  local ok, ids = pcall(DB.GetAllIds)
  for _, id in ipairs(ok and type(ids) == "table" and ids or {}) do
    local nm = dbGet(DB, id, "name")
    if type(nm) == "string" and nm ~= "" and not nm:find("^[<%[]") then
      local n = Goto.Norm(nm)
      local e = byName[n]
      if not e then
        e = { name = nm, n = n, ids = {} }
        byName[n], list[#list + 1] = e, e
      end
      e.ids[#e.ids + 1] = id
    end
  end
  npcIdx.db, npcIdx.list = DB, list
  return list
end

-- The faction's hub blocks by their first giver, the band nearest your level each: {name, map, x, y, lo, hi, npc}
local hubIdx = {}
local function hubList()
  local H = DR.Hubs
  if not (H and H.Catalogue) then return {} end
  local f = UnitFactionGroup and UnitFactionGroup("player")
  local faction = (DR.Plain and DR.Plain(f) or f) == "Horde" and "Horde" or "Alliance"
  local ok, c = pcall(H.Catalogue, faction)
  if not (ok and type(c) == "table" and type(c.blocks) == "table") then return {} end
  local level = Nav.MyLevel()
  if hubIdx.c == c and hubIdx.level == level then return hubIdx.list end
  local byNpc, list = {}, {}
  for _, b in pairs(c.blocks) do
    local q = type(b) == "table" and type(b.q) == "table" and b.q[1]
    local sb = q and dbGet(DR.Data.Quests(), q, "startedBy")
    local npc = type(sb) == "table" and type(sb[1]) == "table" and sb[1][1]
    local band = type(b.band) == "table" and b.band or {}
    local lo = tonumber(band[1]) or 1
    local hi = tonumber(band[2]) or lo
    local off = level < lo and lo - level or (level > hi and level - hi or 0)
    local e = npc and byNpc[npc]
    if npc and not (e and e.off <= off) then
      local p = nearestSpawn(_G.NpcDB, { npc }, nil)
      local giver = dbGet(_G.NpcDB, npc, "name")
      if p and type(giver) == "string" then
        local h = { name = format("%s hub, %s", DR.ZoneName(p.map), giver), map = p.map, x = p.x, y = p.y,
          lo = lo, hi = hi, npc = npc, off = off }
        if not e then list[#list + 1] = h else for k, x in ipairs(list) do if x == e then list[k] = h end end end
        byNpc[npc] = h
      end
    end
  end
  hubIdx.c, hubIdx.level, hubIdx.list = c, level, list
  return list
end

-- Goto.Places' extension: an NPC or a hub when it matches better than every town, dungeon and zone.
function Goto.MorePlaces(t, out, add)
  local top = 0
  for _, c in ipairs(out) do if c.score > top then top = c.score end end
  if top >= 3 or t == "" then return end
  local first = t:match("^%S+")
  local here = herePt()
  for _, e in ipairs(npcList()) do
    if e.n:find(first, 1, true) then
      local sc = Goto.Score(e.name, t)
      if sc > top then
        local p = nearestSpawn(_G.NpcDB, e.ids, here)
        if p then add(e.name, "npc", p.map, p.x, p.y, NPC_YD, sc, { rank = RANK.npc, npc = p.id }) end
      end
    end
  end
  for _, h in ipairs(hubList()) do
    local sc = Goto.Score(h.name, t)
    if sc > top then
      add(h.name, "hub", h.map, h.x, h.y, HUB_YD, sc, { rank = RANK.hub, npc = h.npc })
    end
  end
end

-- The world map's cursor, or your map pin
-- x, y (0-1) on map -> {map, x, y} (0-100) on the zone there (a continent's point: the zone under it), or nil, why
local function zonePoint(map, x, y)
  local CM = C_Map
  local info = CM and CM.GetMapInfo and CM.GetMapInfo(map)
  if type(info) == "table" and (tonumber(info.mapType) or 3) >= 3 then return { map = map, x = x * 100, y = y * 100 } end
  if not (CM.GetMapInfoAtPosition and CM.GetWorldPosFromMapPos and CM.GetMapPosFromWorldPos and CreateVector2D) then
    return nil, "open a zone's map"
  end
  local ok, sub = pcall(CM.GetMapInfoAtPosition, map, x, y)
  local zone = ok and type(sub) == "table" and tonumber(sub.mapID)
  if not zone or zone == map then return nil, "point at a zone" end
  local ok1, cont, world = pcall(CM.GetWorldPosFromMapPos, map, CreateVector2D(x, y))
  if not (ok1 and world) then return nil, "point at a zone" end
  local ok2, _, pos = pcall(CM.GetMapPosFromWorldPos, cont, world, zone)
  local px, py = ok2 and type(pos) == "table" and pos.x, ok2 and type(pos) == "table" and pos.y
  if ok2 and px == nil and pos and pos.GetXY then px, py = pos:GetXY() end
  if not (tonumber(px) and tonumber(py)) then return nil, "point at a zone" end
  return { map = zone, x = px * 100, y = py * 100 }
end

local function cursorPoint()
  local W = _G.WorldMapFrame
  local sc = W and W.ScrollContainer
  if not (W and W.IsShown and W:IsShown() and W.GetMapID and sc and sc.GetNormalizedCursorPosition) then return nil end
  if sc.IsMouseOver and not sc:IsMouseOver() then return nil, "the cursor is not on the map" end
  local okM, map = pcall(W.GetMapID, W)
  local okC, x, y = pcall(sc.GetNormalizedCursorPosition, sc)
  x, y = okC and tonumber(x), okC and tonumber(y)
  if not (okM and tonumber(map) and x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1) then return nil end
  return zonePoint(map, x, y)
end

local function userPin()
  local CM = C_Map
  if not (CM and CM.GetUserWaypoint) then return nil end
  local ok, w = pcall(CM.GetUserWaypoint)
  if not (ok and type(w) == "table" and w.uiMapID and w.position) then return nil end
  local x, y = w.position.x, w.position.y
  if x == nil and w.position.GetXY then x, y = w.position:GetXY() end
  if not (tonumber(x) and tonumber(y)) then return nil end
  local p, why = zonePoint(w.uiMapID, x, y)
  local own = Nav.pin -- the arrow's own pin is no place you chose
  if p and type(own) == "table" and own.map == p.map and abs((own.x or 0) - p.x) < 0.05 and abs((own.y or 0) - p.y) < 0.05 then
    return nil, "the map pin is DingRush's own: ctrl-click the map for yours"
  end
  return p, why
end

-- /dr goto here (map, cursor, pin): the world map's cursor while the map is open, else your map pin. -> def or nil, why
function Goto.PinDef()
  local p, why = cursorPoint()
  local from = "the map's cursor"
  if not p then
    local p2, why2 = userPin()
    p, why, from = p2, why or why2, "your map pin"
  end
  if not p then
    return nil, (why and (why .. "; ") or "") .. "open the world map and point at the spot (a key bound to "
      .. "'/dr goto here' works with the map open), or ctrl-click the map for a pin"
  end
  local where = format("%s %.1f, %.1f", DR.ZoneName(p.map), p.x, p.y)
  return { type = "RUN", map = p.map, x = p.x, y = p.y, radius = SPOT_YD, kind = "pin", name = where, from = from }
end

-- Where the item that starts quest q drops: every spawn NoPos chooses from (#1418)
function Goto.DropSpots(q)
  local sb, out = dbGet(DR.Data.Quests(), q, "startedBy"), {}
  local function put(c) out[#out + 1] = c end
  for _, item in ipairs(type(sb) == "table" and type(sb[3]) == "table" and sb[3] or {}) do
    eachSpawn(_G.NpcDB, dbGet(_G.ItemDB, item, "npcDrops"), put)
    if #out == 0 then eachSpawn(_G.ObjectDB, dbGet(_G.ItemDB, item, "objectDrops"), put) end
    if #out > 0 then break end
  end
  return out
end

-- Steps the data places nowhere. An ACCEPT of a quest an item starts: where the item drops (or nothing to walk to: it
-- is in your bags); drop: such a place. Else, objectives or a giver with no spawn: the quest's zone, else near its hand-in. Fills a (a
-- goto def) in place; nospot: the place is a guess.
function Goto.NoPos(a)
  local q = tonumber(a.q)
  if not q then return end
  local function note(text) a.note = a.note and (tostring(a.note) .. "; " .. text) or text end
  local here = herePt()
  if a.type == "ACCEPT" then
    local sb = dbGet(DR.Data.Quests(), q, "startedBy")
    for _, item in ipairs(type(sb) == "table" and type(sb[3]) == "table" and sb[3] or {}) do
      local iname = dbGet(_G.ItemDB, item, "name") or ("item " .. tostring(item))
      if (tonumber(itemCount and itemCount(item)) or 0) > 0 then
        note(format("%s in your bags starts it", tostring(iname)))
        return
      end
      local p = nearestSpawn(_G.NpcDB, dbGet(_G.ItemDB, item, "npcDrops"), here)
      local src = p and dbGet(_G.NpcDB, p.id, "name")
      if not p then
        p = nearestSpawn(_G.ObjectDB, dbGet(_G.ItemDB, item, "objectDrops"), here)
        src = p and dbGet(_G.ObjectDB, p.id, "name")
      end
      if p then
        a.map, a.x, a.y, a.radius, a.away, a.drop = p.map, p.x, p.y, HUNT_YD, p.away, true
        note(format("%s starts it: it drops from %s", tostring(iname), tostring(src or "here")))
        return
      end
    end
  end
  if a.type == "TURNIN" then return end -- (the ad-hoc step finds its NPC: Nav.AppendAdhoc)
  local zone = tonumber(dbGet(DR.Data.Quests(), q, "zoneOrSort"))
  local ui = zone and zone > 0 and areaUi(zone)
  if ui then
    a.map, a.x, a.y, a.radius, a.nospot = ui, 50, 50, ZONE_YD, true
    note(format("no spot known: somewhere in %s", DR.ZoneName(ui)))
    return
  end
  local t = Nav.QuestieTurnin and Nav.QuestieTurnin(q)
  if t and hasPos(t) then
    a.map, a.x, a.y, a.radius, a.nospot = t.map, t.x, t.y, HUNT_YD, true
    note("no spot known: near its hand-in")
  end
end

-- The goto's steps in a plan
-- The goto's steps not done yet, in order (copies without the tag), or nil
local function pending()
  local R = type(DingRushLog) == "table" and DingRushLog.lpGoto
  if not (type(R) == "table" and type(R.defs) == "table") then return nil end
  if Goto.Expired(R) then return nil end
  local out = {}
  for _, a in ipairs(R.defs) do
    if not a.done then
      local s = {}
      for k, v in pairs(a) do s[k] = v end
      s.lpGoto = nil
      if not Nav:Satisfied(s, false, nil) then out[#out + 1] = s end
    end
  end
  return #out > 0 and out or nil
end

-- A plan made from `here` comes after the goto's steps: {pos = where the last placed one is (nil: none placed), sec
-- (their legs and work from here, priced as the road ahead prices steps), xp (their hand-ins), n}, or nil.
-- (No pcall: a plan's coroutine may yield inside the travel prices.)
function Goto.Ahead(here)
  local list = pending()
  if not list then return nil end
  local pos
  for k = #list, 1, -1 do
    local s = list[k]
    if hasPos(s) then pos = { map = s.map, x = s.x, y = s.y } break end
  end
  local sec, xp = 0, 0
  local RP = DR.Replan
  if RP and RP.PlanItems and RP.Score then
    local items = RP.PlanItems({ version = 1, quests = {} }, list)
    for _, it in ipairs(items) do
      if it.rank == 3 and it.q and Nav.QuestValueXP then it.x = tonumber(Nav:QuestValueXP(it.q)) or 0 end
    end
    local _, T, _, _, XP = RP:Score(items, { from = here, level = Nav.MyLevel(), xpLeft = huge, lam = 1, tc = {} })
    sec, xp = tonumber(T) or 0, tonumber(XP) or 0
  end
  return { pos = pos, sec = floor(sec + 0.5), xp = floor(xp + 0.5), n = #list }
end

-- #839: a kill objective on an NPC friendly to you that speaks (gossip or quest flags) is talk credit
local TALK_FLAGS = 3 -- npcFlags: gossip 1, quest giver 2
function Goto.Talkable(npc)
  local fr = dbGet(_G.NpcDB, npc, "friendlyToFaction")
  local f = UnitFactionGroup and UnitFactionGroup("player")
  if not (type(fr) == "string" and fr:find(f == "Horde" and "H" or "A", 1, true)) then return false end
  local fl = floor(tonumber(dbGet(_G.NpcDB, npc, "npcFlags")) or 0)
  return fl % (TALK_FLAGS + 1) ~= 0
end
-- Quest q's talk: its objectives are only kill credit on talkable NPCs -> {npc, name, map, x, y} (nearest ref) or nil
function Goto.Talk(q, ref)
  local objs = dbGet(DR.Data.Quests(), tonumber(q), "objectives")
  if type(objs) ~= "table" or type(objs[1]) ~= "table" or not objs[1][1] then return nil end
  for k = 2, 6 do if type(objs[k]) == "table" and next(objs[k]) then return nil end end
  local ids = {}
  for _, e in ipairs(objs[1]) do
    local id = type(e) == "table" and tonumber(e[1])
    if not (id and Goto.Talkable(id)) then return nil end
    ids[#ids + 1] = id
  end
  local p = nearestSpawn(_G.NpcDB, ids, ref or herePt())
  if not p then return nil end
  return { npc = p.id, name = dbGet(_G.NpcDB, p.id, "name"), map = p.map, x = p.x, y = p.y }
end

-- #839: quest q's one objective is an item from ore nodes (" Vein", " Deposit"), had without the quest: {item, n} or
-- nil. Narrow on purpose: a mob's or chest's drop may be quest-only loot, which the data doesn't say.
function Goto.PreGather(q)
  local objs = dbGet(DR.Data.Quests(), tonumber(q), "objectives")
  local items = type(objs) == "table" and objs[3]
  if not (type(items) == "table" and #items == 1 and type(items[1]) == "table") then return nil end
  for k = 1, 6 do if k ~= 3 and type(objs[k]) == "table" and next(objs[k]) then return nil end end
  local item = tonumber(items[1][1])
  local from = item and dbGet(_G.ItemDB, item, "objectDrops")
  if type(from) ~= "table" or not from[1] then return nil end
  for _, id in ipairs(from) do
    local n = dbGet(_G.ObjectDB, id, "name")
    if not (type(n) == "string" and (n:find(" Vein$") or n:find(" Deposit$"))) then return nil end
  end
  local oc = dbGet(DR.Data.Quests(), tonumber(q), "objCounts")
  local n = type(oc) == "table" and type(oc[3]) == "table" and tonumber(oc[3][item])
  if not n then
    local txt = dbGet(DR.Data.Quests(), tonumber(q), "objectivesText")
    n = tonumber(tostring(type(txt) == "table" and txt[1] or txt or ""):match("(%d+)"))
  end
  return { item = item, n = n and n >= 1 and n or 1 }
end
