-- "Focus this quest" (#1397): a quest you put first. Its steps up to the one you clicked are /dr goto steps (Goto.lua:
-- held, in front again after every plan) marked with the quest; while one is NOW no errand takes it (Live:TickParts).
local _, DR = ...
local Nav, Goto = DR.Nav, DR.Goto
local ipairs, tonumber, type = ipairs, tonumber, type
local say, hasPos, inLog, objectivesDone = Nav._.say, Nav._.hasPos, Nav._.inLog, Nav._.objectivesDone
local F = {}
DR.QuestFocus = F

-- The focused quest while NOW is its step -> q, NOW's quest (another one while a quest before it is due); else nil.
function F.Q()
  local R = type(DingRushLog) == "table" and DingRushLog.lpGoto
  if not (type(R) == "table" and R.focus) then return nil end
  local s = Nav:Current()
  if not (type(s) == "table" and type(s.lpGoto) == "string") then return nil end
  if tonumber(s.lpGoto:match("^(%d+):")) ~= R.id then return nil end
  return R.focus, tonumber(s.q)
end

-- the route's own step for a def knows the spot better than the quest data
local function fromRoute(a)
  local n = Nav._.state()
  for j = n and n.step or 1, #Nav.steps do
    local s = Nav.steps[j]
    if s.type == a.type and s.q == a.q and not s.lpGoto and hasPos(s) then
      a.map, a.x, a.y, a.radius = s.map, s.x, s.y, s.radius
      a.npc, a.object = s.npc or a.npc, s.object or a.object
      return
    end
  end
end

-- What is left to do up to quest q's step `kind` (ACCEPT, COMPLETE, TURNIN) -> defs, or nil and why.
local function defsFor(q, kind)
  local mode = kind == "ACCEPT" and "start" or (inLog(q) and objectivesDone(q)) and "turnin" or "objective"
  local all, why = Goto.QuestDefs(q, mode)
  if not all then return nil, why end
  local last = #all
  for k, a in ipairs(all) do if a.q == q and a.type == kind then last = k break end end
  local defs = {}
  for k = 1, last do
    fromRoute(all[k])
    defs[k] = all[k]
  end
  return defs
end

-- A thing you clicked before (a Here arrow, a profession row, "Do this now") gives NOW to the focus.
local function clearPicks()
  local L, C, S = DR.Live, DR.Craft, DR.Setup
  if L then L.pick, L.pickWp, L.pickPt = nil, nil, nil end
  if C and C.go and C.ClearGo then C:ClearGo() end
  if S and S.promoted and S.Back then S:Back("focus") end
end

-- Focus quest q until its step `kind` (nil: its objectives) is done, another quest is focused or it is released.
-- -> true, or false and why
function F.Set(q, kind)
  q = tonumber(q)
  local n = Nav._.state()
  if not (q and n and Nav.route) then return false, "no route yet" end
  local defs, why = defsFor(q, kind or "COMPLETE")
  if not defs then say("focus: " .. why) return false, why end
  local R = DR.Router
  if R and R.PlayerOverride then R:PlayerOverride(q) end -- put off by the router: it is open again
  local ok, text = Goto.Insert(defs, Nav.ChatName(q, defs[#defs].name), q)
  if not ok then say("focus: " .. text) return false, text end
  clearPicks()
  if DR.Override then DR:Override("focus", q) end
  say(text)
  F.Show()
  return true
end

function F.Release()
  local R = type(DingRushLog) == "table" and DingRushLog.lpGoto
  if not (type(R) == "table" and R.focus) then return false end
  if DR.RecUI then DR:RecUI("focus-off", R.focus) end
  Goto.Clear()
  F.Show()
  return true
end

-- the arrow and the window at once, not on the next tick
function F.Show()
  local L, UI = DR.Live, DR.UI
  if L and L.Tick then
    local ok, err = pcall(L.Tick, L)
    if not ok then DR:Error("focus tick", err) end
  end
  Nav:UpdateArrow(true)
  if UI and UI.frame then UI:Refresh() end
end

-- Live's arrow while a quest is focused: wp when it works for that quest (or its escort runs, or it makes the log room
-- an accept needs), else the first of the others that does, else nil.
function F.Waypoint(wp, room, hunt)
  local q, now = F.Q()
  if not q or not wp or wp.run or wp == room or wp.q == q or (now and wp.q == now) then return wp end
  if room then return room end
  return hunt and (hunt.q == q or (now and hunt.q == now)) and hunt or nil
end
