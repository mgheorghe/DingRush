-- Core, part 1/2: event dispatch, the error log, shared helpers (DR.U, DR.Tip, DR.Perf, DR.Gen) and the record writer (DESIGN.md).
-- DingRushLog (per character) holds sessions of compact records "<kind>,<t>,<field>,...", t = seconds since the session
-- started; positions are "mapID,x,y" in map percent; unknown fields are empty. tools/ingest.py documents every record kind.

local ADDON, DR = ...
_G.DingRush = DR

-- DR.VERSION comes from Version.lua (first in the toc; tools/version.py writes it, new #96).
DR.version = DR.VERSION or "0.6.0.0"
DR.LOG_VERSION = 1
-- V6 A1 (new #73): DingRushLog.plan holds for one PLAN_VERSION (raise it when the record's format changes) and one
-- ATLAS_BUILD; a save stamped otherwise loses it and the planner rebuilds it (DR.CheckPlanSave). new #83: ATLAS_BUILD
-- is the Atlas plugin's toc X-DingRush-Build, read before CheckPlanSave (the plugin loads later), nil without one.
DR.PLAN_VERSION = 1
DR.ATLAS_BUILD = nil

-- new #83: the installed DingRush_Atlas's build from its toc; nil without one (or a plugin older than new #83).
function DR.AtlasBuildMeta()
  local C = _G.C_AddOns
  local f = type(C) == "table" and C.GetAddOnMetadata or _G.GetAddOnMetadata
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, "DingRush_Atlas", "X-DingRush-Build")
  v = ok and type(v) == "string" and v:match("^%s*(%d+)%s*$")
  return v and tonumber(v) or nil
end

local handlers = {}
local frame = CreateFrame("Frame")
DR.frame = frame

local function say(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffDingRush|r " .. tostring(msg))
end
DR.Print = say

function DR:Debug(msg)
  if DingRushDB and DingRushDB.settings and DingRushDB.settings.debug then
    say("|cff999999" .. tostring(msg) .. "|r")
  end
end

-- #180: unit events for the player only: RegisterUnitEvent(event, "player") keeps the game from firing them for party,
-- raid, nameplates and target. Without RegisterUnitEvent the plain event is registered (handlers still check the
-- unit). A handler wanting another unit must not use DR:On (tests/test_v178_core.py checks the "player" filter).
DR.UnitEvents = { UNIT_AURA = true, UNIT_SPELLCAST_SUCCEEDED = true, UNIT_SPELLCAST_CHANNEL_START = true,
  UNIT_QUEST_LOG_CHANGED = true }
function DR.RegisterOn(fr, event)
  -- #852: Forever keeps the combat log from addons; registering it is forbidden (a login popup) even inside pcall
  if event == "COMBAT_LOG_EVENT_UNFILTERED" and type(_G.CombatLogGetCurrentEventInfo) ~= "function" then return false end
  if DR.UnitEvents[event] and type(fr.RegisterUnitEvent) == "function" then
    return pcall(fr.RegisterUnitEvent, fr, event, "player")
  end
  return pcall(fr.RegisterEvent, fr, event)
end

-- Register a handler. An unknown event (an API this client lacks) is skipped, not fatal.
function DR:On(event, fn)
  local list = handlers[event]
  if not list then
    if not DR.RegisterOn(frame, event) then
      self:Debug("event not available: " .. event)
      return
    end
    list = {}
    handlers[event] = list
  end
  list[#list + 1] = fn
end

-- #96: SavedVariables growth. Keep a keyed table to its `max` newest entries (by field `stamp`, default `last`, else
-- `first`), or a list to its last `max`. Returns how many were dropped.
function DR.CapKeyed(t, max, stamp)
  if type(t) ~= "table" then return 0 end
  local n, list = 0, {}
  for k, v in pairs(t) do
    n = n + 1
    list[#list + 1] = { k = k, at = type(v) == "table" and (tonumber(v[stamp or "last"]) or tonumber(v.first) or 0) or 0 }
  end
  if n <= max then return 0 end
  table.sort(list, function(a, b) return a.at > b.at end)
  for i = max + 1, n do t[list[i].k] = nil end
  return n - max
end
function DR.CapList(t, max)
  if type(t) ~= "table" or #t <= max then return 0 end
  local drop = #t - max
  for i = 1, #t - drop do t[i] = t[i + drop] end
  for i = #t - drop + 1, #t do t[i] = nil end
  return drop
end
DR.MAX_ERRORS, DR.MAX_ASKS, DR.MAX_BLOCKS = 100, 20, 300

-- Every error inside DingRush lands here: counted in DingRushLog.errors (tools read it after a /reload) and
-- said once per distinct message.
function DR:Error(where, err, quiet) -- quiet (new #133): saved and counted, not said in chat
  local msg = tostring(err)
  local key = where .. ": " .. msg:gsub("^.-DingRush\\", "")
  local log = DingRushLog and DingRushLog.errors
  if not log then -- #852: raised while the files load; Saved.lua writes it once DingRushLog exists
    DR.earlyErrors = DR.earlyErrors or {}
    if #DR.earlyErrors < 20 then DR.earlyErrors[#DR.earlyErrors + 1] = { where, err, quiet } end
    return
  end
  if log then
    local e = log[key]
    if not e then
      e = { n = 0, first = time(), where = where }
      log[key] = e
      DR.CapKeyed(log, DR.MAX_ERRORS, "last") -- #96: a message with changing numbers can't grow the file for ever
      if not quiet then say("|cffff6060error|r in " .. key .. " (saved; shown once)") end
    end
    e.n = e.n + 1
    e.last = time()
    -- #180: "C stack overflow" and "script ran too long" name nothing; keep the call stack the first time
    if not e.stack and debugstack and (msg:find("stack overflow", 1, true) or msg:find("script ran too long", 1, true)) then
      local ok, st = pcall(debugstack, 3, 40, 40)
      if ok and st then e.stack = tostring(st):sub(1, 4000) end
    end
  end
end

-- #104: the game blocked (ADDON_ACTION_BLOCKED: in combat or tainted) or forbade (ADDON_ACTION_FORBIDDEN) a protected
-- call. When it names DingRush, the function, time and combat state go to DingRushLog.errors. (/console taintLog 1
-- writes Logs\taint.log with the full stack.)
function DR.ActionBlocked(event, addon, fn)
  if DR.Plain(addon) ~= "DingRush" then return false end
  if DR.Stream and DR.Stream.Blocked and DR.Stream.Blocked(addon, fn) then return true end -- #504: Go live's own, handled
  local combat = (InCombatLockdown and InCombatLockdown()) and true or false
  DR:Error(event, string.format("%s, in combat: %s", tostring(DR.Plain(fn) or "?"), combat and "yes" or "no")) -- #786: no time, it is the key
  return true
end
DR:On("ADDON_ACTION_BLOCKED", function(_, addon, fn) DR.ActionBlocked("ADDON_ACTION_BLOCKED", addon, fn) end)
DR:On("ADDON_ACTION_FORBIDDEN", function(_, addon, fn) DR.ActionBlocked("ADDON_ACTION_FORBIDDEN", addon, fn) end)

-- Forever (Mainline API) returns "secret values" for some unit queries in combat (GetUnitSpeed, for one); comparing
-- or doing arithmetic on them throws and taints. DR.Plain(v): nil for a secret, else v.
function DR.Plain(v)
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

-- new #115: a zone's name for the player, never "map N"; "an unnamed zone" for nil or an empty name. Cached per id
-- (an unnamed one is asked again).
local zoneNames, zoneFn = {}, nil
function DR.ZoneName(map)
  if map == nil then return "an unnamed zone" end
  local fn = C_Map and C_Map.GetMapInfo
  if fn ~= zoneFn then zoneNames, zoneFn = {}, fn end -- a replaced client function (a test's) starts the cache over
  local n = zoneNames[map]
  if n then return n end
  local ok, info = pcall(function() return C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map) end)
  n = ok and type(info) == "table" and type(info.name) == "string" and info.name ~= "" and info.name or nil
  if n then zoneNames[map] = n return n end
  return "an unnamed zone"
end

-- new #115: a level as the player reads it: one decimal, FLOORED (42.57 -> "42.5", 37.96 -> "37.9"), no ".0"
-- (38.0 -> "38"). The epsilon keeps 39.5 from reading 39.4 after float noise.
function DR.Lv(x)
  x = tonumber(x)
  if not x then return "?" end
  local t = math.floor(x * 10 + 1e-6) / 10
  if t == math.floor(t) then return string.format("%d", t) end
  return string.format("%.1f", t)
end

-- One rule for "this NPC attacks you". QuestieDB's friendlyToFaction with your side's letter is friendly, another side's hostile.
-- None is hostile, except the neutral towns' Enforcers (NEUTRAL_GUARD.IDS, or a name starting with a town's) at MIN_LEVEL or
-- above. A name's last word is no test: Scourge Guard, Crimson Bodyguard and the dungeons' guards are faction-less and hostile.
DR.NEUTRAL_GUARD = { MIN_LEVEL = 56, IDS = { [275035] = true, [275055] = true, [275067] = true, [275077] = true },
  TOWNS = { "Booty Bay ", "Everlook ", "Gadgetzan ", "Ratchet " } }
-- One reused info table for the index loops (no table per call); fr nil means "none known" (stored as false: not
-- read again).
local hostileInfo, noInfo = {}, {}
function DR.HostileInfo(fr, name, lo, hi)
  hostileInfo.fr, hostileInfo.name, hostileInfo.lo, hostileInfo.hi = (fr == nil) and false or fr, name, lo, hi
  return hostileInfo
end
local function npcField(id, field)
  local D = _G.NpcDB
  if not (id and type(D) == "table" and type(D.Get) == "function") then return nil end
  local ok, v = pcall(D.Get, id, field)
  return ok and v or nil
end
-- -> true | false. info = {fr, name, lo, hi} when the caller has them (a test's index rows), else NpcDB's; side "A"
-- or "H" (default: yours).
function DR.IsHostileNPC(id, info, side)
  info = type(info) == "table" and info or noInfo
  if not side then
    local f = UnitFactionGroup and UnitFactionGroup("player")
    side = f == "Horde" and "H" or "A"
  end
  local fr = info.fr
  if fr == nil then fr = npcField(id, "friendlyToFaction") end
  if type(fr) == "string" and fr ~= "" then return not fr:find(side, 1, true) end
  local hi = tonumber(info.hi) or tonumber(npcField(id, "maxLevel")) or tonumber(info.lo) or tonumber(npcField(id, "minLevel")) or 0
  if hi < DR.NEUTRAL_GUARD.MIN_LEVEL then return true end -- (most: no name read)
  if id and DR.NEUTRAL_GUARD.IDS[id] then return false end
  local name = info.name or npcField(id, "name")
  if type(name) == "string" then
    for _, town in ipairs(DR.NEUTRAL_GUARD.TOWNS) do
      if name:sub(1, #town) == town then return false end
    end
  end
  return true
end

-- #186: shared helpers; a module says `local num = DR.U.num`. A module whose own copy differs on purpose keeps it,
-- with a comment saying so (a Python test looks for the comment).
DR.U = {}
do
  local U = DR.U
  -- a plain number (secret: nil), a numeric string converted, else nil
  function U.num(v) v = DR.Plain(v); return type(v) == "number" and v or tonumber(v) end
  -- the player's level as a plain number; a secret read keeps the last readable one (1 before the first)
  local lastLevel = 1
  function U.level()
    local v = DR.Plain(UnitLevel and UnitLevel("player"))
    if type(v) == "number" then lastLevel = v end
    return lastLevel
  end
  -- a point table with map, x and y that is not 0, 0
  function U.hasPos(s) return s and s.map and s.x and s.y and not (s.x == 0 and s.y == 0) end
  function U.settings() return DingRushDB and DingRushDB.settings or {} end
  -- a player flag (UnitOnTaxi, UnitAffectingCombat...) as a plain boolean; an error or a secret reads as false
  function U.flag(f)
    if not f then return false end
    local ok, v = pcall(f, "player")
    return ok and DR.Plain(v) and true or false
  end
  -- fn(...) in a pcall with its first result plain (nil for an error, a non-function or a secret)
  function U.call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if not ok then return nil end
    return DR.Plain(v)
  end
  -- vendor row i as name, price, stackCount, numAvailable (plain, each nil when unread). The Forever client (71309) has only
  -- C_MerchantFrame.GetItemInfo (a table); older clients only the global. Neither: nothing, no error (#664)
  function U.merchantItem(i)
    local C = C_MerchantFrame
    if C and C.GetItemInfo then
      local ok, t = pcall(C.GetItemInfo, i)
      if ok and type(t) == "table" then return DR.Plain(t.name), U.num(t.price), U.num(t.stackCount), U.num(t.numAvailable) end
    end
    if GetMerchantItemInfo then
      local ok, name, _, price, stack, left = pcall(GetMerchantItemInfo, i)
      if ok then return DR.Plain(name), U.num(price), U.num(stack), U.num(left) end
    end
  end
  -- GetTrainerServiceInfo's order differs between clients (Forever: name, type, icon, level, rank; others: name, rank,
  -- type): the type is the return that is one of three words. Returns name, type word, rank text (#306)
  local TRAINER_TYPES = { available = true, unavailable = true, used = true }
  function U.trainerService(a, b, c, _, e)
    a, b, c, e = DR.Plain(a), DR.Plain(b), DR.Plain(c), DR.Plain(e)
    local t = (TRAINER_TYPES[b] and b) or (TRAINER_TYPES[c] and c) or nil
    local rank = (TRAINER_TYPES[b] and e) or (TRAINER_TYPES[c] and b) or nil
    return a, t, type(rank) == "string" and rank or nil
  end
end

-- #127: requiredRaces bits, as QuestieDB's raceMaskById gives them. Race IDs 1-26 use bit raceID - 1; Forever's
-- Skyborne (95 Alliance, 96 Horde) use bits 32 and 33, so 2^(raceID - 1) is wrong for them. Masks above 2^31 do
-- not survive bit.band (32-bit in WoW): test them with arithmetic only (exact in doubles up to 2^53).
DR.SKYBORNE_BITS = { [95] = 2 ^ 32, [96] = 2 ^ 33 }
DR.FACTION_RACES = { Alliance = 1 + 4 + 8 + 64 + 2 ^ 32, Horde = 2 + 16 + 32 + 128 + 2 ^ 33 }
function DR.RaceMask(raceID)
  local id = tonumber(raceID)
  if not id then return 0 end
  local E = _G.LibQuestieDB and _G.LibQuestieDB.Enum
  local m = E and type(E.raceMaskById) == "table" and tonumber(E.raceMaskById[id])
  if m and m > 0 then return m end
  if DR.SKYBORNE_BITS[id] then return DR.SKYBORNE_BITS[id] end
  if id >= 1 and id <= 26 then return 2 ^ (id - 1) end
  return 0
end

-- Some bit is set in both masks (up to bit 52).
function DR.MaskOverlaps(a, b)
  a, b = tonumber(a) or 0, tonumber(b) or 0
  local bitv = 1
  while b > 0 and a > 0 and bitv <= 2 ^ 52 do
    if b % (2 * bitv) >= bitv then
      if a % (2 * bitv) >= bitv then return true end
      b = b - bitv
    end
    bitv = bitv * 2
  end
  return false
end

-- One compact look for every DingRush hover (#82): a short title, grey label / white value rows, notes wrapped at
-- ~300 px (GameTooltip has no max width: Note breaks text itself, NOTE_CHARS ~ 300 px at 12 px). Every function takes
-- the tooltip first and tolerates a bare fake (AddLine only) and a secret value (skipped).
DR.Tip = {}
do
  local Tip = DR.Tip
  Tip.NOTE_CHARS = 46
  Tip.GREY, Tip.WHITE, Tip.GOLD, Tip.NOTE = { 0.62, 0.62, 0.62 }, { 1, 1, 1 }, { 1, 0.82, 0 }, { 0.8, 0.8, 0.8 }
  local function plain(v)
    v = DR.Plain(v)
    if v == nil then return nil end
    return tostring(v)
  end
  -- text without colour codes
  function Tip.Strip(text)
    return (tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
  end
  -- visible characters (UTF-8 aware, no colour codes)
  function Tip.Len(s)
    s = Tip.Strip(s)
    return utf8 and utf8.len(s) or #s
  end
  -- word-wrap at `chars` visible characters (colour codes cost nothing); returns the pieces.
  function Tip.Wrap(text, chars)
    text = plain(text)
    if not text or text == "" then return {} end
    chars = chars or Tip.NOTE_CHARS
    local out, cur, curLen = {}, "", 0
    for word in text:gmatch("%S+") do
      local len = Tip.Len(word)
      if curLen > 0 and curLen + 1 + len > chars then
        out[#out + 1] = cur
        cur, curLen = word, len
      else
        cur, curLen = (curLen > 0 and (cur .. " ") or "") .. word, curLen + (curLen > 0 and 1 or 0) + len
      end
    end
    if curLen > 0 then out[#out + 1] = cur end
    return out
  end
  -- The header: one line, no colour codes; wrap = true only when the title IS the point (a cut row's full text).
  function Tip.Title(tt, text, wrap, color)
    text = plain(text)
    if not (tt and text) then return end
    text = Tip.Strip(text)
    local c = color or Tip.WHITE
    if tt.SetText then tt:SetText(text, c[1], c[2], c[3], 1, wrap and true or false)
    elseif tt.AddLine then tt:AddLine(text, c[1], c[2], c[3]) end
  end
  -- A section heading inside a tooltip whose title is already set.
  function Tip.Head(tt, text)
    text = plain(text)
    if tt and tt.AddLine and text then tt:AddLine(text, Tip.GOLD[1], Tip.GOLD[2], Tip.GOLD[3]) end
  end
  -- label (grey, left) | value (white or `color`, right)
  function Tip.Row(tt, label, value, color)
    label, value = plain(label), plain(value)
    if not (tt and label and value) then return end
    local c = color or Tip.WHITE
    if tt.AddDoubleLine then
      tt:AddDoubleLine(label, value, Tip.GREY[1], Tip.GREY[2], Tip.GREY[3], c[1], c[2], c[3])
    elseif tt.AddLine then
      tt:AddLine(label .. ": " .. value, c[1], c[2], c[3])
    end
  end
  -- A Row when label and value fit one line (~300 px), else the label as a heading and the value as a note under it.
  function Tip.Item(tt, label, value, color)
    label, value = plain(label), plain(value)
    if not (tt and label and value) then return end
    if Tip.Len(label) + Tip.Len(value) <= Tip.NOTE_CHARS + 10 then return Tip.Row(tt, label, value, color) end
    if tt.AddLine then tt:AddLine(label, 1, 1, 1) end
    Tip.Note(tt, value, color, Tip.NOTE_CHARS + 14) -- one line when it can, so no orphan word
  end
  -- Small text, broken at ~300 px; color defaults to light grey.
  function Tip.Note(tt, text, color, chars)
    if not (tt and tt.AddLine) then return end
    local c = color or Tip.NOTE
    for _, piece in ipairs(Tip.Wrap(text, chars)) do tt:AddLine(piece, c[1], c[2], c[3]) end
  end
  -- One line added to another addon's or the game's tooltip (an item's): the tooltip wraps it itself.
  function Tip.Line(tt, text, color)
    text = plain(text)
    if not (tt and tt.AddLine and text) then return end
    local c = color or Tip.NOTE
    tt:AddLine(text, c[1], c[2], c[3], true)
  end
  function Tip.Gap(tt)
    if tt and tt.AddLine then tt:AddLine(" ") end
  end
  -- Tip list entries: a string, {note = text[, color = c]} or {text} is a Note; {label, value[, color]} an Item (a Row
  -- when it fits); {head = ...} a heading; {gap = true} a blank line; {title = ...} is for the caller (Tip.TitleOf).
  function Tip.Lines(tt, list)
    for _, l in ipairs(list or {}) do
      if type(l) == "table" then
        if l.head then Tip.Head(tt, l.head)
        elseif l.gap then Tip.Gap(tt)
        elseif l.note then Tip.Note(tt, l.note, l.color)
        elseif l[2] ~= nil then Tip.Item(tt, l[1], l[2], l[3])
        elseif l[1] ~= nil then Tip.Note(tt, l[1], l.color) end
      elseif l ~= nil then
        Tip.Note(tt, l)
      end
    end
  end
  function Tip.TitleOf(list)
    for _, l in ipairs(list or {}) do
      if type(l) == "table" and l.title then return l.title end
    end
  end
end

-- Player run speed in yd/s, or nil when unknown (secret in combat).
function DR.Speed()
  if not GetUnitSpeed then return nil end
  local ok, s = pcall(GetUnitSpeed, "player")
  if not ok then return nil end
  s = DR.Plain(s)
  return type(s) == "number" and s or nil
end

-- fn(...) as a plain number, or nil when the API is missing, throws, or gives a secret value.
function DR.Num(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if not ok then return nil end
  v = DR.Plain(v)
  return type(v) == "number" and v or nil
end

-- Health and mana of a unit in whole percent, nil when unreadable (secret in combat on some
-- clients, no mana bar, unit missing).
function DR.HealthPct(unit)
  local cur, mx = DR.Num(UnitHealth, unit or "player"), DR.Num(UnitHealthMax, unit or "player")
  if not cur or not mx or mx <= 0 then return nil end
  return math.floor(cur / mx * 100 + 0.5)
end
function DR.ManaPct(unit)
  local mx = DR.Num(UnitPowerMax, unit or "player", 0) -- 0 = Enum.PowerType.Mana
  if not mx or mx <= 0 then return nil end
  local cur = DR.Num(UnitPower, unit or "player", 0)
  if not cur then return nil end
  return math.floor(cur / mx * 100 + 0.5)
end

local plain = DR.U.call
-- #49: the one drop-rate default and Beta prior (#278: the world's 40 %, tools/spawndrops.py DEFAULT_RATE, a prior
-- worth 10 kills), read by Router, Live, the navigator's ad-hoc rate and the waste check.
-- #261: DR.DropK is registered (DropK); every reader takes the value from it.
DR.DropK = { DEFAULT_P = 0.40, PRIOR_N = 10 }
-- Posterior mean of a drop chance: prior p (default DropK.DEFAULT_P) worth pn kills, updated with `kills` and `drops`.
function DR.DropPosterior(p, pn, kills, drops)
  p, pn = tonumber(p) or DR.DropK.DEFAULT_P, tonumber(pn) or DR.DropK.PRIOR_N
  kills, drops = math.max(0, tonumber(kills) or 0), math.max(0, tonumber(drops) or 0)
  return math.max(0.01, math.min(1, (math.min(1, p) * pn + drops) / (pn + kills)))
end
-- The kills and drops Live counted that are NOT already inside a route objective's shipped p. rate = Live:ObjectiveRate
-- (kills, drops, and k0/d0, what was counted when this route was loaded: it was ingested, so it is in spec.k / spec.d);
-- spec.k / spec.d = the measured kills and drops behind p (older routes: pn - prior kills, drops unknown).
function DR.DropCounts(spec, rate)
  local k, d = tonumber(rate and rate.kills) or 0, tonumber(rate and rate.drops) or 0
  local k0, d0 = tonumber(rate and rate.k0) or 0, tonumber(rate and rate.d0) or 0
  if type(spec) == "table" then
    local sk = tonumber(spec.k) or math.max(0, (tonumber(spec.pn) or DR.DropK.PRIOR_N) - DR.DropK.PRIOR_N)
    if sk > 0 then
      local sd = tonumber(spec.d)
      k = k - math.min(k0, sk)
      d = d - math.min(d0, sd or d0)
    end
  end
  return math.max(0, k), math.max(0, d)
end

-- #94: are enemy nameplates on? The nameplateShowEnemies CVar: true, false, or nil when it can't be
-- read (then nothing is assumed). Without them, an empty plate list says nothing about the world.
function DR.PlatesOn()
  local fn = (C_CVar and C_CVar.GetCVar) or _G.GetCVar
  local v = plain(fn, "nameplateShowEnemies")
  if v == nil then return nil end
  return v == true or v == 1 or v == "1"
end
-- The nameplates in view: { {unit, guid, npc, name, level, dead, tapped, player, party, hostile} }, every field
-- secret-guarded (nil when unreadable). For the Recorder (tapped mobs in a fight) and Live (contested areas).
function DR.Plates()
  local out = {}
  local units = {}
  if C_NamePlate and C_NamePlate.GetNamePlates then
    local ok, list = pcall(C_NamePlate.GetNamePlates)
    if ok and type(list) == "table" then
      for _, p in ipairs(list) do
        local u = type(p) == "table" and (p.namePlateUnitToken or (p.UnitFrame and p.UnitFrame.unit))
        u = DR.Plain(u)
        if type(u) == "string" then units[#units + 1] = u end
      end
    end
  end
  if #units == 0 and UnitExists then
    for i = 1, 40 do
      local u = "nameplate" .. i
      if plain(UnitExists, u) then units[#units + 1] = u end
    end
  end
  for _, u in ipairs(units) do
    local guid = plain(UnitGUID, u)
    local npc
    if type(guid) == "string" then
      local kind, _, _, _, _, id = strsplit("-", guid)
      if kind == "Creature" or kind == "Vehicle" then npc = tonumber(id) end
    end
    local name = plain(UnitName, u)
    out[#out + 1] = {
      unit = u, guid = type(guid) == "string" and guid or nil, npc = npc,
      name = type(name) == "string" and name or nil,
      level = plain(UnitLevel, u),
      dead = plain(UnitIsDead, u) and true or false,
      tapped = plain(UnitIsTapDenied, u) and true or false,
      player = plain(UnitIsPlayer, u) and true or false,
      party = (plain(UnitInParty, u) or plain(UnitInRaid, u)) and true or false,
      hostile = plain(UnitCanAttack, "player", u) and true or false,
    }
  end
  return out
end

-- The router when it is loaded with a version 2 route, else nil.
function DR.RouterOn()
  local R = DR.Router
  if not (R and R.Loaded) then return nil end
  local ok, on = pcall(R.Loaded, R)
  return (ok and on) and R or nil
end

-- The route's Monte Carlo XP/h band: p10, p50, p90 (numbers), or nil for a version 1 route.
-- From DR.Router:Band() (three numbers or a {p10, p50, p90} table), else route.band.
function DR.Band(route)
  local p10, p50, p90
  local R = DR.RouterOn()
  if R and R.Band then
    local ok, a, b, c = pcall(R.Band, R)
    if ok and type(a) == "table" then p10, p50, p90 = a.p10, a.p50, a.p90
    elseif ok then p10, p50, p90 = a, b, c end
  end
  if not tonumber(p50) and type(route) == "table" and type(route.band) == "table" then
    p10, p50, p90 = route.band.p10, route.band.p50, route.band.p90
  end
  p10, p50, p90 = tonumber(p10), tonumber(p50), tonumber(p90)
  if not p50 then return nil end
  return p10 or p50, p50, p90 or p50
end

-- The plan's XP an hour (the panel's Plan, the behind-plan tip, the level ETA's fallback). A live route plays the V6 plan's
-- stay rate (Plan.StayXPH), else the band's P50 / route.xph.plan / the router's predictedXPH (#493: one window, K.LINE_SEC).
function DR.PlanXPH(route)
  local r = type(route) == "table" and route or {}
  local live = r.source == "live" and type(r.live) == "table" and r.live or nil
  local Pl = DR.Plan
  if live and Pl and Pl.StayXPH then
    local v = Pl.StayXPH()
    if v and v > 0 then return v end
  end
  local _, p50 = DR.Band(r)
  if p50 then return p50 end
  local x = type(r.xph) == "table" and tonumber(r.xph.plan) or nil
  if x then return x end
  local pred = tonumber(r.predictedXPH)
  if pred then return pred end
  local xp, sec = live and tonumber(live.xp), live and tonumber(live.sec)
  if xp and sec and Pl and Pl.XPRate and DR.Replan and DR.Replan.LineXPH then
    return DR.Replan.LineXPH(xp, sec, Pl.XPRate(tonumber(live.level) or 1, "router"))
  end
  return pred
end

-- "Behind plan": below P10 of the band; version 1 routes (no band): below 80 % of DR.PlanXPH.
-- `kind` (optional, a step or calibration type, V4): the band assumes the plan's average mix, so xph is first scaled
-- by factor(kind) / factor.
function DR.BehindPlan(xph, route, kind)
  if not tonumber(xph) then return false end
  local R = DR.Router
  local c = type(route) == "table" and type(route.calib) == "table" and route.calib or nil
  if kind and R and R.CalibFor and c and tonumber(c.factor) and tonumber(c.factor) > 0 then
    xph = xph * R:CalibFor(kind, route) / tonumber(c.factor)
  end
  local p10 = DR.Band(route)
  if p10 then return xph < p10 end
  local pred = DR.PlanXPH(route)
  return pred ~= nil and xph < 0.8 * pred
end

-- #234: the frame's side: the main thread, or the window's refresh in slices (DR.UI's coroutine, run from the main
-- thread a slice a frame). There work for the jobs is queued (Roads.Async, Craft.JOBS.On), not made where asked.
function DR.FrameSide()
  local co, main = coroutine.running()
  if co == nil or main == true then return true end
  local U = DR.UI
  return U ~= nil and U.InSlices ~= nil and U.InSlices(co) or false
end

-- Wrap a callback (timers, OnUpdate) so an error is recorded, not thrown. #180: in debug mode (DR.Perf.On) each run is
-- timed into DR.Perf as "cb: <where>" (apart from DR.Perf.Time sections of that name); off, it costs one Perf.On().
function DR.Safe(where, fn)
  -- (`where` is the closure's first upvalue: tests/block_perf177.lua reads a ticker's name from it)
  return function(...)
    local name = where
    local Perf = DR.Perf
    if Perf and Perf.On() then
      local key = "cb: " .. name
      local outer = Perf.Enter(key) -- new #108: the frame's entry point, for the slowest runs inside it
      local m0, t0 = Perf.Mem(), Perf.Clock()
      local ok, err = pcall(fn, ...)
      local t1, m1 = Perf.Clock(), Perf.Mem()
      if t0 and t1 then Perf.Add(key, t1 - t0, m0 and m1 and (m1 - m0) or nil) end
      Perf.Leave(outer)
      if not ok then DR:Error(where, err) end
      return
    end
    local ok, err = pcall(fn, ...)
    if not ok then DR:Error(where, err) end
  end
end

-- Section timing in debug mode (/dr debug); off, DR.Perf.Time(where, fn, ...) is a plain call of fn. On, it keeps per `where` in
-- DingRushLog.perf the runs, total ms, slowest run and KB allocated; /dr perf says it, /dr perf reset clears it. Game API calls
-- are not counted (wrapping would taint Blizzard's code): tests/block_perf177.lua.
do
  local Perf = { WARN_MS = 50 }
  DR.Perf = Perf
  local clock = function() return debugprofilestop and debugprofilestop() or nil end
  function Perf.On()
    local db = DingRushDB
    return type(db) == "table" and type(db.settings) == "table" and db.settings.debug == true and debugprofilestop ~= nil
  end
  -- #180: DingRushLog.perf holds at most MAX_KEYS entries (every callback and event is timed in debug mode): when
  -- full, a new key takes the place of the entry with the smallest slowest run, if the new run was slower than that
  Perf.MAX_KEYS = 80
  local function room(perf, ms)
    local n, low, lowk = 0, nil, nil
    for k, v in pairs(perf) do
      n = n + 1
      local w = type(v) == "table" and tonumber(v.worst) or 0
      if not low or w < low then low, lowk = w, k end
    end
    if n < Perf.MAX_KEYS then return true end
    if lowk ~= nil and ms > low then perf[lowk] = nil; return true end
    return false
  end
  function Perf.Add(where, ms, kb)
    local log = DingRushLog
    if type(log) ~= "table" or type(ms) ~= "number" then return end
    if type(log.perf) ~= "table" then log.perf = {} end
    local e = log.perf[where]
    if type(e) ~= "table" then
      if not room(log.perf, ms) then return end
      e = { n = 0, sum = 0, worst = 0 }; log.perf[where] = e
    end
    e.n, e.sum = e.n + 1, e.sum + ms
    if type(kb) == "number" and kb > 0 then e.kb = (e.kb or 0) + kb end
    if ms > (e.worst or 0) then
      e.worst, e.at = ms, time and time() or nil
      -- new #108: what that run was part of (the frame's callback or event) and the last change before it
      local by, after = Perf.ctx ~= where and Perf.ctx or nil, Perf.Cause()
      e.by, e.after = by, after
      -- #132: not in chat unless `/dr perf chat` asked for it: a hitch is data for /dr perf, not noise for the player
      if ms >= Perf.WARN_MS and Perf.chat then
        DR:Debug(string.format("%s took %.0f ms (the slowest so far)%s", where, ms, Perf.Why(by, after)))
      end
    end
  end
  -- new #108: the entry point of the frame now running (DR.Safe's "cb: name", the dispatch's "event: NAME"): the first
  -- one entered. Perf.Enter returns the previous one, for Perf.Leave
  function Perf.Enter(key)
    local was = Perf.ctx
    if was == nil then Perf.ctx = key end
    return was
  end
  function Perf.Leave(was) Perf.ctx = was end
  -- new #108: the last event that moved a change counter (DR.Gen) and when
  function Perf.Bumped(ev)
    Perf.bumpEv, Perf.bumpT = ev, GetTime and GetTime() or nil
  end
  function Perf.Cause()
    local ev, t = Perf.bumpEv, Perf.bumpT
    if not ev then return nil end
    local now = GetTime and GetTime() or nil
    local ago = t and now and now - t or nil
    return ago and string.format("%s %.1f s before", ev, ago) or ev
  end
  function Perf.Why(by, after)
    if not (by or after) then return "" end
    return " (" .. (by and ("in " .. by) or "") .. ((by and after) and ", " or "") .. (after and ("after " .. after) or "") .. ")"
  end
  local unpackT = table.unpack or unpack
  local function pack(...) return { n = select("#", ...), ... } end
  local function mem() return collectgarbage and collectgarbage("count") or nil end
  Perf.Mem, Perf.Clock = mem, clock
  function Perf.Time(where, fn, ...)
    if not Perf.On() then return fn(...) end
    local m0, t0 = mem(), clock()
    local r = pack(fn(...))
    local t1, m1 = clock(), mem()
    if t0 and t1 then Perf.Add(where, t1 - t0, m0 and m1 and (m1 - m0) or nil) end
    return unpackT(r, 1, r.n)
  end
  -- fn for DR.Perf.Time when Perf is there, else a plain call (for the files' own `local T = DR.Perf.T()`)
  local function plain(_, fn, ...) return fn(...) end
  function Perf.T() return Perf.Time or plain end
  -- the lines /dr perf prints: slowest first
  function Perf.Lines()
    local log = DingRushLog
    local list = {}
    for where, e in pairs(type(log) == "table" and type(log.perf) == "table" and log.perf or {}) do
      if type(e) == "table" and tonumber(e.n) and e.n > 0 then list[#list + 1] = { where = where, e = e } end
    end
    table.sort(list, function(a, b) return (a.e.worst or 0) > (b.e.worst or 0) end)
    local out = {}
    for _, x in ipairs(list) do
      local e = x.e
      out[#out + 1] = string.format("%s: %d runs, average %.1f ms, slowest %.0f ms%s%s%s", x.where, e.n, e.sum / e.n,
        e.worst or 0, (tonumber(e.kb) and e.kb > 0) and string.format(", %.0f KB a run", e.kb / e.n) or "",
        e.at and date and (" at " .. date("%H:%M:%S", e.at)) or "",
        Perf.Why(type(e.by) == "string" and e.by or nil, type(e.after) == "string" and e.after or nil))
    end
    return out
  end
end

-- #177: change counters (DR.Gen) and the snapshots kept by them; a cache keyed on a counter is good until it moves.
do
  -- #180: the counters are bumped here (Core loads first, so these run before every other module's handler of the same
  -- event); step is bumped by DR.Gen.Bump("step") where the route step changes. A memo keyed on Gen.Key("quest", "bag")
  -- is good until one of them moves.
  local Gen = { quest = 0, bag = 0, skills = 0, equip = 0, step = 0, zone = 0, level = 0, group = 0, money = 0 }
  DR.Gen = Gen
  function Gen.Bump(k) Gen[k] = (Gen[k] or 0) + 1 end
  -- Gen.Key("quest") is the number; Gen.Key("quest", "bag") a string "q:b"; Gen.Key() every counter's
  function Gen.Key(a, ...)
    if a == nil then
      return Gen.quest .. ":" .. Gen.bag .. ":" .. Gen.skills .. ":" .. Gen.equip .. ":" .. Gen.step .. ":" .. Gen.zone
        .. ":" .. Gen.level .. ":" .. Gen.group .. ":" .. Gen.money
    end
    if select("#", ...) == 0 then return Gen[a] or 0 end
    local str = tostring(Gen[a] or 0)
    for i = 1, select("#", ...) do str = str .. ":" .. tostring(Gen[(select(i, ...))] or 0) end
    return str
  end
  local EVENTS = {
    quest = { "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "UNIT_QUEST_LOG_CHANGED" },
    bag = { "BAG_UPDATE_DELAYED", "PLAYERBANKSLOTS_CHANGED" },
    skills = { "SKILL_LINES_CHANGED", "CHAT_MSG_SKILL", "TRADE_SKILL_LIST_UPDATE", "NEW_RECIPE_LEARNED",
      "LEARNED_SPELL_IN_TAB", "SPELLS_CHANGED" },
    equip = { "PLAYER_EQUIPMENT_CHANGED" },
    zone = { "ZONE_CHANGED", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" },
    level = { "PLAYER_LEVEL_UP" },
    group = { "GROUP_ROSTER_UPDATE" },
    money = { "PLAYER_MONEY" },
  }
  Gen.EVENTS = EVENTS
  for k, evs in pairs(EVENTS) do
    for _, ev in ipairs(evs) do
      DR:On(ev, function()
        Gen[k] = Gen[k] + 1
        DR.Perf.Bumped(ev) -- new #108: /dr perf says the last change before a slowest run
      end)
    end
  end
  local kept = { gen = -1, n = -1, list = { n = 0 } }
  -- C_QuestLog.GetInfo of every log entry (1..n, false for none) as {n, [k] = info}, kept while DR.Gen.quest and the
  -- entry count stay. The infos are the game's tables: read them, never change them.
  function DR.QuestLogInfos()
    local QL = C_QuestLog
    if not (QL and QL.GetNumQuestLogEntries and QL.GetInfo) then return { n = 0 } end
    local n = tonumber(DR.Plain((QL.GetNumQuestLogEntries()))) or 0
    if kept.gen == Gen.quest and kept.n == n and kept.getInfo == QL.GetInfo then return kept.list end
    local list = { n = n }
    for k = 1, n do list[k] = QL.GetInfo(k) or false end
    kept.gen, kept.n, kept.list, kept.getInfo = Gen.quest, n, list, QL.GetInfo
    return list
  end
  -- #186: the quest IDs in the log (no headers, plain numbers) as a new list, from that snapshot
  function DR.LogQuestIds()
    local infos, out = DR.QuestLogInfos(), {}
    for k = 1, infos.n do
      local info = infos[k]
      local q = info and not info.isHeader and DR.Plain(info.questID)
      if type(q) == "number" then out[#out + 1] = q end
    end
    return out
  end
end

-- #186: DR.Bags(last, first) is every filled slot of bags first..last (default 0..4) as {bag, slot, info} (info: the table of
-- C_Container.GetContainerItemInfo), in bag and slot order, kept while DR.Gen.bag stays. Picking up or locking an item
-- changes info.isLocked without a bag event: a feature needing the lock (selling) reads the slot itself. Read only.
do
  local kept = {}
  function DR.Bags(last, first)
    last = last or 4
    local key = first and (first .. ":" .. last) or last
    local CC = C_Container
    local getN = (CC and CC.GetContainerNumSlots) or GetContainerNumSlots
    local getInfo = CC and CC.GetContainerItemInfo
    local k = kept[key]
    if k and k.gen == DR.Gen.bag and k.getN == getN and k.getInfo == getInfo then return k.list end
    local list = {}
    if getN and getInfo then
      for bag = first or 0, last do
        local ok, n = pcall(getN, bag)
        n = ok and tonumber(DR.Plain(n)) or 0
        for slot = 1, n do
          local ok2, info = pcall(getInfo, bag, slot)
          if ok2 and type(info) == "table" then
            if DR.Live and DR.Live.Bound then DR.Live.Bound(bag, slot, info) end -- #765
            list[#list + 1] = { bag = bag, slot = slot, info = info }
          end
        end
      end
    end
    kept[key] = { gen = DR.Gen.bag, getN = getN, getInfo = getInfo, list = list }
    return list
  end
end

-- #177: GetItemInfo's answer for an item ID or link, kept once the game has the item (a name came back): item data
-- never changes in a session. An unknown item is asked again; a new GetItemInfo function (a test's stub) starts over.
do
  local kept, keptFn = {}, nil
  local unpackT = table.unpack or unpack
  local function pack(...) return { n = select("#", ...), ... } end
  function DR.ItemInfo(x)
    local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not f or x == nil then return nil end
    if f ~= keptFn then kept, keptFn = {}, f end
    local r = kept[x]
    if r then return unpackT(r, 1, r.n) end
    r = pack(f(x))
    if type(r[1]) == "string" and r[1] ~= "" then kept[x] = r end
    return unpackT(r, 1, r.n)
  end
end

local function dispatch(_, event, ...)
  local list = handlers[event]
  if not list then return end
  -- #180: in debug mode the whole dispatch of an event is timed ("event: NAME"); off, one Perf.On() call
  local Perf = DR.Perf
  local timed = Perf and Perf.On()
  local m0, t0, outer
  if timed then outer = Perf.Enter("event: " .. event); m0, t0 = Perf.Mem(), Perf.Clock() end
  for i = 1, #list do
    -- pcall: some event payloads can be secret values in combat; a failed handler must not take the others down
    local ok, err = pcall(list[i], event, ...)
    if not ok then DR:Error(event, err) end
  end
  if timed and t0 then
    local t1, m1 = Perf.Clock(), Perf.Mem()
    if t1 then Perf.Add("event: " .. event, t1 - t0, m0 and m1 and (m1 - m0) or nil) end
  end
  if timed then Perf.Leave(outer) end
end
frame:SetScript("OnEvent", dispatch)
-- Runs an event's handlers as if the client had fired it (#967: a trait event stands in for PLAYER_TALENT_UPDATE).
function DR.Emit(event, ...) dispatch(frame, event, ...) end

-- Player position: mapID, x, y (x and y in percent). Always three values, so DR.Pos() can go last in an argument list.
function DR.Pos()
  local map = C_Map.GetBestMapForUnit("player")
  if not map then return nil, nil, nil end
  map = DR.Plain(map) -- new #44: a secret map or position (scripted events, instances) reads as unknown
  if not map then return nil, nil, nil end
  local v = DR.Plain(C_Map.GetPlayerMapPosition(map, "player"))
  if not v then return map, nil, nil end
  local x, y = DR.Plain(v.x), DR.Plain(v.y)
  if not x and v.GetXY then x, y = v:GetXY(); x, y = DR.Plain(x), DR.Plain(y) end
  if not x or not y then return map, nil, nil end
  return map, x * 100, y * 100
end

function DR.Now()
  return GetTime() - (DR.t0 or GetTime())
end

local floor, format, concat, select, tostring, type = math.floor, string.format, table.concat, select, tostring, type

-- Append one record to the current session.
function DR:Rec(kind, ...)
  local s = self.session
  if not s then return end
  local parts = { kind, format("%.1f", self.Now()) }
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    -- new #44: a secret value (e.g. UnitIsAFK in a scripted event) can't be tested or printed: an empty field
    if issecretvalue and issecretvalue(v) then v = nil end
    if v == nil then
      v = ""
    elseif type(v) == "number" then
      v = (v == floor(v)) and tostring(v) or format("%.2f", v)
    elseif type(v) == "boolean" then
      v = v and "1" or "0"
    else
      v = (tostring(v):gsub("[,\r\n]", " "))
    end
    parts[#parts + 1] = v
  end
  s.recs[#s.recs + 1] = concat(parts, ",")
  local hook = self.recHook -- new #110: the kill factor's chain sees every record kind (Router's COST.OnRec)
  if hook then hook(kind) end
  local wr = self.recWrong -- #646: the "this is wrong" watch
  if wr then wr(kind, select(1, ...)) end
end

-- #153: locals for the later parts (DR._)
DR._ = {}
DR._.ADDON, DR._.say = ADDON, say
