-- DingRush: "waste of time, drop this quest" (#68). A log quest whose XP still to earn over the time it still needs is below THRESHOLD x the
-- route's rate (Plan.K.wasteLedger, #282) is a waste, unless a check keeps it (chain, class, gear, dungeon, world, turnin); unknown: offered with the
-- log-cap offer only. DR.Waste: List, Eval, Offer, Decline, Forget / Reset, Block / Header.

local _, DR = ...

local Waste = { _ = {} }  -- #153: Waste._, what the parts share
DR.Waste = Waste

local floor, max, min = math.floor, math.max, math.min
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall

local K = {
  THRESHOLD = 0.35,  -- share of the route's XP per second below which a quest is a waste
  SEC_PER_KILL = 30,  -- kill cycle when the one model can't price the mob (new #115)
  HUB_YD = 350,  -- new #115: a turn-in this close is no walk (the router's K.HUB_YD)
  NEAR_DONE_SEC = 120,  -- this little work left and the turn-in on the route: nearly done
  NEAR_DONE_FRAC = 0.75,  -- ... or this share of the objectives done
  CHAIN_FACTOR = 0.5,  -- a follow-up is valuable when its quest XP factor is at least this
  DECLINE_SEC = 1800,  -- "No" in the popup: those quests are quiet for 30 min
  CHAIN_DEPTH = 8,
  KEEP_DAYS = 14,
  DROPPER_MAX = 12,  -- an item that drops from more mobs than this has no place: unknown (#261: from WastePopup)
  STAY_QUESTS_MAX = 60,  -- quests of one stay read for the maps the plan visits
  LEVEL_GAP = 3,  -- a quest this far above you waits ("do at ql - 2")
  TRIP_SAY_SEC = 120,  -- #1443: a trip to the turn-in this long is named in the card ("... of work + ... of travel")
}
Waste.K = K
local CACHE_SEC = 5
local ROW_PITCH = 76        -- popup row: name 22 + XP line 16 + up to 3 small reason lines
local POPUP_MAX = 6           -- quest lines in the hover tip, then "and N more" (the popup pages instead, #73)
local PAGE_SIZE = 5           -- quests per popup page (#73)
Waste.POPUP_MAX, Waste.PAGE_SIZE = POPUP_MAX, PAGE_SIZE

local DOT = " \194\183 "
-- FRIZQT has no check mark glyph: the ready-check icons instead.
local TICK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:0|t "
local QMARK = "|TInterface\\RaidFrame\\ReadyCheck-Waiting:0|t "
local CROSS = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:0|t "
Waste.TICK, Waste.QMARK = TICK, QMARK

local CLASS_SORTS = { [-61] = true, [-81] = true, [-82] = true, [-141] = true, [-161] = true, [-162] = true,
  [-261] = true, [-262] = true, [-263] = true, [-372] = true }
local PROF_SORTS = { [-24] = true, [-101] = true, [-121] = true, [-181] = true, [-182] = true, [-201] = true,
  [-264] = true, [-304] = true, [-324] = true, [-371] = true, [-373] = true }

Waste.declined = {}   -- questID -> GetTime() of the "No"

---------------------------------------------------------------------------
-- XP math: the one model's (DingRush/route/Model.lua, new #75)
---------------------------------------------------------------------------
local M = DR.Model
Waste.MobXP = M.MobXP
local factor = M.Factor
Waste.Factor = factor
-- Quest XP now: Questie's adjusted XP, and Forever's measured floor for quests 10+ levels below.
Waste.QuestXP = M.QuestXP

-- A quest is grey for the player (Classic colours, as UI.lua's difficultyColor).
local function isGrey(ql, pl, gray)
  if gray then return pl >= gray end
  return ql - pl <= -(5 + floor(pl / 10))
end

---------------------------------------------------------------------------
-- Data lookups (all optional)
---------------------------------------------------------------------------
local function dbGet(db, id, field)
  if not (db and db.Get) then return nil end
  local ok, v = pcall(db.Get, id, field)
  return ok and v or nil
end
local function questDB() local d = DR.Data.Quests(); return type(d) == "table" and d.Get and d or nil end

local function questieXP(q)
  local loader = _G.QuestieLoader
  local ok, QX = pcall(function() return loader and loader:ImportModule("QuestXP") end)
  local e = ok and type(QX) == "table" and type(QX.db) == "table" and QX.db[q]
  if type(e) == "table" then return tonumber(e[2]), tonumber(e[1]) end -- base XP, XP level
  return nil
end

local function routeQuest(Nav, q)
  local r = Nav.route
  return r and type(r.quests) == "table" and r.quests[q] or nil
end

-- The route's XP per second, as Nav:AdhocRate.
local function routeLam(Nav)
  local r = Nav.route or {}
  local lam = tonumber(r.lambda) or ((tonumber(r.predictedXPH) or 0) / 3600)
  if not lam or lam <= 0 then lam = 3 end
  return lam
end

-- Base XP and XP level for q: Questie's QuestXP, else the route's XP at its level.
local function baseXP(Nav, q, info)
  local base, xl = questieXP(q)
  local DB = questDB()
  local ql = xl or tonumber(dbGet(DB, q, "questLevel"))
  local qi = routeQuest(Nav, q)
  if not ql and qi then ql = tonumber(qi.level) end
  if not ql and info then ql = tonumber(DR.Plain(info.level)) end
  if ql and ql <= 0 then ql = nil end
  return base, ql, qi
end

-- The quest's target NPCs (kills and item droppers) from QuestieDB; an item's vendors are no targets (#362, #1443).
local function questNpcs(q)
  local DB = questDB()
  local o = dbGet(DB, q, "objectives")
  local out = {}
  if type(o) ~= "table" then return out end
  for _, m in ipairs(type(o[1]) == "table" and o[1] or {}) do
    if type(m) == "table" and tonumber(m[1]) then out[#out + 1] = tonumber(m[1]) end
  end
  local IDB = _G.ItemDB
  for _, it in ipairs(type(o[3]) == "table" and o[3] or {}) do
    local drops, vend = type(it) == "table" and dbGet(IDB, it[1], "npcDrops"), type(it) == "table" and dbGet(IDB, it[1], "vendors")
    local sold = {}
    for _, n in pairs(type(vend) == "table" and vend or {}) do sold[n] = true end
    for _, n in ipairs(type(drops) == "table" and drops or {}) do
      if tonumber(n) and not sold[n] then out[#out + 1] = tonumber(n) end
    end
  end
  return out
end
Waste.QuestNpcs = questNpcs -- (#799: the ad-hoc rule's shared mobs)

local function npcLevel(npcs)
  local NDB = _G.NpcDB
  for _, n in ipairs(npcs) do
    local lo, hi = tonumber(dbGet(NDB, n, "minLevel")), tonumber(dbGet(NDB, n, "maxLevel"))
    if lo or hi then return floor(((lo or hi) + (hi or lo)) / 2 + 0.5) end
  end
  return nil
end

-- new #115: the one model's kill cycle (fight, rest, loot and the walk to the next mob: Model.Loop) of a level ml mob,
-- for the mobs the route has no area for (a quest taken by hand at a hub). SEC_PER_KILL only when it can't say.
function Waste.KillSec(pl, ml)
  local _, cls = UnitClass and UnitClass("player")
  local ok, sec = pcall(M.Loop, pl, ml, false, cls, 1, nil)
  sec = ok and tonumber(sec) or nil
  if sec and sec > 0 then return sec end
  return K.SEC_PER_KILL
end

-- The route's kill cycle for the quest's mobs at `level`: the objective's area, else an area
-- holding one of its mobs; nil without a route model.
local function routeSpk(Nav, q, k, npcs, level)
  local r = Nav.route
  local R = DR.Router
  if not (r and type(r.areas) == "table" and R and R.AtLevel) then return nil end
  local qi = routeQuest(Nav, q)
  local spec = qi and type(qi.obj) == "table" and qi.obj[k]
  local a = type(spec) == "table" and r.areas[tonumber(spec.area)]
  if not a then
    local want = {}
    for _, n in ipairs(npcs) do want[n] = true end
    for _, ar in pairs(r.areas) do
      if type(ar) == "table" and type(ar.mobs) == "table" then
        for _, m in ipairs(ar.mobs) do if want[m] then a = ar break end end
      end
      if a then break end
    end
  end
  if type(a) ~= "table" or type(a.spk) ~= "table" then return nil end
  local ok, v = pcall(R.AtLevel, r, a.spk, level)
  return ok and tonumber(v) or nil
end

-- Where the quest is turned in: the route's TURNIN step, else QuestieDB's nearest finisher.
local function turninStep(Nav, q)
  local at = Nav.turninAt and Nav.turninAt[q]
  local s = at and Nav.steps and Nav.steps[at]
  if s then return s, at end
  return Nav.QuestieTurnin and Nav.QuestieTurnin(q) or nil, nil
end

-- #1443: how many log quests are handed in on that map: a trip to another continent is made once for all of them
local share = { t = -1e9 }
local function handinsOn(Nav, map)
  local now = GetTime()
  if share.nav ~= Nav or now - share.t >= CACHE_SEC then
    share = { t = now, nav = Nav, n = {} }
    for _, q in ipairs(DR.LogQuestIds and DR.LogQuestIds() or {}) do
      local t = turninStep(Nav, q)
      if type(t) == "table" and t.map then share.n[t.map] = (share.n[t.map] or 0) + 1 end
    end
  end
  return max(1, share.n[map] or 1)
end

-- Checks: ok = true (fine to drop), false (keep it), nil (unknown). #75: what lies downstream of a quest: a reverse index over QuestieDB, built once
-- and lazily (never in combat): parent -> quests that list it in preQuestSingle / preQuestGroup, or follow it in the chain.
local chainRev = nil
local chainDB = nil -- #183: the quest data the index was made from (DR.Data swaps QuestDB per level bracket)
function Waste.ResetChainIndex() chainRev, chainDB = nil, nil; if Waste.ResetMaps then Waste.ResetMaps() end end

local function addChild(rev, p, c)
  p = tonumber(p)
  if not p or p <= 0 then return end
  local l = rev[p]
  if not l then l = {}; rev[p] = l end
  l[#l + 1] = c
end
local function buildChainIndex(DB)
  if chainRev and chainDB == DB then return chainRev end
  if _G.InCombatLockdown and _G.InCombatLockdown() then return nil end
  if not (DB and DB.GetAllIds) then return nil end
  local okI, ids = pcall(DB.GetAllIds)
  if not (okI and type(ids) == "table") then return nil end
  local rev = {}
  for _, id in ipairs(ids) do
    for _, f in ipairs({ "preQuestSingle", "preQuestGroup" }) do
      local v = dbGet(DB, id, f)
      if type(v) == "table" then for _, p in ipairs(v) do addChild(rev, p, id) end end
    end
    local nx = tonumber(dbGet(DB, id, "nextQuestInChain"))
    if nx and nx > 0 then addChild(rev, id, nx) end
  end
  chainRev, chainDB = rev, DB
  return rev
end

local function dungeonZone(sort)
  if not (sort and sort > 0) then return false end
  -- new #9: Questie's ZoneDB, else the stand-in (its GetDungeons: the areas of DingRushDungeons)
  local ZDB = DR.Data and DR.Data.Questie and DR.Data.Questie("ZoneDB")
  if not (type(ZDB) == "table" and ZDB.GetDungeons) then
    ZDB = DR.Data and DR.Data.ZoneDB -- (Data.Module gives it only with the area table; its dungeons need none)
  end
  if not (type(ZDB) == "table" and ZDB.GetDungeons) then return false end
  local okD, d = pcall(ZDB.GetDungeons, ZDB)
  return okD and type(d) == "table" and d[sort] ~= nil
end

-- Why quest x (a descendant) must be kept, or nil.
local function descendantWhy(Nav, DB, x, pl)
  local cls = tonumber(dbGet(DB, x, "requiredClasses")) or 0
  local sort = tonumber(dbGet(DB, x, "zoneOrSort"))
  if cls ~= 0 or (sort and CLASS_SORTS[sort]) then return "class" end
  local skill = dbGet(DB, x, "requiredSkill")
  if (type(skill) == "table" and tonumber(skill[1])) or (sort and PROF_SORTS[sort]) then return "profession" end
  if dungeonZone(sort) then return "dungeon" end
  if routeQuest(Nav, x) or (Nav.acceptAt and Nav.acceptAt[x]) or (Nav.turninAt and Nav.turninAt[x]) then return "on your route" end
  local _, xl = questieXP(x)
  local nl = xl or tonumber(dbGet(DB, x, "questLevel"))
  if nl and nl > 0 and factor(nl, pl) >= K.CHAIN_FACTOR then return "worth doing now" end
  return nil
end

-- Walks the descendants breadth-first (depth CHAIN_DEPTH, visited set; a cycle ends).
-- Returns the first one to keep: its id, why, and the number of steps.
function Waste.WalkChain(Nav, q, pl)
  local DB = questDB()
  local rev = buildChainIndex(DB)
  if not rev then return nil, "unknown" end
  local seen = { [q] = true }
  local level = { q }
  for depth = 1, K.CHAIN_DEPTH do
    local nextLevel = {}
    for _, p in ipairs(level) do
      for _, c in ipairs(rev[p] or {}) do
        if not seen[c] then
          seen[c] = true
          nextLevel[#nextLevel + 1] = c
          local why = descendantWhy(Nav, DB, c, pl)
          if why then return c, why, depth end
        end
      end
    end
    if #nextLevel == 0 then break end
    level = nextLevel
  end
  return false
end

local function chainCheck(Nav, q, pl)
  local qi = routeQuest(Nav, q)
  if qi and type(qi.unlocks) == "table" and #qi.unlocks > 0 then
    return false, "unlocks " .. tostring(Nav.QuestName(qi.unlocks[1])) .. " on your route"
  end
  if not questDB() then return nil, "chain unknown" end
  local x, why, steps = Waste.WalkChain(Nav, q, pl)
  if x == nil then return nil, "chain unknown" end
  if x then
    local name = Nav.QuestieName and Nav.QuestieName(x) or tostring(dbGet(questDB(), x, "name") or ("quest " .. x))
    return false, format("leads to %s (%s, %d step%s)", tostring(name), why, steps, steps == 1 and "" or "s")
  end
  return true, "no class/dungeon quest down the chain"
end

local function classCheck(q)
  local DB = questDB()
  if not DB then return nil, "class or profession unknown" end
  local cls = tonumber(dbGet(DB, q, "requiredClasses")) or 0
  local skill = dbGet(DB, q, "requiredSkill")
  local sort = tonumber(dbGet(DB, q, "zoneOrSort"))
  -- #260: class quests are an option. Off, a class quest is priced like any quest (a profession quest stays protected).
  if (cls ~= 0 or (sort and CLASS_SORTS[sort])) and not (DR.Pref and DR.Pref("classQuests") == false) then
    return false, "a class quest"
  end
  if (type(skill) == "table" and tonumber(skill[1])) or (sort and PROF_SORTS[sort]) then return false, "a profession quest" end
  return true, "not a class or profession quest"
end

local function gearCheck(q, title)
  local G = DR.Gear
  if not (G and G.RewardUpgrade) then return nil, "gear unknown" end
  local ok, up, what = pcall(G.RewardUpgrade, G, q, title)
  if not ok then DR:Error("waste gear", up) return nil, "gear unknown" end
  if up == nil then return nil, "gear unknown" end
  if up then return false, "rewards " .. tostring(what or "a gear upgrade") end
  return true, "no gear upgrade in the rewards"
end

local function dungeonCheck(Nav, q)
  for _, s in ipairs(Nav.steps or {}) do
    if s.type == "DUNGEON" and type(s.quests) == "table" then
      for _, x in ipairs(s.quests) do
        if x == q then return false, "for " .. tostring(s.name or "a dungeon") .. " on your route" end
      end
    end
  end
  return true, "not a dungeon quest"
end

local function worldCheck(q, info)
  local QL = C_QuestLog
  local wq = QL and QL.IsWorldQuest and QL.IsWorldQuest(q)
  local freq = info and tonumber(DR.Plain(info.frequency)) or 0
  if wq or (info and DR.Plain(info.isTask)) then return false, "a world quest" end
  if freq > 0 then return false, "a daily quest" end
  return true, "not a world quest"
end

-- PvP quests (#73): battleground quests can't be done on a PvE route. QuestieDB's zoneOrSort is the battleground's zone id for these; questFlags bit
-- 0x1000 is the PvP flag (a hint only); the name patterns are the fallback.
local BG_ZONES = { [3277] = "Warsong Gulch", [3358] = "Arathi Basin", [2597] = "Alterac Valley", [3820] = "Eye of the Storm" }
local BG_NAMES = { "Warsong Gulch", "Arathi Basin", "Alterac Valley", "Eye of the Storm" }
-- Returns the battleground's name ("a battleground" when only the flag says PvP), or nil.
function Waste.PvP(q, title)
  local DB = questDB()
  local zone = DB and tonumber(dbGet(DB, q, "zoneOrSort"))
  if zone and BG_ZONES[zone] then return BG_ZONES[zone] end
  local t = type(title) == "string" and title or ""
  for _, n in ipairs(BG_NAMES) do if t:find(n, 1, true) then return n end end
  if t:find("^Fight for ") then return "a battleground" end
  local fl = DB and tonumber(dbGet(DB, q, "questFlags"))
  if fl and floor(fl / 4096) % 2 == 1 then return "a battleground" end
  return nil
end

-- #282 (Plan.K.wasteLedger): the waste test in seconds. A quest the current stay's quest ledger holds is a waste only
-- on its verdict "skip"; another when its seconds are over its XP x the ask (Plan.QuestWorth), unless it beats grinding.
local function ledgerWaste(e, q, gsec)
  local ok
  ok, e.verdict, e.bid, e.ask, e.from = DR.Plan.QuestWorth(q, e.xp, e.sec)
  if ok then return false end
  if e.verdict then return true end
  return not (gsec and gsec > 0 and e.sec < e.xp * gsec)
end

-- #1391: the plan grinds this quest's mobs anyway: a GRIND step of the route ahead is on one, or the stay's next grind can
-- be done on one (its map, hostile, inside the fallback camp's levels): the kills are the plan's, not the quest's cost
function Waste.GrindWhy(Nav, q, pl)
  local Pl, V6 = DR.Plan, DR.Replan and DR.Replan.V6
  local mine = {}
  for _, m in ipairs(Waste.QuestNpcs(q) or {}) do mine[m] = true end
  if not next(mine) then return nil end
  local _, i = Nav:Current()
  for k = tonumber(i) or 1, #(Nav.steps or {}) do
    local s = Nav.steps[k]
    if s.type == "GRIND" and type(s.mobs) == "table" and mine[tonumber(s.mobs[1])] then return "your route's grind kills its mobs" end
  end
  local g = Pl and Pl.DueGrind and V6 and V6.MobInfo and Pl.Get and Pl.Get() and Pl.DueGrind(nil, true)
  for m in pairs(g and mine or {}) do
    local lo, hi, elite, hostile = V6.MobInfo(m)
    local ml = lo and (lo + hi) / 2
    if ml and hostile and not elite and ml >= pl - Pl.K.fallbackLo and ml <= pl + Pl.K.fallbackHi and V6.Camp(m, g.map) then
      return "the plan's next grind can kill its mobs"
    end
  end
  return nil
end

-- One quest's entry, nil when its XP is unknown: {q, name, level, grey, xp, sec, rate, lam, checks = {{key, ok = true | false | nil, text}}, exempt = text | nil,
-- unknown, waste}. xp: what it still pays (quest XP plus the kills it needs); sec: the time it still needs (kills or drops x the kill cycle, plus the walk to the
-- turn-in). With Plan.K.wasteLedger also bid, ask (s an XP), from (Plan.XPSec) and verdict (the stay's ledger's, or nil).
function Waste:Eval(Nav, q, info)
  local QL = C_QuestLog
  if not (Nav and q and QL) then return nil end
  local pl = Nav.MyLevel and Nav.MyLevel() or 1
  local base, ql, qi = baseXP(Nav, q, info)
  local r = Nav.route or {}
  local ratio = type(r.model) == "table" and tonumber(r.model.lowQuestRatio) or nil
  local qxp
  if base and ql then qxp = Waste.QuestXP(base, ql, pl, ratio)
  elseif qi and tonumber(qi.xp) then qxp = tonumber(qi.xp) end
  if not qxp then return nil end -- no XP known: never call it a waste
  local npcs = questNpcs(q)
  local ml = npcLevel(npcs) or ql or pl
  local killXP = Waste.MobXP(pl, ml)
  local objs = DR.LogObjectives(q)
  local PG = DR.ProfGate
  local buy = PG and PG.BuyTrip and PG.BuyTrip(q, objs) or nil -- #1443: a vendor's item is a trip, not kills
  local sec, kills, need, have = buy and buy.work or 0, 0, 0, 0
  for k, o in ipairs(type(objs) == "table" and objs or {}) do
    local h, n = tonumber(DR.Plain(o.numFulfilled)), tonumber(DR.Plain(o.numRequired))
    if h and n and n > 0 then
      need, have = need + n, have + min(h, n)
      if n > h and not DR.Plain(o.finished) and not (buy and buy.set[k]) then
        local left, kk = n - h, n - h
        if o.type == "item" then
          local p = DR.DropK.DEFAULT_P
          local rt = Nav.LiveCall and Nav.LiveCall("ObjectiveRate", q, k)
          if type(rt) == "table" and (tonumber(rt.kills) or 0) >= 3 then
            p = max(0.05, (tonumber(rt.drops) or 0) / rt.kills)
          end
          kk = left / p
        end
        local spk = routeSpk(Nav, q, k, npcs, pl) or Waste.KillSec(pl, ml)
        sec = sec + kk * spk
        if o.type == "item" or o.type == "monster" then kills = kills + kk end
      end
    end
  end
  local workSec = sec
  local t, at = turninStep(Nav, q)
  local d = t and Nav.StepDistance and Nav.StepDistance(t)
  local run = Nav.RunSpeed and Nav:RunSpeed() or 7
  if d and d <= K.HUB_YD then d = 0 end -- new #115: at the hub the turn-in is no walk
  -- #1443: a turn-in no walk reaches (another continent) is priced by the travel network, its trip shared by the log quests
  -- handed in on that map; after a purchase the way starts at the last vendor
  local trip, with = d and d / run or nil, 1
  local TN = DR.TravelNet
  if (not trip or buy and buy.at) and type(t) == "table" and t.map and TN and TN.Seconds then
    local map, x, y = DR.Pos()
    local okT, v = pcall(TN.Seconds, buy and buy.at or { map = map, x = x, y = y }, t)
    if okT and tonumber(v) then
      if not trip then with = handinsOn(Nav, t.map) end
      trip = tonumber(v)
    end
  end
  local toBuy = buy and buy.travel or 0
  sec = sec + toBuy + (trip and trip / with or 60) + 20
  local xp = qxp + kills * killXP
  local lam = routeLam(Nav)
  local rate = xp / max(1, sec)
  local title = (info and DR.Plain(info.title)) or Nav.QuestName(q)
  local qiRoute = routeQuest(Nav, q)
  local e = { q = q, name = tostring(title), level = ql, xp = xp, sec = sec, rate = rate, lam = lam,
    grey = ql ~= nil and isGrey(ql, pl, qiRoute and tonumber(qiRoute.gray)), checks = {}, work = workSec,
    trip = (trip or buy) and toBuy + (trip or 0) or nil, with = with }
  e.pvp = Waste.PvP(q, e.name)
  local function check(key, ok, text)
    e.checks[#e.checks + 1] = { key = key, ok = ok, text = text }
    if ok == false and not e.exempt then e.exempt = text end
    if ok == nil and key ~= "world" then e.unknown = true end
  end
  check("chain", chainCheck(Nav, q, pl))
  check("class", classCheck(q))
  check("gear", gearCheck(q, title))
  check("dungeon", dungeonCheck(Nav, q))
  check("world", worldCheck(q, info))
  -- #279: a battleground quest is the player's own: never waste, never offered for dropping
  if e.pvp and DR.IgnoreBG() then check("bg", false, "a battleground quest: you do it yourself") end
  local okW, gw = pcall(Waste.GrindWhy, Nav, q, pl)
  if okW and gw then check("grind", false, gw) end
  -- nearly done with the turn-in on the route anyway
  local _, i = Nav:Current()
  i = tonumber(i) or 1
  local onRoute = at ~= nil and at >= i and not (Nav.TurnedIn and Nav.TurnedIn(q))
  if onRoute then
    local done = (Nav.ObjectivesDone and Nav.ObjectivesDone(q)) or workSec + toBuy <= K.NEAR_DONE_SEC
      or (need > 0 and have / need >= K.NEAR_DONE_FRAC)
    if done then check("turnin", false, "nearly done, turn-in on your route")
    else check("turnin", true, "turn-in on your route, but far from done") end
  else
    check("turnin", true, "turn-in not on your route")
  end
  -- new #115: a quest that waits for your level ("do at N": its place or mobs are above you) is not a drop candidate
  local doAt = DR.DoAt and DR.DoAt(q)
  if doAt and doAt > pl and (not DR.DoAtReturns or DR.DoAtReturns(q)) then
    check("later", false, format("do it at level %d", doAt))
  end
  -- ... and one that beats grinding here is no waste whatever the route's rate (Plan.GrindRate: seconds an XP)
  local gr = DR.Plan and DR.Plan.GrindRate
  local _, cls = UnitClass and UnitClass("player")
  local okG, gsec = false, nil
  if gr then okG, gsec = pcall(gr, pl, cls) end
  local grindXPs = (okG and tonumber(gsec) and gsec > 0) and 1 / gsec or 0
  e.grindRate = grindXPs
  -- new #115: while the plan still works in the quest's maps it is not waste (not part of e.exempt: the log-cap list
  -- and the clean-up still see it). Grey quests have no such cover. No stay plan: nothing changes.
  e.here = Waste.HereWhy(Nav, q, e.grey)
  local Pl = DR.Plan
  if Pl and Pl.K and Pl.K.wasteLedger and Pl.QuestWorth then
    -- the ledger's verdict stands for the plan's cover (e.here) of a quest it holds
    e.waste = ledgerWaste(e, q, okG and tonumber(gsec) or nil) and not e.exempt and not (e.here and not e.verdict)
  else
    e.waste = rate < K.THRESHOLD * lam and (grindXPs == 0 or rate < grindXPs) and not e.exempt and not e.here
  end
  return e
end

-- #70 (Group.lua): quest q's XP for you now (Questie's base XP with the level factor and Forever's
-- low-level floor, else the route's), nil when unknown.
function Waste.QuestXPFor(Nav, q, info)
  if not (Nav and q) then return nil end
  local pl = Nav.MyLevel and Nav.MyLevel() or 1
  local base, ql, qi = baseXP(Nav, q, info)
  local r = Nav.route or {}
  local ratio = type(r.model) == "table" and tonumber(r.model.lowQuestRatio) or nil
  if base and ql then return Waste.QuestXP(base, ql, pl, ratio) end
  if qi and tonumber(qi.xp) then return tonumber(qi.xp) end
  return nil
end

---------------------------------------------------------------------------
-- The log
---------------------------------------------------------------------------
local cache = { t = -1e9 }
Waste._.cleanCache = { t = -1e9 }   -- #86: the clean-up list, kept CLEAN_SEC for the badge
function Waste:Reset() share = { t = -1e9 }; cache = { t = -1e9 }; Waste._.cleanCache = { t = -1e9 }; self.declined = {} end
function Waste:Forget() share = { t = -1e9 }; cache = { t = -1e9 }; Waste._.cleanCache = { t = -1e9 } end

-- #183: kept per (quests, level, zone, route step) value (DR.Gen through Craft.Memo, #180) and the Nav, until a
-- decline, a keep or Forget drops it; at most Craft.MEMO.SEC
local function listKey()
  local M = DR.Craft and DR.Craft.Memo
  return M and M.Key("quest", "level", "zone", "equip") or nil, M
end
function Waste:List(Nav)
  local now = GetTime()
  local key, M = listKey()
  if cache.list and cache.nav == Nav then
    if M and cache.k then
      if M.Hit(cache, key) then return cache.list end
    elseif now - cache.t < CACHE_SEC then
      return cache.list
    end
  end
  local snap = M and M.Begin()
  local QL = C_QuestLog
  local out = {}
  if Nav and Nav.route and QL and QL.GetInfo then
    local infos = DR.QuestLogInfos() -- #177: kept per quest log change
    for k = 1, infos.n do
      local info = infos[k]
      local q = info and tonumber(DR.Plain(info.questID))
      if q and q > 0 and not info.isHeader and not info.isHidden then
        local dt = self.declined[q]
        local RP = DR.Replan -- #660: a block lifted within seconds left no drop advice behind
        local SUP = DR.Supply -- #1443: no drop card for a quest a purchase was shown for
        if not (dt and now - dt < K.DECLINE_SEC) and not self:Kept(q) and not (RP and RP.QuickLifted and RP:QuickLifted(q))
          and not (SUP and SUP.QuestAsked and SUP:QuestAsked(q)) then
          local ok, e = pcall(self.Eval, self, Nav, q, info)
          if not ok then DR:Error("waste eval", e)
          elseif e and e.waste then out[#out + 1] = e end
        end
      end
    end
  end
  table.sort(out, function(a, b)
    if (a.unknown or false) ~= (b.unknown or false) then return not a.unknown end
    if a.rate ~= b.rate then return a.rate < b.rate end
    return a.q < b.q
  end)
  cache = { t = now, nav = Nav, list = out }
  if M and key then M.Set(cache, key, false, "waste", snap) end
  return out
end

function Waste:Decline(ids)
  local now = GetTime()
  for _, q in ipairs(ids or {}) do self.declined[q] = now end
  cache.t = -1e9
end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------
local function fmtK(n)
  n = tonumber(n) or 0
  if n >= 10000 then return format("%dk", floor(n / 1000 + 0.5)) end
  if n >= 100 then return format("%.1fk", n / 1000) end
  return tostring(floor(n + 0.5))
end
local function fmtMin(sec) return format("~%d min", max(1, floor(sec / 60 + 0.5))) end
local function fmtInt(n)
  local s = tostring(floor((tonumber(n) or 0) + 0.5))
  local k
  repeat s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2") until k == 0
  return s
end

-- #282, priced (e.bid): "~18 min for 1,450 XP; the plan makes that in 5"
function Waste.PriceText(e)
  local m = e.xp * (tonumber(e.bid) or 0) / 60
  return format("%s for %s XP; the plan makes that in %s", fmtMin(e.sec), fmtInt(e.xp),
    m < 0.5 and "under a minute" or tostring(floor(m + 0.5)))
end

-- "Murloc Poachers (~85 XP for ~9 min)"
function Waste.Short(e)
  if (tonumber(e.trip) or 0) >= K.TRIP_SAY_SEC then -- #1443: "Dry Times (~625 XP for ~3 min of work + ~8 min of travel)"
    return format("%s (~%d XP for %s of work + %s of travel%s)", e.name, floor(e.xp + 0.5), fmtMin(e.work or 0), fmtMin(e.trip),
      (e.with or 1) > 1 and format(" for %d quests", e.with) or "")
  end
  return format("%s (~%d XP for %s)", e.name, floor(e.xp + 0.5), fmtMin(e.sec))
end

-- "Murloc Poachers (20, grey): ~85 XP for ~9 min (0.6k XP/h vs your 11k)"
function Waste.Header(e)
  local lv = e.level and (e.grey and format(" (%d, grey)", e.level) or format(" (%d)", e.level)) or ""
  if e.bid then return format("%s%s: %s", e.name, lv, Waste.PriceText(e)) end
  return format("%s%s: ~%d XP for %s (%s XP/h vs your %s)", e.name, lv, floor(e.xp + 0.5), fmtMin(e.sec),
    fmtK(e.rate * 3600), fmtK(e.lam * 3600))
end

-- "✓ not part of a major chain · ✓ not a class or profession quest · ..." (icons for the tick)
function Waste.Checklist(e)
  local parts = {}
  for _, c in ipairs(e.checks or {}) do
    parts[#parts + 1] = (c.ok == true and TICK or c.ok == nil and QMARK or CROSS) .. c.text
  end
  return table.concat(parts, DOT)
end

function Waste.Block(e) return Waste.Header(e) .. "\n" .. Waste.Checklist(e) end

-- The offer (merged with the log-cap drop offer, Navigator's adjuster (g)). base: the log-cap offer {ids, names, have, cap} or nil. Returns the offer to show, or nil.
-- #75: the planner can't see GearQuest ranks, class, chain or dungeon needs: an off-route quest any keep rule stands for stays. Why quest q is kept (the first
-- keep rule's text), or nil. e: its Eval entry when known.
function Waste:KeepWhy(Nav, q, info, e)
  if e == nil then
    local ok, v = pcall(self.Eval, self, Nav, q, info)
    if ok and type(v) == "table" then e = v end
  end
  if e then return e.exempt end
  -- no XP known, so no entry: the checks that need none
  local pl = Nav.MyLevel and Nav.MyLevel() or 1
  local title = (info and DR.Plain(info.title)) or Nav.QuestName(q)
  for _, f in ipairs({
    function() return chainCheck(Nav, q, pl) end, function() return classCheck(q) end,
    function() return gearCheck(q, title) end, function() return dungeonCheck(Nav, q) end,
    function() return worldCheck(q, info) end }) do
    local ok, a, b = pcall(f)
    if ok and a == false then return b end
  end
  return nil
end

-- #95: "keep it", said in the clean-up popup, outlives the session: DingRushLog.wasteKeep[q] = time().
-- Gone with the quest (pruned when it leaves the log), or after KEEP_DAYS.
local function keepTable(create)
  local L = _G.DingRushLog
  if type(L) ~= "table" then return nil end
  if create and type(L.wasteKeep) ~= "table" then L.wasteKeep = {} end
  return L.wasteKeep
end
function Waste:Kept(q)
  local k = keepTable()
  local t = k and k[q]
  if not t then return false end
  if time() - t > K.KEEP_DAYS * 86400 then k[q] = nil return false end
  return true
end
function Waste:Keep(ids)
  local k = keepTable(true)
  if not k then return end
  for _, q in ipairs(ids or {}) do k[q] = time() end
  cache.t = -1e9; Waste._.cleanCache = { t = -1e9 }
end
function Waste:ClearKept()
  local L = _G.DingRushLog
  if type(L) == "table" then L.wasteKeep = nil end
  cache.t = -1e9; Waste._.cleanCache = { t = -1e9 }
end

function Waste:Offer(Nav, base, have, cap)
  if base then
    local ids, names = {}, {}
    local whys = {}
    for k, q in ipairs(base.ids or {}) do
      -- #144: the live router's why rides along; #279: a battleground quest is never offered while it is ignored
      local why = type(base.whys) == "table" and base.whys[k] or nil
      local pvp = type(why) == "string" and why:find("battleground", 1, true) ~= nil and not DR.IgnoreBG()
      if not self:Kept(q) and (pvp or not self:KeepWhy(Nav, q)) then
        ids[#ids + 1] = q; names[#names + 1] = base.names and base.names[k]; whys[#ids] = why
      end
    end
    if #ids < #(base.ids or {}) then
      base = #ids > 0 and { ids = ids, names = names, have = base.have, cap = base.cap, whys = whys } or nil
    end
  end
  local list = self:List(Nav)
  local picked, seen = {}, {}
  for _, e in ipairs(list) do
    -- unverified ones only ride along with the log-cap offer
    if not e.unknown or base then picked[#picked + 1] = e; seen[e.q] = true end
  end
  if #picked == 0 then return base end
  local offer = { ids = {}, names = {}, blocks = {}, waste = #picked, wasteSet = {}, entries = picked,
    have = have, cap = cap, extra = 0 }
  for _, e in ipairs(picked) do
    offer.ids[#offer.ids + 1] = e.q
    offer.names[#offer.names + 1] = Waste.Short(e)
    offer.blocks[#offer.blocks + 1] = Waste.Block(e)
    offer.wasteSet[e.q] = e
  end
  if base then
    for k, q in ipairs(base.ids or {}) do
      if not seen[q] then
        local name = (base.names and base.names[k]) or Nav.QuestName(q)
        offer.ids[#offer.ids + 1] = q
        offer.names[#offer.names + 1] = name
        local why = type(base.whys) == "table" and base.whys[k] or nil
        offer.blocks[#offer.blocks + 1] = tostring(name) .. ": " .. tostring(why or "not on your route")
        offer.whys = offer.whys or {}
        offer.whys[#offer.ids] = why
        offer.extra = offer.extra + 1
      end
    end
  end
  local first = picked[1]
  if #picked == 1 then
    offer.tip = "Waste of time: drop " .. Waste.Short(first)
  else
    offer.tip = format("Waste of time: drop %d low-value quests", #picked)
  end
  if offer.extra > 0 then
    offer.tip = offer.tip .. format(" (+%d off-route, log %s/%s)", offer.extra, tostring(have), tostring(cap))
  end
  -- new #115: say which ("drop Brewer's Trade, Messenger to Westfall +4")
  if #picked > 1 then
    local nm = {}
    for _, e in ipairs(picked) do nm[#nm + 1] = e.name end
    for k = #picked + 1, #offer.ids do nm[#nm + 1] = (offer.names and offer.names[k]) or "" end
    local parts = {}
    for k = 1, min(3, #nm) do parts[k] = Waste.Cut(nm[k], 22) end
    offer.tip = offer.tip .. ": " .. table.concat(parts, ", ") .. (#nm > 3 and format(" +%d", #nm - 3) or "")
  end
  return offer
end

-- The popup's body: one block per quest, at most POPUP_MAX, then "and N more".
function Waste.PopupText(offer)
  local blocks = {}
  local list = offer.blocks or offer.names or {}
  for k, b in ipairs(list) do
    if k > POPUP_MAX then break end
    blocks[#blocks + 1] = tostring(b)
  end
  if #list > POPUP_MAX then blocks[#blocks + 1] = format("and %d more", #list - POPUP_MAX) end
  return table.concat(blocks, "\n\n")
end

-- Hover lines for the tip row (#74): one row per quest, none left out. Each is {left, right}:
-- the name in white with its level in grey, and the XP/h in orange (priced, #282: its minutes and the plan's). No
-- reasons here; the popup has them.
function Waste.TipLines(offer)
  local out = {}
  for _, e in ipairs(offer.entries or {}) do
    local lv = e.level and format(" (%d)", e.level) or ""
    local right = e.bid and format("%s (plan %s)", fmtMin(e.sec), fmtMin(e.xp * e.bid)) or (fmtK(e.rate * 3600) .. " XP/h")
    out[#out + 1] = { "|cffffffff" .. tostring(e.name) .. "|r|cff909090" .. lv .. "|r", "|cffff9900" .. right .. "|r" }
  end
  for k = #(offer.entries or {}) + 1, #(offer.ids or {}) do -- off-route ones that ride along with the log-cap offer
    out[#out + 1] = { "|cffffffff" .. tostring(offer.names and offer.names[k] or ("quest " .. tostring(offer.ids[k]))) .. "|r",
      "|cff909090off route|r" }
  end
  out[#out + 1] = { gap = true } -- #82
  out[#out + 1] = "|cff40ff80Click to review and drop|r"
  return out
end

-- #153: the locals the later parts use (each re-localizes them from Waste._)
Waste._.ROW_PITCH = ROW_PITCH
Waste._.PAGE_SIZE, Waste._.DOT, Waste._.dbGet, Waste._.questDB = PAGE_SIZE, DOT, dbGet, questDB
Waste._.baseXP, Waste._.dungeonZone, Waste._.listKey, Waste._.fmtK = baseXP, dungeonZone, listKey, fmtK
Waste._.fmtMin, Waste._.keepTable = fmtMin, keepTable
