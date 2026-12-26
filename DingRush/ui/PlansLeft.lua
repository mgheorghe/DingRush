-- PlansPage, part 1c (#1229): what is left of a plan: its stops, your own time (travel and quests, DR.PlanCode.Time's
-- prices) and its dungeon runs, whose group and run time are counted apart. For the page's rows, its head and /dr plans.
local _, DR = ...
local Plans = DR.Plans

local format, tostring, tonumber, type, ipairs, pairs, pcall = string.format, tostring, tonumber, type, ipairs, pairs, pcall
local floor, max = math.floor, math.max

local K = {
  MAX_STOPS = 40,  -- stops priced in one plan; a longer one shows its stops without a time (the page must not stall)
  KEEP_SEC = 60,  -- s: a plan's numbers are kept this long, or until a quest, your zone or your level changes
}
Plans.LEFT_K = K

function Plans.Minutes(sec)
  local m = max(1, floor((tonumber(sec) or 0) / 60 + 0.5))
  if m < 60 then return m .. " min" end
  return m % 60 == 0 and format("%d h", floor(m / 60)) or format("%d h %d min", floor(m / 60), m % 60)
end
local function runsText(n) return n .. (n == 1 and " run" or " runs") end

-- The steps of payload v not done yet, from entry `from` on: { stops, runs, sec (nil: not priced) }
function Plans.Count(v, from)
  local PC, N = DR.PlanCode, DR.Nav
  local seen, places, runs, sec = {}, {}, 0, 0
  local last
  local own = PC.OwnQuests(v.steps)
  for i = tonumber(from) or 1, #v.steps do
    local e = v.steps[i]
    for _, a in ipairs(PC.Hint(e) and {} or PC.Defs(e, own)) do
      local key = a.q and tostring(a.type) .. ":" .. tostring(a.q)
      local probe = {}
      for k, x in pairs(a) do probe[k] = x end
      if a.type ~= "NOTE" and not (key and seen[key]) and not N:Satisfied(probe, false, nil) then
        if key then seen[key] = true end
        local at = N._.hasPos(a) and format("%s:%.1f:%.1f", tostring(a.map), a.x, a.y) or last or "?"
        if at ~= last then places[#places + 1] = a; last = at end
        if a.type == "DUNGEON" then runs = runs + 1
        elseif not a.q then sec = sec + PC.Time.DoSec(e)
        elseif a.type == "COMPLETE" then sec = sec + PC.Time.DoSec({ t = "objective", sec = e.sec }) end
      end
    end
  end
  local out = { stops = #places, runs = runs }
  if #places > K.MAX_STOPS then return out end
  local m, x, y = DR.Pos()
  local here, first = m and x and y and { map = m, x = x, y = y } or nil, true
  for _, p in ipairs(places) do
    if N._.hasPos(p) then
      if here then
        local ok, s = pcall(DR.Only.LegSec, here, p, first)
        sec = sec + (ok and tonumber(s) or 0)
        first = false
      end
      here = p
    end
  end
  out.sec = sec
  return out
end

local cache = {}
local function sig(R)
  local t = GetTime and GetTime() or 0
  return table.concat({ tostring(DR.CharKey()), tostring(DR.Gen and DR.Gen.quest), tostring((DR.Pos())), tostring(DR.Nav.MyLevel()),
    tostring(R and R.at), tostring(R and R.pool and R.made), floor(t / K.KEEP_SEC) }, "|")
end

-- What is left of an entry ({ stops, runs, sec }), nil for your leveling plan; cached: only what is kept already
function Plans.Left(e, cached)
  if e.kind == "builtin" then return nil end
  local R = e.active and type(DingRushLog.lpOnly) == "table" and DingRushLog.lpOnly.code and DingRushLog.lpOnly or nil
  if R then DR.PlanCode.Sync(R) end
  local s, c = sig(R), cache[e.pid]
  if c and c.sig == s then return c.left end
  if cached then return nil end
  local ok, left = pcall(function()
    if R and R.pool then return Plans.Count({ steps = DR.PlanPool.LeftSteps(e.pid ~= "pool" and e.pid or nil) }) end -- #1230: its own tasks
    local v = R and R.code or Plans.Payload(e, true)
    return v and Plans.Count(v, R and R.at) or { stops = 0, runs = 0, sec = 0 }
  end)
  if not ok then DR:Error("plans left", left); left = nil end
  cache[e.pid] = { sig = s, left = left }
  return left
end

-- "2 stops left · 25 min + 1 run"
function Plans.LeftText(e, cached)
  if e.kind == "builtin" then return DR.Nav.MyLevel() >= Plans.TOP and "done" or "on until level 60" end
  local l = Plans.Left(e, cached)
  if not l then return nil end
  if l.stops == 0 then return "nothing left" end
  local s = format("%d stop%s left", l.stops, l.stops == 1 and "" or "s")
  local cost = l.sec and Plans.Minutes(l.sec) or nil
  if l.runs > 0 then cost = (cost and cost .. " + " or "") .. runsText(l.runs) end
  return cost and s .. " \194\183 " .. cost or s
end

-- The page's first line, and the one under it: "3 plans active · about 4 h 20 min of your own time · 3 dungeon runs need a group"
function Plans.Head(list)
  list = list or Plans.List()
  local on = Plans.Active(list)
  local sec, runs, open = 0, 0, false
  local pool = DR.PlanPool.On() and Plans.Left({ pid = "pool", active = true }) or nil -- #1230: a shared task counts once
  for _, e in ipairs(on) do
    if e.kind ~= "builtin" then
      local l = not (pool and DR.PlanPool.Holds(e.pid)) and Plans.Left(e)
      if l then
        sec, runs = sec + (l.sec or 0), runs + l.runs
        if not l.sec then open = true end
      end
    end
  end
  if pool then
    sec, runs, open = sec + (pool.sec or 0), runs + pool.runs, open or not pool.sec
  end
  local text = #on == 0 and "No plan active" or format("%d plan%s active", #on, #on == 1 and "" or "s")
  if sec > 0 then
    text = text .. format(" \194\183 %s %s of your own time", open and "over" or "about", Plans.Minutes(sec))
  end
  if runs > 0 then text = text .. format(" \194\183 %d dungeon run%s a group", runs, runs == 1 and " needs" or "s need") end
  local under, side = "Now: " .. Plans.Now(list), {}
  for _, e in ipairs(on) do if e.beside then side[#side + 1] = e.name end end
  if #side > 0 then under = under .. " \194\183 beside leveling: " .. table.concat(side, ", ") end -- #1240
  return text, under
end
