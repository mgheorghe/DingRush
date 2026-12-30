-- DingRush caves: a target inside a cave can't be reached by walking at the arrow, so the arrow leads to the entrance.
-- One door per reviewed cave (mouth, mr, pts: Get); SpotCave, PointCave and TravelVia go through it. A target is inside
-- only when its own spot is among the cave's inside spawns, never by a circle.
local _, DR = ...
local Caves = {}
DR.Caves = Caves

local floor, lower, format = math.floor, string.lower, string.format

local K = {
  MAX_PTS = 4,  -- entrances kept per cave
  MERGE_YD = 25,  -- a crossing this close to a kept one is the same entrance
  NEAR_TARGET_YD = 300,  -- the arrow is redirected only this close to the target
  ENTRANCE_NEAR_YD = 300,  -- an entrance farther than this from the target belongs to another cave
  SEED_NEAR_YD = 2500,  -- a reviewed entrance leads the arrow from this far (on the target's map)
  SEED_REACH = 50,  -- a spot within the cave's reach mr + this of its mouth can be inside it (the prices)
  SPOT_YD = 40,  -- #318: a target's spot this close to one of the cave's inside spawns is inside
  ENTER_YD = 18,  -- the entrance's circle: where you leave it says in or out
  LEAVE_YD = 100,  -- farther than the reach + this from every entrance: out
  WIDE_YD = 300,  -- #1300: a cave that reaches farther than this from its doors: indoors is in it only ...
  PART_YD = 120,  -- ... this close to one of its inside spawns (a house over a long tunnel is not)
  WIND = 1.3,  -- inside: the straight line x this (CaveData.wind)
}
Caves.K = K
-- #134, the reviewed caves (CaveData.lua)

-- the words of a cave place name (lower case)
Caves.WORDS = { den = true, cave = true, mine = true, burrow = true, grotto = true, hollow = true,
  barrow = true, cavern = true, tunnel = true }
local PREPS = { ["in"] = true, inside = true, into = true, within = true, from = true }

-- Reviewed cave subzones of the usual leveling zones, names as the game spells them (RareScanner's
-- AreaToUIMapID tables list every one but Frostmane Hovel). Names only: an entrance is learned in
-- play, never typed in here.
Caves.SEED = { "grizzled den", "fargodeep mine", "jasperlode mine", "gold coast quarry", "jangolode mine",
  "echo ridge mine", "frostmane hold", "frostmane hovel", "skull rock" }
local SEED = {}
for _, k in ipairs(Caves.SEED) do SEED[k] = true end

-- "The Grizzled Den" and "Grizzled Den" are one cave
function Caves.Key(name)
  if type(name) ~= "string" then return nil end
  local k = lower(name):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " "):gsub("^the ", "")
  return k ~= "" and k or nil
end

local function db()
  local d = DingRushDB
  if type(d) ~= "table" then return nil end
  if type(d.caves) ~= "table" then d.caves = {} end
  return d.caves
end

-- #134: the reviewed caves (CaveData.lua, tools/caves.py: the mouths from the client terrain, checked in play), with
-- who lives inside and the quests done inside. Frosthowl (98326) lives deep in the Grizzled Den and its quest text
-- names no cave: CaveData.quests knows it. Other caves are learned in play.
local function data()
  local d = DR.CaveData
  return type(d) == "table" and d or nil
end

-- #318: the reviewed cave of key with its mouth ({ name, map, mouth = { {x, y} }, mr, c, pts }), on map when one is
-- given; nil when none. The arrow, the where row, the tip, the map and the prices (#321) use it.
function Caves.Get(key, map)
  local d = data()
  local c = d and type(d.caves) == "table" and key and d.caves[key]
  if type(c) ~= "table" or type(c.mouth) ~= "table" or not c.mouth[1] then return nil end
  if map and c.map ~= map then return nil end
  return c
end

-- #318: is map, x, y inside cave c: within SPOT_YD of one of its inside spawns (c.pts, flat x, y)? The last answer
-- is kept: the arrow asks for the same spot every tick.
local lastSpot = {}
local function spotIn(c, map, x, y)
  if not (map == c.map and x and y and type(c.pts) == "table") then return false end
  local last = lastSpot
  if last.c == c and last.x == x and last.y == y then return last.v end
  local G, pts, lim, v = DR.Geo, c.pts, K.SPOT_YD, false
  if G and G.Dist then
    for i = 1, #pts - 1, 2 do
      local d = G.Dist(map, x, y, map, pts[i], pts[i + 1])
      if d and d <= lim then v = true break end
    end
  end
  last.c, last.x, last.y, last.v = c, x, y, v
  return v
end

-- #1300: is map, x, y within yd of an inside spawn of c?
local function nearPart(c, map, x, y, yd)
  local pts = c.pts
  if type(pts) ~= "table" or not pts[1] then return true end
  for i = 1, #pts - 1, 2 do
    local d = DR.Geo.Dist(map, x, y, map, pts[i], pts[i + 1])
    if d and d <= yd then return true end
  end
  return false
end

-- The cave key quest q's objectives are done in (CaveData.quests), or nil. A quest in several caves (CaveData.multi,
-- #320) names one only for a spot (map, x, y) among that cave's inside spawns.
function Caves.QuestCave(q, map, x, y)
  local d, n = data(), tonumber(q) or 0
  local k = d and type(d.quests) == "table" and d.quests[n]
  if type(k) == "string" then return k end
  local m = d and type(d.multi) == "table" and d.multi[n]
  if type(m) == "table" and map and x and y then
    for _, key in ipairs(m) do
      local c = Caves.Get(key, map)
      if c and spotIn(c, map, x, y) then return key end
    end
  end
  return nil
end

local function entPt(c, e) return { map = c.map, x = e[1], y = e[2] } end

local function pdist(a, b)
  local Nav = DR.Nav
  if not (Nav and Nav.PointDistance and a and b) then return nil end
  local ok, d = pcall(Nav.PointDistance, a, b)
  return ok and tonumber(d) or nil
end

-- yards between two spots (map, x, y in percent) with no table made: the caves tick runs every second (#818)
local function ydist(m1, x1, y1, m2, x2, y2)
  local G = DR.Geo
  if not (G and G.Dist) then return nil end
  local ok, d = pcall(G.Dist, m1, x1, y1, m2, x2, y2)
  return ok and tonumber(d) or nil
end

-- The yards from map, x, y to the nearest mouth of reviewed cave c, and that mouth.
local function nearestEnt(c, map, x, y)
  local best, bestD
  for _, e in ipairs(c.mouth) do
    local d = ydist(c.map, e[1], e[2], map, x, y)
    if d and (not bestD or d < bestD) then best, bestD = e, d end
  end
  return bestD, best
end

-- Can the spot p (map, x, y) be inside reviewed cave c: on its map, within its reach of a mouth?
local function nearSeed(c, p)
  if not (type(p) == "table" and p.map == c.map and p.x and p.y) then return false end
  local d = nearestEnt(c, p.map, p.x, p.y)
  return d ~= nil and d <= (tonumber(c.mr) or 200) + K.SEED_REACH
end

-- The reviewed cave a place is inside for the prices (its key) or nil: a step's or spot's caveKey, a COMPLETE
-- step's quest (CaveData.quests; multi by the spot), the NPC or object of a turn-in or accept (CaveData.npcs /
-- objects); only when the spot is within the cave's reach. Cached per table (steps and spots live with the plan).
local pointCache = setmetatable({}, { __mode = "k" })
function Caves.PointCave(p)
  if type(p) ~= "table" then return nil end
  local hit = pointCache[p]
  if hit ~= nil then return hit or nil end
  local d = data()
  local key = type(p.caveKey) == "string" and p.caveKey or nil
  if not key and p.type == "COMPLETE" and p.q and not p.explore then key = Caves.QuestCave(p.q, p.map, p.x, p.y) end
  if not key and d and (p.type == "TURNIN" or p.type == "ACCEPT") then
    key = (p.npc and type(d.npcs) == "table" and d.npcs[p.npc])
      or (p.object and type(d.objects) == "table" and d.objects[p.object]) or nil
  end
  local c = key and Caves.Get(key, p.map)
  if not (c and nearSeed(c, p)) then key = nil end
  pointCache[p] = key or false
  return key
end

-- #318: the arrow's PointCave: the same place keys, but the cave needs a mouth and the spot must be among its inside
-- spawns (an explore point too). Cached per table.
local spotCache = setmetatable({}, { __mode = "k" })
function Caves.SpotCave(p)
  if type(p) ~= "table" then return nil end
  local hit = spotCache[p]
  if hit ~= nil then return hit or nil end
  local d = data()
  local key = type(p.caveKey) == "string" and p.caveKey or nil
  if not key and p.type == "COMPLETE" and p.q then key = Caves.QuestCave(p.q, p.map, p.x, p.y) end
  if not key and d and (p.type == "TURNIN" or p.type == "ACCEPT") then
    key = (p.npc and type(d.npcs) == "table" and d.npcs[p.npc])
      or (p.object and type(d.objects) == "table" and d.objects[p.object]) or nil
  end
  local c = key and Caves.Get(key, p.map)
  if not (c and spotIn(c, p.map, p.x, p.y)) then key = nil end
  spotCache[p] = key or false
  return key
end

-- #1316: a door past the edge of its cave's map (Timbermaw Hold's Moonglade door on Felwood's) on the map of the same
-- cave's next part that shows it, the most central one; p when none does
local function onMap(c, p)
  if p.x >= 0 and p.x <= 100 and p.y >= 0 and p.y <= 100 then return p end
  local best, bestD
  for _, o in pairs(data().caves) do
    if o.name == c.name and o.map ~= p.map then
      local x, y = DR.Geo.Project(p.map, p.x, p.y, o.map)
      local d = x and y and math.max(math.abs(x - 0.5), math.abs(y - 0.5))
      if d and d <= 0.5 and (not bestD or d < bestD) then best, bestD = { map = o.map, x = x * 100, y = y * 100 }, d end
    end
  end
  return best or p
end

-- The mouth of reviewed cave key on the way a -> b (the least sum of straight lines): { map, x, y } or nil.
function Caves.EntranceOn(key, a, b)
  local c = Caves.Get(key)
  if not c then return nil end
  local best, bestD
  for _, e in ipairs(c.mouth) do
    local p = entPt(c, e)
    local da, db_ = a and pdist(a, p), b and pdist(p, b)
    local d = (da or 0) + (db_ or 0)
    if not bestD or d < bestD then best, bestD = p, d end
  end
  return best and onMap(c, best)
end

-- Seconds a -> b when a reviewed cave is at either end and not both: legs go by its mouth; base(p, q) prices the open air,
-- the inside is the straight line x wind x secPerYd. nil when no reviewed cave is involved. Same pricing as tools/caves.py.
function Caves.TravelVia(a, b, base, secPerYd)
  local ca, cb = Caves.PointCave(a), Caves.PointCave(b)
  if ca == cb then return nil end
  local W = DR.Ways -- #1220: from the cave to a ledge its rune leads to (or back) no mouth is passed: the travel net's price
  if W and W.InCave(a, b) then return nil end
  local wind = tonumber((data() or {}).wind) or K.WIND
  local sec, from = 0, a
  if ca then
    local e = Caves.EntranceOn(ca, a, b)
    if not e then return nil end
    sec = sec + (pdist(a, e) or 0) * wind * secPerYd
    from = e
  end
  if cb then
    local e = Caves.EntranceOn(cb, from, b)
    if not e then return nil end
    return sec + base(from, e) + (pdist(e, b) or 0) * wind * secPerYd
  end
  return sec + base(from, b)
end

-- A subzone name that is a cave: ends in a cave word, is on the reviewed list or was learned.
function Caves.IsCaveName(name)
  local k = Caves.Key(name)
  if not k then return false end
  local last = k:match("([%a']+)$")
  if (last and Caves.WORDS[last]) or SEED[k] or Caves.Get(k) then return true end
  local d = db()
  return d ~= nil and type(d[k]) == "table"
end

-- The cave a text names: "Find Mountaineer Cornelius in the Grizzled Den for ..." -> "Grizzled Den".
-- A name needs a capitalised word before the cave word and one of in / inside / into / within /
-- from (and "the") before the name, so "dig a tunnel" or a lone "Cave" are not caves.
function Caves.NameIn(text)
  if type(text) ~= "string" or text == "" then return nil end
  local words = {}
  for w in text:gmatch("[%w'%-\128-\255]+") do words[#words + 1] = w end
  for i = 3, #words do
    local w = words[i]
    if Caves.WORDS[lower(w)] and w:find("^%u") then
      local j = i - 1
      while j >= 1 and i - j <= 4 and words[j]:find("^%u") do j = j - 1 end
      local first = j + 1
      if first < i then
        local p = j
        if words[p] and lower(words[p]) == "the" then p = p - 1 end
        -- "From The Grizzled Den": the run starts with a capitalised "The"
        if lower(words[first]) == "the" and first + 1 < i then first, p = first + 1, first - 1 end
        local lw = words[p] and lower(words[p])
        if lw and PREPS[lw] then
          local name = {}
          for k = first, i do name[#name + 1] = words[k] end
          return table.concat(name, " ")
        end
      end
    end
  end
  return nil
end

-- The quest's objective text lines: the log first, then QuestieDB's.
local function questTexts(q)
  local out = {}
  if C_QuestLog and C_QuestLog.GetQuestObjectives then
    local ok, objs = pcall(C_QuestLog.GetQuestObjectives, q)
    if ok and type(objs) == "table" then
      for _, o in ipairs(objs) do
        local t = type(o) == "table" and DR.Plain(o.text)
        if type(t) == "string" and t ~= "" then out[#out + 1] = t end
      end
    end
  end
  local QD = DR.Data.Quests()
  if type(QD) == "table" and type(QD.Get) == "function" then
    local ok, t = pcall(QD.Get, q, "objectivesText")
    if ok and type(t) == "table" then
      for _, v in ipairs(t) do if type(v) == "string" then out[#out + 1] = v end end
    end
  end
  return out
end

-- { name, key, why, q } when quest q's target is in a cave, { deep = true, q } when underground in no known cave, else nil.
-- why, the first that hits: "data" (CaveData), "offline" (tips.py), "text" (Caves.NameIn), "subzone" (Nav.SubzoneAt, only for
-- a quest known to be underground). Never a DUNGEON step.
function Caves:ForQuest(Nav, q, s, map, x, y)
  q = tonumber(q)
  if not q then return nil end
  if type(s) == "table" and s.type == "DUNGEON" then return nil end
  local name, why
  -- #134, #318: the reviewed data first: the step's own place (its caveKey, a turn-in NPC inside), else the quest's
  -- objectives, but only where its work is done (a COMPLETE step or an errand) and only when the spot itself is among
  -- the cave's inside spawns
  local mine = type(s) == "table" and tonumber(s.q) == q
  local key = mine and Caves.SpotCave(s) or nil
  if not key and not (mine and s.type ~= "COMPLETE") then
    local k = Caves.QuestCave(q, map, x, y)
    local c = k and Caves.Get(k, map)
    if c and spotIn(c, map, x, y) then key = k end
  end
  if key then
    local c = Caves.Get(key)
    if c then return { name = c.name, key = key, why = "data", q = q } end
  end
  if type(s) == "table" and s.q == q and type(s.tipCave) == "string" then name, why = s.tipCave, "offline" end
  if not name then
    local r = Nav and Nav.route
    local h = r and type(r.howTips) == "table" and r.howTips[q]
    if type(h) == "table" and type(h.cave) == "string" then name, why = h.cave, "offline" end
  end
  if not name then
    self.textCave = self.textCave or {}
    local cached = self.textCave[q]
    if cached == nil then
      local texts = questTexts(q)
      cached = false
      for _, t in ipairs(texts) do
        local n = Caves.NameIn(t)
        if n then cached = n break end
      end
      -- no text yet (the log hasn't loaded): ask again next time
      if cached or #texts > 0 then self.textCave[q] = cached end
    end
    if cached then name, why = cached, "text" end
  end
  -- #318: the learned subzone cells are flat: a cave's subzone also covers the valley before its mouth and the ridge
  -- above it, so the cell names a cave only for a quest known to be underground (CaveData.deep)
  local d = data()
  local deep = d and type(d.deep) == "table" and d.deep[q] or false
  if not name and deep and map and x and y and Nav and Nav.SubzoneAt then
    local sub = Nav.SubzoneAt(map, x, y)
    if sub and Caves.IsCaveName(sub) then name, why = sub, "subzone" end
  end
  key = Caves.Key(name)
  -- a reviewed cave on this map was decided above by the spot: a name from the text or the tips does not overrule it
  if key and Caves.Get(key, map) then key = nil end
  if not key then return deep and { deep = true, q = q, why = "deep" } or nil end
  return { name = name, key = key, why = why, q = q }
end

local function indoors()
  if not IsIndoors then return nil end
  local ok, v = pcall(IsIndoors)
  if not ok then return nil end
  v = DR.Plain(v)
  if v == nil then return nil end
  return v and true or false
end

-- #134: in or out of reviewed cave key on its map (nil elsewhere: the subzone decides; a reviewed cave's can't, the
-- Grizzled Den's covers the valley in front of it). Where you leave the mouth's circle (ENTER_YD) says it: on the
-- side of the cave's middle (c) you are in. IsIndoors() within its reach says in; outdoors, once seen indoors, out.
Caves.track = Caves.track or {}
function Caves:Track(key, pm, px, py) -- pm, px, py: the tick's position read; no table is made (#818)
  if not pm then pm, px, py = DR.Pos() end
  local c = Caves.Get(key, pm)
  if not (c and px and py) then return nil end
  local st = self.track[key]
  if not st then st = {}; self.track[key] = st end
  local dEnt, e = nearestEnt(c, pm, px, py)
  if not dEnt then return st.inside or false end
  local ind = indoors()
  local mx, my
  if type(c.c) == "table" and c.c[1] then mx, my = c.c[1], c.c[2] end
  if ind then st.seenIndoors = true end
  if dEnt <= K.ENTER_YD then
    st.at = e
  else
    if st.at and mx then
      -- you left the mouth's circle: on the cave's side (nearer its middle than the mouth is) you are in
      local dm, em = ydist(pm, px, py, c.map, mx, my), ydist(c.map, st.at[1], st.at[2], c.map, mx, my)
      if dm and em then st.inside = dm < em end
    end
    st.at = nil
    local reach = tonumber(c.mr) or 200
    if ind == true and dEnt <= reach and (st.inside or reach <= K.WIDE_YD or nearPart(c, pm, px, py, K.PART_YD)) then
      local dm = mx and ydist(pm, px, py, c.map, mx, my)
      if not mx or (dm and dm < dEnt) then st.inside = true end
    elseif ind == false and st.seenIndoors then
      st.inside = false
    end
    if dEnt > reach + K.LEAVE_YD then st.inside = false end
  end
  return st.inside or false
end

-- A rune took you into or out of cave key (DR.Ways): no mouth was passed.
function Caves.SetInside(key, inside)
  local st = Caves.track[key]
  if not st then st = {}; Caves.track[key] = st end
  st.inside, st.at = inside and true or false, nil
end

-- Is the player inside this cave? A reviewed one on your map: Caves:Track; else your subzone is the cave.
function Caves.Inside(key)
  local t = Caves:Track(key)
  if t ~= nil then return t end
  local sub = GetSubZoneText and DR.Plain(GetSubZoneText())
  return type(sub) == "string" and Caves.Key(sub) == key
end

-- The reviewed cave you are in (its key), or nil.
function Caves:PlayerCave()
  local pm = DR.Pos()
  local d = data()
  if not (pm and d and type(d.caves) == "table") then return nil end
  for key, c in pairs(d.caves) do
    if type(c) == "table" and c.map == pm and Caves.Get(key) and self:Track(key) then return key end
  end
  return nil
end

-- The kept entrance of cave key nearest to the player and within ENTRANCE_NEAR_YD of the target:
-- { map, x, y } or nil.
function Caves:Entrance(Nav, key, tmap, tx, ty)
  if not key then return nil end
  -- #134, #318: a reviewed mouth first: the one on your way (you, mouth, target: the least sum)
  if Caves.Get(key, tmap) then
    local pm, px, py = DR.Pos()
    local e = Caves.EntranceOn(key, (pm and px and py) and { map = pm, x = px, y = py } or nil, { map = tmap, x = tx, y = ty })
    if e then return { map = e.map, x = e.x, y = e.y, seeded = true } end
  end
  local d = db()
  local c = d and d[key]
  if type(c) ~= "table" or type(c.pts) ~= "table" then return nil end
  local best, bestD
  for _, p in ipairs(c.pts) do
    if type(p) == "table" and p.map and p.x and p.y then
      local near = Nav.PointDistance({ map = tmap, x = tx, y = ty }, p)
      if near and near <= K.ENTRANCE_NEAR_YD then
        local dist = Nav.Vector(p.map, p.x, p.y) or 0
        if not bestD or dist < bestD then best, bestD = p, dist end
      end
    end
  end
  return best and { map = best.map, x = best.x, y = best.y } or nil
end

-- The target and its quest: the arrow's live errand (its own quest) or the COMPLETE step.
local function targetOf(s, base)
  if type(base) == "table" and base.live then
    local q = tonumber(base.q)
    if q and base.map and base.x and base.y then return q, base.map, base.x, base.y end
    return nil
  end
  if type(s) == "table" and s.type == "COMPLETE" and s.q and s.map and s.x and s.y then
    return tonumber(s.q), s.map, s.x, s.y
  end
  -- #134: a turn-in or an accept at an NPC or object that lives inside a reviewed cave
  if type(s) == "table" and (s.type == "TURNIN" or s.type == "ACCEPT") and s.q and s.map and s.x and s.y
    and Caves.SpotCave(s) then
    return tonumber(s.q), s.map, s.x, s.y
  end
  return nil
end

-- What the player is up against now: { name, key, entrance?, q, map, x, y } while the target of the arrow's step is
-- in a cave you aren't in (and within NEAR_TARGET_YD of it), { deep = true, q, map, x, y } while it is underground in
-- no known cave and you are outdoors (#318), else nil.
function Caves:State(Nav, s, base)
  local q, map, x, y = targetOf(s, base)
  if not q then return nil end
  local info = self:ForQuest(Nav, q, s, map, x, y)
  if not info then return nil end
  if info.deep then
    if indoors() then return nil end -- (in a cave already, or a building: the target may be right here)
  elseif Caves.Inside(info.key) then
    return nil
  end
  -- (from the next zone only by a cave with several doors, one of which may be there: Timbermaw Hold)
  local seed = info.key and Caves.Get(info.key, map)
  if DR.Pos() ~= map and not (seed and seed.mouth[2]) then return nil end
  local d = Nav.Vector(map, x, y)
  if not d or d > (seed and K.SEED_NEAR_YD or K.NEAR_TARGET_YD) then return nil end
  info.map, info.x, info.y = map, x, y
  info.entrance = self:Entrance(Nav, info.key, map, x, y)
  return info
end

-- "the Grizzled Den", but "Vulgara's Lair": a name with an owner takes no article
function Caves.The(nm) return (nm:find("^[Tt]he ") or nm:find("'s ")) and nm or "the " .. nm end

local function shortName(name) return (tostring(name or "a cave"):gsub("^[Tt]he ", "")) end

-- "42.2, 53.2"
local function spotText(p) return format("%.1f, %.1f", p.x, p.y) end

-- #134: you are in a reviewed cave and the arrow's target is not in it: the way out first (#318: by its mouth).
function Caves:Exit(Nav, base)
  if type(base) ~= "table" or not (base.map and base.x and base.y) then return nil end
  local here = self:PlayerCave()
  local c = here and Caves.Get(here)
  if not c then return nil end
  -- where the target is: its own place, the step it points at (same spot), or a live errand's quest
  local key = Caves.SpotCave(base)
  local s = Nav:Current()
  if not key and type(s) == "table" and s.map == base.map and s.x == base.x and s.y == base.y then
    key = Caves.SpotCave(s)
  end
  if not key and base.live and base.q then
    local info = self:ForQuest(Nav, base.q, nil, base.map, base.x, base.y)
    key = info and info.key
  end
  if key == here then return nil end
  -- #1300: a dungeon's door in this cave, or a place in it that is no quest's (a vendor, a trainer): no way out first
  local at = type(s) == "table" and s.map == base.map and s.x == base.x and s.y == base.y and s or base
  if at.type == "DUNGEON" and nearSeed(c, base) then return nil end
  if not (base.q or at.q) and spotIn(c, base.map, base.x, base.y) then return nil end
  local pm, px, py = DR.Pos()
  local e = Caves.EntranceOn(here, { map = pm, x = px, y = py }, base)
  if not e then return nil end
  return { map = e.map, x = e.x, y = e.y, q = base.q, title = "Leave " .. shortName(c.name), cave = c.name,
    caveExit = true }
end

-- Nav:ArrowTarget's last word: the entrance while it is known and you are outside, the way out (Caves:Exit) while
-- you are in a reviewed cave the target is not in, else the base target marked cave = name (no bare distance;
-- caveUnknown: underground, no cave known, #318).
function Caves:Redirect(Nav, base)
  local st = self:State(Nav, Nav:Current(), base)
  if not st then return self:Exit(Nav, base) or base end
  if st.entrance then
    return { map = st.entrance.map, x = st.entrance.x, y = st.entrance.y, q = st.q,
      title = "Enter " .. shortName(st.name), cave = st.name, caveEntrance = true }
  end
  if type(base) ~= "table" then return base end
  local copy = {}
  for k, v in pairs(base) do copy[k] = v end
  copy.cave, copy.q, copy.caveUnknown = st.name or "a cave", copy.q or st.q, st.deep or nil
  return copy
end

-- #318: the where row of a target underground in no known cave
Caves.UNKNOWN = "Inside a cave, entrance not known"

-- The where row: { kind = "entrance", text = "Grizzled Den entrance", map, x, y } (the window adds the
-- distance), { kind = "find", text = "Grizzled Den (cave)" } (no yards: the target is under the
-- ground), or nil.
function Caves:Where(Nav)
  local t = Nav.arrow
  if type(t) ~= "table" or not t.cave then
    -- no arrow of ours (inside the step's area there is none): the step's own cave, no entrance known
    local st = self:State(Nav, Nav:Current(), type(t) == "table" and t.live and t or nil)
    if st and not st.entrance then
      return { kind = "find", text = st.deep and Caves.UNKNOWN or (shortName(st.name) .. " (cave)") }
    end
    return nil
  end
  -- #134: "Enter Grizzled Den (42.2, 53.2)", "Leave Grizzled Den (42.2, 53.2)": the window adds the distance
  if t.caveEntrance or t.caveExit then
    return { kind = "entrance", text = (t.caveExit and "Leave " or "Enter ") .. shortName(t.cave) .. " (" .. spotText(t) .. ")",
      map = t.map, x = t.x, y = t.y }
  end
  if t.caveUnknown then return { kind = "find", text = Caves.UNKNOWN } end
  return { kind = "find", text = shortName(t.cave) .. " (cave)" }
end

-- The tip of quest q: "Inside the Grizzled Den (cave): go in by the entrance" or, with no entrance
-- learned, "... find the entrance"; nil when there is no cave, you are inside or the target is far.
function Caves:Tip(Nav, s, q)
  q = tonumber(q)
  local arrow = Nav.arrow
  if type(arrow) == "table" and arrow.wayLink then return nil end -- #1220: the way's own hint says it
  local st
  if type(arrow) == "table" and arrow.cave and tonumber(arrow.q) == q then
    -- the arrow already knows (Redirect): its entrance, or the cave it could not find one for
    if arrow.caveExit then return nil end
    if arrow.caveUnknown then
      if indoors() then return nil end
    elseif Caves.Inside(Caves.Key(arrow.cave)) then
      return nil
    end
    st = { name = arrow.cave, entrance = arrow.caveEntrance and { x = arrow.x, y = arrow.y } or nil,
      deep = arrow.caveUnknown }
  else
    local base = type(arrow) == "table" and arrow.live and arrow or nil
    if base and tonumber(base.q) ~= q then return nil end
    if not base and not (type(s) == "table" and s.type == "COMPLETE" and tonumber(s.q) == q) then return nil end
    st = self:State(Nav, s, base)
  end
  if not st then return nil end
  if st.deep then
    -- #318: underground, and no cave with a known mouth around it
    local line = "Inside a cave: entrance not known"
    return { plain = line, entrance = false, tips = { line, "The target is underground and DingRush knows no way in"
      .. " yet: look for a cave mouth near it, the arrow points at the target through the rock" } }
  end
  local nm = tostring(st.name)
  local line = "Inside " .. Caves.The(nm) .. " (cave): "
    .. (st.entrance and "go in by the entrance" or "find the entrance")
  local ent = type(st.entrance) == "table" and st.entrance.x and st.entrance.y and st.entrance or nil
  local more = st.entrance and ("The target is underground: the arrow leads to the entrance"
    .. (ent and (" (" .. spotText(ent) .. ")") or "") .. " until you are inside")
    or ("No entrance of " .. nm .. " is known yet: DingRush keeps the spot when you walk in")
  return { plain = line, name = nm, entrance = st.entrance ~= nil, tips = { line, more } }
end

-- Keep the spot where you crossed into a cave subzone: DingRushDB.caves[key] = { name, pts = { {map, x, y, n} } },
-- up to MAX_PTS per cave, merged within MERGE_YD; the Recorder's "sz" records carry the same spot for the planner.
-- No installed addon (Naowh, Questie, Leatrix Maps, RareScanner) has cave entrances, only dungeon doors.
function Caves.Learn(name, map, x, y)
  local key = Caves.Key(name)
  local d = db()
  if not (key and d and map and x and y) then return false end
  local c = d[key]
  if type(c) ~= "table" then c = { name = name, pts = {} }; d[key] = c end
  if type(c.pts) ~= "table" then c.pts = {} end
  local Nav = DR.Nav
  for _, p in ipairs(c.pts) do
    local dd = p.map == map and Nav and Nav.PointDistance and Nav.PointDistance(p, { map = map, x = x, y = y })
    if dd and dd <= K.MERGE_YD then p.n = (p.n or 1) + 1 return true end
  end
  if #c.pts >= K.MAX_PTS then return false end
  c.pts[#c.pts + 1] = { map = map, x = floor(x * 100 + 0.5) / 100, y = floor(y * 100 + 0.5) / 100, n = 1 }
  return true
end

local lastSub
local function onZone(event)
  local sub = GetSubZoneText and DR.Plain(GetSubZoneText())
  if type(sub) ~= "string" then return end
  local prev = lastSub
  lastSub = sub
  if event == "PLAYER_ENTERING_WORLD" or prev == nil or sub == "" then return end
  if Caves.Key(sub) == Caves.Key(prev) or not Caves.IsCaveName(sub) or Caves.IsCaveName(prev) then return end
  local map, x, y = DR.Pos()
  -- #134: a reviewed cave has its entrance; a subzone line crossed outdoors is no cave's mouth (the Grizzled Den's
  -- is out in the snow, 150 yd from it)
  local k = Caves.Key(sub)
  if Caves.Get(k, map) or indoors() == false then return end
  if map and x and y then Caves.Learn(sub, map, x, y) end
end
for _, ev in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" }) do
  DR:On(ev, DR.Safe("caves zone", function() onZone(ev) end))
end

-- The map's stops (Map.Points) with the cave entrances put in ("Enter <cave>" before a stop inside a cave you are not in,
-- "Leave <cave>" before one outside). Returns the stops to add before s, or nil, and the cave you are in after s.
function Caves:MapStops(prev, inCave, s)
  local key = Caves.SpotCave(s)
  if key == inCave then return nil, inCave end
  local out = {}
  local from = prev
  if not from then
    local pm, px, py = DR.Pos()
    if pm and px and py then from = { map = pm, x = px, y = py } end
  end
  if inCave then
    local c, e = Caves.Get(inCave), Caves.EntranceOn(inCave, from, s)
    if c and e then
      out[#out + 1] = { map = e.map, x = e.x, y = e.y, kind = "cave", labels = { "Leave " .. shortName(c.name) } }
      from = e
    end
  end
  if key then
    local c, e = Caves.Get(key), Caves.EntranceOn(key, from, s)
    if c and e then
      out[#out + 1] = { map = e.map, x = e.x, y = e.y, kind = "cave",
        labels = { "Enter " .. shortName(c.name) .. " (" .. spotText(e) .. ")" } }
    end
  end
  return out, key
end

-- Once a second: in or out of the reviewed caves on your map (one position read, no table: #818).
local function tick()
  local pm, px, py = DR.Pos()
  local d = data()
  if pm and px and py and d and type(d.caves) == "table" then
    for key, c in pairs(d.caves) do
      if type(c) == "table" and c.map == pm and Caves.Get(key) then Caves:Track(key, pm, px, py) end
    end
  end
  if DR.Ways then DR.Ways.Tick(pm, px, py) end -- #1220: with the same position read
end
Caves.Tick = tick
DR:On("PLAYER_LOGIN", DR.Safe("caves ticker", function()
  if Caves.ticker or not (C_Timer and C_Timer.NewTicker) then return end
  Caves.ticker = C_Timer.NewTicker(1, DR.Safe("caves tick", tick))
end))
