-- Dungeon, part 5/5 (#153): the tiles (#177), loot rolls, a new run (#176), events, tips, /dr dungeon.
local _, DR = ...
local D = DR.Dungeon
local floor = math.floor
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
-- #153: the earlier parts' locals (D._)
local K = D.K
local DOT = D._.DOT
local say, now, num = D._.say, D._.now, D._.num
local myLevel, fmtK, fmtGain, slotLabel, listLine = D._.myLevel, D._.fmtK, D._.fmtGain, D._.slotLabel, D._.listLine
local run, bossLine = D._.run, D._.bossLine
-- The tiles' models are rebuilt only when what they read changed (#177): built every tick they cost ~2,300 game API calls
-- in Gnomeregan ("script ran too long"). D.Memo(slot, fn, ...) reruns fn when the state signature, the arguments (tables one
-- level deep) or the MEMO_SEC bucket change; D.Dirty() bumps it from the events below. A cached result is shared: read only.
do
  local MEMO_SEC = 10
  local gen = 0
  D.MEMO_SEC = MEMO_SEC
  -- D.Dirty(): everything, the kept item advice too. D.Dirty("state"): quests, kills and zones only (#845: a quest log
  -- update every second or two inside a dungeon must not score its loot again).
  function D.Dirty(what)
    gen = gen + 1
    if what ~= "state" and D.AdviceDirty then D.AdviceDirty() end
  end

  local function count(t)
    local n = 0
    if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end
    return n
  end

  -- the state signature, into out (an array) in place; returns its length
  local function state(out)
    local log = type(DingRushLog) == "table" and DingRushLog or nil
    local s = log and type(log.dungeon) == "table" and log.dungeon or nil
    local r = s and s.run
    local f = D.free
    local N = DR.Nav
    local n = log and log.nav
    local G = DR.Gear
    local gi = G and G.index
    local okH, here = pcall(D.Here, D)
    if D.party == nil and D.Party then pcall(D.Party) end -- #845: made here, not by the build (that was a second build)
    out[1], out[2], out[3], out[4] = gen, DingRushDungeons, log, s
    out[5], out[6], out[7], out[8] = s and s.key, s and s.runs, s and s.inside, r
    out[9], out[10], out[11] = type(r) == "table" and r.key, type(r) == "table" and count(r.killed), f
    out[12], out[13], out[14] = type(f) == "table" and count(f.killed), D.party, N and N.steps
    out[15], out[16], out[17] = N and N.route, type(n) == "table" and n.step, myLevel()
    out[18], out[19], out[20] = okH and here or false, D.ActiveTree() or false, gi or false
    out[21], out[22] = type(gi) == "table" and gi.done, floor(now() / MEMO_SEC)
    out[23] = s and s.mode or false -- new #42
    if D.adviceChecked then D.adviceChecked = nil elseif D.AdviceCheck then D.AdviceCheck() end -- (once per GearCardNow)
    out[24] = D.AdviceGen and D.AdviceGen() or 0 -- #845
    return 24
  end

  local function pack(...) return { n = select("#", ...), ... } end
  local unpack = table.unpack or unpack
  local memo = {}
  D.memo = memo
  local cur = {}

  local function sameArgs(m, ...)
    local na = select("#", ...)
    if na ~= m.args.n then return false end
    for i = 1, na do
      local a, b = select(i, ...), m.args[i]
      if type(a) == "table" and type(b) == "table" then
        for k, v in pairs(a) do if b[k] ~= v then return false end end
        for k in pairs(b) do if a[k] == nil then return false end end
      elseif a ~= b then
        return false
      end
    end
    return true
  end

  function D.Memo(slot, fn, ...)
    local k0 = state(cur)
    local m = memo[slot]
    local miss = m and m.miss or {} -- #845: what made the builds, by signature field (0: the arguments): /dr dungeon memo
    if m then
      local ok = true
      for i = 1, k0 do if m.sig[i] ~= cur[i] then ok = false; miss[i] = (miss[i] or 0) + 1 break end end
      if ok and sameArgs(m, ...) then
        m.hits = m.hits + 1
        m.hitsAll = (m.hitsAll or 0) + 1
        return unpack(m.res, 1, m.res.n)
      end
      if ok then miss[0] = (miss[0] or 0) + 1 end
    end
    local was = D.scope
    D.scope = {}
    local got = pack(pcall(fn, ...))
    D.scope = was
    if not got[1] then error(got[2], 0) end
    local res = { n = got.n - 1 }
    for i = 2, got.n do res[i - 1] = got[i] end
    local args = pack(...)
    for i = 1, args.n do
      local a = args[i]
      if type(a) == "table" then
        local c = {}
        for k, v in pairs(a) do c[k] = v end
        args[i] = c
      end
    end
    local sig = {}
    for i = 1, k0 do sig[i] = cur[i] end
    memo[slot] = { sig = sig, args = args, res = res, hits = 0, builds = ((m and m.builds) or 0) + 1, miss = miss,
      hitsAll = m and m.hitsAll or 0 }
    return unpack(res, 1, res.n)
  end
  D.MEMO_FIELDS = { "dirty", "data", "log", "mode", "mode key", "runs", "inside", "run", "run key", "kills", "free run",
    "free kills", "party", "steps", "route", "step", "level", "here", "talents", "gear index", "gear index done", "10 s", "mode kind", "item advice" }
  function D.MemoLines()
    local out = {}
    for slot, m in pairs(memo) do
      local why = {}
      for i, n in pairs(m.miss or {}) do why[#why + 1] = format("%s %d", i == 0 and "arguments" or tostring(D.MEMO_FIELDS[i] or i), n) end
      table.sort(why)
      out[#out + 1] = format("%s: %d builds, %d hits; rebuilt for: %s", tostring(slot), m.builds or 0, m.hitsAll or 0,
        #why > 0 and table.concat(why, ", ") or "-")
    end
    table.sort(out)
    return out
  end

  -- #845: the loot's advice made over frames, SLICE_MS a frame, never inside one paint. D.AdviceWarm() -> true while
  -- items are left (the card is then built from what is kept and painted again when all is in); nil where no frame clock is.
  local warm = {}
  D.warm = warm
  local function warmStep()
    warm.timer = nil
    local w, clock = warm.job, debugprofilestop
    if not (w and clock) then return end
    if w.gen ~= D.AdviceGen() then warm.job = nil return end -- (the next paint starts it again)
    local t0, ms = clock(), tonumber(D.ADVICE.SLICE_MS) or 6
    local was = D.scope
    D.scope = {}
    local ok, err = true, nil
    while w.i <= #w.list do
      ok, err = pcall(D.Advised, w.list[w.i])
      w.i = w.i + 1
      if not ok or clock() - t0 >= ms then break end
    end
    D.scope = was
    if not ok then DR:Error("dungeon advice", err) end
    if w.i > #w.list then
      w.done = true
      if DR.UI then DR.UI.dungeonDirty = true end
    else
      warm.timer = true
      C_Timer.After(0, DR.Safe("dungeon advice", warmStep))
    end
  end
  function D.AdviceWarm()
    D.AdviceCheck()
    D.adviceChecked = true
    local ms = tonumber(D.ADVICE.SLICE_MS) or 0
    if not (debugprofilestop and C_Timer and C_Timer.After) or ms <= 0 then return nil end
    local e = D:Active() or D:Here()
    if not (e and type(e.bosses) == "table") then return nil end
    local w, g = warm.job, D.AdviceGen()
    if not (w and w.gen == g and w.key == e.key) then
      local list, seen = {}, {}
      for _, b in ipairs(e.bosses) do
        for _, l in ipairs(type(b.loot) == "table" and b.loot or {}) do
          local item = tonumber(l[1])
          local a = item and not seen[item] and D.advice[item]
          if item and not seen[item] and not (a and a.gen == g) then list[#list + 1] = item end
          if item then seen[item] = true end
        end
      end
      w = { gen = g, key = e.key, list = list, i = 1, done = #list == 0 }
      warm.job = w
    end
    if w.done then return nil end
    if not warm.timer then
      warm.timer = true
      C_Timer.After(0, DR.Safe("dungeon advice", warmStep))
    end
    return true
  end

  function D.GearCardNow() return D.Memo("gear", D.GearCard, D.AdviceWarm()) end
  function D.QuestRowsNow(key, ordOf) return D.Memo("quests", D.QuestRows, key, type(ordOf) == "table" and ordOf or {}) end

  for _, ev in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "PLAYER_TALENT_UPDATE", "CHARACTER_POINTS_CHANGED",
    "ACTIVE_TALENT_GROUP_CHANGED" }) do
    DR:On(ev, function() D.Dirty() end)
  end
  -- #845: these change the tiles' rows, never an item's advice
  for _, ev in ipairs({ "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "UNIT_QUEST_LOG_CHANGED",
    "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "ENCOUNTER_END", "BOSS_KILL" }) do
    DR:On(ev, function() D.Dirty("state") end)
  end
  -- #845: the roster event comes every few seconds in a dungeon: the advice goes only when the party itself changed
  local function roster()
    local t = {}
    local okP, party = pcall(D.Party)
    for i, p in ipairs(okP and type(party) == "table" and party or {}) do
      t[i] = tostring(p.name) .. ":" .. tostring(p.class) .. ":" .. tostring(p.level) .. ":" .. tostring(p.role)
    end
    local sig = table.concat(t, ",")
    local same = sig == D.partySig
    D.partySig = sig
    D.Dirty(same and "state" or nil)
  end
  for _, ev in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_ROLES_ASSIGNED", "ROLE_CHANGED_INFORM" }) do DR:On(ev, roster) end
  -- #844: a loot burst (bag updates, loot windows) rebuilds the tiles once, after it and out of combat
  D.BAGS = D.BAGS or { DIRTY_SEC = 1 }
  local bagSoon
  local function bagBump()
    bagSoon = nil
    if InCombatLockdown and InCombatLockdown() then D.bagWait = true return end
    D.Dirty()
    if DR.UI then DR.UI.dungeonDirty = true end
  end
  local function bagDirty()
    if bagSoon then return end
    if not (C_Timer and C_Timer.After) then return bagBump() end
    bagSoon = true
    C_Timer.After(tonumber(D.BAGS.DIRTY_SEC) or 1, DR.Safe("dungeon bag dirty", bagBump))
  end
  DR:On("BAG_UPDATE_DELAYED", bagDirty)
  DR:On("LOOT_CLOSED", bagDirty)
  DR:On("PLAYER_REGEN_ENABLED", function() if D.bagWait then D.bagWait = nil; bagDirty() end end)
  -- item data arriving: only for an item the tiles asked for (D.ItemAsk), never for another addon's (#845)
  local function itemData(_, item) if D.ItemAnswer(item) then D.AdviceDirty(item); D.Dirty("state") end end
  DR:On("GET_ITEM_INFO_RECEIVED", itemData)
  DR:On("ITEM_DATA_LOAD_RESULT", itemData)
end

---------------------------------------------------------------------------
-- Loot rolls: advice and the highlight (never a roll)
---------------------------------------------------------------------------
local function rollFrames()
  local out = {}
  local c = _G.GroupLootContainer
  if type(c) == "table" and type(c.rollFrames) == "table" then
    for _, f in pairs(c.rollFrames) do out[#out + 1] = f end
  end
  for i = 1, 8 do
    local f = _G["GroupLootFrame" .. i]
    if f then out[#out + 1] = f end
  end
  return out
end

local function buttonFor(f, roll)
  if type(f) ~= "table" then return nil end
  local name = f.GetName and f:GetName()
  if roll == "NEED" then
    return f.NeedButton or (name and (_G[name .. "RollButton"] or _G[name .. "NeedButton"]))
  end
  return f.GreedButton or (name and _G[name .. "GreedButton"])
end

local glows = {}
function D.hideRoll()
  for _, g in pairs(glows) do if g.Hide then g:Hide() end end
end

function D.Highlight(rollID, roll)
  D.hideRoll()
  for _, f in ipairs(rollFrames()) do
    if f and num(f.rollID) == rollID and (not f.IsShown or f:IsShown()) then
      local b = buttonFor(f, roll)
      if b and b.CreateTexture then
        local g = glows[b]
        if not g then
          g = b:CreateTexture(nil, "OVERLAY")
          if g.SetTexture then g:SetTexture("Interface\\Buttons\\CheckButtonHilight") end
          if g.SetBlendMode then g:SetBlendMode("ADD") end
          if g.SetAllPoints then g:SetAllPoints(b) end
          glows[b] = g
        end
        if g.Show then g:Show() end
        return true
      end
    end
  end
  return false
end

function D:OnRoll(rollID)
  rollID = num(rollID)
  if not rollID then return end
  local link = GetLootRollItemLink and DR.Plain(GetLootRollItemLink(rollID))
  local item = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
  if not item then return end
  local canNeed = true
  if GetLootRollItemInfo then
    local ok, _, _, _, _, _, cn = pcall(GetLootRollItemInfo, rollID)
    if ok and DR.Plain(cn) == false then canNeed = false end
  end
  local roll, why = D.RollAdvice(item, canNeed)
  local r = { id = rollID, item = item, link = link, roll = roll, why = why, t = now() }
  self.rolls[rollID] = r
  say(format("Roll %s on %s: %s", roll, link or D.ItemName(item), why))
  r.lit = D.Highlight(rollID, roll)
  if not r.lit and C_Timer and C_Timer.After then
    C_Timer.After(0.2, DR.Safe("dungeon roll glow", function()
      if self.rolls[rollID] then self.rolls[rollID].lit = D.Highlight(rollID, roll) end
    end))
  end
  local UI = DR.UI -- #844: the window in slices from the next frame, not a whole refresh inside the roll event
  if UI and UI.Soon then pcall(UI.Soon, UI) elseif UI and UI.Refresh then pcall(UI.Refresh, UI) end
end

function D:EndRoll(rollID)
  rollID = num(rollID)
  if rollID then self.rolls[rollID] = nil end
  if not next(self.rolls) then D.hideRoll() end
end

function D:OpenRoll()
  local best
  for id, r in pairs(self.rolls) do
    if now() - r.t > K.ROLL_SEC then self.rolls[id] = nil
    elseif not best or (r.roll == "NEED" and best.roll ~= "NEED") then best = r end
  end
  return best
end

-- A new run (#176). Signals (read through DR.Plain: a secret value in combat is ignored): a creature GUID's zone UID differs
-- from the run's; most of the party replaced at once (only while the run has no zone UID); the reset message names the run's
-- dungeon; a boss counted killed is seen alive. Manual: /dr dungeon newrun.
do
  local CLOG_SEC = 1
  local function secret(v) return issecretvalue and issecretvalue(v) end
  local function kills(r)
    local k = 0
    for _ in pairs(type(r) == "table" and type(r.killed) == "table" and r.killed or {}) do k = k + 1 end
    return k
  end

  -- "Creature-0-1-90-12345-7361-0000ABCD" -> zone UID ("12345"; nil when 0 or missing), npc id, map id; nil for a
  -- player, a pet, a secret or anything else.
  function D.GuidZone(guid)
    guid = DR.Plain(guid)
    if type(guid) ~= "string" then return nil end
    local kind, map, zone, npc = guid:match("^(%a+)%-[^%-]*%-[^%-]*%-([^%-]*)%-([^%-]*)%-([^%-]*)%-")
    if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
    if zone == "" or zone == "0" then zone = nil end
    return zone, tonumber(npc), tonumber(map)
  end

  -- The party's GUIDs as a set, and how many.
  function D.PartyGUIDs()
    local out, n = {}, 0
    for k = 1, 4 do
      local u = "party" .. k
      local okE, ex = pcall(UnitExists, u)
      if okE and DR.Plain(ex) then
        local okG, g = pcall(UnitGUID, u)
        g = okG and DR.Plain(g) or nil
        if type(g) == "string" and g ~= "" and not out[g] then out[g] = true; n = n + 1 end
      end
    end
    return out, n
  end

  -- A fresh run of key (no kills); inside it starts with the party you have.
  function D.FreshRun(key, inside)
    local r = { key = key, t = time(), killed = {} }
    if inside then r.party = (D.PartyGUIDs()) end
    -- new #115: an instance with several wings enters as its first wing: a guess until a creature (D.NoteWing) or a
    -- boss (D:OnKill) tells
    local e = key and D.Entry(key)
    if inside and e and #D.Siblings(e) > 1 and D.HasWings(e) then r.guess = true end
    return r
  end

  -- #789: the character's runs of a dungeon (saved), kept across /dr dungeon; never below this mode session's.
  function D.RunsDone(key, s)
    local t = type(DingRushLog) == "table" and DingRushLog.dungeonRuns
    local n = type(t) == "table" and tonumber(t[key]) or 0
    local m = (type(s) == "table" and s.key == key and tonumber(s.runs)) or 0
    return n > m and n or m
  end

  -- A run counts once when it had kills (or was finished): into the mode's state s (nil for D.free) and the saved count.
  function D.CountRun(s, r)
    if type(r) == "table" and not r.counted and (r.finished or kills(r) > 0) then
      if type(s) == "table" then s.runs = (tonumber(s.runs) or 0) + 1 end
      if type(DingRushLog) == "table" and r.key then
        local t = type(DingRushLog.dungeonRuns) == "table" and DingRushLog.dungeonRuns or {}
        DingRushLog.dungeonRuns = t
        local n, m = (tonumber(t[r.key]) or 0) + 1, (type(s) == "table" and s.key == r.key and tonumber(s.runs)) or 0
        t[r.key] = n > m and n or m
      end
      r.counted = true
      D.Dirty()
    end
  end

  -- Inside a dungeon: the run for it, the mode's state (nil for D.free), the entry and the live instance id.
  local function current()
    local e = D:Here()
    if not e then return nil end
    local mode, s = D:Active()
    local r
    if mode then
      if mode.key ~= e.key then return nil end
      r = s.run
    else
      r = D.free
      if type(r) == "table" and r.key ~= e.key then r = nil end
    end
    if type(r) ~= "table" then return nil end
    local ok, _, _, _, _, _, _, _, id = pcall(GetInstanceInfo)
    return r, s, e, ok and num(id) or nil
  end

  -- Most of the run's party replaced at once -> true. Otherwise newcomers join the run's set.
  function D.PartyChanged(r)
    local cur, n = D.PartyGUIDs()
    if n == 0 then return false end
    local old = type(r.party) == "table" and r.party or {}
    local m, kept = 0, 0
    for g in pairs(old) do m = m + 1; if cur[g] then kept = kept + 1 end end
    local added = n - kept
    if m >= 2 and kept * 2 < m and added * 2 > n then return true end
    r.party = old
    for g in pairs(cur) do old[g] = true end
    return false
  end

  -- Start a new run now (why: the chat line's reason). -> true, or false when there is no run to restart.
  function D:NewRun(why, zone)
    local mode, s = self:Active()
    local here = self:Here()
    local e, r
    if mode then
      e = mode
      D.CountRun(s, s.run)
      r = D.FreshRun(mode.key, here ~= nil and here.key == mode.key)
      s.run = r
    else
      e = here or (type(D.free) == "table" and D.Entry(D.free.key)) or nil
      if not e then return false end
      D.CountRun(nil, D.free)
      r = D.FreshRun(e.key, here ~= nil and here.key == e.key)
      D.free = r
    end
    r.zone = zone
    D.zonePending = nil
    if DR.UI then DR.UI.dungeonDirty = true end
    say(format("%s: new run (%s)", tostring(e.name), tostring(why or "you asked")))
    return true
  end

  -- A GUID seen inside (unit: the unit token it came from, for the boss-alive check; nil from the combat log).
  function D:SeeGUID(guid, unit)
    local zone, npc, map = D.GuidZone(guid)
    if not npc then return false end
    if D.NoteWing then D.NoteWing(npc, map) end -- new #115: the first creature of one wing names the wing
    local r, _, e, iid = current()
    if not r then return false end
    if iid and map ~= iid then return false end
    if zone then
      if not r.zone then
        r.zone = zone
        D.zonePending = nil
        DR:Debug(format("%s: run zone %s (%s)", tostring(e.name), zone, tostring(guid)))
      elseif zone ~= r.zone then
        local p = D.zonePending
        if p and p.zone == zone and p.guid ~= guid then return self:NewRun("new instance", zone) end
        D.zonePending = { zone = zone, guid = guid }
        return false
      else
        D.zonePending = nil
      end
    end
    if unit and type(r.killed) == "table" and r.killed[npc] and not (zone and r.zone and zone == r.zone) then
      local okD, dead = pcall(UnitIsDead, unit)
      local okH, hp = pcall(UnitHealth, unit)
      if okD and not secret(dead) and not dead and okH and not secret(hp) and type(hp) == "number" and hp > 0 then
        local name
        for _, b in ipairs(type(e.bosses) == "table" and e.bosses or {}) do if b.npc == npc then name = b.name end end
        return self:NewRun(format("%s is alive", tostring(name or "a boss")), zone)
      end
    end
    return false
  end

  function D:SeeUnit(unit)
    if not D.runWatch then return false end
    local okE, ex = pcall(UnitExists, unit)
    if not (okE and DR.Plain(ex)) then return false end
    local okG, g = pcall(UnitGUID, unit)
    if not okG then return false end
    return self:SeeGUID(g, unit)
  end

  -- On entering and on a roster change: the party (while the run has no zone UID), then what is in sight.
  function D:CheckRun()
    if not D.runWatch then return false end
    local r = current()
    if not r then return false end
    if not r.zone and D.PartyChanged(r) then return self:NewRun("new group") end
    if self:SeeUnit("target") or self:SeeUnit("mouseover") then return true end
    if C_NamePlate and C_NamePlate.GetNamePlates then
      local ok, plates = pcall(C_NamePlate.GetNamePlates)
      for _, p in ipairs(ok and type(plates) == "table" and plates or {}) do
        local u = type(p) == "table" and DR.Plain(p.namePlateUnitToken) or nil
        if type(u) == "string" and self:SeeUnit(u) then return true end
      end
    end
    return false
  end

  -- The combat log's source and dest GUIDs, at most once a second, only inside.
  function D:OnCombatLog()
    if not D.runWatch then return false end
    local f = _G.CombatLogGetCurrentEventInfo
    if type(f) ~= "function" then return false end
    local t = now()
    if D.clogT and t - D.clogT < CLOG_SEC then return false end
    D.clogT = t
    local ok, _, _, _, src, _, _, _, dst = pcall(f)
    if not ok then return false end
    return self:SeeGUID(src) or self:SeeGUID(dst)
  end

  -- INSTANCE_RESET_SUCCESS as a pattern (its %s, or %1$s, the dungeon's name), magic characters escaped.
  local resetPat
  function D.ResetPattern()
    if resetPat == nil then
      local s = _G.INSTANCE_RESET_SUCCESS
      if type(s) ~= "string" or s == "" then s = "%s has been reset." end
      local p = s:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
      local n
      p, n = p:gsub("%%%%%d*%%?%$?s", "(.+)", 1)
      resetPat = n == 1 and ("^" .. p .. "$") or false
    end
    return resetPat or nil
  end

  -- A system message: the run's dungeon was reset -> a new run.
  function D:OnSystem(msg)
    msg = DR.Plain(msg)
    if type(msg) ~= "string" then return false end
    local pat = D.ResetPattern()
    local name = pat and msg:match(pat)
    if not name then return false end
    local e = D.Find(name)
    if not e then return false end
    local mode, s = self:Active()
    if mode then
      if mode.key ~= e.key or type(s.run) ~= "table" then return false end
    elseif not (type(D.free) == "table" and D.free.key == e.key) then
      return false
    end
    return self:NewRun("instance reset")
  end

  DR:On("PLAYER_TARGET_CHANGED", function() if D.runWatch then D:SeeUnit("target") end end)
  DR:On("UPDATE_MOUSEOVER_UNIT", function() if D.runWatch then D:SeeUnit("mouseover") end end)
  DR:On("NAME_PLATE_UNIT_ADDED", function(_, unit) if D.runWatch then D:SeeUnit(unit) end end)
  DR:On("GROUP_ROSTER_UPDATE", function() if D.runWatch then D:CheckRun() end end)
  DR:On("CHAT_MSG_SYSTEM", function(_, msg) D:OnSystem(msg) end)
  -- only on a client that hands the combat log to addons (the event is not registered otherwise)
  if type(_G.CombatLogGetCurrentEventInfo) == "function" then
    DR:On("COMBAT_LOG_EVENT_UNFILTERED", function() if D.runWatch then D:OnCombatLog() end end)
  end
end

---------------------------------------------------------------------------
-- Events: entering and leaving, boss kills
---------------------------------------------------------------------------
function D:OnWorld()
  local mode, s = self:Active()
  local here = self:Here()
  D.runWatch = here and true or nil -- #176: the new-run signals are read only inside
  D.zonePending = nil
  local function check()
    local ok, err = pcall(D.CheckRun, D)
    if not ok then DR:Error("dungeon run check", err) end
  end
  -- new #105: a run's clear and its group search, learned (Model.DungeonLearn)
  local function learn(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then DR:Error("dungeon learn", err) end
  end
  if not (mode and s) then
    local f = D.free
    if here then
      if f and f.key == here.key and not f.finished and (not f.left or time() - f.left < K.RUN_GAP_SEC) then
        f.left = nil
      else
        D.free = D.FreshRun(here.key, true)
        learn(D.LearnWait)
      end
      check()
    elseif f and not f.left then
      f.left = time()
      D.CountRun(nil, f)
      learn(D.LearnRun, f, D.Entry(f.key))
      learn(D.PlanRan, f, D.Entry(f.key))
    end
    return
  end
  if here and here.key == mode.key then
    local r = s.run
    if not (type(r) == "table" and (not r.left or (time() - r.left) < K.RUN_GAP_SEC) and not r.finished) then
      s.run = D.FreshRun(mode.key, true)
      learn(D.LearnWait)
    else
      r.left = nil
    end
    s.inside = true
    check()
  elseif s.inside then
    s.inside = nil
    local r = s.run
    if type(r) == "table" then
      D.CountRun(s, r)
      r.left = time()
      learn(D.LearnRun, r, mode)
      learn(D.PlanRan, r, mode)
    end
    self.leftT = now()
    local left, keys = self:RunsLeft(s.key)
    say(format("%s: %s", mode.name, D.RunLine(left, keys)))
  end
end

local function bossByEncounter(e, enc, name)
  for _, b in ipairs(type(e.bosses) == "table" and e.bosses or {}) do
    for _, x in ipairs(type(b.enc) == "table" and b.enc or {}) do if x == enc then return b end end
  end
  if type(name) == "string" then
    for _, b in ipairs(type(e.bosses) == "table" and e.bosses or {}) do
      if b.name == name then return b end
    end
  end
  return nil
end

function D:OnKill(enc, name, npc)
  local e = self:Here()
  local mode = self:Active()
  if not e or (mode and e.key ~= mode.key) then return end
  if not mode and not (D.free and D.free.key == e.key) then D.free = D.FreshRun(e.key, true) end
  local b
  if npc then
    for _, x in ipairs(type(e.bosses) == "table" and e.bosses or {}) do if x.npc == npc then b = x end end
  else
    b = bossByEncounter(e, num(enc), DR.Plain(name))
  end
  if not (b and b.npc) and not mode then
    -- new #105: a boss of another wing of this instance: the free run moves to that wing (its kills kept)
    for _, x in ipairs(D.Siblings(e)) do
      if x.key ~= e.key then
        local bx = npc and nil or bossByEncounter(x, num(enc), DR.Plain(name))
        if npc then
          for _, y in ipairs(type(x.bosses) == "table" and x.bosses or {}) do if y.npc == npc then bx = y end end
        end
        if bx and bx.npc and D.free and D.free.key == e.key then D.free.key, e, b = x.key, x, bx break end
      end
    end
  end
  if not (b and b.npc) then return end
  self:Killed(b.npc)
  local r = run()
  if r then r.guess = nil end -- new #115: a boss names the wing
  if r and not self:NextBoss(e) then r.finished = true; D.WingDone(e.key) end
end

DR:On("PLAYER_ENTERING_WORLD", function()
  if C_Timer and C_Timer.After then
    C_Timer.After(1, DR.Safe("dungeon world", function() D:OnWorld() end))
  else
    D:OnWorld()
  end
end)
DR:On("ENCOUNTER_END", function(_, enc, name, _, _, success)
  if num(success) == 1 then D:OnKill(enc, name) end
end)
DR:On("BOSS_KILL", function(_, enc, name) D:OnKill(enc, name) end)
DR:On("START_LOOT_ROLL", function(_, rollID) if D:State() or D:Here() then D:OnRoll(rollID) end end)
DR:On("CANCEL_LOOT_ROLL", function(_, rollID) D:EndRoll(rollID) end)
-- No combat log: "Grubbis dies, you gain 312 experience." names the boss (bosses without an encounter, rares).
DR:On("CHAT_MSG_COMBAT_XP_GAIN", function(_, msg)
  msg = DR.Plain(msg)
  if not (type(msg) == "string" and IsInInstance and IsInInstance()) then return end
  local who = msg:match("^(.-) dies, you gain")
  if who then D:OnKill(nil, who) end
end)

---------------------------------------------------------------------------
-- The tip row (UI.lua): {text, color, prio, tip, short}
---------------------------------------------------------------------------
function D:TipLine(Nav)
  local roll = self:OpenRoll()
  if roll then
    local t = format("Roll %s on %s: %s", roll.roll, D.ItemName(roll.item), roll.why)
    return { text = t, color = roll.roll == "NEED" and "40ff80" or "e0c060", prio = true, kind = "roll",
      short = { format("Roll %s on %s", roll.roll, D.ItemName(roll.item)) },
      tip = { { title = format("Roll %s on %s", roll.roll, D.ItemName(roll.item)) }, roll.why,
        roll.lit and "The button to press glows on the roll frame" or "Press it on the roll frame",
        "Advice only: DingRush never rolls for you" } }
  end
  local mode, s = self:Active()
  local here = self:Here()
  if here and (not mode or here.key == mode.key) then
    local b = D.WingKnown(here) and self:NextBoss(here) or nil -- new #115: no boss named while the wing is a guess
    if b then
      local text, short, tip = D.Memo("boss", bossLine, here, b) -- #177
      return { text = text, color = "e0a0ff", prio = true, kind = "boss", short = short, tip = tip, boss = b }
    end
    if mode then
      local left, keys = self:RunsLeft(mode.key)
      local line = format("%s cleared: %s", mode.name, D.RunLine(left, keys))
      return { text = line, color = "e0a0ff", prio = true, kind = "run", tip = { { title = mode.name }, line } }
    end
    return nil
  end
  if not mode then return self:OfferLine(Nav) end
  local left, keys = self:RunsLeft(mode.key)
  local line = format("%s: %s", mode.name, D.RunLine(left, keys))
  local prep = self:PrepLeft(true)
  if prep > 0 and (tonumber(s.runs) or 0) == 0 then
    line = format("%s prep: collect its quests, then run it%s", mode.name, left > 0 and (" (" .. D.RunLine(left, keys) .. ")") or "")
  end
  local tip = { { title = "Dungeon mode: " .. mode.name }, "Mode: " .. (D.MODE_TEXT[s.mode == "only" and "only" or "onway"]) }
  local g = D.Guide(mode.key)
  for _, k in ipairs(keys) do
    tip[#tip + 1] = format("%s (%s, %s): %d%% a run", tostring(k.name), slotLabel(k.slot), tostring(k.boss or "?"),
      floor(k.p * 100 + 0.5))
  end
  if g and g.why then tip[#tip + 1] = tostring(g.why) end
  tip[#tip + 1] = s.mode == "only" and format("/dr dungeon %s: quests on its way come along too", mode.key:lower())
    or format("/dr dungeon! %s: %s alone", mode.key:lower(), mode.name) -- new #42
  tip[#tip + 1] = "/dr dungeon off ends it; right-click: other dungeons"
  local recent = self.leftT and now() - self.leftT < K.AFTER_RUN_SEC
  return { text = line, color = "e0a0ff", prio = recent or false, kind = "run", tip = tip }
end

-- #120: the dungeon pick as a candidate against your route: offered when its XP/h (at your role's wait now) beats the route's by
-- OFFER_GAIN, or (#287, D.SecBid) when it saves seconds to 60 (cand.by = "sec", cand.saves, cand.sec). -> {r, xph, route, wait, role}
-- or nil. Memoized (#177): the tip row asks every second and pricing the list costs some 640 game API calls in the open world.
local candidateNow
function D:Candidate(Nav)
  if self:State() or self:Here() then return nil end
  if D.offerOffT and now() - D.offerOffT < K.OFFER_OFF_SEC then return nil end -- right-click: not now
  local sec = D.SecBid() ~= nil
  local xph = not sec and Nav and type(Nav.route) == "table" and tonumber(Nav.route.predictedXPH) or false
  if D.Memo then return D.Memo("offer", candidateNow, xph, sec) end
  return candidateNow(xph, sec)
end
function candidateNow(xph, sec)
  local self = D
  -- new #105: the v6 plan's offer first (Plan.OfferNow: a run priced against the stay it would replace)
  local P = DR.Plan
  local o = P and P.OfferNow and P.OfferNow()
  local oe = o and D.Entry(o.key)
  if oe then
    local w, role, ch, why = D.Wait()
    return { r = { e = oe, name = oe.name, g = D.Guide(oe.key) }, xph = o.xph, route = o.stayXph, wait = w,
      role = role, channel = ch, why = why, plan = o }
  end
  local list = self:List()
  local r = self:Pick(list)
  if not r then return nil end
  if sec then
    if not (tonumber(r.saves) and r.saves > 0) then return nil end
    local w, role, ch, why = D.Wait()
    return { r = r, xph = r.xph, route = 0, wait = w, role = role, channel = ch, why = why, by = "sec", saves = r.saves,
      sec = r.sec }
  end
  local c = D.Char()
  local route = xph or nil
  route = route or tonumber(c and c.xph)
  if not route or route <= 0 or r.xph < route * K.OFFER_GAIN then return nil end
  local w, role, ch, why = D.Wait()
  return { r = r, xph = r.xph, route = route, wait = w, role = role, channel = ch, why = why }
end

-- The tip row's line for that candidate (in the rotation, never urgent).
function D:OfferLine(Nav)
  local ok, cand = pcall(self.Candidate, self, Nav)
  if not ok then DR:Error("dungeon offer", cand) return nil end
  if not cand then return nil end
  local R = DR.RoleWait
  local grp = R and R.Label and R.Label(cand.wait, cand.role) or format("a group in ~%d min", floor(cand.wait + 0.5))
  local name = cand.r.name
  local against = cand.plan and "this stay" or "your route"
  local P, po = DR.Plan, cand.plan
  -- #286, #287: in minutes to 60 (the plan's offer, else the list's pick priced in seconds)
  local sv = (po and po.by == "sec" and po) or (not po and cand.by == "sec" and cand) or nil
  local sooner = sv and P and P.SoonerText and P.SoonerText(sv.saves)
  local text = sooner and format("%s: %s to 60%s%s", name, sooner, DOT, grp)
    or format("%s pays more than %s: ~%s XP/h against %s%s%s", name, against, fmtK(cand.xph), fmtK(cand.route),
      DOT, grp)
  local sp = DR.Model and DR.Model.DUNGEON and tonumber(DR.Model.DUNGEON.SPREAD) or 0
  local tip = { { title = "Dungeon: " .. name }, sooner and format("%s to 60 with its quests and gear (~%d min a run)",
    sooner, floor((tonumber(sv.sec) or 0) / 60 + 0.5)) or format("~%s XP/h with its quests and gear, %s ~%s",
    fmtK(cand.xph), against, fmtK(cand.route)), (grp:gsub("^%l", string.upper)) }
  -- #110: the group moves a run's rate (display only)
  if sp > 0 and not sooner then
    tip[#tip + 1] = format("Your group makes it ~%s to ~%s XP/h", fmtK(cand.xph * (1 - sp)), fmtK(cand.xph * (1 + sp)))
  end
  if cand.plan and cand.plan.why then tip[#tip + 1] = "The plan: " .. tostring(cand.plan.why) end
  if cand.r.g and cand.r.g.why then tip[#tip + 1] = tostring(cand.r.g.why) end
  tip[#tip + 1] = format("/dr dungeon %s starts its prep guide; /dr role sets your role", cand.r.e.key:lower())
  tip[#tip + 1] = "|cff8cbfffRight-click: not now|r"
  return { text = text, color = "e0a0ff", prio = false, kind = "offer", tip = tip, cand = cand,
    short = { sooner and format("%s: %s%s%s", name, sooner, DOT, grp) or format("%s pays more%s%s", name, DOT, grp),
      format("Dungeon: %s", name) } }
end

-- Left-click: the advice in chat. Right-click: inside, the next boss is down; outside, the dungeon list.
function D:Click(button)
  local l = self:TipLine(DR.Nav)
  if button == "RightButton" then
    if l and l.kind == "boss" and l.boss then
      self:Killed(l.boss.npc)
      say(tostring(l.boss.name) .. " marked down")
    elseif l and l.kind == "offer" then -- #120: not now
      D.offerOffT = now()
    else
      DR.commands.dungeon("")
    end
    return
  end
  if l and type(l.tip) == "table" then
    for k, t in ipairs(l.tip) do
      if type(t) == "table" then say(tostring(t.title)) elseif k > 1 then say("  " .. tostring(t)) end
    end
  end
end

---------------------------------------------------------------------------
-- /dr dungeon
---------------------------------------------------------------------------
local function printList()
  local list = D:List()
  if not D.Data() then say("no dungeon data (DungeonData.lua missing)") return end
  if #list == 0 then say(format("no dungeon in your level window (%d)", myLevel())) return end
  say(format("Dungeons for level %d:", myLevel()))
  for _, r in ipairs(list) do say("  " .. listLine(r)) end
  local p = D:Pick(list)
  local w, role = D.Wait()
  local R = DR.RoleWait
  if R and R.Label then say("Group " .. R.Label(w, role) .. " (/dr role)") end -- #120
  local P = DR.Plan
  local sooner = p and tonumber(p.saves) and P and P.SoonerText and P.SoonerText(p.saves) -- #287
  if p then
    say(format("Pick: %s - %s%s. /dr dungeon %s to start", p.name, sooner and (sooner .. " to 60; ") or "",
      tostring(p.g.why or ""), p.e.key:lower()))
  else
    say(D.SecBid() and "No pick: no dungeon in your window brings 60 sooner right now"
      or "No pick: no dungeon in your window pays more than your route right now")
  end
end

local function printRuns()
  local mode, s = D:Active()
  if not mode then say("dungeon mode is off: /dr dungeon <name>") return end
  local left, keys = D:RunsLeft(mode.key)
  say(format("%s: %s", mode.name, D.RunLine(left, keys)))
  for _, k in ipairs(keys) do
    say(format("  %s (%s, %s): +%s, %d%% a run", tostring(k.name), slotLabel(k.slot), tostring(k.boss or "?"),
      fmtGain(k.gain), floor(k.p * 100 + 0.5)))
  end
end

-- The dungeon names for an unknown word: your side's for your level first, then your side's others, then the
-- other side's (e.side: the capital's faction; none means both).
function D.NameLines()
  local d = D.Data()
  if not d then return { "no dungeon data (DungeonData.lua missing)" } end
  local fac = UnitFactionGroup and select(1, UnitFactionGroup("player"))
  local mine = type(fac) == "string" and fac:sub(1, 1):lower() or nil
  local lvl, here = myLevel(), {}
  for _, r in ipairs(D:List()) do here[r.e.key] = true end
  local a, b, c = {}, {}, {}
  for _, e in ipairs(d.list) do
    local side = type(e.side) == "string" and e.side:sub(1, 1):lower() or nil
    local ours = not (mine and side and side ~= mine)
    local nm = tostring(e.name)
    if ours and here[e.key] then a[#a + 1] = nm elseif ours then b[#b + 1] = nm else c[#c + 1] = nm end
  end
  local out = {}
  if #a > 0 then out[#out + 1] = format("for level %d: %s", lvl, table.concat(a, ", ")) end
  if #b > 0 then out[#out + 1] = "others: " .. table.concat(b, ", ") end
  if #c > 0 then out[#out + 1] = "the other side's: " .. table.concat(c, ", ") end
  if #out == 0 then out[1] = "none known" end
  return out
end

DR.commands.dungeon = function(rest, mode)
  rest = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  -- new #42: "/dr dungeon <name>!" (and "/dr dungeon! <name>") is the dungeon alone
  if rest:find("!$") then rest, mode = rest:gsub("%s*!+$", ""), "only" end
  local cmd = rest:lower()
  if cmd == "" or cmd == "list" then return printList() end
  if cmd == "off" or cmd == "stop" or cmd == "done" then
    if not D:Stop("you asked") then say("dungeon mode is off") end
    return
  end
  if cmd == "runs" then return printRuns() end
  if cmd == "newrun" or cmd == "new run" then -- #176
    if not D:NewRun("you asked") then say("no dungeon run to restart: start dungeon mode or go inside") end
    return
  end
  if cmd == "next" then
    local b = D:NextBoss()
    if b then D:Killed(b.npc); say(tostring(b.name) .. " marked down") else say("no boss left") end
    return
  end
  local e = D.Find(rest)
  if not e then
    say("no dungeon called \"" .. rest .. "\". The names it knows (or /dr dungeon lists the ones for your level):")
    for _, l in ipairs(D.NameLines()) do say("  " .. l) end
    return
  end
  D:Start(e.key, mode)
end
-- new #42: the slash parser takes the first word as the command, so "/dr dungeon! dalaran" is "dungeon!"
DR.commands["dungeon!"] = function(rest) return DR.commands.dungeon(rest, "only") end

-- Ends the mode once the prep is done, you're outside, and no further run pays.
C_Timer.NewTicker(10, DR.Safe("dungeon tick", function()
  local mode, s = D:Active()
  if not mode or D:Here() then return end
  if (tonumber(s.runs) or 0) == 0 or D:PrepLeft() > 0 then return end
  local left = D:RunsLeft(mode.key)
  if left <= 0 then D:Stop("done: back to the route") end
end))
