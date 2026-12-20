-- DingRush export: copies the quest facts the planner needs out of QuestieDB into DingRushExport, per character
-- (written on /reload or logout): the band's quests, their NPCs, objects and items at spawn coordinates,
-- Questie's Forever XP and the map bounds. `/dr export [min max] [mine]` (1-60, your faction), `/dr export clear`.

local _, DR = ...

-- #1026: the export lives in the LoadOnDemand addon DingRush_Export (saved variable DingRushExport), so a login
-- that does not use it neither parses nor writes it; DingRushLog keeps only its summary (exportInfo, at = ADDON).
-- Without that addon the export stays in DingRushLog.export, as before.
local ES = { ADDON = "DingRush_Export" }
DR.ExportStore = ES

local function addonApi(name)
  local C = _G.C_AddOns
  return (type(C) == "table" and C[name]) or _G[name]
end

-- True when DingRush_Export is loaded (now or before), so DingRushExport is this character's saved table.
function ES.Load()
  local isLoaded, load = addonApi("IsAddOnLoaded"), addonApi("LoadAddOn")
  if isLoaded and isLoaded(ES.ADDON) then return true end
  if not load then return false end
  local ok, loaded = DR.Perf.Load(load, ES.ADDON)
  return ok and loaded and true or false
end

local function summary(ex, at)
  return { made = ex.made, scope = ex.scope, min = ex.min, max = ex.max, at = at,
    quests = ex.counts and ex.counts.quests, npcs = ex.counts and ex.counts.npcs }
end

-- The export table (loads the addon), or nil.
function ES.Get()
  if type(DingRushLog) == "table" and type(DingRushLog.export) == "table" then return DingRushLog.export end
  if not ES.Load() then return nil end
  return type(DingRushExport) == "table" and DingRushExport or nil
end

-- Keep a new export; true when it went to DingRush_Export, false when it stayed in DingRushLog (no such addon).
function ES.Put(ex)
  if not ES.Load() then
    DingRushLog.export = ex
    return false
  end
  DingRushExport = ex
  DingRushLog.export, DingRushLog.exportInfo = nil, summary(ex, ES.ADDON)
  return true
end

function ES.Clear()
  if ES.Load() then DingRushExport = nil end
  DingRushLog.export, DingRushLog.exportInfo = nil, nil
end

-- Once per character (at login): DingRushLog.export moves to DingRushExport; the newer of the two is kept when both
-- hold one. Returns true when it moved; nothing is loaded when DingRushLog holds no export.
function ES.Migrate()
  local old = type(DingRushLog) == "table" and DingRushLog.export
  if type(old) ~= "table" or not ES.Load() then return false end
  local have = DingRushExport
  local keep = (type(have) == "table" and (tonumber(have.made) or 0) > (tonumber(old.made) or 0)) and have or old
  DingRushExport = keep
  DingRushLog.export, DingRushLog.exportInfo = nil, summary(keep, ES.ADDON)
  return true
end

local band = bit.band
-- Common mobs have 50-150 spawn points per zone; a lower cap hides the density the planner's hunt areas need.
-- The export records the cap and each thinned zone's total.
local MAX_SPAWNS_PER_ZONE = 200
local PER_FRAME = 40

local function copy(v)
  if type(v) ~= "table" then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = copy(x) end
  return t
end

-- Keep at most MAX_SPAWNS_PER_ZONE points per zone, evenly spread. The second result is
-- { [zone] = total points } for the zones that were thinned (nil when none were).
local function thinSpawns(spawns)
  if type(spawns) ~= "table" then return nil end
  local out, total = {}, nil
  for zone, pts in pairs(spawns) do
    local n = #pts
    if n > MAX_SPAWNS_PER_ZONE then
      total = total or {}
      total[zone] = n
    end
    local step = math.max(1, n / MAX_SPAWNS_PER_ZONE)
    local keep = {}
    local i = 1
    while i <= n do
      local p = pts[math.floor(i)]
      keep[#keep + 1] = { p[1], p[2] }
      i = i + step
    end
    out[zone] = keep
  end
  return out, total
end

local function addIds(set, list)
  if type(list) ~= "table" then return end
  for _, id in ipairs(list) do
    if type(id) == "number" then set[id] = true end
  end
end

local QUEST_FIELDS = {
  "name", "requiredLevel", "questLevel", "requiredRaces", "requiredClasses",
  "objectivesText", "startedBy", "finishedBy", "objectives", "sourceItemId",
  "preQuestGroup", "preQuestSingle", "childQuests", "inGroupWith", "exclusiveTo",
  "zoneOrSort", "requiredSkill", "requiredMinRep", "requiredSourceItems",
  "nextQuestInChain", "questFlags", "specialFlags", "parentQuest", "breadcrumbForQuestId",
}

local function run(minL, maxL, mine)
  local QuestDB, NpcDB, ObjectDB, ItemDB = _G.QuestDB, _G.NpcDB, _G.ObjectDB, _G.ItemDB
  if not (QuestDB and QuestDB.GetAllIds and NpcDB and ObjectDB and ItemDB) or QuestDB.__dingrush then -- #130: not our own data
    DR.Print("QuestieDB isn't loaded, so there's nothing to export.")
    return
  end
  local loader = _G.QuestieLoader
  local okXP, QuestXP = pcall(function() return loader and loader:ImportModule("QuestXP") end)
  local okZ, ZoneDB = pcall(function() return loader and loader:ImportModule("ZoneDB") end)

  local _, _, raceID = UnitRace("player")
  local _, _, classID = UnitClass("player")
  local raceBit, classBit = DR.RaceMask(raceID), 2 ^ (classID - 1) -- #127: Skyborne are bits 32 and 33
  -- Faction scope (default): every race and class of your faction, so one export plans any character; each quest
  -- keeps its race and class masks for the planner to filter by profile.
  local faction = UnitFactionGroup("player")
  local masks = _G.LibQuestieDB and LibQuestieDB.Enum and LibQuestieDB.Enum.factionRaceMasks
  local factionMask = masks and tonumber(masks[faction]) or DR.FACTION_RACES[faction] or DR.FACTION_RACES.Alliance
  if mine then factionMask = raceBit end

  local out = {
    made = time(), char = DR.CharKey(), race = raceID, class = classID, faction = faction,
    scope = mine and "mine" or "faction", raceMask = factionMask,
    min = minL, max = maxL, quests = {}, npcs = {}, objects = {}, items = {}, maps = {},
    spawnCap = MAX_SPAWNS_PER_ZONE,
  }
  local npcSet, objSet, itemSet, areaSet = {}, {}, {}, {}
  local nQ, nN, nO, nI = 0, 0, 0, 0

  local ids = QuestDB.GetAllIds()
  for idx, id in ipairs(ids) do
    local req = QuestDB.Get(id, "requiredLevel") or 0
    local lvl = QuestDB.Get(id, "questLevel") or req
    if lvl < 0 then lvl = req end
    local races = QuestDB.Get(id, "requiredRaces") or 0
    local classes = QuestDB.Get(id, "requiredClasses") or 0
    local inBand = lvl >= minL - 5 and lvl <= maxL + 5 and req <= maxL
    -- #127: arithmetic, not bit.band: a 32-bit band dropped the Skyborne-only quests (mask 2^32 or 2^33)
    local raceOK = races == 0 or DR.MaskOverlaps(races, factionMask)
    local classOK = not mine or classes == 0 or band(classes, classBit) ~= 0
    if inBand and raceOK and classOK then
      local q = {}
      local vals = QuestDB.GetAll(id, QUEST_FIELDS)
      if vals then
        for i, key in ipairs(QUEST_FIELDS) do q[key] = copy(vals[i]) end
      end
      local xp = okXP and QuestXP and QuestXP.db and QuestXP.db[id]
      if xp then q.xp = { xp[1], xp[2] } end
      out.quests[id] = q
      nQ = nQ + 1
      local sb, fb, ob = q.startedBy or {}, q.finishedBy or {}, q.objectives or {}
      addIds(npcSet, sb[1]); addIds(objSet, sb[2]); addIds(itemSet, sb[3])
      addIds(npcSet, fb[1]); addIds(objSet, fb[2])
      for _, o in ipairs(ob[1] or {}) do if type(o) == "table" then npcSet[o[1]] = true end end
      for _, o in ipairs(ob[2] or {}) do if type(o) == "table" then objSet[o[1]] = true end end
      for _, o in ipairs(ob[3] or {}) do if type(o) == "table" then itemSet[o[1]] = true end end
      for _, o in ipairs(ob[5] or {}) do if type(o) == "table" then addIds(npcSet, o[1]) end end
      addIds(itemSet, q.requiredSourceItems)
      if q.sourceItemId then itemSet[q.sourceItemId] = true end
      if type(q.zoneOrSort) == "number" and q.zoneOrSort > 0 then areaSet[q.zoneOrSort] = true end
    end
    if idx % PER_FRAME == 0 then coroutine.yield() end
  end

  -- Profession recipes sold by vendors (patterns, plans, formulas, recipes,
  -- schematics): the planner adds a BUY step where the route passes the vendor.
  local RECIPE_PREFIX = { "^Pattern: ", "^Plans: ", "^Formula: ", "^Recipe: ", "^Schematic: ", "^Design: ", "^Manual: " }
  out.recipes = {}
  local nR = 0
  for idx, id in ipairs(ItemDB.GetAllIds()) do
    local name = ItemDB.Get(id, "name")
    if type(name) == "string" then
      for _, pre in ipairs(RECIPE_PREFIX) do
        if name:find(pre) then
          local vendors = ItemDB.Get(id, "vendors")
          if type(vendors) == "table" and next(vendors) then
            itemSet[id] = true
            out.recipes[id] = { name = name, teaches = ItemDB.Get(id, "teachesSpell"),
              reqLevel = ItemDB.Get(id, "requiredLevel") }
            nR = nR + 1
          end
          break
        end
      end
    end
    if idx % (PER_FRAME * 10) == 0 then coroutine.yield() end
  end

  -- #124: the class supplies (ammo, pet food, reagents, poisons): their vendors go to questdb's
  -- item_sources, positioned like the recipe vendors (tools/supplies.py writes the data plugin's Supply.lua from them)
  for id in pairs(DR.Supply and DR.Supply.ITEM or {}) do
    if type(id) == "number" and ItemDB.Get(id, "name") then itemSet[id] = true end
  end

  -- Service NPCs of your faction: innkeepers (hearth), flight masters,
  -- trainers, repair. Needed for hearth, flight and training steps.
  local nflags = _G.LibQuestieDB and LibQuestieDB.Enum and LibQuestieDB.Enum.npcFlags or {}
  local SERVICE = { "INNKEEPER", "FLIGHT_MASTER", "TRAINER", "REPAIR" }
  local serviceMask = 0
  for _, name in ipairs(SERVICE) do serviceMask = serviceMask + (nflags[name] or 0) end
  out.npcFlagValues = {}
  for _, name in ipairs(SERVICE) do out.npcFlagValues[name] = nflags[name] end
  local fchar = faction == "Horde" and "H" or "A"
  local service = {}
  if serviceMask > 0 then
    for idx, id in ipairs(NpcDB.GetAllIds()) do
      local flags = NpcDB.Get(id, "npcFlags") or 0
      if band(flags, serviceMask) ~= 0 then
        local friendly = NpcDB.Get(id, "friendlyToFaction")
        if type(friendly) == "string" and friendly:find(fchar) then
          npcSet[id] = true
          service[id] = true
        end
      end
      if idx % (PER_FRAME * 10) == 0 then coroutine.yield() end
    end
  end

  local k = 0
  for id in pairs(itemSet) do
    local name = ItemDB.Get(id, "name")
    local npcDrops, objDrops = ItemDB.Get(id, "npcDrops"), ItemDB.Get(id, "objectDrops")
    out.items[id] = { name = name, npcDrops = copy(npcDrops), objectDrops = copy(objDrops),
      vendors = copy(ItemDB.Get(id, "vendors")) }
    addIds(npcSet, npcDrops); addIds(objSet, objDrops)
    addIds(npcSet, out.items[id].vendors) -- recipe and quest-item vendors need positions too
    nI = nI + 1
    k = k + 1
    if k % PER_FRAME == 0 then coroutine.yield() end
  end

  for id in pairs(npcSet) do
    local spawns, spawnTotal = thinSpawns(NpcDB.Get(id, "spawns"))
    out.npcs[id] = {
      name = NpcDB.Get(id, "name"), minLevel = NpcDB.Get(id, "minLevel"),
      maxLevel = NpcDB.Get(id, "maxLevel"), rank = NpcDB.Get(id, "rank"),
      zone = NpcDB.Get(id, "zoneID"), friendly = NpcDB.Get(id, "friendlyToFaction"),
      flags = NpcDB.Get(id, "npcFlags"), spawns = spawns,
      waypoints = copy(NpcDB.Get(id, "waypoints")), -- patrol paths, as Questie draws them
      subName = NpcDB.Get(id, "subName"), service = service[id],
      spawnTotal = spawnTotal, -- { [zone] = points before thinning }, only for thinned zones
    }
    for area in pairs(spawns or {}) do areaSet[area] = true end
    nN = nN + 1
    k = k + 1
    if k % PER_FRAME == 0 then coroutine.yield() end
  end

  for id in pairs(objSet) do
    local spawns = thinSpawns(ObjectDB.Get(id, "spawns"))
    out.objects[id] = { name = ObjectDB.Get(id, "name"), spawns = spawns, zone = ObjectDB.Get(id, "zoneID") }
    for area in pairs(spawns or {}) do areaSet[area] = true end
    nO = nO + 1
    k = k + 1
    if k % PER_FRAME == 0 then coroutine.yield() end
  end

  -- Spawn keys are AreaTable IDs; the planner needs the UiMapID and the map's
  -- world bounds (yards) to turn percent coordinates into distances.
  local function mapInfo(area)
    local ui = okZ and ZoneDB and select(2, pcall(ZoneDB.GetUiMapIdByAreaId, ZoneDB, area))
    if type(ui) ~= "number" then ui = nil end
    local m = { ui = ui }
    if ui and ui > 0 then
      local info = C_Map.GetMapInfo(ui)
      m.name = info and info.name
      m.parent = info and info.parentMapID
      m.type = info and info.mapType
      -- world yards of the map's corners (x = west, y = north), from the client's own C_Map call
      local x0, y0, inst, x1, y1
      if C_Map.GetWorldPosFromMapPos and CreateVector2D then
        local i0, p0 = C_Map.GetWorldPosFromMapPos(ui, CreateVector2D(0, 0))
        local _, p1 = C_Map.GetWorldPosFromMapPos(ui, CreateVector2D(1, 1))
        if p0 and p1 then
          x0, y0, x1, y1, inst = p0.y, p0.x, p1.y, p1.x, i0
        end
      end
      m.world = x0 and x1 and { x0, y0, x1, y1 } or nil
      m.instance = inst
    end
    return m
  end

  -- Dungeons: name, alternative area IDs (quests are filed under either),
  -- parent zone and entrance coordinates, so the planner can route a dungeon
  -- block from wherever the world route passes nearest.
  out.dungeons = {}
  local okD, dungeons = pcall(function() return ZoneDB:GetDungeons() end)
  if okD and type(dungeons) == "table" then
    for area, d in pairs(dungeons) do
      out.dungeons[area] = { name = d[1], alt = copy(d[2]), parent = d[3], entrances = copy(d[4]) }
      areaSet[d[3]] = true
    end
  end

  for area in pairs(areaSet) do out.maps[area] = mapInfo(area) end

  out.counts = { quests = nQ, npcs = nN, objects = nO, items = nI, recipes = nR }
  local own = ES.Put(out) -- per character: each one has its own race, class and quests
  DR.Print(string.format("export done: %d quests, %d NPCs, %d objects, %d items%s. /reload to write it to disk.",
    nQ, nN, nO, nI, own and "" or " (in DingRush.lua: the DingRush_Export addon is not installed)"))
end

local runner
DR.commands.export = function(rest)
  rest = rest:lower()
  if rest == "clear" then
    ES.Clear()
    DR.Print("export cleared; /reload to shrink the saved file")
    return
  end
  local a, b = rest:match("(%d+)%s+(%d+)")
  local minL, maxL = tonumber(a) or 1, tonumber(b) or 60
  local mine = rest:find("mine") ~= nil
  if runner then
    DR.Print("export already running")
    return
  end
  DR.Print(string.format("exporting quests for levels %d-%d (%s)...", minL, maxL,
    mine and "this race and class" or "every race and class of your faction"))
  local co = coroutine.create(function() run(minL, maxL, mine) end)
  runner = CreateFrame("Frame")
  runner:SetScript("OnUpdate", function(self)
    local ok, err = coroutine.resume(co)
    if not ok then DR.Print("export failed: " .. tostring(err)) end
    if not ok or coroutine.status(co) == "dead" then
      self:SetScript("OnUpdate", nil)
      runner = nil
    end
  end)
end
