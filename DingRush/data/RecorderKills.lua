-- Recorder, kills without XP and who killed you (#1410): kn at the cap and for grey mobs (no XP line names them), dk from the
-- game's death recap. The client blocks the combat log for addons, so a kill is a mob seen alive, then dead, or its corpse looted.
local _, DR = ...
local Recorder = DR.Recorder
local Rec, Pos = Recorder._.Rec, Recorder._.Pos
local type, pcall, tonumber, ipairs, GetTime = type, pcall, tonumber, ipairs, GetTime

local K = {
  CAP = 60,            -- level: from here a kill gives no XP
  KEEP = 200,          -- mobs remembered before the older half is forgotten
  LOOT_AFTER = 180,    -- s: a corpse looted this long after a fight can still be yours
  SKIN_CAST = 5,       -- s: a loot window this soon after Skinning is a skin, maybe of another's kill
  RECAP_TRY = 1,       -- s between reads of the death recap
  RECAP_TRIES = 5,     -- reads: the recap can fill a moment after the death
  RECAP_OLD = 30,      -- s: an older killing blow is the death before's
}
local Kills = { K = K }
DR.Kills = Kills

---------------------------------------------------------------- kn
local seen, seenOld, nSeen = {}, {}, 0       -- guid -> { name, level, npc, done }
local lastFight

local function remember(guid, m)
  if nSeen >= K.KEEP then seen, seenOld, nSeen = {}, seen, 0 end
  seen[guid], nSeen = m, nSeen + 1
end
local function known(guid)
  local m = seen[guid]
  if not m and seenOld[guid] then m = seenOld[guid]; remember(guid, m) end
  return m
end

-- No XP line will come for a mob of this level (nil: unknown).
local function noXP(level)
  local me = DR.Num(UnitLevel, "player")
  if not me then return false end
  if me >= K.CAP then return true end
  local gray = DR.Model and DR.Model.GrayLevel
  return gray ~= nil and level ~= nil and level > 0 and level <= gray(me)
end

local function died(m)
  if m.done then return end
  m.done = true
  if not noXP(m.level) then return end
  Rec("kn", m.name, m.level, m.npc, Pos()) -- not in c0's kills: the grind price learns from kills with XP
end

local SMALL = { Critter = true, Totem = true, ["Non-combat Pet"] = true }
local function read(unit, fn) return DR.Plain(fn and fn(unit)) end

-- One unit in a fight: remembered alive, counted once when it is dead and was not tapped by others.
function Kills.Look(unit)
  if not read(unit, UnitExists) then return end
  local guid = read(unit, UnitGUID)
  if type(guid) ~= "string" or not guid:find("^Creature%-") then return end
  local m, dead = known(guid), read(unit, UnitIsDead)
  if dead then
    if m and not read(unit, UnitIsTapDenied) then died(m) end
    return
  end
  if m or not DR.Plain(UnitCanAttack and UnitCanAttack("player", unit)) or SMALL[read(unit, UnitCreatureType) or ""] then return end
  local name = read(unit, UnitName)
  if type(name) ~= "string" then return end
  remember(guid, { name = name, level = DR.Num(UnitLevel, unit), npc = tonumber((guid:match("%-(%d+)%-%x+$"))) })
end

-- Every fight sample: the target; with plates, the nameplates too.
function Kills.Sample(plates)
  lastFight = GetTime()
  Kills.Look("target")
  for _, p in ipairs(plates or {}) do if p.unit then Kills.Look(p.unit) end end
end

local function skinning()
  local id, t = Recorder._.castID, Recorder._.castT
  if not (id and t and GetTime() - t < K.SKIN_CAST) then return false end
  local f = C_Spell and C_Spell.GetSpellName or GetSpellInfo
  local ok, name = pcall(f, id)
  return ok and DR.Plain(name) == "Skinning"
end

-- A mob the samples missed (an area kill, a one-shot): its corpse is looted.
function Kills.Loot()
  if not (GetLootSourceInfo and lastFight) or GetTime() - lastFight > K.LOOT_AFTER or skinning() then return end
  for slot = 1, DR.Num(GetNumLootItems) or 0 do
    local ok, guid = pcall(GetLootSourceInfo, slot)
    guid = ok and DR.Plain(guid)
    if type(guid) == "string" and guid:find("^Creature%-") then
      local m = known(guid)
      if not m then
        local mine = read("target", UnitGUID) == guid
        local name = mine and read("target", UnitName) or nil
        local npc = tonumber((guid:match("%-(%d+)%-%x+$")))
        -- #1471: unit GUIDs can be secret in an instance; a boss with no encounter has no bk at 60, so name it here
        local D = not name and DR.Dungeon
        local boss = D and D.BossOfNpc and D.BossOfNpc(npc)
        m = { name = name or (boss and boss.name), level = mine and DR.Num(UnitLevel, "target") or nil, npc = npc }
        remember(guid, m)
      end
      died(m)
    end
  end
end
DR:On("LOOT_READY", DR.Safe("kills loot", Kills.Loot))
DR:On("LOOT_OPENED", DR.Safe("kills loot", Kills.Loot))

---------------------------------------------------------------- dk
local lastBlow            -- the time of the killing blow last used

-- The recap's killing blow: its time, killer, kind (mob, player, pet, self, world) and spell. Another player's name is not kept.
local function blow()
  local f = type(C_DeathRecap) == "table" and C_DeathRecap.GetRecapEvents
  local ok, events = pcall(f)
  events = ok and DR.Plain(events)
  if type(events) ~= "table" or (canaccesstable and not canaccesstable(events)) then return nil end
  local b = events[1]
  local t = type(b) == "table" and DR.Plain(b.timestamp)
  if type(t) ~= "number" then return nil end
  local ev = DR.Plain(b.event)
  if ev == "ENVIRONMENTAL_DAMAGE" then
    local what = DR.Plain(b.environmentalType)
    if type(what) ~= "string" then return t end
    return t, _G["ACTION_ENVIRONMENTAL_DAMAGE_" .. what:upper()] or what, "world"
  end
  local name, guid = DR.Plain(b.sourceName), DR.Plain(b.sourceGUID)
  local spell = ev ~= "SWING_DAMAGE" and DR.Plain(b.spellName) or nil
  if DR.Plain(b.hideCaster) or type(name) ~= "string" or name == "" then return t, nil, nil, spell end
  local kind = type(guid) == "string" and guid:match("^(%a+)%-") or nil
  if kind == "Player" then return t, nil, guid == DR.Plain(UnitGUID("player")) and "self" or "player", spell end
  if kind == "Pet" then return t, name, "pet", spell end
  return t, name, kind and "mob" or nil, spell
end

local function fresh(t)
  if t == lastBlow then return false end
  local near = function(now) return now and math.abs(t - now) <= K.RECAP_OLD end
  return t < 1e9 or near(time()) or near(GetServerTime and DR.Num(GetServerTime)) or false
end

local function tell(tries)
  local t, killer, kind, spell = blow()
  if t and fresh(t) then
    lastBlow = t
    if killer or kind then Rec("dk", killer, kind, spell) end
  elseif tries > 1 then
    C_Timer.After(K.RECAP_TRY, DR.Safe("death recap", function() tell(tries - 1) end))
  end
end
DR:On("PLAYER_LOGIN", DR.Safe("death recap", function() lastBlow = blow() end))
DR:On("PLAYER_DEAD", DR.Safe("death recap", function() tell(K.RECAP_TRIES) end))
