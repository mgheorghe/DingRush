-- DingRush: the waits a quest's price leaves out (new #130): an escort's NPC, named targets' respawns, the party.
-- Every function takes what only the game knows as arguments (the readers), so the tools share the formulas.
-- GROUP_SETTLE and CONTEST_* are the router's (Replan:SituationCheck, route/router/Camps.lua's Router:VisitTick), kept here.
local _, DR = ...
DR = DR or {}

local Waits = {}
DR.Waits = Waits

local floor, max, min = math.floor, math.max, math.min
local format = string.format
local pairs, ipairs, tonumber, type = pairs, ipairs, tonumber, type

Waits.K = {
  ESCORT_WAIT = 240,   -- s an escort's first accept waits for its NPC. ESTIMATE (29 Nov: ~11 min on a crowded new
                       -- server, 39 s at a quiet one)
  ESCORT_K = 2,        -- pseudo-measurements behind the prior
  NAMED = true,        -- the named-target wait in the live price (route/router/ReplanSpot.lua's detail()). #149: on #179 2's Duskwood plan
                       -- it costs 7 NamedPrior calls, ~15 KB and ~20 API calls, no Nav.PointDistance (Lua 5.1)
  P_DOWN = 0.5,        -- the chance a named target is down when you get there. ESTIMATE
  RARE_RESPAWN = 1800, -- s a rare (rank 2 or 4) takes to respawn without a measured or cMaNGOS value. ESTIMATE
  FEW_SPAWNS = 10, -- Live's Radar K.FEW_SPAWNS
  NEAR_YD = 300,       -- named targets this close respawn in parallel while you go round them
  NAMED_CAP = 3600,
  NAMED_K = 2,         -- pseudo-measurements behind Waits.Named's prior when the run logs measured the quest (#138)
  GROUP_SETTLE = 60,   -- s a join or a leave holds before the plan looks at it (Replan:SituationCheck)
  CONTEST_BACK = 300,  -- s a contested camp waits on a route planned in the game (Router:VisitTick)
  CONTEST_MIN = 5,     -- ... and the planned minutes it is put back (Nav:DeferQuests)
  GROUP_ABOVE = 5,     -- #1429: levels over a group quest's targets that make it solo work. ESTIMATE
  LEARN_DEATHS = 2,    -- deaths on a quest that make it group content for you. ESTIMATE (tools/waits.py mines the same)
  LEARN_SLOW = 1200,   -- ... or one death and this many active seconds on it (the clock leaves out waiting). ESTIMATE
}

local function world(kind)
  local D = DR.Data
  return D and type(D.World) == "function" and D.World(kind) or nil
end

local function bit(v, b) v = tonumber(v) or 0 return floor(v / b) % 2 == 1 end

-- The cMaNGOS quest flags of q (QuestFlags.lua: 1 escort, 2 timed, 4 group, ...), 0 when unknown.
function Waits.QFlags(q)
  local t = world("qflags")
  local f = type(t) == "table" and type(t.flags) == "table" and t.flags[tonumber(q) or -1]
  return tonumber(f) or 0
end

-- The cMaNGOS time limit of q in seconds (QuestFlags.lua's timed, #328), nil when it has none or the part is not loaded.
function Waits.TimeLimit(q)
  local t = world("qflags")
  local s = type(t) == "table" and type(t.timed) == "table" and tonumber(t.timed[tonumber(q) or -1]) or nil
  return s and s > 0 and s or nil
end

---------------------------------------------------------------------------------------------------- the escort
-- Seconds an escort's first accept waits for its NPC (out with another player part of the time), and why.
-- m = {n, sec} measured (optional), blended with the ESTIMATE: (ESCORT_K x ESCORT_WAIT + sec) / (ESCORT_K + n).
function Waits.Escort(q, m)
  local K = Waits.K
  local n, s = 0, 0
  if m == nil then -- the run logs' {n, mean s}: n runs that waited that long on average
    local lg = Waits.Mined("escort", q)
    if type(lg) == "table" then m = { tonumber(lg[1]) or 0, (tonumber(lg[1]) or 0) * (tonumber(lg[2]) or 0) } end
  end
  if type(m) == "table" then n, s = max(0, tonumber(m[1] or m.n) or 0), max(0, tonumber(m[2] or m.sec) or 0) end
  local w = (K.ESCORT_K * K.ESCORT_WAIT + s) / (K.ESCORT_K + n)
  return w, n > 0 and "measured" or "prior"
end

-- The run-log waits (tools/waits.py, the world part "waits"): kind "escort" or "named" -> {n runs, mean s} of q;
-- kind "group" -> the party q needs. nil when there is none.
function Waits.Mined(kind, q)
  local t = world("waits")
  t = type(t) == "table" and type(t[kind]) == "table" and t[kind][tonumber(q) or -1] or nil
  return t
end

-- Is q an escort? The cMaNGOS flag (qflags bit 1), or isEscort: the router's word rule (Replan.IsEscort).
function Waits.IsEscort(q, isEscort)
  if bit(Waits.QFlags(q), 1) then return true end
  if type(isEscort) == "function" then
    local ok, v = pcall(isEscort, q)
    return ok and v == true
  end
  return false
end

---------------------------------------------------------------------------------------------------- respawn
-- NPC facts read once a data generation: {rank, spawns}. info(id) -> rank, spawn count (the caller's reader); db, dgen:
-- the NPC table and the data generation they were read from (a change of either reads them again).
Waits.cache = { db = nil, dgen = nil, npc = {} }
function Waits.NpcInfo(id, info, db, dgen)
  local C = Waits.cache
  if C.db ~= db or C.dgen ~= dgen then C.db, C.dgen, C.npc = db, dgen, {} end
  local e = C.npc[id]
  if e == nil then
    local rank, n = 0, 0
    if type(info) == "function" then
      local ok, r, s = pcall(info, id)
      if ok then rank, n = tonumber(r) or 0, tonumber(s) or 0 end
    end
    e = { rank = rank, spawns = n }
    C.npc[id] = e
  end
  return e
end

-- A named NPC's respawn in seconds (after the route's measured table, Router:RespawnSec): the cMaNGOS spawn time
-- (Data.World("respawn").mob), else RARE_RESPAWN for a rare (rank 2 or 4), else nil (the route's 300 s).
function Waits.Respawn(npc, rank)
  npc = tonumber(npc)
  local t = world("respawn")
  local v = npc and type(t) == "table" and type(t.mob) == "table" and tonumber(t.mob[npc]) or nil
  if v and v > 0 then return v end
  rank = tonumber(rank) or 0
  if rank == 2 or rank == 4 then return Waits.K.RARE_RESPAWN end
  return nil
end

-- The Radar's rule (Live's Radar:Named): is NPC e ({rank, spawns}) a named target as one of n sources of an objective needing
-- `need`? A rare or boss (rank 2-4); an NPC of 1..FEW_SPAWNS spawn points for an objective of one or two from at most two NPCs;
-- or the one NPC of a kill objective of one.
function Waits.IsNamed(e, n, need, kill)
  if type(e) ~= "table" then return false end
  local r = tonumber(e.rank) or 0
  if r == 2 or r == 4 or r == 3 then return true end
  n = n or 1
  if n <= 2 and e.spawns >= 1 and e.spawns <= Waits.K.FEW_SPAWNS and (need == nil or need <= 2) then return true end
  return n == 1 and need == 1 and kill == true
end

-- The wait of a quest's named-only objectives (one with any source not named adds nothing). objs = { {ids, need, p, kill} };
-- ctx = { info = fn(id) -> rank, spawns; db, dgen; respawn = fn(id, rank) -> s; dist }. A spawn point asked for k = need / p kills
-- waits floor(k - 1) respawns; a rare may be down: P_DOWN x R / 2. Targets within NEAR_YD respawn in parallel, others add up (NAMED_CAP). -> seconds, parts
function Waits.Named(objs, ctx)
  local K = Waits.K
  ctx = ctx or {}
  local targets = {}
  for _, o in ipairs(objs or {}) do
    local ids = type(o.ids) == "table" and o.ids or {}
    local need = max(1, tonumber(o.need) or 1)
    local all = #ids > 0
    local es = {}
    for k, id in ipairs(ids) do
      local e = Waits.NpcInfo(id, ctx.info, ctx.db, ctx.dgen)
      es[k] = e
      if not Waits.IsNamed(e, #ids, need, o.kill) then all = false break end
    end
    if all then
      -- the objective's own target: the one to wait for (one of two named sources: the quicker one)
      local best
      for k, id in ipairs(ids) do
        local e = es[k]
        local R = (ctx.respawn and ctx.respawn(id, e.rank)) or Waits.Respawn(id, e.rank) or 300
        local p = max(0.01, min(1, tonumber(o.p) or 1))
        local kk = need / p
        local stream = e.spawns <= 1 and max(0, floor(kk - 1 + 1e-9)) * R or 0
        local down = (e.rank == 2 or e.rank == 4) and K.P_DOWN * R / 2 or 0
        local t = { npc = id, k = kk, R = R, stream = stream, down = down }
        if not best or stream + down < best.stream + best.down then best = t end
      end
      if best then targets[#targets + 1] = best end
    end
  end
  if #targets == 0 then return 0, targets end
  -- groups of targets within NEAR_YD of each other (chained): in parallel inside a group, added up between groups
  local grp, ng = {}, 0
  for i = 1, #targets do
    if not grp[i] then
      ng = ng + 1
      grp[i] = ng
      local stack = { i }
      while #stack > 0 do
        local a = table.remove(stack)
        for j = 1, #targets do
          if not grp[j] then
            local d = ctx.dist and ctx.dist(targets[a].npc, targets[j].npc) or nil
            if d and d <= K.NEAR_YD then grp[j] = ng; stack[#stack + 1] = j end
          end
        end
      end
    end
  end
  local total = 0
  for g = 1, ng do
    local stream, down = 0, 0
    for i, t in ipairs(targets) do
      if grp[i] == g then stream, down = max(stream, t.stream), max(down, t.down) end
    end
    total = total + stream + down
  end
  return min(K.NAMED_CAP, total), targets
end

-- #138: the named-target wait w of quest q (Waits.Named) blended with the run logs' {n runs, mean s per run}.
function Waits.NamedBlend(q, w)
  local K, lg = Waits.K, Waits.Mined("named", q)
  if type(lg) ~= "table" then return w end
  local n, s = max(0, tonumber(lg[1]) or 0), max(0, tonumber(lg[2]) or 0)
  return min(K.NAMED_CAP, (K.NAMED_K * (w or 0) + n * s) / (K.NAMED_K + n))
end

-- A field of a database row (Data.DB: QuestDB, NpcDB, ItemDB), or nil.
local function get(name, id, field)
  local D = id and DR.Data and DR.Data.DB and DR.Data.DB(name)
  if not (type(D) == "table" and D.Get) then return nil end
  local ok, v = pcall(D.Get, id, field)
  return ok and v or nil
end

-- What q asks you to beat: {elite, hi}. elite: it kills a mob of rank 1-3, or an item of it drops from such mobs alone;
-- hi: the level of its hardest target (an item's easiest dropper), else the quest's.
function Waits.Targets(q)
  local C, db, dgen = Waits.targetC, _G.NpcDB, DR.Data and DR.Data.gen
  if C.db ~= db or C.dgen ~= dgen then C.db, C.dgen, C.q = db, dgen, {} end
  if C.q[q] then return C.q[q] end
  local out = { elite = false }
  local function mob(id)
    local rank = tonumber(get("NpcDB", id, "rank")) or 0
    return rank >= 1 and rank <= 3, tonumber(get("NpcDB", id, "maxLevel"))
  end
  local function take(elite, lv)
    out.elite = out.elite or elite
    if lv and lv > 0 then out.hi = max(out.hi or 0, lv) end
  end
  local o = get("QuestDB", q, "objectives")
  o = type(o) == "table" and o or {}
  for _, m in pairs(type(o[1]) == "table" and o[1] or {}) do
    if type(m) == "table" and tonumber(m[1]) then take(mob(tonumber(m[1]))) end
  end
  for _, it in pairs(type(o[3]) == "table" and o[3] or {}) do
    local from = type(it) == "table" and get("ItemDB", it[1], "npcDrops")
    local objs = type(it) == "table" and get("ItemDB", it[1], "objectDrops")
    if type(from) == "table" and #from > 0 then
      local all, lo = not (type(objs) == "table" and #objs > 0), nil
      for _, n in ipairs(from) do
        local e, lv = mob(n)
        all = all and e
        if lv and lv > 0 then lo = min(lo or lv, lv) end
      end
      take(all, lo)
    end
  end
  out.hi = out.hi or tonumber(get("QuestDB", q, "questLevel"))
  C.q[q] = out
  return out
end
Waits.targetC = { q = {} }

-- #1429: is q a group quest by Questie's tag or the cMaNGOS group bit (dungeon and raid quests too)?
function Waits.IsGroup(q, tag)
  return tag == "group" or tag == "dungeon" or tag == "raid" or bit(Waits.QFlags(q), 4)
end

-- The party q needs (2..5) or nil, and why: qi the route's quest, tag Questie's, sg the log's suggestedGroup (#1429: only a
-- group quest's size), the cMaNGOS bit unless noFlag (dungeon and raid quests carry it too), learned from deaths (words lwhy).
-- GROUP_ABOVE levels (yours: level) over the targets: nil, why, the party, the levels above.
function Waits.GroupNeed(q, qi, tag, sg, noFlag, learned, lwhy, level)
  local need, why = 0, nil
  local g = type(qi) == "table" and tonumber(qi.group) or nil
  if g and g >= 2 then need, why = g, "the route" end
  sg = tonumber(sg)
  if sg and sg >= 2 and sg > need then
    if need >= 2 or Waits.IsGroup(q, tag) or (q and Waits.Targets(q).elite) then need, why = sg, "suggested group" end
  end
  if need < 2 and tag == "group" then need, why = 2, "group quest" end
  if need < 2 and not noFlag and bit(Waits.QFlags(q), 4) then need, why = 2, "group quest" end
  learned = tonumber(learned)
  learned = learned and learned >= 2 and learned or nil
  if need < 2 and learned then need, why = learned, lwhy or "learned group quest" end
  if need < 2 then return nil end
  need = min(5, floor(need))
  -- (the bit without Questie's group tag may be a dungeon: never soft)
  if q and level and not learned and (tag == "group" or not Waits.IsGroup(q, tag)) then
    local hi = Waits.Targets(q).hi
    if hi and hi > 0 and level - hi >= Waits.K.GROUP_ABOVE then return nil, why, need, level - hi end
  end
  return need, why
end

-- Is a quest with rec = {d deaths, s active seconds on it} group content for you? -> the party (2) and the words.
function Waits.Verdict(rec)
  if type(rec) ~= "table" then return nil end
  local K, d, s = Waits.K, tonumber(rec.d) or 0, tonumber(rec.s) or 0
  if d >= K.LEARN_DEATHS or (d >= 1 and s >= K.LEARN_SLOW) then
    return 2, format("learned: %d death%s in %d min", d, d == 1 and "" or "s", floor(s / 60 + 0.5))
  end
  return nil
end
