-- Plan, the zone swap's prices (#116, #121; read-only): for each of the next stays, every zone open at its level anywhere
-- in the world, priced like for like by the re-flow (PlanSearch.Reflow). A job of its own (Craft.JOBS, one re-flow a run),
-- started only from the Plan page and /dr swap; the page reads Plan.SwapCosts and computes nothing.
local _, DR = ...
local Plan = DR.Plan
local floor, max, abs = math.floor, math.max, math.abs
local format, ipairs, pairs, type, tonumber, tostring, sort = string.format, ipairs, pairs, type, tonumber, tostring,
  table.sort
-- #153: the earlier parts' locals (Plan._)
local K, rt, levelNow = Plan._.K, Plan._.rt, Plan._.levelNow
local arith, retimeCtx = Plan._.arith, Plan._.retimeCtx
local co_yield = coroutine.yield
local EMPTY = {}
local DOT, ELL = " \194\183 ", "\226\128\166"
local JOB = "plan swaps"
local NOARGS = {} -- (JOBS.Add from the running job: nil args would end it, a table runs it again)
-- The lowest level an open option's bracket can start at below yours: the Atlas's widest band (12 levels) + K.late.
local SK = {
  OPT_BACK = 13,
  POOL_UP = 10,
}
Plan.SwapK = SK
-- The pool holds the options open from the stay's level to this many levels above it (the window's reach).

Plan.SwapGen = Plan.SwapGen or 0 -- bumped by every new order put in (Plan._.install): results on the old one go stale
Plan.SwapVer = 0                 -- bumped by every result stored (the Plan page's signature)

local function inFight()
  local U = DR.U
  return U and U.flag and U.flag(UnitAffectingCombat) or false
end
local function band(o)
  local b = type(o.band) == "table" and o.band or EMPTY
  return tonumber(b[1]) or 1, tonumber(b[2]) or 60
end

-- A stay's key: its map and the lowest quest ID of its hand-ins and quests -> "map:q" or nil.
function Plan.StayKey(s)
  if type(s) ~= "table" or s.map == nil then return nil end
  local lo
  for _, list in ipairs({ s.handins, s.quests }) do
    for _, q in ipairs(type(list) == "table" and list or EMPTY) do
      q = tonumber(q)
      if q and (not lo or q < lo) then lo = q end
    end
  end
  return lo and (tostring(s.map) .. ":" .. lo) or nil
end

-- A plan the swap can price: an Atlas plan with its numbers -> true, or false, why.
function Plan.SwapAble(p)
  if not (type(p) == "table" and type(p.stays) == "table") then return false, "no plan yet" end
  if not arith(p) then return false, "a route's plan has no numbers to price a swap with (an Atlas plan has)" end
  if not (DR.PlanSearch and DR.PlanSearch.Reflow) then return false, "no re-flow in this build" end
  return true
end

-- The stays a swap is offered for: the next K.swapStays not done, with a key, no dungeon stay -> {i...}
function Plan.SwapStays(p)
  local out = {}
  if not Plan.SwapAble(p) then return out end
  for i = tonumber(p.cur) or (#p.stays + 1), #p.stays do
    if #out >= K.swapStays then break end
    local s = p.stays[i]
    if type(s) == "table" and not s.done and not s.dungeon and Plan.StayKey(s) then out[#out + 1] = i end
  end
  return out
end

-- The results' start key (new #121): the plan's order (its seq table, new on every adoption), its stamp, the current
-- stay, the whole level, SwapGen and the party's size (a group prices kills apart). The learned kill factor is left
-- out: it moves after every few kills, and the like-for-like figure barely with it.
local function partySize() -- (as retimeCtx counts it, without its kill factors)
  if not GetNumGroupMembers then return 1 end
  local ok, v = pcall(GetNumGroupMembers)
  v = ok and tonumber(v) or 0
  return v > 1 and math.min(5, v) or 1
end
-- new #183: the never pins' maps as one number, so a ban or an unban prices again (no table made)
local function neverSum(p)
  local PP = DR.PlanPage
  local pins = type(p) == "table" and PP and PP.Pins and PP.Pins(p) or EMPTY
  local h = 0
  for _, w in ipairs(type(pins) == "table" and pins or EMPTY) do
    if type(w) == "table" and w.kind == "never" then h = (h + (tonumber(w.map) or 0) * 7919 + 1) % 2147483647 end
  end
  return h
end
function Plan.SwapKey(p, level)
  local A = type(p) == "table" and p.atlas or nil
  return format("%s|%s|%s|%d|%d|%d|%d", tostring(A and A.seq), tostring(p and p.made), tostring(p and p.cur),
    floor(tonumber(level) or 0), Plan.SwapGen or 0, partySize(), neverSum(p))
    .. (DR.Race and DR.Race() and "|race" or "") -- (#481)
end

---------------------------------------------------------------------------------------------------- the options
local function partsKey(zone, ps)
  local t = {}
  for k, v in ipairs(ps) do t[k] = tostring(v) end
  sort(t)
  return tostring(zone) .. ":" .. table.concat(t, ",")
end
-- The loaded options of a faction, indexed (rebuilt when a bracket loads): opt = {[id] = o}, ids (sorted), zones
-- (sorted), byZone = {[zone] = {id...}}, single = {[part] = id}, exact = {["zone:parts"] = id}. Dungeon options are
-- left out (new #121: they are priced as a party of 5; the brackets ship none). pause: a job's.
function Plan.SwapIndex(faction, pause)
  local bk = Plan.atlasOpts[faction]
  if not bk then return nil end
  local nb = 0
  for _ in pairs(bk) do nb = nb + 1 end
  local I = rt.swapIdx
  if I and I.faction == faction and I.nb == nb and I.src == bk then return I end
  pause = pause or function() end
  I = { faction = faction, nb = nb, src = bk, opt = {}, ids = {}, zones = {}, byZone = {}, single = {}, exact = {} }
  for _, b in pairs(bk) do
    for id, o in pairs(b.opts) do
      if type(o) == "table" and not o.dungeon and o.zone ~= nil then
        local k = tostring(id)
        I.opt[k] = o
        I.ids[#I.ids + 1] = k
      end
    end
    pause()
  end
  sort(I.ids)
  pause()
  for n, k in ipairs(I.ids) do
    if n % 256 == 0 then pause() end
    local o = I.opt[k]
    local t = I.byZone[o.zone]
    if not t then t = {}; I.byZone[o.zone] = t; I.zones[#I.zones + 1] = o.zone end
    t[#t + 1] = k
    local ps = o.parts or EMPTY
    if #ps == 1 then I.single[ps[1]] = I.single[ps[1]] or k end
    if #ps > 0 then
      local pk = partsKey(o.zone, ps)
      I.exact[pk] = I.exact[pk] or k
    end
  end
  sort(I.zones, function(a, b) return (tonumber(a) or 0) < (tonumber(b) or 0) end)
  rt.swapIdx = I
  return I
end

-- An option's stage action, built once a plan (new #121: the re-time's price memos key on the action table), in the
-- plan's own action fields (kb as PlanSearch.SeqOf converts it) -> the action or nil.
local acts = setmetatable({}, { __mode = "k" })
function Plan.SwapAction(p, id)
  local A = p.atlas
  local box = acts[A.seq]
  if not box then box = {}; acts[A.seq] = box end
  local k = tostring(id)
  local a = box[k]
  if a then return a end
  local I = Plan.SwapIndex(p.faction)
  local o = I and I.opt[k] or Plan.AtlasOption(k, p.faction)
  if not o then return nil end
  local kb = {}
  for _, x in ipairs(o.kills or EMPTY) do kb[#kb + 1] = { x[1], (x[2] == 1 or x[2] == true) and 1 or 0, x[3] or 0 } end
  local lo, hi = band(o)
  a = { k = "stage", zone = o.zone, lo = lo, hi = hi, yd = o.yd or 0, fix = o.fix or 0, xq = o.xq or 0, kb = kb,
    q = o.q, opt = k, n = o.n }
  box[k] = a
  return a
end

-- The legs. A zone's point (the options index I; z ~= "you"): its first option's (lowest band, then lowest id) first quest
-- starter with a spawn, on the zone's own map when it has one, else the lowest area's -> {map, x, y} or nil.
-- Plan.SwapZonePoint: the tests put fixture points in.
function Plan.SwapZonePoint(I, z)
  local h = DR.Replan and DR.Replan.LiveHelp
  if not (I and h and h.qget and h.areaUi) then return nil end
  local first, firstLo
  for _, id in ipairs(I.byZone[z] or EMPTY) do
    local lo = band(I.opt[id])
    if not first or lo < firstLo then first, firstLo = id, lo end
  end
  local o = first and I.opt[first]
  for n, q in ipairs(o and o.q or EMPTY) do
    if n > 3 then break end
    local sb = h.qget("QuestDB", q, "startedBy")
    local id, db = type(sb) == "table" and type(sb[1]) == "table" and sb[1][1], "NpcDB"
    if not id then id, db = type(sb) == "table" and type(sb[2]) == "table" and sb[2][1], "ObjectDB" end
    local spawns = id and h.qget(db, id, "spawns")
    local pt, ptArea
    for area, pts in pairs(type(spawns) == "table" and spawns or EMPTY) do
      local ui = h.areaUi(area)
      local p1 = ui and type(pts) == "table" and pts[1]
      if type(p1) == "table" and tonumber(p1[1]) and tonumber(p1[2]) then
        -- (deterministic: the zone's own map first, then the lowest area id)
        local better = not pt or (ui == z and pt.map ~= z)
          or ((ui == z) == (pt.map == z) and (tonumber(area) or 0) < (tonumber(ptArea) or 0))
        if better then pt, ptArea = { map = ui, x = tonumber(p1[1]), y = tonumber(p1[2]) }, area end
      end
    end
    if pt then return pt end
  end
  return nil
end
-- A zone's point memoised in the job (false: none); "you": your position.
local function zonePoint(job, z)
  local pt = job.pts[z]
  if pt ~= nil then return pt or nil end
  pt = false
  if z == "you" then
    local m, x, y = DR.Pos and (DR.PlanPos or DR.Pos)()
    if m and x and y then pt = { map = m, x = x, y = y } end
  else
    pt = Plan.SwapZonePoint(job.idx, z) or false
  end
  job.pts[z] = pt
  return pt or nil
end

-- At most one TravelNet query a slice of the swap's job: a query (a solve and up to two Roads.Walk A* runs, in a
-- pcall) cannot yield, so a second one in the same slice waits for the next frame.
local function oneQuery(job)
  local J = DR.Craft and DR.Craft.JOBS
  local j = J and J.cur
  if not (j and J.Inside and J.Inside() and (j.cdepth or 0) == 0) then return end
  if job.qAt == j.t0 then co_yield() end
  job.qAt = j.t0
end

-- The session's zone-pair seconds: for one options index and one TravelNet signature (your mount, speed and flight
-- points: an answer before a mount or a new flight point is stale)
local function legMemo(idx)
  local TN = DR.TravelNet
  local sig = TN and TN.Signature and TN.Signature() or ""
  local M = rt.swapLegs
  if not (M and M.idx == idx and M.sig == sig) then M = { idx = idx, sig = sig, sec = {} }; rt.swapLegs = M end
  return M
end

-- Plan.ZoneLegs(job) -> leg(fromZone | "you", toZone, L) -> the leg's record: TravelNet.Seconds between the two zones'
-- points (walked at your speed now), else the plan's cheapest walked leg between them, else the median change of zone.
-- Memoised in job.legs and rt.swapLegs; job.nq, job.qMs, job.qMax: the queries and their ms (TravelNet's cache keeps the first answer per cell pair).
function Plan.ZoneLegs(job)
  job.legs, job.pts = job.legs or {}, job.pts or {}
  job.nq, job.qMs, job.qMax = job.nq or 0, job.qMs or 0, job.qMax or 0
  local T = job.T or EMPTY
  local mt = (tonumber(job.level) or levelNow()) >= DR.PlanSearch.K.mountLevel
  return function(z1, z2)
    if z1 == z2 then return T.inner end
    local row = job.legs[z1]
    if not row then row = {}; job.legs[z1] = row end
    local e = row[z2]
    if e ~= nil then return e or nil end
    local M = legMemo(job.idx)
    local mrow = z1 ~= "you" and M.sec[z1] or nil
    local got = mrow and mrow[z2]
    local sec, emt = got and got[1], got and got[2]
    if got == nil then
      local a, b = zonePoint(job, z1), zonePoint(job, z2)
      local TN = DR.TravelNet
      sec = false
      if a and b and TN and TN.Seconds then
        oneQuery(job)
        local t0 = debugprofilestop and debugprofilestop()
        sec = TN.Seconds(a, b) or false
        local ms = t0 and debugprofilestop() - t0 or 0
        job.nq, job.qMs, job.qMax = job.nq + 1, job.qMs + ms, max(job.qMax, ms)
      end
      emt = mt
      if z1 ~= "you" then
        if not mrow then mrow = {}; M.sec[z1] = mrow end
        mrow[z2] = { sec, mt }
      end
    end
    if sec then
      e = { walk = sec, mt = emt } -- (the mount state it was walked at: PS.LegSec rescales it)
    else
      e = (T.zz and T.zz[z1] and T.zz[z1][z2]) or T.cross or false
    end
    row[z2] = e
    return e or nil
  end
end

---------------------------------------------------------------------------------------------------- the state
local function partsFree(o, up)
  for _, x in ipairs(o.parts or EMPTY) do if up[x] then return false end end
  return true
end
local function preDone(o, up)
  for _, x in ipairs(o.need and o.need.pre or EMPTY) do if not up[x] then return false end end
  return true
end
local function addParts(I, up, a)
  local o = a.opt and I.opt[tostring(a.opt)]
  for _, x in ipairs(o and o.parts or EMPTY) do up[x] = true end
end
local function copySet(t)
  local o = {}
  for k, v in pairs(t) do o[k] = v end
  return o
end

-- The swap's state for the plan now (the job's first run after the brackets): the option brackets from the one below your
-- level up to 50_60 loaded (W.kb), the index, the plan's re-time, the parts done, the current stay's quests turned in
-- (W.qdone), and per stay offered S = {i, key, map, j0, j1, L, Lend, zone0, here, share, up, pool, zones, withheld, alts, todo, reps, runs, done; why}. -> W
function Plan.SwapState(p, level, pause, isDone)
  pause = pause or function() end
  isDone = isDone or Plan._.turnedIn
  local PS = DR.PlanSearch
  local A = p.atlas
  local m = PS.RetimeMeta(A)
  local list = m.list
  local W = { key = Plan.SwapKey(p, level), level = level, n = 0, order = {}, byI = {}, legs = {}, pts = {} }
  local k0 = collectgarbage and collectgarbage("count")
  Plan.LoadAtlasOptions(p.faction, max(1, floor(level) - SK.OPT_BACK), 60)
  W.kb = (k0 and collectgarbage("count") - k0 or 0) + (rt.swapKb or 0)
  rt.swapKb = nil
  local I = Plan.SwapIndex(p.faction, pause) or { opt = {}, ids = {}, zones = {}, byZone = {}, single = {}, exact = {} }
  W.idx, W.T = I, PS._.legTables(m, A)
  pause()
  local from = Plan.AtlasFrom(p, level, isDone)
  -- #406: learned kind factors, the same context the schedule's re-time prices in (nil while K.learnKinds is off)
  from.f, from.spec, from.pf, from.party, from.mate, from.kf = retimeCtx(level)
  from.dg = Plan.DungeonCtx and Plan.DungeonCtx() -- (#214)
  W.from = from
  local r = PS.Retime(A, { i = from.i, L = level, here = from.here, share = from.share, skip = from.skip, f = from.f,
    spec = from.spec, pf = from.pf, party = from.party, mate = from.mate, dg = from.dg, kf = from.kf,
    race = from.race, per = true, pause = pause }) -- (#481)
  pause()
  W.partsOf = function(a) local o = a.opt and I.opt[tostring(a.opt)]; return o and o.parts end
  W.preOf = function(a) local o = a.opt and I.opt[tostring(a.opt)]; return o and o.need and o.need.pre end
  W.qOf = function(a) return a.q end
  W.subst = function(a, rem)
    local k = I.exact[partsKey(a.zone, rem)]
    if k then return { Plan.SwapAction(p, k) } end
    local out = {}
    for _, x in ipairs(rem) do
      local s = I.single[x]
      if not s then return nil end
      out[#out + 1] = Plan.SwapAction(p, s)
    end
    return out
  end
  -- the parts done before the plan's next action: the actions behind it, the stays done, and every part whose quests
  -- are all turned in (not the current stay's: its share prices them); the current stay's quests turned in
  local up, curParts, qdone = {}, {}, {}
  for j, a in ipairs(list) do
    if j < from.i or from.skip[j] then addParts(I, up, a)
    elseif tonumber(a.st) == p.cur or a.cs then -- (a.cs: new #182, a part-done action a swap moved on)
      addParts(I, curParts, a)
      if a.k == "stage" then for _, q in ipairs(a.q or EMPTY) do if isDone(q) then qdone[q] = true end end end
    end
  end
  W.qdone = qdone
  local n = 0
  for part in pairs(Plan.PartQuests(p.faction, pause)) do
    if not up[part] and not curParts[part] and Plan.PartDone(part, isDone, p.faction) then up[part] = true end
    n = n + 1
    if n % 128 == 0 then pause() end
  end
  pause()
  local own = {} -- (the plan's own options ahead are offered as its stages, not from the pool)
  for j = from.i, #list do if list[j].opt then own[tostring(list[j].opt)] = true end end
  W.never = Plan.PinSet(p).never
  local nextJ = from.i
  for _, i in ipairs(Plan.SwapStays(p)) do
    local j0, j1
    for j = from.i, #list do
      local a = list[j]
      if tonumber(a.st) == i and not from.skip[j] and not a.tail then j0 = j0 or j; j1 = j end
    end
    if i == p.cur and j0 then j0 = from.i end
    local s = p.stays[i]
    if j0 and j0 >= nextJ and j0 <= j1 and W.never[s.map] then
      -- new #183: a stay in a banned zone has no figures (the plan drops it at its next build); its parts stay open
      for j = nextJ, j0 - 1 do if not from.skip[j] then addParts(I, up, list[j]) end end
      nextJ = j1 + 1
      local S = { i = i, key = Plan.StayKey(s), map = s.map, done = true, zones = {}, withheld = {}, alts = {},
        reps = {}, todo = {}, runs = 0, why = "your never pin on " .. Plan.ZoneName(s.map) .. ": the plan drops it" }
      W.order[#W.order + 1], W.byI[i] = S, S
    elseif not (j0 and j0 >= nextJ and j0 <= j1) then
      -- (nothing of it left to play, or its actions behind the plan's next one: no figure will come)
      local S = { i = i, key = Plan.StayKey(s), map = s.map, why = "nothing of it left to play", done = true, zones = {},
        withheld = {}, alts = {}, reps = {}, todo = {}, runs = 0 }
      W.order[#W.order + 1], W.byI[i] = S, S
    else
      -- (the grinds just before a stay's first stage go with it)
      while j0 > nextJ and list[j0 - 1].st == nil and not list[j0 - 1].tail do j0 = j0 - 1 end
      for j = nextJ, j0 - 1 do if not from.skip[j] then addParts(I, up, list[j]) end end
      nextJ = j1 + 1
      local here = i == p.cur and from.here or false
      local Lend = r.L
      for j = j1 + 1, #list do if r.at and r.at[j] then Lend = r.at[j] break end end
      -- (standing in the stay you start in its map; else in the zone before it)
      local zone0 = here and s.map or (list[j0 - 1] and list[j0 - 1].zone or A.z0)
      local S = { i = i, key = Plan.StayKey(s), map = s.map, j0 = j0, j1 = j1, zone0 = zone0,
        L = i == p.cur and level or (r.at and r.at[j0]) or level, Lend = Lend, here = here,
        share = i == p.cur and from.share or nil, up = copySet(up), alts = {}, reps = {}, runs = 0, withheld = {},
        pool = {} }
      for k, id in ipairs(I.ids) do
        local o = I.opt[id]
        local lo, hi = band(o)
        if not own[id] and not W.never[o.zone] and hi + PS.K.late >= S.L and lo <= S.L + SK.POOL_UP and partsFree(o, S.up) then
          S.pool[#S.pool + 1] = Plan.SwapAction(p, id)
        end
        if k % 256 == 0 then pause() end
      end
      W.order[#W.order + 1], W.byI[i] = S, S
      Plan.SwapZones(p, i, W)
      S.todo = {}
      for k, z in ipairs(S.zones) do S.todo[k] = z.zone end
      for j = j0, j1 do if not from.skip[j] then addParts(I, up, list[j]) end end
      pause()
    end
  end
  return W
end

-- The zones offered for stay i: Z is not the stay's map, no never pin names it, and its options open at the stay's level
-- by the strict rule (at most a top-up below their first level, K.late past their last), their parts not done, their
-- need.pre done, together PlanSearch.K.minNew hand-ins or more. -> {{zone, opts, n}}, the withheld zones {[zone] = why}, {L, done}
function Plan.SwapZones(p, i, W)
  W = W or Plan.SwapState(p, levelNow())
  local S = W and W.byI[i]
  if not S then return nil end
  if S.zones then return S.zones, S.withheld, { L = S.L, done = S.up } end
  local I, L, PK = W.idx, S.L, DR.PlanSearch.K
  local top = PK.topUp
  local zones = {}
  for _, z in ipairs(I.zones) do
    if z ~= S.map and not W.never[z] then
      local ids, qs, n = {}, {}, 0
      for _, id in ipairs(I.byZone[z]) do
        local o = I.opt[id]
        local lo, hi = band(o)
        if lo - top <= L + 1e-9 and L <= hi + PK.late and partsFree(o, S.up) and preDone(o, S.up) then
          ids[#ids + 1] = id
          for _, q in ipairs(o.q or EMPTY) do if not qs[q] then qs[q] = true; n = n + 1 end end
        end
      end
      if n >= PK.minNew then zones[#zones + 1] = { zone = z, opts = ids, n = n } end
    end
  end
  S.zones = zones
  return zones, S.withheld, { L = S.L, done = S.up }
end

-- One re-flow of stay S: Z's options as the head (insert or replace), or the stay's own actions (Z nil: the base). The leg
-- in: your position for the current stay, else the zone before it. Both modes: Z plays the stay's own XP (to S.Lend), the
-- rest of Z only as the window's picks. Insert keeps the old stay's actions as picks; replace leaves the old map out. -> res
function Plan.SwapReflow(p, W, S, Z, mode, pause)
  W.legFn = W.legFn or Plan.ZoneLegs(W)
  local leg = W.legFn
  local start = S.i == p.cur and "you" or S.zone0
  local head = {}
  if Z then
    for _, z in ipairs(S.zones or EMPTY) do
      if z.zone == Z then for _, id in ipairs(z.opts) do head[#head + 1] = Plan.SwapAction(p, id) end end
    end
  else
    for j = S.j0, S.j1 do head[#head + 1] = j end
  end
  local chosen = {}
  for k = S.i + 1, #p.stays do
    local s = p.stays[k]
    if type(s) == "table" and type(s.chosen) == "table" and not s.done then chosen[k] = true end
  end
  local f = W.from
  local ins = mode == "insert"
  -- new #182: the maps your replaces left out stay out (the one you pick now excepted); replace adds the stay's
  local ex = Plan.SwapExcl and Plan.SwapExcl(p, Z) or nil
  if mode == "replace" then ex = ex or {}; ex[S.map] = true end
  -- a stay ahead's base keeps the plan's order from the action before it: the plan's own leg in (a Hearthstone too), so
  -- it prices as the plan's re-time from the stay; the alternatives and the current stay take the job's leg in
  local own = not Z and S.i ~= p.cur
  return DR.PlanSearch.Reflow(p.atlas, {
    from = { L = S.L, zone = S.zone0, here = not Z and S.here or false, share = S.share, party = f.party, f = f.f,
      spec = f.spec, pf = f.pf, dg = f.dg },
    j0 = S.j0, head = head, headOrder = Z and "rate" or "plan", pool = S.pool, done = S.up, partsOf = W.partsOf,
    preOf = W.preOf, qOf = W.qOf, subst = W.subst, leg = leg, legIn = (not own) and leg(start, Z or S.map) or nil,
    prevJ = own and S.j0 - 1 or nil, never = W.never,
    exclFrom = ex, chosen = chosen, skip = f.skip, oldMap = S.map,
    qdone = W.qdone, headTo = Z and S.Lend or nil, drop = ins and { S.j0, S.j1 } or nil,
    window = K.swapWindow, width = K.swapWidth, evals = K.swapEvals, pause = pause })
end

-- Like for like (#121): the alternative's mean less the base's, in plan seconds; minutes at your pace. About the same only
-- when neither side is quicker in K.wins of the 16 paired draws (Plan.Switch's rule, scaled to the draws there are); the
-- margin goes to the hover only. -> {delta, margin, about, min, better, worse, of}
function Plan.SwapCost(p, base, alt)
  local d = alt.mean - base.mean
  local margin = Plan.Margin(p, base, alt)
  local better, worse, of = 0, 0, 0
  for k, t in ipairs(base.T or EMPTY) do
    local u = alt.T and alt.T[k]
    if u then
      of = of + 1
      if u < t then better = better + 1 elseif u > t then worse = worse + 1 end
    end
  end
  local about
  if of > 0 then
    local need = math.ceil(K.wins * of / 16 - 1e-9)
    about = better < need and worse < need
  else
    about = abs(d) <= margin
  end
  return { delta = d, margin = margin, about = about, min = floor(d * Plan.Pace(p) / 60 + 0.5), better = better,
    worse = worse, of = of }
end

---------------------------------------------------------------------------------------------------- the job
local function take(t, z)
  for k, v in ipairs(t) do if v == z then table.remove(t, k) return z end end
  return nil
end
-- The next re-flow: a wish's first (new #182: its stay's base, its zone's insert, then its replace), then the nearest
-- stay first; its base, then insert for every zone, then replace where it differs.
local function nextStep(W, wish)
  for _, S in ipairs(wish and W.order or EMPTY) do
    local w = not S.done and not S.why and S.key and wish[S.key]
    if w then
      if not S.base then return S, nil, "base" end
      local a = S.alts[w.zone]
      if not a and take(S.todo, w.zone) then return S, w.zone, "insert" end
      if a and w.mode == "replace" and a.ins and not a.ins.why and not a.repOwn and take(S.reps, w.zone) then
        return S, w.zone, "replace"
      end
    end
  end
  for _, S in ipairs(W.order) do
    if not S.done then
      if not S.base then return S, nil, "base" end
      local z = table.remove(S.todo, 1)
      if z then return S, z, "insert" end
      z = table.remove(S.reps, 1)
      if z then return S, z, "replace" end
      S.done = true
    end
  end
  return nil
end

local function store(p, W, S, Z, mode, res)
  S.runs = S.runs + 1
  if mode == "base" then
    S.base = res
    if res.why then S.why, S.todo = res.why, {} end
  elseif mode == "insert" then
    local a = { zone = Z, ins = res }
    S.alts[Z] = a
    if res.why then
      S.withheld[Z] = res.why
    else
      a.cost = Plan.SwapCost(p, S.base, res)
      S.reps[#S.reps + 1] = Z
    end
  else
    -- replace: its own re-flow; an insert plan with no stage of the old map is a replace plan too, so the quicker of
    -- the two stands (a.repOwn: the re-flow's own; a.repIns: insert's plan won)
    local a = S.alts[Z]
    local ok = a.ins and not a.ins.why and not a.ins.oldAfter
    a.repOwn = res
    if res.why and not ok then
      a.repWhy = res.why
    elseif ok and (res.why or a.ins.mean < res.mean) then
      a.rep, a.repCost, a.repIns = a.ins, a.cost, true
    else
      a.rep, a.repCost = res, Plan.SwapCost(p, S.base, res)
    end
  end
  W.n = W.n + 1
  Plan.SwapVer = Plan.SwapVer + 1
  -- new #182: a wish's result is in: the live router plans again, so the Ladder applies it
  local sw = type(p.swaps) == "table" and type(p.swaps.wish) == "table" and p.swaps.wish
  local w = sw and S.key and sw[S.key]
  local RP = DR.Replan
  if w and w.zone == Z and (mode == w.mode or mode == "replace" or res.why) and RP and RP.LiveWant then
    RP:LiveWant("your zone swap")
  end
end

-- One run of the job: one option bracket loaded (a load is one piece no job can slice), the state, or one re-flow, stored
-- only when its start key still holds (#121). A moved key (new plan, stay or level, SwapGen) ends the job: the next
-- SwapWant starts again, so nothing is priced with the page closed. Nothing in a fight. -> true when there is more to do.
function Plan.SwapRun(pause)
  if not K.swap then return false end
  local p = Plan.Get()
  if not Plan.SwapAble(p) then rt.swap = nil return false end
  if inFight() then return false end
  local level = levelNow()
  local W = rt.swap
  if W and W.key ~= Plan.SwapKey(p, level) then return false end
  if not W then
    local k0 = collectgarbage and collectgarbage("count")
    if Plan.LoadAtlasOptions(p.faction, max(1, floor(level) - SK.OPT_BACK), 60, true) > 0 then
      rt.swapKb = (rt.swapKb or 0) + (k0 and collectgarbage("count") - k0 or 0)
      return true
    end
    rt.swap = Plan.SwapState(p, level, pause)
    Plan.SwapVer = Plan.SwapVer + 1
    return true
  end
  local S, Z, mode = nextStep(W, type(p.swaps) == "table" and type(p.swaps.wish) == "table" and p.swaps.wish or nil)
  if not S then W.complete = true return false end
  local res = Plan.SwapReflow(p, W, S, Z, mode, pause)
  if rt.swap ~= W then return true end
  if Plan.Get() ~= p or Plan.SwapKey(p, levelNow()) ~= W.key then return false end
  store(p, W, S, Z, mode, res)
  return true
end

local function job()
  local C = DR.Craft
  if Plan.SwapRun(C and C.Pause) and C and C.JOBS then C.JOBS.Add(JOB, job, NOARGS) end
end
-- The Plan page (its OnShow and 2 s tick) and /dr swap ask for prices (new #121: nothing else does): the job queued
-- unless the results hold for the plan as it is (results on an old key are dropped). O(1) apart from the key.
-- -> true when queued
function Plan.SwapWant()
  if not K.swap then return false end
  local J = DR.Craft and DR.Craft.JOBS
  if not J or J.byKey[JOB] then return false end
  local W = rt.swap
  if W then
    local p = Plan.Get()
    if p and W.key ~= Plan.SwapKey(p, levelNow()) then rt.swap, W = nil, nil end
  end
  if W and W.complete then return false end
  J.Add(JOB, job, NOARGS)
  return true
end

-- The results for the plan as it is now (the job's state), or nil while none hold.
function Plan.SwapCosts(p)
  local W = rt.swap
  if not (W and Plan.SwapAble(p) and W.key == Plan.SwapKey(p, levelNow())) then return nil end
  return W
end

---------------------------------------------------------------------------------------------------- the words
local function costText(c)
  if not c then return "pricing" .. ELL end
  if c.about then return "about the same" end
  return format("%+d min", c.min)
end
local function drawsText(c)
  return format("quicker in %d of the %d draws, slower in %d (about the same unless one side wins %d; the errors' "
    .. "margin %.0f s)", c.better or 0, c.of or 0, c.worse or 0, K.wins, c.margin or 0)
end
local function tipOf(p, S, a)
  local zn = Plan.ZoneName
  local c, res = a.cost, a.ins
  local t = { format("Like for like: the plan to 60 with %s for this stay's XP, the plan re-flowed after it (%s may "
    .. "come back), against the plan as it is re-flowed the same way: %s (%+.0f s).", zn(a.zone), zn(S.map),
    costText(c), c.delta), "Insert: " .. drawsText(c) .. "." }
  if a.repWhy then
    t[#t + 1] = format("Replace (%s left out from here on): not offered: %s.", zn(S.map), a.repWhy)
  elseif a.repCost then
    t[#t + 1] = format("Replace (%s left out from here on): %s; %s.%s", zn(S.map), costText(a.repCost),
      drawsText(a.repCost), a.repIns and " (Insert's plan, with no stage of it, is the quicker replace.)" or "")
  end
  t[#t + 1] = "After a swap the arrival can move more or less than this, by the re-flow's own bias."
  t[#t + 1] = format("Priced on %d plans%s.", res.evals or 0, res.capped and " (capped)" or "")
  return table.concat(t, "\n")
end

-- The lines of stay i's alternatives -> {head, rows = {{text, tip, zone, withheld}}}: each zone with its cost or "about
-- the same", the next zones after it, the replace figure where it differs; then the zones not offered, the reason in the
-- hover; "none (why)" when nothing will be priced. The priced result of a zone for a mode: a.rep or a.ins; none yet: nil
function Plan.SwapResult(a, mode)
  if not a then return nil end
  if mode == "replace" then return a.rep end
  if mode == "insert" then return a.ins end
  return nil
end
local linesOf, wishRow
function Plan.SwapLines(p, i)
  local L = linesOf(p, i)
  local s = p.stays[i]
  L.chosen = type(s) == "table" and type(s.chosen) == "table" and s.chosen.line or nil -- (new #182: the swap made)
  -- (new #182: a wish with no figures in hand still has its line, "pricing...", and its [Cancel])
  local key = Plan.StayKey(s)
  local w = key and type(p.swaps) == "table" and type(p.swaps.wish) == "table" and p.swaps.wish[key]
  if w then
    for _, r in ipairs(L.rows) do if r.wish then return L end end
    table.insert(L.rows, 1, wishRow({ zone = w.zone }, { key = key }, nil, w))
  end
  return L
end
-- new #182: an offered zone's row carries the stay's key, whether replace is offered and your wish for it (a pending
-- wish reads "at the plan's next build")
function wishRow(row, S, a, w)
  row.key, row.rep = S.key, not (a and a.repWhy)
  if not (w and w.zone == row.zone) then return row end
  row.wish = w.mode
  local res = Plan.SwapResult(a, w.mode)
  row.text = Plan.ZoneName(row.zone) .. DOT .. format("your choice (%s): %s", w.mode, res and "at the plan's next build"
    or ("pricing" .. ELL .. " then at the plan's next build"))
  return row
end
-- new #183: your lists. A favourite (the Settings' preferred zone) is listed first, starred when its cost is within
-- K.swapFavSec of the quickest zone here; an avoided zone last. The costs are never changed. rank: 0 starred, 1
-- favourite, 2 the rest, 3 avoided -> {[zone] = rank}, the quickest delta (nil before any is priced)
Plan.SWAP_STAR = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:0|t"
local MARK = { [1] = " (favourite)", [3] = " (avoided)" }
local function rankOf(S, zs)
  local pref = DR.ZonePref
  local best
  for _, z in ipairs(zs) do
    local a = S.alts[z.zone]
    local d = a and a.cost and a.cost.delta
    if d and (not best or d < best) then best = d end
  end
  local rank = {}
  for _, z in ipairs(zs) do
    local v = pref and pref(z.zone) or 0
    local a = S.alts[z.zone]
    local d = a and a.cost and a.cost.delta
    rank[z.zone] = v > 0 and ((d and d <= best + K.swapFavSec) and 0 or 1) or (v < 0 and 3 or 2)
  end
  return rank, best
end
local function markTip(rk, a, best)
  local d = a and a.cost and a.cost.delta
  if rk == 0 then
    return format("Your favourite zone (the Settings' preferred zones): within %.0f s of the quickest zone here, so it "
      .. "comes first. Its cost is its own.", K.swapFavSec)
  elseif rk == 1 then
    return "Your favourite zone (the Settings' preferred zones): listed first" .. (d and best and
      format("; the quickest zone here is %.0f s quicker, past the %.0f s a favourite wins by.", d - best, K.swapFavSec)
      or ".")
  elseif rk == 3 then
    return "A zone you avoid (the Settings): listed last."
  end
  return nil
end
function linesOf(p, i)
  local W = Plan.SwapCosts(p)
  local S = W and W.byI[i]
  if S and S.why then return { head = "Other zones for this stay: none (" .. S.why .. ")", rows = {} } end
  if not S and W and W.complete then return { head = "Other zones for this stay: none", rows = {} } end
  if not (S and S.base and S.zones) then return { head = "Other zones for this stay: pricing" .. ELL, rows = {} } end
  local zn = Plan.ZoneName
  local zs, out = {}, {}
  for _, z in ipairs(S.zones) do if S.withheld[z.zone] then out[#out + 1] = z else zs[#zs + 1] = z end end
  local function byName(x, y) return zn(x.zone) < zn(y.zone) end
  local rank, best = rankOf(S, zs)
  sort(zs, function(x, y)
    local rx, ry = rank[x.zone], rank[y.zone]
    if rx ~= ry then return rx < ry end
    if rx == 0 then
      local dx, dy = S.alts[x.zone].cost.delta, S.alts[y.zone].cost.delta
      if dx ~= dy then return dx < dy end
    end
    return byName(x, y)
  end)
  sort(out, byName)
  local rows = {}
  local wish = type(p.swaps) == "table" and type(p.swaps.wish) == "table" and S.key and p.swaps.wish[S.key] or nil
  for _, z in ipairs(zs) do
    local a = S.alts[z.zone]
    local rk = rank[z.zone]
    local text = (rk == 0 and (Plan.SWAP_STAR .. " ") or "") .. zn(z.zone) .. (MARK[rk] or "") .. DOT
    local row
    if not (a and a.ins) then
      row = { text = text .. "pricing" .. ELL, zone = z.zone }
    else
      local th = {}
      for _, t in ipairs(a.ins.thenZones or EMPTY) do th[#th + 1] = zn(t) end
      text = text .. costText(a.cost) .. (#th > 0 and (DOT .. "then " .. table.concat(th, ", ")) or "")
      if a.repWhy then text = text .. DOT .. "replace not offered"
      else text = text .. DOT .. "replace " .. costText(a.repCost) end
      row = { text = text, tip = tipOf(p, S, a), zone = z.zone }
    end
    -- new #183: the marks and why the line sits where it does
    row.star, row.fav, row.avoid = rk == 0 or nil, rk <= 1 or nil, rk == 3 or nil
    local why = markTip(rk, a, best)
    if why then row.tip = row.tip and (why .. "\n" .. row.tip) or why end
    rows[#rows + 1] = wishRow(row, S, a, wish)
  end
  for _, z in ipairs(out) do
    rows[#rows + 1] = { text = zn(z.zone) .. DOT .. "not offered", zone = z.zone, withheld = true,
      tip = format("%s is not offered for this stay: %s.", zn(z.zone), S.withheld[z.zone]) }
  end
  return { head = format("Other zones for this stay (%d, %d offered):", #rows, #zs), rows = rows }
end

return Plan
