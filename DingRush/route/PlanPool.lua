-- The task pool of the active plans (#1230): every plan's lines as tasks, the same task once whoever asks for it, counts
-- added, each task after what the game's facts put before it. Shapes: docs/PLANPOOL.md. The dungeon runs:
-- PlanPoolDungeon.lua; the run record, what is done and the end of a plan: PlanPoolRun.lua.
local _, DR = ...
local Nav, PC, Pool = DR.Nav, DR.PlanCode, DR.PlanPool
local Runs = Pool.Runs

local format, tonumber, tostring, type, next, pairs, ipairs = string.format, tonumber, tostring, type, next, pairs, ipairs
local min, max = math.min, math.max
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
  if a.want and PC.Fetch.Got({ t = a.type:lower(), item = a.item, n = a.count }) then return true end -- (had in this run, #1336)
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
  if x ~= a and a.bring then Pool.Items.Merge(x, a.bring) end -- #1336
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
  n = min(n + held, P.most[x.pk] or n + held) -- (#1373: a quest two plans hand in takes its items once)
  local e = {}
  for k, v in pairs(x.entry) do e[k] = v end
  e.n = n
  local d = PC.Def(e)
  x.count, x.name, x.note = d.count, d.name, d.note
  if x.get then x.getN = n end
end

-- The one of a line's defs its own seconds (sec) are for: the quest's objective, else its hand-in, else the last
local function timed(e, defs)
  local best = defs[#defs]
  for _, a in ipairs(PC.QUEST[e.t] and defs or NONE) do
    if a.q == tonumber(e.q) and (a.type == "COMPLETE" or a.type == "TURNIN" and best.type ~= "COMPLETE") then best = a end
  end
  return best
end

-- The plans' open lines as raw tasks. seqs[k]: plan k's tasks in line order, { pk, line }; runs: the dungeon lines
local function gather(P, skip)
  local seqs, lines, own = {}, {}, {}
  for _, p in ipairs(P.plans) do PC.OwnQuests(p.v.steps, own) end
  local shares = Pool.Items.Shares(P) -- #1373
  for k, p in ipairs(P.plans) do
    local seq, lead = {}, {}
    local again = not PC.Routed(p.v) and {} or nil -- (#1338: an exported route goes to a place, shop or run as often as it says)
    local function nth(key) if again then again[key] = (again[key] or 0) + 1; return again[key] end end
    seqs[k] = seq
    if #p.v.steps == 0 and p.v.goal and not P.stops[p.pid] and not PC.GoalMet(p.v.goal) then P.stops[p.pid] = { why = PC.NoWay(p.v.goal) } end -- #1582
    local steps = (PC.GoalMet(p.v.goal) or P.stops[p.pid]) and NONE or p.v.steps -- (a goal reached, or a plan that can't go on #1577: no tasks)
    for i, e in ipairs(steps) do
      local hint = PC.Hint(e)
      if p.done[i] then
        lead = {}
        if e.t == "dungeon" then nth("DUNGEON:" .. tostring(PC.Def(e).key)) end -- (the next run of it is still the second)
      elseif hint then
        for _, a in ipairs(PC.Defs(e)) do a.pcHint = hint; lead[#lead + 1] = a end
      elseif e.t == "dungeon" then
        lines[#lines + 1] = { pid = p.pid, line = i, e = e, lead = lead, seq = seq, at = #seq + 1, turn = nth("DUNGEON:" .. tostring(PC.Def(e).key)) }
        seq[#seq + 1] = { line = i }
        lead = {}
      else
        local defs = PC.Defs(e, own)
        for _, a in ipairs(defs) do
          local key = Pool.Key(a)
          local n = not QUESTY[a.type] and nth(key) or 1
          if n > 1 then key = key .. "#" .. n end
          if not skip[key] then
            a.sec = a == timed(e, defs) and e.sec or nil
            local x = wanted(P, key, a, p, i)
            if (a.type == "BUY" or a.type == "CRAFT") and a.item and not a.till then
              x.want, x.entry = x.want or {}, x.entry or e
              x.want[p.pid] = (x.want[p.pid] or 0) + (tonumber(e.n) or 1)
              local s = shares[p.pid .. key]
              if s then x.want[p.pid] = min(x.want[p.pid], s.n) end
              x.takes = Pool.Items.Takes(x, s)
            end
            if #lead > 0 and not x.lead then x.lead, lead = lead, {} end
            seq[#seq + 1] = { pk = key, line = i }
          end
        end
        lead = {}
      end
    end
    if #lead > 0 then P.tails[#P.tails + 1] = lead end
  end
  DR.PlanDerive.Expand(P, lines, own, function(key, a, l) -- #1579
    if not skip[key] then wanted(P, key, a, plan(P, l.pid), l.line) end
  end)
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
      -- (work the data places outside is no work of the run, whatever zone the quest is filed under: #1338)
      local e = x.type == "COMPLETE" and (x.nospot or not hasPos(x)) and Runs.DungeonOf(x.q)
      if e and named[e.key] then
        extra[e.key] = extra[e.key] or {}
        for _, pid in ipairs(x.plans) do extra[e.key][#extra[e.key] + 1] = { q = x.q, pid = pid, line = x.lines[pid][1], over = satisfied(x) or nil } end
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
        if l.e.bring and l.seq[l.at].pk == a.pk then Pool.Items.Attach(l.e, { a }) end -- #1336
      end
    end
  end
  return alias
end

-- The next line from i on (d: 1 or -1) that is a step, no hint
local function beside(steps, i, d)
  i = i + d
  while steps[i] and PC.Hint(steps[i]) do i = i + d end
  return i
end

-- Standing at place task x does not end it while a step its author puts before it is open (#1338)
local function early(P, x)
  if x.type ~= "RUN" or x.till or x.fetch or x.get then return false end
  for pid, lines in pairs(x.lines) do
    local p = plan(P, pid)
    local steps = p.v.steps
    local function open(j) local e = steps[j]; return e and not PC.Hint(e) and not p.done[j] and not PC.Adapt.EntryDone(e, p.v) end
    for _, i in ipairs(lines) do
      if not PC.Routed(p.v) then for j = 1, i - 1 do if open(j) then return true end end end
      for _, j in ipairs(list(steps[i].after)) do if open(tonumber(j)) then return true end end
      if PC.Marked(steps[i]) and open(beside(steps, i, -1)) then return true end
    end
  end
  return false
end

-- Drop what is done: a task the game calls done; a buy, craft or place then marks its lines done for good
local function sweep(P, alias)
  local kept = {}
  for _, x in ipairs(P.tasks) do
    if x.want then count(P, x) end
    if alias[x.pk] or satisfied(x) and not early(P, x) then
      P.byKey[x.pk] = nil
      local r = x.bring and P.byKey[alias[x.pk] or ""]
      if r and not satisfied(x) then Pool.Items.Merge(r, x.bring) end -- (#1336: the run does it, the run needs it)
      if not alias[x.pk] and not QUESTY[x.type] and x.type ~= "DUNGEON" then Pool.LineDone(P, x) end
    else kept[#kept + 1] = x end
  end
  P.tasks = kept
end

-- Task x is done: no line of a plan asks for it again (P: a pool or its record)
function Pool.LineDone(P, x)
  if x.need then return end -- (#1336: made for a need, no line of its own)
  for pid, lines in pairs(x.lines) do
    local p = plan(P, pid)
    for _, i in ipairs(p and lines or NONE) do -- (a quest line, or a dungeon line that names quests, is done with them)
      local e = p.v.steps[i]
      if not (e and (PC.QUEST[e.t] or e.t == "dungeon" and PC.RunQuests(e))) then p.done[i] = true end
    end
  end
  for _, n in pairs(x.want or NONE) do P.held[x.pk] = (P.held[x.pk] or 0) + n end
end

-- What a craft uses: item made -> { [item] = n }, from your recipe books
function Pool.Reagents(item)
  for _, book in pairs(type(DingRushLog) == "table" and list(DingRushLog.recipes) or NONE) do
    for _, r in pairs(type(book) == "table" and list(book.recipes) or NONE) do
      if type(r) == "table" and r.product == item and type(r.reagents) == "table" then return r.reagents end
    end
  end
  return NONE
end

-- The items a task brings: bought, made, taken out of the bank, dropped in the run (for no quest: one a quest wants is
-- that quest's run), or what its end tests
local function brings(x)
  local out = {}
  local function add(it) if tonumber(it) then out[tonumber(it)] = true end end
  if x.type == "BUY" or x.type == "CRAFT" then add(x.item) end
  for _, it in ipairs(list(x.fetch)) do add(it.item) end
  for _, m in ipairs(x.type == "DUNGEON" and list(x.needs) or NONE) do
    local asked = tonumber(m.q)
    for _, w in ipairs(list(m.who)) do asked = asked or tonumber(w.q) end
    if not asked then add(m.item) end
  end
  local t = list(x.till)
  for _, g in ipairs(t.t == "all" and list(t.of) or { t }) do if g.t == "item" then add(g.item) end end
  return out
end

-- A task that raises something to a value: what it raises and the value (grind to 40 before grind to 45, #1335)
local function rung(x)
  local t = list(x.till)
  if t.t == "skill" and not t.cap then return "skill:" .. tostring(t.prof), tonumber(t.rank) end
  if t.t == "rep" then return "rep:" .. tostring(t.faction), tonumber(t.standing) end
  if x.type == "GRIND" then return "level", tonumber(x.level or t.t == "level" and t.level) end
end

-- The lookups the edges share. has(t, q): the task of that stage, or the run that does it; ended(q, fn): fn on what ends
-- quest q; a quest no task ends hands on what comes before it
local function lookups(P, alias)
  local function has(t, q) local k = t .. ":" .. tostring(q); return P.byKey[k] and k or alias[k] end
  local function ended(q, fn, seen)
    if seen[q] or turnedIn(q) then return false end
    seen[q] = true
    local k = has("TURNIN", q) or has("COMPLETE", q)
    if k then fn(k) return true end
    local pr, got = Nav.Prereqs(q), false
    for _, p in ipairs(pr and pr.all or NONE) do got = ended(p, fn, seen) or got end
    local any = pr and pr.any or NONE
    for _, p in ipairs(any) do if turnedIn(p) then return got end end
    for _, p in ipairs(any) do if ended(p, fn, seen) then return true end end
    return got
  end
  return has, ended
end

-- The edges the game's facts give: put(before, after), both keys. What a step needs, and nothing else (#1335)
local function facts(P, seqs, alias, put)
  local has, ended = lookups(P, alias)
  local rungs, gives, level = {}, {}, tonumber(Nav.MyLevel()) or 0
  for _, x in ipairs(P.tasks) do
    local what, v = rung(x)
    if v then
      rungs[what] = rungs[what] or {}
      table.insert(rungs[what], { pk = x.pk, v = v })
    end
    for it in pairs(brings(x)) do
      gives[it] = gives[it] or {}
      table.insert(gives[it], x.pk)
    end
  end
  for _, r in pairs(rungs) do
    table.sort(r, function(a, b) if a.v ~= b.v then return a.v < b.v end return a.pk < b.pk end)
    for i = 2, #r do if r[i].v > r[i - 1].v then put(r[i - 1].pk, r[i].pk) end end
  end
  local grinds = rungs.level or NONE
  local D = DR.Data and DR.Data.Quests and DR.Data.Quests()
  local function opens(q)
    local ok, need = pcall(function() return tonumber(D and D.Get and D.Get(q, "requiredLevel")) end)
    return ok and need or 0
  end
  local function reach(need, k) -- (the first grind that gets there, else the last)
    if need <= level then return end
    for i, g in ipairs(grinds) do if g.v >= need or i == #grinds then put(g.pk, k) break end end
  end
  local function item(it, k) for _, b in ipairs(gives[it] or NONE) do put(b, k) end end
  for _, x in ipairs(P.tasks) do
    local t, q, k = x.type, x.q, x.pk
    if t == "COMPLETE" then put(has("ACCEPT", q), k)
    elseif t == "TURNIN" then
      put(has("ACCEPT", q), k)
      put(has("COMPLETE", q), k)
    elseif t == "ACCEPT" then
      local pr = Nav.Prereqs(q)
      for _, p in ipairs(pr and pr.all or NONE) do ended(p, function(b) put(b, k) end, { [q] = true }) end
      local open = false
      for _, p in ipairs(pr and pr.any or NONE) do open = open or turnedIn(p) end
      for _, p in ipairs(open and NONE or pr and pr.any or NONE) do
        if not (P.ways[p] and P.ways[p].state == "shut") and ended(p, function(b) put(b, k) end, { [q] = true }) then break end -- (#1580)
      end
      reach(opens(q), k)
    elseif t == "DUNGEON" then
      local own, need = {}, 0
      for _, w in ipairs(x.wants or NONE) do own[w] = true end
      for _, w in ipairs(x.wants or NONE) do
        if not inLog(w) then
          if Runs.TakenOutside(w, P.plans) then put(has("ACCEPT", w), k) else put(k, has("ACCEPT", w)) end
          need = max(need, opens(w))
          local pr = Nav.Prereqs(w)
          for _, l in ipairs(pr and { pr.all or NONE, pr.any or NONE } or NONE) do
            for _, p in ipairs(l) do -- (what ends outside before a quest of this run; its own chain goes on inside)
              if not own[p] and ended(p, function(b) put(b, k) end, { [w] = true }) and l == pr.any then break end
            end
          end
        end
        put(k, has("COMPLETE", w))
        put(k, has("TURNIN", w))
        if not has("TURNIN", w) then for _, it in ipairs(Runs.Asks(w).items) do item(it, k) end end -- (handed in there)
      end
      reach(need, k)
      for _, dq in ipairs(Runs.DoorQuests(x.entry)) do put(has("TURNIN", dq), k) end
      if x.run > 1 then
        for r = 1, x.run - 1 do
          local b = (k:gsub("#%d+$", "#" .. r))
          put(P.byKey[b] and b, k)
        end
      end
    elseif t == "CRAFT" and x.item then for it in pairs(Pool.Reagents(x.item)) do item(it, k) end
    end
    for _, b in ipairs(list(x.bring)) do if b.item then item(b.item, k) end end -- #1336
    if x.need and x.item then -- (what the bank has first, the rest is bought or made)
      for _, y in ipairs(P.tasks) do if y.fetch and brings(y)[tonumber(x.item)] then put(y.pk, k) end end
    end
    if q and (t == "COMPLETE" or t == "TURNIN") then
      for _, it in ipairs(Runs.Asks(q).items) do item(it, k) end
    end
  end
  for n, seq in ipairs(seqs) do -- (one line's own steps: the chain before a quest, an item before its use)
    local last, line, first = nil, nil, {} -- first: the line that brought a task (a later quest names the chain again, #1338)
    for _, s in ipairs(seq) do
      local k = s.pk and (alias[s.pk] or s.pk)
      if k and P.byKey[k] and not first[k] then first[k] = s.line end
      if k and P.byKey[k] and first[k] == s.line and not P.byKey[k].need then
        if last and line == s.line and not s.more then put(last, k) end
        last, line = k, s.line
      end
    end
  end
end

-- The edges a plan's author gives, inside that plan (#1335): `after` (the numbers of the steps it waits for), a `!` line
-- between its two neighbours, and an exported route, which holds every line
local function rules(P, seqs, alias, put)
  for n, seq in ipairs(seqs) do
    local v, by, order = P.plans[n].v, {}, {}
    for _, s in ipairs(seq) do
      for _, k in ipairs({ s.pk or false, s.more or false }) do
        k = k and (alias[k] or k)
        if k and P.byKey[k] and not P.byKey[k].need then
          if not by[s.line] then by[s.line] = {}; order[#order + 1] = s.line end
          table.insert(by[s.line], k)
        end
      end
    end
    local function wait(a, b)
      for _, k in ipairs(by[a] or NONE) do for _, l in ipairs(by[b] or NONE) do put(k, l) end end
    end
    if not PC.Routed(v) then for i = 2, #order do wait(order[i - 1], order[i]) end
    else
      for _, i in ipairs(order) do
        for _, j in ipairs(list(v.steps[i].after)) do wait(tonumber(j), i) end
      end
      for i, e in ipairs(v.steps) do
        if PC.Marked(e) then
          wait(beside(v.steps, i, -1), i)
          wait(i, beside(v.steps, i, 1))
        end
      end
    end
  end
end

-- #1582: a listed step of a code with a goal is believed needed: before the goal's last task, which is its quest's
-- hand-in, or for an item the last step's tasks. It fixes no other order
local function needed(P, n, seq, alias, has, put)
  local v = P.plans[n].v
  local g = v.goal
  if not (g and (g.t == "quest" or g.t == "item") and PC.Routed(v)) then return end
  local last, ends = {}, g.t == "item" and PC.Time.Last(v)
  if g.t == "quest" then last[has("TURNIN", tonumber(g.q)) or false] = true end
  for _, s in ipairs(seq) do if s.line == ends and s.pk then last[alias[s.pk] or s.pk] = true end end
  last[false] = nil
  -- (only where it is not so already, and of a chain only its end: a spare edge changes what the search finds)
  local before, stack = {}, {}
  for l in pairs(last) do stack[#stack + 1] = l end
  while #stack > 0 do
    local x = P.byKey[table.remove(stack)]
    for k in pairs(x and x.after or {}) do if not before[k] then before[k] = true; stack[#stack + 1] = k end end
  end
  local open, mid = {}, {}
  for _, s in ipairs(seq) do
    local k = s.pk and (alias[s.pk] or s.pk)
    if k and not last[k] and not before[k] and P.byKey[k] and not P.byKey[k].need then open[#open + 1] = k end
  end
  for _, k in ipairs(open) do for a in pairs(P.byKey[k].after) do mid[a] = true end end
  for _, k in ipairs(open) do
    if not mid[k] then for l in pairs(last) do put(k, l) end end
  end
end

-- The edges that are only likely, put last so that the author's word or a fact wins: a trainer before the crafts of its
-- profession; a quest whose work the data puts in a run's dungeon; one a plan takes before and ends after a run that
-- names no quest
local function likely(P, seqs, alias, put)
  local has, run = lookups(P, alias), {}
  for n, seq in ipairs(seqs) do needed(P, n, seq, alias, has, put) end -- #1582
  for _, x in ipairs(P.tasks) do
    if x.type == "DUNGEON" and not run[x.key or ""] then run[x.key or ""] = x.pk end
    if x.type == "TRAIN" and x.prof then
      for _, y in ipairs(P.tasks) do if y.type == "CRAFT" and y.prof == x.prof then put(x.pk, y.pk) end end
    end
  end
  if not next(run) then return end
  for _, x in ipairs(P.tasks) do
    local q = x.q
    if (x.type == "ACCEPT" or x.type == "TURNIN") and not has("COMPLETE", q) and not satisfied({ type = "COMPLETE", q = q }) then
      local e = Runs.DungeonOf(q)
      local k = e and run[e.key]
      if k and x.type == "TURNIN" then put(k, x.pk)
      elseif k and Runs.TakenOutside(q, P.plans) then put(x.pk, k) end
    end
  end
  for n, seq in ipairs(seqs) do
    local taken = {}
    for i, s in ipairs(seq) do
      local x = s.pk and P.byKey[s.pk]
      if x and x.type == "ACCEPT" then taken[x.q] = x.pk
      elseif x and x.type == "DUNGEON" and not PC.RunQuests(P.plans[n].v.steps[s.line]) then
        for j = i + 1, #seq do
          local q = tostring(seq[j].pk):match("^TURNIN:(%d+)$")
          local a = q and taken[tonumber(q)]
          if a and not has("COMPLETE", q) then put(a, s.pk); put(s.pk, seq[j].pk) end
        end
      end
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
-- (an order that keeps after, every plan in front), byKey, held, tails (the hints after a plan's last task), stops, parts,
-- refused (PlanPoolShut.lua, #1577), gone, raids (#1580), ways, own (PlanDeriveGame.lua, #1579), way, waySign, goalWay (PlanWays.lua), subs, subGoals (PlanSub.lua, #1583) }. was: the pool a plan just stopped in
function Pool.Build(plans, held, skip, was)
  local P = { plans = plans, tasks = {}, byKey = {}, held = held or {}, tails = {}, most = {}, parts = {}, ways = {}, stops = was and was.stops or {},
    refused = was and was.refused or {}, gone = was and was.gone or {}, raids = was and was.raids or {},
    way = was and was.way or {}, waySign = was and was.waySign or {},
    goalWay = was and was.goalWay or {} }
  skip = skip or NONE
  for _, p in ipairs(plans) do p.done = p.done or {} end
  if not was then Pool.Ways.Fill(P) end -- #1581
  local seqs, lines = gather(P, skip)
  local alias = runs(P, lines, skip)
  sweep(P, alias)
  Pool.Items.Add(P, skip) -- #1336
  edges(P, function(put) rules(P, seqs, alias, put) end) -- (first: the author's word wins over a fact it contradicts)
  local needs = {} -- what a task can't do without: the facts, not the author's order
  edges(P, function(put)
    local function must(a, b)
      if a and b and a ~= b then needs[b] = needs[b] or {}; needs[b][a] = true end
      put(a, b)
    end
    facts(P, seqs, alias, must)
    DR.PlanSub.Edges(P, alias, must, put) -- #1583
  end)
  P.tasks = edges(P, function(put) likely(P, seqs, alias, put) end)
  if Pool.Shut.Apply(P, needs) then -- #1577
    Pool.Ways.Stopped(P)
    return Pool.Build(plans, held, skip, P)
  end
  return P
end

local function oneStop(a, b)
  if hasPos(a) and hasPos(b) then return a.map == b.map and a.x == b.x and a.y == b.y end
  return a.ah and b.ah and not hasPos(a) and not hasPos(b)
end

-- The items with no place go into the order out: right in front of the first that needs it, else of the next one its plan
-- names, else last; the auction house buys then join its first visit (#1335). def(v): v's task; needs(y, v)
function Pool.Loose(out, loose, def, needs)
  local free = {}
  for _, v in ipairs(loose) do free[v] = true end
  local function low(v) -- the place in out of the last one v waits for, through others with no place
    local lo, stack, seen = 0, { v }, { [v] = true }
    while #stack > 0 do
      local a = table.remove(stack)
      for j, y in ipairs(out) do if needs(a, y) then lo = max(lo, j) end end
      for _, y in ipairs(loose) do if not seen[y] and needs(a, y) then seen[y] = true; stack[#stack + 1] = y end end
    end
    return lo
  end
  for i = #loose, 1, -1 do
    local v, to = loose[i], nil
    for j, y in ipairs(out) do if needs(y, v) then to = j break end end
    if not to then
      local best
      for j, y in ipairs(out) do
        local l = Pool.Later(def(y), def(v))
        if l and (not best or l < best) then best, to = l, j end
      end
      to = max(to or #out + 1, low(v) + 1)
      while out[to] and out[to - 1] and oneStop(def(out[to - 1]), def(out[to])) do to = to + 1 end -- (never in the middle of a stop)
    end
    table.insert(out, to, v)
  end
  local at
  for j = 1, #out do
    if def(out[j]).ah then
      if not at then at = j
      elseif free[out[j]] and low(out[j]) <= at then
        at = at + 1
        table.insert(out, at, table.remove(out, j))
      end
    end
  end
  return out
end

-- How many lines after b a comes in a plan that wants both; nil when in none
function Pool.Later(a, b)
  local best
  for pid, l in pairs(b.lines or NONE) do
    local d = a.lines and a.lines[pid] and a.lines[pid][1] - l[1]
    if d and d > 0 and (not best or d < best) then best = d end
  end
  return best
end

-- An order's first draft, nearest stop first, then 2-opt and or-opt; Pool.Order (route/PlanPoolSearch.lua, #1231) goes on
-- from it. req: as there. -> the tasks in order
function Pool.FirstOrder(req)
  local placed, at, floating, loose = {}, {}, {}, {}
  for _, x in ipairs(req.tasks) do
    if hasPos(x) then placed[#placed + 1] = x; at[x.pk] = #placed else floating[x.pk], loose[#loose + 1] = x, x end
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
  for _, i in ipairs(DR.Only.OrderDefs(placed, preds, req.from, req.to)) do out[#out + 1] = placed[i] end
  return Pool.Loose(out, loose, function(x) return x end, function(y, x) return y.after[x.pk] end)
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
