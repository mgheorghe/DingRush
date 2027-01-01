-- Plan, part 1/5 (#153): the plan to 60 (V6, new #77; docs/DESIGN-V6.md 5.3, 6-8): the tunables (Plan.K), the record,
-- the price of a stay, a route regrouped into stays. The plan (zone stays, DingRushLog.plan) holds the live router to
-- its current stay; with no plan, or past its last stay, the live router plans alone.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
DR = DR or {}

local Plan = {}
DR.Plan = Plan

local floor, max, min, abs, log, exp = math.floor, math.max, math.min, math.abs, math.log, math.exp
local format, ipairs, pairs, type, tonumber, tostring = string.format, ipairs, pairs, type, tonumber, tostring

-- The values the owner tunes in play (/dr plan set <name> <value>, kept in DingRushDB.planK, each change logged;
-- booleans take true, false, on, off, 1 or 0).
Plan.K = {
  minHandins = 3,       -- the stay rule: a visit of this many hand-ins or more is a stay (a smaller one is folded in)
  guard = 1800,         -- s of play in a stay without XP or objective progress (#654): move on to the next stay
  guardTravel = 3600,   -- new #82: a stay's guard waits this long for you to reach its zone
  exhaust = false,      -- new #98: a stay you have reached with none of its planned hand-ins open (Plan.Exhausted) moves on
  exhaustLevels = 1,    -- ... open: at your level, or once you are this many levels higher
  backStay = true,      -- #800: a stay left by level with hand-ins open is taken up again in its zone when they pay at the bid
  holdRoots = true,     -- #232: on an Atlas plan the hold lets the chain roots of the stay's hand-ins through (their
                        -- prerequisites not handed in, planned before or in no stay; a route plan keeps its own order:
                        -- on it the scenario guard's A32-alterac lost 11 %)
  itemBonus = true,     -- #232: ... and a quest of no stay an item started (or its follow-up): the router never fetches one
  catchNext = true,     -- #232: a stay's route grinds top up to its end (the next stay's enter level, Plan.StayEnd), not
                        -- to its leave level; there, with nothing of it to do, it is spent and the plan moves on
  overSea = false,      -- new #100: a stay on another continent: the fallback's camps are on its map and its neighbours
  takeAhead = false,    -- new #100: a stay takes its hand-ins whose accept the route does in another stay (Plan.Hold)
  fallbackLo = 3,       -- its camps: mobs from this many levels below you ...
  fallbackHi = 1,       -- ... to this many above
  awayBack = true,      -- #1501: off the stay's land, the Hearthstone back for its open quests is priced against going on
  grindRisk = true,     -- #736: a fallback camp and a route grind above its levels are priced with their kills' deaths
  grindLeg = 1,         -- #736: a due route grind: the plan's camp or a near one, the leg on to the line at this weight
  grindEarly = 0,       -- #736 E2: a route grind not due yet played before the line leaves its camp, the return trip at this weight
  grindInLine = 1,      -- #736 E4: the stay's next route grind is offered to the stage search at its camps (0: played ahead of the line)
  campSpawns = 3,       -- a camp: one hostile NPC with this many spawns on one map
  neighbourYd = 100,    -- a zone's neighbours: maps whose bounds come this close
  pace = 1.76,          -- played over priced before anything is measured (DESIGN-V6 7: 41 h below level 32)
  paceLo = 1.39,        -- its band
  paceHi = 2.12,
  paceN0 = 3,           -- finished stays it takes for the measured pace to move half way
  fStep = 0.01,         -- new #115: the headline's kill factor moves at most this much a played minute
  paceMinSec = 300,     -- a finished stay counts for the pace when it was played this long
  logMax = 200,         -- entries kept in plan.log
  dungeons = true,      -- new #105: with dungeons on in your settings, the plan offers a dungeon run where it pays
  dungeonGain = 1.1,    -- ... when its XP an hour beats the stay's (as played) by this factor
  dungeonEvery = 60,    -- ... priced again at most this often (s), or at a new stay or level
  dungeonSec = true,    -- #286 (#252 S6): ... instead, when it brings 60 sooner by any seconds (its XP and gear at
                        -- Plan.XPSec's bid, its gold too with goldNodes; an Atlas dungeon stage: its dg.alt less the run)
  foodSec = true,       -- #252 S5: XP food is eaten when the XP it covers x the bid (Plan.XPSec) beats its setup seconds; the
                        -- timeline counts no kill XP for a step without its own (off: your pace's seconds an XP)
  placeGate = true,     -- new #115 (21.2): an object in a camp of mobs 3+ above you holds its quest (Router GUARD.PlaceGate); the
                        -- scenario baseline's A23-duskwood is pinned with it on
  placePeople = false,  -- #250: ... and a giver or finisher who is a person standing in a camp (Corporal Keeshan); off
                        -- until a census of persons and the guards are measured with it (docs/DESIGN-V6.md, camp edges)
  -- #295: a gate a quest the plan holds in this stay pays as a price (its deaths at the level the line does it, in
  -- seconds, the stage search decides now, later or never), not a ban; never on a Hardcore realm. On since the 7 Dec gate (no world loses)
  priceHard = true,     -- ... its mobs past G2 (+ GATE_AHEAD), and its "do at N" within it
  priceRed = true,      -- ... a kill quest past your level + RED
  priceElite = true,    -- ... an elite's p(death) a kill past G7
  priceRisk = false,    -- ... its expected deaths past G3, up to COST.RISK_NOW (off: on the final plans it costs the Warrior 13 h in the premise world, #590)
  grindBid = true,      -- #728: a route plan's tail: XP past a milestone saves its next grind's s/XP (Plan.GrindBid), not the mean
  pricePlace = true,    -- ... an object in a camp (placeGate): CAMP_PULL fights with its top mob
  priceDeath = false,   -- ... one solo death on mobs DEATH_GAP+ up: at least that many deaths again
  -- #295: the deaths a price counts x your solo deaths over the model's expected ones (COST.DeathF; never a gate). Off
  -- until seen in play (the gate's plays learn no deaths); the counts are kept either way
  deathLearn = false,   -- the gate cannot judge it; in-game list #572
  deathPlace = false,   -- ... and a death priced where it happens: the way back from its graveyard (COST.DeathSecAt)
  inLogLevel = false,   -- new #115 (part 2): a quest of your log is judged by its mobs' level (G2, G7, G3) like any other
  carryLog = false,     -- 7 Dec gate: Atlas +2.3 / +5.8 h, at the edge of losing (#82)
  carryMaps = false,    -- #119 (M1): any plan lets such a quest through when what is left of it is on the stay's map
                        -- (Plan.Carried); off until the guards measure it
  offerAhead = false,   -- #233 (M2): a log quest of a later stay whose rest is on this stay's map is let through (Plan.Carried)
  -- #233: the grind ledger (route/plan/Ledger.lua, docs/DESIGN-MOVERS.md 7); all off = main's play
  ledger = false,       -- 7 Dec gate with topUp, topUpLeave: LOSES both worlds (+8.3 h Atlas, +14.1 h route) (S6)
  killShare = 0.61,     -- ... the line's XP counts this much (played over priced, S1's measure over all bands)
  topUp = false,        -- 7 Dec gate: with ledger, LOSES both worlds (S7)
  topUpStep = 5,        -- ... at most this many on one step
  topUpLeave = false,   -- 7 Dec gate: with ledger, LOSES both worlds (S9)
  xpCheck = true,       -- #463: a step's expected XP (its checkpoint) on the NOW card and the step hovers; display only
  killMore = true,      -- #613: "Kill N more" before a hand-in when you are short of its checkpoint (HANDIN_KILLS at most); no ledger needed
  leaveSec = true,      -- #252 S4: the camp's leave offer in seconds: the rest of the visit costs more than its XP is worth at
                        -- the ask (Plan.XPSec); not the pace, not the time already spent (off: 0.8 x the session's rate)
  source = "atlas",     -- new #112: where the plan comes from: "atlas" (DingRush_Atlas, the default) or "route" (the route's stays)
  atlasPace = 1,        -- new #83: played over an Atlas plan's seconds before anything is measured (they are the model's
                        -- mean over its draws: played time)
  -- new #85: the stage search (Router's V6 part, Search.Stage)
  dropByPrice = true,   -- a line may leave a quest of the stay when its cost is over all it pays (off: the whole stage). On since
                        -- 31 Dec (#1503, the owner's choice), with money, reward and follow-ups counted (ReplanWorth.lua):
                        -- the gate loses in no cell and gains 15 to 21 h in the pessimist world
  dropFrom = 1,         -- #1503: ... from this level on
  dropGrind = true,     -- #1503: ... held against grinding: an XP is worth at least what a grind of it takes at your level
  reserves = true,      -- the reserve list (quests of no stay near you) as a top-up when the stay ends short
  catchUp = true,       -- the catch-up recipe: kills at a camp the line crosses, when the stay ends short
  collectAhead = true,  -- take the next stay's accepts whose giver the line passes, when that saves a trip back
  foldIn = true,        -- D2: off-plan quests in your log are folded in where they pay
  foldDone = true,      -- new #127: a complete off-plan quest of your log whose turn-in is on the way is folded in at any rung,
                        -- when its XP pays the walk there and back from where you stand (liftWorth; #155: judged by the line's
                        -- steps alone it dropped H20-stonetalon -5.2 % / -5.6 %)
  foldSide = true,      -- #115 (item 16a), ON by owner decision: ... and at any rung when every place of the quest is on the way.
                        -- Off to on moves only H20-stonetalon (router +2.0 %, model home +0.3 to +29.8 %); no guard drops
                        -- (#251: route-source hours Paladin +7 %, Orc -5 %, +0.4 h over all; that guard re-pinned)
  liftDone = true,      -- #170: a complete off-plan quest of your log is an optional hand-in at any distance, priced by its
                        -- XP over the plan's next pass there (ReplanLift.lua), when liftWorth lets it in (#179)
  liftWorth = 1,        -- #179: the hand-in's XP over the pass must pay the walk there and back from where you stand at the
                        -- level's rate (0: no test). Judged from the line's steps, or with the chain's XP counted, it lost
                        -- H20-stonetalon (-5.7 % to -20 %, the planner-priced row -56 %); a looser factor (0.2) wins A30-stv
                        -- +5 % but breaks that row, so 1 is the safe one: no scenario row moves against off
  liftBid = true,       -- #289 (#252 S9): the hand-in's gain is priced at the bid for XP (Plan.XPSec), not the
                        -- level's usual rate; with no plan and no tail the rate stays
  liftChain = true,     -- #170: ... and its follow-ups in the line's area ride along as an optional chain (with liftDone)
  farOpt = true,        -- #326: a stay's quest not yet taken whose places (its follow-ups' too) are all over farYd from you
  farYd = 900,          --   and from the rest of the line is optional: the line walks there when its XP pays the trip
  holdLater = false,    -- a turn-in the plan does at a later stay is held (its XP counts in exit; not walked now): off,
                        -- new #85 measured it losing to the hand-in now in both worlds (docs/DESIGN-V6.md 11)
  gateSec = false,      -- #252 S8 (#288), built, off: the slow and grey gates (HUNT.Slow, CRAFT.Low) hold a quest whose
                        -- seconds are over its worth at the ask (Plan.XPSec); off: a share of the route's XP rate
                        -- (Plan.XPRate "side"). Stays off: Atlas follower +6.6 ± 3.0 h on #259's gate
  shortLv = 0.05,       -- the stay ends short: its content brings you this much of a level or more under its leave level
  driftD1 = 300,        -- the drift ladder (docs/DESIGN-V6.md 6): rung D1 from this many s behind the schedule ...
  driftD2 = 600,        -- ... D2 from this many ...
  -- new #87: repair, the switching rule, rungs D3 and D4 (Plan.Ladder)
  driftD3 = 1800,       -- ... D3 from this many, or off the stay: awayLv of a level gained off its map, or levelsD3
  awayLv = 0.25,        --     levels over its enter level with none of it done
  levelsD3 = 1,
  repair = false,       -- 7 Dec gate: EVEN but Atlas +1.3 / +3.0 h slower (D3, D4)
                        -- (the keep rule decides its default; your pins are applied either way)
  farRebuild = true,    -- new #159: far off the plan (over farLv levels above where it has you in the stay, or over
  farLv = 1,            --   farDrift s behind), repair on or off: the plan repaired from here once a cause, coolDown s
  farDrift = 3600,      --   apart (Plan.FarDue), adopted by the switching rule
  horizon = 8,          -- the repair's free stages (DESIGN-V6 5.3: the next 6 to 10)
  marginSec = 300,      -- the switching rule: margin = marginSec + sum of e_k x |seconds_k(plan) - seconds_k(repaired)|
  kindErr = 0.4,        -- ... e_k when the plan carries no measured error of the kind
  wins = 13,            -- ... and the repaired plan wins this many of the 16 paired draws
  coolDown = 1800,      -- no adoption for this many active s after one (unless the plan in hand becomes impossible)
  backoff = 300,        -- a repair that changes nothing waits this long before the next, doubling to backoffMax
  backoffMax = 2400,
  sliceMs = 0.25,       -- a repair yields after this many ms of work (the plan's coroutine; new #87: slices under 1 ms)
  pinZones = 6,         -- the zones of the stays ahead whose pins are priced (plan.costs)
  reroute = "normal",   -- the re-routing setting (DESIGN-V6 8.3): calm, normal, eager (the margin x 2, x 1, x 0.5)
  -- new #88: the tools on the plan (Plan.Tools; each tool's switch is Moves.K's)
  tools = true,         -- price the tools' paybacks (plan.tools: the Plan page's lines, the price of gold)
  -- #262: the one price (route/plan/Price.lua): each reader group on the plan's price of XP or gold; off: today's rates
  goldNodes = false,    -- the node builders, market and gear buys and the moves price copper at the plan's price of gold
  goldCraft = false,    -- ... the crafting advisor, Value's skill and bundle pricers, the router's craft costs
  goldOffers = false,   -- ... gathering and fishing loot, the fishing pole
  goldBuys = false,     -- ... training fees and utility, the death advice's repair
  goldRoom = false,     -- ... the bag room's destroy price
  xpRouter = true,      -- the live router's lambda is 1 / the bid (Plan.XPSec); 7 Dec gate: EVEN in both worlds
  xpSide = false,       -- the gates' rate is 1 / the ask, the gathering offers' 1 / the bid; off: the live line's rate
  xpBuff = false,       -- XP food's rate before your pace is measured is 1 / the bid; off: the level's usual rate
  learnKinds = true,    -- #408: an Atlas re-time multiplies travel and fixed by your learned factors (Plan.Kinds);
                        -- held-out evidence slightly for it but thin (n=22 stays, one character, 7 Dec)
  hurdleBid = true,     -- #252 S10 (#290): with a plan, the node builders' hurdle is 1 / bid (Plan.XPSec), the grind block
                        -- goes in at the ask, /dr why in minutes; off: the level's or the line's XP a second
  toolMargin = 1,       -- a tool is in the plan when its payback beats the margin of 5.3 x this
  -- #121: the zone swap (route/plan/Swap.lua, route/plan/Reflow.lua): other zones for the next stays, priced by a re-flow
  swap = true,          -- the swap's job, the Plan page's zone lines and /dr swap
  swapApply = true,     -- a chosen swap applied to the plan (stage S2)
  swapStays = 6,        -- the stays ahead offered
  swapWindow = 8,       -- the re-flow's free stages after the swapped stay ...
  swapWidth = 6,        -- ... its beam ...
  swapEvals = 1200,     -- ... and the plans one re-flow prices at most
  swapFavSec = 120,     -- a favourite zone wins a tie within this many s (stage S3)
  offerSec = true,      -- #252 S11 (#291): an offer in reach (node, corpse, water) costs its work + detour seconds, with no
                        -- ratio of the hurdle to the route's rate (Value.Offer); off: today's ratio
  gatherCurve = true,   -- #202: gathering on the curve (route/plan/GatherCurve.lua): the goals, the stops' rank errands
  craftCurve = true,    -- #482: a crafting goal on its target (route/plan/CraftCurve.lua): its hours, ranks and path in the plan
  -- #252: the rate rules priced in seconds with Plan.XPSec; on except gateSec (Atlas follower +6.6 h on #259's gate)
  wasteLedger = true,   -- #282: the waste offer on the quest ledger's verdict (else seconds over XP x the ask), the
                        -- finished quest's trip when its seconds are at most its XP x the ask (off: 0.35 x the route's rate)
  focusLedger = true,   -- #283 (S3): a quest the route does not have takes the focus unless Plan.QuestWorth fails it (the
                        -- ledger's "skip", else seconds over XP x the ask); off: 0.5 x the route's rate
  adhocKills = true,    -- #799: the ad-hoc rule counts the kills' XP, prices them at the kill cycle (shared mobs once, the grind's
                        -- price when one is due) and waits the kills' expected gap for progress
  untilQuestW = 0.5,    -- #799: a due grind's camp on a zone log quest's mob the plan does not hold: its reward share x this
                        -- counts as XP the camp brings closer (0: kill XP only)
  behindDrift = true,   -- #281 (S1): "Behind plan" on the arrival's drift, held hand-ins counted (Plan.HeldDrift), not
                        -- on your pace; a route without a plan keeps the pace rule
  dungeonListSec = true,  -- #287 (S7): the dungeon list's pick and tip by the seconds to 60 a run saves (over 0), a
                        -- guide's runs, on-way turn-ins and the prep's order at the bid (Dungeon's D.SecBid), not XP/h
}
-- Where the stays come from (Plan.Build). K.source "atlas" (default): the Atlas plan of your race and class (DingRush_Atlas, on demand; Plan.AddAtlas),
-- key "<race id>:<CLASS>". Without one (a chat line says so): the personal route regrouped (Plan.Regroup), then the warm route or start.
-- A saved plan is made again when the build or source changes (Plan.Ensure).
Plan.SOURCES = { atlas = true, route = true }
Plan.REROUTE = { calm = 2, normal = 1, eager = 0.5 }
local K = Plan.K
Plan.K_DEFAULT = {}
for k, v in pairs(K) do Plan.K_DEFAULT[k] = v end

local MK = DR.Model.K
local TALK_SEC, HANDIN_SEC, PATH_FACTOR, RUN = MK.TALK_SEC, MK.HANDIN_SEC, MK.PATH, MK.RUN
local FIXED = { FLY = true, HEARTH = true, BOAT = true, TRAIN = true, BIND = true, GETFP = true, TRAVEL = true, RUN = true }
Plan.XP = DR.Model.XP
local function xpTo(lv) return Plan.XP[floor(lv)] or 0 end
-- The XP from level a to level b (with their fractions).
local function xpBetween(a, b)
  local x, lv = 0, a
  while lv < b - 1e-9 and lv < 60 do
    local L = floor(lv)
    local upto = min(b, L + 1)
    x, lv = x + (upto - lv) * xpTo(L), upto
  end
  return x
end
Plan.XPBetween = xpBetween

local function now() return GetTime and GetTime() or 0 end
local function levelNow()
  local N = DR.Nav
  local lv = N and N.MyLevel and N.MyLevel() or (DR.U and DR.U.level()) or 1
  local x, m = N and N.MyXP and N.MyXP(), N and N.MyXPMax and N.MyXPMax()
  x, m = tonumber(x), tonumber(m)
  if x and m and m > 0 and lv < 60 then lv = lv + min(0.999, x / m) end
  return lv
end
Plan.LevelNow = levelNow

---------------------------------------------------------------------------------------------------- the record
local function cur(p)
  if type(p) ~= "table" or type(p.stays) ~= "table" then return nil end
  return p.cur and p.stays[p.cur] or nil
end
-- The record, DingRushLog.plan (fixed for the Plan page; DR.CheckPlanSave stamps it with DR.PLAN_VERSION): its fields
-- are listed in docs/RECORDS.md "Plan record", none renamed or removed. An Atlas plan's own fields: "the Atlas plan" below.
function Plan.Get()
  local p = type(DingRushLog) == "table" and DingRushLog.plan or nil
  if type(p) == "table" and p.v == 1 and type(p.stays) == "table" then return p end
  return nil
end
function Plan.Current(p) return cur(p or Plan.Get()) end

-- The runtime state (not saved): the hold's quest set, the clocks of the guard and of play. For the plan being made:
-- unheld: the hold is off (V6Build's last resort, new #95); away: {stay, set}, the hold is on your log and the next stay's
-- quests (#1393, V6.AwayLine); hearthed: the Hearthstone counts as used (#1501, ReplanAway.lua).
Plan.rt = { hold = nil, holdFor = nil, xpT = nil, lastLv = nil, lastT = nil, unheld = nil }
local rt = Plan.rt

-- One decision: plan.log (capped) and the recorder (an nd record through Router:Decide, so /dr why shows it too).
function Plan.Log(kind, text, p)
  p = p or Plan.Get()
  if p then
    p.log = type(p.log) == "table" and p.log or {}
    p.log[#p.log + 1] = { t = time and time() or 0, kind = kind, text = text }
    while #p.log > K.logMax do table.remove(p.log, 1) end
  end
  local R = DR.Router
  if R and R.Decide then
    R:Decide("v6" .. kind, text, nil, nil, nil, nil)
  elseif DR.Rec then
    DR:Rec("nd", "v6" .. kind, nil, nil, text)
  end
end

---------------------------------------------------------------------------------------------------- the tunables
function Plan.ApplySaved()
  local s = type(DingRushDB) == "table" and type(DingRushDB.planK) == "table" and DingRushDB.planK or nil
  for k, v in pairs(Plan.K_DEFAULT) do K[k] = v end
  if not s then return end
  for k, v in pairs(s) do
    local d = Plan.K_DEFAULT[k]
    if type(d) == "boolean" then
      if type(v) == "boolean" then K[k] = v end
    elseif type(d) == "string" then
      if k == "source" and Plan.SOURCES[v] then K[k] = v end
      if k == "reroute" and Plan.REROUTE[v] then K[k] = v end
    elseif d ~= nil and tonumber(v) then K[k] = tonumber(v) end
  end
end

local BOOL = { ["true"] = true, on = true, ["1"] = true, ["false"] = false, off = false, ["0"] = false }

-- /dr plan set <name> <value> -> true | false, why
function Plan.Set(name, value)
  if Plan.K_DEFAULT[name] == nil then return false, "no value called " .. tostring(name) end
  local v
  if type(Plan.K_DEFAULT[name]) == "boolean" then
    v = BOOL[tostring(value):lower()]
    if v == nil then return false, "not true or false: " .. tostring(value) end
  elseif name == "source" then
    v = tostring(value):lower()
    if not Plan.SOURCES[v] then return false, "not atlas or route: " .. tostring(value) end
  elseif name == "reroute" then
    v = tostring(value):lower()
    if not Plan.REROUTE[v] then return false, "not calm, normal or eager: " .. tostring(value) end
  else
    v = tonumber(value)
    if not v then return false, "not a number: " .. tostring(value) end
  end
  local old = K[name]
  K[name] = v
  if type(DingRushDB) == "table" then
    DingRushDB.planK = type(DingRushDB.planK) == "table" and DingRushDB.planK or {}
    -- (only a change from the default is kept; written out, as `and v or nil` would drop false over a true default)
    if v == Plan.K_DEFAULT[name] then DingRushDB.planK[name] = nil else DingRushDB.planK[name] = v end
  end
  Plan.Log("set", format("%s set from %s to %s", name, tostring(old), tostring(v)))
  rt.hold, rt.holdFor = nil, nil
  return true
end

-- #1503: may a line at this level leave a quest of the stay by its price?
function Plan.DropAt(level) return K.dropByPrice and (tonumber(level) or 0) >= (K.dropFrom or 1) or nil end

-- The price: seconds, XP and (#736) the kills' expected deaths of a grind from level `from` to `to` (fractions) at a
-- level ml mob, by Model.Grind (#94: kill cycle x WALK, your class and spec's pull), level by level. f: your kill factor
-- (replaces WALK; nil: not measured), spec and pf: your spec and learned pull factor (nil: 1). nil when a kill gives no XP.
function Plan.GrindSec(from, to, ml, elite, cls, f, spec, pf)
  local M = DR.Model
  if not (M and M.Grind) or not (from and to) or to <= from then return 0, 0, 0 end
  local sec, xp, dx, lv = 0, 0, 0, from
  while lv < to - 1e-9 and lv < 60 do
    local L = floor(lv)
    local upto = min(to, L + 1)
    local need = (upto - lv) * xpTo(L)
    local s1, pd, x1 = M.Grind(L, ml, elite, cls, 1, f, spec, pf)
    if not (x1 and x1 > 0 and s1) then return nil end
    sec, xp, dx = sec + need / x1 * s1, xp + need, dx + need / x1 * (pd or 0)
    lv = upto
  end
  local ST = DR.SpecTraits
  return sec * (ST and ST.GrindLoop(cls, spec) or 1), xp, dx -- (#797)
end

-- A grind's target as a level with its fraction.
function Plan.Target(g)
  local ul = tonumber(g.untilLevel) or 60
  return ul + (tonumber(g.untilXP) or 0) / max(1, xpTo(ul))
end
-- #232 (K.catchNext): the level a route grind tops up to: its target, never past cap (Plan.CatchCap).
function Plan.GrindTo(g, cap)
  local tg = Plan.Target(g)
  return (cap and cap < tg) and cap or tg
end

-- #659: a death's seconds for the kills' expected deaths, as the search and the re-time (#587); nil with planRisk off
function Plan.DeathRate(cls)
  local PS = DR.PlanSearch
  return PS and PS.DeathRate and PS.DeathRate(cls) or nil
end

-- A stay's seconds at `level`: its walk (straight lines, none inside a camp; mounted from 40), fixed seconds, its
-- quests' kills (Model.Loop, #97) with their expected deaths (Plan.DeathRate) and grinds. f: your kill factor (replaces
-- WALK once measured; nil: not); ga = {f, spec, pf}: Plan.GrindSec's grind arguments (nil: nothing measured).
function Plan.Price(st, level, cls, f, ga)
  local M = DR.Model
  local p = type(st) == "table" and st.price or nil
  if not (M and M.Loop and type(p) == "table") then return 0 end
  level = max(1, min(60, tonumber(level) or tonumber(st.enter) or 1))
  local L = floor(level)
  local speed = L >= 40 and RUN * 1.6 or RUN
  local T = (tonumber(p.yd) or 0) / speed + (tonumber(p.fix) or 0)
  local rm = Plan.DeathRate(cls)
  for _, k in ipairs(p.kills or NO_LIST) do
    local s1, pd = M.Loop(L, tonumber(k[2]) or L, k[3] and true or false, cls, 1, f)
    T = T + (tonumber(k[4]) or 0) * ((s1 or 0) + (rm and (pd or 0) * rm or 0))
  end
  for _, g in ipairs(st.grinds or NO_LIST) do
    local from = max(level, tonumber(g.from) or level)
    local s = Plan.GrindSec(from, Plan.Target(g), tonumber(g.ml) or L, g.elite, cls, ga and ga[1], ga and ga[2],
      ga and ga[3])
    T = T + (s or 0)
  end
  return floor(T + 0.5)
end

-- #265: a stay's priced seconds by kind (pk, Plan.Kinds reads it): t travel, k kill, f fixed, g grind (the model's
-- kinds); kf, kw the kills' fight and walk between mobs, gf, gw the grinds'; fl, bt the legs' flight and boat.
local PARTS = { "t", "k", "f", "g", "kf", "kw", "gf", "gw", "fl", "bt" }
Plan.PARTS = PARTS
function Plan.AddParts(acc, d)
  if type(d) ~= "table" then return acc end
  acc = acc or {}
  for _, k in ipairs(PARTS) do acc[k] = (acc[k] or 0) + (tonumber(d[k]) or 0) end
  return acc
end
function Plan.RoundParts(pk)
  if type(pk) ~= "table" then return nil end
  local out = {}
  for _, k in ipairs(PARTS) do out[k] = floor((tonumber(pk[k]) or 0) + 0.5) end
  return out
end

-- #265: Plan.Price by kind (its sum is Plan.Price's to the rounding).
function Plan.PriceKinds(st, level, cls, f, ga)
  local M = DR.Model
  local p = type(st) == "table" and st.price or nil
  if not (M and M.Loop and M.LoopParts and type(p) == "table") then return nil end
  level = max(1, min(60, tonumber(level) or tonumber(st.enter) or 1))
  local L = floor(level)
  local speed = L >= 40 and RUN * 1.6 or RUN
  local out = { t = (tonumber(p.yd) or 0) / speed, k = 0, f = tonumber(p.fix) or 0, g = 0, kf = 0, kw = 0, gf = 0, gw = 0,
    fl = 0, bt = 0 }
  local rm = Plan.DeathRate(cls)
  for _, k in ipairs(p.kills or NO_LIST) do
    local n, ml, e = tonumber(k[4]) or 0, tonumber(k[2]) or L, k[3] and true or false
    local s1, pd = M.Loop(L, ml, e, cls, 1, f)
    s1 = s1 or 0
    local c, pf, pw = M.LoopParts(L, ml, e, cls, 1, f)
    out.k = out.k + n * (s1 + (rm and (pd or 0) * rm or 0)) -- (#659: the deaths: kill seconds, not fight or walk)
    if c > 0 then out.kf, out.kw = out.kf + n * s1 * pf / c, out.kw + n * s1 * pw / c end
  end
  for _, g in ipairs(st.grinds or NO_LIST) do
    local from = max(level, tonumber(g.from) or level)
    local s = Plan.GrindSec(from, Plan.Target(g), tonumber(g.ml) or L, g.elite, cls, ga and ga[1], ga and ga[2],
      ga and ga[3]) or 0
    out.g = out.g + s
    local c, pf, pw = M.LoopParts(L, tonumber(g.ml) or L, g.elite and true or false, cls, 1, ga and ga[1])
    if c > 0 then out.gf, out.gw = out.gf + s * pf / c, out.gw + s * pw / c end
  end
  return Plan.RoundParts(out)
end

-- Regrouping: the Lua port of tools/premise.py stays() and tools/plan6.py pair_stays(), for a route the game holds: steps
-- with type, q, map, x, y, lvl, minutes, mobs, kills, untilLevel, untilXP. opts.npc(id) -> min, max level, rank; opts.dist(a, b) -> yards or nil.
local function visits(steps)
  local vs = {}
  for _, s in ipairs(steps) do
    local m = s.map
    if m == nil or (#vs > 0 and vs[#vs].map == m) then
      if #vs > 0 then
        local v = vs[#vs].steps
        v[#v + 1] = s
      end
    else
      vs[#vs + 1] = { map = m, steps = { s } }
    end
  end
  return vs
end
local function handinsOf(steps)
  local out = {}
  for _, s in ipairs(steps) do if s.type == "TURNIN" and s.q then out[#out + 1] = s.q end end
  return out
end
local function uniq(list)
  local out, seen = {}, {}
  for _, q in ipairs(list) do if not seen[q] then seen[q] = true; out[#out + 1] = q end end
  return out
end
local function append(a, b) for _, x in ipairs(b) do a[#a + 1] = x end end

-- -> stays {map, enter, leave, quests, handins, steps} (the rules of premise.stays)
function Plan.Stays(steps, minHandins)
  minHandins = minHandins or K.minHandins
  local out, pending = {}, {}
  for _, v in ipairs(visits(steps)) do
    local big = #handinsOf(v.steps) >= minHandins
    if big then
      local last = out[#out]
      if last and last.map == v.map and #pending == 0 then
        append(last.steps, v.steps)
      else
        local st = { map = v.map, steps = {} }
        append(st.steps, pending)
        append(st.steps, v.steps)
        out[#out + 1] = st
        pending = {}
      end
    elseif #out > 0 then
      append(out[#out].steps, v.steps)
    else
      append(pending, v.steps)
    end
  end
  if #pending > 0 then out[#out + 1] = { map = pending[1].map, steps = pending } end
  for _, s in ipairs(out) do
    local qs = {}
    for _, st in ipairs(s.steps) do if st.q then qs[#qs + 1] = st.q end end
    s.quests = uniq(qs)
    s.handins = uniq(handinsOf(s.steps))
    s.enter = tonumber(s.steps[1].lvl) or 1
  end
  for i, s in ipairs(out) do s.leave = out[i + 1] and out[i + 1].enter or 60 end
  return out
end

local function mobsOf(st, npc)
  local n, sum, elite, first = 0, 0, true, nil
  for _, m in ipairs(type(st.mobs) == "table" and st.mobs or NO_LIST) do
    local lo, hi, rank = npc(m)
    if lo then
      n, sum = n + 1, sum + (lo + (hi or lo)) / 2
      first = first or m
      if not (rank == 1 or rank == 2 or rank == 3) then elite = false end
    end
  end
  if n == 0 then return nil end
  return first, floor(sum / n * 100 + 0.5) / 100, elite
end

-- The route's level at the end of its GRIND step i (premise.grind_target).
local function grindEnd(steps, i)
  local s = steps[i]
  local ul = tonumber(s.untilLevel)
  if ul then return ul + (tonumber(s.untilXP) or 0) / max(1, xpTo(ul)) end
  for j = i + 1, #steps do
    local l = tonumber(steps[j].lvl)
    if l then return l end
  end
  return tonumber(s.lvl) or 1
end

-- A route's steps -> the record's stays (with price and grinds), as tools/plan6.py pair_stays writes them.
function Plan.Regroup(steps, opts)
  opts = opts or {}
  local npc = opts.npc or function() return nil end
  local dist = opts.dist or function() return nil end
  local ends = {}
  for i, s in ipairs(steps) do if s.type == "GRIND" then ends[s] = grindEnd(steps, i) end end
  local out, last = {}, nil
  for _, st in ipairs(Plan.Stays(steps, opts.minHandins)) do
    local yd, fix, kills, order, grinds, before = 0, 0, {}, {}, {}, {}
    for _, s in ipairs(st.steps) do
      local t = s.type
      if s.map and s.x then
        if last then yd = yd + (dist(last, s) or 0) end
        last = s
      end
      if (t == "FLY" or t == "HEARTH" or t == "BOAT") and type(s.dest) == "table" then last = s.dest end
      local mins = tonumber(s.minutes) or 0
      if t == "ACCEPT" then
        fix = fix + TALK_SEC
      elseif t == "TURNIN" then
        fix = fix + HANDIN_SEC
        if s.q then before[#before + 1] = s.q end
      elseif t == "COMPLETE" then
        local m, ml, elite = mobsOf(s, npc)
        local k = tonumber(s.kills) or 0
        if m and k > 0 then
          local e = kills[m]
          if not e then e = { m, ml, elite, 0 }; kills[m] = e; order[#order + 1] = e end
          e[4] = e[4] + k
        else
          fix = fix + mins * 60
        end
      elseif t == "GRIND" and s.map then
        local m, ml, elite = mobsOf(s, npc)
        if m then
          local e = ends[s]
          local ul = floor(e)
          local ux = ul < 60 and floor((e - ul) * xpTo(ul) + 0.5) or 0
          grinds[#grinds + 1] = { map = s.map, mob = m, ml = ml, elite = elite, untilLevel = ul, untilXP = ux,
            from = floor((tonumber(s.lvl) or st.enter) * 100 + 0.5) / 100, before = uniq(before) }
        end
      elseif FIXED[t] then
        fix = fix + mins * 60
      end
    end
    for _, e in ipairs(order) do e[4] = floor(e[4] * 10 + 0.5) / 10 end
    local acc, cmp = {}, {}
    for _, s in ipairs(st.steps) do
      if s.q and s.type == "ACCEPT" then acc[#acc + 1] = s.q elseif s.q and s.type == "COMPLETE" then cmp[#cmp + 1] = s.q end
    end
    out[#out + 1] = { map = st.map, enter = floor(st.enter * 100 + 0.5) / 100, leave = floor(st.leave * 100 + 0.5) / 100,
      quests = st.quests, handins = st.handins, accepts = uniq(acc), completes = uniq(cmp), grinds = grinds,
      price = { yd = floor(yd * PATH_FACTOR + 0.5), fix = floor(fix + 0.5), kills = order } }
  end
  return out
end

-- #153: the locals the later parts use (Plan._)
Plan._ = {}
Plan._.K, Plan._.xpTo, Plan._.xpBetween, Plan._.now, Plan._.levelNow = K, xpTo, xpBetween, now, levelNow
Plan._.cur, Plan._.rt, Plan._.append = cur, rt, append
