-- Live, part 11/13 (#153): UI.lua's Here tile (#39): the log's quests with open objectives around you.
local _, DR = ...
local Live = DR.Live
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local tsort = table.sort
-- #153: the earlier parts' locals (Live._)
local inCombat, zoneSize, dist01, objLabel = Live._.inCombat, Live._.zoneSize, Live._.dist01, Live._.objLabel
local qdb = Live._.qdb
local areaUi, routerOn = Live._.areaUi, Live._.routerOn
-- Feature: here (UI.lua's Here tile, #39): log quests with an objective target spawning within HERE_YD, or you in its v2 hunt area or an
-- objective's spawn cluster (CLUSTER_YD, CLUSTER_PAD); up to HERE_MAX, nearest first, each with a "how to get it" hint. Read only (safe in
-- combat). Cloth has no per-NPC drops in QuestieDB: its hint names hostile humanoids of its level band near you, your bank, alts and the AH.
do
  -- #261: registered as LiveHere
  local HK = { HERE_YD = 250, HERE_MAX = 4, CLUSTER_YD = 400, CLUSTER_PAD = 40,
    PICK_SEC = 900,       -- a clicked objective holds the arrow this long at most
    HUMANOID_YD = 600,    -- cloth: humanoids this close are "nearby"
  }
  Live.HereK = HK
  local DOTS = " \194\183 "
  -- itemID -> { name, mob level from, to } (Classic drop bands)
  local CLOTH = {
    [2589] = { "Linen Cloth", 5, 20 }, [2592] = { "Wool Cloth", 15, 30 }, [4306] = { "Silk Cloth", 23, 38 },
    [4338] = { "Mageweave Cloth", 34, 50 }, [14047] = { "Runecloth", 46, 63 },
  }
  local clothByName = {}
  for id, c in pairs(CLOTH) do clothByName[c[1]:lower()] = id end

  -- Humanoid by name when the creature type was never seen: a family name says yes, a beast
  -- word says no, a role word ("Pillager", "Mystic") says yes; else unknown (nil).
  local FAMILY = { "defias", "kobold", "gnoll", "murloc", "troll", "ogre", "syndicate", "scarlet", "dark iron",
    "dragonmaw", "blackrock", "bloodscalp", "skullsplitter", "witherbark", "mosshide", "riverpaw", "shadowhide",
    "redridge", "nightbane", "worgen", "harpy", "centaur", "kolkar", "galak", "maraudine", "gelkis", "magram",
    "quilboar", "razormane", "bristleback", "naga", "furbolg", "timbermaw", "deadwood", "winterfall",
    "thistlefur", "foulweald", "grimtotem", "venture co", "bloodsail", "southsea", "wastewander", "dustbelcher",
    "boulderfist", "mo'grosh", "stonesplinter", "shadowforge", "frostmane", "rockjaw", "smolderthorn",
    "firebrand", "searing blade", "burning blade", "dalaran", "stromgarde", "hillsbrad", "crushridge",
    "vilebranch", "sandfury", "hakkari", "atal'ai", "orc", "dwarf", "gnome", "human", "elf" }
  local BEAST = {}
  for w in ("wolf worg spider bear boar crocolisk raptor ravager basilisk hyena cat panther tiger lion lioness " ..
    "gorilla bat owl hawk vulture buzzard strider plainstrider tallstrider kodo scorpid turtle crab crawler " ..
    "snapjaw thresher shark ooze slime elemental spirit wisp golem skeleton zombie ghoul ghost wraith banshee " ..
    "abomination horror drake whelp silithid wasp beetle scarab serpent snake viper cobra python moth prowler " ..
    "lasher treant ancient satyr imp felhound voidwalker succubus infernal hydra wyvern gryphon hippogryph " ..
    "chimaera yeti ape leopard jaguar saber nightsaber frostsaber fleshripper rat vermin stag deer mule horse " ..
    "ram goat lynx shardtooth bloodfang fangtooth mastiff hound dog gnasher"):gmatch("%S+") do
    BEAST[w] = true
  end
  local ROLE = {}
  for w in ("bandit brigand thug footpad cutpurse highwayman pillager smuggler rogue thief poacher mage shaman " ..
    "warlock priest acolyte cultist necromancer conjurer geomancer sorcerer sorceress mystic seer oracle witch " ..
    "warrior soldier guard sentry footman knight captain lieutenant sergeant mercenary renegade deserter rebel " ..
    "assassin enforcer watchman militia raider marauder trapper hunter scout tracker brute berserker spearman " ..
    "headhunter peasant miner apprentice initiate adept zealot fanatic invoker summoner wanderer augur " ..
    "flamecaller earthcaller spellbinder runecaster defender sentinel ambusher looter outrunner pathfinder " ..
    "shadowcaster bonecaster channeler"):gmatch("%S+") do
    ROLE[w] = true
  end
  local function humanoidByName(name)
    if type(name) ~= "string" then return nil end
    local low = name:lower()
    for _, f in ipairs(FAMILY) do
      -- short family names ("orc", "elf") only as whole words ("Orc Grunt", not "Scorched")
      if low:find(f, 1, true) and (#f > 4 or low:find("%f[%a]" .. f .. "%f[%A]")) then return true end
    end
    local role = false
    for w in low:gmatch("[%a']+") do
      if BEAST[w] then return false end
      if ROLE[w] then role = true end
    end
    return role or nil
  end
  Live.HumanoidByName = humanoidByName

  function Live:IsHumanoid(id, name)
    local db = DingRushDB and DingRushDB.ctype
    local t = type(db) == "table" and db[id]
    if t then return t == "H" end
    return humanoidByName(name) == true
  end

  -- Spawn points of an NPC ("NpcDB") or object ("ObjectDB") on a UiMap: { {x, y} } in percent.
  local ptsCache = {}
  local function spawnPts(db, id, map)
    local k = db .. ":" .. tostring(id) .. "@" .. tostring(map)
    local c = ptsCache[k]
    if c then return c end
    c = {}
    local spawns = qdb(db, id, "spawns")
    if type(spawns) == "table" then
      for area, list in pairs(spawns) do
        if type(list) == "table" and areaUi(area) == map then
          for _, p in ipairs(list) do
            local x, y = type(p) == "table" and tonumber(p[1]), type(p) == "table" and tonumber(p[2])
            if x and y and x >= 0 and y >= 0 then c[#c + 1] = { x, y } end
          end
        end
      end
    end
    if DR.Data.DB(db) and (#c > 0 or DR.Data.ZonesReady()) then ptsCache[k] = c end
    return c
  end

  -- Nearest point to x, y (0-1): yards, px, py (percent).
  local function nearest(map, x, y, pts)
    local best, bx, by
    for _, p in ipairs(pts) do
      local d = dist01(map, x, y, p[1] / 100, p[2] / 100)
      if d and (not best or d < best) then best, bx, by = d, p[1], p[2] end
    end
    return best, bx, by
  end

  -- Inside the box around the spawns within CLUSTER_YD (3 or more), padded by CLUSTER_PAD?
  local function inCluster(map, x, y, pts)
    if #pts < 3 then return false end
    local w, h = zoneSize(map)
    if not w then return false end
    local n, x0, x1, y0, y1 = 0, nil, nil, nil, nil
    for _, p in ipairs(pts) do
      local dx, dy = (p[1] / 100 - x) * w, (p[2] / 100 - y) * h
      if dx * dx + dy * dy <= HK.CLUSTER_YD * HK.CLUSTER_YD then
        n = n + 1
        x0, x1 = min(x0 or dx, dx), max(x1 or dx, dx)
        y0, y1 = min(y0 or dy, dy), max(y1 or dy, dy)
      end
    end
    return n >= 3 and x0 - HK.CLUSTER_PAD <= 0 and x1 + HK.CLUSTER_PAD >= 0 and y0 - HK.CLUSTER_PAD <= 0 and y1 + HK.CLUSTER_PAD >= 0
  end

  local function dbName(db, id)
    local n = qdb(db, id, "name")
    return type(n) == "string" and n or nil
  end
  local function lvlText(lo, hi)
    lo, hi = tonumber(lo), tonumber(hi)
    if not lo then return nil end
    if not hi or hi == lo then return tostring(lo) end
    return lo .. "-" .. hi
  end
  local function npcLevels(id)
    return tonumber(qdb("NpcDB", id, "minLevel")), tonumber(qdb("NpcDB", id, "maxLevel"))
  end

  -- QuestieDB.GetItemDroprate(item, npc) -> percent (number) or nil.
  local function dropRate(item, npc)
    local QL = _G.QuestieLoader
    if not (QL and QL.ImportModule and item and npc) then return nil end
    local ok, m = pcall(QL.ImportModule, QL, "QuestieDB")
    local f = ok and type(m) == "table" and m.GetItemDroprate
    if type(f) ~= "function" then return nil end
    local ok2, r = pcall(f, item, npc)
    if not ok2 then return nil end
    if type(r) == "table" then r = r[1] end
    return tonumber(r)
  end
  Live.ItemDropRate = dropRate -- the objective line's prior (#47)

  -- Hostile NPCs by UiMap (QuestieDB zoneID), skipping names that read as beasts: built once in
  -- slices of 400, the first time a cloth objective asks. { [map] = { {id, name, lo, hi} } }.
  function Live:HostileIndex()
    if self.hostile then return self.hostile end
    if self.hostileBuilding then return nil end
    local NpcDB = _G.NpcDB
    if not (NpcDB and NpcDB.GetAllIds and NpcDB.Get and DR.Data.ZonesReady()) then return nil end
    self.hostileBuilding = true
    local faction = (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A"
    local idx = {}
    local co = coroutine.create(function()
      local ids = NpcDB.GetAllIds() or {}
      for n = 1, #ids do
        local id = ids[n]
        local fr = qdb("NpcDB", id, "friendlyToFaction")
        if not (type(fr) == "string" and fr:find(faction, 1, true)) then
          local lo, hi = npcLevels(id)
          local name = (lo and lo >= 4 and lo <= 63) and dbName("NpcDB", id)
          local ui = name and humanoidByName(name) ~= false and areaUi(qdb("NpcDB", id, "zoneID"))
          if ui then
            local list = idx[ui] or {}
            idx[ui] = list
            list[#list + 1] = { id = id, name = name, lo = lo, hi = hi or lo }
          end
        end
        if n % 400 == 0 then coroutine.yield() end
      end
    end)
    local function slice()
      local ok, err = coroutine.resume(co)
      if not ok then
        DR:Error("live hostile index", err)
        return -- stays "building": not retried this session
      end
      if coroutine.status(co) == "dead" then
        self.hostile, self.hostileBuilding = idx, false
      else
        C_Timer.After(0, DR.Safe("live hostile index", slice))
      end
    end
    slice()
    return self.hostile
  end

  -- Hostile humanoids in a level band with a spawn within maxYd: { {id, name, lo, hi, d, x, y} },
  -- nearest first. Memoised for the same spot and band within one second.
  function Live:HumanoidsNear(map, x, y, lo, hi, maxYd)
    local key = format("%s:%.4f:%.4f:%d:%d:%d", tostring(map), x, y, lo, hi, maxYd)
    local m = self.humMemo
    if m and m.key == key and GetTime() - m.t < 1 then return m.list end
    local out = {}
    local idx = self:HostileIndex()
    for _, n in ipairs(idx and idx[map] or {}) do
      if n.hi >= lo and n.lo <= hi and self:IsHumanoid(n.id, n.name) then
        local d, px, py = nearest(map, x, y, spawnPts("NpcDB", n.id, map))
        if d and d <= maxYd then out[#out + 1] = { id = n.id, name = n.name, lo = n.lo, hi = n.hi, d = d, x = px, y = py } end
      end
    end
    tsort(out, function(a, b) return a.d < b.d end)
    if idx then self.humMemo = { key = key, t = GetTime(), list = out } end
    return out
  end

  -- QuestieDB sources of quest q's objectives, cached: { {kind = kill|object|item, name, text,
  -- npcs, objects, vendors, item, cloth} }. Questie groups: [1] kill, [2] object, [3] item, [5] credit.
  local srcHere = {}
  function Live:HereSources(q)
    local c = srcHere[q]
    if c ~= nil then return c or nil end
    local objs = qdb("QuestDB", q, "objectives")
    if type(objs) ~= "table" then
      if DR.Data.Quests() then srcHere[q] = false end
      return nil
    end
    local list = {}
    local function ids(item, field)
      local t, v = {}, qdb("ItemDB", item, field)
      for _, n in pairs(type(v) == "table" and v or {}) do if tonumber(n) then t[#t + 1] = n end end
      return t
    end
    for _, e in pairs(type(objs[1]) == "table" and objs[1] or {}) do
      if type(e) == "table" and tonumber(e[1]) then
        list[#list + 1] = { kind = "kill", name = dbName("NpcDB", e[1]), text = e[2], npcs = { e[1] } }
      end
    end
    for _, e in pairs(type(objs[2]) == "table" and objs[2] or {}) do
      if type(e) == "table" and tonumber(e[1]) then
        list[#list + 1] = { kind = "object", name = dbName("ObjectDB", e[1]), text = e[2], objects = { e[1] } }
      end
    end
    for _, e in pairs(type(objs[3]) == "table" and objs[3] or {}) do
      if type(e) == "table" and tonumber(e[1]) then
        local id = e[1]
        list[#list + 1] = { kind = "item", item = id, name = dbName("ItemDB", id), text = e[2], npcs = ids(id, "npcDrops"),
          objects = ids(id, "objectDrops"), vendors = ids(id, "vendors"), cloth = CLOTH[id] and id or nil }
      end
    end
    for _, e in pairs(type(objs[5]) == "table" and objs[5] or {}) do
      if type(e) == "table" and type(e[1]) == "table" then
        local npcs = {}
        for _, n in pairs(e[1]) do if tonumber(n) then npcs[#npcs + 1] = n end end
        list[#list + 1] = { kind = "kill", name = e[2] and dbName("NpcDB", e[2]), text = e[3], npcs = npcs }
      end
    end
    for _, s in ipairs(list) do
      s.lname = s.name and s.name:lower()
      s.ltext = type(s.text) == "string" and s.text:lower() or nil
    end
    srcHere[q] = list
    return list
  end

  -- The source entry of objective i (log label), or a stand-in: cloth by name, else the route's
  -- mobs for it (version 2 quests[q].obj[i].mobs, or the quest's COMPLETE step). Cached per q:i.
  local entryCache = {}
  function Live:HereEntry(q, i, label, nObjs)
    local k = q .. ":" .. i
    local e = entryCache[k]
    if e ~= nil then return e or nil end
    local list = self:HereSources(q)
    local low = tostring(label or ""):lower()
    if list and low ~= "" then
      for _, s in ipairs(list) do if s.lname == low or s.ltext == low then e = s break end end
      if not e then
        for _, s in ipairs(list) do
          local n = s.lname or s.ltext
          if n and (low:find(n, 1, true) or n:find(low, 1, true)) then e = s break end
        end
      end
    end
    if not e and list and #list == nObjs then e = list[i] end
    if not e and clothByName[low] then
      local id = clothByName[low]
      e = { kind = "item", item = id, name = CLOTH[id][1], npcs = {}, objects = {}, vendors = {}, cloth = id }
    end
    if not e then
      local r = DR.Nav and DR.Nav.route
      local rq = type(r) == "table" and type(r.quests) == "table" and r.quests[q]
      local o = type(rq) == "table" and type(rq.obj) == "table" and rq.obj[i]
      local mobs = type(o) == "table" and type(o.mobs) == "table" and o.mobs
      if not mobs and type(r) == "table" then
        for _, s in ipairs(type(r.steps) == "table" and r.steps or {}) do
          if s.q == q and s.type == "COMPLETE" and type(s.mobs) == "table" and #s.mobs > 0 then mobs = s.mobs break end
        end
      end
      if mobs then e = { kind = "kill", npcs = mobs } end
    end
    if e then e.key = e.key or k end
    if list or e then entryCache[k] = e or false end
    return e
  end

  -- Where an entry's targets stand on this map: { {kind = npc|object, id, pts, lo, hi, name} }.
  -- Cached per entry and map, except cloth (humanoids near you).
  local tgtCache = {}
  function Live:EntryTargets(e, map, x, y)
    if e.cloth then
      local c, out = CLOTH[e.cloth], {}
      for _, n in ipairs(self:HumanoidsNear(map, x, y, c[2], c[3], HK.HUMANOID_YD)) do
        out[#out + 1] = { kind = "npc", id = n.id, name = n.name, lo = n.lo, hi = n.hi, pts = spawnPts("NpcDB", n.id, map) }
      end
      return out
    end
    local ck = e.key .. "@" .. tostring(map)
    local out = tgtCache[ck]
    if out then return out end
    out = {}
    for _, id in ipairs(e.npcs or {}) do
      local pts = spawnPts("NpcDB", id, map)
      if #pts > 0 then out[#out + 1] = { kind = "npc", id = id, pts = pts } end
    end
    for _, id in ipairs(e.objects or {}) do
      local pts = spawnPts("ObjectDB", id, map)
      if #pts > 0 then out[#out + 1] = { kind = "object", id = id, pts = pts } end
    end
    if _G.NpcDB and DR.Data.ZonesReady() then tgtCache[ck] = out end
    return out
  end

  local function targetName(t)
    if t.name then return t.name end
    if t.kind == "object" then t.name = dbName("ObjectDB", t.id) else t.name = Live:NpcName(t.id) end
    return t.name or (t.kind == "object" and "object" or "mob")
  end

  -- Nearest target of an entry: yards, target, px, py, and whether you're inside a spawn cluster.
  function Live:EntryNearest(e, map, x, y)
    local best, bt, bx, by, clus
    for _, t in ipairs(self:EntryTargets(e, map, x, y)) do
      local d, px, py = nearest(map, x, y, t.pts)
      if d and (not best or d < best) then best, bt, bx, by = d, t, px, py end
      if not clus and not e.cloth and inCluster(map, x, y, t.pts) then clus = true end
    end
    return best, bt, bx, by, clus
  end

  -- #325: entry e's nearest spawn (NPC or object) on map not just visited, else its nearest (seen = true):
  -- {x, y, d, key, kind, id, seen}. Run on a choice only, never per tick.
  local function spotOf(self, e, map, x, y, now)
    local best, bd, any, ad
    for _, t in ipairs(self:EntryTargets(e, map, x, y)) do
      for _, p in ipairs(t.pts) do
        local d = dist01(map, x, y, p[1] / 100, p[2] / 100)
        if d then
          local key = t.kind .. ":" .. t.id .. ":" .. p[1] .. ":" .. p[2]
          if not ad or d < ad then any, ad = { t = t, p = p, key = key }, d end
          if not ((self.huntSeen[key] or 0) > now) and (not bd or d < bd) then best, bd = { t = t, p = p, key = key }, d end
        end
      end
    end
    local c = best or any
    if not c then return nil end
    return { x = c.p[1], y = c.p[2], d = best and bd or ad, key = c.key, kind = c.t.kind, id = c.t.id, seen = not best }
  end
  local function openSig(all)
    local t = {}
    for k, ob in ipairs(all) do t[k] = tostring(ob.i) .. ":" .. tostring(ob.have) end
    return table.concat(t, ",")
  end
  local function openOf(open, i)
    for _, ob in ipairs(open) do if ob.i == i then return ob end end
    return nil
  end

  -- #325: the objective the arrow leads to when step s's objectives stand in places apart (nearest spots over
  -- SPOT_APART yd apart): the nearest open one. Chosen again only when an objective, the step or the map changes, or
  -- you reached its spot and walked on with it still open; a tick costs one distance. nil: one place (the old pick).
  function Live:SpotPick(s, all, open, map, px, py, now)
    if not (s and s.q and map and px and py) then return nil end
    local K = Live.ObjectiveK
    local st = self.spotPick
    local same = st and st.step == s and st.map == map
    if same and st.all ~= all then
      if openSig(all) == st.sig then st.all = all else same = false end
    end
    local cur = same and st.i and openOf(open, st.i) or nil
    if same and st.i and not cur then same = false end
    if same and cur then
      local d = dist01(map, px / 100, py / 100, st.x / 100, st.y / 100)
      if d and d <= K.HUNT_SEEN then st.reached = true
      elseif st.reached and d and d > K.HUNT_NEAR then
        self.huntSeen[st.key] = now + K.HUNT_SEEN_SEC -- reached and left, still open: nothing there now
        same = false
      end
    end
    if same then return cur end
    -- in a fight the log hides counts: the choice waits for the fight's end
    if inCombat() and st and st.step == s and st.map == map then
      st.all = all
      return st.i and openOf(open, st.i) or nil
    end
    -- every objective of the step, done ones too, says whether the quest is in several places; open ones are chosen
    local okO, objs = pcall(DR.LogObjectives, s.q)
    if not (okO and type(objs) == "table") then objs = {} end
    local want
    if type(s.obj) == "table" and #s.obj > 0 then
      want = {}
      for _, k in ipairs(s.obj) do want[k] = true end
    end
    local x, y = px / 100, py / 100
    local found, all2 = {}, {}
    for i, o in ipairs(objs) do
      if not want or want[i] then
        local e = type(o) == "table" and self:HereEntry(s.q, i, objLabel(o), #objs)
        local sp = e and not e.cloth and spotOf(self, e, map, x, y, now)
        if sp then
          all2[#all2 + 1] = sp
          sp.ob = openOf(open, i)
          if sp.ob then found[#found + 1] = sp end
        end
      end
    end
    local apart = false
    for a = 1, #all2 do
      for b = a + 1, #all2 do
        local d = dist01(map, all2[a].x / 100, all2[a].y / 100, all2[b].x / 100, all2[b].y / 100)
        if d and d > K.SPOT_APART then apart = true end
      end
    end
    local prev = st and st.step == s and st.map == map and st.i
    st = { step = s, map = map, all = all, sig = openSig(all) }
    self.spotPick = st
    if not apart or #found == 0 then return nil end
    -- the nearest not just visited (all visited: the nearest); the one before stays against a near tie
    local unseen = false
    for _, sp in ipairs(found) do if not sp.seen then unseen = true end end
    local best, keep
    for _, sp in ipairs(found) do
      if not (unseen and sp.seen) then
        if not best or sp.d < best.d then best = sp end
        if sp.ob.i == prev then keep = sp end
      end
    end
    if keep and keep.d <= best.d + K.SPOT_SWITCH then best = keep end
    st.q, st.i, st.x, st.y, st.key, st.kind, st.id = s.q, best.ob.i, best.x, best.y, best.key, best.kind, best.id
    return best.ob
  end

  -- #325: the arrow for SpotPick's objective when its spot is an object (no hunt of Live's leads there): Loot or
  -- Click it, kept as one table while the count stays.
  function Live:SpotWaypoint(ob, map)
    local st = self.spotPick
    if not (st and st.i and st.kind == "object" and ob and st.q == ob.q and st.i == ob.i and st.map == map) then return nil end
    if st.wp and st.wpHave == ob.have then return st.wp end
    local verb = (type(ob.o) == "table" and DR.Plain(ob.o.type) == "object") and "Click" or "Loot"
    local name = dbName("ObjectDB", st.id) or "the object"
    st.wpHave = ob.have
    st.wp = { map = map, x = st.x, y = st.y, prio = 55, kind = "hunt", key = "spot:" .. st.key, q = ob.q,
      title = format("%s: %s (%s %d/%d)", verb, name, tostring(ob.label), ob.have, ob.need), head = verb .. ": " .. name,
      act = format("%s %s \194\183 %s %d/%d", verb, name, tostring(ob.label), ob.have, ob.need), oq = ob.q, oi = ob.i }
    return st.wp
  end

  -- In the version 2 hunt area (or its alternative) of quest q's objective i?
  local function inRouteArea(q, i, map, x, y)
    local r = DR.Nav and DR.Nav.route
    if type(r) ~= "table" or (tonumber(r.version) or 1) < 2 then return false end
    local rq = type(r.quests) == "table" and r.quests[q]
    local o = type(rq) == "table" and type(rq.obj) == "table" and rq.obj[i]
    if type(o) ~= "table" then return false end
    local R = routerOn()
    for _, id in ipairs({ o.area or false, o.alt or false }) do
      local a
      if id and R and R.AreaById then
        local ok, v = pcall(R.AreaById, R, id)
        if ok then a = v end
      end
      if id and not a and type(r.areas) == "table" then a = r.areas[id] end
      if type(a) == "table" and tonumber(a.map) == map and tonumber(a.x) and tonumber(a.y) then
        local d = dist01(map, x, y, a.x / 100, a.y / 100)
        if d and d <= (tonumber(a.r) or 60) then return true end
      end
    end
    return false
  end

  -- Your bank, your alts (DingRushDB.itemCounts, written below) and, for cloth, the AH.
  function Live:StockLines(item, lines, cloth)
    local f = (C_Item and C_Item.GetItemCount) or GetItemCount
    if type(f) == "function" then
      local okA, bags = pcall(f, item)
      local okB, all = pcall(f, item, true)
      bags, all = okA and DR.Plain(bags), okB and DR.Plain(all)
      if type(bags) == "number" and type(all) == "number" and all > bags then
        lines[#lines + 1] = format("your bank has %d", all - bags)
      end
    end
    local db = DingRushDB and DingRushDB.itemCounts
    local me = DR.CharKey and DR.CharKey()
    for who, t in pairs(type(db) == "table" and db or {}) do
      local n = who ~= me and type(t) == "table" and tonumber(t[item])
      if n and n > 0 then lines[#lines + 1] = format("%s has %d (bags and bank)", who:match("^[^-]+") or who, n) end
    end
    if cloth then lines[#lines + 1] = "or buy it at the Auction House" end
  end

  -- Cloth counts of this character (bags + bank), for the other characters' hints.
  function Live:RecordCounts()
    local f = (C_Item and C_Item.GetItemCount) or GetItemCount
    if type(f) ~= "function" or not (DingRushDB and DR.CharKey) then return end
    local t = {}
    for id in pairs(CLOTH) do
      local ok, n = pcall(f, id, true)
      n = ok and DR.Plain(n)
      if type(n) == "number" and n > 0 then t[id] = n end
    end
    -- #100: the rods an alt enchanter needs (Craft.AltNeed caps the mail and the credit at 1 each)
    for id in pairs(DR.Craft and DR.Craft.ALT_NEED or {}) do
      local ok, n = pcall(f, id, true)
      n = ok and DR.Plain(n)
      if type(n) == "number" and n > 0 then t[id] = n end
    end
    DingRushDB.itemCounts = DingRushDB.itemCounts or {}
    DingRushDB.itemCounts[DR.CharKey()] = next(t) and t or nil
  end
  local countsPending = false
  local function queueCounts()
    if countsPending then return end
    countsPending = true
    C_Timer.After(5, DR.Safe("live item counts", function()
      countsPending = false
      Live:RecordCounts()
    end))
  end
  DR:On("BAG_UPDATE_DELAYED", DR.Safe("live item counts", queueCounts))
  DR:On("BANKFRAME_CLOSED", DR.Safe("live item counts", function() Live:RecordCounts() end))

  local function shortName(s, n)
    s = tostring(s or "")
    if #s > n then s = s:sub(1, n - 2):gsub("[\128-\255]+$", ""):gsub("%s+$", "") .. ".." end
    return s
  end

  -- "How to get it" for one open objective: { lines = {...}, short = "humanoids 23-38" or nil }.
  function Live:ObjectiveHint(ob, map, x, y, q)
    local e = ob.entry
    local lines, short = {}, nil
    if not e then return { lines = lines } end
    if e.cloth then
      local c = CLOTH[e.cloth]
      local near = self:HumanoidsNear(map, x, y, c[2], c[3], HK.HUMANOID_YD)
      local names = {}
      for k = 1, min(3, #near) do names[k] = near[k].name end
      lines[#lines + 1] = format("drops from humanoids level %d-%d%s", c[2], c[3],
        #names > 0 and (" (nearby: " .. table.concat(names, ", ") .. ")") or "")
      local n1 = near[1]
      if n1 then lines[#lines + 1] = format("nearest: %s (lvl %s), %d yd", n1.name, lvlText(n1.lo, n1.hi) or "?", floor(n1.d + 0.5)) end
      self:StockLines(e.cloth, lines, true)
      return { lines = lines, short = format("humanoids %d-%d", c[2], c[3]) }
    end
    if e.kind == "kill" then
      local d, t = self:EntryNearest(e, map, x, y)
      if t then
        local lv = lvlText(npcLevels(t.id))
        lines[#lines + 1] = format("kill %s%s, nearest %d yd", targetName(t), lv and (" (lvl " .. lv .. ")") or "", floor(d + 0.5))
      else
        local names = {}
        for k, id in ipairs(e.npcs or {}) do if k > 3 then break end names[#names + 1] = self:NpcName(id) or ("npc " .. id) end
        if #names > 0 then lines[#lines + 1] = "kill " .. table.concat(names, ", ") .. " (not on this map)" end
      end
      return { lines = lines }
    end
    if e.kind == "object" then
      local d, t = self:EntryNearest(e, map, x, y)
      local name = t and targetName(t) or (e.objects and e.objects[1] and dbName("ObjectDB", e.objects[1])) or e.name or "the object"
      lines[#lines + 1] = format("use %s%s", name, d and format(", nearest %d yd", floor(d + 0.5)) or "")
      return { lines = lines, short = "at " .. shortName(name, 16) }
    end
    -- item: drop sources (nearest on this map, with the drop estimate), objects, vendors
    local bestD, bestN
    for _, id in ipairs(e.npcs or {}) do
      local d = nearest(map, x, y, spawnPts("NpcDB", id, map))
      if d and (not bestD or d < bestD) then bestD, bestN = d, id end
    end
    if bestN then
      local lv = lvlText(npcLevels(bestN))
      -- #132: the objective's estimate (Live:DropPct), the % the Hunt line and the loot row show, not this mob's raw rate
      local rate = q and e.item and self:DropPct(q, ob.i,
        { i = ob.i, item = e.item, npcs = e.npcs or {}, have = ob.have, need = ob.need, label = ob.label })
      local name = self:NpcName(bestN) or ("npc " .. bestN)
      lines[#lines + 1] = format("drops from %s%s, nearest %d yd%s", name, lv and (" (lvl " .. lv .. ")") or "",
        floor(bestD + 0.5), rate and (DOTS .. rate .. " drop") or "")
      short = shortName(name, 18) .. (rate and (" " .. rate) or "")
    elseif e.npcs and #e.npcs > 0 then
      local names = {}
      for k, id in ipairs(e.npcs) do if k > 3 then break end names[#names + 1] = self:NpcName(id) or ("npc " .. id) end
      lines[#lines + 1] = format("drops from %s%s", table.concat(names, ", "), #e.npcs > 3 and format(" and %d more", #e.npcs - 3) or "")
      short = "from " .. shortName(names[1], 16)
    end
    for k, id in ipairs(e.objects or {}) do
      if k > 2 then break end
      local name = dbName("ObjectDB", id) or "an object"
      local d = nearest(map, x, y, spawnPts("ObjectDB", id, map))
      lines[#lines + 1] = format("loot from %s%s", name, d and format(", nearest %d yd", floor(d + 0.5)) or "")
      short = short or ("loot: " .. shortName(name, 16))
    end
    for k, id in ipairs(e.vendors or {}) do
      if k > 2 then break end
      local name = self:NpcName(id) or ("vendor " .. id)
      local d = nearest(map, x, y, spawnPts("NpcDB", id, map))
      lines[#lines + 1] = format("buy from %s%s", name, d and format(", %d yd", floor(d + 0.5)) or "")
      short = short or ("buy: " .. shortName(name, 16))
    end
    if e.item then self:StockLines(e.item, lines, false) end
    return { lines = lines, short = short }
  end

  -- Live.here = {t, map, x, y, n, list = {{q, title, level, d, inArea, objs}}}, objs = {{i, label, have, need, done,
  -- d, inArea, hint = {lines, short}}}. UI.lua scans on QUEST_LOG_UPDATE and every 3 s of movement. Cheap: cached
  -- sources and spawn points, a few thousand distance checks at most.
  function Live:HereScan()
    local now = GetTime()
    local map, px, py = DR.Pos()
    map, px, py = DR.Plain(map), DR.Plain(px), DR.Plain(py)
    local here = { t = now, map = map, x = px, y = py, list = {}, n = 0 }
    self.here = here
    local QL = C_QuestLog
    if not (type(map) == "number" and type(px) == "number" and type(py) == "number" and QL
      and QL.GetInfo and QL.GetQuestObjectives) then return here end
    local x, y = px / 100, py / 100
    local found = {}
    local infos = DR.QuestLogInfos() -- #177: kept per quest log change
    for idx = 1, infos.n do
      local info = infos[idx]
      local q = type(info) == "table" and not info.isHeader and DR.Plain(info.questID)
      local objs = q and DR.LogObjectives(q)
      if type(objs) == "table" then
        local list, open = {}, 0
        for i, o in ipairs(objs) do
          local have, need = DR.Plain(o.numFulfilled), DR.Plain(o.numRequired)
          if type(have) == "number" and type(need) == "number" then
            local done = DR.Plain(o.finished) == true or have >= need
            list[#list + 1] = { i = i, label = objLabel(o), have = have, need = need, done = done }
            if not done then open = open + 1 end
          end
        end
        if open > 0 then
          local best, inArea, clus = nil, false, false
          for _, ob in ipairs(list) do
            if not ob.done then
              ob.entry = self:HereEntry(q, ob.i, ob.label, #objs)
              if ob.entry then
                local d, _, _, _, c = self:EntryNearest(ob.entry, map, x, y)
                ob.d = d
                if d and (not best or d < best) then best = d end
                if c then clus = true end
              end
              if inRouteArea(q, ob.i, map, x, y) then ob.inArea, inArea = true, true end
            end
          end
          if (best and best <= HK.HERE_YD) or inArea or clus then
            local title = DR.Plain(info.title)
            if type(title) ~= "string" or title == "" then
              title = (DR.Nav and DR.Nav.QuestName and DR.Nav.QuestName(q)) or ("quest " .. q)
            end
            local d = inArea and 0 or (best or HK.HERE_YD)
            found[#found + 1] = { q = q, title = title, level = tonumber(DR.Plain(info.level)), d = d,
              bucket = floor(d / 25), inArea = inArea, objs = list }
          end
        end
      end
    end
    -- 25 yd buckets, then quest id: rows don't swap places for a few yards of walking
    tsort(found, function(a, b)
      if a.bucket ~= b.bucket then return a.bucket < b.bucket end
      return a.q < b.q
    end)
    here.n = #found
    for k = 1, min(HK.HERE_MAX, #found) do
      local f = found[k]
      for _, ob in ipairs(f.objs) do
        if not ob.done then
          local ok, h = pcall(self.ObjectiveHint, self, ob, map, x, y, f.q)
          if ok then ob.hint = h else DR:Error("live here hint", h) end
        end
      end
      here.list[k] = f
    end
    return here
  end

  -- Click on a Here row: the arrow hunts objective i of quest q (nil i: its first open one).
  -- Returns true when it's on, false when the same click cleared it.
  function Live:HuntFor(q, i)
    local p = self.pick
    if p and p.q == q and (i == nil or p.i == i) then
      self.pick, self.pickWp, self.pickPt = nil, nil, nil
      return false
    end
    self.pick = { q = q, i = i, t = GetTime() }
    self.pickWp, self.pickPt = nil, nil
    if DR.Craft and DR.Craft.go then pcall(DR.Craft.ClearGo, DR.Craft) end -- one clicked target at a time (#51)
    return true
  end

  -- The clicked objective's waypoint for Live:Tick (prio 57, kind "hunt"): its nearest target spawn not just visited,
  -- kept until reached. Cleared when the objective is done, the quest leaves the log, or after PICK_SEC. In combat the
  -- last point is kept.
  function Live:TickPick(map, px, py, now)
    local p = self.pick
    if not p then return nil end
    now = now or GetTime()
    if now - p.t > HK.PICK_SEC then self.pick, self.pickWp = nil, nil return nil end
    local objs = DR.LogObjectives(p.q)
    if type(objs) ~= "table" then self.pick, self.pickWp = nil, nil return nil end
    if not p.i then
      for i, oo in ipairs(objs) do
        local h, n = DR.Plain(oo.numFulfilled), DR.Plain(oo.numRequired)
        if type(h) == "number" and type(n) == "number" and h < n and DR.Plain(oo.finished) ~= true then p.i = i break end
      end
    end
    local o = p.i and objs[p.i]
    local have, need = o and DR.Plain(o.numFulfilled), o and DR.Plain(o.numRequired)
    if not o or DR.Plain(o.finished) == true or type(have) ~= "number" or type(need) ~= "number" or have >= need then
      self.pick, self.pickWp = nil, nil -- done or gone: the usual arrow again
      return nil
    end
    if not (map and px and py) or inCombat() then return self.pickWp end
    local label = objLabel(o)
    local e = self:HereEntry(p.q, p.i, label, #objs)
    if not e then return nil end
    local x, y = px / 100, py / 100
    local cur = self.pickPt
    local pick, pickD, near, nearD
    for _, t in ipairs(self:EntryTargets(e, map, x, y)) do
      for _, pt in ipairs(t.pts) do
        local d = dist01(map, x, y, pt[1] / 100, pt[2] / 100)
        if d then
          local key = t.kind .. ":" .. t.id .. ":" .. pt[1] .. ":" .. pt[2]
          local seen = self:HuntSkip(key, map, pt[1], pt[2], t.kind == "npc" and t.id or nil, d, now)
          if not nearD or d < nearD then near, nearD = { t = t, pt = pt, key = key }, d end
          if not seen and d > Live.ObjectiveK.HUNT_NEAR then
            if cur and cur.key == key then pick, pickD = { t = t, pt = pt, key = key }, -1
            elseif not pickD or (pickD >= 0 and d < pickD) then pick, pickD = { t = t, pt = pt, key = key }, d end
          end
        end
      end
    end
    pick = pick or near
    if not pick then return nil end
    self.pickPt = pick
    local verb = pick.t.kind == "object" and "Loot"
      or DR.CREDIT_TO[DR.ObjectiveKind(DR.Plain(o.type), DR.Plain(o.text), pick.t.id)] or "Hunt" -- #1439
    local tname = targetName(pick.t)
    -- #132: an item's drop % on the Hunt line, the same estimate as the Here tile and the loot row
    local pct = e.item and self:DropPct(p.q, p.i, { i = p.i, item = e.item, npcs = e.npcs or {}, have = have, need = need })
    local wp = { map = map, x = pick.pt[1], y = pick.pt[2], prio = 57, kind = "hunt", key = "pick:" .. pick.key, q = p.q,
      title = format("%s: %s (%s %d/%d)", verb, tname, label, have, need), head = format("%s: %s", verb, tname),
      act = format("%s %s \194\183 %s %d/%d%s", verb, tname, label, have, need, pct and (" \194\183 " .. pct) or "") }
    local old = self.pickWp
    if old and old.key == wp.key and old.title == wp.title then wp = old end
    self.pickWp = wp
    return wp
  end
end

