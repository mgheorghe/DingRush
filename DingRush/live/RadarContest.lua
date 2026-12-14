-- Live, part 5/13 (3/3): competition in the step's hunt area (#161, #189).
local _, DR = ...
local Live = DR.Live
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- the earlier parts' locals
local COLOR, settings, enabled, npcIDFromGUID = Live._.COLOR, Live._.settings, Live._.enabled, Live._.npcIDFromGUID
local mapName, inCombat, busy, dist01, qdb = Live._.mapName, Live._.inCombat, Live._.busy, Live._.dist01, Live._.qdb
local questieRate, routerOn, v2Area = Live._.questieRate, Live._.routerOn, Live._.v2Area
local RK = {
  CONTEST_EVERY = 5,
  TP_EVERY = 10,
  CONTEST_HOLD = 120,
  CONTEST_EMPTY = 90,
  CONTEST_FRESH = 15,  -- s: Live:Contest() returns nil for an older sample
}
Live.RadarK = RK
Live.CONTEST_K = { MIN_PTS = 3, COVER = 0.5, CAVE_REACH = 50 }

function Live:ContestMobs(s, area)
  local set, n = {}, 0
  local function add(id) id = tonumber(id); if id and not set[id] then set[id] = true; n = n + 1 end end
  if area and type(area.mobs) == "table" then for _, id in ipairs(area.mobs) do add(id) end end
  if type(s.mobs) == "table" then for _, id in ipairs(s.mobs) do add(id) end end
  local ob = self.huntObj
  if ob and type(ob.npcs) == "table" then for _, id in ipairs(ob.npcs) do add(id) end end
  return n > 0 and set or nil
end

-- #161: what the empty clock looks at. Contains no new file-level locals.
do
  local K = Live.CONTEST_K
  local cache = setmetatable({}, { __mode = "k" }) -- step -> "<ids>@map" -> { pts, nsp, cave }

  -- The named target of the step's hunt: { npc, name } when every NPC of the objective it hunts (else every
  -- mob of the camp) is one the Radar calls named (rare, unique, few spawn points for one or two drops).
  function Live:ContestNamed(s, want)
    local R = self.Radar
    if not (R and R.Named and want) then return nil end
    local ob = not self.huntActive and self.huntObj or nil
    local ids, need, kill = {}, nil, nil
    if ob and type(ob.npcs) == "table" and #ob.npcs > 0 then
      for _, id in ipairs(ob.npcs) do ids[#ids + 1] = tonumber(id) end
      need, kill = tonumber(ob.need), type(ob.o) == "table" and ob.o.type == "monster"
    else
      for id in pairs(want) do ids[#ids + 1] = id end
      table.sort(ids)
    end
    if #ids == 0 then return nil end
    for _, id in ipairs(ids) do
      local ok, named = pcall(R.Named, R, id, #ids, need, kill)
      if not (ok and named) then return nil end
    end
    local c = R.Info and R:Info(ids[1]) or nil
    return { npc = ids[1], name = (c and c.name) or self:NpcName(ids[1]) or "named mob" }
  end

  -- The spawn points of the camp's mobs on map (QuestieDB; the area's pts when it has none): pts (each with the
  -- key the Radar checks it by), nsp (how many spawn points) and the reviewed cave they are in (or nil).
  function Live:ContestPoints(s, area, want, map)
    local ids = {}
    for id in pairs(want) do ids[#ids + 1] = id end
    table.sort(ids)
    local ck = table.concat(ids, ",") .. "@" .. tostring(map)
    local byStep = cache[s] or {}
    cache[s] = byStep
    local hit = byStep[ck]
    if hit then return hit.pts, hit.nsp, hit.cave end
    local pts = self:HuntPoints({ key = "contest:" .. table.concat(ids, ","), npcs = ids }, map)
    if #pts == 0 and area and type(area.pts) == "table" and (area.map or s.map) == map then
      pts = {}
      for _, p in ipairs(area.pts) do
        local x, y = tonumber(p[1] or p.x), tonumber(p[2] or p.y)
        if x and y then pts[#pts + 1] = { x = x, y = y, key = "area:" .. tostring(s.area) .. ":" .. x .. ":" .. y } end
      end
    end
    local nsp = #pts
    -- a reviewed cave: the quest's (CaveData.quests), else one a mob of the camp lives in (CaveData.npcs)
    local C, D = DR.Caves, DR.CaveData
    local key = C and C.QuestCave and C.QuestCave(s.q) or nil
    if not key and type(D) == "table" and type(D.npcs) == "table" then
      for _, id in ipairs(ids) do if type(D.npcs[id]) == "string" then key = D.npcs[id] break end end
    end
    local cave = key and C and C.Get and C.Get(key, map) or nil
    if cave then
      local inside = {}
      for _, p in ipairs(pts) do
        for _, e in ipairs(cave.mouth) do
          local d = dist01(map, p.x / 100, p.y / 100, e[1] / 100, e[2] / 100)
          if d and d <= (tonumber(cave.mr) or 200) + K.CAVE_REACH then inside[#inside + 1] = p break end
        end
      end
      if #inside == 0 and type(cave.c) == "table" and cave.c[1] then
        inside[1] = { x = cave.c[1], y = cave.c[2], key = "cave:" .. key }
      end
      if #inside > 0 then pts = inside else key = nil end
    else
      key = nil
    end
    byStep[ck] = { pts = pts, nsp = nsp, cave = key }
    return pts, nsp, key
  end

  -- Marks the points within nameplate range checked (Radar.checked; in a cave only from inside it) and returns
  -- the share of them checked since `since` (0 without one).
  function Live:ContestCover(pts, cave, map, px, py, now, since)
    local R = self.Radar
    if not (R and type(R.checked) == "table" and #pts > 0) then return 0 end
    local look = true
    if cave then
      local C = DR.Caves
      local ok, v = pcall(C.Inside, cave)
      look = ok and v and true or false
    end
    local range = R.CheckRange and R.CheckRange() or 40
    local x, y = px / 100, py / 100
    local n = 0
    for _, p in ipairs(pts) do
      if look then
        local d = dist01(map, x, y, p.x / 100, p.y / 100)
        if d and d <= range then R.checked[p.key] = now end
      end
      local c = R.checked[p.key]
      if since and c and c >= since then n = n + 1 end
    end
    return n / #pts
  end

  -- The Radar saw r ({npc, name, tapped, ...}): a wanted mob of the step's camp ends the empty clock, and the
  -- router's contested flag for the camp goes at once (Router:ContestSeen). Returns whether it was one.
  function Live:ContestSeen(r)
    local s = self.step
    if not (type(r) == "table" and not r.dead and s and s.type == "COMPLETE") then return false end
    local want = self:ContestMobs(s, v2Area(self.route, s))
    local npc = tonumber(r.npc)
    if not (want and npc and want[npc]) then return false end
    local st = self.contestSt
    if st and st.step == s then st.empty, st.armed = nil, true end
    local c = self.contest
    if c and c.q == s.q then
      c.emptyFor, c.emptyOK, c.searched = 0, false, false
      if (c.crowdedFor or 0) < RK.CONTEST_HOLD then c.contested = false end
    end
    self.contestLine = nil
    local R = DR.Router
    if R and R.ContestSeen then
      local ok, err = pcall(R.ContestSeen, R, s, r)
      if not ok then DR:Error("router contest seen", err) end
    end
    return true
  end
end

function Live:InHuntArea(s, area, map, px, py)
  if area and tonumber(area.x) and tonumber(area.y) and px and (area.map or s.map) == map then
    local d = dist01(map, px / 100, py / 100, area.x / 100, area.y / 100)
    if d then return d <= (tonumber(area.r) or 80) + 30 end
  end
  local N = DR.Nav
  return (N and N.InsideArea and N:InsideArea(s)) and true or false
end

-- One nameplate sample: free, tapped, players, seen (objective mobs in view).
function Live:SamplePlates(want)
  local free, tapped, players = 0, 0, 0
  local me = DR.Plain(UnitGUID("player"))
  for _, p in ipairs(Live.PlatesNow()) do -- #182
    if p.player then
      if not p.party and p.guid ~= me then players = players + 1 end
    elseif not p.dead and ((want and p.npc and want[p.npc]) or (not want and p.hostile)) then
      if p.tapped then tapped = tapped + 1 else free = free + 1 end
    end
  end
  return free, tapped, players
end

-- #94, #366: said once per cause (kept across reloads in the saved vars, cleared when plates are seen on).
function Live:PlatesHint()
  if self.platesHinted then return end
  self.platesHinted = true
  local db = type(DingRushDB) == "table" and DingRushDB or nil
  if db and db.platesHinted then return end
  if db then db.platesHinted = true end
  DR.Print("Enemy nameplates are off: the contested-camp check and the radar can't see mobs. Turn them on (Interface > Nameplates > Enemy Units, or the V key).")
end

-- The contested check with enemy plates off (#189): what is still visible. 3+ other players on friendly plates, or wanted mobs you target or mouse over
-- that others tapped (kept WEAK.WINDOW s by GUID). Crowded for WEAK.HOLD s counts; never in a town or inn, never an empty camp.
-- No evidence at all: an unknown sample. A weak sample reaches the router like a plate one, with its own clock after the hold.
Live.WEAK = { PLAYERS = 3, TAPPED = 2, WINDOW = 180, HOLD = 240 }
function Live:TickContestWeak(s, st, now, want)
  local W = Live.WEAK
  local resting = IsResting and DR.Plain(IsResting())
  local seenT = st.wtap
  if not seenT then seenT = {}; st.wtap = seenT end
  local free, players = 0, 0
  if not resting then
    for _, u in ipairs({ "target", "mouseover" }) do
      if DR.Plain(UnitExists(u)) and not DR.Plain(UnitIsPlayer(u)) and not DR.Plain(UnitIsDead(u)) then
        local guid = DR.Plain(UnitGUID(u))
        local id = type(guid) == "string" and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")) or nil
        if id and (not want or want[id]) then
          if DR.Plain(UnitIsTapDenied(u)) then seenT[guid] = now else free = free + 1 end
        end
      end
    end
    local me = DR.Plain(UnitGUID("player"))
    for _, p in ipairs(Live.PlatesNow()) do
      if p.player and not p.party and p.guid ~= me then players = players + 1 end
    end
  end
  local tapped = 0
  for g, t in pairs(seenT) do
    if now - t > W.WINDOW then seenT[g] = nil else tapped = tapped + 1 end
  end
  local evidence = not resting and (free > 0 or tapped > 0 or players > 0)
  local crowded = evidence and (players >= W.PLAYERS or (tapped >= W.TAPPED and free == 0))
  st.crowd = crowded and (st.crowd or now) or nil
  local crowdedFor = st.crowd and (now - st.crowd) or 0
  local held = crowdedFor >= W.HOLD
  local c = { weak = true, unknown = (not evidence) or nil, free = free, tapped = held and tapped or 0,
    players = held and players or 0, t = now, contested = held, crowdedFor = crowdedFor, emptyFor = 0,
    area = s.area, q = s.q }
  self.contest = c
  if not evidence then return end
  local R = routerOn()
  if R and R.Contested then
    local ok, err = pcall(R.Contested, R, s.area, c)
    if not ok then DR:Error("router contested", err) end
  end
end

function Live:TickContest(out, map, px, py, now)
  local s = self.step
  if not (s and s.type == "COMPLETE" and map and px) or busy() then self.contest, self.contestSt = nil, nil return end
  if self.contestT and now - self.contestT < RK.CONTEST_EVERY then
    if self.contestLine then out[#out + 1] = self.contestLine end
    return
  end
  self.contestT, self.contestLine = now, nil
  local area = v2Area(self.route, s)
  if not self:InHuntArea(s, area, map, px, py) then self.contest, self.contestSt = nil, nil return end
  local st = self.contestSt
  if not st or st.step ~= s then st = { step = s, since = now }; self.contestSt = st end
  -- #94: enemy nameplates off: the weak check (#189), else the sample is unknown (nothing seen says nothing); one hint
  if DR.PlatesOn() == false then
    st.empty = nil
    self:PlatesHint()
    self:TickContestWeak(s, st, now, self:ContestMobs(s, area))
    return
  end
  self.platesHinted = nil
  if type(DingRushDB) == "table" then DingRushDB.platesHinted = nil end
  local want = self:ContestMobs(s, area)
  local free, tapped, players = self:SamplePlates(want)
  local seen = free + tapped
  -- #161: a named target (rare, unique, few spawns) not up is a respawn wait or a search, never an empty camp
  local named = self:ContestNamed(s, want)
  -- an empty camp counts only once an objective mob was seen here or one of ours died lately (a named target:
  -- from the start, for the search)
  local lk = Live.lastKill
  if seen > 0 or (lk and now - lk.t <= RK.CONTEST_EMPTY and lk.t >= st.since - RK.CONTEST_EMPTY) then st.armed = true end
  local crowded = (seen > 0 and tapped / seen > 0.5) or players >= 2
  st.crowd = crowded and (st.crowd or now) or nil
  st.empty = (seen == 0 and (st.armed or named)) and (st.empty or now) or nil
  local crowdedFor = st.crowd and (now - st.crowd) or 0
  local emptyFor = st.empty and (now - st.empty) or 0
  -- #161: ... and only after most of its spawn points were in nameplate range while it stayed empty
  local pts, nsp, cave = {}, 0, nil
  if want then pts, nsp, cave = self:ContestPoints(s, area, want, map) end
  local cover = self:ContestCover(pts, cave, map, px, py, now, st.empty)
  local K = Live.CONTEST_K
  local several = not named and nsp >= K.MIN_PTS
  local emptyOK = several and emptyFor >= RK.CONTEST_EMPTY and cover > K.COVER
  local searched = named ~= nil and seen == 0 and emptyFor >= RK.CONTEST_EMPTY and cover > K.COVER
  local contested = crowdedFor >= RK.CONTEST_HOLD or emptyOK
  local c = { free = free, tapped = tapped, players = players, t = now, contested = contested,
    crowdedFor = crowdedFor, emptyFor = emptyFor, area = s.area, q = s.q,
    emptyOK = emptyOK, cover = cover, npts = nsp, cave = cave,
    named = named and named.name or nil, npc = named and named.npc or nil, searched = searched }
  self.contest = c
  if not self.tpT or now - self.tpT >= RK.TP_EVERY - 0.01 then
    self.tpT = now
    DR:Rec("tp", free, tapped, players)
  end
  local R = routerOn()
  if R and R.Contested then
    local ok, err = pcall(R.Contested, R, s.area, c)
    if not ok then DR:Error("router contested", err) end
  end
  -- With Router.lua running, the router says it (a "contested" decision, alt switch); Live's
  -- own line is for version 1 routes.
  if contested and not R then
    local why
    if emptyOK then why = "no target mobs in sight"
    elseif players >= 2 then why = format("%d other players here", players)
    else why = format("%d of %d mobs tapped by others", tapped, seen) end
    local alt = area and area.alt and type(self.route) == "table" and type(self.route.areas) == "table"
      and self.route.areas[area.alt]
    local txt = "Contested: " .. why .. (alt and " \194\183 try the other camp" or " \194\183 consider moving on")
    self.contestLine = { text = txt, c = COLOR.gate, prio = 48 }
    out[#out + 1] = self.contestLine
  end
end

-- Contract C8: the latest sample {free, tapped, players, t, contested, crowdedFor, emptyFor, area, q, unknown; #161:
-- emptyOK (the empty camp counts), cover (share of spawn points checked while empty), npts, cave, named / npc,
-- searched (not up after the search)}, or nil outside a COMPLETE area or when the sample is stale.
function Live:Contest()
  local c = self.contest
  if c and GetTime() - c.t <= RK.CONTEST_FRESH then return c end
  return nil
end
