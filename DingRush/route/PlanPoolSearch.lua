-- The task pool, part 5 (#1231): the order's search on stops: the order in hand first, the leveling router's beam
-- (Search.Stage), then a large-neighbourhood repair, in slices, never in combat. Pool.Order answers at once with the order
-- in hand; a faster one goes in when it is found. Shapes: docs/PLANPOOL.md "The search".
local _, DR = ...
local Nav, PC, Pool = DR.Nav, DR.PlanCode, DR.PlanPool
local Cost, K = Pool.Cost, Pool.K
local S5 = {}
Pool.Search = S5

local tostring, type, pairs, ipairs, pcall = tostring, type, pairs, ipairs, pcall
local concat, remove, insert, sort = table.concat, table.remove, table.insert, table.sort
local max, min = math.max, math.min
local hasPos, flag = Nav._.hasPos, Nav._.flag
local NONE = {}
local RANK = { ACCEPT = 1, TURNIN = 3 }

local function clock() return debugprofilestop and debugprofilestop() or 0 end
local function run()
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  return type(R) == "table" and type(R.code) == "table" and R or nil
end

---------------------------------------------------------------- the problem
-- A goal's identity from one install to the next
local function keyOf(d) return d.pk or Pool.Key(d) end
S5.Key = keyOf

-- list, the goals, as nodes { d, i, key, at, w, bind, pre = { [node] = true } } in S (Cost.State): S.nodes (placed),
-- S.loose (no place; their pre is handed on). pre[i] = { [j] = true }: i waits for j. R: the run record
local function problem(list, pre, from, to, R)
  local S = Cost.State(from)
  S.exit, S.R, S.st = Cost.Spot(S, to), R, R and Pool.State()
  S.nodes, S.loose, S.all, S.direct = {}, {}, {}, pre
  local level, rides = Nav.MyLevel(), {}
  for i, d in ipairs(list) do
    if d.type == "DUNGEON" then
      for _, q in ipairs(d.quests or NONE) do rides[q] = i end
      for _, m in ipairs(d.needs or NONE) do for _, w in ipairs(m.who or { m }) do if w.q then rides[w.q] = i end end end
    end
  end
  for i, d in ipairs(list) do
    local r = d.type == "COMPLETE" and rides[d.q] -- (an objective the run does: done there, no way of its own)
    if r then
      pre[i] = pre[i] or {}
      if r < i then pre[i][r] = true end
    end
    local n = { d = d, i = i, key = keyOf(d), at = Cost.Spot(S, r and list[r] or d), w = r and 0 or Cost.Work(d, level), pre = {},
      bind = d.type == "BIND" and tostring(d.at or d.name or "") or nil }
    S.all[i] = n
    local t = n.at and S.nodes or S.loose
    t[#t + 1] = n
  end
  for i, n in ipairs(S.all) do
    local stack, seen = { i }, {}
    while #stack > 0 do
      for j in pairs(pre[remove(stack)] or NONE) do
        local p = S.all[j]
        if p and p.at then n.pre[p] = true
        elseif p and not seen[j] then seen[j] = true; stack[#stack + 1] = j end
      end
    end
  end
  return S
end

-- A request's tasks, each with after. S.own: a plan has a bind or Hearthstone line of its own
local function ofTasks(req)
  local at, pre, own = {}, {}, false
  for i, x in ipairs(req.tasks) do
    at[x.pk], own = i, own or x.type == "BIND"
    for _, h in ipairs(x.lead or NONE) do own = own or h.type == "HEARTH" end
  end
  for i, x in ipairs(req.tasks) do
    pre[i] = {}
    for k in pairs(x.after or NONE) do if at[k] then pre[i][at[k]] = true end end
  end
  local S = problem(req.tasks, pre, req.from, req.to, run())
  S.own = own
  return S
end

-- Has line every node, each after what it waits for
local function lawful(S, line)
  local done, n = {}, 0
  for _, el in ipairs(line) do
    for p in pairs(el.pre) do if not done[p] then return false end end
    if not done[el] then done[el] = true; n = n + 1 end
  end
  return n == #S.nodes and n == #line
end
S5.Lawful = lawful

---------------------------------------------------------------- moves on a line
-- Put node v into line where it costs the least walking, after what it waits for and before what waits for it
local function place(S, line, v)
  local lo, hi, leg = 0, #line, Cost.Leg
  for k = #line, 1, -1 do
    local el = line[k]
    if lo == 0 and v.pre[el] then lo = k end
    if el.pre[v] then hi = k - 1 end
  end
  local prev = lo > 0 and line[lo].at or S.from
  local best, bc
  for g = lo, max(lo, hi) do -- the gap after line[g]
    if g > lo then prev = line[g].at end
    local nxt = S.exit
    if line[g + 1] then nxt = line[g + 1].at end
    local add = leg(S, prev, v.at) + (nxt and leg(S, v.at, nxt) - leg(S, prev, nxt) or 0)
    if not bc or add < bc - 0.01 then best, bc = g, add end
  end
  insert(line, best + 1, v)
end

-- Finish the stop: a task at a place the line is at, ready by then, is done on that visit when that costs nothing
local function settle(S, line)
  local sec, yd, done, k = Cost.Play(S, line), DR.Search.K.STOP_YD, {}, 1
  while k <= #line do
    local a = line[k]
    done[a] = true
    local last = k
    for j = k + 1, #line do
      local v = line[j]
      if v.at == a.at or (v.at.map == a.at.map and (Nav.PointDistance(v.at, a.at) or 1e9) <= yd) then
        local ok = true
        for p in pairs(v.pre) do if not done[p] then ok = false break end end
        if ok and j == last + 1 then last, done[v] = j, true
        elseif ok then
          remove(line, j)
          insert(line, last + 1, v)
          local s = Cost.Play(S, line)
          if s <= sec + 0.5 then sec, last, done[v] = s, last + 1, true
          else
            remove(line, last + 1)
            insert(line, j, v)
          end
          if S.step then S.step() end
        end
      end
    end
    k = last + 1
  end
  return line, sec
end
S5.Settle = settle

---------------------------------------------------------------- the searches
-- The leveling router's beam over the stops -> a line, or nil. Its Hearthstone is the stage search's own move.
local function beam(S)
  local items, by = {}, {}
  for i, n in ipairs(S.nodes) do
    by[n] = { s = n.d, node = n, rank = RANK[n.d.type] or 2, pos = n.at, w = n.w, x = 0, waitFor = {} }
    items[i] = by[n]
  end
  for _, n in ipairs(S.nodes) do
    local w = by[n].waitFor
    for p in pairs(n.pre) do w[#w + 1] = by[p] end
    sort(w, function(a, b) return a.node.i < b.node.i end)
  end
  if S.bind then
    items[#items + 1] = { s = { type = "HEARTH" }, move = "hearth", opt = true, w = S.cast, pen = S.gain, x = 0, cd = S.cd,
      after = S.hAt > 0 and S.hAt or nil }
  end
  local ctx = { from = S.from, level = Nav.MyLevel(), xpLeft = math.huge, exitTo = S.exit, tc = S.tc, bind = S.bind }
  local seq = DR.Search.Stage(items, ctx, { travel = function(a, b) return Cost.Leg(S, a, b) end, PD = Nav.PointDistance,
    pause = S.step })
  local line = {}
  for _, it in ipairs(seq) do if it.node then line[#line + 1] = it.node end end
  return line
end

-- Large-neighbourhood repair of line (sec): take out a run of stops, or the stops round one, and put each back where it is
-- cheapest; the best line is kept. A fixed random stream (seed): the same pool gives the same order.
local function repair(S, line, sec, seed)
  seed = seed or 7919
  local function rnd(n) seed = (seed * 16807) % 2147483647; return seed % n + 1 end
  local best, bs, cur, cs = line, sec, line, sec
  local t0 = S.spent or 0
  local f = S.fresh and K.LNS_FIRST or 1 -- (#1383: the first order is the one that stays, #1232: it is looked for longer)
  local tries, most = K.LNS_TRIES * f, S.fresh and K.LNS_FIRST_STOPS or K.LNS_STOPS
  for try = 1, #line > 2 and tries or 0 do
    if (S.spent or 0) - t0 > K.LNS_MS * f then break end
    local stops = {} -- the runs of cur at one spot
    for _, el in ipairs(cur) do
      local s = stops[#stops]
      if s and s.at == el.at then s[#s + 1] = el else stops[#stops + 1] = { at = el.at, el } end
    end
    if #stops < 2 then break end
    local n, out = min(rnd(most), #stops - 1), {}
    if try % 2 == 0 then
      local a = rnd(#stops - n + 1)
      for k = a, a + n - 1 do for _, el in ipairs(stops[k]) do out[el] = true end end
    else
      local c, near = stops[rnd(#stops)], {}
      for k, s in ipairs(stops) do near[k] = { s = s, k = k, d = Cost.Leg(S, c.at, s.at) } end
      sort(near, function(a, b) if a.d ~= b.d then return a.d < b.d end return a.k < b.k end)
      for k = 1, n do for _, el in ipairs(near[k].s) do out[el] = true end end
    end
    local new, back = {}, {}
    for _, el in ipairs(cur) do if out[el] then back[#back + 1] = el else new[#new + 1] = el end end
    for _, el in ipairs(back) do place(S, new, el) end
    local s = Cost.Play(S, new)
    if s < cs * (1 + K.LNS_WORSE * (1 - try / tries)) and lawful(S, new) then
      cur, cs = new, s
      if s < bs - 0.01 then best, bs = new, s end
    end
    if S.step then S.step() end
  end
  return best
end

-- Move one stop at a time to where the line plays fastest, until none pays (#1338: the repair places by the walk alone, so
-- a stop that is best in front of a Hearthstone's use is not put there) -> line, sec
local function shift(S, line, sec)
  local t0, again = S.spent or 0, #line > 2
  while again do
    again = false
    local a = 1
    while a <= #line do
      local b = a
      while line[b + 1] and line[b + 1].at == line[a].at do b = b + 1 end
      local rest, best, bs, lo, hi = {}, nil, sec - 0.5, 0, nil -- lo, hi: the first and last gap its rules allow
      for k, el in ipairs(line) do
        if k < a or k > b then
          rest[#rest + 1] = el
          for j = a, b do
            if line[j].pre[el] then lo = #rest elseif el.pre[line[j]] then hi = hi or #rest - 1 end
          end
        end
      end
      for g = lo, hi or #rest do -- the gap after rest[g], never inside a stop
        if g ~= a - 1 and not (g > 0 and rest[g + 1] and rest[g].at == rest[g + 1].at) then
          local new = {}
          for k = 1, g do new[k] = rest[k] end
          for k = a, b do new[#new + 1] = line[k] end
          for k = g + 1, #rest do new[#new + 1] = rest[k] end
          local s = Cost.Play(S, new)
          if s < bs then best, bs = new, s end
          if S.step then S.step() end
          if (S.spent or 0) - t0 > K.LNS_MS * (S.fresh and K.LNS_FIRST or 1) then return best or line, best and bs or sec end
        end
      end
      if best then line, sec, again = best, bs, true end
      a = b + 1
    end
  end
  return line, sec
end
S5.Shift = shift

-- The first draft (S.first) as a line
local function firstLine(S)
  local line, by = {}, {}
  for _, n in ipairs(S.all) do by[n.d] = n end
  for _, d in ipairs(S.first) do local n = by[d]; if n and n.at then line[#line + 1] = n end end
  return line
end

-- line's seconds with the binds that pay in it (#1335: a line can win on foot and lose to one with a bind) -> sec, and the
-- line with them
local function price(S, line, sec)
  sec = sec or Cost.Play(S, line)
  if not Pool.Moves.Pays(S) then return sec, line end
  local with, s = Pool.Moves.Binds(S, line, sec)
  return s, with
end
S5.Price = price

-- Once more from the best line, with other tries: the binds in it move with the rest and are left out of the answer
local function again(S, with)
  local nodes, all, out = S.nodes, {}, {}
  for _, el in ipairs(with) do all[#all + 1] = el end
  S.nodes = all
  local new = repair(S, with, Cost.Play(S, with), 104729)
  new = shift(S, new, Cost.Play(S, new))
  S.nodes = nodes
  for _, el in ipairs(new) do if not el.inn then out[#out + 1] = el end end
  return out
end

-- The best line from the one in hand -> line, sec: never slower than line, both with the binds that pay (S5.Price)
function S5.Best(S, line)
  local best, bs, with = line, nil, nil
  bs, with = price(S, line)
  local seen, foot, fs = {}, line, Cost.Play(S, line) -- foot: the best with no bind of ours, what the repair starts from
  local function try(l)
    local copy, s = {}, nil
    for k, el in ipairs(l or NONE) do copy[k] = el end
    if not lawful(S, copy) then return end
    copy, s = settle(S, copy)
    if s < fs - 0.01 then foot, fs = copy, s end
    local sig = {}
    for k, el in ipairs(copy) do sig[k] = el.i end
    sig = concat(sig, ",")
    if seen[sig] then return end
    seen[sig] = true
    local p, w = price(S, copy, s)
    if p < bs - 0.01 then best, bs, with = copy, p, w end
  end
  try(line)
  try(beam(S))
  try(repair(S, foot, fs))
  if lawful(S, S.nodes) then try(repair(S, S.nodes, Cost.Play(S, S.nodes))) end -- (from the plans' written order too)
  if S.first then try(firstLine(S)) end -- (the draft from where you stand)
  try((shift(S, foot, fs)))
  try(again(S, with))
  return Pool.Hold.Hold(S, line, best, bs)
end

---------------------------------------------------------------- the order in hand
-- The first draft as a line
local function seed(S, req)
  S.first = Pool.FirstOrder(req)
  return Pool.Hold.Stops(S, firstLine(S))
end

-- line in its order, each node held back until what it waits for is in (a rule that is new since: a run waits for a group)
local function legal(line)
  local out, done, left = {}, {}, #line
  while left > 0 do
    local n = 0
    for _, el in ipairs(line) do
      if not done[el] then
        local ok = true
        for p in pairs(el.pre) do if not done[p] then ok = false break end end
        if ok then out[#out + 1], done[el], n = el, true, n + 1; break end
      end
    end
    if n == 0 then return nil end -- (a loop)
    left = left - 1
  end
  return out
end

-- The plans an order was made for: a set ticked anew starts from a fresh draft
local function plansOf(S)
  local t = {}
  for i, p in ipairs(S.st and S.st.plans or NONE) do t[i] = tostring(p.pid) end
  return concat(t, "|")
end

-- The order in hand on the goals of now: what is done left out, what is new put in where it costs the least
local function handed(S)
  local h = type(S.st) == "table" and S.st.hand
  local keys = type(h) == "table" and not h.draft and h.plans == plansOf(S) and h.keys
  if type(keys) ~= "table" then return nil end
  local by, line, used = {}, {}, {}
  for _, n in ipairs(S.nodes) do by[n.key] = n end
  for _, k in ipairs(keys) do
    local n = by[k]
    if n and not used[n] then line[#line + 1] = n; used[n] = true end
  end
  if #line == 0 then return nil end
  for _, n in ipairs(S.nodes) do if not used[n] then place(S, line, n) end end
  return Pool.Hold.Front(S, Pool.Hold.Stops(S, legal(line)))
end

-- line with the tasks with no place in it
local function full(S, line)
  local list = {}
  for k, el in ipairs(line) do list[k] = el end
  return Pool.Loose(list, S.loose, function(n) return n.d end, function(y, x) return (S.direct[y.i] or NONE)[x.i] end)
end

local function keysOf(line)
  local t = {}
  for k, el in ipairs(line) do t[k] = el.key end
  return t
end
-- draft: not searched yet
local function keep(S, line, draft)
  if type(S.st) ~= "table" then return end
  local h = S.st.hand
  S.st.hand = { keys = keysOf(line), plans = plansOf(S), draft = draft or nil, moves = type(h) == "table" and h.moves or nil }
end

---------------------------------------------------------------- the job
local job, doneSig -- job = { co, S, sig, line, fresh }; doneSig: the pool searched last

-- Is a new order (sec) taken over the one in hand (was)? fresh: the pool has just started. The rules: PlanPoolHold.lua (#1232)
function S5.Adopt(was, sec, fresh) return Pool.Hold.Pays(was, sec, fresh) end

local function fighting() return flag(UnitAffectingCombat) or (InCombatLockdown and InCombatLockdown()) or false end
local function busy()
  return fighting() or flag(UnitOnTaxi) or flag(UnitIsDeadOrGhost) or (IsInInstance and IsInInstance()) or PC.Adapt.busy
end

local function finish(j)
  if job ~= j then return end
  local S = j.S
  if run() ~= S.R then job = nil return end -- (another plan runs by now)
  if busy() then C_Timer.After(2, function() finish(j) end) return end
  job, doneSig = nil, j.sig
  if type(S.st) == "table" and type(S.st.hand) == "table" then S.st.hand.draft = nil end
  local new = j.best ~= j.line
  if not new and Pool.Hold.OnLeg(S, j.line) then return end -- (no travel move goes in or out on the way)
  if new then keep(S, j.best) end
  local h, was = type(S.st) == "table" and S.st.hand, nil
  if not h then return end
  was, h.moves = Pool.Moves.Sig(h.moves), j.moves
  if not new and was == Pool.Moves.Sig(j.moves) then return end
  PC.Adapt.busy = true
  local ok, err = pcall(DR.Only.Install, "a faster order")
  PC.Adapt.busy = nil
  if not ok then DR:Error("pool order", err) else Pool.Hold.Switched() end
end

local function tick()
  local j = job
  if not j or j.best then return end
  if fighting() then C_Timer.After(1, tick) return end
  j.t0 = clock()
  local ok, err = coroutine.resume(j.co)
  local ms = clock() - j.t0
  j.slices, j.ms, j.worst = j.slices + 1, j.ms + ms, max(j.worst, ms)
  if not ok then job, doneSig = nil, j.sig; DR:Error("pool order", err) return end
  if not j.best then C_Timer.After(0, tick) return end
  S5.stats = { slices = j.slices, ms = j.ms, worst = j.worst, was = j.was, sec = j.sec, tasks = #j.S.nodes }
  finish(j)
end

-- Search on from line, the order that is in now, in the frames after this one
local function start(S, line, fresh)
  local t = {}
  for k, n in ipairs(S.all) do
    local w = 0
    for _ in pairs(n.pre) do w = w + 1 end
    t[k] = n.key .. ">" .. w
  end
  sort(t)
  local sig = concat(t, "|") .. "|" .. tostring(S.bindName) .. (S.hAt <= 0 and "r" or "c") .. tostring(S.from and S.from.map)
  if not S.R or (not fresh and sig == doneSig) then job = nil return end
  if job and job.sig == sig and job.S.R == S.R then return end
  local j = { S = S, sig = sig, line = line, fresh = fresh, slices = 0, ms = 0, worst = 0 }
  S.fresh = fresh
  -- a pause: ends the slice when its time is up -> true when it did (the stage search reads its clock again then)
  S.step = function()
    local now = clock() - j.t0
    S.spent = j.ms + now
    if now < K.SLICE_MS then return false end
    coroutine.yield()
    return true
  end
  S.pause = S.step
  j.co = coroutine.create(function()
    j.was = price(S, line)
    local best, sec = S5.Best(S, line)
    if concat(keysOf(best), "|") == concat(keysOf(line), "|") or not S5.Adopt(j.was, sec, fresh) then best, sec = line, j.was end
    j.moves = Pool.Moves.Find(S, best, S.own)
    j.sec, j.best = sec, best
  end)
  local waiting = job and not job.best -- (its timer runs on, with this job)
  job = j
  if not waiting then C_Timer.After(0, tick) end
end
function S5.Running() return job ~= nil end
-- Search on from the order in hand for req, the goals still to do; what runs stays in until a better one is found (#1232)
function S5.Look(req)
  if K.ON == 0 then return end
  local S = ofTasks(req)
  local line = handed(S)
  if not line or #line == 0 or not lawful(S, line) then return end
  S.first = Pool.FirstOrder(req)
  doneSig = nil -- (the same goals, but you stand elsewhere)
  start(S, line, false)
end

-- The order the route takes. req: tasks (each with after) from req.from (nil: where you stand) to near req.to. -> the
-- tasks in order, at once: the order in hand
function Pool.Order(req)
  Pool.Moves.now = nil
  Pool.Hold.Asked(req)
  if K.ON == 0 then return Pool.FirstOrder(req) end
  local S = ofTasks(req)
  if #S.nodes == 0 then return req.tasks end
  if S.st then Pool.Moves.Fold(S.st) end
  local draft = seed(S, req)
  if not lawful(S, draft) then return S.first end -- (the plans' own rules make a loop: the draft as it is)
  local line = handed(S)
  local fresh, out = line == nil, {}
  line = line or draft -- (the search tries the draft from where you stand too: it has to beat the order in hand, #1232)
  for k, n in ipairs(full(S, line)) do out[k] = n.d end
  keep(S, line, fresh)
  start(S, line, fresh)
  Pool.Moves.now = Pool.Moves.Steps(S, line)
  return out
end
