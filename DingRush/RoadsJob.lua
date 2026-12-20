-- DingRush roads, part 2 (#203, split from Roads.lua): the roads job, the frames' road work made in slices.
local _, DR = ...
local Roads = DR.Roads
local C = Roads.C
local max, ipairs, pairs = math.max, ipairs, pairs

-- The roads job: what a frame asked for and is not worked out yet (road graph, travel graph, walks, legs, outlook) is made in
-- a coroutine of its own, one task at a time, C.JOB_MS of the game's clock a frame (C.JOB_BIG_MS for a graph), out of combat;
-- the live plan drives what it needs (J.Finish). A full queue drops the oldest; a task that raised is said once and dropped.
C.JOB_MS, C.JOB_BIG_MS, C.JOB_MAX, C.JOB_NEXT = 2, 4, 600, 0.01
do
  local J = { queue = {}, byKey = {}, n = 0, landed = 0, gen = 0, stats = { tasks = 0, runs = 0 } }
  Roads.JOB = J
  J.search = Roads.NewSearch()
  local running, create, resume, status, yield = coroutine.running, coroutine.create, coroutine.resume,
    coroutine.status, coroutine.yield
  local function ms() return debugprofilestop and debugprofilestop() or nil end
  -- #1008: in debug mode (DR.Perf.On) the job's counts, in DingRushLog.roadsJob: runs, ms and tasks by kind, drops, graph
  -- builds and why; /dr perf says them (J.Lines). Off, one check a run and a want.
  function J.Log()
    local P = DR.Perf
    if not (P and P.On and P.On()) or type(DingRushLog) ~= "table" then return nil end
    local s = DingRushLog.roadsJob
    if type(s) ~= "table" then
      s = { runs = 0, ms = 0, drops = 0, kinds = {}, builds = {}, at = time and time() or nil }
      DingRushLog.roadsJob = s
    end
    return s
  end
  local function kindOf(t)
    local k, kind = t.key, t.kind or "?"
    if type(k) == "string" then
      if k:sub(1, 4) == "you>" then return kind .. " you" end
      if k:sub(1, 2) == "t>" then return kind .. " grid" end
    end
    return kind
  end
  local function kindRow(s, t)
    local name = kindOf(t)
    local e = s.kinds[name]
    if type(e) ~= "table" then e = { want = 0, done = 0, ms = 0 }; s.kinds[name] = e end
    return e
  end
  -- the ms since the last charge go to the task t's kind
  local function charge(s, t)
    local now = ms()
    if t and now and J.mark then kindRow(s, t).ms = kindRow(s, t).ms + (now - J.mark) end
    J.mark = now
  end
  -- a graph made (what: "roads", "travel"), and why it was stale
  function J.Built(what, why)
    local s = J.Log()
    if not s then return end
    local b = s.builds[what]
    if type(b) ~= "table" then b = { n = 0, why = {} }; s.builds[what] = b end
    b.n = b.n + 1
    b.why[why or "?"] = (b.why[why or "?"] or 0) + 1
  end
  function J.Inside() return J.co ~= nil and running() == J.co end
  -- the job's pause: yields once its slice (J.budget ms of the game's clock since J.t0) is spent
  function J.pause()
    if not J.Inside() then return end
    local t = ms()
    if t and J.t0 and t - J.t0 >= (J.budget or C.JOB_MS) then
      if J.log then charge(J.log, J.cur) end
      yield()
    end
  end
  -- frame-side road work goes to the job: the game's clock and C_Timer are there and this is the main thread (not
  -- the live plan's coroutine, not a Craft job, not the roads job: there it is made where asked)
  function Roads.Async()
    if J.off or not (debugprofilestop and C_Timer and C_Timer.After) then return false end
    return DR.FrameSide() -- (#234: the window's refresh in slices is the frame's too)
  end
  local step
  function J.Kick()
    if not (C_Timer and C_Timer.After) then return end
    local now = GetTime and GetTime() or 0
    if J.queued and now - (J.kickT or -1e9) < 1 and now >= (J.kickT or 0) then return end -- (a lost step: again)
    J.queued, J.kickT = true, now
    C_Timer.After(0, step)
  end
  function J.Want(kind, key, a, b, fn)
    local t = J.byKey[key]
    if t then
      if a then t.a, t.b = a, b end -- (the newest start)
      return t
    end
    local s = J.Log()
    if J.n >= C.JOB_MAX then
      local old = table.remove(J.queue, 1)
      if old then J.byKey[old.key], J.n = nil, J.n - 1 end
      if s then s.drops = s.drops + 1 end
    end
    t = { kind = kind, key = key, a = a, b = b, fn = fn }
    if s then kindRow(s, t).want = kindRow(s, t).want + 1 end
    J.queue[#J.queue + 1], J.byKey[key], J.n = t, t, J.n + 1
    J.Kick()
    return t
  end
  function J.Pending(key) return J.byKey[key] ~= nil or (J.cur ~= nil and J.cur.key == key) end
  function J.Busy() return J.n > 0 or J.cur ~= nil end
  local function run()
    while true do
      local t = J.queue[1]
      if not t or (J.stop and not J.stop[t.key]) then return end
      table.remove(J.queue, 1)
      J.byKey[t.key], J.n = nil, J.n - 1
      J.cur = t
      -- (every task walks on the road graph: made here in slices first)
      if Roads:GraphStale() then Roads:BuildNow(J.pause) end
      if t.kind == "walk" then Roads.Walk(t.a, t.b, false, J.pause)
      elseif t.kind == "path" then Roads:Path(t.a, t.b, J.pause)
      elseif t.fn then t.fn(J.pause) end
      J.cur = nil
      if J.log then
        charge(J.log, t)
        kindRow(J.log, t).done = kindRow(J.log, t).done + 1
      end
      J.stats.tasks = J.stats.tasks + 1
      J.gen = J.gen + 1
      J.pause()
    end
  end
  -- one run of the job: budget ms of the game's clock
  function J.Run(budget)
    if not J.co then
      if J.n == 0 then return end
      J.co = create(run)
    end
    J.t0, J.budget = ms(), budget or C.JOB_MS
    J.stats.runs = J.stats.runs + 1
    local gen0 = J.gen
    local s = J.Log()
    J.log, J.mark = s, J.t0
    local ok, err = resume(J.co)
    if s then
      if J.cur then charge(s, J.cur) end
      local t1 = ms()
      s.runs, s.ms = s.runs + 1, s.ms + ((t1 and J.t0) and t1 - J.t0 or 0)
    end
    J.log = nil
    if not ok then
      DR:Error("roads job", err)
      J.co, J.cur = nil, nil
    elseif status(J.co) == "dead" then
      J.co = nil
    end
    if J.gen ~= gen0 then
      J.landed = J.landed + 1
      local M = DR.Map
      if M and M.Mark then M:Mark() end
      local MR = DR.MiniRoute
      if MR and MR.Mark then MR:Mark() end
    end
  end
  -- the live plan waits for keys: the job run in the plan's slices (budget(): the ms left of the slice; wait(): yields
  -- the plan's frame) until none is pending; the frame's own tasks stay queued behind them. -> true when they are in
  function J.Finish(keys, budget, wait)
    local want = {}
    for _, key in ipairs(keys) do want[key] = true end
    local function need()
      for _, key in ipairs(keys) do if J.Pending(key) then return true end end
      return false
    end
    local front, rest = {}, {}
    for _, t in ipairs(J.queue) do if want[t.key] then front[#front + 1] = t else rest[#rest + 1] = t end end
    for _, t in ipairs(rest) do front[#front + 1] = t end
    J.queue = front
    J.stop, J.stopCo = want, running()
    local k = 0
    while need() and k < 5000 do
      k = k + 1
      J.Run(max(0.5, budget()))
      if need() then wait() end
    end
    J.stop, J.stopCo = nil, nil
    return not need()
  end
  step = DR.Safe("roads job", function()
    J.queued = false
    if not J.Busy() then return end
    if InCombatLockdown and InCombatLockdown() then return end -- (PLAYER_REGEN_ENABLED goes on)
    local RP = DR.Replan
    local L = RP and RP.live
    -- #1011: a hold whose plan is gone (replaced mid-Finish) held every task for ever, the step kicking itself
    if J.stop and not (J.stopCo and L and L.co == J.stopCo and status(J.stopCo) == "suspended") then
      J.stop, J.stopCo = nil, nil
    end
    if L and L.co and L.sliceT == (GetTime and GetTime() or 0) then -- (the plan's frame)
      local s = J.Log()
      if s then s.waits = (s.waits or 0) + 1 end
      -- (#1011: a later frame, not After(0): a clock that has not moved ran this branch for ever)
      J.queued, J.kickT = true, GetTime and GetTime() or 0
      C_Timer.After(C.JOB_NEXT, step)
      return
    end
    local big = J.Pending("graph") or J.Pending("tngraph")
    J.Run(big and C.JOB_BIG_MS or C.JOB_MS)
    if J.Busy() then J.Kick() end
  end)
  DR:On("PLAYER_REGEN_ENABLED", function() if J.Busy() then J.Kick() end end)
  -- the lines /dr perf says after the timings: the job's counts, the kinds by ms
  function J.Lines()
    local s = type(DingRushLog) == "table" and DingRushLog.roadsJob
    if type(s) ~= "table" or (tonumber(s.runs) or 0) == 0 then return {} end
    local out = { string.format("roads job: %d runs, %.0f ms, %d waits for the plan, %d dropped (full queue)%s", s.runs,
      s.ms or 0, s.waits or 0, s.drops or 0, (s.at and date) and (" since " .. date("%d %b %H:%M", s.at)) or "") }
    local list = {}
    for name, e in pairs(type(s.kinds) == "table" and s.kinds or {}) do list[#list + 1] = { name, e } end
    table.sort(list, function(a, b) return (a[2].ms or 0) > (b[2].ms or 0) end)
    for _, x in ipairs(list) do
      local e = x[2]
      out[#out + 1] = string.format("roads job %s: %d queued, %d done, %.0f ms", x[1], e.want or 0, e.done or 0, e.ms or 0)
    end
    for what, b in pairs(type(s.builds) == "table" and s.builds or {}) do
      local why = {}
      for k, n in pairs(type(b.why) == "table" and b.why or {}) do why[#why + 1] = k .. " " .. n end
      table.sort(why)
      out[#out + 1] = string.format("roads job %s graph: %d built (%s)", what, b.n or 0, table.concat(why, ", "))
    end
    return out
  end
end
