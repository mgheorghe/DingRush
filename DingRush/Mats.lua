-- DingRush professions core (#109): where a recipe's materials come from, what a skill point really costs, and
-- one line that says what to do and why. Loaded after the Craft files (prof/); it adds to DR.Craft.

local _, DR = ...
local Craft = DR.Craft
if not Craft then return end

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tostring, type, pairs, ipairs, pcall = string.format, tostring, type, pairs, ipairs, pcall
local num = DR.U.num
local DOT = " \194\183 "

Craft.MATS = {
  PAY_MIN = 50,        -- copper a craft: the least a sale must clear to "pay". ESTIMATE
  PAY_FRAC = 0.10,     -- ... and this share of its mats. ESTIMATE
  AH_THIN = 0.5,       -- held units past the AH's depth count at this share of their sale (never 0)
  LOW_CH = 1 / 3,      -- the low-chance guard: below this a craft ...
  HIGH_CH = 1 / 2,     -- ... loses to a recipe at this or better ...
  LOW_MULT = 3,        -- ... that scores at most this many times as much. ESTIMATE
  BANK_SEC = 20, MAIL_SEC = 15, CAST_SEC = 2, SHOP_SEC = 60, AH_SEC = 45, ALT_SEC = 180, SELL_SEC = 5, -- ESTIMATE
  DEPTH = 2,           -- conversion levels (ore -> bar -> Bronze)
  AH_AHEAD = 40,       -- route steps looked at for a capital
  WHY_MAX = 48,        -- the why's length on the row
  ROW_CHARS = 74,      -- the tile's two lines (~47 characters each) less "136/225 · " and the wrap's slack. ESTIMATE
}
local K = Craft.MATS

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local function money(c) return Craft.Money(c) end
local function nameOf(id)
  local n = Craft.ItemName and Craft.ItemName(id)
  return n or ("item " .. tostring(id))
end
local function bagCount(id)
  local f = C_Item and C_Item.GetItemCount
  if not (f and id) then return 0 end
  local ok, v = pcall(f, id, false)
  return ok and num(v) or 0
end

-- Quiet, the rank gate, the auction house's access: Craft.Quiet is true when the profession is unticked in the settings
function Craft.Quiet(name)
  if not name then return false end
  if DR.ProfWanted then
    local ok, v = pcall(DR.ProfWanted, name)
    if ok and v == false then return true end
  end
  local UI = DR.UI
  if UI and UI.ProfMode then
    local ok, m = pcall(UI.ProfMode, name)
    if ok and m == "never" then return true end
  end
  return false
end

-- First Aid on a character whose cloth goes to Tailoring (its own, or an alt that takes the cloth): the row uses
-- only cloth you already hold, never buys any, unless the tile's row is "always"
function Craft.StockOnly(name)
  if name ~= "First Aid" then return false end
  local UI = DR.UI
  if UI and UI.ProfMode then
    local ok, m = pcall(UI.ProfMode, name)
    if ok and m == "always" then return false end
  end
  local lg = type(DingRushLog) == "table" and DingRushLog or {}
  if type(lg.recipes) == "table" and lg.recipes.Tailoring then return true end
  local AM = DR.AltMail
  if AM and AM.MyProfs and AM.MyProfs().Tailoring then return true end
  if AM and AM.Alts and AM.Kinds then
    local ok, list = pcall(AM.Alts)
    for _, alt in ipairs(ok and type(list) == "table" and list or {}) do
      local okK, kinds = pcall(AM.Kinds, alt)
      if okK and type(kinds) == "table" and kinds.cloth then return true end
    end
  end
  return false
end

-- the rank after the cap `cap`, when a trainer teaches it: {name, skill}
local TRAIN_RANK = Craft.NEXT_RANK -- (Craft's one table)

-- a seen trainer's level for the rank (DingRushDB.offers.trainers[npc].services[i].level), else nil
local function seenLevel(prof, cap)
  local W = Craft.RankWant and Craft.RankWant(prof, cap + 75)
  local o = type(DingRushDB) == "table" and type(DingRushDB.offers) == "table" and DingRushDB.offers.trainers
  if not (W and W.name and type(o) == "table") then return nil end
  for _, rec in pairs(o) do
    for _, s in ipairs(type(rec) == "table" and type(rec.services) == "table" and rec.services or {}) do
      if type(s) == "table" and num(s.level) and Craft.ServiceMatches and Craft.ServiceMatches(s, W) then return num(s.level) end
    end
  end
  return nil
end

-- {rank, skill, level, gated, me} for a profession whose next rank a trainer teaches, else nil (a book or quest rank,
-- Craft.RankSource, is not gated here). The level: a seen trainer's, else Value.POINT.RANK_LEVEL by the current cap;
-- unknown means no gate.
local gateMemo = {} -- #109: by profession, cap and level, while Craft.gen holds (the window refresh asks often)
function Craft.RankGate(p, myLevel)
  if type(p) ~= "table" then return nil end
  local mk = tostring(p.name) .. ":" .. tostring(p.max) .. ":" .. tostring(myLevel)
  local mm = gateMemo[mk]
  if mm and mm.gen == Craft.gen then return mm.g end
  local g = Craft.RankGateNow(p, myLevel)
  gateMemo[mk] = { gen = Craft.gen, g = g }
  return g
end
function Craft.RankGateNow(p, myLevel)
  if type(p) ~= "table" then return nil end
  local nr = TRAIN_RANK[num(p.max) or 0]
  if not nr then return nil end
  if Craft.RankSource then
    local ok, rs = pcall(Craft.RankSource, p.name, p.max)
    if ok and rs then return nil end
  end
  local okS, lv = pcall(seenLevel, p.name, p.max)
  lv = okS and lv or nil
  if not lv then
    local V = DR.Value and DR.Value.POINT
    lv = V and V.RANK_LEVEL and V.RANK_LEVEL[p.max] or nil
  end
  local me = num(myLevel)
  if not me and DR.U and DR.U.level then local ok, l = pcall(DR.U.level); me = ok and num(l) or nil end
  return { rank = nr[1], skill = nr[2], level = lv, gated = (lv and me and me < lv) and true or false, me = me }
end

-- "Expert needs level 20 (you are 11)"
function Craft.GateText(g)
  return format("%s needs level %d (you are %d)", g.rank, g.level or 0, g.me or 0)
end

-- Where the auction house is: "here" (a capital), "stop" (a capital within AH_AHEAD route steps), "route" (one later
-- on the route), "any" (no route) or nil. The AH is a source wherever its price is known, never a trip of its own:
-- access words the step ("at your next capital") and prices the stop.
function Craft.AHAccess()
  local L = DR.Live
  local cities = L and L.CITY or {}
  local map
  if C_Map and C_Map.GetBestMapForUnit then
    local ok, m = pcall(C_Map.GetBestMapForUnit, "player")
    map = ok and num(m) or nil
  end
  if map and cities[map] then return "here" end
  local N = DR.Nav
  local steps = N and N.route and N.steps
  local n = type(DingRushLog) == "table" and DingRushLog.nav
  local i = n and num(n.step) or 1
  if type(steps) ~= "table" or #steps == 0 then return "any" end -- no route: nothing says the AH is off the way
  if type(steps) == "table" then
    for j = i, #steps do
      local s = steps[j]
      if type(s) == "table" and s.map and cities[num(s.map) or 0] then
        return j - i <= K.AH_AHEAD and "stop" or "route"
      end
    end
  end
  return nil
end

-- Avail: what this character holds: {bags, bank, mail, own, alts = {{name, n, t, bankAlt, stale}}}. own = bags + bank +
-- mail; an alt's stock is never own, it is a "mail it" step. One Chain.Held per item per Compute (ctx.avail); an alt seen
-- more than Chain.K.STALE_DAYS ago is stale (shown, never a source).
function Craft.Avail(item, ctx)
  item = num(item)
  local memo = ctx and ctx.avail
  if memo and memo[item] then return memo[item] end
  Craft.availCalls = (Craft.availCalls or 0) + 1
  local a = { bags = 0, bank = 0, mail = 0, own = 0, alts = {} }
  local Ch = DR.Chain
  if item and Ch and Ch.Held then
    if ctx then ctx.heldCache = ctx.heldCache or {} end
    local ok, h = pcall(Ch.Held, item, ctx and ctx.heldCache)
    if ok and type(h) == "table" then
      a.bags, a.bank, a.mail = num(h.bags) or 0, num(h.bank) or 0, num(h.mail) or 0
      if ctx and not ctx.now then ctx.now = time and time() or 0 end
      local now = ctx and ctx.now or (time and time() or 0)
      local days = (Ch.K and Ch.K.STALE_DAYS or 3) * 86400
      for _, x in ipairs(type(h.alts) == "table" and h.alts or {}) do
        if (num(x.n) or 0) > 0 then
          a.alts[#a.alts + 1] = { name = x.name, n = num(x.n), t = x.t, bankAlt = x.bankAlt,
            stale = (x.t and now - x.t > days) and true or false }
        end
      end
    end
  elseif item then
    a.bags = bagCount(item)
  end
  a.own = a.bags + a.bank + a.mail
  if memo then memo[item] = a end
  return a
end

-- Ways: how to make one item from others. The essence conversions no recipe book has (right-click the essence):
-- split 1 Greater -> 3 Lesser, combine 3 Lesser -> 1 Greater.
Craft.CONVERT = {}
for _, pair in ipairs({ { 10938, 10939 }, { 10998, 11082 }, { 11134, 11135 }, { 11174, 11175 }, { 16202, 16203 } }) do
  local lesser, greater = pair[1], pair[2]
  Craft.CONVERT[lesser] = { { reagents = { [greater] = 1 }, made = 3, via = "split", learned = true } }
  Craft.CONVERT[greater] = { { reagents = { [lesser] = 3 }, made = 1, via = "combine", learned = true } }
end

-- clams: right-click opens one for its meat (Small Barnacled, Thick-shelled and Big-mouth Clam)
for _, pair in ipairs({ { 5523, 5503 }, { 5524, 5504 }, { 7973, 7974 } }) do
  Craft.CONVERT[pair[2]] = Craft.CONVERT[pair[2]] or {}
  table.insert(Craft.CONVERT[pair[2]], { reagents = { [pair[1]] = 1 }, made = 1, via = "open", learned = true })
end

local waysIdx, waysGen = nil, nil
function Craft.WaysReset() waysIdx, waysGen = nil, nil end

local function buildWays()
  Craft.waysBuilds = (Craft.waysBuilds or 0) + 1
  local idx = {}
  local function add(item, w)
    item = num(item)
    if not item then return end
    local l = idx[item] or {}
    idx[item] = l
    l[#l + 1] = w
  end
  local lg = type(DingRushLog) == "table" and DingRushLog or {}
  local scanned = {}
  for prof, book in pairs(type(lg.recipes) == "table" and lg.recipes or {}) do
    if type(book) == "table" and type(book.recipes) == "table" then
      scanned[prof] = true
      for id, r in pairs(book.recipes) do
        local prod = type(r) == "table" and num(r.product)
        if prod and type(r.reagents) == "table" and next(r.reagents) then
          local e = Craft.NaowhEntry and Craft.NaowhEntry(prof, num(id)) or nil
          local learned = r.learned ~= false
          add(prod, { reagents = r.reagents, made = num(r.made) or 1, via = prof == "Mining" and "smelt" or "make",
            spell = num(id), prof = prof, name = r.name, skill = e and num(e.skill) or nil, learned = learned,
            station = prof == "Mining" and "Forge" or (Craft.StationFor and Craft.StationFor(prof, num(id))) or nil,
            cost = (not learned and e and e.source == "trainer") and num(e.cost) or nil,
            trainer = (not learned and e and e.source == "trainer") and true or nil })
        end
      end
    end
  end
  if not scanned.Mining then
    for bar, sm in pairs(Craft.SMELT or {}) do
      add(bar, { reagents = sm.reagents, made = sm.made or 1, via = "smelt", spell = sm.spell, prof = "Mining",
        name = sm.name, skill = sm.skill, station = "Forge", learned = nil })
    end
  end
  for item, list in pairs(Craft.CONVERT) do for _, w in ipairs(list) do add(item, w) end end
  return idx
end

local EMPTY = {}
-- {{reagents, made, via, spell, prof, skill, station, learned, cost}}: how to make one item from others. Every scanned
-- book of this character (a recipe whose product is the item: Dust to Motes, bolts, bars), Craft.SMELT for an unscanned
-- Mining book, and Craft.CONVERT; indexed once per Craft.bookGen. An unlearned recipe keeps its trainer `cost`.
function Craft.Ways(item)
  if not waysIdx or waysGen ~= Craft.bookGen then waysIdx, waysGen = buildWays(), Craft.bookGen end
  return waysIdx[num(item) or 0] or EMPTY
end

-- a way you can use now: learned (or no book says otherwise), your skill is enough
local function usable(w, ctx)
  if w.via == "split" or w.via == "combine" or w.via == "open" then return true end
  if not w.prof then return false end
  -- (your rank once per build: Craft.ProfRank reads the profession list)
  local ranks = ctx and ctx.ranks
  if ctx and not ranks then ranks = {}; ctx.ranks = ranks end
  local rank = ranks and ranks[w.prof]
  if rank == nil then
    rank = Craft.ProfRank and Craft.ProfRank(w.prof) or false
    if ranks then ranks[w.prof] = rank end
  end
  rank = rank or nil
  if not rank then -- no profession list: your own scanned book says you have it, at its skill
    local b = type(DingRushLog) == "table" and type(DingRushLog.recipes) == "table" and DingRushLog.recipes[w.prof]
    rank = type(b) == "table" and num(b.skill) or nil
  end
  if not rank then return false end
  if w.learned == false then return false end
  if w.skill and rank < w.skill then return false end
  return true
end

-- MatsFor: the ledger
-- a table's keys in a fixed order (the ledger never depends on pairs()), into out (cleared)
local function keysInto(t, out)
  for i = #out, 1, -1 do out[i] = nil end
  for k in pairs(t or EMPTY) do if num(k) then out[#out + 1] = num(k) end end
  table.sort(out)
  return out
end
-- #200: memoized by table (reagent tables are reused across builds); the key count and sum catch a changed table.
-- The list is shared: callers never change it.
local keysMemo = setmetatable({}, { __mode = "k" })
local function keysOf(t)
  if type(t) ~= "table" then return keysInto(t, {}) end
  local n, s = 0, 0
  for k in pairs(t) do local v = num(k); if v then n, s = n + 1, s + v end end
  local m = keysMemo[t]
  if m and m.n == n and m.s == s then return m.keys end
  m = { n = n, s = s, keys = keysInto(t, {}) }
  keysMemo[t] = m
  return m.keys
end
Craft.KeysOf = keysOf

local ORDER = { "bags", "bank", "mail" }

-- the units of item own stock (and conversions of it) can still give, without taking them
local function capacity(L, item, depth, visited)
  local a = Craft.Avail(item, L.ctx)
  local used = L.used[item] or 0
  local n = max(0, a.own - used)
  if depth >= K.DEPTH then return n end
  visited = visited or L.visited
  if visited[item] then return n end
  visited[item] = true
  for _, w in ipairs(Craft.Ways(item)) do
    if usable(w, L.ctx) then
      local k
      for _, m in ipairs(keysOf(w.reagents)) do
        local per = w.reagents[m]
        if visited[m] then k = 0 break end
        local c = floor(capacity(L, m, depth + 1, visited) / max(1, per))
        k = k and min(k, c) or c
      end
      if k and k > 0 then n = n + k * (w.made or 1) end
    end
  end
  visited[item] = nil
  return n
end

local function addStep(L, s)
  if not L.steps then return end
  for _, o in ipairs(L.steps) do
    if o.kind == s.kind and o.item == s.item and o.from == s.from and o.alt == s.alt then
      o.n = o.n + s.n
      o.copper = (o.copper or 0) + (s.copper or 0)
      return
    end
  end
  L.steps[#L.steps + 1] = s
end

-- take n units of item from own stock and conversions of it; returns the units taken
local function takeOwn(L, item, n, depth, visited)
  if n <= 0 then return 0 end
  local a = Craft.Avail(item, L.ctx)
  local got = 0
  local used = L.used[item] or 0
  local cum = 0
  for _, where in ipairs(ORDER) do
    -- the places are spent in order (bags, bank, mail): `used` already took the earlier ones
    local start = cum
    cum = cum + (a[where] or 0)
    local free = max(0, cum - max(used, start))
    local t = min(free, n - got)
    if t > 0 then
      got, used = got + t, used + t
      if where ~= "bags" then addStep(L, { kind = where, item = item, n = t, sec = 0 }) end
      L.taken[where] = true
    end
    if got >= n then break end
  end
  L.used[item] = used
  L.own[item] = (L.own[item] or 0) + got
  if got >= n or depth >= K.DEPTH then return got end
  visited = visited or L.visited
  if visited[item] then return got end
  visited[item] = true
  for _, w in ipairs(Craft.Ways(item)) do
    if got >= n then break end
    if usable(w, L.ctx) then
      local made = max(1, w.made or 1)
      local want = ceil((n - got) / made)
      local k = want
      local ins = keysOf(w.reagents)
      for _, m in ipairs(ins) do
        if visited[m] then k = 0 break end
        k = min(k, floor(capacity(L, m, depth + 1, visited) / max(1, w.reagents[m])))
      end
      if k > 0 then
        for _, m in ipairs(ins) do takeOwn(L, m, k * w.reagents[m], depth + 1, visited) end
        local gave = min(k * made, n - got)
        got = got + gave
        L.conv[item] = (L.conv[item] or 0) + gave
        L.casts = L.casts + k
        local from = ins[1]
        addStep(L, { kind = (w.via == "make") and "make" or w.via, item = item, n = k * made, casts = k, from = from,
          via = w.name, spell = w.spell, prof = w.prof, station = w.station, sec = k * K.CAST_SEC })
      end
    end
  end
  visited[item] = nil
  return got
end

-- the value to you of t own units of item you hold h of (Craft.Unit's sale; past the AH's depth, when its listing
-- count is known, the floor max(vsell, AH_THIN x sale))
local function ownValue(u, h, t)
  if t <= 0 then return 0 end
  local sale = u.sale or u.sell or 0
  if u.listed and u.cap then
    local surplus = max(0, h - u.cap)
    local fl = max(u.vsell or 0, floor(K.AH_THIN * sale))
    local cheap = min(t, surplus)
    return cheap * fl + (t - cheap) * sale
  end
  return t * sale
end

-- -> {now, own, reach, short, copper, sec, items, steps}. now: crafts the bags cover (what e.mats and adv.go.mats mean);
-- own: crafts bags, bank, mail and conversions cover; reach: crafts once the steps you can take are done; short = {{item, n}}
-- no source covers; copper: own units at their value to you, bought ones at the buy price; sec: the trips and casts.

-- One ledger per call: a unit is spent once; conversions go DEPTH levels deep, never back through a pair.
-- steps (wantSteps): {{kind, item, n, each, copper, sec, via, from, alt, later}}, kinds bank, mail, alt, split, combine,
-- make, smelt, vendor, ah. items: {[item] = {need, own, conv, buy, alt, ah, bags, ownAll, short}}.

-- One scratch ledger per build (ctx.matsL, #200): cleared on each call; a call that finds it in use takes a new one.
local function wipe(t) for k in pairs(t) do t[k] = nil end end
local function ledger(ctx, wantSteps)
  local L = ctx.matsL
  if L and not L.busy then
    wipe(L.used); wipe(L.own); wipe(L.conv); wipe(L.taken); wipe(L.visited); wipe(L.got); wipe(L.trips)
  else
    L = { used = {}, own = {}, conv = {}, taken = {}, visited = {}, got = {}, trips = {}, items = {}, pers = {},
      needs = {}, keys = {}, d = {}, res = {} }
    ctx.matsL = L
  end
  L.ctx, L.casts, L.steps, L.busy = ctx, 0, wantSteps and {} or nil, true
  return L
end

local STEP_RANK = { bank = 1, mail = 2, alt = 3, split = 4, combine = 4, make = 4, smelt = 4, vendor = 5, ah = 5 }
local function stepOrder(x, y)
  local a, b = STEP_RANK[x.kind] or 9, STEP_RANK[y.kind] or 9
  if a ~= b then return a < b end
  if a == 5 and (x.copper or 0) ~= (y.copper or 0) then return (x.copper or 0) > (y.copper or 0) end
  return x.seq < y.seq
end

-- lean (#200, RankInfo): the totals only, in the ledger's own res: no items, short or steps (nshort: the short count)
local function matsFor(reagents, N, ctx, wantSteps, lean)
  ctx = ctx or {}
  ctx.avail = ctx.avail or {}
  ctx.prices = ctx.prices or {}
  N = max(1, floor(num(N) or 1))
  local L = ledger(ctx, wantSteps and not lean)
  local res
  if lean then
    res = L.res
    res.copper, res.sec, res.nshort = 0, 0, 0
  else
    res = { now = nil, own = nil, reach = nil, short = {}, copper = 0, sec = 0, items = {}, steps = L.steps }
  end
  local access
  local now, own, reach = math.huge, math.huge, math.huge
  local trips, got = L.trips, L.got
  local items, pers, needs = L.items, L.pers, L.needs
  local nl, nshort = 0, 0
  for _, item in ipairs(keysOf(reagents)) do
    local per = max(1, num(reagents[item]) or num(reagents[tostring(item)]) or 1)
    nl = nl + 1
    items[nl], pers[nl], needs[nl] = item, per, per * N
  end
  -- 1. every direct need from own stock first, 2. then conversions of what is left (a unit is spent once)
  for i = 1, nl do
    local item = items[i]
    now = min(now, floor(Craft.Avail(item, ctx).bags / pers[i]))
    got[item] = takeOwn(L, item, needs[i], K.DEPTH, nil)
  end
  for i = 1, nl do
    local item = items[i]
    if got[item] < needs[i] then got[item] = got[item] + takeOwn(L, item, needs[i] - got[item], 0, nil) end
  end
  for i = 1, nl do
    local item, per, need = items[i], pers[i], needs[i]
    local a = Craft.Avail(item, ctx)
    local vend = Craft.VendorPrice and Craft.VendorPrice(item)
    if not vend then own = min(own, floor(got[item] / per)) end -- a vendor mat never caps own
    local u = Craft.Unit and Craft.Unit(ctx.prices, item) or { buy = 0 }
    local rest = need - got[item]
    local d = lean and L.d or {}
    d.need, d.own, d.conv, d.buy, d.alt, d.ah, d.bags, d.ownAll, d.short = need, got[item], L.conv[item] or 0, 0, 0, 0,
      a.bags, got[item] >= need, nil
    if not lean then res.items[item] = d end
    if rest > 0 and vend then
      d.buy = rest
      res.copper = res.copper + rest * vend
      trips.vendor = true
      if L.steps then addStep(L, { kind = "vendor", item = item, n = rest, each = vend, copper = rest * vend,
        npcName = DR.ProfGate and DR.ProfGate.VendorName and DR.ProfGate.VendorName(item) or nil }) end -- #131
      rest = 0
    end
    if rest > 0 then
      for _, x in ipairs(a.alts) do
        if rest <= 0 then break end
        if not x.stale then
          local t = min(rest, x.n)
          d.alt, rest = d.alt + t, rest - t
          trips.alt = true
          res.copper = res.copper + ownValue(u, x.n, t)
          if L.steps then addStep(L, { kind = "alt", item = item, n = t, alt = x.name, bankAlt = x.bankAlt }) end
        end
      end
    end
    -- the auction house: a source wherever its price is known; where you can get to it (a capital here or on the
    -- route ahead) is the step's wording ("at your next capital" otherwise: never a trip of its own)
    if rest > 0 and not ctx.stockOnly and not u.est and (u.buy or 0) > 0 and u.from ~= "vendor" then
      if access == nil then -- (once per build: it reads the map)
        if ctx.ahAccess == nil then ctx.ahAccess = Craft.AHAccess() or false end
        access = ctx.ahAccess
      end
      local can = u.listed and min(rest, u.listed) or rest
      if can > 0 then
        d.ah, rest = can, rest - can
        local near = access == "here" or access == "stop"
        trips.ah = true
        res.copper = res.copper + can * u.buy
        if L.steps then
          addStep(L, { kind = "ah", item = item, n = can, each = u.buy, copper = can * u.buy, later = not near or nil,
            access = access or nil })
        end
      end
    end
    if rest > 0 then
      nshort = nshort + 1
      if not lean then res.short[#res.short + 1] = { item = item, n = rest } end
      res.copper = res.copper + rest * (u.buy or 0)
    end
    d.short = rest
    reach = min(reach, floor((need - rest) / per))
  end
  -- own units (and conversion inputs) at their value to you
  for _, item in ipairs(keysInto(L.used, L.keys)) do
    local u = Craft.Unit and Craft.Unit(ctx.prices, item) or {}
    res.copper = res.copper + ownValue(u, Craft.Avail(item, ctx).own, L.used[item])
  end
  if now == math.huge then now = 0 end
  if reach == math.huge then reach = 0 end
  if own == math.huge then own = (reach > 0) and N or 0 end -- vendor mats only
  own = min(own, N)
  res.now, res.own, res.reach = now, own, reach
  if nshort > 0 then trips.vendor = true end -- a mat with no known source still costs a shopping trip (#54's rule)
  local sec = L.casts * K.CAST_SEC
  if L.taken.bank then sec = sec + K.BANK_SEC end
  if L.taken.mail then sec = sec + K.MAIL_SEC end
  if trips.vendor then sec = sec + K.SHOP_SEC end
  if trips.ah then sec = sec + K.AH_SEC end -- here, on the route or at the next capital: an extra stop either way
  if trips.alt then sec = sec + K.ALT_SEC end
  res.sec = sec
  res.ahOrAlt = (trips.ah or trips.alt) and true or nil
  res.bought = (trips.vendor or trips.ah or trips.alt) and true or nil -- a vendor, AH or alt step (the why's "own")
  if lean then res.nshort = nshort end
  if L.steps then
    -- the trips for your own stock, then the conversions (inputs before what they make), then the buys, dearest first
    for i, st in ipairs(L.steps) do st.seq = i end
    table.sort(L.steps, stepOrder)
  end
  L.busy, L.steps = false, nil
  return res
end
function Craft.MatsFor(reagents, N, ctx, wantSteps) return matsFor(reagents, N, ctx, wantSteps, false) end

Craft._.nameOf, Craft._.keysOf, Craft._.matsFor = nameOf, keysOf, matsFor
