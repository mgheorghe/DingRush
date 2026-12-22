-- Live, part 3/13 (#153): skill gates, objective progress, drop rates and kills left (#47), hunt arrow.
local _, DR = ...
local Live = DR.Live
local floor, ceil, min, max, sqrt = math.floor, math.ceil, math.min, math.max, math.sqrt
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- #153: the earlier parts' locals (Live._)
local GATHER, NEXT_RANK, COLOR = Live._.GATHER, Live._.NEXT_RANK, Live._.COLOR
local okv, saved, npcIDFromGUID, inCombat = Live._.okv, Live._.saved, Live._.npcIDFromGUID, Live._.inCombat
local fmtNum, GM, nodeName = Live._.fmtNum, Live._.GM, Live._.nodeName
---------------------------------------------------------------------------
-- Feature: skill gates and rank caps
---------------------------------------------------------------------------
function Live:TickGates(out)
  if self.gatesDirty then self:ComputeGates() end
  local gm = GM()
  for _, prof in ipairs(GATHER) do
    local sk = self.skills[prof.key]
    local gate = self.gates[prof.key]
    if sk and sk.rank then
      local capped = sk.max and sk.max < 300 and sk.rank >= sk.max and NEXT_RANK[sk.max]
      local RS = capped and DR.Craft and DR.Craft.RankSource
      local okR, rsrc = false, nil
      if RS then okR, rsrc = pcall(RS, prof.key, sk.max) end
      if okR and rsrc then -- #83: a book or a quest, never a trainer
        local okT, pick = pcall(DR.Craft.RankPick, rsrc, UnitLevel("player"))
        local txt = format("%s capped at %d: %s", prof.key, sk.max,
          (DR.Craft.RankText(rsrc, okT and pick or nil, UnitLevel("player"))):gsub("^(%u)", string.lower))
        out[#out + 1] = { text = txt, c = COLOR.gate, prio = 50 }
      elseif capped and self.trainShown and self.trainShown[prof.key] then
        -- the town stop says it, with the trainer
      elseif capped then
        local rank, lvl = capped[1], capped[2]
        local txt = format("%s capped at %d: train %s", prof.key, sk.max, rank)
        if (UnitLevel("player") or 0) < lvl then txt = txt .. format(" (from level %d)", lvl) end
        local city, n = self:CityAhead()
        if city then txt = txt .. (n == 0 and format(" in %s now", city) or format(" in %s (route, %d step%s)", city, n, n == 1 and "" or "s")) end
        out[#out + 1] = { text = txt, c = COLOR.gate, prio = 50 }
      elseif gate and gate.gap > 0 then
        local t = self.target
        local verb = prof.key == "Herbalism" and "pick" or "mine"
        local near
        if t and t.prof == prof and t.confirmed then
          near = format("%s the %s %d yd away", verb, nodeName(gm, prof, t.id), floor(t.d + 0.5))
        elseif t and t.prof == prof then
          near = format("%s any %s you see (hover minimap dots)", verb, nodeName(gm, prof, t.id))
        else
          near = format("%s any node that still gives skill", verb)
        end
        local short = gate.name:gsub(" Vein$", ""):gsub(" Deposit$", "")
        local where = (gate.map == (DR.Pos())) and "here" or ("in " .. gate.mapName)
        local txt = format("%s %d/%d: %d point%s before %s %s", prof.key, sk.rank, gate.req, gate.gap,
          gate.gap == 1 and "" or "s", short, where)
        if gate.gap <= Live.CoreK.GATE_MAX_GAP then
          out[#out + 1] = { text = txt .. " - " .. near, c = COLOR.gate, prio = 55 }
        else
          out[#out + 1] = { text = txt, c = COLOR.mild, prio = 30 }
        end
      end
    end
  end
end

---------------------------------------------------------------------------
-- Feature: objective progress on COMPLETE / GRIND steps
---------------------------------------------------------------------------
local function objLabel(o)
  local t = okv(o.text) and o.text or ""
  t = t:gsub("^%s*%d+%s*/%s*%d+%s*", ""):gsub(":?%s*%d+%s*/%s*%d+%s*$", ""):gsub("%s+slain$", "")
  return t
end

function Live:MobName(id)
  local n = self.mobNames[id]
  if n ~= nil then return n or nil end
  -- Questie's DB, when it's there
  local ok, name = pcall(function()
    local QL = _G.QuestieLoader
    local db = QL and QL.ImportModule and QL:ImportModule("QuestieDB")
    return db and db.QueryNPCSingle and db.QueryNPCSingle(id, "name")
  end)
  self.mobNames[id] = (ok and type(name) == "string") and name or false
  return self.mobNames[id] or nil
end

function Live:LearnUnit(unit)
  if not (UnitExists and UnitExists(unit)) then return end
  local id = npcIDFromGUID(UnitGUID(unit))
  local name = UnitName(unit)
  if id and okv(name) and type(name) == "string" then self.mobNames[id] = name end
  -- Creature type for the Here tile's cloth hint (QuestieDB has none): English clients only,
  -- account-wide in DingRushDB.ctype[npc] = "H" (humanoid) or "x".
  local loc = GetLocale and GetLocale()
  if id and UnitCreatureType and DingRushDB and type(loc) == "string" and loc:find("^en") then
    local ok, ct = pcall(UnitCreatureType, unit)
    if ok and okv(ct) and type(ct) == "string" and ct ~= "" then
      DingRushDB.ctype = DingRushDB.ctype or {}
      -- "B": a beast (#55: Skinning looks for them around you)
      local v = ct == "Humanoid" and "H" or ct == "Beast" and "B" or "x"
      if not (v == "x" and DingRushDB.ctype[id] == "B") then DingRushDB.ctype[id] = v end -- keep "skinnable"
    end
  end
end

-- Step mobs in nameplate range: name of one, and how many are alive.
function Live:MobsInView(ids)
  local want = {}
  for _, id in ipairs(ids) do want[id] = true end
  local n, name = 0, nil
  if not UnitExists then return 0 end
  for _, u in ipairs(Live.PlateUnits()) do -- #182
    if UnitExists(u) then
      local id = npcIDFromGUID(UnitGUID(u))
      if id and want[id] and not UnitIsDead(u) then
        n = n + 1
        local un = UnitName(u)
        if okv(un) then name = name or un; self.mobNames[id] = un end
      end
    end
  end
  return n, name
end

-- QuestieDB (in game): QuestDB / NpcDB / ItemDB globals from the QuestieDB addon.
local function qdb(db, id, field)
  local D = DR.Data.DB(db)
  if not (D and D.Get and id) then return nil end
  local ok, v = pcall(D.Get, id, field)
  if ok then return v end
  return nil
end

function Live:NpcName(id)
  local n = self.mobNames[id]
  if n then return n end
  n = qdb("NpcDB", id, "name")
  if type(n) == "string" then self.mobNames[id] = n return n end
  return self:MobName(id)
end

-- Where each objective of quest q comes from: {name, text, npcs} from QuestieDB, cached.
-- Questie objectives: [1] kill {npcId, text}, [3] item {itemId, text} (sources: npcDrops),
-- [5] kill credit {{npcIds}, creditNpc, text}.
local srcCache = {}
-- tests (new #57): forget the cached sources, e.g. after swapping QuestDB for a fixture
function Live.ResetQuestSources() -- (and the dungeon quest ranks made from them, #1168)
  srcCache = {}
  local D = DR.Dungeon
  if D and D.ResetQuestRanks then D.ResetQuestRanks() end
end
function Live:QuestSources(q)
  local c = srcCache[q]
  if c ~= nil then return c or nil end
  local objs = qdb("QuestDB", q, "objectives")
  if type(objs) ~= "table" then
    if DR.Data.Quests() then srcCache[q] = false end
    return nil
  end
  local list = {}
  local function add(name, npcs, text, item)
    if #npcs == 0 then return end
    list[#list + 1] = { name = type(name) == "string" and name:lower() or nil,
      text = type(text) == "string" and text:lower() or nil, npcs = npcs, item = item }
  end
  for _, e in pairs(objs[1] or {}) do
    if type(e) == "table" and e[1] then add(qdb("NpcDB", e[1], "name"), { e[1] }, e[2]) end
  end
  for _, e in pairs(objs[3] or {}) do
    if type(e) == "table" and e[1] then
      local npcs = {}
      local drops = qdb("ItemDB", e[1], "npcDrops")
      if type(drops) == "table" then for _, n in pairs(drops) do npcs[#npcs + 1] = n end end
      add(qdb("ItemDB", e[1], "name"), npcs, e[2], e[1])
    end
  end
  for _, e in pairs(objs[5] or {}) do
    if type(e) == "table" and type(e[1]) == "table" then
      local npcs = {}
      for _, n in pairs(e[1]) do npcs[#npcs + 1] = n end
      add(e[2] and qdb("NpcDB", e[2], "name"), npcs, e[3])
    end
  end
  srcCache[q] = list
  return list
end

local function matchSource(list, label)
  label = label:lower()
  if not list or label == "" then return nil end
  for _, e in ipairs(list) do
    if e.name == label or e.text == label then return e end
  end
  for _, e in ipairs(list) do
    if e.name and (label:find(e.name, 1, true) or e.name:find(label, 1, true)) then return e end
  end
  return nil
end

-- Names of what you're fighting: target, hostile nameplates, the last kill (60 s).
function Live:FightingNames()
  local set = {}
  local function add(n) if okv(n) and type(n) == "string" then set[n] = true end end
  if UnitExists and UnitExists("target") and (not UnitCanAttack or UnitCanAttack("player", "target")) then
    add(UnitName("target"))
  end
  if UnitExists then
    for _, u in ipairs(Live.PlateUnits()) do -- #182
      if UnitExists(u) and (not UnitCanAttack or UnitCanAttack("player", u)) then add(UnitName(u)) end
    end
  end
  local k = self.lastKill
  if k and GetTime() - k.t < 60 then add(k.name) end
  return set
end

function Live:Tracker(q, i)
  local lg = saved()
  local key = q .. ":" .. i
  local r = lg and lg.rates[key]
  if not r then
    r = { k = 0, d = 0, t0 = time and time() or nil }
    if lg then lg.rates[key] = r end
  end
  -- #49: what was counted before this route was loaded is in its shipped p (the pipeline ingested it): k0 / d0
  local made = type(self.route) == "table" and self.route.made or nil
  if made and r.made ~= made then r.made, r.k0, r.d0 = made, r.k or 0, r.d or 0 end
  return r
end

-- Contract C8 (Router.lua reads it): {kills, drops, since, dry, k0, d0} for objective i: kills of its own mobs, the
-- drops counted, since when (epoch; nil for counts from before v2); item objectives only. dry: kills since the last
-- drop (#47); k0 / d0: counted when the route was loaded, already inside its p (#49).
function Live:ObjectiveRate(q, i)
  if not (q and i) then return nil end
  local r = self:Tracker(q, i)
  return { kills = r.k or 0, drops = r.d or 0, since = r.t0, dry = r.z or 0, k0 = r.k0, d0 = r.d0 }
end

---------------------------------------------------------------------------
-- Drop rate and kills left for an item objective (#47)
---------------------------------------------------------------------------
local K = {
  PRIOR_N = 10,  -- pseudo-kills behind a route or QuestieDB rate (tools/drops.py uses 10 too)
  DRY_ODDS = 0.2,  -- "dry N" only when N kills in a row without a drop had less than this chance
  DRY_MIN = 3,  -- ... and never for fewer kills
  PROGRESS_RECENT = 900,  -- s: an objective that moved this recently is what you're doing
  ACTIVE_KILLS = 3,
  ACTIVE_WINDOW = 90,
  ACTIVE_HOLD = 120,
  HUNT_NEAR = 25,  -- yd: closer spawns are around you already
  HUNT_SEEN = 15,  -- yd: a spawn point you came this close to ...
  HUNT_SEEN_SEC = 180,  -- ... is skipped for 3 min
  HUNT_KILL_YD = 40,  -- yd: your kill of a hunted mob marks its spawn points this close to you as seen (#825)
  HUNT_TAP_YD = 40,  -- yd: a dead, tapped or hurt one in interact range marks its nearest spawn point this close (#825)
  HUNT_PT_YD = 3,  -- yd: ... and the points this close to that one (the same spawn in another list)
  HUNT_GONE_MAX = 16,  -- such marks kept at most
  SPOT_APART = 100,  -- yd: a step whose objectives' nearest spots are this far apart is in several places (#325)
  SPOT_SWITCH = 30,  -- yd: ... and the chosen one stays unless another is this much nearer
  HUNT_AT_YD = 250,  -- yd: the spawns this close to the router's chosen camp (step.huntAt, #363) are hunted first
}
Live.ObjectiveK = K
-- #49: the shared default (DR.DropK.DEFAULT_P, drops.py's) judges a dry run when no rate is known

-- Kills for r more items at drop chance p, 80th percentile (negative binomial): the smallest n
-- with P(r drops within n kills) >= 0.8.
function Live.KillsP80(r, p)
  r = floor(r or 0)
  if r <= 0 then return 0 end
  if not p or p <= 0 then return nil end
  if p >= 1 then return r end
  local q = 1 - p
  local f = p ^ r -- P(the r-th drop on kill r)
  if f <= 0 then -- underflow (tiny p, many items): normal approximation
    return ceil(r / p + 0.8416 * sqrt(r * q) / p)
  end
  local cdf, n = f, r
  while cdf < 0.8 and n < r + 20000 do
    f = f * n / (n - r + 1) * q -- P(N = n + 1) from P(N = n)
    n = n + 1
    cdf = cdf + f
  end
  return n
end

-- Pure: the drop estimate for an item objective. prior (0-1 or nil) weighs pn kills; kills / drops counted; left items still needed; dry kills since
-- the last drop; effKills / effDrops (#49): what the posterior counts when part is inside prior's pn. -> {p (nil: nothing known), killsLeft, p80,
-- dry (only when that run had < DRY_ODDS chance), odds, kills, drops, left, prior}.
function Live.DropEstimate(prior, pn, kills, drops, left, dry, effKills, effDrops)
  kills, drops, dry = tonumber(kills) or 0, tonumber(drops) or 0, tonumber(dry) or 0
  left = max(0, tonumber(left) or 0)
  prior = tonumber(prior)
  if prior and prior <= 0 then prior = nil end
  local e = { kills = kills, drops = drops, left = left, prior = prior }
  local p
  if prior then
    pn = tonumber(pn) or K.PRIOR_N
    p = DR.DropPosterior(prior, pn, tonumber(effKills) or kills, tonumber(effDrops) or drops) -- Beta posterior mean
  elseif kills >= 3 and drops > 0 then
    p = drops / kills
  end
  if p then
    p = max(0.01, min(1, p))
    e.p = p
    e.killsLeft = floor(left / p + 0.5)
    e.p80 = Live.KillsP80(left, p)
  end
  -- how odd the dry run is, judged by the rate before it (the posterior already absorbed it)
  local ref = min(0.95, prior or p or DR.DropK.DEFAULT_P)
  if dry > 0 then
    e.odds = (1 - ref) ^ dry
    if dry >= K.DRY_MIN and e.odds < K.DRY_ODDS then e.dry = dry end
  end
  return e
end

local qRates = {} -- "item:npc" -> { pct or false, t }: QuestieDB answers (retried after a minute)
local function questieRate(item, npc)
  local f = Live.ItemDropRate
  if not f then return nil end
  local key = item .. ":" .. npc
  local c = qRates[key]
  local now = GetTime()
  if not c or (c[1] == false and now - c[2] > 60) then
    c = { f(item, npc) or false, now }
    qRates[key] = c
  end
  return c[1] or nil
end

-- The prior for objective ob of quest q: the route's p (Routes v2 quests[q].obj[i]), else
-- QuestieDB's rate for the mob you're fighting (or the hunt's, or the objective's first one
-- that has a rate). Returns p, pn, source ("route" / "questie"), npc.
function Live:ObjectivePrior(q, ob)
  local r = self.route
  local qi = type(r) == "table" and type(r.quests) == "table" and r.quests[q] or nil
  local spec = type(qi) == "table" and type(qi.obj) == "table" and qi.obj[ob.i] or nil
  if type(spec) == "table" and spec.item and tonumber(spec.p) then
    return tonumber(spec.p), tonumber(spec.pn) or K.PRIOR_N, "route"
  end
  local item = ob.item
  if not item then return nil end
  local order, seen = {}, {}
  local function push(id) if id and not seen[id] then seen[id] = true; order[#order + 1] = id end end
  local a, hp = self.active, self.hunt and self.hunt.p
  for _, id in ipairs(ob.npcs or {}) do
    if a and a.mob and self:NpcName(id) == a.mob then push(id) end
  end
  for _, id in ipairs(ob.npcs or {}) do if hp and hp.npc == id then push(id) end end
  for _, id in ipairs(ob.npcs or {}) do push(id) end
  for k, id in ipairs(order) do
    if k > 8 then break end
    local pct = questieRate(item, id)
    if pct and pct > 0 then return min(1, pct / 100), K.PRIOR_N, "questie", id end
  end
  return nil
end

function Live:DropInfo(q, ob)
  local prior, pn, src, npc = self:ObjectivePrior(q, ob)
  local r = self:Tracker(q, ob.i)
  local ek, ed
  if src == "route" then -- #49: the plan's p already holds the kills it was made from
    local qi = type(self.route) == "table" and type(self.route.quests) == "table" and self.route.quests[q]
    local spec = type(qi) == "table" and type(qi.obj) == "table" and qi.obj[ob.i]
    ek, ed = DR.DropCounts(spec, { kills = r.k, drops = r.d, k0 = r.k0, d0 = r.d0 })
  end
  local e = Live.DropEstimate(prior, pn, r.k, r.d, ob.need - ob.have, r.z, ek, ed)
  e.src, e.npc, e.pn = src, npc, pn
  return e
end

local function fmtPct(p)
  local v = p * 100
  if v >= 9.95 then return format("%d%%", floor(v + 0.5)) end
  return format("%.1f%%", v)
end

-- #132: the one drop % every line quotes (Hunt line, Here tile, loot row): DropInfo for item objective i of quest q, the
-- log's open objective (fb, {i, item, npcs, have, need}, when the log scan lacks it). -> "18%" or nil, the estimate.
function Live:DropPct(q, i, fb)
  local ob = fb
  for _, o in ipairs(type(self.logOpen) == "table" and self.logOpen[q] or {}) do if o.i == i then ob = o break end end
  if not (ob and ob.item) then return nil end
  local e = self:DropInfo(q, ob)
  return e.p and fmtPct(e.p) or nil, e
end

-- The objective line (#47): "Gooey Spider Leg 0/6 - 27% - ~22 kills left (Gooey Spider)", "Pygmy Venom Web Spider
-- 3/8 - 5 left", plus " - dry 9" for an unlikely dry run. mob: the one you're fighting (named instead of the
-- sources). Returns {text, short = {shorter forms, longest first}, tip = {lines}}.
function Live:ObjectiveLine(q, ob, mob)
  local left = ob.need - ob.have
  local head = format("%s %d/%d", ob.label, ob.have, ob.need)
  local names = ob.names or {}
  local who
  if mob then who = mob
  elseif #names > 0 and not (#names == 1 and names[1]:lower() == ob.label:lower()) then
    who = table.concat(names, ", ", 1, min(2, #names)) .. (#names > 2 and ", ..." or "")
  end
  local kind = ob.o and okv(ob.o.type) and ob.o.type or nil
  local forms, tip = {}, {}
  if kind == "item" then
    local e = self:DropInfo(q, ob)
    local dry = e.dry and (" - dry " .. e.dry) or ""
    if e.p then
      local pct = fmtPct(e.p)
      forms[1] = format("%s - %s - ~%d kills left%s", head, pct, e.killsLeft, dry)
      forms[2] = format("%s - %s - ~%d left%s", head, pct, e.killsLeft, dry)
      forms[3] = format("%s - ~%d left%s", head, e.killsLeft, dry)
      local how
      if e.src == "route" then how = format("plan %s", fmtPct(e.prior))
      elseif e.src == "questie" then
        how = format("QuestieDB %s%s", fmtPct(e.prior), e.npc and (" for " .. (self:NpcName(e.npc) or ("npc " .. e.npc))) or "")
      else how = "measured" end
      -- #82: label | value rows under a short title
      tip[#tip + 1] = { "Drop rate", format("%s  (%s)", pct, how) }
      tip[#tip + 1] = { "Seen", format("%d drop%s in %d kill%s", e.drops, e.drops == 1 and "" or "s", e.kills,
        e.kills == 1 and "" or "s") }
      tip[#tip + 1] = { "Kills left", format("~%d \194\183 %d or fewer 4 in 5", e.killsLeft, e.p80 or e.killsLeft) }
    else
      forms[1] = format("%s - %d more%s", head, left, dry)
      tip[#tip + 1] = { "Drop rate", "not known yet" }
      tip[#tip + 1] = "Counted after 3 kills with a drop"
    end
    local z = (self:Tracker(q, ob.i)).z or 0
    if z >= 2 and e.odds then
      tip[#tip + 1] = { format("Last %d kills", z), format("no drop (%d%% chance)", floor(100 * e.odds + 0.5)) }
    end
  else
    -- new #132: places visited or used one by one are 0/1 objectives each: say how many of the quest's are left
    local lo = type(self.logOpen) == "table" and self.logOpen[q] or nil
    local okT, all = pcall(C_QuestLog.GetQuestObjectives, q)
    -- (only objectives of this kind that need one each: "Named Mob slain 0/1" beside "Some Item 0/8" is not "2 of 2")
    local nOpen, total = 0, 0
    for _, o in ipairs(type(lo) == "table" and lo or {}) do
      if type(o) == "table" and type(o.o) == "table" and okv(o.o.type) and o.o.type == kind and o.need == 1 then nOpen = nOpen + 1 end
    end
    for _, o in ipairs(okT and type(all) == "table" and all or {}) do
      if type(o) == "table" and okv(o.type) and o.type == kind and okv(o.numRequired) and o.numRequired == 1 then total = total + 1 end
    end
    if ob.need == 1 and kind and nOpen >= 1 and total >= 2 and nOpen <= total then
      forms[1] = format("%s - %d of %d left", head, nOpen, total)
    else
      forms[1] = format("%s - %d %s", head, left, kind == "monster" and "left" or "more")
    end
  end
  if #names > 0 then
    local from = table.concat(names, ", ")
    if #from <= 34 then tip[#tip + 1] = { "From", from } else tip[#tip + 1] = "From: " .. from end
  end
  table.insert(tip, 1, { title = head })
  local text = forms[1] .. (who and format(" (%s)", who) or "")
  local short = {}
  if who then short[1] = forms[1] end
  for k = 2, #forms do short[#short + 1] = forms[k] end
  return { text = text, short = short, tip = tip }
end


-- Open objectives of quest q, each with its source mobs; notes progress and drops on the way.
function Live:OpenObjectives(q, now)
  local objs = C_QuestLog.GetQuestObjectives(q)
  if type(objs) ~= "table" or #objs == 0 then return {} end
  local s = self.step
  local sources = self:QuestSources(q)
  -- the step's mobs when QuestieDB can't say
  local stepNames = {}
  if s and s.q == q then
    for _, id in ipairs(s.mobs or {}) do
      local n = self:NpcName(id)
      if n then stepNames[#stepNames + 1] = n end
    end
  end
  self.objSeen = self.objSeen or {}
  self.objProg = self.objProg or {}
  local open = {}
  for i, o in ipairs(objs) do
    local have, need = o.numFulfilled, o.numRequired
    if okv(have) and okv(need) then
      local key = q .. ":" .. i
      local last = self.objSeen[key]
      if last and have > last then
        self.objProg[key] = now
        if o.type == "item" then
          local r = self:Tracker(q, i)
          r.d = r.d + (have - last)
          r.z = 0 -- the dry run ends (#47)
        end
      end
      self.objSeen[key] = have
      if not o.finished and have < need then
        local label = objLabel(o)
        local src = matchSource(sources, label)
        local names, nameSet = {}, {}
        local npcs = src and src.npcs or (s and s.q == q and s.mobs) or {}
        for _, id in ipairs(npcs) do
          local n = self:NpcName(id)
          if n and not nameSet[n] then nameSet[n] = true; names[#names + 1] = n end
        end
        if not src then
          for _, n in ipairs(stepNames) do if not nameSet[n] then nameSet[n] = true; names[#names + 1] = n end end
        end
        local item = src and src.item or (o.type == "item" and okv(o.objectID) and tonumber(o.objectID)) or nil
        open[#open + 1] = { q = q, i = i, o = o, key = key, label = label, have = have, need = need,
          names = names, nameSet = nameSet, npcs = npcs, known = src ~= nil or #stepNames > 0, item = item }
      end
    end
  end
  return open
end

-- Every quest in the log: questID -> open objectives (the step's quest too, if the log API is missing).
function Live:ScanLog(now)
  -- #182: one scan per quest log change (DR.Gen.quest), step and number of entries; again after Live.MEMO_SEC
  local QL = C_QuestLog
  local nE = DR.QuestLogInfos().n -- #186
  local mkey = DR.Gen.Key("quest", "step") .. ":" .. nE .. (inCombat() and ":c" or "") -- (secret objectives in combat)
  local m = Live.MemoHit("scanlog", mkey, now)
  if m and m.v == QL.GetQuestObjectives and m.log then self.logOpen = m.log return end
  local log = {}
  if C_QuestLog.GetInfo then
    local infos = DR.QuestLogInfos() -- #177: kept per quest log change
    for i = 1, infos.n do
      local info = infos[i]
      if info and not info.isHeader and info.questID then log[info.questID] = self:OpenObjectives(info.questID, now) end
    end
  end
  -- new #129: only without the log API: with it, a quest not in the log (an ACCEPT step's) has no open objectives to hunt
  local s = self.step
  if s and s.q and not log[s.q] and not C_QuestLog.GetInfo then log[s.q] = self:OpenObjectives(s.q, now) end
  self.logOpen = log
  m = Live.MemoPut("scanlog", mkey, now, QL.GetQuestObjectives)
  if m then m.log = log end
end

-- Which quest objective you're working on by what you're fighting: your combat target, your last
-- kills (3, within 90 s), hostile nameplates in combat as a tie-break. Kept for 2 min after the
-- last matching kill.
function Live:UpdateActive(now)
  local log = self.logOpen or {}
  local kills = {}
  local kl = self.killLog
  for k = #kl, max(1, #kl - K.ACTIVE_KILLS + 1), -1 do
    if now - kl[k].t <= K.ACTIVE_WINDOW then kills[#kills + 1] = kl[k] end
  end
  local combat = inCombat()
  local tname
  if UnitExists("target") and (not UnitCanAttack or UnitCanAttack("player", "target")) and not UnitIsDead("target") then
    local n = UnitName("target")
    local fighting = combat or (UnitAffectingCombat and UnitAffectingCombat("target"))
    if okv(n) and fighting then tname = n end
  end
  local plates = {}
  if combat then
    for _, u in ipairs(Live.PlateUnits()) do -- #182
      if UnitExists(u) and (not UnitCanAttack or UnitCanAttack("player", u)) then
        local n = UnitName(u)
        if okv(n) then plates[n] = true end
      end
    end
  end
  local s = self.step
  local best, bestScore, bestT, bestMob, bestWhy
  for q, open in pairs(log) do
    for _, ob in ipairs(open) do
      if ob.known then
        local t, mob, why
        for _, e in ipairs(kills) do
          if ob.nameSet[e.name] and (not t or e.t > t) then t, mob, why = e.t, e.name, "kill" end
        end
        if tname and ob.nameSet[tname] then t, mob, why = now, tname, "target" end
        if t then
          local score = t
          for n in pairs(plates) do if ob.nameSet[n] then score = score + 0.5 break end end
          if s and s.q == q then score = score + 0.25 end
          if not bestScore or score > bestScore then best, bestScore, bestT, bestMob, bestWhy = ob, score, t, mob, why end
        end
      end
    end
  end
  local a = self.active
  if best then
    self.active = { q = best.q, i = best.i, t = bestT, mob = bestMob, reason = bestWhy .. " " .. bestMob }
  elseif a then
    -- still open, still recent?
    local open = log[a.q]
    local still = false
    for _, ob in ipairs(open or {}) do if ob.i == a.i then still = true break end end
    if not still or now - a.t > K.ACTIVE_HOLD then self.active = nil end
  end
end

-- questID, objectiveIndex (C_QuestLog.GetQuestObjectives order), reason ("kill Fetid Corpse" /
-- "target Fetid Corpse"); nil when no open objective's mobs were fought in the last 2 min.
function Live:ActiveQuest()
  local a = self.active
  if a and GetTime() - a.t <= K.ACTIVE_HOLD then return a.q, a.i, a.reason end
  return nil
end

local function findOpen(open, i)
  for _, ob in ipairs(open or {}) do if ob.i == i then return ob end end
  return nil
end

function Live:TickObjective(out, map, px, py)
  local s = self.step
  local now = GetTime()
  self.objOpen, self.huntObj, self.huntActive = nil, nil, false
  if DR.Chain then DR.Chain.cur = nil end -- new #29: this tick's chain, if the step's item is made
  if C_QuestLog and C_QuestLog.GetQuestObjectives then
    self:ScanLog(now)
    self:UpdateActive(now)
  end
  local aq, ai = self:ActiveQuest()

  -- fighting for a quest that isn't the step's: that's what the window should say. #162: not on the step's own
  -- ground (its open objectives, you in its area): there the step stays NOW and its objective line is its own.
  local N = DR.Nav
  local okG, ground = true, false
  if aq and N and N.OnStepGround then okG, ground = pcall(N.OnStepGround, N, s) end
  if not okG then DR:Error("live step ground", ground) ground = false end
  if aq and not ground and not (s and s.q == aq and (s.type == "COMPLETE" or s.type == "GRIND")) then
    local ob = findOpen(self.logOpen[aq], ai)
    if ob then
      self.huntObj, self.huntActive = ob, true
      local line = self:ObjectiveLine(aq, ob, self.active.mob or ob.names[1])
      out[#out + 1] = { text = line.text, short = line.short, tip = line.tip, c = COLOR.obj, prio = 70, q = aq }
      return
    end
  end
  if not s or (s.type ~= "COMPLETE" and s.type ~= "GRIND") then return end
  -- #115: an explore step is a walk: the window says where, the trigger does the rest
  if s.type == "COMPLETE" and s.explore then
    local N = DR.Nav
    if not (s.q and N and N.ExploreDone and N.ExploreDone(s.q)) then
      out[#out + 1] = { text = "Explore " .. tostring(s.explore), c = COLOR.obj, prio = 70 }
    end
    return
  end
  -- #160: a craft step is made, not hunted: what to make, and on hover the recipe, the mats and where to buy them
  if s.type == "COMPLETE" and type(s.craft) == "table" then
    local N, C = DR.Nav, DR.Craft
    if not (s.q and N and N.CraftDone and N.CraftDone(s.q, { s.craft.name })) then
      -- new #29: what to do first: fetch it (bank, mail, an alt), gather the mats, craft, or buy it
      local okC, st = pcall(function() return DR.Chain and DR.Chain:ForStep(s, nil, map, px, py, now) end)
      if not okC then DR:Error("live chain", st)
      elseif type(st) == "table" and st.line then
        out[#out + 1] = { text = st.line, short = st.short, tip = st.tip, c = COLOR.obj, prio = 70 }
        return
      end
      local line = C and C.CraftLine and C.CraftLine(s.craft) or ("Craft " .. tostring(s.craft.name))
      local tip = { { title = line } }
      for _, r in ipairs(C and C.CraftTip and C.CraftTip(s.craft) or {}) do tip[#tip + 1] = { r[1], r[2] } end
      out[#out + 1] = { text = line, short = { format("%s %d %s", tostring(s.craft.verb or "Craft"), tonumber(s.craft.n) or 1,
        tostring(s.craft.name)) }, tip = tip, c = COLOR.obj, prio = 70 }
    end
    return
  end

  if s.q and self.logOpen then
    local all = self.logOpen[s.q] or {}
    local open = all
    if type(s.obj) == "table" and #s.obj > 0 then
      local want = {}
      for _, k in ipairs(s.obj) do want[k] = true end
      open = {}
      for _, ob in ipairs(all) do if want[ob.i] then open[#open + 1] = ob end end
    elseif s.noExplore then -- #115: the explore objective has its own step
      open = {}
      for _, ob in ipairs(all) do
        if not (type(ob.o) == "table" and DR.Plain(ob.o.type) == "event") then open[#open + 1] = ob end
      end
    elseif type(s.noCraft) == "table" then -- #160: so do the items a profession makes
      open = {}
      for _, ob in ipairs(all) do
        local text = type(ob.o) == "table" and DR.Plain(ob.o.text)
        local crafted = false
        for _, n in ipairs(s.noCraft) do
          if type(text) == "string" and type(n) == "string" and text:find(n, 1, true) then crafted = true end
        end
        if not crafted then open[#open + 1] = ob end
      end
    end
    self.objOpen = open
    if #open == 0 then return end

    -- which objective: the one you're fighting for, else the one that moved last,
    -- else what's around you, else the closest to done
    local pick = aq == s.q and findOpen(open, ai) or nil
    local pickT
    -- #325: objectives in places apart: the nearest open one (Live:SpotPick keeps it until an objective changes)
    if not pick then
      local okS, sp = pcall(self.SpotPick, self, s, all, open, map, px, py, now)
      if not okS then DR:Error("live spot pick", sp) elseif sp then pick = sp end
    end
    if not pick then
      for _, ob in ipairs(open) do
        local t = self.objProg[ob.key]
        if t and now - t < K.PROGRESS_RECENT and (not pickT or t > pickT) then pick, pickT = ob, t end
      end
    end
    if not pick then
      local fighting = self:FightingNames()
      for _, ob in ipairs(open) do
        for n in pairs(fighting) do
          if ob.nameSet[n] then pick = ob break end
        end
        if pick then break end
      end
    end
    if not pick then
      for _, ob in ipairs(open) do
        local left = ob.need - ob.have
        if not pick or left < pick.need - pick.have
          or (left == pick.need - pick.have and ob.have / ob.need > pick.have / pick.need) then pick = ob end
      end
    end
    self.huntObj = pick
    local oa = self.objActive -- the same table while the pick holds: the window's signature compares it by ref (#1009)
    if not (type(oa) == "table" and oa.q == s.q and oa.i == pick.i) then self.objActive = { q = s.q, i = pick.i } end
    -- new #29: an item no mob drops that you make (a Silver Bar): its chain, not a hunt in the area
    if type(pick.o) == "table" and DR.Plain(pick.o.type) == "item" then
      local okC, st = pcall(function() return DR.Chain and DR.Chain:ForStep(s, pick, map, px, py, now) end)
      if not okC then DR:Error("live chain", st)
      elseif type(st) == "table" and st.line then
        self.huntObj = nil
        out[#out + 1] = { text = st.line, short = st.short, tip = st.tip, c = COLOR.obj, prio = 70 }
        if #open > 1 then
          local also = {}
          for _, ob in ipairs(open) do
            if ob ~= pick then also[#also + 1] = format("%s %d/%d", ob.label, ob.have, ob.need) end
          end
          out[#out + 1] = { text = "also: " .. table.concat(also, ", "), c = COLOR.mild, prio = 69 }
        end
        return
      end
    end

    -- "Gooey Spider Leg 0/6 - 27% - ~22 kills left (Gooey Spider)" / "... 3/8 - 5 left" (#47)
    local line = self:ObjectiveLine(s.q, pick)
    out[#out + 1] = { text = line.text, short = line.short, tip = line.tip, c = COLOR.obj, prio = 70, q = s.q }
    if #open > 1 then
      local also = {}
      for _, ob in ipairs(open) do
        if ob ~= pick then also[#also + 1] = format("%s %d/%d", ob.label, ob.have, ob.need) end
      end
      out[#out + 1] = { text = "also: " .. table.concat(also, ", "), c = COLOR.mild, prio = 69 }
    end
    return
  end

  if s.type == "GRIND" then
    local mobTxt
    if s.mobs and #s.mobs > 0 then
      local n, name = self:MobsInView(s.mobs)
      if n > 0 then mobTxt = format("%s (%d in view)", name, n)
      else mobTxt = self:NpcName(s.mobs[1]) end
    end
    if type(s.rep) == "table" then -- #841: a reputation's kills
      local txt = DR.Rep and DR.Rep.GrindText(s)
      if txt then out[#out + 1] = { text = format("Grind%s: %s", mobTxt and (" " .. mobTxt) or "", txt), c = COLOR.obj, prio = 70 } end
      return
    end
    local level, xp, xpMax = UnitLevel("player"), UnitXP("player"), UnitXPMax("player")
    local target = type(s.note) == "string" and tonumber(s.note:match("until (%d+)"))
    local rem = DR.Nav and DR.Nav.GrindXPLeft and DR.Nav.GrindXPLeft(s) -- new #115 (Z2): the live target first
    if rem then
      target = nil
    elseif target then
      if level >= target then return end
      rem = (xpMax - xp) + (target - level - 1) * xpMax -- later levels approximated by this one
    elseif s.xp then
      rem = s.xp - self.stepXP
    end
    if not rem or rem <= 0 then return end
    local avg
    if #self.kills > 0 then
      local sum = 0
      for _, v in ipairs(self.kills) do sum = sum + v end
      avg = sum / #self.kills
    elseif self.route and self.route.mobXP then
      avg = self.route.mobXP[s.map or map]
    end
    local txt = format("Grind%s: %s XP to go", mobTxt and (" " .. mobTxt) or "", fmtNum(rem))
    if avg and avg > 0 then txt = txt .. format(" (~%d kills)", ceil(rem / avg)) end
    out[#out + 1] = { text = txt, c = COLOR.obj, prio = 70 }
  end
end

-- Count a kill for the drop rate of every open item objective in the log it can drop for.
function Live:CountKill(mob)
  local kl = self.killLog
  kl[#kl + 1] = { name = mob, t = GetTime() }
  while #kl > 10 do table.remove(kl, 1) end
  for q, open in pairs(self.logOpen or {}) do
    for _, ob in ipairs(open) do
      if ob.o.type == "item" then
        local hit
        if ob.known then hit = ob.nameSet[mob]
        else hit = self.objActive and self.objActive.q == q and self.objActive.i == ob.i end -- nothing known: the chosen one
        if hit then
          local r = self:Tracker(q, ob.i)
          r.k = r.k + 1
          r.z = (r.z or 0) + 1 -- kills since the last drop (#47)
        end
      end
    end
  end
end

-- Feature: hunt arrow, to the nearest QuestieDB spawn of the chosen objective's mobs
-- Questie's ZoneDB, else the data plugin's area table (DR.Data.AreaUi, as Router.lua's questie())
local uiOfArea = {}
local function areaUi(area) return DR.Data and DR.Data.AreaUi and DR.Data.AreaUi(area, uiOfArea) or nil end

Live.huntSeen = {}
local huntPts = {} -- objective key .. map -> {{x, y, npc, key}}

function Live:HuntPoints(ob, map)
  local ck = ob.key .. "@" .. map
  local pts = huntPts[ck]
  if pts then return pts end
  pts = {}
  for _, npc in ipairs(ob.npcs) do
    local spawns = qdb("NpcDB", npc, "spawns")
    if type(spawns) == "table" then
      for area, list in pairs(spawns) do
        if areaUi(area) == map and type(list) == "table" then
          for _, p in ipairs(list) do
            if type(p) == "table" and p[1] and p[2] then
              pts[#pts + 1] = { x = p[1], y = p[2], npc = npc, key = npc .. ":" .. p[1] .. ":" .. p[2] }
            end
          end
        end
      end
    end
  end
  huntPts[ck] = pts
  return pts
end

-- #153: the locals the later parts of Live use (each re-localizes them from Live._)
Live._.objLabel, Live._.qdb, Live._.questieRate, Live._.fmtPct = objLabel, qdb, questieRate, fmtPct
Live._.areaUi = areaUi
