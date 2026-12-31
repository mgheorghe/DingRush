-- Live, part 5/13 (1/3): the named-mob radar (#88).
local _, DR = ...
local Live = DR.Live
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- the earlier parts' locals
local COLOR, settings, enabled, npcIDFromGUID = Live._.COLOR, Live._.settings, Live._.enabled, Live._.npcIDFromGUID
local mapName, inCombat, busy, dist01, qdb = Live._.mapName, Live._.inCombat, Live._.busy, Live._.dist01, Live._.qdb
local questieRate, routerOn, v2Area = Live._.questieRate, Live._.routerOn, Live._.v2Area
-- Named-mob radar (#88): rare or few-spawn NPCs of open objectives and route steps, starter droppers, client rares, vignettes, /dr radar add.
-- Seen on plates, target, mouseover, focus, vignettes (the combat log has no position): sound, chat, the "Seen:" errand, TomTom.
-- SetRaidTarget is protected on Forever (pcall can't stop the block): the skull is a click (#156).
do
  local K = { WATCH_EVERY = 10, LOOKAHEAD = 15, FEW_SPAWNS = 10, ALERT_AGAIN = 300, NAME_GUARD = 60,
    FOUND_SEC = 300, MARKER_SEC = 900, CHECK_SEC = 900, CHECK_YD = 40, LEAVE_YD = 40, ARRIVE_YD = 20,
    MOVE_YD = 30, VIG_EVERY = 2, SKULL = 8, SOUND = 8959, -- 8959: SOUNDKIT.RAID_WARNING
    COMMON_PCT = 2, -- #129: a common dropper below this QuestieDB rate (%) is no reason to skip the rare's search (ESTIMATE)
    TRIP_SEC = 120, SKULL_GAP = 10, DEATH_SEC = 130 } -- #810: the sighting's price (Radar:Pays)
  local Radar = { K = K, watch = {}, byName = {}, info = {}, alerted = {}, lastSeen = {}, nameSeen = {},
    checked = {}, nAlerts = 0, died = {} }
  Live.Radar = Radar
  local lower = string.lower
  local ELITE_CLS = { elite = true, rareelite = true, worldboss = true }
  local RARE_CLS = { rare = true, rareelite = true }
  local DOT = " \194\183 "

  local plain = DR.U.call
  local function questName(q)
    local N = DR.Nav
    if not (q and N and N.QuestName) then return nil end
    local ok, n = pcall(N.QuestName, q)
    return ok and type(n) == "string" and n or nil
  end
  local function ago(sec)
    if sec < 60 then return "just now" end
    return format("%d min ago", floor(sec / 60))
  end
  local function playerLevel() return DR.Num(UnitLevel, "player") end

  function Radar:On() return enabled() and settings().radar ~= false end

  -- "Balgaras the Foul, 34 elite: group": "group" for an elite more than 2 levels above you (or "??").
  function Radar.Label(name, level, elite, plevel)
    level = tonumber(level)
    local known = level and level > 0
    local s = format("%s, %s%s", tostring(name), known and tostring(level) or "??", elite and " elite" or "")
    if elite and (not known or (plevel and level - plevel > 2)) then s = s .. ": group" end
    return s
  end

  -- QuestieDB facts of an NPC, cached once QuestieDB is there: {id, name, level, rank, elite, rare, spawns}
  function Radar:Info(id)
    id = tonumber(id)
    if not id then return nil end
    local c = self.info[id]
    if c then return c end
    local n = 0
    local sp = qdb("NpcDB", id, "spawns")
    if type(sp) == "table" then
      for _, list in pairs(sp) do if type(list) == "table" then n = n + #list end end
    end
    local rank = tonumber(qdb("NpcDB", id, "rank")) or 0
    local name = qdb("NpcDB", id, "name")
    if type(name) ~= "string" then name = Live:NpcName(id) end
    c = { id = id, name = name, level = tonumber(qdb("NpcDB", id, "maxLevel")) or tonumber(qdb("NpcDB", id, "minLevel")),
      rank = rank, elite = rank >= 1 and rank <= 3, rare = rank >= 2 and rank <= 4, spawns = n }
    if _G.NpcDB then self.info[id] = c end
    return c
  end

  -- Is NPC id a named target, as one of n NPCs of an objective needing `need` (kill: a kill objective)?
  function Radar:Named(id, n, need, kill)
    local c = self:Info(id)
    if not (c and c.name) then return false end
    if c.rare then return true end
    n = n or 1
    -- few spawn points, for an objective of one or two (a single mob's ear, not "8 Dark Iron Ears")
    if n <= 2 and c.spawns >= 1 and c.spawns <= K.FEW_SPAWNS and (need == nil or need <= 2) then return true end
    return n == 1 and need == 1 and kill == true
  end

  local function watchAdd(watch, id, q, why)
    if watch[id] then return end
    local c = Radar:Info(id)
    if not (c and c.name) then return end
    watch[id] = { npc = id, name = c.name, lname = lower(c.name), level = c.level, elite = c.elite, q = q, why = why }
  end

  function Radar:Rebuild(now)
    self.watchT = now
    local watch, byName = {}, {}
    for q, open in pairs(Live.logOpen or {}) do
      for _, ob in ipairs(type(open) == "table" and open or {}) do
        local npcs = type(ob.npcs) == "table" and ob.npcs or {}
        local k = DR.OpenKind(ob)
        for _, id in ipairs(npcs) do -- (#1439: a credit's NPC is no mob to watch for)
          if not DR.CREDIT_TO[k] and self:Named(id, #npcs, ob.need, k == "kill") then watchAdd(watch, id, q, "quest") end
        end
      end
    end
    local r, i0 = Live.route, Live.stepIndex
    local steps = type(r) == "table" and type(r.steps) == "table" and r.steps or {}
    for i = i0 or 1, i0 and min(#steps, i0 + K.LOOKAHEAD) or 0 do
      local s = steps[i]
      if type(s) == "table" and s.type == "COMPLETE" and type(s.mobs) == "table" then
        for _, id in ipairs(s.mobs) do
          if self:Named(id, #s.mobs) then watchAdd(watch, id, s.q, "route") end
        end
      elseif type(s) == "table" and s.type == "ACCEPT" and s.q then
        local sb = qdb("QuestDB", s.q, "startedBy")
        for _, item in pairs(type(sb) == "table" and type(sb[3]) == "table" and sb[3] or {}) do
          local drops = qdb("ItemDB", item, "npcDrops")
          if type(drops) == "table" and #drops >= 1 and #drops <= 2 then
            for _, id in ipairs(drops) do watchAdd(watch, id, s.q, "starts") end
          end
        end
      end
    end
    for _, e in pairs(watch) do byName[e.lname] = e end
    local added = settings().radarNames
    for lname, name in pairs(type(added) == "table" and added or {}) do
      if type(lname) == "string" and not byName[lname] then
        byName[lname] = { name = tostring(name), lname = lname, why = "added" }
      end
    end
    self.watch, self.byName = watch, byName
  end

  -- A unit as the radar reads it, or nil (missing, a player).
  function Radar.ReadUnit(u)
    if not plain(UnitExists, u) or plain(UnitIsPlayer, u) then return nil end
    local guid = plain(UnitGUID, u)
    guid = type(guid) == "string" and guid or nil
    local name = plain(UnitName, u)
    local cls = plain(UnitClassification, u)
    return { unit = u, guid = guid, npc = npcIDFromGUID(guid), name = type(name) == "string" and name or nil,
      level = tonumber(plain(UnitLevel, u)), cls = type(cls) == "string" and cls or nil,
      dead = plain(UnitIsDead, u) and true or false, hostile = plain(UnitCanAttack, "player", u) and true or false,
      tapped = plain(UnitIsTapDenied, u) and true or false, hp = DR.Num(UnitHealth, u), hpMax = DR.Num(UnitHealthMax, u) }
  end

  -- The watch entry a sighting matches: its NPC ID, its name, else a hostile rare (or a creature vignette).
  function Radar:Match(r)
    local e = r.npc and self.watch[r.npc]
    if not e and r.name then e = self.byName[lower(r.name)] end
    if not e and r.name and r.hostile and (RARE_CLS[r.cls or ""] or r.vig) and settings().radarRares ~= false then
      e = { name = r.name, lname = lower(r.name), why = "rare", elite = r.cls == "rareelite" }
    end
    return e
  end

  -- The skull (#156: a click only). The macro of the skull button (UI.lua's DingRushRadarSkullButton): your click targets the mob by its exact name
  -- and puts the skull on it (/tm 0 first, so a skull already there isn't toggled off). /cleartarget first: when it isn't in range it misses your target.
  function Radar.SkullMacro(name)
    name = tostring(name or ""):gsub("[\r\n;]", " ")
    return format("/cleartarget\n/targetexact %s\n/tm 0\n/tm %d", name, K.SKULL)
  end
  -- The sighting the skull button is for, or nil (no sighting, the radar or the button setting is off).
  function Radar:SkullFor()
    if settings().radarSkull == false or not self:On() then return nil end
    local f = self.found
    return f and type(f.name) == "string" and f.name ~= "" and f or nil
  end

  ---------------------------------------------------------------- TomTom
  function Radar:SetMarker(f, now)
    self:ClearMarker()
    local tt = _G.TomTom
    if not (f.map and f.x and f.y) then return false end
    if not (type(tt) == "table" and type(tt.AddWaypoint) == "function") then -- #1072: no TomTom, our own pin
      if self.SetPin and self:SetPin(f) then self.marker = { pin = true, t = now, name = f.name } return true end
      return false
    end
    local ok, uid = pcall(tt.AddWaypoint, tt, f.map, f.x / 100, f.y / 100, { title = f.name .. " (seen here)",
      persistent = false, minimap = true, world = true, crazy = false, silent = true, from = "DingRush radar" })
    if ok and uid then self.marker = { uid = uid, t = now, name = f.name } return true end
    return false
  end
  function Radar:ClearMarker()
    local m, tt = self.marker, _G.TomTom
    self.marker = nil
    if self.ClearPin then self:ClearPin() end
    if m and m.uid and type(tt) == "table" and type(tt.RemoveWaypoint) == "function" then pcall(tt.RemoveWaypoint, tt, m.uid) end
  end

  ---------------------------------------------------------------- detection
  function Radar:ChatLine(f)
    local where = (f.map and f.x and f.y) and format("seen near %.1f, %.1f (%s)", f.x, f.y, mapName(f.map)) or "seen near you"
    local q = questName(f.q)
    return format("|cffff4040Radar:|r %s - %s%s", f.label, where, q and (" for " .. q) or (f.why == "rare" and " (rare)" or ""))
  end

  -- #36: does an open objective still need this mob? (q: the watch entry's quest, why: its kind). Returns
  -- needed, because. A mob of a quest whose objectives are done (or that is ready to turn in) or no quest
  -- mob at all never takes NOW; one an open objective names (or whose sources are unknown) still may.
  function Radar:Needed(q, npc, name, why)
    if why == "added" then return true, "you asked the radar to watch for it" end
    if not q then return false, "not a quest mob" end
    local qn = questName(q) or ("quest " .. tostring(q))
    local QL = _G.C_QuestLog
    if QL and type(QL.IsComplete) == "function" and plain(QL.IsComplete, q) == true then
      return false, qn .. " is complete"
    end
    -- #129: a quest not taken yet: its mob counts for nothing (a kill, a drop) until it is, except the mob that
    -- drops the item that starts it (why "starts"). In the log: the navigator says so (Nav.InLog), or Live's log scan
    -- has it.
    local N = DR.Nav
    local inLog = N and N.InLog
    if type(inLog) == "function" and not inLog(q) and type((Live.logOpen or {})[q]) ~= "table" then
      if why == "starts" then return true, "it drops the item that starts " .. qn end
      return false, qn .. " isn't accepted yet"
    end
    local open = (Live.logOpen or {})[q]
    if type(open) ~= "table" then return true, qn .. " is not in the log yet" end
    if #open == 0 then return false, "every objective of " .. qn .. " is complete" end
    local lname = name and lower(name)
    for _, ob in ipairs(open) do
      local npcs = type(ob.npcs) == "table" and ob.npcs or {}
      if #npcs == 0 and not (type(ob.names) == "table" and #ob.names > 0) then return true, "an open objective of " .. qn .. " has no known source" end
      for _, id in ipairs(npcs) do if npc and id == npc then return true, "an open objective of " .. qn .. " needs it" end end
      for _, n in ipairs(type(ob.names) == "table" and ob.names or {}) do
        if lname and lower(n) == lname then return true, "an open objective of " .. qn .. " needs it" end
      end
    end
    return false, "no open objective of " .. qn .. " needs it"
  end

  -- #810: the route's fight holds of a log quest (DR.HeldOf): the sighting waits with the route
  local FIGHT_HOLD = { deaths = true, level = true, camp = true, guard = true, risk = true, hard = true, elite = true }
  -- the route's own visit to quest q ahead: its level (nil: none given) and seconds (the step's minutes); nil when none
  local function routeVisit(q)
    local r, i0 = Live.route, Live.stepIndex
    local steps = type(r) == "table" and type(r.steps) == "table" and r.steps or {}
    for i = i0 or 1, #steps do
      local s = steps[i]
      if type(s) == "table" and s.type == "COMPLETE" and s.q == q then
        local m = tonumber(s.minutes)
        return true, tonumber(s.lvl), m and m * 60 or nil
      end
    end
    return false
  end
  -- One fight with a level ml mob at your level, as the route prices a kill (COST.MobsPD, #587): seconds, p(death) (Model x
  -- your spec's risk, in your party of n) and its death price (x your death factor and a death's seconds at p: COST.RiskSec)
  local function fight(level, ml, elite, cls, p, n)
    local M, COST = DR.Model, DR.Replan and DR.Replan.COST
    local sec, pd = M.Raw(level, ml, elite, cls)
    sec, pd = M.Party(sec, pd * DR.SpecTraits.MyRiskMul(), 0, M.PartyOf(n))
    if COST and COST.RiskSec then return sec, pd, COST.RiskSec(pd, p, level) end
    return sec, pd, pd * K.DEATH_SEC
  end

  -- #810: does sighting f pay NOW? Not while the route holds its quest (DR.DoAt, DR.HeldOf) or after a death to it at this gap;
  -- else when its fight, death price and the trip a death loses cost less extra than the route's own visit (its step, else
  -- TRIP_SEC at the mob's level) saves. planRisk off: the level gate COST.G2. -> pays, because
  function Radar:Pays(f)
    local q, level = f.q, playerLevel()
    if f.why == "added" or not q or not (level and level > 0) then return true end
    local qn = questName(q) or ("quest " .. tostring(q))
    local doAt = DR.DoAt and DR.DoAt(q)
    if doAt and doAt > level then return false, format("the route holds %s for level %d", qn, doAt) end
    local held = DR.HeldOf and DR.HeldOf(q)
    if held and FIGHT_HOLD[held] then return false, format("the route holds %s (%s)", qn, held) end
    local ml = tonumber(f.level)
    if ml and ml < 0 then ml = level + K.SKULL_GAP end
    if not (ml and ml > 0) then return true end
    local gap = ml - level
    local died = f.name and self.died[lower(f.name)]
    if died and gap >= died then
      return false, format("you died to it %d levels above you: not again until the gap closes", died)
    end
    local sit = DR.Situation and DR.Situation() or {}
    local n = tonumber(sit.size) or 1
    local PS, COST = DR.PlanSearch, DR.Replan and DR.Replan.COST
    if PS and PS.K and not PS.K.planRisk then
      if gap > ((COST and COST.G2) or 2) + (n > 1 and 1 or 0) then return false, format("%d levels above you", gap) end
      return true
    end
    local on, lvR, trip = routeVisit(q)
    lvR = max(level, (on and (lvR or level)) or ml)
    trip = trip or K.TRIP_SEC
    local _, cls = UnitClass("player")
    cls = DR.Plain(cls)
    local p = f.map and { map = f.map, x = f.x, y = f.y } or nil
    local s1, pd1, d1 = fight(level, ml, f.elite, cls, p, n)
    local s2, _, d2 = fight(lvR, ml, f.elite, cls, p, n)
    local extra = (s1 - s2) + (d1 - d2) + pd1 * trip
    if extra > trip then
      return false, format("~%d%% to die: its fight costs ~%d s more now than at level %d, the route's visit ~%d s",
        floor(pd1 * 100 + 0.5), floor(extra + 0.5), lvR, floor(trip + 0.5))
    end
    return true
  end

  -- #810: a death to a watched mob (a = DR.lastAttacker): its gap is kept, and its sighting dropped
  function Radar:Died(a)
    local RK = DR.Recorder and DR.Recorder.K
    if not (type(a) == "table" and not a.player and type(a.name) == "string")
      or GetTime() - (tonumber(a.t) or 0) > ((RK and RK.ATTACKER_RECENT) or 60) then return end
    local lname, f = lower(a.name), self.found
    local mine = f and f.name and lower(f.name) == lname
    if not (self.byName[lname] or mine) then return end
    local lv, me = tonumber(a.level), playerLevel()
    if not (lv and me and me > 0) then return end
    self.died[lname] = lv > 0 and lv - me or K.SKULL_GAP
    if mine then self:Skip(f.key) end
  end

  -- /dr why: the last alert and whether it took NOW
  function Radar:WhyLine()
    local d = self.decision
    if not d then return nil end
    return format("radar: %s seen - %s: %s", d.name, d.needed and "shown on NOW" or "not on NOW", d.because)
  end

  -- The pinned sighting with this key is dead, tapped or hurt: drop it and its marker, so the arrow goes back to the hunt.
  function Radar:Skip(key)
    local f = self.found
    if f and f.key == key then
      self.found = nil
      if self.marker and self.marker.name == f.name then self:ClearMarker() end
    end
    return false
  end

  -- A sighting r (Radar.ReadUnit, a plate of DR.Plates, or a vignette {name, npc, guid, map, x, y, vig}):
  -- the alert once per spawn (#156: no skull here, the "Seen:" title's button is a click). Returns true
  -- when it alerted.
  function Radar:Detect(r, now)
    if type(r) ~= "table" or not (r.name or r.npc) then return false end
    local key = r.guid or (r.npc and ("npc:" .. r.npc)) or ("name:" .. lower(r.name))
    if r.dead or r.tapped then return self:Skip(key) end -- #749: not a target; never alerted, never remembered
    local e = self:Match(r)
    local pinned = self.found and self.found.key == key
    if not (e or pinned) then return false end
    if r.unit and not r.hpMax then r.hp, r.hpMax = DR.Num(UnitHealth, r.unit), DR.Num(UnitHealthMax, r.unit) end
    if r.hp and r.hpMax and r.hpMax > 0 and r.hp < r.hpMax then return self:Skip(key) end -- #749: hurt, maybe tagged
    if not e then return false end
    if Live.ContestSeen then pcall(Live.ContestSeen, Live, r) end -- #161: a wanted mob of the camp: not empty
    local name = r.name or e.name
    local lname = lower(name)
    local last, lastN = self.lastSeen[key], self.nameSeen[lname]
    self.lastSeen[key], self.nameSeen[lname] = now, now
    local map, x, y = r.map, r.x, r.y
    if not (map and x and y) then map, x, y = DR.Pos() end
    if (last and now - last < K.ALERT_AGAIN) or (lastN and now - lastN < K.NAME_GUARD) then
      self:Refresh(key, map, x, y, now)
      return false
    end
    local elite
    if r.cls then elite = ELITE_CLS[r.cls] or false else elite = e.elite or false end
    local level = r.level
    if not (level and level ~= 0) then level = e.level end
    local f = { key = key, name = name, npc = r.npc or e.npc, q = e.q, why = e.why, level = level, elite = elite,
      label = Radar.Label(name, level, elite, playerLevel()), t = now, at = now }
    if map and x and y then f.map, f.x, f.y = map, x, y end
    self.alerted[key] = now
    self.nAlerts = self.nAlerts + 1
    self.last = f
    local needed, because = self:Needed(f.q, f.npc, name, f.why)
    if needed then -- #810
      local pays, why = self:Pays(f)
      if not pays then needed, because = false, why end
    end
    self.decision = { name = name, needed = needed, because = because, t = now }
    if not needed then -- #36: no NOW takeover, no marker; a plain rare keeps its sound and line, a done quest's mob a line only
      local plainRare = f.why == "rare"
      if plainRare and settings().radarSound ~= false and type(PlaySound) == "function" then
        pcall(PlaySound, type(SOUNDKIT) == "table" and tonumber(SOUNDKIT.RAID_WARNING) or K.SOUND, "Master")
      end
      DR.Print(self:ChatLine(f) .. (plainRare and "" or (" (" .. because .. ")")))
      return true
    end
    self.found = f.map and f or nil
    if settings().radarSound ~= false and type(PlaySound) == "function" then
      pcall(PlaySound, type(SOUNDKIT) == "table" and tonumber(SOUNDKIT.RAID_WARNING) or K.SOUND, "Master")
    end
    DR.Print(self:ChatLine(f))
    if self.found then self:SetMarker(f, now) end
    return true
  end

  -- Seen again: the sighting holds, and it moves with you once you're MOVE_YD from where it was.
  function Radar:Refresh(key, map, x, y, now)
    local f = self.found
    if not (f and f.key == key) then return end
    f.t = now
    if map == f.map and x and y then
      local d = dist01(map, f.x / 100, f.y / 100, x / 100, y / 100)
      if d and d > K.MOVE_YD then f.x, f.y, f.left = x, y, nil end
    end
  end

  function Radar:See(u, now)
    if not self:On() then return false end
    now = now or GetTime()
    if not self.watchT then self:Rebuild(now) end
    local r = Radar.ReadUnit(u)
    return r ~= nil and self:Detect(r, now)
  end

  function Radar:ScanVignettes(map, now)
    local V = _G.C_VignetteInfo
    if not (type(V) == "table" and type(V.GetVignettes) == "function" and type(V.GetVignetteInfo) == "function") then return end
    local ok, list = pcall(V.GetVignettes)
    if not ok or type(list) ~= "table" then return end
    for _, vg in ipairs(list) do
      local okI, info = pcall(V.GetVignetteInfo, vg)
      if okI and type(info) == "table" and not DR.Plain(info.isDead) then
        local guid = DR.Plain(info.objectGUID)
        guid = type(guid) == "string" and guid or nil
        local npc = npcIDFromGUID(guid)
        local name = DR.Plain(info.name)
        name = type(name) == "string" and name ~= "" and name or nil
        if name and (npc or not guid) then -- a creature (or unknown), not a treasure
          local x, y
          if map and type(V.GetVignettePosition) == "function" then
            local okP, pos = pcall(V.GetVignettePosition, vg, map)
            if okP and type(pos) == "table" then
              local vx, vy = pos.x, pos.y
              if vx == nil and pos.GetXY then vx, vy = pos:GetXY() end
              vx, vy = DR.Plain(vx), DR.Plain(vy)
              if type(vx) == "number" and type(vy) == "number" then x, y = vx * 100, vy * 100 end
            end
          end
          self:Detect({ guid = guid, npc = npc, name = name, hostile = npc ~= nil, vig = npc ~= nil,
            map = x and map or nil, x = x, y = y }, now)
        end
      end
    end
  end

  -- nameplate range in yards (nameplateMaxDistance, 20-60, else K.CHECK_YD): spawn points passed within it are checked
  function Radar.CheckRange()
    local fn = (C_CVar and C_CVar.GetCVar) or _G.GetCVar
    local v = tonumber(plain(fn, "nameplateMaxDistance"))
    if not v then return K.CHECK_YD end
    return max(20, min(60, v))
  end
  local function checkPoints(self, pts, map, x, y, now, range)
    for _, p in ipairs(pts) do
      local d = dist01(map, x, y, p.x / 100, p.y / 100)
      if d and d <= range then self.checked[p.key] = now end
    end
  end

  -- Each Live tick: the watch list, plates and units, vignettes, the sighting's end, the spawn points passed.
  function Radar:Tick(map, px, py, now)
    if not self:On() then
      if self.found then self.found = nil end
      return
    end
    if not self.watchT or now - self.watchT >= K.WATCH_EVERY then self:Rebuild(now) end
    if next(self.watch) and DR.PlatesOn() == false then Live:PlatesHint() end
    -- what NAME_PLATE_UNIT_ADDED read as a secret in combat
    self:See("target", now)
    self:See("focus", now)
    for _, p in ipairs(Live.PlatesNow()) do -- #182: once a tick, none to read when the game lists none
      if not p.player then
        p.cls = plain(UnitClassification, p.unit)
        self:Detect(p, now)
      end
    end
    if not self.vigT or now - self.vigT >= K.VIG_EVERY then
      self.vigT = now
      self:ScanVignettes(map, now)
    end
    local f, lk = self.found, Live.lastKill
    if f then
      local d = map == f.map and px and py and dist01(map, px / 100, py / 100, f.x / 100, f.y / 100) or nil
      if d and d > K.LEAVE_YD then f.left = true end
      if now - f.t > K.FOUND_SEC or (f.left and d and d <= K.ARRIVE_YD and (self.lastSeen[f.key] or 0) < now)
        or (lk and lk.name == f.name and lk.t >= f.at) then
        self.found = nil
      end
    end
    local m = self.marker
    if m and (now - m.t > K.MARKER_SEC or (lk and lk.name == m.name and lk.t >= m.t)) then self:ClearMarker() end
    -- spawn points you pass within nameplate range without a sighting are checked
    if map and px and py then
      local range = Radar.CheckRange()
      for id, e in pairs(self.watch) do
        if not (self.found and self.found.npc == id) and e.why ~= "added" then
          checkPoints(self, Live:HuntPoints({ key = "radar:" .. id, npcs = { id } }, map), map, px / 100, py / 100, now, range)
        end
      end
    end
  end

  ---------------------------------------------------------------- arrow
  function Radar:TipLines(f, now)
    local lv = tonumber(f.level)
    local t = { { title = f.name } }
    t[#t + 1] = { "Level", format("%s%s", (lv and lv > 0) and tostring(lv) or "??", f.elite and " elite" or "") }
    if f.label:find(": group$") then t[#t + 1] = { "Difficulty", "group: elite, more than 2 levels above you" } end
    local q = questName(f.q)
    if q then t[#t + 1] = { "Quest", q } end
    if f.search then
      t[#t + 1] = { note = "The arrow walks its spawn points, nearest first. A point counts as checked once you pass within nameplate range and it isn't there." }
      t[#t + 1] = { note = "When it shows up: a sound, a chat line, the arrow to where you saw it, and a skull button on the title." }
    else
      t[#t + 1] = { "Seen", format("%s, near %.1f, %.1f", ago((now or GetTime()) - f.t), f.x, f.y) }
      t[#t + 1] = { note = "The arrow points where you were when it showed up: its own position can't be read." }
      if settings().radarSkull ~= false then
        t[#t + 1] = { note = "The skull at the title's end: click it to target it and put the skull on it (when it's in range). The game lets only your click mark a mob." }
      end
    end
    return t
  end

  -- The sighting's errand while it holds, over the town stop, errands and the hunt. It points where you stood when the
  -- mob showed up (a unit's own position isn't readable; a vignette's is).
  function Radar:Waypoint(map, now)
    local f = self:On() and self.found
    if not (f and f.map == map) then return nil end
    if not self:Needed(f.q, f.npc, f.name, f.why) then return nil end -- #36: its objective got done since
    if not self:Pays(f) then return nil end -- #810: a hold, a death or a level since
    now = now or GetTime()
    return { map = f.map, x = f.x, y = f.y, prio = 61, kind = "hunt", key = "radar:" .. f.key, q = f.q,
      title = "Seen: " .. f.name, head = "Seen: " .. f.name,
      act = format("%s%sseen near here %s", f.label, DOT, ago(now - f.t)), actTip = self:TipLines(f, now) }
  end

  -- #129: objective ob's sources on map: named (Radar:Named) and common ones worth hunting: a kill objective's
  -- other NPCs, an item's other droppers with an unknown or >= K.COMMON_PCT QuestieDB rate (an ESTIMATE: stray
  -- sub-percent droppers listed next to the real one don't count). Returns named, common (NPC ID lists).
  function Radar:Split(ob, map)
    local k = DR.OpenKind(ob)
    local kill = k == "kill"
    local item = tonumber(ob.item)
    local named, common, others = {}, {}, {}
    if DR.CREDIT_TO[k] then return named, common end -- #1439: a credit's NPC is not searched for
    for _, id in ipairs(ob.npcs) do
      if self:Named(id, #ob.npcs, ob.need, kill) then named[#named + 1] = id else others[#others + 1] = id end
    end
    if #named == 0 then return named, common end -- (the usual hunt: nothing more to look up)
    for _, id in ipairs(others) do
      local pct = (not kill) and item and questieRate(item, id) or nil
      if (pct == nil or pct >= K.COMMON_PCT)
        and #Live:HuntPoints({ key = "src:" .. tostring(id), npcs = { id } }, map) > 0 then common[#common + 1] = id end
    end
    return named, common
  end

  -- Live:TickHunt: an objective whose NPCs are watched walks their spawn points, nearest not checked first.
  -- #129: only when no common mob here drops it too: then nil, common, named (TickHunt hunts the common ones and
  -- says the named one is "if you see it"; the watch list keeps alerting on it).
  function Radar:Search(ob, map, px, py, now, q)
    if not (self:On() and type(ob) == "table" and type(ob.npcs) == "table" and map and px and py) then return nil end
    local named, common = self:Split(ob, map)
    if #named == 0 then return nil end
    if #common > 0 then return nil, common, named end
    local f = self.found
    for _, id in ipairs(named) do
      if f and f.map == map and f.npc == id then return nil end -- seen: its own errand has the arrow
    end
    table.sort(named)
    local pts = Live:HuntPoints({ key = "radar:" .. table.concat(named, ","), npcs = named }, map)
    if #pts == 0 then return nil end
    local x, y = px / 100, py / 100
    checkPoints(self, pts, map, x, y, now, Radar.CheckRange())
    local held = self.search
    local function pick()
      local best, bestD, hold
      for _, p in ipairs(pts) do
        local c = self.checked[p.key]
        local d = dist01(map, x, y, p.x / 100, p.y / 100)
        if d and not (c and now - c < K.CHECK_SEC) then
          if held and held.key == p.key then hold = p end
          if not bestD or d < bestD then best, bestD = p, d end
        end
      end
      return hold or best
    end
    local p = pick()
    if not p then
      -- all checked: start over, nearest first (the ones in range now stay checked)
      for _, pt in ipairs(pts) do
        local c = self.checked[pt.key]
        if c and c < now then self.checked[pt.key] = nil end
      end
      held = nil
      p = pick()
    end
    if not p then self.search = nil return nil end
    self.search = { key = p.key }
    local c = self:Info(p.npc) or {}
    local name = c.name or "named mob"
    local s = { name = name, level = c.level, elite = c.elite, q = q, search = true,
      label = Radar.Label(name, c.level, c.elite, playerLevel()) }
    return { map = map, x = p.x, y = p.y, prio = 55, kind = "hunt", key = "hunt:radar:" .. p.key, q = q,
      title = "Find: " .. name, head = "Find: " .. name,
      act = s.label .. DOT .. "next spawn point, nearest first", actTip = self:TipLines(s, now) }
  end

  ---------------------------------------------------------------- events and /dr radar
  local function seeUnit(u)
    return function()
      if Radar:On() then Radar:See(u, GetTime()) end
    end
  end
  DR:On("NAME_PLATE_UNIT_ADDED", function(_, unit)
    unit = DR.Plain(unit)
    if type(unit) == "string" and Radar:On() then Radar:See(unit, GetTime()) end
  end)
  DR:On("PLAYER_TARGET_CHANGED", seeUnit("target"))
  DR:On("UPDATE_MOUSEOVER_UNIT", seeUnit("mouseover"))
  DR:On("PLAYER_FOCUS_CHANGED", seeUnit("focus"))
  DR:On("PLAYER_DEAD", function() Radar:Died(DR.lastAttacker) end) -- #810
  DR:On("VIGNETTE_MINIMAP_UPDATED", function() Radar.vigT = nil end)
  DR:On("VIGNETTES_UPDATED", function() Radar.vigT = nil end)

  -- /dr radar [on | off | add <name> | remove <name> | sound | skull | rares on | off]
  DR.commands.radar = function(rest)
    local say = DR.Print
    local s = DingRushDB.settings
    local what, arg = tostring(rest or ""):match("^(%S*)%s*(.-)%s*$")
    what = lower(what or "")
    if what == "on" or what == "off" then
      if what == "off" then s.radar = false else s.radar = nil end -- (not "x and false or nil": always nil)
      if what == "off" then Radar.found = nil; Radar:ClearMarker() end
      say("radar " .. what)
      return
    end
    if what == "add" or what == "remove" then
      local name = arg ~= "" and arg or nil
      if not name and plain(UnitExists, "target") then
        local n = plain(UnitName, "target")
        name = type(n) == "string" and n or nil
      end
      if not name then say("usage: /dr radar " .. what .. " <name> (or target the mob)") return end
      s.radarNames = type(s.radarNames) == "table" and s.radarNames or {}
      if what == "add" then
        s.radarNames[lower(name)] = name
        say("radar: watching for " .. name)
      else
        s.radarNames[lower(name)] = nil
        say("radar: no longer watching for " .. name)
      end
      Radar:Rebuild(GetTime())
      return
    end
    local flags = { sound = "radarSound", skull = "radarSkull", rares = "radarRares" }
    if flags[what] and (arg == "on" or arg == "off") then
      if arg == "off" then s[flags[what]] = false else s[flags[what]] = nil end
      say("radar " .. what .. " " .. arg .. (what == "skull" and " (the click-to-mark button on a sighting)" or ""))
      if what == "skull" and DR.UI and DR.UI.Refresh then pcall(DR.UI.Refresh, DR.UI) end
      return
    end
    Radar:Rebuild(GetTime())
    local function onOff(v) return v == false and "off" or "on" end
    say(format("radar %s; sound %s, skull button %s, rares %s", Radar:On() and "on" or "off", onOff(s.radarSound),
      onOff(s.radarSkull), onOff(s.radarRares)))
    local names = {}
    for _, e in pairs(Radar.byName) do names[#names + 1] = e.name .. (e.why == "added" and " (added)" or "") end
    table.sort(names)
    say(#names > 0 and ("watching for: " .. table.concat(names, ", ")) or "watching for: no named quest targets right now")
    if Radar.last then say("last: " .. Radar:ChatLine(Radar.last)) end
    say("/dr radar on | off, add <name>, remove <name>, sound | skull | rares on | off")
  end
end
