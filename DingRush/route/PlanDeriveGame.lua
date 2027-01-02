-- The way to a plan's goal in the game (#1579): route/PlanDerive.lua asked for this character, each answer kept until a
-- fact changes, and the quests it finds as tasks of the pool. docs/PLANPOOL.md.
local _, DR = ...
local Nav, PC, Pool, D = DR.Nav, DR.PlanCode, DR.PlanPool, DR.PlanDerive
local Runs = Pool.Runs

local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local concat, sort = table.concat, table.sort
local inLog, turnedIn = Nav._.inLog, Nav._.turnedIn
local NONE = {}

local function get(db, id, field)
  if not (type(db) == "table" and db.Get) then return nil end
  local ok, v = pcall(db.Get, id, field)
  return ok and v or nil
end

---------------------------------------------------------------- the character and the facts
-- Is one gate group of a quest met: true, false, or nil when the game can't tell (an object or NPC used)
local function gate(g)
  local state = DR.Replan and DR.Replan._ and DR.Replan._.gateState
  local ok, v = nil, nil
  if state then ok, v = pcall(state, { g }, tonumber(Nav.MyLevel()) or 0) end
  if ok and v ~= "unknown" then return v end
  return nil
end

-- Your points with a faction (#1580); false: not one of those you have met; nil: no standing was read yet
function D.Standing(id)
  local e = DR.Rep.Entry(id)
  if e then return tonumber(e[3]) end
  if next(DR.Rep.Standings()) then return false end
  return nil
end

-- Your rank in the profession of a skill line, 0 without it; nil: a line that is none (a class skill), or nothing read yet
function D.Skill(line)
  local Live = DR.Live
  if line == 762 then return DR.Goals and DR.Goals.RidingRank() or nil end -- (#1583: Riding)
  local name = Live._.PROF_LINE[line]
  if not name then return nil end
  if not Live.profs and Live.ReadSkills then pcall(Live.ReadSkills, Live) end
  if not Live.profs then return nil end
  return tonumber((DR.Craft.ProfRank(name))) or 0
end

-- Is quest q not in Forever yet -> { place, raid } or nil: DingRush_Rep/ClosedQuests.lua (tools/closed_quests_lua.py, loaded on
-- first use), its raids by the days of DR.GearNotYet as raids_open.closed_quest reads them
local tried
function D.Closed(q)
  if not (DR.ClosedQuests or tried) then
    tried = true
    local load = C_AddOns and C_AddOns.LoadAddOn or _G.LoadAddOn
    if load then DR.Perf.Load(load, "DingRush_Rep") end
  end
  local C = DR.ClosedQuests
  local at, line = C and C.quests[q], false
  for _, i in ipairs(type(at) == "table" and at or { at }) do
    local name = C.places[i]
    if name and PC.ShutPlace(name) then return { place = name, raid = true } end
    line = line or i == 0
  end
  return line and { raid = false } or nil
end

-- This character as PlanDerive's `who`; own: the quests the plans hand in themselves
function D.Who(own)
  local _, class = UnitClass("player")
  local race = UnitRace and tonumber(DR.Plain((select(3, UnitRace("player")))))
  local mask = race and DR.RaceMask(race) or 0
  local seen = DR.Replan and DR.Replan.seenT or NONE
  return { seen = function(q) return seen[q] ~= nil end, standing = D.Standing, skill = D.Skill,
    race = mask > 0 and mask or nil, class = DR.GearClassUse.BIT[DR.Plain(class)], level = tonumber(Nav.MyLevel()),
    done = turnedIn, log = inLog, gate = gate, own = own, sub = DR.PlanSub.Has }
end

function D.Facts(q)
  local db, pr = DR.Data.Quests(), Nav.Prereqs(q)
  local races = DR.Data.World and DR.Data.World("races") -- (#788: an override wins)
  return { all = pr and pr.all, any = pr and pr.any, level = get(db, q, "requiredLevel"), classes = get(db, q, "requiredClasses"),
    races = races and races[q] or get(db, q, "requiredRaces"), gates = get(db, q, "gates"), closed = D.Closed(q),
    minRep = get(db, q, "requiredMinRep"), maxRep = get(db, q, "requiredMaxRep"), excl = get(db, q, "exclusiveTo"),
    skill = get(db, q, "requiredSkill"), again = (tonumber(get(db, q, "specialFlags")) or 0) % 2 == 1 }
end

---------------------------------------------------------------- the answers kept
local kept, at, map = {}, nil, nil
local signs = setmetatable({}, { __mode = "k" })
local function sign(own)
  if not own then return "" end
  if not signs[own] then
    local out = {}
    for q, how in pairs(own) do out[#out + 1] = q .. (how == "raid" and "r" or "") end
    sort(out)
    signs[own] = concat(out, ",")
  end
  return signs[own]
end

-- Is every quest of way w still to hand in, and no other of them in the log than when it was made
local function holds(w)
  for i, r in ipairs(w.quests) do if turnedIn(r.q) or (inLog(r.q) and true or false) ~= w.had[i] then return false end end
  return true
end

-- What no counter of DR.Gen tells moved (a standing, a skill, the day, a quest seen offered): asked anew
function D.Forget() kept = {}; DR.PlanSub.Forget() end

-- The way to quest q (PlanDerive's answer), kept until your quests, bags, level or the quest data change
function D.Way(q, own)
  Nav.Prereqs(q) -- (it drops what it kept when the route changed or the data may have loaded: so does this)
  local now = format("%s|%s|%s", DR.Gen.Key("quest", "bag", "level"), tostring(Nav.MyLevel()), tostring(DR.Data.gen))
  if at ~= now or map ~= Nav.preCache.map then kept, at, map = {}, now, Nav.preCache.map; DR.PlanSub.Forget() end
  local key = q .. "|" .. sign(own)
  local w = kept[key]
  if not (w and holds(w)) then
    local rings = DR.PlanSub.Rings()
    w = D.Derive({ t = "quest", q = q }, D.Who(own), D.Facts)
    w.had = {}
    for i, r in ipairs(w.quests) do w.had[i] = inLog(r.q) and true or false end
    local now, deep = DR.PlanSub.Rings()
    if now == rings or deep == 0 then kept[key] = w end -- (#1583: inside a sub-goal that met itself it counts only there)
  end
  return w
end

---------------------------------------------------------------- the pool
local DB = { object_used = "ObjectDB", npc_used = "NpcDB", item = "ItemDB" }
local DO = { object_used = "use %s", npc_used = "talk to %s", item = "have %s", spell = "know %s", aura = "have the effect %s" }
-- A gate group in words: "use Strange Orb or talk to ..."; nil: nothing of it has a name
local function words(g)
  local out = {}
  for _, r in ipairs(g) do
    local name = DB[r[1]] and get(_G[DB[r[1]]], r[2], "name")
    if (r[1] == "spell" or r[1] == "aura") and GetSpellInfo then name = (GetSpellInfo(r[2])) end
    if DO[r[1]] and name and r[3] ~= 0 then out[#out + 1] = format(DO[r[1]], name) end
  end
  return #out > 0 and concat(out, " or ") or nil
end

D.GateWords = words

-- The quests the plans name themselves
local function named(P)
  local out = {}
  for _, p in ipairs(P.plans) do
    for _, e in ipairs(p.v.steps) do
      if PC.QUEST[e.t] and tonumber(e.q) then out[tonumber(e.q)] = true end
      for _, q in ipairs(e.t == "dungeon" and PC.RunQuests(e) or NONE) do out[tonumber(q)] = true end
    end
  end
  return out
end

-- After the plans' lines are tasks: what opens the quests of their runs goes in too, and each task no line names says what
-- it is for. lines: the dungeon lines { pid, line, e }; put(key, def, line): a task is wanted. Fills P.ways
function D.Expand(P, lines, own, put)
  P.own = own
  local mine = named(P)
  local function chain(q) return mine[q] or Runs.Inside(q) ~= false and Runs.Inside(q, true) ~= false end -- (begun and ended inside: the run's own)
  local function way(q) P.ways[q] = P.ways[q] or D.Way(q, own); return P.ways[q] end
  local function line(l)
    for _, w in ipairs(PC.RunQuests(l.e) or NONE) do
      w = tonumber(w)
      if w and not (inLog(w) or turnedIn(w)) then
        local defs = DR.Goto.Before(w, own, {}, chain)
        if Runs.Inside(w) == false then DR.Goto.Add(defs, "ACCEPT", w, "before the run") end
        way(w)
        for _, a in ipairs(defs) do
          local k = Pool.Key(a)
          if not P.byKey[k] then put(k, a, l) end
        end
      end
    end
  end
  for _, l in ipairs(lines) do line(l) end
  for _, p in ipairs(P.plans) do
    for _, e in ipairs(P.stops[p.pid] and NONE or p.v.steps) do
      local q = PC.QUEST[e.t] and tonumber(e.q)
      if q and not (inLog(q) or turnedIn(q)) then way(q) end
    end
  end
  DR.PlanSub.Expand(P, lines, put, line, way) -- #1583
  for q, w in pairs(P.ways) do
    for _, r in ipairs(w.quests) do
      for t in pairs(mine[r.q] and NONE or Pool.QUESTY) do
        local x = P.byKey[t .. ":" .. r.q]
        if x and not (x.added and x.added.goal <= q) then x.added = { goal = q, opens = r.opens } end -- (the lowest: always the same one)
      end
    end
    for _, g in ipairs(w.gates) do
      local x, text = P.byKey["ACCEPT:" .. g.q], words(g.any)
      if x and text and not x.hint then x.hint = format("Not offered? First %s.", text) end
    end
  end
end

-- The game refused quest q (Pool.Shut.Opens): is there a quest before it that the pool lacks. The next build puts it in
Pool.Shut.Opens = function(q)
  kept = {}
  local P, st = Pool.Get(), Pool.State()
  if not (P and st) then return false end
  local has, own = {}, {}
  for _, x in ipairs(P.tasks) do
    if x.q then has[x.q] = true end
    for _, w in ipairs(x.type == "DUNGEON" and x.wants or NONE) do has[w] = true end
  end
  for _, p in ipairs(P.plans) do PC.OwnQuests(p.v.steps, own) end
  for _, r in ipairs(D.Way(q, own).quests) do
    local passed = false
    for t in pairs(Pool.QUESTY) do passed = passed or st.skip[t .. ":" .. r.q] end
    if not (has[r.q] or passed) then return true end
  end
  return false
end
