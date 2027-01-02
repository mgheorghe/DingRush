-- Recorder, part 1/5 (#153): sessions, quests, XP, fights, loot, deaths, travel, visits and buffs.
-- Record kinds and their fields (tools/ingest.py parses them): docs/RECORDS.md.

local _, DR = ...
local Recorder = { _ = {} }; DR.Recorder = Recorder
local Rec = function(...) DR:Rec(...) end
local Pos = DR.Pos
local tonumber, GetTime = tonumber, GetTime

local function npcID(unit)
  local guid = DR.Plain(UnitGUID(unit or "npc"))
  if type(guid) ~= "string" then return nil end
  local kind, _, _, _, _, id = strsplit("-", guid)
  if kind == "Creature" or kind == "GameObject" then return tonumber(id) end
  return nil
end
DR.NpcID = npcID

-- #267: the quest dialog's NPC (RecorderSurvey), for an accept or hand-in whose "npc" unit is gone
local function dialogNpc(kind, q)
  local f = DR.SurveyDialogNpc
  return f and f(kind, q) or nil
end

-- the subzone and inside or out where you are now (nil, nil when unknown), for the qa / qt / v records
local function where()
  local sub = GetSubZoneText and DR.Plain(GetSubZoneText())
  if type(sub) ~= "string" or sub == "" then sub = nil end
  local ind
  if IsIndoors then
    local ok, v = pcall(IsIndoors)
    v = ok and DR.Plain(v)
    if v ~= nil then ind = v and 1 or 0 end
  end
  return sub, ind
end

-- a window opened at an NPC (#1444: with the subzone and indoors, for tools/hintgen.py's "Inside, ")
local function visit(kind, id)
  local m, x, y = Pos()
  Rec("v", kind, id, m, x, y, where())
end

-- #369: XP the bar gained that no k/xo record names (discovery and the like): kept as the x record's last field.
local itemisedXP, lastBar = 0, nil
local function snapshotXP(kind)
  local lv, xp, mx = UnitLevel("player"), UnitXP("player"), UnitXPMax("player")
  local gap
  if lastBar and type(xp) == "number" and type(lv) == "number" then
    local gain = xp - lastBar.xp + (lv > lastBar.lv and lastBar.max or 0)
    gap = gain - itemisedXP
  end
  lastBar, itemisedXP = { lv = lv, xp = xp, max = mx }, 0
  Rec(kind, lv, xp, mx, GetXPExhaustion() or 0, gap)
end

-- Hearthstone cooldown: remaining seconds (0 = ready) and its duration (0 when ready: the API
-- only gives it while running). nil, nil when the API is missing or secret.
local HEARTHSTONE_ITEM, HEARTHSTONE_SPELL = 6948, 8690
local function hearthCD()
  local f = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
  if not f then return nil, nil end
  local ok, start, dur = pcall(f, HEARTHSTONE_ITEM)
  if not ok then return nil, nil end
  start, dur = DR.Plain(start), DR.Plain(dur)
  if type(start) ~= "number" or type(dur) ~= "number" then return nil, nil end
  if start == 0 or dur <= 1.5 then return 0, 0 end -- ready (1.5 s is the global cooldown)
  return math.max(0, start + dur - GetTime()), dur
end

-- The play-record budget is DR.Recs.Cap, by bytes (#1026). The completed-quest list is
-- kept once (SnapshotQuestState).
do
  function DR.SessionRecords()
    local n = 0
    for _, s in ipairs(DingRushLog and DingRushLog.sessions or {}) do n = n + DR.Recs.Count(s) end
    return n
  end
  function DR:CapSessions()
    return DR.Recs.CapLog()
  end

  -- Old-format sessions carry their own `done`: where each list contains the one before they become deltas
  -- (tools/ingest.py dr_sessions rebuilds them); a list that loses a quest stops the conversion.
  function DR:MigrateDone()
    local log = DingRushLog
    if type(log) ~= "table" or log.done ~= nil or type(log.sessions) ~= "table" then return false end
    local prev, any = {}, false
    for _, s in ipairs(log.sessions) do
      if type(s) == "table" and type(s.done) == "table" then
        local now = {}
        for _, q in ipairs(s.done) do now[q] = true end
        for q in pairs(prev) do if not now[q] then return false end end
        prev, any = now, true
      end
    end
    if not any then return false end
    prev = {}
    local full = {}
    for _, s in ipairs(log.sessions) do
      if type(s) == "table" and type(s.done) == "table" then
        local add = {}
        for _, q in ipairs(s.done) do
          if not prev[q] then prev[q] = true add[#add + 1] = q end
        end
        s.doneAdd, s.done = add, nil
      end
    end
    for q in pairs(prev) do full[#full + 1] = q end
    table.sort(full)
    log.done = full
    return true
  end
end

function DR:OnSessionStart()
  if DR.StayReset then DR:StayReset() end
  local ok, err = pcall(DR.CapSessions, DR)
  if not ok then DR:Error("cap sessions", err) end
  ok, err = pcall(DR.MigrateDone, DR)
  if not ok then DR:Error("migrate done", err) end
  Rec("s", UnitLevel("player"), UnitXP("player"), UnitXPMax("player"), GetXPExhaustion() or 0,
    GetMoney(), GetBindLocation(), Pos())
  if self.EconStart then self:EconStart() end
  if DR.Survey then DR.Survey.SessionStart(self.session) end -- #267: the client build
  self:ScanQuestLog(true)
  self:SnapshotQuestState()
  self:StartPositionTicker()
  self:StartFightTicker()
  -- the planner's initial hearth_ready; item cooldowns can arrive a moment after login
  C_Timer.After(3, DR.Safe("hearth cooldown at start", function()
    local rem, dur = hearthCD()
    if rem then Rec("hc", math.floor(rem + 0.5), math.floor(dur + 0.5)) end
  end))
  for slot = 1, 19 do
    local id = GetInventoryItemID("player", slot)
    if id then
      local link = GetInventoryItemLink("player", slot)
      local ilvl = link and select(4, (C_Item and C_Item.GetItemInfo or GetItemInfo)(link))
      Rec("eq", slot, id, ilvl)
    end
  end
  if DR.GearSnapshot then DR:GearSnapshot("login") end -- #343
  if DR.TalentLogin then DR.TalentReset(); DR:TalentLogin() end -- #490, #607
  if DR.RequestPlayed then DR:RequestPlayed() end -- #496
  if DR.StatsQueue then DR.StatsQueue("login") end -- #495
  if DR.BagsSnapshot then DR.BagsReset(); if not DR:BagsSnapshot("login") then DR.BagsQueue("login", 30) end end -- #489
  if DR.PetSnapshot then DR.PetReset(); DR.PetQueue("login") end -- #498
  if DR.RepSnapshot then DR.RepReset(); DR:RepSnapshot("login") end -- #500
  if DR.GroupQueue then DR.GroupReset(); DR.GroupQueue() end -- #499
  if DR.MountLogin then DR:MountLogin() end -- #1434
end

-- The planner's starting point, in the session table (not records) 2 s after login (the completed list can arrive
-- late): doneAdd / doneDel (or done), log, bind, skills, ranks, talentsFree, maxQuests.
function DR:SnapshotQuestState()
  local s = self.session
  if not s then return end
  C_Timer.After(2, DR.Safe("quest state snapshot", function()
    local done = C_QuestLog.GetAllCompletedQuestIDs and C_QuestLog.GetAllCompletedQuestIDs() or {}
    table.sort(done)
    -- #185: the full list lives once in DingRushLog.done; the session keeps what changed since the last snapshot
    local log = DingRushLog
    if type(log) == "table" then
      local old, now, add, del = {}, {}, {}, {}
      for _, q in ipairs(type(log.done) == "table" and log.done or {}) do old[q] = true end
      for _, q in ipairs(done) do
        now[q] = true
        if not old[q] then add[#add + 1] = q end
      end
      for q in pairs(old) do if not now[q] then del[#del + 1] = q end end
      table.sort(del)
      s.doneAdd, s.doneDel, s.done = add, #del > 0 and del or nil, nil
      log.done = done
    else
      s.done = done
    end
    local log = {}
    local infos = DR.QuestLogInfos() -- #186
    for i = 1, infos.n do
      local info = infos[i]
      if info and not info.isHeader and info.questID then
        local parts = {}
        for k, o in ipairs(C_QuestLog.GetQuestObjectives(info.questID) or {}) do
          parts[k] = (o.numFulfilled or 0) .. "/" .. (o.numRequired or 0)
        end
        log[#log + 1] = {
          id = info.questID, level = info.level,
          complete = C_QuestLog.IsComplete(info.questID) and true or false,
          obj = table.concat(parts, ";"),
        }
      end
    end
    s.log = log
    s.bind = GetBindLocation()
    -- Profession skills, for profession training steps in the planner.
    local skills = {}
    if GetProfessions and GetProfessionInfo then
      for _, idx in pairs({ GetProfessions() }) do
        if idx then
          local name, _, rank, maxRank, _, _, skillLine = GetProfessionInfo(idx)
          if name then skills[#skills + 1] = { name = name, rank = rank, max = maxRank, line = skillLine } end
        end
      end
    elseif GetNumSkillLines and GetSkillLineInfo then
      for k = 1, GetNumSkillLines() do
        local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(k)
        if name and not isHeader and maxRank and maxRank > 1 then
          skills[#skills + 1] = { name = name, rank = rank, max = maxRank }
        end
      end
    end
    s.skills = skills
    -- Highest rank of every ranked spell and the unspent talent points: the planner's character power (#59).
    local ranks = {}
    if GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemName then
      for tab = 1, GetNumSpellTabs() do
        local _, _, offset, n = GetSpellTabInfo(tab)
        for i = (offset or 0) + 1, (offset or 0) + (n or 0) do
          local name, sub = GetSpellBookItemName(i, BOOKTYPE_SPELL or "spell")
          local r = type(sub) == "string" and tonumber(sub:match("(%d+)")) or nil
          if name and r and r > (ranks[name] or 0) then ranks[name] = r end
        end
      end
    end
    s.ranks = ranks
    if UnitCharacterPoints then s.talentsFree = UnitCharacterPoints("player") end
    -- #38: the client's own quest log cap (Forever: 40), for the planner
    local cap = C_QuestLog.GetMaxNumQuestsCanAccept and DR.Plain(C_QuestLog.GetMaxNumQuestsCanAccept())
    if type(cap) == "number" and cap > 0 then s.maxQuests = cap end
  end))
end

---------------------------------------------------------------------------
-- Position
---------------------------------------------------------------------------
function DR:StartPositionTicker()
  if self.ticker then return end
  local last, lastMap = -1000, nil
  self.ticker = C_Timer.NewTicker(1, DR.Safe("position ticker", function()
    local now = GetTime()
    local spd = DR.Speed()
    local moving = spd ~= nil and spd > 0
    local s = DingRushDB.settings
    local due = moving and s.posMoving or s.posIdle
    if DR.U.flag(UnitOnTaxi) then due = 30 end -- -- flags read plain (a secret reads as false, #44)
    local map, x, y = Pos()
    if DR.Survey then due = DR.Survey.Due(due, map, moving) end -- #304: finer inside and in capitals
    if now - last >= due or map ~= lastMap then
      last, lastMap = now, map
      Rec("p", map, x, y, moving, DR.U.flag(UnitIsAFK))
    end
    DR:StayTick(map, x, y, spd) -- -- the stay's seconds, a boat leg, a wait (#74)
  end))
end

---------------------------------------------------------------------------
-- Quests
---------------------------------------------------------------------------
local objState = {}   -- questID -> { [i] = numFulfilled }
local complete = {}   -- questID -> true once objectives are all done
local turnedIn = {}   -- questID -> GetTime() of the turn-in

-- Extras (quests taken by habit at a hub, in no not-done stay and no step of the live route, #115) are kept in
-- DingRushLog.extras[q] = {t, lv, n = progress events, on = those on the path}; "on the path" is told at record time.
-- #227: 1 when most of an extra's progress events were on the path, else 0 (none: 0)
local function extraPath(e)
  local n, on = e.n or 0, e.on or 0
  return (n > 0 and on * 2 >= n) and 1 or 0
end
local function extraSet(create)
  local L = _G.DingRushLog
  if type(L) ~= "table" then return nil end
  if create and type(L.extras) ~= "table" then L.extras = {} end
  return L.extras
end
function DR.IsExtraQuest(q)
  local N = DR.Nav
  if not (N and q) then return false end
  local Pl0 = DR.Plan
  if not (N.route or (Pl0 and Pl0.Get and Pl0.Get())) then return false end -- nothing to be an extra to
  if (N.acceptAt and N.acceptAt[q]) or (N.turninAt and N.turninAt[q]) then return false end
  local Pl = DR.Plan
  local p = Pl and Pl.Get and Pl.Get()
  if p and type(p.stays) == "table" and Pl.QuestStays then
    for _, i in ipairs(Pl.QuestStays(p).any[q] or {}) do
      local st = p.stays[i]
      if st and not st.done then return false end
    end
  end
  return true
end
local function nowProgressed(nowQ)
  if not nowQ then return false end
  local st = objState[nowQ]
  local objs = st and DR.LogObjectives(nowQ)
  for k, o in ipairs(objs or {}) do
    local have = o.numFulfilled or (o.finished and 1 or 0)
    if st[k] and have > st[k] then return true end
  end
  return false
end
-- 1 the same kill counted for NOW (free), 2 you stood inside NOW's area (the seconds are the extra's: res.side),
-- 0 off the path, "" unknown
local function onPath(q, nowQ, nowHit)
  local N = DR.Nav
  if nowQ and nowQ ~= q and nowHit then return 1 end
  local s = N and N.Current and N:Current()
  if not (s and s.map and s.x) then return "" end
  if s.q == q then return 1 end
  local ok, inside = pcall(N.InsideArea, N, s)
  if ok and type(inside) == "boolean" then return inside and 2 or 0 end
  return ""
end

function DR:ScanQuestLog(silent)
  local infos = DR.QuestLogInfos() -- #186
  local ex = extraSet()
  local nowS = (not silent) and DR.Nav and DR.Nav.Current and DR.Nav:Current() or nil
  local nowQ = nowS and nowS.q or nil
  local nowHit = (not silent) and nowQ and nowProgressed(nowQ) or false
  for i = 1, infos.n do
    local info = infos[i]
    if info and not info.isHeader and info.questID then
      local qid = info.questID
      local objs = DR.LogObjectives(qid)
      local st = objState[qid]
      if not st then st = {}; objState[qid] = st end
      if objs then
        for k, o in ipairs(objs) do
          local have = o.numFulfilled or (o.finished and 1 or 0)
          if st[k] and have > st[k] and not silent then
            local m, x, y = Pos()
            local e = ex and ex[qid]
            local op = e and onPath(qid, nowQ, nowHit) or ""
            if e then e.n = (e.n or 0) + 1; if op == 1 or op == 2 then e.on = (e.on or 0) + 1 end end
            Recorder._.progQ = qid -- #1223
            Rec("qp", qid, k, have, o.numRequired, m, x, y, e and 1 or "", op)
            if DR.Place and DR.Place.Progress and not o.skill then DR.Place.Progress(qid, k, m, x, y) end -- #740: learn a use place
            if DR.AdviceHit then DR:AdviceHit("q", qid) end
          end
          st[k] = have
        end
      end
      local done = C_QuestLog.IsComplete(qid)
      if done and not complete[qid] and not silent then
        local m, x, y = Pos()
        local e = ex and ex[qid]
        DR.FlipEvent() -- #1232
        Rec("qc", qid, m, x, y, e and 1 or "", e and onPath(qid, nowQ, nowHit) or "")
        if DR.PlanKinds and DR.PlanKinds.StepDone then DR.PlanKinds.StepDone(qid) end -- #265: an objective's feeder
      end
      complete[qid] = done or nil
    end
  end
end

local scanPending = false
local function queueScan()
  if scanPending then return end
  scanPending = true
  C_Timer.After(0.3, DR.Safe("quest log scan", function()
    scanPending = false
    DR:ScanQuestLog(false)
  end))
end
DR:On("QUEST_LOG_UPDATE", queueScan)
DR:On("UNIT_QUEST_LOG_CHANGED", function(_, unit) if unit == "player" then queueScan() end end)

DR:On("QUEST_ACCEPTED", function(_, a, b)
  local qid = b or a -- Classic passes (logIndex, questID); Mainline passes (questID)
  local m, x, y = Pos()
  local sub, ind = where()
  Rec("qa", qid, UnitLevel("player"), npcID("npc") or dialogNpc("a", qid), m, x, y, sub, ind)
  if DR.IsExtraQuest(qid) then
        -- an extra: marked in its own record (qe) right after the accept, kept for the quest's life
    local e = extraSet(true)
    if e then e[qid] = { t = time(), n = 0, on = 0, lv = UnitLevel("player") } end
    Rec("qe", qid, "a")
  end
  if DR.AdviceHit then DR:AdviceHit("q", qid) end
  objState[qid] = nil
  queueScan()
end)

DR:On("QUEST_TURNED_IN", function(_, qid, xp, money)
  turnedIn[qid] = GetTime()
  local m, x, y = Pos()
  local sub, ind = where()
  local ee = extraSet()
  local e = ee and ee[qid]
  local npc, xpb = npcID("npc") or dialogNpc("t", qid), DR.SurveyXPBuffs and DR.SurveyXPBuffs()
  if xpb then Rec("qt", qid, xp or 0, money or 0, npc, m, x, y, sub, ind, xpb)
  else Rec("qt", qid, xp or 0, money or 0, npc, m, x, y, sub, ind) end
  if e then
    Rec("qe", qid, "t", onPath(qid, nil, false))
    Rec("xq", qid, e.lv or "", xp or 0, math.floor(time() - (e.t or time())), e.n or 0, e.on or 0, "done", extraPath(e))
    ee[qid] = nil
  end
  if DR.QuestHandedIn then DR:QuestHandedIn(qid, xp) end
  if DR.AdviceHit then DR:AdviceHit("q", qid) end
  if DR.EconTurnin then DR:EconTurnin(qid) end
  objState[qid], complete[qid] = nil, nil
end)

DR:On("QUEST_REMOVED", function(_, qid)
  C_Timer.After(1, DR.Safe("quest removed", function()
    if not turnedIn[qid] then
      Rec("qx", qid)
      local ee = extraSet()
      local e = ee and ee[qid]
      if e then Rec("xq", qid, e.lv or "", 0, math.floor(time() - (e.t or time())), e.n or 0, e.on or 0, "dropped", extraPath(e)); ee[qid] = nil end
    end
    objState[qid], complete[qid] = nil, nil
  end))
end)

---------------------------------------------------------------------------
-- XP
---------------------------------------------------------------------------
DR:On("CHAT_MSG_COMBAT_XP_GAIN", function(_, msg)
  msg = DR.Plain(msg)
  if type(msg) ~= "string" then return end
  local mob, xp = msg:match("^(.+) dies, you gain (%d+) experience")
  local rested = msg:match("%+(%d+) [Rr]ested") or msg:match("(%d+) exp [Rr]ested")
  local group = msg:match("%+(%d+) group")
  if mob then
    local lvl
    local P = DR.Plain -- #1056: in an instance the target's fields are secret; the kill is kept without its level
    if P(UnitExists("target")) and P(UnitIsDead("target")) and P(UnitName("target")) == mob then
      lvl = P(UnitLevel("target"))
    end
    itemisedXP = itemisedXP + (tonumber(xp) or 0)
    local map, x, y = Pos()
    Rec("k", mob, tonumber(xp), rested, group, lvl, map, x, y, DR.XPBuff and DR.XPBuff:BonusPct()) -- #607: xpbuff
    DR:FightKill()
  else
    xp = msg:match("(%d+) experience")
    if xp then itemisedXP = itemisedXP + tonumber(xp); Rec("xo", tonumber(xp), Pos()) end
  end
end)

-- #369: area discovery XP is no kill and no quest: its system line (ERR_ZONE_EXPLORED_XP, "Discovered %s: %d experience
-- gained") is kept as an xo record whose last field names the area. The line can come on both events: one record each.
local discoverPat, lastDiscovery = nil, nil
local function discoveryLine(msg)
  if not discoverPat then
    local fmt = type(_G.ERR_ZONE_EXPLORED_XP) == "string" and _G.ERR_ZONE_EXPLORED_XP or "Discovered %s: %d experience gained"
    local p = fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
    p = p:gsub("%%s", "(.+)")
    p = p:gsub("%%d", "(%%d+)")
    discoverPat = "^" .. p .. "$"
  end
  local area, xp = msg:match(discoverPat)
  return area, tonumber(xp)
end
local function onDiscovery(_, ...)
  for i = 1, select("#", ...) do
    local msg = DR.Plain((select(i, ...)))
    local area, xp = nil, nil
    if type(msg) == "string" then area, xp = discoveryLine(msg) end
    if area and xp then
      local now = GetTime()
      if lastDiscovery and lastDiscovery.area == area and now - lastDiscovery.t < 3 then return end
      lastDiscovery = { area = area, t = now }
      itemisedXP = itemisedXP + xp
      local m, x, y = Pos()
      Rec("xo", xp, m, x, y, area)
      return
    end
  end
end
DR:On("CHAT_MSG_SYSTEM", DR.Safe("discovery xp", onDiscovery))
DR:On("UI_INFO_MESSAGE", DR.Safe("discovery xp", onDiscovery))

DR:On("PLAYER_LEVEL_UP", function(_, level)
  Rec("lv", level, DR.Num(GetMoney), Pos()) -- #1565: where, for the live map
  C_Timer.After(1, DR.Safe("level-up snapshot", function() snapshotXP("x") end))
end)

-- XP snapshot every 5 minutes: a cross-check that doesn't depend on chat text.
C_Timer.NewTicker(300, DR.Safe("xp snapshot", function() if DR.session then snapshotXP("x") end end))

-- Fights: c1 at the start, c0 at the end. Health may be secret in combat: reads go through DR.Num / DR.HealthPct (nil for a
-- secret); with no in-combat reading, c0's lowest HP is left empty.
local K = {
  FIGHT_SAMPLE = 0.5,  -- s between health samples in a fight
  PLATE_SAMPLE = 2,  -- s between nameplate scans for mobs tapped by others
  C0_GRACE = 0.5,  -- s: the last kill's XP line can arrive just after combat ends
  ATTACKER_RECENT = 60,  -- s: an older "last attacker" didn't kill you
}
Recorder.K = K
Recorder._.fight, Recorder._.ending = nil, nil       -- the current fight; a fight that ended and waits out C0_GRACE
DR.lastAttacker = nil     -- { name, level, t, player }: the last hostile you fought (for dd; player: #295)

local function noteAttacker(unit)
  if not (UnitExists and DR.Plain(UnitExists(unit))) then return end
  local hostile = UnitCanAttack and DR.Plain(UnitCanAttack("player", unit))
  if not hostile then return end
  local dead = UnitIsDead and DR.Plain(UnitIsDead(unit))
  local name = DR.Plain(UnitName(unit))
  if type(name) ~= "string" or dead then return end
  local pl = UnitIsPlayer and DR.Plain(UnitIsPlayer(unit)) and true or nil
  DR.lastAttacker = { name = name, level = DR.Num(UnitLevel, unit), t = GetTime(), player = pl }
end

local function scanTapped(f, plates)
  for _, p in ipairs(plates) do
    if p.tapped and not p.dead and p.guid and not f.tapped[p.guid] then
      f.tapped[p.guid] = true
      f.nTapped = f.nTapped + 1
    end
  end
end

local function writeC0(f)
  local hp, mp = DR.HealthPct("player"), DR.ManaPct("player")
  local low = f.low
  if low and hp and hp < low then low = hp end
  Rec("c0", math.floor((f.t1 or GetTime()) - f.t0 + 0.5), low, hp, mp, f.kills, f.nTapped)
    -- the fight's mobs teach the grind price your pull size (Router's COST.NotePull, Model.Learn, #94)
  local C = f.kills and f.kills > 0 and DR.Replan and DR.Replan.COST
  if C and C.NotePull then pcall(C.NotePull, f.kills) end
    -- and its cycle teaches your kill factor (COST.NoteFight, per fight, as tools/grind.py walks, #110)
  local CF = DR.Replan and DR.Replan.COST
  if CF and CF.NoteFight then pcall(CF.NoteFight, f.t0, f.t1 or GetTime(), f.kills) end
end

local function flushEnding()
  if Recorder._.ending then
    local f = Recorder._.ending
    Recorder._.ending = nil
    writeC0(f)
  end
end

function DR:FightStart()
  flushEnding()
  local npc, tlvl, spawn
  if UnitExists and DR.Plain(UnitExists("target")) and UnitCanAttack and DR.Plain(UnitCanAttack("player", "target")) then
    npc = DR.NpcID("target")
    tlvl = DR.Num(UnitLevel, "target")
    spawn = npc and DR.SurveySpawn and DR.SurveySpawn("target")
    noteAttacker("target")
  end
  local hp, mp = DR.HealthPct("player"), DR.ManaPct("player")
  Recorder._.fight = { t0 = GetTime(), low = hp, kills = 0, tapped = {}, nTapped = 0, nextPlates = 0 }
  if DR.Kills then DR.Kills.Sample() end
  local map, x, y = Pos()
  if spawn then Rec("c1", map, x, y, npc, tlvl, hp, mp, spawn) else Rec("c1", map, x, y, npc, tlvl, hp, mp) end
end

function DR:FightSample()
  local f = Recorder._.fight
  if not f then return end
  local hp = DR.HealthPct("player")
  if hp and (not f.low or hp < f.low) then f.low = hp end
  noteAttacker("target")
  local now, plates = GetTime(), nil
  if now >= f.nextPlates then
    f.nextPlates = now + K.PLATE_SAMPLE
    plates = DR.Plates()
    scanTapped(f, plates)
  end
  if DR.Kills then DR.Kills.Sample(plates) end -- #1410
end

function DR:FightKill()
  local f = Recorder._.fight or Recorder._.ending
  if f then f.kills = f.kills + 1 end
end

function DR:FightEnd()
  local f = Recorder._.fight
  if not f then Rec("c0") return end -- combat began before the login: nothing measured
  if DR.Kills then DR.Kills.Sample(DR.Plates()) end -- #1410: the last mob's death ends the fight
  Recorder._.fight = nil
  f.t1 = GetTime()
  Recorder._.ending = f
  C_Timer.After(K.C0_GRACE, DR.Safe("fight end", function()
    if Recorder._.ending == f then flushEnding() end
  end))
end

function DR:StartFightTicker()
  if self.fightTicker then return end
  self.fightTicker = C_Timer.NewTicker(K.FIGHT_SAMPLE, DR.Safe("fight sample", function() DR:FightSample() end))
end

DR:On("PLAYER_REGEN_DISABLED", function() DR:FightStart() end)
DR:On("PLAYER_REGEN_ENABLED", function() DR:FightEnd() end)

-- Route steps and navigator decisions, written by the navigator; the helpers pin the field order tools/ingest.py parses.
-- sb: step index, type, quest, area (version 2 routes; empty otherwise)
function DR:RecStepBegin(index, step)
  step = type(step) == "table" and step or {}
  Recorder._.stepType, Recorder._.stepTrained = step.type, nil
  Rec("sb", index, step.type, step.q, step.area, DR.FlipStep(step)) -- #1232: the route's source, and a flip counted
  if DR.ConfStep then DR.ConfStep(step) end -- #1223
end
-- se: active seconds on the step, how it ended (done, skip, back, defer, leave, switch, ...); a TRAIN step that
-- bought spells at the trainer ends "trained" (#172: one left for a nearer step did not train)
function DR:RecStepEnd(active, how)
  if Recorder._.stepType == "TRAIN" and Recorder._.stepTrained then how = "trained" end
  Recorder._.stepType, Recorder._.stepTrained = nil, nil
  Rec("se", active and math.floor(active + 0.5) or nil, how)
  DR.FlipEnd(how) -- #1232
  if DR.ConfStepEnd then DR.ConfStepEnd(how) end
end
-- nd: kind (defer, leave, switch, grind, hearth), step index, quest, reason, predicted s, observed s
function DR:RecDecision(kind, index, q, reason, predicted, observed)
  Rec("nd", kind, index, q, reason, predicted and math.floor(predicted + 0.5) or nil,
    observed and math.floor(observed + 0.5) or nil)
end

---------------------------------------------------------------------------
-- Loot, skills, gear
---------------------------------------------------------------------------
DR:On("CHAT_MSG_LOOT", function(_, msg)
  msg = DR.Plain(msg)
  if type(msg) ~= "string" then return end
  local created = msg:find("^You create") ~= nil
  if not msg:find("^You receive") and not created then return end
  local id = msg:match("|Hitem:(%d+)")
  if not id then return end
  local count = msg:match("|rx(%d+)") or msg:match("x(%d+)%.?$") or 1
  id, count = tonumber(id), tonumber(count)
  local src, srcKind, spawn
  if created and DR.CraftMade then
    if DR:CraftMade(id, count) then srcKind = "craft" end
  elseif DR.LootSource then
    src, srcKind, spawn = DR:LootSource(id)
  end
  local sell, quality = DR.ItemSellQuality(id)
  if not created and DR.SurveyOn and DR.SurveyOn("loot") then
    Rec("lt", id, count, src, srcKind, sell, quality, spawn, Pos()) -- #267: the corpse or node and where
  else
    Rec("lt", id, count, src, srcKind, sell, quality)
  end
end)

DR:On("CHAT_MSG_SKILL", function(_, msg)
  msg = DR.Plain(msg)
  if type(msg) ~= "string" then return end
  local skill, value = msg:match("Your skill in (.+) has increased to (%d+)")
  if skill then
    Rec("sk", skill, tonumber(value))
    if DR.CraftSkill then DR:CraftSkill(skill, tonumber(value)) end
  end
end)

DR:On("PLAYER_EQUIPMENT_CHANGED", function(_, slot, empty)
  if empty then return end
  local id = GetInventoryItemID("player", slot)
  local link = GetInventoryItemLink("player", slot)
  local ilvl = link and select(4, (C_Item and C_Item.GetItemInfo or GetItemInfo)(link))
  Rec("eq", slot, id, ilvl)
  if DR.AdviceHit then DR:AdviceHit("item", id) end
end)

---------------------------------------------------------------------------
-- Death, hearth, flights, zones, instances, groups
---------------------------------------------------------------------------
local spiritAt            -- GetTime() when the spirit healer's resurrect dialog opened

-- The current route step and its quest, if the navigator is running.
local function routeStep()
  local N = DR.Nav
  if not (N and N.Current) then return nil, nil end
  local ok, s, i = pcall(N.Current, N)
  if not ok then return nil, nil end
  return i, type(s) == "table" and s.q or nil
end

-- The killer's level over yours (a skull, -1, is 99); nil when either is unknown.
function Recorder.DeathGap(a)
  local lv, me = a and tonumber(a.level), UnitLevel and tonumber(UnitLevel("player"))
  if not (lv and me) then return nil end
  return lv > 0 and lv - me or 99
end

local deadAt              -- GetTime() of the last dd; PLAYER_DEAD can fire twice for one death (#172)
DR:On("PLAYER_DEAD", function()
  if deadAt and GetTime() - deadAt < 600 then return end
  deadAt = GetTime()
  local a = DR.lastAttacker
  if a and GetTime() - a.t > K.ATTACKER_RECENT then a = nil end
  local map, x, y = Pos()
  local i, q = routeStep()
  Rec("dd", map, x, y, not (a and a.player) and a and a.name or nil, a and a.level, i, q) -- #1511: never a player's name
  if q and DR.WaitsLearn and not (a and a.player) then DR.WaitsLearn.Died(q, Recorder.DeathGap(a)) end -- #138
  spiritAt = nil
end)
DR:On("CONFIRM_XP_LOSS", function() spiritAt = GetTime() end) -- the spirit healer's dialog
DR:On("PLAYER_ALIVE", function()       -- also fires on release: alive only when not a ghost
  if not (UnitIsDeadOrGhost and DR.Plain(UnitIsDeadOrGhost("player"))) then deadAt = nil end
end)
DR:On("PLAYER_UNGHOST", function()
  deadAt = nil
  local map, x, y = Pos()
  Rec("da", map, x, y, (spiritAt and GetTime() - spiritAt < 120) and 1 or 0)
  spiritAt = nil
end)

DR:On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  unit, spellID = DR.Plain(unit), DR.Plain(spellID)
  if unit ~= "player" then return end
  Recorder._.castID, Recorder._.castT = spellID, GetTime() -- #1223: a jump names the spell before it
  if spellID ~= HEARTHSTONE_SPELL then return end
  Recorder._.hearthT = GetTime()
  -- Written now (time and order stay exact); the cooldown is readable only a moment later, so
  -- the record is completed in place 1 s on.
  Rec("hs", Pos())
  if DR.AdviceHit then DR:AdviceHit("kind", "hearth") end
  local s = DR.session
  local idx = s and #s.recs
  C_Timer.After(1, DR.Safe("hearth cast", function()
    local _, dur = hearthCD()
    if s and idx and type(s.recs[idx]) == "string" and s.recs[idx]:sub(1, 3) == "hs," and dur and dur > 0 then
      s.recs[idx] = s.recs[idx] .. "," .. math.floor(dur + 0.5)
    end
  end))
end)
DR:On("HEARTHSTONE_BOUND", function()
  local map, x, y = Pos()
  Rec("hb", GetBindLocation(), map, x, y, npcID("npc"))
  if DR.AdviceHit then DR:AdviceHit("kind", "bind") end
end)

local onTaxi, taxiFrom, taxiLeg
Recorder._.taxiT = -100 -- GetTime() of the last TakeTaxiNode: the fare is charged just after (#81)
if type(TakeTaxiNode) == "function" then
  hooksecurefunc("TakeTaxiNode", function(i)
    Recorder._.pendingTaxi = TaxiNodeName and TaxiNodeName(i) or tostring(i)
    Recorder._.taxiT = GetTime()
  end)
end

DR:On("TAXIMAP_OPENED", function()
  visit("taxi", npcID("npc"))
  taxiFrom = DR.Plain(GetRealZoneText and GetRealZoneText()) -- fl: the zone you board in, unless a node says more
  if not (C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and GetTaxiMapID) then return end
  local mapID = GetTaxiMapID()
  local nodes = mapID and C_TaxiMap.GetAllTaxiNodes(mapID)
  if not nodes then return end
  local key = DR.CharKey()
  local known = DingRushDB.taxi[key] or {}
  DingRushDB.taxi[key] = known
  for _, n in ipairs(nodes) do
    if n.name and n.position then
      if n.state == 0 and type(n.name) == "string" then taxiFrom = n.name end -- the flight master you stand at
      known[n.name] = {
        map = mapID, x = n.position.x * 100, y = n.position.y * 100,
        state = n.state, -- Enum.FlightPathState: 0 current, 1 reachable, 2 unreachable (not learned)
        seen = time(),
      }
    end
  end
end)

DR:On("PLAYER_CONTROL_LOST", function()
  C_Timer.After(1, DR.Safe("taxi start", function()
    if UnitOnTaxi("player") and not onTaxi then
      onTaxi = true
      Rec("fs", Recorder._.pendingTaxi, Pos())
      local m, x, y = Pos()
      taxiLeg = { from = taxiFrom, to = Recorder._.pendingTaxi, t0 = GetTime() - 1, at = { map = m, x = x, y = y } }
    end
  end))
end)
DR:On("PLAYER_CONTROL_GAINED", function()
  if onTaxi then
    onTaxi = false
    Rec("fe", Pos())
    if taxiLeg then
      DR:Leg("taxi", taxiLeg.from, taxiLeg.to, GetTime() - taxiLeg.t0, taxiLeg.at)
      taxiLeg = nil
    end
  end
end)

DR:On("ZONE_CHANGED_NEW_AREA", function()
  Rec("z", GetRealZoneText(), GetSubZoneText(), Pos())
  DR:StayCheck()
end)
-- cave entrances (#110) and into and out of buildings (#37: an inn's subzone often changes indoors only)
local lastSz
local function subzoneChanged()
  local raw = GetSubZoneText()
  local sub = DR.Plain(raw)
  if sub ~= nil and sub == lastSz then return end
  lastSz = sub
  Rec("sz", raw, Pos())
end
DR:On("ZONE_CHANGED", subzoneChanged)
DR:On("ZONE_CHANGED_INDOORS", subzoneChanged)

local lastInstance
DR:On("PLAYER_ENTERING_WORLD", function()
  local inInstance, kind = IsInInstance()
  local name, _, _, _, _, _, _, instanceID = GetInstanceInfo()
  local now = inInstance and name or nil
  if now ~= lastInstance then
    if now then Rec("in", name, kind, instanceID) else Rec("out", lastInstance) end
    lastInstance = now
  end
  Rec("z", GetRealZoneText(), GetSubZoneText(), Pos())
  DR:StayCheck()
end)

local lastGroup = -1
DR:On("GROUP_ROSTER_UPDATE", function()
  local n = GetNumGroupMembers()
  if n ~= lastGroup then
    lastGroup = n
    Rec("gr", n)
  end
end)

---------------------------------------------------------------------------
-- Visits: trainers, vendors, bank, auction house, mail, crafting
---------------------------------------------------------------------------
local VISITS = {
  TRAINER_SHOW = "trainer", MERCHANT_SHOW = "merchant", BANKFRAME_OPENED = "bank",
  AUCTION_HOUSE_SHOW = "ah", MAIL_SHOW = "mail", TRADE_SKILL_SHOW = "craft",
}
for event, kind in pairs(VISITS) do
  DR:On(event, function()
    local id = npcID("npc")
    visit(kind, id)
    if DR.AdviceHit then DR:AdviceHit("npc", id) end
    if DR.StayWindow then DR:StayWindow(kind, true) end
  end)
end
DR:On("TRADE_SKILL_CLOSE", function() Rec("v", "craftend") end)
for event, kind in pairs({ TRAINER_CLOSED = "trainer", MERCHANT_CLOSED = "merchant", BANKFRAME_CLOSED = "bank",
  AUCTION_HOUSE_CLOSED = "ah", MAIL_CLOSED = "mail", TRADE_SKILL_CLOSE = "craft" }) do
  DR:On(event, function() if DR.StayWindow then DR:StayWindow(kind, false) end end)
end

-- Buffs: what's up and for how long (food, XP buffs, Well-Rested...). Read only out of combat: Forever can hide aura data in combat.
local auraState
local function scanAuras()
  if InCombatLockdown() or DR.U.aurasSecret() or not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return end
  local now = {}
  for i = 1, 40 do
    if DR.U.aurasSecret(i, "HELPFUL") then return end -- #851: a secret moment keeps the known state
    local a = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
    if not a then break end
    if a.spellId then now[a.spellId] = a.name or "" end
  end
    -- Boosted Rest (the campfire quest's reward) is in the HARMFUL list: read by name so the log carries its b1/b0 (#131)
  for i = 1, 40 do
    if DR.U.aurasSecret(i, "HARMFUL") then return end
    local a = C_UnitAuras.GetAuraDataByIndex("player", i, "HARMFUL")
    if not a then break end
    local nm = a.spellId and DR.Plain and DR.Plain(a.name) or a.name
    if a.spellId and nm == "Boosted Rest" then now[a.spellId] = nm end
  end
  local prev = auraState or {}
  for id, name in pairs(now) do
    if not prev[id] then Rec("b1", id, name) end
  end
  for id in pairs(prev) do
    if not now[id] then Rec("b0", id) end
  end
  auraState = now
end

local auraPending = false
local function queueAuras()
  if auraPending then return end
  auraPending = true
  C_Timer.After(1, DR.Safe("aura scan", function()
    auraPending = false
    local ok, err = pcall(scanAuras)
    if not ok and not DR.U.secretErr(err) then DR:Debug("auras: " .. tostring(err)) end
  end))
end
DR:On("UNIT_AURA", function(_, unit) if unit == "player" then queueAuras() end end)
DR:On("PLAYER_REGEN_ENABLED", queueAuras)
DR:On("PLAYER_ENTERING_WORLD", queueAuras)


-- exports for the later parts
Recorder._.Rec, Recorder._.Pos, Recorder._.npcID, Recorder._.HEARTHSTONE_SPELL = Rec, Pos, npcID, HEARTHSTONE_SPELL
Recorder._.complete, Recorder._.routeStep = complete, routeStep
