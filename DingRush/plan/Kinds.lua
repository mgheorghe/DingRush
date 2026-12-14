-- Priced against played by kind of second (#265): a stay's priced seconds by kind set against the recorder's played
-- split, the feeders of the travel, objective and stage factors (Model.FACTORS, DingRushDB.kindLearn), and the
-- factors the re-time takes from them with Plan.K.learnKinds.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Plan = DR.Plan
local Kinds = {}
DR.PlanKinds = Kinds
Plan.Kinds = Kinds
local floor, max, min = math.floor, math.max, math.min
local pairs, ipairs, tonumber, type, format = pairs, ipairs, tonumber, type, string.format

Kinds.K = {
  MIN_SEC = 60,       -- s a kind needs, played and priced, in one followed stay before it teaches
  MIN_LEG = 20,       -- s a flight or a boat ride needs, played and priced
  MIN_STEP = 30,      -- s an objective step needs priced (tools/audit.py's step floor)
  CLAMP = 4,          -- one measurement moves a factor by this much at most either way (Model.FOLLOW.CLAMP)
  MOUNT_SHARE = 0.5,  -- a stay whose walking was mounted this share or more teaches travel_mount, else travel_foot
  DOCK_PCT = 10,      -- map % a boat ride's ends may lie from its link's docks
}
local K = Kinds.K

-- The rows of the audit, as a recording sees seconds: fight, travel (on foot, mounted, flights, boats), other (talk,
-- rest, loot, object use, waits, town), dead. The priced side maps the model's kinds onto them: a kill's and a grind's
-- seconds are their fight, their walk between mobs (travel) and their rest and loot (other); fixed is other.
Kinds.ROWS = { "fight", "travel", "other", "dead" }
Kinds.SUB = { "flight", "boat", "errand" }

local function n0(x) return tonumber(x) or 0 end

-- A stay record (the sy fields by name, as PlanPage.StayRecords and FeedStay read them) -> {[row] = {priced, played}},
-- with the sub-rows flight, boat and errand (errands: auction house, mail and bank, inside other; priced 0). priced is
-- nil for every row when the record has no priced part.
function Kinds.Split(r)
  local has = r.pt ~= nil and r.pk ~= nil
  local out = {}
  local function row(k, priced, played) out[k] = { priced = has and max(0, priced) or nil, played = played } end
  local pfi, pw = n0(r.pfi), n0(r.pw)
  row("fight", pfi, n0(r.fight))
  row("travel", n0(r.pt) + pw, n0(r.travel))
  row("other", n0(r.pk) + n0(r.pf) + n0(r.pg) - pfi - pw, n0(r.town) + n0(r.idle))
  row("dead", 0, n0(r.dead))
  row("flight", n0(r.pfl), n0(r.taxi))
  row("boat", n0(r.pbt), n0(r.boat))
  row("errand", 0, n0(r.errand))
  return out
end

-- Add one split into a total (as Split's).
function Kinds.Add(tot, s)
  tot = tot or {}
  for k, v in pairs(s) do
    local t = tot[k]
    if not t then t = { priced = nil, played = 0 }; tot[k] = t end
    t.played = t.played + n0(v.played)
    if v.priced then t.priced = (t.priced or 0) + v.priced end
  end
  return tot
end

---------------------------------------------------------------------------------------------------- the stores
local NAMES = { "travel_foot", "travel_mount", "travel_flight", "travel_boat", "obj_drop", "obj_object", "obj_escort",
  "stage" }
Kinds.NAMES = NAMES
function Kinds.Store()
  if type(DingRushDB) ~= "table" then return nil end
  if type(DingRushDB.kindLearn) ~= "table" then DingRushDB.kindLearn = {} end
  return DingRushDB.kindLearn
end

-- A factor's value now: Model.Shrink of its store with the factor's n0 (1 with nothing measured), and its n.
function Kinds.Factor(name)
  local M = DR.Model
  local S = type(DingRushDB) == "table" and type(DingRushDB.kindLearn) == "table" and DingRushDB.kindLearn or nil
  local e = S and S[name]
  local F = M and M.FACTORS and M.FACTORS[name]
  if not (M and type(e) == "table") then return 1, 0 end
  return M.Shrink(e.n, e.m, F and F.n0 or 3), tonumber(e.n) or 0
end

-- A marathon or gate play calls Hold: the store is emptied and Learn keeps nothing, so Plan.K.learnKinds
-- cannot move those hours (#408). Release puts learning back (the game never holds).
function Kinds.Hold()
  Kinds._held = true
  local S = type(DingRushDB) == "table" and DingRushDB.kindLearn
  if type(S) == "table" then for k in pairs(S) do S[k] = nil end end
end
function Kinds.Release()
  Kinds._held = nil
end

-- One measurement of a factor: played against priced, clamped to CLAMP either way. -> true when kept.
function Kinds.Learn(name, played, priced)
  if Kinds._held then return false end
  local M, S = DR.Model, Kinds.Store()
  played, priced = tonumber(played), tonumber(priced)
  if not (M and M.Learn and S and played and priced and played > 0 and priced > 0) then return false end
  if type(S[name]) ~= "table" then S[name] = { n = 0, m = 0 } end
  local kept = M.Learn(S[name], max(priced / K.CLAMP, min(priced * K.CLAMP, played)), priced)
  if kept then Kinds.last = { name = name, played = floor(played + 0.5), priced = floor(priced + 0.5) } end
  return kept
end

---------------------------------------------------------------------------------------------------- the feeders
local function followed(r)
  local F = DR.Model and DR.Model.FOLLOW
  local share = F and F.MIN_SHARE or 0.8
  return n0(r.secs) > 0 and n0(r.followed) >= share * n0(r.secs)
end

-- A stay ended (the recorder's sy, by name). A stay played on the plan (the followed share) with its priced part by kind
-- teaches the walking (travel_foot or travel_mount by the mounted share) and the stage factor (the part played against
-- its price). -> the names taught.
function Kinds.FeedStay(r)
  local out = {}
  if type(r) ~= "table" or not (tonumber(r.priced) and r.pt ~= nil) or not followed(r) then return out end
  local played = n0(r.travel) - n0(r.taxi) - n0(r.boat)
  local priced = n0(r.pt) + n0(r.pw) - n0(r.pfl) - n0(r.pbt)
  if played >= K.MIN_SEC and priced >= K.MIN_SEC then
    local name = n0(r.mount) >= K.MOUNT_SHARE * played and "travel_mount" or "travel_foot"
    if Kinds.Learn(name, played, priced) then out[#out + 1] = name end
  end
  local actual = DR.Model.FollowedStay(r.secs, r.priced, r.followed)
  if actual and n0(r.priced) >= K.MIN_SEC and Kinds.Learn("stage", actual, r.priced) then out[#out + 1] = "stage" end
  return out
end

-- The ride of the core's boat link whose docks lie at the leg's two ends (TRAVEL_DATA.links: id, mode, side, both,
-- wait, ride, a map, x, y, name, b map, x, y, name); nil when none does.
local function boatRide(start, stop)
  local D = DR.TRAVEL_DATA
  if not (type(D) == "table" and type(D.links) == "table" and type(start) == "table" and type(stop) == "table") then
    return nil
  end
  local best, bd
  local function d2(m, x, y, p)
    if tonumber(m) ~= tonumber(p.map) or not (tonumber(x) and tonumber(p.x)) then return nil end
    return (x - p.x) ^ 2 + (y - p.y) ^ 2
  end
  for _, l in ipairs(D.links) do
    local ride = tonumber(l[6])
    if ride and ride > 0 then
      for _, way in ipairs({ { 7, 11 }, { 11, 7 } }) do
        local a, b = way[1], way[2]
        local da, db = d2(l[a], l[a + 1], l[a + 2], start), d2(l[b], l[b + 1], l[b + 2], stop)
        if da and db and da <= K.DOCK_PCT ^ 2 and db <= K.DOCK_PCT ^ 2 and (not bd or da + db < bd) then
          best, bd = ride, da + db
        end
      end
    end
  end
  return best
end
Kinds.BoatRide = boatRide

-- The flight's priced seconds on the client's network (TravelTaxi.From) from the node boarded at to the one landed at.
local function flightSec(from, to)
  local T, D = DR.TravelTaxi, DR.TRAVEL_DATA
  if not (T and T.From and type(from) == "string" and type(to) == "string") then return nil end
  local side = UnitFactionGroup and DR.Plain and DR.Plain(UnitFactionGroup("player"))
  side = side == "Horde" and "H" or "A"
  local ok, res = pcall(T.From, D, side, from, nil)
  return ok and type(res) == "table" and tonumber(res[to]) or nil
end
Kinds.FlightSec = flightSec

-- A flight or boat leg ended (DR:Leg): it teaches travel_flight or travel_boat against its priced seconds. -> the name
-- taught, or nil.
function Kinds.FeedLeg(kind, from, to, secs, start, stop)
  secs = tonumber(secs)
  if not secs or secs < K.MIN_LEG then return nil end
  local name, priced
  if kind == "taxi" then name, priced = "travel_flight", flightSec(from, to)
  elseif kind == "boat" then name, priced = "travel_boat", boatRide(start, stop) end
  if not (priced and priced >= K.MIN_LEG) then return nil end
  return Kinds.Learn(name, secs, priced) and name or nil
end

-- A quest's objective kind for its factor: escort (an escort or event flag), object (an object to use or loot, an item
-- from an object), drop (an item mobs drop); nil for kills and the rest (the kill cycle learns those).
function Kinds.ObjKind(q)
  q = tonumber(q)
  if not q then return nil end
  local Dt = DR.Data
  local qf = Dt and Dt.World and Dt.World("qflags")
  local bits = type(qf) == "table" and type(qf.flags) == "table" and tonumber(qf.flags[q]) or nil
  if bits and (bits % 2 == 1 or floor(bits / 16) % 2 == 1) then return "obj_escort" end
  local QDB, IDB = DR.Data.Quests(), _G.ItemDB
  if not (type(QDB) == "table" and QDB.Get) then return nil end
  local ok, objs = pcall(QDB.Get, q, "objectives")
  if not (ok and type(objs) == "table") then return nil end
  if type(objs[2]) == "table" and next(objs[2]) ~= nil then return "obj_object" end
  local kind
  for _, e in ipairs(type(objs[3]) == "table" and objs[3] or NO_LIST) do
    local id = type(e) == "table" and tonumber(e[1])
    if id and type(IDB) == "table" and IDB.Get then
      local okO, o = pcall(IDB.Get, id, "objectDrops")
      if okO and type(o) == "table" and next(o) ~= nil then return "obj_object" end
      local okN, d = pcall(IDB.Get, id, "npcDrops")
      if okN and type(d) == "table" and next(d) ~= nil then kind = "obj_drop" end
    end
  end
  return kind
end

-- The play clock now: the plan's played seconds and what the next sync will add (the clock's own rule).
local function playClock()
  local p, rt = Plan.Get and Plan.Get(), Plan.rt
  if not p then return nil end
  local t = GetTime and GetTime() or 0
  local extra = (rt and rt.lastT and t > rt.lastT and t - rt.lastT <= 1800) and (t - rt.lastT) or 0
  return n0(p.played) + extra
end

-- The NOW step as the recommendation track sees it (every 2 s): an objective step (C<quest>) priced MIN_STEP or more
-- starts its watch; any other NOW ends it.
local watch
function Kinds.StepNow(key, sec)
  if watch and watch.key == key then return end
  watch = nil
  local q = type(key) == "string" and tonumber(key:match("^C(%d+)$"))
  sec = tonumber(sec)
  if not (q and sec and sec >= K.MIN_STEP) then return end
  local t0 = playClock()
  if t0 then watch = { key = key, q = q, sec = sec, t0 = t0 } end
end

-- A quest's objectives done (the recorder's qc): when it was NOW all along, its played seconds teach its kind.
-- -> the name taught, or nil.
function Kinds.StepDone(q)
  local w = watch
  if not (w and w.q == tonumber(q)) then return nil end
  watch = nil
  local kind = Kinds.ObjKind(q)
  local t1 = playClock()
  if not (kind and t1) then return nil end
  return Kinds.Learn(kind, t1 - w.t0, w.sec) and kind or nil
end
function Kinds.Watch() return watch end

-- The re-time (Plan.K.learnKinds): the factors it multiplies the plan's kinds by: travel (the walking factor of your mode
-- at level L), fixed (objective kinds pooled). Off, or nothing measured: nil. The stage factor is the pace's job (Plan.Pace).
function Kinds.RetimeFactors(level)
  if not (Plan.K and Plan.K.learnKinds) then return nil end
  local M = DR.Model
  local S = type(DingRushDB) == "table" and type(DingRushDB.kindLearn) == "table" and DingRushDB.kindLearn or nil
  if not (M and S) then return nil end
  local mt = (tonumber(level) or 1) >= ((DR.PlanSearch and DR.PlanSearch.K.mountLevel) or 40)
  local travel = Kinds.Factor(mt and "travel_mount" or "travel_foot")
  local n, sm = 0, 0
  for _, k in ipairs({ "obj_drop", "obj_object", "obj_escort" }) do
    local e = S[k]
    if type(e) == "table" and n0(e.n) > 0 then n, sm = n + n0(e.n), sm + n0(e.n) * n0(e.m) end
  end
  local fixed = n > 0 and M.Shrink(n, sm / n, 3) or 1
  if travel == 1 and fixed == 1 then return nil end
  return { travel = travel, fixed = fixed }
end

---------------------------------------------------------------------------------------------------- the lines
local function hm(sec)
  sec = floor(n0(sec) + 0.5)
  if sec < 60 then return format("%ds", sec) end
  local m = floor(sec / 60 + 0.5)
  if m < 60 then return format("%dm", m) end
  return format("%dh%02d", floor(m / 60), m % 60)
end
Kinds.HM = hm

-- One split as a line: "fight 12m/15m · travel 8m/11m · other 20m/22m · dead 0/1m" (priced/played), the sub-rows
-- after it when they have seconds.
function Kinds.Line(s, dot)
  dot = dot or " · "
  local bits = {}
  for _, k in ipairs(Kinds.ROWS) do
    local v = s[k]
    if v then bits[#bits + 1] = format("%s %s/%s", k, v.priced and hm(v.priced) or "-", hm(v.played)) end
  end
  for _, k in ipairs(Kinds.SUB) do
    local v = s[k]
    if v and (n0(v.priced) >= 30 or n0(v.played) >= 30) then
      bits[#bits + 1] = format("%s %s/%s", k, v.priced and hm(v.priced) or "-", hm(v.played))
    end
  end
  return table.concat(bits, dot)
end

-- The learned factors as one line: "travel_foot x1.12 (4) ..." (only those measured).
function Kinds.FactorLine()
  local bits = {}
  for _, k in ipairs(NAMES) do
    local f, n = Kinds.Factor(k)
    if n > 0 then bits[#bits + 1] = format("%s x%.2f (%d)", k, f, n) end
  end
  if #bits == 0 then return "learned by kind: nothing measured yet" end
  return "learned by kind: " .. table.concat(bits, ", ")
end

return Kinds
