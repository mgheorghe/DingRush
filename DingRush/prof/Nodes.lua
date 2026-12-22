-- Live, part 2/13 (1/2): node confirmation, empty-spot learning, gathering nodes.
local _, DR = ...
local Live = DR.Live
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- the earlier parts' locals
local REQ, NODE_ITEM, GATHER, CITY, COLOR = Live._.REQ, Live._.NODE_ITEM, Live._.GATHER, Live._.CITY, Live._.COLOR
local okv, settings, enabled, saved = Live._.okv, Live._.settings, Live._.enabled, Live._.saved
local inCombat, busy, zoneSize, dist01 = Live._.inCombat, Live._.busy, Live._.zoneSize, Live._.dist01
local colour, nodeCache, GM, nodeName = Live._.colour, Live._.nodeCache, Live._.GM, Live._.nodeName
local stepTimed = Live._.stepTimed
-- Node confirmation and empty-spot learning: the node data holds every spot a node ever spawned (most are empty now) and minimap blips can't be read.
-- A node is "confirmed" when its name shows in a tooltip (the blip under the cursor, or the node itself); only a confirmed node takes the arrow.
-- Spots you walk up to and don't gather from are marked empty (counted, so they rank lower).
local K = {
  CONFIRM_SEC = 300,
  CONFIRM_MINIMAP_YD = 40,
  CONFIRM_WORLD_YD = 80,
  EMPTY_YD = 15,  -- this close to a spot and nothing gathered in EMPTY_WAIT: empty
  EMPTY_CLOSE_YD = 8,  -- ... counted in DingRushLog.live.empty only from this close (or the target)
  EMPTY_WAIT = 30,
  EMPTY_SEC = 600,
  HINT_FOR = 8,  -- s a spot's hint shows, once per spot
  SIDE_QUIET_N = 3,  -- #366: hints and nudges per profession shown with no gather after them; then quiet (until a gather)
  MINED_YD = 30,  -- after a gather, every spot this close is done ...
  MINED_SEC = 600,  -- ... for 10 min (the estimated minimap point may sit 10+ yd off the real node)
  CONFIRMED_VISITED_YD = 12,  -- a confirmed (estimated) point counts as reached from this close
  SOFT_EVERY = 0.5,  -- #261: s: the Interact Key soft target is read at most this often
  SOFT_YD = 40,  -- yd: a node under the soft target confirms a spot this close
  SOFT_AGAIN = 60,  -- s: each object once per this long
  NUDGE_YD = 90,  -- yd: the nudge tips skill-up spots within this
  NUDGE_SCAN = 2,  -- s: the nudge scan runs this often
  NUDGE_FOR = 20,  -- s: a nudge line shows this long
  NUDGE_REPEAT = 86400,  -- s: a spot cluster is nudged once per stay (#668)
  ALERT_YD = 100,  -- yd: a confirmed rare or orange node this close alerts (and keeps the arrow)
  ALERT_SEC = 900,  -- s: an alerted node keeps the arrow this long
  FLASH_WAIT = 20,  -- s: a row not shown yet is tried again for this long
  FLASH_BLINKS = 8,  -- the row blinks this many times
  FLASH_STEP = 0.35,  -- s between blinks
  TRACK_EVERY = 5,  -- s: the tracking state is read this often
  TRACK_HIDE = 1800,  -- s: the track offer hides this long
}
Live.NodesK = K
local TOOLTIP_THROTTLE = 0.2
-- minimap view radius in yards by zoom (Classic), when C_Minimap.GetViewRadius is missing
local MINIMAP_RADIUS = {
  outdoor = { [0] = 233.33, 200, 166.67, 133.33, 100, 66.67 },
  indoor = { [0] = 150, 120, 90, 60, 40, 25 },
}
local GATHER_SPELL = {
  [2575] = "Mining", [2576] = "Mining", [3564] = "Mining", [10248] = "Mining",
  [2366] = "Herb Gathering", [2368] = "Herb Gathering", [3570] = "Herb Gathering", [11993] = "Herb Gathering",
}
local GATHER_SPELL_NAME = { Mining = "Mining", ["Herb Gathering"] = "Herb Gathering" }
local SKILL_GM = { Mining = "Mining", Herbalism = "Herb Gathering" }
-- stone from veins (Rough, Coarse, Heavy, Solid, Dense)
local STONE = { [2835] = true, [2836] = true, [2838] = true, [7912] = true, [12365] = true }
Live.minedSpots = {}       -- {map, x, y, t}: where you gathered recently

Live.confirmed = {}  -- node key -> GetTime() until which it is confirmed
Live.pending = {}    -- node key -> {t, map, x, y, close, target}: came within EMPTY_YD, waiting for a gather
Live.adhoc = {}      -- gm type -> map -> coord -> nodeID: confirmed blips GatherMate2 doesn't have
-- #69: rare veins that spawn on the common type's node points. GatherMate2 records a spot under the type it
-- saw there, mostly the common one, so a map with Tin spots has Silver too: common id -> {rare ids}.
-- Herbalism has no such pairs in Classic.
Live.RARE_WITH = {
  Mining = { [202] = { 204 }, [203] = { 205, 206 }, [206] = { 208 } }, -- Tin: Silver; Iron: Gold, Mithril; Mithril: Truesilver
  ["Herb Gathering"] = {},
}
Live.rareAt = {}     -- node key -> {id = rare node id, t = until}: a rare vein seen on a common type's spot
Live.nConfirms, Live.nEmpty = 0, 0

local function encode(x, y) -- GatherMate2:EncodeLoc
  return floor(min(x, 0.9999) * 10000 + 0.5) * 1000000 + floor(min(y, 0.9999) * 10000 + 0.5) * 100
end

-- the game's own name where NODE_NAME has a short one (without GatherMate2 nothing else knows it)
local FULL_NAME = { [207] = "ooze covered mithril deposit", [209] = "ooze covered silver vein", [210] = "ooze covered gold vein",
  [211] = "ooze covered truesilver deposit", [212] = "ooze covered rich thorium vein", [213] = "ooze covered thorium vein",
  [218] = "lesser bloodstone deposit", [219] = "incendicite mineral vein", [220] = "indurium mineral vein" }
local nameIndex, nameIndexGM -- lower-case node name -> {prof, id}
local function nodeByName(name)
  local gm = GM()
  if not nameIndex or (gm and not nameIndexGM) then
    nameIndex, nameIndexGM = {}, gm and true
    for _, prof in ipairs(GATHER) do
      local reqs = REQ[prof.gm]
      local ids = gm and gm.nodeIDs and gm.nodeIDs[prof.gm] -- localized names and variants -> id
      if type(ids) == "table" then
        for n, id in pairs(ids) do
          if type(n) == "string" and reqs[id] then nameIndex[n:lower()] = { prof = prof, id = id } end
        end
      end
      for id in pairs(reqs) do
        local n = nodeName(gm, prof, id):lower()
        if not nameIndex[n] then nameIndex[n] = { prof = prof, id = id } end
        local full = FULL_NAME[id]
        if full and not nameIndex[full] then nameIndex[full] = { prof = prof, id = id } end
      end
    end
  end
  return nameIndex[name:lower()]
end

local function plainLines(text, into)
  if not okv(text) or type(text) ~= "string" then return end
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|n", "\n")
  for raw in (text .. "\n"):gmatch("(.-)\n") do
    local part = raw:gsub("^%s+", ""):gsub("%s+$", "")
    if part ~= "" then into[#into + 1] = part end
  end
end

-- Node names in a tooltip, for gathering professions you have.
function Live:TooltipNodes(tt, data)
  local lines = {}
  if type(data) == "table" and type(data.lines) == "table" then
    for _, l in ipairs(data.lines) do if type(l) == "table" then plainLines(l.leftText, lines) end end
  end
  if #lines == 0 and tt and tt.NumLines and tt.GetName then
    local name = tt:GetName()
    for i = 1, tt:NumLines() or 0 do
      local fs = name and _G[name .. "TextLeft" .. i]
      if fs and fs.GetText then plainLines(fs:GetText(), lines) end
    end
  end
  local hits, seen = {}, {}
  for _, l in ipairs(lines) do
    local h = nodeByName(l)
    if h and self.skills[h.prof.key] and not seen[h.id] then
      seen[h.id] = true
      hits[#hits + 1] = h
    end
  end
  return hits
end

-- Where the cursor is on the minimap, as map, x, y (0-1) on the player's map.
function Live:CursorOnMinimap()
  local mm = _G.Minimap
  if not (mm and mm.GetCenter and GetCursorPosition) then return nil end
  local map, px, py = DR.Pos()
  if not (map and px) then return nil end
  local w, h = zoneSize(map)
  if not w then return nil end
  local radius
  if C_Minimap and C_Minimap.GetViewRadius then
    local ok, r = pcall(C_Minimap.GetViewRadius)
    if ok and okv(r) and type(r) == "number" and r > 0 then radius = r end
  end
  if not radius then
    local zoom = mm.GetZoom and mm:GetZoom() or 0
    local t = (IsIndoors and IsIndoors()) and MINIMAP_RADIUS.indoor or MINIMAP_RADIUS.outdoor
    radius = t[zoom] or t[0]
  end
  local cx, cy = GetCursorPosition()
  local scale = mm:GetEffectiveScale()
  local mx, my = mm:GetCenter()
  local hw, hh = (mm:GetWidth() or 0) / 2, (mm:GetHeight() or 0) / 2
  if not (cx and cy and mx and my and scale and scale > 0 and hw > 0 and hh > 0) then return nil end
  -- cursor offset from the minimap centre, in yards (right, up)
  local sx, sy = (cx / scale - mx) * radius / hw, (cy / scale - my) * radius / hh
  local rotate
  if C_CVar and C_CVar.GetCVarBool then rotate = C_CVar.GetCVarBool("rotateMinimap")
  elseif GetCVar then rotate = GetCVar("rotateMinimap") == "1" end
  local f = 0
  if rotate and GetPlayerFacing then
    local v = GetPlayerFacing()
    if okv(v) and type(v) == "number" then f = v end
  end
  -- undo the rotation (screen = R(facing) applied to east/north yards)
  local cs, sn = math.cos(f), math.sin(f)
  local dx, dy = sx * cs - sy * sn, sx * sn + sy * cs
  return map, px / 100 + dx / w, py / 100 - dy / h
end

-- Confirm the nearest node of this type within maxYd of x, y; or add an ad-hoc node there.
function Live:Confirm(prof, id, map, x, y, maxYd, adhocOk)
  if self:NearMined(map, x, y, GetTime()) then return nil end
  local c = self:Nodes(prof, map)
  local bestKey, bestD
  for i = 1, c.n do
    if c.id[i] == id then
      local d = dist01(map, x, y, c.x[i], c.y[i])
      if d and d <= maxYd and (not bestD or d < bestD) then bestKey, bestD = map .. ":" .. c.key[i], d end
    end
  end
  if not bestKey then
    -- #69: a rare vein (Silver) on a spot the map has as its common type (Tin): that spot, as the rare type
    local parents
    for common, rares in pairs(Live.RARE_WITH[prof.gm] or {}) do
      for _, r in ipairs(rares) do
        if r == id then parents = parents or {} parents[common] = true end
      end
    end
    if parents then
      for i = 1, c.n do
        if parents[c.id[i]] then
          local d = dist01(map, x, y, c.x[i], c.y[i])
          if d and d <= maxYd and (not bestD or d < bestD) then bestKey, bestD = map .. ":" .. c.key[i], d end
        end
      end
      if bestKey then self.rareAt[bestKey] = { id = id, t = GetTime() + 3 * K.CONFIRM_SEC } end
    end
  end
  if not bestKey and adhocOk and x > 0 and x < 1 and y > 0 and y < 1 then
    local coord = encode(x, y)
    local ad = self.adhoc[prof.gm] or {}
    self.adhoc[prof.gm] = ad
    ad[map] = ad[map] or {}
    ad[map][coord] = id
    nodeCache[prof.gm .. map] = nil
    bestKey = map .. ":" .. coord
  end
  if bestKey then
    local now = GetTime()
    if not ((self.confirmed[bestKey] or 0) > now) then self.nConfirms = self.nConfirms + 1 end
    self.confirmed[bestKey] = now + K.CONFIRM_SEC
    self.visited[bestKey] = nil -- it's there now: not empty, not depleted
    self.pending[bestKey] = nil
    -- #85: a rare vein or an orange node close by: a sound (once per node), the row flashes
    if self.RareAlert then
      local okA, errA = pcall(self.RareAlert, self, prof, id, map, x, y, bestKey)
      if not okA then DR:Error("live rare alert", errA) end
    end
  end
  return bestKey
end

function Live:OnMinimapTooltip(tt, data)
  local now = GetTime()
  local hits = self:TooltipNodes(tt, data)
  if #hits == 0 then return end
  pcall(self.AnnotateNodeTooltip, self, tt, hits) -- #55: skill-up band
  if self.mmT and now - self.mmT < TOOLTIP_THROTTLE then return end
  self.mmT = now
  local map, x, y = self:CursorOnMinimap()
  if not map then return end
  for _, h in ipairs(hits) do self:Confirm(h.prof, h.id, map, x, y, K.CONFIRM_MINIMAP_YD, true) end
end

function Live:OnWorldTooltip(tt, data)
  if tt and tt.GetUnit then
    local _, unit = tt:GetUnit()
    if unit then return end
  end
  local hits = self:TooltipNodes(tt, data)
  if #hits == 0 then return end
  pcall(self.AnnotateNodeTooltip, self, tt, hits) -- #55: skill-up band
  local map, px, py = DR.Pos()
  if not (map and px) then return end
  for _, h in ipairs(hits) do self:Confirm(h.prof, h.id, map, px / 100, py / 100, K.CONFIRM_WORLD_YD, false) end
end

-- #55: GatherMate2's own pins (on the minimap or named GatherMate...): the band line only.
function Live:OnPinTooltip(tt, owner)
  local parent = owner and owner.GetParent and owner:GetParent()
  local name = owner and owner.GetName and owner:GetName()
  if parent ~= _G.Minimap and not (type(name) == "string" and name:find("^GatherMate")) then return end
  local hits = self:TooltipNodes(tt)
  if #hits > 0 then pcall(self.AnnotateNodeTooltip, self, tt, hits) end
end

function Live:HookTooltips()
  if self.hooked or not GameTooltip then return end
  self.hooked = true
  local hooks = {}
  local TDP = _G.TooltipDataProcessor
  local types = Enum and Enum.TooltipDataType
  local mmHooked = false
  if TDP and TDP.AddTooltipPostCall and types then
    if types.MinimapMouseover then
      TDP.AddTooltipPostCall(types.MinimapMouseover, DR.Safe("live minimap tooltip", function(tt, data)
        if tt == GameTooltip then Live:OnMinimapTooltip(tt, data) end
      end))
      mmHooked = true
      hooks[#hooks + 1] = "TooltipDataProcessor.MinimapMouseover"
    end
    if types.Object then
      TDP.AddTooltipPostCall(types.Object, DR.Safe("live object tooltip", function(tt, data)
        if tt == GameTooltip then Live:OnWorldTooltip(tt, data) end
      end))
      hooks[#hooks + 1] = "TooltipDataProcessor.Object"
    end
  end
  if GameTooltip.HookScript then
    -- clients without the data processor, and world tooltips that don't go through it
    GameTooltip:HookScript("OnShow", DR.Safe("live tooltip", function(tt)
      local owner = tt.GetOwner and tt:GetOwner()
      if owner == _G.Minimap then Live:OnMinimapTooltip(tt)
      elseif owner == nil or owner == UIParent then Live:OnWorldTooltip(tt)
      else Live:OnPinTooltip(tt, owner) end
    end))
    hooks[#hooks + 1] = "GameTooltip OnShow"
  end
  if hooksecurefunc and not mmHooked then
    -- the minimap rewrites its tooltip text while the cursor moves over blips
    hooksecurefunc(GameTooltip, "SetText", DR.Safe("live tooltip text", function(tt)
      if tt.GetOwner and tt:GetOwner() == _G.Minimap then Live:OnMinimapTooltip(tt) end
    end))
    hooks[#hooks + 1] = "GameTooltip:SetText"
  end
  self.status.hooks = table.concat(hooks, ", ")
end

-- Within MINED_SEC of a gather, MINED_YD around it?
function Live:NearMined(map, x, y, now)
  for _, m in ipairs(self.minedSpots) do
    if m.map == map and now - m.t < K.MINED_SEC then
      local d = dist01(map, x, y, m.x, m.y)
      if d and d <= K.MINED_YD then return true end
    end
  end
  return false
end

-- You gathered something (cast, loot or skill-up): the node you stood at is done. Every spot of
-- that profession within MINED_YD is marked (GatherMate, confirmed and ad-hoc keys alike), and
-- the arrow leaves it on this same tick. gmType: "Mining" / "Herb Gathering", or nil for both.
function Live:Gathered(gmType)
  local now = GetTime()
  if self.gatherT and now - self.gatherT < 5 then return end -- the cast, the loot and the skill-up of one node
  self.gatherT = now
  self.sideN = {} -- #366: a gather: the side tips are worth showing again
  local map, px, py = DR.Pos()
  if not (map and px) then return end
  local x, y = px / 100, py / 100
  local spots = self.minedSpots
  for k = #spots, 1, -1 do if now - spots[k].t >= K.MINED_SEC then table.remove(spots, k) end end
  spots[#spots + 1] = { map = map, x = x, y = y, t = now }
  local bestKey, bestD
  for _, prof in ipairs(GATHER) do
    if self.skills[prof.key] and (not gmType or gmType == prof.gm) then
      local c = self:Nodes(prof, map)
      for i = 1, c.n do
        local d = dist01(map, x, y, c.x[i], c.y[i])
        if d and d <= K.MINED_YD then
          local key = map .. ":" .. c.key[i]
          self.visited[key] = now + K.MINED_SEC
          self.confirmed[key] = nil
          self.pending[key] = nil
          if not bestD or d < bestD then bestKey, bestD = key, d end
        end
      end
    end
  end
  for key, p in pairs(self.pending) do
    local d = p.map == map and dist01(map, x, y, p.x, p.y)
    if d and d <= K.MINED_YD then self.pending[key] = nil end
  end
  if bestKey then
    local lg = saved()
    if lg then lg.mined[bestKey] = (lg.mined[bestKey] or 0) + 1 end
    if DR.ProfMode and DR.ProfMode.Card then DR.ProfMode.Card.Gathered(gmType) end -- #827: the mode's session count
  end
  -- side time: the cast, and the detour when it was the node the arrow offered
  local o = self.target and self.target.offer
  local V = DR.Value
  if o then V.SideNote(o.work + o.detour, now)
  else V.SideNote(V.OFFER.WORK[gmType == "Mining" and "Mining" or "Herbalism"], now) end
  -- off the node now: the next node, the hunt or the step
  self.target = nil
  if self.wp and self.wp.kind == "gather" then self.wp = nil end
  self:Tick()
end

-- Spots you came near and didn't gather from within EMPTY_WAIT become empty for EMPTY_SEC.
function Live:SettlePending(now)
  if inCombat() then
    for _, p in pairs(self.pending) do p.t = p.t + 1 end -- fighting: the clock stops
    return
  end
  local lg = saved()
  for key, p in pairs(self.pending) do
    if now - p.t >= K.EMPTY_WAIT then
      self.pending[key] = nil
      self.visited[key] = now + K.EMPTY_SEC
      local wasConfirmed = (self.confirmed[key] or 0) > now
      self.confirmed[key] = nil
      -- a confirmed node you walked past was there: you passed on it, it wasn't empty
      if not wasConfirmed and (p.close or p.target) and lg then
        lg.empty[key] = (lg.empty[key] or 0) + 1
        self.nEmpty = self.nEmpty + 1
      end
    end
  end
  for key, t in pairs(self.confirmed) do if t <= now then self.confirmed[key] = nil end end
  for key, r in pairs(self.rareAt) do if r.t <= now then self.rareAt[key] = nil end end
end

Live.SKIN_SPELL = { [8613] = true, [8617] = true, [8618] = true, [10768] = true } -- a skin is side time
DR:On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if unit ~= "player" or not okv(spellID) then return end
  if Live.SKIN_SPELL[spellID] then
    if DR.ProfMode and DR.ProfMode.Card then DR.ProfMode.Card.Gathered("Skinning") end -- #827: a skin, not a beast reached
    DR.Value.SideNote(DR.Value.OFFER.WORK.Skinning) return
  end
  local hit = GATHER_SPELL[spellID]
  if not hit then
    local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID)
      or GetSpellInfo and GetSpellInfo(spellID)
    hit = okv(name) and GATHER_SPELL_NAME[name]
  end
  if hit then Live:Gathered(hit) end
end)

-- Feature: gathering nodes
function Live:TickGather(out, map, px, py, now)
  local gm = GM()
  if not (gm or _G.GatherMateData2MineDB or DR.NodeData) then self.status.gather = "no node spots loaded" return end
  if not zoneSize(map) then self.status.gather = "no zone size for map " .. tostring(map) return end
  self.status.gather = "ok"
  local x, y = px / 100, py / 100
  local s = self.step
  local sx, sy, dStep
  if s and s.map == map and s.x and s.y then
    sx, sy = s.x / 100, s.y / 100
    dStep = dist01(map, x, y, sx, sy)
  end
  local quiet = inCombat() or busy() or stepTimed(s)
  local lg = saved()
  local empty, mined = lg and lg.empty or {}, lg and lg.mined or {}
  local best, bestD
  local cur = self.target
  self:SettlePending(now)
  -- each node in reach is an offer priced in seconds saved (Value.Offer: the skill point at its chance and the ore
  -- or herbs against the cast and the detour at the plan's rate); the nodes that pay are ranked
  local V = DR.Value
  local level = DR.U.level()
  local mounted = IsMounted and DR.Plain(IsMounted()) and true or false
  local lam = DR.Plan.XPRate(level, "side") -- (#262: 1 / the bid with xpSide; off: the live line's rate)
  local loots, no = {}, nil -- no: the declined offer nearest to paying (/dr why)

  for _, prof in ipairs(GATHER) do
    local sk = self.skills[prof.key]
    if sk and sk.rank then
      local rank = sk.rank
      local reqs = REQ[prof.gm]
      local gate = self.gates[prof.key]
      local gateOn = gate and gate.gap > 0 and gate.gap <= Live.CoreK.GATE_MAX_GAP and (not sk.max or gate.req <= sk.max)
      local atCap = sk.max and sk.max > 0 and rank >= sk.max
      -- the point's worth here (a skill gate coming up binds it: the zones ahead need it, design 1.4)
      local pctx = { mounted = mounted, binding = gateOn and true or nil }
      local point, pinfo = V.Point(prof.key, rank, level, pctx)
      local search = Live.CoreK.GATHER_SEARCH
      local c = self:Nodes(prof, map)
      local rares = next(self.rareAt) ~= nil
      for i = 1, c.n do
        local id = c.id[i]
        if rares then -- #69: a rare vein seen on this spot is what's there (its requirement, its name)
          local ra = self.rareAt[map .. ":" .. c.key[i]]
          if ra and ra.t > now then id = ra.id end
        end
        local req = reqs[id]
        if req then
          local key = map .. ":" .. c.key[i]
          local d = dist01(map, x, y, c.x[i], c.y[i])
          local skip = (self.visited[key] or 0) > now
          if not skip and #self.minedSpots > 0 and self:NearMined(map, c.x[i], c.y[i], now) then skip = true end
          -- empty-spot learning: you are at the spot; did you gather? (SettlePending decides)
          if d and d <= K.EMPTY_YD and not skip and not quiet then
            local p = self.pending[key]
            if not p then
              p = { t = now, map = map, x = c.x[i], y = c.y[i] }
              self.pending[key] = p
            end
            if d <= K.EMPTY_CLOSE_YD then p.close = true end
            if cur and cur.key == key then p.target = true end
          end
          local confirmed = (self.confirmed[key] or 0) > now
          if confirmed and d and d <= K.CONFIRMED_VISITED_YD then
            -- you're at it (the point is estimated from the minimap): the arrow's job is done
            self.visited[key] = now + Live.CoreK.VISITED_SEC
            self.confirmed[key] = nil
            confirmed, skip = false, true
          end
          -- an unconfirmed spot you've walked up to is settled by what you see there
          local p = self.pending[key]
          if not confirmed and p and p.close then skip = true end
          if req <= rank and d and d <= search and not skip then
            local col = colour(rank, req)
            local why
            if atCap then col = "gray" end -- no skill-ups past the rank cap
            if col == "orange" or col == "yellow" then why = "skill-up"
            elseif col == "green" then why = "skill-up chance" end -- #55: never a grey node
            if why then
              local extra = d
              if dStep then extra = max(0, d + dist01(map, c.x[i], c.y[i], sx, sy) - dStep) end
              local loot = loots[id]
              if not loot then loot = V.Loot(prof.key, NODE_ITEM[id], req, level); loots[id] = loot end
              local offer = V.Offer({ kind = "gather", prof = prof.key, skill = rank, level = level,
                chance = V.NodeChance(rank, req), point = point, pointInfo = pinfo, loot = loot,
                detour = V.DetourSec(extra, mounted), extraYd = extra, lam = lam, now = now, ctx = pctx, key = key,
                explain = false })
              if not offer.take and (not no or (confirmed and not no.confirmed)
                or (confirmed == no.confirmed and offer.net - offer.need > no.r.net - no.r.need)) then
                no = { r = offer, id = id, prof = prof, confirmed = confirmed }
              end
              if offer.take then
                -- rank: confirmed first; then by distance, worse for spots found empty before,
                -- better for spots you've gathered from and for your own GatherMate2 spots
                local dd
                if confirmed then dd = d - 10000
                else dd = d + 50 * (empty[key] or 0) - 40 * (mined[key] or 0) - (c.src[i] == "own" and 25 or 0) end
                if cur and cur.key == key then dd = dd - Live.CoreK.SWITCH_YD end -- hysteresis
                if not bestD or dd < bestD then
                  bestD = dd
                  best = { key = key, map = map, x = c.x[i], y = c.y[i], id = id, prof = prof, d = d,
                    req = req, why = why, rank = rank, max = sk.max, confirmed = confirmed, offer = offer,
                    alert = confirmed and self.Alerted and self:Alerted(key, now) or nil } -- #85
                end
              end
            end
          end
        end
      end
    end
  end

  -- passed by it: you got close and then moved well away (not counted while fighting or flying)
  if cur and best and cur.key == best.key then
    best.minD = cur.minD or best.d
    if not quiet then
      best.minD = min(best.minD, best.d)
      if best.d > best.minD + Live.CoreK.DECLINE_YD then
        self.visited[best.key] = now + Live.CoreK.DECLINE_SEC
        best = nil
      end
    end
  elseif best then
    best.minD = best.d
  end
  self.target = best
  -- /dr why: the offer the arrow takes, else the declined one nearest to paying
  local kept = best or (no and { prof = no.prof, id = no.id, offer = no.r })
  if kept then
    kept.offer.name = nodeName(gm, kept.prof, kept.id)
    kept.offer.text = V.OfferText(kept.offer)
    V.Noted("gather", kept.offer, now)
  end
  if not best or quiet then return nil end

  local name = nodeName(gm, best.prof, best.id)
  if not best.confirmed then
    -- only a hint: known spots are mostly empty. Shown for a few seconds each minute
    -- (not while the #85 nudge names the spots around you).
    -- #366: once per spot, not on a timer; a profession shown SIDE_QUIET_N tips with no gather goes quiet
    local h = self.hint
    if not (h and h.key == best.key) then
      local pk = best.prof.key
      if self.hinted[best.key] or (self.sideN[pk] or 0) >= K.SIDE_QUIET_N then return nil end
      self.hinted[best.key], self.sideN[pk] = true, (self.sideN[pk] or 0) + 1
      h = { key = best.key, t = now }
      self.hint = h
    end
    if now - h.t < K.HINT_FOR and not (self.nudge and self.nudge.untilT > now) then
      out[#out + 1] = { text = format("possible %s %d yd - hover the yellow dot on the minimap to confirm",
        name, floor(best.d + 0.5)), c = COLOR.mild, prio = 30 }
    end
    return nil
  end
  local skillTxt = best.max and format("%s %d/%d", best.prof.key, best.rank, best.max) or format("%s %d", best.prof.key, best.rank)
  out[#out + 1] = { text = format("%s %d yd - %s (%s)", name, floor(best.d + 0.5), best.why, skillTxt),
    c = COLOR.gather, prio = 60 }
  local verb = best.prof.verb or "Gather"
  return { map = map, x = best.x * 100, y = best.y * 100, title = name .. " (" .. best.why .. ")",
    prio = 60, kind = "gather", key = best.key, head = format("%s: %s", verb, name),
    act = format("%s the %s \194\183 %s (%s)", verb, name, best.why, skillTxt) }
end

-- #51: where a click on the Mining / Herbalism row goes: the gather logic's current node,
-- confirmed only. {map, x, y (percent), key, name, verb, why, d, skill}; an unconfirmed node
-- (a hint) comes back as the second value instead.
function Live:NodeTarget(prof)
  local t = self.target
  if not (t and t.prof and (t.prof.key == prof or t.prof.gm == prof)) then return nil end
  local r = { map = t.map, x = t.x * 100, y = t.y * 100, key = t.key, name = nodeName(GM(), t.prof, t.id),
    verb = t.prof.verb or "Gather", why = t.why, d = t.d,
    skill = t.max and format("%s %d/%d", t.prof.key, t.rank, t.max) or format("%s %d", t.prof.key, t.rank) }
  if t.confirmed then return r end
  return nil, r
end

Live._.nodesK, Live._.nodeByName, Live._.SKILL_GM, Live._.STONE = K, nodeByName, SKILL_GM, STONE
