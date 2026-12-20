-- Live: what's worth doing right here, right now, on top of the route (1 s ticker; DESIGN.md 4.8, 4.10).
-- Each feature (gather, nudge, gate, obj, upkeep, skin, contest, hunt, radar) switches itself off when an API or
-- addon it needs is missing. The contract is in Tick.lua; /dr live prints what Live sees.

local _, DR = ...

local Live = {}
DR.Live = Live

local floor, ceil, min, max, sqrt, abs = math.floor, math.ceil, math.min, math.max, math.sqrt, math.abs
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local tsort = table.sort

local K = {
  GATHER_SEARCH = 400,  -- yd around the player: the farthest node priced (Value.Offer decides, not yards)
  VISITED_SEC = 900,  -- a node you reached may be depleted: don't offer it for 15 min
  DECLINE_YD = 60,  -- moved this much farther away than your closest: you passed on it
  DECLINE_SEC = 600,
  SWITCH_YD = 30,  -- a new node must be this much closer to replace the current one
  GATE_LOOKAHEAD = 60,  -- route steps searched for the next zones and a city
  GATE_MAX_GAP = 25,  -- points: "go mine now" only when the gate is this close
}
Live.CoreK = K

-- Data: node skill requirements (Classic), node -> gathered item, rank caps
-- Keys are GatherMate2 node IDs (GatherMate2/Constants.lua node_ids), so this works in any locale.
local REQ = {
  Mining = {
    [201] = 1,   [202] = 65,  [203] = 125, [204] = 75,  [205] = 155, [206] = 175, [207] = 175,
    [208] = 230, [209] = 75,  [210] = 155, [211] = 230, [212] = 275, [213] = 245, [214] = 245,
    [215] = 275, [217] = 230, [218] = 75,  [219] = 65,  [220] = 150,
    [4201] = 275, -- Heavy Thorium Vein (Forever only): requirement not known, assumed Rich Thorium's
  },
  ["Herb Gathering"] = {
    [401] = 1,   [402] = 1,   [403] = 15,  [404] = 50,  [405] = 70,  [407] = 85,  [408] = 100,
    [409] = 115, [410] = 120, [411] = 125, [412] = 150, [413] = 160, [414] = 170, [415] = 185,
    [416] = 195, [417] = 205, [418] = 210, [420] = 220, [421] = 230, [422] = 235, [423] = 245,
    [424] = 250, [425] = 260, [426] = 270, [427] = 280, [428] = 285, [429] = 290, [431] = 300,
  },
}
-- English names when GatherMate2 can't say (short ones for line text).
local NODE_NAME = {
  [201] = "Copper Vein", [202] = "Tin Vein", [203] = "Iron Deposit", [204] = "Silver Vein",
  [205] = "Gold Vein", [206] = "Mithril Deposit", [207] = "Ooze Covered Mithril", [208] = "Truesilver Deposit",
  [209] = "Ooze Covered Silver", [210] = "Ooze Covered Gold", [211] = "Ooze Covered Truesilver",
  [212] = "Ooze Covered Rich Thorium", [213] = "Ooze Covered Thorium", [214] = "Small Thorium Vein",
  [215] = "Rich Thorium Vein", [217] = "Dark Iron Deposit", [218] = "Lesser Bloodstone",
  [219] = "Incendicite", [220] = "Indurium", [4201] = "Heavy Thorium Vein",
  [401] = "Peacebloom", [402] = "Silverleaf", [403] = "Earthroot", [404] = "Mageroyal", [405] = "Briarthorn",
  [407] = "Stranglekelp", [408] = "Bruiseweed", [409] = "Wild Steelbloom", [410] = "Grave Moss",
  [411] = "Kingsblood", [412] = "Liferoot", [413] = "Fadeleaf", [414] = "Goldthorn", [415] = "Khadgar's Whisker",
  [416] = "Wintersbite", [417] = "Firebloom", [418] = "Purple Lotus", [420] = "Arthas' Tears", [421] = "Sungrass",
  [422] = "Blindweed", [423] = "Ghost Mushroom", [424] = "Gromsblood", [425] = "Golden Sansam", [426] = "Dreamfoil",
  [427] = "Mountain Silversage", [428] = "Plaguebloom", [429] = "Icecap", [431] = "Black Lotus",
}
-- The item a node gives, to learn which tiers you have gathered (CHAT_MSG_LOOT).
local NODE_ITEM = {
  [201] = 2770, [202] = 2771, [203] = 2772, [204] = 2775, [205] = 2776, [206] = 3858, [207] = 3858,
  [208] = 7911, [209] = 2775, [210] = 2776, [211] = 7911, [212] = 10620, [213] = 10620, [214] = 10620,
  [215] = 10620, [217] = 11370, [218] = 4278, [219] = 3340, [220] = 5833,
  [401] = 2447, [402] = 765, [403] = 2449, [404] = 785, [405] = 2450, [407] = 3820, [408] = 2453,
  [409] = 3355, [410] = 3369, [411] = 3356, [412] = 3357, [413] = 3818, [414] = 3821, [415] = 3358,
  [416] = 3819, [417] = 4625, [418] = 8831, [420] = 8836, [421] = 8838, [422] = 8839, [423] = 8845,
  [424] = 8846, [425] = 13464, [426] = 13463, [427] = 13465, [428] = 13466, [429] = 13467, [431] = 13468,
}
local ITEM_TIER = {} -- itemID -> {prof key, req}
for id, item in pairs(NODE_ITEM) do
  local prof = id < 400 and "Mining" or (id >= 4200 and id < 4300) and "Mining" or "Herb Gathering"
  local req = REQ[prof][id]
  local cur = ITEM_TIER[item]
  if req and (not cur or req < cur[2]) then ITEM_TIER[item] = { prof, req } end
end

-- Gathering professions: skill line ID, GatherMate2 DB type, GatherMate2_Data global, verb.
local GATHER = {
  { key = "Mining", line = 186, gm = "Mining", data = "GatherMateData2MineDB", verb = "Mine" },
  { key = "Herbalism", line = 182, gm = "Herb Gathering", data = "GatherMateData2HerbDB", verb = "Pick" },
}
-- new #90: the gathering engine (Gather.lua) reads these
Live.GATHER_PROFS, Live.REQ, Live.NODE_NAME, Live.NODE_ITEM = GATHER, REQ, NODE_NAME, NODE_ITEM
local SKILL_LINE = { [186] = "Mining", [182] = "Herbalism", [393] = "Skinning" }
-- every profession by skill line, and the trainer subName that teaches it
local PROF_LINE = {
  [164] = "Blacksmithing", [165] = "Leatherworking", [171] = "Alchemy", [182] = "Herbalism", [185] = "Cooking",
  [186] = "Mining", [197] = "Tailoring", [202] = "Engineering", [333] = "Enchanting", [356] = "Fishing",
  [393] = "Skinning", [129] = "First Aid",
}
-- substrings of a trainer-flagged NPC's subName ("Miners' League" is no trainer); tools/gather_table.py TRAINER_SUB
local PROF_TRAINER = {
  Blacksmithing = { "Blacksmith" }, Mining = { "Mining Trainer", "Miner" }, Tailoring = { "Tailor" },
  Enchanting = { "Enchant" }, Herbalism = { "Herbalis" }, Skinning = { "Skinning" }, Alchemy = { "Alchemist", "Alchemy" },
  Leatherworking = { "Leatherwork" }, Engineering = { "Engineer" }, Cooking = { "Cook" },
  ["First Aid"] = { "First Aid", "Trauma", "Physician" }, Fishing = { "Fishing" },
}
local PROF_NAMES = {}
for _, n in pairs(PROF_LINE) do PROF_NAMES[n] = true end
local GATHERING = { Mining = true, Herbalism = true, Skinning = true, Fishing = true }
local NEXT_RANK = { [75] = { "Journeyman", 10 }, [150] = { "Expert", 20 }, [225] = { "Artisan", 35 } }
local CITY = {
  [1453] = "Stormwind", [1455] = "Ironforge", [1457] = "Darnassus",
  [1454] = "Orgrimmar", [1456] = "Thunder Bluff", [1458] = "Undercity",
}
Live.CITY = CITY -- UI.lua's professions tile (#52): a capital is not the wilderness

local COLOR = {
  obj = { 1, 1, 1 },
  gather = { 0.45, 0.85, 1 },
  gate = { 1, 0.82, 0.2 },
  urgent = { 1, 0.45, 0.35 },
  mild = { 0.9, 0.85, 0.6 },
  rested = { 0.65, 0.65, 1 },
}

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
Live.step, Live.route, Live.stepIndex = nil, nil, nil
Live.lines, Live.wp = {}, nil
Live.skills = {}         -- "Mining" -> {rank, max}
Live.gates = {}          -- prof key -> {req, id, map, mapName, gap}
Live.target = nil        -- current gather node {key, map, x, y, id, prof, minD}
Live.visited = {}        -- node key -> GetTime() until which it is skipped
Live.kills = {}          -- last 10 kill XP values
Live.lastKill = nil      -- {name, t}
Live.killLog = {}        -- last 10 kills {name, t}
Live.active = nil        -- {q, i, t, mob, reason}: the objective you're fighting for (ActiveQuest)
Live.mobNames = {}       -- npcID -> name (learned from units, or Questie)
Live.status = {}         -- feature -> why it's off (for /dr live)
Live.stepXP = 0          -- XP gained since the step started (GRIND without a level target)

local function okv(v) return v ~= nil and not (issecretvalue and issecretvalue(v)) end
local settings = DR.U.settings
local function enabled() return settings().live ~= false and not (DR.Only and DR.Only.Active()) end -- #839
local function saved()
  if not DingRushLog then return nil end
  local l = DingRushLog.live
  if type(l) ~= "table" then l = {}; DingRushLog.live = l end
  l.gathered = l.gathered or {}  -- itemID -> true
  if l.ratesV ~= 2 then l.rates, l.ratesV = {}, 2 end -- v1 counted every kill: start over
  l.rates = l.rates or {}        -- "q:i" -> {k = kills of that objective's mobs, d = drops}
  l.empty = l.empty or {}        -- node key "map:coord" -> times found empty
  l.mined = l.mined or {}        -- node key -> times gathered there
  return l
end

local function npcIDFromGUID(g)
  if not okv(g) then return nil end
  local kind, _, _, _, _, id = strsplit("-", g)
  if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
  return nil
end

local function mapName(map)
  return DR.ZoneName(map) -- new #115: never "map N"
end

-- #182: while Live:Tick runs (one frame: these can't change inside it) Live.tc keeps what inCombat, busy and
-- stepTimed read, so the tick's parts ask the game once instead of once each
local function inCombat()
  local tc = Live.tc
  if tc and tc.combat ~= nil then return tc.combat end
  local v = (InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and UnitAffectingCombat("player"))
  if tc then tc.combat = v or false end
  return v
end

local function busy()
  local tc = Live.tc
  if tc and tc.busy ~= nil then return tc.busy end
  local v = false
  local dead = UnitIsDeadOrGhost and UnitIsDeadOrGhost("player")
  if tc then tc.dead = dead and true or false end
  if dead then v = true
  else
    local taxi = UnitOnTaxi and UnitOnTaxi("player")
    if tc then tc.taxi = taxi and true or false end
    if taxi then v = true
    elseif IsInInstance and IsInInstance() then v = true end
  end
  if tc then tc.busy = v end
  return v
end

local function fmtNum(n)
  n = floor(n + 0.5)
  if n >= 1000 then return format("%d,%03d", floor(n / 1000), n % 1000) end
  return tostring(n)
end

---------------------------------------------------------------------------
-- Geometry: zone size in yards (#181: DR.Geo's cached transform of the map)
---------------------------------------------------------------------------
local function zoneSize(map)
  return DR.Geo.Size(map)
end

-- Yards between two points on one map, coordinates 0-1.
local function dist01(map, x1, y1, x2, y2)
  local w, h = zoneSize(map)
  if not w then return nil end
  local dx, dy = (x2 - x1) * w, (y2 - y1) * h
  return sqrt(dx * dx + dy * dy)
end

---------------------------------------------------------------------------
-- Skills: GetProfessions/GetProfessionInfo (Mainline), else GetSkillLineInfo (Classic)
---------------------------------------------------------------------------
function Live:ReadSkills()
  local out = {}
  local profs = {}
  if GetProfessions and GetProfessionInfo then
    local a, b, c, d, e = GetProfessions()
    local list = { a, b, c, d, e }
    for i = 1, 5 do
      local idx = list[i]
      if idx then
        local ok, name, _, rank, maxRank, _, _, line = pcall(GetProfessionInfo, idx)
        if ok and rank then
          local pname = PROF_LINE[line] or (PROF_NAMES[name] and name)
          if pname then profs[#profs + 1] = { name = pname, rank = rank, max = maxRank } end
          local key = SKILL_LINE[line] or (name == "Mining" or name == "Herbalism" or name == "Skinning") and name
          if key then out[key] = { rank = rank, max = maxRank } end
        end
      end
    end
  end
  if not next(out) and GetNumSkillLines and GetSkillLineInfo then
    for i = 1, GetNumSkillLines() do
      local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
      if not isHeader and (name == "Mining" or name == "Herbalism" or name == "Skinning") then
        out[name] = { rank = rank, max = maxRank }
      end
      if not isHeader and PROF_NAMES[name] and #profs < 12 then
        local dup = false
        for _, p in ipairs(profs) do if p.name == name then dup = true end end
        if not dup then profs[#profs + 1] = { name = name, rank = rank, max = maxRank } end
      end
    end
  end
  if GetNumSkillLines and GetSkillLineInfo then
    local have = {}
    for _, p in ipairs(profs) do have[p.name] = true end
    for i = 1, GetNumSkillLines() or 0 do
      local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
      if not isHeader and PROF_NAMES[name] and not have[name] then
        have[name] = true
        profs[#profs + 1] = { name = name, rank = rank, max = maxRank }
      end
    end
  end
  self.profs = profs
  if DR.ProfPick then pcall(DR.ProfPick.Remember, profs, UnitLevel and UnitLevel("player")) end -- #105: alts read it
  self.skills = out
  self.skillsT = GetTime()
  self.status.skills = next(out) and "ok" or ((GetProfessions or GetNumSkillLines) and "no gathering skill" or "no skill API")
  self.gatesDirty = true
end

local function colour(skill, req)
  if skill < req then return "red" end
  if skill < req + 25 then return "orange" end
  if skill < req + 50 then return "yellow" end
  if skill < req + 100 then return "green" end
  return "gray"
end

---------------------------------------------------------------------------
-- GatherMate2 nodes, cached per (profession, map)
---------------------------------------------------------------------------
local nodeCache = {} -- gm .. map -> {t, n, x = {}, y = {}, id = {}, key = {}}

local function GM()
  local aa = LibStub and LibStub("AceAddon-3.0", true)
  local gm = aa and aa:GetAddon("GatherMate2", true) or _G.GatherMate2
  if gm and type(gm.gmdbs) == "table" then return gm end
  return nil
end

local function nodeName(gm, prof, id)
  if gm and gm.GetNameForNode then
    local ok, n = pcall(gm.GetNameForNode, gm, prof.gm, id)
    if ok and type(n) == "string" and n ~= "" then return n end
  end
  return NODE_NAME[id] or ("node " .. tostring(id))
end

local function addNode(c, coord, id, key, src)
  local n = c.n + 1
  c.n = n
  -- GatherMate2:DecodeLoc
  c.x[n], c.y[n] = floor(coord / 1000000) / 10000, floor(coord % 1000000 / 100) / 10000
  c.id[n], c.key[n], c.src[n] = id, key, src
  c.count[src] = (c.count[src] or 0) + 1
end

local function addNodes(c, seen, tbl, src)
  if type(tbl) ~= "table" then return end
  for coord, id in pairs(tbl) do
    if type(coord) == "number" and type(id) == "number" and not seen[coord] then
      seen[coord] = true
      addNode(c, coord, id, coord, src)
    end
  end
end

-- DingRush_Nodes' text of a map: a node id, then its spots as xxxxyyyy. A point several veins share is one spot each:
-- the key's last two digits (GatherMate2 leaves them 0) tell them apart.
local function addShipped(c, seen, text)
  local mine, id = {}, nil
  for w in text:gmatch("%d+") do
    if #w < 8 then id = tonumber(w)
    else
      local coord = tonumber(w:sub(1, 4)) * 1000000 + tonumber(w:sub(5)) * 100
      if id and not seen[coord] then
        local k = mine[coord] or 0
        mine[coord] = k + 1
        addNode(c, coord, id, coord + k, "shipped")
      end
    end
  end
end

-- DingRush_Nodes' text for a map ("" = a Classic zone without one); nil: not loaded, or a zone new in Forever.
function Live.ShippedNodes(prof, map)
  local t = type(DR.NodeData) == "table" and DR.NodeData[prof.gm]
  local text = type(t) == "table" and t[map]
  return type(text) == "string" and text or nil
end

-- Whether some node data speaks for this map: no spots there then means none, not "can't tell".
function Live.HasNodeMap(prof, map)
  return type(_G[prof.data]) == "table" or Live.ShippedNodes(prof, map) ~= nil
end

-- Why a map has no node data, for the player.
function Live.NoNodeMap()
  if DR.NodeData then return "No node map for this zone: DingRush's own spots cover the Classic zones, not the new ones." end
  if settings().liveGatherData == false then
    return "No node map for this zone: \"Load mining and herb spots\" is off in the settings."
  end
  return "No node map for this zone: the DingRush Data addon has the Classic zones' spots (or use GatherMate2 with its data)."
end

-- Sources, in order: "own" (your GatherMate2 DB: spots you actually saw), "adhoc" (minimap
-- blips DingRush confirmed where GatherMate2 has nothing), "dump" (GatherMate2_Data), else "shipped" (DingRush_Nodes).
function Live:Nodes(prof, map)
  local ck = prof.gm .. map
  local c = nodeCache[ck]
  local now = GetTime()
  if c and now - c.t < 60 then return c end
  c = { t = now, n = 0, x = {}, y = {}, id = {}, key = {}, src = {}, count = {} }
  local seen = {}
  local gm = GM()
  if gm then
    local db = gm.gmdbs[prof.gm]
    if db then
      local ok, t = pcall(function() return db[map] end) -- __index: GatherMate:GetNodeStorage
      if ok then addNodes(c, seen, t, "own") end
    end
  end
  local ad = self.adhoc[prof.gm]
  if ad then addNodes(c, seen, ad[map], "adhoc") end
  local data = _G[prof.data]
  local dump = type(data) == "table" and data[map]
  local text = not dump and Live.ShippedNodes(prof, map)
  if dump then addNodes(c, seen, dump, "dump") elseif text then addShipped(c, seen, text) end
  nodeCache[ck] = c
  return c
end

-- The node data, with Mining or Herbalism only (a skill learned later loads it then), never in a fight: GatherMate2_Data
-- (its tables only; new #108: a frame of 22 ms, 3.5 MB, so not while resting in town either: retried 10 s later), else
-- DingRush_Nodes, our own spots (about 150 KB), tried once; not installed: as without data.
function Live:LoadGatherData()
  if settings().liveGatherData == false then return end
  if _G.GatherMateData2MineDB or DR.NodeData or self.shippedTried then return end
  if not (C_AddOns and C_AddOns.LoadAddOn) then return end
  if not self.skillsT then pcall(self.ReadSkills, self) end
  local sk = type(self.skills) == "table" and self.skills or {}
  if not (sk.Mining or sk.Herbalism) then
    self.status.gatherData, self.gatherWait = "not needed yet: no Mining or Herbalism", true
    return
  end
  self.gatherWait = nil
  local gm = GM()
  if inCombat() or (gm and IsResting and IsResting()) then
    C_Timer.After(10, DR.Safe("live gather data", function() Live:LoadGatherData() end))
    return
  end
  local ok, loaded, reason
  if gm then ok, loaded, reason = DR.Perf.Load(C_AddOns.LoadAddOn, "GatherMate2_Data") end
  if ok and loaded then self.status.gatherData = "GatherMate2_Data"
  else
    self.shippedTried = true
    ok, loaded, reason = DR.Perf.Load(C_AddOns.LoadAddOn, "DingRush_Nodes")
    self.status.gatherData = (ok and loaded) and "DingRush's own" or ("none (" .. tostring(ok and reason or loaded) .. ")")
  end
  for k in pairs(nodeCache) do nodeCache[k] = nil end
end

---------------------------------------------------------------------------
-- Route helpers
---------------------------------------------------------------------------
local function stepTimed(s)
  if not s then return false end
  if s.timed or s.escort then return true end
  local note = type(s.note) == "string" and s.note:lower() or ""
  if note:find("escort") or note:find("timed") then return true end
  if s.q and C_QuestLog and C_QuestLog.GetTimeAllowed then
    local tc = Live.tc -- #182: once a tick
    if tc and tc.timedQ == s.q then return tc.timed end
    local ok, total = pcall(C_QuestLog.GetTimeAllowed, s.q)
    local v = (ok and okv(total) and type(total) == "number" and total > 0) and true or false
    if tc then tc.timedQ, tc.timed = s.q, v end
    return v
  end
  return false
end

-- #182: the nameplates, once a tick. Live.PlateUnits(): the plate tokens C_NamePlate.GetNamePlates lists (one call),
-- else every existing nameplate1..40 in order. Live.PlatesNow(): DR.Plates() (Core.lua), or nothing without plates.
do
  local EMPTY = {}
  local function byIndex(a, b) return (tonumber(a:match("%d+$")) or 0) < (tonumber(b:match("%d+$")) or 0) end
  function Live.PlateUnits()
    local tc = Live.tc
    if tc and tc.plateUnits then return tc.plateUnits end
    local list
    local NP = C_NamePlate
    if NP and NP.GetNamePlates then
      local ok, l = pcall(NP.GetNamePlates)
      if ok and type(l) == "table" then
        list = {}
        for _, p in ipairs(l) do
          local u = type(p) == "table" and (p.namePlateUnitToken or (p.UnitFrame and p.UnitFrame.unit))
          u = DR.Plain(u)
          if type(u) == "string" then list[#list + 1] = u end
        end
        if #list == 0 and #l > 0 then list = nil end -- plates without tokens: ask each unit
      end
    end
    if not list then
      list = {}
      if UnitExists then
        for i = 1, 40 do
          local u = "nameplate" .. i
          if DR.Plain(UnitExists(u)) then list[#list + 1] = u end
        end
      end
    end
    if #list > 1 then tsort(list, byIndex) end
    if tc then tc.plateUnits = list end
    return list
  end
  function Live.PlatesNow()
    local tc = Live.tc
    if tc and tc.plates then return tc.plates end
    local list = #Live.PlateUnits() == 0 and EMPTY or DR.Plates()
    if tc then tc.plates = list end
    return list
  end
end

-- The next n distinct maps on the route from the current step on.
function Live:NextMaps(n)
  local out, seen = {}, {}
  local r, i0 = self.route, self.stepIndex
  if not (r and r.steps and i0) then
    if self.step and self.step.map then out[1] = self.step.map end
    return out
  end
  for i = i0, min(#r.steps, i0 + K.GATE_LOOKAHEAD) do
    local m = r.steps[i].map
    if m and not seen[m] and not CITY[m] then
      seen[m] = true
      out[#out + 1] = m
      if #out >= n then break end
    end
  end
  return out
end

-- First city on the route ahead: name, steps away.
function Live:CityAhead()
  local r, i0 = self.route, self.stepIndex
  if not (r and r.steps and i0) then return nil end
  for i = i0, min(#r.steps, i0 + K.GATE_LOOKAHEAD) do
    local s = r.steps[i]
    if s.map and CITY[s.map] then return CITY[s.map], i - i0 end
    if (s.type == "HEARTH" or s.type == "FLY") and type(s.to) == "string" then
      for _, name in pairs(CITY) do
        if s.to:find(name, 1, true) then return name, i - i0 end
      end
    end
  end
  return nil
end

---------------------------------------------------------------------------
-- Skill gates: the next zones' nodes are mostly above your skill
---------------------------------------------------------------------------
function Live:ComputeGates()
  self.gatesDirty = false
  self.gates = {}
  local gm = GM()
  for _, prof in ipairs(GATHER) do
    local s = self.skills[prof.key]
    local reqs = REQ[prof.gm]
    if s and s.rank then
      for _, m in ipairs(self:NextMaps(2)) do
        local c = self:Nodes(prof, m)
        local total, open, lockedBy = 0, 0, {}
        for i = 1, c.n do
          local req = reqs[c.id[i]]
          if req then
            total = total + 1
            if req <= s.rank then open = open + 1
            else lockedBy[req] = (lockedBy[req] or 0) + 1 end
          end
        end
        if total >= 5 and open * 2 < total then
          local bestReq, bestN, bestID = nil, 0, nil
          for req, n in pairs(lockedBy) do
            if n > bestN or (n == bestN and req < bestReq) then bestReq, bestN = req, n end
          end
          for i = 1, c.n do if reqs[c.id[i]] == bestReq then bestID = c.id[i] break end end
          self.gates[prof.key] = {
            req = bestReq, id = bestID, name = nodeName(gm, prof, bestID), map = m,
            mapName = mapName(m), gap = bestReq - s.rank, share = bestN / total,
          }
          break
        end
      end
    end
  end
end

-- #153: the locals the later parts of Live use (each re-localizes them from Live._)
Live._ = {}
Live._.REQ = REQ
Live._.NODE_ITEM, Live._.ITEM_TIER, Live._.GATHER, Live._.PROF_LINE = NODE_ITEM, ITEM_TIER, GATHER, PROF_LINE
Live._.PROF_TRAINER, Live._.GATHERING, Live._.NEXT_RANK, Live._.CITY = PROF_TRAINER, GATHERING, NEXT_RANK, CITY
Live._.COLOR, Live._.okv, Live._.settings, Live._.enabled, Live._.saved = COLOR, okv, settings, enabled, saved
Live._.npcIDFromGUID, Live._.mapName, Live._.inCombat, Live._.busy = npcIDFromGUID, mapName, inCombat, busy
Live._.fmtNum, Live._.zoneSize, Live._.dist01, Live._.colour = fmtNum, zoneSize, dist01, colour
Live._.nodeCache, Live._.GM, Live._.nodeName, Live._.stepTimed = nodeCache, GM, nodeName, stepTimed
