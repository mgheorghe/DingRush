-- Plan, part 5/5 (#153): dungeon offers (new #105), /dr plan's words and /dr rebuild.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Plan = DR.Plan
local floor, max = math.floor, math.max
local format, ipairs, pairs, type, tonumber, tostring = string.format, ipairs, pairs, type, tonumber, tostring
-- #153: the earlier parts' locals (Plan._)
local K, xpBetween, now, levelNow, cur = Plan._.K, Plan._.xpBetween, Plan._.now, Plan._.levelNow, Plan._.cur
local rt = Plan._.rt
-- Dungeons (#105): with dungeons on (DR.DungeonWanted, K.dungeons) each dungeon of your side whose window holds your level
-- is priced by D.Price (Model.Dungeon) against the stay's XP an hour as played (Plan.StayRate); the best run beating it by
-- K.dungeonGain (#286 K.dungeonSec: by seconds saved, offer.by = "sec") is plan.offer (fields: docs/RECORDS.md). An offer is not a stay.
function Plan.FmtK(x)
  x = tonumber(x) or 0
  return x >= 1000 and format("%.1fk", x / 1000) or tostring(floor(x + 0.5))
end

local function dungeonsOn()
  if not K.dungeons then return false end
  if DR.DungeonMode and DR.DungeonMode() == "off" then return false end
  return not DR.DungeonWanted or DR.DungeonWanted() ~= false
end
Plan.DungeonsOn = dungeonsOn

-- #1240: is a first clear of dungeon key a goal: its tick, "every one once", or the next step of a plan beside leveling
function Plan.DungeonGoal(key)
  if DR.DungeonTicked and DR.DungeonTicked(key) then return true end
  return DR.Beside ~= nil and DR.Beside.DungeonDue(key)
end
-- Does plan p hold a run of dungeon key from its current stay on (an Atlas dungeon stage)
local function stageAhead(p, key)
  for i = p.cur or 1, #p.stays do
    local s = p.stays[i]
    if s.dungeon and not s.done and Plan.DungeonKey(s.dungeon) == key then return true end
  end
  return false
end

-- #231: the Atlas plan's dungeon variant (stages hours ahead) with dungeons on and "every one once", or once your group
-- wait is learned (a search measured); else the plain plan, whose live offers price a run at your wait now.
function Plan.DungeonStagesOn()
  if not dungeonsOn() then return false end
  if DR.DungeonMode and DR.DungeonMode() == "once" then return true end
  local D = DR.Dungeon
  local l = D and D.Learned and D.Learned(nil)
  return type(l) == "table" and type(l.wait) == "table" and (tonumber(l.wait.n) or 0) >= 1
end

-- The stay's XP a second as played: its levels' XP over its priced seconds x the pace (the whole plan's when the stay
-- spans no level).
function Plan.StayRate(p, s, level)
  local COST = DR.Replan and DR.Replan.COST
  local f = COST and COST.KillF and COST.KillF() or nil
  local ga = COST and COST.GrindArgs and { COST.GrindArgs() } or nil
  local pace = Plan.Pace(p)
  local X = xpBetween(tonumber(s.enter) or level, tonumber(s.leave) or level)
  local T = Plan.Price(s, tonumber(s.enter) or level, p.class, f, ga)
  if X > 0 and T > 0 then return X / (T * pace) end
  local e = p.eta
  local left = xpBetween(level, 60)
  if e and (e.sec or 0) > 0 and left > 0 then return left / (e.sec * pace) end
  return 0
end

-- new #158: the current stay's planned XP an hour (the panel's Plan): its XP from its enter level to the next stay's
-- (its leave level is a ceiling) over its seconds x the pace; else the plan's left; nil without a current stay. No garbage.
function Plan.StayXPH(p, level)
  p = p or Plan.Get()
  local i = p and p.cur
  local s = i and p.stays[i]
  if not s then return nil end
  local pace = Plan.Pace(p)
  local nx = p.stays[i + 1]
  local lo = tonumber(s.enter) or 1
  local X = xpBetween(lo, (nx and tonumber(nx.enter)) or tonumber(s.leave) or lo)
  local T = tonumber(s.sec) or 0
  if X > 0 and T > 0 and pace > 0 then return X / (T * pace) * 3600 end
  local e = p.eta
  local left = xpBetween(level or levelNow(), 60)
  if type(e) == "table" and (tonumber(e.sec) or 0) > 0 and left > 0 and pace > 0 then
    return left / (e.sec * pace) * 3600
  end
  return nil
end

-- new #82: an Atlas dungeon stage's number (the instance x 10 + the wing's place among that instance's dungeons in
-- DungeonData's list) -> the dungeon's key and entry, or nil
function Plan.DungeonKey(code)
  code = tonumber(code)
  local D = DR.Dungeon
  local d = D and D.Data and D.Data()
  if not (code and d and d.list) then return nil end
  local seen = {}
  for _, e in ipairs(d.list) do
    local inst = tonumber(e.instance) or 0
    seen[inst] = (seen[inst] or 0) + 1
    if inst * 10 + seen[inst] - 1 == code then return e.key, e end
  end
  return nil
end

-- #628: the live router's dungeon node (Nodes.Dungeon) is off for dungeon key while the held plan holds its runs
-- (dungeon stages) and the current stay is not that dungeon's stage: an unplanned run the guide cannot be held to.
function Plan.NodeDungeonOff(key)
  if Plan.DungeonGoal(key) and not (DR.DungeonMode and DR.DungeonMode() == "once") then return false end -- #1240
  local p = Plan.Get()
  local c = cur(p)
  if not (c and type(p.atlas) == "table" and p.atlas.dungeons) or rt.unheld then return false end
  return not (c.dungeon and Plan.DungeonKey(c.dungeon) == key)
end

-- #286 (K.dungeonSec): a run's seconds to 60 saved are V / rate - T, rate = 1 / Plan.XPSec's bid: Model.Dungeon's V is
-- the run's XP plus gear seconds in XP at the bid; its gold at the price of gold only with K.goldNodes (else plays ran
-- 100+ dungeons, 34-51 % slower). -> rate, lam. p: nil the plan in hand, false none (the grind's price).
function Plan.DungeonRate(p, level)
  if p == nil and Plan.Get then p = Plan.Get() or false end
  local bid = Plan.XPSec(level, p)
  if not (tonumber(bid) and bid > 0) then return nil end
  if not (K.goldNodes and p) then return 1 / bid, nil end
  local g = type(p.eta) == "table" and type(p.eta.gold) == "table" and p.eta.gold
    or (Plan.GoldPrice and Plan.GoldPrice(p, level))
  return 1 / bid, type(g) == "table" and tonumber(g.sec) or nil
end
local secRate = Plan.DungeonRate
-- #287: the seconds to 60 one run of dungeon e saves, priced as the offer prices it -> saves, T, V, info, or nil.
function Plan.DungeonSaves(e, level, p, run)
  local D = DR.Dungeon
  local rate, lam = secRate(p, level)
  if not (rate and D and D.Price) then return nil end
  local T, V, info = D.Price(e, level, rate, { run = run, lam = lam })
  if not (T and T > 0 and V) then return nil end
  return V / rate - T, T, V, info
end
-- An Atlas dungeon stage's dg.alt (#214): the plain plan's seconds on the run's levels; nil when the Atlas has none.
local function stageAlt(p, i, code)
  local any
  for _, a in ipairs(type(p.atlas) == "table" and type(p.atlas.seq) == "table" and p.atlas.seq or NO_LIST) do
    local g = type(a.dg) == "table" and a.dg or nil
    if g and tonumber(g.code) == tonumber(code) and tonumber(g.alt) then
      if tonumber(a.st) == i then return tonumber(g.alt) end
      any = any or tonumber(g.alt)
    end
  end
  return any
end
-- Seconds to 60 a run saves as a short phrase: "~25 min sooner", "under a minute sooner", "~5 min later".
function Plan.SoonerText(s)
  s = tonumber(s) or 0
  local m = floor(math.abs(s) / 60 + 0.5)
  if m < 1 then return s >= 0 and "under a minute sooner" or "under a minute later" end
  return format("~%d min %s", m, s >= 0 and "sooner" or "later")
end

-- #656: the route still holds an ACCEPT of stay c's dungeon quests for its run (step.dstay): the run waits for it
local function acceptsLeft(c)
  local N = DR.Nav
  local r = N and N.route
  if not (type(r) == "table" and type(r.steps) == "table" and c.accepts) then return false end
  local want = {}
  for _, q in ipairs(c.accepts) do want[q] = true end
  for _, s in ipairs(r.steps) do
    if s.type == "ACCEPT" and s.dstay == c.dungeon and want[s.q] and not N.InLog(s.q) and not N.TurnedIn(s.q) then
      return true
    end
  end
  return false
end

local ALL_ONCE = " (a goal: every dungeon once)"
local function goalWhy(key)
  if DR.DungeonMode() == "once" then return ALL_ONCE end
  return DR.DungeonTicked(key) and " (a goal: you ticked it)" or " (a goal: a plan beside leveling is due there)"
end

-- The offer now (plan.offer, priced again when it is stale) -> offer or nil. force: price it now.
function Plan.DungeonOffer(p, level, force)
  p = p or Plan.Get()
  local c = cur(p)
  local D = DR.Dungeon
  local d = D and D.Data and D.Data()
  if not (c and D and D.Price and d and dungeonsOn()) then
    if p then p.offer = nil end
    return nil
  end
  level = level or levelNow()
  local sec = K.dungeonSec
  -- new #82: the current stay is an Atlas dungeon stage: its run is the offer (the plan holds it; not run yet). #286:
  -- with K.dungeonSec only when it saves seconds to 60: dg.alt (else its value at the bid) less the run's seconds.
  if c.dungeon then
    if acceptsLeft(c) then p.offer = nil return nil end
    local dk, e = Plan.DungeonKey(c.dungeon)
    p.ran = type(p.ran) == "table" and p.ran or {}
    local rate, lam
    if sec then rate, lam = secRate(p, level) else rate = Plan.StayRate(p, c, level) end
    if dk and not p.ran[dk] and rate then
      local T, V, info = D.Price(e, level, rate, { run = 1, lam = lam })
      local alt = sec and stageAlt(p, p.cur, c.dungeon)
      local saves = sec and T and V and (alt or V / rate) - T or 0
      if T and T > 0 and V and (not sec or saves > 0) then
        local old = p.offer
        p.offer = { key = dk, name = e.name, stay = p.cur, level = floor(level * 100 + 0.5) / 100, sec = floor(T + 0.5),
          xp = floor(V + 0.5), gain = floor((info.xp or 0) + (info.quests or 0) + 0.5), xph = floor(V / T * 3600 + 0.5),
          stayXph = floor(rate * 3600 + 0.5), saves = floor(saves + 0.5), stage = true, by = sec and "sec" or nil,
          why = sec and format("%s: the plan's dungeon stage, %s to 60 %s", tostring(e.name or dk),
            Plan.SoonerText(saves), alt and "than its levels without it" or "at the plan's price of XP")
            or format("%s: the plan's dungeon stage", tostring(e.name or dk)) }
        if not (old and old.key == dk and old.stay == p.cur) then
          Plan.Log("dungeon", format("offer: %s (stay %d)", p.offer.why, p.cur), p)
        end
        return p.offer
      end
    end
  end
  -- (a plan with dungeon stages holds its runs: no other offer but a goal of yours it has no stage for (#1240); a plan
  -- without them keeps new #105's offers)
  local held = p.atlas and p.atlas.dungeons
  if held then
    local own = false
    for _, e in ipairs(DR.DungeonMode() ~= "once" and d.list or NO_LIST) do
      if Plan.DungeonGoal(e.key) and not stageAhead(p, e.key) then own = true break end
    end
    if own then held = "goals" end
  end
  if held and held ~= "goals" then
    p.offer = nil
    return nil
  end
  local key, t = tostring(p.cur) .. ":" .. tostring(floor(level)), now()
  -- (#114: an offer priced with walks the roads job had not worked out yet is priced again once it landed some, at
  -- most every 5 s)
  local RJ = DR.Roads and DR.Roads.JOB
  local again = rt.offerSkip and RJ and RJ.landed ~= rt.offerSkip and t - (rt.offerAt or 0) >= 5
  if not force and not again and rt.offerFor == key and rt.offerAt and t - rt.offerAt < K.dungeonEvery then
    return p.offer
  end
  rt.offerFor, rt.offerAt = key, t
  local TNs = DR.TravelNet and DR.TravelNet.SkipN
  local s0 = TNs and TNs()
  local rate, lam
  if sec then rate, lam = secRate(p, level) else rate = Plan.StayRate(p, c, level) end
  -- a run's score: its XP an hour (K.dungeonSec off), else the seconds to 60 it saves (#286)
  local function score(T, V) return sec and V / rate - T or V / T end
  local side = tostring(p.faction or ""):sub(1, 1)
  local best, bT, bV, bI
  local goal, gT, gV, gI -- (every dungeon once: the best one not run yet)
  p.ran = type(p.ran) == "table" and p.ran or {}
  for _, e in ipairs(rate and d.list or NO_LIST) do
    local lo, hi = tonumber(e.lo), tonumber(e.hi)
    if lo and hi and level >= lo and level <= hi and level < 60 and (not e.side or side == "" or e.side == side)
      and (not DR.DungeonWanted or DR.DungeonWanted(e.key))
      and not (side ~= "" and D.NeedsOpen and #D.NeedsOpen(e, side) > 0) then -- #294: its key's chain done first
      local T, V, info = D.Price(e, level, rate, { run = (tonumber(p.ran[e.key]) or 0) + 1, lam = lam })
      if not held and T and T > 0 and V and (not best or score(T, V) > score(bT, bV)) then best, bT, bV, bI = e, T, V, info end
      if T and T > 0 and V and not p.ran[e.key] and Plan.DungeonGoal(e.key) and not (held and stageAhead(p, e.key)) and (not goal or score(T, V) > score(gT, gV)) then
        goal, gT, gV, gI = e, T, V, info
      end
    end
  end
  rt.offerSkip = (TNs and TNs() ~= s0 and RJ) and RJ.landed or nil
  local old = p.offer
  p.offer = nil
  local pays
  if sec then pays = best and score(bT, bV) > 0 else pays = best and rate > 0 and bV / bT > rate * K.dungeonGain end
  local why0 = "~%s XP/h against this stay's ~%s"
  if not pays and goal then
    -- your settings make a first clear of each dungeon a goal: the best one not run yet, though it pays less
    best, bT, bV, bI, pays = goal, gT, gV, gI, true
    why0 = "a goal" .. (goalWhy(best.key) == ALL_ONCE and " (every dungeon once)" or "") .. ": ~%s XP/h against this stay's ~%s"
  end
  if pays then
    local M = DR.Model
    local parts = M and M.DungeonWhy and M.DungeonWhy(bI) or ""
    local why
    if sec then
      why = format("%s%s: %s to 60: %s", tostring(best.name or best.key), best == goal and score(bT, bV) <= 0 and
        goalWhy(best.key) or "", Plan.SoonerText(score(bT, bV)), parts)
    else
      why = format("%s " .. why0 .. ": %s", tostring(best.name or best.key), Plan.FmtK(bV / bT * 3600),
        Plan.FmtK(rate * 3600), parts)
    end
    p.offer = { key = best.key, name = best.name, stay = p.cur, level = floor(level * 100 + 0.5) / 100,
      sec = floor(bT + 0.5), xp = floor(bV + 0.5), gain = floor((bI.xp or 0) + (bI.quests or 0) + 0.5),
      xph = floor(bV / bT * 3600 + 0.5), stayXph = floor(rate * 3600 + 0.5), by = sec and "sec" or nil,
      saves = sec and floor(score(bT, bV) + 0.5) or (rate > 0 and floor(bV / rate - bT + 0.5) or 0), why = why }
    if not (old and old.key == best.key and old.stay == p.cur) then
      Plan.Log("dungeon", format("offer: %s; saves ~%d min to 60", why, floor(p.offer.saves / 60 + 0.5)), p)
    end
  end
  return p.offer
end

-- The offer for the tip row (Dungeon's D:Candidate): the current one, priced again when stale; nil without a plan.
function Plan.OfferNow()
  if DR.Only and DR.Only.Active() then return nil end -- #839: no dungeon offer under /dr only
  local p = Plan.Get()
  if not p then return nil end
  return Plan.DungeonOffer(p)
end

-- A dungeon run made (Dungeon, on leaving one with kills; the premise harness when it plays the offer).
function Plan.Ran(p, key)
  p = p or Plan.Get()
  if not (p and key) then return end
  p.ran = type(p.ran) == "table" and p.ran or {}
  p.ran[key] = (tonumber(p.ran[key]) or 0) + 1
  local own = DR.Objective and DR.Objective("dungeon", key)
  if own and not own.avoid then DR.SetObjective("dungeon", key, nil) end -- #1240: its tick was for one run
  if p.offer and p.offer.key == key then p.offer = nil end
  rt.offerAt = nil
  Plan.Log("dungeon", format("ran %s (%d so far)", tostring(key), p.ran[key]), p)
end

-- /dr plan dungeon set <NAME> <value>: a number tunable of Model.DUNGEON (kept in DingRushDB.dungeonK; "default"
-- puts it back).
function Plan.SetDungeonK(name, value)
  local M = DR.Model
  local d = M and M.DUNGEON_DEFAULT
  if not (d and name and d[name] ~= nil) then return false, "no dungeon value called " .. tostring(name) end
  if type(DingRushDB) ~= "table" then return false, "no saved variables yet" end
  DingRushDB.dungeonK = type(DingRushDB.dungeonK) == "table" and DingRushDB.dungeonK or {}
  if tostring(value) == "default" then
    DingRushDB.dungeonK[name], M.DUNGEON[name] = nil, d[name]
  else
    local v = tonumber(value)
    if not v then return false, "not a number: " .. tostring(value) end
    DingRushDB.dungeonK[name], M.DUNGEON[name] = v, v
  end
  rt.offerAt = nil
  Plan.Log("set", format("dungeon.%s = %s", name, tostring(M.DUNGEON[name])))
  return true
end
function Plan.ApplyDungeonK()
  local M = DR.Model
  if not (M and M.DUNGEON_DEFAULT) then return end
  for k, v in pairs(M.DUNGEON_DEFAULT) do M.DUNGEON[k] = v end
  local s = type(DingRushDB) == "table" and type(DingRushDB.dungeonK) == "table" and DingRushDB.dungeonK or {}
  for k, v in pairs(s) do if M.DUNGEON_DEFAULT[k] ~= nil and tonumber(v) then M.DUNGEON[k] = tonumber(v) end end
end

---------------------------------------------------------------------------------------------------- /dr plan words
local function say(msg) if DR.Print then DR.Print(msg) end end
-- new #115: hours of play as the player reads them: under 10 h one decimal, to 100 h whole, above that to the nearest 5
-- (a 130 h arrival is not good to the hour). The one formatter of the HUD, /dr plan status, the Plan page and the re-route line.
function Plan.Hours(h)
  h = tonumber(h) or 0
  if h < 10 then return format("%.1f", h) end
  if h < 100 then return tostring(floor(h + 0.5)) end
  return tostring(floor(h / 5 + 0.5) * 5)
end
-- The arrival's parts in hours (#90, #235): play = the plan's re-time x the pace; gather = a profession on the curve's
-- hours to 60 (Plan.GatherPlan), else what taking the gathering worth taking here adds (Gather.ExtraSec). Play seconds
-- both, so no pace factor; craft = the crafting goals' hours (Plan.CraftSec, #482). nil without a usable eta.
function Plan.EtaParts(p)
  local e = type(p) == "table" and p.eta
  if type(e) ~= "table" then return nil end
  local sec, pace = tonumber(e.sec), tonumber(e.pace)
  if not sec or sec < 0 or not pace or pace <= 0 then return nil end
  local g, by = 0, nil
  if DR.Gather and DR.Gather.ExtraSec then g, by = DR.Gather.ExtraSec() end
  g = tonumber(g) or 0
  for _, prof in ipairs(Plan.GATHER_K and Plan.GATHER_K.profs or NO_LIST) do
    local c = Plan.GatherPlan and Plan.GatherPlan(p, prof)
    if c then g = g - (type(by) == "table" and tonumber(by[prof]) or 0) + c.sec end -- (the curve holds the nodes here)
  end
  local craft = Plan.CraftSec and Plan.CraftSec(p) or 0 -- (#482: the crafting goals' hours to their targets)
  return { play = sec * pace / 3600, gather = g / 3600, craft = craft / 3600 }
end
-- minutes as a short phrase: "4.5 min", "15 min"
local function minsText(m)
  if m < 10 then return format("%.1f min", m) end
  return format("%d min", floor(m + 0.5))
end
local function fmtH(sec)
  sec = tonumber(sec) or 0
  return format("%dh%02dm", floor(sec / 3600), floor(sec % 3600 / 60))
end
Plan.FmtH = fmtH

local function status(debug)
  local p = Plan.Get()
  if not p then say("plan: no plan yet: it is made when the router plans (none without a route to make it from)") return end
  local c = cur(p)
  local e = p.eta or {}
  say(format("plan from %s, %d stays; %s", p.source == "atlas" and "the Atlas" or (p.source == "route" and
    "the planner's route" or "the warm route"), #p.stays,
    c and format("stay %d of %d: %s, levels %s-%s, hand-ins %d/%d", p.cur, #p.stays, DR.ZoneName(c.map),
      DR.Lv(c.enter), DR.Lv(Plan.StayEnd(p, p.cur, levelNow())), c.got or 0, #(c.handins or {})) or "past its last stay"))
  if e.sec then
    local PP = DR.PlanPage
    local forms = PP and PP.Eta and PP.Eta(p)
    if debug or not forms then
      local a = PP and PP.Arrival and PP.Arrival(p) -- #1430: the HUD's number and band
      say(format("60 in ~%s of play (%s to %s): %s priced x pace %.2f; drift %+d min",
        fmtH(a and a.h * 3600 or e.sec * (e.pace or K.pace)), fmtH(a and a.lo and a.lo * 3600 or e.sec * (e.lo or K.paceLo)),
        fmtH(a and a.hi and a.hi * 3600 or e.sec * (e.hi or K.paceHi)), fmtH(e.sec), e.pace or K.pace, Plan.Drift(p)))
    else
      say(forms[1]) -- the HUD's own words: one arrival everywhere (new #115)
    end
  end
  -- new #83: an Atlas plan's re-time, its XP and gold prices
  if p.atlas and p.atlas.arith then
    local x, g = e.xp, e.gold
    if debug then
      say(format("Atlas: re-timed on its own numbers from action %s (the Atlas: %s from level %s)%s%s", tostring(e.i or "?"),
        fmtH(p.atlas.eta0 or p.atlas.eta), tostring(p.atlas.L0 or 1),
        type(x) == "table" and format("; XP at stay %d's end (level %.2f): more saves %.2f s an XP, less costs %.2f",
          x.stay, x.at, x.bid, x.ask) or "",
        type(g) == "table" and format("; gold %.3f s a copper (%s)", g.sec, tostring(g.from)) or ""))
    else
      say(format("Atlas plan: %s h from level %s, re-timed from where you are.",
        Plan.Hours((tonumber(p.atlas.eta0 or p.atlas.eta) or 0) / 3600), DR.Lv(p.atlas.L0 or 1)))
      local bits = {}
      if type(x) == "table" and tonumber(x.bid) then
        bits[#bits + 1] = format("1,000 XP = about %s", minsText(x.bid * 1000 / 60))
      end
      if type(g) == "table" and tonumber(g.sec) then
        bits[#bits + 1] = format("1 gold = about %s", minsText(g.sec * 10000 / 60))
      end
      if #bits > 0 then say("Worth now: " .. table.concat(bits, "; ") .. ".") end
    end
  end
  -- new #87: the ladder above D2 and the repair
  local R = type(p.repair) == "table" and p.repair or nil
  if R then
    say(format("re-routing: %s; %d repairs, %d adopted (re-routing %s%s)", R.rung and format("D%d, %s", R.rung,
      tostring(R.why)) or "on the plan", tonumber(R.n) or 0, tonumber(R.adopt) or 0, tostring(K.reroute),
      K.repair and "" or "; repair off: only your pins are applied"))
  end
  local o = Plan.DungeonOffer(p)
  if o then
    say(format("dungeon: %s; saves ~%d min to 60 (/dr dungeon %s)", o.why, floor(o.saves / 60 + 0.5),
      tostring(o.key):lower()))
  end
end

-- /dr plan <word> (#794): the plan's words; PP.Command (ui/PlanPagePins.lua) calls this first. -> true when `rest` began with one.
local SUB = { status = 1, debug = 1, set = 1, values = 1, k = 1, log = 1, stays = 1, dungeon = 1, perf = 1 }
function Plan.Sub(rest)
  rest = tostring(rest or ""):gsub("^%s+", "")
  local cmd, a, b = rest:match("^(%S*)%s*(%S*)%s*(%S*)")
  cmd = cmd:lower()
  if not SUB[cmd] then return false end
  if cmd == "status" or cmd == "debug" then
    status(cmd == "debug" or a == "debug")
  elseif cmd == "set" then
    local ok, why = Plan.Set(a, b)
    say(ok and format("%s = %s", a, tostring(K[a])) or ("plan set: " .. tostring(why)))
  elseif cmd == "values" or cmd == "k" then
    local ks = {}
    for k in pairs(Plan.K_DEFAULT) do ks[#ks + 1] = k end
    table.sort(ks)
    local Tn = DR.Tunables -- (#1118: the registry's line on each, when it loads)
    local docs = Tn and Tn.Load and Tn.Load() and Tn.Get
    for _, k in ipairs(ks) do
      local e = docs and select(2, docs("Plan." .. k))
      say(format("%s = %s%s%s", k, tostring(K[k]), K[k] ~= Plan.K_DEFAULT[k] and format(" (default %s)",
        tostring(Plan.K_DEFAULT[k])) or "", e and e.what ~= "" and (": " .. e.what) or ""))
    end
  elseif cmd == "log" then
    local p = Plan.Get()
    local list = p and p.log or {}
    local n = tonumber(a) or 10
    for i = max(1, #list - n + 1), #list do
      local e = list[i]
      say(format("%s %s: %s", date and date("%H:%M", e.t) or tostring(e.t), tostring(e.kind), tostring(e.text)))
    end
    if #list == 0 then say("the plan's log is empty") end
  elseif cmd == "stays" then
    local p = Plan.Get()
    for i, s in ipairs(p and p.stays or NO_LIST) do
      say(format("%s%d %s %s-%s, %d hand-ins, %d grinds, %s%s", i == (p.cur or 0) and "> " or "  ", i, DR.ZoneName(s.map),
        DR.Lv(s.enter), DR.Lv(Plan.StayEnd(p, i, i == p.cur and levelNow() or nil)), #(s.handins or {}), #(s.grinds or {}), fmtH(s.sec),
        s.done and (" done: " .. tostring(s.why)) or ""))
    end
  elseif cmd == "dungeon" then
    if a == "set" then
      local name, value = rest:match("^%S+%s+%S+%s+(%S+)%s+(%S+)")
      local ok, why = Plan.SetDungeonK(name, value)
      say(ok and format("dungeon.%s = %s", name, tostring(DR.Model.DUNGEON[name]))
        or ("plan dungeon set: " .. tostring(why)))
    else
      local o = Plan.DungeonOffer(Plan.Get(), nil, true)
      say(o and format("dungeon: %s; saves ~%d min to 60", o.why, floor(o.saves / 60 + 0.5))
        or (dungeonsOn() and (K.dungeonSec and "dungeon: no run brings 60 sooner now"
          or "dungeon: no run pays more than this stay now") or "dungeon: dungeons are off"))
      if dungeonsOn() then -- #231
        say(Plan.DungeonStagesOn() and "dungeon stages: in the plan" or
          "dungeon stages: not in the plan until a group search is measured (or Dungeons: Every one once)")
      end
      local M = DR.Model
      local ks = {}
      for k in pairs(M and M.DUNGEON_DEFAULT or NO_LIST) do ks[#ks + 1] = k end
      table.sort(ks)
      for _, k in ipairs(ks) do
        local v, d0 = M.DUNGEON[k], M.DUNGEON_DEFAULT[k]
        say(format("dungeon.%s = %s%s", k, tostring(v), v ~= d0 and format(" (default %s)", tostring(d0)) or ""))
      end
    end
  elseif cmd == "perf" then
    for _, l in ipairs(Plan.Perf()) do say(l) end
  end
  return true
end

-- /dr rebuild (#794): the plan is made again.
DR.commands = DR.commands or {}
DR.commands.rebuild = function()
  if type(DingRushLog) == "table" then
    local old = DingRushLog.plan
    DingRushLog.plan = nil
    -- #795: the log, the pace learned and the played time carry (as on an Atlas build change); the pins come back
    if type(old) == "table" then DingRushLog.planCarry = { log = old.log, learn = old.learn, played = tonumber(old.played) } end
    local p, why = Plan.Ensure()
    local anyPin = p and select(3, Plan.PinSet(p))
    say(p and format("plan made again: %d stays%s", #p.stays, anyPin and "; your wishes are applied next" or "")
      or ("no plan: " .. tostring(why)))
    -- #795: the live router plans again at once: its Plan.Ladder applies the pins ("Planning..." meanwhile)
    local RP = DR.Replan
    if p and RP and RP.LiveWant then RP:LiveWant("the plan was made again") end
  end
end

-- new #110 (M4): once, drops the measured pace learned before the pace rule (a stay out-levelled by dungeon runs taught
-- 0.75); Plan.Build carries `learn` into every new plan (planCarry), so both copies go. -> true when it ran.
function Plan.Migrate()
  if type(DingRushLog) ~= "table" or DingRushLog.pace110 then return false end
  if type(DingRushLog.plan) == "table" then DingRushLog.plan.learn = nil end
  if type(DingRushLog.planCarry) == "table" then DingRushLog.planCarry.learn = nil end
  DingRushLog.pace110 = true
  return true
end

if DR.On then
  DR:On("PLAYER_ENTERING_WORLD", function() rt.win = nil end) -- (a window flag cannot outlive a loading screen)
  for _, w in ipairs({ { "MAIL_SHOW", "mail", true }, { "MAIL_CLOSED", "mail", false },
    { "AUCTION_HOUSE_SHOW", "ah", true }, { "AUCTION_HOUSE_CLOSED", "ah", false },
    { "BANKFRAME_OPENED", "bank", true }, { "BANKFRAME_CLOSED", "bank", false } }) do
    DR:On(w[1], function() Plan.Window(w[2], w[3]) end)
  end
  DR:On("ADDON_LOADED", function(_, name)
    if name == "DingRush" then
      Plan.ApplySaved(); Plan.ApplyDungeonK(); Plan.Migrate()
      -- new #83: an Atlas plan's stay without a tail row gets one when asked for (Plan.TailAt's hook)
      if Plan.TailFn == nil then
        Plan.TailFn = function(p, i)
          local pts = Plan.AtlasTail(p, i)
          if pts then p.tail = type(p.tail) == "table" and p.tail or {}; p.tail[i] = pts end
          return pts
        end
      end
    end
  end)
end

