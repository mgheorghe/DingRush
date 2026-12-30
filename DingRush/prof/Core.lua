-- Craft, part 1/8 (#153): the crafting advisor (#41), the next concrete action for each profession row (craft,
-- pattern, train, gather, noscan). The pick is the lowest expected cost per skill point (Score.lua). This part:
-- the constants, the helpers, the memos and the jobs (new #108).

local _, DR = ...

local Craft = {}
DR.Craft = Craft

local floor, ceil, min, max, huge, sqrt = math.floor, math.ceil, math.min, math.max, math.huge, math.sqrt
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tsort = table.sort

local DOT = " \194\183 "         -- " · "
local TIMES = "\195\151"         -- "×" (Latin-1, in the game font; the arrow glyph is not)
local SCAN_DELAY = 0.8
local K = {
  AH_CUT = 0.05,
  EFFORT = 10,  -- copper per craft: a craft's time, so a free green doesn't beat an orange
  STICKY = 0.1,  -- keep the current recipe while it's within 10% of the best
  SHOP_SEC = 60,  -- a shopping trip for mats the bags don't hold
  FAR_SEC = 1800,  -- a source with no known spot, or far off the route: 30 min
  SOON_YD = 800,  -- a recipe source this close counts as "soon" for the bag marks
  SOON_DETOUR = 180,  -- s: ... or this small a detour from the route ...
  SOON_ROUTE_SEC = 900,  -- ... reached within 15 planned minutes (also the route's own stop)
  SOON_QUESTS = 10,  -- the route's own stop: at most this many quests ahead
  NEAR_BUY_YD = 60,  -- "Buy Recipe: X here · cook ×N with what you carry"
  GATHER_PER_POINT = 1.25,  -- nodes per skill point (orange and yellow nodes, a few misses)
  GEAR_TIE = 0.05,  -- a recipe that fills an empty or weak gear slot: 5% off its score, a tiebreak
  NAOWH_PRIOR = 0.25,  -- Naowh's Skill-up Plan step wins unless ours is over 25% cheaper per point
  SCAN_MAX_AGE = 604800,  -- our own auction scan's price counts for 7 days
  DE_RARE_PCT = 1,  -- a disenchanting material without a price counts as nothing under this chance (%), else there is no value
  AH_THIN = 0.5,  -- the AH price counts this much when its listings are few or unknown
  AH_REALIZE = 0.9,  -- ... and at most this much with enough listings (undercuts, deposits, unsold)
  LISTED_ENOUGH = 10,  -- listings for the full AH price (Naowh's own threshold)
  MARKET_SHARE = 0.5,  -- the AH takes about half as many of one product as it lists ...
  MARKET_UNKNOWN = 5,  -- ... or this many when the listing count is unknown; the rest go to a vendor
  CRAFT_SEC = 3,  -- a craft's cast and clicks, at your time's worth (at least EFFORT)
  YELLOW_GAP = 35,  -- grey - yellow of most recipes, when the scan knows only grey
  TAIL_MAX = 3,  -- #100: points left in a segment that count as its tail
  TAIL_MARGIN = 0.05,  -- ... another recipe takes the tail when 5% cheaper per point
  PATTERN_AHEAD = 25,  -- #261: points of skill: a vendor's pattern the plan uses within this is priced
  PATTERN_MAX = 2,  -- patterns offered at most
  HERE_YD = 30,  -- #261: standing at the source: "here"
  SMALL_DETOUR = 120,  -- s: "small detour"; farther: the distance
  GO_PRIO = 57,  -- a clicked target's waypoint, like a Here pick: above the town stop and the hunt
  GO_ARRIVE_YD = 10,  -- reached: the arrow goes back to the route
  GO_SEC = 1800,  -- a clicked target holds the arrow this long at most
  GO_CHECK_SEC = 2,  -- learned yet? at most this often
  STATION_YD = 15,  -- this close to an anvil you're at one
  STATION_RETRY = 60,  -- s: a station scan that found nothing is tried again after this
}
Craft.K = K
-- #54: a recipe to learn costs its price plus the time to fetch it, not a flat factor
local DEFAULT_CHANCE = { orange = 1, yellow = 0.5, green = 0.15 }
local ROUGH_REACH = { orange = 15, yellow = 10, green = 5 } -- points a colour lasts without thresholds
local TOP = 3
-- #72: the skill-up choice is the expected cost per point; these only nudge it
local SEG_SHOW = 4               -- later segments listed in the hover

local DIFF_COLOR = { [0] = "orange", [1] = "yellow", [2] = "green", [3] = "gray" } -- Enum.TradeskillRelativeDifficulty
local DIFF_NAME = { optimal = "orange", medium = "yellow", easy = "green", trivial = "gray", difficult = "red" }
local COLOR_HEX = { orange = "ff8040", yellow = "ffff00", green = "40c040", gray = "808080", red = "ff2020" }
local LINE = {
  Blacksmithing = 164, Leatherworking = 165, Alchemy = 171, Herbalism = 182, Cooking = 185, Mining = 186,
  Tailoring = 197, Engineering = 202, Enchanting = 333, Fishing = 356, Skinning = 393, ["First Aid"] = 129,
}
local LINE_NAME = {}
for n, id in pairs(LINE) do LINE_NAME[id] = n end
local GATHER = { Mining = { "Mine", "nodes" }, Herbalism = { "Pick", "herbs" }, ["Herb Gathering"] = { "Pick", "herbs" },
  Skinning = { "Skin", "corpses" }, Fishing = { "Fish", "catches" } }
local NEXT_RANK = { [75] = { "Journeyman", 50 }, [150] = { "Expert", 125 }, [225] = { "Artisan", 200 } } -- new #109: no Master
Craft.NEXT_RANK = NEXT_RANK -- (Mats.lua's gate and the UI read this one)
-- Vendor-sold reagents and their merchant price (copper), when Naowh's table isn't there.
local VENDOR_PRICE = {
  [159] = 5, [1179] = 25, [2320] = 10, [2321] = 100, [2324] = 25, [2325] = 1000, [2604] = 50, [2678] = 2,
  [2692] = 40, [2880] = 100, [3371] = 4, [3372] = 40, [3466] = 2000, [3713] = 160, [3857] = 500, [4289] = 50,
  [4291] = 500, [4340] = 350, [4341] = 500, [4342] = 2500, [4399] = 200, [4400] = 2000, [4470] = 38,
  [6217] = 124, [6260] = 50, [6261] = 1000, [8343] = 2000, [8925] = 500, [10290] = 2500, [14341] = 5000,
  [18256] = 6000,
}

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local num = DR.U.num
local function NF() local ns = _G.NaowhForever; return type(ns) == "table" and ns or nil end
local function NP() local ns = NF(); local P = ns and ns.Professions; return type(P) == "table" and P or nil end

function Craft.Money(c)
  c = floor((c or 0) + 0.5)
  local neg = c < 0 and "-" or ""
  c = c < 0 and -c or c
  local g, s, cp = floor(c / 10000), floor(c / 100) % 100, c % 100
  if g > 0 then return format("%s%dg %ds", neg, g, s) end
  if s > 0 then return format("%s%ds %dc", neg, s, cp) end
  return format("%s%dc", neg, cp)
end
local money = Craft.Money

local function itemName(id)
  if not id then return nil end
  local n
  if C_Item and C_Item.GetItemNameByID then
    local ok, v = pcall(C_Item.GetItemNameByID, id)
    if ok and type(v) == "string" and v ~= "" then n = v end
  end
  if not n and C_Item and C_Item.GetItemInfo then
    local ok, v = pcall(DR.ItemInfo, id) -- #177: kept per item
    if ok and type(v) == "string" and v ~= "" then n = v end
  end
  if not n and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
  return n
end
Craft.ItemName = itemName -- new #109: Mats.lua

local function rawCount(id, bank)
  if not (C_Item and C_Item.GetItemCount) then return 0 end
  local ok, v = pcall(C_Item.GetItemCount, id, bank and true or false)
  return ok and num(v) or 0
end
-- #1023: the bag mark (Craft.BagMark) moves only when an item a craft build counted moves (bags, or bags and bank)
local watched, bagAt, bagN = {}, nil, 0
-- (Craft.Watch: a count read elsewhere, n as read; [1] bags, [2] bags and bank, nil until a build reads it)
function Craft.Watch(id, bank, n)
  if not id then return end
  local w = watched[id]
  if not w then w = {}; watched[id] = w end
  local i = bank and 2 or 1
  if w[i] == nil then w[i] = n end
end
local function count(id, bank)
  local n = rawCount(id, bank)
  Craft.Watch(id, bank, n)
  return n
end
function Craft.BagMark()
  local b = DR.Gen and DR.Gen.bag
  if b ~= bagAt then
    bagAt = b
    local moved = false
    for id, w in pairs(watched) do
      for i = 1, 2 do
        if w[i] ~= nil then
          local n = rawCount(id, i == 2)
          if n ~= w[i] then w[i], moved = n, true end
        end
      end
    end
    if moved then bagN = bagN + 1 end
  end
  return bagN
end
-- #1023: the quest mark moves when the log's quests, their completion or an item objective move (not a kill count)
local questAt, questS, questN = nil, nil, 0
function Craft.QuestMark()
  local q = DR.Gen and DR.Gen.quest
  if q == questAt then return questN end
  questAt = q
  local QL = C_QuestLog
  local infos = DR.QuestLogInfos and DR.QuestLogInfos() or { n = 0 }
  local parts = {}
  for i = 1, infos.n or 0 do
    local info = infos[i]
    local id = type(info) == "table" and not info.isHeader and info.questID
    if id then
      parts[#parts + 1] = tostring(id) .. "=" .. tostring(info.isComplete)
      local ok, objs = false, nil
      if QL and QL.GetQuestObjectives then ok, objs = pcall(QL.GetQuestObjectives, id) end
      for _, o in ipairs(ok and type(objs) == "table" and objs or {}) do
        if type(o) == "table" and o.type == "item" then
          parts[#parts + 1] = format("%s/%s/%s/%s", tostring(o.text), tostring(o.numFulfilled), tostring(o.numRequired),
            tostring(o.finished))
        end
      end
    end
  end
  local s = table.concat(parts, ";")
  if s ~= questS then questS, questN = s, questN + 1 end
  return questN
end
-- what prof's advice reads of the gear goals (Gear:CraftGoalFor's goal), per goals table; nil prof: every craft goal
local gearFp = setmetatable({}, { __mode = "k" })
local function flat(t, deep)
  local ks = {}
  for k, v in pairs(t) do
    if type(v) == "table" then if deep then ks[#ks + 1] = tostring(k) .. "{" .. flat(v) .. "}" end
    else ks[#ks + 1] = tostring(k) .. "=" .. tostring(v) end
  end
  tsort(ks)
  return table.concat(ks, ",")
end
local function gearMark(prof)
  local Gr = DR.Gear
  local g = Gr and (Gr.lastGoals or (type(Gr.cache) == "table" and Gr.cache.goals))
  if type(g) ~= "table" then return "-" end
  local t = gearFp[g]
  if not t then t = {}; gearFp[g] = t end
  local s = t[prof or 1]
  if s == nil then
    local parts = {}
    for _, gl in ipairs(g) do
      local c = type(gl) == "table" and gl.pick
      if type(c) == "table" and c.how == "craft" and (prof == nil or c.prof == prof) then
        local eq = type(gl.eq) == "table" and gl.eq.empty
        parts[#parts + 1] = flat(c, true) .. "/" .. tostring(gl.label) .. "/" .. tostring(eq) .. "/" .. tostring(gl.gain)
        if prof then break end
      end
    end
    s = (table.concat(parts, ";"):gsub("[:|%.]", "_"))
    t[prof or 1] = s
  end
  return s
end
-- the bag part of a memo key (prof's advice, nil: the keep index): the bag mark and the gear goal it reads. Fishing
-- reads every pole in the bags (Fishing.lua): the bag counter
function Craft.BagKey(prof)
  if prof == "Fishing" then return "b" .. tostring(DR.Gen and DR.Gen.bag) end
  return Craft.BagMark() .. "/" .. gearMark(prof)
end

local function myFaction()
  local f = UnitFactionGroup and UnitFactionGroup("player")
  return f == "Horde" and "H" or "A"
end
local function forMe(fac)
  if type(fac) ~= "string" or fac == "" or fac == "-" then return true end
  return fac:find(myFaction(), 1, true) ~= nil
end

-- #54: merchants you opened that sell the recipe item (Craft:ScanMerchant):
-- {{npc, name, map, x, y, price}}.
local function recordedMerchants(item)
  local out = {}
  local l = item and type(DingRushLog) == "table" and type(DingRushLog.live) == "table" and DingRushLog.live.merchants
  if type(l) ~= "table" then return out end
  for npc, m in pairs(l) do
    local r = type(m) == "table" and type(m.recipes) == "table" and m.recipes[item]
    if r then
      out[#out + 1] = { npc = num(npc), name = m.name, map = num(m.map), x = num(m.x), y = num(m.y),
        price = type(r) == "table" and num(r.price) or nil }
    end
  end
  tsort(out, function(a, b) return (a.npc or 0) < (b.npc or 0) end)
  return out
end

-- #54: the recipe's spell is known (learned from the item, no profession window opened since).
local function knownSpell(id)
  if not (id and IsPlayerSpell) then return false end
  local ok, v = pcall(IsPlayerSpell, id)
  return ok and DR.Plain(v) == true
end

local function mapName(map)
  if not (map and C_Map and C_Map.GetMapInfo) then return nil end
  local ok, info = pcall(C_Map.GetMapInfo, map)
  return ok and type(info) == "table" and info.name or nil
end

-- yards between the player and map, x, y (percent), or nil on another continent
local function yardsTo(map, x, y)
  local d = DR.Geo.Vector(map, x, y) -- #181: DR.Geo's cached map transform
  return d
end

-- Memos on what changed (DR.Gen), not on age (#183), shared with Supply.lua, Gear.lua and bags/Waste.lua: Memo.Key / Hit / Set / Same /
-- Busy / Reentry and Craft.Bump are described in docs/PROF-NOTES.md (Memos and jobs).
do
  local MEMO = { SEC = 30, MAX = 120, MOVE_YD = 25, FLOOR = 2, off = false, builds = {} }
  Craft.MEMO = MEMO
  Craft.gen = 0
  Craft.bookGen = 0
  function Craft.Bump(book) Craft.gen = Craft.gen + 1; if book then Craft.bookGen = Craft.bookGen + 1 end end
  -- a preference (a profession ticked or not, #119) counts in every memo too
  if DR.OnPrefChange then DR.OnPrefChange(function() Craft.Bump() end) end
  -- ... and the prices after an auction house visit (TSM, Auctionator, Naowh scan there)
  DR:On("AUCTION_HOUSE_CLOSED", function() Craft.Bump() end)
  local stepN, lSteps, lRoute, lIdx, lLen, lNav = 0, nil, nil, nil, nil, nil
  function Craft.StepGen()
    local N = DR.Nav
    local nav = type(DingRushLog) == "table" and DingRushLog.nav or nil
    local steps, route, idx = N and N.steps, N and N.route, type(nav) == "table" and nav.step or nil
    local len = type(steps) == "table" and #steps or 0
    if steps ~= lSteps or route ~= lRoute or idx ~= lIdx or len ~= lLen or nav ~= lNav then
      stepN, lSteps, lRoute, lIdx, lLen, lNav = stepN + 1, steps, route, idx, len, nav
    end
    return stepN
  end
  local posT, pm, px, py = nil, nil, nil, nil
  local function here()
    local t = GetTime and GetTime() or 0
    if t ~= posT then posT, pm, px, py = t, DR.Pos() end
    return pm, px, py
  end
  local M = {}
  Craft.Memo = M
  function M.Key(...)
    local G = DR.Gen
    local g = (G and G.Key) and G.Key(...) or ""
    -- Gear.equipGen: the equipment once its PLAYER_EQUIPMENT_CHANGED burst settled (Gear.lua), so a memo made in
    -- between on the old gear goals is made again; Gear.gen: the GearQuest index done, spec, talents, Favor, prices
    local Gr = DR.Gear
    return tostring(g) .. "|" .. Craft.StepGen() .. "|" .. Craft.gen .. "|" .. tostring(Gr and Gr.equipGen or 0) .. "."
      .. tostring(Gr and Gr.gen or 0)
  end
    -- A build that used a fallback (a cut: Gear:Goals' last goals inside its own build; or, new #108, a memo served
    -- stale while a job makes its new value) is kept only until MEMO.cutGen moves: M.Begin() before the build, its
    -- value to M.Set; M.Served() where the fallback is served; M.EndCut() when the outer build or the job ends.
  MEMO.served, MEMO.cutGen = 0, 0
  local servedBy = setmetatable({}, { __mode = "k" }) -- #1023: per coroutine (another's serve is not this build's)
  local MAIN = {}
  local function thread() local co, main = coroutine.running(); return (co and not main) and co or MAIN end
  function M.Begin() return servedBy[thread()] or 0 end
  function M.Served()
    MEMO.served = MEMO.served + 1
    local co = thread()
    servedBy[co] = (servedBy[co] or 0) + 1
  end
  function M.EndCut() MEMO.cutGen = MEMO.cutGen + 1 end
  function M.Hit(m, key, pos)
    if not M.HitNow(m, key, pos) then return false end
    if m.cut then M.Served() end
    return true
  end
  function M.HitNow(m, key, pos)
    if MEMO.off or type(m) ~= "table" or m.k == nil or m.k ~= key then return false end
    if m.cut and m.cut ~= MEMO.cutGen then return false end
    local now = GetTime and GetTime() or 0
    local age = now - (m.t or -1e9)
    if age < 0 or age >= MEMO.MAX or now - (m.used or m.t) >= MEMO.SEC then return false end
    if pos and age >= MEMO.FLOOR then
      local map, x, y = here()
      if map ~= m.map or (x == nil) ~= (m.x == nil) then return false end
      if x and m.x then
        local G = DR.Geo
        local d = G and G.Dist and G.Dist(m.map, m.x, m.y, map, x, y)
        if not d or d > MEMO.MOVE_YD then return false end
      end
    end
    m.used = now
    return true
  end
  function M.Set(m, key, pos, name, snap)
    m.k, m.t = key, GetTime and GetTime() or 0
    m.used = m.t
    m.cut = (snap ~= nil and snap ~= M.Begin()) and MEMO.cutGen or nil
    if pos then m.map, m.x, m.y = here() end
    if name then MEMO.builds[name] = (MEMO.builds[name] or 0) + 1 end
    return m
  end
  -- #1023: why m misses for key (the debug timings' "craft jobs: <why>"): the first input of names that moved, else the
  -- limit that ended it; made only while the reasons are counted (Craft.JOBS.Counting), it makes strings
  local function fields(s)
    local t = {}
    for f in tostring(s):gmatch("[^:|%.]+") do t[#t + 1] = f end
    return t
  end
  function M.Why(m, key, pos, names)
    if type(m) ~= "table" or m.k == nil then return "first" end
    if m.k ~= key then
      local a, b = fields(m.k), fields(key)
      for i = 1, max(#a, #b) do
        if a[i] ~= b[i] then return (names and names[i]) or ("input " .. i) end
      end
      return "key"
    end
    if m.cut and m.cut ~= MEMO.cutGen then return "cut" end
    local now = GetTime and GetTime() or 0
    local age = now - (m.t or -1e9)
    if age >= MEMO.MAX then return "age" end
    if now - (m.used or m.t) >= MEMO.SEC then return "idle" end
    if pos and age >= MEMO.FLOOR then return "moved" end
    return "other"
  end
  -- the names of Memo.Key's fields after the caller's own (Gen.Key's counters, then the step, Craft.gen and the gear's)
  function M.Names(own, gens)
    local t = {}
    for _, n in ipairs(own) do t[#t + 1] = n end
    for _, n in ipairs(gens) do t[#t + 1] = n end
    for _, n in ipairs({ "route step", "craft counter", "equipment settled", "gear counter" }) do t[#t + 1] = n end
    return t
  end
  function M.Same(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do if b[k] ~= v then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
  end
  function M.Copy(t)
    if type(t) ~= "table" then return t end
    local c = {}
    for k, v in pairs(t) do c[k] = v end
    return c
  end
    -- new #133: m.co is the coroutine that builds (nil: the main thread), m.job its Craft job, m.t0 when it began.
    -- "nested": on the caller's own stack; "suspended": a job that yielded (callers get the last advice, no error);
    -- "stale": dead, its job dropped, or open over MEMO.MAX without a job (#143); nil: not building.
  local function overAge(c) return GetTime and c.t0 and GetTime() - c.t0 > MEMO.MAX end
  function M.Busy(c)
    if type(c) ~= "table" or not c.building then return nil end
    local co = c.co
    if co == nil then return overAge(c) and "stale" or "nested" end -- (#143: a raise outside the pcall left it set)
    local st = coroutine.status(co)
    if st == "running" or st == "normal" then return "nested" end
    if st ~= "suspended" then return "stale" end
    local j = c.job
    if j then -- (#143: still its job's, however long the trade-skill window holds it)
      local J = Craft.JOBS
      return (J and J.byKey[j.key] == j and j.co == co) and "suspended" or "stale"
    end
    return overAge(c) and "stale" or "suspended"
  end
  function M.Reentry(what, flag)
    if type(flag) == "table" then
      if flag.said then return end
      flag.said = true
    end
    what = tostring(what)
    DR:Error("craft re-entry", what, true) -- (new #133: saved with its stack, not said in chat)
    -- the stack goes with the entry (as #180 keeps it for a stack overflow), not into its key
    local log = type(DingRushLog) == "table" and type(DingRushLog.errors) == "table" and DingRushLog.errors
    local e = log and log["craft re-entry: " .. what]
    if type(e) == "table" and not e.stack then
      local ok, st = pcall(function() return (debugstack and debugstack(2, 40, 40)) or (debug and debug.traceback()) end)
      if ok and st then e.stack = tostring(st):sub(1, 4000) end
    end
  end
end

-- In the game the advice and the keep index are made in slices, not in the frame that found them stale (#108): the owner's client spent
-- 117-185 ms in one build. JOBS.On / Add / Held / Busy and Craft.Pause: docs/PROF-NOTES.md (Sliced builds).
do
  local J = { MS = 2, queue = {}, byKey = {}, landed = 0 }
  Craft.JOBS = J
  local JobK = { SETTLE = 0.3 }
  Craft.JobK = JobK
  local co_running, co_create, co_resume, co_status, co_yield = coroutine.running, coroutine.create, coroutine.resume,
    coroutine.status, coroutine.yield
  local function clockMs() return debugprofilestop and debugprofilestop() or nil end
    -- inside another coroutine (the live plan's) a build runs where it is asked: the plan reads it now
  function J.On()
    if debugprofilestop == nil or Craft.MEMO.off or J.off then return false end
    return DR.FrameSide() -- (#234: the window's refresh in slices is the frame's too)
  end
  function J.Inside()
    local j = J.cur
    return j ~= nil and j.co ~= nil and co_running() == j.co
  end
  function J.Busy() return #J.queue > 0 end
  -- every queued job goes (Craft.Reset: the memos start again; a job half made is dropped with its coroutine)
  function J.Clear() J.queue, J.byKey, J.cur = {}, {}, nil end
  local function flag(fn, unit)
    if not fn then return false end
    local ok, v = pcall(fn, unit)
    return ok and DR.Plain(v) ~= nil
  end
  function J.Held()
    if J.trade then return true end
    return flag(UnitCastingInfo, "player") or flag(UnitChannelInfo, "player")
  end
  DR:On("TRADE_SKILL_SHOW", function() J.trade = true end)
  DR:On("TRADE_SKILL_CLOSE", function() J.trade = nil; if J.Busy() then J.Kick() end end)
  for _, e in ipairs({ "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
    "UNIT_SPELLCAST_CHANNEL_STOP" }) do
    DR:On(e, function(_, unit) if unit == "player" and J.Busy() then J.Kick() end end)
  end
  -- a job's own calls: no pcall inside its coroutine (the error ends the job, DR:Error says it)
  function Craft.PCall(fn, ...)
    if J.Inside() then return true, fn(...) end
    return pcall(fn, ...)
  end
  -- level: how many Craft:Compute calls are open at that point of the job's own call chain (the keep index's loop 0,
  -- Craft:Compute's and plan()'s 1): a deeper call came through some other code's pcall and never yields
  function Craft.Pause(level)
    local j = J.cur
    if j and j.t0 and (j.cdepth or 0) == (level or 0) and co_running() == j.co then
      local t = clockMs()
      if t and t - j.t0 >= J.MS then co_yield() end
    end
  end
  function J.Enter() local j = J.cur; if j and co_running() == j.co then j.cdepth = (j.cdepth or 0) + 1; return j end end
  function J.Leave(j) if j then j.cdepth = j.cdepth - 1 end end
  local step
  -- J.queued: a kick's timer is out; only that timer clears it (#1405: a driven J.Step that did left a second step chain)
  local kicked = DR.Safe("craft jobs", function() J.queued = false; step() end)
  function J.Kick()
    if J.queued or not (C_Timer and C_Timer.After) then return end
    J.queued = true
    C_Timer.After(0, kicked)
  end
  -- #1023: why each job starts (else its key): debug mode's "craft jobs: <why>" with its CPU and garbage; J.why in tests
  function J.Counting()
    if J.why then return true end
    local P = DR.Perf
    return P ~= nil and P.On() or false
  end
  local function started(why)
    local w = J.why
    if w then w[why] = (w[why] or 0) + 1 end
  end
  -- #1011: a settling job (the advice, the keep index) starts at once; a change while it runs is one more build after it,
  -- at least SETTLE s after the last landed (a burst of bag updates is one build, a single change shows at once)
  local landedAt = {}
  function J.Add(key, fn, args, onErr, settles, why)
    local j = J.byKey[key]
    if j then
      if j.co then
        if not j.again then j.againWhy = why or key end
        j.again = args
      else j.args = args end
      return j
    end
    j = { key = key, fn = fn, args = args, onErr = onErr, settles = settles, why = why or key }
    started(j.why)
    local l = settles and landedAt[key]
    if l and (GetTime and GetTime() or 0) < l + JobK.SETTLE then j.due = l + JobK.SETTLE end
    J.byKey[key] = j
    J.queue[#J.queue + 1] = j
    J.Kick()
    return j
  end
  -- #1011: a job asked for now (the live plan waits for the keep index) runs at the next step
  function J.Now(key) local j = J.byKey[key]; if j then j.due = nil end end
  local wakeAt
  -- #1023: a job that began ends before another begins (the keep index started while an advice job was half made read
  -- the old advice: "craft re-entry")
  local function due(now)
    local soon
    for i, j in ipairs(J.queue) do if j.co then return i end end
    for i, j in ipairs(J.queue) do
      if not j.due or now >= j.due then return i end
      if not soon or j.due < soon then soon = j.due end
    end
    return nil, soon
  end
  local unpackT = table.unpack or unpack
  function step()
    if #J.queue == 0 then return end
    if J.Held() then return end -- (the trade-skill window's close or the cast's end kicks them again)
    local t0 = clockMs()
    while #J.queue > 0 do
      local now = GetTime and GetTime() or 0
      local qi, soon = due(now)
      if not qi then
        if not (wakeAt and wakeAt <= soon) then
          wakeAt = soon
          C_Timer.After(soon - now, function() wakeAt = nil; J.Step() end)
        end
        return
      end
      local j = J.queue[qi]
      if not j.co then
        local a = j.args or {}
        j.co, j.scope = co_create(function() return j.fn(unpackT(a, 1, a.n or #a)) end), {}
      end
      j.t0 = t0
      J.cur = j
      -- (Craft.scope, the route walk one build shares: the job's own across its slices, put back between them)
      local was = Craft.scope
      Craft.scope = j.scope
      local counting = J.Counting()
      local c0, g0 = counting and clockMs(), counting and collectgarbage("count")
      local ok, err = co_resume(j.co)
      if c0 then j.ms, j.kb = (j.ms or 0) + ((clockMs() or c0) - c0), (j.kb or 0) + (collectgarbage("count") - g0) end
      j.scope = Craft.scope
      Craft.scope = was
      J.cur = nil
      if not ok then
        DR:Error("craft job " .. tostring(j.key), err)
        if j.onErr then pcall(j.onErr, err, unpackT(j.args or {}, 1, (j.args or {}).n or #(j.args or {}))) end
      end
      if not ok or co_status(j.co) == "dead" then
        table.remove(J.queue, qi)
        if j.settles then landedAt[j.key] = now end
        local P = DR.Perf
        if j.ms and P and P.On() then P.Count("craft jobs: " .. tostring(j.why), j.ms, j.kb) end
        j.ms, j.kb = nil, nil
        if j.again then
          j.why, j.againWhy = j.againWhy or j.key, nil
          started(j.why)
          j.co, j.args, j.again, j.cdepth = nil, j.again, nil, nil
          j.due = j.settles and now + JobK.SETTLE or nil
          J.queue[#J.queue + 1] = j
        else
          J.byKey[j.key] = nil
        end
        J.landed = J.landed + 1
        Craft.Memo.EndCut() -- what was built on the old value is made again on the new one
      else
        break -- its slice is spent
      end
      local t = clockMs()
      if not (t and t0) or t - t0 >= J.MS then break end
    end
    if #J.queue > 0 then J.Kick() elseif DR.UI and DR.UI.QueueProf then DR.UI.QueueProf() end
  end
    -- new #114: one frame's step of the queue (the live plan drives the keep index's job while it waits for it)
  J.Step = DR.Safe("craft jobs", step)
end
local PCallJ, Pause = Craft.PCall, Craft.Pause
-- a profession's `ahead` from Nav:TrainerStops(): its stop, false (none on the route) or nil (no route) (#1011: never nil
-- for false, which made a second advice per profession)
function Craft.AheadFor(stops, name)
  if type(stops) ~= "table" then return nil end
  return stops[name] or false
end
local adviseRank, aheadKey -- (unused here: Advice.lua declares and sets its own)

-- #153: the locals the later parts use (Craft._)
Craft._ = {}
Craft._.DOT, Craft._.TIMES, Craft._.SCAN_DELAY = DOT, TIMES, SCAN_DELAY
Craft._.DEFAULT_CHANCE = DEFAULT_CHANCE
Craft._.ROUGH_REACH, Craft._.TOP = ROUGH_REACH, TOP
Craft._.SEG_SHOW = SEG_SHOW
Craft._.DIFF_COLOR, Craft._.DIFF_NAME, Craft._.COLOR_HEX, Craft._.LINE = DIFF_COLOR, DIFF_NAME, COLOR_HEX, LINE
Craft._.LINE_NAME, Craft._.GATHER, Craft._.NEXT_RANK = LINE_NAME, GATHER, NEXT_RANK
Craft._.VENDOR_PRICE, Craft._.num, Craft._.NF, Craft._.NP, Craft._.money = VENDOR_PRICE, num, NF, NP, money
Craft._.itemName, Craft._.count, Craft._.myFaction, Craft._.forMe = itemName, count, myFaction, forMe
Craft._.recordedMerchants, Craft._.knownSpell, Craft._.mapName = recordedMerchants, knownSpell, mapName
Craft._.yardsTo, Craft._.PCallJ, Craft._.Pause = yardsTo, PCallJ, Pause
