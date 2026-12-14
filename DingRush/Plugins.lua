-- DingRush's plugin API (new #13): the core is the live router; everything precomputed is a plugin.
--   DingRush_RegisterPlugin{ kind = "seed" | "data" | "hubs", name = "...", version = ..., ... }  -> true | false, why
-- The contract is SPEC.md "Plugin API"; the kinds are at Plugins:Register, a seed's fields at Plugins:Ask.
local _, DR = ...
local format, pairs, ipairs, type, tonumber, tostring, pcall = string.format, pairs, ipairs, type, tonumber, tostring, pcall
local floor, max = math.floor, math.max

local Plugins = { API = 2, kinds = { seed = {}, data = {}, hubs = {} }, seed = nil, why = nil, gen = 0, refused = {} }
DR.Plugins = Plugins
local KINDS = { seed = true, data = true, hubs = true }


-- a set from a list or a set ({"a", "b"} or {a = true}); nil stays nil
local function asSet(v)
  if type(v) == "string" then
    local t = {}
    for k in v:gmatch("[^,%s]+") do t[k] = true end
    return t
  end
  if type(v) ~= "table" then return nil end
  local t = {}
  for k, x in pairs(v) do
    if type(k) == "number" and type(x) == "string" then t[x] = true elseif x then t[k] = true end
  end
  return t
end

-- kind "seed": a route to start from (DingRush_Routes, DingRush_Seeds, DingRush_Warm_*; Plugins:Ask); "data": a world-data
-- pack read through Data's QuestDB / NpcDB / ObjectDB / ItemDB facades; "hubs": quest-hub blocks (Plugins:Hubs). rank: default 50.
function Plugins:Register(p)
  if type(p) ~= "table" then return false, "not a table" end
  local kind, name = p.kind, p.name
  local function refuse(why)
    self.refused[#self.refused + 1] = format("%s (%s): %s", tostring(name), tostring(kind), why)
    if DR.Debug then DR:Debug("plugin refused: " .. self.refused[#self.refused]) end
    return false, why
  end
  if not KINDS[kind] then return refuse("unknown kind") end
  if type(name) ~= "string" or name == "" then return refuse("no name") end
  if tonumber(p.api) and tonumber(p.api) > self.API then return refuse("needs a newer DingRush (plugin API " .. p.api .. ")") end
  if kind == "seed" and type(p.Seed) ~= "function" then return refuse("a seed plugin needs Seed(state)") end
  if kind == "hubs" and (type(p.blocks) ~= "table" or (p.faction ~= "Alliance" and p.faction ~= "Horde")) then
    return refuse("a hubs plugin needs its faction and blocks")
  end
  p.rank = tonumber(p.rank) or 50
  p.addon = p.addon or (DR.Data and DR.Data.loading) or name
  if kind == "seed" or kind == "hubs" then
    p.lo, p.hi = tonumber(p.lo), tonumber(p.hi)
  end
  if kind == "seed" then p.chars, p.combos = asSet(p.chars), asSet(p.combos) end
  self.kinds[kind][name] = p
  self.gen = self.gen + 1
  return true
end

function Plugins:Get(kind, name)
  local k = self.kinds[kind]
  return k and k[name] or nil
end

-- The plugins of a kind in rank order (then by name).
function Plugins:List(kind)
  local out = {}
  for _, p in pairs(self.kinds[kind] or {}) do out[#out + 1] = p end
  table.sort(out, function(a, b)
    if (a.rank or 50) ~= (b.rank or 50) then return (a.rank or 50) < (b.rank or 50) end
    return a.name < b.name
  end)
  return out
end

-- A hubs plugin (API 2, new #50; DingRush_Hubs, tools/hubs.py): faction, lo, hi, made, par (60 numbers, k XP/h),
-- run (yd/s its yards were walked at), blocks = { [ID] = { zone, band, q, line, k, fix, yd, ... } }: IDs and numbers.
-- -> the faction's merged blocks (the lowest rank wins an ID), par, run; or nil. Hubs.Catalogue reads it (new #51).
function Plugins:Hubs(faction)
  local blocks, par, run, n = {}, nil, nil, 0
  local list = self:List("hubs")
  for i = #list, 1, -1 do
    local p = list[i]
    if p.faction == faction then
      for id, b in pairs(p.blocks) do blocks[id] = b; n = n + 1 end
      if type(p.par) == "table" then par = p.par end
      if tonumber(p.run) then run = tonumber(p.run) end
    end
  end
  if n == 0 then return nil end
  return blocks, par, run
end

_G.DingRush_RegisterPlugin = function(p) return Plugins:Register(p) end
_G.DingRush_PluginAPI = Plugins.API

---------------------------------------------------------------------------
-- The state a seed is asked with
---------------------------------------------------------------------------
local function plain(v) return DR.Plain and DR.Plain(v) or v end

-- level with the fraction of XP into it (8.5 = half way through 8)
local function levelNow()
  local lv = tonumber(UnitLevel and plain(UnitLevel("player"))) or 1
  local x, m = tonumber(UnitXP and plain(UnitXP("player"))), tonumber(UnitXPMax and plain(UnitXPMax("player")))
  if x and m and m > 0 then lv = lv + math.min(0.99, x / m) end
  return lv
end

-- { key = "Name-Realm", guid, race = race ID, class = "WARRIOR", faction = "Alliance" | "Horde", level (with the
-- fraction of XP into it, or the new level on a level-up), log = DingRushLog, settings = DingRushDB.settings }
function Plugins:State(level)
  local race, class, faction, guid
  if UnitRace then
    local ok, _, _, id = pcall(UnitRace, "player")
    race = ok and tonumber(plain(id)) or nil
  end
  if UnitClass then
    local ok, _, c = pcall(UnitClass, "player")
    c = ok and plain(c) or nil
    class = type(c) == "string" and c or nil
  end
  if UnitFactionGroup then
    local ok, f = pcall(UnitFactionGroup, "player")
    f = ok and plain(f) or nil
    faction = (f == "Horde" or f == "Alliance") and f or nil
  end
  if UnitGUID then
    local ok, g = pcall(UnitGUID, "player")
    g = ok and plain(g) or nil
    guid = type(g) == "string" and g or nil
  end
  return { key = DR.CharKey(), guid = guid, race = race, class = class, faction = faction or "Alliance",
    level = tonumber(level) or levelNow(), log = type(DingRushLog) == "table" and DingRushLog or nil,
    settings = type(DingRushDB) == "table" and type(DingRushDB.settings) == "table" and DingRushDB.settings or nil }
end

-- Whether plugin p is for this state (its metadata), and why not.
local function covers(p, st)
  if p.faction and st.faction and p.faction ~= st.faction then return false, "for " .. p.faction end
  local lv = floor(tonumber(st.level) or 1)
  if (p.lo and lv < p.lo) or (p.hi and lv > p.hi) then return false, format("for levels %s-%s", p.lo or 1, p.hi or 60) end
  if p.chars and not p.chars[st.key] then return false, "no route for " .. tostring(st.key) end
  if p.combos and not p.combos[tostring(st.race) .. ":" .. tostring(st.class)] then
    return false, "no route for " .. tostring(st.race) .. ":" .. tostring(st.class)
  end
  return true
end

-- Ask seed plugin p (scored against the live plan; the lowest rank is asked first). -> route | nil, why
-- Seed(state) -> route | nil, why (route.ids: ID-only steps resolved by Plugins.Resolve; route.seed = { lo, hi, key, addon });
-- Expired(route, state) -> bool (default: the level is above route.seed.hi); source, faction, lo, hi, chars, combos: asked only for those
function Plugins:Ask(p, st)
  local ok, why = covers(p, st)
  if not ok then return nil, why end
  local okC, r, why2 = pcall(p.Seed, st)
  if not okC then
    DR:Error("seed " .. tostring(p.name), r)
    return nil, "error"
  end
  if type(r) ~= "table" or type(r.steps) ~= "table" or #r.steps == 0 then return nil, why2 or "no route" end
  -- a route that carries its character's GUID is that character's only (DR.ForChar)
  if type(r.guid) == "string" and st.guid and r.guid ~= st.guid then return nil, "another character's route (GUID)" end
  r.source = r.source or p.source or "plan"
  r.seed = type(r.seed) == "table" and r.seed or {}
  r.seed.plugin = p.name
  r.seed.lo, r.seed.hi = tonumber(r.seed.lo), tonumber(r.seed.hi)
  return r
end

-- Put route r of plugin p in as this character's route. An ID-only route (route.ids = true: the warm starts) has its steps
-- resolved first; a route with its own places (the personal planner routes) goes in as it is.
function Plugins:Install(r, p, st)
  if r.ids then
    local okR, err = pcall(Plugins.Resolve, r)
    if not okR then DR:Error("seed resolve", err) end
  end
  _G.DingRushRoutes = _G.DingRushRoutes or {}
  _G.DingRushRoutes[st.key] = r
  self.seed = { route = r, plugin = p, name = p.name, key = st.key, lo = r.seed.lo, hi = r.seed.hi,
    addon = r.seed.addon or p.addon }
  self.why = nil
  return true
end

-- Ask the seed plugins in rank order; the first route goes in. -> true, plugin name | false, why
function Plugins:SeedNow(level)
  local st = self:State(level)
  local whys = {}
  for _, p in ipairs(self:List("seed")) do
    local r, why = self:Ask(p, st)
    if r then
      self:Install(r, p, st)
      return true, p.name
    end
    whys[#whys + 1] = p.name .. ": " .. tostring(why)
  end
  self.why = #whys > 0 and table.concat(whys, "; ") or "no seed plugin installed"
  return false, self.why
end

-- At login (Data, after the routes addon loads): no route of this character's own (exact key, DR.ForChar) -> a seed,
-- put in as DingRushRoutes[key] and kept as Plugins.seed. With no plugin the live router plans from where you stand
-- (colder) and Plugins:Missing says what is missing.
function Plugins:SeedLogin()
  if DR.ForChar and DR.ForChar(_G.DingRushRoutes) ~= nil then return false, "own route" end
  return self:SeedNow()
end

local function liveState()
  local RP = DR.Replan
  local L = RP and RP.LiveState and RP:LiveState()
  return type(L) == "table" and L or nil
end

-- Drop the seed: out of DingRushRoutes (when it is the route). true when it was the route in charge.
function Plugins:Drop()
  local w = self.seed
  self.seed = nil
  if not w then return false end
  local R = _G.DingRushRoutes
  local was = type(R) == "table" and R[w.key] == w.route
  if was then R[w.key] = nil end
  return was
end

-- The character key gained its realm after login (Data:RecheckKey): the seed moves to the full key.
function Plugins:Rekey(key)
  local w = self.seed
  if not w or w.key == key then return false end
  local R = _G.DingRushRoutes
  if type(R) == "table" and R[w.key] == w.route then R[w.key], R[key] = nil, w.route end
  w.key = key
  return true
end

function Plugins:Expired(w, level)
  local p = w.plugin
  if p and type(p.Expired) == "function" then
    local ok, v = pcall(p.Expired, w.route, self:State(level))
    if ok then return v and true or false end
    DR:Error("seed expired " .. tostring(p.name), v)
  end
  local hi = tonumber(w.hi)
  return hi ~= nil and floor(tonumber(level) or 1) > hi
end

-- A level-up past the seed (Expired): it is dropped and the plugins are asked again, over no route or a live one. Not
-- in a fight or while the live router builds a plan: then again 5 s later (or when the fight ends).
function Plugins:Level(level)
  local w = self.seed
  level = tonumber(level) or floor(levelNow())
  if not w or not self:Expired(w, level) then return false end
  local L = liveState()
  if (InCombatLockdown and InCombatLockdown()) or (L and (L.co or L.ready)) then
    self.pending = level
    if C_Timer and not self.retry then
      self.retry = true
      C_Timer.After(5, DR.Safe("seed retry", function()
        Plugins.retry = nil
        local lv = Plugins.pending
        if lv then Plugins.pending = nil; Plugins:Level(lv) end
      end))
    end
    return false
  end
  self.pending = nil
  local N = DR.Nav
  local was = self:Drop()
  local cur = N and N.route
  local got = false
  if was or not cur or cur.source == "live" then got = self:SeedNow(level) end
  if (was or got) and N and N.Load then
    N:Load()
    if N.logReady and N.SkipSatisfied then N:SkipSatisfied(true) end
    if DR.UI and DR.UI.Refresh then DR.UI:Refresh() end
  end
  return got
end

DR:On("PLAYER_LEVEL_UP", function(_, level)
  if not Plugins.seed then return end
  local ok, err = pcall(Plugins.Level, Plugins, tonumber(plain(level)))
  if not ok then DR:Error("seed level", err) end
end)
DR:On("PLAYER_REGEN_ENABLED", function()
  if not Plugins.pending then return end
  local lv = Plugins.pending
  Plugins.pending = nil
  local ok, err = pcall(Plugins.Level, Plugins, lv)
  if not ok then DR:Error("seed level", err) end
end)

-- A warm route (tools/warm.py) carries quest, NPC, object and item IDs, no names or map positions. When it goes in, each step
-- gets them from QuestDB / NpcDB / ObjectDB / ItemDB, the core's TRAVEL_DATA and C_Map. Texts carry tokens {q:ID} {npc:ID}
-- {obj:ID} {item:ID} {map:ID}. A step that needs a place and gets none is marked noPos.
do
  local NEEDS_POS = { ACCEPT = true, TURNIN = true, COMPLETE = true, GRIND = true, TRAIN = true, BIND = true,
    LOGOFF = true, GETFP = true, FLY = true, RUN = true }
  local NO_POS = "no map position: install Questie (or the DingRush_Data addons) for it"
  local NO_DOCK = "no map position: this boat's docks are not in DingRush's travel data yet"
  local MAX_PTS = 400      -- spawn points looked at per ID
  local AREA_YD = 120      -- the spawns around the chosen one that make a hunt area's centre

  local function qget(db, id, field)
    local D = DR.Data.DB(db)
    if not (type(D) == "table" and D.Get and id) then return nil end
    local ok, v = pcall(D.Get, id, field)
    if ok then return v end
    return nil
  end
  local function zoneDB()
    local QL = _G.QuestieLoader
    if type(QL) == "table" and QL.ImportModule then
      local ok, m = pcall(QL.ImportModule, QL, "ZoneDB")
      if ok and type(m) == "table" and m.GetUiMapIdByAreaId then return m end
    end
    local D = DR.Data
    local m = D and D.Module and D.Module("ZoneDB")
    return type(m) == "table" and m.GetUiMapIdByAreaId and m or nil
  end

  local hasPos = DR.U.hasPos

  -- {zone = {{x, y}, ...}} (QuestieDB spawns, triggerEnd[2]) -> points {map, x, y, id}, appended to out
  local function addPoints(out, spawns, Z, uiOf, id)
    if type(spawns) ~= "table" or not Z then return end
    local n = 0
    for area, pts in pairs(spawns) do
      local ui = uiOf[area]
      if ui == nil then
        local ok, v = pcall(Z.GetUiMapIdByAreaId, Z, area)
        ui = ok and type(v) == "number" and v > 0 and v or false
        uiOf[area] = ui
      end
      if ui and type(pts) == "table" then
        for _, p in ipairs(pts) do
          local x, y = type(p) == "table" and tonumber(p[1]), type(p) == "table" and tonumber(p[2])
          if x and y and x >= 0 and y >= 0 then
            n = n + 1
            if n > MAX_PTS then return end
            out[#out + 1] = { map = ui, x = x, y = y, id = id }
          end
        end
      end
    end
  end

  -- the flight master's place from the core's travel data (DR.TRAVEL_DATA.fms), for a PC without the world data
  local fmsOf
  local function fmsPoint(npc)
    if fmsOf == nil then
      fmsOf = {}
      local T = DR.TRAVEL_DATA
      for _, f in ipairs(T and T.fms or {}) do
        if type(f) == "table" and f[1] then fmsOf[f[1]] = { map = f[2], x = f[3], y = f[4], node = f[6] } end
      end
    end
    return fmsOf[npc]
  end

  local function linkRow(id)
    local T = DR.TRAVEL_DATA
    for _, l in ipairs(T and T.links or {}) do
      if type(l) == "table" and l[1] == id then return l end
    end
    return nil
  end

  -- The point of pts nearest to ref (the first without one).
  local function nearest(pts, ref)
    if #pts == 0 then return nil end
    local PD = DR.Nav and DR.Nav.PointDistance
    local best, bd = nil, nil
    if hasPos(ref) and PD then
      for _, p in ipairs(pts) do
        local d = PD(ref, p)
        if d and (not bd or d < bd) then best, bd = p, d end
      end
    end
    best = best or pts[1]
    return { map = best.map, x = best.x, y = best.y, id = best.id }
  end

  -- A hunt area: the spawn that costs the least detour between the steps around it (a, b: the resolved steps before
  -- and after; the planner chose its area for that), on the step's own map (hunt = UiMap ID) when it has spawns there;
  -- then the centre of the spawns within max(AREA_YD, radius) of it.
  local function huntPick(pts, a, b, hunt, radius)
    if #pts == 0 then return nil end
    if hunt then
      local on = {}
      for _, p in ipairs(pts) do if p.map == hunt then on[#on + 1] = p end end
      if #on > 0 then pts = on end
    end
    local PD = DR.Nav and DR.Nav.PointDistance
    if not PD then return nearest(pts, nil) end
    local best, bc = nil, nil
    for _, p in ipairs(pts) do
      local da = hasPos(a) and PD(a, p) or nil
      local db = hasPos(b) and PD(p, b) or nil
      local c = (da or 0) + (db or 0) + ((da or db) and 0 or 1e9)
      if not bc or c < bc then best, bc = p, c end
    end
    local r = max(AREA_YD, tonumber(radius) or 0)
    local sx, sy, n = 0, 0, 0
    for _, p in ipairs(pts) do
      if p.map == best.map then
        local d = PD(best, p)
        if d and d <= r then sx, sy, n = sx + p.x, sy + p.y, n + 1 end
      end
    end
    if n == 0 then return { map = best.map, x = best.x, y = best.y } end
    return { map = best.map, x = floor(sx / n * 100 + 0.5) / 100, y = floor(sy / n * 100 + 0.5) / 100 }
  end

  local function name(kind, id)
    id = tonumber(id)
    if not id then return nil end
    local v
    if kind == "q" then
      v = qget("QuestDB", id, "name")
      if type(v) ~= "string" and C_QuestLog and C_QuestLog.GetTitleForQuestID then
        local ok, t = pcall(C_QuestLog.GetTitleForQuestID, id)
        v = ok and t or nil
      end
    elseif kind == "npc" then
      v = qget("NpcDB", id, "name")
      if type(v) ~= "string" then local f = fmsPoint(id); v = f and f.node or nil end -- a flight master: its node
    elseif kind == "obj" then v = qget("ObjectDB", id, "name")
    elseif kind == "item" then
      v = qget("ItemDB", id, "name")
      if type(v) ~= "string" and C_Item and C_Item.GetItemNameByID then
        local ok, t = pcall(C_Item.GetItemNameByID, id)
        v = ok and t or nil
      end
    elseif kind == "map" then
      local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(id)
      v = type(info) == "table" and info.name or nil
    end
    return type(v) == "string" and v ~= "" and v or nil
  end
  local FALLBACK = { q = "quest %d", npc = "NPC %d", obj = "object %d", item = "item %d", map = "map %d" }
  local function expand(text)
    if type(text) ~= "string" or not text:find("{", 1, true) then return text end
    return (text:gsub("{(%a+):(%d+)}", function(kind, id)
      if not FALLBACK[kind] then return nil end
      return name(kind, id) or format(FALLBACK[kind], tonumber(id))
    end))
  end

  -- "Scout through the Fargodeep Mine" -> "the Fargodeep Mine" (tools/questdb.py explore_name, shortly)
  local VERBS = { "fully explore ", "explore ", "scout through ", "scout out ", "scout ", "locate ", "find ", "enter ",
    "go to ", "search for ", "search ", "discover ", "investigate ", "reach " }
  local function exploreName(text)
    local t = tostring(text or ""):gsub("^%s+", ""):gsub("[%s%.]+$", "")
    local low = t:lower()
    for _, v in ipairs(VERBS) do
      if low:sub(1, #v) == v and #t > #v then t = t:sub(#v + 1); break end
    end
    t = t:gsub("%s+explored$", ""):gsub("%s+visited$", "")
    return t ~= "" and t or nil
  end

  local TEXTS = { "note", "why", "to", "at", "fallback", "explore", "name" }
  local HUNT = { COMPLETE = true, GRIND = true }

  -- Resolve route r's steps in place. -> resolved, unresolved (counts of steps that needed a place)
  -- Pass 1: the fixed places (givers, takers, trainers, inns, flight masters, docks), each the spawn nearest the step before.
  -- Pass 2: the hunt areas between them. Pass 3: a COMPLETE with nothing to hunt stands where its quest's other step is.
  function Plugins.Resolve(r)
    if type(r) ~= "table" or type(r.steps) ~= "table" then return 0, 0 end
    local Z = zoneDB()
    local uiOf = {}
    local pm, px, py = DR.Pos and DR.Pos()
    local here = pm and px and { map = pm, x = px, y = py } or nil
    local got, miss = 0, 0
    local steps = r.steps
    local function spawnsOf(db, id, out) addPoints(out, qget(db, id, "spawns"), Z, uiOf, id) end
    local function npcPoints(id)
      local out = {}
      spawnsOf("NpcDB", id, out)
      if #out == 0 then
        local f = fmsPoint(id)
        if f then out[1] = { map = f.map, x = f.x, y = f.y, id = id } end
      end
      return out
    end
    local function itemPoints(id, out)
      local nd, od = qget("ItemDB", id, "npcDrops"), qget("ItemDB", id, "objectDrops")
      local k = 0
      for _, n in ipairs(type(nd) == "table" and nd or {}) do
        k = k + 1; if k > 10 then break end
        spawnsOf("NpcDB", n, out)
      end
      for _, o in ipairs(type(od) == "table" and od or {}) do
        k = k + 1; if k > 20 then break end
        spawnsOf("ObjectDB", o, out)
      end
    end
    local function place(s, p)
      s.map, s.x, s.y = p.map, p.x, p.y
      got = got + 1
    end
    local function noPlace(s)
      s.noPos = NO_POS
      miss = miss + 1
    end
    -- pass 1
    local ref, hunts = here, {}
    for i, s in ipairs(steps) do
      if type(s) == "table" then
        for _, f in ipairs(TEXTS) do
          if type(s[f]) == "string" then s[f] = expand(s[f]) end
        end
        if s.q and s.name == nil then s.name = name("q", s.q) end
        local t = s.type
        if NEEDS_POS[t] and not hasPos(s) then
          if HUNT[t] then
            hunts[#hunts + 1] = i
          else
            local p
            local boat = t == "FLY" and s.mode == "boat"
            if boat or (t == "FLY" and s.link) then -- a boat (#64): the docks from the core's travel data
              local l = s.link and linkRow(s.link)
              if l then
                local a, b = { map = l[7], x = l[8], y = l[9], name = l[10] }, { map = l[11], x = l[12], y = l[13], name = l[14] }
                if s.rev then a, b = b, a end
                p = a
                s.dest = s.dest or { map = b.map, x = b.x, y = b.y }
                if s.at == nil then s.at = a.name end
                if s.to == nil then s.to = b.name end
              end
            elseif s.npc then
              p = nearest(npcPoints(s.npc), ref)
            elseif s.object then
              local out = {}
              spawnsOf("ObjectDB", s.object, out)
              p = nearest(out, ref)
            end
            if p then place(s, p)
            elseif boat then -- no world data knows a dock: say what is missing
              s.noPos = NO_DOCK
              miss = miss + 1
            else noPlace(s) end
          end
        end
        if t == "FLY" and s.destNpc and not hasPos(s.dest) then
          local d = nearest(npcPoints(s.destNpc), s)
          if d then s.dest = { map = d.map, x = d.x, y = d.y } end
          local f = fmsPoint(s.destNpc)
          if s.to == nil then s.to = (d and name("map", d.map)) or (f and f.node) or nil end
        elseif t == "HEARTH" and s.destNpc and not hasPos(s.dest) then
          local d = nearest(npcPoints(s.destNpc), nil)
          if d then s.dest = { map = d.map, x = d.x, y = d.y } end
        end
        if hasPos(s) then ref = s end
      end
    end
    -- pass 2: between the resolved places around each hunt (a hunt resolved here counts for the next one)
    local pending = {}
    for _, i in ipairs(hunts) do
      local s = steps[i]
      local a, b = here, nil
      for j = i - 1, 1, -1 do if hasPos(steps[j]) then a = steps[j]; break end end
      for j = i + 1, #steps do
        local n = steps[j]
        if hasPos(n) then b = n; break end
        if type(n) == "table" and n.type == "HEARTH" then break end -- a hearth: the way on starts elsewhere
      end
      local out = {}
      for _, id in ipairs(type(s.mobs) == "table" and s.mobs or {}) do spawnsOf("NpcDB", id, out) end
      for _, id in ipairs(type(s.objs) == "table" and s.objs or {}) do spawnsOf("ObjectDB", id, out) end
      for _, id in ipairs(type(s.items) == "table" and s.items or {}) do itemPoints(id, out) end
      local te = s.q and qget("QuestDB", s.q, "triggerEnd")
      if #out == 0 and type(te) == "table" then -- an explore objective: the place of its trigger
        addPoints(out, te[2], Z, uiOf, nil)
        if s.explore == true then s.explore = exploreName(te[1]) end
      end
      local p = huntPick(out, a, b, tonumber(s.hunt), s.radius)
      if p then place(s, p)
      elseif s.type == "COMPLETE" and s.q then pending[#pending + 1] = s
      else noPlace(s) end
    end
    -- pass 3
    for _, s in ipairs(pending) do
      local o
      for _, n in ipairs(steps) do
        if n ~= s and n.q == s.q and hasPos(n) then o = n; break end
      end
      if o then place(s, o) else noPlace(s) end
    end
    for _, s in ipairs(steps) do
      if type(s) == "table" and s.explore == true then s.explore = "the area" end
    end
    r.resolved = { got = got, miss = miss }
    return got, miss
  end
end

-- Lines naming what this PC lacks for a good start: quest data for the live router, a seed.
function Plugins:Missing()
  local out = {}
  local D = DR.Data
  local src = D and D.source
  if src == "none" or (src == nil and not (D and D.HasQuestie and D.HasQuestie())) then
    out[#out + 1] = "quest data: install Questie or the DingRush data plugin (DingRush_Data) so the live router can plan"
  end
  if not next(self.kinds.seed) then
    out[#out + 1] = "no warm starts: DingRush_Seeds and the DingRush_Warm_* addons are not installed"
  elseif not self.seed and self.why and not (DR.ForChar and DR.ForChar(_G.DingRushRoutes) ~= nil) then
    out[#out + 1] = "no warm start for you: " .. tostring(self.why)
  end
  return out
end

function Plugins:StatusLines()
  local out = {}
  for _, kind in ipairs({ "seed", "data", "hubs" }) do
    local names = {}
    for _, p in ipairs(self:List(kind)) do names[#names + 1] = p.name .. (p.version and (" " .. tostring(p.version)) or "") end
    out[#out + 1] = format("  %s plugins: %s", kind, #names > 0 and table.concat(names, ", ") or "none")
  end
  local w = self.seed
  local wr = w and w.route
  out[#out + 1] = "  seed: " .. (w and format("%s from %s%s (%s)%s", tostring(wr and wr.source or "?"), tostring(w.addon or w.name),
    (w.lo and w.hi) and format(", levels %d-%d", w.lo, w.hi) or "",
    (DR.Nav and DR.Nav.route == wr) and "the route" or "set aside by the live router",
    (wr and wr.resolved and wr.resolved.miss > 0) and format("; %d steps without a map position", wr.resolved.miss) or "")
    or ("none" .. (self.why and (": " .. tostring(self.why)) or "")))
  for _, r in ipairs(self.refused) do out[#out + 1] = "  refused: " .. r end
  return out
end
