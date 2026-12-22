-- Plan, gathering on the curve (#202; docs/DESIGN-V6.md 5.8, 5.12): the skill each stage's zone needs (Value.Need), the
-- skill the plan has there (quest-path nodes, a catch-up farm when short), each rank as an errand of the plan's stop, and
-- the time it adds. GatherCurve is pure (tools/gather_table.py); GatherPlan is the record's view, memoised; the Plan page reads GatherGoals.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
DR = DR or {}
local Plan = DR.Plan or {}
DR.Plan = Plan

local floor, min, max = math.floor, math.min, math.max
local format, tostring, tonumber, type, ipairs = string.format, tostring, tonumber, type, ipairs

-- The model's numbers. The hours are DESIGN-V6 5.12's: the nodes the quest path passes while they give skill, the
-- catch-up farm at Value.Replace when a stage starts short, the walk to the trainer at a stop.
Plan.GATHER_K = {
  nodeSec = 30,    -- s a quest-path node takes (the step off the path and the work): Value.POINT.STREAM's 30. ESTIMATE
  errandSec = 60,  -- the walk to the profession trainer inside a stop's town. ESTIMATE
  take = 0.25,     -- a node is taken while its chance of a point is this or more (green's average). ESTIMATE
  waitLevels = 2,  -- a rank due at stops with no trainer of it waits this many levels for one, then is a trip ...
  tripSec = 600,   -- ... of this many s (#235: the marathon's median trip, Gather.K.TRIP_SEC)
  stopYd = 300,    -- a trainer this close to a stop's NPC (or anywhere in a capital) is at the stop (Gather.K.STOP_YD)
  dungeon = 0,     -- the share of a stage's quest-path nodes a dungeon run passes (#404: its veins are inside, off the line)
  ahead = 5,       -- #403: a stage's zones also hold the veins Value.Need gives this many levels on. ESTIMATE (zone rule)
  profs = { "Mining", "Herbalism" },
}
local GK = Plan.GATHER_K
-- the rank a cap leads to: its name and the cap it gives; the skill it needs is the cap less 25 (50, 125, 200)
local RANK = { [75] = { "Journeyman", 150 }, [150] = { "Expert", 225 }, [225] = { "Artisan", 300 } }
Plan.GATHER_RANK = RANK

-- n quest-path nodes of skill req at skill s under cap, in closed form (Value.NodeChance): a point each below yellow (req
-- + 25); from there ds/dn = (grey - s) / (grey - yellow), so s nears grey (req + 100) as e^(-n / 75). Nodes are taken
-- while their chance is take or more; at the cap each gives none. -> taken, gained, lost, s
function Plan.GatherStream(s, cap, req, n, take)
  local P = DR.Value.POINT
  local Y, G = req + P.NODE_YELLOW, req + P.NODE_GREY
  local lim = min(cap, G - (take or 0) * (G - Y)) -- (above it a node is not worth leaving the path for)
  local s0, taken = s, 0
  if s < req or n <= 0 then return 0, 0, 0, s end
  if s < Y and s < lim then -- orange and yellow: a point a node
    local k = min(n, Y - s, lim - s)
    s, n, taken = s + k, n - k, k
  end
  if n > 0 and s >= Y and s < lim then
    local w = G - Y
    local k = lim < G and w * math.log((G - s) / (G - lim)) or math.huge -- (the nodes to the limit)
    if k <= n then s, n, taken = lim, n - k, taken + k
    else s, n, taken = G - (G - s) * math.exp(-n / w), 0, taken + n end
  end
  local lost, c = 0, DR.Value.NodeChance(s, req)
  if n > 1e-9 and s >= cap and c >= (take or 0) and c > 0 then lost = n * c end
  return taken, s - s0, lost, s
end

-- #403: n quest-path nodes where the zones hold veins of skill need and of up (the next tier's): need's until the
-- skill reaches up, then up's (a vein of a higher req gives a point at least as often), so the skill does not stop at
-- need's green while the next tier's veins still give points. -> taken, gained, lost, s
function Plan.GatherTiers(s, cap, need, up, n, take)
  if not up or up <= need or up >= cap then return Plan.GatherStream(s, cap, need, n, take) end
  local s0, t1 = s, 0
  if s < up then
    t1, _, _, s = Plan.GatherStream(s, up, need, n, take)
    if s < up then return t1, s - s0, 0, s end
  end
  local t2, _, lost
  t2, _, lost, s = Plan.GatherStream(s, cap, up, n - t1, take)
  return t1 + t2, s - s0, lost, s
end

-- The ranks a curve trains at level (at stop, stage k): each whose skill (cap - 25) and level are met, unless trainerAt says
-- no trainer is there (then it waits GK.waitLevels from due, then is a trip), while cap < upTo (when given). -> cap, due
-- (#482: gathering and crafting share it)
function Plan.CurveTrain(out, prof, skill, cap, due, level, stop, k, trainerAt, upTo)
  local P = DR.Value.POINT
  while RANK[cap] and (not upTo or cap < upTo) and skill >= cap - 25 and level >= (P.RANK_LEVEL[cap] or 0) do
    local trip = stop and trainerAt and trainerAt(stop, prof, cap) == false or nil
    if trip then
      due = due or level
      if level - due < GK.waitLevels then return cap, due end
    end
    local r = RANK[cap]
    out.errands[#out.errands + 1] = { rank = r[1], prof = prof, req = cap - 25, cap = r[2], at = level, stop = stop,
      stage = k, trip = trip }
    cap, due = r[2], nil
    out.errand = out.errand + (trip and GK.tripSec or GK.errandSec)
  end
  return cap, due
end

-- stages: { {at, to (levels), sec (played s), need?, stops = {{at, ...}}, id, dungeon (GK.dungeon of its nodes; no catch-up when 0)} }; skill, cap: where the profession starts.
-- o.stops (an Atlas plan): a rank is trained at the first stop where its skill and level are met and o.trainerAt(stop, prof, cap) is not false; after GK.waitLevels at stops without one, a trip (GK.tripSec). Without stops: at the next stage's start.
-- -> {prof, rows = {{k, id, at, to, need, skillIn, capIn, catch, short, nodes, gained, lost, stream, skillOut, dungeon}}, errands = {{rank, prof, req, cap, at, stop, stage, trip}}, sec, stream, catch, errand, lost, skill, cap}
function Plan.GatherCurve(stages, prof, skill, cap, o)
  local V = DR.Value
  local P = V and V.POINT
  o = o or {}
  local out = { prof = prof, rows = {}, errands = {}, sec = 0, stream = 0, catch = 0, errand = 0, lost = 0 }
  if not (P and P.TAU[prof] and type(stages) == "table") then return out end
  skill, cap = max(1, tonumber(skill) or 1), tonumber(cap) or 75
  local perH = (P.STREAM[prof] or 0) / GK.nodeSec
  local due -- the level a rank fell due at stops with no trainer of it
  local function train(level, stop, k) cap, due = Plan.CurveTrain(out, prof, skill, cap, due, level, stop, k, o.trainerAt) end
  for k, st in ipairs(stages) do
    local at = tonumber(st.at) or 1
    local to = max(at, tonumber(st.to) or at)
    if o.stops then
      for _, s in ipairs(type(st.stops) == "table" and st.stops or NO_LIST) do train(tonumber(s.at) or at, s, k) end
    else
      train(at, nil, k)
    end
    local need = tonumber(st.need) or V.Need(prof, floor(to))
    local share = st.dungeon and (tonumber(GK.dungeon) or 0) or 1
    local row = { k = k, id = st.id, at = at, to = to, need = need, skillIn = skill, capIn = cap, catch = 0,
      dungeon = st.dungeon and true or nil }
    if share > 0 and skill < need then -- the catch-up farm, as far as the cap lets it
      local tgt = min(need, cap)
      if tgt > skill then
        row.catch = (tgt - skill) * (V.Replace(prof, skill, at) or 0)
        skill = tgt
      end
      if skill < need then row.short = need - skill end
    end
    local up = not st.need and (GK.ahead or 0) > 0 and V.Need(prof, floor(to) + GK.ahead) or nil
    local taken, gained, lost
    taken, gained, lost, skill = Plan.GatherTiers(skill, cap, need, up, (tonumber(st.sec) or 0) / 3600 * perH * share, GK.take)
    row.nodes, row.gained, row.lost, row.stream, row.skillOut = taken, gained, lost, taken * GK.nodeSec, skill
    out.stream, out.catch, out.lost = out.stream + row.stream, out.catch + row.catch, out.lost + lost
    out.rows[#out.rows + 1] = row
  end
  out.sec = out.stream + out.catch + out.errand
  out.skill, out.cap = skill, cap
  return out
end

-- The plan's stages from where you are: an Atlas plan's seq (stages and grinds of stays cur on, each with the stops before
-- it; dg marks a dungeon stage), else its stays. The stage you are in counts from your level; sec is played (priced x
-- the pace). -> stages, hasStops
function Plan.GatherStages(p, level)
  if type(p) ~= "table" or type(p.stays) ~= "table" then return {}, false end
  local cur = tonumber(p.cur) or 1
  local pace = type(p.eta) == "table" and tonumber(p.eta.pace) or 1
  level = tonumber(level) or 1
  local out = {}
  local function add(id, at, to, sec, stops, dungeon)
    at, to = tonumber(at), tonumber(to)
    if not (at and to) or to <= level then return end
    local f = 1
    if at < level and to > at then f, at, stops = (to - level) / (to - at), level, nil end -- (its stops are behind you)
    out[#out + 1] = { id = id, at = at, to = to, sec = (tonumber(sec) or 0) * f * pace, stops = stops, dungeon = dungeon }
  end
  local seq = type(p.atlas) == "table" and type(p.atlas.seq) == "table" and p.atlas.seq
  if seq then
    local pend = {}
    for _, a in ipairs(seq) do
      if type(a) == "table" and a.k == "stop" then
        pend[#pend + 1] = a
      elseif type(a) == "table" and (a.k == "stage" or a.k == "grind") then
        local st = tonumber(a.st)
        if st and st >= cur then add(st, a.at, a.to, a.sec, pend, type(a.dg) == "table" or nil) end
        pend = {}
      end
    end
    return out, true
  end
  for i = cur, #p.stays do
    local s = p.stays[i]
    if type(s) == "table" and not s.done then
      local nx = p.stays[i + 1]
      add(i, s.enter, (type(nx) == "table" and tonumber(nx.enter)) or s.leave, s.sec)
    end
  end
  return out, false
end

-- Your skill and cap in prof (Live.skills), else nil.
function Plan.SkillOf(prof)
  local L = DR.Live
  local sk = L and type(L.skills) == "table" and L.skills[prof]
  if type(sk) == "table" and tonumber(sk.rank) then return tonumber(sk.rank), tonumber(sk.max) or 75 end
  return nil
end
local skillOf = Plan.SkillOf

-- Is prof a goal on the curve? Its pace "curve", or learned with no pace (a ticked gathering profession's default).
function Plan.GatherOn(prof)
  local K = Plan.K
  if type(K) == "table" and K.gatherCurve == false then return false end
  local pace = DR.ProfPace and DR.ProfPace(prof)
  if pace == "curve" then return true end
  return pace == nil and skillOf(prof) ~= nil
end

-- The curve of prof on the plan from where you are (memoised on the plan, its stay, your level and skill), or nil
-- (not a goal, no plan). A goal not learned yet starts at 1 of 75.
local memo = {}
function Plan.GatherPlan(p, prof)
  if type(p) ~= "table" or not Plan.GatherOn(prof) then return nil end
  local skill, cap = skillOf(prof)
  skill, cap = skill or 1, cap or 75
  local lv = Plan.LevelNow and Plan.LevelNow() or 1
  local seq = type(p.atlas) == "table" and p.atlas.seq or false
  local L = DR.Live
  local key = table.concat({ tostring(p.made), tostring(p.cur), tostring(seq), floor(lv * 10), skill, cap,
    tostring(type(p.eta) == "table" and p.eta.pace), tostring(L and L.services) }, "|")
  local m = memo[prof]
  if m and m.p == p and m.key == key then return m.v end
  local stages, stops = Plan.GatherStages(p, lv)
  local v = Plan.GatherCurve(stages, prof, skill, cap, { stops = stops, trainerAt = Plan.GatherTrainerAt })
  v.level = lv
  memo[prof] = { p = p, key = key, v = v }
  return v
end

-- Does a trainer of prof's rank after cap stand at the stop (Live's services index and TrainMatch, as the town
-- errand's)? true | false; nil when that cannot be told (no index yet, the stop's NPC not found).
local trMemo = {}
function Plan.GatherTrainerAt(stop, prof, cap)
  local MV, L = DR.Moves, DR.Live
  local r = RANK[tonumber(cap)]
  if not (r and type(stop) == "table" and MV and MV.NpcAt and L and L.TrainMatch and type(L.services) == "table") then
    return nil
  end
  local key = tostring(stop.town) .. ":" .. prof .. ":" .. cap
  local m = trMemo[key]
  if m and m.svc == L.services then return m.v end
  local at = MV.NpcAt(stop.town)
  local v
  if type(at) == "table" and at.map then
    v = false
    local CITY, PD = L.CITY or {}, DR.Nav and DR.Nav.PointDistance
    local okM, match = pcall(L.TrainMatch, L, { name = prof, max = cap }, r[1])
    for _, n in ipairs(okM and type(L.services[at.map]) == "table" and L.services[at.map] or NO_LIST) do
      local okT, hit = pcall(match, n)
      if okT and hit then
        local d = not CITY[at.map] and PD and PD(at, { map = at.map, x = n.x, y = n.y })
        if CITY[at.map] or (d and d <= GK.stopYd) then v = true break end
      end
    end
  end
  trMemo[key] = { svc = L.services, v = v }
  return v
end

---------------------------------------------------------------------------------------------------- words
-- A stop's town in words: a capital's name, else the sub-zone at its NPC, else the zone; nil without a place.
function Plan.GatherStopName(stop)
  local MV, L = DR.Moves, DR.Live
  local at = type(stop) == "table" and MV and MV.NpcAt and MV.NpcAt(stop.town)
  if type(at) ~= "table" or not at.map then return nil end
  local city = L and L.CITY and L.CITY[at.map]
  if city then return city end
  local N = DR.Nav
  local ok, sub = pcall(function() return N and N.SubzoneAt and N.SubzoneAt(at.map, at.x, at.y) end)
  if ok and type(sub) == "string" and sub ~= "" then return sub end
  return DR.ZoneName and DR.ZoneName(at.map) or nil
end

local function hrs(sec)
  local h = (tonumber(sec) or 0) / 3600
  if h < 1 then return format("~%d min", floor(h * 60 + 0.5)) end
  return format("~%.1f h", floor(h * 10 + 0.5) / 10)
end

-- An errand in words: "Expert (125) at the stop at Ironforge, level 24" | "... at the next town, level 24" | "Expert
-- (125): a trip to its trainer from the stop at Lakeshire, level 26 (~10 min)".
local function errandText(e)
  local where = e.stop and Plan.GatherStopName(e.stop)
  where = where and ("the stop at " .. where) or (e.stop and "the plan's stop" or "the next town")
  if e.trip then
    return format("%s (%d): a trip to its trainer from %s, level %d (~%d min)", e.rank, e.req, where, floor(e.at),
      floor(GK.tripSec / 60 + 0.5))
  end
  return format("%s (%d) at %s, level %d", e.rank, e.req, where, floor(e.at))
end
Plan.GatherErrandText = errandText

-- The Plan page's goal lines: {text, tip} each, a profession a line; {} when none is a goal.
-- "Mining on the curve: 118 now; Expert (125) at the stop at Ironforge, level 24; ~3.2 h of gathering to 60"
function Plan.GatherGoals(p)
  local out = {}
  for _, prof in ipairs(GK.profs) do
    local c = Plan.GatherPlan(p, prof)
    if c then
      local sk = skillOf(prof)
      local parts = { format("%s on the curve: %s", prof, sk and format("%d now", sk) or "not learned yet") }
      local e = c.errands[1]
      if e then parts[#parts + 1] = errandText(e) end
      parts[#parts + 1] = format("%s of gathering to 60", hrs(c.sec))
      local short
      for _, r in ipairs(c.rows) do
        if r.short and r.short >= 1 then short = r break end
      end
      local tip = { format("%d at 60 (cap %d)", floor(c.skill), c.cap),
        format("Nodes on your quest path %s, catch-up farms %s, trainer walks %s", hrs(c.stream), hrs(c.catch), hrs(c.errand)) }
      for k = 2, #c.errands do tip[#tip + 1] = "Then " .. errandText(c.errands[k]) end
      if c.lost >= 1 then tip[#tip + 1] = format("~%d points lost at the cap before a trainer", floor(c.lost + 0.5)) end
      if short then
        local z = DR.ZoneName and type(p.stays) == "table" and type(p.stays[short.id]) == "table" and DR.ZoneName(p.stays[short.id].map)
        tip[#tip + 1] = format("Short at level %d%s: the nodes need %d, the cap holds you at %d", floor(short.at),
          z and (" (" .. z .. ")") or "", short.need, floor(short.need - short.short))
      end
      out[#out + 1] = { text = table.concat(parts, "; "), tip = table.concat(tip, "\n"), prof = prof }
    end
  end
  return out
end

-- The ranks the curve trains at each stop of the plan: {[stop record] = {"Expert Mining", ...}}.
function Plan.GatherStopErrands(p)
  local out, profOf = {}, {}
  for _, prof in ipairs(GK.profs) do
    local c = Plan.GatherPlan(p, prof)
    for _, e in ipairs(c and c.errands or NO_LIST) do
      if type(e.stop) == "table" then
        profOf[e.stop] = profOf[e.stop] or prof -- (#226: the first profession's icon marks the stop)
        local l = out[e.stop] or {}
        l[#l + 1] = e.rank .. " " .. prof .. (e.trip and " (a trip to its trainer)" or "")
        out[e.stop] = l
      end
    end
  end
  return out, profOf
end

-- Stay i's need in words (its first stage on the curve that is not a dungeon run): "Mining 125 (~118 on arrival)", or nil.
function Plan.GatherNeedText(p, i)
  local parts = {}
  for _, prof in ipairs(GK.profs) do
    local c = Plan.GatherPlan(p, prof)
    for _, r in ipairs(c and c.rows or NO_LIST) do
      if r.id == i and not r.dungeon then
        parts[#parts + 1] = format("%s %d (~%d on arrival%s)", prof, r.need, floor(r.skillIn),
          r.catch > 0 and (", " .. hrs(r.catch) .. " of catch-up") or "")
        break
      end
    end
  end
  return #parts > 0 and table.concat(parts, "; ") or nil
end

-- A number for the page's signature: your gathering skills and caps (a point gained redraws the goals).
function Plan.GatherSum()
  local h = 0
  for _, prof in ipairs(GK.profs) do
    local s, c = skillOf(prof)
    h = (h * 31 + (s or 0)) % 1000003
    h = (h * 31 + (c or 0)) % 1000003
  end
  return h
end

-- Forget the memo (a test, a rebuilt plan).
function Plan.GatherReset() memo, trMemo = {}, {} end
