-- Live, part 5/13 (2/3): skinning marks (#108).
local _, DR = ...
local Live = DR.Live
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- the earlier parts' locals
local COLOR, settings, enabled, npcIDFromGUID = Live._.COLOR, Live._.settings, Live._.enabled, Live._.npcIDFromGUID
local mapName, inCombat, busy, dist01, qdb = Live._.mapName, Live._.inCombat, Live._.busy, Live._.dist01, Live._.qdb

-- Skinning marks (#108), with Skinning, `/dr skin on | off`. A hostile Beast on a plate gets a leather icon (grey when it needs more skill),
-- a corpse whose tooltip says "Skinnable" (C_TooltipInfo, every SCAN_EVERY s) a green icon and, in reach, "Skin it".
-- Nothing runs in combat; only our own frames are touched, never the plates'. Secret values read as nil (DR.Plain).
do
  local K = { SCAN_EVERY = 1, RECHECK = 4, MAX_SCANS = 4, KEEP = 90, BEAST_ID = 1, SIZE = 18,
    ICON = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01", REACH = 3 }
  local Skin = { K = K, marks = {}, frames = {}, corpse = {}, scans = 0 }
  Live.Skin = Skin
  local lower = string.lower

  local plain = DR.U.call

  function Skin:On()
    return enabled() and settings().skin ~= false and Live.skills and Live.skills.Skinning ~= nil
  end

  -- Is this a Beast (UnitCreatureType ID 1, else the English name, else DingRushDB.ctype "B")? true, false or nil.
  function Skin.IsBeast(u, npc)
    if type(UnitCreatureType) == "function" then
      local ok, name, id = pcall(UnitCreatureType, u)
      if ok then
        name, id = DR.Plain(name), DR.Plain(id)
        if type(id) == "number" then return id == K.BEAST_ID end
        if type(name) == "string" and name ~= "" then
          local loc = GetLocale and GetLocale()
          if type(loc) == "string" and loc:find("^en") then return name == "Beast" end
        end
      end
    end
    local db = type(DingRushDB) == "table" and DingRushDB.ctype
    if npc and type(db) == "table" and db[npc] == "B" then return true end
    return nil
  end

  -- "ok" (your skill is enough), "high" (it needs more), nil (no level)
  function Skin.Band(level, rank)
    level, rank = tonumber(level), tonumber(rank)
    if not level or level <= 0 or not rank then return nil end
    return Live.SkinReq(level) <= rank and "ok" or "high"
  end

  -- Does the unit's tooltip say Skinnable? true, false, or nil (no API / unreadable).
  function Skin.Skinnable(u)
    if not (C_TooltipInfo and C_TooltipInfo.GetUnit) then return nil end
    local ok, data = pcall(C_TooltipInfo.GetUnit, u)
    if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
    local want = _G.UNIT_SKINNABLE_LEATHER or "Skinnable"
    local seen = false
    for _, l in ipairs(data.lines) do
      local t = type(l) == "table" and DR.Plain(l.leftText) or nil
      if t ~= nil then
        seen = true
        if t == want or t == _G.UNIT_SKINNABLE_HERB or t == _G.UNIT_SKINNABLE_ROCK or t == _G.UNIT_SKINNABLE_BOLTS then
          return true
        end
      end
    end
    return seen and false or nil
  end

  -- our own icon frame over a plate; created and anchored out of combat only
  function Skin:Frame(unit)
    local f = self.frames[unit]
    if f then return f end
    if inCombat() or not CreateFrame then return nil end
    local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and plain(C_NamePlate.GetNamePlateForUnit, unit)
    if not plate then return nil end
    f = CreateFrame("Frame", nil, UIParent)
    f:SetSize(K.SIZE, K.SIZE)
    f:SetFrameStrata("HIGH")
    f.tex = f:CreateTexture(nil, "OVERLAY")
    f.tex:SetAllPoints(f)
    f.tex:SetTexture(K.ICON)
    f:SetPoint("BOTTOM", plate, "TOP", 0, 2)
    self.frames[unit] = f
    return f
  end
  function Skin:Set(unit, st)
    self.marks[unit] = st
    local f = st and self:Frame(unit) or self.frames[unit]
    if not f then return end
    if not st then f:Hide() return end
    f.tex:SetDesaturated(st == "high")
    f.tex:SetAlpha(st == "high" and 0.4 or 1)
    if st == "corpse" then f.tex:SetVertexColor(0.5, 1, 0.5)
    elseif st == "target" then f.tex:SetVertexColor(1, 0.8, 0.2)
    else f.tex:SetVertexColor(1, 1, 1) end
    f:Show()
  end
  function Skin:ClearAll()
    for u in pairs(self.frames) do self:Set(u, nil) end
    self.marks, self.nudge = {}, nil
  end

  -- A skinnable corpse at hand as an offer (Value.Offer): the Skinning point at the mob's colour (Live.SkinReq as a
  -- node's requirement) and its leather against the cast; no detour. The decision is kept for /dr why.
  function Skin.Offer(mobLevel, name, now)
    local sk = Live.skills and Live.skills.Skinning
    local V = DR.Value
    if not (sk and sk.rank and V and V.Offer) then return nil end
    local mob = tonumber(mobLevel) or 0
    local req = Live.SkinReq(mob)
    local atCap = sk.max and sk.max > 0 and sk.rank >= sk.max
    local level = DR.U.level()
    local r = V.Offer({ kind = "skin", prof = "Skinning", skill = sk.rank, level = level,
      chance = (atCap or sk.rank < req) and 0 or V.NodeChance(sk.rank, req),
      loot = sk.rank >= req and V.Loot("Skinning", nil, req, max(1, mob)) or 0, detour = 0,
      name = type(name) == "string" and name or "the corpse", now = now })
    V.Noted("skin", r, now)
    return r
  end

  local function near(u)
    if type(CheckInteractDistance) ~= "function" then return true end
    local ok, v = pcall(CheckInteractDistance, u, K.REACH)
    if not ok then return true end
    v = DR.Plain(v)
    return v == nil or (v and true or false)
  end

  -- Each Live tick (out of combat): marks for the plates, the corpse scan, the "Skin it" row.
  function Skin:Tick(out, now)
    now = now or GetTime()
    if not self:On() then
      if next(self.marks) or self.nudge then self:ClearAll() end
      return
    end
    if inCombat() then return end
    if self.t and now - self.t < 0.5 then
      if self.nudge and out then out[#out + 1] = self.nudge end
      return
    end
    self.t = now
    local rank = Live.skills.Skinning.rank
    local units, seen, scans, touched, nudge = {}, {}, 0, {}, nil
    local tid = DR.ProfModeSkin and DR.ProfModeSkin.TargetId()
    for _, p in ipairs(Live.PlatesNow()) do units[#units + 1] = p.unit end -- #182
    units[#units + 1] = "target"
    for _, u in ipairs(units) do
      if not seen[u] and plain(UnitExists, u) and not plain(UnitIsPlayer, u) then
        seen[u] = true
        local guid = plain(UnitGUID, u)
        guid = type(guid) == "string" and guid or nil
        local st
        if plain(UnitIsDead, u) then
          local c = guid and self.corpse[guid]
          local due = guid and (not c or (c.skin and now - c.t >= K.RECHECK) or (c.skin == nil and now - c.t >= K.SCAN_EVERY * 5))
          if due and scans < K.MAX_SCANS then
            scans = scans + 1
            c = { skin = Skin.Skinnable(u), t = now }
            self.corpse[guid] = c
          end
          if c then c.seen = now end
          if c and c.skin then
            st = "corpse"
            -- the target's own row (Live:TickSkin) already says it
            if not nudge and u ~= "target" and near(u) then
              local name = plain(UnitName, u)
              local o = Skin.Offer(plain(UnitLevel, u), name, now) -- only when the corpse pays its seconds
              if not o or o.take then
                nudge = { text = "Skin it", c = COLOR.gather, prio = 46, name = type(name) == "string" and name or nil }
              end
            end
          end
        elseif plain(UnitCanAttack, "player", u) and Skin.IsBeast(u, guid and npcIDFromGUID(guid)) then
          st = Skin.Band(plain(UnitLevel, u), rank)
          -- #822: the beast skinning mode routes to gets a gold mark
          if st == "ok" and guid and tid and npcIDFromGUID(guid) == tid then st = "target" end
        end
        if u:find("^nameplate") then touched[u] = true; self:Set(u, st) end
      end
    end
    for u in pairs(self.marks) do
      if not touched[u] then self:Set(u, nil) end
    end
    for g, c in pairs(self.corpse) do
      if now - (c.seen or c.t) > K.KEEP then self.corpse[g] = nil end
    end
    self.scans = self.scans + scans
    self.nudge = nudge
    if nudge and out then out[#out + 1] = nudge end
  end

  DR:On("NAME_PLATE_UNIT_REMOVED", function(_, unit)
    unit = DR.Plain(unit)
    if type(unit) == "string" and Skin.frames[unit] then
      Skin.marks[unit] = nil
      Skin.frames[unit]:Hide() -- our own frame: safe in combat
    end
  end)

  -- /dr skin [on | off]
  DR.commands.skin = function(rest)
    local s = DingRushDB.settings
    local what = lower(tostring(rest or ""):match("^%s*(%S*)") or "")
    if what == "on" then s.skin = nil
    elseif what == "off" then s.skin = false; Skin:ClearAll() end
    if what == "on" or what == "off" then DR.Print("skin marks " .. what) return end
    local has = Live.skills and Live.skills.Skinning
    DR.Print(format("skin marks %s%s", s.skin == false and "off" or "on", has and "" or " (no Skinning on this character)"))
    DR.Print("/dr skin on | off: leather icons over beast nameplates, \"Skin it\" for corpses")
  end
end


-- Competition in the step's hunt area: plate samples every CONTEST_EVERY s go to DR.Router:Contested: over half tapped or 2+ players for CONTEST_HOLD s,
-- or the camp empty CONTEST_EMPTY s. Empty counts only for a camp of CONTEST_K.MIN_PTS+ spawn points, never a named target (Router:NamedWait),
-- once CONTEST_K.COVER of them were in plate range; a wanted mob seen ends the clock at once (Live:ContestSeen, #161).
