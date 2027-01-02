-- Live, part 10/13 (#153): upkeep, the skinnable target, the tick, the contract, events, /dr live.
local _, DR = ...
local Live = DR.Live
local floor, min = math.floor, math.min
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local tsort = table.sort
-- #153: the earlier parts' locals (Live._)
local ITEM_TIER, GATHER, COLOR, okv = Live._.ITEM_TIER, Live._.GATHER, Live._.COLOR, Live._.okv
local enabled, saved, npcIDFromGUID, mapName = Live._.enabled, Live._.saved, Live._.npcIDFromGUID, Live._.mapName
local inCombat, fmtNum, dist01, GM = Live._.inCombat, Live._.fmtNum, Live._.dist01, Live._.GM
local SKILL_GM, STONE = Live._.SKILL_GM, Live._.STONE
---------------------------------------------------------------------------
-- Feature: upkeep (durability, bags, rested XP)
---------------------------------------------------------------------------
function Live:TickUpkeep(out, now, map, px, py)
  self:RefreshUpkeep(now)
  local dur = self.durability
  if self.townActive then dur = nil end -- the town stop says it, with the NPC
  if dur and dur < 0.10 then
    out[#out + 1] = { text = format("Repair now (%d%%)", floor(dur * 100 + 0.5)), c = COLOR.urgent, prio = 65 }
  elseif dur and dur < 0.25 then
    out[#out + 1] = { text = format("Repair soon (%d%%)", floor(dur * 100 + 0.5)), c = COLOR.mild, prio = 40 }
  end
  local free = self.freeSlots
  if self.townActive or self.makeRoom then free = nil end
  if free and free == 0 then
    out[#out + 1] = { text = "Bags full: sell or destroy grays", c = COLOR.urgent, prio = 65 }
  elseif free and free <= 2 then
    out[#out + 1] = { text = format("%d bag slot%s left", free, free == 1 and "" or "s"), c = COLOR.mild, prio = 35 }
  end
  local rested = GetXPExhaustion and GetXPExhaustion()
  local s = self.step
  if okv(rested) and rested and rested > 0 and s then
    local travel = s.type == "RUN"
    if not travel and s.map and s.x and px and (s.type == "ACCEPT" or s.type == "TURNIN") then
      local d = s.map == map and dist01(map, px / 100, py / 100, s.x / 100, s.y / 100)
      travel = (not d) or d > 300
    end
    if travel then
      out[#out + 1] = { text = format("Rested %s XP: kill on the way", fmtNum(rested)), c = COLOR.rested, prio = 20 }
    end
  end
  self:TickWellFed(out, now)
end

---------------------------------------------------------------------------
-- Feature: a dead skinnable target (Skinning only, C_TooltipInfo needed)
---------------------------------------------------------------------------
function Live:TickSkin(out)
  local sk = self.skills.Skinning
  if not sk or not (C_TooltipInfo and C_TooltipInfo.GetUnit) then return end
  if not (UnitExists("target") and UnitIsDead("target")) then return end
  local g = UnitGUID("target")
  if not okv(g) then return end
  if g ~= self.skinGUID then
    self.skinGUID, self.skinOK = g, false
    local ok, data = pcall(C_TooltipInfo.GetUnit, "target")
    local want = _G.UNIT_SKINNABLE_LEATHER or "Skinnable"
    if ok and type(data) == "table" and type(data.lines) == "table" then
      for _, l in ipairs(data.lines) do
        if okv(l.leftText) and l.leftText == want then self.skinOK = true break end
      end
      local id = self.skinOK and npcIDFromGUID(g)
      if id and type(DingRushDB) == "table" then -- #55: skinnable counts as a beast for Skinning
        DingRushDB.ctype = DingRushDB.ctype or {}
        DingRushDB.ctype[id] = "B"
      end
    end
  end
  if self.skinOK then
    local level = UnitLevel("target") or 0
    -- Classic: skill needed = 5 x (level - 10) above level 20, else 1
    local need = level <= 10 and 1 or level <= 20 and (level * 10 - 100) or level * 5
    -- only when it pays its seconds (Live.Skin.Offer: the skill point at its chance, and the leather)
    local o = need <= sk.rank and Live.Skin.Offer(level, UnitName("target"))
    if need <= sk.rank and (not o or o.take) then
      out[#out + 1] = { text = format("Skin %s (Skinning %d/%d)", UnitName("target") or "it", sk.rank, sk.max or 0),
        c = COLOR.gather, prio = 45 }
    end
  end
end

-- Tick (#182): each tick part runs only when its inputs (DR.Gen counters and what else it reads) changed, else its lines and waypoint come back;
-- at most Live.MEMO_SEC. Live.noMemo runs every part every tick (the tests compare both). The bag and durability scans keep Live.BAG_SEC instead.
do
  Live.MEMO_SEC = 10
  Live.BAG_SEC = 30
  Live.noMemo = false
  local memos = {}
  Live.memos = memos
  function Live.MemoClear(keep) for k in pairs(memos) do if k ~= keep then memos[k] = nil end end end
  -- the kept memo of part `name` for input key `key`, or nil (another key, too old, memos off)
  function Live.MemoHit(name, key, now, maxAge)
    if Live.noMemo then return nil end
    local m = memos[name]
    if m and m.k == key and now >= m.t and now - m.t < (maxAge or Live.MEMO_SEC) then return m end
    return nil
  end
  -- keep part `name`'s value v and the lines it added to out after index i0; the memo (nil with memos off)
  function Live.MemoPut(name, key, now, v, out, i0)
    if Live.noMemo then return nil end -- (the kept one stays: the tests run both kinds of tick in turn)
    local m = memos[name]
    if not m then m = { lines = {} }; memos[name] = m end
    m.k, m.t, m.v = key, now, v
    local L, n = m.lines, 0
    if out then for i = (i0 or 0) + 1, #out do n = n + 1; L[n] = out[i] end end
    for i = #L, n + 1, -1 do L[i] = nil end
    return m
  end
  -- a kept memo's lines, added to out again
  function Live.MemoLines(m, out)
    local L = m.lines
    for i = 1, #L do out[#out + 1] = L[i] end
  end

  -- counters DR.Gen doesn't have (Core.lua's are bumped on its events; these on Live's): auras, currencies, talents
  local Gen = DR.Gen
  DR:On("UNIT_AURA", function(_, unit) if DR.Plain(unit) == "player" then Gen.Bump("aura") end end)
  DR:On("CURRENCY_DISPLAY_UPDATE", function() Gen.Bump("currency") end)
  for _, e in ipairs({ "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED" }) do
    DR:On(e, function() Gen.Bump("talent") end)
  end

  local function byPrio(a, b) return a.prio > b.prio end
  -- an errand dismissed with Next/Skip (Live:DismissErrand) stays off the arrow for a while
  local function live(self, w) if type(w) == "table" and not self:Dismissed(w) then return w end return nil end
  local function gearWaypoint(map, px, py)
    local G = DR.Gear
    return G and G.Waypoint and G:Waypoint(map, px, py)
  end
  local function fishTick(out, map, px, py, now)
    local F = DR.Fishing
    return F and F:Tick(out, map, px, py, now)
  end
  -- #182: the crate intake / plan vendor errand (Gear.lua) is the same while the gear, bags, quests, skills, level,
  -- step, money, favor and talents are and you stand still, out of combat (its text names no distance)
  local function gearErrand(self, map, px, py, now)
    local key = format("%s|%s|%s:%s:%s|%s", Gen.Key(), Gen.Key("currency", "talent"), tostring(map), tostring(px), tostring(py),
      inCombat() and "c" or "")
    local m = Live.MemoHit("gear", key, now)
    if m then return true, m.v end
    local ok, w = pcall(gearWaypoint, map, px, py)
    if ok then Live.MemoPut("gear", key, now, w) end
    return ok, w
  end
  -- #182: "Ammo: about 40 kills left" (Supply.lua) is the same while the counters, the money, Supply's own version,
  -- the last merchant and where you stand are (its "nearest" names a distance); at most Live.MEMO_SEC (the stops ahead)
  local function supplyLines(self, out, map, px, py, now)
    local S = DR.Supply
    local key = format("%s|%s:%s:%s|%s:%s:%s", Gen.Key(), tostring(map), tostring(px), tostring(py),
      tostring(Live.Money()), tostring(S.version), tostring(self.merchantT))
    local m = Live.MemoHit("supply", key, now)
    if m and m.v == S.state then Live.MemoLines(m, out) return true end
    local i0 = #out
    local ok, err = pcall(S.Tick, S, out, now)
    if ok then Live.MemoPut("supply", key, now, S.state, out, i0) end
    return ok, err
  end
  local function sameLine(a, l)
    local c = l.c
    return a ~= nil and a.text == l.text and a.r == c[1] and a.g == c[2] and a.b == c[3] and a.prio == l.prio
      and a.short == l.short and a.tip == l.tip and a.q == l.q
  end
  local tc = {} -- what inCombat / busy / stepTimed read this tick (Live.tc while the tick runs)
  Live.InCombat = inCombat -- (XPBuff.lua: the same answer inside the tick)
  -- your money, once a tick (the town stop and the supply line both key on it)
  function Live.Money()
    local t = Live.tc
    if t and t.money ~= nil then return t.money end
    local v = GetMoney and DR.Plain(GetMoney()) or false
    if t then t.money = v end
    return v
  end
  local outBuf = {}

  function Live:Tick()
    local now = GetTime()
    -- #135: dead or a ghost: no errands, hunts, town stops, supplies or fishing (the window and the
    -- arrow show the way back to life, Death.lua); they come back the tick after you're alive
    local N = DR.Nav
    if N and N.PlayerDead and N.PlayerDead() then
      self.lines, self.wp, self.offer, self.nudge = {}, nil, nil, nil
      self.quietTick = false -- #129: no hunt held for a fight that is over
      Live.MemoClear() -- #182: back alive (or with the hints back on), every part is worked out afresh
      return
    end
    if not enabled() then
      Live.MemoClear("scanlog")
      -- #1573: the quest item button reads the log's open objectives with the hints off and under a plan code or /dr only too
      local okS, errS = pcall(self.ScanLog, self, now)
      if not okS then DR:Error("live scan log", errS) end
      if DR.XPBuff then
        DR.XPBuff.offer = nil
        DR.XPBuff:Scan(now) -- the recorder's XP buffs; its parts run in pcall
      end
      -- a Here row or a profession row you clicked still gets its arrow with the live hints off
      local okP, pk = pcall(self.TickPick, self, DR.Pos())
      if not (okP and pk) and DR.Craft and DR.Craft.Waypoint then
        local map, px, py = DR.Pos()
        okP, pk = pcall(DR.Craft.Waypoint, DR.Craft, map, px, py, now)
      end
      if not (okP and pk) and DR.Setup and DR.Setup.Waypoint then -- #148
        okP, pk = pcall(DR.Setup.Waypoint, DR.Setup, DR.Pos())
      end
      if not (okP and pk) then -- #161: the make-room step of an ACCEPT on a full log
        local map, px, py = DR.Pos()
        okP, pk = pcall(self.LogRoom, self, now, map, px, py)
        if okP and pk and self:Dismissed(pk) then pk = nil end
      end
      self.lines, self.wp, self.offer, self.nudge = {}, okP and pk or nil, nil, nil
      self.quietTick = false -- #129
      return
    end
    for k in pairs(tc) do tc[k] = nil end
    self.tc = tc
    local okAll, errAll = pcall(self.TickParts, self, now)
    self.tc = nil
    if not okAll then error(errAll, 0) end
  end

  function Live:TickParts(now)
    -- #129: this tick is a fight's (no hunt from it): the navigator keeps the last hunt until a tick that isn't
    self.quietTick = inCombat() and true or false
    if not self.skillsT or now - self.skillsT > 30 then self:ReadSkills() end
    local map, px, py = DR.Pos()
    local out = outBuf
    for i = #out, 1, -1 do out[i] = nil end
    local wp
    if map and px and py then
      local ok, w = pcall(self.TickGather, self, out, map, px, py, now)
      if ok then wp = w else DR:Error("live gather", w) end
    end
    if map and px and py then
      -- #85: the interact soft target names a node you pass; the spots around you; tracking off
      local okN, errN = pcall(self.TickNudge, self, out, map, px, py, now)
      if not okN then DR:Error("live gather nudge", errN) end
    end
    local okT, errT = pcall(self.TickTracking, self, map, now)
    if not okT then DR:Error("live tracking", errT) end
    local ok, err = pcall(self.TickGates, self, out)
    if not ok then DR:Error("live gates", err) end
    ok, err = pcall(self.TickObjective, self, out, map, px, py)
    if not ok then DR:Error("live objective", err) end
    -- #88: the named-mob radar (nameplates, target, focus, vignettes); a sighting takes the arrow below
    local okR, errR = pcall(self.Radar.Tick, self.Radar, map, px, py, now)
    if not okR then DR:Error("live radar", errR) end
    -- hunt arrow (after the objective is chosen)
    local hunt
    if map and px and py then
      local okH, h = pcall(self.TickHunt, self, map, px, py, now)
      if not okH then DR:Error("live hunt", h) else hunt = h end
      -- new #29: a made item's chain points at its vein, forge, bank, mailbox or auction house instead
      if DR.Chain and DR.Chain.cur then
        local okW, cw = pcall(DR.Chain.Waypoint, DR.Chain)
        if not okW then DR:Error("live chain arrow", cw) elseif cw then hunt = cw end
      end
    end
    ok, err = pcall(self.TickContest, self, out, map, px, py, now)
    if not ok then DR:Error("live contest", err) end
    ok, err = pcall(self.TickTown, self, out, map, px, py, now)
    if not ok then DR:Error("live town", err) end
    -- #161: an ACCEPT on a full log: the hand-in or drop that makes room is NOW first
    local okL, logWp = pcall(self.LogRoom, self, now, map, px, py)
    if not okL then DR:Error("live log room", logWp) end
    if DR.Supply then -- #124: "Ammo: about 40 kills left"
      ok, err = supplyLines(self, out, map, px, py, now)
      if not ok then DR:Error("live supply warning", err) end
    end
    -- the arrow: a confirmed node within 60 yd (60), then the town stop (58), the crate intake or
    -- plan vendor when you're at the camp (56, Gear.lua #44), the hunt (55), a far node
    local okGW, gearWp = gearErrand(self, map, px, py, now)
    if not okGW then DR:Error("live gear errand", gearWp) end
    -- #46 (Fishing.lua): where to fish (tips), "Stop here: fish" at known water (52, soft errand)
    local okF, fishWp = pcall(fishTick, out, map, px, py, now)
    if not okF then DR:Error("live fishing", fishWp) end
    -- #77 (XPBuff.lua): an XP-buff item to use now; UI.lua shows it on the tip row with its button
    if DR.XPBuff then
      local okX, errX = pcall(DR.XPBuff.Tick, DR.XPBuff, now)
      if not okX then DR:Error("live xpbuff", errX) end
    end
    wp = live(self, wp)
    -- (#85: a rare vein or orange node that just alerted keeps the arrow out to Live.NodesK.ALERT_YD)
    if not (wp and self.target and self.target.d <= (self.target.alert and Live.NodesK.ALERT_YD or 60)) then
      wp = live(self, self.townWp) or live(self, okL and logWp or nil) or live(self, okGW and gearWp or nil) or live(self, okF and fishWp or nil) or live(self, hunt) or wp
    end
    -- #88: a named target the radar just saw beats the node, the town stop, the errands and the hunt
    local okRW, rw = pcall(self.Radar.Waypoint, self.Radar, map, now)
    if not okRW then DR:Error("live radar arrow", rw) else rw = live(self, rw); if rw then wp = rw end end
    -- #136: an escort's accept (its giver) beats the hunt, "Find:", "Seen:" and the errands but the town stop and a
    -- full log's make-room stop (#161); a running escort beats them all
    if self.Escort then
      local okE, ew = pcall(self.Escort.Tick, self.Escort, map, px, py, now)
      if not okE then DR:Error("live escort", ew) else
        ew = live(self, ew)
        if ew and (ew.run or wp == nil or (wp ~= self.townWp and not (okL and wp == logWp))) then wp = ew end
      end
    end
    -- #324: a running quest timer: only its own hunt keeps the arrow (no errand, town stop, node or sighting)
    local tq = self.Timed and self.Timed.RunningQ(now)
    if tq and wp and wp.q ~= tq then wp = nil end
    if DR.QuestFocus then wp = DR.QuestFocus.Waypoint(wp, okL and live(self, logWp) or nil, live(self, hunt)) end -- #1397
    -- #821: profession mode routes node to node instead of the level route (a clicked row still wins)
    local PMo = DR.ProfMode
    if PMo and PMo.mode then
      local okM, mw = pcall(PMo.Tick, PMo, self, out, map, px, py, now)
      if not okM then DR:Error("live profession mode", mw) else mw = live(self, mw); if mw then wp = mw end end
    end
    -- a Here row you clicked (Live:HuntFor) beats them all until it's done or clicked again
    local okP, pk = pcall(self.TickPick, self, map, px, py, now)
    if not okP then DR:Error("live pick", pk) else pk = live(self, pk); if pk then wp = pk end end
    -- a profession row you clicked (#51, Craft.lua): its vendor, trainer, water, node or anvil
    if not (okP and pk) and DR.Craft and DR.Craft.Waypoint then
      local okC, cw = pcall(DR.Craft.Waypoint, DR.Craft, map, px, py, now)
      if not okC then DR:Error("live prof pick", cw) else cw = live(self, cw); if cw then wp = cw end end
    end
    -- #148: a NEXT item you made the NOW action (Setup.lua): its NPC until it is done or dismissed (a Here
    -- pick or a profession row clicked after it wins: Setup:Waypoint steps aside)
    if DR.Setup and DR.Setup.Waypoint then
      local okS, sw = pcall(DR.Setup.Waypoint, DR.Setup, map, px, py, now)
      if not okS then DR:Error("live setup now", sw) else sw = live(self, sw); if sw then wp = sw end end
    end
    ok, err = pcall(self.TickGear, self, out, now)
    if not ok then DR:Error("live gear", err) end
    ok, err = pcall(self.TickMail, self, out)
    if not ok then DR:Error("live mail", err) end
    ok, err = pcall(self.TickMailRoom, self, out) -- #160
    if not ok then DR:Error("live mail room", err) end
    ok, err = pcall(self.TickUpkeep, self, out, now, map, px, py)
    if not ok then DR:Error("live upkeep", err) end
    ok, err = pcall(self.TickSkin, self, out)
    if not ok then DR:Error("live skin", err) end
    ok, err = pcall(self.Skin.Tick, self.Skin, out, now) -- #108: skin marks and "Skin it"
    if not ok then DR:Error("live skin marks", err) end

    tsort(out, byPrio)
    -- #182: the same top lines as last tick keep their tables (nothing new to build or to repaint)
    local old, n = self.lines, min(3, #out)
    local same = type(old) == "table" and #old == n
    if same then for i = 1, n do if not sameLine(old[i], out[i]) then same = false break end end end
    if not same then
      local lines = {}
      for i = 1, n do
        local l = out[i]
        -- (q: the quest of an objective line, #162 and #317 read it)
        lines[i] = { text = l.text, r = l.c[1], g = l.c[2], b = l.c[3], prio = l.prio, short = l.short, tip = l.tip, q = l.q }
      end
      self.lines = lines
    end
    for i = #out, 1, -1 do out[i] = nil end
    -- keep the same table for the same node so the arrow doesn't get re-set every second
    if wp and self.wp and self.wp.key == wp.key and self.wp.title == wp.title then
      local old = self.wp
      old.act, old.actShort, old.actTip = wp.act, wp.actShort, wp.actTip -- the hunt's kills left move (#47)
      old.head = wp.head -- #133: the fishing errand's minutes move under an unchanged key
      old.who, old.why, old.whyShort = wp.who, wp.why, wp.whyShort -- #370: a town errand's rows
      wp = old
    end
    self.wp = wp
  end
end

-- Contract: the navigator calls SetStep on every step change (step may be nil). GetLines: up to 3 {text, r, g, b, prio, short?, tip?}, highest prio first.
-- GetWaypoint: nil or {map, x, y (0-100), title, prio, kind, key, head?, act?, q?}; the arrow follows it while prio >= 50 (head/act: the main tile's title
-- and objective for an errand; q: the quest a hunt is for). Router.lua (C8) calls Live:Contest() and Live:ObjectiveRate(q, i).
function Live:SetStep(step, route)
  if step == self.step and route == self.route then return end
  self.step, self.route = step, route
  self.stepIndex = nil
  if step and route and route.steps then
    for i, s in ipairs(route.steps) do
      if s == step then self.stepIndex = i break end
    end
  end
  self.stepXP = 0
  self.objActive, self.hunt = nil, nil
  self.gatesDirty = true
  if DR.Gen then DR.Gen.Bump("step") end -- #182: the parts that read the step are worked out again
end

function Live:GetLines() return self.lines end
function Live:GetWaypoint() return self.wp end

-- Next/Skip while a side errand has the arrow (UI.Errand: a town stop, a trainer, a node, water,
-- a Here pick, a clicked profession row) hide that errand for DISMISS_SEC instead of moving the
-- route under it. Keyed by the waypoint's key, else its title.
Live.DISMISS_SEC = 1800
function Live:DismissErrand(wp, sec)
  if type(wp) ~= "table" then return false end
  -- the arrow's copy of an errand (Nav:ArrowTarget) carries the key as wkey
  local k = wp.wkey or wp.key or wp.title
  if not k then return false end
  self.dismissed = self.dismissed or {}
  local untilT = GetTime() + (sec or Live.DISMISS_SEC)
  self.dismissed[k] = untilT
  if wp.title and wp.title ~= k then self.dismissed[wp.title] = untilT end
  if wp.kind == "prof" and DR.Craft and DR.Craft.ClearGo then pcall(DR.Craft.ClearGo, DR.Craft) end
  if wp.kind == "setup" and DR.Setup and DR.Setup.Back then pcall(DR.Setup.Back, DR.Setup, "dismissed") end -- #148
  if self.wp == wp then self.wp = nil end
  return true
end
function Live:Dismissed(wp)
  if type(wp) ~= "table" then return false end
  for _, k in ipairs({ wp.wkey or false, wp.key or false }) do -- new #106: taken out with the NOW card's x, for good
    if k and DR.AdviceBlocked and DR.AdviceBlocked("step:errand:" .. tostring(k)) then return true end
  end
  if not self.dismissed then return false end
  for _, k in ipairs({ wp.wkey or false, wp.key or false, wp.title or false }) do
    local t = k and self.dismissed[k]
    if t and t > GetTime() then return true end
    if t then self.dismissed[k] = nil end
  end
  return false
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
DR:On("SKILL_LINES_CHANGED", function() -- new #108: Mining or Herbalism learned: the dump is wanted now
  if Live.gatherWait then
    Live.gatherWait = nil
    C_Timer.After(8, DR.Safe("live gather data", function() Live:LoadGatherData() end))
  end
end)
DR:On("PLAYER_LOGIN", function()
  C_Timer.After(8, DR.Safe("live gather data", function() Live:LoadGatherData() end))
  local ok, err = pcall(Live.HookTooltips, Live)
  if not ok then DR:Error("live tooltip hooks", err) end
  ok, err = pcall(Live.HookItemTooltips, Live)
  if not ok then DR:Error("live item tooltip hook", err) end
  ok, err = pcall(Live.HookUnitTooltips, Live)
  if not ok then DR:Error("live unit tooltip hook", err) end
  -- #182: half a second after the nav ticker (Navigator.lua makes it at PLAYER_LOGIN too): never in the same frame
  C_Timer.After(0.5, function() C_Timer.NewTicker(1, DR.Safe("live tick", function() Live:Tick() end)) end)
end)

local function resetSkills() Live.skillsT = nil end
DR:On("SKILL_LINES_CHANGED", resetSkills)
DR:On("TRADE_SKILL_LIST_UPDATE", resetSkills)
DR:On("TRAINER_CLOSED", resetSkills)

DR:On("CHAT_MSG_SKILL", function(_, msg)
  if not okv(msg) or type(msg) ~= "string" then return end
  local skill, value = msg:match("Your skill in (.+) has increased to (%d+)")
  local s = skill and Live.skills[skill]
  -- #133: the profession list (Craft's rows, Fishing's plan) takes the new rank now, not at the
  -- next skill read: a row or plan built before that read would keep the old rank for a while
  local nv = skill and tonumber(value)
  if nv then
    for _, p in ipairs(Live.profs or {}) do
      if p.name == skill and (tonumber(p.rank) or 0) < nv then p.rank = nv end
    end
  end
  if s then
    s.rank = tonumber(value)
    Live.gatesDirty = true
    if SKILL_GM[skill] then Live:Gathered(SKILL_GM[skill]) end
  elseif skill then
    resetSkills()
  end
end)

DR:On("CHAT_MSG_COMBAT_XP_GAIN", function(_, msg)
  if not okv(msg) or type(msg) ~= "string" then return end
  local xp = tonumber(msg:match("(%d+) experience"))
  if xp then Live.stepXP = Live.stepXP + xp end
  local mob, kxp = msg:match("^(.+) dies, you gain (%d+) experience")
  if not mob then return end
  local k = Live.kills
  k[#k + 1] = tonumber(kxp)
  while #k > 10 do table.remove(k, 1) end
  Live.lastKill = { name = mob, t = GetTime() }
  Live:HuntKilled(mob) -- #825: its spawns near you are empty now
  -- drop rates: only kills of each objective's own source mobs count
  Live:CountKill(mob)
end)

DR:On("CHAT_MSG_LOOT", function(_, msg)
  if not okv(msg) or type(msg) ~= "string" or not msg:find("^You receive") then return end
  local id = tonumber(msg:match("|Hitem:(%d+)"))
  local tier = id and ITEM_TIER[id]
  if tier then
    local lg = saved()
    if lg then lg.gathered[id] = true end
    Live:Gathered(tier[1]) -- the spot you stand at is done for now
  elseif id and STONE[id] then
    Live:Gathered("Mining")
  end
end)

DR:On("PLAYER_TARGET_CHANGED", function() Live:LearnUnit("target") end)
DR:On("UPDATE_MOUSEOVER_UNIT", function() Live:LearnUnit("mouseover") end)

---------------------------------------------------------------------------
-- /dr live
---------------------------------------------------------------------------
DR.commands.live = function(rest)
  local say = DR.Print
  if rest == "test" and DR.Stream then return DR.commands.stream("test") end -- #504: Go live's test
  if rest == "off" or rest == "on" then
    DingRushDB.settings.live = (rest == "on")
    say("live hints " .. rest)
    return
  end
  Live.skillsT = nil
  Live:Tick()
  local gm = GM()
  say(format("live: %s  GatherMate2 %s  node spots %s", enabled() and "on" or "off (/dr live on)",
    gm and "ok" or "missing", _G.GatherMateData2MineDB and "GatherMate2_Data" or tostring(Live.status.gatherData or "none")))
  local parts = {}
  for k, s in pairs(Live.skills) do parts[#parts + 1] = format("%s %s/%s", k, tostring(s.rank), tostring(s.max)) end
  say("skills: " .. (#parts > 0 and table.concat(parts, ", ") or tostring(Live.status.skills)))
  local map = DR.Pos()
  if map then
    for _, prof in ipairs(GATHER) do
      local c = Live:Nodes(prof, map)
      if c.n > 0 then
        say(format("%s spots on %s: %d (own %d, confirmed blips %d, GatherMate2_Data %d, DingRush's %d)", prof.key, mapName(map),
          c.n, c.count.own or 0, c.count.adhoc or 0, c.count.dump or 0, c.count.shipped or 0))
      end
    end
  end
  local now, nc, np, ne, nes = GetTime(), 0, 0, 0, 0
  for _, t in pairs(Live.confirmed) do if t > now then nc = nc + 1 end end
  for _ in pairs(Live.pending) do np = np + 1 end
  local lg = saved()
  for _, n in pairs(lg and lg.empty or {}) do ne, nes = ne + 1, nes + n end
  say(format("confirmed now %d (this session %d), waiting %d, empty marks %d spots / %d times (%d this session)",
    nc, Live.nConfirms, np, ne, nes, Live.nEmpty))
  say("tooltip hooks: " .. tostring(Live.status.hooks or "none"))
  for k, g in pairs(Live.gates) do say(format("gate %s: %s (%d) in %s, %d points", k, g.name, g.req, g.mapName, g.gap)) end
  if Live.status.gather and Live.status.gather ~= "ok" then say("gather: " .. Live.status.gather) end
  for _, l in ipairs(Live.lines) do say(format("[%d] %s", l.prio, l.text)) end
  local w = Live.wp
  if w then say(format("arrow: %s at %.1f, %.1f (prio %d)", w.title, w.x, w.y, w.prio)) end
  if #Live.lines == 0 and not w then say("nothing to add right now") end
end

