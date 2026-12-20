-- Plan codes, part 4 (#860): a built-in plan's stays, whole or between two levels, and a dungeon as code steps
-- (quests, dungeon runs, the levels the plan has gained by then). The live router keeps playing the built-in plan; this only reads it.
local _, DR = ...
local Nav, PC = DR.Nav, DR.PlanCode
local S = {}
PC.Stays = S

local tonumber, type, pairs, ipairs, pcall = tonumber, type, pairs, ipairs, pcall
local floor, max, min = math.floor, math.max, math.min
local sort = table.sort
local NONE = {}
local TOP = 60 -- the level the built-in plans end at

local function qdb(q, field)
  local D = DR.Data and DR.Data.Quests and DR.Data.Quests()
  if not (type(D) == "table" and D.Get) then return nil end
  local ok, v = pcall(D.Get, q, field)
  return ok and v or nil
end
local function setOf(list)
  local t = {}
  for _, q in ipairs(list or NONE) do t[q] = true end
  return t
end

-- The quests of set that come right before q
local function before(q, set)
  local out, pr = {}, Nav.Prereqs(q)
  for _, l in ipairs(pr and { pr.all or NONE, pr.any or NONE } or NONE) do
    for _, p in ipairs(l) do if set[p] and p ~= q then out[#out + 1] = p end end
  end
  return out
end

-- The level each quest of list opens at: its own, or that of a quest of the list before it
local function opens(list)
  local set, lv = setOf(list), {}
  local function at(q, depth)
    if lv[q] then return lv[q] end
    local l = tonumber(qdb(q, "requiredLevel")) or 1
    lv[q] = l
    if depth < 20 then for _, p in ipairs(before(q, set)) do l = max(l, at(p, depth + 1)) end end
    lv[q] = l
    return l
  end
  for _, q in ipairs(list) do at(q, 1) end
  return lv
end

-- The quest steps of one quest in a stay, by what the stay does of it
local function questSteps(q, a, o, h)
  if a and h then return { { t = "quest", q = q } } end
  local out = {}
  if a then out[#out + 1] = { t = "accept", q = q } end
  if o then out[#out + 1] = { t = "objective", q = q } end
  if h then out[#out + 1] = { t = "turnin", q = q } end
  return out
end

-- A dungeon run's steps: what you take outside, the run, the hand-ins
function S.DungeonSteps(e, quests)
  local set, out = setOf(quests), {}
  for _, q in ipairs(quests) do
    local from = Nav.QuestieStart and Nav.QuestieStart(q)
    if #before(q, set) == 0 and not (from and from.inside) then out[#out + 1] = { t = "accept", q = q } end
  end
  out[#out + 1] = { t = "dungeon", key = e.key, name = e.name, quests = #quests > 0 and quests or nil }
  for _, q in ipairs(quests) do out[#out + 1] = { t = "turnin", q = q } end
  return out
end

-- The level stay i is left at: where the next one starts
local function endOf(stays, i)
  return DR.Plan.StayEnd({ stays = stays }, i) or tonumber(stays[i].leave) or TOP
end

-- The stays between two levels: a stay belongs to the range that holds the middle of its levels, so ranges side by
-- side share none; a range inside one stay is the stay that holds most of it. -> first, last index, or nil
function S.Range(stays, lo, hi)
  local a, b, best, most
  for i, s in ipairs(stays) do
    local from = tonumber(s.enter) or 1
    local to = max(from, endOf(stays, i))
    local mid = (from + to) / 2
    if mid >= lo and (mid < hi or hi >= TOP) then a, b = a or i, i end
    local shared = min(to, hi) - max(from, lo)
    if shared > (most or 0) then best, most = i, shared end
  end
  return a or best, b or best
end

local function grindMobs(s, level)
  local mob
  for _, g in ipairs(s and s.grinds or NONE) do
    if not mob or (tonumber(g.from) or 0) <= level then mob = tonumber(g.mob) or mob end
  end
  return mob and { mob } or nil
end

-- The payload of stays. o: name, lo and hi (a level range), left (leave out the quests done). -> payload; or nil, why
function PC.FromStays(stays, o)
  o = o or NONE
  if type(stays) ~= "table" or #stays == 0 then return nil, "no built-in plan for your race and class" end
  local a, b = 1, #stays
  if o.lo then a, b = S.Range(stays, o.lo, o.hi or TOP) end
  if not a then return nil, "the plan has nothing between these levels" end
  local steps, level, quests = {}, 1, 0
  local function put(e, mark)
    if mark then e.milestone = true end
    steps[#steps + 1] = e
  end
  local function grind(to, s) -- (passed at once when the quests before it gave the level)
    if to > level then
      level = to
      put({ t = "grind", level = to, mobs = grindMobs(s, to) }, true)
    end
  end
  local function keep(list)
    local out = {}
    for _, q in ipairs(list or NONE) do if not (o.left and Nav.TurnedIn(q)) then out[#out + 1] = q end end
    return out
  end
  for i = a, b do
    local s = stays[i]
    local list = keep(s.quests)
    if #list > 0 then
      quests = quests + #list
      grind(floor(tonumber(s.enter) or 1), stays[i - 1])
      local key, e
      if s.dungeon then key, e = DR.Plan.DungeonKey(s.dungeon) end
      if key then
        for _, x in ipairs(S.DungeonSteps(e, list)) do put(x) end
      else
        local A, O, H = setOf(s.accepts or s.quests), setOf(s.completes or s.quests), setOf(s.handins or s.quests)
        local lv, at, inStay = opens(list), {}, setOf(list)
        for k, q in ipairs(list) do at[q] = k end
        sort(list, function(x, y)
          if max(lv[x], level) ~= max(lv[y], level) then return lv[x] < lv[y] end
          return at[x] < at[y]
        end)
        local hub -- the stay starts at its entry's giver: this keeps the stays in the plan's order
        for _, q in ipairs(list) do
          local from = A[q] and lv[q] <= level and #before(q, inStay) == 0 and Nav.QuestieStart and Nav.QuestieStart(q)
          if from and not from.inside and (not hub or (s.en and from.npc == s.en and hub.npc ~= s.en)) then
            hub = { q = q, npc = from.npc }
          end
        end
        if hub then put({ t = "accept", q = hub.q }, true) end
        for k, q in ipairs(list) do
          grind(lv[q], s)
          for j, x in ipairs(questSteps(q, A[q], O[q], H[q])) do put(x, not hub and k == 1 and j == 1) end
        end
      end
    end
  end
  if quests == 0 then return nil, "nothing left to do of it" end
  grind(min(floor(endOf(stays, b)), o.hi or TOP), stays[b])
  return { v = PC.VERSION, name = o.name, order = "router", steps = steps }
end

-- The payload of a dungeon's guide: the character's prep guide, else the quests of the dungeon yours to take
function PC.FromDungeon(e)
  local D = DR.Dungeon
  local g = D.Guide(e.key)
  local v = g and type(g.steps) == "table" and PC.FromRoute(g.steps, e.name)
  if v then return v end
  local quests = {}
  local card = D.QuestCard and D.QuestCard(e)
  for _, it in ipairs(card and card.list or NONE) do quests[#quests + 1] = it.q end
  return { v = PC.VERSION, name = e.name, order = "router", steps = S.DungeonSteps(e, quests) }
end
