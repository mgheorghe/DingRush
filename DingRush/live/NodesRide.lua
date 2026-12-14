-- Live, part 2/13 (2/2): nodes you ride past (#85): soft target, nudges, rare alerts, tracking, /dr gather.
local _, DR = ...
local Live = DR.Live
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local tsort = table.sort
-- the earlier parts' locals
local REQ, NODE_ITEM, GATHER, CITY, COLOR = Live._.REQ, Live._.NODE_ITEM, Live._.GATHER, Live._.CITY, Live._.COLOR
local okv, settings, enabled, saved = Live._.okv, Live._.settings, Live._.enabled, Live._.saved
local inCombat, busy, zoneSize, dist01 = Live._.inCombat, Live._.busy, Live._.zoneSize, Live._.dist01
local colour, nodeCache, GM, nodeName = Live._.colour, Live._.nodeCache, Live._.GM, Live._.nodeName
local stepTimed = Live._.stepTimed
local K, nodeByName = Live._.nodesK, Live._.nodeByName
-- Nodes you ride past without hovering (#85; addons can't read minimap blips). The Interact Key soft target names the gatherable object within ~15 yd
-- (cvar SoftTargetInteract 3: /dr gather soft on | off, never silently); the nudge tips skill-up spots within NUDGE_YD; Find Minerals / Herbs is offered when off.
-- A confirmed rare or orange node within ALERT_YD: one sound, the row flashes, the arrow keeps it.
do
  -- #261: SOFT_*, NUDGE_*, ALERT_*, FLASH_* and TRACK_* are Live.NodesK's
  local SOUND_PING = 3175 -- SOUNDKIT.MAP_PING: short and quiet
  local SOFT_UNIT = "softinteract"
  local GUID_OBJECT = "^GameObject%-%d+%-%d+%-%d+%-%d+%-(%d+)%-"
  -- the Interact Key soft target on objects all around you, beyond reach (Glimmer's and RareScanner's)
  local SOFT_CVARS = { SoftTargetInteract = "3", SoftTargetInteractArc = "2", SoftTargetInteractOnlyInRange = "0" }
  local SOFT_ORDER = { "SoftTargetInteract", "SoftTargetInteractArc", "SoftTargetInteractOnlyInRange" }
  local RARE = { [204] = true, [205] = true, [208] = true, [209] = true, [210] = true, [211] = true, [431] = true }
  local TRACK = { Mining = { spell = 2580, name = "Find Minerals" }, Herbalism = { spell = 2383, name = "Find Herbs" } }
  local COMPASS8 = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }
  local atan2 = math.atan2 or math.atan
  local UPV = { orange = 3, yellow = 2, green = 1 }
  Live.softSeen, Live.alerted, Live.nudged = {}, {}, {}
  Live.hinted, Live.sideN = {}, {} -- #366: spots hinted, tips shown per profession since its last gather
  Live.nSoft, Live.nAlerts = 0, 0

  local function plainCall(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if not ok then return nil end
    return DR.Plain(v)
  end
  local function getCVar(name)
    if C_CVar and C_CVar.GetCVar then return plainCall(C_CVar.GetCVar, name) end
    return plainCall(_G.GetCVar, name)
  end
  local function setCVar(name, v)
    local fn = (C_CVar and C_CVar.SetCVar) or _G.SetCVar
    if type(fn) ~= "function" then return false end
    return (pcall(fn, name, v))
  end
  -- "N", "NE", ...: from x, y to tx, ty on map (0-1; x grows east, y south)
  local function compass(map, x, y, tx, ty)
    local w, h = zoneSize(map)
    if not w then return nil end
    local east, north = (tx - x) * w, (y - ty) * h
    if east == 0 and north == 0 then return nil end
    local b = atan2(east, north) % (2 * math.pi) -- clockwise from north
    return COMPASS8[floor(b / (math.pi / 4) + 0.5) % 8 + 1]
  end
  local function band(sk, req) return Live.Band(sk.rank, sk.max, req) end

  ---------------------------------------------------------------- soft target
  -- The node the soft target names: {prof, id}, its GUID, its name; nil when there is none.
  function Live:SoftNode()
    if not UnitExists or not plainCall(UnitExists, SOFT_UNIT) then return nil end
    if UnitIsGameObject then
      local obj = plainCall(UnitIsGameObject, SOFT_UNIT)
      if obj ~= nil and not obj then return nil end -- a mob, an NPC, a corpse
    end
    local guid = plainCall(UnitGUID, SOFT_UNIT)
    if type(guid) ~= "string" then guid = nil end
    local name = plainCall(UnitName, SOFT_UNIT)
    local hit = type(name) == "string" and name ~= "" and nodeByName(name) or nil
    if not hit and guid then
      -- Naowh's node table by object ID (any language)
      local oid = tonumber(guid:match(GUID_OBJECT))
      local ns = _G.NaowhForever
      local nodes = oid and type(ns) == "table" and type(ns.Glimmer) == "table" and ns.Glimmer.NODES
      local n = type(nodes) == "table" and nodes[oid]
      if type(n) == "table" and (n[1] == "ore" or n[1] == "herb") and type(n[3]) == "string" then
        hit, name = nodeByName(n[3]), n[3]
      end
    end
    if not (hit and self.skills[hit.prof.key]) then return nil end
    return hit, guid, name
  end

  -- Out of combat, at most every SOFT_EVERY s: a node under the soft target confirms the spot you
  -- are at (the node is within ~15 yd of you); each object once per SOFT_AGAIN s.
  function Live:ReadSoftTarget(now)
    now = now or GetTime()
    if settings().liveSoft == false or not enabled() or inCombat() or busy() then return nil end
    if self.softT and now - self.softT < K.SOFT_EVERY then return nil end
    self.softT = now
    local hit, guid, name = self:SoftNode()
    if not hit then return nil end
    local map, px, py = DR.Pos()
    if not (map and px and py) then return nil end
    local seenKey = guid or format("%s@%d:%d:%d", tostring(name), map, floor(px), floor(py))
    if (self.softSeen[seenKey] or 0) > now then return nil end
    self.softSeen[seenKey] = now + K.SOFT_AGAIN
    self.nSoft = self.nSoft + 1
    self.softLast = { name = name, t = now }
    local key = self:Confirm(hit.prof, hit.id, map, px / 100, py / 100, K.SOFT_YD, false)
    if not key then
      -- no GatherMate2 spot near: still worth the alert (keyed by the object)
      self:RareAlert(hit.prof, hit.id, map, px / 100, py / 100, "obj:" .. seenKey)
    end
    return key or true
  end

  -- /dr gather soft on | off: the Interact Key soft target (saved values come back on off)
  function Live:SetSoftTarget(on)
    if inCombat() then return false, "not in combat" end
    local s = settings()
    if on then
      if type(s.softSaved) ~= "table" then
        local saved = {}
        for _, k in ipairs(SOFT_ORDER) do saved[k] = getCVar(k) or false end
        s.softSaved = saved
      end
      for _, k in ipairs(SOFT_ORDER) do setCVar(k, SOFT_CVARS[k]) end
      s.liveSoft = true
      return true
    end
    if type(s.softSaved) == "table" then
      for _, k in ipairs(SOFT_ORDER) do
        local v = s.softSaved[k]
        if type(v) == "string" then setCVar(k, v) end
      end
      s.softSaved = nil
    end
    return true
  end

  ---------------------------------------------------------------- rare alert
  function Live:Alerted(key, now)
    local t = key and self.alerted[key]
    return t ~= nil and (now or GetTime()) - t < K.ALERT_SEC
  end

  local function playPing()
    if settings().liveGatherSound == false or type(PlaySound) ~= "function" then return false end
    local id = type(SOUNDKIT) == "table" and tonumber(SOUNDKIT.MAP_PING) or SOUND_PING
    return (pcall(PlaySound, id, "SFX"))
  end

  -- A confirmed node: rare (and mineable) or orange, within ALERT_YD: the sound once per node,
  -- the profession's row flashes. Returns true when it alerted.
  function Live:RareAlert(prof, id, map, x, y, key, now)
    now = now or GetTime()
    if not key or self:Alerted(key, now) then return false end
    local sk = self.skills[prof.key]
    local req = REQ[prof.gm] and REQ[prof.gm][id]
    if not (sk and sk.rank and req) or inCombat() then return false end
    local b = band(sk, req)
    if b == "red" then return false end
    if not ((RARE[id]) or b == "orange") then return false end
    local pm, px, py = DR.Pos()
    if pm ~= map or not (px and py) then return false end
    local d = dist01(map, px / 100, py / 100, x, y)
    if not (d and d <= K.ALERT_YD) then return false end
    self.alerted[key] = now
    self.nAlerts = self.nAlerts + 1
    self.lastAlert = { key = key, id = id, prof = prof.key, t = now, name = nodeName(GM(), prof, id), d = d }
    playPing()
    self:FlashRow(prof.key, now)
    return true
  end

  -- The professions tile's row for this profession blinks (its hover highlight, UI.lua's rows);
  -- a row not shown yet (smart mode) is tried again each tick for FLASH_WAIT s.
  function Live:FlashRow(key, now)
    self.flash = { prof = key, untilT = (now or GetTime()) + K.FLASH_WAIT }
    return self:ApplyFlash(now)
  end
  function Live:ApplyFlash(now)
    local f = self.flash
    if not f then return false end
    now = now or GetTime()
    if now > f.untilT then self.flash = nil return false end
    local UI = DR.UI
    for _, r in ipairs(UI and type(UI.profRows) == "table" and UI.profRows or {}) do
      local h = r.hover
      if type(r.p) == "table" and r.p.name == f.prof and h and h.LockHighlight and (not h.IsShown or h:IsShown())
        and not (UI.profTile and UI.profTile.IsShown and not UI.profTile:IsShown()) then
        self.flash = nil
        local n = 0
        local function blink()
          n = n + 1
          if n % 2 == 1 and n < K.FLASH_BLINKS then h:LockHighlight() else h:UnlockHighlight() end
          if n < K.FLASH_BLINKS and C_Timer then C_Timer.After(K.FLASH_STEP, DR.Safe("live flash", blink)) end
        end
        blink()
        self.flashed = (self.flashed or 0) + 1
        return true
      end
    end
    return false
  end

  ---------------------------------------------------------------- passive nudge
  -- The spot groups around you that still give a skill-up, best first:
  -- {{prof, id, n, keys, x, y (centre), far, score, names}}
  function Live:NudgeGroups(map, x, y, now)
    local groups = {}
    local gm = GM()
    for _, prof in ipairs(GATHER) do
      local sk = self.skills[prof.key]
      local reqs = REQ[prof.gm]
      if sk and sk.rank then
        local with = Live.RARE_WITH[prof.gm] or {}
        local by = {}
        local c = self:Nodes(prof, map)
        for i = 1, c.n do
          local id = c.id[i]
          if reqs[id] then
            local key = map .. ":" .. c.key[i]
            local d = dist01(map, x, y, c.x[i], c.y[i])
            if d and d <= K.NUDGE_YD and not ((self.visited[key] or 0) > now)
              and not (#self.minedSpots > 0 and self:NearMined(map, c.x[i], c.y[i], now)) then
              local g = by[id]
              if g == nil then
                -- the types this spot can hold that give a skill-up: its own, its rare veins
                local useful, score, kinds = {}, 0, { id }
                for _, r in ipairs(with[id] or {}) do kinds[#kinds + 1] = r end
                for _, t in ipairs(kinds) do
                  local b = reqs[t] and band(sk, reqs[t])
                  if b and UPV[b] then
                    useful[#useful + 1] = { id = t, v = UPV[b], req = reqs[t] }
                    if UPV[b] > score then score = UPV[b] end
                  end
                end
                if #useful == 0 then
                  g = false
                else
                  tsort(useful, function(a, b2) if a.v ~= b2.v then return a.v > b2.v end return a.req < b2.req end)
                  local names, own = {}, false
                  for _, u in ipairs(useful) do
                    names[#names + 1] = Live.ShortNode(nodeName(gm, prof, u.id))
                    if u.id == id then own = true end
                  end
                  local label = table.concat(names, "/")
                  if not own then label = label .. " (on " .. Live.ShortNode(nodeName(gm, prof, id)) .. ")" end
                  g = { prof = prof, id = id, n = 0, keys = {}, sx = 0, sy = 0, far = 0, near = d, score = score, label = label }
                  groups[#groups + 1] = g
                end
                by[id] = g
              end
              if g then
                g.n = g.n + 1
                g.keys[#g.keys + 1] = key
                g.sx, g.sy = g.sx + c.x[i], g.sy + c.y[i]
                if d > g.far then g.far = d end
                if d < g.near then g.near = d end
              end
            end
          end
        end
      end
    end
    tsort(groups, function(a, b)
      if a.score ~= b.score then return a.score > b.score end
      if a.n ~= b.n then return a.n > b.n end
      return a.near < b.near
    end)
    return groups
  end

  function Live:NudgeText(g, map, x, y)
    local cx, cy = g.sx / g.n, g.sy / g.n
    local dir = compass(map, x, y, cx, cy)
    local far = max(10, ceil(g.far / 10) * 10)
    -- the dots show only with the tracking on: while the tip row offers it, say that instead
    local o = self.offer
    local hint = (type(o) == "table" and o.kind == "track" and o.prof == g.prof.key) and ("turn on " .. tostring(o.name))
      or ("hover the yellow dot" .. (g.n == 1 and "" or "s"))
    return format("%s: %d %s spot%s within %d yd%s \194\183 %s", g.prof.key, g.n, g.label,
      g.n == 1 and "" or "s", far, dir and (", " .. dir) or "", hint)
  end

  -- Each tick: the soft target, then the nudge line (shown NUDGE_FOR s; a new one only while moving,
  -- every NUDGE_SCAN s, for spots not nudged in the last NUDGE_REPEAT s).
  function Live:TickNudge(out, map, px, py, now)
    pcall(self.ReadSoftTarget, self, now)
    if self.flash then self:ApplyFlash(now) end
    local quiet = inCombat() or busy() or stepTimed(self.step)
    local t = self.target
    if quiet or settings().liveNudge == false or (t and t.confirmed) then
      self.nudge = nil
      return
    end
    local cur = self.nudge
    if cur and cur.untilT > now and cur.map == map then
      out[#out + 1] = { text = cur.text, c = COLOR.mild, prio = 35 }
      return
    end
    self.nudge = nil
    if self.nudgeT and now - self.nudgeT < K.NUDGE_SCAN then return end
    self.nudgeT = now
    for k, tk in pairs(self.nudged) do if now - tk >= K.NUDGE_REPEAT then self.nudged[k] = nil end end
    local speed = DR.Speed()
    if not (speed and speed > 0) then return end
    if not zoneSize(map) then return end
    local x, y = px / 100, py / 100
    for _, g in ipairs(self:NudgeGroups(map, x, y, now)) do
      local old = (self.sideN[g.prof.key] or 0) >= K.SIDE_QUIET_N and g.n or 0 -- #366: quiet: counts as all seen

      for _, k in ipairs(g.keys) do
        local tk = self.nudged[k]
        if tk and now - tk < K.NUDGE_REPEAT then old = old + 1 end
      end
      if old * 2 < g.n then -- mostly new spots
        for _, k in ipairs(g.keys) do self.nudged[k] = now end
        self.sideN[g.prof.key] = (self.sideN[g.prof.key] or 0) + 1
        local text = self:NudgeText(g, map, x, y)
        self.nudge = { text = text, t = now, untilT = now + K.NUDGE_FOR, map = map, prof = g.prof.key, n = g.n }
        out[#out + 1] = { text = text, c = COLOR.mild, prio = 35 }
        return
      end
    end
  end

  ---------------------------------------------------------------- tracking
  -- Gathering trackings: {[prof key] = {index, active, spell, name}}; nil when the client can't say.
  function Live:TrackingState()
    local out, readable = {}, false
    local M = C_Minimap
    if M and M.GetNumTrackingTypes and M.GetTrackingInfo then
      local n = plainCall(M.GetNumTrackingTypes)
      if type(n) == "number" then
        readable = true
        for i = 1, n do
          local ok, a, _, active, _, _, sid = pcall(M.GetTrackingInfo, i)
          if ok then
            local spell, on, name
            if type(a) == "table" then spell, on, name = a.spellID, a.active, a.name
            else spell, on, name = sid, active, a end
            spell, on, name = DR.Plain(spell), DR.Plain(on), DR.Plain(name)
            for key, tr in pairs(TRACK) do
              if spell == tr.spell or name == tr.name then
                out[key] = { index = i, active = (on == true or on == 1), spell = tr.spell, name = tr.name }
              end
            end
          end
        end
      end
    end
    if not readable and type(GetTrackingTexture) == "function" then
      -- Classic: one tracking at a time, known by its icon
      readable = true
      local tex = plainCall(GetTrackingTexture)
      for key, tr in pairs(TRACK) do
        local icon = (C_Spell and C_Spell.GetSpellTexture and plainCall(C_Spell.GetSpellTexture, tr.spell))
          or plainCall(_G.GetSpellTexture, tr.spell)
        out[key] = { active = tex ~= nil and icon ~= nil and tex == icon, spell = tr.spell, name = tr.name }
      end
    end
    if not readable then return nil end
    return out
  end

  -- Live.offer for the tip row while no gathering tracking is on (out of combat, in the wild).
  function Live:TickTracking(map, now)
    self.offer = nil
    if settings().liveTrack == false or (self.trackHideT or 0) > now then return end
    if inCombat() or busy() or (IsResting and IsResting()) or (map and CITY[map]) then return end
    local want = {}
    for _, prof in ipairs(GATHER) do if self.skills[prof.key] then want[#want + 1] = prof.key end end
    if #want == 0 then return end
    if not self.trackS or not self.trackT or now - self.trackT >= K.TRACK_EVERY then
      self.trackS, self.trackT = self:TrackingState(), now
    end
    local st = self.trackS
    if not st then return end
    local pick
    for _, key in ipairs(want) do
      local e = st[key]
      if e and e.active then return end -- one is on (Classic tracks one at a time)
      if e and not pick then pick = key end
    end
    if not pick then return end
    local e = st[pick]
    local click = e.index and C_Minimap and type(C_Minimap.SetTracking) == "function"
    local other
    for _, key in ipairs(want) do if key ~= pick and st[key] then other = st[key].name end end
    local tip = { { title = e.name .. " is off" },
      format("%s shows only while %s is on: the yellow dots DingRush confirms when you hover them.",
        pick == "Mining" and "Ore on the minimap" or "Herbs on the minimap", e.name) }
    if other then tip[#tip + 1] = format("Or %s: the minimap tracks one at a time.", other) end
    tip[#tip + 1] = { gap = true }
    tip[#tip + 1] = "Spot nodes you pass without hovering: /dr gather soft on (the Interact Key soft target, about 15 yd; it changes three interact settings, /dr gather soft off puts yours back)."
    tip[#tip + 1] = click and "|cff8cbfffClick: turn it on. Right-click: not for 30 min|r"
      or "|cff8cbfffTurn it on from the minimap's tracking button. Right-click: not for 30 min|r"
    self.offer = { kind = "track", prof = pick, index = e.index, spell = e.spell, name = e.name,
      text = "Turn on " .. e.name .. (click and " - click" or ""), color = "ffd060", tip = tip }
  end

  -- A click on the tip row's offer (UI.lua): left turns the tracking on, right hides it 30 min.
  function Live:OfferClick(button)
    local o = self.offer
    if not o then return false end
    local now = GetTime()
    if button == "RightButton" then
      self.trackHideT, self.offer = now + K.TRACK_HIDE, nil
      return true
    end
    if inCombat() then DR.Print(o.text:gsub(" %- click$", "") .. " after combat") return false end
    if not (o.index and C_Minimap and type(C_Minimap.SetTracking) == "function") then return false end
    local ok = pcall(C_Minimap.SetTracking, o.index, true)
    self.trackT, self.offer = nil, nil
    return ok
  end

  DR:On("MINIMAP_UPDATE_TRACKING", function() Live.trackT = nil end)
  DR:On("PLAYER_SOFT_INTERACT_CHANGED", function()
    local ok, err = pcall(Live.ReadSoftTarget, Live, GetTime())
    if not ok then DR:Error("live soft target", err) end
  end)

  -- /dr gather [where | soft on|off | nudge on|off | sound on|off | track on|off]
  DR.commands.gather = function(rest)
    local say = DR.Print
    local s = settings()
    local what, arg = tostring(rest or ""):match("^(%S*)%s*(%S*)")
    if what == "where" then -- #90: where in this zone, your quest path, a loop
      if DR.Gather and DR.Gather.Print then DR.Gather.Print(say) else say("gather where: not loaded") end
      return
    end
    if what == "soft" and (arg == "on" or arg == "off") then
      local ok, why = Live:SetSoftTarget(arg == "on")
      if not ok then say("soft target: " .. tostring(why)) return end
      s.liveSoft = arg == "on" and true or nil
      say(arg == "on" and "soft target on: nodes within about 15 yd are confirmed as you pass (Interact Key settings changed; /dr gather soft off puts yours back)"
        or "soft target: your Interact Key settings are back")
      return
    end
    local flags = { nudge = "liveNudge", sound = "liveGatherSound", track = "liveTrack" }
    if flags[what] and (arg == "on" or arg == "off") then
      -- `arg == "off" and false or nil` is always nil (Lua and/or with a false value)
      if arg == "off" then s[flags[what]] = false else s[flags[what]] = nil end
      if what == "track" then Live.trackHideT = nil end
      say(what .. " " .. arg)
      return
    end
    local cv = getCVar("SoftTargetInteract")
    say(format("soft target: %s (SoftTargetInteract %s, arc %s)%s; nodes read %d this session%s",
      s.liveSoft == false and "off" or "on", tostring(cv), tostring(getCVar("SoftTargetInteractArc")),
      cv == "3" and "" or " - the Interact Key is off: /dr gather soft on", Live.nSoft,
      Live.softLast and (", last " .. tostring(Live.softLast.name)) or ""))
    say(format("nudge %s, sound %s, tracking tip %s; alerts this session %d",
      s.liveNudge == false and "off" or "on", s.liveGatherSound == false and "off" or "on",
      s.liveTrack == false and "off" or "on", Live.nAlerts))
    local st = Live:TrackingState()
    for key, e in pairs(st or {}) do
      if Live.skills[key] then say(format("%s: %s", e.name, e.active and "on" or "off")) end
    end
    if not st then say("tracking: the client doesn't say") end
    say("/dr gather where, soft on | off, nudge on | off, sound on | off, track on | off")
  end
end
