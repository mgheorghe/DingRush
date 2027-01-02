-- The task pool, part 8 (#1416): a quest with several givers. The order in hand keeps the giver it was made with
-- (hand.givers, saved), the search tries the others, and one you stand next to is taken at once. G.Guess (#1418): the
-- stop a step with no known place goes to. docs/PLANPOOL.md.
local _, DR = ...
local Nav, Pool = DR.Nav, DR.PlanPool
local Cost = Pool.Cost
local G = {}
Pool.Givers = G

local format, tonumber, type, next, pairs, ipairs, pcall, error = string.format, tonumber, type, next, pairs, ipairs, pcall, error
local abs = math.abs
local hasPos, inLog, turnedIn, flag = Nav._.hasPos, Nav._.inLog, Nav._.turnedIn, Nav._.flag
local NONE = {}

local K = {
  ON = 1,        -- 0: the giver nearest to where you stand, at every build
  SEARCH = 1,    -- 0: the search keeps the givers it is given
  MOST = 8,      -- givers of a quest the search tries at most, the nearest ones
  SAME_YD = 200, -- givers this close are one choice; this far from a giver you have left it
  THERE_YD = 15, -- this close with the quest still to take ...
  THERE_SEC = 5, -- ... for this long, then left: the giver is not there
  GUESS = 1,     -- 0: a step with no known place stays in the middle of its zone (#1418)
}
G.K = K

local been, gone = {}, {} -- this session: [q] = the key of the giver you stood at; [q] = { [key] = true }: it was not there
-- ("here": you stand at its empty spot, #1577)

local function keyOf(p) return format("%s:%.1f:%.1f", p.map, p.x, p.y) end
local function yards(a, b) return a and b and Nav.PointDistance(a, b) or 1e9 end
local function herePt()
  local m, x, y = DR.Pos()
  return m and x and y and { map = m, x = x, y = y } or nil
end

-- Not the other side's: an NPC by its faction, an object by the capital it stands in
local function ours(p)
  local side = UnitFactionGroup("player") == "Horde" and "H" or "A"
  if p.npc then return not DR.IsHostileNPC(p.npc, nil, side) end
  local cap = DR.Market and DR.Market.CAP_SIDE and DR.Market.CAP_SIDE[p.map]
  return cap == nil or cap == side
end

local function find(list, p)
  for _, g in ipairs(list) do
    if g.map == p.map and abs(g.x - p.x) < 0.05 and abs(g.y - p.y) < 0.05 then return g end
  end
  return nil
end

-- The giver of list (nearest first) you stand next to, or nil
local function beside(list, here)
  return here and list[1] and yards(here, list[1]) <= DR.Search.K.STOP_YD and list[1] or nil
end

-- Task x's givers of your side, nearest first; nil when it has one, or its place is the plan author's
local function spots(x, here)
  if x.type ~= "ACCEPT" or not hasPos(x) then return nil end
  local all, out, d = x.drop and DR.Goto.DropSpots(x.q) or Nav.GiverSpots(x.q), {}, {} -- (#1418: where the item that starts it drops)
  if #all < 2 or not find(all, x) then return nil end
  for _, g in ipairs(all) do if x.drop or ours(g) then out[#out + 1] = g; d[g] = yards(here, g) end end
  table.sort(out, function(a, b)
    if d[a] ~= d[b] then return d[a] < d[b] end
    if a.map ~= b.map then return a.map < b.map end
    if a.x ~= b.x then return a.x < b.x end
    return a.y < b.y
  end)
  return #out > 0 and out or nil
end

local function saved(st)
  local h = type(st) == "table" and st.hand
  return type(h) == "table" and h.plans == Pool.Search.PlansOf(st) and type(h.givers) == "table" and h.givers or NONE
end

local building -- the saved givers while the pool is built
-- The pool built with the givers of the order in hand (Goto.lua's questDef asks G.Kept): a quest's objective is placed by
-- its giver, so both stay together
function G.Build(st)
  building = K.ON ~= 0 and saved(st) or nil
  local ok, P = pcall(Pool.Build, st.plans, st.held, st.skip)
  building = nil
  if not ok then error(P, 0) end
  return P
end
function G.Kept(q)
  local was = building and building[q]
  if type(was) ~= "table" or not (tonumber(was.map) and tonumber(was.x) and tonumber(was.y)) then return nil end
  local g = find(Nav.GiverSpots(q), was) -- (nil for an item that drops: G.Place puts it where it was)
  return g and ours(g) and g or nil
end

-- You stood at giver g of quest q, it gave nothing, and you left
local function left(q, g, here) return been[q] == keyOf(g) and here ~= nil and yards(here, g) > K.SAME_YD end

-- The pool's pick-ups at the giver the order in hand has, else at the nearest; x.givers: what the search may choose from,
-- the giver taken first
-- Nothing x waits on is left to do (one rule for G.Place and G.Moved, #1511)
local function free(x, byKey)
  for k in pairs(x.after or NONE) do
    if byKey[k] then
      local probe = {}
      for f, v in pairs(byKey[k]) do probe[f] = v end
      if not Nav:Satisfied(probe, false, nil) then return false end
    end
  end
  return true
end

function G.Place(tasks, here, st)
  if K.ON == 0 then return end
  local kept = saved(st)
  local byKey = {}
  for _, x in ipairs(tasks) do byKey[x.pk or ""] = x end
  for _, x in ipairs(tasks) do
    x.givers = nil
    local all = spots(x, here)
    if all then
      local q, was = x.q, kept[x.q]
      was = type(was) == "table" and tonumber(was.map) and tonumber(was.x) and tonumber(was.y) and find(all, was) or nil
      if was and left(q, was, here) then
        gone[q] = gone[q] or {}
        gone[q][keyOf(was)], been[q] = true, nil
      end
      local no, open = gone[q] or NONE, {}
      for _, g in ipairs(all) do if not no[keyOf(g)] then open[#open + 1] = g end end
      if #open == 0 then gone[q], open = nil, all end -- (none was there: all are tried again)
      local by = free(x, byKey) and beside(all, here)
      local g = by and no[keyOf(by)] ~= "here" and by or (was and find(open, was)) or find(open, x) or open[1]
      x.map, x.x, x.y, x.npc, x.object = g.map, g.x, g.y, g.npc, g.object
      local out = { g }
      for _, o in ipairs(open) do
        local apart = #out < K.MOST
        for _, p in ipairs(out) do apart = apart and yards(o, p) > K.SAME_YD end
        if apart then out[#out + 1] = o end
      end
      x.givers = out
    end
  end
end

-- Has a giver to change since the route was made: you stand next to another one, or left the one that gave nothing
function G.Moved()
  local P, here = K.ON ~= 0 and Pool.Get(), herePt()
  for _, x in ipairs(P and here and P.tasks or NONE) do
    if x.givers and not (inLog(x.q) or turnedIn(x.q)) then
      if left(x.q, x, here) then return true end
      local g = beside(spots(x, here) or NONE, here)
      if g and (gone[x.q] or NONE)[keyOf(g)] ~= "here" and yards(here, x) > DR.Search.K.STOP_YD then
        if free(x, P.byKey) then return true end
      end
    end
  end
  return false
end

local at, since -- the giver you stand at with its quest still to take, and the seconds there
-- Once a second (Nav:Tick): are you at the giver NOW sends you to
function G.Tick()
  local s = Nav:Current()
  local key = s and s.pk and s.type == "ACCEPT" and not s.drop and not inLog(s.q) and hasPos(s) and not flag(UnitIsDeadOrGhost)
    and (Nav.StepDistance(s) or 1e9) <= K.THERE_YD and keyOf(s) or nil
  if key ~= at then at, since = key, 0 elseif key then since = since + 1 end
  if key and since >= K.THERE_SEC then been[s.q] = key end
end
-- #1577: the giver of quest q the route has is not at its spot, where you stand -> true when the quest has another one to try
function G.Absent(q)
  local P = Pool.Get()
  local x = P and P.byKey["ACCEPT:" .. q]
  if not (x and x.givers and #x.givers > 1) then return false end
  gone[q] = gone[q] or {}
  gone[q][keyOf(x)], been[q] = "here", nil
  return true
end
-- Quest q was taken: its giver was there (#1510: dropped and planned again, it was sent to another one)
function G.Took(q) if q then been[q], gone[q] = nil, nil end end

---------------------------------------------------------------- #1418: a step whose place is a guess ("somewhere in Darkshore")
-- Is task a before task b by the rules
local function before(P, a, b)
  local stack, seen = { b }, {}
  while #stack > 0 do
    for k in pairs(table.remove(stack).after or NONE) do
      if k == a.pk then return true end
      if not seen[k] and P.byKey[k] then seen[k] = true; stack[#stack + 1] = P.byKey[k] end
    end
  end
  return false
end

-- The stop task x is done at: the run a pick-up is taken in; on the map of the guess its own hand-in or giver, else the
-- stop nearest to the middle that may come right before or after it. nil: the route has none there
local function stopFor(P, x)
  local best, bd
  if x.type == "ACCEPT" then
    for _, y in ipairs(P.tasks) do if y.type == "DUNGEON" and hasPos(y) and x.after[y.pk] then best = y end end
    if best then return best end
  end
  for _, kind in ipairs({ "TURNIN", "ACCEPT" }) do
    local y = P.byKey[kind .. ":" .. x.q]
    if y and y ~= x and hasPos(y) and not y.nospot and y.map == x.map then return y end
  end
  local own = P.byKey["ACCEPT:" .. x.q]
  for _, y in ipairs(P.tasks) do
    if hasPos(y) and not y.nospot and y.map == x.map then
      local d = yards(x, y)
      if (not bd or d < bd) and not before(P, x, y) and not before(P, y, own or x) then best, bd = y, d end
    end
  end
  return best
end

-- A guess is no place to walk to: the step goes to a stop the route makes there, the one the order in hand has
function G.Guess(P, st)
  if K.GUESS == 0 then return end
  local h = type(st) == "table" and st.hand
  local kept = type(h) == "table" and h.plans == Pool.Search.PlansOf(st) and type(h.guess) == "table" and h.guess or NONE
  local to = {}
  for _, x in ipairs(P.tasks) do
    if x.nospot and x.q and hasPos(x) then
      local was = kept[x.pk]
      to[x] = type(was) == "table" and tonumber(was.map) and tonumber(was.x) and tonumber(was.y) and was or stopFor(P, x)
    end
  end
  for x, p in pairs(to) do x.map, x.x, x.y = p.map, p.x, p.y end
end

-- What the order in hand saves of them: { [pk] = { map, x, y } }, or nil
function G.Guessed(S)
  local t = {}
  for _, n in ipairs(S.nodes) do if n.d.nospot then t[n.key] = { map = n.d.map, x = n.d.x, y = n.d.y } end end
  return next(t) and t or nil
end

---------------------------------------------------------------- in the search: a node n has n.givers and n.giver, the one it is at
function G.Node(n)
  local d = n.d
  if d.givers then n.givers, n.giver = d.givers, find(d.givers, d) or d.givers[1] end
end

function G.Get(S)
  local t = {}
  for _, n in ipairs(S.nodes) do if n.giver then t[n] = n.giver end end
  return t
end
function G.Put(S, t) for n, g in pairs(t) do n.giver, n.at = g, Cost.Spot(S, g) end end

-- What the order in hand saves: { [q] = { map, x, y } }, or nil
function G.Saved(S)
  local t = {}
  for n, g in pairs(G.Get(S)) do t[n.d.q] = { map = g.map, x = g.x, y = g.y } end
  return next(t) and t or nil
end

-- Each quest of line at each of its givers, in every place its rules allow; the fastest stays. The end of the leg you are
-- on and a giver you stand next to are left alone. -> the new line, or nil when no giver changed
function G.Choose(S, line)
  if K.ON == 0 or K.SEARCH == 0 then return nil end
  local sec, changed, leg = Cost.Play(S, line), false, Pool.Hold.OnLeg(S, line)
  for _, n in ipairs(line) do
    if n.givers and #n.givers > 1 and n ~= leg and not (not next(n.pre) and yards(S.from, n.at) <= DR.Search.K.STOP_YD) then
      local rest, lo, hi = {}, 0, nil
      for _, el in ipairs(line) do
        if el ~= n then
          rest[#rest + 1] = el
          if n.pre[el] then lo = #rest elseif el.pre[n] then hi = hi or #rest - 1 end
        end
      end
      local best, bs, to = nil, sec - 1, n.giver
      for _, g in ipairs(n.givers) do
        n.at = Cost.Spot(S, g)
        for k = lo, hi or #rest do
          local new = {}
          for j = 1, k do new[j] = rest[j] end
          new[k + 1] = n
          for j = k + 1, #rest do new[j + 1] = rest[j] end
          local s = Cost.Play(S, new)
          if s < bs then best, bs, to = new, s, g end
          if S.step then S.step() end
        end
      end
      n.at = Cost.Spot(S, to)
      if best then
        changed = changed or to ~= n.giver
        line, sec, n.giver = best, bs, to
      end
    end
  end
  return changed and line or nil
end
