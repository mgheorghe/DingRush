-- What a plan is, in words (#1584): the way to its goal, what was added for it, the import card, the Plans row and the chat
-- lines, each said once a plan (kept in the plan's saved record). docs/PLANPOOL.md, "What you see".
local _, DR = ...
local Nav, PC, Pool = DR.Nav, DR.PlanCode, DR.PlanPool

local format, tostring, type, next, pairs, ipairs = string.format, tostring, type, next, pairs, ipairs
local NONE = {}
local function questName(q) return tostring(Nav.QuestName(q) or ("quest " .. tostring(q))) end
local function about(sec) return (sec or 0) >= 30 and ", about " .. PC.Time.About(sec) or "" end

---------------------------------------------------------------- the two hooks
-- The way of a goal in one line (#1581 fills it), and what a change of it is said as; nil: nothing is known
-- src: a PC.Look answer (src.goalWay) or a pool (src.goalWay[pid]) = { line, changed }
function PC.GoalWayLine(src, pid)
  local w = src and src.goalWay
  if w and pid then w = w[pid] end
  if type(w) ~= "table" then return nil end
  return w.line, w.changed
end

-- The sub-goals added for a plan (#1583 fills them): { { name, opens, sec } }; src as above, src.subGoals
function PC.SubGoals(src, pid)
  local s = src and src.subGoals
  if s and pid then s = s[pid] end
  return type(s) == "table" and s or NONE
end

local function subText(s)
  return format("%s%s%s", tostring(s.name), s.opens and " (opens " .. tostring(s.opens) .. ")" or "", about(s.sec))
end

---------------------------------------------------------------- the import card
-- The lines above a code's steps; v: the code as written, look: PC.Look(v). -> { text, ... }
function PC.Card(v, look)
  local out = {}
  local goal = PC.GoalText(v.goal)
  if goal then out[#out + 1] = "Goal: " .. goal end
  local why = look.shut or look.state == "waits" and look.reason and look.reason.why ~= "group" and look.waits
  if why then
    out[#out + 1] = look.shut and "Not possible now" or "Waiting"
    out[#out + 1] = why
  end
  local runs = 0
  for _, r in ipairs(look.rows) do if r.e.t == "dungeon" and r.state ~= "done" then runs = runs + 1 end end
  local group = runs > 0 and format("%d dungeon run%s a group", runs, runs == 1 and " needs" or "s need")
  if not goal then out[#out + 1] = group or nil; return out end
  local way = PC.GoalWayLine(look)
  if way then out[#out + 1] = "Way: " .. way end
  for _, s in ipairs(PC.SubGoals(look)) do out[#out + 1] = "Added by the router: " .. subText(s) end
  local g = v.goal
  local last = g.t == "quest" and tonumber(g.q) or look.ways and look.ways.way and look.ways.way.q -- (#1581: an item's quest)
  if last and not look.shut and not Nav._.turnedIn(last) then -- (the quests before it that no line names)
    local own, new = PC.OwnQuests(v.steps), {}
    for _, r in ipairs(DR.PlanDerive.Way(last, PC.OwnQuests(PC.Full(v).steps)).quests) do
      if not own[r.q] and r.q ~= last then new[#new + 1] = r.q end
    end
    if new[1] then
      out[#out + 1] = format("Added by the router: %s%s, before %s", questName(new[1]),
        new[2] and format(" and %d more", #new - 1) or "", questName(last))
    end
  end
  local n = #(v.steps or NONE)
  if n > 0 then out[#out + 1] = format("From the code: %d hint%s", n, n == 1 and "" or "s") end
  out[#out + 1] = group or nil
  return out
end

---------------------------------------------------------------- the Plans row
-- Of a ticked plan: what goes before its detail line, and is it waiting or not possible (grey). nil: nothing to say
function PC.RowWords(pid)
  local P = Pool.On() and Pool.Get()
  if not (P and Pool.Plan(Pool.State(), pid)) then return nil end
  local state, text, reason = Pool.Shut.State(P, pid)
  local out = {}
  if state == "shut" and text then out[1] = "Not possible now: " .. text
  elseif state == "waits" and text and not (reason and reason.why == "group") then out[1] = "Waiting: " .. text end
  local grey, way = out[1] ~= nil, PC.GoalWayLine(P, pid)
  if way then out[#out + 1] = "Way: " .. way end
  return out[1] and table.concat(out, " \194\183 ") or nil, grey
end

---------------------------------------------------------------- the chat
-- Has line `key` of plan record p been said; it is noted as said
function PC.Said(p, key)
  p.said = p.said or {}
  if p.said[key] then return true end
  p.said[key] = true
  return false
end

local function say(p, text) DR.Print(format("plan %s: %s", tostring(p.name), text)) end

-- The listed steps of plan p that left pool P, by name
local function droppedSteps(P, p)
  local out = {}
  for _, e in ipairs(p.v.steps) do
    local q = PC.QUEST[e.t] and tonumber(e.q)
    if q and not (P.byKey["ACCEPT:" .. q] or P.byKey["COMPLETE:" .. q] or P.byKey["TURNIN:" .. q]) and not (Nav._.inLog(q) or Nav._.turnedIn(q)) then out[#out + 1] = questName(q) end
  end
  return out[1] and table.concat(out, ", ") or nil
end

-- A part of plan p fell away: the line, once
function PC.SayDropped(P, p, words)
  local part = P.parts[p.pid]
  local names = part and part.dropped and not P.stops[p.pid] and droppedSteps(P, p)
  if names then words = format("dropped the listed step %s: %s", names, part.why) end
  if not PC.Said(p, words) then DR.Print(format("plan %s %s", tostring(p.name), words)) end
end

-- One line for what was added to plan p since the last one, and one when its way changed
function PC.SayAdded(P, p)
  local first, n = nil, 0
  for _, x in ipairs(P.tasks) do
    if x.added and x.q and x.lines[p.pid] and not PC.Said(p, "q:" .. x.q) then first, n = first or x, n + 1 end
  end
  if first then
    say(p, format("added %s%s (opens %s)", questName(first.q), n > 1 and format(" and %d more", n - 1) or "",
      questName(first.added.opens or first.added.goal)))
  end
  for _, s in ipairs(PC.SubGoals(P, p.pid)) do
    if not PC.Said(p, "sub:" .. tostring(s.name)) then say(p, "added " .. subText(s)) end
  end
  local way, changed = PC.GoalWayLine(P, p.pid)
  if way and p.way ~= way then
    if p.way then say(p, changed or "the way is now " .. way) end
    p.way = way
  end
end
