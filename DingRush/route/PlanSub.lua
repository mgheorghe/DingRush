-- Sub-goals (#1583): what a plan's task needs that is no quest. A key, an attunement, a standing, a skill or riding becomes
-- steps of the plan, made by the maker that exists; so does the run an added quest's work is in. docs/PLANPOOL.md, "Sub-goals".
local _, DR = ...
local Nav, PC, Pool, D = DR.Nav, DR.PlanCode, DR.PlanPool, DR.PlanDerive
local Runs = Pool.Runs
local Sub = {}
DR.PlanSub = Sub

local format, tonumber, tostring, type, next, pairs, ipairs, pcall = string.format, tonumber, tostring, type, next, pairs, ipairs, pcall
local sort = table.sort
local hasPos, inLog, turnedIn = Nav._.hasPos, Nav._.inLog, Nav._.turnedIn
local NONE = {}
local RIDING = 762 -- the skill line

local K = {
  DEEP = 6, -- sub-goals inside one another at most (the design, #1578)
}
Sub.K = K

local function side() local _, _, f = DR.Plan.CharInfo(); return tostring(f or ""):sub(1, 1) end

---------------------------------------------------------------- the makers: fn(need) -> payload, its seconds when the maker knows them; or nil and why
-- The built-in plan for a key: its goal is the item, or it unlocks that dungeon; else the quests the dungeon list names
local function key(r)
  local mine = side()
  for _, l in ipairs({ DR.AttunePlans or NONE, DR.RaidPlans or NONE }) do
    for _, p in ipairs(l) do
      local g = p.v and p.v.goal -- (a raid not open has none)
      if g and p.side:find(mine, 1, true) and (g.t == "item" and tonumber(g.item) == r.item or g.t == "quest" and r.place and p.unlocks == r.place) then
        if p.available == false then return nil, p.why end
        return p.v
      end
    end
  end
  local steps, who = {}, D.Who()
  for _, q in ipairs(r.quests or NONE) do
    local no = D.Why(q, who, D.Facts, true)
    if not (no and no.state == "shut") then steps[#steps + 1] = { t = "quest", q = q } end
  end
  return steps[1] and { v = PC.VERSION, name = r.name, order = "router", goal = { t = "item", item = r.item, name = r.name }, steps = steps } or nil
end

-- The way to an item goal that the gear data has no step for (#1586): the key maker's, in the shape of gear/PlanIt.lua's ways; nil:
-- it knows none either. drop: its run drops the item itself
function Sub.ItemWay(item)
  local r, at = { item = item }, nil
  for _, m in pairs(_G.DingRushDungeons and _G.DingRushDungeons.maps or NONE) do -- (two wings may share a key: the first by name)
    if m.key and m.key.item == item and (not at or m.name < at.name) then at = m end
  end
  if at then r.name, r.place, r.quests = at.key.name, at.name, at.key.q end
  local v, why = key(r)
  if not v then return why and { key = "key", kind = "key", state = "shut", reason = { why = "noway", state = "shut", text = why } } or nil end
  local w = { key = "key", kind = "key", steps = v.steps, state = "open" }
  for _, e in ipairs(v.steps) do
    w.q = PC.QUEST[e.t] and tonumber(e.q) or w.q
    for _, n in ipairs(e.t == "dungeon" and e.needs or NONE) do w.drop = w.drop or tonumber(n.item) == item end
  end
  return w
end

-- /dr rep's list (Rep.Plan) to the standing that has the points; what it can't reach is no way
local function standing(r)
  local Rep, target = DR.Rep, nil
  for i, lo in ipairs(Rep.FLOOR) do if lo >= r.need then target = target or i end end
  local e = Rep.Entry(r.faction)
  if not (target and e) then return nil end
  local p = Rep.Plan(tostring(r.faction), e, target)
  if p.short > 0 then return nil end
  local v, why = DR.Goals.RepPlan(r.faction, tostring(e[1]), target)
  return v, v and p.min * 60 or why
end

local function skill(r)
  if r.skill == RIDING then
    local row = DR.Goals.RidingPlan(r.need)
    if not row then return nil end
    if row.available == false then return nil, row.why end
    return row.v
  end
  local name = DR.Live._.PROF_LINE[r.skill]
  for _, p in ipairs(name and DR.Craft.MyProfessions() or NONE) do
    if p.name == name then return DR.Goals.ProfPlan(p, r.need) end
  end
  return nil
end
local MAKE = { key = key, standing = standing, skill = skill }

---------------------------------------------------------------- one sub-goal
local function keyOf(r)
  return r.why == "key" and "key:" .. r.item or format("%s:%d:%d", r.why, r.faction or r.skill, r.need)
end
function Sub.Name(r)
  if r.why == "key" then return tostring(r.name) end
  if r.why == "standing" then return PC.NeedName(r) end
  return PC.SkillName(r)
end

local made = {}  -- [key] = { v, sec }: a maker's answer stays until its steps are done, so that the route does not turn with each look
local kept = {}  -- [key] = { S or false, why }: until a fact changes
local stack = {} -- the keys being worked out now, the outermost first
local rings = 0  -- how often one met itself or went too deep: an answer inside such a one counts for that place only
function Sub.Forget() kept = {} end
function Sub.Reset() kept, made = {}, {} end -- (the tests)
function Sub.Rings() return rings, #stack end

local function open(v)
  for _, e in ipairs(v.steps) do if not PC.Hint(e) and not PC.Done(e, nil, v) then return true end end
  return false
end

local function make(r, k)
  local m = made[k]
  if m and open(m.v) then return m.v, m.sec end
  made[k] = nil
  local ok, v, x = pcall(MAKE[r.why], r)
  if not ok then DR:Debug(format("sub-goal %s: %s", k, tostring(v))) return nil end
  if not v then return nil, x end
  if not open(v) then return nil end
  made[k] = { v = v, sec = tonumber(x) }
  return v, made[k].sec
end

-- The seconds of payload v, and whether a step of it has no price (a climb of nodes, a long fight)
local function secOf(v, sec)
  if sec then return sec, false end
  local done, unknown = {}, false
  for i, e in ipairs(v.steps) do
    if PC.Done(e, nil, v) then done[i] = true
    elseif e.t == "grind" and not e.sec then unknown = true end
  end
  local ok, est = pcall(PC.Time.Estimate, { code = v, at = 1 }, nil, nil, done)
  local all = ok and est.left or 0
  for i, e in ipairs(v.steps) do
    if not done[i] and e.t == "craft" and not e.sec then all = all + (tonumber(e.n) or 1) * Pool.Items.K.CRAFT_SEC end
  end
  return all, unknown
end

-- The way to need r ({ why = "key", "standing" or "skill", ... }: the reasons of "Why not" that wait) -> { key, why, name, v, sec,
-- need, unknown, subs = those it needs itself, total }; or nil, the reason it has none: "no way known", with the maker's word
local function solve(r)
  local k = keyOf(r)
  local c = kept[k]
  if c then return c[1] or nil, c[2] end
  for _, x in ipairs(stack) do if x == k then rings = rings + 1; return nil, "it needs itself" end end
  if #stack >= K.DEEP then rings = rings + 1; return nil, "too many steps before it" end
  local was, S = rings, nil
  stack[#stack + 1] = k
  local ok, v, x = pcall(make, r, k)
  if not ok then v, x = nil, nil end
  if v then
    local own, subs, no = PC.OwnQuests(v.steps), {}, nil
    for _, e in ipairs(v.steps) do
      for _, n in ipairs(not (no or PC.Hint(e) or PC.Done(e, nil, v)) and Sub.Needs(e, own, v.steps, true) or NONE) do
        local s, why = nil, nil
        if n.state ~= "shut" then s, why = Sub.Solve(n) end
        if s then subs[#subs + 1] = s
        elseif not n.soft then no = PC.ReasonText(n) .. (why and ": " .. why or "") break end
      end
    end
    if no then v, x = nil, no
    else
      S = { key = k, item = r.item, why = r.why, need = r, name = Sub.Name(r), goal = v.goal, v = v, subs = subs }
      S.sec, S.unknown = secOf(v, x)
      local seen, all = {}, 0
      local function add(s)
        if seen[s.key] then return end
        seen[s.key], all, S.unknown = true, all + s.sec, S.unknown or s.unknown
        for _, y in ipairs(s.subs) do add(y) end
      end
      add(S)
      S.total = all
    end
  end
  stack[#stack] = nil
  local why = not S and type(x) == "string" and x or nil
  if rings == was or #stack == 0 then kept[k] = { S or false, why } end
  return S, why
end

function Sub.Solve(r)
  if not MAKE[r.why] then return nil end
  local n = #stack
  local ok, S, why = pcall(solve, r)
  if ok then return S, why end
  for i = #stack, n + 1, -1 do stack[i] = nil end -- (an error is no way, and leaves no key behind)
  DR:Error("plan sub-goal", S)
  return nil
end

-- Is there a way for reason r of a quest's way (PlanDerive's who.sub); it marks one without: "no way known"
function Sub.Has(r)
  if not MAKE[r.why] or r.over then return false end
  local S, why = Sub.Solve(r)
  if S then return true end
  r.noway = why or true
  return false
end

---------------------------------------------------------------- what an entry of a code needs
-- The key or attunement run e needs and you lack. added: the router put the run there itself. A dungeon's key opens it for the whole
-- group, so a line of a plan is taken at its word; a raid's attunement is each player's own. soft: the run stands without it
function Sub.RunNeed(e, added)
  local d = PC.Dungeon(e.name or e.key)
  local m = d and _G.DingRushDungeons.maps and _G.DingRushDungeons.maps[d.key]
  local k = m and m.key
  if not k or k.part or PC.ShutRaid(e.name or e.key) then return nil end -- (part: for a wing or a room of it)
  local must = m.kind == "raid" and k.word == "Attunement"
  if not (must or added) or PC.WithYou(k.item) > 0 or (PC.Fetch.InBank(k.item) or 0) > 0 then return nil end
  local r = { why = "key", state = "waits", item = k.item, name = k.name, place = m.name, quests = k.q, soft = not must or nil,
    text = "needs " .. tostring(k.name) }
  for _, x in ipairs(not must and (key(r) or NONE).steps or NONE) do -- (the Scarlet Key lies behind that very door: in the run itself)
    if x.t == "dungeon" and (PC.Dungeon(x.name) or NONE).key == d.key then return nil end
  end
  return r
end

local function dungeonKey(e) return PC.Def(e).key or tostring(e.name):lower() end

local lined, of = nil, nil
-- The run of a built-in plan that quest q is done in ({ name, needs }): for work the quest data does not place (7761, 7848) or puts in
-- another wing (6569), and for the raids
local function builtIn(q)
  if of ~= DR.AttunePlans then
    lined, of = {}, DR.AttunePlans
    for _, l in ipairs({ of or NONE, DR.RaidPlans or NONE }) do
      for _, p in ipairs(l) do
        for _, e in ipairs(p.v and p.v.steps or NONE) do -- (a raid not open has no steps)
          for _, x in ipairs(e.t == "dungeon" and PC.RunQuests(e) or NONE) do
            x = tonumber(x)
            if not lined[x] then
              lined[x] = { name = e.name, needs = {} }
              for _, n in ipairs(e.needs or NONE) do if tonumber(n.q) == x then table.insert(lined[x].needs, n) end end
            end
          end
        end
      end
    end
  end
  return lined[q]
end

-- The dungeon quest q's work is in, when it is still to do there -> its row, and a built-in plan's line when only that says so.
-- x: q's task, when it is known where the work is
local function workIn(q, x)
  if turnedIn(q) or Nav._.objectivesDone(q) or DR.Goto.NoWork(q) then return nil end
  local b = builtIn(q)
  if b then return PC.Dungeon(b.name), b end
  local d = Runs.DungeonOf(q)
  return d and not (x and hasPos(x) and not x.nospot) and d or nil
end

-- The run that gives the item quest q starts from (7490, 7495: the Head of Onyxia), when a built-in plan has it and you have not
local function startIn(q)
  local b = not (inLog(q) or turnedIn(q)) and builtIn(q)
  for _, n in ipairs(b and b.needs or NONE) do
    if n.item and PC.Starts(q, tonumber(n.item)) then return PC.WithYou(n.item) == 0 and PC.Dungeon(b.name) or nil, b end
  end
  return nil
end
Sub.StartIn = startIn

-- What entry e needs that is no quest: reasons of "Why not". own: PC.OwnQuests; steps: its code's, whose runs are named there
function Sub.Needs(e, own, steps, added)
  local out, named = {}, {}
  for _, x in ipairs(steps) do if x.t == "dungeon" then named[dungeonKey(x)] = true end end
  local function way(q, all)
    if inLog(q) or turnedIn(q) then
      if not (all and inLog(q)) then return end
    end
    local w = D.Way(q, own)
    if w.state == "shut" then out[#out + 1] = w.reason return end
    for _, r in ipairs(w.needs) do out[#out + 1] = r end
    local function run(x)
      local d = workIn(x) or startIn(x)
      if d and not named[d.key] then
        named[d.key] = true
        out[#out + 1] = Sub.RunNeed({ name = d.name, key = d.key }, true)
      end
    end
    for _, r in ipairs(w.quests) do run(r.q) end
    if all then run(q) end
  end
  local q = PC.QUEST[e.t] and tonumber(e.q)
  if q then way(q, e.t == "quest" or e.t == "objective")
  elseif e.t == "dungeon" then
    out[#out + 1] = Sub.RunNeed(e, added)
    for _, x in ipairs(PC.RunQuests(e) or NONE) do way(tonumber(x)) end
  end
  return out
end

-- What reason r's sub-goal opens, in words
local function opens(r)
  if r.why == "key" then return tostring(r.place) end
  return r.q and tostring(Nav.QuestName(r.q) or "quest " .. r.q) or nil -- (none: the seller or the recipe of a plan's item)
end

-- Is sub-goal s the very item payload v is for (#1586: the run to a key may lie behind its own door)
local function itself(s, v) return s.item ~= nil and type(v.goal) == "table" and v.goal.t == "item" and tonumber(v.goal.item) == s.item end

-- The sub-goals of a code as PC.Look's `subGoals` (#1584): { { name, opens, sec, unknown, key } }, each once, one that another needs
-- behind it; sec is its own time. skip[i]: entry i is done. goes: the
-- way of an item goal (PlanWays) whose steps these are: the router's own, not an author's
function Sub.List(v, own, skip, goes)
  local out, seen = {}, {}
  local function add(s, r)
    if seen[s.key] or itself(s, v) then return end
    seen[s.key] = true
    out[#out + 1] = { key = s.key, name = s.name, opens = opens(r), sec = s.sec, unknown = s.unknown }
    for _, x in ipairs(s.subs) do add(x, x.need) end
  end
  for i, e in ipairs(v.steps) do
    for _, r in ipairs(not (skip[i] or PC.Hint(e)) and Sub.Needs(e, own, v.steps, goes) or NONE) do
      local s = r.state ~= "shut" and Sub.Solve(r)
      if s then add(s, r) end
    end
  end
  local s = goes and goes.need and Sub.Solve(goes.need)
  if s then add(s, goes.need) end
  return out
end

-- The steps of a goal that is a standing or a skill, for a code with no step; nil: no way
function Sub.GoalSteps(g)
  local r
  if g.t == "rep" then r = { why = "standing", faction = tonumber(g.faction), need = DR.Rep.FLOOR[tonumber(g.standing)] }
  elseif g.t == "skill" and not g.cap then
    r = { why = "skill", skill = g.prof == "Riding" and RIDING or nil, need = tonumber(g.rank) }
    for line, name in pairs(DR.Live._.PROF_LINE) do if name == g.prof then r.skill = line end end
  end
  if not (r and r.need and (r.faction or r.skill)) then return nil end
  local S = Sub.Solve(r)
  return S and S.v.steps or nil
end

---------------------------------------------------------------- in the pool
local ran = {} -- [dungeon key] = { [q] = true }: quests of the runs added this session, so that run 2 stays 2 when run 1 is over (#1338)

-- Does sub-goal a need b, on any way
local function reaches(a, b, seen)
  if a == b then return true end
  seen = seen or {}
  if seen[a] then return false end
  seen[a] = true
  for s in pairs(a.before) do if reaches(s, b, seen) then return true end end
  return false
end

-- After what the plans' lines and the quests before them gave (PlanDeriveGame's Expand): the runs the added work is in, and the
-- sub-goals of all of it, as lines of the plan that needs them. put, line, way: Expand's own. Fills P.subs and P.subGoals (PC.SubGoals' shape, by plan)
function Sub.Expand(P, lines, put, line, way)
  local by, seen, asked = {}, {}, {}
  P.subs, P.subGoals = {}, {}
  local function goal(x) return x.sub and by[x.sub] end
  local function place(S, r, l, feed, of) -- of: the sub-goal the need is in itself
    if itself(S, Pool.Plan(P, l.pid).v) then return end
    local s = by[S.key]
    if s and of and reaches(s, of) then return end -- (a ring: the key of the run it lies in)
    if not s then
      s = { key = S.key, item = S.item, why = S.why, name = S.name, goal = S.goal, sec = S.sec, total = S.total, unknown = S.unknown, feeds = {}, steps = {}, v = S.v, before = {} }
      by[S.key], P.subs[#P.subs + 1] = s, s
      local list = P.subGoals[l.pid] or {}
      P.subGoals[l.pid], list[#list + 1] = list, { key = S.key, name = S.name, opens = opens(r), sec = S.sec, unknown = S.unknown }
      local own = PC.OwnQuests(S.v.steps)
      for i, e in ipairs(S.v.steps) do
        if not (PC.Hint(e) or PC.Done(e, nil, S.v)) then
          if e.t == "dungeon" then
            local seq = { { line = l.line } }
            s.steps[i] = seq
            lines[#lines + 1] = { pid = l.pid, line = l.line, e = e, lead = {}, seq = seq, at = 1, sub = s }
          else
            s.steps[i] = {}
            for _, a in ipairs(PC.Defs(e, own)) do
              local k = Pool.Key(a)
              local new = not P.byKey[k]
              put(k, a, l)
              if new and P.byKey[k] then P.byKey[k].sub = s.key end
              s.steps[i][#s.steps[i] + 1] = { pk = k }
            end
            local q = PC.QUEST[e.t] and tonumber(e.q)
            if q and not (inLog(q) or turnedIn(q)) then way(q) end
          end
        end
      end
    end
    s.feeds[#s.feeds + 1] = feed
    if of then of.before[s] = true end
  end
  local function lineOf(q) -- the line and the task a quest's needs belong to
    for _, t in ipairs({ "ACCEPT:", "TURNIN:" }) do
      local x = P.byKey[t .. q]
      if x then return { pid = x.plans[1], line = x.lines[x.plans[1]][1] }, goal(x) end
    end
    for _, l in ipairs(lines) do
      for _, w in ipairs(PC.RunQuests(l.e) or NONE) do if tonumber(w) == q then return l, l.sub end end
    end
  end
  local function works() -- the runs no line names
    local named = {}
    for _, l in ipairs(lines) do local k = dungeonKey(l.e); named[k] = named[k] or l end
    for i = 1, #P.tasks do
      local x = P.tasks[i]
      local d, b = nil, nil
      if x.type == "COMPLETE" and not asked[x.pk] then d, b = workIn(x.q, x)
      elseif x.type == "ACCEPT" and not asked[x.pk] then d, b = startIn(x.q) end
      local pid
      for _, p in ipairs(d and x.plans or NONE) do if PC.Routed(Pool.Plan(P, p).v) then pid = pid or p end end -- (an exported route names its own)
      if pid then
        asked[x.pk] = true
        local l = named[d.key]
        if not l then
          ran[d.key] = ran[d.key] or {}
          local done = {}
          for q in pairs(ran[d.key]) do if turnedIn(q) then done[#done + 1] = q end end
          sort(done)
          l = { pid = pid, line = x.lines[pid][1], e = { t = "dungeon", name = d.name, key = d.key, quests = done }, lead = {}, seq = { { line = x.lines[pid][1] } }, at = 1, added = x.q, sub = goal(x) }
          lines[#lines + 1], named[d.key] = l, l
        end
        if l.added then l.e.quests[#l.e.quests + 1] = x.q; ran[d.key][x.q] = true end
        for _, n in ipairs(l.added and b and b.needs or NONE) do
          l.e.needs = l.e.needs or {}
          table.insert(l.e.needs, n)
        end
      end
    end
  end
  for _, p in ipairs(P.plans) do -- (#1581: what the last step of an item's way asks for: its seller's standing, its recipe's skill)
    local r = not P.stops[p.pid] and p.goes and p.goes.need
    local S = r and not p.done[#p.v.steps] and Sub.Solve(r)
    if S then place(S, r, { pid = p.pid, line = #p.v.steps }, { pid = p.pid, line = #p.v.steps }) end
  end
  local at = 1
  repeat
    local n, m = #lines, #P.tasks
    works()
    while at <= #lines do
      local l = lines[at]
      if l.sub or l.added then line(l) end
      local r = Sub.RunNeed(l.e, l.added or l.sub or Pool.Plan(P, l.pid).goes)
      local S = r and Sub.Solve(r)
      if S then place(S, r, l, { seq = l.seq }, l.sub) end
      at = at + 1
    end
    local qs = {}
    for q in pairs(P.ways) do if not seen[q] then seen[q] = true; qs[#qs + 1] = q end end
    sort(qs)
    for _, q in ipairs(qs) do
      for _, r in ipairs(P.ways[q].state ~= "shut" and P.ways[q].needs or NONE) do
        local S, l, of = Sub.Solve(r), lineOf(r.q)
        if S and l then place(S, r, l, { q = r.q }, of) end
      end
    end
  until n == #lines and m == #P.tasks and #qs == 0
end

-- The edges of the sub-goals: each step after those its maker puts before it, and all before the task they are for. A climb or a skill
-- is likely(): a part of it that can't be had does not shut the task
function Sub.Edges(P, alias, must, likely)
  local function keys(seq)
    local out = {}
    for _, s in ipairs(seq or NONE) do
      for _, k in ipairs({ s.pk or false, s.more or false }) do if k then out[#out + 1] = alias[k] or k end end
    end
    return out
  end
  for _, s in ipairs(P.subs) do
    local put = s.why == "key" and must or likely
    local feeds = {}
    for _, f in ipairs(s.feeds) do
      for _, x in ipairs(f.pid and P.tasks or NONE) do
        for _, i in ipairs(not x.sub and x.lines[f.pid] or NONE) do if i == f.line then feeds[#feeds + 1] = x.pk end end
      end
      for _, k in ipairs(f.pid and NONE or f.seq and keys(f.seq) or { P.byKey["ACCEPT:" .. f.q] and "ACCEPT:" .. f.q or alias["COMPLETE:" .. f.q] }) do feeds[#feeds + 1] = k end
    end
    for i, e in ipairs(s.v.steps) do
      for _, k in ipairs(keys(s.steps[i])) do
        for _, j in ipairs(type(e.after) == "table" and e.after or NONE) do for _, b in ipairs(keys(s.steps[tonumber(j)])) do put(b, k) end end
        for _, t in ipairs(feeds) do put(k, t) end
        local x = P.byKey[k]
        if x and x.type == "DUNGEON" and not x.sub then x.sub = s.key end
      end
    end
  end
end

---------------------------------------------------------------- what you see
-- Has a sub-goal of pool P become needless, or is there a new one: the route is to be made anew
function Sub.Moved(P)
  for _, s in ipairs(P.subs) do if PC.GoalMet(s.goal) or s.item and PC.WithYou(s.item) > 0 then return true end end
  for q, w in pairs(P.ways) do
    if not (inLog(q) or turnedIn(q)) then
      local now = D.Way(q, P.own)
      if #now.needs ~= #w.needs then return true end
    end
  end
  return false
end

-- A key came into your bags some other way
local due
DR:On("BAG_UPDATE_DELAYED", function()
  local P = not due and Pool.On() and Pool.Get()
  for _, s in ipairs(P and P.subs or NONE) do
    if s.item and PC.WithYou(s.item) > 0 then
      due = true
      C_Timer.After(1, DR.Safe("plan sub-goals", function() due = nil; Pool.Shut.Look() end))
      return
    end
  end
end)
