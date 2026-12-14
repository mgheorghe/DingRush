-- A quest with a running timer holds NOW (#324, a part of Live): the log's quest timers, its next step pulled in front
-- and kept there, no errand over it, the time left and the walk for the NOW card. Without a timer in the log nothing
-- runs but a table check; the log is read again only after it changed.
local _, DR = ...
local Live = DR.Live
local floor = math.floor
local format, tonumber, tostring, type, pairs, ipairs, next, select = string.format, tonumber, tostring, type, pairs,
  ipairs, next, select

local T = {
  K = { SCAN_SEC = 1, FOCUS_SEC = 1, LATE_X = 1 },
  ends = {},    -- quest -> GetTime() its timer runs out, from the last read of the log
  dirty = true, -- the log changed since that read
  scanT = nil,
  last = nil,   -- {q, name, at} of the last running timer: said failed while it stays in the log
}
Live.Timed = T

-- The quest id of log entry idx (C_QuestLog.GetInfo, else GetQuestLogTitle's 8th value).
local function questAt(idx)
  local QL = C_QuestLog
  if QL and QL.GetInfo then
    local ok, info = pcall(QL.GetInfo, idx)
    local q = ok and type(info) == "table" and tonumber(DR.Plain(info.questID))
    if q then return q end
  end
  if GetQuestLogTitle then
    local ok, _, _, _, _, _, _, _, q = pcall(GetQuestLogTitle, idx)
    return ok and tonumber(DR.Plain(q)) or nil
  end
  return nil
end

-- GetQuestTimers() gives the seconds left of each running timer; GetQuestIndexForTimer(k) its log entry.
local function fromTimers(now, ...)
  for k = 1, select("#", ...) do
    local left = tonumber(DR.Plain((select(k, ...))))
    local idx = GetQuestIndexForTimer and tonumber(DR.Plain(GetQuestIndexForTimer(k)))
    local q = idx and questAt(idx)
    if q and left then T.ends[q] = now + left end
  end
end
local function readTimers(now) fromTimers(now, GetQuestTimers()) end

-- Read the log's timers: GetQuestTimers where the client has it, else C_QuestLog.GetTimeAllowed per logged quest.
function T.Scan(now)
  now = now or GetTime()
  local ends = T.ends
  for q in pairs(ends) do ends[q] = nil end
  T.dirty, T.scanT = false, now
  if GetQuestTimers then
    local ok, err = pcall(readTimers, now)
    if not ok then DR:Error("live timed scan", err) end
  elseif C_QuestLog and C_QuestLog.GetTimeAllowed and DR.LogQuestIds then
    for _, q in ipairs(DR.LogQuestIds()) do
      local ok, total, used = pcall(C_QuestLog.GetTimeAllowed, q)
      total, used = ok and tonumber(DR.Plain(total)), ok and tonumber(DR.Plain(used))
      if total and total > 0 then ends[q] = now + total - (used or 0) end
    end
  end
end

-- The quest whose timer runs now (in the log, not failed, time left), the least time left first. -> q, seconds left
function T.RunningQ(now)
  now = now or GetTime()
  if T.dirty and now - (T.scanT or -1e9) >= T.K.SCAN_SEC then T.Scan(now) end
  if next(T.ends) == nil then return nil end
  local N = DR.Nav
  local best, bestLeft
  for q, at in pairs(T.ends) do
    local left = at - now
    if left > 0 and not (N and type(N.questFailed) == "table" and N.questFailed[q]) and N and N.InLog and N.InLog(q)
      and (not bestLeft or left < bestLeft) then
      best, bestLeft = q, left
    end
  end
  if best and not (T.last and T.last.q == best) then
    T.last = { q = best, name = N and N.QuestName and N.QuestName(best) or ("quest " .. tostring(best)) }
  end
  if best then T.last.at = T.ends[best] end
  return best, bestLeft
end

-- Nav's focus, re-route and near actions: the timed quest's step keeps NOW.
function T.Holds(s)
  local q = type(s) == "table" and s.q
  return q ~= nil and T.RunningQ() == q
end

-- q's next open step at or after NOW (its objective, else its hand-in). -> step, index
function T.NextStep(N, q)
  local _, i = N:Current()
  if not i then return nil end
  for j = i, #N.steps do
    local s = N.steps[j]
    if type(s) == "table" and s.q == q and (s.type == "COMPLETE" or s.type == "TURNIN")
      and not N:Satisfied(s, false, j) and not N:Dead(s, j) then
      return s, j
    end
  end
  return nil
end

local function clock(sec)
  sec = floor((tonumber(sec) or 0) + 0.5)
  if sec < 0 then sec = 0 end
  return format("%d:%02d", floor(sec / 60), sec % 60)
end
T.Clock = clock

-- Pull q's next step in front (an ad-hoc hand-in at its finisher when the route has none). Not with auto re-routing
-- off or a step you chose (/dr back, goto). -> true when q's step is NOW
function T.Focus(N, q)
  local st = DingRushDB and DingRushDB.settings
  if not (q and N and N.route and N.steps and N.Current) or (st and st.autoReroute == false) then return false end
  local n = DingRushLog and DingRushLog.nav
  local cur, i = N:Current()
  if not i or (n and n.hold == i) then return false end
  if cur and cur.q == q then return true end
  local s, j = T.NextStep(N, q)
  if not j and N.ObjectivesDone and N.ObjectivesDone(q) and N.QuestieTurnin then
    local spot = N.QuestieTurnin(q)
    if spot then j = N:AdhocTurnin(q, spot); s = N.steps[j] end
  end
  if not j then return false end
  local _, left = T.RunningQ()
  local name = (s and s.name) or (N.QuestName and N.QuestName(q)) or ("quest " .. tostring(q))
  return N:Focus({ j }, name, format("timed: %s left", clock(left)), "timed") and true or false
end

-- Nav:FocusTick: while a timer runs nothing else moves NOW; when NOW is not its quest's step, that step is pulled.
-- -> true when the focus work stops here
function T.Hold(N)
  local q = T.RunningQ()
  if not q then return false end
  local cur = N:Current()
  if cur and cur.q == q then return true end
  return T.Focus(N, q)
end

-- The NOW card's timer line for step s: {text, short, tip, late} or nil. While the timer runs: the time left and, on
-- its own step, the walk there; a timer that ran out with the quest still in the log: it failed, what to do.
function T.Line(N, s, now)
  now = now or GetTime()
  local q, left = T.RunningQ(now)
  if q then
    local name = T.last and T.last.name or tostring(q)
    local own = type(s) == "table" and s.q == q
    local d = own and N.StepDistance and N.StepDistance(s)
    local walk = d and N.TravelSec and N:TravelSec(d) or nil
    local late = walk ~= nil and walk * T.K.LATE_X > left
    local text = own and format("Timer: %s left", clock(left)) or format("Timer: %s, %s left", name, clock(left))
    local tip = { { title = "Timed quest" }, { name, clock(left) .. " left" } }
    if walk then tip[#tip + 1] = { "The walk", "~" .. clock(walk) } end
    tip[#tip + 1] = "Nothing else takes NOW until it is handed in, failed or abandoned."
    local short = text
    if late then
      text = text .. format(", the walk needs ~%s: it runs out first", clock(walk))
    elseif walk then
      text = text .. format(", walk ~%s", clock(walk))
    end
    return { text = text, short = short, tip = tip, late = late }
  end
  local l = T.last
  if not l then return nil end
  local Nv = DR.Nav
  if not (Nv and Nv.InLog and Nv.InLog(l.q)) then T.last = nil return nil end
  local failed = (type(Nv.questFailed) == "table" and Nv.questFailed[l.q]) or (l.at and now >= l.at)
  if not failed then return nil end
  local text = format("%s failed: its time ran out", tostring(l.name))
  return { text = text .. "; abandon it and take it again, or skip it", short = text, late = true,
    tip = { { title = "Timed quest failed" }, tostring(l.name), "Its time ran out: it can't be handed in as it is.",
      "Abandon it and take it again at its giver, or skip it; the router prices both." } }
end

-- UI.BuildRows: the timer line on the NOW card's hint row, before a hint already there (its shorter form alone).
function T.Row(rows, N, s)
  local ok, l = pcall(T.Line, N, s)
  if not ok then DR:Error("live timed row", l) return end
  if not l then return end
  local UI = DR.UI
  local DOT = UI and UI._ and UI._.DOT or " - "
  local c = l.late and "|cffff4040" or "|cffffb000"
  local text, short = c .. l.text .. "|r", c .. l.short .. "|r"
  local old = rows.hint
  if type(old) == "string" and old ~= "" then
    local tips = {}
    for _, t in ipairs(l.tip) do tips[#tips + 1] = t end
    for _, t in ipairs(type(rows.tips.hint) == "table" and rows.tips.hint or {}) do tips[#tips + 1] = t end
    rows.hint, rows.tips.hint = text .. DOT .. old, tips
  else
    rows.hint, rows.tips.hint = text, l.tip
  end
  rows.short.hint = { short }
  rows.hintKind = "timer"
end

-- The log changed: read its timers again (at most every SCAN_SEC, when asked).
local function dirty() T.dirty = true end
for _, ev in ipairs({ "QUEST_LOG_UPDATE", "QUEST_REMOVED", "QUEST_TURNED_IN", "PLAYER_ENTERING_WORLD" }) do DR:On(ev, dirty) end

-- An accept: once the log has its timer, the quest's next step (its hand-in, in practice) is NOW.
DR:On("QUEST_ACCEPTED", function(_, a, b)
  T.dirty = true
  local q = tonumber(DR.Plain(b or a))
  if not q then return end
  C_Timer.After(T.K.FOCUS_SEC, DR.Safe("live timed focus", function()
    T.Scan()
    if (T.ends[q] or 0) > GetTime() then T.Focus(DR.Nav, q) end
  end))
end)
