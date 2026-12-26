-- /dr only (#839): work only on a set of quests. The route becomes their steps (Goto.QuestDefs) in the least-travel
-- order (OnlyOrder.lua); while it is on, no live plan, re-route, live hint, errand or offer (each gate asks
-- DR.Only.Active). Kept per character in DingRushLog.lpOnly with no time limit; ends when the last is turned in.
local _, DR = ...
local Nav = DR.Nav
local Only = {}
DR.Only = Only

local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local concat = table.concat
local say, hasPos = Nav._.say, Nav._.hasPos
local inLog, objectivesDone, turnedIn = Nav._.inLog, Nav._.objectivesDone, Nav._.turnedIn

local K = {
  MAX_IDS = 30,  -- quests one list may hold
  PASSES = 4,  -- improving moves (2-opt, or-opt) per step, at most
  FAR_SEC = 900,  -- s: a leg the travel net can't price, on another map
  NOPOS_SEC = 60,  -- s: a leg to or from a step the data places nowhere
  RUN_YDS = 7,  -- yd/s: a leg on one map the travel net can't price
  SAME_YD = 10,  -- yd: hand-ins this close are one stop
}
Only.K = K

local function record()
  local L = type(DingRushLog) == "table" and DingRushLog.lpOnly
  return type(L) == "table" and type(L.ids) == "table" and L or nil
end
function Only.Active() return record() ~= nil end
function Only.Ids() local R = record(); return R and R.ids or nil end
function Only.Rep() local R = record(); return R and R.rep or nil end -- #841: {key, target, upto} of a /dr rep list

local function qdb(q, field)
  local D = DR.Data and DR.Data.Quests and DR.Data.Quests()
  if not (type(D) == "table" and D.Get) then return nil end
  local ok, v = pcall(D.Get, q, field)
  return ok and v or nil
end
local function known(q)
  if Nav.names[q] or qdb(q, "name") then return true end
  local ok, n = pcall(function() return Nav.QuestieName and Nav.QuestieName(q) end)
  return ok and type(n) == "string" and n ~= ""
end
local function chatName(q) return Nav.ChatName(q, Nav.QuestName(q)) end

-- "4128,+4126 96812" -> {4128, 4126, 96812}, the words that are no ID, {[4126] = true} (+: pick up only); or nil, why
function Only.Parse(text)
  local ids, bad, seen, pick = {}, {}, {}, {}
  for w in tostring(text or ""):gmatch("[^,%s]+") do
    local plus, d = w:match("^(%+?)(%d+)$")
    local q = tonumber(d)
    if not q or q <= 0 then bad[#bad + 1] = w
    elseif not seen[q] then
      seen[q] = true
      ids[#ids + 1] = q
      if plus == "+" then pick[q] = true end
    end
  end
  if #ids == 0 then return nil, "no quest IDs" .. (#bad > 0 and (" (" .. concat(bad, ", ") .. ")") or "") end
  if #ids > K.MAX_IDS then return nil, format("%d quests: up to %d", #ids, K.MAX_IDS) end
  return ids, bad, pick
end

-- A quest of the list is done: turned in, or in the log for a pick-up (+id)
local function doneQ(q, pick)
  return turnedIn(q) or (pick and pick[q] and inLog(q)) and true or false
end

-- The steps left of the quests, deduplicated (a chain two of them share is done once), and what each needs first
function Only.Steps(ids, pick)
  local G = DR.Goto
  local defs, preds, byKey = {}, {}, {}
  for _, q in ipairs(ids) do
    local mode = pick and pick[q] and "start" or "objective" -- (+id: its giver, after the quests before it)
    local list = not doneQ(q, pick) and G and G.QuestDefs(q, mode) or nil
    local last, accepted
    for _, a in ipairs(list or {}) do
      local pre = a.type == "COMPLETE" and last and defs[last].type == "ACCEPT" and defs[last].q == a.q
        and G.PreGather and G.PreGather(a.q) -- #839: ore had without the quest: gather, then accept
      if pre then a.get, a.getN = { pre.item }, pre.n end
      local probe = {}
      for k, v in pairs(a) do probe[k] = v end
      if not Nav:Satisfied(probe, false, nil) then
        local key = tostring(a.type) .. ":" .. tostring(a.q or a.name)
        local i = byKey[key]
        if not i then
          i = #defs + 1
          defs[i], preds[i], byKey[key] = a, {}, i
          a.note = a.note and a.note:gsub("^you asked", "only") or nil
          a.lpOnly = true
        end
        if pre then -- (its needs are the giver's; the hand-in needs both)
          for p in pairs(preds[last]) do if p ~= i then preds[i][p] = true end end
          accepted = last
        elseif last and last ~= i then preds[i][last] = true end
        if accepted and a.type == "TURNIN" and accepted ~= i then preds[i][accepted], accepted = true, nil end
        last = i
      end
    end
  end
  return defs, preds
end

-- The seconds a -> b: the travel net's way (hearth only from where you are), else a walk on one map
local function legSec(a, b, first)
  if not (hasPos(a) and hasPos(b)) then return K.NOPOS_SEC end
  if a.map == b.map and a.x == b.x and a.y == b.y then return 0 end
  local T = DR.TravelNet
  if T and T.Way then
    local ok, w = pcall(T.Way, a, b, not first)
    if ok and type(w) == "table" and tonumber(w.sec) then return w.sec end
  end
  local d = a.map == b.map and Nav.PointDistance(a, b)
  return d and d / K.RUN_YDS or K.FAR_SEC
end
Only.LegSec = legSec

local function herePt()
  local m, x, y = DR.Pos()
  if m and x and y then return { map = m, x = x, y = y } end
  return nil
end

-- Steps defs ordered by least travel from where you are (or from, #911), each after its preds, ending at to (a place,
-- #911) when given, else anywhere: the order (indices)
function Only.OrderDefs(defs, preds, from, to)
  local here, n = from or herePt(), #defs
  local memo = {} -- by the two places: steps at one NPC price their legs once
  local function spot(s) return hasPos(s) and format("%s:%.1f:%.1f", s.map, s.x, s.y) or tostring(s) end
  local function cost(i, j)
    local a, b = i == 0 and here or defs[i], j > n and to or defs[j]
    if not a then return 0 end
    local key = (i == 0 and "here" or spot(a)) .. ">" .. spot(b)
    if memo[key] == nil then memo[key] = legSec(a, b, i == 0 and not from) end
    return memo[key]
  end
  local anchored = to ~= nil and hasPos(to)
  return Only.NoPosLast(defs, preds, Only.GroupTurnins(defs, preds, Only.Order(n, preds, cost, anchored)))
end

-- The steps of the list in their order, from where you are
function Only.Plan(ids, pick)
  local defs, preds = Only.Steps(ids, pick)
  local out = {}
  for k, i in ipairs(Only.OrderDefs(defs, preds)) do out[k] = defs[i] end
  return out
end

local function gotoCall(fn)
  local G = DR.Goto
  if not (G and G[fn]) then return end
  local ok, err = pcall(G[fn])
  if not ok then DR:Error("only goto " .. fn, err) end
end

-- Put the list in as the route (a /dr goto stays in front). -> the step count
function Only.Install(why)
  local R = record()
  if not R then return 0 end
  local steps = R.code and DR.PlanCode.Build(R) or Only.Plan(R.ids, R.pick) -- #857: a plan code's next window
  local g = R.rep and DR.Rep and DR.Rep.GrindStep(R.rep) -- #841: the kills of a reputation, after the quests
  if g then steps[#steps + 1] = g end
  if #steps == 0 then
    if Only.Check() then return 0 end
    if not R.rep then say("only: nothing left to do for the list - /dr only clear") end
  end
  local old = Nav.route
  local made = time()
  if old and tonumber(old.made) and made <= old.made then made = old.made + 1 end
  local lv = Nav.MyLevel()
  local route = { made = made, version = 1, source = R.code and "code" or "only", fromLevel = lv, toLevel = lv, quests = {},
    steps = #steps > 0 and steps or { { type = "NOTE", name = "only: nothing left", note = "/dr only clear" } } }
  _G.DingRushRoutes = _G.DingRushRoutes or {}
  _G.DingRushRoutes[DR.CharKey()] = route
  R.made, R.why = made, why
  DingRushLog.nav = { route = made, step = 1, skipped = {}, history = {}, stepGain = 0, stepT = time() }
  Nav:Load()
  gotoCall("Ensure")
  if Nav.logReady then Nav:SkipSatisfied(true) end
  Nav:StepChanged()
  if Nav.UpdateArrow then Nav:UpdateArrow(true) end
  if DR.UI and DR.UI.Refresh then DR.UI:Refresh() end
  if DR.Plans then DR.Plans.Changed("started") end -- #1229
  return #steps
end

-- Each quest's state: "turned in", "complete", "3 of 8", "not taken, needs level 18"
function Only.State(q, pick)
  if turnedIn(q) then return "turned in", true end
  if pick then return inLog(q) and "picked up" or "pick up", inLog(q) end
  if inLog(q) then
    if objectivesDone(q) then return "complete" end
    local got, need = 0, 0
    local f = C_QuestLog and C_QuestLog.GetQuestObjectives
    local ok, obs = pcall(function() return f and f(q) end)
    for _, o in ipairs(ok and type(obs) == "table" and obs or {}) do
      got, need = got + (tonumber(o.numFulfilled) or 0), need + (tonumber(o.numRequired) or 0)
    end
    return need > 0 and format("%d of %d", got, need) or "in the log"
  end
  local req = tonumber(qdb(q, "requiredLevel"))
  if req and req > Nav.MyLevel() then return format("not taken, needs level %d", req) end
  return "not taken"
end

local function left(R)
  if R.code then return DR.PlanCode.Left(R) end
  local k = 0
  for _, q in ipairs(R.ids) do if not doneQ(q, R.pick) then k = k + 1 end end
  if R.rep and DR.Rep and not DR.Rep.Reached(R.rep) then k = k + 1 end -- #841: the standing is one more thing to do
  return k
end

-- The travel of the steps left, from where you are
local function travelLeft()
  local n, at, sec = DingRushLog.nav, herePt(), 0
  for j = (n and n.step or 1), #Nav.steps do
    local s = Nav.steps[j]
    if hasPos(s) then
      if at then sec = sec + legSec(at, s, j == (n and n.step or 1)) end
      at = s
    end
  end
  return sec
end

-- The tip row's line while it is on
function Only.Line()
  local R = record()
  if not R then return nil end
  if R.code then return DR.PlanCode.Line(R) end
  if R.rep and DR.Rep.Tip() then return DR.Rep.Tip() end
  return format("Only: %d of %d quests left - /dr only for the list, /dr only clear to stop", left(R), #R.ids)
end

function Only.Status()
  local R = record()
  if not R then say("only: off - /dr only <id>,<id>,... works on those quests alone") return end
  if R.code then DR.PlanCode.Status(R) return end
  say(R.rep and DR.Rep.Tip() or format("only: %d of %d quests left", left(R), #R.ids))
  for _, q in ipairs(R.ids) do say(format("  %s (id %d): %s", chatName(q), q, (Only.State(q, R.pick and R.pick[q])))) end
  local s = Nav:Current()
  if s then
    local t, name = Nav:StepTitle(s)
    say(format("  NOW: %s %s", tostring(t), tostring(s.q and Nav.ChatName(s.q, name) or name)))
  end
  say("  time left: ~" .. Nav.FmtTime(travelLeft()) .. " of travel, plus the objectives")
end

-- The live router plans again, the mode over
function Only.Back(text)
  local RP = DR.Replan
  if RP and RP.LiveStart then
    local ok, err = pcall(RP.LiveStart, RP, "only: " .. text:gsub("^only: ", ""), { takeover = true })
    if not ok then DR:Error("only replan", err) end
  end
end
-- The list over: leave the mode; the next ticked plan (#1229), else plan again. -> true when it ended
local function finish(text)
  local R = DingRushLog.lpOnly
  DingRushLog.lpOnly = nil
  say(text)
  if not (DR.Plans and DR.Plans.Ended(R)) then Only.Back(text) end
  return true
end
Only.Finish = finish

-- All turned in: "only: all N done". -> true when it ended
function Only.Check()
  local R = record()
  if R and R.code then return DR.PlanCode.Next(R) end
  if not R then return false end
  local n = left(R)
  if R.rep and n == 1 and not R.rep.upto then DR.Rep.Soon() end -- (only the standing is left, and no kills planned)
  if n > 0 then return false end
  return finish(format("only: all %d done", #R.ids))
end

function Only.Clear()
  local R = record()
  if not R then say("only: off already") return false end
  local back = DR.Plans and DR.Plans.Waiting() > 0 and ", your ticked plans go on" or ", back to the planned route"
  return finish((R.code and "plan code: stopped" or "only: cleared") .. back)
end

-- #841: a /dr rep list as it goes on: other quests, other mobs
function Only.SetRep(ids, rep)
  local R = record()
  if not (R and R.rep) then return 0 end
  R.ids, R.rep = ids, rep
  return Only.Install("rep")
end

-- Start it on ids (pick: the +ids, pick up only): unknown and done IDs are named and left out. rep (#841):
-- {key, target, upto}, a reputation to reach; upto: its kills are the last grind step (ids may then be empty).
-- -> true, or false, why
function Only.Start(ids, pick, rep)
  local keep, unknown, had, kp = {}, {}, {}, {}
  for _, q in ipairs(ids) do
    if doneQ(q, pick) then had[#had + 1] = format("%s (%d)", chatName(q), q)
    elseif not known(q) then unknown[#unknown + 1] = tostring(q)
    else
      keep[#keep + 1] = q
      if pick and pick[q] then kp[q] = true end
    end
  end
  if #unknown > 0 then say("only: no such quest, left out: " .. concat(unknown, ", ")) end
  if #had > 0 then say("only: turned in already (or a pick-up in the log), left out: " .. concat(had, ", ")) end
  if #keep == 0 and not rep then return false, "nothing left to work on" end
  DingRushLog.lpOnly = { ids = keep, pick = next(kp) and kp or nil, rep = rep, t = time() }
  local n = Only.Install("start")
  local s = Nav:Current()
  local now = ""
  if s then
    local t, name = Nav:StepTitle(s)
    now = format(" NOW: %s %s", tostring(t), tostring(s.q and Nav.ChatName(s.q, name) or name))
  end
  say(format("only: %d quest%s, %d step%s, nothing else until they're done.%s", #keep, #keep == 1 and "" or "s",
    n, n == 1 and "" or "s", now))
  return true
end

-- A step finished out of the order (a list quest turned in that NOW was not): order again; the last one ends it
function Only.OnTurnedIn(q)
  if not record() or Only.Check() then return end
  if Nav.route and Nav.route.source == "code" then DR.PlanCode.Adapt.Refresh("out of order") return end -- #911
  local s = Nav:Current()
  if not (q and Nav.route and Nav.route.source == "only") then return end
  if s and s.type == "TURNIN" and s.q == q then return end
  for _, st in ipairs(Nav.steps) do
    if st.q == q then Only.Install("out of order") return end
  end
end
DR:On("QUEST_TURNED_IN", function(_, q)
  local ok, err = pcall(Only.OnTurnedIn, DR.Plain and DR.Plain(q) or q)
  if not ok then DR:Error("only turned in", err) end
end)
-- a pick-up (+id) is done once taken: the last one ends the list
DR:On("QUEST_ACCEPTED", function()
  local ok, err = pcall(function() return Only.Check() or DR.PlanCode.Adapt.Refresh("picked up") end)
  if not ok then DR:Error("only accepted", err) end
end)

-- /dr only [<id>,+<id>,... | clear | off]
function Only.Command(rest)
  rest = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local w = rest:lower()
  if rest == "" then Only.Status() return end
  if w == "clear" or w == "off" then Only.Clear() return end
  local ids, why, pick = Only.Parse(rest)
  if not ids then say("only: " .. tostring(why) .. " - /dr only <id>,<id>,...") return end
  if #why > 0 then say("only: not quest IDs, left out: " .. concat(why, ", ")) end
  local ok, text = Only.Start(ids, pick)
  if not ok then say("only: " .. tostring(text)) end
end
DR.commands.only = function(rest) Only.Command(rest) end
