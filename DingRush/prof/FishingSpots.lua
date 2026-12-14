-- Fishing, part 2/3 (#153): water spots, safety, the plan, the Cooking tie-in, vendors.
local _, DR = ...
local Fish = DR.Fishing
local floor, min, max, abs, huge = math.floor, math.min, math.max, math.abs, math.huge
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
-- #153: the earlier parts' locals (Fish._)
local RANK_NAME = Fish._.RANK_NAME
local RANK_AT, DOCK, RAW_FISH, GOOD_COLOR = Fish._.RANK_AT, Fish._.DOCK, Fish._.RAW_FISH, Fish._.GOOD_COLOR
local P, num, qdb, mapName, pt, yd = Fish._.P, Fish._.num, Fish._.qdb, Fish._.mapName, Fish._.pt, Fish._.yd
local runSec, store, bestOwnLure = Fish._.runSec, Fish._.store, Fish._.bestOwnLure
-- Water spots. Questie's ZoneDB, else the data plugin's area table (DR.Data.AreaUi, as the router's questie())
local uiOfArea = {}
local function areaUi(area) return DR.Data and DR.Data.AreaUi and DR.Data.AreaUi(area, uiOfArea) or nil end

-- NpcDB spawns of npc as {map, x, y} (friendly to you), else nil.
local function npcSpots(id)
  local fr = qdb("NpcDB", id, "friendlyToFaction")
  local mine = UnitFactionGroup and UnitFactionGroup("player") == "Horde" and "H" or "A"
  if type(fr) == "string" and not fr:find(mine, 1, true) then return {} end
  local spawns = qdb("NpcDB", id, "spawns")
  local out = {}
  if type(spawns) == "table" then
    for area, pts in pairs(spawns) do
      local ui = areaUi(area)
      if ui and type(pts) == "table" then
        for _, p in ipairs(pts) do
          if type(p) == "table" and p[1] and p[2] then out[#out + 1] = { map = ui, x = p[1], y = p[2] } end
        end
      end
    end
  end
  return out
end

local dockCache
local function docks()
  if dockCache then return dockCache end
  local list = {}
  local W = DR.Data and DR.Data.World and DR.Data.World("places")
  local plug = type(W) == "table" and type(W.dock) == "table" and W.dock or {}
  for id in pairs(DOCK) do
    local name = qdb("NpcDB", id, "name")
    local pts = npcSpots(id)
    local d = plug[id] -- new #9: the plugin's spot when NpcDB has none
    if #pts == 0 and type(d) == "table" and tonumber(d[1]) and tonumber(d[2]) and tonumber(d[3]) then
      pts = { { map = d[1], x = d[2], y = d[3] } }
    end
    for _, p in ipairs(pts) do
      list[#list + 1] = { map = p.map, x = p.x, y = p.y, src = "npc", npc = id, npcName = type(name) == "string" and name or nil }
    end
  end
  if _G.NpcDB then dockCache = list end
  return list
end

local function GM()
  local aa = LibStub and LibStub("AceAddon-3.0", true)
  local gm = aa and aa:GetAddon("GatherMate2", true) or _G.GatherMate2
  if gm and type(gm.gmdbs) == "table" then return gm end
  return nil
end

-- #80: seed water by map, built once: {map, x, y, src = "seed", place, pools, q}: FishSpots.lua's few rows (the
-- core's) and, new #9, the data plugin's pool spawns (DingRush_Data fish.rows, same layout). Fish.seedsOff (the
-- test harness) leaves them out.
local seedBy
local function seeds(map)
  if Fish.seedsOff then return {} end
  if not seedBy then
    seedBy = {}
    local W = DR.Data and DR.Data.World and DR.Data.World("fish")
    for _, src in ipairs({ type(DR.FishSeeds) == "table" and DR.FishSeeds or {}, type(W) == "table" and type(W.rows) == "table" and W.rows or {} }) do
      for _, r in ipairs(src) do
        if type(r) == "table" and tonumber(r[1]) and tonumber(r[2]) and tonumber(r[3]) then
          local l = seedBy[r[1]] or {}
          seedBy[r[1]] = l
          l[#l + 1] = { map = r[1], x = r[2], y = r[3], src = "seed", place = r[4] ~= "" and r[4] or nil,
            pools = r[5] ~= "" and r[5] or nil, q = r[6] }
        end
      end
    end
  end
  return seedBy[map] or {}
end
Fish.Seeds = seeds
-- How close counts as "at" spot s: seeds are pools out in the water.
local function nearYd(s) return (s.src == "seed" or s.src == "pool") and Fish.K.SEED_NEAR_YD or Fish.K.NEAR_YD end

-- Known water on map: own casts and swims, seeds, GatherMate2 pools (your own DB: GatherMate2_Data ships no Classic
-- fishing data), dock NPCs. {map, x, y, src, sub?, name?, place?}
local spotCache = {}
-- new #9: the plugin's pools came (Data.lua): the seeds and spots are built again
function Fish.SeedsChanged() seedBy, spotCache, dockCache = nil, {}, nil end
function Fish:Spots(map)
  local now = GetTime()
  local c = spotCache[map]
  if c and now - c.t < 30 and c.n == self.spotsN and c.off == self.seedsOff then return c.list end
  local list = {}
  local l = store()
  for _, s in ipairs(l and l.fishSpots or {}) do
    if s.map == map then
      list[#list + 1] = { map = map, x = s.x, y = s.y, src = (s.n or 0) > 0 and "own" or s.src or "own", sub = s.sub, n = s.n, c = s.c }
    end
  end
  for _, s in ipairs(seeds(map)) do list[#list + 1] = s end
  local gm = GM()
  if gm then
    local ok, t = pcall(function() local db = gm.gmdbs.Fishing; return db and db[map] end)
    if ok and type(t) == "table" then
      local k = 0
      for coord, id in pairs(t) do
        if type(coord) == "number" and k < 200 then
          k = k + 1
          local name
          if gm.GetNameForNode then
            local okN, v = pcall(gm.GetNameForNode, gm, "Fishing", id)
            if okN and type(v) == "string" then name = v end
          end
          list[#list + 1] = { map = map, x = floor(coord / 1000000) / 100, y = floor(coord % 1000000 / 100) / 100,
            src = "pool", name = name }
        end
      end
    end
  end
  for _, d in ipairs(docks()) do if d.map == map then list[#list + 1] = d end end
  for _, s in ipairs(self.extraSpots or {}) do if s.map == map then list[#list + 1] = s end end -- tests
  spotCache[map] = { t = now, list = list, n = self.spotsN, off = self.seedsOff }
  return list
end

-- "Lake Everstill" / "Lakeshire, Redridge Mountains" / "by Lee Brown": where a spot is.
function Fish.Place(s, myMap)
  local N = DR.Nav
  local sub = s.sub
  if not (type(sub) == "string" and sub ~= "") and not s.place and N and N.SubzoneAt then sub = N.SubzoneAt(s.map, s.x, s.y) end
  local place = (type(s.place) == "string" and s.place ~= "" and s.place) or (type(sub) == "string" and sub ~= "" and sub)
    or (s.name and (s.name .. " pool")) or (s.npcName and ("by " .. s.npcName)) or format("%.0f, %.0f", s.x, s.y)
  if myMap and s.map ~= myMap then
    local zn = mapName(s.map)
    if zn and zn ~= place then place = place .. ", " .. zn end
  end
  return place
end

-- #80: "Menethil shore (Wetlands 12,53)": the place, the zone and the map coordinates.
function Fish.Where(s)
  return format("%s (%s %d,%d)", Fish.Place(s, s.map), DR.ZoneName(s.map), floor(s.x + 0.5), floor(s.y + 0.5))
end

-- "in ~25 min", "in ~2 h", "in ~1.5 h"
function Fish.Eta(sec)
  local m = (tonumber(sec) or 0) / 60
  if m < 1.5 then return "now" end
  if m < 90 then return format("in ~%d min", floor(m + 0.5)) end
  local h = floor(m / 30 + 0.5) / 2
  return format("in ~%s h", h == floor(h) and format("%d", h) or format("%.1f", h))
end

local function spotKey(s) return format("%d:%.1f:%.1f", s.map, s.x, s.y) end

-- Safety (#80): hostile NPC spawns near the water (QuestieDB NpcDB). Not-friendly NPCs by UiMap (NpcDB zoneID), built once in slices of 400:
-- { [map] = { {id, lo, hi, name?, pts?} } } (tests set Fish.hostileIdx with pts = {{x, y}}).
function Fish:HostileIdx()
  if self.hostileIdx then return self.hostileIdx end
  if self.hostileBuilding then return nil end
  local NpcDB = _G.NpcDB
  if not (NpcDB and NpcDB.GetAllIds and NpcDB.Get and coroutine) then return nil end
  self.hostileBuilding = true
  local mine = UnitFactionGroup and UnitFactionGroup("player") == "Horde" and "H" or "A"
  local idx = {}
  local co = coroutine.create(function()
    local ids = NpcDB.GetAllIds() or {}
    for k = 1, #ids do
      local id = ids[k]
      -- one hostility rule (DR.IsHostileNPC); the faction is read once and kept on the row (#197)
      local fr = qdb("NpcDB", id, "friendlyToFaction")
      if DR.IsHostileNPC(id, DR.HostileInfo(fr), mine) then
        local lo, hi = num(qdb("NpcDB", id, "minLevel")), num(qdb("NpcDB", id, "maxLevel"))
        hi = hi or lo
        local ui = hi and hi >= 2 and areaUi(qdb("NpcDB", id, "zoneID"))
        if ui then
          local l = idx[ui] or {}
          idx[ui] = l
          l[#l + 1] = { id = id, lo = lo or hi, hi = hi, fr = type(fr) == "string" and fr or false }
        end
      end
      if k % 400 == 0 then coroutine.yield() end
    end
  end)
  local function slice()
    local ok, err = coroutine.resume(co)
    if not ok then
      DR:Error("fishing hostile index", err)
      return -- stays "building": not retried this session
    end
    if coroutine.status(co) == "dead" then
      self.hostileIdx, self.hostileBuilding, self.safeCache = idx, false, nil
    else
      C_Timer.After(0, DR.Safe("fishing hostile index", slice))
    end
  end
  slice()
  return self.hostileIdx
end

local ptsCache = {}
local function npcPts(n, map)
  if type(n.pts) == "table" then return n.pts end
  local key = tostring(n.id) .. ":" .. tostring(map)
  local c = ptsCache[key]
  if c then return c end
  c = {}
  local spawns = qdb("NpcDB", n.id, "spawns")
  if type(spawns) == "table" then
    for area, pts in pairs(spawns) do
      if type(pts) == "table" and areaUi(area) == map then
        for _, p in ipairs(pts) do if type(p) == "table" and p[1] and p[2] then c[#c + 1] = { p[1], p[2] } end end
      end
    end
  end
  ptsCache[key] = c
  return c
end

-- The nearest hostile spawn within SAFE_YD of spot at or above your level - 2: {id, name, lo, hi, d},
-- else nil (also while the index builds). Cached by spot and level.
function Fish:Unsafe(spot)
  if not spot then return nil end
  local lvl = UnitLevel and num(UnitLevel("player")) or 1
  local key = spotKey(spot) .. ":" .. tostring(lvl)
  self.safeCache = self.safeCache or {}
  local c = self.safeCache[key]
  if c ~= nil then return c or nil end
  local idx = self:HostileIdx()
  if not idx then return nil end
  local worst
  for _, n in ipairs(idx[spot.map] or {}) do
    if (n.hi or 0) >= lvl - Fish.K.SAFE_BELOW and DR.IsHostileNPC(n.id, n) then
      for _, p in ipairs(npcPts(n, spot.map)) do
        if abs(p[1] - spot.x) < 6 and abs(p[2] - spot.y) < 6 then
          local d = yd(spot, pt(spot.map, p[1], p[2]))
          if d and d <= Fish.K.SAFE_YD and (not worst or d < worst.d) then worst = { id = n.id, name = n.name, lo = n.lo, hi = n.hi, d = d } end
        end
      end
    end
  end
  if worst and not worst.name then
    local nm = qdb("NpcDB", worst.id, "name")
    worst.name = type(nm) == "string" and nm or "hostiles"
  end
  self.safeCache[key] = worst or false
  return worst
end

-- The plan: which spot, how many casts, how far off the route
-- Positioned route stops ahead: {map, x, y, q = quests before it, t = planned seconds before it}.
function Fish:RouteStops(here)
  local N = DR.Nav
  local n = DingRushLog and DingRushLog.nav
  local steps = N and N.route and N.steps
  local out = {}
  if not (n and type(steps) == "table" and n.step and N.HasPos) then return out end
  local quests, t, prev = 0, 0, here
  for j = n.step, min(#steps, n.step + Fish.K.LOOK_STEPS) do
    local s = steps[j]
    local cur = j == n.step
    if type(s) == "table" then
      local okS, sat = pcall(N.Satisfied, N, s, cur, j)
      local okD, dead = pcall(N.Dead, N, s, j)
      if not ((okS and sat) or (okD and dead)) or cur then
        if N.HasPos(s) then
          local p = pt(s.map, s.x, s.y)
          local d = prev and yd(prev, p)
          if prev and not d then break end -- another continent
          t = t + (d and runSec(d) or 0)
          out[#out + 1] = { map = s.map, x = s.x, y = s.y, q = quests, t = t, s = s }
          prev = p
        end
        if s.type == "ACCEPT" or s.type == "COMPLETE" or s.type == "TURNIN" then quests = quests + 1 end
        t = t + (tonumber(s.minutes) or 0) * 60
        if t > Fish.K.LOOK_SEC or s.type == "HEARTH" or s.type == "FLY" then break end
      end
    end
  end
  return out
end

-- Seconds a stop at spot adds to the route, and the stop it comes before (nil: off the route).
local function detourOf(spot, here, stops)
  local best, bestStop
  local prev = here
  local legs = {}
  for _, st in ipairs(stops) do legs[#legs + 1] = { prev, st }; prev = st end
  legs[#legs + 1] = { prev, nil }
  for _, lg in ipairs(legs) do
    local a, b = lg[1], lg[2]
    if a and (a.map == spot.map or (b and b.map == spot.map)) then
      local da = yd(a, spot)
      if da then
        local extra
        if b then
          local db, dab = yd(spot, b), yd(a, b)
          if db and dab then extra = da + db - dab end
        else
          extra = 2 * da
        end
        if extra and (not best or extra < best) then best, bestStop = extra, b or a end
      end
    end
  end
  if not best then return nil end
  return runSec(max(0, best)), bestStop
end
Fish.DetourOf = detourOf -- Craft (#51): the pattern vendor or trainer nearest the route

-- DR.Fishing:Plan(force): the current plan (the row, the tick, tests, /dr live), made again at most every PLAN_EVERY s.
function Fish:Plan(force)
  local now = GetTime()
  local c = self.plan
  -- #133: a skill-up (or any change of the rank Live reads) is a new plan at once
  local rank = self:Skill()
  if not force and c ~= nil and self.planT and now - (self.planChk or self.planT) < Fish.K.PLAN_EVERY and self.planRank == rank then
    return c or nil
  end
  -- #182: past PLAN_EVERY the plan is kept while the bags, gear, skills, step, zone and level stay and you are within
  -- PLAN_MOVE_YD of where it was made (its detours start there), at most PLAN_FLOOR s (PLAN_EVERY with Live's memos off)
  local G, L = DR.Gen, DR.Live
  local key = G and G.Key("bag", "equip", "skills", "step", "zone", "level")
  local map, px, py = DR.Pos()
  map, px, py = P(map), P(px), P(py)
  if not force and c ~= nil and self.planT and self.planRank == rank and key and key == self.planKey
    and not (L and L.noMemo) and now - self.planT < Fish.K.PLAN_FLOOR then
    local w = self.planAt
    local d = (w and map and px and py) and yd(pt(map, px, py), w)
    if (w == nil and not (map and px)) or (d and d <= Fish.K.PLAN_MOVE_YD) then self.planChk = now return c or nil end
  end
  self.planT, self.planChk, self.planRank, self.planKey = now, now, rank, key
  self.planAt = (map and px and py) and pt(map, px, py) or nil
  local ok, p = pcall(self.Compute, self)
  if not ok then DR:Error("fishing plan", p); p = nil end
  self.plan = p or false
  return p
end

local function declinedAt(self, key, now)
  local d = self.declined
  return d and d[key] and d[key] > now
end

-- #80: is zone z worth a fishing stop at rank (gear g): with the best lure you have, else the one
-- to buy (LureToBuy): {lure, buy, bonus}; nil when it can't be fished or skills up too slowly.
function Fish:ZoneFit(rank, to, z, g)
  if not z then return nil end
  local lure = Fish.PickLure(g.lures, rank, g.bonus, z)
  local buy
  if not lure and not g.lureOn then
    buy = Fish.LureToBuy(rank, g.bonus, z)
    if buy and Fish.CatchChance(rank + g.bonus, z) >= 1 then buy = nil end
  end
  local l = lure or buy
  local bonus = g.bonus + max(g.lureBonus, l and l.bonus or 0)
  if not Fish.Casts(rank, min(to, rank + 1), z, bonus) then return nil end
  if Fish.ZoneFactor(rank, z) < Fish.K.WORTH_FACTOR then return nil end
  return { lure = l, buy = buy ~= nil, bonus = bonus }
end

-- #80: every positioned step left on the route, in order: {map, x, y, t = planned seconds before
-- it (travel + each step's minutes; a flight or boat ride and a hearth count too)}. Cached.
function Fish:RouteAhead(here)
  local N = DR.Nav
  local n = DingRushLog and DingRushLog.nav
  local steps = N and N.route and N.steps
  if not (n and type(steps) == "table" and n.step and N.HasPos) then return {} end
  local now = GetTime()
  local c = self.ahead
  if c and c.step == n.step and c.steps == steps and now - c.t < Fish.K.AHEAD_EVERY then return c.list end
  local out, t, prev = {}, 0, here
  for j = n.step, min(#steps, n.step + Fish.K.AHEAD_STEPS) do
    local s = steps[j]
    local cur = j == n.step
    if type(s) == "table" then
      local okS, sat = pcall(N.Satisfied, N, s, cur, j)
      local okD, dead = pcall(N.Dead, N, s, j)
      if cur or not ((okS and sat) or (okD and dead)) then
        if N.HasPos(s) then
          local p = pt(s.map, s.x, s.y)
          local d = prev and yd(prev, p)
          t = t + (d and runSec(d) or 0)
          out[#out + 1] = { map = s.map, x = s.x, y = s.y, t = t }
          prev = p
        end
        t = t + (tonumber(s.minutes) or 0) * 60
        if s.type == "FLY" then
          t = t + (tonumber(s.wait) or 0) + (tonumber(s.ride) or 180)
          local dest = s.dest
          if type(dest) == "table" and dest.map and dest.x and dest.y then
            prev = pt(dest.map, dest.x, dest.y)
            out[#out + 1] = { map = dest.map, x = dest.x, y = dest.y, t = t }
          else
            prev = nil
          end
        elseif s.type == "HEARTH" then
          t, prev = t + 35, nil
        end
      end
    end
  end
  self.ahead = { step = n.step, steps = steps, t = now, list = out }
  return out
end

-- #80: the first water on the route (after skipMap) in a zone worth fishing, at most
-- ROUTE_DETOUR there and back from a route step, safe: {spot, t, detour, z, lure, buy, bonus}.
function Fish:NextOnRoute(plan, here, skipMap)
  local g = plan.gear
  local now = GetTime()
  local n = DingRushLog and DingRushLog.nav
  local ck = format("%s:%s:%d:%d:%s:%s", tostring(n and n.step), tostring(skipMap), plan.rank, g.bonus + bestOwnLure(g),
    tostring(self.spotsN), tostring(self.seedsOff))
  local c = self.nextC
  if c and c.key == ck and now - c.t < Fish.K.AHEAD_EVERY then return c.v or nil end
  local byMap, order = {}, {}
  for _, p in ipairs(self:RouteAhead(here)) do
    if p.map ~= skipMap then
      local l = byMap[p.map]
      if not l then l = {}; byMap[p.map] = l; order[#order + 1] = p.map end
      l[#l + 1] = p
    end
  end
  local found
  for _, m in ipairs(order) do
    local z = Fish.ZoneOf(m)
    local fit = z and self:ZoneFit(plan.rank, plan.to, z, g)
    if fit then
      local cands = {}
      for _, s in ipairs(self:Spots(m)) do
        if not declinedAt(self, spotKey(s), now) then
          local bd, bp
          for _, p in ipairs(byMap[m]) do
            if abs(p.x - s.x) < 20 and abs(p.y - s.y) < 20 then
              local d = yd(p, s)
              if d and (not bd or d < bd) then bd, bp = d, p end
            end
          end
          if bd and runSec(2 * bd) <= Fish.K.ROUTE_DETOUR then cands[#cands + 1] = { s = s, d = bd, p = bp } end
        end
      end
      table.sort(cands, function(a, b) return a.p.t + runSec(a.d) < b.p.t + runSec(b.d) end)
      for i, cd in ipairs(cands) do
        if i > 8 then break end
        if not self:Unsafe(cd.s) then
          found = { spot = cd.s, t = cd.p.t, detour = runSec(2 * cd.d), z = z, lure = fit.lure, buy = fit.buy, bonus = fit.bonus,
            map = m }
          break
        end
      end
      if found then break end
    end
  end
  self.nextC = { key = ck, t = now, v = found or false }
  return found
end

-- #80: the nearest safe water in this zone when it's worth fishing: {spot, d, sec (there and back)}.
function Fish:Nearest(plan, here, map)
  local z = Fish.ZoneOf(map)
  local fit = z and self:ZoneFit(plan.rank, plan.to, z, plan.gear)
  if not fit then return nil end
  local now = GetTime()
  local cands = {}
  for _, s in ipairs(self:Spots(map)) do
    if not declinedAt(self, spotKey(s), now) then
      local d = yd(here, s)
      if d then cands[#cands + 1] = { s = s, d = d } end
    end
  end
  table.sort(cands, function(a, b) return a.d < b.d end)
  for i, cd in ipairs(cands) do
    if i > 8 then break end
    if not self:Unsafe(cd.s) then
      return { spot = cd.s, d = cd.d, sec = runSec(2 * cd.d), z = z, lure = fit.lure, buy = fit.buy, bonus = fit.bonus }
    end
  end
  return nil
end

function Fish:Compute()
  local now = GetTime()
  local rank, cap = self:Skill()
  if not rank or (cap or 0) <= 0 then return nil end
  local to = self:Milestone(rank, cap)
  if rank >= to then return nil end
  local map, px, py = DR.Pos()
  map, px, py = P(map), P(px), P(py)
  local g = self:Gear(rank)
  local plan = { rank = rank, max = cap, to = to, gear = g, spc = Fish.SecPerCast() }
  local br = Fish.BookRank(cap)
  if br then
    if to == cap then plan.bookPast = br.rank end -- #83
  elseif RANK_AT[cap] and to == RANK_AT[cap] then plan.train = RANK_NAME[cap] end
  plan.zHere = map and Fish.ZoneOf(map)
  plan.color = plan.zHere and Fish.ZoneColor(rank, g.bonus + bestOwnLure(g), plan.zHere)
  plan.need = plan.zHere and Fish.LureNeedFor(rank, g, plan.zHere)
  if not (map and px and py) then return plan end
  local here = pt(map, px, py)
  local stops = self:RouteStops(here)
  local maps, mlist = {}, {}
  local function addMap(m) if m and not maps[m] then maps[m] = true; mlist[#mlist + 1] = m end end
  addMap(map)
  for _, st in ipairs(stops) do addMap(st.map) end
  local cands = {}
  for _, m in ipairs(mlist) do
    local z = Fish.ZoneOf(m)
    local lure = z and (Fish.PickLure(g.lures, rank, g.bonus, z) or nil)
    local bonus = g.bonus + max(g.lureBonus, lure and lure.bonus or 0)
    local casts = z and Fish.Casts(rank, to, z, bonus)
    if casts and Fish.ZoneFactor(rank, z) >= Fish.K.WORTH_FACTOR then -- #80: not grey water
      for _, s in ipairs(self:Spots(m)) do
        local key = spotKey(s)
        if not declinedAt(self, key, now) then
          local dHere = yd(here, s)
          local sec, at
          if dHere and dHere <= nearYd(s) then sec, at = 0, nil
          elseif #stops > 0 then sec, at = detourOf(s, here, stops)
          elseif dHere then sec = runSec(2 * dHere) end
          if sec and sec <= Fish.K.DETOUR_MAX then
            cands[#cands + 1] = { spot = s, key = key, sec = sec, at = at, here = dHere, casts = casts, z = z, lure = lure,
              bonus = bonus, score = sec + casts * plan.spc }
          end
        end
      end
    end
  end
  -- the cheapest, then the nearer; the first that's safe (#80)
  table.sort(cands, function(a, b)
    if abs(a.score - b.score) > 1 then return a.score < b.score end
    return (a.here or huge) < (b.here or huge)
  end)
  local best
  for i, cd in ipairs(cands) do
    if i > 8 then break end
    local bad = self:Unsafe(cd.spot)
    if not bad then best = cd break end
    if cd.here and cd.here <= nearYd(cd.spot) and not plan.unsafeHere then plan.unsafeHere = { spot = cd.spot, why = bad } end
  end
  if best then
    plan.spot, plan.key, plan.detour, plan.casts, plan.z, plan.lure = best.spot, best.key, best.sec, best.casts, best.z, best.lure
    plan.dHere = best.here
    plan.place = Fish.Place(best.spot, map)
    if best.here and best.here <= nearYd(best.spot) then
      plan.when = "here"
    elseif best.at then
      plan.when = Fish.When(best.at)
    else
      plan.when = "nearby"
    end
  else
    -- no known water: the best zones on the way, or the tier that suits the skill
    local z = Fish.ZoneOf(map)
    local lure = z and Fish.PickLure(g.lures, rank, g.bonus, z)
    plan.casts = z and Fish.Casts(rank, to, z, g.bonus + max(g.lureBonus, lure and lure.bonus or 0))
    plan.z = z
    local names = {}
    for _, m in ipairs(mlist) do
      local mz = Fish.ZoneOf(m)
      if mz and Fish.CatchChance(rank + g.bonus + 25, mz) > 0 and Fish.ZoneFactor(rank, mz) >= 0.75 and #names < 2 then
        names[#names + 1] = DR.ZoneName(m)
      end
    end
    plan.zones = names
  end
  -- #80: the next water on the whole route (after this spot's zone), the nearest in this zone,
  -- and how far to fish at this spot before the next one is cheaper
  local okN, nx = pcall(self.NextOnRoute, self, plan, here, plan.spot and plan.spot.map or nil)
  if okN then plan.next = nx else DR:Error("fishing next", nx) end
  if not plan.spot then
    local okR, nr = pcall(self.Nearest, self, plan, here, map)
    if okR then plan.nearest = nr else DR:Error("fishing nearest", nr) end
  end
  if plan.spot and plan.z then
    local bh = g.bonus + max(g.lureBonus, plan.lure and plan.lure.bonus or 0)
    local nx2 = plan.next
    plan.stop = Fish.StopAt(rank, to, plan.z, bh, nx2 and nx2.z, nx2 and nx2.bonus, nx2 and nx2.detour, plan.spc)
    plan.stopCatches = Fish.Catches(rank, plan.stop, plan.z)
  end
  plan.cooking = Fish.CookingUse()
  return plan
end

-- "on the way (in ~4 quests)", "(next)", "(in ~12 min)"
function Fish.When(st)
  local q = tonumber(st.q) or 0
  if q >= 1 then return format("in ~%d quest%s", q, q == 1 and "" or "s") end
  local m = floor((tonumber(st.t) or 0) / 60 + 0.5)
  if m >= 1 then return format("in ~%d min", m) end
  return "next"
end

---------------------------------------------------------------------------
-- Cooking tie-in: recipes that still give skill and take raw fish
---------------------------------------------------------------------------
function Fish.CookingUse()
  local out, seen = {}, {}
  local lg = DingRushLog
  local book = type(lg) == "table" and type(lg.recipes) == "table" and lg.recipes.Cooking
  if type(book) == "table" and type(book.recipes) == "table" then
    for _, r in pairs(book.recipes) do
      local col = type(r) == "table" and r.learned ~= false and (r.diff or r.color)
      if col and GOOD_COLOR[col] then
        for id in pairs(r.reagents or {}) do
          if RAW_FISH[id] and not seen[r.name or id] then
            seen[r.name or id] = true
            out[#out + 1] = { recipe = r.name, item = id, color = col }
          end
        end
      end
    end
  end
  local live = type(lg) == "table" and type(lg.live) == "table" and type(lg.live.recipes) == "table" and lg.live.recipes.Cooking
  if #out == 0 and type(live) == "table" then
    for name, r in pairs(live) do
      if type(r) == "table" and GOOD_COLOR[r.color] then
        for id in pairs(r.reagents or {}) do
          if RAW_FISH[id] and not seen[name] then seen[name] = true; out[#out + 1] = { recipe = name, item = id, color = r.color } end
        end
      end
    end
  end
  table.sort(out, function(a, b) return tostring(a.recipe) < tostring(b.recipe) end)
  return out
end

---------------------------------------------------------------------------
-- Vendors: lures and poles (QuestieDB), and the route stop that passes one
---------------------------------------------------------------------------
Fish.vendors = nil -- itemID -> {{id, name, map, x, y}} (tests may set it)
function Fish:Vendors(item)
  self.vendors = self.vendors or {}
  local v = self.vendors[item]
  if v then return v end
  v = {}
  local ids = qdb("ItemDB", item, "vendors")
  if type(ids) == "table" then
    for _, id in pairs(ids) do
      local name = qdb("NpcDB", id, "name")
      for _, p in ipairs(npcSpots(id)) do
        v[#v + 1] = { id = id, name = type(name) == "string" and name or nil, map = p.map, x = p.x, y = p.y }
      end
    end
  end
  if _G.ItemDB then self.vendors[item] = v end
  return v
end

-- The first route stop with a vendor of item within the town stop's 80 yd, or one within 120 yd
-- of you now: {vendor, when, place}.
function Fish:VendorAhead(item, map, px, py, now)
  local list = self:Vendors(item)
  if #list == 0 then return nil end
  local here = pt(map, px, py)
  for _, v in ipairs(list) do
    if v.map == map then
      local d = yd(here, v)
      if d and d <= 120 then return { vendor = v, when = "here", place = Fish.Place({ map = v.map, x = v.x, y = v.y }, map) } end
    end
  end
  local L = DR.Live
  local stops = L and L.UpcomingStops and L:UpcomingStops(here, now) or {}
  local R = L and L.TOWN_RULES or {}
  local reach, horizon = R.stopNpcYd or 80, R.deferSec or 1200
  for _, st in ipairs(stops) do
    if st.t > horizon then break end
    for _, v in ipairs(list) do
      if v.map == st.map then
        local d = yd(st, v)
        if d and d <= reach then
          local when = st.k and st.k <= 2 and "next stop" or format("in ~%d min", max(1, floor(st.t / 60 + 0.5)))
          local sub = type(st.s) == "table" and type(st.s.sub) == "string" and st.s.sub ~= "" and st.s.sub or nil
          local place = sub or Fish.Place({ map = v.map, x = v.x, y = v.y }, map)
          return { vendor = v, when = when, place = place }
        end
      end
    end
  end
  return nil
end

-- #153: the locals the later parts use (Fish._)
Fish._.nearYd, Fish._.spotKey, Fish._.declinedAt = nearYd, spotKey, declinedAt
