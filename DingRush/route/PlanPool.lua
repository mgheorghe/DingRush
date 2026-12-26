-- The task pool of the active plans (#1230): every plan's lines as tasks, the same task once whoever asks for it, counts
-- added, each task after what the game's facts put before it. Shapes: docs/PLANPOOL.md. The dungeon runs:
-- PlanPoolDungeon.lua; the run record, what is done and the end of a plan: PlanPoolRun.lua.
local _, DR = ...
local Nav, PC, Pool = DR.Nav, DR.PlanCode, DR.PlanPool
local Runs = Pool.Runs

local format, tonumber, tostring, type, next, pairs, ipairs = string.format, tonumber, tostring, type, next, pairs, ipairs
local min = math.min
local hasPos, itemCount, turnedIn, inLog = Nav._.hasPos, Nav._.itemCount, Nav._.turnedIn, Nav._.inLog
local NONE = {}
local QUESTY = { ACCEPT = true, COMPLETE = true, TURNIN = true }
Pool.QUESTY = QUESTY

local function list(v) return type(v) == "table" and v or NONE end

-- A route step's identity: two steps with the same one are the same task
function Pool.Key(a)
  local t = tostring(a.type)
  if a.pk then return a.pk end
  if QUESTY[t] and a.q then return t .. ":" .. tostring(a.q) end
  if a.till then return format("%s:%s:%s", t, tostring(a.item or a.npc or a.name), tostring(PC.GoalText(a.till))) end -- #1239
  if (t == "BUY" or t == "CRAFT") and a.item then return t .. ":" .. tostring(a.item) end
  if type(a.get) == "table" and a.get[1] then return "GET:" .. tostring(a.get[1]) end
  if t == "GRIND" and a.level then return "GRIND:" .. tostring(a.level) end
  if t == "TRAIN" and (a.npc or a.prof) then return format("TRAIN:%s:%s", tostring(a.prof), tostring(a.npc)) end
  local at = hasPos(a) and format("%s:%.1f:%.1f", tostring(a.map), a.x, a.y) or ""
  return format("%s:%s:%s", t, tostring(a.name or a.at or ""), at)
end

local function satisfied(a)
  local probe = {}
  for k, v in pairs(a) do probe[k] = v end
  return Nav:Satisfied(probe, false, nil) and true or false
end

local function plan(P, pid) for _, p in ipairs(P.plans) do if p.pid == pid then return p end end end

-- Task key wanted by line i of plan p; made from a when it is new. -> the task
local function wanted(P, key, a, p, i)
  local x = P.byKey[key]
  if not x then
    x = a
    x.pk, x.plans, x.lines, x.after = key, {}, {}, {}
    P.byKey[key] = x
    P.tasks[#P.tasks + 1] = x
  elseif not hasPos(x) and hasPos(a) then x.map, x.x, x.y, x.npc = a.map, a.x, a.y, a.npc or x.npc end
  if a.hint and not x.hint then x.hint = a.hint end
  local l = x.lines[p.pid]
  if not l then l = {}; x.lines[p.pid] = l; x.plans[#x.plans + 1] = p.pid end
  if l[#l] ~= i then l[#l + 1] = i end
  return x
end

-- BUY and CRAFT: the count is what each plan wants, plus what is held for the lines done already
local function count(P, x)
  local n = 0
  for _, k in pairs(x.want) do n = n + k end
  local held = min(tonumber(P.held[x.pk]) or 0, tonumber(itemCount(x.item)) or 0)
  P.held[x.pk] = held > 0 and held or nil
  n = n + held
  local e = {}
  for k, v in pairs(x.entry) do e[k] = v end
  e.n = n
  local d = PC.Def(e)
  x.count, x.name, x.note = d.count, d.name, d.note
  if x.get then x.getN = n end
end

-- The plans' open lines as raw tasks. seqs[k]: plan k's tasks in line order, { pk, line, hold }; runs: the dungeon lines
local function gather(P, skip)
  local seqs, lines, own = {}, {}, {}
  for _, p in ipairs(P.plans) do PC.OwnQuests(p.v.steps, own) end
  for k, p in ipairs(P.plans) do
    local seq, lead = {}, {}
    seqs[k] = seq
    local steps = PC.GoalMet(p.v.goal) and NONE or p.v.steps -- (a goal reached ends the plan's tasks)
    for i, e in ipairs(steps) do
      local hint = PC.Hint(e)
      local mark = e.milestone == true or e.milestone == 1 or (e.t == "dungeon" and not PC.RunQuests(e))
      if p.done[i] then lead = {}
      elseif hint then
        for _, a in ipairs(PC.Defs(e)) do a.pcHint = hint; lead[#lead + 1] = a end
      elseif e.t == "dungeon" then
        lines[#lines + 1] = { pid = p.pid, line = i, e = e, lead = lead, seq = seq, at = #seq + 1 }
        seq[#seq + 1] = { line = i, hold = mark }
        lead = {}
      else
        for _, a in ipairs(PC.Defs(e, own)) do
          local key = Pool.Key(a)
          if not skip[key] then
            a.sec = e.sec
            local x = wanted(P, key, a, p, i)
            if (a.type == "BUY" or a.type == "CRAFT") and a.item and not a.till then
              x.want, x.entry = x.want or {}, x.entry or e
              x.want[p.pid] = (x.want[p.pid] or 0) + (tonumber(e.n) or 1)
            end
            if #lead > 0 and not x.lead then x.lead, lead = lead, {} end
            seq[#seq + 1] = { pk = key, line = i, hold = mark }
          end
        end
        lead = {}
      end
    end
    if #lead > 0 then P.tails[#P.tails + 1] = lead end
  end
  return seqs, lines
end

-- The dungeon runs as tasks; an objective done in one of them rides in it. alias: that objective's key -> the run's
local function runs(P, lines, skip)
  local extra, named, alias = {}, {}, {}
  for _, l in ipairs(lines) do
    local d = PC.Def(l.e)
    named[d.key or tostring(d.name):lower()] = true
  end
  if #lines > 0 then
    for _, x in ipairs(P.tasks) do
      local e = x.type == "COMPLETE" and not satisfied(x) and Runs.DungeonOf(x.q)
      if e and named[e.key] then
        extra[e.key] = extra[e.key] or {}
        for _, pid in ipairs(x.plans) do extra[e.key][#extra[e.key] + 1] = { q = x.q, pid = pid, line = x.lines[pid][1] } end
      end
    end
  end
  local out = Runs.Build(lines, extra)
  local first = {}
  for _, a in ipairs(out) do
    for _, q in ipairs(a.wants) do alias["COMPLETE:" .. q] = a.pk end
    first[a.pk] = a
    if not skip[a.pk] then
      a.after = {}
      P.byKey[a.pk] = a
      P.tasks[#P.tasks + 1] = a
    end
  end
  for _, l in ipairs(lines) do
    for _, a in ipairs(out) do
      local mine
      for _, i in ipairs(a.lines[l.pid] or NONE) do if i == l.line then mine = true end end
      if mine then
        if not l.seq[l.at].pk then l.seq[l.at].pk = a.pk else l.seq[l.at].more = a.pk end
        if #l.lead > 0 and not a.lead then a.lead = l.lead end
      end
    end
  end
  return alias
end

-- Drop what is done: a task the game calls done; a buy, craft or place then marks its lines done for good
local function sweep(P, alias)
  local kept = {}
  for _, x in ipairs(P.tasks) do
    if x.want then count(P, x) end
    if alias[x.pk] or satisfied(x) then
      P.byKey[x.pk] = nil
      if not alias[x.pk] and not QUESTY[x.type] and x.type ~= "DUNGEON" then Pool.LineDone(P, x) end
    else kept[#kept + 1] = x end
  end
  P.tasks = kept
end

-- Task x is done: no line of a plan asks for it again (P: a pool or its record)
function Pool.LineDone(P, x)
  for pid, lines in pairs(x.lines) do
    local p = plan(P, pid)
    for _, i in ipairs(p and lines or NONE) do -- (a dungeon line that names quests is done with them)
      local e = p.v.steps[i]
      if not (e and e.t == "dungeon" and PC.RunQuests(e)) then p.done[i] = true end
    end
  end
  for _, n in pairs(x.want or NONE) do P.held[x.pk] = (P.held[x.pk] or 0) + n end
end

-- What a craft uses: item made -> { [item] = n }, from your recipe books
local function reagents(item)
  for _, book in pairs(type(DingRushLog) == "table" and list(DingRushLog.recipes) or NONE) do
    for _, r in pairs(type(book) == "table" and list(book.recipes) or NONE) do
      if type(r) == "table" and r.product == item and type(r.reagents) == "table" then return r.reagents end
    end
  end
  return NONE
end

-- The edges the game's facts give: put(before, after), both keys
local function facts(P, seqs, alias, put)
  local function has(t, q) local k = t .. ":" .. tostring(q); return P.byKey[k] and k or alias[k] end
  local grinds, level = {}, tonumber(Nav.MyLevel()) or 0
  for _, x in ipairs(P.tasks) do if x.type == "GRIND" and tonumber(x.level) then grinds[#grinds + 1] = x end end
  table.sort(grinds, function(a, b) return a.level < b.level end)
  for i = 2, #grinds do put(grinds[i - 1].pk, grinds[i].pk) end
  local D = DR.Data and DR.Data.Quests and DR.Data.Quests()
  for _, x in ipairs(P.tasks) do
    local t, q, k = x.type, x.q, x.pk
    if t == "COMPLETE" then put(has("ACCEPT", q), k)
    elseif t == "TURNIN" then
      put(has("ACCEPT", q), k)
      put(has("COMPLETE", q), k)
    elseif t == "ACCEPT" then
      local pr = Nav.Prereqs(q)
      for _, p in ipairs(pr and pr.all or NONE) do put(has("TURNIN", p), k) end
      local any, open = nil, false
      for _, p in ipairs(pr and pr.any or NONE) do
        if turnedIn(p) then open = true end
        any = any or has("TURNIN", p)
      end
      if not open then put(any, k) end
      local ok, need = pcall(function() return tonumber(D and D.Get and D.Get(q, "requiredLevel")) end)
      for _, g in ipairs(ok and need and need > level and grinds or NONE) do
        if g.level >= need then put(g.pk, k) break end
      end
    elseif t == "DUNGEON" then
      for _, w in ipairs(x.wants or NONE) do
        if not inLog(w) then
          if Runs.TakenOutside(w, P.plans) then put(has("ACCEPT", w), k) else put(k, has("ACCEPT", w)) end
        end
      end
      for _, dq in ipairs(Runs.DoorQuests(x.entry)) do put(has("TURNIN", dq), k) end
      if x.run > 1 then
        for r = 1, x.run - 1 do
          local b = (k:gsub("#%d+$", "#" .. r))
          put(P.byKey[b] and b, k)
        end
      end
    elseif t == "CRAFT" and x.item then
      for it in pairs(reagents(x.item)) do put(has("BUY", it), k); put(has("CRAFT", it), k) end
      for _, y in ipairs(P.tasks) do if y.type == "TRAIN" and y.prof and y.prof == x.prof then put(y.pk, k) end end
    end
    if q and (t == "COMPLETE" or t == "TURNIN") then
      for _, it in ipairs(Runs.Asks(q).items) do put(has("BUY", it), k); put(has("CRAFT", it), k) end
    end
  end
  for _, seq in ipairs(seqs) do -- (one line's own steps: the chain before a quest, an item before its use)
    local last, line
    for _, s in ipairs(seq) do
      local k = s.pk and (alias[s.pk] or s.pk)
      if k and P.byKey[k] then
        if last and line == s.line and not s.more then put(last, k) end
        last, line = k, s.line
      end
    end
  end
end

-- The edges a plan's own rules give, inside that plan: a held line after all before it, all after it later; a code
-- marked "given" holds every line
local function rules(P, seqs, alias, put)
  for n, seq in ipairs(seqs) do
    local given = P.plans[n].v.order == "given"
    local since, hold, i = {}, nil, 1
    while i <= #seq do
      local line, group = seq[i].line, {}
      local held = given or seq[i].hold
      while seq[i] and seq[i].line == line do
        for _, k in ipairs({ seq[i].pk or false, seq[i].more or false }) do
          k = k and (alias[k] or k)
          if k and P.byKey[k] then group[#group + 1] = k end
        end
        i = i + 1
      end
      for _, k in ipairs(group) do
        for _, h in ipairs(hold or NONE) do put(h, k) end
        if held then for _, b in ipairs(since) do put(b, k) end end
      end
      if held and #group > 0 then since, hold = {}, group
      else for _, k in ipairs(group) do since[#since + 1] = k end end
    end
  end
end

-- Would a before b close a loop: is b already before a
local function loops(P, a, b)
  local stack, seen = { a }, { [a] = true }
  while #stack > 0 do
    local k = table.remove(stack)
    if k == b then return true end
    for p in pairs(P.byKey[k].after) do
      if not seen[p] then seen[p] = true; stack[#stack + 1] = p end
    end
  end
  return false
end

-- P.tasks in an order that keeps after: the lowest rank first, a rank being the task's place in the plan that wants it
-- soonest, so that every plan is in front. -> the tasks, and false when after holds a loop
local function sorted(P)
  local rank, nth = {}, {}
  for _, x in ipairs(P.tasks) do
    for _, pid in ipairs(x.plans) do
      local at = x.lines[pid][1]
      nth[pid] = nth[pid] or {}
      nth[pid][#nth[pid] + 1] = { x = x, at = at, i = #nth[pid] }
    end
  end
  for _, t in pairs(nth) do
    table.sort(t, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.i < b.i end)
    for i, r in ipairs(t) do rank[r.x] = min(rank[r.x] or i, i) end
  end
  local out, wait, before, ready, whole = {}, {}, {}, {}, true
  for _, x in ipairs(P.tasks) do
    local n = 0
    for k in pairs(x.after) do
      if P.byKey[k] then n = n + 1; before[k] = before[k] or {}; before[k][#before[k] + 1] = x end
    end
    wait[x] = n
    if n == 0 then ready[#ready + 1] = x end
  end
  local placed = {}
  while #out < #P.tasks do
    if #ready == 0 then -- (a loop: the first task of it)
      local first
      for _, x in ipairs(P.tasks) do if not placed[x] and (not first or rank[x] < rank[first]) then first = x end end
      ready[1], whole = first, false
    end
    local b = 1
    for i = 2, #ready do if rank[ready[i]] < rank[ready[b]] then b = i end end
    local x = table.remove(ready, b)
    placed[x] = true
    out[#out + 1] = x
    for _, y in ipairs(before[x.pk] or NONE) do
      wait[y] = wait[y] - 1
      if wait[y] == 0 and not placed[y] then ready[#ready + 1] = y end
    end
  end
  return out, whole
end

-- Put the edges fn gives into the pool: all at once, and only when that closes a loop one by one, without those that would
local function edges(P, fn)
  local new = {}
  fn(function(a, b)
    if a and b and a ~= b and P.byKey[a] and P.byKey[b] and not P.byKey[b].after[a] then
      P.byKey[b].after[a] = true
      new[#new + 1] = { a, b }
    end
  end)
  local out, whole = sorted(P)
  if whole then return out end
  for _, e in ipairs(new) do P.byKey[e[2]].after[e[1]] = nil end
  for _, e in ipairs(new) do if not loops(P, e[1], e[2]) then P.byKey[e[2]].after[e[1]] = true end end
  return (sorted(P))
end

-- The pool of plan records { pid, name, v, done }. held, skip: the run record's (docs/PLANPOOL.md). -> { plans, tasks
-- (an order that keeps after, every plan in front), byKey, held, tails (the hints after a plan's last task) }
function Pool.Build(plans, held, skip)
  local P = { plans = plans, tasks = {}, byKey = {}, held = held or {}, tails = {} }
  skip = skip or NONE
  for _, p in ipairs(plans) do p.done = p.done or {} end
  local seqs, lines = gather(P, skip)
  local alias = runs(P, lines, skip)
  sweep(P, alias)
  edges(P, function(put) facts(P, seqs, alias, put) end)
  P.tasks = edges(P, function(put) rules(P, seqs, alias, put) end)
  return P
end

-- An order's first draft, nearest stop first, then 2-opt and or-opt; Pool.Order (route/PlanPoolSearch.lua, #1231) goes on
-- from it. req: as there. -> the tasks or defs in order
function Pool.FirstOrder(req)
  if not req.tasks then return PC.Adapt.Order(req.R, req.defs, req.nextPt) end
  local placed, at, floating = {}, {}, {}
  for _, x in ipairs(req.tasks) do
    if hasPos(x) then placed[#placed + 1] = x; at[x.pk] = #placed else floating[x.pk] = x end
  end
  local preds = {}
  for i, x in ipairs(placed) do -- (a task with no place hands on what it waits for)
    local p, stack, seen = {}, { x }, {}
    while #stack > 0 do
      for k in pairs(table.remove(stack).after) do
        if at[k] then p[at[k]] = true elseif floating[k] and not seen[k] then seen[k] = true; stack[#stack + 1] = floating[k] end
      end
    end
    preds[i] = p
  end
  local out = {}
  for _, i in ipairs(DR.Only.OrderDefs(placed, preds, req.from)) do out[#out + 1] = placed[i] end
  for k = #req.tasks, 1, -1 do -- (it goes right in front of the first task that needs it, else last)
    local x = req.tasks[k]
    if floating[x.pk] then
      local to = #out + 1
      for j, y in ipairs(out) do if y.after[x.pk] then to = j break end end
      table.insert(out, to, x)
    end
  end
  return out
end

-- The names of the plans a task or a route step is for, in list order ("for Onyxia attunement")
function Pool.For(x)
  local out, P = {}, Pool.Get and Pool.Get()
  for _, pid in ipairs(P and (type(x) == "table" and x.plans or next(P.plans) and { P.plans[1].pid }) or NONE) do
    local p = plan(P, pid)
    if p then out[#out + 1] = p.name end
  end
  return out
end
Pool.Plan = plan
