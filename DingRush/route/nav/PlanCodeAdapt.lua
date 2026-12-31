-- Plan codes, part 3 (#911): the router adapts a plan to where you are. Travel steps are hints (passed once stood past
-- or a detour); the pool orders the goals (route/PlanPool.lua), only an exported route in its own order.
-- docs/WEBSITE.md "DRP1 payload". End: PC.Fetch.
local _, DR = ...
local Nav, PC = DR.Nav, DR.PlanCode
local A = {}
PC.Adapt = A

local tonumber, tostring, type, pairs, ipairs = tonumber, tostring, type, pairs, ipairs
local max, format = math.max, string.format
local hasPos, flag = Nav._.hasPos, Nav._.flag
local inLog, turnedIn, objectivesDone = Nav._.inLog, Nav._.turnedIn, Nav._.objectivesDone
local K, QUEST, OTHER = PC.K, PC.QUEST, PC.OTHER
local NONE = {}
local WORDS = { "boat", "ship", "zeppelin", "zep", "tram", "portal", "fly", "flight", "hearth", "hearthstone", "ride",
  "travel", "dock" }

-- "travel" (fly, hearth, a travel note), "note" (a plain note, or a kind this version does not know), nil (a goal)
function PC.Hint(e)
  local t = e.t
  if t == "fly" or t == "hearth" then return "travel" end
  if t == "note" then
    if e.travel then return "travel" end
    local s = tostring(e.text or ""):lower()
    if s:find("->", 1, true) or s:find("\226\134\146", 1, true) then return "travel" end -- (-> or the arrow sign)
    for _, w in ipairs(WORDS) do if s:find("%f[%a]" .. w .. "%f[%A]") then return "travel" end end
    return "note"
  end
  if QUEST[t] or OTHER[t] then return nil end
  return "note"
end

-- A `!` step: it stays between the two steps beside it; its reason is `why` (#1335)
function PC.Marked(e) return e.milestone == true or e.milestone == 1 end

-- A milestone is a tick of the plan bar (a run, a `!` step); it holds no other step in its place (#1335)
function PC.Milestone(e) return e.t == "dungeon" or PC.Marked(e) end

-- The router orders every code but an exported route: order "given" with the field PC.FromRoute sets (#1335)
function PC.Routed(code) return type(code) == "table" and not (code.order == "given" and code.exported == true) end

-- Entry e done, as a sign of where you went: its quest (turned in; taken for a pick-up), a dungeon's quests. v: the code
-- a buy or craft line is of (#1373: a pool's entry carries its takers)
local function entryDone(e, v)
  if e.open then return false end -- (#1230: a pooled run a plan names no quest for ends when you leave it)
  if e.need then return DR.PlanPool.Items.Done(e) end -- #1336
  if e.t == "fetch" then return PC.Fetch.Done(e) end -- #1331
  if e.till then return PC.GoalMet(e.till) end -- (#1239)
  local t, q = e.t, tonumber(e.q)
  if q then
    if t == "pickup" or t == "accept" then return (inLog(q) or turnedIn(q)) and true or false end
    if t == "objective" then return (turnedIn(q) or objectivesDone(q)) and true or false end
    return turnedIn(q) and true or false
  end
  if (t == "buy" or t == "craft") and e.item then return DR.PlanPool.Items.Spent(e, v) or PC.Fetch.Got(e, true) end -- #1336, #1373
  local quests = t == "dungeon" and PC.RunQuests(e)
  if quests then
    local Runs = DR.PlanPool.Runs
    local d = Runs.Entry(PC.Def(e))
    for _, dq in ipairs(quests) do if not Runs.Over(dq, d) then return false end end
    return true
  end
  return false
end
A.EntryDone = entryDone

local function herePt()
  local m, x, y = DR.Pos()
  if m and x and y then return { map = m, x = x, y = y } end
  return nil
end

-- The seconds a -> b, or nil when nothing prices it (another map and no travel net)
function A.Leg(a, b, first)
  if not (hasPos(a) and hasPos(b)) then return nil end
  if a.map == b.map and a.x == b.x and a.y == b.y then return 0 end
  local T = DR.TravelNet
  if T and T.Way then
    local ok, w = pcall(T.Way, a, b, not first)
    if ok and type(w) == "table" and tonumber(w.sec) then return w.sec end
  end
  local d = a.map == b.map and Nav.PointDistance(a, b)
  return d and d / DR.Only.K.RUN_YDS or nil
end

-- Where a travel hint sends you through: the flight master (else the landing), the inn of the Hearthstone (jump)
local function place(h)
  if h.type == "FLY" then
    if hasPos(h) then return h end
    if type(h.dest) == "table" and hasPos(h.dest) then return h.dest end
  elseif h.type == "HEARTH" then
    local ok, b = pcall(Nav.BindSpot, Nav)
    if ok and b and (not h.to or tostring(h.to):lower() == tostring(b.name):lower()) then
      return { map = b.map, x = b.x, y = b.y, jump = true }
    end
  end
  return nil
end

-- The seconds hint h adds on the way prev -> g (nil: not priced)
local function detour(h, prev, g, first)
  local p = place(h)
  if not (p and prev and g) then return nil end
  local direct, back = A.Leg(prev, g, first), A.Leg(p, g, false)
  local to = p.jump and K.HEARTH_SEC or A.Leg(prev, p, first)
  if not (direct and back and to) then return nil end
  return to + back - direct
end

-- You stand at or past travel hint h on the way to g: landed, in its town, nearer g than its flight master
local function reached(h, g)
  local probe = {}
  for k, v in pairs(h) do probe[k] = v end
  if Nav:Satisfied(probe, false, nil) then return true end
  if hasPos(h) and g and hasPos(g) then
    local dn, dh = Nav.StepDistance(g), Nav.StepDistance(h)
    if dn and dh and dn < dh then return true end
  end
  return false
end

local function isTravel(h) return h.pcHint == "travel" and h.type ~= "NOTE" and not h.mkey end

-- The list without the hints you made pointless: each group of hints with the goal after it, a detour from the stop
-- before (from: where you stand) drops the group's travel, and in front of the first goal, one you stand past.
function A.Pass(list, from)
  local out, prev, first, n, k = {}, from, true, #list, 1
  while k <= n do
    local j = k
    while j <= n and list[j].pcHint do j = j + 1 end
    local g
    for x = j, n do if not list[x].pcHint and hasPos(list[x]) then g = list[x] break end end
    local drop, upto = false, k - 1
    for x = k, j - 1 do
      if isTravel(list[x]) and place(list[x]) then
        local d = detour(list[x], prev, g, first)
        drop = d ~= nil and d > K.HINT_SEC
        break
      end
    end
    if drop then upto = j - 1
    elseif first then
      for x = j - 1, k, -1 do
        if isTravel(list[x]) and reached(list[x], g) then upto = x break end
      end
    end
    for x = k, j - 1 do
      if not (x <= upto and list[x].pcHint == "travel" and not list[x].mkey) then out[#out + 1] = list[x] end
    end
    if j <= n then
      out[#out + 1] = list[j]
      if hasPos(list[j]) then prev = list[j] end
      first = false
    end
    k = j + 1
  end
  return out
end

-- NOW or NEXT shows a step you made pointless, or a later step is done out of order -> true
function A.Stale(R)
  local route, n, steps = Nav.route, DingRushLog and DingRushLog.nav, Nav.steps
  if not (route and route.source == "code" and route.made == R.made and type(n) == "table") then return false end
  local i = tonumber(n.step) or 1
  while steps[i] and not steps[i].pcHint and Nav:Satisfied(steps[i], false, i) do i = i + 1 end
  local list, goals, here = {}, 0, herePt()
  for j = i, #steps do
    local s = steps[j]
    if s.pcI and not s.pcHint and j > i and (entryDone(R.code.steps[s.pcI] or {}) or PC.Fetch.Stale(s)) then
      return true -- (#1331: done ahead by the game's word)
    end
    if s.away and here and Nav.PointDistance(here, s) then return true end -- (#1338: picked from another continent: now the nearest)
    if goals < 2 then
      list[#list + 1] = s
      if not s.pcHint then goals = goals + 1 end
    end
  end
  return DR.PlanPool.Givers.Moved() or DR.PlanPool.Items.Moved() or #A.Pass(list, here) < #list -- (#1336: a need came up or was met)
end

-- A route step's key in a run saved before #1338 (R.skip), and its skips written there (Pool.Adopt)
function A.SkipKey(i, a) return tostring(i) .. ":" .. tostring(a.type) .. ":" .. tostring(a.q or a.fetch and a.pk or a.name) end
function A.KeepSkips(R)
  local n, r = DingRushLog.nav, Nav.route
  if not (r and r.source == "code" and r.made == R.made) then return end
  for _, j in ipairs(type(n) == "table" and type(n.skipped) == "table" and n.skipped or {}) do
    local s = Nav.steps[j]
    if s and s.pcI then
      R.skip = type(R.skip) == "table" and R.skip or {}
      R.skip[A.SkipKey(s.pcI, s)] = true
    end
  end
end

-- Look again (you moved, a quest step was done): a code's route made anew when NOW or NEXT went stale. -> true then
function A.Refresh(why)
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  if A.busy or not (type(R) == "table" and R.code) or DR.PlanHold.Wait(why) then return false end -- (#1232)
  A.busy = true
  local ok, stale = pcall(A.Stale, R)
  if ok and stale then
    ok, stale = pcall(DR.Only.Install, why or "adapt")
  end
  A.busy = nil
  if not ok then DR:Error("plan code adapt", stale) return false end
  return stale and true or false
end

-- #1224: the ticked plans' goals looked at (kind: only a goal of that kind); one reached: its plan ends. -> true when the
-- route was made anew or ended
function A.GoalCheck(kind)
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  if A.busy or not (type(R) == "table" and R.pool and DR.PlanPool.HasGoal(kind, true)) then return false end
  if InCombatLockdown and InCombatLockdown() then return false end -- (PLAYER_REGEN_ENABLED looks again)
  return PC.Next(R)
end
-- the client's value is a moment behind its event; a standing is read REP_DEBOUNCE s after it (data/RecorderRep.lua)
local GOAL_EVENTS = { BAG_UPDATE_DELAYED = { "item", 0 }, SKILL_LINES_CHANGED = { "skill", 1 }, PLAYER_LEVEL_UP = { "level", 1 },
  UPDATE_FACTION = { "rep", DR.Recorder.K.REP_DEBOUNCE + 1 }, TAXIMAP_OPENED = { "taxi", 1 }, --[[#1239]] PLAYER_REGEN_ENABLED = { nil, 0 } }
for ev, x in pairs(GOAL_EVENTS) do
  local kind, wait = x[1], x[2]
  local look = DR.Safe("plan goal", function() A.GoalCheck(kind) end)
  DR:On(ev, function()
    local R = DingRushLog and DingRushLog.lpOnly
    local s = type(R) == "table" and Nav:Current()
    if s and PC.GoalIs(s.till, kind) then C_Timer.After(wait, function() Nav:SoonCheck() end) end -- #1239
    if not (type(R) == "table" and R.pool and DR.PlanPool.HasGoal()) then return end
    if wait > 0 then C_Timer.After(wait, look) else look() end
  end)
end
for _, ev in ipairs({ "ZONE_CHANGED_NEW_AREA", "PLAYER_CONTROL_GAINED" }) do
  DR:On(ev, function() A.Refresh("moved") end)
end

---------------------------------------------------------------- #1331: every step is tested, not trusted
-- A fetch step wants items with you (bags, worn, keyring) and gets its bank from the router; a step ahead that the game
-- says is done makes the route anew. (In this file, not its own: a new file needs a restart of the game, not a reload.)
local F = {}
PC.Fetch = F

local pcall, concat, sort, itemCount, min = pcall, table.concat, table.sort, Nav._.itemCount, math.min

-- Item id is a key (item class 13): it lives on the keyring
local function isKey(id)
  local f = C_Item and C_Item.GetItemInfoInstant
  local ok, c = pcall(function() return f and select(6, f(id)) end)
  return ok and tonumber(DR.Plain(c)) == 13
end

-- The bank's count of item id when it was last open; nil: never seen
local function bankSaw(id)
  local all = type(DingRushDB) == "table" and type(DingRushDB.stock) == "table" and DingRushDB.stock
  local st = all and all[DR.CharKey()]
  if type(st) ~= "table" or type(st.bank) ~= "table" then return nil end
  return tonumber(st.bank[id]) or 0
end

-- The keyring's count of item id (#1386). Its container differs by client: the index the client names, the old constant,
-- and -1, where this client shows it (read for keys only: elsewhere -1 is the bank). A key no read finds but the saved
-- bank lists is on the ring: the bank is saved with the keyring in it
local function onKeyring(id)
  local ring, key, got, seen = Enum and Enum.BagIndex and Enum.BagIndex.Keyring, isKey(id), 0, {}
  for _, bag in ipairs({ ring or false, KEYRING_CONTAINER or false, -1 }) do
    if bag and not seen[bag] and (bag ~= -1 or bag == ring or key) then
      seen[bag] = true
      local n = 0
      for _, it in ipairs(DR.Bags(bag, bag)) do
        if DR.Plain(it.info.itemID) == id then n = n + (tonumber(DR.Plain(it.info.stackCount)) or 1) end
      end
      got = max(got, n)
    end
  end
  if got == 0 and key then got = bankSaw(id) or 0 end
  return got
end

-- How many of item id are with the character: the bags, worn, the keyring (never the bank)
function PC.WithYou(id)
  id = tonumber(id)
  if not id then return 0 end
  local n = tonumber(itemCount(id)) or 0
  if n > 0 then return n end
  local worn = (C_Item and C_Item.IsEquippedItem) or IsEquippedItem
  if worn and flag(function() return worn(id) end) then return 1 end
  return onKeyring(id)
end

local function nameOf(it)
  if it.name then return tostring(it.name) end
  local n = DR.ItemInfo(tonumber(it.item))
  return n or ("item " .. tostring(it.item))
end

-- "40x Runecloth, Crescent Key"
function F.Words(items)
  local out = {}
  for i, it in ipairs(items) do
    local n = tonumber(it.n) or 1
    out[i] = (n > 1 and (n .. "x ") or "") .. nameOf(it)
  end
  return concat(out, ", ")
end

-- The items of a fetch not with you yet: { {item, n = short by, name} }
function F.Missing(items)
  local out = {}
  for _, it in ipairs(type(items) == "table" and items or NONE) do
    local id, n = tonumber(it.item), tonumber(it.n) or 1
    local short = id and n - PC.WithYou(id) or 0
    if short > 0 then out[#out + 1] = { item = id, n = short, name = it.name } end
  end
  return out
end

local function pkOf(items)
  local ids = {}
  for i, it in ipairs(type(items) == "table" and items or NONE) do ids[i] = tostring(it.item) end
  return "FETCH:" .. concat(ids, ",")
end

-- A fetch is done once all its items were with you in this run: what a later step uses up does not bring it back
-- need: a stop made for a need (#1336) is asked anew each time
function F.Have(items, need)
  if need then return #F.Missing(items) == 0 end
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  local pk = pkOf(items)
  if type(R) == "table" and type(R.had) == "table" and R.had[pk] then return true end
  if type(items) ~= "table" or #items == 0 or #F.Missing(items) > 0 then return false end
  if type(R) == "table" then
    R.had = type(R.had) == "table" and R.had or {}
    R.had[pk] = true
  end
  return true
end
function F.Done(e) return F.Have(e.items) end

-- The key in R.had of a fetch, buy or craft entry e; nil for any other
function F.HadKey(e)
  if e.t == "fetch" then return pkOf(e.items) end
  local id = (e.t == "buy" or e.t == "craft") and not e.till and tonumber(e.item)
  return id and format("%s:%d:%d", e.t, id, tonumber(e.n) or 1) or nil
end

-- A buy or craft entry e whose items were with you in this run: done, also once a later step used them up (#1336). ask:
-- look at the bags now. Two steps of one code for as many of the same item are told apart by the bags alone
function F.Got(e, ask)
  local id, n, k = tonumber(e.item), tonumber(e.n) or 1, F.HadKey(e)
  if not k or e.t == "fetch" then return false end
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  R = type(R) == "table" and R or nil
  if R and type(R.had) == "table" and R.had[k] then return true end
  if not ask or PC.WithYou(id) < n then return false end
  local twins = 0
  for _, o in ipairs(R and R.code and R.code.steps or NONE) do
    if o.t == e.t and tonumber(o.item) == id and (tonumber(o.n) or 1) == n and not o.over then twins = twins + 1 end
  end
  if R and twins < 2 then
    R.had = type(R.had) == "table" and R.had or {}
    R.had[k] = true
  end
  return true
end

-- How many of item id your bank held when it was last open; nil: never seen. The saved bank holds the keyring too
-- (container -1): a key on it is with you, never in the bank (#1336)
function F.InBank(id)
  local n = bankSaw(id)
  if not n then return nil end
  return n > 0 and max(0, n - onKeyring(id)) or 0
end

-- A fetch's items as one test: all of them with you
function F.Till(items)
  local of = {}
  for i, it in ipairs(items) do of[i] = { t = "item", item = tonumber(it.item), n = tonumber(it.n) or 1, name = it.name } end
  return { t = "all", of = of }
end

-- A fetch entry as a route step: a bank stop that only its items end (F.Place picks the bank; the author's place
-- stays). The bank was seen without them: the step says what is missing, at no place.
function F.Def(e)
  local items = type(e.items) == "table" and e.items or NONE
  local miss = F.Missing(items)
  if #miss == 0 then miss = items end
  local banked = true
  for _, it in ipairs(miss) do
    local n = F.InBank(it.item)
    if n and n < (tonumber(it.n) or 1) then banked = false end
  end
  local a = { type = "RUN", fetch = items, bank = banked or nil, till = F.Till(items), pk = pkOf(items),
    name = (banked and "Bank: take out " or "Get ") .. F.Words(miss), radius = 10 }
  a.note = e.text or (not banked and "not with you, and not in your bank when you last opened it") or a.name
  local m, x, y = tonumber(e.map), tonumber(e.x), tonumber(e.y)
  if m and x and y then a.map, a.x, a.y, a.fixed = m, x, y, true end
  return a
end

-- Your side's bankers (kind "bank") or auctioneers ("ah", in your capitals), one a map, in map order; nil while the town
-- index is not built
local function spots(kind)
  local L = DR.Live
  if not L then return nil end
  if not L.services and L.BuildServices then pcall(L.BuildServices, L) end
  if type(L.services) ~= "table" then return nil end
  local out = {}
  local caps = kind == "ah" and DR.Market and DR.Market.CAP_SIDE -- (a neutral house has its own prices)
  for map, list in pairs(L.services) do
    for _, n in ipairs((not caps or caps[map] and DR.Craft._.forMe(caps[map])) and list or NONE) do
      if n[kind] and n.x and n.y then out[#out + 1] = { map = map, x = n.x, y = n.y, npc = n.id, name = n.name } break end
    end
  end
  sort(out, function(p, q) return p.map < q.map end)
  return out
end

-- The place of list on the way: the one the route has already (is(s): a step at such a place) unless you stand on
-- another's map, one on a map the plan stops on anyway, else the least travel from here
function F.OnWay(list, here, stops, is)
  if not list or #list == 0 then return nil end
  local R, r = type(DingRushLog) == "table" and DingRushLog.lpOnly, Nav.route
  local kept
  for _, s in ipairs(is and type(R) == "table" and R.made and r and r.made == R.made and Nav.steps or NONE) do
    for _, b in ipairs(is(s) and hasPos(s) and list or NONE) do
      if here and b.map == here.map then return b end
      if b.map == s.map and b.x == s.x and b.y == s.y then kept = kept or b end
    end
  end
  if kept then return kept end
  local onWay, near = {}, {}
  if here then onWay[here.map] = true end
  for _, s in ipairs(stops or NONE) do if hasPos(s) then onWay[s.map] = true end end
  for _, b in ipairs(list) do if onWay[b.map] then near[#near + 1] = b end end
  if #near > 0 then list = near end
  local best, bs
  for _, b in ipairs(#list > 1 and here and list or NONE) do
    local sec = A.Leg(here, b, true)
    if sec and (not bs or sec < bs) then best, bs = b, sec end
  end
  return best or list[1]
end

function F.Bank(here, stops) return F.OnWay(spots("bank"), here, stops, function(s) return s.bank and not s.fixed end) end

-- The auction house of list's buys (#1336): the one an author's buy names, else the one on the way
function F.House(here, stops, list)
  for _, a in ipairs(list) do if a.ah and hasPos(a) then return a end end
  return F.OnWay(spots("ah"), here, stops, function(s) return s.ah end)
end

-- #1384: the objects called name (an anvil, a forge), one a map: the one the route's craft step is at, else the nearest
-- to a stop of the plan there (or to you); with none on such a map, the five nearest to you
local function stations(name, here, stops)
  local all = DR.Craft and DR.Craft.Stations and DR.Craft.Stations(name)
  if type(all) ~= "table" or #all == 0 then return nil end
  local R, r, keep, near = type(DingRushLog) == "table" and DingRushLog.lpOnly, Nav.route, nil, {}
  for _, s in ipairs(type(R) == "table" and R.made and r and r.made == R.made and Nav.steps or NONE) do
    if s.type == "CRAFT" and s.station == name and hasPos(s) then keep = keep or s end
  end
  for _, p in ipairs(stops or NONE) do if hasPos(p) then near[p.map] = near[p.map] or {}; near[p.map][#near[p.map] + 1] = p end end
  if here then near[here.map] = near[here.map] or {}; near[here.map][#near[here.map] + 1] = here end
  local by, out, any = {}, {}, false
  for _, b in ipairs(all) do
    local d = math.huge
    for _, p in ipairs(near[b.map] or NONE) do d = min(d, Nav.PointDistance(p, b) or math.huge) end
    if keep and b.map == keep.map and b.x == keep.x and b.y == keep.y then d = -1 end
    local o = by[b.map]
    if not o then o = {}; by[b.map] = o; out[#out + 1] = o end
    if not o.d or d < o.d then o.map, o.x, o.y, o.name, o.d = b.map, b.x, b.y, b.name, d end
    any = any or d < math.huge
  end
  if not any then -- (no map of the plan has one)
    for _, o in ipairs(out) do o.d = here and Nav.PointDistance(here, o) or math.huge end
    sort(out, function(p, q) if p.d ~= q.d then return p.d < q.d end return p.map < q.map end)
    for k = #out, 6, -1 do out[k] = nil end
  end
  sort(out, function(p, q) return p.map < q.map end)
  return out
end

-- The station called name on the way, as F.Bank picks a bank; nil: the data knows none
function F.Station(name, here, stops)
  return F.OnWay(stations(name, here, stops), here, stops, function(s) return s.type == "CRAFT" and s.station == name end)
end

-- The fetch steps of list (route steps or pool tasks) get their bank, its buys their auction house, a craft the station
-- its recipe needs (#1384); the list's other placed goals are the stops
function F.Place(list, here)
  local stops, todo, buys, crafts = {}, {}, {}, {}
  for _, a in ipairs(list) do
    if a.fetch then
      if a.bank and not a.fixed then todo[#todo + 1] = a end
    elseif a.ah and a.type == "BUY" and not a.pcHint and not hasPos(a) then buys[#buys + 1] = a
    elseif a.type == "CRAFT" and not a.pcHint and not hasPos(a) then
      if a.station == nil then a.station = a.item and DR.PlanPool.Items.Station(a.item) or false end
      if a.station then crafts[#crafts + 1] = a end
    elseif not a.pcHint and hasPos(a) then stops[#stops + 1] = a end
  end
  local h = #buys > 0 and F.House(here, stops, list) or nil
  for _, a in ipairs(h and buys or NONE) do a.map, a.x, a.y, a.npc = h.map, h.x, h.y, h.npc end
  if h then stops[#stops + 1] = h end
  local b = #todo > 0 and F.Bank(here, stops) or nil
  for _, a in ipairs(b and todo or NONE) do a.map, a.x, a.y, a.npc = b.map, b.x, b.y, b.npc end
  if b then stops[#stops + 1] = b end
  for _, a in ipairs(crafts) do
    local p = F.Station(a.station, here, stops)
    if p then
      a.map, a.x, a.y = p.map, p.x, p.y
      a.note = format("%s; at %s", tostring(a.note or a.name), a.station == "Anvil" and "an anvil" or "a " .. a.station:lower())
    end
  end
  DR.PlanPool.Items.Keep(list) -- #1336
  return list
end

---------------------------------------------------------------- the steps ahead
local TESTED = { ACCEPT = true, COMPLETE = true, TURNIN = true, BUY = true, BIND = true }
local tried = {} -- the steps a look made the route anew for, while they stay done: a builder that keeps one can't loop

-- Step s, ahead of NOW, is done by the game's word: its test, its items, its quest, its inn; never by where you stand
function F.Ahead(s)
  if s.pcHint or s.type == "NOTE" then return false end
  if s.fetch then return F.Have(s.fetch, s.need) end
  if s.till then return PC.GoalMet(s.till) end
  if type(s.get) ~= "table" and not TESTED[s.type] then return false end
  local probe = {}
  for k, v in pairs(s) do probe[k] = v end
  return Nav:Satisfied(probe, false, nil) and true or false
end

local function keyOf(s) return tostring(s.pk or A.SkipKey(s.pcI or 0, s)) end

-- A look found step s done ahead: the route is made anew, once for that step
function F.Stale(s)
  local k = keyOf(s)
  if not F.Ahead(s) then
    tried[k] = nil
    return false
  end
  if tried[k] then return false end
  tried[k] = true
  return true
end
function F.Forget() tried = {} end

-- A step of the code's route ahead of NOW is done and no look was made for it yet
function F.Any()
  local r, n = Nav.route, type(DingRushLog) == "table" and DingRushLog.nav
  if not (r and r.source == "code" and type(n) == "table") then return false end
  for j = (tonumber(n.step) or 1) + 1, #Nav.steps do
    local s = Nav.steps[j]
    if s.pcI and not tried[keyOf(s)] and F.Ahead(s) then return true end
  end
  return DR.PlanPool.Items.Moved() -- #1336
end

-- The bags, the inn or the log moved: one look at the steps ahead once things have settled; only a step done ahead
-- makes the route anew (the hints keep their own moments: a landing, a new zone, a hand-in)
local waiting
function F.Soon(why)
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  if waiting or not (type(R) == "table" and R.code) then return end
  waiting = true
  C_Timer.After(DR.PlanHold.K.LOOK_SEC, DR.Safe("plan steps ahead", function()
    waiting = nil
    if F.Any() then A.Refresh(why) end
  end))
end
for ev, why in pairs({ BAG_UPDATE_DELAYED = "your bags changed", HEARTHSTONE_BOUND = "your inn changed",
  QUEST_LOG_UPDATE = "your quest log changed", BANKFRAME_OPENED = "your bank was read" }) do
  DR:On(ev, function() F.Soon(why) end)
end
