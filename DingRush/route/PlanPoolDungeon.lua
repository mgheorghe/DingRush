-- The task pool, dungeon part (#1230): one run per dungeon with the union of what the plans need there, plus the log's
-- quests; which wing a log quest belongs to; when a chain takes a second run. Shapes: docs/PLANPOOL.md.
local _, DR = ...
local Nav, PC = DR.Nav, DR.PlanCode
local Pool = { Runs = {} }
DR.PlanPool = Pool
local Runs = Pool.Runs

local format, tonumber, tostring, type, next, pairs, ipairs, pcall = string.format, tonumber, tostring, type, next, pairs, ipairs, pcall
local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local sort = table.sort
local turnedIn, objectivesDone, inLog = Nav._.turnedIn, Nav._.objectivesDone, Nav._.inLog
local NONE = {}
local MAX_DEPTH = 40 -- quests one chain is walked back (a loop in the data ends there)

local function get(db, id, field)
  if not (type(db) == "table" and db.Get and id) then return nil end
  local ok, v = pcall(db.Get, id, field)
  return ok and v or nil
end
local function qget(q, field) return get(DR.Data and DR.Data.Quests and DR.Data.Quests(), q, field) end
local function list(v) return type(v) == "table" and v or NONE end
local function met(q) return (turnedIn(q) or objectivesDone(q)) and true or false end
Runs.Met = met

-- Quest q is complete and not handed in, and all who take it stand in the instance of dungeon e (nil: in any): the run
-- goes on until it is handed in (#1373)
function Runs.Stays(q, e)
  if turnedIn(q) or not objectivesDone(q) then return false end
  local ends, home, any = list(qget(q, "finishedBy")), e and Nav.AreaInstance(e.area), false
  local name = home and home.name or e and e.name
  for kind = 1, 2 do
    for _, id in pairs(list(ends[kind])) do
      local at = Nav.InsideOf(kind, id)
      if not at or name and at.name ~= name then return false end
      any = true
    end
  end
  return any
end
-- Quest q asks no more of a run of dungeon e
function Runs.Over(q, e) return met(q) and not Runs.Stays(q, e) end

-- What quest q asks for, from the quest data: { creatures = {id}, objects = {id}, items = {id} }
local function asks(q)
  local o = list(qget(q, "objectives"))
  local out = { creatures = {}, objects = {}, items = {} }
  for k, name in ipairs({ "creatures", "objects", "items" }) do
    for _, x in pairs(list(o[k])) do
      local id = tonumber(type(x) == "table" and x[1] or x)
      if id then out[name][#out[name] + 1] = id end
    end
    sort(out[name])
  end
  return out
end
Runs.Asks = asks

-- npc gives or takes q itself: its credit is a talk, not a place in the dungeon
local function isEnder(q, npc)
  for _, f in ipairs({ "startedBy", "finishedBy" }) do
    for _, id in pairs(list(list(qget(q, f))[1])) do if tonumber(id) == npc then return true end end
  end
  return false
end

local function bossOf(e, npc)
  for _, b in ipairs(list(e and e.bosses)) do if tonumber(b.npc) == npc then return b end end
  return nil
end

-- Quest q's needs in dungeon e, from the quest data: a kill, an object, a boss's or a single creature's drop; an item
-- many creatures drop is the item; nothing known: the quest itself
function Runs.QuestNeeds(q, e)
  local out, a = {}, asks(q)
  for _, npc in ipairs(a.creatures) do
    if not isEnder(q, npc) then
      local own = type(get(_G.NpcDB, npc, "friendlyToFaction")) == "string"
      out[#out + 1] = { t = own and "talk" or "kill", npc = npc, q = q }
    end
  end
  for _, ob in ipairs(a.objects) do out[#out + 1] = { t = "object", object = ob, q = q } end
  for _, item in ipairs(a.items) do
    local npcs, objs, from = list(get(_G.ItemDB, item, "npcDrops")), list(get(_G.ItemDB, item, "objectDrops")), nil
    for _, n in pairs(npcs) do if not from and bossOf(e, tonumber(n)) then from = tonumber(n) end end
    if not from and #npcs == 1 then from = tonumber(npcs[1]) end
    if from then out[#out + 1] = { t = "kill", npc = from, item = item, q = q }
    elseif #npcs == 0 and #objs == 1 then out[#out + 1] = { t = "object", object = tonumber(objs[1]), item = item, q = q }
    else out[#out + 1] = { t = "item", item = item, q = q } end
  end
  if #out == 0 then out[1] = { t = "quest", q = q } end
  return out
end

-- The spawns of id in the dungeon as points: the server data's yards when its module is loaded, else the quest data's
local function spots(db, id, area, out, instance)
  local yd = db == _G.NpcDB and type(DR.DungeonSpawns) == "table" and DR.DungeonSpawns[instance]
  if yd then
    local t = list(yd[id])
    for i = 1, #t - 1, 2 do out[#out + 1] = { t[i], t[i + 1] } end
    return
  end
  for _, p in ipairs(list(list(get(db, id, "spawns"))[area])) do
    local x, y = tonumber(p[1]), tonumber(p[2])
    if x and y and x >= 0 and y >= 0 then out[#out + 1] = { x, y } end
  end
end

-- The wing (a dungeon entry of e's instance) quest q's work is in, and whether the data says so: a boss that is asked
-- for, else the boss nearest its work; not placed: the wing whose lowest level is nearest the quest's (an estimate)
function Runs.Wing(q, e)
  local D = DR.Dungeon
  local wings = D and D.Siblings and D.Siblings(e) or NONE
  if #wings < 2 then return e, true end
  local a, npcs, objs = asks(q), {}, {}
  for _, npc in ipairs(a.creatures) do if not isEnder(q, npc) then npcs[npc] = true end end
  for _, ob in ipairs(a.objects) do objs[ob] = true end
  for _, item in ipairs(a.items) do
    for _, n in pairs(list(get(_G.ItemDB, item, "npcDrops"))) do npcs[tonumber(n) or 0] = true end
    for _, n in pairs(list(get(_G.ItemDB, item, "objectDrops"))) do objs[tonumber(n) or 0] = true end
  end
  local best, most = nil, 0
  for _, w in ipairs(wings) do
    local n = 0
    for _, b in ipairs(list(w.bosses)) do
      if npcs[tonumber(b.npc) or -1] then n = n + 1 end
      for _, x in ipairs(list(b.quests)) do if tonumber(x) == q then n = n + 1 break end end
    end
    if n > most then best, most = w, n end
  end
  if best then return best, true end
  local pts, near = {}, nil
  local area, inst = tonumber(e.area), tonumber(e.instance)
  for id in pairs(npcs) do spots(_G.NpcDB, id, area, pts, inst) end
  for id in pairs(type(DR.DungeonSpawns) == "table" and NONE or objs) do spots(_G.ObjectDB, id, area, pts) end
  for _, w in ipairs(#pts > 0 and wings or NONE) do
    for _, b in ipairs(list(w.bosses)) do
      local at = {}
      if not b.rare and not b.trash then spots(_G.NpcDB, tonumber(b.npc), area, at, inst) end
      for _, p in ipairs(pts) do
        for _, s in ipairs(at) do
          local d = (p[1] - s[1]) ^ 2 + (p[2] - s[2]) ^ 2
          if not near or d < near then best, near = w, d end
        end
      end
    end
  end
  if best then return best, true end
  local lv, gap = tonumber(qget(q, "requiredLevel")) or 0, nil
  for _, w in ipairs(wings) do
    local g = abs((tonumber(w.lo) or 0) - lv)
    if not gap or g < gap or (g == gap and (tonumber(w.lo) or 0) > (tonumber(best.lo) or 0)) then best, gap = w, g end
  end
  return best or e, false
end

-- Your log's open quests in dungeon e: { { q, unsure } }
function Runs.LogQuests(e)
  local D, out, seen = DR.Dungeon, {}, {}
  if not (D and D.LogQuestsFor) then return out end
  local wings = D.Siblings and D.Siblings(e) or { e }
  for _, w in ipairs(#wings > 0 and wings or { e }) do
    for _, q in ipairs(D.LogQuestsFor(w.key)) do
      if not seen[q] then
        seen[q] = true
        local at, sure = Runs.Wing(q, e)
        if at.key == e.key then out[#out + 1] = { q = q, unsure = not sure or nil } end
      end
    end
  end
  sort(out, function(a, b) return a.q < b.q end)
  return out
end

-- The dungeon quest q's work is in when the data says so for certain, else nil
function Runs.DungeonOf(q)
  local RP = DR.Replan
  if not (RP and RP.QuestDungeon) then return nil end
  local ok, e = pcall(RP.QuestDungeon, q)
  if not (ok and type(e) == "table") then return nil end
  local at, sure = Runs.Wing(q, e)
  return sure and at or nil
end

local function inside(q, ender)
  -- #1316: a quest filed under a dungeon with an end in it is that dungeon's, a second end outside or not (95483)
  local home = Nav.AreaInstance(qget(q, "zoneOrSort"))
  local ends = home and list(qget(q, ender and "finishedBy" or "startedBy")) or NONE
  for kind = 1, 2 do
    for _, id in pairs(list(ends[kind])) do
      local at = Nav.InsideOf(kind, id)
      if at and at.name == home.name then return true end
    end
  end
  local p = ender and Nav.QuestieTurnin(q) or not ender and Nav.QuestieStart(q)
  if p then return p.inside and true or false end
  local from = list(qget(q, ender and "finishedBy" or "startedBy")) -- (an object, or an item that drops: no spot of its own)
  for _, ob in pairs(list(from[2])) do if Nav.InsideOf(2, ob) then return true end end
  for _, item in pairs(list(from[3])) do
    for _, n in pairs(list(get(_G.ItemDB, item, "npcDrops"))) do if Nav.InsideOf(1, n) then return true end end
    for _, n in pairs(list(get(_G.ItemDB, item, "objectDrops"))) do if Nav.InsideOf(2, n) then return true end end
  end
  return nil
end
Runs.Inside = inside

-- The run (1, 2, ...) each quest of set is done in: one, and one more for each quest of the dungeon before it that is
-- handed in outside (where nobody knows: none). at(q): r = run r still on, r + 0.5 = outside after run r, 0 = no run before it.
-- whole: counted as if nothing were done yet, so a quest's number stays when the runs before it are over; e: the dungeon
function Runs.Numbers(set, whole, e)
  local num, memo = {}, {}
  local function at(q, depth)
    if memo[q] then return memo[q] end
    if depth > MAX_DEPTH or not whole and turnedIn(q) then return 0 end
    memo[q] = 0
    local pr, before = Nav.Prereqs(q), 0
    for _, p in ipairs(list(pr and pr.all)) do before = max(before, at(p, depth + 1)) end
    local any
    for _, p in ipairs(list(pr and pr.any)) do
      local v = not whole and turnedIn(p) and 0 or at(p, depth + 1)
      if not any or v < any then any = v end
    end
    before = max(before, any or 0)
    local r
    if set[q] and (whole or not Runs.Over(q, e)) then
      num[q] = max(1, ceil(before))
      r = num[q] + (inside(q, true) == false and 0.5 or 0)
    elseif before > 0 then r = inside(q, true) ~= false and before or floor(before) + 0.5
    else r = 0 end
    memo[q] = r
    return r
  end
  for q in pairs(set) do at(q, 1) end
  return num
end

-- The quests that open dungeon e: your side's key chain, and those its text names (a line about another wing apart)
function Runs.DoorQuests(e)
  local out = {}
  for _, q in ipairs(PC.Stays.NeedQuests(e)) do out[#out + 1] = q end
  local text = type(e.needs) == "string" and e.needs or ""
  local who = text:match("^([^:]+):")
  if who and who ~= e.name and PC.Dungeon(who) then return out end
  for ids in text:gmatch("%(([%d,%s]+)%)") do
    for q in ids:gmatch("%d+") do out[#out + 1] = tonumber(q) end
  end
  return out
end

local function needKey(n)
  local id = tonumber(n[PC.NEEDS[n.t] or n.t] or n.item or n.q)
  return tostring(n.t) .. ":" .. tostring(id or n.name)
end

-- Need n of plan pid (nil: your log's) into the run's needs: the same target is one need, counts add up
local function addNeed(run, n, pid, unsure)
  local k = needKey(n)
  local x = run.byNeed[k]
  if not x then
    x = { who = {} }
    for f, v in pairs(n) do x[f] = v end
    x.n, x.unsure = nil, unsure
    run.byNeed[k] = x
    run.needs[#run.needs + 1] = x
  end
  if n.item and not x.item then x.item = n.item end
  if not unsure then x.unsure = nil end
  local same -- (the same quest asked for by two plans counts once)
  for _, w in ipairs(x.who) do if n.q and w.q == n.q and w.item == n.item then same = w end end
  x.who[#x.who + 1] = { pid = pid, q = n.q, item = n.item, n = n.n, log = pid == nil or nil, same = same and true or nil }
  local total = 0
  for _, w in ipairs(x.who) do if not w.same and w.item == x.item then total = total + (tonumber(w.n) or 1) end end
  x.n = x.item and total > 1 and total or n.n
end

-- The dungeon list's row of a dungeon step's def, else a raid's, else its bare name
function Runs.Entry(def)
  local D = DR.Dungeon
  return D and D.Entry and def.key and D.Entry(def.key) or PC.Dungeon(def.name) or { key = def.key or tostring(def.name):lower(), name = def.name }
end

-- lines: { { pid, line, e, turn } } of the plans' dungeon steps (turn: which run of it an exported route is at); extra: { [dungeon key] = { { q, pid, line } } }, objectives
-- of plans done in a dungeon a line names (over: done already). -> the runs (tasks without after)
function Runs.Build(lines, extra)
  local order, groups = {}, {}
  for _, l in ipairs(lines) do
    local def = PC.Def(l.e)
    local key = def.key or tostring(def.name):lower()
    if not groups[key] then groups[key] = { key = key, def = def }; order[#order + 1] = groups[key] end
    groups[key][#groups[key] + 1] = l
  end
  local out = {}
  for _, g in ipairs(order) do
    local set, had = {}, {}
    local more = extra and extra[g.key] or NONE
    for _, l in ipairs(g) do
      for _, q in ipairs(list(l.e.quests)) do set[tonumber(q) or 0] = true end
      for _, n in ipairs(list(l.e.needs)) do if tonumber(n.q) then set[tonumber(n.q)] = true end end
    end
    for q in pairs(set) do had[q] = true end
    for _, x in ipairs(more) do had[x.q] = true; if not x.over then set[x.q] = true end end
    set[0], had[0] = nil, nil
    local entry = Runs.Entry(g.def)
    local num, nth, runs, nums = Runs.Numbers(set, false, entry), Runs.Numbers(had, true), {}, {}
    for k = #g, 1, -1 do
      for _, q in ipairs(g[k].turn and PC.RunQuests(g[k].e) or NONE) do num[tonumber(q)], nth[tonumber(q)] = g[k].turn, g[k].turn end
    end
    local function run(k)
      local r = runs[k]
      if not r then
        r = { needs = {}, byNeed = {}, wants = {}, seen = {}, plans = {}, lines = {}, hints = {}, run = k }
        runs[k] = r
        nums[#nums + 1] = k
      end
      return r
    end
    local function mark(r, l)
      local t = r.lines[l.pid]
      if not t then t = {}; r.lines[l.pid] = t; r.plans[#r.plans + 1] = l.pid end
      if t[#t] ~= l.line then t[#t + 1] = l.line end
      local h = l.e and l.e.hint
      local was = r.hints[l.pid] -- (two lines of one plan on one run, as a wing each: both hints)
      if h and not (was and was:find(h, 1, true)) then
        r.hints[l.pid] = was and was .. "; " .. h or h
        if r.hint == nil or r.hint == was then r.hint = r.hints[l.pid] end
      end
    end
    local function want(q, l)
      local r = num[q] and run(num[q])
      if not r then return end
      mark(r, l)
      if not r.seen[q] then r.seen[q] = true; r.wants[#r.wants + 1] = q end
    end
    local named = {} -- quests a plan's own needs spell out
    for _, l in ipairs(g) do for _, n in ipairs(list(l.e.needs)) do if tonumber(n.q) then named[tonumber(n.q)] = true end end end
    for _, l in ipairs(g) do
      local own, least = PC.RunQuests(l.e), nil
      for _, q in ipairs(list(l.e.quests)) do want(tonumber(q), l) end
      for _, q in ipairs(own or NONE) do
        local k = num[tonumber(q)]
        if k and (not least or k < least) then least = k end
      end
      if not own then -- (only leaving it ends the run)
        local r = run(l.turn or 1)
        mark(r, l)
        r.open = true
      end
      for _, n in ipairs(list(l.e.needs)) do
        local q = tonumber(n.q)
        if q then
          want(q, l)
          if num[q] then addNeed(run(num[q]), n, l.pid) end
        elseif not own or least then addNeed(run(least or l.turn or 1), n, l.pid) end
      end
      for _, q in ipairs(list(l.e.quests)) do
        q = tonumber(q)
        if num[q] and not named[q] then
          for _, n in ipairs(Runs.QuestNeeds(q, entry)) do addNeed(run(num[q]), n, l.pid) end
          local npc = Runs.Stays(q, entry) and tonumber(list(list(qget(q, "finishedBy"))[1])[1]) -- (#1373: complete, its hand-in is left)
          if npc then addNeed(run(num[q]), { t = "talk", npc = npc, q = q }, l.pid) end
        end
      end
    end
    for _, x in ipairs(more) do
      if num[x.q] then
        want(x.q, x)
        if not named[x.q] then for _, n in ipairs(Runs.QuestNeeds(x.q, entry)) do addNeed(run(num[x.q]), n, x.pid) end end
      end
    end
    sort(nums)
    local name = 0 -- (#1338: a run's number in its key is its first quest's of the whole plan: the second run is no new first one)
    for i, k in ipairs(nums) do
      local r, a = runs[k], PC.Def(g[1].e)
      if i == 1 then
        for _, x in ipairs(Runs.LogQuests(entry)) do
          if not set[x.q] then
            r.logQuests = r.logQuests or {}
            r.logQuests[#r.logQuests + 1] = x.q
            for _, n in ipairs(Runs.QuestNeeds(x.q, entry)) do addNeed(r, n, nil, x.unsure) end
          end
        end
      end
      sort(r.wants)
      local own = not r.open and nth[r.wants[1]] or k
      for _, q in ipairs(r.open and NONE or r.wants) do own = min(own, nth[q]) end
      name = max(own, name + 1)
      a.pk, a.run = format("DUNGEON:%s#%d", g.key, name), name
      a.plans, a.lines, a.needs, a.wants, a.logQuests, a.hint = r.plans, r.lines, #r.needs > 0 and r.needs or nil, r.wants, r.logQuests, r.hint
      a.quests = not r.open and #r.wants > 0 and r.wants or nil
      a.open, a.entry = r.open, entry
      if #r.plans > 1 and next(r.hints) then a.hints = r.hints end
      if DR.Sides then DR.Sides.Place(a) end -- #1325: the door of the side its needs are on
      out[#out + 1] = a
    end
  end
  return out
end

-- Quest q is taken from its giver outside, so before the run. A giver the data places nowhere (nil): inside, unless a
-- line of the plan records names q before its run.
function Runs.TakenOutside(q, plans)
  if inLog(q) then return false end
  local at = inside(q)
  if at ~= nil then return not at end
  if DR.PlanSub.StartIn(q) then return false end -- (#1583: the run gives the item it starts from)
  for _, p in ipairs(plans or NONE) do
    for _, e in ipairs(p.v.steps) do
      if tonumber(e.q) == q then return true end
      local named = false
      for _, w in ipairs(PC.RunQuests(e) or NONE) do named = named or tonumber(w) == q end
      if named then break end
    end
  end
  return not plans
end
