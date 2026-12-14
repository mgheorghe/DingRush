-- DingRush: the sub-router registry: sub-routers propose bundles of actions; the main router (Nodes:Place) places
-- and prices them into one route and keeps the plan's books.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)

local Routers = { list = {}, by = {} }
DR.Routers = Routers

local format, tostring, tonumber, type, pairs, ipairs = string.format, tostring, tonumber, type, pairs, ipairs
local tsort, tconcat = table.sort, table.concat

Routers.BUDGET = { ms = 30, bundles = 3 } -- per sub-router a plan (4.4); the quest sub-router is not capped
Routers.DEPTH = 2                        -- a sub-router asks another through CostToGo at most this deep
-- what a bundle or an offer must never carry: its value is the main router's (Value.Of), not the proposer's
local VALUE_FIELDS = { "v", "sv", "value", "parts", "xpe" }

local function RP() return DR.Replan end
local function pause()
  local R = RP()
  local h = R and R.LiveHelp
  if h and h.pause then h.pause() end
end

---------------------------------------------------------------------------
-- The registry
---------------------------------------------------------------------------
local function noOffers() return {} end
local function noCost() return nil end

-- Add (or replace, by key) a sub-router r. -> r. Fields: key, order (lowest first); Propose(ctx) its bundles, best first (in the
-- plan's coroutine: may yield via ctx.pause, never in a pcall); Near(ctx, near) tactical offers in reach (no data walks);
-- CostToGo(goal, ctx) seconds, copper, steps, confidence from here, or nil; Price { component = fn } for Value.Of
function Routers:Register(r)
  assert(type(r) == "table", "Routers:Register: a table")
  assert(type(r.key) == "string" and r.key ~= "", "Routers:Register: a key")
  assert(type(r.Propose) == "function", "Routers:Register: " .. r.key .. " has no Propose")
  r.order = type(r.order) == "number" and r.order or 100
  r.Near = type(r.Near) == "function" and r.Near or noOffers
  r.CostToGo = type(r.CostToGo) == "function" and r.CostToGo or noCost
  r.Price = type(r.Price) == "table" and r.Price or {}
  if self.by[r.key] then self:Unregister(r.key) end
  self.by[r.key] = r
  self.list[#self.list + 1] = r
  tsort(self.list, function(a, b) if a.order ~= b.order then return a.order < b.order end return a.key < b.key end)
  return r
end

function Routers:Unregister(key)
  local r = self.by[key]
  if not r then return nil end
  self.by[key] = nil
  for i = #self.list, 1, -1 do if self.list[i] == r then table.remove(self.list, i) end end
  return r
end

function Routers:Get(key) return self.by[key] end

-- The sub-routers by order (the list itself: read, don't change it).
function Routers:List() return self.list end

---------------------------------------------------------------------------
-- The contract: a well-formed bundle and offer
---------------------------------------------------------------------------
local function inRange(v, lo, hi) return type(v) == "number" and v == v and (not lo or v >= lo) and (not hi or v <= hi) end

local function noValue(t, what)
  for _, f in ipairs(VALUE_FIELDS) do
    if t[f] ~= nil then return false, format("%s carries a value (%s): the main router prices it", what, f) end
  end
  return true
end

local function checkDelta(d)
  if type(d) ~= "table" then return false, "delta is not a table" end
  for _, f in ipairs({ "xp", "copper", "slots", "speed" }) do
    if d[f] ~= nil and not inRange(d[f]) then return false, "delta." .. f .. " is not a number" end
  end
  for _, f in ipairs({ "skill", "atoms" }) do
    if d[f] ~= nil and type(d[f]) ~= "table" then return false, "delta." .. f .. " is not a table" end
  end
  return true
end

-- Is b a well-formed bundle of sub-router `key` (nil: any)? true, or false and why. A bundle carries scorer items and the state
-- changes they cause, never a value: { id, src, kind, items, delta = { xp, copper, skill, atoms, slots, speed }, t, sd, conf,
-- res, window = { levelLo, levelHi, after, before }, excl, again, why }
function Routers.Check(b, key)
  if type(b) ~= "table" then return false, "not a table" end
  if type(b.id) ~= "string" or b.id == "" then return false, "no id" end
  local id = b.id
  if type(b.src) ~= "string" or (key and b.src ~= key) then return false, id .. ": src is not " .. tostring(key) end
  if type(b.kind) ~= "string" or b.kind == "" then return false, id .. ": no kind" end
  if type(b.items) ~= "table" then return false, id .. ": items is not a table" end
  for k, it in ipairs(b.items) do
    if type(it) ~= "table" then return false, format("%s: item %d is not a table", id, k) end
    -- nor do its items: it.v is the main router's, from Value.Of (D1)
    if it.v ~= nil or it.vp ~= nil then return false, format("%s: item %d carries a value (v): the main router prices it", id, k) end
    if it.w ~= nil and not inRange(it.w, 0) then return false, format("%s: item %d has a bad w", id, k) end
    if it.x ~= nil and not inRange(it.x) then return false, format("%s: item %d has a bad x", id, k) end
    if it.pos ~= nil and type(it.pos) ~= "table" then return false, format("%s: item %d has a bad pos", id, k) end
  end
  local ok, why = checkDelta(b.delta)
  if not ok then return false, id .. ": " .. why end
  if not inRange(b.t, 0) then return false, id .. ": t is not seconds" end
  if not inRange(b.sd, 0) then return false, id .. ": sd is not seconds" end
  if not inRange(b.conf, 0, 1) then return false, id .. ": conf is not in 0..1" end
  if type(b.res) ~= "table" then return false, id .. ": res is not a table" end
  if b.res.copper ~= nil and not inRange(b.res.copper) then return false, id .. ": res.copper is not a number" end
  if type(b.window) ~= "table" then return false, id .. ": window is not a table" end
  if b.excl ~= nil and type(b.excl) ~= "string" then return false, id .. ": excl is not a group name" end
  if type(b.again) ~= "boolean" then return false, id .. ": again is not a boolean" end
  if b.why ~= nil and type(b.why) ~= "string" then return false, id .. ": why is not text" end
  if b.build ~= nil and type(b.build) ~= "function" then return false, id .. ": build is not a function" end
  ok, why = noValue(b, id)
  if not ok then return false, why end
  return true
end

-- Is o a well-formed tactical offer of sub-router `key` (nil: any)?
function Routers.CheckOffer(o, key)
  if type(o) ~= "table" then return false, "not a table" end
  if type(o.id) ~= "string" or o.id == "" then return false, "no id" end
  local id = o.id
  if type(o.src) ~= "string" or (key and o.src ~= key) then return false, id .. ": src is not " .. tostring(key) end
  if type(o.kind) ~= "string" or o.kind == "" then return false, id .. ": no kind" end
  if o.pos ~= nil and not (type(o.pos) == "table" and o.pos.map and inRange(o.pos.x) and inRange(o.pos.y)) then
    return false, id .. ": pos is not {map, x, y}"
  end
  if not inRange(o.t, 0) then return false, id .. ": t is not seconds" end
  if not inRange(o.conf, 0, 1) then return false, id .. ": conf is not in 0..1" end
  local ok, why = checkDelta(o.delta)
  if not ok then return false, id .. ": " .. why end
  if o.why ~= nil and type(o.why) ~= "string" then return false, id .. ": why is not text" end
  return noValue(o, id)
end

-- A bundle with the contract's defaults filled in (f: the fields a sub-router knows).
function Routers.Bundle(f)
  local b = {}
  for k, v in pairs(f or NO_LIST) do b[k] = v end
  b.items = b.items or {}
  b.delta = b.delta or {}
  b.t, b.sd, b.conf = b.t or 0, b.sd or 0, b.conf or 1
  b.res = b.res or {}
  b.window = b.window or {}
  if b.again == nil then b.again = false end
  return b
end

-- The plan's snapshot for the sub-routers (one per plan; read it, don't change it). P is the placement of Nodes:Place.
function Routers:Context(P)
  local env, hc = P.env or {}, P.hc or {}
  local seq = P.seq or {}
  local quests, stops = {}, {}
  if type(env.here) == "table" then stops[1] = env.here end
  for k, it in ipairs(seq) do
    quests[k] = it
    if type(it.pos) == "table" then stops[#stops + 1] = it.pos end
  end
  local R = RP()
  local L = R and R.live
  local N = DR.Nodes
  return { level = env.level, xpLeft = hc.xpLeft, here = env.here, anchor = env.anchor, alt = env.alt and true or false,
    head = env.head, seq = seq, quests = quests, stops = stops, lam = P.lamP, hurdle = hc.lam,
    sit = L and L.sit or nil, prefs = type(DingRushLog) == "table" and DingRushLog.prefs or nil,
    Travel = N and N.Travel, pause = pause, budget = { ms = self.BUDGET.ms, bundles = self.BUDGET.bundles },
    place = P, info = P.info, memo = {}, depth = 0 }
end

-- Every sub-router's bundles for this plan, in the registry's order. A bundle that breaks the contract is left
-- out (ctx.info.skip["router:<key>"] says why); at most ctx.budget.bundles a sub-router (r.uncapped: all).
function Routers:Propose(ctx)
  local out = {}
  local cap = ctx.budget and ctx.budget.bundles or self.BUDGET.bundles
  for _, r in ipairs(self.list) do
    local got = r.Propose(ctx) or {}
    local n = 0
    for _, b in ipairs(got) do
      local ok, why = Routers.Check(b, r.key)
      if not ok then
        if ctx.info then
          ctx.info.skip = ctx.info.skip or {}
          ctx.info.skip["router:" .. r.key] = why
        end
      elseif r.uncapped or n < cap then
        n = n + 1
        out[#out + 1] = b
      end
    end
  end
  return out
end

-- Every sub-router's tactical offers (well-formed ones only), in order.
function Routers:Near(ctx, near)
  local out = {}
  for _, r in ipairs(self.list) do
    for _, o in ipairs(r.Near(ctx or {}, near or {}) or NO_LIST) do
      if Routers.CheckOffer(o, r.key) then out[#out + 1] = o end
    end
  end
  return out
end

local function goalKey(goal)
  if type(goal) ~= "table" then return tostring(goal) end
  local keys = {}
  for k in pairs(goal) do keys[#keys + 1] = tostring(k) end
  tsort(keys)
  local parts = {}
  for _, k in ipairs(keys) do parts[#parts + 1] = k .. "=" .. tostring(goal[k]) end
  return tconcat(parts, ",")
end

-- What `goal` costs from here, by sub-router `key`: sec, copper, steps, conf (nil: it can't say). Memoised for
-- the plan (ctx.memo); a sub-router asking another goes at most Routers.DEPTH deep.
function Routers:CostToGo(key, goal, ctx)
  local r = self.by[key]
  if not r then return nil end
  ctx = ctx or {}
  local depth = ctx.depth or 0
  if depth >= self.DEPTH then return nil end
  local memo = ctx.memo
  local mk = key .. "|" .. goalKey(goal)
  if memo and memo[mk] then local m = memo[mk]; return m[1], m[2], m[3], m[4] end
  ctx.depth = depth + 1
  local sec, copper, steps, conf = r.CostToGo(goal, ctx)
  ctx.depth = depth
  if memo then memo[mk] = { sec, copper, steps, conf } end
  return sec, copper, steps, conf
end

---------------------------------------------------------------------------
-- Pricing
---------------------------------------------------------------------------
local function addParts(into, parts)
  for k, x in pairs(type(parts) == "table" and parts or NO_LIST) do
    if type(x) == "number" and x ~= 0 then into[k] = (into[k] or 0) + x end
  end
  return into
end

-- The main router's price of bundle b at state ({level, lam}): Value.Of(b.delta, state). A v4 bundle: b.sv, b.parts are
-- Value.Of's, and the value goes on its last item (it.v, it.vp) before it is tried. A v3 builder's bundle (b.build) priced its
-- own items and counts its copper itself; Value.Of's parts are kept as b.held, not added again. Returns b.sv, b.parts.
function Routers.Price(b, state)
  local V = DR.Value
  local sv, parts = 0, {}
  if V and V.Of then sv, parts = V.Of(type(b.delta) == "table" and b.delta or {}, state) end
  local own = addParts({}, parts)
  local items = b.items or {}
  if b.build then
    b.held = own
    sv, own = 0, {}
    for _, it in ipairs(items) do
      sv = sv + (it.v or 0)
      addParts(own, it.vp)
    end
  elseif sv ~= 0 and items[#items] then
    local it = items[#items]
    it.v = (it.v or 0) + sv
    it.vp = addParts(type(it.vp) == "table" and it.vp or {}, own)
  end
  b.sv, b.parts = sv, own
  return sv, own
end

-- A v3 builder's bundle: run the builder (it places its node with Place:Try), then read what it put in.
local function placeV3(P, b)
  local seen = {}
  for _, it in ipairs(P.seq) do seen[it] = true end
  local n0 = #P.info
  b.at = nil
  b.build(P)
  local items, t, xp, copper, keep = {}, 0, 0, 0, 1
  for k, it in ipairs(P.seq) do
    if not seen[it] then
      items[#items + 1] = it
      it.src = it.src or b.src -- the sub-router it came from, for the ledger
      b.at = b.at or k
      t, xp = t + (it.w or 0), xp + (it.x or 0)
      local s = type(it.s) == "table" and it.s or {}
      if type(s.cost) == "number" then copper = copper - s.cost end
      if type(it.speed) == "number" then keep = keep * (1 - it.speed) end
    end
  end
  b.items, b.t, b.placed = items, t, #items > 0
  b.delta.xp, b.delta.copper = xp, copper
  b.delta.speed = keep < 1 and 1 - keep or nil
  b.res.copper = copper
  local e = P.info[n0 + 1]
  if e and type(e.text) == "string" then b.why = e.text end
end

-- A bundle of scorer items (a sub-router of v4): priced (Routers.Price, at the plan's level and hurdle), then each
-- item through Place:Try in its own order.
local function placeItems(P, b)
  Routers.Price(b, { level = P.env and P.env.level, lam = P.hc and P.hc.lam })
  for _, it in ipairs(b.items) do
    it.src = it.src or b.src
    if P:Try(it, b.why, b.mandatory) then b.placed = true end
  end
end

-- Place the bundles into P.seq: the v3 builders' in Nodes.ORDER (one pause after each; a name of the order no
-- sub-router owns runs as is), then the others in the registry's order. Bundles already placed (the quest order)
-- stay as they are.
function Routers:Place(P, bundles)
  local N = DR.Nodes
  local byNode, rest = {}, {}
  for _, b in ipairs(bundles) do
    if b.node and b.build then byNode[b.node] = byNode[b.node] or b
    elseif not b.placed then rest[#rest + 1] = b end
  end
  local state = { level = P.env and P.env.level, lam = P.hc and P.hc.lam }
  for _, b in ipairs(bundles) do
    if b.placed and not b.build then -- (the quest order: placed already, priced and marked as the quest router's)
      for _, it in ipairs(b.items or NO_LIST) do it.src = it.src or b.src end
      Routers.Price(b, state)
    end
  end
  for _, name in ipairs(P.order or (N and N.ORDER) or NO_LIST) do -- (new #86: a held line's order is Moves.NodeOrder's)
    local b = byNode[name]
    if b then
      placeV3(P, b)
      Routers.Price(b, state)
    elseif not self:Owner(name) and type(N[name]) == "function" then
      N[name](P)
    end
    pause()
  end
  for _, b in ipairs(rest) do placeItems(P, b) end
  return P.seq
end

-- The registered sub-router that wraps the v3 builder `name`, or nil.
function Routers:Owner(name)
  for _, r in ipairs(self.list) do
    for _, spec in ipairs(r.v3 or NO_LIST) do if spec.name == name then return r end end
  end
  return nil
end

-- The main router's call (Nodes:Place): the snapshot, every sub-router's bundles, placed.
function Routers:Arbitrate(P)
  local ctx = self:Context(P)
  local bundles = self:Propose(ctx)
  self:Place(P, bundles)
  return bundles, ctx
end

---------------------------------------------------------------------------
-- The value ledger: the plan's books
---------------------------------------------------------------------------
local function round(x) return math.floor(x + 0.5) end

local function roundParts(parts)
  local out, any = {}, false
  for k, x in pairs(type(parts) == "table" and parts or NO_LIST) do
    if type(x) == "number" then
      local r = round(x)
      if r ~= 0 then out[k], any = r, true end
    end
  end
  return any and out or nil
end

-- What each planned item is worth and why. items: the plan in order; ctx: {from, level, xpLeft, lam}; hurdle: XP/h; price: info.price.
-- Each item's step gets s.val (x XP, v state-change seconds, p v by component, pen, t, src); returns route.value = { xp, v, pen,
-- t, lam, hurdle, xpe, by = { component = seconds }, src = { sub-router = { x, v, t } } }. XP is only in x.
function Routers:Ledger(items, ctx, hurdle, price)
  local N = DR.Nodes
  local TT, LV, T
  if N and N.Walk then
    local _
    _, TT, LV, T = N.Walk(items, ctx)
  end
  local book = { xp = 0, v = 0, pen = 0, t = round(T or 0), lam = ctx.lam, hurdle = hurdle, by = {}, src = {} }
  if type(price) == "table" and tonumber(price.bid) then book.bid, book.priceFrom = price.bid, price.from end
  for k, it in ipairs(items) do
    local s = it.s
    if not it.run and type(s) == "table" then
      local x, v, pen = it.x or 0, it.v or 0, it.pen or 0
      if LV and LV[k] >= 60 then x = 0 end -- (#170: no XP past the level cap, as the score)
      local t = TT and (TT[k + 1] - TT[k]) or (it.w or 0)
      local src = it.src or (it.q and "quest") or nil
      local row = { x = round(x) ~= 0 and round(x) or nil, v = round(v) ~= 0 and round(v) or nil, p = roundParts(it.vp),
        pen = round(pen) ~= 0 and round(pen) or nil, t = round(t) ~= 0 and round(t) or nil, src = src }
      s.val = row
      book.xp, book.v, book.pen = book.xp + x, book.v + v, book.pen + pen
      addParts(book.by, it.vp)
      if src then
        local e = book.src[src] or { x = 0, v = 0, t = 0 }
        e.x, e.v, e.t = e.x + x, e.v + v, e.t + t
        book.src[src] = e
      end
    end
  end
  book.xpe = (ctx.lam or 0) * book.v
  book.xp, book.v, book.pen, book.xpe = round(book.xp), round(book.v), round(book.pen), round(book.xpe)
  book.by = roundParts(book.by) or {}
  for _, e in pairs(book.src) do e.x, e.v, e.t = round(e.x), round(e.v), round(e.t) end
  return book
end

-- The v3 node builders of Nodes (Nodes.ORDER) wrapped as bundles that place themselves (b.build), in the same order;
-- tests/block_routers16.lua checks the plans are the v3's.
local function inOrder(name, order)
  local N = DR.Nodes
  for _, n in ipairs(order or (N and N.ORDER) or NO_LIST) do if n == name then return true end end
  return false
end

-- Propose for a list of v3 builders ({name, kind, alt = false: not in an alt plan}): one bundle each that is in
-- Nodes.ORDER, placed by the builder itself.
local function v3Propose(key, specs)
  return function(ctx)
    local out = {}
    for _, spec in ipairs(specs) do
      if inOrder(spec.name, ctx.place and ctx.place.order) and not (ctx.alt and spec.alt == false) then
        local name = spec.name
        out[#out + 1] = Routers.Bundle({ id = key .. ":" .. spec.kind, src = key, kind = spec.kind, node = name,
          why = "Nodes." .. name, build = function(P) return DR.Nodes[name](P) end })
      end
    end
    return out
  end
end

local function v3(key, order, specs, f)
  f = f or {}
  f.key, f.order, f.v3 = key, order, specs
  local own = f.Propose
  local base = v3Propose(key, specs)
  f.Propose = own and function(ctx)
    local out = own(ctx) or {}
    for _, b in ipairs(base(ctx)) do out[#out + 1] = b end
    return out
  end or base
  return Routers:Register(f)
end

local function nodesCall(name)
  return function(...)
    local N = DR.Nodes
    local fn = N and N[name]
    if type(fn) == "function" then return fn(...) end
    return nil
  end
end

-- dungeon: a run as a node (Nodes.Dungeon: the clear, its XP and quests, the role's wait)
v3("dungeon", 10, { { name = "Dungeon", kind = "run" } })

-- economy: supplies that run short, bag space and the mailbox, the auction house (Nodes.Supply, Nodes.Bags,
-- Nodes.Market, new #115); the town stop the live tick shows is its offer. (Three bundles: BUDGET.bundles' cap.)
v3("economy", 20, { { name = "Supply", kind = "supply", alt = false }, { name = "Bags", kind = "bags", alt = false },
  { name = "Market", kind = "market", alt = false } }, {
  Near = function(ctx, near)
    local L = near.live or DR.Live
    local w = L and L.townWp
    if type(w) ~= "table" or not (w.map and w.x and w.y) then return {} end
    return { { id = "economy:town:" .. tostring(w.key or w.title), src = "economy", kind = "town",
      pos = { map = w.map, x = w.x, y = w.y }, t = 0, conf = 1, delta = {}, why = w.act or w.title } }
  end,
  Price = { bags = nodesCall("BagCost"), mail = nodesCall("MailSaving") },
})

-- quest: the order of quests and kills (Replan:LiveBuild's candidates, the stage search and CutPrereqs, step 2
-- of 4.3, before the nodes) as a placed bundle, and the grind block (Nodes.Grind)
v3("quest", 30, { { name = "Grind", kind = "grind" } }, {
  uncapped = true,
  Propose = function(ctx)
    local items, t, xp = {}, 0, 0
    for k, it in ipairs(ctx.quests or NO_LIST) do
      items[k] = it
      t, xp = t + (it.w or 0), xp + (it.x or 0)
    end
    if #items == 0 then return {} end
    return { Routers.Bundle({ id = "quest:order", src = "quest", kind = "order", items = items, t = t,
      delta = { xp = xp }, placed = true, why = "the quests and kills from here" }) }
  end,
})

-- power: the class trainer and the weapon master (Nodes.Train, Nodes.Weapon)
v3("power", 40, { { name = "Train", kind = "train" }, { name = "Weapon", kind = "weapon" } }, {
  -- goal { kind = "train", level = n }: the trip to the class trainer by the plan, the time there, the spells' price
  -- (new #59: Train:Cost is the want list's: the spells your talent tree uses, within the gold plan)
  CostToGo = function(goal, ctx)
    local N, T = DR.Nodes, DR.Train
    if not (type(goal) == "table" and goal.kind == "train" and N and N.ClassTrainer and N.K) then return nil end
    local from = ctx.anchor or ctx.here
    local tr = from and N.ClassTrainer(from, ctx.stops)
    if not tr then return nil end
    local trip = (N.Travel and N.Travel(from, tr)) or tr.sec or 0
    local copper = T and T.Cost and tonumber((T:Cost(goal.level or ctx.level or 1))) or 0
    return trip + N.K.TRAIN_SEC, copper or 0, 1, 0.9
  end,
  Price = { spells = nodesCall("SpellSpeed"), weapon = nodesCall("WeaponSaving"), weaponSkill = nodesCall("SkillUp") },
})

-- travel: Hearthstone, bind and death as travel (Nodes.Hearth, Nodes.Bind, Nodes.Deathwarp); COST.Travel is the
-- service every sub-router asks for seconds
v3("travel", 50, { { name = "Hearth", kind = "hearth" }, { name = "Bind", kind = "bind" },
  { name = "Deathwarp", kind = "deathwarp" } }, {
  -- goal { pos = {map, x, y} }: the way there from here
  CostToGo = function(goal, ctx)
    local N = DR.Nodes
    local from = ctx.here
    if not (type(goal) == "table" and type(goal.pos) == "table" and from and N and N.Travel) then return nil end
    local sec = N.Travel(from, goal.pos)
    if type(sec) ~= "number" then return nil end
    return sec, 0, 1, 1
  end,
})

-- profession: ranks and patterns folded into a stop the plan makes (Nodes.Fold); the gather node the live tick points at is its
-- offer (Value.Offer): its seconds, t, delta = { copper = the ore or herbs } (a chance, not a whole atom) and the priced words as why.
v3("profession", 60, { { name = "Fold", kind = "fold", alt = false } }, {
  Near = function(ctx, near)
    local L = near.live or DR.Live
    local g = L and L.target
    if type(g) ~= "table" or not (g.map and g.x and g.y) then return {} end
    local o = type(g.offer) == "table" and g.offer or nil
    local delta = {}
    if o and (o.copper or 0) > 0 then delta.copper = o.copper end
    return { { id = "profession:node:" .. tostring(g.key), src = "profession", kind = "gather",
      pos = { map = g.map, x = g.x, y = g.y }, yd = g.d, t = o and (o.work + o.detour) or 0,
      conf = g.confirmed and 0.9 or 0.5, delta = delta,
      why = (o and o.text) or (g.why and tostring(g.why)) or nil } }
  end,
})

-- buffs: XP food and buffs (XPBuff.lua nudges them on the tick and the planner's steps); no plan bundle yet
Routers:Register({ key = "buffs", order = 70,
  Propose = function() return {} end,
  Near = function(ctx, near)
    local X = near.xpbuff or DR.XPBuff
    local o = X and X.offer
    if type(o) ~= "table" or o.id == nil then return {} end
    return { { id = "buffs:" .. tostring(o.id), src = "buffs", kind = tostring(o.kind or "xpbuff"), item = o.id, t = 0,
      conf = 1, delta = {}, why = o.text and tostring(o.text) or nil } }
  end,
})
