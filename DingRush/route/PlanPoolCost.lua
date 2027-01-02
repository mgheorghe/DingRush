-- The task pool, part 4 (#1231): what an order costs in seconds (docs/ALGORITHM.md 4): the travel network's legs for this
-- character now (flight points, boats, ways), the Hearthstone's bind and cooldown, each task's own time, a run's wait and
-- clear. Then Pool.Items (#1336): what the steps need with you, as a bank stop, a buy or a craft.
local _, DR = ...
local Nav, PC, Pool = DR.Nav, DR.PlanCode, DR.PlanPool
local Cost = {}
Pool.Cost = Cost

local format, tonumber, ipairs, pcall = string.format, tonumber, ipairs, pcall
local max = math.max
local hasPos = Nav._.hasPos

local K = {
  ON = 1,            -- 0: today's order alone (nearest stop first, then 2-opt and or-opt)
  SLICE_MS = 3,      -- ms of a frame the search takes at most
  LNS_MS = 40,       -- ms of CPU one repair (four a search, #1335) or shift (two, #1338) takes at most, after the beam's Search.K.STAGE_MS
  LNS_TRIES = 200,   -- neighbourhoods tried at most
  LNS_STOPS = 5,     -- stops one try takes out at most
  LNS_FIRST = 4,     -- a pool's first search tries this many times as many neighbourhoods, in as much more time (#1383) ...
  LNS_FIRST_STOPS = 8, -- ... and takes out this many stops at most
  WAIT_SEC = 30,     -- a search waits this long at most for the travel network and your position (#1510)
  LNS_WORSE = 0.02,  -- a try this share dearer than the line in work is still gone on from, falling to 0
  GAIN_SEC = 120,    -- a running order is replaced only by one that saves more than this (route/PlanPoolHold.lua) ...
  GAIN_SHARE = 0.1,  -- ... and more than this share of the time left
  MOVES = 1,         -- 0: no travel move goes in
  BINDS = 2,         -- binds put in one order at most
  BIND_INNS = 3,     -- inns a search orders its line round, bound there, before it knows that it pays (#1417); 0: none
  BIND_GAIN = 120,   -- s a bind saves at least, its own time taken off
  FLY_GAIN = 120,    -- s a flight saves at least over the way on foot to be a step of its own
  MOVE_KEEP = 0.5,   -- a move in front of NOW stays while it saves this share of what it had to save to go in (#1525)
}
Pool.K = K

-- The seconds of doing route step or task x at its place: the plan bar's price (PC.Time.DoSec: a run by DR.Dungeon.Price
-- with its wait and risk), the router's own talk and hand-in seconds
function Cost.Work(x, level)
  local L = DR.Replan and DR.Replan.LIVE or {}
  if tonumber(x.sec) then return max(0, tonumber(x.sec)) end
  if x.type == "ACCEPT" then return tonumber(L.TALK_SEC) or 0 end
  if x.type == "TURNIN" then return tonumber(L.HANDIN_SEC) or 0 end
  local e = PC.RouteEntry(x)
  return e and PC.Time.DoSec(e, level or Nav.MyLevel()) or 0
end

-- The state an order starts from: { from, bind = the inn's spot with its name, hAt = s until the Hearthstone is ready, cd,
-- cast, spots, tc }. from nil: where you stand. One spot table a place, so legs are kept by the two places (tc[a][b]).
function Cost.State(from)
  local S = { spots = {}, tc = {}, hAt = 0 }
  if not from then
    local m, x, y = DR.Pos()
    if m and x and y then from = { map = m, x = x, y = y } end
  end
  S.from = Cost.Spot(S, from)
  local M = DR.Moves
  local ok, h = pcall(M.Hearth)
  if ok and h and h.bind and not M.Refused("move:hearth") then
    S.bind, S.bindName, S.hAt = Cost.Spot(S, h.bind), h.bind.name, h.cd
  end
  S.stone = ok and h ~= nil
  S.cd = tonumber(Nav.hearthDur) or 0
  if S.cd <= 0 then S.cd = M.C.HEARTH_CD end
  local TK = DR.TravelNet and DR.TravelNet.K or {} -- (the window's own two: what it takes is what is priced)
  S.cast, S.gain = TK.HEARTH_CAST or DR.Nodes.K.HEARTH_SEC, TK.HEARTH_GAIN or DR.Nodes.K.HEARTH_PEN
  return S
end

function Cost.Spot(S, p)
  if not (p and hasPos(p)) then return nil end
  local key = format("%s:%.1f:%.1f", p.map, p.x, p.y)
  local s = S.spots[key]
  if not s then s = { map = p.map, x = p.x, y = p.y, key = key }; S.spots[key] = s end
  return s
end

-- The seconds a -> b without the Hearthstone (S.pause runs before a leg not priced yet)
function Cost.Leg(S, a, b)
  if a == b or not (a and b) then return 0 end
  local row = S.tc[a]
  if not row then row = {}; S.tc[a] = row end
  local t = row[b]
  if not t then
    if S.pause then S.pause() end
    t = DR.Only.LegSec(a, b)
    row[b] = t
  end
  return t
end

-- Play line, a list of { at = spot or nil, w = seconds, bind = the name the Hearthstone is bound to there }, from state S.
-- The Hearthstone is used as the window does: when it is ready and beats the way by S.gain. each(k, leg, saved): the leg to
-- line[k]; saved: what the Hearthstone took off it, else nil. -> seconds
function Cost.Play(S, line, each)
  local leg, far = Cost.Leg, DR.Only.K.FAR_SEC
  local T, pos, bind, hAt = 0, S.from, S.bind, S.hAt
  for k = 1, #line do
    local el = line[k]
    local at = el.at
    if at then
      local t, saved = leg(S, pos, at), nil
      if bind and T >= hAt and t > S.cast + S.gain and t ~= far then -- (far: a leg nothing prices proves no gain)
        local h = S.cast + leg(S, bind, at)
        if h + S.gain < t then hAt, saved, t = T + S.cd, t - h, h end
      end
      if each then each(k, t, saved) end
      T, pos = T + t, at
    end
    T = T + el.w
    if el.bind and S.stone then bind = at or bind end
  end
  if S.exit then T = T + leg(S, pos, S.exit) end
  return T
end

-- The seconds of a list of tasks or route steps in that order, from a place (nil: where you are). For #1232 and #1240.
function Cost.Of(list, from, level)
  local S, line = Cost.State(from), {}
  for _, x in ipairs(list) do
    if not x.pcHint then
      line[#line + 1] = { at = Cost.Spot(S, x), w = Cost.Work(x, level), bind = x.type == "BIND" and (x.at or x.name) or nil }
    end
  end
  return Cost.Play(S, line)
end

---------------------------------------------------------------- #1336: what a step needs with you (`need:` lines, `bring`)
-- The needs of all steps are added up, then for each item: with you: nothing; in the bank: one bank stop; else a buy or a
-- craft, whichever costs less time and gold. Each is a task of the pool, before the steps that use it: the router orders it.
local I = {}
Pool.Items = I
local IK = {
  CRAFT_SEC = 3,   -- s one craft takes when the client does not say
  DEPTH = 3,       -- crafts in a row to make one item, at most
  STOPS = 12,      -- stops of the plan a new stop is tried between, when a buy is weighed against a craft
}
I.K = IK

local tostring, type, pairs, select = tostring, type, pairs, select
local min, ceil, concat, sort = math.min, math.ceil, table.concat, table.sort
local NONE = {}
local KEPT = { [1] = true, [2] = true, [4] = true, [13] = true } -- bags, weapons, armour, keys: one serves every step
local function list(v) return type(v) == "table" and v or NONE end

local function money(c) return (DR.Craft.Money(c):gsub(" 0[sc]$", "")) end
local function words(id, n, name) return PC.Fetch.Words({ { item = id, n = n, name = name } }) end
local function classOf(id)
  local f = C_Item and C_Item.GetItemInfoInstant
  local ok, c = pcall(function() return f and select(6, f(id)) end)
  return ok and tonumber(DR.Plain(c)) or nil
end
local function kept(id)
  if KEPT[classOf(id) or -1] then return true end
  return tonumber((select(8, DR.ItemInfo(id)))) == 1
end

-- Put needs onto step x: the same item or the gold asked twice for one task is the higher of the two
function I.Merge(x, bring)
  local out = {}
  for _, b in ipairs(list(x.bring)) do out[#out + 1] = b end
  for _, b in ipairs(list(bring)) do
    if b.t == "item" or b.t == "gold" then
      local had
      for i, o in ipairs(out) do
        if o.t == b.t and tonumber(o.item) == tonumber(b.item) then
          had, out[i] = true, { t = o.t, item = o.item, name = o.name or b.name, auto = o.auto and b.auto, n = max(tonumber(o.n) or 1, tonumber(b.n) or 1) }
        end
      end
      if not had then out[#out + 1] = { t = b.t, item = tonumber(b.item), n = tonumber(b.n) or 1, name = b.name, auto = b.auto } end
    end
  end
  x.bring = #out > 0 and out or nil
end

-- One entry's own list with the same item added up
local function own(bring)
  local out, at = {}, {}
  for _, b in ipairs(list(bring)) do
    local k = tostring(b.t) .. tostring(b.item)
    if at[k] then at[k].n = at[k].n + (tonumber(b.n) or 1)
    else at[k] = { t = b.t, item = b.item, name = b.name, n = tonumber(b.n) or 1 }; out[#out + 1] = at[k] end
  end
  return out
end

-- The quests of code v that take the item of its buy or craft line e: { { q, n = how many (nil: not known) } }, by quest;
-- nil when none does or something else may use the item too (#1373)
function I.Takers(e, v)
  local id = (e.t == "buy" or e.t == "craft") and not e.till and tonumber(e.item)
  if not (id and type(v) == "table") or PC.GoalIs(v.goal, "item") then return nil end
  local by, out = {}, {}
  for _, o in ipairs(list(v.steps)) do
    local quests = PC.QUEST[o.t] and { tonumber(o.q) } or o.t == "dungeon" and PC.RunQuests(o) or NONE
    local n
    for _, b in ipairs(own(o.bring)) do if b.t == "item" and tonumber(b.item) == id then n = b.n end end
    if n and not PC.QUEST[o.t] then return nil end
    if o.t == "craft" and tonumber(o.item) ~= id then
      local r = Pool.Reagents(tonumber(o.item))
      if not next(r) or r[id] or r[tostring(id)] then return nil end
    end
    for _, q in ipairs(quests) do
      q = tonumber(q)
      if n or I.Asked(q, id) then by[q] = max(by[q] or 0, n or I.Count(q, id) or 0) end
    end
  end
  for q, n in pairs(by) do out[#out + 1] = { q = q, n = n > 0 and n or nil } end
  sort(out, function(a, b) return a.q < b.q end)
  return #out > 0 and out or nil
end

-- What buy or craft e (a line of code v, or a pool's step with takes) brings is handed in already
function I.Spent(e, v)
  local all = e.takes or v and I.Takers(e, v)
  for _, t in ipairs(all or NONE) do if not Nav._.turnedIn(t.q) then return false end end
  return all ~= nil and #all > 0
end

-- n items over their takers, the open ones first: { [q] = how many }; what is over goes to those of unknown count, else to
-- a quest handed in (it is no longer wanted), else on top
local function over(n, takers)
  local out, rest, gone = {}, {}, nil
  for _, late in ipairs({ false, true }) do
    for _, t in ipairs(takers) do
      if (Nav._.turnedIn(t.q) and true or false) == late then
        out[t.q] = min(t.n or 0, n)
        n = n - out[t.q]
        if late then gone = gone or t.q end
        if not t.n then rest[#rest + 1] = t.q end
      end
    end
  end
  if #rest == 0 then rest[1] = gone or takers[1].q end
  for i, q in ipairs(rest) do
    local k = ceil(n / (#rest - i + 1))
    out[q], n = out[q] + k, n - k
  end
  return out
end

-- What the buy and craft lines of the pool's plans still have to bring: { [pid .. task key] = { n, takers } }; a line whose
-- quests are all handed in is done. P.most[key]: the items all plans want, one quest's counted once (#1373)
function I.Shares(P)
  local out, quests, free, any = {}, {}, {}, {}
  for _, p in ipairs(P.plans) do
    local lines, kinds = {}, {}
    for i, e in ipairs(PC.Routed(p.v) and p.v.steps or NONE) do
      if (e.t == "buy" or e.t == "craft") and tonumber(e.item) and not e.till then
        local k = Pool.Key(PC.Def(e))
        local l = lines[k] or { n = 0, takers = I.Takers(e, p.v), id = tonumber(e.item) }
        if not lines[k] then lines[k] = l; kinds[l.id] = (kinds[l.id] or 0) + 1 end
        l.n = l.n + (tonumber(e.n) or 1)
        if l.takers and I.Spent({ takes = l.takers }) then p.done[i] = true end
      end
    end
    for k, l in pairs(lines) do
      quests[k] = quests[k] or {}
      if not l.takers then free[k] = (free[k] or 0) + l.n
      else
        any[k] = true
        local s = { n = 0, takers = l.takers }
        for q, n in pairs(over(l.n, l.takers)) do
          if kinds[l.id] > 1 or not Nav._.turnedIn(q) then -- (bought and made: which quest had which is not known)
            s.n = s.n + n
            quests[k][q] = max(quests[k][q] or 0, n)
          end
        end
        out[p.pid .. k] = s
      end
    end
  end
  for k in pairs(any) do
    local n = free[k] or 0
    for _, m in pairs(quests[k]) do n = n + m end
    P.most[k] = n
  end
  return out
end

-- Task x's takers with those of one more line's share s; false: something else wants it too
function I.Takes(x, s)
  if x.takes == false or not s then return false end
  local out, seen = {}, {}
  for _, l in ipairs({ x.takes or NONE, s.takers }) do
    for _, t in ipairs(l) do if not seen[t.q] then seen[t.q] = true; out[#out + 1] = t end end
  end
  return out
end

function I.Asked(q, id) for _, it in ipairs(Pool.Runs.Asks(q).items) do if it == id then return true end end return false end
-- How many of item id quest q takes, from the quest data; nil: it does not say
function I.Count(q, id)
  local D = DR.Data and DR.Data.Quests and DR.Data.Quests()
  local ok, n = pcall(function() return D.Get(q, "objCounts")[3][id] end)
  return ok and tonumber(n) or nil
end

-- The needs of code entry e go to the route steps made of it. A `quest` line: what the quest asks for and gold to the
-- hand-in, any other item to its objectives (used up there), to the hand-in when it has none
function I.Attach(e, defs)
  local mode, q = PC.QUEST[e.t], tonumber(e.q)
  if not mode then
    if defs[1] and defs[1].type ~= "NOTE" then I.Merge(defs[1], own(e.bring)) end
    return
  end
  local by = {}
  for _, a in ipairs(defs) do if a.q == q then by[a.type] = a end end
  for _, b in ipairs(own(e.bring)) do
    local x
    if mode == "start" then x = by.ACCEPT
    elseif e.t == "objective" then x = by.COMPLETE
    elseif e.t == "turnin" or b.t == "gold" or I.Asked(q, b.item) then x = by.TURNIN
    elseif by.COMPLETE then x = by.COMPLETE
    elseif not Nav._.objectivesDone(q) then x = by.TURNIN end
    if x then I.Merge(x, { b }) end
  end
end

-- How many of item id quest q in your log asks for
local function wants(q, id)
  local ok, objs = pcall(function() return C_QuestLog.GetQuestObjectives(q) end)
  local name, one, n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id), nil, 0
  for _, o in ipairs(ok and list(objs) or NONE) do
    if o.type == "item" then
      if name and tostring(o.text):find(name, 1, true) then return tonumber(o.numRequired) or 1 end
      one, n = tonumber(o.numRequired), n + 1
    end
  end
  return n == 1 and one or 1
end

-- What quest q of your log is handed in with and lies in your bank, with no word of the plan (a delivery you banked)
local source = {}
local function banked(q)
  local out = {}
  if not (q and Nav._.inLog(q)) then return out end
  if source[q] == nil then
    local D = DR.Data and DR.Data.Quests and DR.Data.Quests()
    local ok, id = pcall(function() return D.Get(q, "sourceItemId") end)
    source[q] = ok and tonumber(id) or false
  end
  local ids = { source[q] or nil }
  for _, id in ipairs(Pool.Runs.Asks(q).items) do if id ~= source[q] then ids[#ids + 1] = id end end
  for _, id in ipairs(ids) do
    if (PC.Fetch.InBank(id) or 0) > 0 then
      local n = wants(q, id)
      if PC.WithYou(id) < n then out[#out + 1] = { t = "item", item = id, n = n, auto = true } end
    end
  end
  return out
end

-- The steps' needs added up: { { item, name, n, auto = only the bank is looked at, to = { step } } } in their order, and the
-- gold. A task counts once whoever asks; what is not used up (a key, a tool) serves every step but a hand-in
local function totals(steps)
  local out, by, gold, paid = {}, {}, 0, {}
  for _, x in ipairs(steps) do
    local who = x.q and "q" .. x.q or x.pk or tostring(x.pcI)
    for _, b in ipairs(list(x.bring)) do
      if b.t == "gold" then
        if not paid[who] then paid[who] = true; gold = gold + b.n end
      else
        local r = by[b.item]
        if not r then
          r = { item = b.item, users = {}, sum = 0, most = 0, auto = true, to = {} }
          by[b.item], out[#out + 1] = r, r
        end
        r.name, r.auto = r.name or b.name, r.auto and b.auto
        r.to[#r.to + 1] = x
        local d = b.n - (r.users[who] or 0)
        if d > 0 then
          r.users[who] = b.n
          if x.type ~= "TURNIN" and x.type ~= "CRAFT" and kept(b.item) then r.most = max(r.most, b.n) else r.sum = r.sum + d end
        end
      end
    end
  end
  for _, r in ipairs(out) do r.n = r.sum + r.most end
  return out, gold, by
end

-- What the plans' own steps bring of item id: with a fetch and with a buy or craft (so many in the bags), out of a run on
-- top; the buy or craft whose count can go up
local function given(steps, id)
  local fetch, buy, run, task = 0, 0, 0, nil
  for _, x in ipairs(steps) do
    if not x.need then
      if (x.type == "BUY" or x.type == "CRAFT") and tonumber(x.item) == id and not x.till then
        buy, task = max(buy, tonumber(x.count) or 1), task or x
      end
      for _, it in ipairs(list(x.fetch)) do if tonumber(it.item) == id then fetch = max(fetch, tonumber(it.n) or 1) end end
      local t = not x.fetch and list(x.till) or NONE
      for _, g in ipairs(t.t == "all" and list(t.of) or { t }) do
        if g.t == "item" and tonumber(g.item) == id then buy = max(buy, tonumber(g.n) or 1) end
      end
      for _, m in ipairs(x.type == "DUNGEON" and list(x.needs) or NONE) do
        if tonumber(m.item) == id and not tonumber(m.q) then run = run + (tonumber(m.n) or 1) end
      end
    end
  end
  return fetch, buy, run, task
end

---------------------------------------------------------------- buy or craft
local function placeKey(p) return format("%s:%.1f:%.1f", p.map, p.x, p.y) end

-- What one look at the needs shares: where you stand, the plan's stops, the places looked up
local function context(steps, base)
  local m, x, y = DR.Pos()
  local C = { base = base, stops = {}, at = {}, vend = {}, trips = {}, here = m and x and y and { map = m, x = x, y = y } or nil }
  for _, a in ipairs(steps) do
    if hasPos(a) and not a.pcHint then C.stops[#C.stops + 1] = a; C.at[placeKey(a)] = true end
  end
  C.house = PC.Fetch.House(C.here, C.stops, steps)
  C.bank = PC.Fetch.Bank(C.here, C.stops)
  return C
end

-- The seconds stop p adds to the plan: nothing where it stops anyway, else between the two stops where it costs the least
local function trip(C, p)
  local k = placeKey(p)
  if C.at[k] then return 0 end
  if not C.trips[k] then
    C.S = C.S or Cost.State(C.here)
    local S, best, a = C.S, nil, C.here and Cost.Spot(C.S, C.here)
    local to = Cost.Spot(S, p)
    for i = 1, min(#C.stops, IK.STOPS) + 1 do
      local b = i <= IK.STOPS and C.stops[i] and Cost.Spot(S, C.stops[i]) or nil
      local s = (a and Cost.Leg(S, a, to) or 0) + (b and Cost.Leg(S, to, b) - (a and Cost.Leg(S, a, b) or 0) or 0)
      if not best or s < best then best = s end
      a = b
      if not a then break end
    end
    C.trips[k] = max(0, best or 0)
  end
  return C.trips[k]
end

local function sellSec(e) return PC.Time.DoSec(e, Nav.MyLevel()) end

local function vendorOf(C, id)
  local v = C.vend[id]
  if v == nil then
    local find, Craft, at = DR.Setup and DR.Setup._ and DR.Setup._.patternVendors, DR.Craft, {}
    for _, s in ipairs(find and find({ item = id }) or NONE) do
      if Craft.Sells(tonumber(s.id), Craft.ItemWant(id)) ~= false then at[#at + 1] = { map = s.map, x = s.x, y = s.y, npc = tonumber(s.id), name = s.name } end
    end
    v = PC.Fetch.OnWay(at, C.here, C.stops) or false
    C.vend[id] = v
  end
  return v or nil
end

-- Can item id be on the auction house: bound when picked up and quest items never; the client has not loaded it yet: only
-- with a price, else nil, and the route is looked at again when it comes
local asking, came = {}, false
local function tradable(id)
  local bind = tonumber(DR.Plain((select(14, DR.ItemInfo(id)))))
  if bind == 1 or bind == 4 or classOf(id) == 12 then return false end
  if bind or DR.Craft.AHPrice(id) then return true end
  asking[id] = true
  return nil
end
DR:On("GET_ITEM_INFO_RECEIVED", function(_, id, ok)
  if not (ok and id and asking[id]) then return end
  asking[id], came = nil, true
  PC.Fetch.Soon("an item was loaded")
end)
I.Tradable = tradable

-- The recipes you know that make item id: { { spell, prof, made, reagents } }; a smelt your Mining is high enough for
local function recipes(id)
  local out, Craft = {}, DR.Craft
  local seen = {}
  for prof, book in pairs(list(type(DingRushLog) == "table" and DingRushLog.recipes)) do
    seen[prof] = true
    for spell, r in pairs(list(list(book).recipes)) do
      if type(r) == "table" and tonumber(r.product) == id and r.learned ~= false and next(list(r.reagents)) then
        out[#out + 1] = { spell = tonumber(spell) or 0, prof = prof, made = max(1, tonumber(r.made) or 1), reagents = r.reagents,
          station = Craft.StationFor and Craft.StationFor(prof, spell) or nil } -- #1384
      end
    end
  end
  local sm = not seen.Mining and list(Craft.SMELT)[id]
  if sm and (Craft.ProfRank("Mining") or 0) >= sm.skill then
    out[#out + 1] = { spell = sm.spell, prof = "Mining", made = sm.made or 1, reagents = sm.reagents, station = "Forge" }
  end
  sort(out, function(a, b) return a.spell < b.spell end)
  return out
end
-- #1384: the station the craft of item id needs by a recipe you know ("Anvil", "Forge"; nil: none); is one known at all
function I.Station(id) local r = recipes(tonumber(id) or 0)[1]; return r and r.station or nil end
function I.Known(id) return recipes(tonumber(id) or 0)[1] ~= nil end
-- The station of that name on the way of the look C (PC.Fetch.Station), looked up once
local function stationAt(C, name)
  C.stations = C.stations or {}
  if C.stations[name] == nil then C.stations[name] = PC.Fetch.Station(name, C.here, C.stops) or false end
  return C.stations[name] or nil
end

-- The seconds of one craft; nil when a cooldown keeps you from n of them now (a transmute is one, once it is ready)
local function craftSec(spell, n)
  local ok, cd = pcall(function() return GetSpellBaseCooldown and GetSpellBaseCooldown(spell) end)
  if ok and (tonumber(DR.Plain(cd)) or 0) > 60000 then
    if n > 1 then return nil end
    local okC, c, d = pcall(function() return (C_Spell and C_Spell.GetSpellCooldown or GetSpellCooldown)(spell) end)
    if okC and type(c) == "table" then c, d = c.startTime, c.duration end
    if okC and (tonumber(DR.Plain(c)) or 0) > 0 and (tonumber(DR.Plain(d)) or 0) > 60 then return nil end
  end
  local okS, i = pcall(function() return C_Spell.GetSpellInfo(spell) end)
  local ms = okS and type(i) == "table" and tonumber(DR.Plain(i.castTime))
  return ms and ms > 0 and ms / 1000 or IK.CRAFT_SEC
end

local best -- (a craft asks it for its reagents)

local function craftWay(C, id, n, r, depth, chain)
  local crafts = ceil(n / r.made)
  local one = craftSec(r.spell, crafts)
  if not one then return nil end
  local w = { how = "craft", gold = 0, work = one * crafts, at = {}, crafts = crafts, r = r }
  local st = r.station and stationAt(C, r.station) -- (#1384: the way to its anvil or forge is part of what it costs)
  if st then w.at[placeKey(st)] = st end
  chain[id] = true
  for it, per in pairs(r.reagents) do
    it = tonumber(it)
    local need, bank = (tonumber(per) or 1) * crafts, PC.Fetch.InBank(it) or 0
    local taken = C.base[it] and C.base[it].n or 0
    local bags = max(0, PC.WithYou(it) - taken)
    local free = max(0, PC.WithYou(it) + bank - taken)
    if bags < need and free > bags and C.bank then w.at[placeKey(C.bank)] = C.bank end
    if need > free then
      local s = not chain[it] and depth < IK.DEPTH and best(C, it, need - free, depth + 1, chain)
      if not s then chain[id] = nil return nil end
      w.gold = w.gold and s.gold and w.gold + s.gold
      w.work = w.work + s.work
      for k, p in pairs(s.at) do w.at[k] = p end
    end
  end
  chain[id] = nil
  return w
end

-- The seconds way w costs, its gold at what a second of your time is worth
local function worth(C, w)
  if not w.sec then
    local sec = w.work
    for _, p in pairs(w.at) do sec = sec + trip(C, p) end
    w.sec = sec + (w.gold and DR.Plan.CopperSec(w.gold, Nav.MyLevel(), "nodes") or 0)
  end
  return w.sec
end

-- The cheapest way to n of item id by time and gold: { how = "ah" | "vendor" | "craft", gold (nil: no price known), work,
-- at = { places } }, or nil. A way with a price goes before one with none
function best(C, id, n, depth, chain)
  local Craft, ways = DR.Craft, {}
  local v, vp = vendorOf(C, id), Craft.VendorPrice(id)
  if v then
    ways[1] = { how = "vendor", gold = vp and vp * n, each = vp, work = sellSec({ t = "buy" }), at = { [placeKey(v)] = v }, v = v }
  end
  if C.house and tradable(id) then
    local p, from = Craft.AHPrice(id)
    ways[#ways + 1] = { how = "ah", gold = p and p * n, each = p, from = from, work = sellSec({ t = "buy", from = "ah" }), at = { [placeKey(C.house)] = C.house } }
  end
  for _, r in ipairs(recipes(id)) do ways[#ways + 1] = craftWay(C, id, n, r, depth or 1, chain or {}) end
  local w
  for _, o in ipairs(ways) do
    if not w then w = o
    elseif (o.gold ~= nil) ~= (w.gold ~= nil) then if o.gold then w = o end
    elseif worth(C, o) < worth(C, w) then w = o end
  end
  return w
end
I.Best = function(steps, id, n) return best(context(steps, {}), id, n) end

---------------------------------------------------------------- the tasks
-- Task a serves steps to: their plans and lines, the first one's place in the list
local function serve(a, to)
  a.need, a.feeds, a.after, a.plans, a.lines = true, a.feeds or {}, {}, a.plans or {}, a.lines or {}
  for _, x in ipairs(to) do
    a.feeds[#a.feeds + 1] = x.pk
    for _, pid in ipairs(list(x.plans)) do
      if not a.lines[pid] then a.plans[#a.plans + 1] = pid; a.lines[pid] = { x.lines[pid][1] }
      else a.lines[pid][1] = min(a.lines[pid][1], x.lines[pid][1]) end
    end
  end
  return a
end

local function buyTask(r, n, target, w)
  local e = { t = "buy", item = r.item, n = target, name = r.name, from = w.how == "ah" and "ah" or nil }
  local cost = w.each and format("%s%s each", w.how == "ah" and "about " or "", money(w.each)) or "no price known"
  if w.how == "vendor" then e.map, e.x, e.y, e.npc = w.v.map, w.v.x, w.v.y, w.v.npc end
  e.text = format("buy %d %s, %s", n, w.how == "ah" and "at the auction house" or "from " .. tostring(w.v.name or "a vendor"), cost)
  local a = PC.Def(e)
  a.pk, a.each = "NEED:BUY:" .. r.item, w.each
  return a
end

local function craftTask(r, target, w)
  local cost = w.gold == nil and "no price known for all it takes" or w.gold > 0 and format("about %s for what it takes", money(w.gold)) or "you have what it takes"
  local a = PC.Def({ t = "craft", item = r.item, n = target, name = r.name, prof = w.r.prof,
    text = format("%s: make %s, %s", tostring(w.r.prof), words(r.item, w.crafts * w.r.made, r.name), cost) })
  a.pk, a.station = "NEED:CRAFT:" .. r.item, w.r.station or false
  local bring = {}
  for it, per in pairs(w.r.reagents) do bring[#bring + 1] = { t = "item", item = tonumber(it), n = (tonumber(per) or 1) * w.crafts } end
  sort(bring, function(p, q) return p.item < q.item end)
  I.Merge(a, bring)
  return a
end

local function whyNot(id)
  if PC.Fetch.InBank(id) == nil then return "not with you; open your bank once, it was never seen" end
  local can = tradable(id)
  if can == nil then return "not with you or in your bank; the game has not said yet if it can be bought" end
  if not can then return "not with you or in your bank, and it can't be bought" end
  return "not with you or in your bank, and no way to buy or make it is known"
end

local function missing(r, n, why)
  for _, x in ipairs(r.to) do
    x.miss = x.miss or {}
    x.miss[#x.miss + 1] = format("%s (%s)", words(r.item, n, r.name), why)
  end
end

-- One round over the needs of steps and of the crafts so far -> the tasks they take
local function round(steps, crafts, C, choice, fixed, skip)
  local all, out, bank = {}, {}, { items = {}, to = {} }
  for _, x in ipairs(steps) do all[#all + 1] = x; x.miss = nil end
  for _, x in ipairs(crafts) do all[#all + 1] = x end
  for _, r in ipairs((totals(all))) do
    local id, have = r.item, PC.WithYou(r.item)
    local fetch, buy, run, task = given(steps, id)
    local goal = r.n - run
    local base = max(have, fetch)
    local take = min(max(0, (PC.Fetch.InBank(id) or 0) - (base - have)), max(0, goal - base))
    if take > 0 then
      bank.items[#bank.items + 1] = { item = id, n = base + take, name = r.name }
      for _, x in ipairs(r.to) do bank.to[#bank.to + 1] = x end
    end
    local short = goal - max(base + take, buy)
    if short > 0 and task then
      task.count, short = goal, 0
      if task.get then task.getN = goal end
    end
    if short > 0 and not r.auto then
      local w = choice[id]
      if not (fixed and w) then w = best(C, id, short); choice[id] = w end
      if w and fixed and w.r then w.crafts = ceil(short / w.r.made) end
      local a = w and serve(w.r and craftTask(r, goal, w) or buyTask(r, short, goal, w), r.to)
      if a and not skip(a) then out[#out + 1] = a
      else missing(r, short, a and "you skipped it" or whyNot(id)) end
    end
  end
  if #bank.items > 0 then
    local a = PC.Fetch.Def({ items = bank.items })
    local ids = {}
    for i, it in ipairs(bank.items) do ids[i] = it.item end
    a.pk = "NEED:BANK:" .. concat(ids, ",")
    serve(a, bank.to)
    if skip(a) then for _, it in ipairs(bank.items) do missing({ item = it.item, name = it.name, to = bank.to }, it.n, "in your bank, you skipped the stop") end
    else table.insert(out, 1, a) end
  end
  return out
end

-- The tasks the needs of steps take. skip(a): you skipped that one
function I.Tasks(steps, skip)
  local any = false
  for _, x in ipairs(steps) do
    if x.type == "TURNIN" then
      local auto = {}
      for _, b in ipairs(banked(x.q)) do
        local said = false
        for _, y in ipairs(steps) do for _, o in ipairs(y.q == x.q and list(y.bring) or NONE) do said = said or o.item == b.item end end
        if not said then auto[#auto + 1] = b end
      end
      if #auto > 0 then I.Merge(x, auto) end
    end
    any = any or x.bring ~= nil
  end
  if not any then return NONE end
  local _, _, base = totals(steps)
  local C, choice, crafts, out, sig = context(steps, base), {}, NONE, nil, nil
  for k = 1, IK.DEPTH + 2 do
    out = round(steps, crafts, C, choice, k > 2, skip)
    crafts = {}
    local now = {}
    for _, a in ipairs(out) do
      if a.type == "CRAFT" then crafts[#crafts + 1] = a; now[#now + 1] = a.item .. "x" .. #a.bring .. ":" .. a.bring[1].n end
      if k == 1 and base[a.item or 0] and C.house and a.ah then C.at[placeKey(C.house)] = true end -- (you go there anyway)
    end
    now = concat(now, ",")
    if k > 1 and now == sig then break end
    sig = now
  end
  return out
end

-- The needs of pool P as tasks of it. skip: { [pk] = true }
function I.Add(P, skip)
  for _, a in ipairs(I.Tasks(P.tasks, function(a) return skip[a.pk] end)) do
    P.byKey[a.pk] = a
    P.tasks[#P.tasks + 1] = a
  end
  I.Say(P.tasks)
end

-- A need's entry is over: its items are with you, or no step that wants them is left (used up, handed in without them)
function I.Done(e)
  if e.items then if #PC.Fetch.Missing(e.items) == 0 then return true end
  elseif PC.WithYou(e.item) >= (tonumber(e.n) or 1) then return true end
  local R = DingRushLog.lpOnly
  local for1 = {}
  for _, k in ipairs(list(e.feeds)) do for1[k] = true end
  if not (R and R.code) or not next(for1) then return false end
  for _, o in ipairs(R.code.steps) do if o.pk and for1[o.pk] and not (o.over or PC.Adapt.EntryDone(o)) then return false end end
  return true
end

---------------------------------------------------------------- gold, and the words on a step
-- The gold the steps take: { need = what the steps ask, buy = what is to buy at known prices, none = { items with no price },
-- total, have, short }
function I.Gold(steps)
  local _, need = totals(steps)
  local g = { need = need, buy = 0, none = {}, have = GetMoney and tonumber(DR.Plain(GetMoney())) or 0 }
  for _, x in ipairs(steps) do
    local id = x.type == "BUY" and tonumber(x.item)
    local n = id and max(0, (tonumber(x.count) or 1) - PC.WithYou(id) - (x.need and PC.Fetch.InBank(id) or 0)) or 0
    if n > 0 then
      local p = x.each or x.ah and DR.Craft.AHPrice(id) or not x.ah and DR.Craft.VendorPrice(id) or nil
      if p then g.buy = g.buy + p * n else g.none[#g.none + 1] = words(id, 1, x.name) end
    end
  end
  g.total = g.need + g.buy
  g.short = max(0, g.total - g.have)
  return g
end

-- "Gold: 214g in all, you have 80g: 134g short"; nil when the purse is enough
function I.GoldText(g)
  if g.short <= 0 then return nil end
  local s = format("Gold: %s in all, you have %s: %s short", money(g.total), money(g.have), money(g.short))
  if #g.none > 0 then s = s .. format(" (no price known for %s)", concat(g.none, ", ")) end
  return s
end

-- What is missing and the gold go into the hint of the steps. -> the gold, or nil: no needs
function I.Say(steps)
  local any = false
  for _, x in ipairs(steps) do any = any or x.bring ~= nil end
  if not any then return nil end
  local g = I.Gold(steps)
  local short = I.GoldText(g)
  for _, x in ipairs(steps) do
    local pay
    for _, b in ipairs(list(x.bring)) do if b.t == "gold" then pay = b.n end end
    if x.said == nil and (pay or x.miss or x.need) then x.said = x.hint or false end -- (the author's own words)
    if x.said ~= nil then
      local t = {}
      if x.said then t[1] = x.said end
      if x.miss then t[#t + 1] = "Missing: " .. concat(x.miss, "; ") end
      if pay then t[#t + 1] = "Takes " .. money(pay) end
      if short and (pay or x.need and x.type == "BUY") then t[#t + 1] = short end
      x.hint = #t > 0 and concat(t, ". ") or nil
    end
  end
  return g
end

-- A pasted code's needs, nothing saved: { gold = text or nil, miss = { [line] = text } }
function I.Look(v)
  local out, any = { miss = {} }, false
  for _, e in ipairs(v.steps) do any = any or e.bring ~= nil end
  if not any then return out end
  local live = DingRushLog.lpOnly
  DingRushLog.lpOnly = nil
  local ok, P = pcall(Pool.Build, { { pid = "look", name = v.name, v = v, done = {} } }, {}, {})
  DingRushLog.lpOnly = live
  if not ok then DR:Error("plan needs", P) return out end
  out.gold = I.GoldText(I.Gold(P.tasks))
  for _, x in ipairs(P.tasks) do
    if x.miss then for _, i in ipairs(x.lines.look or NONE) do out.miss[i] = "missing " .. concat(x.miss, "; ") end end
  end
  return out
end

---------------------------------------------------------------- live
local kept0 = {} -- item -> { short, bank }: what the route now was made on

local function ahead()
  local r, n, out = Nav.route, type(DingRushLog) == "table" and DingRushLog.nav, {}
  if not (r and r.source == "code" and type(n) == "table") then return out end
  for j = tonumber(n.step) or 1, #Nav.steps do
    local s = Nav.steps[j]
    if not s.pcHint and not (s.q and Nav._.turnedIn(s.q)) then out[#out + 1] = s end
  end
  return out
end

-- The route is made of these steps (PC.Fetch.Place): what their needs lacked
function I.Keep(steps)
  kept0, came = {}, false
  for _, r in ipairs((totals(steps))) do kept0[r.item] = { short = PC.WithYou(r.item) < r.n, bank = PC.Fetch.InBank(r.item) or 0 } end
end

-- A need came up or was met since the route was made: an item left you, one that was missing is there, the bank has more
function I.Moved()
  if came then return true end
  local steps = ahead()
  for _, x in ipairs(steps) do
    if x.type == "TURNIN" then
      for _, b in ipairs(banked(x.q)) do if not kept0[b.item] then return true end end
    end
  end
  for _, r in ipairs((totals(steps))) do
    local k, short, miss = kept0[r.item], PC.WithYou(r.item) < r.n, false
    for _, x in ipairs(r.to) do miss = miss or x.miss ~= nil end
    if k and (short and not k.short or not short and k.short and miss or short and (PC.Fetch.InBank(r.item) or 0) > k.bank) then return true end
  end
  return false
end

DR:On("PLAYER_MONEY", DR.Safe("plan gold", function() I.Say(ahead()) end))
