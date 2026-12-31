-- Nav, part 5c (#153): free nearby actions (Here first), mounts, taxi notes, ad-hoc focus value, relocation.
local _, DR = ...
local Nav = DR.Nav
local floor, min, max, format, tonumber, tostring = math.floor, math.min, math.max, string.format, tonumber, tostring
local type, pairs, ipairs, tinsert, tremove = type, pairs, ipairs, table.insert, table.remove
local say, myLevel, flag, state, hasPos = Nav._.say, Nav._.myLevel, Nav._.flag, Nav._.state, Nav._.hasPos
local turnedIn, inLog, objectivesDone, questInfo = Nav._.turnedIn, Nav._.inLog, Nav._.objectivesDone, Nav._.questInfo
local questFactor, wasSkipped, indexRoute = Nav._.questFactor, Nav._.wasSkipped, Nav._.indexRoute
local condFails, addHistory, startStep, liveCall = Nav._.condFails, Nav._.addHistory, Nav._.startStep, Nav._.liveCall
local inCombat, onTaxi, K, timedHolds = Nav._.inCombat, Nav._.onTaxi, Nav._.K, Nav._.timedHolds
local openWork, questieGet, appendAdhoc = Nav._.openWork, Nav._.questieGet, Nav._.appendAdhoc
local sayAbout = Nav._.sayAbout


-- Free nearby actions first (#48): a ready turn-in within NEAR_TURNIN_YD (or a short detour, #163) and an accept the
-- route uses later within NEAR_ACCEPT_YD become the current action; walking away puts it back where the route had it.
-- A quest the route doesn't turn in gets an ad-hoc TURNIN at QuestieDB's finisher.
local logQuests = DR.LogQuestIds -- #186

-- The current step is a free action you're next to (or walking to): leave it alone.
function Nav:NearHold(s)
  if not (s and s.q and hasPos(s)) then return false end
  local lim
  if s.type == "TURNIN" then
    if not objectivesDone(s.q) or turnedIn(s.q) then return false end
    lim = K.NEAR_TURNIN_YD
  elseif s.type == "ACCEPT" then
    if inLog(s.q) or turnedIn(s.q) then return false end
    lim = K.NEAR_ACCEPT_YD
  else
    return false
  end
  lim = max(lim, tonumber(s._nearLim) or 0)
  local d = Nav.StepDistance(s)
  return d ~= nil and d <= lim + K.NEAR_HOLD_EXTRA
end

function Nav:RunSpeed()
  local v = tonumber(self.moveSpeed)
  return (v and v > 1) and v or Nav.CoreK.RUN_SPEED
end

-- #170: the mount you own: your class's mount by its spell, else a riding skill line (75: x1.6, 150: x2.0), else the
-- speed the router saw you ride (Replan.COST.mount); else on foot. -> factor, source
-- #1434: {factor, class, spell level} (client SpellLevels): another class's mount can read as known
local MOUNT_SPELLS = { [5784] = { 1.6, "WARLOCK", 40 }, [23161] = { 2.0, "WARLOCK", 60 }, -- Felsteed, Dreadsteed
  [13819] = { 1.6, "PALADIN", 40 }, [23214] = { 2.0, "PALADIN", 60 } } -- Warhorse, Charger
local RIDING = { "Riding$", "Horsemanship$", "Piloting$" }
function Nav:MountFactor()
  local now = GetTime()
  local c = self.mountF
  if c and now - c.t < K.MOUNT_READ_SEC then return c.f, c.src end
  local f, src, what, rank -- what: the spell id, skill line or seen speed that said so (#1434)
  local known = _G.IsPlayerSpell or _G.IsSpellKnown
  local cls, level = DR.Plain(select(2, UnitClass("player"))), tonumber(DR.Plain(UnitLevel("player"))) or 0
  for id, d in pairs(known and MOUNT_SPELLS or {}) do
    local m = d[1]
    if d[2] == cls and level >= d[3] and (not f or m > f) then
      local ok, v = pcall(known, id)
      if ok and v then f, src, what = m, "spell", id end
    end
  end
  if not f and GetNumSkillLines and GetSkillLineInfo then
    local okN, n = pcall(GetNumSkillLines)
    for k = 1, (okN and tonumber(n)) or 0 do
      local ok, name, isHeader, _, skill = pcall(GetSkillLineInfo, k)
      if ok and type(name) == "string" and not isHeader then
        for _, pat in ipairs(RIDING) do
          local r = tonumber(skill) or 0
          local m = name:find(pat) and (r >= 150 and 2 or r >= 75 and 1.6) or nil
          if m and (not f or m > f) then f, src, what, rank = m, "skill", name, r end
        end
      end
    end
  end
  if not f then
    local RP = DR.Replan
    local v = RP and RP.COST and tonumber(RP.COST.mount)
    if v then f, src, what = v >= K.MOUNT_EPIC_YD and 2 or 1.6, "seen", floor(v * 10 + 0.5) / 10 end
  end
  f, src = f or 1, src or "none"
  self.mountF = { t = now, f = f, src = src, what = what }
  if DR.MountNote then DR:MountNote(f, src, what, rank) end
  return f, src
end
-- #170: foot speed times that mount: the time to a giver ("Here first")
function Nav:OwnedSpeed() return Nav.CoreK.RUN_SPEED * (self:MountFactor()) end
DR:On("SKILL_LINES_CHANGED", function() Nav.mountF = nil end)
DR:On("LEARNED_SPELL_IN_TAB", function() Nav.mountF = nil end)

-- Steps `list` go back: a route step before the first later route step with a higher original index, an ad-hoc one to the end.
function Nav:MoveBack(list, how)
  local n = state()
  local i = n.step
  local move = {}
  for _, s in ipairs(list) do move[s] = true end
  local view, rest, tail = {}, {}, {}
  for j = 1, i - 1 do view[#view + 1] = self.steps[j] end
  for j = i, #self.steps do
    local s = self.steps[j]
    if not move[s] then rest[#rest + 1] = s end
  end
  for _, s in ipairs(list) do
    s._near, s._nearLim = nil, nil
    if s.dprep and s._idx then -- new #42: dungeon mode's block step: back before the block step put in after it
      local at = #rest + 1
      for k = 1, #rest do
        local t = rest[k]
        if t.dprep == s.dprep and (t._idx or 0) > s._idx then at = k break end
      end
      tinsert(rest, at, s)
    elseif s.adhoc or not s._idx then
      tail[#tail + 1] = s
    else
      local at = #rest + 1
      for k = 2, #rest do
        local t = rest[k]
        if not t.adhoc and (t._idx or 0) > s._idx then at = k break end
      end
      tinsert(rest, at, s)
    end
  end
  for _, s in ipairs(rest) do view[#view + 1] = s end
  for _, s in ipairs(tail) do view[#view + 1] = s end
  local order = {}
  for j, s in ipairs(view) do order[j] = s._idx end
  self.steps, n.order = view, order
  indexRoute(view, self.route)
  n.hold, n.holdSat = nil, nil
  addHistory(n, i, i, how)
  n.history[#n.history][5] = #list
  startStep(n)
end

-- An ad-hoc TURNIN for q at `spot` ({npc|object, map, x, y}), appended to the view; its index.
function Nav:AdhocTurnin(q, spot)
  local n, r = state(), self.route
  local name = Nav.QuestieName(q) or (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(q))
    or Nav.QuestName(q)
  local def = { type = "TURNIN", q = q, name = name, npc = spot.npc, object = spot.object,
    map = spot.map, x = spot.x, y = spot.y, note = "ready in your log; not turned in on the route" }
  n.adhoc = n.adhoc or {}
  n.adhoc[#n.adhoc + 1] = def
  local s = appendAdhoc(r, def)
  Nav.names[q] = Nav.names[q] or name
  self.steps[#self.steps + 1] = s
  n.order = n.order or {}
  local order = {}
  for j, x in ipairs(self.steps) do order[j] = x._idx end
  n.order = order
  indexRoute(self.steps, r)
  return #self.steps
end

function Nav:NearFirst()
  local n = state()
  if not (n and self.route) or n.hold == n.step then return false end
  if flag(UnitIsDeadOrGhost) or (IsInInstance and IsInInstance()) then return false end
  local pm, px, py = DR.Pos()
  if not (pm and px and py) then return false end
  local i = n.step
  local cur = self.steps[i]
  if cur and (cur.type == "DUNGEON" or timedHolds(cur)) then return false end
  local now = GetTime()
  -- A near action you walked away from goes back where the route had it.
  if cur and cur._near and not self:Satisfied(cur, true, i) and not self:NearHold(cur) then
    self.nearDeclined[cur.q] = now
    local label = cur.name or Nav.QuestName(cur.q)
    self:MoveBack({ cur }, "near-back")
    if DR.RecDecision then DR:RecDecision("near-back", cur._idx, cur.q, label .. ": you walked on; back on the route") end
    self:SkipSatisfied(false, "near-back")
    self:StepChanged()
    return true
  end
  if self:NearHold(cur) then return false end -- already on one
  local curPos = cur and (hasPos(cur) and cur or self:NextPos(i))
  local dCur = curPos and Nav.StepDistance(curPos)
  local speed = self:OwnedSpeed() -- #170: foot speed times the mount you own, not what you do right now
  local W = DR.Walk and DR.Walk.NearYards and DR.Walk -- #669: a spot behind a wall is as far as the walk
  local held = self:PullHolds("reroute", cur) -- #1425: no detour from a re-route's step, only what is next to you
  local cands, ready = {}, self.nearReady or {}
  self.nearReady = ready
  for k = #ready, 1, -1 do ready[k] = nil end
  -- #1391: a grind never goes before what is at hand: a refusal ends when you are back in range, accepts reach as hand-ins do
  local grind = cur and cur.type == "GRIND" and cur.v6 ~= "killmore"
  local accYd = grind and max(K.NEAR_ACCEPT_YD, K.NEAR_TURNIN_YD) or K.NEAR_ACCEPT_YD
  local function declined(q, spot)
    local t = self.nearDeclined[q]
    if not t or now - t >= K.NEAR_DECLINE_SEC then return false end
    local d = grind and spot and hasPos(spot) and Nav.StepDistance(spot)
    return not (d and d <= K.NEAR_TURNIN_YD)
  end
  -- (1) ready turn-ins of quests in the log: the route's TURNIN ahead, else QuestieDB's finisher.
  for _, q in ipairs(logQuests()) do
    -- new #131: the X ("Don't suggest this again"; not Plan.Hold) refuses its turn-in too: never "here first"
    if objectivesDone(q) and not turnedIn(q) and (grind or not declined(q))
      and not (DR.AdviceBlocked and DR.AdviceBlocked("step:q:" .. tostring(q))) then
      local j, spot
      for k = i, #self.steps do
        local s = self.steps[k]
        if s.type == "TURNIN" and s.q == q and hasPos(s) and not condFails(s.cond) then j, spot = k, s break end
      end
      if not spot then
        local c = self.qtCache and self.qtCache[q]
        if c and now - c.t < 30 then spot = c.spot or nil
        else
          spot = Nav.QuestieTurnin(q)
          self.qtCache = self.qtCache or {}
          self.qtCache[q] = { t = now, spot = spot or false }
        end
      end
      local d = spot and hasPos(spot) and Nav.StepDistance(spot)
      if d and declined(q, spot) then d = nil end
      if d then ready[#ready + 1] = spot end
      if d and W and (d <= K.NEAR_DETOUR_MAX_YD or d / speed <= K.NEAR_DETOUR_MAX_SEC) then d = W.NearYards(spot, d) end
      -- new #42: "/dr dungeon! <name>": nothing outside the dungeon's block, not even a turn-in next to you
      local Dg = DR.Dungeon
      if d and Dg and Dg.Outside and Dg:Outside(j and self.steps[j] or { type = "TURNIN", q = q }, true) then d = nil end
      if d and j ~= i then
        local ok, sec = d <= K.NEAR_TURNIN_YD, d / speed
        if not ok and not held and (d <= K.NEAR_DETOUR_MAX_YD or d / speed <= K.NEAR_DETOUR_MAX_SEC) and dCur and curPos then
          local via = Nav.PointDistance(spot, curPos)
          if via then
            sec = (d + via - dCur) / speed
            ok = sec <= K.NEAR_DETOUR_SEC
          end
        end
        if ok then cands[#cands + 1] = { q = q, j = j, spot = spot, d = d, sec = sec, kind = "TURNIN" } end
      end
    end
  end
  -- #170: while you work, a lone turn-in waits: next to you, a batch or its follow-up next only
  if #cands > 0 and self:Working(i) then
    for k = #cands, 1, -1 do
      if not self:TurninNow(cands[k].spot, cands[k].d, i, ready) then tremove(cands, k) end
    end
  end
  -- (2) accepts the route uses later.
  for k = i + 1, #self.steps do
    local s = self.steps[k]
    if s.type == "ACCEPT" and hasPos(s) and not declined(s.q, s) and not wasSkipped(k) and self:Ready(s, k)
      and not (DR.Dungeon and DR.Dungeon.Outside and DR.Dungeon:Outside(s, true)) then -- new #42
      local d = Nav.StepDistance(s)
      if d and W and d <= accYd then d = W.NearYards(s, d) end
      if d and d <= accYd then
        cands[#cands + 1] = { q = s.q, j = k, spot = s, d = d, sec = d / speed + 3, kind = "ACCEPT" }
      end
    end
  end
  if #cands == 0 then return false end
  table.sort(cands, function(a, b) return a.sec < b.sec end)
  -- Turn-ins the route lacks get their ad-hoc step now.
  for _, c in ipairs(cands) do
    if not c.j then c.j = self:AdhocTurnin(c.q, c.spot) end
  end
  local moving, block = {}, {}
  for _, c in ipairs(cands) do
    if c.j > i and not moving[c.j] then
      moving[c.j] = true
      block[#block + 1] = c.j
    end
  end
  -- A turn-in is always safe; an accept must not jump a step its quest needs.
  for k = #block, 1, -1 do
    local j = block[k]
    local s = self.steps[j]
    if s.type == "ACCEPT" and not self:CanJump(s, j, i, moving, true, true) then
      moving[j] = nil
      tremove(block, k)
    end
  end
  if #block == 0 then return false end
  local first
  for _, c in ipairs(cands) do
    if moving[c.j] then
      first = first or c
      local s = self.steps[c.j]
      s._near = true
      s._nearLim = c.d > (c.kind == "TURNIN" and K.NEAR_TURNIN_YD or K.NEAR_ACCEPT_YD) and c.d or nil
    end
  end
  local fs = self.steps[first.j]
  self:PullForward(i, block, moving, "near", block[1])
  local verb = first.kind == "TURNIN" and "turn in" or "accept"
  local label = fs.name or Nav.QuestName(first.q)
  local more = #block > 1 and format(", %d more next to you", #block - 1) or ""
  local text = format("Here first: %s %s (%d yd)%s", verb, label, floor(first.d + 0.5), more)
  sayAbout(first.q, format("Here first: %s %s (%d yd)%s", verb, Nav.ChatName(first.q, label), floor(first.d + 0.5), more)) -- #143
  if DR.RecDecision then DR:RecDecision("near", fs._idx, first.q, text, first.sec) end
  self:SkipSatisfied(false, "near")
  self:StepChanged()
  return true
end

-- #170: the taxi map opened while the work here is open: one line per zone with ready hand-ins the route does not
-- take before that work ("Stormwind City has 1 hand-in (420 XP): not on the route now"). Text only; every open.
local NO_NOTE = { FLY = true, HEARTH = true, BOAT = true, DEATHWARP = true }
function Nav:TaxiNote()
  local n = state()
  if not (n and self.route) then return nil end
  local pm = DR.Pos()
  local i = n.step
  local cur = self.steps[i]
  if not pm or (cur and NO_NOTE[cur.type]) then return nil end
  local V6 = DR.Replan and DR.Replan.V6
  local same = V6 and V6.SamePlace
  local function here(m) return m == pm or (same and m and same(m, pm)) or false end -- (a cave or sub-map of your zone)
  local workAt
  for j = i, min(#self.steps, i + K.WORK_AHEAD - 1) do
    local s = self.steps[j]
    if openWork(s, j) and here(s.map) then workAt = j break end
  end
  if not workAt then return nil end
  local byZone, order = {}, {}
  for _, q in ipairs(logQuests()) do
    if objectivesDone(q) and not turnedIn(q) then
      local at, spot
      for k = i, #self.steps do
        local s = self.steps[k]
        if s.type == "TURNIN" and s.q == q and hasPos(s) then at, spot = k, s break end
      end
      spot = spot or Nav.QuestieTurnin(q)
      if spot and hasPos(spot) and not here(spot.map) and not (at and at < workAt) then
        local z = byZone[spot.map]
        if not z then z = { n = 0, xp = 0, later = 0 }; byZone[spot.map] = z; order[#order + 1] = spot.map end
        z.n, z.xp = z.n + 1, z.xp + (self:QuestValueXP(q) or 0)
        if at then z.later = z.later + 1 end
      end
    end
  end
  local zone, out = DR.ZoneName(pm) or "here", {}
  for _, m in ipairs(order) do
    local z = byZone[m]
    local why = z.later == z.n and format("the route takes %s after the work in %s", z.n == 1 and "it" or "them", zone)
      or "not on the route now"
    local line = format("%s has %d hand-in%s%s: %s", tostring(DR.ZoneName(m) or "?"), z.n, z.n == 1 and "" or "s",
      z.xp > 0 and format(" (%d XP)", floor(z.xp + 0.5)) or "", why)
    say(line)
    out[#out + 1] = line
  end
  return out
end

-- Ad-hoc focus value (#48): a quest the route doesn't have takes the focus only with objective credit in the last
-- ADHOC_RECENT s and XP per second at least ADHOC_VALUE_MIN of the route's (Plan.QuestWorth with #283); it gives the
-- route back after ADHOC_STALE s idle.
local function questieXP(q)
  local loader = _G.QuestieLoader
  local ok, QX = pcall(function() return loader and loader:ImportModule("QuestXP") end)
  local e = ok and type(QX) == "table" and type(QX.db) == "table" and QX.db[q]
  if type(e) == "table" then return tonumber(e[2]), tonumber(e[1]) end -- base XP, XP level
  return nil
end

local function logLevel(q)
  local QL = C_QuestLog
  local idx = QL and QL.GetLogIndexForQuestID and QL.GetLogIndexForQuestID(q)
  local info = idx and QL.GetInfo and QL.GetInfo(idx)
  local l = info and tonumber(DR.Plain(info.level))
  return (l and l > 0) and l or nil
end

-- The XP quest q gives you now: route data, else Questie's base XP, else a rough guess by level.
function Nav:QuestValueXP(q)
  local qi = questInfo(q)
  if qi and tonumber(qi.xp) then return tonumber(qi.xp) end
  local pl = myLevel()
  local base, xl = questieXP(q)
  local ql = xl or tonumber(questieGet(DR.Data.Quests(), q, "questLevel")) or logLevel(q)
  if base and ql then return base * questFactor(ql, pl) end
  if ql then return 65 * ql * questFactor(ql, pl) end
  return nil
end

-- #799: the log quests (q too) with open work on one of q's mobs: they share its kills
local function killShare(q)
  local W = DR.Waste
  local npcs = W and W.QuestNpcs and W.QuestNpcs(q)
  if not (npcs and #npcs > 0 and DR.LogQuestIds) then return 1 end
  local mine, n = {}, 1
  for _, m in ipairs(npcs) do mine[m] = true end
  for _, x in ipairs(DR.LogQuestIds()) do
    if x ~= q and not objectivesDone(x) then
      for _, m in ipairs(W.QuestNpcs(x)) do if mine[m] then n = n + 1 break end end
    end
  end
  return n
end

-- XP per second for finishing quest q from here, the route's XP per second, the seconds and the XP. #799
-- (Plan.K.adhocKills): the XP counts the kills' XP (kxp), the kills run at the model's cycle and are shared with the
-- log quests that need the same mobs; gap: the expected seconds to the next credit.
function Nav:AdhocRate(q)
  local r = self.route or {}
  local lam = tonumber(r.lambda) or ((tonumber(r.predictedXPH) or 0) / 3600)
  if not lam or lam <= 0 then lam = 3 end
  local xp = self:QuestValueXP(q)
  if not xp then return nil, lam end
  local Pl = DR.Plan
  local on = Pl and Pl.K and Pl.K.adhocKills
  local spk, kx1, share = K.ADHOC_SEC_PER_KILL, 0, 1
  if on then
    spk = tonumber(Pl.KillSecNow and Pl.KillSecNow()) or spk
    local pl = myLevel()
    kx1 = tonumber(self:MobXP()) or (DR.Model and DR.Model.MobXP(pl, pl)) or 0
    share = killShare(q)
  end
  local kills, gap = 0, nil
  local objs = DR.LogObjectives(q)
  local PG = DR.ProfGate
  local buy = PG and PG.BuyTrip and PG.BuyTrip(q, objs) or nil -- #1443: a vendor's item is a trip, not kills
  if buy then gap = buy.travel + buy.work end
  for k, o in ipairs(type(objs) == "table" and objs or {}) do
    local have, need = tonumber(DR.Plain(o.numFulfilled)), tonumber(DR.Plain(o.numRequired))
    if have and need and need > have and not DR.Plain(o.finished) and not (buy and buy.set[k]) then
      local p = 1
      if o.type == "item" then
        p = DR.DropK.DEFAULT_P
        local rt = liveCall("ObjectiveRate", q, k)
        if type(rt) == "table" and (tonumber(rt.kills) or 0) >= 3 then
          p = max(0.05, (tonumber(rt.drops) or 0) / rt.kills)
        end
      end
      kills = kills + (need - have) / p
      gap = min(gap or 1e9, spk / p)
    end
  end
  local sec = kills * spk / share
  local kxp = kills * kx1 / share
  local t = Nav.QuestieTurnin(q)
  local d = t and Nav.StepDistance(t)
  local home = d and d / self:RunSpeed() or 60
  if buy then
    local ok, v = pcall(DR.TravelNet.Seconds, buy.at, t) -- (from the last vendor)
    sec, home = sec + buy.travel + buy.work, ok and tonumber(v) or home
  end
  sec = sec + home + 20
  xp = xp + kxp
  return xp / max(1, sec), lam, sec, xp, kxp, gap
end

-- #799: the progress windows of an ad-hoc quest: the focus test's and the release's, each at least the margin x the
-- expected seconds to its next credit (Plan.K.adhocKills)
function Nav:AdhocWindow(q, gap)
  local Pl = DR.Plan
  local recent, stale = K.ADHOC_RECENT, K.ADHOC_STALE
  if Pl and Pl.K and Pl.K.adhocKills then
    if gap == nil then gap = select(6, self:AdhocRate(q)) end
    local w = (tonumber(gap) or 0) * K.ADHOC_GAP_MARGIN
    recent, stale = max(recent, w), max(stale, w)
  end
  return recent, stale
end

-- #799: when the plan's next XP is a grind, its seconds an XP (Plan.GrindBid), else nil
local function grindBidNow(Pl)
  local p = Pl.Get and Pl.Get()
  local st = type(p) == "table" and Pl.Current and Pl.Current(p)
  if type(st) ~= "table" or not Pl.GrindBid then return nil end
  local COST = DR.Replan and DR.Replan.COST
  local ga = COST and COST.GrindArgs and { COST.GrindArgs() } or nil
  return Pl.GrindBid(st, Pl.LevelNow(), p.class, ga)
end

-- #283 (Plan.K.focusLedger): the value test in seconds (Plan.QuestWorth) -> nil when it passes, else the why. #799:
-- the kills' XP (kxp) pays at the grind's price when the plan's next XP is a grind (else the ask): only the seconds
-- over it are charged against the reward.
local function adhocWorthWhy(Pl, q, sec, xp, kxp)
  local net, restXP = sec, xp
  if kxp and kxp > 0 and sec and xp then
    local kp = grindBidNow(Pl) or select(2, Pl.XPSec())
    restXP, net = xp - kxp, max(0, sec - kxp * (tonumber(kp) or 0))
  end
  local ok, verdict, _, ask = Pl.QuestWorth(q, restXP, net)
  if ok then return nil end
  local left = sec and format("~%.1f min left", sec / 60) or "its time left unknown"
  if verdict then return format("the plan's quest ledger skips it (%s)", left) end
  if net ~= sec then
    return format("%s for %d XP (%d of it kills), ~%.1f min past the kills' worth for its %d, worth ~%.1f min at the "
      .. "plan's price", left, floor(xp + 0.5), floor(kxp + 0.5), net / 60, floor(restXP + 0.5), restXP * (tonumber(ask) or 0) / 60)
  end
  return format("%s for %d XP, worth ~%.1f min at the plan's price", left, floor(xp + 0.5), xp * (tonumber(ask) or 0) / 60)
end

-- #1443: is quest q worth its time left at the plan's price? AdhocOK's value test alone (no progress test, no record).
function Nav:AdhocWorth(q)
  local rate, lam, sec, xp, kxp = self:AdhocRate(q)
  local Pl = DR.Plan
  if Pl and Pl.K and Pl.K.focusLedger and Pl.QuestWorth then return adhocWorthWhy(Pl, q, sec, xp, kxp) == nil end
  return not (rate and rate < K.ADHOC_VALUE_MIN * lam)
end

local adhocSaid = {}
function Nav:AdhocOK(q)
  local why, kind
  local rate, lam, sec, xp, kxp, gap = self:AdhocRate(q)
  local recent = self:AdhocWindow(q, gap or false)
  if not self:RecentProgress(q, recent) then
    why = recent == 60 and "no objective progress in the last minute"
      or format("no objective progress in the last %.1f min", recent / 60)
    kind = "idle"
  else
    local Pl = DR.Plan
    if Pl and Pl.K and Pl.K.focusLedger and Pl.QuestWorth then
      why = adhocWorthWhy(Pl, q, sec, xp, kxp)
      kind = why and "value"
    elseif rate and rate < K.ADHOC_VALUE_MIN * lam then
      why, kind = format("~%.1f XP/s left vs the route's ~%.1f", rate, lam), "value"
    end
  end
  if not why then return true end
  local now, said = GetTime(), q .. ":" .. kind
  if DR.RecDecision and not (adhocSaid[said] and now - adhocSaid[said] < 600) then
    adhocSaid[said] = now
    DR:RecDecision("adhoc-skip", nil, q, format("%s: not on the route, %s; staying on the route", Nav.QuestName(q), why))
  end
  return false
end

-- The current ad-hoc objective stalled: it and its ad-hoc turn-in go to the end of the route
-- (progress on it pulls it forward again).
function Nav:ReleaseAdhoc()
  local n = state()
  if not (n and self.route) then return false end
  local i = n.step
  local cur = self.steps[i]
  if not (cur and cur.adhoc and cur.type == "COMPLETE" and cur.q) or cur.lpGoto then return false end
  local q = cur.q
  if not inLog(q) or objectivesDone(q) then return false end -- Check moves on
  if self.activeQ == q or self:RecentProgress(q, K.ADHOC_STALE) then return false end
  if GetTime() - (self.focusT[q] or 0) < K.ADHOC_STALE then return false end
  local _, stale = self:AdhocWindow(q) -- (#799: never under ADHOC_STALE, so read only past it)
  if self:RecentProgress(q, stale) or GetTime() - (self.focusT[q] or 0) < stale then return false end
  local list = { cur }
  for j = i + 1, #self.steps do
    local s = self.steps[j]
    if s.q == q and s.adhoc and s.type == "TURNIN" then list[#list + 1] = s end
  end
  self:MoveBack(list, "release")
  local text = format("Back to the route: %s isn't on it and hasn't moved for %d min", cur.name or Nav.QuestName(q),
    floor(stale / 60))
  say(format("Back to the route: %s isn't on it and hasn't moved for %d min", Nav.ChatName(q, cur.name), floor(stale / 60)))
  if DR.RecDecision then DR:RecDecision("adhoc-release", cur._idx, q, text) end
  self:SkipSatisfied(false, "release")
  self:StepChanged()
  return true
end

-- #162: a hearth, a flight landing or a new zone moved you: NOW is looked at again at once; an ad-hoc objective now
-- far away goes back as ReleaseAdhoc's would; then the focus and re-route.
function Nav:Relocated(why)
  local n = state()
  if not (n and self.route) or inCombat() or onTaxi() or Nav.PlayerDead() then return false end
  local cur = self.steps[n.step]
  local moved = false
  if cur and cur.adhoc and not cur.lpGoto and cur.type == "COMPLETE" and cur.q and n.hold ~= n.step and inLog(cur.q)
    and not objectivesDone(cur.q) then
    local d = hasPos(cur) and Nav.StepDistance(cur) or nil
    if not d or d > K.RELOCATE_FAR_YD then
      local list = { cur }
      for j = n.step + 1, #self.steps do
        local s = self.steps[j]
        if s.q == cur.q and s.adhoc and s.type == "TURNIN" then list[#list + 1] = s end
      end
      self:MoveBack(list, "relocate")
      self.focusT[cur.q] = nil
      local text = format("Back to the route: %s is far from here now (%s)", cur.name or Nav.QuestName(cur.q), tostring(why))
      say(format("Back to the route: %s is far from here now", Nav.ChatName(cur.q, cur.name)))
      if DR.RecDecision then DR:RecDecision("adhoc-release", cur._idx, cur.q, text) end
      self:SkipSatisfied(false, "relocate")
      self:StepChanged()
      moved = true
    end
  end
  self:FocusTick()
  if self:Reroute(false) then moved = true end
  self:UpdateArrow(true)
  return moved
end

local scanPending = false
DR:On("QUEST_LOG_UPDATE", function()
  if scanPending then return end
  scanPending = true
  C_Timer.After(0.5, DR.Safe("nav progress", function()
    scanPending = false
    Nav:ScanProgress()
  end))
end)
DR:On("PLAYER_REGEN_ENABLED", function()
  Nav.combatEndT = GetTime() -- #170: Nav:Working
  C_Timer.After(0.5, DR.Safe("nav focus", function()
    Nav:FocusTick()
    if Nav.qfocusCombat then Nav:ApplyQuestieFocus() end -- #104: the focus change skipped in combat
  end))
end)
