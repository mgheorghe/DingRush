-- Supply part 4/4: profession quests and deliveries that can't finish yet.
local _, DR = ...
local Supply = DR.Supply
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local P = Supply._.P

-- Profession quests that can't finish yet (#131), and the vendors for what they lack

-- A "Camping 101" quest's objective is "Raise your <profession> skill to 20" (DR.LogObjectives). It is held while no craft
-- that reaches it can be made from the bags or a known vendor; gathering professions never are. Never calls Craft:Advise (#133).
local ProfGate = {}
DR.ProfGate = ProfGate
ProfGate.MAX_RECIPES = 12 -- recipes of a book looked at (the best stock first would need them all: it is bounded)
ProfGate.GATHER = { Herbalism = true, Mining = true, Skinning = true, Fishing = true }

-- {npc ids} that sell item, the ones whose stock was seen at a merchant first, then by id (numbers: a stable order); and how
-- many of them were seen. Kept per item until Supply.version moves (a merchant opened: VendorsOf starts again).
local idsCache = {}
function ProfGate.VendorIds(item)
  local c = idsCache[item]
  if c and c.ver == Supply.version then return c.ids, c.nSeen end
  local set = Supply:VendorsOf(item)
  local stock = Supply:Db().stock
  local seen, rest = {}, {}
  for npc in pairs(set) do
    local st = stock[npc] or stock[tostring(npc)]
    if type(st) == "table" and st[item] then seen[#seen + 1] = npc else rest[#rest + 1] = npc end
  end
  local function key(a, b)
    local na, nb = tonumber(a), tonumber(b)
    if na and nb then return na < nb end
    return tostring(a) < tostring(b)
  end
  table.sort(seen, key)
  table.sort(rest, key)
  local nSeen = #seen
  for _, n in ipairs(rest) do seen[#seen + 1] = n end
  idsCache[item] = { ver = Supply.version, ids = seen, nSeen = nSeen }
  return seen, nSeen
end

-- The nearest FRIENDLY vendor of item to where you stand ({npc, name, map, x, y}), or nil: never a name that is not known to
-- be yours (the lowest id of Empty Vial's 115 is a Horde vendor in Alterac Valley). Kept per item, Supply.version and
-- zone (#148: a lookup reads up to 40+ vendors; a move inside the zone keeps it).
local vname = {}
function ProfGate.VendorNear(item)
  local R = DR.Replan
  if not (R and R.VendorFor and R.PlanPos) then return nil end
  local m, x, y = R.PlanPos()
  if not (m and x and y) then return nil end
  local c = vname[item]
  if c and c.ver == Supply.version and c.map == m then return c.v or nil end
  local ok, v = pcall(R.VendorFor, item, { map = m, x = x, y = y })
  vname[item] = { ver = Supply.version, map = m, v = ok and v or false }
  return ok and v or nil
end
function ProfGate.VendorName(item)
  local v = ProfGate.VendorNear(item)
  return v and v.name or nil
end

-- #1443: the open objectives of q only a vendor fills, priced as the trip and not as kills: each vendor once, the nearest next.
-- objs: DR.LogObjectives(q). -> { set = {[objective] = true}, travel s, work s, at = the last vendor (nil: no place known) }, or nil
function ProfGate.BuyTrip(q, objs)
  local L = DR.Live
  local src = L and L.HereSources and L:HereSources(q)
  if not src then return nil end
  local items, set = {}, {}
  for k, o in ipairs(type(objs) == "table" and objs or {}) do
    local text, s = DR.Plain(o.text), nil
    if o.type == "item" and not DR.Plain(o.finished) then
      for _, x in ipairs(src) do if x.name and type(text) == "string" and text:find(x.name, 1, true) then s = x break end end
      if not s and #src == #objs then s = src[k] end
    end
    if s and Supply.OnlySold(s) then items[#items + 1], set[k] = s.item, true end
  end
  if #items == 0 then return nil end
  local TN, map, x, y = DR.TravelNet, DR.Pos()
  local sells, stops, unknown = {}, {}, 0
  for _, item in ipairs(items) do
    sells[item] = {}
    for _, npc in ipairs(ProfGate.VendorIds(item)) do sells[item][npc] = true end
  end
  table.sort(items, function(a, b) -- (the item with the fewest vendors picks first: its vendor may sell the others)
    local na, nb = #ProfGate.VendorIds(a), #ProfGate.VendorIds(b)
    if na ~= nb then return na < nb end
    return a < b
  end)
  for _, item in ipairs(items) do
    local have = false
    for _, v in ipairs(stops) do have = have or sells[item][v.npc] == true end
    local v = not have and ProfGate.VendorNear(item)
    if not v and not have and map and x and y then -- a merchant you met on this map, whose place the data lacks
      local n = Supply:VendorNear({ item }, { map = map, x = x, y = y }, math.huge)
      v = n and { npc = n.id, map = map, x = n.x, y = n.y }
    end
    if v then stops[#stops + 1] = v elseif not have then unknown = unknown + 1 end
  end
  local buy = DR.Nodes and DR.Nodes.K and DR.Nodes.K.BUY_SEC or 30
  local lost = DR.Nav.FocusK.VENDOR_LOST_SEC
  local out = { set = set, work = (#stops + unknown) * buy, travel = unknown * lost }
  local at = { map = map, x = x, y = y }
  while #stops > 0 do
    local best, bd
    for i, v in ipairs(stops) do
      local ok, d = pcall(TN.Seconds, at, v)
      d = ok and tonumber(d) or lost
      if not bd or d < bd then best, bd = i, d end
    end
    out.travel, at = out.travel + bd, table.remove(stops, best)
    out.at = at
  end
  return out
end

-- The log's one objective "Raise your First Aid skill to 20" of quest q -> target, have, prof, finished; nil without one
function ProfGate.Objective(q)
  local prof, target, have, fin = DR.SkillObjective(q)
  if not prof then return nil end
  return target, have, prof, fin
end

ProfGate.CAMPING_TARGET = 20 -- "Camping 101: <profession>" asks for 20 points (read from the log once taken)
ProfGate.MAX_CRAFTS = 200 -- a recipe that needs more crafts than this is no way to the target
-- The crafts of r that take rank to target at its skill-up chances; nil when it turns grey on the way.
local function craftsTo(r, rank, target)
  local C = DR.Craft
  local k, n = rank, 0
  while k < target do
    if r.grey and floor(k) >= r.grey or n >= ProfGate.MAX_CRAFTS then return nil end
    local ch = C.Chance and C.Chance(r, floor(k)) or 1
    k, n = k + (ch > 0 and ch or 1), n + 1 -- (a chance not known: one a craft)
  end
  return max(1, n)
end

-- What n crafts of r lack in the bags: {{item, n, npc (a friendly vendor that sells it)}}, and the units no vendor sells
local function lacking(r, n)
  local C = DR.Craft
  local out, none = {}, 0
  for item, per in pairs(r.reagents) do
    item = tonumber(item)
    local miss = item and n * (tonumber(per) or 1) - C.Avail(item, {}).bags or 0
    if miss > 0 then
      local v = C.VendorPrice and C.VendorPrice(item) and ProfGate.VendorNear(item) or nil
      out[#out + 1] = { item = item, n = miss, at = v }
      if not v then none = none + miss end
    end
  end
  table.sort(out, function(a, b) return a.item < b.item end)
  return out, none
end

-- #1502: 1: a Camping quest is accepted for what you get on the way and priced with its crafts and stops; 0: as before
ProfGate.K = { ACCEPT_ONWAY = 1 }

-- One place a map of where the way goes: here, the quest's giver and ender, the route's next AH_AHEAD steps; and their key
local function wayStops(c)
  local out, seen, key = {}, {}, {}
  local function add(p)
    if type(p) == "table" and p.map and p.x and p.y and not seen[p.map] then
      seen[p.map], out[#out + 1], key[#key + 1] = true, p, tostring(p.map)
    end
  end
  local map, x, y = DR.Pos()
  add({ map = map, x = x, y = y })
  if c then add(c.g) add(c.t) end
  local N, n = DR.Nav, type(DingRushLog) == "table" and DingRushLog.nav
  local steps, i = N and N.route and N.steps or {}, n and tonumber(n.step) or 1
  for j = i, min(#steps, i + DR.Craft.MATS.AH_AHEAD) do add(steps[j]) end
  return out, table.concat(key, ",") .. (DR.Live and DR.Live.services and "+" or "-")
end
-- true when one of those maps has the place itself (find: a finder of DR.Chain.Places)
local function onWay(find, stops)
  for _, s in ipairs(stops) do
    local p = find(s)
    if p and p.map == s.map then return true end
  end
  return false
end
-- Seconds to gather n of item from veins on those maps (an ore, or the ore of a bar you smelt); nil when you can't
local function gatherSec(item, n, stops)
  local Ch, C = DR.Chain, DR.Craft
  if not (Ch and Ch.GatherSec) then return nil end
  local function ore(id, k)
    local sec = Ch.GatherSec(id, k)
    return sec and onWay(function(s) return Ch.Places.Vein(id, s) end, stops) and sec or nil
  end
  local sm = C.SMELT and C.SMELT[item]
  if not sm then return ore(item, n) end
  if (C.ProfRank("Mining") or 0) < sm.skill then return nil end
  local casts = ceil(n / (sm.made or 1))
  local sec = casts * C.MATS.CAST_SEC
  for id, per in pairs(sm.reagents) do
    local s = ore(id, casts * per)
    if not s then return nil end
    sec = sec + s
  end
  return sec
end
-- m (Craft.MatsFor, with steps): can all of it be had on the way? -> the seconds of its bank, mailbox and gathering, and
-- what a vendor sells ({{item, n, at}}); nil when some is only on an alt, at the auction house or nowhere (#1502)
local function onTheWay(m, points, stops)
  local C, Pl = DR.Craft, DR.Chain and DR.Chain.Places
  local M, sec, buys, stop = C.MATS, 0, {}, {}
  local short = m.short or {}
  if (m.reach or 0) < points and #short == 0 then return nil end
  for _, st in ipairs(m.steps or {}) do
    local k = st.kind
    if (k == "bank" or k == "mail") and stop[k] == nil then
      stop[k] = Pl ~= nil and onWay(k == "bank" and Pl.Bank or Pl.Mailbox, stops)
      if stop[k] then sec = sec + (k == "bank" and M.BANK_SEC or M.MAIL_SEC) end
    end
    if k == "vendor" or (k == "bank" or k == "mail") and not stop[k] then
      local v = (k == "vendor" or C.VendorPrice(st.item)) and ProfGate.VendorNear(st.item)
      if not v then return nil end
      buys[#buys + 1] = { item = st.item, n = st.n, at = v }
    elseif k == "alt" or k == "ah" then
      local g = gatherSec(st.item, st.n, stops)
      if not g then return nil end
      sec = sec + g
    else
      sec = sec + (k ~= "bank" and k ~= "mail" and st.sec or 0) -- (a smelt or a split of what you hold)
    end
  end
  for _, x in ipairs(short) do
    local g = gatherSec(x.item, x.n, stops)
    if not g then return nil end
    sec = sec + g
  end
  return sec, buys
end

local AWAY = { alt = true, ah = true, bank = true, mail = true } -- a step that fetches mats from somewhere else
local cache = {}
-- true, why when `prof`'s crafts up to target can't be made: the mats are not in the bags and no friendly vendor of the
-- stock sells what is missing. have: the quest is in the log (mats on an alt or at the auction house then wait too).
-- Third: the recipe to craft, {r, n, miss, sec}, for a quest in the log, or an accept (cand: its candidate, #1502).
function ProfGate.HoldFor(prof, target, have, cand)
  if not prof or ProfGate.GATHER[prof] then return false end
  local C = DR.Craft
  if not (C and C.Book and C.MatsFor and C.ProfRank) then return false end
  local G = DR.Gen or {}
  local key = format("%s:%s:%s:%s:%s:%s", tostring(G.bag), tostring(G.skills), tostring(C.gen or C.bookGen), tostring(Supply.version),
    tostring(target), tostring(have ~= nil)) -- #148: an accept (no have) is not held for an unread book
  local stops, way
  if have == nil and ProfGate.K.ACCEPT_ONWAY == 1 then
    stops, way = wayStops(cand)
    key = key .. ":" .. way
  end
  local c = cache[prof]
  if c and c.key == key then return c.hold, c.why, c.pick end
  local rank = tonumber((C.ProfRank(prof))) or tonumber(have) or 0
  local hold, why, pick = false, nil, nil
  local book = C:Book(prof, rank)
  if book == nil and have ~= nil then
    -- #148: a quest in the log whose recipes were never read: what it needs is not known yet (an accept is not held)
    hold, why = true, format("%s skill to %d: open your %s window once so its recipes are read", prof, target, prof)
  elseif type(book) == "table" and next(book) then
    local ctx = { prices = {}, avail = {} }
    local n, covered, least = 0, false, nil
    local SEC = DR.Replan and DR.Replan.LIVE_CRAFT and DR.Replan.LIVE_CRAFT.SEC or 0
    for _, r in ipairs(book) do
      local points = have == nil and not stops and max(1, target - rank) or nil
      if r.learned and type(r.reagents) == "table" and next(r.reagents) and (not r.grey or r.grey > rank) then
        n = n + 1
        if n > ProfGate.MAX_RECIPES then break end
        points = points or craftsTo(r, rank, target)
        local ok, m = pcall(C.MatsFor, r.reagents, points or 1, ctx, true)
        if points and ok and type(m) == "table" and stops then -- #1502: an accept: the quickest recipe wins
          local sec, buys = 0, {}
          if (m.now or 0) < points then sec, buys = onTheWay(m, points, stops) end
          if sec and (not pick or sec + points * SEC < least) then
            covered, least, pick = true, sec + points * SEC, { r = r, n = points, miss = buys, sec = sec }
          end
        elseif points and ok and type(m) == "table" then
          local all = (m.now or 0) >= points
          if not all and (m.reach or 0) >= points then
            -- a vendor covers the rest: only a friendly one you know of counts
            all = true
            for _, st in ipairs(m.steps or {}) do
              if st.kind == "vendor" and not ProfGate.VendorNear(st.item) or have ~= nil and AWAY[st.kind] then all = false end
            end
          end
          if have ~= nil then
            local miss, none = lacking(r, points)
            if all or not least or none < least then pick, least = { r = r, n = points, miss = miss }, none end
          end
          if all then covered = true break end
        end
      end
    end
    if not covered and n > 0 then
      hold, why = true, format("%s skill to %d: wait until you have the mats%s", prof, target,
        pick and #pick.miss > 0 and format(" (%s)", ProfGate.Words(pick)) or "")
    end
  end
  cache[prof] = { key = key, hold = hold, why = why, pick = pick }
  return hold, why, pick
end

local function itemName(id)
  local f = C_Item and C_Item.GetItemNameByID
  local n = f and P(f(id))
  return type(n) == "string" and n or ("item " .. tostring(id))
end
-- "7 Linen Bandage: 5 Linen Cloth short"
function ProfGate.Words(pick)
  local out = {}
  for _, x in ipairs(pick.miss) do out[#out + 1] = format("%d %s", x.n, itemName(x.item)) end
  return format("%d %s%s", pick.n, tostring(pick.r.name), #out > 0 and (": " .. table.concat(out, ", ") .. " short") or "")
end

-- true, why when quest q (facts f, profession prof) should wait: its log objective "Raise your <prof> skill to N"
function ProfGate.Hold(q, f, prof)
  if not prof or ProfGate.GATHER[prof] then return false end
  local target, have, _, finished = ProfGate.Objective(q)
  if not target or finished then return false end
  local hold, why = ProfGate.HoldFor(prof, target, have)
  return hold, why
end

-- Nav: step s can't be done now: the hand-in of a quest whose skill objective is open, or its craft step without the mats;
-- or a delivery whose goods you don't hold (#1481, below).
function ProfGate.Waits(s)
  if (s.type == "COMPLETE" or s.type == "TURNIN") and DR.GoodsGate.Hold(s.q) and DR.Nav.InLog(s.q) then return true end
  local craft = s.type == "COMPLETE" and type(s.craft) == "table" and s.craft.skillTo and s.craft
  if not (craft or s.type == "TURNIN") or not DR.Nav.InLog(s.q) then return false end
  local target, _, prof, fin = ProfGate.Objective(s.q)
  if not target or fin then return false end
  return not craft or (ProfGate.Hold(s.q, nil, prof))
end

-- Why q's skill objective has no step of its own (gathering, or no recipe of yours gets there); nil when it has none open
function ProfGate.NoCraft(q)
  local target, have, prof, fin = ProfGate.Objective(q)
  if not target or fin then return nil end
  return format("%s skill %d/%d: %s", prof, have, target, prof == "Fishing" and "it rises as you fish"
    or ProfGate.GATHER[prof] and "it rises as you gather" or "learn a recipe that still gives skill-ups")
end

-- The craft of a step with craft.skillTo as of now: "Make 7 Linen Bandage: 5 Linen Cloth short" (nil: not known)
function ProfGate.Line(c)
  local _, _, pick = ProfGate.HoldFor(c.prof, c.skillTo, c.rank or 0)
  return pick and format("%s %s", tostring(c.verb or "Craft"), ProfGate.Words(pick)) or nil
end

-- Router: a Camping 101 quest you have not taken is held (GUARD.Gate): its crafts to 20 can't be made
local function campProf(c)
  local name = not c.inLog and not c.done and c.f and c.f.name
  return type(name) == "string" and name:find("^Camping 101: ") and DR.Replan._.PEN.Prof(c.f) or nil
end
function ProfGate.HoldAccept(c)
  local prof = campProf(c)
  return prof ~= nil and (ProfGate.HoldFor(prof, ProfGate.CAMPING_TARGET, nil, c)) or false
end

-- c's work is pick's crafts and their mats: a craft step (craft.skillTo) at the station or anywhere, never a walk to its ender
local function craftWork(c, from, prof, target, have, pick)
  local R, C = DR.Replan, DR.Craft
  local K = R.LIVE_CRAFT
  c.spot, c.explore, c.mobs, c.kills, c.hunt, c.huntAt, c.crafts, c.hasSpawns = nil, nil, nil, 0, nil, nil, nil, false
  c.kinds, c.objKinds, c.work = 1, 1, (target - have) * K.SKILLUP_SEC
  c.est.risk, c.est.kxp = 0, 0
  if not pick then return end
  local r, level = pick.r, UnitLevel("player")
  local cr = { name = r.name, n = pick.n, crafts = pick.n, prof = prof, verb = C.CraftVerb(prof), learned = true, rank = have,
    ups = target - have, colour = C.Colour(r, have), station = C.StationFor(prof, r.id), skill = r.skill, spell = r.id,
    skillTo = target, mats = {}, shop = {}, cost = 0 }
  local short, prices = {}, {}
  for _, x in ipairs(pick.miss) do
    local u = C._.unitPrices(prices, x.item)
    short[x.item] = x.n
    cr.shop[#cr.shop + 1] = { item = x.item, name = itemName(x.item), count = x.n, each = u.buy, from = x.at and "vendor" or u.from,
      est = u.est, at = x.at }
    cr.cost = cr.cost + x.n * (u.buy or 0)
  end
  for item, per in pairs(r.reagents) do
    local id = tonumber(item)
    if id then
      local need = pick.n * (tonumber(per) or 1)
      cr.mats[#cr.mats + 1] = { item = id, name = itemName(id), need = need, have = need - (short[id] or 0) }
    end
  end
  table.sort(cr.mats, function(a, b) return a.item < b.item end)
  local best
  for _, st in ipairs(cr.station and C.Stations(cr.station) or {}) do
    local d = from and DR.Nav.PointDistance(from, st)
    if d and (not best or d < best) then cr.at, best = { map = st.map, x = st.x, y = st.y }, d end
  end
  cr.sec = pick.n * K.SEC + (#cr.shop > 0 and K.SHOP_SEC or 0) + (pick.sec or 0) + DR.Plan.CopperSec(cr.cost, level, "craft", 1)
  c.crafts, c.work = { cr }, 0 -- (detail() adds the crafts' seconds)
end

-- Router: candidate c (its quest in the log, work from `from`) whose one objective is a skill. True when it was one.
function ProfGate.Fill(c, from)
  local target, have, prof, fin = ProfGate.Objective(c.q)
  if not target or fin then return false end
  craftWork(c, from, prof, target, have, select(3, ProfGate.HoldFor(prof, target, have)))
  return true
end

-- #1502: the same for a Camping quest to take, with its stops on the way; held or its recipes not read: its old estimate stays
function ProfGate.FillAccept(c, from)
  local prof = ProfGate.K.ACCEPT_ONWAY == 1 and campProf(c)
  if not prof then return false end
  local target, have = ProfGate.CAMPING_TARGET, tonumber((DR.Craft.ProfRank(prof))) or 0
  local hold, _, pick = ProfGate.HoldFor(prof, target, nil, c)
  if hold or not pick or have >= target then return false end
  c.est = c.est or {}
  craftWork(c, from, prof, target, have, pick)
  return true
end

-- #1481: a delivery the game files as kill credit ("Waylaid Crates delivered") moves only with the goods in your bags.
-- Its step and its replanned stop wait until you hold all that is left; fewer go in on the way (Gear:Waypoint).
local Goods = {}
DR.GoodsGate = Goods
-- quest -> what it counts. "You're Hired!" (the Horde's mirror chain: taken as the same, not seen in game)
Goods.QUEST = { [100360] = "crate", [100361] = "crate" }

-- Sealed Crates in the bags and in the bank (the intake's one-time label and container are no crate)
local function crates()
  local G = DR.Gear
  if not (G and G.Crates and C_Item and C_Item.GetItemCount) then return nil end
  local n, banked = 0, 0
  for _, c in ipairs(G:Crates().sealed) do
    local d = G._.SEALED[c.item]
    if not d.once and d[3] > 0 then n = n + c.n end
  end
  for item, d in pairs(G._.SEALED) do
    if not d.once and d[3] > 0 then
      banked = banked + max(0, (tonumber(P(C_Item.GetItemCount(item, true))) or 0) - (tonumber(P(C_Item.GetItemCount(item))) or 0))
    end
  end
  return n, banked
end

local last = {} -- quest -> {have, need}: a count that can't be read (combat) keeps the last one
local function owed(q)
  for _, o in ipairs(DR.LogObjectives(q) or {}) do
    local have, need = tonumber(DR.Plain(o.numFulfilled)), tonumber(DR.Plain(o.numRequired))
    if have and need then
      last[q] = last[q] or {}
      last[q][1], last[q][2] = have, need
    end
    break -- (these quests have the one objective)
  end
  local c = last[q]
  return c and c[2] - c[1] or 0
end

-- true when q counts goods and fewer are in your bags than it still asks
function Goods.Hold(q)
  if not Goods.QUEST[q] then return false end
  local left = owed(q)
  local n = left > 0 and crates()
  return n and n < left or false
end

-- why q waits, in words; nil when it doesn't
function Goods.Why(q)
  if not Goods.Hold(q) then return nil end
  local left = owed(q)
  local n, banked = crates()
  return format("it waits for your Sealed Crates: %d of %d in your bags%s", n, left,
    banked > 0 and format(" (%d in the bank)", banked) or "")
end

-- A crate made, moved or handed in can flip the hold: the route moves off the step, or is planned again.
local held = {}
DR:On("BAG_UPDATE_DELAYED", DR.Safe("goods gate", function()
  local changed, holds = false, false
  for q in pairs(Goods.QUEST) do
    local h = DR.Nav.InLog(q) and Goods.Hold(q) or false
    if held[q] ~= nil and held[q] ~= h then changed = true end
    held[q], holds = h, holds or h
  end
  if holds then DR.Nav:SoonCheck() end
  if changed and DR.Replan and DR.Replan.LiveWant then DR.Replan:LiveWant("your crates changed", true) end
end))
