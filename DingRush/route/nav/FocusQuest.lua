-- Nav, part 5b (#153): QuestieDB lookups, ad-hoc steps, focusing a quest, objective progress, the focus tick.
local _, DR = ...
local Nav = DR.Nav
local floor, min, format, tonumber, tostring, type = math.floor, math.min, string.format, tonumber, tostring, type
local pairs, ipairs, tremove = pairs, ipairs, table.remove
local say, settings, state, hasPos, turnedIn = Nav._.say, Nav._.settings, Nav._.state, Nav._.hasPos, Nav._.turnedIn
local inLog, objectivesDone, indexRoute = Nav._.inLog, Nav._.objectivesDone, Nav._.indexRoute
local addHistory, startStep, liveCall, inCombat = Nav._.addHistory, Nav._.startStep, Nav._.liveCall, Nav._.inCombat
local onTaxi, K, openComplete, openWork = Nav._.onTaxi, Nav._.K, Nav._.openComplete, Nav._.openWork

-- QuestieDB (when loaded): the quest's name and nearest turn-in NPC or object spawn on your continent: {npc|object, map, x, y}.
local function questieGet(db, id, field)
  if not (db and db.Get) then return nil end
  local ok, v = pcall(db.Get, id, field)
  return ok and v or nil
end

function Nav.QuestieName(q)
  local v = questieGet(DR.Data.Quests(), q, "name")
  return type(v) == "string" and v or nil
end

-- #1165: one name for the entries that share an instance's area: "Blackrock Spire" (Lower / Upper), "Scarlet
-- Monastery" (its wings); the entry's own name when it is alone.
local function sharedName(list)
  if #list == 1 then return list[1].name end
  local function ws(s) local t = {}; for w in tostring(s):gmatch("%S+") do t[#t + 1] = w end; return t end
  local a, n = ws(list[1].name), #list
  local pre, suf = #a, #a
  for i = 2, n do
    local b = ws(list[i].name)
    local k = 0
    while k < pre and a[k + 1] == b[k + 1] do k = k + 1 end
    pre = k
    k = 0
    while k < suf and a[#a - k] == b[#b - k] do k = k + 1 end
    suf = k
  end
  local name = pre > 0 and table.concat(a, " ", 1, pre) or (suf > 0 and table.concat(a, " ", #a - suf + 1, #a)) or ""
  name = name:gsub("[%s%-:]+$", "")
  return name ~= "" and name or list[1].name
end

-- #1165: the instance an area belongs to: { name, e } with e its DingRushDungeons entry (the entrance); a raid, or a UiMap
-- the client calls a dungeon: { name }; nil for the open world or an area nobody maps. (Forever's client maps no raid, #1586)
local DUNGEON_MAP = 4
local function areaInstance(area)
  area = tonumber(area)
  if not area then return nil end
  local D = DR.Dungeon
  local dd = D and D.Data and D.Data()
  local hit = {}
  for _, e in ipairs(dd and type(dd.list) == "table" and dd.list or {}) do
    if tonumber(e.area) == area then hit[#hit + 1] = e end
  end
  if hit[1] then return { name = sharedName(hit), e = hit[1] } end
  for _, m in pairs(dd and type(dd.maps) == "table" and dd.maps or {}) do
    if m.kind == "raid" and m.area == area then return { name = m.name } end
  end
  local ZoneDB = DR.Data and DR.Data.Questie and DR.Data.Questie("ZoneDB") or nil
  local okU, ui = false, nil
  if ZoneDB and ZoneDB.GetUiMapIdByAreaId then okU, ui = pcall(ZoneDB.GetUiMapIdByAreaId, ZoneDB, area) end
  if not (okU and tonumber(ui) and tonumber(ui) > 0 and C_Map and C_Map.GetMapInfo) then return nil end
  local ok, info = pcall(C_Map.GetMapInfo, tonumber(ui))
  if not (ok and type(info) == "table" and tonumber(info.mapType) == DUNGEON_MAP and type(info.name) == "string") then return nil end
  local e = D and D.Find and D.Find(info.name) or nil
  return { name = info.name, e = e }
end

Nav.AreaInstance = areaInstance

-- #1165: the instance an NPC (kind 1) or object (kind 2) stands in: every spawn area is an instance's, or it has no
-- spawn and its zone is one. -> { name, e? } or false. Memo per id while the databases and the dungeon list stay.
local insideMemo, memoOf = {}, {}
local function insideOf(kind, id)
  id = tonumber(id)
  if not id then return false end
  local db = kind == 2 and _G.ObjectDB or _G.NpcDB
  local D = DR.Dungeon
  local dd = D and D.Data and D.Data()
  local gen = DR.Data and DR.Data.gen
  if memoOf.n ~= _G.NpcDB or memoOf.o ~= _G.ObjectDB or memoOf.d ~= dd or memoOf.g ~= gen then
    insideMemo, memoOf = {}, { n = _G.NpcDB, o = _G.ObjectDB, d = dd, g = gen }
  end
  local key = kind * 1e9 + id
  local r = insideMemo[key]
  if r ~= nil then return r end
  r = false
  local sp = questieGet(db, id, "spawns")
  local any = false
  for area in pairs(type(sp) == "table" and sp or {}) do
    any = true
    local a = areaInstance(area)
    if not a then r = false break end
    r = r or a
  end
  if not any then r = areaInstance(questieGet(db, id, "zoneID")) or false end
  insideMemo[key] = r
  return r
end
Nav.InsideOf = insideOf

-- #1165: the instance an ACCEPT or TURNIN step's NPC or object stands in ({ name, e? }), else nil.
function Nav.StepInside(s)
  if type(s) ~= "table" or not (s.type == "ACCEPT" or s.type == "TURNIN") then return nil end
  local r = (s.npc and insideOf(1, s.npc)) or (s.object and insideOf(2, s.object)) or nil
  return r or nil
end

-- #899: an NPC with no spot on a world map but a dungeon (Princess Moira, inside Blackrock Depths): the dungeon's
-- entrance, marked inside, from the NPC's spawn area or else the quest's own zone. Never the player's zone.
local function insideSpot(q, fb)
  local D = DR.Dungeon
  local dd = D and D.Data and D.Data()
  if not dd then return nil end
  local areas, npc = {}, nil
  local zs = tonumber(questieGet(DR.Data.Quests(), q, "zoneOrSort"))
  for _, id in pairs(type(fb[1]) == "table" and fb[1] or {}) do
    if type(id) == "number" then
      npc = npc or id
      local sp = questieGet(_G.NpcDB, id, "spawns")
      for area in pairs(type(sp) == "table" and sp or {}) do areas[#areas + 1] = area end
      local z = tonumber(questieGet(_G.NpcDB, id, "zoneID"))
      if z then areas[#areas + 1] = z end
    end
  end
  if zs and zs > 0 then areas[#areas + 1] = zs end
  for _, a in ipairs(areas) do
    local ins = areaInstance(a) -- #1165: the shared name of an area's entries (Blackrock Spire, not Lower)
    local e = ins and ins.e
    if e and tonumber(e.map) and tonumber(e.x) and tonumber(e.y) then
      if DR.Sides then -- #1373: a wing's own door
        local m, x, y = DR.Sides.Door(e.key, npc)
        if m then return { map = m, x = x, y = y, npc = npc, inside = ins.name } end
      end
      return { map = tonumber(e.map), x = tonumber(e.x), y = tonumber(e.y), npc = npc, inside = ins.name }
    end
  end
  return nil
end

-- fn(spot) for each world spawn of q's enders ("finishedBy") or givers ("startedBy"), NPCs and objects -> the ids, or nil
local function eachSpot(q, field, fn)
  local GF = DR.GiverFix or {}
  local via = field == "startedBy" and GF.via and GF.via[q] -- #857: the giver appears where this NPC dies
  local fb = via and { { via } } or questieGet(DR.Data.Quests(), q, field)
  if type(fb) ~= "table" then return nil end
    -- Questie's ZoneDB, else the data plugin's area table (as Router's questie())
  local ZoneDB = DR.Data and DR.Data.Questie and DR.Data.Questie("ZoneDB") or nil
  for kind, db in pairs({ [1] = _G.NpcDB, [2] = _G.ObjectDB }) do
    local ids = fb[kind]
    if type(ids) == "table" then
      for _, id in pairs(ids) do
        local spawns = type(id) == "number" and questieGet(db, id, "spawns")
        if type(spawns) == "table" then
          for area, pts in pairs(spawns) do
            local ok, ui = false, nil
            if ZoneDB and ZoneDB.GetUiMapIdByAreaId then ok, ui = pcall(ZoneDB.GetUiMapIdByAreaId, ZoneDB, area) end
            local bad = kind == 1 and GF.drop and GF.drop[id] -- #857: a spawn QuestieDB has wrong
            if ok and ui and type(pts) == "table" and not (bad and bad[ui]) then
              for _, p in ipairs(pts) do
                local x, y = tonumber(p[1]), tonumber(p[2])
                if x and y and x >= 0 and y >= 0 then
                  fn({ map = ui, x = x, y = y, npc = kind == 1 and id or nil, object = kind == 2 and id or nil })
                end
              end
            end
          end
        end
      end
    end
  end
  return fb
end

-- field "finishedBy" (turn-in: Nav.QuestieTurnin) or "startedBy" (giver: Nav.QuestieStart): the nearest
local function questieSpot(q, field)
  local pm, px, py = DR.Pos()
  local here = pm and px and { map = pm, x = px, y = py } or nil
  local best, bestD, any
  local fb = eachSpot(q, field, function(cand)
    any = any or cand
    local d = here and Nav.PointDistance(here, cand)
    if d and (not bestD or d < bestD) then best, bestD = cand, d end
  end)
  return best or any or fb and insideSpot(q, fb) or nil
end
function Nav.QuestieTurnin(q) return questieSpot(q, "finishedBy") end
-- q's nearest giver (NPC or object spawn): dungeon mode places the quests the offline guide left out by it
function Nav.QuestieStart(q) return questieSpot(q, "startedBy") end
-- every giver of q in the world, not only the nearest (#1416): { { map, x, y, npc or object }, ... }
function Nav.GiverSpots(q)
  local out = {}
  eachSpot(q, "startedBy", function(p) out[#out + 1] = p end)
  return out
end

-- Ad-hoc steps for a quest the route doesn't cover, kept in nav.adhoc across reloads. The COMPLETE has no position
-- (Live's "hunt" waypoint points at the nearest source mob); the TURNIN takes its NPC and spot from QuestieDB.
local function appendAdhoc(r, a)
  if a.ext then -- #91: step a.ext of route.ext (the H1 outline route), as the planner wrote it
    local src = type(r.ext) == "table" and r.ext[a.ext]
    local s = {}
    if type(src) == "table" then
      for k, v in pairs(src) do s[k] = v end
      s.type = type(s.type) == "string" and s.type:upper() or "NOTE"
    else
      s.type, s.note = "NOTE", "" -- the route changed under the saved extension: keep the indices
    end
    s.extended = true
    r.steps[#r.steps + 1] = s
    s._idx = #r.steps
    s._hub = s.hub and ("x" .. tostring(s.hub)) or ("x" .. tostring(a.ext))
    r._adhoc = r._adhoc or {}
    r._adhoc[#r._adhoc + 1] = s
    return s
  end
    -- an ad-hoc COMPLETE is stamped with where you stood (a.here) so "Around here" holds (UI.whereText, UI.AROUND_YD);
    -- it orders and places the step, not the arrow.
  if a.type == "COMPLETE" and not a.dprep and not a.here and not a.lpGoto then -- (#216: /dr goto's keeps its spot)
    local pm, px, py = DR.Pos()
    if pm and px and py then a.map, a.x, a.y, a.here = pm, px, py, true else a.map, a.x, a.y = nil, nil, nil end
  end
  if a.type == "TURNIN" and not a.map then
    local t = Nav.QuestieTurnin(a.q)
    if t then
      a.npc, a.object, a.map, a.x, a.y = t.npc, t.object, t.map, t.x, t.y
      a.note = nil
    end
  end
  local s = { type = a.type, q = a.q, name = a.name, map = a.map, x = a.x, y = a.y, radius = a.radius,
    npc = a.npc, object = a.object, note = a.note, adhoc = true, here = a.here, lpGoto = a.lpGoto,
    get = a.get, getN = a.getN, talk = a.talk, verb = a.verb } -- #747: an item step (GotoItems.lua)
  if a.dprep then -- #99: dungeon mode's prep overlay (Dungeon): route-like steps, the DUNGEON step's fields
    s.adhoc, s.dprep, s.area, s.quests, s.minutes, s.xp = nil, a.dprep, a.area, a.quests, a.minutes, a.xp
    s.all = a.all -- new #42: a quest the offline guide left out, put in by dungeon mode
  end
  r.steps[#r.steps + 1] = s
  s._idx = #r.steps
  s._hub = "adhoc" .. tostring(a.q)
  r._adhoc = r._adhoc or {}
  r._adhoc[#r._adhoc + 1] = s
  return s
end
Nav.AppendAdhoc = appendAdhoc

function Nav:AddAdhoc(q, why)
  local n, r = state(), self.route
  local name = Nav.QuestieName(q) or (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(q))
    or Nav.QuestName(q)
  local defs = { { type = "COMPLETE", q = q, name = name,
    note = "not on the route: objectives from your quest log" } }
  local haveTurnin = false
  for j = n.step, #self.steps do
    local s = self.steps[j]
    if s.q == q and s.type == "TURNIN" then haveTurnin = true break end
  end
  if not haveTurnin then
    defs[2] = { type = "TURNIN", q = q, name = name, note = "turn in at quest giver" }
  end
  n.adhoc = n.adhoc or {}
  local i = n.step
  local view = {}
  for j = 1, i - 1 do view[#view + 1] = self.steps[j] end
  for _, a in ipairs(defs) do
    n.adhoc[#n.adhoc + 1] = a
    local s = appendAdhoc(r, a)
    if a.type == "COMPLETE" then s._focus = true end
    view[#view + 1] = s
  end
  for j = i, #self.steps do view[#view + 1] = self.steps[j] end
  local order = {}
  for j, s in ipairs(view) do order[j] = s._idx end
  self.steps, n.order = view, order
  Nav.names[q] = Nav.names[q] or name
  indexRoute(view, r)
  addHistory(n, i, i, "adhoc")
  startStep(n)
  self.focusT[q] = GetTime()
  say(format("Focus: %s (%s; not on the route, added)", name, why or "objective progress"))
  self:StepChanged()
  return true
end

-- Does COMPLETE step s cover objective k (nil = any)? No obj list means every objective.
local function covers(s, k)
  if k == nil or type(s.obj) ~= "table" or #s.obj == 0 then return true end
  for _, v in ipairs(s.obj) do if v == k then return true end end
  return false
end

-- Focus quest q (objectives `objs`, indices or nil for any): its open COMPLETE step ahead (route, else ad-hoc); if
-- none covers them, a new ad-hoc COMPLETE (+ TURNIN). A follow-up quest the route doesn't know lands here as ad-hoc.
function Nav:FocusOn(q, objs, why)
  local n = state()
  local i = n.step
  if objectivesDone(q) or not inLog(q) then return false end
  -- The player went back to a quest the router deferred or switched away from: follow them.
  local overrode = DR.Router and DR.Router.PlayerOverride and DR.Router:PlayerOverride(q)
  if not overrode and DR.Override then DR:Override("other-quest", q, i) end -- ov record (#43)
  local function coversAny(s)
    if not objs or #objs == 0 then return covers(s, nil) end
    for _, k in ipairs(objs) do if covers(s, k) then return true end end
    return false
  end
  for j = i + 1, #self.steps do
    local s = self.steps[j]
    if s.q == q and openComplete(s, j) and coversAny(s) then
      -- An ad-hoc step (not on the route) only while you're progressing it and it's worth it (#48).
      if s.adhoc and not self:AdhocOK(q) then return false end
      local ok = self:Focus({ j }, s.name or Nav.QuestName(q), why)
      if ok then self.focusT[q] = GetTime() end
      return ok
    end
  end
  -- Some COMPLETE of q covers it already (done subset, or one behind the pointer): the route's business.
  for _, s in ipairs(self.steps) do
    if s.q == q and s.type == "COMPLETE" and coversAny(s) then return false end
  end
  if not self:AdhocOK(q) then return false end
  return self:AddAdhoc(q, why)
end

-- (b) objective progress on quest q (objective indices `objs`).
function Nav:FocusQuest(q, objs)
  local n = state()
  if not n or not self.route or not q then return false end
  local cur = self.steps[n.step]
  if cur and cur.q == q then return false end
  if cur and cur.q and self:Sticky(cur.q) then return false end
  if self:HoldGround(cur) then return false end -- #162
  if DR.Replan.Cave.Holds(self, cur, q) then return false end -- #1428: its kills count on the way to the deep one
  if self:NearHold(cur) then return false end -- a free action next to you comes first (#48)
  return self:FocusOn(q, objs, "objective progress")
end

-- (d) DR.Live:ActiveQuest() -> questID, objIndex, reason: the quest whose objective's source mob you're fighting or just
-- killed. It wins while it keeps naming the same quest, except over a TURNIN whose NPC is within TURNIN_HOLD yards.
function Nav:ActiveFocus()
  local q, objIdx, reason = liveCall("ActiveQuest")
  q = tonumber(DR.Plain(q))
  self.activeQ = q
  if not q or not inLog(q) or objectivesDone(q) then return false end
  local n = state()
  local cur = self.steps[n.step]
  if cur and cur.q == q then return true end -- keep it: the player is on it
  if cur and cur.type == "TURNIN" and hasPos(cur) then
    local d = Nav.StepDistance(cur)
    if d and d <= K.TURNIN_HOLD then return false end
  end
  if self:NearHold(cur) then return false end -- a ready turn-in or accept next to you (#48)
  if self:HoldGround(cur) then return true end -- #162: the step you work here keeps NOW
  if DR.Replan.Cave.Holds(self, cur, q) then return true end -- #1428
  local why = type(reason) == "string" and reason ~= "" and reason or "you're fighting for its objective"
  -- Live sends "kill Fetid Corpse" or "target Fetid Corpse".
  if why:find("^kill ") then why = "you're killing " .. why:sub(6)
  elseif why:find("^target ") then why = "you're fighting " .. why:sub(8)
  elseif not why:find("^you") then why = "you're killing " .. why end
  objIdx = tonumber(DR.Plain(objIdx))
  return self:FocusOn(q, objIdx and { objIdx } or nil, why) and true or false
end

local lastObj = {}  -- questID -> { [objective] = numFulfilled }
function Nav:ScanProgress()
  if not (C_QuestLog and C_QuestLog.GetInfo) then return end
  local infos = DR.QuestLogInfos() -- #186
  for k = 1, infos.n do
    local info = infos[k]
    local q = info and not info.isHeader and info.questID
    if q then
      local prev = lastObj[q]
      local now, gained = {}, {}
      for o, obj in ipairs(DR.LogObjectives(q) or {}) do
        local have = DR.Plain(obj.numFulfilled) or (obj.finished and 1 or 0)
        now[o] = have
        -- (#1394: a skill-up is made anywhere: only the one that completes the quest moves the route)
        if prev and prev[o] and have > prev[o] and (not obj.skill or objectivesDone(q)) then gained[#gained + 1] = o end
      end
      lastObj[q] = now
      if Nav.nearDone[q] and not objectivesDone(q) then Nav.nearDone[q] = nil end -- new #129: not finished any more
      if #gained > 0 then
        local list = self.progress[q] or {}
        self.progress[q] = list
        list[#list + 1] = GetTime()
        while #list > 10 do tremove(list, 1) end
        if objectivesDone(q) then
          self.doneQuests[q] = true -- (c): its turn-in next, then re-sequence
          self:NearOnDone(q) -- new #129: an errand's quest finished too: its turn-in close by now, not after the fight
        else
          self.pendingFocus, self.pendingObjs = q, gained
        end
      end
    end
  end
end

-- quest q just finished: a ready turn-in or accept next to you becomes the step now (Nav:NearFirst), in combat too,
-- once per quest; not on a taxi or with auto re-routing off. True when it moved the step.
Nav.nearDone = {}
function Nav:NearOnDone(q)
  q = tonumber(q)
  if not q or self.nearDone[q] then return false end
  self.nearDone[q] = true
  if not self.route or onTaxi() or settings().autoReroute == false then return false end
  if DR.Only and DR.Only.Active() then return false end -- #1232: a plan keeps its order (as FocusTick)
  local ok, moved = pcall(self.NearFirst, self)
  if not ok then DR:Error("nav near on done", moved) return false end
  return moved and true or false
end

-- #163: a router line about quest q in chat, unless one about q was said within SAID_AGAIN_SEC.
Nav.saidAt = {}
local function sayAbout(q, msg)
  local now, t = GetTime(), Nav.saidAt[q]
  if t and now - t < K.SAID_AGAIN_SEC then return end
  Nav.saidAt[q] = now
  say(msg)
end

-- Run what focus work is due; called from the 5 s tick and on leaving combat.
function Nav:FocusTick()
  if not self.route or inCombat() or onTaxi() then return end
  if settings().autoReroute == false then return end -- focus is re-sequencing too
  if DR.Only and DR.Only.Active() then return end -- #839: /dr only keeps its order
  local n = state()
  if n and n.hold == n.step then return end -- /dr back or goto: the player chose this step
  local E = DR.Live and DR.Live.Escort -- #136: a running escort's step stays (its NPC walks on without you)
  if E and E.Holds and E.Holds(self:Current()) then return end
  local TQ = DR.Live and DR.Live.Timed -- #324: a running quest timer keeps NOW on its step, or takes it back
  if TQ and TQ.Hold(self) then self.pendingFocus = nil return end
  -- A ready turn-in or an accept next to you is free: it comes first (#48).
  if self:NearFirst() then return end
  -- What you're fighting right now beats everything else.
  if self:ActiveFocus() then
    self.pendingFocus = nil
    return
  end
  local q = self.pendingFocus
  if q then
    self.pendingFocus = nil
    if self:FocusQuest(q, self.pendingObjs) then return end
  end
  -- An ad-hoc quest you stopped working on gives the route back (#48).
  if self:ReleaseAdhoc() then return end
  -- Objectives where you stand come first; finished quests' turn-ins wait until then.
  if self:AreaFocus() then return end
  self:TurninNext()
end

-- #170: BATCH_N of the ready turn-ins' places (ready) within BATCH_YD of spot, itself counted
local function batchAt(spot, ready)
  local n = 0
  for _, p in ipairs(ready) do
    local d = (p == spot) and 0 or Nav.PointDistance(p, spot)
    if d and d <= K.BATCH_YD then n = n + 1 end
  end
  return n >= K.BATCH_N
end

-- #170: a ready turn-in at spot (d yd away) goes before the work: next to you, a batch, or its NPC gives a route
-- accept among the next FOLLOW_AHEAD steps (its follow-up is the next work)
function Nav:TurninNow(spot, d, i, ready)
  if (d and d <= K.NEAR_WORK_YD) or batchAt(spot, ready) then return true end
  for k = i + 1, min(#self.steps, i + K.FOLLOW_AHEAD) do
    local s = self.steps[k]
    if s.type == "ACCEPT" and hasPos(s)
      and ((spot.npc and s.npc == spot.npc) or (Nav.PointDistance(s, spot) or K.FOLLOW_YD + 1) <= K.FOLLOW_YD) then
      return true
    end
  end
  return false
end

-- (c) Quests whose focused objectives finished: their TURNIN comes next when the NPC is within NEAR_TURNIN_YD or on
-- the way (nearest first); #170: within TURNIN_NEAR only as a batch or with no open objective or grind before it.
Nav.doneQuests = {}
function Nav:TurninNext()
  local done = self.doneQuests
  if not next(done) then return false end
  self.doneQuests = {}
  local n = state()
  local i = n.step
  local cur = self.steps[i]
  local curPos = cur and (hasPos(cur) and cur or self:NextPos(i))
  local dCur = curPos and Nav.StepDistance(curPos)
  local cands, ready, workAt = {}, {}, nil
  for j = i, #self.steps do
    local s = self.steps[j]
    if s.type == "TURNIN" and s.q and objectivesDone(s.q) and not turnedIn(s.q) and hasPos(s) then
      ready[#ready + 1] = s
    end
    if not workAt and openWork(s, j) then workAt = j end
  end
  for j = i, #self.steps do
    local s = self.steps[j]
    if s.type == "TURNIN" and s.q and done[s.q] and not turnedIn(s.q) and hasPos(s) then
      local d = Nav.StepDistance(s)
      local onWay = false
      if d and dCur and curPos ~= s then
        local via = Nav.PointDistance(s, curPos)
        onWay = via ~= nil and d + via <= dCur * K.ON_THE_WAY
      end
      local far = d and d <= K.TURNIN_NEAR and ((workAt == nil or workAt > j) or batchAt(s, ready))
      if d and (d <= K.NEAR_TURNIN_YD or onWay or far) then cands[#cands + 1] = { j = j, d = d } end
    end
  end
  if #cands == 0 then return self:Reroute(true, true) end
  table.sort(cands, function(a, b) return a.d < b.d end)
  local moving, block = {}, {}
  for _, c in ipairs(cands) do if c.j > i then moving[c.j] = true end end
  for j = i + 1, #self.steps do
    if moving[j] then
      if self:CanJump(self.steps[j], j, i, moving, true) then block[#block + 1] = j else moving[j] = nil end
    end
  end
  local s = self.steps[cands[1].j]
  if #block > 0 then
    self:PullForward(i, block, moving, "focus", cands[1].j)
    self:SkipSatisfied(false, "focus")
    self:StepChanged()
  end
  if #block > 0 or cands[1].j == i then
    sayAbout(s.q, format("Next: turn in %s (%d yd)", Nav.ChatName(s.q, s.name), floor(cands[1].d + 0.5)))
    return true
  end
  return false
end

-- the locals the later parts use (Nav._)
Nav._.questieGet, Nav._.appendAdhoc, Nav._.sayAbout = questieGet, appendAdhoc, sayAbout
