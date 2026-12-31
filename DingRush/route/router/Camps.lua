-- Router, part 2/13 (#153): contested camps, deaths, the leave rule, the tip row, the session reset.
local _, DR = ...
local Router = DR.Router
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
local tremove = table.remove
-- #153: the earlier parts' locals (Router._)
local RK, DEFAULTS = Router.K, Router._.DEFAULTS
local nav, num, plainCall = Router._.nav, Router._.num, Router._.plainCall
-- Contested camps: Live (or our own nameplate scan) reports {free, tapped, players} every few seconds in a COMPLETE area.
-- Nameplate sample for these NPC ids: objective mobs alive and free, tapped by others, other players. Every read goes
-- through pcall + DR.Plain; a secret value just doesn't count.
function Router:ScanPlates(mobs)
  local get = C_NamePlate and C_NamePlate.GetNamePlates
  if type(get) ~= "function" then return nil end
  if DR.PlatesOn and DR.PlatesOn() == false then return nil end -- #94: enemy nameplates off
  local ok, plates = pcall(get)
  -- No nameplates at all (switched off, or nothing in range) says nothing about the camp.
  if not ok or type(plates) ~= "table" or #plates == 0 then return nil end
  local want = {}
  if type(mobs) == "table" then for _, id in ipairs(mobs) do want[tonumber(id) or -1] = true end end
  local free, tapped, players = 0, 0, 0
  for _, p in ipairs(plates) do
    local unit = type(p) == "table" and DR.Plain(p.namePlateUnitToken or (type(p.UnitFrame) == "table" and p.UnitFrame.unit))
    if type(unit) == "string" then
      if plainCall(UnitIsPlayer, unit) then
        if not (plainCall(UnitIsUnit, unit, "player") or plainCall(UnitInParty, unit) or plainCall(UnitInRaid, unit)) then
          players = players + 1
        end
      else
        local guid = plainCall(UnitGUID, unit)
        local id = type(guid) == "string" and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")) or nil
        if id and want[id] and not plainCall(UnitIsDead, unit) then
          if plainCall(UnitIsTapDenied, unit) then tapped = tapped + 1 else free = free + 1 end
        end
      end
    end
  end
  return { free = free, tapped = tapped, players = players, t = GetTime() }
end

-- C8: Live calls this with {free, tapped, players}; area is an area id (Router:CampId: a negative quest id on a
-- route planned in the game) or a step. Returns whether the area counts as contested now.
function Router:Contested(area, sample)
  local id = type(area) == "table" and self:CampId(area) or tonumber(area)
  if not id then return false end
  local c = self.session.contest[id]
  if type(sample) ~= "table" then return c and c.on or false end
  if sample.unknown then return c and c.on or false end -- #94: nameplates off, nothing was sampled
  local free, tapped, players = num(sample.free) or 0, num(sample.tapped) or 0, num(sample.players) or 0
  c = c or {}
  self.session.contest[id] = c
  local now = GetTime()
  local seen = free + tapped
  local busy = (seen > 0 and tapped / seen > 0.5) or players >= 2
  -- #161: an empty camp counts only when Live says so (sample.emptyOK: a camp of several spawn points, most in
  -- nameplate range, empty for CONTEST_EMPTY s); our own scan can't tell an empty camp from mobs out of range. A named target not up is a
  -- respawn wait (c.wait once its spawn points were searched, priced by Router:NamedWait), never contested.
  local empty = seen == 0 and sample.emptyOK == true and not sample.named
  c.busySince = busy and (c.busySince or now) or nil
  c.emptySince = empty and (c.emptySince or now) or nil
  if seen > 0 then c.seenT = now end
  if sample.named and seen == 0 and sample.searched then
    if not (c.wait and c.wait.npc == tonumber(sample.npc)) then
      c.wait = { npc = tonumber(sample.npc), name = sample.named, since = now }
    end
  elseif not (sample.named and seen == 0) then
    c.wait = nil
  end
  c.players, c.t = players, now
  local was = c.on
  -- a busy hour is the prior: the busy evidence is believed sooner (up to half the hold at P = 1)
  local prior = self:CrowdPrior(id) or 0
  c.prior = prior
  c.on = (c.busySince ~= nil and now - c.busySince >= RK.CONTEST_BUSY * (1 - 0.5 * prior)) or empty or false
  if c.on and not was then
    local what = players >= 2 and format("%d other players", players) or (empty and "no mobs up" or "mobs tapped by others")
    local s = DR.Nav:Current()
    self:Decide("contested", format("%s: camp contested (%s)", (s and s.name) or "this camp", what), s, s and s.q,
      nil, nil, { key = "contest:" .. id .. ":" .. floor(now / 600) })
    c.because = what
    if prior >= 0.3 then c.because = what .. format(", busy hour %d%%", floor(prior * 100 + 0.5)) end
    -- #129: the live router prices the camp up (COST.CONTEST) and plans again (or compares the seed again)
    local RP = DR.Replan
    if RP and RP.LiveWant then RP:LiveWant(format("%s is contested", (s and s.name) or "the camp"), true) end
  end
  return c.on
end

-- #161: the Radar saw r ({npc, name, tapped}), a wanted mob of step's camp (Live:ContestSeen): the camp's
-- contested flag and its empty clock go at once, a respawn wait ends (a mob not tapped ends the busy clock
-- too). A camp that was contested asks the live router to look again (the next plan prices it as it is).
function Router:ContestSeen(step, r)
  if type(step) ~= "table" then return false end
  local cleared = false
  local ids = { self:CampId(step), tonumber(step.area) }
  for _, id in pairs(ids) do
    local c = self.session.contest[id]
    if c then
      if c.on then cleared = true end
      c.on, c.emptySince, c.wait, c.because, c.seenT = false, nil, nil, nil, GetTime()
      if not (type(r) == "table" and r.tapped) then c.busySince = nil end
    end
  end
  if cleared then
    local RP = DR.Replan
    local name = type(r) == "table" and r.name or "a target"
    if RP and RP.LiveWant then
      RP:LiveWant(format("%s: %s seen, the camp isn't contested", step.name or DR.Nav.QuestName(step.q), name), true)
    end
  end
  return cleared
end

-- #161: seconds a named NPC takes to respawn: the planner's measured respawn (route.model.respawnByNpc, from
-- data/metrics world.json respawn_by_npc), else the route's respawn model (300 s by default).
function Router:RespawnSec(npc)
  local r = self:Route() or (DR.Nav and DR.Nav.route)
  local m = type(r) == "table" and type(r.model) == "table" and r.model or nil
  local by = m and type(m.respawnByNpc) == "table" and m.respawnByNpc or nil
  local v = by and (tonumber(by[tonumber(npc) or -1]) or tonumber(by[tostring(npc)])) or nil
  if v and v > 0 then return v end
  -- new #130: a route planned in the game has no measured table: the cMaNGOS spawn time, else a rare's prior (Waits.Respawn)
  local W = DR.Waits
  if W and W.Respawn and tonumber(npc) then
    local e = W.NpcInfo(tonumber(npc), Router.NpcFacts, _G.NpcDB, DR.Data and DR.Data.gen)
    local w = W.Respawn(npc, e.rank)
    if w then return w end
  end
  return (m and tonumber(m.respawn)) or DEFAULTS.respawn
end

-- new #130: an NPC's rank and spawn point count from QuestieDB (Waits.NpcInfo's reader, cached there).
function Router.NpcFacts(id)
  local D = _G.NpcDB
  if not (type(D) == "table" and D.Get) then return 0, 0 end
  local okR, rank = pcall(D.Get, id, "rank")
  local okS, sp = pcall(D.Get, id, "spawns")
  local n = 0
  for _, pts in pairs(okS and type(sp) == "table" and sp or {}) do if type(pts) == "table" then n = n + #pts end end
  return okR and tonumber(rank) or 0, n
end

-- #161: the expected wait for a named target that wasn't up when its spawn points were searched (c.wait): it
-- died at an unknown time within its respawn, so half of what is left of the respawn once you have waited
-- (at least 30 s: someone else may have it). 0 without a wait.
function Router:NamedWait(c)
  local w = type(c) == "table" and c.wait
  if type(w) ~= "table" then return 0 end
  local rs = self:RespawnSec(w.npc)
  return max(30, (rs - max(0, GetTime() - (w.since or GetTime()))) / 2)
end

-- Every few seconds in a COMPLETE area. On a planner route Live:TickContest pushes its samples to Router:Contested;
-- on a route planned in the game (#129), or without Live, they are read here: Live's last sample, else the nameplates.
function Router:ContestTick(step)
  if not (step and step.type == "COMPLETE") then return end
  local live = self:Live()
  if not (live or (self:Loaded() and step.area)) then return end
  local L = DR.Live
  if not live and L and type(L.TickContest) == "function" and DingRushDB and DingRushDB.settings
    and DingRushDB.settings.live ~= false then return end
  local sample = DR.Nav.LiveCall("Contest")
  if type(sample) ~= "table" or (sample.t and GetTime() - sample.t > 15) or (live and sample.q and sample.q ~= step.q) then
    local a = self:Area(step)
    sample = self:ScanPlates((a and a.mobs) or step.mobs)
  end
  local id = self:CampId(step)
  if sample and id then self:Contested(id, sample) end
end

-- The other camp for a step: step.alt, the objective's alt, the area's alt; it must exist,
-- pass the gate now and not be contested itself.
function Router:AltFor(step)
  local r = self:Route()
  if not (r and step) then return nil end
  local cands = { step.alt }
  local qi = step.q and type(r.quests) == "table" and r.quests[step.q]
  if type(qi) == "table" and type(qi.obj) == "table" then
    for _, k in ipairs(type(step.obj) == "table" and step.obj or {}) do
      local o = qi.obj[k]
      if type(o) == "table" then cands[#cands + 1] = o.alt end
    end
  end
  local a = self:Area(step)
  if a then cands[#cands + 1] = a.alt end
  local level = DR.Nav.MyLevel() + self:GroupBonus()
  for _, id in pairs(cands) do
    id = tonumber(id)
    local b = id and id ~= tonumber(step.area) and id ~= tonumber(step._altFrom) and self:AreaById(id)
    local c = b and self.session.contest[id]
    if b and b.map and b.x and b.y and not (tonumber(b.gate) and level < tonumber(b.gate)) and not (c and c.on) then
      return id
    end
  end
  return nil
end

-- Deaths: one death in an area doubles its pd for the session; two within 10 minutes there defer the area to level + 1.
function Router:OnDeath()
  if not self:Loaded() then return nil end
  local N = DR.Nav
  local s = N:Current()
  local id = s and s.type == "COMPLETE" and tonumber(s.area)
  if not id then return nil end
  local now = GetTime()
  local list = self.session.deaths[id] or {}
  self.session.deaths[id] = list
  list[#list + 1] = now
  while #list > 0 and now - list[1] > RK.DEATH_WINDOW do tremove(list, 1) end
  self.session.pdMul[id] = 2
  local name = s.name or N.QuestName(s.q)
  if #list >= 2 then
    local L = N.MyLevel()
    local why = format("%s: died twice here in 10 minutes; back at %d", name, L + 1)
    self:Decide("death", why, s, s.q, nil, nil, { key = "death2:" .. id .. ":" .. L })
    if N.DeferArea then N:DeferArea(id, { untilLevel = L + 1, why = why, area = id }) end
    return "defer"
  end
  self:Decide("death", format("%s: died here; this camp counts as riskier for the session", name), s, s.q,
    nil, nil, { key = "death1:" .. id })
  -- (once you are alive the live router looks again: its PLAYER_DEAD handler, L.wantAlive)
  return "risk"
end

-- Leave rule (marginal value) for the current visit. {have, need} per objective index of quest q, from the quest log (nil
-- when not in the log).
local function questObjectives(q)
  if not (q and C_QuestLog and C_QuestLog.GetQuestObjectives) then return nil end
  local ok, objs = pcall(DR.LogObjectives, q)
  if not ok or type(objs) ~= "table" or #objs == 0 then return nil end
  local out = {}
  for k, o in ipairs(objs) do
    local need = num(o.numRequired) or 1
    if need <= 0 then need = 1 end
    local have = num(o.numFulfilled) or 0
    if DR.Plain(o.finished) then have = need end
    out[k] = { have = min(have, need), need = need }
  end
  return out
end

local function wanted(step, objs)
  if type(step.obj) == "table" and #step.obj > 0 then return step.obj end
  local all = {}
  for k = 1, #(objs or {}) do all[k] = k end
  return all
end

-- Units done and needed over the step's objectives.
function Router:Units(step)
  local objs = questObjectives(step.q)
  if not objs then return nil, nil end
  local done, need = 0, 0
  for _, k in ipairs(wanted(step, objs)) do
    local o = objs[k]
    if o then done, need = done + o.have, need + o.need end
  end
  return done, need
end

-- Live drop chance for objective k: Beta update of the shipped prior (p, pn) with the kills
-- and drops Live counted for it.
function Router:LiveP(q, k, spec)
  local rate = DR.Nav.LiveCall("ObjectiveRate", q, k)
  if type(rate) ~= "table" then
    local t = DR.Nav.LiveCall("Tracker", q, k)
    rate = type(t) == "table" and { kills = t.k, drops = t.d } or {}
  end
  local kills, drops = DR.DropCounts(spec, rate) -- #49: not the kills already inside p
  return max(0.02, DR.DropPosterior(spec.p, spec.pn, kills, drops))
end

-- Model seconds and kills left for COMPLETE step s at `level` (nil when the route can't say).
function Router:ModelRemaining(s, level)
  local r = self:Route()
  if not (r and s and s.q) then return nil end
  local qi = type(r.quests) == "table" and r.quests[s.q] or nil
  local specs = type(qi) == "table" and type(qi.obj) == "table" and qi.obj or nil
  local objs = questObjectives(s.q)
  local want = wanted(s, objs or specs)
  local sec, kills, any = 0, 0, false
  for _, k in ipairs(want) do
    local spec = specs and specs[k]
    local o = objs and objs[k]
    local left = o and (o.need - o.have) or (type(spec) == "table" and tonumber(spec.n)) or 0
    if left > 0 then
      local area = (#want == 1 or s._altFrom) and tonumber(s.area) or (type(spec) == "table" and tonumber(spec.area)) or tonumber(s.area)
      local spk = area and self:Spk(area, level)
      if not spk then return nil end
      local p = (type(spec) == "table" and spec.item) and self:LiveP(s.q, k, spec) or 1
      local kk = left / p
      kills, sec, any = kills + kk, sec + kk * spk, true
    end
  end
  if not any then return objs and 0 or nil, 0 end
  return sec, kills
end

-- XP/s the visit earns from here on, and the seconds it still needs (the leave rule's T_rem).
function Router:VisitRate(step, v, done, need)
  local level = DR.Nav.MyLevel()
  local did = done - v.done0
  local left0 = max(1, v.need0 - v.done0)
  local f = max(0, min(1, did / left0))
  local planned = (tonumber(step.minutes) or 0) * 60
  local modelSec, kills = self:ModelRemaining(step, level)
  if not modelSec then modelSec, kills = planned * (1 - f), nil end
  local w = min(1, did / 5)
  local tRem = (1 - w) * modelSec
  if f > 0 then tRem = tRem + w * v.t * (1 - f) / f end
  tRem = max(30, tRem)
  -- remaining share of the quest XP that this step's objectives carry
  local r = self:Route() or DR.Nav.route -- #129 stage 5: a route planned in the game has its quests' XP too
  local qi = type(r) == "table" and type(r.quests) == "table" and r.quests[step.q]
  local qxp = type(qi) == "table" and tonumber(qi.xp) or 0
  local all = questObjectives(step.q)
  local allLeft = 0
  for _, o in ipairs(all or {}) do allLeft = allLeft + (o.need - o.have) end
  local share = allLeft > 0 and (need - done) / allLeft or 1
  local killXP = (kills or 0) * (self:Xpk(step.area, level) or 0)
  if not kills and tonumber(step.killXP) then killXP = tonumber(step.killXP) * (1 - f) end -- a live plan's step
  return (qxp * share + killXP) / tRem, tRem, f
end

-- lambda_hat = lambda x k, k = measured / predicted XP/h over the last 30 active minutes (0.5..1.3).
function Router:Lambda()
  local r = self:Route() or (DR.Nav and DR.Nav.route) or {}
  local pred = tonumber(r.predictedXPH) or 0
  local lam = tonumber(r.lambda) or pred / 3600
  local _, p50 = self:Band()
  pred = p50 or pred
  local p30 = DR.Nav and DR.Nav.Pace30 and DR.Nav:Pace30()
  local k = 1
  if p30 and pred > 0 then k = max(0.5, min(1.3, p30 / pred)) end
  return lam * k, k
end

-- Kills while inside the visit's area count as "objective mobs seen or killed".
function Router:NoteKill()
  local v = self.visit
  if v and self.visitInside then v.kills = (v.kills or 0) + 1; v.seen = true end
end

-- Every few seconds with the current step and whether you stand in its area. Returns an action for the navigator: "alt",
-- altAreaId | "defer", entry | "replan", why | nil; sets self.leaveOffer while the leave rule says so. #129: on a route
-- planned in the game a contested camp has no alt area: another step first, else plan again (nav.defer outlives plans).
function Router:VisitTick(step, inside)
  local now = GetTime()
  if not (self:On() and type(step) == "table" and step.type == "COMPLETE" and step.q) then
    self.visit, self.leaveOffer, self.visitInside = nil, nil, false
    return nil
  end
  local v = self.visit
  if not v or v.step ~= step then
    local done, need = self:Units(step)
    v = { step = step, t = 0, idle = 0, lastT = now, done0 = done or 0, need0 = need or 0, lastDone = done or 0,
      kills = 0, seen = false, start = now }
    self.visit, self.leaveOffer = v, nil
  end
  local dt = min(10, max(0, now - v.lastT))
  v.lastT = now
  self.visitInside = inside and true or false
  if not inside then self.leaveOffer = nil return nil end
  -- #129: the visit's clocks are play time, not wall time: while you are away (AFK, or AWAY_SEC with no
  -- movement, fight or XP) neither the time in the area nor the time without progress runs, so a break
  -- inside a quest area never defers the quest and never makes the area look slow
  if Router.Away() then return nil end
  v.t = v.t + dt
  local done, need = self:Units(step)
  if not done then return nil end
  if done > v.lastDone then v.lastDone, v.idle = done, 0 else v.idle = v.idle + dt end
  local c = self.session.contest[self:CampId(step) or 0]
  if c and c.seenT and c.seenT >= v.start then v.seen = true end
  local aq = DR.Nav.LiveCall("ActiveQuest")
  if aq and DR.Plain(aq) == step.q then v.seen = true end
  local left0 = max(1, v.need0 - v.done0)
  local f = (done - v.done0) / left0
  local name = step.name or DR.Nav.QuestName(step.q)
  -- 1. contested: the other camp first
  if c and c.on and not v.altTried then
    local alt = self:Loaded() and self:AltFor(step) or nil
    if alt then v.altTried = true return "alt", alt end
    if self:Live() then
      -- new #130: another step of the plan first, and back later (once a quest a session; nothing else open: plan
      -- again). Nothing is marked here: the Navigator marks it when the defer is made (Router:ContestBack), and plans
      -- again as before when it can't be made; while you fight or the step is held the next tick asks again.
      local cd = self.session.contestDeferred
      local nxt, deps = nil, 0
      if not (cd and cd[step.q]) then nxt, deps = self:OtherOpenStep(step) end
      if nxt then
        local W = DR.Waits.K
        local mins = max(1, floor(W.CONTEST_BACK / 60 + 0.5))
        local back = time() + W.CONTEST_BACK
        local text = format("%s: camp contested (%s): %s first, back in ~%d min%s", name, c.because or "busy", nxt, mins,
          deps > 0 and format(" (with the %s that need it)", deps == 1 and "quest" or (deps .. " quests")) or "")
        return "defer", { untilT = back, minutes = W.CONTEST_MIN, area = tonumber(step.area), contested = true,
          why = text, replanWhy = format("%s: this camp is contested", name) }
      end
      v.altTried = true
      return "replan", format("%s: this camp is contested", name)
    end
    v.altTried = true
  end
  -- 2. no progress for 4 minutes with its mobs around: defer (never a visit 80 % done)
  if v.idle >= RK.IDLE_DEFER and v.seen and f < RK.IDLE_MAX_F and not self:Overridden(step.q) then
    local L = DR.Nav.MyLevel()
    return "defer", { untilLevel = L + 1, untilT = time() + 1200, minutes = 20, area = tonumber(step.area),
      why = format("%s: no progress for %d minutes; back later", name, floor(v.idle / 60)) }
  end
  -- 3. the leave offer
  local planned = (tonumber(step.minutes) or 0) * 60
  self.leaveOffer = nil
  if v.t >= max(RK.LEAVE_MIN_T, RK.LEAVE_PLAN_FRAC * planned) then
    local rate, tRem = self:VisitRate(step, v, done, need)
    v.rate, v.tRem = rate, tRem
    local Pl = DR.Plan
    if Pl and Pl.K.leaveSec then
      -- #284 (#252 S4): leave when the rest of the visit costs more than the XP it still pays is worth at the ask; the
      -- time spent so far and the pace are not read
      local _, ask = Pl.XPSec(DR.Nav.MyLevel())
      local xp = rate * tRem
      if ask and ask > 0 and tRem > xp * ask then
        self.leaveOffer = format("%s: slow here: ~%d min left for %s XP; it can wait for later",
          name, max(1, floor(tRem / 60 + 0.5)), DR.Nav.FmtK(xp))
      end
      return nil
    end
    local lam = self:Lambda()
    if lam > 0 and rate < RK.LEAVE_RATE * lam then
      local FmtK = DR.Nav.FmtK
      self.leaveOffer = format("%s: slow here (~%s XP/h left vs %s planned); it can wait for later",
        name, FmtK(rate * 3600), FmtK(lam * 3600))
    end
  end
  return nil
end

function Router:LeaveOffer() return self.leaveOffer end

-- #129: are you away from the keyboard? AFK, or AWAY_SEC with no movement, fight or XP (Nav:IdleSec).
function Router.Away()
  local N = DR.Nav
  if not (N and N.IdleSec) then return false end
  local ok, idle = pcall(N.IdleSec, N)
  return ok and (tonumber(idle) or 0) >= RK.AWAY_SEC or false
end

-- new #130: the next open step of the plan that is not of step's quest nor of a quest that needs it (those move with it,
-- Nav:DeferQuests) -> its name and how many quests need step's quest, or nil.
function Router:OtherOpenStep(step)
  local N = DR.Nav
  local n = nav()
  if not (N and n and type(N.steps) == "table" and step and step.q) then return nil end
  local q = step.q
  local F = DR.Replan and DR.Replan.LiveFacts
  local deps, isDep = 0, {}
  local function needs(q2)
    if isDep[q2] ~= nil then return isDep[q2] end
    local f = F and F(q2)
    local v = false
    for _, t in ipairs(f and { f.pre1, f.preG } or {}) do
      for _, x in pairs(type(t) == "table" and t or {}) do if x == q then v = true end end
    end
    isDep[q2] = v
    if v then deps = deps + 1 end
    return v
  end
  local found
  for j = (n.step or 1) + 1, #N.steps do
    local s2 = N.steps[j]
    if s2 and s2.q and s2.q ~= q and not needs(s2.q) and not found and not N:Dead(s2, j)
      and not N:Satisfied(s2, false, j) then
      found = s2.name or N.QuestName(s2.q)
    end
  end
  return found, deps
end

-- new #130: the Navigator made the contested come-back (made: the quest is put back; else it could not be): the visit
-- and the session remember it (once a quest a session), and the tip says what comes first while it waits.
function Router:ContestBack(step, arg, made)
  if type(step) ~= "table" or not step.q then return end
  self.session.contestDeferred = self.session.contestDeferred or {}
  self.session.contestDeferred[step.q] = true
  if self.visit and self.visit.step == step then self.visit.altTried = true end
  if made and type(arg) == "table" then self.contestNote = { q = step.q, text = arg.why, back = arg.untilT } end
end

-- new #130: what Waits.GroupNeed returns for a quest (Replan.GroupNeedOf when the live router is there: Questie's tag
-- too); read again after RK.GROUP_NEED_SEC (the tip row asks often).
local function groupNeedOf(self, q)
  local c = self.groupNeedC
  local t = GetTime()
  if c and c.q == q and t - c.t < RK.GROUP_NEED_SEC then return c.need, c.why, c.size, c.above end
  local RP = DR.Replan
  local need, why, size, above
  if RP and RP.GroupNeedOf then need, why, size, above = RP.GroupNeedOf(q) else need, why, size, above = self:GroupNeed(q) end
  self.groupNeedC = { q = q, need = need, why = why, size = size, above = above, t = t }
  return need, why, size, above
end

-- Extra lines for the window's tip row (UI.RouterTips): a contested camp put back for later (new #130: what comes
-- first), a group quest you are short of a group for, enemy nameplates off on an objective, a contested camp with no
-- other camp to try, a named target's respawn wait.
function Router:Advice()
  if not self:On() then return nil end
  local s = DR.Nav:Current()
  local out = {}
  local cn = self.contestNote
  if cn and time() < (cn.back or 0) then
    out[#out + 1] = { text = cn.text, kind = "contestback" }
  elseif cn then
    self.contestNote = nil
  end
  if s and s.q then
    local need, why, size, above = groupNeedOf(self, s.q)
    local name = s.name or DR.Nav.QuestName(s.q)
    local known = why == "suggested group" and "is a group quest suggested for %d" or "needs a group of %d"
    if need and self:PartySize() < need then
      local W = DR.GroupWait and DR.GroupWait("group")
      local RP = DR.Replan
      local wait = tonumber(W) or (RP and RP.PEN and RP.PEN.GROUP_WAIT) or 600
      out[#out + 1] = { text = format("%s " .. known .. ": find %s (~%d min) or skip it", name, need,
        why == "suggested group" and "a group" or "one", max(1, floor(wait / 60 + 0.5))), kind = "groupskip" }
    elseif size and self:PartySize() < size then
      known = why == "suggested group" and known or "is a group quest for %d"
      out[#out + 1] = { text = format("%s " .. known .. "; you are %d levels above it: solo should do", name, size, above),
        kind = "groupskip" }
    end
  end
  local ar = s and s.type == "COMPLETE" and self:Area(s)
  local mobs = s and s.type == "COMPLETE" and ((type(s.mobs) == "table" and #s.mobs > 0)
    or (ar and type(ar.mobs) == "table" and #ar.mobs > 0))
  if mobs and DR.PlatesOn and DR.PlatesOn() == false then
    out[#out + 1] = { text = "Enemy nameplates are off: crowded camps aren't detected and the radar can't see rares (V turns them on)",
      kind = "plates" }
  end
  local id = s and s.type == "COMPLETE" and self:CampId(s)
  local c = id and self.session.contest[id]
  if c and c.on and not (self:Loaded() and self:AltFor(s)) then
    out[#out + 1] = { text = format("Camp contested (%s): wait for respawns or go elsewhere", c.because or "busy"), kind = "contested" }
  end
  -- #161: a named target not up after its spawn points were searched: a respawn wait, not a contested camp
  if c and not c.on and type(c.wait) == "table" then
    out[#out + 1] = { text = format("%s isn't up: respawn in ~%d min (the arrow keeps looking), or go elsewhere",
      tostring(c.wait.name or "the target"), max(1, floor(self:NamedWait(c) / 60 + 0.5))), kind = "respawn" }
  end
  return #out > 0 and out or nil
end

-- Same as Nav:IsDeferred, for callers that only hold the router.
function Router:IsDeferred(q) return self:Deferred(q) ~= nil end

-- One live router decides the order (Replan:LiveBuild plans from where you are, held to the plan's stay, new #95);
-- the rules in this part are per step.
local function xpFor(level)
  local f = DR.Nav and DR.Nav.XPForLevel
  return (f and f(level)) or (1000 + level * 1500)
end

-- Travel seconds between two points on a planner route: travel.sec[from hub * 1000 + to hub] when both are
-- planner hubs, else the travel network's (DR.TravelNet.Seconds), else straight line x pathFactor / runSpeed; 300 s
-- when the distance is unknown (Death.lua's walk alive, and the scorer while a planner seed is in charge).
function Router:TravelSec(a, b)
  if not (a and b) then return 0 end
  local r = self:Route()
  local ha, hb = tonumber(a.hub), tonumber(b.hub)
  if r and ha and hb and ha ~= hb and type(r.travel) == "table" and type(r.travel.sec) == "table" then
    local sec = tonumber(r.travel.sec[ha * 1000 + hb])
    if sec then return sec end
  end
  local pf, rs = self:Model("pathFactor"), max(1, self:Model("runSpeed"))
  local function open(p, q)
    -- #165: the travel network's time (a flight, a boat, the tram, around by a border or a pass, another continent), a
    -- walk priced along the road too (new #60); as the live router's COST.Travel (Way would take the Hearthstone you hold)
    local T = DR.TravelNet
    if T and T.Seconds then
      local ok, s = DR.Replan.PCall(T.Seconds, p, q) -- (new #114: no pcall where the plan's road walk may pause)
      if ok and tonumber(s) then return tonumber(s) end
    end
    local d = DR.Nav.PointDistance(p, q)
    return d and d * pf / rs or 300
  end
  -- #134: a leg into or out of a cave goes by its entrance (DR.Caves.TravelVia)
  local C = DR.Caves
  if C and C.TravelVia then
    local ok, v = DR.Replan.PCall(C.TravelVia, a, b, open, pf / rs)
    if ok and tonumber(v) then return v end
  end
  return open(a, b)
end

-- After Nav:Load: a new planner route resets the session (a plan made in the game keeps it: it was made knowing the
-- contested camps, deaths and overrides, #129); nav.alt (camps switched to their alt) is re-applied.
function Router:OnLoad(r, n)
  if self.routeMade ~= r.made then
    self.routeMade = r.made
    if r.source ~= "live" then
      self.session = { deaths = {}, pdMul = {}, contest = {}, overrides = {}, overrideT = {} }
      self.reopened = {}
    end
    self.visit, self.leaveOffer = nil, nil
  end
  if (tonumber(r.version) or 1) < 2 then return end
  self.party = self:PartySize()
  n.defer = type(n.defer) == "table" and n.defer or {}
  if type(n.alt) == "table" then
    for idx, alt in pairs(n.alt) do
      local s = r.steps[tonumber(idx)]
      if s and not s._altFrom then DR.Nav.ApplyAlt(s, self:AreaById(alt), alt) end
    end
  end
end

DR:On("PLAYER_DEAD", function() Router:OnDeath() end)
DR:On("CHAT_MSG_COMBAT_XP_GAIN", function(_, msg)
  msg = DR.Plain(msg)
  if type(msg) == "string" and msg:find("dies, you gain") then Router:NoteKill() end
end)
DR:On("GROUP_ROSTER_UPDATE", function() Router:OnGroupChange() end)
-- (/dr why is in UI.lua and reads Router:Why; /dr router is the live router's, in ReplanInstall.lua.)

-- #153: the locals the later parts use (Router._)
Router._.xpFor = xpFor
