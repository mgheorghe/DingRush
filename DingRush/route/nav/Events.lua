-- Nav, part 6/9 (#153): the ticker, events, auto quest, /dr ask, commands, login.
local _, DR = ...
local Nav = DR.Nav
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, tostring, type, ipairs = string.format, tonumber, tostring, type, ipairs
local concat, tremove = table.concat, table.remove
-- #153: the earlier parts' locals (Nav._)
local say, myLevel, myXP, myXPMax, flag = Nav._.say, Nav._.myLevel, Nav._.myXP, Nav._.myXPMax, Nav._.flag
local HEARTHSTONE_SPELL = Nav._.HEARTHSTONE_SPELL
local settings, state, forChar = Nav._.settings, Nav._.state, Nav._.forChar
local hasPos, hearthCooldown, turnedIn, inLog = Nav._.hasPos, Nav._.hearthCooldown, Nav._.turnedIn, Nav._.inLog
local wasSkipped = Nav._.wasSkipped
-- Ticker: distance, arrival, taxi, pace
-- Seconds with no movement, combat or XP (0 while active); AFK counts as idle (1e9) (#66).
function Nav:IdleSec()
  local now = GetTime()
  local idle = max(0, now - Nav._.lastActive)
  if flag(UnitIsAFK) then idle = max(idle, 1e9) end
  return idle
end

local tickN, wasOnTaxi = 0, false
function Nav:Tick()
  tickN = tickN + 1
  if self.tailDue then self:StepTail() end -- (#203: a route install's step change not made yet)
  local now = GetTime()
  local spd = DR.Speed()
  local moving = spd == nil and true or spd > 0 -- unknown (secret in combat) counts as active
  local onTaxi = flag(UnitOnTaxi)
  if moving or onTaxi or flag(UnitAffectingCombat) or now - Nav._.lastXPTime < 5 then
    Nav._.lastActive = now
  end
  -- Travel speed for the Hearthstone estimates: smoothed moving speed (mounted counts), never a taxi.
  if spd and spd > 0 and not onTaxi then
    self.moveSpeed = min(20, (self.moveSpeed or spd) * 0.8 + spd * 0.2)
  end
  if now - Nav._.lastActive <= 120 and not flag(UnitIsAFK) then
    self.session.active = self.session.active + 1
  end
  local n = state()
  if n then -- #177: the same table, not a new one every second
    local p = type(n.pace) == "table" and n.pace or {}
    p.gain, p.active, p.t = self.session.gain, self.session.active, time()
    n.pace = p
  end
  if tickN % 10 == 0 then self:PaceSample() end
  self:PollXP()

  local s = self:Current()
  if wasOnTaxi and not onTaxi and s and s.type == "FLY" and s.mode ~= "boat" then
    self.flags.landed = true
    self:SoonCheck(1)
  end
  if wasOnTaxi and not onTaxi then self:SoonRelocated("a flight landing") end -- #162
  wasOnTaxi = onTaxi

  local dead = Nav.PlayerDead() -- #135: quests, errands and the router wait while you're dead
  -- #177: with /dr debug on each part is timed (DR.Perf, /dr perf); otherwise plain calls
  local T = DR.Perf and DR.Perf.Time or function(_, fn, ...) return fn(...) end
  if tickN % 2 == 0 and not dead then T("nav: check", self.Check, self) end
  if tickN % 5 == 0 and not dead then
    T("nav: catch up", self.CatchUp, self)
    T("nav: focus", self.FocusTick, self)
    T("nav: reroute", self.Reroute, self, false)
    T("nav: adjust", self.Adjust, self)
    local okH, errH = pcall(T, "nav: hearth", self.HearthTick, self) -- Hearthstone use / bind advice
    if not okH then DR:Error("nav hearth advice", errH) end
    local okR, errR = pcall(T, "nav: router", self.RouterTick, self) -- per-step router rules: contest, leave rule, what asks for a plan
    if not okR then DR:Error("nav router", errR) end
  end
  if tickN % 2 == 1 then
    local okS, errS = pcall(Nav.LearnSubzone) -- subzone names by position, for the window's where row
    if not okS then DR:Error("nav subzone", errS) end
  end
  self:UpdateArrow(false) -- follows DR.Live's waypoint when it has one
  if tickN % 2 == 0 and DR.AdviceScan then DR:AdviceScan(self) end -- ad/ao records (#43)
  if tickN % 5 == 0 then self:WatchQuestieFocus(); self:ApplyQuestieFocus() end
  if DR.UI then T("nav: window", DR.UI.TickSoon or DR.UI.Soon, DR.UI) end -- #234 slices; #1009: only when an input moved
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
DR:On("QUEST_ACCEPTED", function(_, a, b)
  local q = b or a
  if type(q) == "number" then Nav.accepted[q] = true; Nav.acceptedAt[q] = GetTime() end
  Nav:SoonCheck()
end)
DR:On("QUEST_TURNED_IN", function(_, q)
  if type(q) == "number" then Nav.turned[q] = true; Nav.turnedAt[q] = GetTime() end
  Nav:SoonCheck()
end)
DR:On("QUEST_REMOVED", function(_, q)
  if type(q) == "number" then Nav.accepted[q] = nil end
  Nav:SoonCheck(1.2)
end)
DR:On("QUEST_LOG_UPDATE", function() Nav:SoonCheck() end)
DR:On("PLAYER_XP_UPDATE", function() Nav:PollXP() Nav:SoonCheck() end)
DR:On("PLAYER_LEVEL_UP", function()
  C_Timer.After(1, DR.Safe("nav level up", function()
    Nav:PollXP() Nav:Check() Nav:Adjust()
    Nav:RouterLevelUp() -- deferrals that lift, gate guard
  end))
end)
-- #162: NOW looked at again shortly after a hearth, a flight landing or a new zone (Nav:Relocated); one call per burst
local relocWhy
function Nav:SoonRelocated(why)
  if relocWhy then return end
  relocWhy = why
  C_Timer.After(2, DR.Safe("nav relocated", function()
    local w = relocWhy
    relocWhy = nil
    Nav:Relocated(w)
  end))
end
DR:On("ZONE_CHANGED_NEW_AREA", function() Nav:SoonCheck(1) Nav:SoonRelocated("a new zone") end)
DR:On("ZONE_CHANGED", function() Nav:SoonCheck(1) end)
DR:On("BAG_UPDATE_DELAYED", function()
  local s = Nav:Current()
  if s and s.type == "BUY" then Nav:SoonCheck() end
end)

DR:On("HEARTHSTONE_BOUND", function()
  local s = Nav:Current()
  if s and s.type == "BIND" then Nav.flags.bound = true; Nav:SoonCheck() end
  -- Where you bound is where the Hearthstone takes you: learn the spot for that bind name.
  C_Timer.After(0.5, DR.Safe("nav bind learn", function() Nav:LearnBindSpot() end))
end)

DR:On("PLAYER_LOGOUT", DR.Safe("nav logoff mark", function() Nav:LogoffMark() end)) -- #60: LOGOFF done at its inn

DR:On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if DR.Plain(unit) ~= "player" or DR.Plain(spellID) ~= HEARTHSTONE_SPELL then return end
  Nav:HearthCast()
  Nav:SoonRelocated("the Hearthstone") -- #162
  local s = Nav:Current()
  if s and s.type == "HEARTH" then
    local f = Nav.flags
    C_Timer.After(2, DR.Safe("nav hearth", function()
      if Nav.flags == f then f.hearthed = true; Nav:Check() end
    end))
  end
end)

DR:On("TRAINER_SHOW", function() Nav.trainerNpc = DR.NpcID and DR.NpcID("npc") end)
DR:On("TRAINER_CLOSED", function()
  local s = Nav:Current()
  if not s or s.type ~= "TRAIN" then return end
  local d = Nav.StepDistance(s)
  if not s.npc or Nav.trainerNpc == s.npc or (d and d <= Nav.CoreK.TRAINER_YARDS) then
    Nav.flags.trained = true
    Nav:SoonCheck()
  end
end)

DR:On("TAXIMAP_OPENED", function()
  local okT, errT = pcall(Nav.TaxiNote, Nav) -- #170: far hand-ins that are not on the route now
  if not okT then DR:Error("nav taxi note", errT) end
  local s = Nav:Current()
  if not s or s.type ~= "GETFP" then return end
  local id = DR.NpcID and DR.NpcID("npc")
  local d = Nav.StepDistance(s)
  if (s.npc and id == s.npc) or (d and d <= Nav.CoreK.FP_YARDS) or not Nav.HasPos(s) then
    Nav.flags.gotFP = true
    Nav:SoonCheck()
  end
end)

DR:On("PLAYER_ENTERING_WORLD", function()
  local inInstance = IsInInstance and IsInInstance() and true or false
  local s, f = Nav:Current(), Nav.flags
  if s and s.type == "DUNGEON" then
    if inInstance then f.inInstance = true
    elseif f.inInstance and not flag(UnitIsDeadOrGhost) then
      f.inInstance = false
      f.leftInstance = true
    end
  end
  if Nav.hearthLanding then
    C_Timer.After(1, DR.Safe("nav hearth landing", function() Nav:LearnLanding() end))
  end
  Nav:SoonCheck(2)
end)

DR:On("CHAT_MSG_COMBAT_XP_GAIN", function(_, msg)
  msg = DR.Plain(msg)
  local xp = type(msg) == "string" and msg:match("dies, you gain (%d+) experience")
  if not xp then return end
  Nav.killT = GetTime() -- #170: a kill, a grind's too, counts as working (Nav:Working)
  local k = Nav.kills
  k[#k + 1] = tonumber(xp)
  while #k > Nav.CoreK.KILL_RING do tremove(k, 1) end
end)

---------------------------------------------------------------------------
-- Auto quest: route quests only, Shift bypasses, never from another player
---------------------------------------------------------------------------
local tried = {}     -- questID -> GetTime() we last selected it in a gossip/greeting
local tagSaid = {}   -- npc guid -> GetTime() of the last tag line

local function autoOn()
  if not (Nav.route ~= nil and settings().autoQuest) then return false end
  if IsShiftKeyDown and IsShiftKeyDown() then
    if DR.Override then DR:Override("shift", GetQuestID and DR.Plain(GetQuestID()) or nil) end -- ov record (#43)
    return false
  end
  return true
end

-- A player sharing a quest (or anything with an unreadable GUID) is never automated.
local function fromOtherPlayer(unit)
  local g = UnitGUID and UnitGUID(unit)
  if g == nil then return false end
  if issecretvalue and issecretvalue(g) then return true end
  local kind = strsplit("-", g)
  return kind == "Player" and g ~= UnitGUID("player")
end

function Nav:WantAccept(q)
  local at = q and self.acceptAt[q]
  if not at then return false, "skip" end
  if inLog(q) or turnedIn(q) then return false, "have" end
  local n = state()
  if wasSkipped(at) or (n and n.failed and n.failed[q]) then return false, "skip" end
  if self:Dead(self.steps[at], at) then return false, "skip" end
  if n and at > n.step + Nav.CoreK.ACCEPT_AHEAD then return false, "later" end
  return true, "take"
end

function Nav:WantTurnIn(q)
  if q ~= nil and DR.Only and DR.Only.Active() then return true end -- #839: every complete quest is handed in
  return q ~= nil and self.turninAt[q] ~= nil
end

local function recent(q)
  return tried[q] and GetTime() - tried[q] < 30
end

local function questByTitle(title, want)
  local list = title and Nav.byName[title:lower()]
  if not list then return nil end
  for _, q in ipairs(list) do
    if want(q) then return q end
  end
  return nil
end

-- Unavailable quests: at the ACCEPT step's NPC, a full quest list (gossip or greeting) without the quest means it can't
-- be taken. A directly opened detail window is no verdict (#92: after an auto turn-in the NPC opens the chain's next
-- quest at once). Object givers (`object`, or a numeric `obj` on ACCEPT) are never judged.
local function atStepGiver(s, unit, requireId)
  if s.object or type(s.obj) == "number" then return false end
  local id = DR.NpcID and DR.NpcID(unit)
  if s.npc then return id ~= nil and id == s.npc end
  if requireId then return false end
  local d = Nav.StepDistance(s)
  return d ~= nil and d <= Nav.CoreK.GIVER_YARDS
end

-- #89: every ACCEPT ahead at this NPC is judged (the current step; a later one only when takeable now). DR.Replan drops
-- the quest with its chain and asks the live router; a quest seen offered lifts an earlier block.
-- Registered as NavEvents (#261).
Nav.EventsK = { OFFER_AHEAD = 60 }
function Nav:CheckOffered(unit, offered, requireId)
  local n = state()
  if not (n and self.route) then return end
  local RP = DR.Replan
  local npc = DR.NpcID and DR.NpcID(unit)
  if RP and RP.Dialog then RP:Dialog(npc) end
  -- A later accept is judged only while no turn-in is still due before it: a turn-in can unlock it
  -- in ways the quest data doesn't know (Forever).
  local blocked, due = {}, false
  for j = n.step, min(#self.steps, n.step + Nav.EventsK.OFFER_AHEAD) do
    local s = self.steps[j]
    local q = s and s.type == "ACCEPT" and s.q
    if q and not blocked[q] and not (inLog(q) or turnedIn(q)) and atStepGiver(s, unit, requireId or j ~= n.step) then
      if offered(q, (s.name or Nav.QuestName(q)):lower()) then
        if RP and RP.Seen then RP:Seen(q) end
      elseif not self:Dead(s, j) and (j == n.step or (not due and self:Ready(s, j))) then
        blocked[q] = true
        blocked[#blocked + 1] = q
      end
    end
    if s and s.type == "TURNIN" and s.q and not turnedIn(s.q) and not (n.failed and n.failed[s.q]) then due = true end
  end
  if #blocked == 0 then return end
  if RP and RP.Block then
    local name = DR.Plain(UnitName and UnitName(unit))
    RP:Block(blocked, "offered", { npc = npc, npcName = type(name) == "string" and name or nil })
    return
  end
  for _, q in ipairs(blocked) do self:Fail(q, "not offered by this NPC") end
  n.hold = nil
  self:SkipSatisfied(false, "unavailable")
  self:StepChanged()
end

local function sayTags(take, later, skip)
  local guid = UnitGUID and UnitGUID("npc") or "?"
  if issecretvalue and issecretvalue(guid) then guid = "?" end
  if tagSaid[guid] and GetTime() - tagSaid[guid] < 30 then return end
  if #take + #later + #skip == 0 then return end
  tagSaid[guid] = GetTime()
  local parts = {}
  if #take > 0 then parts[#parts + 1] = "|cff40ff40take:|r " .. concat(take, ", ") end
  if #later > 0 then parts[#parts + 1] = "|cffffff00later:|r " .. concat(later, ", ") end
  if #skip > 0 then parts[#parts + 1] = "|cff999999skip:|r " .. concat(skip, ", ") end
  say(concat(parts, " | "))
end

DR:On("GOSSIP_SHOW", function()
  if not Nav.route or not C_GossipInfo then return end
  local auto = autoOn()
  if auto and C_GossipInfo.GetActiveQuests and C_GossipInfo.SelectActiveQuest then
    for _, info in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
      local q = info.questID
      if info.isComplete and Nav:WantTurnIn(q) and not recent(q) then
        tried[q] = GetTime()
        C_GossipInfo.SelectActiveQuest(q)
        return
      end
    end
  end
  if not C_GossipInfo.GetAvailableQuests then return end
  local list = C_GossipInfo.GetAvailableQuests() or {}
  -- #660: a quest on the active list is taken (the gossip reopens before the log has it): offered too
  local active = C_GossipInfo.GetActiveQuests and C_GossipInfo.GetActiveQuests() or {}
  Nav:CheckOffered("npc", function(q, name)
    for _, l in ipairs({ list, active }) do
      for _, info in ipairs(l) do
        if info.questID == q or (info.title and info.title:lower() == name) then return true end
      end
    end
    return false
  end, false)
  local take, later, skip, first = {}, {}, {}, nil
  for _, info in ipairs(list) do
    local q = info.questID
    local ok, why = Nav:WantAccept(q)
    local title = info.title or Nav.QuestName(q)
    if ok then
      take[#take + 1] = title
      if not first and not recent(q) then first = q end
    elseif why == "later" then
      later[#later + 1] = title
    else
      skip[#skip + 1] = title
    end
  end
  sayTags(take, later, skip)
  if auto and first and C_GossipInfo.SelectAvailableQuest then
    tried[first] = GetTime()
    C_GossipInfo.SelectAvailableQuest(first)
  end
end)

-- Old-style quest greeting (NPCs without gossip): IDs where Forever gives them, else titles.
DR:On("QUEST_GREETING", function()
  if not Nav.route or not GetNumActiveQuests then return end
  local auto = autoOn()
  if auto and SelectActiveQuest and GetActiveTitle then
    for i = 1, GetNumActiveQuests() do
      local title, isComplete = GetActiveTitle(i)
      local q = GetActiveQuestID and GetActiveQuestID(i)
      if not q or q == 0 then q = questByTitle(title, function(x) return Nav:WantTurnIn(x) end) end
      if isComplete and Nav:WantTurnIn(q) and not recent(q) then
        tried[q] = GetTime()
        SelectActiveQuest(i)
        return
      end
    end
  end
  if not GetNumAvailableQuests then return end
  local list = {}
  for i = 1, GetNumAvailableQuests() do
    local title = GetAvailableTitle and GetAvailableTitle(i) or "?"
    local q = GetAvailableQuestInfo and select(5, GetAvailableQuestInfo(i))
    if type(q) ~= "number" or q == 0 then q = questByTitle(title, function(x) return Nav.acceptAt[x] ~= nil end) end
    list[i] = { q = q, title = title }
  end
  local taken = {} -- #660: a quest on the active list is taken (the log may not have it yet): offered too
  for i = 1, GetActiveTitle and GetNumActiveQuests() or 0 do
    taken[i] = { q = GetActiveQuestID and GetActiveQuestID(i), title = GetActiveTitle(i) }
  end
  Nav:CheckOffered("npc", function(q, name)
    for _, l in ipairs({ list, taken }) do
      for _, e in ipairs(l) do
        if e.q == q or (type(e.title) == "string" and e.title:lower() == name) then return true end
      end
    end
    return false
  end, false)
  local take, later, skip, firstIndex, firstQ = {}, {}, {}, nil, nil
  for i, e in ipairs(list) do
    local title, q = e.title, e.q
    local ok, why = Nav:WantAccept(q)
    if ok then
      take[#take + 1] = title
      if not firstIndex and not recent(q) then firstIndex, firstQ = i, q end
    elseif why == "later" then
      later[#later + 1] = title
    else
      skip[#skip + 1] = title
    end
  end
  sayTags(take, later, skip)
  if auto and firstIndex and SelectAvailableQuest then
    tried[firstQ] = GetTime()
    SelectAvailableQuest(firstIndex)
  end
end)

DR:On("QUEST_DETAIL", function()
  if not Nav.route or not GetQuestID then return end
  if fromOtherPlayer("questnpc") or fromOtherPlayer("npc") then return end
  local q = GetQuestID()
  -- #92: a detail window opened directly (a single-quest NPC, or the chain's next quest after an auto turn-in) only
  -- says the NPC spoke (the no-dialog check) and this quest is offered (lifts a block on it).
  local RP = DR.Replan
  if RP and RP.Dialog then RP:Dialog(DR.NpcID and DR.NpcID("questnpc")) end
  if q and q ~= 0 and RP and RP.Seen then RP:Seen(q) end
  if not autoOn() then return end
  if not q or q == 0 or not Nav:WantAccept(q) then return end
  if QuestGetAutoAccept and QuestGetAutoAccept() then return end -- the game already took it
  AcceptQuest()
end)

DR:On("QUEST_PROGRESS", function()
  if not autoOn() or not GetQuestID then return end
  local q = GetQuestID()
  if Nav:WantTurnIn(q) and IsQuestCompletable and IsQuestCompletable() then CompleteQuest() end
end)

local function choiceItemID(i)
  local link = GetQuestItemLink and GetQuestItemLink("choice", i)
  local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
  if not id and GetQuestItemInfo then
    local v = select(6, GetQuestItemInfo("choice", i))
    if type(v) == "number" then id = v end
  end
  return id
end

DR:On("QUEST_COMPLETE", function()
  if not GetQuestID then return end
  local q = GetQuestID()
  if not Nav:WantTurnIn(q) then return end
  local n = GetNumQuestChoices and GetNumQuestChoices() or 0
  if n <= 1 then
    if autoOn() then GetQuestReward(1) end
    return
  end
  local step = Nav.steps[Nav.turninAt[q]]
  local want = step and tonumber(step.reward)
  if want and want > 0 then
    for i = 1, n do
      if choiceItemID(i) == want then
        if autoOn() then GetQuestReward(i) end
        return
      end
    end
  end
  -- new #132: the route names no reward (nothing writes step.reward): the gear evaluator picks (an empty slot, an
  -- upgrade, else the best sale) and says which; it takes the reward itself only on a sure empty-slot or upgrade
  -- verdict with every choice loaded.
  local L = DR.Live
  local okP, pick = false, nil
  if L and L.RewardPick and GetQuestItemLink then
    okP, pick = pcall(L.RewardPick, L, n, function(i) return GetQuestItemLink("choice", i) end)
  end
  if okP and type(pick) == "table" then
    say(format("reward for %s: take %s (%s)%s", Nav.QuestName(q), pick.name, pick.why,
      (autoOn() and pick.sure) and "" or " - your pick"))
    if autoOn() and pick.sure then GetQuestReward(pick.index) end
    return
  end
  if autoOn() then say("pick a reward for " .. Nav.QuestName(q) .. " (the route doesn't name one)") end
end)

---------------------------------------------------------------------------
-- /dr ask and answers
---------------------------------------------------------------------------
local function questLogSnapshot()
  local log = {}
  if not (C_QuestLog and C_QuestLog.GetInfo) then return log end
  local infos = DR.QuestLogInfos() -- #186
  for i = 1, infos.n do
    local info = infos[i]
    if info and not info.isHeader and info.questID then
      local parts = {}
      for k, o in ipairs(C_QuestLog.GetQuestObjectives(info.questID) or {}) do
        parts[k] = (o.numFulfilled or 0) .. "/" .. (o.numRequired or 0)
      end
      log[#log + 1] = {
        id = info.questID,
        complete = C_QuestLog.IsComplete(info.questID) and true or false,
        obj = concat(parts, ";"),
      }
    end
  end
  return log
end

function Nav:ShowAnswers()
  local list = forChar(_G.DingRushAnswers)
  if type(list) ~= "table" then return end
  local seen = tonumber(DingRushLog.lastAnswerSeen) or 0
  local newest = seen
  for _, a in ipairs(list) do
    local t = tonumber(a.t) or 0
    if t > seen then
      if a.q then say("|cffffd100Q:|r " .. tostring(a.q)) end
      say("|cff80ff80A:|r " .. tostring(a.a or ""))
      self.answer = a
      if t > newest then newest = t end
    end
  end
  DingRushLog.lastAnswerSeen = newest
  if DR.UI then DR.UI:Refresh() end
end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------
local commands = DR.commands

local function needRoute()
  if Nav.route then return true end
  say("no route for " .. DR.CharKey() .. " in Routes.lua yet")
  return false
end

-- Next/Skip act on what the tile shows: while a side errand has it (a town stop, a trainer, a
-- node, water, a Here pick), they hide that errand for 30 min instead of moving the route under it.
local function dismissErrand()
  local L, U, n = DR.Live, DR.UI, state()
  local s = n and Nav.steps[n.step]
  local e = U and U.Errand and U.Errand(Nav, s)
  if not (e and L and L.DismissErrand) then return false end
  local ride = e.kind == "ride" and type(e.ride) == "table" and e.ride or nil
  if ride and ride.riding then
    -- #171: in the air or on board there is nothing to hide: the step comes once you arrive
    say(format("%s: on the way already - Next/Skip act on the step once you arrive", tostring(e.head or e.title)))
    return true
  end
  if not L:DismissErrand(e) then return false end
  if ride then
    -- #171: Skip on the ride means "not this ride": the step with its own way; Skip again skips the step
    say(format("%s: not taking this ride for 30 min - the step's own way now; Skip again skips the step",
      tostring(e.head or e.title or "the ride")))
  else
    say(format("%s: hidden for 30 min - back to the route", tostring(e.head or e.title or "errand")))
  end
  local ok, err = pcall(L.Tick, L)
  if not ok then DR:Error("dismiss tick", err) end
  Nav:UpdateArrow(true)
  if U.Refresh then U:Refresh() end
  return true
end
Nav.DismissErrand = dismissErrand
-- #135: dead or a ghost, Next / Skip swap the corpse run and the spirit healer (the route waits)
local function deathSwap()
  local D = DR.Death
  if not (D and D.Swap) then return false end
  local ok, v = pcall(D.Swap, D)
  if not ok then DR:Error("death swap", v) return false end
  return v and true or false
end
commands.next = function() if needRoute() and not deathSwap() and not dismissErrand() then Nav:Next("next") end end
commands.skip = function() if needRoute() and not deathSwap() and not dismissErrand() then Nav:Next("skip") end end
commands.back = function()
  if not needRoute() then return end
  local n = state()
  Nav:Go(n.step - 1, "back")
end
commands["goto"] = function(rest)
  if not needRoute() then return end
  local i = tonumber(rest)
  -- #216: a place or a quest (route/nav/Goto.lua)
  if not i then if DR.Goto then DR.Goto.Command(rest) else say("usage: /dr goto <step number>") end return end
  Nav:Go(floor(i), "goto")
end
commands.reroute = function()
  if not needRoute() then return end
  if not Nav:Reroute(true) then say("no closer steps ready; keeping the route order") end
end

commands.sync = function()
  if not needRoute() then return end
  local n = state()
  n.hold = nil
  if Nav:SkipSatisfied(true) then Nav:StepChanged() end
  say("at step " .. n.step)
end

local function stepLine(i)
  local s = Nav.steps[i]
  if not s then return nil end
  local t, what = Nav:StepTitle(s)
  if s.q then what = Nav.ChatName(s.q, what) end -- #143: "[26] Name"
  local where = hasPos(s) and format(" (%.1f, %.1f)", s.x, s.y) or (s.noPos and " (no map position)") or "" -- #13
  local note = s.hint or s.note -- #1224: a plan step's text is its hint
  return format("%d. %s %s%s%s", i, t, what, where, note and (" - " .. note) or "")
end
Nav.StepLine = stepLine

commands.route = function()
  if not needRoute() then return end
  local n = state()
  for i = n.step, min(#Nav.steps, n.step + 9) do say(stepLine(i)) end
  if n.step > #Nav.steps then say("no steps left; the next leg is being planned") end
end

-- #296: leads with the arrival at 60 and the drift against the plan, then the XP/h as readouts.
commands.pace = function()
  local PP = DR.PlanPage
  local forms = PP and PP.Active and PP.Eta(PP.Active())
  if forms then
    local drift = Nav.DriftNow and Nav.DriftNow()
    local words = DR.UI and DR.UI.DriftWords and DR.UI.DriftWords(drift)
    say(format("%s%s", forms[#forms] .. " of play", words and (" 9483 " .. words) or ""))
  end
  local xph, activeMin = Nav:Pace()
  local pred = Nav.route and DR.PlanXPH(Nav.route) -- new #158: the panel's Plan
  say(format("readout: %s XP/h over %d active min (plan %s); %s XP this session",
    Nav.FmtK(xph), floor(activeMin), pred and Nav.FmtK(pred) or "-", Nav.FmtK(Nav.session.gain)))
end

commands.auto = function()
  local s = DingRushDB.settings
  s.autoQuest = not s.autoQuest
  say("auto accept/turn-in for route quests " .. (s.autoQuest and "on" or "off"))
end

commands.ask = function(rest)
  if not rest or rest == "" then say("usage: /dr ask <question>") return end
  local m, x, y = DR.Pos()
  local n = state()
  local xph, activeMin = Nav:Pace()
  DingRushLog.asks = DingRushLog.asks or {}
  local asks = DingRushLog.asks
  DR.CapList(asks, DR.MAX_ASKS - 1) -- #96: the newest few; Claude reads them after the reload
  asks[#asks + 1] = {
    t = time(), text = rest, char = DR.CharKey(),
    state = {
      level = myLevel(), xp = myXP(), xpMax = myXPMax(),
      rested = GetXPExhaustion() or 0, map = m, x = x, y = y,
      zone = GetRealZoneText and GetRealZoneText(), subzone = GetSubZoneText and GetSubZoneText(),
      step = n and n.step, route = n and n.route, bind = GetBindLocation and GetBindLocation(),
      money = GetMoney and GetMoney(), xph = floor(xph), activeMin = floor(activeMin),
      log = questLogSnapshot(), hearthCD = floor(hearthCooldown() or 0),
    },
  }
  DR:Rec("note", "ask: " .. rest, DR.Pos())
  say("saved; reloading so Claude can read it")
  ReloadUI()
end

-- Bare /dr lists the commands (/dr window shows or hides the window); everything else goes to Core's dispatcher.
local coreStatus = commands.status
commands.window = function() if DR.UI then DR.UI:Toggle() else commands.status("") end end
commands.status = function(rest)
  coreStatus(rest)
  local n = state()
  if Nav.route and n then
    say(format("route %s: step %d/%d, made %s", Nav.key, n.step, #Nav.steps, date("%m-%d %H:%M", Nav.route.made or 0)))
  else
    say("no route for " .. DR.CharKey())
  end
end
local coreSlash = SlashCmdList.DINGRUSH
SlashCmdList.DINGRUSH = function(msg)
  if not msg or msg:match("^%s*$") then
    commands.help("")
    return
  end
  coreSlash(msg)
end

---------------------------------------------------------------------------
-- Login
---------------------------------------------------------------------------
DR:On("PLAYER_LOGIN", function()
  local n = DingRushLog and DingRushLog.nav
  -- A /reload (e.g. from /dr ask) keeps this session's pace.
  if type(n) == "table" and type(n.pace) == "table" and time() - (n.pace.t or 0) < 300 then
    Nav.session.gain = tonumber(n.pace.gain) or 0
    Nav.session.active = tonumber(n.pace.active) or 0
  end
  if DingRushDB.settings.autoReroute == nil then DingRushDB.settings.autoReroute = true end
  for _, k in ipairs({ "autoSellJunk", "autoRepair", "questieFocus" }) do
    if DingRushDB.settings[k] == nil then DingRushDB.settings[k] = true end
  end
  local step = DR.Perf.Step -- #1012: each step timed in debug mode
  step("Nav:Load", Nav.Load, Nav)
  step("Nav:PollXP", Nav.PollXP, Nav)
  if DR.UI then step("UI:Create", DR.UI.Create, DR.UI, true) end -- #1012: its parts in the frames after
  Nav.stepStartT = GetTime()
  C_Timer.After(3, DR.Safe("nav start", function()
    -- The quest log is loaded by now, so "not in the log" means abandoned.
    Nav.logReady = true
    Nav:ScanProgress() -- baseline for objective-progress focus
    if DR.Only and DR.Only.Active() then -- #839: the list's steps again, from the loaded log
      local ok, err = pcall(DR.Only.Install, "log ready")
      if not ok then DR:Error("only install", err) end
    end
    if Nav.route and DR.Goto then -- #216: /dr goto's steps on a route that came new with the login
      local ok, err = pcall(DR.Goto.Ensure)
      if not ok then DR:Error("goto ensure", err) end
    end
    if Nav.route then
      Nav:SkipSatisfied(true)
      Nav:StepChanged()
    end
    Nav:ShowAnswers()
  end))
  C_Timer.NewTicker(1, DR.Safe("nav tick", function()
    if DR.Perf then DR.Perf.Time("nav tick", Nav.Tick, Nav) else Nav:Tick() end -- #177: timed with /dr debug on
  end))
end)


-- Abandon quest q: select it, then SetAbandonQuest + AbandonQuest (C_QuestLog's where the client has them, else the
-- old globals). -> true when the calls were made (QUEST_REMOVED follows). Used by the drop offer and a failed quest
-- (new #61, Replan:QuestFailed).
function Nav.AbandonQuest(q)
  local QL = C_QuestLog
  local idx = QL and QL.GetLogIndexForQuestID and QL.GetLogIndexForQuestID(q)
  if not idx then return false end
  local setA = QL.SetAbandonQuest or SetAbandonQuest
  local doA = QL.AbandonQuest or AbandonQuest
  if not (setA and doA) then return false end
  local ok = pcall(function()
    if QL.SetSelectedQuest then QL.SetSelectedQuest(q)
    elseif SelectQuestLogEntry then SelectQuestLogEntry(idx) end
    setA()
    doA()
  end)
  return ok
end

-- Abandon quests (from the drop offer); runs from a click, so it's a hardware event.
function Nav:DropQuests(ids)
  local n = 0
  for _, q in ipairs(ids or {}) do
    if Nav.AbandonQuest(q) then
      n = n + 1
      DR:Rec("note", "dropped " .. q, DR.Pos())
    end
  end
  DR.Print(format("dropped %d quest%s", n, n == 1 and "" or "s"))
  if DR.RecUI then DR:RecUI("drop", n) end
  if DR.Waste and DR.Waste.Forget then DR.Waste:Forget() end -- #68: re-evaluate the log
  self.dropOffer = nil
end

