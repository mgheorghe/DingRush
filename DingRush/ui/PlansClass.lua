-- PlansPage, part 1e (#1569): the Class quests tick (the classQuests preference). On: your class's chains that your level can
-- start join the ticked plans, the next ones when you reach their level; your leveling plan keeps them by itself. Off: what
-- it added goes, a class quest is priced like any other. DingRushLog.lpPlans.cls: nil until you choose On yourself.
local _, DR = ...
local Plans, PC, Nav = DR.Plans, DR.PlanCode, DR.Nav
local ipairs, pairs, next, pcall, format, time = ipairs, pairs, next, pcall, string.format, time

local busy = false

local function level() return tonumber(Nav.MyLevel()) or 0 end
local function leveling() return not Plans.Store().off and level() < Plans.TOP end
-- A ticked plan that is not this tick's own, nor one beside leveling
local function others(S)
  for k in pairs(S.on) do if not (S.cls and S.cls[k] == true) and not Plans.Beside(k) then return true end end
  return false
end
-- The chains are needed: plans run, or there is no leveling plan to keep them
local function wanted(S) return others(S) or not leveling() end

function Plans.ClassOn()
  if DR.Pref("classQuests") == false then return false end
  local S = Plans.Store()
  return S.cls ~= nil or not wanted(S)
end

-- Chain e's steps left when it can join: startable, its goal not reached, no dungeon run (that needs a group: its own tick)
local function fits(e)
  if e.available == false or e.plan.level > level() then return false end
  local ok, v = pcall(Plans.Payload, e, true)
  if not (ok and v) or #v.steps == 0 or PC.GoalMet(v.goal) then return false end
  for _, s in ipairs(v.steps) do if s.t == "dungeon" then return false end end
  return true
end

local function add(S, rows)
  local had, n = {}, 0 -- had: rewards you have or that come already (two first quests both give the imp)
  for _, e in ipairs(rows) do if Nav.TurnedIn(e.plan.q) or S.on[e.pid] then had[e.plan.gives] = true end end
  for _, e in ipairs(rows) do
    if S.cls[e.pid] == true and not S.on[e.pid] then S.cls[e.pid] = not Nav.TurnedIn(e.plan.q) and "no" or nil end -- (unticked by hand)
    if S.cls[e.pid] == nil and not S.on[e.pid] and not had[e.plan.gives] and fits(e) then
      S.on[e.pid], S.cls[e.pid], had[e.plan.gives], n = time(), true, true, n + 1
    end
  end
  if n > 0 then Plans.Follow("class quests") end
end
local function remove(S, rows)
  for _, e in ipairs(rows) do
    if S.cls[e.pid] == true then
      if S.on[e.pid] then Plans.Untick(e) end
      S.cls[e.pid] = nil
    end
  end
end

local function sync()
  local S = Plans.Store()
  if busy or not S.cls then return end
  busy = true
  local ok, err = pcall(function()
    local rows = {}
    for _, e in ipairs(Plans.List()) do if e.kind == "made" and e.family == "class" then rows[#rows + 1] = e end end
    if DR.Pref("classQuests") ~= false and wanted(S) then add(S, rows) else remove(S, rows) end
    if DR.Pref("classQuests") == false then S.cls = nil end
  end)
  busy = false
  if not ok then DR:Error("class quests", err) end
end

function Plans.SetClass(on)
  DR.SetPref("classQuests", on and true or false)
end

-- What the tick does now, in words
function Plans.ClassText()
  if not Plans.ClassOn() then return "Off: a class quest is on the route only when that is the fastest way." end
  local S, n = Plans.Store(), 0
  if not wanted(S) then return "On: your leveling plan keeps your class's quests." end
  for k, v in pairs(S.cls or {}) do if v == true and S.on[k] then n = n + 1 end end
  if n == 0 then return "On: none to add at your level." end
  return format("On: %d %s added to your plans.", n, n == 1 and "chain" or "chains")
end

DR.OnPrefChange(function(k)
  if k ~= "classQuests" then return end
  local S = Plans.Store()
  if DR.Prefs().classQuests == true then -- (chosen, not the default; a chain unticked by hand is asked for again)
    S.cls = S.cls or {}
    for pid, v in pairs(S.cls) do if v ~= true then S.cls[pid] = nil end end
  end
  sync()
end)
Plans.OnChange(sync)
DR:On("PLAYER_LEVEL_UP", function() C_Timer.After(1, DR.Safe("class quests", sync)) end)
