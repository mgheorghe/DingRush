-- Profession mode, part 2 (#821): another zone when its best place beats this map's after the trip, the trainer at the
-- rank cap, and the mode kept over /reload (DingRushLog.profMode). PZ.Choose and PZ.TrainerPays are pure (tests:
-- block_profmode821b.lua); PZ:Tick scans one other map a tick for its best place and prices trips with the travel network.
local _, DR = ...
local PM, Live = DR.ProfMode, DR.Live
local floor, max = math.floor, math.max
local format, tostring, type, pairs, ipairs, tsort = string.format, tostring, type, pairs, ipairs, table.sort

local PZ = { scan = nil, choice = nil, train = nil }
DR.ProfModeZone, PM.Zone = PZ, PZ
PZ.K = {
  HORIZON_SEC = 1800, -- s: the gathering a zone switch or a trainer trip is priced over. ESTIMATE
  SWITCH = 1.2,       -- another zone's gain over the horizon beats this map's by this factor
  RESCAN_SEC = 300,   -- s: the other maps' best places are scanned again after this long
  RESCAN_RANK = 10,   -- skill: ... or after this many points
  CHOOSE_SEC = 20,    -- s: the zone and trainer choice (and their trips) is priced again after this long or a new map
  MAPS_PER_TICK = 1,  -- other maps scanned a tick
  PRICED = 5,         -- the best other maps by rate whose trip is priced
}
local K = PZ.K

-- here: this map's rate (worth/s, 0 when nothing pays); zones: {{map, rate, trip}} -> the zone whose gain over h seconds
-- (rate x (h - trip)) beats here's (rate x h x SWITCH), and that gain; nil when staying wins.
function PZ.Choose(here, zones, h, switch)
  h, switch = h or K.HORIZON_SEC, switch or K.SWITCH
  local bar, best, bestG = (here or 0) * h * switch, nil, nil
  for _, z in ipairs(zones or {}) do
    if z.trip and z.trip < h and (z.rate or 0) > 0 then
      local gain = z.rate * (h - z.trip)
      if gain > bar and (not bestG or gain > bestG) then best, bestG = z, gain end
    end
  end
  return best, bestG
end

-- At the rank cap: the trainer (trip s away) pays when nothing is left here, else when the rate after training over
-- the horizon less the trip there and back beats the rate here.
function PZ.TrainerPays(rate, rateAfter, trip, h)
  if not trip or (rateAfter or 0) <= 0 then return false end
  if (rate or 0) <= 0 then return true end
  h = h or K.HORIZON_SEC
  return rateAfter * max(0, h - 2 * trip) > rate * h
end

-- The seconds from a to b ({map, x, y}, percent) by the travel network, else the plan's travel; nil when no way.
function PZ.Trip(a, b)
  local TN = DR.TravelNet
  if TN and TN.Way then
    local ok, w = pcall(TN.Way, a, b)
    if ok and type(w) == "table" and w.sec then return w.sec end
  end
  local N, Nd = DR.Nav, DR.Nodes
  if not (N and N.PointDistance and N.PointDistance(a, b) and Nd and Nd.Travel) then return nil end
  local ok, s = pcall(Nd.Travel, a, b)
  return ok and s or nil
end

-- Where the arrow points on the way to dest: the flight master or dock the way starts with, else the first point of
-- the way on another map (the zone entry), else dest. -> {map, x, y, ride?}
function PZ.Leg(here, dest)
  local TN = DR.TravelNet
  if not (TN and TN.Way and here) or here.map == dest.map then return dest end
  local ok, w = pcall(TN.Way, here, dest)
  local r = ok and type(w) == "table" and w.ride
  if r and r.from and r.from.map then
    return { map = r.from.map, x = r.from.x, y = r.from.y, ride = r.mode == "hearth" and "Hearthstone"
      or tostring(r.name or r.mode) }
  end
  local okP, p = pcall(TN.Path, here, dest)
  for _, l in ipairs(okP and type(p) == "table" and p.legs or {}) do
    for _, q in ipairs(l.via or {}) do if q.map ~= here.map then return q end end
    if l.to and l.to.map ~= here.map then return l.to end
  end
  return dest
end

-- The maps with node data for gathering profession g (GatherMate2, the confirmed blips, GatherMate2_Data or DingRush_Nodes).
function PZ.Maps(g)
  local out, seen = {}, {}
  local function add(t)
    if type(t) ~= "table" then return end
    for m, v in pairs(t) do if type(m) == "number" and v ~= "" and not seen[m] then seen[m] = true; out[#out + 1] = m end end
  end
  local gm = Live._.GM and Live._.GM()
  local db = gm and gm.gmdbs and gm.gmdbs[g.gm]
  if type(db) == "table" then pcall(add, db) end
  add(Live.adhoc and Live.adhoc[g.gm])
  add(_G[g.data] or DR.NodeData and DR.NodeData[g.gm])
  tsort(out)
  return out
end

-- A map's best place for st (rank, max, want, chance?) by its loop alone: {map, rate, x, y (percent), id} or nil.
function PZ.MapBest(g, map, st, level)
  local G = DR.Gather
  local s = G and G.Spots and G.Spots(g.key, map)
  if not s then return nil end
  local dist01, list = Live._.dist01, {}
  for i = 1, s.n do list[i] = { key = map .. ":" .. i, x = s.x[i], y = s.y[i], id = s.id[i], req = s.req[i] } end
  local V = DR.Value
  local r = PM.Pick({ rank = st.rank, max = st.max, want = st.want, chance = st.chance, spots = list,
    yd = function(a, b, c, d) if not a then return 0 end return dist01(map, a, b, c, d) end,
    sec = function(yd) return V.DetourSec(yd, true) end,
    danger = function(p)
      local q = p.list[1]
      return G.Danger and G.Danger(map, q.x, q.y, level) and PM.K.DANGER_SEC or 0
    end })
  return r and { map = map, rate = r.rate, x = r.x * 100, y = r.y * 100, id = r.id } or nil
end

-- One step of the other maps' scan (restarted for a new profession, target, rank cap, 10 points or RESCAN_SEC).
local function scanStep(g, sk, m, map, level, now)
  local sc = PZ.scan
  local key = format("%s|%s|%s", g.key, tostring(m.name), tostring(sk.max))
  if not sc or sc.key ~= key or now - sc.t > K.RESCAN_SEC or math.abs(sk.rank - sc.rank) >= K.RESCAN_RANK then
    sc = { key = key, t = now, rank = sk.rank, maps = (g.maps or PZ.Maps)(g, now), i = 0, res = {} }
    PZ.scan = sc
  end
  for _ = 1, K.MAPS_PER_TICK do
    if sc.i >= #sc.maps then break end
    sc.i = sc.i + 1
    local mp = sc.maps[sc.i]
    if mp ~= map then
      local ok, r = pcall(g.best or PZ.MapBest, g, mp, { rank = sk.rank, max = sk.max, want = m.want, minL = m.minL },
        level, now)
      sc.res[mp] = ok and r or nil
    end
  end
  sc.done = sc.i >= #sc.maps
  return sc
end

-- The trainers of prof that teach the rank above cap ({map, x, y, name}), the nearest by trip: {t, trip} or nil.
local function nearestTrainer(prof, cap, here)
  local C = DR.Craft
  if not (C and C.TrainersFor and C.RankWant) then return nil end
  local ok, list = pcall(C.TrainersFor, prof, C.RankWant(prof, cap + 75))
  local best, bt
  for _, t in ipairs(ok and type(list) == "table" and list or {}) do
    if t.map and t.x and t.y then
      local s = PZ.Trip(here, { map = t.map, x = t.x, y = t.y })
      if s and (not bt or s < bt) then best, bt = t, s end
    end
  end
  return best and { t = best, trip = bt } or nil
end

local function mins(sec) return format("%d min", floor((sec or 0) / 60 + 0.5)) end
local zoneName = DR.ZoneName

-- The arrow for dest (another zone's place or a trainer), its line in out: a waypoint for PM:Tick.
local function waypoint(out, here, dest, g, m, text, key)
  local leg = PZ.Leg(here, dest)
  local via = leg.ride and (" - take " .. leg.ride) or ""
  out[#out + 1] = { text = format("%s mode: %s%s", m.prof, text, via), c = Live._.COLOR.gather, prio = PM.K.PRIO }
  return { map = leg.map, x = leg.x, y = leg.y, title = text .. " (" .. m.prof .. " mode)", prio = PM.K.PRIO,
    kind = "profession", key = key, head = format("%s mode: %s", m.prof, dest.name or zoneName(dest.map)),
    act = text .. via }
end

-- From PM:Tick and PMS:Tick: the trainer at the rank cap, else another zone, when it beats this map's best (r, nil when
-- nothing pays here). g: a GATHER_PROFS entry or a source with maps, best, pick, label (#822: PMS.Src); st is the tick's
-- Pick input. -> a waypoint, or nil to stay on this map.
function PZ:Tick(L, out, g, sk, m, map, x, y, r, st, now)
  local level = DR.U and DR.U.level and DR.U.level() or 1
  local here = { map = map, x = x * 100, y = y * 100 }
  local rate, pick, material = r and r.rate or 0, g.pick or PM.Pick, m.want or m.minL
  local ch = self.choice
  local fresh = ch and ch.map == map and now - ch.t < K.CHOOSE_SEC
  if sk.max and sk.rank >= sk.max and sk.max < PM.K.CAP then
    local NR = Live._.NEXT_RANK and Live._.NEXT_RANK[sk.max]
    if NR and level >= (NR[2] or 0) then
      if not (fresh and ch.trainer ~= nil) then
        local mx = st.max
        st.max = sk.max + 75
        local after = pick(st)
        st.max = mx
        local afterRate = after and after.rate or 0
        if not material and afterRate <= 0 then afterRate = 1e-9 end -- skill mode: the trainer is the only way on
        local tr = nearestTrainer(m.prof, sk.max, here)
        ch = { map = map, t = now, trainer = tr and PZ.TrainerPays(rate, afterRate, tr.trip) and tr or false }
        self.choice, fresh = ch, true
      end
      local tr = ch.trainer
      if tr then
        local t = tr.t
        return waypoint(out, here, { map = t.map, x = t.x, y = t.y, name = t.name },
          g, m, format("%d/%d: train %s %s at %s (%s)", sk.rank, sk.max, NR[1], m.prof, tostring(t.name or "the trainer"),
            mins(tr.trip)), "profmode:train:" .. tostring(t.npc or t.name))
      end
    end
  end
  local sc = scanStep(g, sk, m, map, level, now)
  if not (fresh and ch.zone ~= nil and ch.done == sc.done) then
    local cands = {}
    for mp, z in pairs(sc.res) do if mp ~= map and z.rate > rate * K.SWITCH then cands[#cands + 1] = z end end
    tsort(cands, function(a, b) return a.rate > b.rate end)
    local zones = {}
    for i = 1, math.min(#cands, K.PRICED) do
      local z = cands[i]
      zones[#zones + 1] = { map = z.map, rate = z.rate, x = z.x, y = z.y, id = z.id, trip = PZ.Trip(here, z) }
    end
    ch = { map = map, t = now, done = sc.done, trainer = ch and ch.map == map and ch.trainer or nil,
      zone = PZ.Choose(rate, zones) or false }
    self.choice = ch
  end
  local z = ch.zone
  if not z then return nil end
  local name = g.label and g.label(z.id) or Live.NODE_NAME[z.id] or "nodes"
  return waypoint(out, here, { map = z.map, x = z.x, y = z.y, name = zoneName(z.map) }, g, m,
    format("%s in %s, %d %s/h after a %s trip", name, zoneName(z.map), floor(z.rate * 3600 + 0.5),
      material and m.name or "skill", mins(z.trip)), format("profmode:zone:%d:%d:%d", z.map, floor(z.x), floor(z.y)))
end

-- /reload: the mode is kept in this character's DingRushLog.profMode ({prof, node}); off clears it.
function PZ.Save(m)
  if type(DingRushLog) ~= "table" then return end
  DingRushLog.profMode = type(m) == "table" and { prof = m.prof:lower(), node = m.node, sess = m.sess } or nil
end

function PZ.Restore()
  local s = type(DingRushLog) == "table" and DingRushLog.profMode
  if type(s) ~= "table" or type(s.prof) ~= "string" or PM.mode then return PM.mode end
  local m = PM.Parse(s.prof .. " " .. tostring(s.node or ""))
  if type(m) ~= "table" then DingRushLog.profMode = nil return nil end
  PM.mode, PM.cur, PM.place, PM.status = m, nil, nil, nil
  m.sess = type(s.sess) == "table" and s.sess or nil -- #827: the session is kept; none saved starts one at the next card
  DR.Print(format("profession mode kept: %s%s (/dr profession off goes back to leveling)", m.prof,
    m.name and (", " .. m.name .. " and up") or ""))
  return m
end

function PZ.Reset() PZ.scan, PZ.choice = nil, nil end

DR:On("PLAYER_LOGIN", function() pcall(PZ.Restore) end)
