-- DingRush's data plugins: Questie is the source when loaded, else DingRush's own
-- LoadOnDemand addons (tools/plugin.py); Data:Want(level) loads the bracket, Data:Register takes its tables.
-- Plugin kinds, toc keys and world-data layout: docs/DATA-SOURCES.md, Data plugins.
local ADDON, DR = ...
local format, pairs, ipairs, type, tonumber, tostring, pcall = string.format, pairs, ipairs, type, tonumber, tostring, pcall

local Data = { list = nil, brackets = {}, active = nil, zones = nil, source = nil, routes = nil, gen = 0, stats = {} }
DR.Data = Data

local function say(msg) if DR.Print then DR.Print(msg) end end

-- C_AddOns.X (Mainline), else the old global X
local function api(name)
  local C = _G.C_AddOns
  local f = type(C) == "table" and C[name]
  if type(f) == "function" then return f end
  f = _G[name]
  return type(f) == "function" and f or nil
end
Data.Api = api

local function isLoaded(name)
  local f = api("IsAddOnLoaded")
  if not f then return false end
  local ok, a = pcall(f, name)
  return ok and a and true or false
end

---------------------------------------------------------------------------
-- What is installed: every addon whose .toc has X-DingRush-Kind
---------------------------------------------------------------------------
local function meta(name, field)
  local f = api("GetAddOnMetadata")
  if not f then return nil end
  local ok, v = pcall(f, name, field)
  return ok and type(v) == "string" and v ~= "" and v or nil
end

function Data:List(fresh)
  if self.list and not fresh then return self.list end
  local out = {}
  local num, info = api("GetNumAddOns"), api("GetAddOnInfo")
  local n = num and tonumber((select(2, pcall(num)))) or 0
  for i = 1, n do
    local ok, name, _, _, loadable, reason = pcall(info, i)
    if ok and type(name) == "string" and name:find("^DingRush_") then
      local kind = meta(name, "X-DingRush-Kind")
      if kind then
        local e = { name = name, kind = kind, faction = meta(name, "X-DingRush-Faction"),
          race = meta(name, "X-DingRush-Race"), loadable = loadable, reason = reason }
        local lv = meta(name, "X-DingRush-Levels")
        local lo, hi
        if lv then lo, hi = lv:match("^(%d+)%-(%d+)$") end -- (not `lv and lv:match()`: that keeps one value)
        e.lo, e.hi = tonumber(lo), tonumber(hi)
        local keys = meta(name, "X-DingRush-Keys")
        if keys then
          e.keys = {}
          for k in keys:gmatch("[^,%s]+") do e.keys[k] = true end
        end
        out[#out + 1] = e
      end
    end
  end
  self.list = out
  return out
end

-- Load one addon; true when its files ran (now or before).
function Data:Load(name)
  if isLoaded(name) then return true, "loaded before" end
  local f = api("LoadAddOn")
  if not f then return false, "no LoadAddOn" end
  self.loading = name
  local ok, loaded, reason = DR.Perf.Load(f, name) -- #1012: "login: load <name>" in debug mode
  self.loading = nil
  if not ok then
    DR:Error("data load " .. name, loaded)
    return false, "error"
  end
  self.stats[name] = loaded and "loaded" or ("not loaded: " .. tostring(reason))
  return loaded and true or false, reason
end

---------------------------------------------------------------------------
-- Data:Register: what a data file hands over while it loads
---------------------------------------------------------------------------
local ENT = { quest = "quest", npc = "npc", object = "object", item = "item" }

function Data:Register(m, t)
  if type(m) ~= "table" or type(t) ~= "table" then return end
  if m.kind == "zones" then
    self.zones = type(t.areaToUi) == "table" and t.areaToUi or nil
  elseif self.WORLD[m.kind] then
    self:UseWorld(m, t) -- new #9
  elseif m.kind == "quests" then
    local b = { name = self.loading or m.name, meta = m, lo = tonumber(m.lo) or 1, hi = tonumber(m.hi) or 60,
      side = m.side, idx = {}, num = {}, packed = type(m.packed) == "table" and m.packed or {} }
    for e in pairs(ENT) do
      b[e] = type(t[e]) == "table" and t[e] or {}
      local fi, nums = {}, {}
      for i, f in ipairs(m.fields and m.fields[e] or {}) do fi[f] = i end
      for _, f in ipairs(m.numbers and m.numbers[e] or {}) do nums[f] = true end
      b.idx[e], b.num[e] = fi, nums
    end
    self.brackets[b.name or (tostring(m.side) .. tostring(m.lo))] = b
    self.gen = self.gen + 1
  end
  -- (a warm file of an old build calls this with kind "warm": it registers nothing; re-run tools/warm.py --emit)
end

---------------------------------------------------------------------------
-- The QuestieDB stand-ins
-- QuestieDB never returns nil for these two (normalize.lua)
local NEVER_NIL = { startedBy = true, finishedBy = true, objectives = true }

-- Packed spawns (tools/plugin.py pack): {[zone] = "x,y;x,y"} in tenths of a percent -> {[zone] = {{x, y}, ...}}.
-- Kept while something holds the result (weak values), so a bracket costs its packed strings, not a table per point.
local unpacked = setmetatable({}, { __mode = "v" })
local function unpackSpawns(v)
  if type(v) ~= "table" then return v end
  local u = unpacked[v]
  if u then return u end
  u = {}
  for zone, txt in pairs(v) do
    if type(txt) == "string" then
      local pts = {}
      for x, y in txt:gmatch("(%d+),(%d+)") do pts[#pts + 1] = { tonumber(x) / 10, tonumber(y) / 10 } end
      u[zone] = pts
    else
      u[zone] = txt
    end
  end
  unpacked[v] = u
  return u
end
Data.UnpackSpawns = unpackSpawns

local function makeDB(e)
  local DB = { __dingrush = true }
  local function find(id)
    for _, b in pairs(Data.brackets) do
      local row = b[e][id]
      if row then return row, b end
    end
    return nil
  end
  function DB.Get(id, field)
    local row, b = find(id)
    if not row then return nil end
    local i = b.idx[e][field]
    local v = i and row[i]
    if v == nil then
      if b.num[e][field] then return 0 end
      if NEVER_NIL[field] and e == "quest" then return {} end
    elseif b.packed[e] and b.packed[e][field] then
      return unpackSpawns(v)
    end
    return v
  end
  function DB.GetAll(id, fields) -- packed as Questie's: values plus n
    if not find(id) then return nil end
    fields = fields or {}
    local out = { n = #fields }
    for k = 1, out.n do out[k] = DB.Get(id, fields[k]) end
    return out
  end
  function DB.Exists(id) return find(id) ~= nil end
  local cache, cacheMap, cacheGen
  function DB.GetAllIds(hashmap) -- Questie's contract: the ascending list, or with true the {[id] = true} map
    if not (cache and cacheGen == Data.gen) then
      local seen, ids = {}, {}
      for _, b in pairs(Data.brackets) do
        for id in pairs(b[e]) do
          if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
        end
      end
      table.sort(ids)
      cache, cacheMap, cacheGen = ids, seen, Data.gen
    end
    if hashmap == true then return cacheMap end
    return cache
  end
  return DB
end
Data.QuestDB, Data.NpcDB, Data.ObjectDB, Data.ItemDB = makeDB("quest"), makeDB("npc"), makeDB("object"), makeDB("item")
Data.ZoneDB = { __dingrush = true, GetUiMapIdByAreaId = function(_, area)
  local z = Data.zones
  return z and z[tonumber(area) or area] or nil
end }

-- Questie's ZoneDB:GetDungeons() ({[area] = ...} of the dungeons): here the areas of the core's DingRushDungeons.
function Data.ZoneDB:GetDungeons()
  local out, dd = {}, _G.DingRushDungeons
  for _, d in ipairs(type(dd) == "table" and type(dd.list) == "table" and dd.list or {}) do
    if type(d) == "table" and tonumber(d.area) then out[tonumber(d.area)] = d.key or true end
  end
  return out
end

-- A stand-in for a Questie module (Router.lua's questie() asks when Questie isn't loaded).
function Data.Module(name)
  if name == "ZoneDB" and Data.zones then return Data.ZoneDB end
  return nil
end

-- new #9: Questie's module when Questie is loaded, else the stand-in (the same fallback as Router.lua's questie()).
-- Every helper that maps an area to a UiMap goes through here (Live, Craft, Fishing, Navigator, Waste).
function Data.Questie(name)
  local QL = _G.QuestieLoader
  if type(QL) == "table" and QL.ImportModule then
    local ok, m = pcall(QL.ImportModule, QL, name)
    if ok and type(m) == "table" then return m end
  end
  return Data.Module(name)
end

-- The UiMap of a QuestieDB area ID (the zone of a spawn) through Data.Questie("ZoneDB"); nil when nothing knows it.
-- cache: an optional table the caller keeps ({[area] = ui | false}); nothing is cached while there is no ZoneDB at
-- all (Questie or the plugin may still come) or while it can't answer yet (#1326: before Questie's own start it errors).
function Data.AreaUi(area, cache)
  if area == nil then return nil end
  local u = cache and cache[area]
  if u ~= nil then return u or nil end
  local Z = Data.Questie("ZoneDB")
  if not (type(Z) == "table" and Z.GetUiMapIdByAreaId) then return nil end
  local ok, v = pcall(Z.GetUiMapIdByAreaId, Z, area)
  local ui = ok and type(v) == "number" and v > 0 and v or nil
  if cache and ok then cache[area] = ui or false end
  return ui
end
-- #1326: can areas be mapped now? A "no spawn on this map" worked out before that must not be kept.
local zonesOf
function Data.ZonesReady()
  local Z = Data.Questie("ZoneDB")
  if not (type(Z) == "table" and Z.GetUiMapIdByAreaId) then return false end
  if zonesOf ~= Z and pcall(Z.GetUiMapIdByAreaId, Z, 12) then zonesOf = Z end
  return zonesOf == Z
end

local GLOBALS = { "QuestDB", "NpcDB", "ObjectDB", "ItemDB" }
function Data:Install()
  for _, g in ipairs(GLOBALS) do
    if _G[g] == nil then _G[g] = self[g] end
  end
end
function Data:Uninstall()
  if self.Unoverlay then self:Unoverlay() end
  for _, g in ipairs(GLOBALS) do
    if _G[g] == self[g] then _G[g] = nil end
  end
end

-- Questie (QuestieDB's tables) is there and not ours
-- Questie's database is loaded (QuestieDB is an OptionalDep, so it ran before this file), or its tables are there
function Data.HasQuestie()
  if isLoaded("QuestieDB") then return true end
  local Q = _G.QuestDB
  return type(Q) == "table" and not Q.__dingrush and Q.Get ~= nil
end

---------------------------------------------------------------------------
-- World data: DingRush_Data's tables (supply, roads, fish, places, dungeons, hints, V6 facts), one Data:Register
-- each; loaded with or without Questie. Layout and fallbacks: docs/DATA-SOURCES.md, Data plugins.
Data.world = {}
Data.WORLD = { supply = true, roads = true, fish = true, places = true, dungeons = true, hints = true,
  services = true, graveyards = true, transports = true, qflags = true, droppers = true, respawn = true, binds = true,
  objectives = true, races = true, waits = true, questdeps = true,
  disenchant = true }

-- #780: DingRush_Quests {[id] = {deps, gates, chain, fix, row}, partial?} through a proxy over _G.QuestDB (never written):
-- the deps for every quest (unlisted: none; partial: a field it lacks is the core's), fix over Questie's (#788), row for a
-- quest Questie lacks (#546). Layout: docs/DATA-SOURCES.md, DingRush_Quests.
local OV_ZERO = { requiredLevel = 1, questLevel = 1, requiredRaces = 1, requiredClasses = 1, zoneOrSort = 1, sourceItemId = 1,
  nextQuestInChain = 1, specialFlags = 1, questFlags = 1, parentQuest = 1, breadcrumbForQuestId = 1 }
local function ovField(row, field)
  local v = row[field]
  if v == nil then
    if OV_ZERO[field] then return 0 end
    if NEVER_NIL[field] then return {} end
  end
  return v
end
local FIX = { requiredClasses = true, zoneOrSort = true, objectives = true, startedBy = true }
local DEP = { preQuestSingle = true, preQuestGroup = true, exclusiveTo = true, nextQuestInChain = true,
  breadcrumbForQuestId = true, childQuests = true, inGroupWith = true, gates = true, chain = true }
local function depVal(d, field)
  local v = d and d[field]
  if v == nil and OV_ZERO[field] then return 0 end
  return v
end

local function makeProxy(Q, deps)
  local partial = deps.partial == true
  local known = {} -- id -> true / false: does Q know it (asked once per row id)
  local function ours(id) -- the row when Q does not know the id
    local d = deps[id]
    local row = type(d) == "table" and d.row
    if not row then return nil end
    local k = known[id]
    if k == nil then
      local ok, v
      if type(Q.Exists) == "function" then ok, v = pcall(Q.Exists, id) else ok, v = pcall(Q.Get, id, "name") end
      k = ok and v ~= nil and v ~= false
      known[id] = k
    end
    return not k and row or nil
  end
  local function one(id, d, f, r, row) -- field f of id: d its record, r Questie's value, row the row it lacks
    if DEP[f] and (not partial or (d and d[f] ~= nil)) then return depVal(d, f) end
    local fx = d and d.fix
    if fx and FIX[f] and fx[f] ~= nil then return fx[f] end
    if row then return ovField(row, f) end
    return r
  end
  local P = setmetatable({}, { __index = Q }) -- anything else (GetByIndex, IdsByName, __dingrush) is Q's
  function P.Get(id, field)
    local d = deps[id]
    if type(d) ~= "table" then d = nil end
    if DEP[field] and (not partial or (d and d[field] ~= nil)) then return depVal(d, field) end
    local v = Q.Get(id, field)
    return one(id, d, field, v, v == nil and d and d.row and ours(id) or nil)
  end
  function P.Exists(id)
    if type(Q.Exists) == "function" and Q.Exists(id) then return true end
    local d = deps[id]
    return (type(d) == "table" and d.row ~= nil) or Q.Get(id, "name") ~= nil
  end
  if type(Q.GetAll) == "function" then
    function P.GetAll(id, fields)
      local r = Q.GetAll(id, fields)
      local d = deps[id]
      if type(d) ~= "table" then d = nil end
      local row = r == nil and d and d.row and ours(id) or nil
      if r == nil and not row then return nil end
      local out = { n = r and r.n or #fields }
      for i = 1, #fields do out[i] = one(id, d, fields[i], r and r[i], row) end
      return out
    end
  end
  if type(Q.GetAllIds) == "function" then
    local listIn, listOut, mapIn, mapOut -- merged once per Questie result
    function P.GetAllIds(hashmap)
      local r = Q.GetAllIds(hashmap)
      if type(r) ~= "table" then return r end
      if hashmap == true then
        if r ~= mapIn then
          local out = {}
          for id, v in pairs(r) do out[id] = v end
          for id in pairs(deps) do if not out[id] and ours(id) then out[id] = true end end
          mapIn, mapOut = r, out
        end
        return mapOut
      end
      if r ~= listIn then
        local seen, out, add = {}, {}, false
        for i, id in ipairs(r) do seen[id] = true; out[i] = id end
        for id in pairs(deps) do
          if not seen[id] and ours(id) then out[#out + 1] = id; add = true end
        end
        if add then table.sort(out) end
        listIn, listOut = r, out
      end
      return listOut
    end
  end
  return P
end

local proxies, proxyDeps = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
-- The quest database DingRush reads: nil without one, _G.QuestDB without DingRush_Quests, else its proxy (one per
-- QuestDB and DingRush_Quests table, so an identity cache keyed on it sees a swap).
function Data.Quests()
  local Q = _G.QuestDB
  if type(Q) ~= "table" then return nil end
  local deps = Data.world.questdeps
  if type(deps) ~= "table" or type(Q.Get) ~= "function" then return Q end
  local P = proxies[Q]
  if P and proxyDeps[P] == deps then return P end
  P = makeProxy(Q, deps)
  proxies[Q], proxyDeps[P] = P, deps
  return P
end
-- A database by its global name ("QuestDB", "NpcDB", ...), the quest one through Data.Quests().
function Data.DB(name)
  if name == "QuestDB" then return Data.Quests() end
  return _G[name]
end

-- The plugin's dungeons part into DingRushDungeons (the core's); the layout is in docs/DATA-SOURCES.md.
function Data.MergeDungeons(t, dd)
  dd = dd or _G.DingRushDungeons
  if type(dd) ~= "table" or type(t) ~= "table" then return 0 end
  local n = 0
  local bt, ent = type(t.bosses) == "table" and t.bosses or {}, type(t.entrances) == "table" and t.entrances or {}
  for _, d in ipairs(type(dd.list) == "table" and dd.list or {}) do
    if type(d) == "table" then
      local e = ent[d.key]
      if type(e) == "table" and e[1] and not (d.map and d.x and d.y) then
        d.map, d.x, d.y, d.es = e[1], e[2], e[3], d.es or e[4] or "pin"
        n = n + 1
      end
      -- #294: the outer door where players walk in first ({map, x, y} after the entrance's four)
      if type(e) == "table" and e[5] and not d.door then d.door = { e[5], e[6], e[7] }; n = n + 1 end
      local list = d.key ~= nil and bt[d.key]
      if type(list) == "table" and not (type(d.bosses) == "table" and #d.bosses > 0) then
        local own = {}
        for _, b in ipairs(list) do if type(b) == "table" then own[#own + 1] = b end end
        d.bosses = own
        n = n + #own
      end
      for _, b in ipairs(type(d.bosses) == "table" and d.bosses or {}) do
        local q = type(b) == "table" and b.npc and bt[b.npc]
        if type(q) == "table" and b.quests == nil then b.quests = q; n = n + 1 end
      end
    end
  end
  -- #1557: a raid is in no list; its bosses go to its client row, for the map window (DingRush_Dungeons/Raid.lua)
  for key, m in pairs(type(dd.maps) == "table" and dd.maps or {}) do
    if m.kind == "raid" and type(bt[key]) == "table" and not m.bosses then m.bosses = bt[key]; n = n + 1 end
  end
  if type(t.items) == "table" then
    if type(dd.items) ~= "table" then dd.items = {} end
    for id, v in pairs(t.items) do
      local it = dd.items[id]
      if type(v) == "table" then
        if it == nil then
          -- (#114: the plugin's row itself, not a copy; nothing writes into an item's row: block_cold114 7)
          dd.items[id] = v
          n = n + 1
        elseif type(it) == "table" then
          for k, x in pairs(v) do if it[k] == nil then it[k] = x; n = n + 1 end end
        end
      elseif type(it) == "table" and it.name == nil and type(v) == "string" then
        it.name = v
        n = n + 1
      end
    end
  end
  -- #115: gear sets ({[setID] = {name, pieces = {item}}}) and each wing's own creatures ({[key] = {npc}}: the first one
  -- seen inside names the wing); #217: dungeon quests' reward choices ({[quest] = {item}})
  for _, k in ipairs({ "sets", "wings", "rewards", "dquests", "dqboss", "qwing" }) do
    if type(t[k]) == "table" then
      if type(dd[k]) ~= "table" then dd[k] = {} end
      for id, v in pairs(t[k]) do
        if dd[k][id] == nil then dd[k][id] = v; n = n + 1 end
      end
    end
  end
  return n
end

function Data:UseWorld(m, t)
  local k = m.kind
  self.world[k] = t
  self.worldMeta = self.worldMeta or {}
  self.worldMeta[k] = { made = m.made, source = m.source, from = self.loading }
  -- #13's plugin API: the folder is a data plugin (listed by /dr data); one entry per addon, its parts in `provides`
  local PL, name = DR.Plugins, self.loading or "DingRush_Data"
  if PL and PL.Register then
    local e = PL.kinds and PL.kinds.data and PL.kinds.data[name]
    if e then
      e.provides[#e.provides + 1] = k
    else
      PL:Register({ kind = "data", name = name, addon = name, source = m.source, provides = { k } })
    end
  end
  if k == "supply" then
    if type(t.items) == "table" and type(t.npcs) == "table" then
      t.made, t.source = t.made or m.made, t.source or m.source
      _G.DingRushSupplyData = t
    end
  elseif k == "roads" then
    local R = DR.Roads
    if R and R.Use and R.data == nil then R:Use(nil) end -- a graph built before goes (the next draw builds this one)
  elseif k == "fish" then
    if DR.Fishing and DR.Fishing.SeedsChanged then DR.Fishing.SeedsChanged() end
  elseif k == "places" then
    if DR.Nodes and DR.Nodes.UseSpots then DR.Nodes.UseSpots(t.masters) end
  elseif k == "dungeons" then
    local ok, err = pcall(Data.MergeDungeons, t)
    if not ok then DR:Error("data dungeons", err) end
    if DR.Dungeon and DR.Dungeon.Dirty then DR.Dungeon.Dirty() end -- new #27: the gear card is built again
  end
end

-- #115: ATT's objective places of quest q ({it = start item, o = {[idx] = {k, t, at = {{uiMap, x, y}}}}}), nil without
-- the plugin's Objectives.lua (built with --with-att) or for a quest it has nothing for.
function Data.Objectives(q)
  local t = Data.world.objectives
  return type(t) == "table" and t[q] or nil
end

-- What the plugin gave for kind k (nil without it).
function Data.World(k) return Data.world[k] end

-- Load every installed DingRush_Data with world data (kind "data"), Questie or not. Returns how many are loaded.
function Data:LoadWorld()
  local n = 0
  for _, e in ipairs(self:List()) do
    if e.kind == "data" or e.kind == "zones" then
      if self:Load(e.name) then n = n + 1 end
    end
  end
  return n
end

---------------------------------------------------------------------------
-- Brackets
---------------------------------------------------------------------------
local function myFaction()
  local f = UnitFactionGroup and UnitFactionGroup("player")
  return f == "Horde" and "Horde" or "Alliance"
end

-- The installed bracket addon for a level and faction (the highest one above 60).
function Data:BracketFor(level, faction)
  local best, top
  for _, e in ipairs(self:List()) do
    if e.kind == "quests" and e.faction == faction and e.lo and e.hi then
      if level >= e.lo and level <= e.hi then best = e end
      if not top or e.hi > top.hi then top = e end
    end
  end
  if not best and top and level > top.hi then best = top end
  return best
end

-- Drop every bracket but `keep`; the live router's caches go with them.
function Data:DropExcept(keep)
  local n = 0
  for name in pairs(self.brackets) do
    if name ~= keep then self.brackets[name] = nil; n = n + 1 end
  end
  if n > 0 then self.gen = self.gen + 1 end
  return n
end

function Data:Changed()
  local L = DR.Replan and DR.Replan.live
  if type(L) == "table" then
    L.facts, L.index, L.guardIdx, L.guardDB = {}, nil, nil, nil
    L.guardFr, L.guardFrDB = nil, nil -- #115: the friendly index of the camp rule (GUARD.FriendlyIdx)
  end
end

-- Make the bracket of `level` the one in memory. Returns the bracket's addon name, or nil and why.
function Data:Want(level, faction)
  if self.source ~= "plugin" and not self.overOn then return nil, "questie" end
  level = tonumber(level) or (UnitLevel and UnitLevel("player")) or 1
  faction = faction or myFaction()
  local e = self:BracketFor(level, faction)
  if not e then return nil, "no data addon for " .. faction .. " level " .. tostring(level) end
  if self.active == e.name and self.brackets[e.name] then return e.name end
  if InCombatLockdown and InCombatLockdown() then
    self.pending = level
    return nil, "in a fight"
  end
  if not self.brackets[e.name] then
    if isLoaded(e.name) then
      -- dropped earlier in this session: its file ran already
      if not self.saidReload then
        self.saidReload = true
        say(format("the quest data for level %d was dropped earlier: /reload to load it again", level))
      end
      return nil, "dropped"
    end
    local ok, why = self:Load(e.name)
    if not ok then return nil, tostring(why) end
    if not self.brackets[e.name] then return nil, "registered nothing" end
  end
  local was = self.active
  self.active = e.name
  self:DropExcept(e.name)
  self:Install() -- QuestieDB's globals, once there is data behind them
  if self.overOn then self:Overlay() end -- with Questie: ours first, Questie's for the rest (DataOver.lua)
  if was ~= e.name then self:Changed() end
  return e.name
end

---------------------------------------------------------------------------
-- Routes (#109)
-- A character's value by its exact Name-Realm key only; a table with a `guid` must match it too.
function DR.ForChar(tbl)
  if type(tbl) ~= "table" then return nil end
  local key = DR.CharKey()
  local v = tbl[key]
  if v == nil then return nil end
  if type(v) == "table" and type(v.guid) == "string" and UnitGUID then
    local ok, g = pcall(UnitGUID, "player")
    g = ok and DR.Plain and DR.Plain(g) or nil
    if type(g) == "string" and g ~= v.guid then return nil end
  end
  return v, key
end

-- #188: the planner's per-character dungeon data is personal: it ships in DingRush_Routes (Chars.lua) and goes into
-- DingRushDungeons.chars once that loads; without it chars stays empty. Returns how many went in.
function Data:MergeChars()
  local C, dd = _G.DingRushChars, _G.DingRushDungeons
  if type(C) ~= "table" or type(dd) ~= "table" then return 0 end
  if type(dd.chars) ~= "table" then dd.chars = {} end
  local n = 0
  for k, v in pairs(C) do
    if type(v) == "table" then dd.chars[k] = v; n = n + 1 end
  end
  return n
end

-- Load the routes addon that has this character's exact key; drop the other characters' routes it brought.
-- Its per-character dungeon data goes into DingRushDungeons.chars (#188, Data:MergeChars).
function Data:LoadRoutes()
  local key = DR.CharKey()
  self.routesKey = key
  local found
  for _, e in ipairs(self:List()) do
    if e.kind == "routes" then
      found = found or e
      -- #13: a routes addon emitted since then registers a seed plugin (Plugins.lua), whose route goes in at the
      -- seeding step after this; one from before sets DingRushRoutes itself (the drop below is for that one)
      if e.keys and e.keys[key] then
        local ok, why = self:Load(e.name)
        self.routes = ok and e.name or nil
        if ok then
          local R = _G.DingRushRoutes
          if type(R) == "table" then
            for k in pairs(e.keys) do
              if k ~= key and R[k] ~= nil and not (type(R[k]) == "table" and R[k].source == "live") then R[k] = nil end
            end
          end
          if type(DingRushDB) == "table" then DingRushDB.hadRoutes = true end
          local okC, err = pcall(self.MergeChars, self)
          if not okC then DR:Error("data chars", err) end
          -- loaded without its Chars.lua: a .toc file added since the game started (a /reload doesn't read new .toc files). Said once a session.
          if okC and _G.DingRushChars == nil and not self.saidChars then
            self.saidChars = true
            say("DingRush_Routes came without your characters' dungeon data (Chars.lua): exit and restart the game "
              .. "(a /reload is not enough) after an update, or re-run tools/emit.py.")
          end
        else
          DR:Debug("routes addon " .. e.name .. " not loaded: " .. tostring(why))
        end
        return ok
      end
    end
  end
  -- #188: no routes addon for this character (a release copy without the personal folder, a friend's): the table
  -- exists for the live router and the warm start
  if _G.DingRushRoutes == nil then _G.DingRushRoutes = {} end
  -- the routes addon is gone, or the planner planned this character: say so once per session. A friend's character is neither.
  local dd = _G.DingRushDungeons
  local planned = type(dd) == "table" and DR.ForChar(dd.chars) ~= nil
  if not found and ((type(DingRushDB) == "table" and DingRushDB.hadRoutes) or planned) and not self.saidRoutes then
    self.saidRoutes = true
    say("DingRush_Routes is not installed, so the planner's routes are not loaded (the live router plans here). "
      .. "Link the folder into Interface\\AddOns and restart the game.")
  end
  return false
end

---------------------------------------------------------------------------
-- Warm starts (#122)
-- A seed plugin (DingRush_Seeds; pipeline in Plugins.lua). Without it the router plans from where you stand.

---------------------------------------------------------------------------
-- Login: pick the source, say it once
---------------------------------------------------------------------------
local NOTES = {
  -- (no note for "plugin": a release ships its own quest data, #1528)
  none = "DingRush's quest data (the DingRush_Data folders) is missing or turned off, so it only follows a route it "
    .. "already has. Reinstall DingRush, or install Questie, then exit and restart the game.",
}
Data.NOTES = NOTES
-- new #9: what the live router needs when it has neither (Router.lua's LiveCan, the NOW card's line)
Data.NEEDS = "quest data: reinstall DingRush, or install Questie"
Data.NEEDS_LINE = "No quest data: reinstall DingRush"

function Data:Start()
  self:List(true)
  local any
  for _, e in ipairs(self.list) do if e.kind == "quests" then any = true end end
  self.source = Data.HasQuestie() and "questie" or any and "plugin" or "none"
  self.overOn = self.source == "questie" and any or nil
  local okW, errW = pcall(self.LoadWorld, self) -- new #9: Questie or not (loaded at ADDON_LOADED already)
  if not okW then DR:Error("data world", errW) end
  if self.overOn then self:Want() end
  if self.source == "plugin" then
    local got, why = self:Want()
    if not got and why ~= "in a fight" then
      -- listed but not loadable (disabled, or no bracket for this faction): as if there were none
      DR:Debug("quest data: " .. tostring(why))
      self.source = "none"
    end
  end
  local db = type(DingRushDB) == "table" and DingRushDB or nil
  if db and db.dataSaid ~= self.source then
    db.dataSaid = self.source
    if NOTES[self.source] then say(NOTES[self.source]) end
  end
  return self.source
end

-- A key with the realm later than at login (GetRealmName was empty at login on 22 Nov): the routes again.
function Data:RecheckKey()
  if self.routesKey == DR.CharKey() then return false end
  local realmCame = type(self.routesKey) == "string" and self.routesKey:find("%-$") ~= nil -- #185
  local had = self.routes
  self:LoadRoutes()
  local N = DR.Nav
  local PL = DR.Plugins -- #13: the seed pipeline
  local seed = PL and PL.seed
  if self.routes and not had and N and N.Load
    and (not N.route or N.route.source == "live" or (seed and N.route == seed.route)) then
    if seed then PL:Drop() end -- #122: its own route came after all
    if PL then PL:SeedLogin() end -- (a routes addon of #13 is a seed plugin: its route goes in here)
    N:Load()
    if DR.UI and DR.UI.Refresh then DR.UI:Refresh() end
  elseif seed and not self.routes then -- #122: the seed moves to the full key
    PL:Rekey(DR.CharKey())
    if N and N.Load and N.route == seed.route then N:Load() end
  end
  if realmCame then self:Tidy() end
  return true
end

-- #185: once the key has its realm, only this character's route stays in memory (DingRushRoutes is not saved);
-- the stale empty-realm key of DingRushDB.taxi goes, its nodes folded into the full key first.
function Data:Tidy()
  local key = DR.CharKey()
  if type(key) ~= "string" or key:find("%-$") or key:find("^%?") then return false end
  local R = _G.DingRushRoutes
  if type(R) == "table" then
    local drop = {}
    for k in pairs(R) do if k ~= key then drop[#drop + 1] = k end end
    for _, k in ipairs(drop) do R[k] = nil end
  end
  local T = type(DingRushDB) == "table" and DingRushDB.taxi
  if type(T) == "table" then
    local name = key:match("^(.-)%-")
    local stale = name and T[name .. "-"]
    local full = T[key]
    if stale ~= nil and type(full) == "table" then
      if type(stale) == "table" then
        for node, v in pairs(stale) do if full[node] == nil then full[node] = v end end
      end
      T[name .. "-"] = nil
    end
  end
  return true
end

-- #185: the other faction's NPC rows of SupplyData (row[2] = "A", "H" or "AH") are never read for this
-- character (Supply and Setup test row[2] against the faction); 10 s after login they are dropped.
function Data:PruneSupply()
  local sd = _G.DingRushSupplyData
  local npcs = type(sd) == "table" and sd.npcs
  if type(npcs) ~= "table" or sd.pruned then return 0 end
  local fac = UnitFactionGroup and DR.Plain and DR.Plain(UnitFactionGroup("player")) or nil
  if fac ~= "Horde" and fac ~= "Alliance" then return 0 end
  local mine = fac == "Horde" and "H" or "A"
  local drop = {}
  for id, row in pairs(npcs) do
    if type(row) == "table" and type(row[2]) == "string" and not row[2]:find(mine, 1, true) then drop[#drop + 1] = id end
  end
  for _, id in ipairs(drop) do npcs[id] = nil end
  sd.pruned = fac
  return #drop
end

-- new #9: the world data before anything reads it (every core file has run; DingRush_Data depends on DingRush)
DR:On("ADDON_LOADED", function(_, name)
  if name ~= ADDON then return end
  local ok, err = pcall(DR.Perf.Step, "Data.LoadWorld", Data.LoadWorld, Data)
  if not ok then DR:Error("data world", err) end
end)

-- before the navigator's own login handler (Data.lua comes before Navigator.lua in the .toc)
DR:On("PLAYER_LOGIN", function()
  -- #181: Geo.lua is a new .toc file; after a /reload without a full game restart the client doesn't load it.
  -- Say so once, and stand in a Geo that knows no maps (every distance nil, as for a map the client can't place).
  if not DR.Geo then
    DR.Geo = setmetatable({}, { __index = function() return function() return nil end end })
    DR.Print("|cffff4040DingRush was updated with a new file: exit and restart the game (a /reload is not enough). "
      .. "Distances are off until then.|r")
  end
  local step = DR.Perf.Step -- #1012: each step timed in debug mode
  local ok, err = pcall(step, "Data.Start", Data.Start, Data)
  if not ok then DR:Error("data start", err) end
  ok, err = pcall(step, "Data.LoadRoutes", Data.LoadRoutes, Data)
  if not ok then DR:Error("data routes", err) end
  if DR.Plugins then -- #13: no route of its own -> a seed plugin's route (personal routes, then a warm start)
    ok, err = pcall(step, "Plugins.SeedLogin", DR.Plugins.SeedLogin, DR.Plugins)
    if not ok then DR:Error("data seed", err) end
  end
  ok, err = pcall(step, "Data.Tidy", Data.Tidy, Data) -- #185
  if not ok then DR:Error("data tidy", err) end
  if C_Timer then
    C_Timer.After(10, DR.Safe("data prune", function()
      local ok2, err2 = pcall(Data.PruneSupply, Data)
      if not ok2 then DR:Error("data prune", err2) end
    end))
  end
end)
DR:On("PLAYER_ENTERING_WORLD", function()
  if Data.routesKey and C_Timer then
    C_Timer.After(5, DR.Safe("data key", function() Data:RecheckKey() end))
  end
end)
DR:On("PLAYER_LEVEL_UP", function(_, level)
  local lv = tonumber(DR.Plain and DR.Plain(level) or level)
  if Data.source == "plugin" or Data.overOn then Data:Want(lv) end
  -- (#13: then Plugins.lua's handler: a seed past its levels makes way for the next one)
end)
DR:On("PLAYER_REGEN_ENABLED", function()
  if Data.pending and (Data.source == "plugin" or Data.overOn) then
    local lv = Data.pending
    Data.pending = nil
    Data:Want(lv)
  end
end)

DR.commands = DR.commands or {}
DR.commands.data = function()
  local src = Data.source or "?"
  say("quest data: " .. (src == "questie" and (Data.over and "DingRush_Data, Questie for the rest" or "Questie")
    or src == "plugin" and "DingRush_Data (Questie not loaded)" or "none (reinstall DingRush, or install Questie)"))
  if src == "plugin" or Data.over then
    local b = Data.active and Data.brackets[Data.active]
    say(format("  bracket: %s%s; area table %s", tostring(Data.active or "none"),
      b and format(" (levels %d-%d)", b.lo, b.hi) or "", Data.zones and "loaded" or "missing"))
  end
  local wm, parts = Data.worldMeta or {}, {}
  for _, k in ipairs({ "supply", "roads", "fish", "places", "dungeons", "hints", "services", "graveyards",
    "qflags", "droppers", "respawn", "binds", "objectives", "races", "waits" }) do
    if Data.world[k] then parts[#parts + 1] = k end
  end
  say("  world data: " .. (#parts > 0 and (table.concat(parts, ", ") .. " (" .. tostring((wm[parts[1]] or {}).from
    or "DingRush_Data") .. ")") or "none (py -3.14 tools/plugin.py builds DingRush_Data)"))
  say("  routes: " .. (Data.routes and (Data.routes .. " for " .. tostring(Data.routesKey))
    or ("none for " .. tostring(DR.CharKey()))))
  local PL = DR.Plugins -- #13: the plugins, the seed in charge, what is missing
  local w = PL and PL.seed
  if PL then
    for _, line in ipairs(PL:StatusLines()) do say(line) end
    for _, line in ipairs(PL:Missing()) do say("  missing: " .. line) end
  end
  local upd, mem = api("UpdateAddOnMemoryUsage"), api("GetAddOnMemoryUsage")
  if upd and mem then
    pcall(upd)
    local parts = {}
    for _, n in ipairs({ ADDON, "DingRush_Data", Data.active or "", Data.routes or "", w and w.addon or "" }) do
      if n ~= "" and isLoaded(n) then
        local ok, kb = pcall(mem, n)
        if ok and tonumber(kb) then parts[#parts + 1] = format("%s %.0f KB", n, kb) end
      end
    end
    if #parts > 0 then say("  memory: " .. table.concat(parts, ", ")) end
  end
end
