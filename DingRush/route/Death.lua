-- DingRush death flow (#135): while you are dead or a ghost the route waits and the window's first step is the way
-- back to life: release, then the cheaper of the corpse run and the spirit healer (Next / Skip swap the two).
-- Every death API is pcall'd and read through DR.Plain: on Forever they may be missing or secret.

local _, DR = ...

local Death = {}
DR.Death = Death

local floor, max, min, abs, format = math.floor, math.max, math.min, math.abs, string.format
local tonumber, type, pairs, ipairs, tostring = tonumber, type, pairs, ipairs, tostring

Death.SICK_SPELL = 15007    -- Resurrection Sickness
-- #261: registered as DeathK (the walk's speed on foot is Nav.CoreK.RUN_SPEED, one entry).
-- #295: GY_FROM death spots a graveyard serves; CORPSE_KEEP is how old a corpse with no position read may be.
Death.K = {
  GHOST_SPEED = 7,  -- yd/s until a ghost run is measured
  WISP_MIN = 10,  -- yd/s: a ghost this fast is a night elf's wisp (+75%; 12.37 measured)
  PATH = DR.Model.K.PATH,  -- path factor over the straight line, when the router has no model
  HEALER_SEC = 6,  -- talk to the spirit healer and accept
  CORPSE_SEC = 3,  -- accept the resurrect at the corpse
  CORPSE_YD = 39,  -- the resurrect dialog comes up this close to the corpse
  HEALER_YD = 12,  -- at the spirit healer
  DUR_LOSS = 0.25,  -- the spirit healer's extra durability loss
  MOVED_YD = 250,  -- alive this far from the corpse: the revive moved you (re-plan)
  KEEP_SEC = 5,  -- the shown choice changes only when the other is this much cheaper
  GY_MERGE_YD = 40,  -- release spots this close are one graveyard
  GY_MAX = 30,  -- graveyards kept per map
  REL_WAIT = 10,  -- new #133: a ghost that has not jumped in this many s was released where it stands
  GY_FROM = 12,  -- #295: death spots kept per graveyard (the places it serves)
  CORPSE_KEEP = 60,  -- #295: an unread position at a death keeps a corpse only this many s old
}

-- Learned, account-wide (DingRushDB.death): graveyards per map, the ghost run speed per race, resurrection sickness and the
-- repair copper per level. Per character (DingRushLog.death): the corpse and release spots, so a /reload as a ghost keeps them.
local function db()
  if type(DingRushDB) ~= "table" then return nil end
  local d = DingRushDB.death
  if type(d) ~= "table" then d = {}; DingRushDB.death = d end
  -- new #133: graveyards learned before gyv 2 are death spots (the ghost was read before the client moved it), so
  -- they are dropped once; sick and repair stay.
  if d.gyv ~= 2 then d.gy = {}; d.gyv = 2 end
  d.gy = type(d.gy) == "table" and d.gy or {}
  d.sick = type(d.sick) == "table" and d.sick or {}
  d.repair = type(d.repair) == "table" and d.repair or {}
  d.ghost = type(d.ghost) == "table" and d.ghost or {}
  -- #142: the old account-wide ghostSpeed: a wisp's goes to the night elf, a plain ghost's stands for the others
  local old = tonumber(d.ghostSpeed)
  if old then
    local k = old >= Death.K.WISP_MIN and "NightElf" or "any"
    d.ghost[k] = d.ghost[k] or old
  end
  d.ghostSpeed = nil
  return d
end
local function mine()
  if type(DingRushLog) ~= "table" then return {} end
  local d = DingRushLog.death
  if type(d) ~= "table" then d = {}; DingRushLog.death = d end
  return d
end
Death.DB, Death.Mine = db, mine

-- (differs on purpose: a string is not a number here, nil)
local function num(v) v = DR.Plain(v); return type(v) == "number" and v or nil end
local function spot(map, x, y)
  map, x, y = num(map), num(x), num(y)
  if not (map and x and y) or (x == 0 and y == 0) then return nil end
  return { map = map, x = x, y = y }
end

-- f("player") as a plain value (pcall + DR.Plain); known = false when it threw, is missing or was secret.
local function read(f)
  if type(f) ~= "function" then return nil, false end
  local ok, v = pcall(f, "player")
  if not ok then return nil, false end
  if v ~= nil and DR.Plain(v) == nil then return nil, false end
  return v, true
end

-- nil (alive), "dead" (not released) or "ghost". An unreadable answer keeps the last one.
function Death:State()
  local fd = read(UnitIsFeignDeath)
  if fd then self.state = nil return nil end
  local ghost, kg = read(UnitIsGhost)
  local dead, kd = read(UnitIsDead)
  local any, ka = read(UnitIsDeadOrGhost)
  if not (kg or kd or ka) then return self.state end
  local st
  if ghost then st = "ghost"
  elseif dead then st = "dead"
  elseif any then st = (kd and not kg) and "ghost" or "dead" -- the combined flag alone: ghost only when dead reads false
  end
  self.state = st
  return st
end

function Death:Active() return self:State() ~= nil end

-- The corpse: C_DeathInfo.GetCorpseMapPosition on your map, else the spot where you died.
function Death:Corpse()
  local map = DR.Pos()
  local D = _G.C_DeathInfo
  if map and type(D) == "table" and type(D.GetCorpseMapPosition) == "function" then
    local ok, x, y = pcall(function()
      local v = D.GetCorpseMapPosition(map)
      if v == nil or DR.Plain(v) == nil then return nil end
      local a, b = v.x, v.y
      if a == nil and v.GetXY then a, b = v:GetXY() end
      return DR.Plain(a), DR.Plain(b)
    end)
    local c = ok and spot(map, type(x) == "number" and x * 100 or nil, type(y) == "number" and y * 100 or nil)
    if c then return c end
  end
  local c = mine().corpse
  return type(c) == "table" and spot(c.map, c.x, c.y) or nil
end

-- Seconds before you may resurrect at the corpse (GetCorpseRecoveryDelay), 0 when unknown.
function Death.RecoveryDelay()
  return max(0, DR.Num(_G.GetCorpseRecoveryDelay) or 0)
end

---------------------------------------------------------------------------
-- Graveyards
---------------------------------------------------------------------------
local function yd(a, b)
  if not (a and b) then return nil end
  local N = DR.Nav
  local d = N and N.PointDistance and N.PointDistance(a, b)
  if d then return d end
  if a.map == b.map then -- no world positions: a map percent is about 10 yd on a zone map
    local dx, dy = (a.x - b.x) * 10, (a.y - b.y) * 10
    return math.sqrt(dx * dx + dy * dy)
  end
  return nil
end
Death.Yards = yd

-- #295: the corpse spot c is one this graveyard serves (g.from, the last K.GY_FROM on its map).
local function served(g, c, map)
  if not (c and c.map == map and tonumber(c.x) and tonumber(c.y)) then return end
  local from = type(g.from) == "table" and g.from or {}
  g.from = from
  if #from >= Death.K.GY_FROM then table.remove(from, 1) end
  from[#from + 1] = { x = floor(c.x * 10 + 0.5) / 10, y = floor(c.y * 10 + 0.5) / 10 }
end

-- Learn a graveyard where a released ghost appeared (corpse: where you died, kept as a spot it serves).
function Death:LearnGraveyard(p, corpse)
  local d = db()
  if not (d and p) then return end
  local C = DR.Replan and DR.Replan.COST
  if C and C.DeathMemoReset then C.DeathMemoReset() end -- (#295: the death prices by place change)
  local list = d.gy[p.map]
  if type(list) ~= "table" then list = {}; d.gy[p.map] = list end
  for _, g in ipairs(list) do
    local dd = yd(g.map and g or { map = p.map, x = g.x, y = g.y }, p)
    if dd and dd <= Death.K.GY_MERGE_YD then
      g.n = (tonumber(g.n) or 1) + 1
      served(g, corpse, p.map)
      return g
    end
  end
  if #list >= Death.K.GY_MAX then table.remove(list, 1) end
  local g = { x = floor(p.x * 10 + 0.5) / 10, y = floor(p.y * 10 + 0.5) / 10, n = 1 }
  served(g, corpse, p.map)
  list[#list + 1] = g
  return g
end

-- #295: the learned graveyard that serves p: the one nearest p by itself or by a death it took the ghost of (one within
-- r yd counts): the game sends a ghost by zone, not to the nearest graveyard. -> {map, x, y} or nil
function Death:ServedGraveyard(p, r)
  local d = db()
  local list = d and p and p.map and d.gy[p.map]
  if type(list) ~= "table" then return nil end
  local best, bd
  for _, g in ipairs(list) do
    local dd = yd({ map = p.map, x = tonumber(g.x), y = tonumber(g.y) }, p)
    for _, c in ipairs(type(g.from) == "table" and g.from or {}) do
      local dc = yd({ map = p.map, x = tonumber(c.x), y = tonumber(c.y) }, p)
      if dc and dc <= (r or 0) and (not dd or dc < dd) then dd = dc end
    end
    if dd and (not bd or dd < bd) then best, bd = g, dd end
  end
  return best and { map = p.map, x = tonumber(best.x), y = tonumber(best.y) } or nil
end

-- The learned graveyard nearest to p (on its map), or nil.
function Death:NearestGraveyard(p)
  local d = db()
  local list = d and p and d.gy[p.map]
  if type(list) ~= "table" then return nil end
  local best, bd
  for _, g in ipairs(list) do
    local q = { map = p.map, x = tonumber(g.x), y = tonumber(g.y) }
    local dd = q.x and q.y and yd(q, p)
    if dd and (not bd or dd < bd) then best, bd = q, dd end
  end
  return best
end

-- new #133: where the client says you released (C_DeathInfo.GetDeathReleasePosition(map)), through pcall + DR.Plain;
-- nil on a client without it or with a secret answer.
local function apiRelease(map)
  local D = _G.C_DeathInfo
  if not (map and type(D) == "table" and type(D.GetDeathReleasePosition) == "function") then return nil end
  local ok, x, y = pcall(function()
    local v = D.GetDeathReleasePosition(map)
    if v == nil or DR.Plain(v) == nil then return nil end
    local a, b = v.x, v.y
    if a == nil and v.GetXY then a, b = v:GetXY() end
    return DR.Plain(a), DR.Plain(b)
  end)
  return ok and spot(map, type(x) == "number" and x * 100 or nil, type(y) == "number" and y * 100 or nil) or nil
end

-- The spirit healer: where you released (you appear next to it), else where the client says the release is, else the
-- learned graveyard nearest to the corpse, else the data plugin's static graveyard on its map and side (new #133).
function Death:Healer(corpse)
  local r = mine().release
  if type(r) == "table" then
    local p = spot(r.map, r.x, r.y)
    if p then return p end
  end
  local map = (corpse and corpse.map) or (DR.Pos())
  local a = apiRelease(map)
  if a then return a end
  if not corpse then return nil end
  local g = self:NearestGraveyard(corpse)
  if g then return g end
  local M = DR.Moves
  local ok, st = pcall(function() return M and M.Graveyard and M.Graveyard(corpse) end)
  return ok and st or nil
end

-- Resurrection sickness in seconds at a level, and whether it was measured here.
function Death.SickSec(level)
  local L = tonumber(level) or 1
  local d = db()
  local m = d and tonumber(d.sick[L])
  if m then return m, true end
  if L <= 10 then return 0, false end
  if L < 20 then return (L - 10) * 60, false end
  return 600, false
end

-- Copper to repair the spirit healer's 25%: learned copper per full repair at this level (or the
-- nearest level learned, scaled by level squared), else 4 x level^2 copper a full set.
function Death.RepairCopper(level)
  local L = tonumber(level) or 1
  local d = db()
  local full = d and tonumber(d.repair[L])
  if not full and d then
    local bestL
    for lk, v in pairs(d.repair) do
      local l = tonumber(lk)
      if l and tonumber(v) and (not bestL or abs(l - L) < abs(bestL - L)) then bestL = l end
    end
    if bestL then full = tonumber(d.repair[bestL]) * (L * L) / (bestL * bestL) end
  end
  full = full or 4 * L * L
  return floor(full * Death.K.DUR_LOSS + 0.5)
end

-- A repair at a merchant (Nav:SellAndRepair): cost in copper and the average durability before it.
function Death:NoteRepair(cost, avgDur, level)
  cost, avgDur, level = tonumber(cost), tonumber(avgDur), tonumber(level)
  local d = db()
  if not (d and cost and avgDur and level and cost > 0 and avgDur < 0.95) then return end
  local full = cost / (1 - avgDur)
  local old = tonumber(d.repair[level])
  d.repair[level] = floor((old and (old * 0.5 + full * 0.5) or full) + 0.5)
end

-- The player's race file name ("NightElf"), nil when unreadable.
local function raceKey()
  if not UnitRace then return nil end
  local ok, _, r = pcall(UnitRace, "player")
  r = ok and DR.Plain(r) or nil
  return type(r) == "string" and r ~= "" and r or nil
end

-- The ghost run speed for your race; else the shared old value (not for a wisp); else the default.
function Death.GhostSpeed()
  local d = db()
  local g = d and d.ghost
  local r = raceKey()
  local v = g and r and tonumber(g[r])
  if not v and g and r ~= "NightElf" then v = tonumber(g.any) end
  return (v and v > 1) and v or Death.K.GHOST_SPEED
end

local function model(k, fallback)
  local R = DR.Router
  local ok, v = pcall(function() return R and R.Model and R:Model(k) end)
  v = ok and tonumber(v) or nil
  return (v and v > 0) and v or fallback
end

-- Seconds alive from a to b (the router's travel model; straight line x path / run speed).
local function aliveSec(a, b)
  if not (a and b) then return 0 end
  local R = DR.Router
  if R and R.TravelSec then
    local ok, v = pcall(R.TravelSec, R, a, b)
    if ok and tonumber(v) then return tonumber(v) end
  end
  local d = yd(a, b)
  return d and d * Death.K.PATH / DR.Nav.CoreK.RUN_SPEED or 300
end

local function copperPerSec(level)
  return (DR.Plan.CopperPerSec(level, "buys")) -- #262: the plan's price of gold with goldBuys; off: 1 / mu (Value.lua)
end

-- Both options priced. ctx: here (nil = at the graveyard), corpse, healer, next, level, delay (corpse recovery s). corpse: ghost
-- run, recovery delay, then alive on. healer: walk and talk, then alive from the graveyard; sickness costs only what that run
-- doesn't cover, plus the 25% repair in gold. Returns { corpse = {sec, ...}, healer = {sec, ...} or nil, best, diff = s }.
function Death.Price(ctx)
  local L = tonumber(ctx.level) or 1
  local path = model("pathFactor", Death.K.PATH)
  local gs = Death.GhostSpeed()
  local here = ctx.here or ctx.healer
  local out = {}
  local c = ctx.corpse
  if c then
    local d = here and yd(here, c)
    local run = d and d * path / gs or 0
    local delay = max(0, tonumber(ctx.delay) or 0)
    local wait = max(0, delay - run) -- the recovery delay runs while you run
    local after = aliveSec(c, ctx.next)
    out.corpse = { yd = d, run = run, wait = wait, after = after, sec = run + wait + Death.K.CORPSE_SEC + after }
  end
  local h = ctx.healer
  if h then
    local d = here and yd(here, h) or 0
    local walk = (d or 0) * path / gs
    local after = aliveSec(h, ctx.next)
    local sick, measured = Death.SickSec(L)
    local sickCost = max(0, sick - after) -- travel while sick costs nothing extra
    local copper = Death.RepairCopper(L)
    local repairSec = copper / copperPerSec(L)
    out.healer = { yd = d, walk = walk, after = after, sick = sick, measured = measured, sickCost = sickCost,
      copper = copper, repairSec = repairSec, sec = walk + Death.K.HEALER_SEC + after + sickCost + repairSec }
  end
  if out.corpse and out.healer then
    out.best = out.healer.sec < out.corpse.sec and "healer" or "corpse"
    out.diff = abs(out.healer.sec - out.corpse.sec)
  elseif out.corpse then out.best = "corpse"
  elseif out.healer then out.best = "healer" end
  return out
end

---------------------------------------------------------------------------
-- Texts (pure: the tests read them)
---------------------------------------------------------------------------
function Death.FmtSec(s)
  s = max(0, floor((tonumber(s) or 0) + 0.5))
  if s < 90 then return s .. " s" end
  if s < 3600 then return floor(s / 60 + 0.5) .. " min" end
  return format("%dh%02d", floor(s / 3600), floor(s % 3600 / 60))
end
local fmt = Death.FmtSec

function Death.Money(c)
  c = floor(tonumber(c) or 0)
  local N = DR.Nav
  if N and N.FmtMoney then
    local ok, t = pcall(N.FmtMoney, c)
    if ok and type(t) == "string" then return t end
  end
  if c >= 10000 then return format("%dg %ds", floor(c / 10000), floor(c % 10000 / 100)) end
  if c >= 100 then return format("%ds %dc", floor(c / 100), c % 100) end
  return c .. "c"
end

-- What the spirit healer costs, short: "no sickness below level 11, 25% durability (~12c)".
function Death.HealerCost(h, level)
  local sick
  if h.sick <= 0 then
    sick = (tonumber(level) or 1) <= 10 and "no sickness below level 11" or "no sickness"
  else
    sick = fmt(h.sick) .. " sickness"
  end
  return format("%s, 25%% durability (~%s)", sick, Death.Money(h.copper))
end

function Death.CorpseTitle(c, delay)
  if c.yd and c.yd <= Death.K.CORPSE_YD then
    if (tonumber(delay) or 0) > 0 then return "Resurrect at your corpse in " .. fmt(delay) end
    return "Resurrect at your corpse"
  end
  return format("Run to your corpse (%s yd, ~%s)", c.yd and tostring(floor(c.yd + 0.5)) or "?", fmt(c.run))
end

function Death.HealerTitle(h)
  if h.yd and h.yd > Death.K.HEALER_YD then
    return format("Resurrect at the spirit healer (%d yd)", floor(h.yd + 0.5))
  end
  return "Resurrect at the spirit healer"
end

-- The window's rows while dead: { state, title, what, next, tip, tips, map, x, y, choice, price }.
-- choice: the option shown first ("corpse" / "healer"); the other is on the next row.
function Death.Texts(st, price, choice, level, delay, stepTitle)
  local c, h = price.corpse, price.healer
  local t = { state = st, price = price, choice = choice }
  local other = choice == "corpse" and "healer" or "corpse"
  local diff = (c and h) and (price[other].sec - price[choice].sec) or nil
  local function vs(d)
    if not d then return "" end
    if d >= 0 then return "+" .. fmt(d) end
    return "-" .. fmt(-d)
  end
  local corpseWhy = c and format("no sickness, no extra durability loss; back on the route in ~%s", fmt(c.sec)) or nil
  local healerWhy = h and format("%s; back on the route in ~%s", Death.HealerCost(h, level), fmt(h.sec)) or nil
  if st == "dead" then
    t.title = "Release spirit"
    if c and h then
      local first = choice == "corpse" and "run back to your corpse" or "resurrect at the spirit healer"
      t.what = format("Then %s (~%s)", first, fmt(price[choice].sec))
      t.next = choice == "corpse" and format("or the spirit healer: %s (%s)", vs(diff), Death.HealerCost(h, level))
        or format("or the corpse run: %s", vs(diff))
    else
      t.what = "Then the corpse run or the spirit healer, whichever is quicker"
      t.next = (tonumber(level) or 1) <= 10 and "No resurrection sickness below level 11" or ""
    end
  else
    local first = choice == "corpse" and c or h
    if choice == "corpse" then
      t.title = Death.CorpseTitle(c, delay)
      t.what = corpseWhy
    else
      t.title = Death.HealerTitle(h)
      t.what = healerWhy
    end
    if c and h then
      t.next = choice == "corpse" and format("or Resurrect at the spirit healer: %s (%s)", vs(diff), Death.HealerCost(h, level))
        or format("or Run to your corpse: %s", vs(diff))
    else
      t.next = ""
    end
    t.first = first
  end
  t.tip = "Route paused" .. (stepTitle and stepTitle ~= "" and (": " .. stepTitle .. " once you're alive") or " until you're alive")
  local tips = { { title = "Back to life" } }
  if c then
    tips[#tips + 1] = format("Corpse run: ~%s (%s yd as a ghost, ~%s%s, then ~%s to the route)", fmt(c.sec),
      c.yd and tostring(floor(c.yd + 0.5)) or "?", fmt(c.run), c.wait > 0 and (", wait " .. fmt(c.wait)) or "", fmt(c.after))
  end
  if h then
    tips[#tips + 1] = format("Spirit healer: ~%s (%s; the sickness costs ~%s after ~%s of travel; the repair ~%s of your time)",
      fmt(h.sec), Death.HealerCost(h, level), fmt(h.sickCost), fmt(h.after), fmt(h.repairSec))
    tips[#tips + 1] = h.measured and format("Resurrection sickness at level %d: %s (measured here)", tonumber(level) or 0, fmt(h.sick))
      or "Resurrection sickness: none to level 10, then 1 min a level over 10, 10 min from level 20 (Classic; measured here once you take it)"
  end
  if c and h then tips[#tips + 1] = "Next / Skip: show the other one first" end
  t.tips = tips
  return t
end

-- Where the route goes next: the current step's spot.
local function routeNext()
  local N = DR.Nav
  local s = N and N.Current and N:Current()
  if type(s) == "table" and N.HasPos and N.HasPos(s) then return { map = s.map, x = s.x, y = s.y, hub = s.hub }, s end
  return nil, s
end

-- (differs on purpose: asks the navigator, so a test double of Nav.MyLevel counts)
local function myLevel()
  local N = DR.Nav
  if N and N.MyLevel then return N.MyLevel() end
  return num(UnitLevel and UnitLevel("player")) or 1
end

-- Death:Info(): the state, priced, with the choice kept (hysteresis) and swapped by hand; nil alive.
function Death:Info()
  local st = self:State()
  if not st then return nil end
  local corpse = self:Corpse()
  local healer = self:Healer(corpse)
  local here = nil
  if st == "ghost" then here = spot(DR.Pos()) end
  local nxt, s = routeNext()
  local L = myLevel()
  local delay = Death.RecoveryDelay()
  local price = Death.Price({ here = here, corpse = corpse, healer = healer, next = nxt, level = L, delay = delay })
  local choice = price.best
  if price.corpse and price.healer then
    -- self.choice: the priced pick, kept until the other is KEEP_SEC cheaper; Next / Skip swap the shown one
    local prev = self.choice
    if prev and prev ~= choice and price[prev].sec - price[choice].sec < Death.K.KEEP_SEC then choice = prev end
    self.choice = choice
    if self.swapped then choice = choice == "corpse" and "healer" or "corpse" end
  end
  return { state = st, price = price, choice = choice, corpse = corpse, healer = healer, level = L, delay = delay, step = s }
end

-- The step window's rows (UI.BuildRows), nil while alive.
function Death:Rows(Nav)
  local info = self:Info()
  if not info then return nil end
  local stepTitle
  local U = DR.UI
  if info.step and Nav and Nav.StepTitle then
    local ok, ty, what = pcall(Nav.StepTitle, Nav, info.step)
    if ok and ty then
      local lbl = (U and U.TYPE_LABEL and U.TYPE_LABEL[ty]) or ty
      stepTitle = format("%s %s", tostring(lbl), tostring(what or ""))
    end
  end
  local price = info.price
  if not (price.corpse or price.healer) then
    -- nothing to price (no corpse spot yet): say what to do
    local t = { state = info.state, title = info.state == "dead" and "Release spirit" or "Run to your corpse",
      what = info.state == "dead" and "Then the corpse run or the spirit healer, whichever is quicker"
        or "Follow the arrow on the minimap to your body", next = "",
      tip = "Route paused until you're alive", tips = { { title = "Back to life" } } }
    return t
  end
  local t = Death.Texts(info.state, price, info.choice, info.level, info.delay, stepTitle)
  if info.state == "ghost" then
    local p = info.choice == "corpse" and info.corpse or info.healer
    if p then t.map, t.x, t.y = p.map, p.x, p.y end
  end
  return t
end

-- The arrow's target while a ghost (Nav:BaseArrowTarget): the corpse or the spirit healer.
-- Returns target, true while dead (true alone: dead, nowhere to point); nil alive.
function Death:ArrowTarget()
  local info = self:Info()
  if not info then return nil, false end
  if info.state ~= "ghost" then return nil, true end
  local corpse = info.choice == "corpse"
  local p = corpse and info.corpse or info.healer
  if not p then return nil, true end
  local title = corpse and "Your corpse" or "Spirit healer"
  return { map = p.map, x = p.x, y = p.y, title = title, live = true, kind = "death",
    head = title, wkey = corpse and "death:corpse" or "death:healer" }, true
end

-- Next / Skip while dead: show the other option first.
function Death:Swap()
  if not self:Active() then return false end
  self.swapped = not self.swapped
  local info = self:Info()
  if info and DR.Print then
    DR.Print(info.choice == "corpse" and "death: the corpse run first" or "death: the spirit healer first")
  end
  local N = DR.Nav
  if N and N.UpdateArrow then N:UpdateArrow(true) end
  if DR.UI and DR.UI.Refresh then DR.UI:Refresh() end
  return true
end

---------------------------------------------------------------------------
-- Transitions
---------------------------------------------------------------------------
function Death:OnDead()
  local m = mine()
  local c = spot(DR.Pos())
  local old = m.corpse
  if not c and type(old) == "table" and time and time() - (tonumber(old.t) or 0) > Death.K.CORPSE_KEEP then old = nil end
  m.corpse = c and { map = c.map, x = c.x, y = c.y, t = time and time() or 0 } or old -- (#295: not an old death's)
  m.release, m.level = nil, myLevel()
  self.swapped, self.choice, self.spiritAt, self.rel = nil, nil, nil, nil
  self.state = "dead"
  self.last = "dead"
end

-- new #133: the release spot, once it is known: kept for the healer, learned as a graveyard.
function Death:SetRelease(p, unsure)
  if not p then return end
  mine().release = { map = p.map, x = p.x, y = p.y }
  self:LearnGraveyard(p, not unsure and mine().corpse or nil) -- (#295: a release never seen to jump serves no spot)
  self.rel = nil
end

-- The ghost state shows before the client has moved the ghost to the graveyard, so the position is still the body's. A ghost far
-- from the corpse is at the graveyard; one at the corpse waits for the jump (Death:Tick) or REL_WAIT s. A new map counts only
-- at an unknown distance or past GY_MERGE_YD.
local function jumped(a, b)
  local d = yd(a, b)
  if d then return d > Death.K.GY_MERGE_YD end
  return a.map ~= b.map
end
function Death:OnGhost()
  local m = mine()
  local p = spot(DR.Pos())
  self.state = "ghost"
  self.last = "ghost"
  local a = apiRelease(p and p.map or (DR.Pos()))
  if a then self:SetRelease(a) return end
  local c = type(m.corpse) == "table" and spot(m.corpse.map, m.corpse.x, m.corpse.y) or nil
  if p and c and jumped(p, c) then self:SetRelease(p) return end
  self.rel = { t = GetTime(), p = p, last = p }
end

-- Once a second while the release is pending: a jump (see jumped) between two samples is the
-- teleport to the graveyard; the first position after an unreadable one; at REL_WAIT the spot read at the release.
function Death:RelTick()
  local r = self.rel
  if not r then return end
  local cur = spot(DR.Pos())
  if cur then
    if not r.p then self:SetRelease(cur) return end
    if jumped(r.last or r.p, cur) then self:SetRelease(cur) return end
    r.last = cur
  end
  if GetTime() - r.t >= Death.K.REL_WAIT then
    if r.p then self:SetRelease(r.p, true) elseif cur then self:SetRelease(cur, true) else self.rel = nil end
  end
end

-- Alive again: resume, or re-plan when the revive left you far from the corpse.
function Death:OnAlive()
  local m = mine()
  local here = spot(DR.Pos())
  local c = type(m.corpse) == "table" and spot(m.corpse.map, m.corpse.x, m.corpse.y) or nil
  local d = here and c and yd(here, c)
  local spirit = self.spiritAt and GetTime() - self.spiritAt < 120
  local moved = (d == nil and here ~= nil and c ~= nil) or (d and d > Death.K.MOVED_YD) or false
  self.lastRevive = { moved = moved, spirit = spirit and true or false, yd = d }
  if spirit then
    local L = tonumber(m.level) or myLevel()
    C_Timer.After(1, DR.Safe("death sickness", function() Death:MeasureSick(L) end))
  end
  m.corpse, m.release = nil, nil
  self.state, self.last, self.swapped, self.choice, self.spiritAt, self.rel = nil, nil, nil, nil, nil, nil
  local RP = DR.Replan
  if moved then
    -- #129: the live router plans again from where you stand now (on a planner seed: it compares again)
    if RP and RP.LiveWant then
      RP.diverge = nil
      local why = spirit and "the spirit healer moved you" or "you came back far from your corpse"
      local ok, err = pcall(RP.LiveWant, RP, why)
      if not ok then DR:Error("death live plan", err) end
    end
  elseif RP and RP.diverge == "after a death" then
    RP.diverge = nil -- back where you died: the route goes on as it was
  end
  local N = DR.Nav
  if N then
    if N.SoonCheck then N:SoonCheck(1) end
    if N.UpdateArrow then N:UpdateArrow(true) end
  end
end

-- Resurrection sickness on you a moment after the spirit healer: its duration for this level.
function Death:MeasureSick(level)
  local d = db()
  if not (d and level) then return end
  local A = _G.C_UnitAuras
  local dur
  local ok = pcall(function()
    local a = A and A.GetPlayerAuraBySpellID and A.GetPlayerAuraBySpellID(Death.SICK_SPELL)
    if a and DR.Plain(a) ~= nil then dur = num(a.duration) end
  end)
  if not ok then return end
  if dur and dur > 0 then d.sick[level] = floor(dur + 0.5)
  elseif A and A.GetPlayerAuraBySpellID then d.sick[level] = 0 end
end

-- Once a second: catches what the events miss (a /reload as a ghost), measures the ghost's speed.
function Death:Tick()
  local st = self:State()
  local last = self.last
  if st == "dead" and last == nil then self:OnDead()
  elseif st == "ghost" and last ~= "ghost" then
    -- released since the last tick, or (last nil) reloaded as a ghost: the saved release spot stands
    if last == nil then self.last = "ghost" else self:OnGhost() end
  elseif st == nil and last ~= nil then self:OnAlive() end
  if st == "ghost" then
    self:RelTick()
    local sp = DR.Speed()
    local N = DR.Nav
    local taxi = N and N.Flag and N.Flag(UnitOnTaxi)
    if sp and sp > 1 and sp < 30 and not taxi then
      local d, r = db(), raceKey()
      if d and r then d.ghost[r] = floor(((tonumber(d.ghost[r]) or sp) * 0.8 + sp * 0.2) * 100 + 0.5) / 100 end
    end
  end
end

DR:On("PLAYER_DEAD", function() Death:OnDead() end)
DR:On("PLAYER_ALIVE", function()
  -- PLAYER_ALIVE: released (now a ghost) or resurrected straight from dead
  local st = Death:State()
  -- (#143: a ghost only after a death this session; on login as a ghost the tick keeps the saved release spot)
  if st == "ghost" then
    if Death.last == "dead" then Death:OnGhost() end
  elseif st == nil and Death.last ~= nil then Death:OnAlive() end
end)
DR:On("PLAYER_UNGHOST", function()
  if Death:State() == nil and Death.last ~= nil then Death:OnAlive() end
end)
DR:On("CONFIRM_XP_LOSS", function() Death.spiritAt = GetTime() end) -- the spirit healer's dialog
DR:On("PLAYER_LOGIN", function()
  C_Timer.NewTicker(1, DR.Safe("death tick", function() Death:Tick() end))
end)
