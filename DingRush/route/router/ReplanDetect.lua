-- Replan, part 4/13: detection, failed quests, never empty.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Router = DR.Router
local Replan = DR.Replan
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
-- #153: the earlier parts' locals (Router._, Replan._)
local say, nav = Router._.say, Router._.nav
local RD = Replan.DETECT
local KIND, FAIL, blocks = Replan._.KIND, Replan._.FAIL, Replan._.blocks
local names, routeXP, nextName = Replan._.names, Replan._.routeXP, Replan._.nextName
do
  -- Detection. Block quest(s) for `kind` (KIND): remember it, drop it and its chain, move past what is dead, say it, and
  -- ask the live router to look again (a plan from here; on a planner seed, the comparison).
  function Replan:Block(qs, kind, info)
    local N, n = DR.Nav, nav()
    if not (N and N.route and n) then return false end
    if type(qs) ~= "table" then qs = { qs } end
    local K = KIND[kind] or KIND.offered
    info = info or {}
    local B = blocks()
    local m, x, y = DR.Pos()
    local level = N.MyLevel()
    local entries = {}
    for _, q in ipairs(qs) do
      local seen = (kind == "offered" or kind == "nodialog") and self:JustSeen(q) -- #660: taken, the log not yet updated
      if (kind == "done" or not (N.InLog(q) or N.TurnedIn(q))) and not seen then
        self.blockT[q] = GetTime()
        local old = B[q]
        local xp = K.drop and routeXP(q) or 0
        local chain = K.drop and (N:Fail(q, K.why, true) or {}) or {}
        for _, c in ipairs(chain) do xp = xp + routeXP(c) end
        B[q] = { kind = kind, why = K.why, npc = info.npc, npcName = info.npcName, level = level, t = time(), absent = info.absent,
          map = m, x = x, y = y, chain = chain, xp = xp, tries = old and old.tries or 0, name = DR.Nav.QuestName(q) }
        DR:Rec("qb", q, kind, info.npc, level, m, x, y)
        entries[#entries + 1] = { q = q, kind = kind, why = K.why, npcName = info.npcName, chain = chain, xp = xp }
      end
    end
    if #entries == 0 then return false end
    DR.CapKeyed(B, DR.MAX_BLOCKS, "t") -- #96: the newest ones stay dropped
    if DR.PlanPool and DR.PlanPool.Shut.Took(entries, kind) then return true end -- #1577: a plan goes on without it, or stops
    -- move off the dead steps now; the live router's next plan leaves them out (they are blocked)
    if n.hold == n.step and N:Dead(N.steps[n.step], n.step) then n.hold, n.holdSat = nil, nil end
    N:SkipSatisfied(false, "unavailable")
    self.showUntil = GetTime() + RD.SHOW_SEC
    self:Announce(entries)
    local got = {}
    for k, e in ipairs(entries) do got[k] = e.q end
    local want = format((KIND[kind] or KIND.offered).say, names(got))
    self.blockWant = { text = want, qs = got, kind = kind } -- #660: a quick lift calls it off
    if self.LiveWant then self:LiveWant(want) end
    N:StepChanged()
    return true
  end

  -- A block lifts: the quest shows up offered, is accepted, or the level retry. Its chain comes back.
  function Replan:Lift(q, why)
    local e = blocks()[q]
    if type(e) ~= "table" or e.lifted then return false end
    e.lifted, e.liftWhy = time(), why
    local n = nav()
    if n and type(n.failed) == "table" then
      n.failed[q] = nil
      for _, c in ipairs(e.chain or NO_LIST) do
        local f = n.failed[c]
        if type(f) == "string" and f:find("^needs ") then n.failed[c] = nil end
      end
    end
    DR:Rec("qb", q, "lift-" .. tostring(why), e.npc, DR.Nav and DR.Nav.MyLevel())
    if DR.PlanPool then DR.PlanPool.Shut.Lifted(q) end -- #1577
    local bt = self.blockT[q]
    if (why == "accepted" or why == "offered") and bt and GetTime() - bt <= RD.QUICK_LIFT_SEC then self:QuickLift(q, bt) end
    return true
  end

  -- #660: a block lifted within seconds was a false read (the list was read as the quest was taken). The drop replan
  -- it asked for is called off (or, already made, planned again with the quest), its notice goes, no drop advice.
  function Replan:QuickLift(q, bt)
    self.quickT[q] = GetTime()
    local L, bw, still = self.live, self.blockWant, false
    if L and bw and L.want == bw.text then -- not planned yet: the replan asks only for what is still blocked
      local left, B = {}, blocks()
      for _, b in ipairs(bw.qs) do
        if type(B[b]) == "table" and not B[b].lifted then left[#left + 1] = b end
      end
      bw.text = #left > 0 and format((KIND[bw.kind] or KIND.offered).say, names(left)) or nil
      L.want = bw.text
      still = bw.text ~= nil
      if not still then L.wantQuiet, self.blockWant = nil, nil end
    elseif self.LiveWant then
      self:LiveWant(format("%s is in your log after all", DR.Nav.QuestName(q)), true)
    end
    if not still and self.notice and self.notice.t >= bt then self.notice = nil end -- (it names the others too)
    if DR.Waste and DR.Waste.Forget then DR.Waste:Forget() end
    if DR.Nav.StepChanged then DR.Nav:StepChanged() end
  end

  -- #660: true while quest q's block was lifted within seconds (QUICK_HOLD_SEC): no drop advice for it.
  function Replan:QuickLifted(q)
    local t = q and self.quickT[q]
    return t ~= nil and GetTime() - t <= RD.QUICK_HOLD_SEC
  end

  -- #660: quest q was on QUEST_DETAIL within SEEN_SEC (offered; taken while the log has not caught up).
  function Replan:JustSeen(q)
    local t = q and self.seenT[q]
    return t ~= nil and GetTime() - t <= RD.SEEN_SEC
  end

  function Replan:Seen(q)
    if q then self.seenT[q] = GetTime() end
    local e = blocks()[q]
    if type(e) == "table" and not e.lifted and e.kind ~= "done" and self:Lift(q, "offered") then
      DR.Print(format("%s is offered after all: back on the route", DR.Nav.QuestName(q)))
    end
  end

  function Replan:Dialog(npc)
    if npc then self.dialogT[npc] = GetTime() end
  end

  -- Every route ACCEPT ahead whose quest is flagged completed (not by a turn-in this session).
  function Replan:ScanDone()
    local N, n = DR.Nav, nav()
    local found, B = {}, blocks()
    for j = n.step, min(#N.steps, n.step + RD.SCAN_AHEAD) do
      local s = N.steps[j]
      local q = s.type == "ACCEPT" and s.q
      if q and not found[q] and not N.turned[q] and not N.InLog(q) and N.TurnedIn(q)
        and not (type(B[q]) == "table" and B[q].kind == "done" and not B[q].lifted) then
        found[q] = true
        found[#found + 1] = q
      end
    end
    if #found > 0 then return self:Block(found, "done", {}) end
    return false
  end

  -- Out of the log without a turn-in while the route still has its objective or turn-in: abandoned (or failed). The
  -- whole route is looked at (#92): the navigator may already be past its steps (dead once it left the log) and says
  -- nothing; this says it once. new #61: a failed quest out of the log goes to FailedOut, not an abandon block.
  function Replan:Removed(q)
    local N, n = DR.Nav, nav()
    if N and self.failing[q] and not N.InLog(q) then return self:FailedOut(q) end
    if not (N and N.route and n) or N.InLog(q) or N.TurnedIn(q) then return false end
    local e = blocks()[q]
    if type(e) == "table" and not e.lifted then return false end
    for j = 1, #N.steps do
      local s = N.steps[j]
      if s.q == q and (s.type == "COMPLETE" or s.type == "TURNIN") then return self:Block(q, "abandoned", {}) end
    end
    return false
  end

  -- #61: failed quests (an escort's NPC died or wandered off, a timer ran out): the log marks it failed (C_QuestLog.IsFailed;
  -- isComplete -1 on an older client), the chat says ERR_QUEST_FAILED_S. Its steps go dead and it is abandoned; out of the log
  -- it is back at its giver, its accept priced with the escort's respawn wait (RetakeWait). FAIL.DROP_AFTER fails drop it.
  local ESCORT_WORDS = { "escort", "protect", "accompany", "guide ", "lead ", "defend", "keep .+ alive",
    "help .+ escape", "rescue" }
  local function escortText(t)
    t = type(t) == "string" and t:lower() or nil
    if not t then return false end
    for _, w in ipairs(ESCORT_WORDS) do if t:find(w) then return true end end
    return false
  end
  -- #130: an escort as an event (its giver goes with you, so a crowd waits for it): an escort-worded triggerEnd, else the
  -- objectives text in ESCORT_EVENT's words (whole words: not "Protection"; "safe" only in "keep X safe", #742), no
  -- kill of more than one, nothing to collect or use. The caller leaves dungeon quests out (PEN.DungeonOf).
  local ESCORT_EVENT = { "escort", "%f[%a]protect%f[%A]", "accompany", "%f[%a]defend%f[%A]", "keep [^%.]+ safe%f[%A]",
    "keep .+ alive", "help .+ escape", "rescue", "%f[%a]guide%f[%A]", "%f[%a]lead%f[%A]" }
  local function eventText(t)
    t = type(t) == "string" and t:lower() or nil
    if not t then return false end
    for _, w in ipairs(ESCORT_EVENT) do if t:find(w) then return true end end
    return false
  end
  function Replan.IsEscortEvent(q)
    local QD = DR.Data.Quests()
    if not (type(QD) == "table" and QD.Get) then return false end
    local okE, te = pcall(QD.Get, q, "triggerEnd")
    if okE and type(te) == "table" and eventText(te[1]) then return true end
    local okT, texts = pcall(QD.Get, q, "objectivesText")
    local words, nums = false, {}
    for _, t in ipairs(okT and type(texts) == "table" and texts or NO_LIST) do
      if eventText(t) then words = true end
      if type(t) == "string" then for n in t:gmatch("%d+") do nums[#nums + 1] = tonumber(n) end end
    end
    if not words then return false end
    local ok, objs = pcall(QD.Get, q, "objectives")
    if not (ok and type(objs) == "table") then return true end
    if next(type(objs[2]) == "table" and objs[2] or {}) ~= nil or next(type(objs[3]) == "table" and objs[3] or {}) ~= nil then
      return false
    end
    local okC, oc = pcall(QD.Get, q, "objCounts")
    oc = okC and type(oc) == "table" and type(oc[1]) == "table" and oc[1] or nil
    for _, e in pairs(type(objs[1]) == "table" and objs[1] or NO_LIST) do
      if type(e) == "table" then
        local n = oc and tonumber(oc[e[1]])
        if n and n > 1 then return false end
        if not n then for _, x in ipairs(nums) do if x and x > 1 then return false end end end -- "Slay 30 ..."
      end
    end
    return true
  end
  -- An escort (its NPC has to come back before it can be taken again)? The log's objective texts, else
  -- Questie's objectives text and its event objective (triggerEnd).
  function Replan.IsEscort(q)
    local QL = C_QuestLog
    if QL and QL.GetQuestObjectives then
      local ok, objs = pcall(QL.GetQuestObjectives, q)
      for _, o in ipairs(ok and type(objs) == "table" and objs or NO_LIST) do
        if type(o) == "table" and escortText(DR.Plain(o.text)) then return true end
      end
    end
    local QD = DR.Data.Quests()
    if type(QD) == "table" and QD.Get then
      local okT, texts = pcall(QD.Get, q, "objectivesText")
      for _, t in ipairs(okT and type(texts) == "table" and texts or NO_LIST) do if escortText(t) then return true end end
      local okE, te = pcall(QD.Get, q, "triggerEnd")
      if okE and type(te) == "table" and escortText(te[1]) then return true end
    end
    return false
  end

  -- Is quest q in the log and failed?
  function Replan.LogFailed(q)
    local QL = C_QuestLog
    if type(q) ~= "number" or not QL then return false end
    if QL.IsFailed then
      local ok, v = pcall(QL.IsFailed, q)
      if ok then
        v = DR.Plain(v)
        return v ~= nil and v ~= false and v ~= 0
      end
    end
    local idx = GetQuestLogTitle and QL.GetLogIndexForQuestID and QL.GetLogIndexForQuestID(q)
    if idx then
      local ok, _, _, _, _, _, isComplete = pcall(GetQuestLogTitle, idx)
      if ok and DR.Plain(isComplete) == -1 then return true end
    end
    return false
  end

  -- Every quest of the log that is failed (QUEST_LOG_UPDATE, and at login: one that failed before the /reload).
  function Replan:ScanFailed()
    local k = 0
    for _, q in ipairs(DR.LogQuestIds and DR.LogQuestIds() or NO_LIST) do
      if not self.failing[q] and Replan.LogFailed(q) and self:QuestFailed(q, "log") then k = k + 1 end
    end
    return k
  end

  -- The quest of the log a "<name> failed." line names (ERR_QUEST_FAILED_S), or nil.
  local failPat
  function Replan.FailedByText(msg)
    msg = DR.Plain(msg)
    if type(msg) ~= "string" then return nil end
    local fmt = type(ERR_QUEST_FAILED_S) == "string" and ERR_QUEST_FAILED_S or "%s failed."
    if not (failPat and failPat.fmt == fmt) then
      local p = fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%s", "(.+)", 1)
      failPat = { fmt = fmt, p = "^" .. p .. "$" }
    end
    local name = msg:match(failPat.p)
    if not name then return nil end
    local QL = C_QuestLog
    for _, q in ipairs(DR.LogQuestIds and DR.LogQuestIds() or NO_LIST) do
      local t = QL and QL.GetTitleForQuestID and DR.Plain(QL.GetTitleForQuestID(q))
      if t == name or DR.Nav.QuestName(q) == name then return q end
    end
    return nil
  end

  -- Seconds an accept of q waits for its giver after a fail (an escort's NPC respawning), the walk there (`walk`
  -- seconds) taken off; 0 when it doesn't wait.
  function Replan.RetakeWait(q, walk)
    local r = Replan.retake[q]
    if type(r) ~= "table" or (r.wait or 0) <= 0 then return 0 end
    return max(0, r.t + r.wait - GetTime() - (tonumber(walk) or 0))
  end

  -- Quest q failed (how: "log", "message"). Its steps go dead, it is abandoned; FailedOut goes on when it is out.
  function Replan:QuestFailed(q, how)
    local N = DR.Nav
    if type(q) ~= "number" or not (N and N.InLog(q)) or self.failing[q] then return false end
    local fails = (self.failN[q] or 0) + 1
    self.failN[q] = fails
    local f = { t = GetTime(), n = fails, escort = Replan.IsEscort(q), name = N.QuestName(q), how = how }
    self.failing[q] = f
    N.questFailed[q] = true
    f.tried = N.AbandonQuest(q)
    local cname = N.ChatName(q, f.name)
    local text
    if not f.tried then
      text = format("%s failed: abandon it in the quest log, it can't be finished as it is", cname)
    elseif fails < FAIL.DROP_AFTER then
      text = format("%s failed - abandoned it; it's back at its giver and the router prices taking it again%s", cname,
        f.escort and format(" (the escort respawns in ~%d min)", floor(FAIL.RESPAWN_SEC / 60 + 0.5)) or "")
    end -- the second fail: Block says it when the quest is out of the log
    if text then
      say(text)
      self.notice = { text = text, t = GetTime(), tip = { { title = "Quest failed" },
        { f.name, f.escort and "an escort: its NPC is gone for a few minutes" or "failed (a timer, or its NPC)" },
        "It can't be finished as it is: abandoned, and back at its giver.",
        "The live router prices taking it again (now, later, or not at all); a second fail this session drops it." } }
    end
    local s = N:Current()
    if DR.RecDecision then DR:RecDecision("failed", s and s._idx, q, format("%s failed (%s, %d this session)", f.name,
      tostring(how), fails)) end
    -- NOW moves off its objective and turn-in (dead while it is failed in the log)
    local n = nav()
    if N.route and n then
      if n.hold == n.step and N:Dead(N.steps[n.step], n.step) then n.hold, n.holdSat = nil, nil end
      N:SkipSatisfied(false, "failed")
      N:StepChanged()
    end
    if f.tried then
      C_Timer.After(FAIL.CHECK_SEC, DR.Safe("replan failed check", function()
        if self.failing[q] == f and N.InLog(q) and not f.said then
          f.said = true -- the client didn't let the addon abandon it
          say(format("%s failed: abandon it in the quest log, it can't be finished as it is", cname))
        end
      end))
    end
    return true
  end

  -- A failed quest is out of the log: back at its giver (the live router plans again from here), or, failed
  -- FAIL.DROP_AFTER times this session, dropped.
  function Replan:FailedOut(q)
    local N = DR.Nav
    local f = self.failing[q]
    self.failing[q], N.questFailed[q] = nil, nil
    if not f then return false end
    if f.n >= FAIL.DROP_AFTER then
      self.retake[q] = nil
      return self:Block(q, "failed", {})
    end
    self.retake[q] = { t = f.t, wait = f.escort and FAIL.RESPAWN_SEC or 0 }
    local n = nav()
    if not (N.route and n) then
      if self.LiveWant then self:LiveWant(format("%s failed", f.name)) end
      return true
    end
    N:SkipSatisfied(false, "failed") -- (the old copy's steps are dead: it left the log after its accept)
    self.showUntil = GetTime() + RD.SHOW_SEC
    if self.LiveWant then self:LiveWant(format("%s failed", f.name)) end
    N:StepChanged()
    return true
  end

  -- A "failed" block is for the session it was made in: lifted at the next login (the fail counts start again).
  function Replan:LiftSessionFails()
    local k = 0
    for q, e in pairs(blocks()) do
      if type(e) == "table" and not e.lifted and e.kind == "failed" and self:Lift(q, "session") then k = k + 1 end
    end
    self.failN, self.failing, self.retake = {}, {}, {}
    return k
  end

  -- #92: anything that means you aren't trying to talk to the NPC right now: a fight, moving, a
  -- modifier key, AFK, typing (chat edit box) or another window open. The no-dialog clock waits.
  local PANELS = { "left", "center", "right", "doublewide", "fullscreen" }
  local FRAMES = { "GossipFrame", "QuestFrame", "MerchantFrame", "TaxiFrame", "MailFrame", "ClassTrainerFrame",
    "SpellBookFrame", "CharacterFrame", "WorldMapFrame", "GameMenuFrame", "SettingsPanel", "InterfaceOptionsFrame" }
  local function shown(f) return type(f) == "table" and f.IsShown and f:IsShown() and true or false end
  local function down(f) return f ~= nil and DR.Plain(f()) and true or false end
  function Replan.NotIdle()
    local N = DR.Nav
    if N.Flag(UnitAffectingCombat) then return "combat" end
    local sp = GetUnitSpeed and DR.Plain(GetUnitSpeed("player"))
    if type(sp) == "number" and sp > 0 then return "moving" end
    if down(IsModifierKeyDown) or down(IsShiftKeyDown) or down(IsControlKeyDown) or down(IsAltKeyDown) then
      return "modifier"
    end
    if UnitIsAFK and DR.Plain(UnitIsAFK("player")) then return "afk" end
    if (GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus())
      or (ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow()) then return "typing" end
    if GetUIPanel then
      for _, k in ipairs(PANELS) do if GetUIPanel(k) then return "window" end end
    end
    for _, name in ipairs(FRAMES) do if shown(_G[name]) then return "window" end end
    return nil
  end

  -- The giver of a ready accept just ahead targeted up close: with no dialog from it for
  -- NODIALOG_SEC of you standing there doing nothing else, it has nothing for you.
  function Replan:NoDialogTick()
    if DR.PlanPool and DR.PlanPool.Shut.Tick() then self.nd = nil return end -- #1577: a plan's giver that is not there at all
    local N, n = DR.Nav, nav()
    local id = UnitExists and UnitExists("target") and DR.NpcID and DR.NpcID("target")
    if not id then self.nd = nil return end
    local s
    for k = n.step, min(#N.steps, n.step + 6) do
      local t = N.steps[k]
      if t.type == "ACCEPT" and t.q and t.npc == id and not (N.InLog(t.q) or N.TurnedIn(t.q)) and not N:Dead(t, k)
        and (k == n.step or N:Ready(t, k)) then
        s = t
        break
      end
    end
    local d = s and N.StepDistance(s)
    if not (d and d <= RD.NODIALOG_YARDS) then self.nd = nil return end
    local now = GetTime()
    local nd = self.nd
    if not nd or nd.npc ~= id or nd.q ~= s.q then self.nd = { npc = id, q = s.q, t = now } return end
    if (self.dialogT[id] or -1) >= nd.t then nd.t = now return end -- it spoke: CheckOffered judges that
    local busy = Replan.NotIdle()
    if busy then nd.t, nd.busy = now, busy return end -- #92: the clock starts again when you're idle
    if now - nd.t >= RD.NODIALOG_SEC then
      self.nd = nil
      local name = DR.Plain(UnitName("target"))
      self:Block(s.q, "nodialog", { npc = id, npcName = type(name) == "string" and name or nil })
    end
  end

  -- #129: seconds of play on step s: the wall time since it began less the time you were away
  -- (Router.Away: AFK, or a minute with no movement, fight or XP). Replan:Tick keeps it running.
  function Replan:StepClock(s)
    local now = GetTime()
    local a = self.act
    if not (a and a.step == s) then
      -- first asked for this step (it may have begun before: a /reload, a new order): its time so far counts
      local began = DR.Nav and DR.Nav.stepStartT
      a = { step = s, sec = (s and began) and max(0, now - began) or 0, t = now }
      self.act = a
      return a.sec
    end
    local dt = max(0, now - a.t)
    a.t = now
    if not Router.Away() then a.sec = a.sec + dt end
    return a.sec
  end

  -- Softer divergences: the live router looks again, quietly (a plan from here, or the seed compared again);
  -- at most every DIVERGE_GAP s.
  function Replan:Diverge()
    local N, n = DR.Nav, nav()
    local s = N:Current()
    if not s then return end
    -- (#130: never while dead or a ghost: alive again the live router looks with the death's own reason, L.wantAlive,
    -- and Death.lua drops "after a death" when you come back where you died)
    local D = DR.Death
    if D and D.Active then
      local okD, dead = pcall(D.Active, D)
      if okD and dead then return end
    end
    local why
    local lvl = N.MyLevel()
    local plan = tonumber(s.lvl)
    if plan and math.abs(lvl - plan) >= 1.5 and self.lvlSaid ~= lvl then
      self.lvlSaid = lvl
      why = format("you're level %d, the plan has %d here", lvl, floor(plan))
    end
    local p80 = tonumber(s.p80)
    -- #129: "slow" is play time on the step (Replan:StepClock), not wall time: a break is not a slow step
    if not why and s.type == "COMPLETE" and p80 and self.slowStep ~= s
      and self:StepClock(s) > p80 * 60 * RD.SLOW_FACTOR then
      self.slowStep = s
      why = format("%s is taking longer than planned", s.name or N.QuestName(s.q))
    end
    if not why and n.replan and self.replanSeen ~= #(n.reroutes or {}) then
      self.replanSeen = #(n.reroutes or {})
      why = "you're off the route"
    end
    local h = n.history and n.history[#n.history]
    if not why and h and h[4] == "skip" and self.skipSeen ~= h[1] then
      self.skipSeen = h[1]
      why = "a step was skipped"
    end
    -- #1015: a plan that is building replaces this route: its step's divergences are seen, not asked (a second plan)
    local Ls = self.LiveState and self:LiveState()
    local building = Ls and (Ls.co or (Ls.ready and not Ls.ready.show)) and true or false
    if not why and self.diverge and not building then why, self.diverge = self.diverge, nil end
    local now = GetTime()
    if why and not building and self.LiveWant and now - (self.lastDiverge or -1e9) >= RD.DIVERGE_GAP then
      self.lastDiverge = now
      self:LiveWant(why, true)
    end
  end

  -- #92: an abandon block isn't forever: it lifts at the next level-up or after ABANDON_SEC, so the
  -- planner may offer the quest again later (taking it again lifts it at once).
  function Replan:ExpireAbandoned(levelUp)
    local lvl, now, k = DR.Nav.MyLevel(), time(), 0
    for q, e in pairs(blocks()) do
      if type(e) == "table" and not e.lifted and e.kind == "abandoned"
        and ((levelUp and lvl > (tonumber(e.level) or lvl)) or now - (tonumber(e.t) or now) >= RD.ABANDON_SEC) then
        if self:Lift(q, "expired") then k = k + 1 end
      end
    end
    return k
  end

  -- Level-up: a not-offered block is tried again RETRY_LEVELS levels later (at most MAX_TRIES times).
  function Replan:LevelRetry()
    local lvl = DR.Nav.MyLevel()
    self:ExpireAbandoned(true)
    for q, e in pairs(blocks()) do
      if type(e) == "table" and not e.lifted and (e.kind == "offered" or e.kind == "nodialog")
        and lvl >= (tonumber(e.level) or 0) + RD.RETRY_LEVELS and (tonumber(e.tries) or 0) < RD.MAX_TRIES then
        e.tries = (tonumber(e.tries) or 0) + 1
        if self:Lift(q, "level") then
          DR.Print(format("%s: trying again at level %d (it wasn't offered at %s)", DR.Nav.QuestName(q), lvl,
            tostring(e.level)))
        end
      end
    end
  end

  -- #91: never empty. When H0 (the route's full-detail steps) runs out, the route goes on with route.ext, the planner's
  -- coarse route for the next levels, until the next planner run. Its steps go in through nav.adhoc (references into
  -- route.ext), so a /reload keeps them; the live router scores them against its own plan.
  function Replan:LiveLeft(most)
    local N, n = DR.Nav, nav()
    local k = 0
    for j = n.step, #N.steps do
      local s = N.steps[j]
      local q = s and s.q
      local gone = q and ((n.failed and n.failed[q]) or N.TurnedIn(q))
      if s and not gone and not N:Satisfied(s, j == n.step, j) then
        k = k + 1
        if k > most then return k end
      end
    end
    return k
  end

  function Replan:NeedsExtend()
    local N, n = DR.Nav, nav()
    local r = N and N.route
    if not (r and n and type(r.ext) == "table" and #r.ext > 0) or n.extended then return false end
    return self:LiveLeft(RD.EXTEND_LEFT) <= RD.EXTEND_LEFT
  end

  function Replan:Extend()
    local N, n = DR.Nav, nav()
    local r = N and N.route
    if not (r and n and type(r.ext) == "table" and #r.ext > 0) or n.extended then return false end
    n.extended = time()
    n.adhoc = n.adhoc or {}
    local view = {}
    for j = 1, #N.steps do view[j] = N.steps[j] end
    for k = 1, #r.ext do
      local a = { ext = k }
      n.adhoc[#n.adhoc + 1] = a
      view[#view + 1] = N.AppendAdhoc(r, a)
    end
    if tonumber(r.extTo) then r.toLevel = r.extTo end
    N:ApplyOrder(view, "extend", #r.ext)
    N:SkipSatisfied(false, "extend")
    local text = format("Route extended: the planned stretch is done, on with the next levels (to %d) until the next planner run",
      floor(tonumber(r.extTo) or tonumber(r.toLevel) or 0))
    self.notice = { text = text, t = GetTime(), tip = { { title = "Route extended" },
      "The detailed route (this level) ran out before the next planner run.",
      "These steps are the planner's coarse route for the next levels (the 5-level outline); the live router scores them against its own plan.",
      { gap = true }, { "Next", nextName() } } }
    DR.Print(text)
    if DR.RecDecision then DR:RecDecision("extend", nil, nil, text, nil, nil) end
    if self.LiveWant then self:LiveWant("the route ran out: on with the next levels' outline", true) end
    N:StepChanged()
    return true
  end

  -- After Nav:Load: blocks of this character stay dropped on this route.
  function Replan:OnLoad(r, n)
    self.nd = nil
    local N = DR.Nav
    for q, e in pairs(blocks()) do
      if type(q) == "number" and type(e) == "table" and not e.lifted and (KIND[e.kind] or {}).drop
        and (N.acceptAt[q] or N.turninAt[q]) and not (n.failed and n.failed[q]) then
        N:Fail(q, e.why or KIND.offered.why, true)
      end
    end
  end

  function Replan:Tick()
    local N, n = DR.Nav, nav()
    if self.LiveTick then self:LiveTick() end -- #102: with no route (or a used-up one) the route is planned here
    self.failTick = (self.failTick or 0) + 1
    -- new #61: a quest that failed with no log update since the log was ready (one from before a /reload)
    if self.failTick % 5 == 0 and N and N.logReady then self:ScanFailed() end
    if not (N and N.route and n) then return end
    self.tickN = (self.tickN or 0) + 1
    self:StepClock(N:Current()) -- #129: play time on the step (a break doesn't count)
    if not self:CanRun() then -- #92: a fight or a taxi isn't standing at the NPC: the no-dialog clock waits
      if self.nd then self.nd.t = GetTime() end
      return
    end
    if self.tickN % 3 == 1 and self:NeedsExtend() then self:Extend() end -- #91: never empty
    self:NoDialogTick()
    if self.tickN % 30 == 0 then self:ExpireAbandoned(false) end
    if self.tickN % 5 == 0 then self:ScanDone() end
    if self.tickN % 3 == 0 then self:Diverge() end
  end

  C_Timer.NewTicker(2, DR.Safe("replan tick", function() Replan:Tick() end))

  DR:On("QUEST_REMOVED", function(_, q)
    q = DR.Plain(q)
    if type(q) ~= "number" then return end
    C_Timer.After(1.5, DR.Safe("replan removed", function() Replan:Removed(q) end))
  end)
  DR:On("QUEST_ACCEPTED", function(_, a, b)
    local q = DR.Plain(b or a)
    if type(q) ~= "number" then return end
    local e = blocks()[q]
    if type(e) == "table" and not e.lifted and e.kind ~= "done" then Replan:Lift(q, "accepted") end
    local N = DR.Nav
    Replan.retake[q] = nil -- new #61: taken again after a fail
    if N and N.questFailed and not Replan.failing[q] then N.questFailed[q] = nil end
    if N and N.route and not N.acceptAt[q] then Replan.diverge = "you took " .. N.QuestName(q) end
  end)
  -- new #61: a failed quest, from the log (looked at once per burst of updates) or from the "<name> failed." line
  local failScan = false
  DR:On("QUEST_LOG_UPDATE", function()
    if failScan then return end
    failScan = true
    C_Timer.After(FAIL.SCAN_GAP, DR.Safe("replan failed scan", function()
      failScan = false
      if DR.Nav and DR.Nav.logReady then Replan:ScanFailed() end
    end))
  end)
  local function failedLine(...)
    for i = 1, select("#", ...) do
      local q = Replan.FailedByText((select(i, ...)))
      if q then Replan:QuestFailed(q, "message") return end
    end
  end
  for _, ev in ipairs({ "CHAT_MSG_SYSTEM", "UI_INFO_MESSAGE", "UI_ERROR_MESSAGE" }) do
    DR:On(ev, DR.Safe("replan failed line", function(_, ...) failedLine(...) end))
  end
  DR:On("PLAYER_LOGIN", DR.Safe("replan session fails", function() Replan:LiftSessionFails() end))
  DR:On("PLAYER_LEVEL_UP", function()
    C_Timer.After(1.5, DR.Safe("replan level", function() Replan:LevelRetry() end))
  end)
  DR:On("PLAYER_DEAD", function() Replan.diverge = "after a death" end)

  -- /dr replan: recalculate now; /dr replan blocks: what is remembered; /dr replan clear: forget it all.
  DR.commands.replan = function(rest)
    rest = (rest or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if rest == "clear" then
      local k = 0
      for q, e in pairs(blocks()) do
        if type(e) == "table" and not e.lifted then Replan:Lift(q, "cleared"); k = k + 1 end
      end
      say(k > 0 and "forgot the blocked quests: they're back on the route" or "nothing blocked")
      if DR.Nav then DR.Nav:StepChanged() end
      return
    end
    -- #102: "replan" plans again from here (over a planner route too: it never leads, new #95)
    if rest ~= "blocks" then
      local can, miss = Replan:LiveCan()
      if not can then
        say(format("no route for %s, and planning one here needs %s", DR.CharKey(), tostring(miss)))
      elseif Replan.live.co then
        say("already planning")
      else
        Replan.live.lastT = nil
        Replan:LiveStart("you asked")
      end
      return
    end
    do
      local any = false
      for q, e in pairs(blocks()) do
        if type(e) == "table" and not e.lifted then
          any = true
          say(format("%s: %s (level %s)", DR.Nav.QuestName(q), tostring(e.why), tostring(e.level)))
        end
      end
      if not any then say("no blocked quests on this character") end
    end
  end

end
