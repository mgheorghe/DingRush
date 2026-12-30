-- Supply part 4/4: profession quests that can't finish yet.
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

local AWAY = { alt = true, ah = true, bank = true, mail = true } -- a step that fetches mats from somewhere else
local cache = {}
-- true, why when `prof`'s crafts up to target can't be made: the mats are not in the bags and no friendly vendor of the
-- stock sells what is missing. have: the quest is in the log (mats on an alt or at the auction house then wait too).
-- Third: the recipe to craft, {r, n, miss}, for a quest in the log.
function ProfGate.HoldFor(prof, target, have)
  if not prof or ProfGate.GATHER[prof] then return false end
  local C = DR.Craft
  if not (C and C.Book and C.MatsFor and C.ProfRank) then return false end
  local G = DR.Gen or {}
  local key = format("%s:%s:%s:%s:%s:%s", tostring(G.bag), tostring(G.skills), tostring(C.gen or C.bookGen), tostring(Supply.version),
    tostring(target), tostring(have ~= nil)) -- #148: an accept (no have) is not held for an unread book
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
    for _, r in ipairs(book) do
      local points = have == nil and max(1, target - rank) or nil
      if r.learned and type(r.reagents) == "table" and next(r.reagents) and (not r.grey or r.grey > rank) then
        n = n + 1
        if n > ProfGate.MAX_RECIPES then break end
        points = points or craftsTo(r, rank, target)
        local ok, m = pcall(C.MatsFor, r.reagents, points or 1, ctx, true)
        if points and ok and type(m) == "table" then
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

-- Nav: step s can't be done now: the hand-in of a quest whose skill objective is open, or its craft step without the mats.
function ProfGate.Waits(s)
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

-- Router: candidate c (its quest in the log, work from `from`) whose one objective is a skill: its work is the crafts and
-- their mats, a craft step (craft.skillTo) at the station or anywhere, never a walk to its ender. True when it was one.
function ProfGate.Fill(c, from)
  local target, have, prof, fin = ProfGate.Objective(c.q)
  if not target or fin then return false end
  local R, C = DR.Replan, DR.Craft
  local K = R.LIVE_CRAFT
  c.spot, c.explore, c.mobs, c.kills, c.hunt, c.huntAt, c.crafts, c.hasSpawns = nil, nil, nil, 0, nil, nil, nil, false
  c.kinds, c.objKinds, c.work = 1, 1, (target - have) * K.SKILLUP_SEC
  c.est.risk, c.est.kxp = 0, 0
  local _, _, pick = ProfGate.HoldFor(prof, target, have)
  if not pick then return true end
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
  cr.sec = pick.n * K.SEC + (#cr.shop > 0 and K.SHOP_SEC or 0) + DR.Plan.CopperSec(cr.cost, level, "craft", 1)
  c.crafts, c.work = { cr }, 0 -- (detail() adds the crafts' seconds)
  return true
end
