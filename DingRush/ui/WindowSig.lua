-- UI (#1009): the window's change signature. The nav tick rebuilds the rows only when one of their inputs moved: numbers
-- and table refs read into a reused array, compared in place (no garbage). Clicks, events and UI:Refresh build as before.
local _, DR = ...
local UI = DR.UI
local floor, type, pcall, pairs = math.floor, type, pcall, pairs
local TIP_ROTATE = UI._.TIP_ROTATE
local BACKSTOP = 90 -- s: rows this old are built again whatever moved, so an input the signature misses heals itself
-- the change counters the rows read (DR.Gen)
local GEN = { "quest", "bag", "skills", "equip", "zone", "level", "group", "money", "step", "aura", "currency", "talent" }
local taken, probe, nTaken = {}, {}, -1
local NONE = {}
UI.sigStats = { builds = 0, skips = 0, moved = 0 }

-- two values alike, tables by content (5 levels deep); false and the first key that differs
local function same(a, b, depth)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" or depth > 5 then return false end
  for k, v in pairs(a) do if not same(v, b[k], depth + 1) then return false, k end end
  for k in pairs(b) do if a[k] == nil then return false, k end end
  return true
end
UI._.sameRows = same

local function unit(fn)
  if type(fn) ~= "function" then return false end
  local ok, v = pcall(fn, "player")
  return ok and DR.Plain(v) and true or false
end
local function call(o, m)
  local fn = o and o[m]
  if type(fn) ~= "function" then return false end
  local ok, a = pcall(fn, o)
  return ok and a or false
end
-- an input that comes again as a new table with the same content (Live's open objectives every MEMO_SEC, the hunted
-- objective out of them, the XP buff offer each scan): a version per slot that moves only with the content
local seenV, verV = {}, {}
local function version(k, v)
  if v == nil then v = false end
  if v ~= seenV[k] then
    if not same(v, seenV[k], 1) then verV[k] = (verV[k] or 0) + 1 end
    seenV[k] = v
  end
  return verV[k] or 0
end

-- the plan's eta is worked out again as a new table every few seconds: a version that moves only with its texts
local etaSeen, etaVer, etaOut, etaTip = nil, 0, false, false
local function etaVersion(PP, p)
  local e = type(p) == "table" and p.eta or false
  if e ~= etaSeen then
    etaSeen = e
    local okF, f = pcall(PP.Eta, p)
    local okT, tl = PP.EtaTip and pcall(PP.EtaTip, p)
    f, tl = okF and f or false, okT and tl or false
    if not (same(f, etaOut, 1) and same(tl, etaTip, 1)) then etaVer = etaVer + 1 end
    etaOut, etaTip = f, tl
  end
  return etaVer
end

-- the gear goals come again as a new table from their job: a version that moves only with the tip lines they give
local goalsSeen, goalsVer, goalsTips = nil, 0, false
local function goalsVersion(G)
  local g = G.lastGoals or false
  if g ~= goalsSeen then
    goalsSeen = g
    local ok, tl = false, false
    if g then ok, tl = pcall(G.Tips, G) end -- (no goals yet: none built here, gearTips queues the first)
    tl = ok and tl or false
    if not same(tl, goalsTips, 1) then goalsVer = goalsVer + 1 end
    goalsTips = tl
  end
  return goalsVer
end
-- the live router's outlook (the header hover's road ahead) comes again from its job: a version that moves with its lines
local outSeen, outVer, outLines = nil, 0, false
-- (#1009 d: the lines a build showed, so a build that already read a new outlook is not followed by an equal one)
local olRaw, olBuilt, olAt = UI.OutlineLines, nil, nil
if olRaw then
  UI.OutlineLines = function(r)
    local l = olRaw(r)
    if UI._.posT.on and r == (DR.Nav and DR.Nav.route) then olBuilt = l or false end
    return l
  end
end
local outAsked = -math.huge
local function outlookVersion(lp, Nav)
  local o = type(lp) == "table" and lp.outlook or false
  -- #1009 f: only a call makes a due outlook again (a kill's XP, the pace): asked here once per OUT_SEC
  local now, K = GetTime(), DR.Replan and DR.Replan._ and DR.Replan._.K
  local sec = K and tonumber(K.OUT_SEC) or 30
  local due = type(o) == "table" and tonumber(o.t) and now - o.t >= sec and now - outAsked >= sec
  if o ~= outSeen or due then
    if due then outAsked = now end
    local ok, tl = pcall(olRaw or UI.OutlineLines, Nav.route)
    outSeen = type(lp) == "table" and lp.outlook or false -- (the one the call made, when it made one now)
    tl = ok and tl or false
    if not same(tl, outLines, 1) then outVer = outVer + 1 end
    outLines = tl
  end
  return outVer
end
-- #1009 g: the tip line as it would show now (text, colour, kind), asked with the last build's arguments: its pool
-- (gear goals, offers, notices, the replan's marks) moves without another input. The UI fields it sets are put back.
local tipSeen, tipVer, tipSaved = nil, 0, {}
local TIP_FIELDS = { "offerKey", "offerKind", "tipRotates", "mailShort", "foodTip", "dungeonTip", "routerKeys" }
local function tipVersion(Nav, take)
  local b, tt = UI._.tipBuilt, UI._.tipText
  if take or not (b and tt) then return tipVer end -- (a build's start: the build says its tip line)
  local saved, a = tipSaved, b.args
  for i, k in ipairs(TIP_FIELDS) do saved[i] = UI[k] end
  local ok, t, c, k = pcall(tt, Nav, a[1], a[2], a[3], a[4], a[5])
  for i, f in ipairs(TIP_FIELDS) do UI[f] = saved[i] end
  if not ok then return tipVer end
  local s = tipSeen or b
  if t ~= s[1] or c ~= s[2] or k ~= s[3] then tipVer, tipSeen = tipVer + 1, { t, c, k } end
  return tipVer
end
-- the route's age as UI.AgeText rounds it (minutes under 2 h, then hours)
local function ageStep(r)
  local age = UI.RouteAge(r)
  if not age then return false end
  if age < 7200 then return floor((age + 30) / 60) end
  return -floor((age + 1800) / 3600)
end

-- #1009 (c): the quest log as the rows read it (ids, complete, objective counts and texts): every quest event bumps
-- DR.Gen.quest (a party member's log, a loot), most change nothing a row shows; a version that moves with the content
local qlGen, qlVer, qlVals, qlN, qlEv = -1, 0, {}, 0, 0
for _, ev in ipairs({ "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED" }) do
  DR:On(ev, function() qlEv = qlEv + 1 end)
end
local qn
local function qput(v)
  qn = qn + 1
  if v == nil then v = false end
  if qlVals[qn] ~= v then qlVals[qn], qlN = v, -1 end
end
local function questVersion()
  local g = DR.Gen and DR.Gen.quest or 0
  if g == qlGen then return qlVer end
  qlGen, qn = g, 0
  local was = qlN
  local infos = DR.QuestLogInfos and DR.QuestLogInfos() or { n = 0 }
  local QL = C_QuestLog
  for k = 1, infos.n or 0 do
    local info = infos[k]
    local q = info and not info.isHeader and DR.Plain(info.questID)
    if q then
      qput(q); qput(QL and QL.IsComplete and DR.Plain(QL.IsComplete(q)))
      local ok, objs = false, nil
      if QL and QL.GetQuestObjectives then ok, objs = pcall(DR.LogObjectives, q) end
      if ok and type(objs) == "table" then
        for i = 1, #objs do
          local o = objs[i]
          if type(o) == "table" then
            qput(DR.Plain(o.text)); qput(DR.Plain(o.numFulfilled)); qput(DR.Plain(o.numRequired)); qput(DR.Plain(o.finished))
          end
        end
      end
      qput(true) -- (the quest's end: objectives never run into the next one)
    end
  end
  if qn ~= was then qlN = -1 end
  if qlN == -1 then
    for i = qn + 1, #qlVals do qlVals[i] = nil end
    qlVer, qlN = qlVer + 1, qn
  end
  return qlVer
end
UI._.questVersion = questVersion

-- #1009 (d): the party as anything reads it (who, level, class, role, leader, online): GROUP_ROSTER_UPDATE bumps
-- DR.Gen.group for every roster event, most leave the party as it was; a version that moves with the roster
local grGen, grVer, grVals, grN = -1, 0, {}, 0
local gn, grMoved
local function gput(v)
  gn = gn + 1
  if v == nil then v = false end
  if grVals[gn] ~= v then grVals[gn], grMoved = v, true end
end
local function gcall(fn, ...)
  if type(fn) ~= "function" then return false end
  local ok, a, b = pcall(fn, ...)
  if not ok then return false end
  return DR.Plain(a), DR.Plain(b)
end
local function groupVersion()
  local g = DR.Gen and DR.Gen.group or 0
  if g == grGen then return grVer end
  grGen, gn, grMoved = g, 0, false
  local raid = gcall(IsInRaid) and true or false
  gput(gcall(IsInGroup)); gput(raid); gput(gcall(GetNumGroupMembers))
  local max = raid and 40 or 4
  for k = 1, max do
    local u = (raid and "raid" or "party") .. k
    if gcall(UnitExists, u) then
      local name, realm = gcall(UnitName, u)
      local _, cls = gcall(UnitClass, u)
      gput(u); gput(gcall(UnitGUID, u)); gput(name); gput(realm); gput(cls); gput(gcall(UnitLevel, u))
      gput(gcall(UnitGroupRolesAssigned, u)); gput(gcall(UnitIsGroupLeader, u)); gput(gcall(UnitIsConnected, u))
    end
  end
  gput(gcall(UnitIsGroupLeader, "player")); gput(gcall(UnitGroupRolesAssigned, "player"))
  if gn ~= grN then grMoved = true end
  if grMoved then
    for i = gn + 1, #grVals do grVals[i] = nil end
    grVer, grN = grVer + 1, gn
  end
  return grVer
end
UI._.groupVersion = groupVersion

-- #1009 (d): the position as the rows show it. A build records its position texts (UI.PosDep); while it read the
-- position only through them, the signature runs them again each tick (a version that moves when one says something
-- else), else the raw x, y are inputs. Versions are negative: never equal to a position.
local posT = UI._.posT
local pos0 = DR.Pos
local fixed, fm, fx, fy = false, nil, nil, nil -- (one read for a whole replay: the same instant)
function DR.Pos()
  if fixed then return fm, fx, fy end
  if posT.on and posT.depth == 0 then posT.loose = true end
  return pos0()
end
local posCur, pvVer, xAt = false, -1e9, nil
local takeX, takeY -- (the position as the last build started)
local function sameOut(rec, ok, ...)
  if not ok or select("#", ...) ~= rec.nr then return false end
  for i = 1, rec.nr do if not same((select(i, ...)), rec[rec.na + i], 1) then return false end end
  return true
end
-- (every tick, the player still or not: the times also follow the speed, the walk grid, a cooldown)
local function posVersion(l, pm, px, py)
  posT.depth = posT.depth + 1 -- (a build in slices: what runs here is not its)
  fixed, fm, fx, fy = true, pm, px, py
  for i = 1, #l do
    local rec = l[i]
    if not sameOut(rec, pcall(rec.fn, unpack(rec, 1, rec.na))) then pvVer = pvVer - 1 break end
  end
  fixed = false
  posT.depth = posT.depth - 1
  return pvVer
end
UI.sigStats.loose = 0

local t, n, names = taken, 0, {}
UI.sigNames = names
local function put(v, name)
  n = n + 1
  if v == nil then t[n] = false else t[n] = v end
  if names[n] == nil then names[n] = name end
end
-- the inputs into `into` (1..n) -> n; each with its name (UI.sigNames, the debug timings' "window rows: <name>")
local function fill(into, Nav)
  t, n = into, 0
  local G = DR.Gen
  for i = 1, #GEN do
    local k = GEN[i]
    if k == "quest" then put(questVersion(), "quest log"); put(qlEv, "quest events")
    elseif k == "group" then put(groupVersion(), "group")
    else put(G and G[k] or 0, k) end
  end
  local nv = DingRushLog and DingRushLog.nav
  put(Nav.route, "route"); put(Nav.steps, "steps"); put(nv, "nav"); put(nv and nv.step, "step"); put(nv and nv.hold, "hold")
  posT.depth = posT.depth + 1 -- (the signature's own read)
  local pm, px, py = DR.Pos()
  posT.depth = posT.depth - 1
  put(pm, "map") -- (the facing is not one: no row says it, Nav.Direction's turn is unused)
  xAt = n + 1
  if into == taken then takeX, takeY = px, py end
  if posCur then put(posVersion(posCur, pm, px, py), "position"); put(false, "position y")
  else put(px, "position"); put(py, "position y") end
  put(Nav.MyXP and Nav.MyXP(), "xp"); put(Nav.MyLevel and Nav.MyLevel(), "level now")
  put(unit(UnitAffectingCombat), "combat"); put(unit(UnitOnTaxi), "taxi"); put(unit(UnitIsAFK), "afk")
  put(Nav.PlayerDead and Nav.PlayerDead(), "dead")
  put(Nav.arrow, "arrow"); put(Nav.hearthAdvice, "hearth advice"); put(Nav.dropOffer, "drop offer")
  put(Nav.answer, "answer"); put(Nav.atMerchant, "merchant"); put(Nav.buyOffer, "buy offer")
  local L = DR.Live or NONE -- (every input keeps its index: UI.sigStats counts by it)
  put(L.offer, "live offer"); put(L.objActive, "objective"); put(version("hunt", L.huntObj), "hunted")
  put(version("log", L.logOpen), "open objectives")
  local lw = L.wp
  put(lw, "waypoint"); put(type(lw) == "table" and lw.act, "waypoint act")
  local RP = DR.Replan
  local lp = RP and RP.live -- (Replan:Progress's inputs: its text is a new string)
  put(call(RP, "Busy"), "replan busy"); put(call(RP, "Notice"), "replan notice"); put(RP and RP.showUntil, "replan shown")
  local shown = type(lp) == "table" and (lp.co or (lp.ready and not lp.ready.show))
    and not (lp.req and lp.req.quiet and Nav.route)
  olAt = n + 1
  put(UI.OutlineLines and outlookVersion(lp, Nav), "outlook")
  put(shown and true, "plan bar") -- (its fraction is the bar's, drawn in place: progressTick)
  local Pl, PP = DR.Plan, DR.PlanPage
  put(Pl and Pl.Busy and Pl.Busy(), "plan busy")
  local p = PP and PP.Active and PP.Active()
  put(p, "plan"); put(PP and PP.Eta and etaVersion(PP, p), "plan eta")
  -- the drift is said in whole minutes and by its tone (UI.DriftWords, UI.DriftTone); the bars take the raw seconds
  local d = Nav.DriftNow and tonumber(Nav.DriftNow())
  put(d and UI.DriftTone(d), "drift tone"); put(d and floor(math.abs(d) / 60 + 0.5), "drift min"); put(d and d > 0, "drift late")
  put(version("xpbuff", DR.XPBuff and DR.XPBuff.offer), "xp buff"); put(DR.Group and DR.Group.offer, "group offer")
  put(DR.Craft and DR.Craft.merchantTip, "merchant tip")
  put(DR.Setup and DR.Setup.promoted, "setup"); put(DR.Only and DR.Only.Active and DR.Only.Active(), "only")
  put(DR.Gear and DR.Gear.Tips and goalsVersion(DR.Gear), "gear goals")
  put(UI.dungeonDirty, "dungeon dirty")
  -- what ticks with the clock: the tip's rotation (only while its line is from the rotation), the route's age; the
  -- level-up estimate, the bars and the Here tile are TickSoon's own
  put(UI.tipRotates and floor(GetTime() / TIP_ROTATE), "tip rotation"); put(ageStep(Nav.route), "route age")
  put(tipVersion(Nav, into == taken), "tip line") -- (last: a rotation's turn is counted as the rotation)
  return n
end

-- the inputs as a build reads them (at its start)
function UI.SigTake(Nav)
  nTaken = fill(taken, Nav)
  UI.sigBuiltT = GetTime()
  UI.sigStats.builds = UI.sigStats.builds + 1
end

-- true when an input moved since the last build (and the index of the first that did)
function UI.SigMoved(Nav)
  local m = fill(probe, Nav)
  if m ~= nTaken then return true, 0 end
  for i = 1, m do if probe[i] ~= taken[i] then return true, i end end
  return false
end

-- a skipped tick: what ticks without the rows (the caption's level-up estimate, the bars, the Here and dungeon tiles)
local function tickParts(self, N, last)
  local upMoved = false
  if N.route and type(last.levelUp) == "string" then
    local lu = UI.LevelUpText(N)
    if lu ~= last.levelUp then
      last.levelUp = lu
      UI._.fitHead(self, last)
      self:DrawCards()
      upMoved = true
    end
  end
  if type(last.bar) == "table" and not last.progress and not last.planning then
    local ok, b = pcall(UI.BarValues, N)
    if ok and (upMoved or not same(b, last.bar, 1)) then -- (#1420: the row under the bar says the level-up time)
      last.bar = b
      UI._.drawBars(self, last)
    end
  end
  local now = GetTime()
  local L = DR.Live
  if self.hereDirty or (L and L.here ~= self.hereSeen) or now - (self.hereTickT or 0) >= 3 then
    self.hereTickT = now
    local ok, err = pcall(self.HereTick, self, now)
    if not ok then DR:Error("ui here", err) end
    self.hereSeen = L and L.here
  end
  local ok, err = pcall(self.DungeonTick, self, now)
  if not ok then DR:Error("ui dungeon card", err) end
end

-- #1009 (c): a plan's progress while it computes or shows: the bar drawn in place (UI:RefreshProgress's rule); true when
-- what the rows show of it moved (its phase, the bar on or off, busy), so the rows are built again
local function progressTick(self, N, last)
  local RP = DR.Replan
  if not (RP and RP.Progress and UI.ProgressKey) then return last.progress ~= nil end
  local frac, label = RP:Progress()
  if not (frac or last.progress) then return false end
  local key = UI.ProgressKey(N)
  if key ~= self.progKey or not (frac and last.progress) then
    self.progKey = key
    return true
  end
  local p, draw = last.progress, false
  label = tostring(label)
  if p.frac ~= frac or p.label ~= label then p.frac, p.label, draw = frac, label, true end
  if N.route and type(last.bar) == "table" and not last.bar.planning then -- (the XP bar under it, as a build reads it)
    local ok, b = pcall(UI.BarValues, N)
    if ok and not same(b, last.bar, 1) then last.bar, draw = b, true end
  end
  if draw then UI._.drawBars(self, last) end
  return false
end

-- why the rows are built (the debug timings count each build by it: "window rows: <why>")
local WHY = { [-1] = "asked", [-2] = "backstop", [-3] = "first", [-4] = "quest timer", [-5] = "plan bar" }
function UI.SigWhy(at) return WHY[at] or names[at] or ("input " .. tostring(at)) end
-- the rows of a build (Refresh's whole), timed by why in debug mode; a build not asked by the nav tick is "refresh"
function UI.SigRows(N)
  local why = UI.sigWhy or "refresh"
  UI.sigWhy = nil
  posT.on, posT.depth, posT.loose, posT.list = true, 0, false, {}
  olBuilt = nil
  local P = DR.Perf
  local rows
  if P and P.On and P.On() then rows = P.CountTime("window rows: " .. why, UI.BuildRows, N) -- (#1079: DingRushLog.perfWhy)
  else rows = UI.BuildRows(N) end
  posT.on = false
  tipSeen = nil -- (the tip line this build shows: UI._.tipBuilt)
  local ok = not posT.loose and posT.depth == 0 -- (an error inside a recorded text: its reads were not seen)
  posCur = ok and posT.list or false
  if not ok then UI.sigStats.loose = UI.sigStats.loose + 1 end
  if xAt and nTaken >= xAt + 1 then -- the rows say the position as recorded now, else as read from the build's start
    taken[xAt], taken[xAt + 1] = ok and pvVer or takeX or false, not ok and takeY or false
  end
  local RP = DR.Replan
  if olBuilt ~= nil and olAt and nTaken >= olAt and RP then -- the outlook as now, when its lines are the ones shown
    local v = outlookVersion(RP.live, N)
    if same(olBuilt, outLines, 1) then taken[olAt] = v end
  end
  return rows
end

-- the nav tick's refresh: in slices (UI:Soon) when an input moved or the last rows tick by the second
function UI:TickSoon()
  local f, N = self.frame, DR.Nav
  if not (f and f:IsShown() and N) then return end
  local last = self.last
  -- (by why, for UI.sigStats: -1 asked for, -3 no rows yet, -4 a quest timer row, -5 the plan's bar's state)
  local moved, at = true, UI.due and -1 or type(last) ~= "table" and -3 or last.hintKind == "timer" and -4 or nil
  if not at and progressTick(self, N, last) then at = -5 end
  if not at then moved, at = UI.SigMoved(N) end
  if not moved and GetTime() - (UI.sigBuiltT or 0) >= BACKSTOP then moved, at = true, -2 end
  local st = UI.sigStats
  if moved then
    st.moved = st.moved + 1
    st[at or -1] = (st[at or -1] or 0) + 1 -- (by the input that moved: tests)
    UI.sigWhy = UI.SigWhy(at or -1)
    return self:Soon()
  end
  st.skips = st.skips + 1
  tickParts(self, N, last)
  if UI.sigVerify then UI.SigVerify(N) end
end

UI._.tickParts = tickParts

-- tests (UI.sigVerify): a skipped tick builds the rows anyway; a difference from the shown ones is a missed input
function UI.SigVerify(N)
  local own = not N.qMemo
  if own then N.qMemo = {} end
  local ok, rows = pcall(UI.BuildRows, N)
  if own then N.qMemo = nil end
  if not ok or UI.SigMoved(N) then return end -- (the build itself moved an input, a lazy outlook: the next tick builds)
  local eq, k = same(rows, UI.last, 1)
  if not eq then
    UI.sigMisses = UI.sigMisses or {}
    UI.sigMisses[#UI.sigMisses + 1] = tostring(k)
  end
end
