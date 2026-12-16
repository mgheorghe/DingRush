-- Profession mode, skinning (#822): /dr profession skinning [<leather>]. The arrow goes beast to beast between spawn
-- points of beasts you can skin: the most Skinning points a minute, or the most skins of that leather and better.
-- PMS.Pick is pure (tests: block_profmode822.lua, 822b); other zones and the trainer: ProfModeZone.lua via PMS.Src.
local _, DR = ...
local Live, PM = DR.Live, DR.ProfMode
local floor, max, huge = math.floor, math.max, math.huge
local format, tostring, tonumber, type, pairs, ipairs = string.format, tostring, tonumber, type, pairs, ipairs

local PMS = { spotsAt = {}, dangerAt = {}, cleared = {}, kill = {} }
DR.ProfModeSkin = PMS
PMS.K = {
  CELL = 5,           -- percent: a pack is the spawn points on one cell of this size
  SKIN_SEC = 3,       -- s: the skin cast and its loot. ESTIMATE
  KILL_SEC = 25,      -- s: a kill when the kill model (Waste.KillSec) can't say. ESTIMATE
  RESPAWN_SEC = 300,  -- s: a beast's spawn point you reached stays empty this long; a pack's loop is never shorter. ESTIMATE
  ARRIVE_YD = 12,     -- yd: this close to the beast's point it counts as cleared
  OVER = 3,           -- levels: a beast more than this above you is no target
  DANGER_SEC = 180,   -- s: the price of a pack with a camp 3+ above you (Gather.Danger), per loop. ESTIMATE
  SWITCH = 1.2,       -- the pack you are on keeps going until another one's rate beats it by this factor
  HOLD_SEC = 15,      -- s: the beast the arrow points at keeps it against one this much closer
  LEVELS_MAX = 12,    -- levels of a beast's range priced (a wider range is cut from its low end)
  CACHE_SEC = 60,     -- s: a map's beast spawns are listed again after this
  MAPS_SEC = 600,     -- s: the maps with spawns of learned beasts (the zone scan's list) are listed again after this
}
local K = PMS.K
-- The least beast level whose skin is each leather (Classic skinning guides: light 10-20, medium 20-30, heavy 30-40,
-- thick 40-50, rugged 50+).
PMS.LEATHER = { light = 1, medium = 20, heavy = 30, thick = 40, rugged = 50 }

-- "/dr profession skinning [<leather>]" (the words after skinning) -> {prof, node, minL, name}, or nil and why
function PMS.Parse(node)
  node = tostring(node or ""):lower()
  if not node:find("%S") then return { prof = "Skinning" } end
  for w in node:gmatch("%a+") do
    local lv = PMS.LEATHER[w]
    if lv then
      return { prof = "Skinning", node = node, minL = lv, name = w:sub(1, 1):upper() .. w:sub(2) .. " Leather" }
    end
  end
  return nil, format("no leather is called %q (light, medium, heavy, thick, rugged)", node)
end

-- A beast's worth over its levels lo..hi: skill mode the mean chance of a point, material mode the share of its levels
-- whose skin is the leather or better; a level above your skill counts 0.
function PMS.Worth(st, lo, hi)
  if not st.minL and st.max and st.rank >= st.max then return 0 end
  hi = max(lo, hi or lo)
  lo = max(lo, hi - K.LEVELS_MAX + 1)
  local sum = 0
  for L = lo, hi do
    local req = Live.SkinReq(L)
    if req <= st.rank then
      if st.minL then sum = sum + (L >= st.minL and 1 or 0)
      else sum = sum + (st.chance or PM.Chance)(st.rank, req) end
    end
  end
  return sum / (hi - lo + 1)
end

-- st = {rank, max?, level?, minL?, chance?, spots = {{key, x, y, id, lo, hi, skip}}, px, py, yd(x1, y1, x2, y2), sec(yd),
-- kill(mobLevel)?, danger(pack)?, cur?, curPlace?} -> {key, x, y, id, lo, hi, d, rate (worth/s of the pack), place}, or nil.
function PMS.Pick(st)
  local q, places, order = K.CELL / 100, {}, {}
  for _, s in ipairs(st.spots) do
    local v = 0
    if not s.skip and not (st.level and s.lo > st.level + K.OVER) then v = PMS.Worth(st, s.lo, s.hi) end
    if v > 0 then
      local pk = floor(s.x / q) * 1000 + floor(s.y / q)
      local p = places[pk]
      if not p then p = { key = pk, list = {}, v = 0, work = 0 }; places[pk] = p; order[#order + 1] = p end
      s.v = v
      s.work = (st.kill and st.kill(floor((s.lo + max(s.lo, s.hi)) / 2 + 0.5)) or K.KILL_SEC) + K.SKIN_SEC
      p.list[#p.list + 1], p.v, p.work = s, p.v + v, p.work + s.work
    end
  end
  local best, bestR
  for _, p in ipairs(order) do
    local near
    for _, s in ipairs(p.list) do
      s.d = st.yd(st.px, st.py, s.x, s.y) or huge
      if not near or s.d < near.d then near = s end
    end
    local loop = max(K.RESPAWN_SEC, PM.Tour(st, p.list) + p.work + (st.danger and st.danger(p) or 0))
    p.rate = p.v / loop
    local eff = p.v / (loop + st.sec(near.d))
    if st.curPlace == p.key then eff = eff * K.SWITCH end
    if not bestR or eff > bestR then best, bestR = p, eff end
  end
  if not best then return nil end
  local pick, pickS
  for _, s in ipairs(best.list) do
    local t = st.sec(s.d) + s.work - (s.key == st.cur and K.HOLD_SEC or 0)
    local score = s.v / max(1, t)
    if not pickS or score > pickS then pick, pickS = s, score end
  end
  return { key = pick.key, x = pick.x, y = pick.y, id = pick.id, lo = pick.lo, hi = pick.hi, d = pick.d,
    rate = best.rate, place = best.key }
end

local function learned()
  return type(DingRushDB) == "table" and type(DingRushDB.ctype) == "table" and DingRushDB.ctype or {}
end

-- Every spawn point of the beasts learned in DingRushDB.ctype (as Live:SkinInfo), from QuestieDB, by map (one walk);
-- only = a map number: just that map's list.
local function walk(only)
  local by, qdb, areaUi = {}, Live._.qdb, Live._.areaUi
  for id, t in pairs(learned()) do
    if t == "B" and type(id) == "number" then
      local lo, hi = tonumber(qdb("NpcDB", id, "minLevel")), tonumber(qdb("NpcDB", id, "maxLevel"))
      lo, hi = lo or hi, hi or lo
      local spawns = lo and qdb("NpcDB", id, "spawns")
      for area, pts in pairs(type(spawns) == "table" and spawns or {}) do
        local m = type(pts) == "table" and areaUi(area)
        if type(m) == "number" and (not only or m == only) then
          local list = by[m] or {}
          by[m] = list
          for i, pt in ipairs(pts) do
            if type(pt) == "table" and pt[1] and pt[2] then
              list[#list + 1] = { key = format("%s:%d:%s:%d", tostring(m), id, tostring(area), i), id = id,
                x = pt[1] / 100, y = pt[2] / 100, lo = lo, hi = max(lo, hi) }
            end
          end
        end
      end
    end
  end
  return by
end

-- The spawn points on this map (the live tick's), listed again every CACHE_SEC.
function PMS:Spots(map, now)
  local c = self.spotsAt[map]
  if c and now - c.t < K.CACHE_SEC then return c.list end
  local list = walk(map)[map] or {}
  self.spotsAt[map] = { t = now, list = list }
  return list
end

-- The maps with spawns of the learned beasts, sorted, and their spawn points (the zone scan's); one walk per MAPS_SEC.
function PMS:Maps(now)
  local c = self.mapsAt
  if c and now - c.t < K.MAPS_SEC then return c.list end
  local by, list = walk(nil), {}
  for m in pairs(by) do list[#list + 1] = m end
  table.sort(list)
  self.mapsAt = { t = now, list = list, by = by }
  return list
end

-- Another map's best pack for st (rank, max, minL) by its loop alone: {map, rate, x, y (percent), id} or nil.
function PMS.MapBest(_, map, st, level, now)
  PMS:Maps(now)
  local list = PMS.mapsAt.by[map] or {}
  if #list == 0 then return nil end
  local V, G, dist01 = DR.Value, DR.Gather, Live._.dist01
  local r = PMS.Pick({ rank = st.rank, max = st.max, level = level, minL = st.minL, spots = list,
    yd = function(a, b, c, d) if not a then return 0 end return dist01(map, a, b, c, d) end,
    sec = function(yd) return V.DetourSec(yd, true) end,
    kill = function(ml) return PMS:KillSec(level, ml) end,
    danger = function(p)
      local q = p.list[1]
      return G and G.Danger and G.Danger(map, q.x, q.y, level) and K.DANGER_SEC or 0
    end })
  return r and { map = map, rate = r.rate, x = r.x * 100, y = r.y * 100, id = r.id } or nil
end

-- Skinning's source for ProfModeZone.lua's scan, trainer and zone line.
PMS.Src = { key = "Skinning", maps = function(_, now) return PMS:Maps(now) end, best = PMS.MapBest, pick = PMS.Pick,
  label = function(id) return Live.NpcName and Live:NpcName(id) or "beasts" end }

-- The kill cycle at your level of a level ml beast (Waste.KillSec, the one model), cached.
function PMS:KillSec(level, ml)
  local k = level * 1000 + ml
  local v = self.kill[k]
  if v then return v end
  local W = DR.Waste
  v = W and W.KillSec and tonumber(W.KillSec(level, ml)) or K.KILL_SEC
  self.kill[k] = v
  return v
end

local spots = {}
-- PM:Tick for skinning mode m: the arrow to the next beast and the status line, or nil.
function PMS:Tick(m, L, out, map, px, py, now)
  local sk = L.skills and L.skills.Skinning
  if not (sk and sk.rank) then PM.status = "you have no Skinning" return nil end
  if not m.minL and sk.rank >= PM.K.CAP then
    PM.mode = nil
    if PM.Zone then PM.Zone.Save(nil) end
    DR.Print(format("profession mode: Skinning is %d, the mode is off", sk.rank))
    return nil
  end
  local level = DR.U and DR.U.level and DR.U.level() or 1
  for i = #spots, 1, -1 do spots[i] = nil end
  for _, s in ipairs(self:Spots(map, now)) do
    s.skip = (self.cleared[s.key] or 0) > now
    spots[#spots + 1] = s
  end
  local V, mounted = DR.Value, IsMounted and DR.Plain(IsMounted()) and true or false
  local dist01, dangerAt = Live._.dist01, self.dangerAt
  local st = { rank = sk.rank, max = sk.max, level = level, minL = m.minL, spots = spots, px = px / 100, py = py / 100,
    cur = self.cur, curPlace = self.place, yd = function(a, b, c2, d) return dist01(map, a, b, c2, d) end,
    sec = function(yd) return V.DetourSec(yd, mounted) end,
    kill = function(ml) return self:KillSec(level, ml) end,
    danger = function(p)
      local dk = map .. ":" .. p.key
      local e = dangerAt[dk]
      if not e or now - e.t > 60 then
        local s = p.list[1]
        e = { t = now, v = DR.Gather and DR.Gather.Danger(map, s.x, s.y, level) and K.DANGER_SEC or 0 }
        dangerAt[dk] = e
      end
      return e.v
    end }
  local r = PMS.Pick(st)
  if r and r.d <= K.ARRIVE_YD then -- at the beast's point: it is yours (or gone) until it respawns
    self.cleared[r.key] = now + K.RESPAWN_SEC
    for _, s in ipairs(spots) do if s.key == r.key then s.skip = true end end
    r = PMS.Pick(st)
  end
  local Z = PM.Zone -- the trainer at the rank cap, or another zone that beats this map after the trip
  if Z then
    local okZ, zw = pcall(Z.Tick, Z, L, out, PMS.Src, sk, m, map, px / 100, py / 100, r, st, now)
    if not okZ then DR:Error("live profession zone", zw)
    elseif zw then self.cur, self.place, self.target = nil, nil, nil return zw end
  end
  if not r then
    self.cur, self.place, self.target = nil, nil, nil
    PM.status = sk.max and sk.rank >= sk.max and sk.max < PM.K.CAP
      and format("Skinning %d/%d: the rank cap - train the next rank at a Skinning trainer", sk.rank, sk.max)
      or format("no known beast here gives %s: %s", m.minL and m.name or "skill",
        Z and Z.scan and Z.scan.done and "no other zone pays the trip" or "looking at the other zones")
    out[#out + 1] = { text = PM.status, c = Live._.COLOR.mild, prio = PM.K.PRIO }
    return nil
  end
  self.cur, self.place = r.key, r.place
  local name = Live.NpcName and Live:NpcName(r.id) or ("npc " .. r.id)
  self.target = { id = r.id, name = name }
  local perH, tail = r.rate * 3600, nil
  if m.minL then tail = format("%d %s/h", floor(perH + 0.5), m.name)
  else
    local band = PM.NextBand(sk.rank, Live.SkinReq(r.lo), sk.max) or sk.rank
    tail = format("%d skill/h, %d in %s, %d in %s", floor(perH + 0.5), band, PM.Hours((band - sk.rank) / r.rate),
      PM.K.CAP, PM.Hours((PM.K.CAP - sk.rank) / r.rate))
  end
  local lv = r.lo == r.hi and tostring(r.lo) or (r.lo .. "-" .. r.hi)
  PM.status, PM.tail = format("%s (%s) %d yd - %s", name, lv, floor(r.d + 0.5), tail), tail
  out[#out + 1] = { text = "Skinning mode: " .. PM.status, c = Live._.COLOR.gather, prio = PM.K.PRIO }
  return { map = map, x = r.x * 100, y = r.y * 100, title = name .. " (Skinning mode)", prio = PM.K.PRIO,
    kind = "profession", key = "profmode:" .. r.key, head = "Skin: " .. name,
    act = format("Kill and skin the %s \194\183 %s", name, tail) }
end

-- The beast the mode routes to (the skinning marks, #108, show it), or nil.
function PMS.TargetId()
  local m = PM.mode
  return m and m.prof == "Skinning" and PMS.target and PMS.target.id or nil
end
