-- DingRush: the setup a fresh or low character still needs, in the NEXT card, and "Do this now" (#148): the
-- professions to pick up, the class and weapon trainers, the pattern buys and the bank alt, each with when the route
-- gets there in quests and minutes (no step numbers).
local _, DR = ...

local Setup = {}
DR.Setup = Setup
Setup._ = {}

local floor, max, min = math.floor, math.max, math.min
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall

local K = {
  MAX_LEVEL = 20,     -- a "fresh or low" character: the setup list shows below this level
  ROWS = 6,           -- the NEXT card's setup rows at most
  PATTERN_ROWS = 2,   -- of which pattern pickups
  NEAR_YD = 120,      -- an NPC this close to a route stop is "on the way" (a short detour from it)
  HERE_YD = 30,       -- standing at it
  LOOK = 200,         -- route steps looked at
  FAR_SEC = 300,      -- a leg to another continent (a boat or a flight)
  FLY_YPS = 25,
  CACHE_SEC = 5,
  ARRIVE_YD = 15,     -- new #115: a promoted profession stop: arrived inside this ...
  LEAVE_YD = 40,      -- ... heading again only beyond this (nothing changes between)
  LEARNED_SEC = 600,  -- a profession learned from the list keeps its pane row this long ("just learned")
  PRIO = 70,          -- the promoted item's waypoint: over the town stop, the hunt and the errands
  BANK_LEVEL = 8,     -- #172: "create a bank alt" is suggested from this level ...
  BANK_FREE = 2,      -- ... when it would take something from the bags, or this few slots are free
}
Setup.K = K

local STOP = { ACCEPT = true, TURNIN = true, BIND = true, GETFP = true, FLY = true, TRAIN = true, BUY = true }
local QUEST = { ACCEPT = true, COMPLETE = true, TURNIN = true }
local FIGHT = { COMPLETE = true, GRIND = true, DUNGEON = true }
local SIDE = { [1453] = "A", [1455] = "A", [1457] = "A", [1454] = "H", [1456] = "H", [1458] = "H" }
-- the weapon masters (Classic): {npc, name, city map}. #146's Nodes.MASTERS wins when it is loaded (and gives the
-- spot, Nodes.MasterSpot); the services index (Questie's spawns) wins over that. new #9: no coordinates in the core.
local MASTERS = {
  { 11867, "Woo Ping", 1453 }, { 11865, "Buliwyf Stonehand", 1455 }, { 13084, "Bixi Wobblebonk", 1455 },
  { 11866, "Ilyenia Moonfire", 1457 }, { 11868, "Sayoc", 1454 }, { 2704, "Hanashi", 1454 },
  { 11869, "Ansekhwa", 1456 }, { 11870, "Archibald", 1458 },
}
local WHY = {
  ["First Aid"] = "bandages heal between fights for the cloth you loot",
  Fishing = "food on the road, and fishing spots on the way",
}

local plain = DR.Plain
local function nav() return DingRushLog and DingRushLog.nav end
local function clock() return GetTime and GetTime() or 0 end
local function PD(a, b)
  local N = DR.Nav
  return (a and b and N and N.PointDistance) and N.PointDistance(a, b) or nil
end
local function runSec(d)
  local N = DR.Nav
  if N and N.TravelSec then
    local ok, v = pcall(N.TravelSec, N, d)
    if ok and type(v) == "number" then return v end
  end
  return d * 1.3 / 7
end
local function here()
  local map, x, y = DR.Pos()
  if map and x and y then return { map = map, x = x, y = y } end
  return nil
end
local function mapName(map)
  local info = map and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map)
  return type(info) == "table" and info.name or nil
end
local function subzone(map, x, y)
  local N = DR.Nav
  if not (N and N.SubzoneAt and map and x and y) then return nil end
  local ok, v = pcall(N.SubzoneAt, map, x, y)
  if ok and type(v) == "string" and v ~= "" and v ~= mapName(map) then return v end
  return nil
end
-- "Kharanos" (the subzone at the NPC), else the zone
function Setup.Place(c)
  if type(c) ~= "table" then return "town" end
  return subzone(c.map, c.x, c.y) or mapName(c.map) or "town"
end
-- "Zephras Isle, Windrunner Village": the zone and the subzone at the NPC
function Setup.ZonePlace(c)
  if type(c) ~= "table" then return "" end
  local z, s = mapName(c.map), subzone(c.map, c.x, c.y)
  if z and s then return z .. ", " .. s end
  return z or s or ""
end
-- (differs on purpose: asks DR.Nav.MyLevel when it is there)
local function myLevel()
  local N = DR.Nav
  return (N and N.MyLevel and tonumber(N.MyLevel())) or tonumber(plain(UnitLevel and UnitLevel("player"))) or 1
end
local function classToken()
  if not UnitClass then return nil end
  local ok, _, c = pcall(UnitClass, "player")
  c = ok and plain(c) or nil
  return type(c) == "string" and c:upper() or nil
end
local function faction()
  local f = UnitFactionGroup and plain(UnitFactionGroup("player"))
  return f == "Horde" and "H" or "A"
end

-- "~12 min", "~1h20"
function Setup.FmtMin(sec)
  local m = max(1, floor((tonumber(sec) or 0) / 60 + 0.5))
  if m < 60 then return format("~%d min", m) end
  local h, r = floor(m / 60), floor((m % 60) / 5 + 0.5) * 5
  if r >= 60 then h, r = h + 1, 0 end
  if r == 0 then return format("~%dh", h) end
  return format("~%dh%02d", h, r)
end
local function fmtYd(d) return d >= 1000 and format("%.1f km", d / 1000) or format("%d yd", floor(d + 0.5)) end

-- When the route gets to one of the candidates
-- The XP a step brings when it is done.
local function stepXP(s, r)
  if s.type == "TURNIN" then
    local qi = r and type(r.quests) == "table" and s.q and r.quests[s.q]
    return tonumber(s.xp) or (type(qi) == "table" and tonumber(qi.xp)) or 0
  end
  if s.type == "GRIND" then return tonumber(s.xp) or 0 end
  return 0
end

local function nearest(cands, p, within)
  local best, bd
  for _, c in ipairs(cands or {}) do
    local d = PD(p, c)
    if d and (not within or d <= within) and (not bd or d < bd) then best, bd = c, d end
  end
  return best, bd
end

-- Seconds to reach step s from prev and its place: the Hearthstone to the bind spot (35 s), else a run (K.FAR_SEC with no distance).
local function arrive(N, s, prev)
  if not N then return 0, nil end
  if s.type == "HEARTH" then
    local okB, b = pcall(N.BindSpot, N)
    if okB and type(b) == "table" and b.map and b.x and b.y then return 35, { map = b.map, x = b.x, y = b.y } end
    return 0, nil
  end
  if not N.HasPos(s) then return 0, nil end
  local p = { map = s.map, x = s.x, y = s.y }
  local d = prev and PD(prev, p)
  local W = DR.Walk
  if d and prev.player and W and W.Live then -- #669: from you over the walk grid
    local wy = W.Live(prev, p)
    local sp = DR.Speed and DR.Speed() or 7
    if wy then return W.Sec(wy, max(7, sp)), p end
  end
  if d then return runSec(d), p end
  return prev and K.FAR_SEC or 0, p
end

-- Seconds spent at step s (a flight or boat ride, then its minutes; the current fight halved) and where it leaves you.
local function stay(s, p, cur)
  local t, out = 0, nil
  if s.type == "FLY" and type(s.dest) == "table" and s.dest.map and s.dest.x and s.dest.y then
    local fd = p and PD(p, s.dest)
    t = s.mode == "boat" and ((tonumber(s.wait) or 90) + (tonumber(s.ride) or 180)) or ((fd and fd / K.FLY_YPS or 180) + 10)
    out = { map = s.dest.map, x = s.dest.x, y = s.dest.y }
  end
  local m = tonumber(s.minutes)
  if FIGHT[s.type] then return t + (m or 5) * 60 * (cur and 0.5 or 1), out end
  return t + (m and m * 60 or 5), out
end

-- When the route gets to one of cands ({{id, name, map, x, y}}): walks K.LOOK steps like Live:UpcomingStops to the first STOP
-- within K.NEAR_YD of one at opts.minLevel, or a step that is the visit itself (opts.pred). Returns {t (s), quests, objs,
-- level, gate, cur, here, step, npc} or nil.
function Setup.When(cands, opts)
  opts = opts or {}
  local N = DR.Nav
  if not N then return nil end
  local lvl0 = myLevel()
  local need = tonumber(opts.minLevel)
  local me = here()
  if me and (not need or lvl0 >= need) then
    local c = nearest(cands, me, K.HERE_YD)
    if c then return { here = true, t = 0, quests = 0, objs = 0, level = lvl0, npc = c } end
  end
  local n = nav()
  local steps = N.route and N.steps
  if not (n and n.step and type(steps) == "table") then return nil end
  local r = N.route
  local level, xp = lvl0, tonumber(N.MyXP and N.MyXP()) or 0
  local xpMax = tonumber(N.MyXPMax and N.MyXPMax()) or 0
  local t, quests, objs, prev = 0, 0, 0, me
  local blocked = false
  local taking = {} -- quests accepted on the way: their later steps are not dead (Nav:Dead looks from the current step)
  for j = n.step, min(#steps, n.step + K.LOOK) do
    local s = steps[j]
    local cur = j == n.step
    local skip = false
    if type(s) ~= "table" then
      skip = true
    elseif not cur then
      local okS, sat = pcall(N.Satisfied, N, s, false, j)
      local okD, dead = pcall(N.Dead, N, s, j)
      skip = (okS and sat) or (okD and dead and not (s.q and taking[s.q])) or false
    end
    if not skip and type(s) == "table" and s.type == "ACCEPT" and s.q then taking[s.q] = true end
    if not skip then
      local dt, p = arrive(N, s, prev)
      t = t + dt
      if p then prev = p end
      local at = tonumber(s.lvl) and floor(tonumber(s.lvl)) or level
      local hit
      if opts.pred and opts.pred(s) then
        hit = (p and nearest(cands, p, K.NEAR_YD)) or (p and { id = tonumber(s.npc), name = s.name, map = p.map, x = p.x, y = p.y })
      elseif p and STOP[s.type] then
        hit = nearest(cands, p, K.NEAR_YD)
      end
      if hit and need and at < need then
        blocked = true -- a stop by it, but the level isn't there yet: the level is what it waits for
      elseif hit then
        return { t = t, quests = quests, objs = objs, level = at, gate = blocked, cur = cur, step = s, npc = hit }
      end
      local ds, out = stay(s, p, cur)
      t = t + ds
      if out then prev = out end
      if QUEST[s.type] then objs = objs + 1 end
      if s.type == "TURNIN" then quests = quests + 1 end
      xp = xp + stepXP(s, r)
      while xpMax > 0 and xp >= xpMax and level < 60 do
        xp, level = xp - xpMax, level + 1
        xpMax = tonumber(N.XPForLevel and N.XPForLevel(level)) or xpMax
      end
    end
  end
  return nil
end

-- "here", "now", "at level 5 (~14 min)", "in ~3 quests (~12 min)", "next stop (~2 min)"; unit
-- "quest" (handed in) or "objective" (the quest steps on the way).
function Setup.WhenText(w, unit)
  if type(w) ~= "table" then return nil end
  if w.here then return "here" end
  if w.cur then return "now" end
  local tm = Setup.FmtMin(w.t)
  if w.gate and w.level then return format("at level %d (%s)", w.level, tm) end
  -- new #132: minutes, not a count of quest-log objectives; handed-in quests are counted
  if unit == "objective" then
    if (w.objs or 0) >= 1 then return "in " .. tm end
    return format("next stop (%s)", tm)
  end
  local c = w.quests or 0
  if c >= 1 then return format("in ~%d quest%s (%s)", c, c == 1 and "" or "s", tm) end
  return format("next stop (%s)", tm)
end

-- new #132: seconds until step k of a UI.Walk list (the rows' list, its first 16) starts, counted as Setup.When counts
-- (arrive, stay) without its done checks. Cached.
function Setup.WalkClock(walk, k)
  if type(walk) ~= "table" then return nil end
  local clk = walk._clk
  if not clk then
    clk = {}
    walk._clk = clk
    local N = DR.Nav
    local t, prev = 0, here()
    if prev then prev.player = true end
    for i = 1, 16 do
      local s = walk[i]
      if type(s) == "table" then
        local dt, p = arrive(N, s, prev)
        t = t + dt
        clk[i] = t
        local ds, out = stay(s, p, i == 1)
        t = t + ds
        prev = out or p or prev
      end
    end
  end
  return clk[k]
end

-- new #132: the shorter form of a when: the minutes stay ("in ~2 quests (~12 min)" -> "in ~12 min",
-- "next stop (~2 min)" -> "next stop ~2 min", "at level 4 (~14 min)" -> "at level 4 ~14 min"); a when with no time
-- is kept as it is.
function Setup.ShortWhen(t)
  t = tostring(t or "")
  local tm = t:match("^in ~%d+ %a+ %((~[^)]*)%)$")
  if tm then return "in " .. tm end
  return (t:gsub(" %((~[^)]*)%)$", " %1"))
end

-- The NPCs of an item
-- Services NPCs (Live.services, every map) that match: {{id, name, map, x, y, trainer}}, cached per index.
local candCache = {}
local function services(key, match)
  local L = DR.Live
  local svc = L and L.services
  if type(svc) ~= "table" then return {} end
  local c = candCache[key]
  if c and c.svc == svc then return c.list end
  local list = {}
  for map, l in pairs(svc) do
    for _, n in ipairs(type(l) == "table" and l or {}) do
      if type(n) == "table" and n.x and n.y then
        local ok, m = pcall(match, n)
        if ok and m then list[#list + 1] = { id = n.id, name = n.name, map = map, x = n.x, y = n.y, trainer = n.trainer } end
      end
    end
  end
  candCache[key] = { svc = svc, list = list }
  return list
end
function Setup.ResetCache() candCache = {}; Setup.cache = nil end

local function trainersOf(prof)
  local L = DR.Live
  if not (L and L.TrainMatch) then return {} end
  local m = L:TrainMatch({ name = prof })
  return services("learn:" .. prof, function(n) return n.trainer ~= nil and m(n) end)
end

local function classTrainers()
  local tok = classToken()
  if not tok then return {} end
  local want = (tok:sub(1, 1) .. tok:sub(2):lower() .. " Trainer"):lower()
  return services("class:" .. tok, function(n)
    return type(n.trainer) == "string" and n.trainer:lower():find(want, 1, true) ~= nil
  end)
end

local function mastersFor(sub)
  local list, side = {}, faction()
  local Nd = DR.Nodes
  local src = MASTERS
  if Nd and type(Nd.MASTERS) == "table" then
    src = {}
    for id, m in pairs(Nd.MASTERS) do
      local ok = sub == nil
      for _, s in ipairs(type(m[5]) == "table" and m[5] or {}) do if s == sub then ok = true end end
      local x, y = m[3], m[4]
      if Nd.MasterSpot then x, y = Nd.MasterSpot(id) end
      if ok then src[#src + 1] = { id, m[1], m[2], x, y } end
    end
  end
  local svc = DR.Live and DR.Live.services
  for _, m in ipairs(src) do
    if SIDE[m[3]] == side then
      local c = { id = m[1], name = m[2], map = m[3], x = m[4], y = m[5] }
      for _, n in ipairs(type(svc) == "table" and type(svc[m[3]]) == "table" and svc[m[3]] or {}) do
        if n.id == c.id then c.x, c.y, c.name = n.x, n.y, n.name or c.name break end
      end
      if c.x and c.y then list[#list + 1] = c end -- new #9: no spot known (no plugin, no Questie): not offered
    end
  end
  return list
end
Setup.MastersFor = mastersFor

-- The vendors of a pattern for your faction: Supply's sets (SupplyData, Craft's list) with their spawns.
local function patternVendors(e)
  local out, have = {}, {}
  local S = DR.Supply
  local ids = (S and S.VendorsOf and S:VendorsOf(e.item)) or {}
  local data = type(DingRushSupplyData) == "table" and DingRushSupplyData.npcs or {}
  local side = faction()
  for id in pairs(ids) do
    local row = data[id]
    if type(row) == "table" and type(row[2]) == "string" and row[2]:find(side, 1, true) then
      for k = 3, #row do
        local p = row[k]
        if type(p) == "table" and p[1] and p[2] and p[3] then
          out[#out + 1] = { id = id, name = row[1], map = p[1], x = p[2], y = p[3] }
          have[id] = true
        end
      end
    end
  end
  for _, v in ipairs(type(e.vendors) == "table" and e.vendors or {}) do
    if v.map and v.x and v.y and not (v.npc and have[v.npc]) then
      out[#out + 1] = { id = v.npc, name = v.name, map = v.map, x = v.x, y = v.y }
    end
  end
  return out
end

Setup._.K, Setup._.MASTERS, Setup._.WHY, Setup._.nav = K, MASTERS, WHY, nav
Setup._.clock, Setup._.here, Setup._.myLevel, Setup._.classToken = clock, here, myLevel, classToken
Setup._.faction, Setup._.fmtYd, Setup._.nearest, Setup._.trainersOf = faction, fmtYd, nearest, trainersOf
Setup._.classTrainers, Setup._.mastersFor, Setup._.patternVendors = classTrainers, mastersFor, patternVendors
