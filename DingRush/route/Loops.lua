-- DingRush: hub loops (new #116; new #115 item 17): the live line (Nav.steps, in order) grouped as the owner plays
-- it: at a hub one batched step ("Pick up: A, B, C"), the field's objectives by place, back at the hub one batched
-- turn-in. Pure functions, no game calls: the caller hands in the distance (yards, nil across maps) and the done check.
local _, DR = ...
DR = DR or {}

local Loops = {}
DR.Loops = Loops

local ipairs, type, pairs = ipairs, type, pairs

Loops.K = {
  VISIT_YD = 150,  -- a hub visit: givers and turn-ins this close to the run's first (Booty Bay's span 85 yd, Darkshire's 114
                   -- yd: one stop each; Southshore's 157 yd can be two)
  NEAR_YD = 500,   -- a loop's home area: a hub this close is the same loop (Nesingwary's and the Rebel Camp, 330 yd)
  CAMP_YD = 125,   -- a field run: objectives this close to the one before (Search.K.CAMP_YD)
  SPOT_YD = 40,    -- "right there": a pick-up, its objectives and its turn-in this close
}

local KIND = {
  ACCEPT = "hub", TURNIN = "hub", COMPLETE = "field", GRIND = "grind", DUNGEON = "dungeon",
  RUN = "travel", FLY = "travel", BOAT = "travel", HEARTH = "travel", DEATHWARP = "travel",
  BIND = "town", TRAIN = "town", BUY = "town", MAIL = "town", GETFP = "town", CRAFT = "town", COOK = "town",
  BUFF = "town", LOGOFF = "town", AH = "town", -- (new #115: the auction house)
}
Loops.KIND = KIND

-- The group kind of a step (NOTE and unknown types: "note").
function Loops.KindOf(s)
  return type(s) == "table" and KIND[s.type] or "note"
end

-- Where a step is: a FLY's landing (dest) when it has one, else its own map, x, y; nil without them.
function Loops.PlaceOf(s)
  if type(s) ~= "table" then return nil end
  local d = s.type == "FLY" and type(s.dest) == "table" and s.dest or nil
  if d and d.map and d.x and d.y then return d end
  if s.map and s.x and s.y then return s end
  return nil
end
local placeOf = Loops.PlaceOf

-- the place where the step is done (for the runs: the start of a FLY)
local function at(s)
  if type(s) == "table" and s.map and s.x and s.y then return s end
  return nil
end

local function within(dist, a, b, yd)
  if not (a and b) then return true end -- (a step without a place joins: it can neither split nor stretch a run)
  local d = dist(a, b)
  return d ~= nil and d <= yd
end

local function newGroup(k, s, i)
  return { k = k, steps = { s }, first = i, last = i, place = placeOf(s) }
end
local function push(g, s, i)
  g.steps[#g.steps + 1] = s
  g.last = i
  if not g.place then g.place = placeOf(s) end
end

-- What a hub run does, and its "right there" quests (a pick-up whose turn-in is the next step, within SPOT_YD).
local function hubWhat(g, dist)
  local acc, tin = 0, 0
  for k, s in ipairs(g.steps) do
    local t = type(s) == "table" and s.type or nil
    if t == "ACCEPT" then
      acc = acc + 1
      local n = g.steps[k + 1]
      if type(n) == "table" and n.type == "TURNIN" and n.q and n.q == s.q and at(s) and at(n) then
        local d = dist(at(s), at(n))
        if d and d <= Loops.K.SPOT_YD then g.both = g.both or {}; g.both[s.q] = true end
      end
    elseif t == "TURNIN" then
      tin = tin + 1
    end
  end
  if g.both and acc == 1 and tin == 1 then return "both" end
  if tin == 0 then return "pickup" end
  if acc == 0 then return "turnin" end
  return "mixed"
end

-- "Right there" with its objectives: the pick-up at i, the quest's own COMPLETE steps, its turn-in, all within SPOT_YD
-- of the pick-up -> the index of the turn-in, or nil
local function spotEnd(steps, i, dist)
  local s = steps[i]
  if not (type(s) == "table" and s.type == "ACCEPT" and s.q and at(s)) then return nil end
  local j = i + 1
  while type(steps[j]) == "table" and steps[j].type == "COMPLETE" and steps[j].q == s.q do
    if not within(dist, at(s), at(steps[j]), Loops.K.SPOT_YD) then return nil end
    j = j + 1
  end
  local t = steps[j]
  if j > i + 1 and type(t) == "table" and t.type == "TURNIN" and t.q == s.q and at(t)
    and within(dist, at(s), at(t), Loops.K.SPOT_YD) then
    return j
  end
  return nil
end

-- The runs (Loops.K, yards) -> groups. hub: ACCEPT/TURNIN steps within VISIT_YD of the run's first; a pick-up with its own
-- COMPLETE steps and turn-in within SPOT_YD is one "both" group. field: COMPLETE steps within CAMP_YD of the one before.
-- travel, GRIND and DUNGEON are their own group; town: a run within VISIT_YD of its first; NOTE and others join the group before.
local function runs(steps, dist, from)
  local K = Loops.K
  local out, g = {}, nil
  local prevAt -- (a field run's last placed step: the chain)
  local i = from or 1
  while i <= #steps do
    local s = steps[i]
    local j = spotEnd(steps, i, dist)
    if j then
      g = newGroup("hub", s, i)
      for k = i + 1, j do push(g, steps[k], k) end
      g.spot, g.both = true, { [s.q] = true }
      out[#out + 1] = g
      prevAt = at(steps[j]) or prevAt
      i = j + 1
    else
      local k = Loops.KindOf(s)
      local join = false
      if g and k == "note" then
        join = true
      elseif g and g.k == k and not g.spot then
        if k == "hub" or k == "town" then
          join = within(dist, at(g.steps[1]) or g.place, at(s), K.VISIT_YD)
        elseif k == "field" then
          join = within(dist, prevAt, at(s), K.CAMP_YD)
        end
      end
      if join then
        push(g, s, i)
      else
        g = newGroup(k, s, i)
        out[#out + 1] = g
      end
      if at(s) then prevAt = at(s) end
      i = i + 1
    end
  end
  for _, x in ipairs(out) do
    if x.k == "hub" then x.what = x.spot and "both" or hubWhat(x, dist) end
  end
  return out
end

-- a list of groups' state from their steps
local function stateOf(list, done, current)
  local all = true
  for _, x in ipairs(list) do
    if current and current >= x.first and current <= x.last then return "now" end
    if all then
      for _, s in ipairs(x.steps) do
        if not (done and done(s)) then all = false break end
      end
    end
  end
  return all and "done" or "later"
end

local function hasPickup(g)
  for _, s in ipairs(g.steps) do if type(s) == "table" and s.type == "ACCEPT" then return true end end
  return false
end

-- Loops.Build(steps, opts) -> loops, groups. It never moves a step: groups are runs of consecutive steps, each in exactly one.
-- opts = { dist = fn(a, b), stayMap or stayMaps (from the last step on them a step elsewhere opens "leave"; mine = fn(step)
-- exempts another stay's work), done, current, from }. group = { k, steps, first, last, place, what, both, state }; loop = { k, home, back, groups, first, last, state }
function Loops.Build(steps, opts)
  opts = opts or {}
  local dist = opts.dist or function() return nil end
  steps = type(steps) == "table" and steps or {}
  local groups = runs(steps, dist, opts.from)
  local K = Loops.K
  local stay = opts.stayMaps
  if not stay and opts.stayMap then stay = { [opts.stayMap] = true } end
  -- the last group on the stay's maps: a trip elsewhere before it comes back, and is no "leave"
  local lastIn = 0
  local mine = opts.mine
  -- (#121: a group off the maps with another stay's step and none of the stay's own)
  local function foreign(x)
    local other, own = false, false
    for _, s in ipairs(x.steps) do
      local m = mine(s)
      if m == true then own = true elseif m == false then other = true end
    end
    return other and not own
  end
  if stay then
    for gi, x in ipairs(groups) do
      local p = x.place
      if p and p.map and stay[p.map] then lastIn = gi
      elseif mine and p and p.map and foreign(x) then break end
    end
  end
  -- the loops: a hub over NEAR_YD from home (or on another map) opens a new loop; a hub near home after field work is
  -- the return; after it, field work over VISIT_YD from that hub (town work over NEAR_YD) opens a new loop, home the
  -- return's hub when the follow-ups were picked up there (else its first hub is its return); travel joins the next one
  local loops, cur, pend = {}, nil, {}
  local function close()
    if cur then loops[#loops + 1] = cur end
    cur = nil
  end
  local function open(kind)
    close()
    cur = { k = kind or "loop", groups = {} }
  end
  local function add(x)
    for _, p in ipairs(pend) do cur.groups[#cur.groups + 1] = p end
    pend = {}
    cur.groups[#cur.groups + 1] = x
  end
  local leaving = false
  for gi, x in ipairs(groups) do
    local p = x.place
    if not leaving and stay and gi > lastIn and p and p.map and not stay[p.map] then
      leaving = true
      open("leave")
    end
    if leaving then
      add(x)
    elseif x.k == "travel" then
      pend[#pend + 1] = x
    elseif x.k == "note" then
      if cur then add(x) else pend[#pend + 1] = x end
    elseif x.k == "hub" then
      if not cur then
        open(); cur.home = p
      elseif not cur.home and not cur.back then
        if cur.away then cur.back = p else cur.home = p end
      else
        local ref = cur.home or cur.back
        if within(dist, ref, p, K.NEAR_YD) then
          if cur.away and not cur.back then cur.back = ref end
        else
          open(); cur.home = p
        end
      end
      -- (the follow-ups picked up at the return start the next loop there)
      if cur.back and cur.away and hasPickup(x) then cur.nextHome = p end
      add(x)
    else -- field, grind, dungeon, town
      if not cur then
        open()
      else
        local ref = cur.home or cur.back
        local far = ref and p and not within(dist, ref, p, K.NEAR_YD)
        -- (after the return, work that leaves the hub is the next loop's)
        local gone = cur.back and p and not within(dist, cur.back, p, x.k == "town" and K.NEAR_YD or K.VISIT_YD)
        if cur.back and (far or gone) then
          local h = cur.nextHome
          open()
          cur.home = h
        elseif x.k ~= "town" and (far or not ref) then
          cur.away = true
        end
      end
      if x.k ~= "town" and not (cur.home or cur.back) then cur.away = true end
      if x.k ~= "town" and cur.home and p and not within(dist, cur.home, p, K.NEAR_YD) then cur.away = true end
      add(x)
    end
  end
  if #pend > 0 then
    if not cur then open() end
    for _, p in ipairs(pend) do cur.groups[#cur.groups + 1] = p end
    pend = {}
  end
  close()
  for _, x in ipairs(groups) do x.state = stateOf({ x }, opts.done, opts.current) end
  for _, l in ipairs(loops) do
    l.first, l.last = l.groups[1].first, l.groups[#l.groups].last
    l.state = stateOf(l.groups, opts.done, opts.current)
    l.away, l.nextHome = nil, nil
  end
  return loops, groups
end

-- The n groups (default 5) from the one holding step `index` (default: the first not done): the batched rows of NOW
-- and NEXT. -> list
function Loops.Next(groups, index, n)
  local out = {}
  n = n or 5
  for _, x in ipairs(groups or {}) do
    if #out >= n then break end
    if (index and x.last >= index) or (not index and x.state ~= "done") then out[#out + 1] = x end
  end
  return out
end

-- The lines that left a hub with a ready pick-up there and came back for it. seq: the stage search's items or steps. A lower
-- bound: a pick-up left in the hub the line starts from is not counted. -> n, {{k (the accept's index), j (the earlier visit's), q}...}
function Loops.Revisits(seq, dist)
  local K = Loops.K
  local n, list = 0, {}
  if type(seq) ~= "table" or not dist then return n, list end
  local function rank(it)
    if it.rank then return it.rank end
    return (it.type == "ACCEPT" and 1) or (it.type == "TURNIN" and 3) or nil
  end
  local function pos(it)
    if it.pos ~= nil or it.rank then return it.pos end
    return at(it)
  end
  local tin = {}
  for i, it in ipairs(seq) do
    if type(it) == "table" and it.q and rank(it) == 3 and not tin[it.q] then tin[it.q] = i end
  end
  for k, it in ipairs(seq) do
    local P = type(it) == "table" and rank(it) == 1 and pos(it) or nil
    if P then
      local from = 1
      for _, q in ipairs(type(it.needs) == "table" and it.needs or {}) do
        local t = tin[q]
        if t and t < k and t + 1 > from then from = t + 1 end
      end
      for j = from, k - 1 do
        local o = seq[j]
        local op = type(o) == "table" and pos(o) or nil
        if op then
          local d = dist(op, P)
          if d and d <= K.VISIT_YD then
            local left = false
            for m = j + 1, k - 1 do
              local mp = type(seq[m]) == "table" and pos(seq[m]) or nil
              if mp then
                local dm = dist(mp, P)
                if dm == nil or dm > K.VISIT_YD then left = true break end
              end
            end
            if left then
              n = n + 1
              list[#list + 1] = { k = k, j = j, q = it.q }
            end
            break
          end
        end
      end
    end
  end
  return n, list
end

-- an item after which you stand elsewhere (the Hearthstone, a death warp, a landing): it ends a hub visit
local function warps(it)
  return type(it) == "table" and (it.tp ~= nil or it.move == "hearth" or it.move == "death")
end

-- What the line fetches on a later visit to a hub where it was ready (the measure the hub batch repairs). Unlike Revisits:
-- the start (from) is visit 0, a visit may begin with a pick-up's hand-in, a move ends a visit; opts.turnins adds hand-ins.
-- seq as Revisits'. -> n, {{k, j (the earlier visit's first, 0: from), e (its last), lo, q, turnin}...}
function Loops.Fetches(seq, dist, from, opts)
  local K = Loops.K
  local n, list = 0, {}
  if type(seq) ~= "table" or not dist then return n, list end
  local function rank(it)
    if it.rank then return it.rank end
    return (it.type == "ACCEPT" and 1) or (it.type == "TURNIN" and 3) or nil
  end
  local function pos(it)
    if it.pos ~= nil or it.rank then return it.pos end
    return at(it)
  end
  local tin, last = {}, {}
  for i, it in ipairs(seq) do
    if type(it) == "table" and it.q then
      local r = rank(it)
      if r == 3 and not tin[it.q] then tin[it.q] = i end
      if r == 1 or r == 2 then last[it.q] = i end
    end
  end
  local tins = opts and opts.turnins
  for k, it in ipairs(seq) do
    local r = type(it) == "table" and rank(it) or nil
    local P = (r == 1 or (tins and r == 3 and not it.hold and not it.later)) and pos(it) or nil
    if P then
      local ready = 0 -- (the index after which it may go)
      if r == 1 then
        for _, q in ipairs(type(it.needs) == "table" and it.needs or {}) do
          local t = tin[q]
          if t and t < k and t > ready then ready = t end
        end
      else
        local l = last[it.q]
        if l and l < k then ready = l end
      end
      for j = (ready > 0 or not from) and math.max(ready, 1) or 0, k - 1 do
        local o = j == 0 and from or seq[j]
        local op = j == 0 and from or (type(o) == "table" and not warps(o) and pos(o) or nil)
        if op then
          local d = dist(op, P)
          if d and d <= K.VISIT_YD then
            local e, left = j, false
            for m = j + 1, k - 1 do
              local o2 = seq[m]
              if warps(o2) then left = true break end
              local mp = type(o2) == "table" and pos(o2) or nil
              if mp then
                local dm = dist(mp, P)
                if dm == nil or dm > K.VISIT_YD then left = true break end
              end
              e = m
            end
            if left then
              n = n + 1
              list[#list + 1] = { k = k, j = j, e = e, lo = math.max(ready, j - 1, 0), q = it.q, turnin = r == 3 or nil }
            end
            break
          end
        end
      end
    end
  end
  return n, list
end

-- the yards a place P adds between order[p] and order[p + 1] (the placed items around it; from before the first; after
-- a warp with no landing known, nothing before it)
local function detour(order, p, P, dist, from)
  local prev, nxt = from, nil
  for m = p, 1, -1 do
    local o = order[m]
    if warps(o) then prev = o.tp break end
    local op = type(o) == "table" and (o.pos or at(o)) or nil
    if op then prev = op break end
  end
  for m = p + 1, #order do
    local o = order[m]
    local op = type(o) == "table" and (o.pos or at(o)) or nil
    if op then nxt = op break end
  end
  local function d(a, b) return (a and b) and (dist(a, b) or 1e6) or 0 end
  if not prev then return d(P, nxt) end
  if not nxt then return d(prev, P) end
  return d(prev, P) + d(P, nxt) - d(prev, nxt)
end

-- Loops.Batch(seq, list, dist, from, allow): each fetch of list (Fetches' entries of one stop) moved into its earlier visit,
-- at the place that adds the fewest yards; allow(item, prev) -> false where it may not go. -> the new order (nil: nothing
-- moved), the items no place allowed
function Loops.Batch(seq, list, dist, from, allow)
  if type(seq) ~= "table" or type(list) ~= "table" or not dist then return nil end
  local order, moved, any, gated = {}, {}, false, nil
  for i, it in ipairs(seq) do order[i] = it end
  local function idxOf(x)
    for i, o in ipairs(order) do if o == x then return i end end
    return nil
  end
  for _, r in ipairs(list) do
    local it = seq[r.k]
    local P = type(it) == "table" and not it.opt and (it.pos or at(it)) or nil
    local cur = P and idxOf(it)
    if cur then
      table.remove(order, cur)
      local lo = r.lo > 0 and idxOf(seq[r.lo]) or 0
      local hi = r.e > 0 and idxOf(seq[r.e]) or 0
      local bp, bc
      for p = lo or 0, hi or 0 do
        local prev
        for m = p, 1, -1 do if not moved[order[m]] then prev = order[m] break end end
        if not allow or allow(it, prev) then
          local c = detour(order, p, P, dist, from)
          if not bc or c < bc - 1e-9 then bp, bc = p, c end
        end
      end
      if bp then
        table.insert(order, bp + 1, it)
        moved[it], any = true, true
      else
        table.insert(order, cur, it)
        gated = gated or {}
        gated[#gated + 1] = it
      end
    end
  end
  return any and order or nil, gated
end
