-- Recorder, character stats: the sheet's totals at login, level-up, a gear change and a talent change (record cs:
-- docs/RECORDS.md, tools/ingest.py RECORD_FIELDS).
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local tonumber, floor = tonumber, math.floor
local K = Recorder.K
K.STATS_DEBOUNCE = 4 -- s after a change before the sheet is read

local last, pending, whys = nil, false, {}

local secret = false -- a read met a secret value (#864): the snapshot is skipped and tried again later
local function plain(v)
  if issecretvalue and issecretvalue(v) then secret = true return nil end
  return v
end
-- num differs on purpose (#495): calls a stat getter under pcall, not a value converter like DR.U.num.
local function num(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  v = ok and plain(v)
  return type(v) == "number" and v or nil
end
local function round(v) return v and floor(v * 100 + 0.5) / 100 or "" end

-- A timed buff is up (food, blessing, scroll): the totals include it. Auras, aspects and forms (no duration) don't count.
local function buffed()
  if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return 0 end
  for i = 1, 40 do
    if DR.U.aurasSecret(i, "HELPFUL") then break end
    local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
    if not ok or not a then break end
    if a.spellId and (tonumber(a.duration) or 0) > 0 then return 1 end
  end
  return 0
end

local function resists()
  local out = {}
  for i = 1, 5 do
    local v
    if type(UnitResistance) == "function" then v = select(2, UnitResistance("player", i)) end
    v = plain(v)
    out[i] = type(v) == "number" and v or ""
  end
  return table.concat(out, ":")
end

-- The sheet's fields after level and why, as a list; nil when any value was secret (#864).
local function read()
  secret = false
  local s = DR.GearMath and DR.GearMath.Sheet and DR.GearMath.Sheet() or {}
  if s.secret then secret = true end
  local st = s.stats or {}
  local rbase
  if type(UnitRangedAttackPower) == "function" then
    local ok, b, p, n = pcall(UnitRangedAttackPower, "player")
    if ok then b, p, n = plain(b), plain(p), plain(n) end
    if ok and type(b) == "number" then rbase = b + (tonumber(p) or 0) + (tonumber(n) or 0) end
  end
  local sp = num(GetSpellBonusDamage, 2)
  local heal = num(GetSpellBonusHealing)
  if heal and (not sp or heal > sp) then sp = heal end
  local out = { buffed(), st.str or "", st.agi or "", st.sta or "", st.int or "", st.spi or "", s.ap or "", rbase or "",
    sp or "", round(s.melee_crit), round(num(GetRangedCritChance)), round(s.spell_crit),
    round(num(GetHitModifier)), s.armor or "", resists(), s.health or "", num(UnitPowerMax, "player", 0) or "" }
  if secret then return nil end
  return out
end

-- Writes cs when the sheet differs from the last one written (level and why do not count; a buff change does).
function DR:StatsSnapshot(why)
  local f = read()
  if not f then return false end -- a secret moment is no sheet change: keep last, the next event retries
  local key = table.concat(f, ",")
  if key == last then return false end
  last = key
  Rec("cs", UnitLevel("player"), why, (table.unpack or unpack)(f))
  return true
end

local function queue(why)
  whys[#whys + 1] = why
  if pending then return end
  pending = true
  C_Timer.After(K.STATS_DEBOUNCE, DR.Safe("stat sheet", function()
    pending = false
    local w = whys[#whys]
    whys = {}
    DR:StatsSnapshot(w)
  end))
end
DR.StatsQueue = queue

DR:On("PLAYER_LEVEL_UP", function() queue("level") end)
DR:On("PLAYER_EQUIPMENT_CHANGED", function() queue("gear") end)
DR:On("CHARACTER_POINTS_CHANGED", function() queue("talents") end)
DR:On("PLAYER_TALENT_UPDATE", function() queue("talents") end)
