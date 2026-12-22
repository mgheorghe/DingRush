-- Recorder, gear measure: combat-log counters for what the gear model assumes (uses, damage, procs, hits taken, mana, mobs).
-- gf and ab (ability use, #497) are written when the fight ends, gm (the session's sum) at logout; threat is read on its events (#447).
-- Forever gives addons no combat log: casts then come from UNIT_SPELLCAST_SUCCEEDED and what only the log knows stays empty.
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec

local GetTime = GetTime
local floor = math.floor
local concat = table.concat
local sort = table.sort
local pairs, type, tonumber = pairs, type, tonumber
local band = bit.band
local Plain = DR.Plain
local AUTO = { [75] = true, [5019] = true, [2764] = true, [3018] = true, [6603] = true } -- Auto Shot, Shoot, Throw, Shoot, melee
local MELEE = 6603
local PET = 0x1000 -- COMBATLOG_OBJECT_TYPE_PET; pet counters are kept under the negated spell id
local WASTED = { "SPELL_FAILED_OUT_OF_RANGE", "ERR_OUT_OF_RANGE", "SPELL_FAILED_TARGETS_DEAD" }
local MINE = 0x1 -- COMBATLOG_OBJECT_AFFILIATION_MINE, when the guid itself is secret

local M = { fight = nil, total = nil }
DR.Measure = M

local function readMana()
  local m
  if UnitPower then
    local ok, v = pcall(UnitPower, "player", 0)
    if ok then m = Plain(v) end
  end
  if type(m) ~= "number" and UnitMana then
    local ok, v = pcall(UnitMana, "player")
    if ok then m = Plain(v) end
  end
  if type(m) ~= "number" then return nil end
  return m
end

local function noteMana(f)
  if not f then return end
  local m = readMana()
  if not m then return end
  if f.manaLast and m < f.manaLast then f.mana = f.mana + (f.manaLast - m) end
  f.manaLast = m
end

-- UnitThreatSituation's answer when the detailed one is hidden: 2 and 3 mean the player holds the target.
local function holds()
  if type(UnitThreatSituation) ~= "function" then return nil end
  local ok, s = pcall(UnitThreatSituation, "player", "target")
  s = ok and Plain(s) or nil
  if type(s) ~= "number" then return nil end
  return s >= 2
end

-- The player's threat on the living target and whether it holds it; the last readable sample stays. A hidden value
-- still leaves who holds the target.
local function noteThreat(f)
  if not f then return end
  local get, tanking, value = UnitDetailedThreatSituation, nil, nil
  if type(get) == "function" then
    local ok, t, _, _, _, v = pcall(get, "player", "target")
    if ok then tanking, value = Plain(t), Plain(v) end
  end
  if tanking == nil then tanking = holds() end
  if type(value) == "number" then f.threat = value
  elseif f.threat or tanking == nil then return end
  f.threatAt = GetTime()
  if tanking == nil then f.held = nil else f.held = tanking and 1 or 0 end
end

local function onThreat(_, unit)
  unit = Plain(unit)
  if unit == "target" or unit == "player" then noteThreat(M.fight) end
end

-- Worn slots once per fight, out of the log handler: "slot:item;..." (slot 16 is the main hand).
local function wornNow()
  local get, parts, n = GetInventoryItemID, {}, 0
  if type(get) ~= "function" then return "" end
  for slot = 1, 19 do
    local id = get("player", slot)
    id = tonumber(id)
    if id and id > 0 then
      n = n + 1
      parts[n] = slot .. ":" .. id
    end
  end
  return concat(parts, ";")
end

local function ident()
  local class, spec, level = "", "", 0
  if UnitClass then
    local _, c = UnitClass("player")
    if type(c) == "string" then class = c end
  end
  if UnitLevel then level = tonumber(UnitLevel("player")) or 0 end
  local R = DR.RoleWait
  if type(R) == "table" and type(R.ActiveTree) == "function" then
    local ok, name = pcall(R.ActiveTree)
    if ok and type(name) == "string" then spec = name end
  end
  return class, spec, level
end

local function miss(f, kind)
  if kind == "BLOCK" then f.blocks = f.blocks + 1
  elseif kind == "DODGE" then f.dodges = f.dodges + 1
  elseif kind == "PARRY" then f.parries = f.parries + 1 end
end

-- A string guid when we have one; otherwise the affiliation flag (a secret guid cannot be compared).
local function mine(guid, flags, me)
  if type(guid) == "string" then return me ~= "" and guid == me end
  return type(flags) == "number" and band(flags, MINE) ~= 0
end

local function bump(map, id, n) map[id] = (map[id] or 0) + (n or 1) end

-- A failed cast counts only when the target was dead or out of range (the log gives the client's own text).
local function wasted(text)
  if type(text) ~= "string" then return false end
  for i = 1, #WASTED do
    if _G[WASTED[i]] == text then return true end
  end
  return false
end

-- One of the player's or the pet's outgoing events, under id (negated for the pet).
local function outgoing(f, ev, id, d, g, h)
  if ev == "SWING_DAMAGE" then
    bump(f.dmg, id, d); bump(f.direct, id)
    if g then bump(f.crit, id) end
  elseif ev == "SWING_MISSED" or ev == "SPELL_MISSED" or ev == "RANGE_MISSED" then bump(f.miss, id)
  elseif ev == "SPELL_DAMAGE" or ev == "RANGE_DAMAGE" then
    bump(f.dmg, id, d); bump(f.direct, id)
    if h then bump(f.crit, id) end
  elseif ev == "SPELL_PERIODIC_DAMAGE" then bump(f.dmg, id, d)
  elseif ev == "SPELL_HEAL" then
    bump(f.direct, id)
    if g then bump(f.crit, id) end
  elseif ev == "SPELL_ENERGIZE" then bump(f.direct, id)
  elseif ev == "SPELL_CAST_FAILED" and wasted(d) then bump(f.failed, id)
  end
end

-- A cast of the player or the pet on a client without the combat log (a triggered spell counts too). The spell may be secret.
function M.OnCast(unit, id)
  local f = M.fight
  if not f or f.log then return end
  unit, id = Plain(unit), tonumber(Plain(id))
  if not id or AUTO[id] then return end
  if unit == "pet" then bump(f.uses, -id) return end
  if unit ~= "player" then return end
  f.cast[id] = true
  bump(f.uses, id)
  if f.openerN < 3 then f.openerN = f.openerN + 1; f.opener[f.openerN] = id end
end

-- The combat-log line. Counters only: no strings, no fresh tables after a spell or mob is seen once.
-- A secret value is skipped (comparing one throws).
function M.OnLog()
  local f = M.fight
  if not f then return end
  local info = CombatLogGetCurrentEventInfo
  if type(info) ~= "function" then return end
  local ok, _, ev, _, src, _, srcFlags, _, dst, _, dstFlags, _, a, _, _, d, e, _, g, _, _, h = pcall(info)
  if not ok then return end
  ev, src, dst = Plain(ev), Plain(src), Plain(dst)
  srcFlags, dstFlags = Plain(srcFlags), Plain(dstFlags)
  a, d, e, g, h = Plain(a), Plain(d), Plain(e), Plain(g), Plain(h)
  if type(ev) ~= "string" then return end
  local me = f.guid
  if src ~= me and type(srcFlags) == "number" and band(srcFlags, MINE) ~= 0 and band(srcFlags, PET) ~= 0 then
    local swing = ev == "SWING_DAMAGE" or ev == "SWING_MISSED"
    local pid = swing and MELEE or tonumber(a)
    if not pid then return end
    if ev == "SPELL_CAST_SUCCESS" then bump(f.uses, -pid)
    elseif swing then outgoing(f, ev, -pid, tonumber(a) or 0, g, h)
    else outgoing(f, ev, -pid, d, g, h) end
    return
  end
  local mineSrc, onMe = mine(src, srcFlags, me), mine(dst, dstFlags, me)
  if not mineSrc and not onMe then return end
  if mineSrc and type(dst) == "string" and dst ~= me then f.mobs[dst] = true end
  if onMe and type(src) == "string" and src ~= me then f.mobs[src] = true end
  if ev == "SWING_DAMAGE" then
    if mineSrc then
      f.swings = f.swings + 1
      outgoing(f, ev, MELEE, tonumber(a) or 0, g, h)
    end
    if onMe then
      f.hits = f.hits + 1
      f.taken = f.taken + (tonumber(a) or 0)
      if (tonumber(e) or 0) > 0 then f.blocks = f.blocks + 1 end
    end
    return
  end
  if ev == "SWING_MISSED" then
    if mineSrc then bump(f.miss, MELEE) end
    if onMe then miss(f, a) end
    return
  end
  if ev == "UNIT_DIED" then if onMe then f.deaths = f.deaths + 1 end return end
  local id = tonumber(a)
  if not id then
    if onMe and (ev == "SPELL_MISSED" or ev == "RANGE_MISSED") then miss(f, d) end
    return
  end
  if ev == "SPELL_CAST_SUCCESS" and mineSrc then
    if AUTO[id] then return end
    f.cast[id] = true
    f.uses[id] = (f.uses[id] or 0) + 1
    if f.openerN < 3 then f.openerN = f.openerN + 1; f.opener[f.openerN] = id end
    return
  end
  if ev == "SPELL_MISSED" or ev == "RANGE_MISSED" then
    if mineSrc then bump(f.miss, id) end
    if onMe then miss(f, d) end
    return
  end
  if ev == "SPELL_CAST_FAILED" then
    if mineSrc then outgoing(f, ev, id, d) end
    return
  end
  if ev == "SPELL_DAMAGE" or ev == "RANGE_DAMAGE" or ev == "SPELL_PERIODIC_DAMAGE" then
    local amt = tonumber(d) or 0
    if mineSrc then
      outgoing(f, ev, id, amt, g, h)
      if AUTO[id] and ev ~= "SPELL_PERIODIC_DAMAGE" then f.swings = f.swings + 1 end
    end
    if onMe then
      f.taken = f.taken + amt
      if ev ~= "SPELL_PERIODIC_DAMAGE" then f.hits = f.hits + 1 end
    end
    return
  end
  if mineSrc and (ev == "SPELL_HEAL" or ev == "SPELL_ENERGIZE") then
    outgoing(f, ev, id, nil, g)
    return
  end
  if mineSrc and (ev == "SPELL_AURA_APPLIED" or ev == "SPELL_AURA_APPLIED_DOSE") then
    f.aura[id] = (f.aura[id] or 0) + 1
  end
end

local function sortedIds(map)
  local t, n = {}, 0
  for id in pairs(map) do n = n + 1; t[n] = id end
  sort(t)
  return t
end

-- Procs are spells the player did not cast: an aura apply, else one direct damage, heal or energize.
local function procMap(f)
  local p = {}
  for id, n in pairs(f.aura) do
    if not f.cast[id] and not AUTO[id] then p[id] = n end
  end
  for id, n in pairs(f.direct) do
    if id > 0 and not f.cast[id] and not AUTO[id] and not p[id] then p[id] = n end
  end
  return p
end

local function joinIds(ids, textOf)
  local parts = {}
  for i = 1, #ids do parts[i] = textOf(ids[i]) end
  return concat(parts, ";")
end

local function useText(b)
  local uses, dmg = b.uses, b.dmg
  return joinIds(sortedIds(uses), function(id) return id .. ":" .. uses[id] .. (b.log and ":" .. (dmg[id] or 0) or "") end)
end

local function procText(procs)
  return joinIds(sortedIds(procs), function(id) return id .. ":" .. procs[id] end)
end

-- "id:casts:hits:crits:misses:damage:wasted;..." over gf's counters, "id:casts;..." without the log; the pet's ids carry a p.
local function abText(f)
  local seen = {}
  for _, map in pairs({ f.uses, f.dmg, f.direct, f.miss, f.failed }) do
    for id in pairs(map) do seen[id] = true end
  end
  local ids = sortedIds(seen)
  sort(ids, function(x, y)
    if (x > 0) ~= (y > 0) then return x > 0 end
    return math.abs(x) < math.abs(y)
  end)
  return joinIds(ids, function(id)
    local head = (id < 0 and "p" .. -id or id) .. ":" .. (f.uses[id] or 0)
    if not f.log then return head end
    return head .. ":" .. (f.direct[id] or 0) .. ":"
      .. (f.crit[id] or 0) .. ":" .. (f.miss[id] or 0) .. ":" .. floor((f.dmg[id] or 0) + 0.5) .. ":" .. (f.failed[id] or 0)
  end)
end

local function openerText(opener, n)
  if n <= 0 then return "" end
  return concat(opener, ";", 1, n)
end

local function mobCount(mobs)
  local n = 0
  for _ in pairs(mobs) do n = n + 1 end
  return n
end

local function addMap(dst, src)
  for id, n in pairs(src) do dst[id] = (dst[id] or 0) + n end
end

local function meaningful(f)
  return f.swings > 0 or f.hits > 0 or f.deaths > 0 or f.openerN > 0 or next(f.uses) or next(f.aura) or next(f.direct)
    or f.threatAt
end

local function blankTotal()
  return {
    secs = 0, swings = 0, hits = 0, blocks = 0, dodges = 0, parries = 0, taken = 0, mana = 0,
    deaths = 0, mobs = 0, uses = {}, dmg = {}, procs = {}, worn = "", class = "", spec = "", level = 0,
  }
end

local function writeMeasure(kind, b, opener, ...)
  local mana = b.manaRead and floor(b.mana + 0.5) or ""
  if not b.log then
    Rec(kind, b.secs, "", "", "", "", "", "", mana, "", "", opener or "", useText(b), "", b.worn, b.class, b.spec, b.level, ...)
    return
  end
  Rec(kind, b.secs, b.swings, b.hits, b.blocks, b.dodges, b.parries, floor(b.taken + 0.5), mana,
    b.deaths, b.mobs, opener or "", useText(b), procText(b.procs), b.worn, b.class, b.spec, b.level, ...)
end

local function finish()
  local f = M.fight
  if not f then return end
  M.fight = nil
  noteMana(f)
  noteThreat(f)
  if not meaningful(f) or not DR.session then return end
  local procs = procMap(f)
  local class, spec, level = ident()
  local secs = GetTime() - f.t0
  if secs < 0 then secs = 0 end
  local mobs = mobCount(f.mobs)
  local row = {
    secs = secs, swings = f.swings, hits = f.hits, blocks = f.blocks, dodges = f.dodges, parries = f.parries,
    taken = f.taken, mana = f.mana, deaths = f.deaths, mobs = mobs, uses = {}, dmg = f.dmg, procs = procs,
    worn = f.worn, class = class, spec = spec, level = level, log = f.log, manaRead = f.manaLast ~= nil,
  }
  for id in pairs(f.cast) do row.uses[id] = f.uses[id] or 0 end
  local threat, held, tsecs = "", "", ""
  if f.threatAt then threat, held, tsecs = f.threat and floor(f.threat + 0.5) or "", f.held or "", f.threatAt - f.t0 end
  writeMeasure("gf", row, openerText(f.opener, f.openerN), threat, held, tsecs)
  local text = abText(f)
  if text ~= "" and (text ~= M.lastAb or DR.session ~= M.abSession) then
    M.lastAb, M.abSession = text, DR.session
    Rec("ab", text)
  end
  local t = M.total or blankTotal()
  M.total = t
  t.secs, t.swings = t.secs + secs, t.swings + f.swings
  t.hits, t.blocks = t.hits + f.hits, t.blocks + f.blocks
  t.dodges, t.parries = t.dodges + f.dodges, t.parries + f.parries
  t.taken, t.mana = t.taken + f.taken, t.mana + f.mana
  t.deaths, t.mobs = t.deaths + f.deaths, t.mobs + mobs
  t.worn, t.class, t.spec, t.level = f.worn, class, spec, level
  t.log, t.manaRead = f.log, t.manaRead or row.manaRead
  addMap(t.uses, row.uses)
  addMap(t.dmg, f.dmg)
  addMap(t.procs, procs)
end

function M.Start()
  if M.fight then return end
  local g
  if UnitGUID then
    local ok, v = pcall(UnitGUID, "player")
    if ok then g = Plain(v) end
  end
  M.fight = {
    t0 = GetTime(), guid = type(g) == "string" and g or "", log = type(CombatLogGetCurrentEventInfo) == "function",
    swings = 0, hits = 0, blocks = 0, dodges = 0, parries = 0, taken = 0, mana = 0, deaths = 0, openerN = 0,
    uses = {}, dmg = {}, aura = {}, direct = {}, cast = {},
    crit = {}, miss = {}, failed = {}, opener = {}, mobs = {}, worn = wornNow(),
  }
  M.fight.manaLast = readMana()
end

function M.Flush()
  if M.fight then finish() end
  local t = M.total
  if not t or not DR.session then return end
  if t.swings == 0 and t.hits == 0 and t.deaths == 0 and not next(t.uses) and not next(t.procs) then
    M.total = nil
    return
  end
  writeMeasure("gm", t, "")
  M.total = nil
end

local function onPower(_, unit)
  if unit and unit ~= "player" then return end
  noteMana(M.fight)
end

-- Only when this client hands the log to addons (the same gate as dungeon/Events.lua).
if type(CombatLogGetCurrentEventInfo) == "function" then
  DR:On("COMBAT_LOG_EVENT_UNFILTERED", function() M.OnLog() end)
end
-- DR:On hears the player only (DR.UnitEvents), so the pet's casts need a frame of their own.
do
  local ev, fr = "UNIT_SPELLCAST_SUCCEEDED", CreateFrame("Frame")
  if type(fr.RegisterUnitEvent) == "function" then pcall(fr.RegisterUnitEvent, fr, ev, "player", "pet")
  else pcall(fr.RegisterEvent, fr, ev) end
  fr:SetScript("OnEvent", DR.Safe("measure cast", function(_, _, unit, _, id) M.OnCast(unit, id) end))
end
DR:On("PLAYER_REGEN_DISABLED", function() M.Start() end)
DR:On("PLAYER_REGEN_ENABLED", function() finish() end)
DR:On("UNIT_POWER_UPDATE", onPower)
DR:On("UNIT_POWER_FREQUENT", onPower)
DR:On("UNIT_MANA", onPower)
DR:On("UNIT_THREAT_LIST_UPDATE", onThreat)
DR:On("UNIT_THREAT_SITUATION_UPDATE", onThreat)
DR:On("PLAYER_LOGOUT", function() M.Flush() end)
