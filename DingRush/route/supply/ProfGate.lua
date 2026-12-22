-- Supply part 4/4: profession quests that can't finish yet.
local _, DR = ...
local Supply = DR.Supply
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local P = Supply._.P

-- Profession quests that can't finish yet (#131), and the vendors for what they lack

-- A "Camping 101" quest's objective is "Raise your <profession> skill to 20". It is held while no craft that reaches that
-- number can be made from the bags or a known vendor; gathering professions never are. Never calls Craft:Advise (#133).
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

-- The log objective "Raise your First Aid skill to 20" of quest q -> target, have, need; nil when it has none
function ProfGate.Objective(q)
  local QL = C_QuestLog
  if not (QL and QL.GetQuestObjectives and q) then return nil end
  local ok, objs = pcall(QL.GetQuestObjectives, q)
  for _, o in ipairs(ok and type(objs) == "table" and objs or {}) do
    local text = type(o) == "table" and P(o.text)
    local target = type(text) == "string" and tonumber(text:lower():match("skill to (%d+)"))
    if target then
      return target, tonumber(P(o.numFulfilled)) or 0, tonumber(P(o.numRequired)) or target, P(o.finished) == true
    end
  end
  return nil
end

ProfGate.CAMPING_TARGET = 20 -- "Camping 101: <profession>" asks for 20 points (read from the log once taken)
local cache = {}
-- true, why when `prof`'s crafts up to target can't be made: the mats are not in the bags and no friendly vendor of the
-- stock sells what is missing. A vendor that does is no hold: the step shows and the Craft row names who sells it.
function ProfGate.HoldFor(prof, target, have)
  if not prof or ProfGate.GATHER[prof] then return false end
  local C = DR.Craft
  if not (C and C.Book and C.MatsFor and C.ProfRank) then return false end
  local G = DR.Gen or {}
  local key = format("%s:%s:%s:%s:%s:%s", tostring(G.bag), tostring(G.skills), tostring(C.gen or C.bookGen), tostring(Supply.version),
    tostring(target), tostring(have ~= nil)) -- #148: an accept (no have) is not held for an unread book
  local c = cache[prof]
  if c and c.key == key then return c.hold, c.why end
  local rank = tonumber((C.ProfRank(prof))) or tonumber(have) or 0
  local points = max(1, target - rank)
  local hold, why = false, nil
  local book = C:Book(prof, rank)
  if book == nil and have ~= nil then
    -- #148: a quest in the log whose recipes were never read: what it needs is not known yet (an accept is not held)
    hold, why = true, format("%s skill to %d: open your %s window once so its recipes are read", prof, target, prof)
  elseif type(book) == "table" and next(book) then
    local ctx = { prices = {}, avail = {} }
    local n, covered = 0, false
    for _, r in ipairs(book) do
      if r.learned and type(r.reagents) == "table" and next(r.reagents) and (not r.grey or r.grey > rank) then
        n = n + 1
        if n > ProfGate.MAX_RECIPES then break end
        local ok, m = pcall(C.MatsFor, r.reagents, points, ctx, true)
        if ok and type(m) == "table" then
          if (m.now or 0) >= points then covered = true break end
          if (m.reach or 0) >= points then
            -- a vendor covers the rest: only a friendly one you know of counts
            local all = true
            for _, st in ipairs(m.steps or {}) do
              if st.kind == "vendor" and not ProfGate.VendorNear(st.item) then all = false end
            end
            if all then covered = true break end
          end
        end
      end
    end
    if not covered and n > 0 then
      hold, why = true, format("%s skill to %d: wait until you have the mats", prof, target)
    end
  end
  cache[prof] = { key = key, hold = hold, why = why }
  return hold, why
end

-- true, why when quest q (facts f, profession prof) should wait: its log objective "Raise your <prof> skill to N"
function ProfGate.Hold(q, f, prof)
  if not prof or ProfGate.GATHER[prof] then return false end
  local target, have, _, finished = ProfGate.Objective(q)
  if not target or finished then return false end
  return ProfGate.HoldFor(prof, target, have)
end
