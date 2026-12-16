-- An escort quest as NOW (#136, a part of Live): its giver before the accept, the watch of its NPC (#138), the escort.
-- Each Live tick does nothing (one compare) unless the step is an escort's accept or an escort runs; nothing per plan.
local _, DR = ...
local Live = DR.Live
local floor, max = math.floor, math.max
local format, tonumber, type, pairs, ipairs, next = string.format, tonumber, type, pairs, ipairs, next
local lower = string.lower
local npcIDFromGUID, dist01, qdb, areaUi = Live._.npcIDFromGUID, Live._.dist01, Live._.qdb, Live._.areaUi

local E = {
  -- AT_YD: at the giver's spot; LOOK_SEC there without a sighting: another player has it (ESTIMATE); LEAVE_YD: walked
  -- off, judged afresh on return; RUN_MAX: an escort accepted this long ago no longer holds NOW (ESTIMATE)
  K = { AT_YD = 30, LOOK_SEC = 20, LEAVE_YD = 80, RUN_MAX = 900, PRIO = 62 },
  running = {}, -- quest -> GetTime() of its accept, this session
  info = {},    -- quest -> {npc, name} of an escort started by an NPC, or false
  watch = nil,  -- the ACCEPT step's giver watch: {q, npc, lname, name, at, seenT, waitT, wp}
  seeded = false, -- E.Seed ran (once a session, with the quest data in)
}
Live.Escort = E
local plain = DR.U.call
local UNITS = { "target", "mouseover", "focus", "softinteract", "npc", "questnpc" }

local function questName(q, s)
  local N = DR.Nav
  return (s and s.name) or (N and N.QuestName and N.QuestName(q)) or ("quest " .. tostring(q))
end

-- q's escort facts: {npc, name} when it is an escort (Waits.IsEscort, the #130 price's rule) started by an NPC, else false.
function E.Of(q)
  q = tonumber(q)
  if not q then return false end
  local e = E.info[q]
  if e ~= nil then return e end
  e = false
  local W, RP = DR.Waits, DR.Replan
  if W and W.IsEscort(q, RP and RP.IsEscortEvent) then
    local sb = qdb("QuestDB", q, "startedBy")
    local npc = type(sb) == "table" and type(sb[1]) == "table" and tonumber(sb[1][1]) or nil
    if npc then e = { npc = npc, name = Live:NpcName(npc) or "its NPC" } end
  end
  if DR.Data.Quests() then E.info[q] = e end
  return e
end

-- The escort running now: accepted this session within RUN_MAX or its time limit (#816), in the log, not done or failed.
function E.RunningQ(now)
  if next(E.running) == nil then return nil end
  now = now or GetTime()
  local N, W = DR.Nav, DR.Waits
  for q, t in pairs(E.running) do
    local failed = N and type(N.questFailed) == "table" and N.questFailed[q]
    local runMax = max(E.K.RUN_MAX, W and W.TimeLimit and W.TimeLimit(q) or 0)
    if now - t > runMax or failed or not (N and N.InLog and N.InLog(q)) or (N.ObjectivesDone and N.ObjectivesDone(q)) then
      E.running[q] = nil
    else
      return q
    end
  end
  return nil
end

-- #750: after a reload or login, an escort in the log, not failed and not done runs (an NPC's escort starts on accept).
function E.Seed(now)
  E.seeded = true
  local N = DR.Nav
  if not (N and N.InLog and DR.LogQuestIds) then return end
  local failed = type(N.questFailed) == "table" and N.questFailed or {}
  for _, q in ipairs(DR.LogQuestIds()) do
    if not E.running[q] and not failed[q] and E.Of(q) and not (N.ObjectivesDone and N.ObjectivesDone(q)) then
      E.running[q] = now or GetTime()
    end
  end
end

-- Nav:FocusTick: the running escort's step stays the step.
function E.Holds(s)
  local q = E.RunningQ()
  return q ~= nil and type(s) == "table" and s.q == q
end

-- On the accept: the escort's COMPLETE step comes first (its NPC walks off without you).
function E.Focus(q)
  local N = DR.Nav
  local st = DingRushDB and DingRushDB.settings
  if not (N and N.route and N.steps and N.Current) or E.RunningQ() ~= q or (st and st.autoReroute == false) then return false end
  local cur, i = N:Current()
  if not i or (cur and cur.q == q and cur.type == "COMPLETE") then return false end
  for j = i + 1, #N.steps do
    local s = N.steps[j]
    if type(s) == "table" and s.q == q and s.type == "COMPLETE" then
      return N:Focus({ j }, questName(q, s), "the escort started") and true or false
    end
  end
  return false
end

-- Is the watched NPC in sight: target, mouseover, focus, soft target, the one you talk to, or a nameplate?
function E.Seen(w)
  for _, u in ipairs(UNITS) do
    local id = npcIDFromGUID(plain(UnitGUID, u))
    if id == w.npc then return true end
    if not id and plain(UnitExists, u) then
      local n = plain(UnitName, u)
      if type(n) == "string" and lower(n) == w.lname then return true end
    end
  end
  for _, p in ipairs(Live.PlatesNow()) do
    if p.npc == w.npc or (not p.npc and p.name and lower(p.name) == w.lname) then return true end
  end
  return false
end

-- q's route step of type t with a place, or nil.
local function placedStep(q, t)
  for _, s in ipairs(type(Live.route) == "table" and type(Live.route.steps) == "table" and Live.route.steps or {}) do
    if type(s) == "table" and s.q == q and s.type == t and s.map and s.x and s.y then return s end
  end
  return nil
end

-- #816: q's event spot (QuestieDB triggerEnd) nearest ref: {map, x, y} or nil.
local function eventSpot(q, ref)
  local te = qdb("QuestDB", q, "triggerEnd")
  local N, best, bestD = DR.Nav, nil, nil
  for area, pts in pairs(type(te) == "table" and type(te[2]) == "table" and te[2] or {}) do
    local ui = type(pts) == "table" and areaUi(area)
    for _, p in ipairs(ui and pts or {}) do
      local c = { map = ui, x = type(p) == "table" and tonumber(p[1]), y = type(p) == "table" and tonumber(p[2]) }
      local d = c.x and c.y and (ref and N and N.PointDistance and N.PointDistance(ref, c) or math.huge)
      if d and (not bestD or d < bestD) then best, bestD = c, d end
    end
  end
  return best
end

-- The running escort's end (#816, never its accept spot): its event spot, COMPLETE step, TURNIN step or ender's spawn.
local function runWp(q, map, px, py)
  local e = E.Of(q)
  local name = e and e.name or "its NPC"
  local r = E.run
  if not (r and r.q == q and r.route == Live.route) then
    r = { q = q, route = Live.route }
    local ref = map and px and py and { map = map, x = px, y = py } or nil
    local G, fb = DR.Goto, qdb("QuestDB", q, "finishedBy")
    local p = eventSpot(q, ref) or placedStep(q, "COMPLETE") or placedStep(q, "TURNIN")
      or (G and G.NearestSpawn and type(fb) == "table" and G.NearestSpawn(DR.Data.DB("NpcDB"), fb[1], ref))
    if not p then return nil end
    r.map, r.x, r.y = p.map, p.x, p.y
    r.wp = { map = r.map, x = r.x, y = r.y, prio = E.K.PRIO, kind = "escort", key = "escort:" .. q, q = q, run = true,
      title = "Escort: " .. name, head = "Escort: " .. name, act = "Follow and protect " .. name }
    E.run = r
  end
  return r.wp
end

-- The giver watch at an escort's ACCEPT step s (facts e): the wait line once it is not at its spot.
local function acceptWp(s, e, map, px, py, now)
  local w = E.watch
  if not (w and w.q == s.q) then
    local npc = tonumber(s.npc) or e.npc
    local name = (npc ~= e.npc and Live:NpcName(npc)) or e.name
    w = { q = s.q, npc = npc, name = name, lname = lower(name) }
    w.wp = { map = s.map, x = s.x, y = s.y, prio = E.K.PRIO, kind = "escort", key = "escort:" .. s.q, q = s.q,
      title = "Accept: " .. questName(s.q, s) }
    E.watch = w
  end
  local K = E.K
  if E.Seen(w) then w.seenT = now end
  local d = map == s.map and px and py and dist01(map, px / 100, py / 100, s.x / 100, s.y / 100) or nil
  if d and d <= K.AT_YD then
    w.at = w.at or now
  elseif not d or d > K.LEAVE_YD then
    w.at = nil
  end
  local away = w.at ~= nil and now - w.at >= K.LOOK_SEC and not (w.seenT and now - w.seenT < K.LOOK_SEC)
  if away then
    if not w.waitT then
      w.waitT = w.at
      if DR.RecDecision then DR:RecDecision("escort", nil, s.q, format("%s is not at its spot: another player has it", w.name)) end
    end
    -- N: the #130 price (or the respawn after a fail) less what you waited, whole minutes
    local RP, W = DR.Replan, DR.Waits
    local left = RP and RP.RetakeWait and RP.RetakeWait(s.q) or 0
    if left <= 0 then left = (W and W.Escort(s.q) or 240) - (now - w.waitT) end
    local n = max(1, floor(left / 60 + 0.5))
    if n ~= w.n then
      w.n = n
      w.wp.act = format("Wait for %s (~%d min, another player has it)", w.name, n)
    end
  elseif w.waitT then
    w.waitT, w.n, w.wp.act = nil, nil, nil
    if w.seenT == now and DR.RecDecision then DR:RecDecision("escort", nil, s.q, format("%s is back: take the escort", w.name)) end
  end
  return w.wp
end

-- Live's tick: the escort's waypoint (prio PRIO) or nil. run = true on a running escort's (it beats the town stop).
function E:Tick(map, px, py, now)
  if not E.seeded and DR.Data.Quests() then E.Seed(now) end
  local q = E.RunningQ(now)
  local s = Live.step
  if s ~= self.stepRef then
    self.stepRef = DR.Data.Quests() and s or nil -- (without QuestieDB yet: looked at again next tick)
    self.stepE = type(s) == "table" and s.type == "ACCEPT" and s.q and s.map and s.x and s.y and E.Of(s.q) or false
  end
  if not (q or self.stepE) then
    if self.watch then self.watch = nil end
    return nil
  end
  if plain(IsInInstance) then return nil end -- a dungeon's escort: the dungeon card leads
  if q then return runWp(q, map, px, py) end
  return acceptWp(s, self.stepE, map, px, py, now)
end

DR:On("QUEST_ACCEPTED", function(_, a, b)
  local q = tonumber(DR.Plain(b or a))
  if not (q and E.Of(q)) then return end
  E.running[q], E.watch = GetTime(), nil
  C_Timer.After(1, DR.Safe("live escort focus", function() E.Focus(q) end))
end)
