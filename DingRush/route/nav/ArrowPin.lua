-- Nav, part 3b (#153): arrow modes, the TomTom waypoint and the Journeys pin, UpdateArrow, tips, step changes.
local _, DR = ...
local Nav = DR.Nav
local floor, format, tonumber, tostring, type, pairs = math.floor, string.format, tonumber, tostring, type, pairs
local ipairs, concat, tremove = ipairs, table.concat, table.remove
local say, flag, settings, state, hasPos = Nav._.say, Nav._.flag, Nav._.settings, Nav._.state, Nav._.hasPos
local turnedIn, inLog, objectivesDone, K = Nav._.turnedIn, Nav._.inLog, Nav._.objectivesDone, Nav.ArrowK
local liveCall = Nav._.liveCall

-- Inside a COMPLETE step's radius, with 30 yd of hysteresis so the arrow doesn't flicker.
function Nav:InsideArea(s)
  if not (s and s.type == "COMPLETE" and hasPos(s)) then return false end
  local d = Nav.StepDistance(s)
  if not d then return false end
  local r = s.radius or Nav.CoreK.ARRIVE_YARDS
  if self.insideStep == s then
    if d > r + K.AREA_HYSTERESIS then self.insideStep = nil end
  elseif d <= r then
    self.insideStep = s
  end
  return self.insideStep == s
end

-- Arrow modes (settings.arrow): "tomtom", "journeys" (the game's user waypoint; a road- and flight-aware path with Naowh,
-- naowhGuide), "both", "dingrush" (the waypoint plus DingRush's own arrow, #1210) and "auto" (Nav.AutoArrow).
-- #48: this close, TomTom's crazy arrow (without TomTom DingRush's own) instead of the pin; back past NEAR_TOMTOM_OUT.
local NEAR_TOMTOM_YD, NEAR_TOMTOM_OUT = 150, 180

local function journeysLoaded()
  local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  if not f then return false end
  local ok, loaded = pcall(f, "NaowhForever_Utilities")
  return ok and loaded and true or false
end

local function tomtomLoaded()
  local tt = _G.TomTom
  return type(tt) == "table" and type(tt.AddWaypoint) == "function"
end
Nav.TomTomLoaded = tomtomLoaded

-- auto: journeys with NaowhForever_Utilities when TomTom or Naowh's Waypoint Pin draws an arrow, else tomtom, else
-- journeys for the pin alone, else "dingrush" (#1210: nothing else draws one); returns the mode and why.
function Nav.AutoArrow()
  local tom, pin, pinWhy = tomtomLoaded(), Nav.NaowhPinDrawing()
  if journeysLoaded() and (tom or pin) then
    return "journeys", "Naowh Journeys is loaded and " .. (pin and pinWhy or "TomTom is loaded")
  end
  if tom then return "tomtom", "TomTom is loaded" end
  if pin then return "journeys", pinWhy end
  return "dingrush", "TomTom is not installed and " .. pinWhy
end

-- #1035: "tomtom" only with TomTom; without it the auto choice.
function Nav.ArrowMode()
  local m = settings().arrow or "auto"
  if m == "auto" or (m == "tomtom" and not tomtomLoaded()) then return (Nav.AutoArrow()) end
  return m
end

-- #28: the one place TomTom's waypoint follows the arrow, cached by target key. TomTom's AddWaypoint returns an
-- existing waypoint without moving the crazy arrow, so the arrow is set on it here; that waypoint isn't ours to remove.
local function tomKeyOf(t)
  return t and format("%d:%.2f:%.2f:%s", t.map, t.x, t.y, tostring(t.title)) or ""
end

function Nav:SetTomTom(target)
  local key = tomKeyOf(target)
  if key == self.tomKey then return end
  self.tomKey = key
  local tt = _G.TomTom
  local old, owned = self.uid, self.uidOwned
  self.uid, self.uidOwned = nil, nil
  if type(tt) ~= "table" then return end
  if old and owned and type(tt.RemoveWaypoint) == "function" then
    local okR, errR = pcall(tt.RemoveWaypoint, tt, old)
    if not okR then DR:Error("nav tomtom remove", errR) end
  end
  if not target or type(tt.AddWaypoint) ~= "function" then return end
  local x, y, title = target.x / 100, target.y / 100, target.title
  local existed = false
  if type(tt.WaypointExists) == "function" then
    local okE, v = pcall(tt.WaypointExists, tt, target.map, x, y, title)
    existed = okE and v and true or false
  end
  local ok, uid = pcall(tt.AddWaypoint, tt, target.map, x, y, {
    title = title, persistent = false, minimap = true, world = true,
    crazy = true, silent = true, from = "DingRush",
  })
  if not ok then
    DR:Error("nav tomtom add", uid)
    return
  end
  if type(uid) ~= "table" then return end
  self.uid, self.uidOwned = uid, not existed
  if existed and type(tt.SetCrazyArrow) == "function" then
    local arrival = type(tt.profile) == "table" and type(tt.profile.arrow) == "table" and tt.profile.arrow.arrival or 15
    local okA, errA = pcall(tt.SetCrazyArrow, tt, uid, arrival, title)
    if not okA then DR:Error("nav tomtom arrow", errA) end
  end
end

-- Naowh Forever's guide waypoint: SetGuideWaypoint(title, map, x, y, details) hands the spot to Journeys, or with
-- Journeys off places the game's waypoint; card, flag row and pin carry our title and details.quest's open objectives
-- until ClearGuideWaypoint(details). Without NaowhForever: the bare user waypoint.
local function naowhGuide()
  local ns = _G.NaowhForever
  if type(ns) == "table" and type(ns.SetGuideWaypoint) == "function"
    and type(ns.ClearGuideWaypoint) == "function" then return ns end
  return nil
end

local function userWaypointAt(map, x, y)
  local w = C_Map and C_Map.GetUserWaypoint and C_Map.GetUserWaypoint()
  if not (w and w.position) then return false end
  local wx, wy = w.position.x, w.position.y
  if wx == nil and w.position.GetXY then wx, wy = w.position:GetXY() end
  return w.uiMapID == map and type(wx) == "number" and math.abs(wx * 100 - x) < 0.05 and math.abs(wy * 100 - y) < 0.05
end

-- The pin's second line: open objectives come live from details.quest; else who to see.
function Nav:PinDetails(target, step)
  local d = { guide = true, dingrush = true, title = target.title }
  -- #171: a target inside a dungeon shows its entrance: no quest for Journeys to route to (no way in there)
  if target.dungeonEntrance then
    d.objectives = "Inside " .. tostring(target.dungeonEntrance) .. ": go in by the entrance"
    return d
  end
  if target.wayLink then -- #1220: a link of the way: its hint, no quest for Journeys to route to
    d.objectives = target.wayLink.hint
    return d
  end
  if target.live or not step then return d end
  local t, q = step.type, step.q
  local npc = step.npc and liveCall("NpcName", step.npc)
  if q and t == "COMPLETE" and inLog(q) then d.quest = q end
  if t == "ACCEPT" and npc then d.objectives = "From " .. npc
  elseif t == "TURNIN" and npc then d.objectives = "Turn in to " .. npc
  elseif npc then d.objectives = npc end
  local note = step.hint or step.note -- #1224: a plan step's text is its hint
  if note and note ~= "" then
    d.objectives = d.objectives and (d.objectives .. "\n" .. tostring(note)) or tostring(note)
  end
  return d
end

-- Is the game's waypoint still ours? A guide pin counts on every Journeys step of its journey.
function Nav:PinIsOurs()
  local p = self.pin
  if not p then return false end
  local ns = p.details and naowhGuide()
  if ns then
    local ok, j = pcall(function() return ns.JourneyDetails and ns.JourneyDetails() end)
    if ok and j ~= nil and j == p.details then return true end
    local placed = ns.placedWaypoint
    if type(placed) == "table" and placed.details == p.details then
      return userWaypointAt(placed.map, placed.x, placed.y)
    end
    return false
  end
  return userWaypointAt(p.map, p.x, p.y)
end

function Nav:ClearPin()
  local p = self.pin
  self.pin = nil
  if not p then return end
  local ns = p.details and naowhGuide()
  if ns then
    local ok, err = pcall(ns.ClearGuideWaypoint, p.details)
    if not ok then DR:Error("nav naowh clear", err) end
    return
  end
  if userWaypointAt(p.map, p.x, p.y) and C_Map.ClearUserWaypoint then C_Map.ClearUserWaypoint() end
end

-- Same spot, new title (a step's text changed): rename in place, no new journey.
local function renamePin(p, title)
  local ns = naowhGuide()
  local d = p.details
  if not (ns and d) or d.title == title then return end
  local old = d.title
  d.title = title
  local placed = ns.placedWaypoint
  if type(placed) == "table" and placed.details == d and placed.title == old then placed.title = title end
  local G = type(ns.Journeys) == "table" and ns.Journeys.Guide
  local j = G and type(G.Current) == "function" and G.Current()
  if type(j) == "table" and j.details == d then j.title = title end -- the card's title
  if type(ns.RefreshWaypointPin) == "function" then pcall(ns.RefreshWaypointPin) end
end

-- Place the game's waypoint on target; false when this map doesn't take one (instances).
function Nav:SetPin(target, step)
  local p = self.pin
  if p and p.step == step and p.map == target.map then
    local d = Nav.PointDistance(p, target)
    if d and d <= K.PIN_MOVE_YARDS then -- same place: let Journeys keep its plan
      if p.details then pcall(renamePin, p, target.title) end
      return true
    end
  end
  if not (C_Map and C_Map.CanSetUserWaypointOnMap and C_Map.SetUserWaypoint and UiMapPoint) then return false end
  local okC, can = pcall(C_Map.CanSetUserWaypointOnMap, target.map)
  if not okC or not can then return false end
  local ns = naowhGuide()
  if ns then
    local details = self:PinDetails(target, step)
    local ok, placed = pcall(ns.SetGuideWaypoint, target.title, target.map, target.x, target.y, details)
    if ok and placed then
      self.pin = { map = target.map, x = target.x, y = target.y, step = step, details = details }
      return true
    end
    if not ok then DR:Error("nav naowh pin", placed) end
  end
  local ok = pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(target.map, target.x / 100, target.y / 100))
  if not ok then return false end
  if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true) end
  self.pin = { map = target.map, x = target.x, y = target.y, step = step }
  return true
end

-- Journeys to Tracked Quests turns a just-accepted super-tracked far quest into its own journey; when that replaced ours
-- for this step's own quest, our pin goes back once. A pin the player cleared, or any other journey, is left alone.
function Nav:GuardPin()
  local p = self.pin
  if not (p and p.details) or p.reclaimed or self:PinIsOurs() then return end
  local ns = naowhGuide()
  local G = ns and type(ns.Journeys) == "table" and ns.Journeys.Guide
  local j = G and type(G.Current) == "function" and G.Current()
  local s = self:Current()
  if not (type(j) == "table" and j.details ~= p.details and j.quest and s and s.q and j.quest == s.q) then return end
  p.reclaimed = true
  local ok, placed = pcall(ns.SetGuideWaypoint, p.details.title, p.map, p.x, p.y, p.details)
  if not ok then DR:Error("nav naowh reclaim", placed) end
end

-- With no pin of ours, a journey Journeys built for the step's own quest points elsewhere while the window says
-- "Around here": stop super-tracking it once per step (#48). A pin or quest the player picked is left alone.
function Nav:StrayJourney(mode)
  if mode == "tomtom" or self.pin then return false end
  local s = self:Current()
  local q = s and s.q
  if not q or self.strayDone == s then return false end
  local tracked
  if C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID then
    local ok, v = pcall(C_SuperTrack.GetSuperTrackedQuestID)
    tracked = ok and DR.Plain(v) or nil
  end
  local ns = naowhGuide()
  local G = ns and type(ns.Journeys) == "table" and ns.Journeys.Guide
  local okJ, j = pcall(function() return G and type(G.Current) == "function" and G.Current() end)
  local jq = okJ and type(j) == "table" and j.quest or nil
  if tracked ~= q and jq ~= q then return false end
  if self.qfocusManualT and GetTime() - self.qfocusManualT < 120 then return false end -- the player's choice
  self.strayDone = s
  if C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then pcall(C_SuperTrack.SetSuperTrackedQuestID, 0) end
  if DR.RecDecision then
    DR:RecDecision("pin", s._idx, q, "cleared the quest's own journey: the target is here, no far pin")
  end
  return true
end

-- #129: may a hunt arrow stay through a fight? While not dismissed, its quest (a GRIND hunt has none) in the log and
-- not complete, and its own objective (oq, oi) not finished. An unreadable (secret) objective keeps it.
function Nav:HoldLive(a)
  if type(a) ~= "table" or not a.live or a.kind ~= "hunt" then return false end
  local L = DR.Live
  if L and L.Dismissed then
    local okD, gone = pcall(L.Dismissed, L, { key = a.wkey, title = a.title })
    if okD and gone then return false end
  end
  local q = tonumber(a.q)
  if not q then return true end
  if turnedIn(q) or not inLog(q) or objectivesDone(q) then return false end
  local oq, oi = tonumber(a.oq), tonumber(a.oi)
  if oq and oi and C_QuestLog and C_QuestLog.GetQuestObjectives then
    local ok, list = pcall(DR.LogObjectives, oq)
    local o = ok and type(list) == "table" and list[oi] or nil
    if type(o) == "table" then
      local fin = DR.Plain(o.finished)
      local have, need = tonumber(DR.Plain(o.numFulfilled)), tonumber(DR.Plain(o.numRequired))
      if fin == true or (have and need and need > 0 and have >= need) then return false end
    end
  end
  return true
end

-- #162: what NOW shows for arrow target t, as UI.Errand reads it: "step" or the errand it names.
function Nav:NowId(t)
  if type(t) ~= "table" or not t.live then return "step" end
  local s = self:Current()
  local work = s and (s.type == "COMPLETE" or s.type == "GRIND")
  if t.kind == "hunt" then
    local radar = type(t.wkey) == "string" and t.wkey:find("radar:", 1, true) ~= nil
    if work and not radar and (t.q == nil or t.q == s.q) then return "step" end
    return "hunt:" .. tostring(t.q) .. (radar and tostring(t.wkey) or "")
  end
  if t.kind == "escort" and s and t.q == s.q then return "step" end
  return tostring(t.kind) .. ":" .. tostring(t.wkey or t.title)
end

local function fighting() return flag(UnitAffectingCombat) or (InCombatLockdown and InCombatLockdown()) or false end

-- #162: in a fight NOW and the arrow keep what they show. A death, the step moving on or the held target
-- no longer wanted (Nav:HoldLive) lets them change.
function Nav:FightHold(target)
  local L = DR.Live
  local live = type(target) == "table" and target.live
  -- (after the fight, until Live's first tick: Live.quietTick; the nav tick runs first) only Live's dropped hunt point
  if not (fighting() or (L and L.quietTick == true and not live)) then return target end
  local a = self.arrow -- (nil: the step with nothing to point at, inside its area)
  if (Nav.PlayerDead and Nav.PlayerDead()) or (type(a) == "table" and a.kind == "death")
    or self:Current() ~= self.arrowStep then return target end
  -- the same NOW may change its point, but a hunt point Live dropped in the fight stays (no "Around here" flip, #48)
  local huntDrop = type(a) == "table" and a.live and a.kind == "hunt" and not live
  if self:NowId(target) == self:NowId(a) and not huntDrop then return target end
  if type(a) == "table" and a.live then
    local L = DR.Live
    if a.kind == "hunt" then
      local okH, keep = pcall(self.HoldLive, self, a)
      if not okH then DR:Error("nav hold", keep) end
      if not (okH and keep) then return target end
    elseif L and L.Dismissed and a.wkey then
      local okD, gone = pcall(L.Dismissed, L, { key = a.wkey, title = a.title })
      if okD and gone then return target end
    end
  end
  return a
end

-- Point the arrow (TomTom and/or the pin) at ArrowTarget(); re-set only on change. A Naowh guide pin stays until the
-- step moves on; #48: up close (NEAR_TOMTOM_YD) TomTom's crazy arrow instead of the pin, so all name one spot.
function Nav:UpdateArrow(force)
  local raw = self:ArrowTarget()
  local target = self:FightHold(raw)
  if target == raw then self.arrowStep = self:Current() end -- (held: the step it was set on)
  local key = tomKeyOf(target)
  local mode = Nav.ArrowMode()
  local hidden = settings().arrowHidden == true -- #1441: nothing is drawn; NOW still follows self.arrow
  local d = target and Nav.Vector(target.map, target.x, target.y)
  local W = DR.Walk -- #669: a target behind a wall is as far as the walk
  if d and d <= NEAR_TOMTOM_OUT and W and W.NearYards then d = W.NearYards(target, d) end
  local near = d ~= nil and d <= (self.arrowNear and NEAR_TOMTOM_OUT or NEAR_TOMTOM_YD)
  if key == self.arrowKey and mode == self.arrowMode and near == self.arrowNear and not force then
        -- #133: the same place and title but the errand's words move: take the new ones; the pin stays
    local a = self.arrow
    if target and type(a) == "table" and a ~= target then
      a.head, a.act, a.wkey, a.q, a.kind = target.head, target.act, target.wkey, target.q, target.kind
      a.oq, a.oi = target.oq, target.oi
      a.wayLink, a.wayAt, a.wayN, a.wayTo, a.goal = target.wayLink, target.wayAt, target.wayN, target.wayTo, target.goal
      a.live = target.live -- #136: the step's own place and title, now Live's (an escort's giver)
    end
    if mode ~= "tomtom" and not hidden then
      self:GuardPin()
      self:StrayJourney(mode)
    end
    return
  end
  if near ~= (self.arrowNear or false) and target and mode ~= "tomtom" and not hidden and DR.RecDecision then
    local close = tomtomLoaded() and "TomTom" or "DingRush arrow"
    DR:RecDecision("arrow", nil, target.q, near and format("%s up close (%d yd)", close, floor(d + 0.5))
      or format("Journeys pin (%s yd)", d and tostring(floor(d + 0.5)) or "?"))
  end
  self.arrowKey, self.arrow, self.arrowMode, self.arrowNear = key, target, mode, near
  if force then self.tomKey = nil end
    -- #28: TomTom and the pin must follow the key above in this pass; an error must not stop TomTom's turn.
  if DR.Arrow then -- ar record on a change of source or title (#43)
    local okA, errA = pcall(DR.Arrow, DR, target)
    if not okA then DR:Error("nav arrow record", errA) end
  end
  local shown = not hidden and target or nil
  local tomTarget = self:PointPin(shown, mode, d, near)
  -- #1210: DingRush's own arrow in its mode, and for every TomTom handoff when TomTom is missing
  local own = (mode == "dingrush" and shown) or (not tomtomLoaded() and tomTarget) or nil
  local okO, errO = pcall(self.SetOwnArrow, self, own)
  if not okO then DR:Error("nav own arrow", errO) end
  self:SetTomTom(tomTarget)
  if mode ~= "tomtom" and not hidden then -- (hidden: the game's own quest tracking is left alone)
    local okS, errS = pcall(self.StrayJourney, self, mode)
    if not okS then DR:Error("nav stray journey", errS) end
  end
end

-- The pin's half of Nav:UpdateArrow (#48): place, keep or clear the game's waypoint for target; returns TomTom's
-- target (nil: nothing). An error here costs the pin, never TomTom's turn (#28).
function Nav:PointPin(target, mode, d, near)
  -- #1210: without TomTom DingRush's own arrow takes the handoffs, unless Naowh's Waypoint Pin draws one
  local handoff = tomtomLoaded() or mode == "dingrush" or not Nav.NaowhPinDrawing()
  local tomTarget, pinTarget = nil, nil
  if mode == "tomtom" then
    tomTarget = target
  else
    pinTarget = target
    if mode == "both" then tomTarget = target end
    if target and target.live and target.kind == "hunt" then
      -- The hunt arrow moves every few kills: TomTom (or DingRush's own) for it, unless it's far away.
      if handoff and (not d or d <= K.HUNT_PIN_YARDS) then pinTarget, tomTarget = nil, target end
    elseif target and near and handoff then
      pinTarget, tomTarget = nil, target -- close by: the crazy arrow, as for the hunt (#48)
    end
  end
  local ok, err = pcall(function()
    if mode == "tomtom" then
      if self.pin then self:ClearPin() end
    elseif pinTarget then
      if not self:SetPin(pinTarget, self:Current()) then tomTarget = target end -- no pin here: TomTom instead
    elseif self.pin then
            -- Nowhere far to point: an old pin would be stale (#48).
      self:ClearPin()
    end
  end)
  if not ok then
    DR:Error("nav pin", err)
    if pinTarget and not self.pin then tomTarget = target end -- the pin didn't take: TomTom instead
  end
  return tomTarget
end
-- #1441: hide or show every arrow DingRush draws (its own, TomTom's waypoint, the game's pin); the mode is kept.
function Nav.SetArrowHidden(hide)
  settings().arrowHidden = hide and true or nil
  if DR.RecUI then DR:RecUI("arrow", hide and "hide" or "show") end
  Nav:UpdateArrow(true)
end

DR.commands.arrow = function(rest)
  local m = (rest or ""):lower()
  local valid = { auto = true, journeys = true, tomtom = true, both = true, dingrush = true }
  if m == "show" or m == "hide" then
    Nav.SetArrowHidden(m == "hide")
  elseif valid[m] then
    DingRushDB.settings.arrow = m
    if DR.RecUI then DR:RecUI("arrow", m) end
    Nav:UpdateArrow(true)
  elseif m ~= "" then
    say("usage: /dr arrow auto | journeys | tomtom | both | dingrush | show | hide")
    return
  end
  say(Nav.ArrowWhy())
end

-- Tips: NOTE steps pass at once and show here for TIP_SECONDS; otherwise route.tips
-- (and route.side, profession goals) rotate every TIP_ROTATE seconds.
local TIP_SECONDS, TIP_ROTATE = 20, 10
Nav.recentTips = {}
function Nav:AddTip(text)
  local list = self.recentTips
  list[#list + 1] = { text = tostring(text), t = GetTime() }
  while #list > 5 do tremove(list, 1) end
end

local function sideText(v)
  if type(v) ~= "table" then return tostring(v) end
  local name = v.name or v.skill or v.profession
  local goal = v.goal or v.target
  local s = name and (tostring(name) .. (goal and (" -> " .. tostring(goal)) or "")) or nil
  if v.note then s = (s and (s .. ": ") or "") .. tostring(v.note) end
  return s
end

function Nav:Tip()
  local now = GetTime()
  for k = #self.recentTips, 1, -1 do
    local tip = self.recentTips[k]
    if now - tip.t < TIP_SECONDS then return tip.text, true end
  end
  local r = self.route
  if not r then return nil end
  local pool = {}
  if type(r.tips) == "table" then for _, v in ipairs(r.tips) do pool[#pool + 1] = tostring(v) end end
  if type(r.side) == "table" then
    for k, v in pairs(r.side) do
      local text = sideText(v)
      if type(k) == "string" and type(v) ~= "table" then text = k .. ": " .. tostring(v) end
      if text then pool[#pool + 1] = text end
    end
  end
  if #pool == 0 then return nil end
  return pool[floor(now / TIP_ROTATE) % #pool + 1], false
end

-- Objective progress for a COMPLETE step ("Wolf Pelt: 3/8"), limited to step.obj when given.
function Nav:Progress(s)
  if s and s.type == "COMPLETE" and s.explore then -- #115: "Explore Frostmane Hold" (green once done)
    return ((s.q and Nav.ExploreDone(s.q)) and "|cff40ff40" or "|cffffffff") .. "Explore " .. tostring(s.explore) .. "|r"
  end
  if s and s.type == "COMPLETE" and type(s.craft) == "table" then -- #160: "Craft 4 Runed Copper Belt (Blacksmithing)"
    local C = DR.Craft
    local line = C and C.CraftLine and C.CraftLine(s.craft) or tostring(s.craft.name)
    return ((s.q and Nav.CraftDone(s.q, { s.craft.name })) and "|cff40ff40" or "|cffffffff") .. line .. "|r"
  end
  if not s or s.type ~= "COMPLETE" or not s.q or not inLog(s.q) then return nil end
  local objs = DR.LogObjectives(s.q)
  if type(objs) ~= "table" then return nil end
  local want
  if type(s.obj) == "table" and #s.obj > 0 then
    want = {}
    for _, k in ipairs(s.obj) do want[k] = true end
  end
  local parts = {}
  for k, o in ipairs(objs) do
    local crafted = false -- #160: the quest's craft steps show their own objectives
    for _, n in ipairs(type(s.noCraft) == "table" and s.noCraft or {}) do
      if type(o.text) == "string" and type(n) == "string" and o.text:find(n, 1, true) then crafted = true end
    end
    if (not want or want[k]) and not crafted then
      local text = o.text
      if not text or text == "" then text = format("%d/%d", o.numFulfilled or 0, o.numRequired or 0) end
      parts[#parts + 1] = (o.finished and "|cff40ff40" or "|cffffffff") .. text .. "|r"
    end
  end
  return #parts > 0 and concat(parts, "  ") or nil
end

function Nav:StepChanged()
    -- #42: dungeon mode's block stays first whatever moved it
  if DR.Dungeon and DR.Dungeon.KeepFirst then
    local okD, errD = pcall(DR.Dungeon.KeepFirst, DR.Dungeon)
    if not okD then DR:Error("nav dungeon block", errD) end
  end
  -- #158: never a step of a quest whose prerequisite isn't turned in yet (Nav:PrereqGuard)
  local okP, errP = pcall(self.PrereqGuard, self)
  if not okP then DR:Error("nav prereq guard", errP) end
  -- A step above your level is put off before it is shown (Nav:GateGuard).
  local okG, errG = pcall(self.GateGuard, self)
  if not okG then DR:Error("nav gate guard", errG) end
  -- #111: a class trainer step with nothing to train yet waits behind the XP that reaches the level
  if DR.Train and DR.Train.Guard then
    local okT, errT = pcall(DR.Train.Guard, DR.Train, self)
    if not okT then DR:Error("nav train guard", errT) end
  end
    -- #203: inside a route install (Nav.stepHold) the rest waits (Nav.tailDue) for the install's StepChanged or the next frame
  if self.stepHold then
    self.tailDue = true
    return
  end
  self:StepTail()
end

-- StepChanged's part after the guards: the recorder, the arrow, the advice, the window, the world map.
function Nav:StepTail()
  self.tailDue = nil
  local n0 = state()
  if n0 and self.route then self:RecStep(n0) end -- sb for a step shown without a move (login)
  local s = self:Current()
  if self.route and not s and not self.finishedSaid then
    self.finishedSaid = true
    -- #102: a route made in the game is planned again by itself when it runs out (DR.Replan)
    if self.route.source ~= "live" and DR.Replan and DR.Replan.LiveWant then DR.Replan:LiveWant("the planned route is done") end
  end
  if self.route and not s and self.route.source == "code" and DR.Only then -- #857: a plan code's next window, or its end
    local okC, errC = pcall(DR.Only.Check)
    if not okC then DR:Error("plan code next", errC) end
  end
  liveCall("SetStep", s, self.route)
  local ok, err = pcall(self.UpdateArrow, self, true) -- TomTom trouble must not stop the step change
  self:QueueQuestieFocus() -- after the arrow, so our pin is placed first
  if not ok then DR:Error("nav arrow", err) end
  self:Adjust() -- also says the Hearthstone cooldown on a HEARTH step
  if DR.UI then DR.UI:Refresh() end
  if DR.Map and DR.Map.Mark then DR.Map:Mark() end -- #121: the route on the world map follows
  if DR.MiniRoute and DR.MiniRoute.Mark then DR.MiniRoute:Mark() end
end
