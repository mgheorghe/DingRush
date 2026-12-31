-- Router, part 1/13 (#153): the one live router: the step you are on, the gate guard, deferrals, the decision log.
-- Replan (the later parts) plans the route from where you are; a planner route never leads, the live router plans
-- over it (new #95). Contract C8: Loaded, Band, StepRisk, Why, Contested, Area.

local _, DR = ...

local Router = {}
DR.Router = Router

local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
local tremove = table.remove

-- The router's tunables (DR.Tunables "Router"): leave rule, deferrals, overrides, the away clock, an unplaced step.
Router.K = {
  GROUP_NEED_SEC = 5,  -- #261: the party a quest needs is read again after this (the tip row asks often)
  LEAVE_MIN_T = 180,     -- leave rule: offer only after this long in the area ...
  LEAVE_PLAN_FRAC = 0.3, -- ... and this share of the planned time
  LEAVE_RATE = 0.8,      -- offer when the visit's rate is below this x lambda_hat
  IDLE_DEFER = 240,      -- auto-defer after this long without progress (mobs seen or killed)
  IDLE_MAX_F = 0.8,      -- never auto-defer a visit this far done
  DEATH_WINDOW = 600,    -- two deaths in this many seconds in one area defer it
  CONTEST_BUSY = 120,    -- tapped share > 0.5 or 2+ players for this long
  OVERRIDE_HOLD = 600,   -- a quest the player went back to is left alone this long
  OVERRIDE_MAX = 2,      -- after this many overrides, never again this session
  AWAY_SEC = 60,         -- #129: this long with no movement, fight or XP (or AFK): the visit and step clocks wait
  UNPLACED_SEC = 600,    -- #115: a step whose place is not known costs this much in the order, never 0
}
local RK = Router.K
local DEFAULTS = { deathCost = 130, respawn = 300, pathFactor = DR.Model.K.PATH, runSpeed = DR.Model.K.RUN, hearthCD = 3600,
  hearthCast = 30, logCap = 40 }
local EN_DASH, DOT = "\226\128\147", " \194\183 "

local function say(msg) DR.Print(msg) end
local function nav() return DingRushLog and DingRushLog.nav end
local function clock()
  local f = debugprofilestop
  if f then return f() end
  return (GetTime and GetTime() or 0) * 1000
end
local num = DR.U.num

-- pcall a unit API and drop secret values (Forever hands some out in combat).
local function plainCall(f, ...)
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, ...)
  if not ok then return nil end
  return DR.Plain(v)
end

Router.decisions = {}        -- { {t, kind, text}, ... } newest last, max 50
Router.said = {}             -- chat keys already said this session
Router.reopened = {}         -- quests whose deferral lifted (said once)
Router.session = { deaths = {}, pdMul = {}, contest = {}, overrides = {}, overrideT = {} }

-- Route tables. The planner (version 2) route, or nil: areas[].spk / pd / xpk by model.levels (tools/cost.py).
-- Navigator.lua owns the step pointer and the order; the router only decides and asks it to move.
function Router:Route()
  local N = DR.Nav
  local r = N and N.route
  if type(r) == "table" and (tonumber(r.version) or 1) >= 2 and type(r.areas) == "table" then return r end
  return nil
end

-- C8: true on a version 2 (planner) route; On() also on a route planned in the game.
function Router:Loaded() return self:Route() ~= nil end

-- A route planned in the game (source = "live").
function Router:Live()
  local N = DR.Nav
  local r = N and N.route
  return type(r) == "table" and r.source == "live" or false
end

-- The per-step rules (visit clocks, leave offer, contested camps) run on a planner route and a live plan alike.
function Router:On() return self:Loaded() or self:Live() end

-- The camp a COMPLETE step hunts in: its hunt area on a planner route, else the quest (a negative id, so the two
-- never meet in session.contest / deaths).
function Router:CampId(step)
  if type(step) ~= "table" then return nil end
  local a = tonumber(step.area)
  if a and self:Loaded() then return a end
  local q = tonumber(step.q)
  return q and -q or nil
end

function Router:Model(k)
  local r = self:Route()
  local m = r and type(r.model) == "table" and r.model
  return (m and tonumber(m[k])) or DEFAULTS[k]
end

-- Calibration factor for a step type (V4): calib.byType[type] x calib.byType.idle (the session time beyond the typed work;
-- 1 when absent), else calib.factor, else 1. Accepts the calibration types (objective, loop, travel, grind, talk) or a step
-- type (COMPLETE, GRIND, DUNGEON, TRAVEL/FLY/HEARTH, else talk). `route` defaults to the loaded route.
local STEP_KIND = { COMPLETE = "objective", GRIND = "grind", DUNGEON = "loop", TRAVEL = "travel",
  FLY = "travel", HEARTH = "travel" }
function Router:CalibFor(kind, route)
  local r = route or (DR.Nav and DR.Nav.route)
  local c = type(r) == "table" and type(r.calib) == "table" and r.calib or nil
  if not c then return 1 end
  local k = kind and (STEP_KIND[kind] or kind) or nil
  if k and STEP_KIND[kind] == nil and (k == "objective" or k == "loop" or k == "travel" or k == "grind") then
    -- a calibration type name as given
  elseif k and STEP_KIND[kind] == nil then
    k = "talk"
  end
  local bt = type(c.byType) == "table" and c.byType or nil
  local f = bt and k and tonumber(bt[k])
  if f then return f * (tonumber(bt.idle) or 1) end
  return tonumber(c.factor) or 1
end

-- XP/h band (Monte Carlo P10, P50, P90) or nil.
function Router:Band()
  local r = self:Route()
  local b = r and r.band
  if type(b) ~= "table" or not tonumber(b.p50) then return nil end
  return tonumber(b.p10), tonumber(b.p50), tonumber(b.p90)
end

-- Value of a per-level array at `level` (model.levels index), linear between levels; nil slots
-- take the nearest known value.
local function atLevel(r, arr, level)
  if type(arr) ~= "table" then return nil end
  local lv = type(r.model) == "table" and r.model.levels
  if type(lv) ~= "table" or #lv == 0 then return tonumber(arr[1]) end
  local lo, hi = 1, #lv
  for k = 1, #lv do
    if lv[k] <= level then lo = k end
  end
  for k = #lv, 1, -1 do
    if lv[k] >= level then hi = k end
  end
  if hi < lo then hi = lo end
  local a, b = tonumber(arr[lo]), tonumber(arr[hi])
  if a == nil and b == nil then
    for k = 1, #lv do
      local x = tonumber(arr[lo - k]) or tonumber(arr[hi + k])
      if x then return x end
    end
    return nil
  end
  if a == nil then return b end
  if b == nil or lo == hi or lv[hi] == lv[lo] then return a end
  return a + (b - a) * (level - lv[lo]) / (lv[hi] - lv[lo])
end
Router.AtLevel = atLevel

function Router:AreaById(id)
  local r = self:Route()
  id = tonumber(id)
  return r and id and type(r.areas[id]) == "table" and r.areas[id] or nil
end

-- C8: the areas[] entry for a COMPLETE or GRIND step (DUNGEON.area is a map area, not a hunt area).
function Router:Area(step)
  if type(step) ~= "table" or not (step.type == "COMPLETE" or step.type == "GRIND") then return nil end
  return self:AreaById(step.area)
end

-- V5 (#65): P(contested) for area `id` at a local hour (default: now) from areas[id].crowd (24 values, [1] =
-- 00:00-00:59), or nil without data.
function Router:CrowdPrior(id, hour)
  local a = self:AreaById(id)
  local c = a and a.crowd
  if type(c) ~= "table" then return nil end
  hour = tonumber(hour) or (self.hourFn and self.hourFn()) or tonumber(date and date("%H"))
  if not hour then return nil end
  local p = tonumber(c[floor(hour) % 24 + 1])
  if not p then return nil end
  return max(0, min(1, p))
end

-- Seconds per kill (whole cycle) in area `id` at `level`, with this session's corrections:
-- contested -> max(spk, respawn x (1 + players) / n); a death here -> pd counted again.
function Router:Spk(id, level)
  local a = self:AreaById(id)
  if not a then return nil end
  local r = self:Route()
  local spk = atLevel(r, a.spk, level)
  if not spk then return nil end
  local c = self.session.contest[tonumber(id)]
  if c and c.on then
    spk = max(spk, self:Model("respawn") * (1 + (c.players or 0)) / max(1, tonumber(a.n) or 1))
  end
  local mul = self.session.pdMul[tonumber(id)]
  if mul and mul > 1 then spk = spk + (atLevel(r, a.pd, level) or 0) * (mul - 1) * self:Model("deathCost") end
  return spk
end

function Router:Pd(id, level)
  local a = self:AreaById(id)
  if not a then return nil end
  local pd = atLevel(self:Route(), a.pd, level)
  if not pd then return nil end
  return min(1, pd * (self.session.pdMul[tonumber(id)] or 1))
end

function Router:Xpk(id, level)
  local a = self:AreaById(id)
  return a and atLevel(self:Route(), a.xpk, level) or nil
end

-- Party of two counts as level + 2, three or more as level + 3.
function Router:GroupBonus()
  local n = GetNumGroupMembers and num(GetNumGroupMembers()) or 0
  if n >= 3 then return 3 elseif n == 2 then return 2 end
  return 0
end

-- Players in the party (1 = solo; a raid counts as 5).
function Router:PartySize()
  local n = GetNumGroupMembers and num(GetNumGroupMembers()) or 0
  return max(1, min(5, floor(n or 0)))
end

-- #62: the party quest q needs (route.quests[q].group, 2..5), nil for a solo quest. new #130: the one rule of
-- Waits.lua, without the cMaNGOS group flag (it marks dungeon and raid quests too: GateCheck would hold them for a
-- party).
function Router:GroupNeed(q)
  local r = self:Route()
  local qi = q and r and type(r.quests) == "table" and r.quests[q]
  local W = DR.Waits
  if W and W.GroupNeed then
    local WL = DR.WaitsLearn -- #1429: deaths on it keep the need at any level
    return W.GroupNeed(q, qi, nil, nil, true, nil, nil, not (WL and q and WL.Need(q)) and DR.Nav.MyLevel() or nil)
  end
  local g = type(qi) == "table" and tonumber(qi.group) or nil
  if g and g >= 2 then return min(5, floor(g)) end
  return nil
end

-- The level a COMPLETE step needs: its hunt area's gate, else the quest's gate.
function Router:StepGate(s)
  if type(s) ~= "table" or s.type ~= "COMPLETE" then return nil end
  local a = self:Area(s)
  -- #91: the step's own gate (its objective mobs, what the planner checked) before the area's (every mob there)
  local g = tonumber(s.objGate) or (a and tonumber(a.gate))
  if not g and s.q then
    local r = self:Route()
    local qi = r and type(r.quests) == "table" and r.quests[s.q]
    g = type(qi) == "table" and tonumber(qi.gate) or nil
  end
  if g and g <= 0 then g = nil end
  return g and floor(g + 0.5) or nil
end

local function lvlText(a)
  local l = type(a) == "table" and a.lvl
  if type(l) ~= "table" or not l[1] then return nil end
  if l[2] and l[2] ~= l[1] then return format("%d%s%d", floor(l[1]), EN_DASH, floor(l[2])) end
  return tostring(l[1])
end

-- C8: { d, gate, packed, risk, why } for the step's hunt area, or nil.
function Router:StepRisk(step)
  local a = self:Area(step)
  if not a then return nil end
  local level = DR.Nav.MyLevel()
  local l = a.lvl
  local hi = type(l) == "table" and tonumber(l[2] or l[1]) or nil
  local gate = self:StepGate(step)
  local packed = (tonumber(a.adds) or 0) >= 0.5
  local id = tonumber(step.area)
  local pd = self:Pd(id, level)
  local risk = tonumber(step.risk)
  if pd and (self.session.pdMul[id] or 1) > 1 then risk = max(risk or 0, pd) end
  risk = risk or pd
  local parts = {}
  local lt = lvlText(a)
  if lt then parts[#parts + 1] = lt end
  if packed then parts[#parts + 1] = "packed" elseif a.iso then parts[#parts + 1] = "isolated" end
  local c = self.session.contest[id]
  if c and c.on then parts[#parts + 1] = "contested" end
  if self.session.pdMul[id] then parts[#parts + 1] = "died here" end
  if gate and level + self:GroupBonus() < gate then parts[#parts + 1] = "back at " .. gate end
  return { d = hi and (hi - level) or nil, gate = gate, packed = packed, risk = risk, why = table.concat(parts, DOT) }
end

-- Decisions: nav.history, "nd" records, chat once per key, Why(). kind: defer, leave, switch, alt, grind, hearth, reopen,
-- contested, death, override. opts.key: say in chat once per key (nil = never say); opts.history: also add to nav.history.
function Router:Decide(kind, text, step, q, pred, obs, opts)
  opts = opts or {}
  local d = { t = time(), kind = kind, text = text }
  local list = self.decisions
  list[#list + 1] = d
  while #list > 50 do tremove(list, 1) end
  local n = nav()
  if opts.history and n and type(n.history) == "table" then
    n.history[#n.history + 1] = { time(), n.step, n.step, kind }
    while #n.history > 300 do tremove(n.history, 1) end
  end
  local idx = type(step) == "table" and step._idx or nil
  if DR.RecDecision then -- Recorder.lua pins the field order (C9)
    DR:RecDecision(kind, idx, q, text, pred, obs)
  else
    DR:Rec("nd", kind, idx, q, text, pred and floor(pred + 0.5) or nil, obs and floor(obs + 0.5) or nil)
  end
  if opts.key and not self.said[opts.key] then
    self.said[opts.key] = true
    say("|cffffa040" .. tostring(text) .. "|r")
  end
  return d
end

-- C8: the last n decisions, oldest first, for /dr why: { {t, kind, text}, ... }.
function Router:Why(n)
  n = tonumber(n) or 5
  local out, list = {}, self.decisions
  for k = max(1, #list - n + 1), #list do out[#out + 1] = list[k] end
  return out
end

-- Deferrals (nav.defer[q] = {untilLevel, untilT?, why, area?, t}) and player overrides. #106: a quest the player took out
-- of the plan with the NOW card's X (DingRushLog.refused["step:q:<id>"]) is put off for good, until /dr advice reset.
local TAKEN_OUT = { why = "you took it out of the plan with the x (/dr advice reset undoes it)", blocked = true }
function Router:Deferred(q)
  if q and DR.AdviceBlocked and DR.AdviceBlocked("step:q:" .. tostring(q)) then return TAKEN_OUT end
  -- V6 (new #77): a quest outside the plan's current stay is put off (DR.Plan.Hold)
  local Pl = DR.Plan
  if Pl then
    local h = Pl.Hold(q)
    if h then return h end
  end
  local n = nav()
  local d = q and n and type(n.defer) == "table" and n.defer[q]
  if not d then return nil end
  -- a group-only quest waits for the party (#62); a level gate counts the party bonus while grouped
  local g = tonumber(d.untilGroup)
  local level = DR.Nav.MyLevel() + (d.gated and self:GroupBonus() or 0)
  if g then
    if self:PartySize() < g then return d end
  end
  if g or (d.untilLevel and level >= d.untilLevel) or (d.untilT and time() >= d.untilT)
    or (not d.untilLevel and not d.untilT) then
    n.defer[q] = nil
    self.reopened[q] = true
    return nil
  end
  return d
end

-- Deferrals that lifted (level up, time): said once (the live router's next plan takes them in again).
function Router:ReopenCheck()
  local n = nav()
  if not (n and type(n.defer) == "table") then return 0 end
  local open = {}
  for q in pairs(n.defer) do open[#open + 1] = q end
  local k = 0
  for _, q in ipairs(open) do
    local e = type(n.defer[q]) == "table" and n.defer[q] or {}
    local g = tonumber(e.untilGroup) or (e.gated and self:GroupBonus() > 0 and tonumber(e.untilLevel)
      and DR.Nav.MyLevel() < tonumber(e.untilLevel))
    if not self:Deferred(q) then
      k = k + 1
      local how = g and format("party of %d", self:PartySize()) or format("level %d", DR.Nav.MyLevel())
      self:Decide("reopen", format("%s is open again (%s)", DR.Nav.QuestName(q), how), nil, q,
        nil, nil, { key = "reopen:" .. q .. ":" .. (g and ("g" .. self:PartySize()) or DR.Nav.MyLevel()) })
    end
  end
  return k
end

function Router:Overridden(q)
  if not q then return false end
  local s = self.session
  if (s.overrides[q] or 0) >= RK.OVERRIDE_MAX then return true end
  local t = s.overrideT[q]
  return t ~= nil and GetTime() - t < RK.OVERRIDE_HOLD
end

-- The player went back to quest q (fighting for it, objective progress) after the router
-- deferred it: follow them, and count it.
function Router:PlayerOverride(q)
  local n = nav()
  if not q or not n then return false end
  local hit = false
  if type(n.defer) == "table" and n.defer[q] then n.defer[q] = nil; hit = true end
  if not hit then return false end
  local s = self.session
  s.overrides[q] = (s.overrides[q] or 0) + 1
  s.overrideT[q] = GetTime()
  self:Decide("override", format("Following you on %s", DR.Nav.QuestName(q)), nil, q)
  if DR.Override then DR:Override("router", q) end -- ov record (#43)
  return true
end

-- Gate guard for step s: nil when it may be done now, else {gate, why, quiet?, key?}.
-- A quest deferred for another reason (deaths, leave rule) counts as gated until it lifts.
function Router:GateCheck(s)
  if not self:Loaded() or type(s) ~= "table" or s.type ~= "COMPLETE" or not s.q then return nil end
  local q = s.q
  if self:Overridden(q) then return nil end
  local d = self:Deferred(q)
  if d then
    return { gate = d.untilLevel, why = d.why, quiet = true, untilT = d.untilT, group = tonumber(d.untilGroup),
      gated = d.gated }
  end
  local need = self:GroupNeed(q)
  local D = DR.Duo -- #215: a duo partner heard just now makes a party of 2
  if need and self:PartySize() < need and not (D and D.GroupMet and D.GroupMet(need)) then -- #62: group-only while solo
    return { group = need, key = "group:" .. q .. ":" .. need,
      why = format("%s: group quest (party of %d); back when you group", s.name or DR.Nav.QuestName(q), need) }
  end
  local g = self:StepGate(s)
  if not g or DR.Nav.MyLevel() + self:GroupBonus() >= g then return nil end
  local a = self:Area(s)
  local bits = {}
  local lt = lvlText(a)
  if lt then bits[#bits + 1] = "mobs " .. lt end
  if a and (tonumber(a.adds) or 0) >= 0.5 then bits[#bits + 1] = "packed" end
  local why = format("%s: %s; back at %d", s.name or DR.Nav.QuestName(q),
    #bits > 0 and table.concat(bits, ", ") or "too high for you now", g)
  return { gate = g, why = why, key = "gate:" .. tostring(s.area or q) .. ":" .. g, gated = true }
end

-- #62, GROUP_ROSTER_UPDATE: a party of 2+ opens group-only quests and the party gates (level + 2 / + 3);
-- going solo puts them off again. One "nd group" record per change (pred = old size, obs = new size).
function Router:OnGroupChange()
  if not self:Loaded() then return nil end
  local size, was = self:PartySize(), self.party or 1
  if size == was then return nil end
  self.party = size
  local text
  if size >= 2 then
    text = format("Party of %d: group quests open, mobs up to level %d count as safe", size,
      DR.Nav.MyLevel() + self:GroupBonus() + 2)
  else
    text = "Solo again: group quests wait for a party, solo level gates are back"
  end
  self:Decide("group", text, nil, nil, was, size, { key = "group:" .. was .. ">" .. size })
  self:ReopenCheck()
  local N = DR.Nav
  if N and N.GateGuard and N:GateGuard() and N.StepChanged then N:StepChanged() end
  -- (the live router plans again, or compares the seed again, from DR.Situation: Replan:SituationCheck)
  return size >= 2 and "group" or "solo"
end

-- #153: the locals the later parts use (each re-localizes them from Router._)
Router._ = {}
Router._.DEFAULTS, Router._.say = DEFAULTS, say
Router._.nav, Router._.clock, Router._.num = nav, clock, num
Router._.plainCall = plainCall
