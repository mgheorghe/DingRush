-- DingRush: the stage search: a deterministic beam over macro-actions orders the live plan's items in seconds (docs/DESIGN-V6.md
-- 5.4). Searched at every event; Nodes:Place puts the node types in after it. Part 1 of 2 (scope, line, bounds, actions,
-- rollout); Search.Stage and the hub batch are in SearchStage.lua.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)

local Search = {}
DR.Search = Search

local floor, max, min, sqrt = math.floor, math.max, math.min, math.sqrt
local ipairs, pairs, type = ipairs, pairs, type
local tsort, tconcat = table.sort, table.concat
local unpackT = table.unpack or unpack

local K = {
  BEAM = 8,          -- lines kept a ply (docs/ALGORITHM.md 7.4: ESTIMATE, grid 4 / 8 / 16)
  DEPTH = 20,        -- macro-actions at most
  NEAR = 4,          -- branches: the nearest actions by travel seconds ...
  RATE = 2,          -- ... and the best by XP per second
  NODES = 2000,      -- lines made at most
  STAGE_MS = 40, -- one stage search's CPU at most, ms (x1.5: block_cpubudget17's client estimate, whose budget is 70)
  STOP_YD = 30,      -- givers or turn-ins this close are one stop (tools/hubs.py STOP_YD)
  CAMP_YD = 125, -- objectives this close are one camp visit (Router's HUNT camp radius)
  PHI_LOG = 1,       -- the log's potential at the line's end (grid 0.5 / 1.0)
  SIDE_RATE = 0.3,   -- worth doing: a new quest's rate at least this x the XP a second (0.5; the grid 0 /
                     -- 0.2 / 0.3 / 0.4 / 0.5 on the 17 transitions: 0.3, ROUTER-SCORECARD.md "V5 S5")
  BOUND = 1,         -- 0: no branch-and-bound (a test's check that it loses nothing)
  KEEP_LOG = 0,      -- 1: the quests of your log in the scope are done in the line too (only new ones may be left)
  EXIT_W = 1, -- the weight of the leg to the next milestone in exit
  NEAR_TIE = 30, -- a runner-up line within this many seconds is "about equal" (the decision record)
  PACK = 1, -- new #127: objectives on the same mobs share their kills (0: off)
  PACK_N = 4, -- the partners that need more of a mob, at most, an item keeps per mob
  KEEP_SEC = 30, -- the route's own line is kept while the best line beats it by less than this (0: off)
  LOOP_FIX = 1, -- new #121: the hub batch of the line (hubBatch; 0: off, the line as the beam left it)
  LOOP_SLACK = 60, -- the seconds a batched stop may add (the owner's 60 s, 29 Nov)
  LOOP_PASSES = 4, -- batched stops tried a search, at most
  LOOP_FROM = 1, -- 1: where the line starts is a visit too (a ready giver next to you is not left for later)
  LOOP_TURNIN = 1, -- 1: a hand-in ready at an earlier visit to its hub is batched there too (Loops.Fetches turnins)
  OROPT = 0, -- new #168: 1: the or-opt polish of the beam's line (orOpt; off, #245: not a clear win)
  OROPT_SEG = 3, -- the items a move takes at most (one run of the line)
  OROPT_NEAR = 6, -- the places a run may go: its nearest, in yards
  OROPT_PLAYS = 12, -- exact plays a polish, at most
  OPT_DROP = 8, -- #657: lines without one of its optional quests tried against the best line, at most (0: off)
}
Search.K = K

-- a constant, or its experiment override: tools/scenarios.py --hubs-k S5_<NAME>=v (read from Hubs.K)
local function kv(name)
  local HK = DR.Hubs and DR.Hubs.K
  local v = HK and HK["S5_" .. name]
  if v ~= nil then return v end
  return K[name]
end

local LEG_QUIET = 0.1 -- ms of a stretch under which Search.Stage does not pause before a leg (E.legPause)

local function clock()
  local f = debugprofilestop
  if f then return f() end
  return (GetTime and GetTime() or 0) * 1000
end


local function copyList(t)
  if not t then return nil end
  local out = {}
  for k, v in ipairs(t) do out[k] = v end
  return out
end

-- items -> the open items (1..n), the held ones (after the line, as Greedy puts them) and the facts the search reads: per
-- item its quest, the earlier items of its quest, the turn-ins it needs; the groups (stops and camps).
local function scopeOf(items, E)
  local open, held, heldQ = {}, {}, {}
  for _, it in ipairs(items) do
    if it.hold then held[#held + 1] = it
    elseif it.later and it.rank == 3 and it.q then heldQ[it.q] = (heldQ[it.q] or 0) + (it.x or 0)
    elseif not it.run then open[#open + 1] = it end
  end
  local n = #open
  local byQ, turnOf = {}, {}
  for i, it in ipairs(open) do
    local q = it.q
    if q then
      local r = byQ[q]
      if not r then r = {}; byQ[q] = r end
      r[#r + 1] = i
      if it.rank == 3 then turnOf[q] = i end
    end
  end
  local before, needs = {}, {}
  for i, it in ipairs(open) do
    local b
    if it.q and it.rank then
      for _, j in ipairs(byQ[it.q]) do
        local o = open[j]
        if j ~= i and o.rank and o.rank < it.rank then b = b or {}; b[#b + 1] = j end
      end
    end
    before[i] = b
    if it.needs then
      local nd
      for _, r in ipairs(it.needs) do
        local j = turnOf[r]
        if j and j ~= i then nd = nd or {}; nd[#nd + 1] = j end
      end
      needs[i] = nd
    end
  end
  -- groups: accepts and turn-ins within STOP_YD of the group's first item, objectives within CAMP_YD; an item with no
  -- place is a group of its own; an optional item groups only with the optional items of its quest and kind (a stop or
  -- camp visit of the plan's items never sweeps it up; the catch-up's kills are a group of their own)
  local PD, groups, gOf = E.PD, {}, {}
  local stopYd, campYd = kv("STOP_YD"), kv("CAMP_YD")
  local nMand, missing, mv, hearth = 0, {}, nil, nil
  for i, it in ipairs(open) do
    local kind = it.rank == 1 and 1 or it.rank == 3 and 3 or 2
    if it.opt then kind = it.q and (10 + kind + 4 * it.q) or (-i) else nMand = nMand + 1 end
    if it.move then -- (a move is a group of its own)
      kind = -i
      mv = mv or {}
      mv[i] = it.move
      if it.move == "hearth" then hearth = i end
    end
    if (it.miss or 0) > 0 then missing[#missing + 1] = i end
    local g
    if it.pos and PD then
      local yd = kind == 2 and campYd or stopYd
      for _, o in ipairs(groups) do
        if o.kind == kind and o.at then
          local d = PD(o.at, it.pos)
          if d and d <= yd then g = o break end
        end
      end
    end
    if not g then
      g = { kind = kind, at = it.pos, items = {}, id = #groups + 1,
        mv = (it.move == "hearth" or it.move == "death") or nil }
      groups[#groups + 1] = g
    end
    g.items[#g.items + 1] = i
    gOf[i] = g
    if E.slice and i % 16 == 0 then E.slice() end -- (#118: the places compared, a stretch every 16 items)
  end
  local heldList = {}
  for q, x in pairs(heldQ) do heldList[#heldList + 1] = { q = q, x = x } end
  tsort(heldList, function(a, b) return a.q < b.q end)
  -- the items' numbers in arrays for the hot loops (the same values, summed in the same order), what an item waits for
  -- (before and needs, one list), the turn-ins (the forced moves look at them only)
  local X, W, PEN, V, REQ, POS, RANK, OPT, deps, tin = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
  local WORK, TP, SPEED, DTH = {}, {}, {}, {} -- (#118: apply's item fields; #295: a priced gate's deaths)
  for i, it in ipairs(open) do
    X[i], W[i], PEN[i], V[i], DTH[i] = it.x or 0, it.w or 0, it.pen or 0, it.v or 0, it.dr or false
    REQ[i], POS[i], RANK[i], OPT[i] = it.req or false, it.pos or false, it.rank or false, it.opt and true or false
    WORK[i], TP[i], SPEED[i] = (it.rank == 2 or it.kill) and true or false, it.tp or false, it.speed or false
    local b, nd = before[i], needs[i]
    local d = false
    if b or nd then
      d = {}
      for _, j in ipairs(b or NO_LIST) do d[#d + 1] = j end
      for _, j in ipairs(nd or NO_LIST) do d[#d + 1] = j end
    end
    deps[i] = d
    if it.rank == 3 then tin[#tin + 1] = i end
  end
  -- per item how many of what it waits for are not done yet (need0, a line's nd.need), and per item the items that
  -- wait for it (rdeps; an item named twice counts twice): an item may go when its count is 0, the same answer as
  -- walking its list (avail, actionsOf), without the walk
  local need0, rdeps = {}, {}
  for i = 1, #open do
    local d = deps[i]
    need0[i] = d and #d or 0
    if d then
      for _, j in ipairs(d) do
        local r = rdeps[j]
        if not r then r = {}; rdeps[j] = r end
        r[#r + 1] = i
      end
    end
  end
  -- Quest packs: objectives of other quests on the same mobs (it.byMob = {[npc] = {sec, kxp}}) share their kills, as cost.py does
  -- (the largest need's, not the sum). A shared mob's seconds and kill XP are the item's credit when a partner is surely done
  -- alongside (packCredit). The bound takes each item's work less its credit (S.WB); the dominance cut and Search.Marginal stay uncredited.
  local PK, WB, accOf = nil, W, nil
  if kv("PACK") ~= 0 then
    local mi = {}
    for i, it in ipairs(open) do
      if it.rank == 2 and it.q and type(it.byMob) == "table" and next(it.byMob) then mi[#mi + 1] = i end
    end
    if #mi >= 2 then
      local byNpc = {} -- npc -> {item...}
      for _, i in ipairs(mi) do
        for npc in pairs(open[i].byMob) do
          local l = byNpc[npc]
          if not l then l = {}; byNpc[npc] = l end
          l[#l + 1] = i
        end
      end
      local npcs = {}
      for npc, l in pairs(byNpc) do if #l >= 2 then npcs[#npcs + 1] = npc end end
      tsort(npcs)
      local N = kv("PACK_N")
      for _, npc in ipairs(npcs) do
        local l = byNpc[npc]
        tsort(l)
        for _, i in ipairs(l) do
          local e = open[i].byMob[npc]
          local si = tonumber(e.sec) or 0
          local larger = {}
          for _, j in ipairs(l) do
            local f = open[j].byMob[npc]
            local sj = tonumber(f.sec) or 0
            if open[j].q ~= open[i].q and (sj > si or (sj == si and j < i)) and #larger < N then larger[#larger + 1] = j end
          end
          if #larger > 0 and si > 0 then
            PK = PK or {}
            PK[i] = PK[i] or {}
            local l2 = PK[i]
            l2[#l2 + 1] = { si, tonumber(e.kxp) or 0, larger }
          end
        end
      end
      if PK then
        WB, accOf = {}, {}
        for i = 1, #open do WB[i] = W[i] end
        for i, l in pairs(PK) do
          local c = 0
          for _, m in ipairs(l) do c = c + m[1] end
          WB[i] = max(0, W[i] - c)
        end
        for q, l in pairs(byQ) do
          for _, j in ipairs(l) do if open[j].rank == 1 then accOf[q] = j end end
        end
      end
    end
  end
  -- what each item adds to the bound in seconds at mult 1 (boundBelow), their sum and the XP the undone items hold
  local Cb, uC, absC, posX = {}, 0, 0, {}
  for i, it in ipairs(open) do
    local sb = WB[i] * 1 + PEN[i] - V[i]
    local c = 0
    if E.full and not it.opt then c = sb elseif sb < 0 then c = sb end
    Cb[i] = c
    uC, absC = uC + c, absC + (c < 0 and -c or c)
    if X[i] > 0 then posX[#posX + 1] = i end
  end
  return { open = open, held = held, n = n, byQ = byQ, before = before, needs = needs, groups = groups, gOf = gOf,
    nMand = nMand, heldList = heldList, missing = missing, mv = mv, hearth = hearth, X = X, W = W, PEN = PEN, V = V,
    REQ = REQ, POS = POS, RANK = RANK, OPT = OPT, WORK = WORK, TP = TP, SPEED = SPEED, DTH = DTH, deps = deps, tin = tin, Cb = Cb,
    uC0 = uC, absC = absC, posX = posX, need0 = need0, rdeps = rdeps, PK = PK, WB = WB, accOf = accOf }
end

-- ctx.tail memoised by its XP (a function of the XP alone through one search: the plan's tail, Plan.TailAt)
local function memoTail(f, E)
  if not f then return nil end
  local memo = {}
  E.tailM, E.tailRaw = memo, f
  return function(x)
    local v = memo[x]
    if v == nil then
      v = f(x)
      memo[x] = v
    end
    return v
  end
end

-- A line (node): what Replan:Score keeps while it walks a sequence: the items done (dm: "0"/"1" array; its string, the mask,
-- via maskOf), where it stands (at: the item that put it there, 0 at the start) and how it got there (parent, add: the items
-- of its last action). need[n + k]: per quest k of S.quests the bits of its items done; S.qBit: the log term's memo key, secEnd
local function rootOf(S, ctx)
  local dm = {}
  for i = 1, S.n do dm[i] = "0" end
  return { dm = dm, need = { unpackT(S.need0) }, pos = ctx.from, at = 0, T = 0, Tt = 0, XP = 0, level = ctx.level,
    xpLeft = ctx.xpLeft, viol = 0, pen = 0, sd2 = 0, mult = 1, done = 0, mand = 0, ply = 0, open = 0,
    logLeft = S.logItems, bind = ctx.bind, hAt = S.hearth and (S.open[S.hearth].after or 0) or 0, uC = S.uC0 }
end

local function child(p)
  return { dm = { unpackT(p.dm) }, need = { unpackT(p.need) }, pos = p.pos, at = p.at, T = p.T, Tt = p.Tt, XP = p.XP, level = p.level,
    xpLeft = p.xpLeft, viol = p.viol, pen = p.pen, sd2 = p.sd2, mult = p.mult, done = p.done, mand = p.mand, ply = p.ply,
    parent = p, open = p.open, logLeft = p.logLeft, first = p.first, bind = p.bind, hAt = p.hAt, uC = p.uC }
end

local function maskOf(nd)
  local m = nd.mask
  if not m then m = tconcat(nd.dm); nd.mask = m end
  return m
end

-- a line may be the answer: every quest it took is handed in (a quest taken is done in the line that takes it; one
-- in your log before may wait), and with E.full (no drop switch), every item of the scope that is not optional done
local function answer(S, E, nd)
  if nd.open ~= 0 then return false end
  if E.full then return nd.mand == S.nMand end
  return not E.keepLog or nd.logLeft == 0
end

-- a is a better answer than b: it may be one, and more J (fewer seconds), or as much (within a hundredth) with more done
-- (what waits is not worth more than doing it now)
local function better(S, E, a, b)
  if not answer(S, E, a) then return false end
  -- the best answer of each first action (the runner-up line of the decision record)
  local bf = E.byFirst
  if bf and a.first and a.J then
    local o = bf[a.first]
    if not o or a.J > o.J + 0.01 then bf[a.first] = a end
  end
  local ja, jb = a.J, b.J or -math.huge
  if ja > jb + 0.01 then return true end
  return ja > jb - 0.01 and (a.done or 0) > (b.done or 0)
end

local function avail(S, nd, i)
  local dm = nd.dm
  if dm[i] == "1" then return false end
  local mv = S.mv
  -- the Hearthstone needs a bind and its cooldown over
  if mv and mv[i] == "hearth" and not (nd.bind and nd.T >= nd.hAt) then return false end
  return nd.need[i] == 0
end

-- the leg between two places, memoised in ctx.tc as Replan:Score does; a leg not priced yet may walk the roads
-- (TravelNet, Roads.Walk's A*), so Search.Stage ends its stretch before it (E.legPause)
local function leg(E, a, b)
  if not (a and b) then return 0 end
  local tc = E.tc
  local row = tc[a]
  if not row then row = {}; tc[a] = row end
  local t = row[b]
  if not t then
    local lp = E.legPause
    if lp then lp() end
    t = E.travel(a, b) or 0
    row[b] = t
  end
  return t
end

-- The credit item i takes (S.PK[i]: per shared mob its seconds, kill XP and the partners that need more). A mob's share counts
-- when a partner is surely done alongside: its quest surely finished by the line, done in this very action, or done before
-- while i's quest was in your log from the start. -> seconds, kill XP
local function packCredit(S, E, nd, i, pk)
  local dm, open, accOf, OPT, add = nd.dm, S.open, S.accOf, S.OPT, nd.add
  local inLogI = S.inLog[open[i].q]
  local c, cx = 0, 0
  for k = 1, #pk do
    local m = pk[k]
    local ps = m[3]
    for n = 1, #ps do
      local j = ps[n]
      local ok
      if dm[j] ~= "1" then
        local q = open[j].q
        local a = accOf[q]
        ok = (a and dm[a] == "1") or (not a and S.inLog[q] and E.full and not OPT[j])
      else
        ok = inLogI
        if not ok and nd.inAct and add then -- (one camp visit: done together, whichever went first)
          for t = 1, #add do if add[t] == j then ok = true break end end
        end
      end
      if ok then c, cx = c + m[1], cx + m[2] break end
    end
  end
  return c, cx
end

-- one item onto the line: Replan:Score's step, exactly
local function apply(S, E, nd, i)
  local v = S.V[i]
  nd.pen = nd.pen + S.PEN[i] - v
  local w = S.W[i]
  local pk, cx = S.PK and S.PK[i], 0
  if pk then
    local c
    c, cx = packCredit(S, E, nd, i, pk)
    if c > 0 then w = max(0, w - c) end
  end
  if nd.mult < 1 and S.WORK[i] then w = w * nd.mult end
  local ip = S.POS[i]
  if ip then
    local pos = nd.pos
    if pos then
      local row = E.tc[pos]
      local t = row and row[ip]
      if not t then t = leg(E, pos, ip) end
      nd.T, nd.Tt = nd.T + t, nd.Tt + t
    end
    nd.pos, nd.at = ip, i
  end
  local tp = S.TP[i]
  if tp then nd.pos = tp end
  local m = S.mv and S.mv[i]
  if m then -- (the moves: Moves)
    local it = S.open[i]
    if m == "hearth" then
      nd.pos, nd.at = nd.bind, i
      nd.hAt = nd.T + w + (it.cd or 3600)
    elseif m == "death" then
      local g, sec = E.warp(nd.pos, nd.level)
      if g then nd.pos, nd.at, w = g, i, sec end
    elseif m == "bind" and it.pos then
      nd.bind = it.pos
    end
  end
  local level = nd.level
  local req = S.REQ[i]
  if req and level < req then nd.viol = nd.viol + 1 end
  if E.kappa and S.RANK[i] == 2 then local sw = E.SD_ITEM * w; nd.sd2 = nd.sd2 + sw * sw end
  local dr = S.DTH[i]
  if dr then
    local ds, dv = DR.Replan.DeathAt(dr, level)
    nd.pen = nd.pen + ds
    if E.kappa then nd.sd2 = nd.sd2 + dv end
  end
  local x = level < 60 and S.X[i] or 0
  if cx > 0 then x = max(0, x - cx) end
  nd.T, nd.XP = nd.T + w, nd.XP + x
  nd.xpLeft = nd.xpLeft - x
  local sp = S.SPEED[i]
  if sp then nd.mult = nd.mult * (1 - sp) end
  while nd.xpLeft <= 0 and nd.level < 60 do
    nd.level = nd.level + 1
    nd.xpLeft = nd.xpLeft + E.xpFor(nd.level)
  end
  if nd.level >= 60 and nd.xpLeft < 0 then nd.XP, nd.xpLeft = nd.XP + nd.xpLeft, 0 end
  nd.dm[i], nd.mask = "1", nil
  local need = nd.need
  local qk = S.qOf[i]
  if qk then need[qk] = need[qk] + S.qBit[i] end
  local rd = S.rdeps[i]
  if rd then
    for k = 1, #rd do local j = rd[k]; need[j] = need[j] - 1 end
  end
  nd.uC = nd.uC - S.Cb[i]
  nd.done = nd.done + 1
  if not S.OPT[i] then nd.mand = nd.mand + 1 end
  local d = S.dOpen[i] -- (a quest taken: its accept opens it, its turn-in closes it; a log quest's item: one less)
  if d then nd.open = nd.open + d elseif S.dLog[i] then nd.logLeft = nd.logLeft - 1 end
  local add = nd.add
  if not add then add = {}; nd.add = add end
  add[#add + 1] = i
end

-- J of the line so far, without the end terms: minus its seconds (more is better)
local function core(E, nd)
  local x = nd.T + E.GATE_PEN * nd.viol + nd.pen
  if E.kappa then x = x + E.kappa * sqrt(nd.sd2) end
  return -x
end

-- the XP of the quests whose turn-in the plan does later (S.heldList) that the line finishes: none of the quest's
-- items in the scope left undone
local function heldXP(S, nd)
  local x = 0
  local dm = nd.dm
  for _, h in ipairs(S.heldList) do
    local ok = true
    for _, j in ipairs(S.byQ[h.q] or NO_LIST) do if dm[j] ~= "1" then ok = false break end end
    if ok then x = x + h.x end
  end
  return x
end

-- per quest of the scope (S.quests' order) its items in the quest's order, which of them keep it out of the log's
-- term (its accept, an optional item: S.qStopAt), and per item where its quest's bits are in a line's need (S.qOf,
-- n + the quest's index) and its bit
local QBITS = 20 -- (a quest of more items is walked every time, not memoised)
local function questLists(S)
  local items, stopAt, qOf, qBit, qKey, qReq, qAll, qHead, dOpen, dLog = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
  local n0, need0 = S.n, S.need0
  for k, q in ipairs(S.quests) do
    local list = S.byQ[q]
    local small = #list <= QBITS
    items[k], need0[n0 + k] = list, 0
    qKey[k] = small and k * 2 ^ QBITS or false
    local all = 0
    for m, j in ipairs(list) do
      local it = S.open[j]
      if it.rank == 1 or it.opt then stopAt[j] = true end
      if it.req or it.dr then qReq[k] = true end -- (its walk depends on the level)
      qOf[j], qBit[j] = n0 + k, 2 ^ (m - 1)
      if S.taken[q] then dOpen[j] = it.rank == 1 and 1 or it.rank == 3 and -1 or nil
      elseif S.inLog[q] then dLog[j] = true end
      all = all + 2 ^ (m - 1)
    end
    -- (a quest all done, or whose first item keeps it out and is not done, holds nothing and asks no leg)
    qAll[k], qHead[k] = small and all, small and stopAt[list[1]] and list[1] or false
  end
  S.qItems, S.qStopAt, S.qOf, S.qBit, S.qKey, S.qReq, S.qAll, S.qHead = items, stopAt, qOf, qBit, qKey, qReq, qAll,
    qHead
  S.dOpen, S.dLog = dOpen, dLog
end

-- one quest's part of the log's term from pos: false when it is not left in the log or holds no XP, else {its XP,
-- its seconds}; its legs are asked in the walk's order, and the same pos, items done and level give the same answer
local function logWalk(S, E, list, dm, pos, level)
  local stopAt, X, W, PEN, V, REQ, POS = S.qStopAt, S.X, S.W, S.PEN, S.V, S.REQ, S.POS
  local gate, tc = E.GATE_PEN, E.tc
  local xl, wl, last = 0, 0, pos
  for m = 1, #list do
    local j = list[m]
    if dm[j] ~= "1" then
      if stopAt[j] then return false end
      xl, wl = xl + X[j], wl + W[j] + PEN[j] - V[j]
      local r = REQ[j]
      if r and level < r then wl = wl + gate end
      local dr = S.DTH[j]
      if dr then wl = wl + DR.Replan.DeathAt(dr, level) end
      local p = POS[j]
      if p then
        if last then
          local row = tc[last]
          local t = row and row[p]
          if not t then t = leg(E, last, p) end
          wl = wl + t
        end
        last = p
      end
    end
  end
  if xl > 0 then return { xl, wl } end
  return false
end

-- the end terms past core, in seconds: the exit leg (EXIT_W x the leg to ctx.exitTo, the next milestone's place), the
-- tail (ctx.tail(XP_end): the plan's seconds from the next milestone, Plan.TailAt), the miss costs, the log's term.
-- XP_end: the line's XP plus that of the quests it finishes whose turn-in the plan does later (it.later, not walked)
local function secEnd(S, E, nd)
  local pos = nd.pos
  local exitTo = E.exitTo
  local exitLeg = 0
  if exitTo and pos then
    local row = E.tc[pos]
    local t = row and row[exitTo]
    if not t then t = leg(E, pos, exitTo) end
    exitLeg = E.EXIT_W * t
  end
  if exitLeg > 0 and S.mv then exitLeg = min(exitLeg, E.EXIT_W * E.moveTo(S, nd, E.exitTo)) end
  local xpEnd = nd.XP + heldXP(S, nd)
  local tailF = E.tail
  local tm, tailRaw = E.tailM, E.tailRaw
  local tail = tailF and tailF(xpEnd) or 0
  local miss = 0
  local dm = nd.dm
  local missing = S.missing
  for k = 1, #missing do local i = missing[k]; if dm[i] ~= "1" then miss = miss + S.open[i].miss end end
  local logPot = 0
  if E.PHI_LOG > 0 and nd.done < S.n and tailF then
    -- (the drop switch: a quest of the log the line leaves waits for the next plan; what it would still save)
    -- (#118: each quest's walk memoised by pos, its items done (need[n + k]) and the level when it has gates: a walk
    -- asks the same legs in the same order, and a repeat would find them all in E.tc)
    local qItems, qKey, qReq, qAll, qHead, need, n0 = S.qItems, S.qKey, S.qReq, S.qAll, S.qHead, nd.need, S.n
    local level, phi, memo = nd.level, E.PHI_LOG, E.logM
    local mp = memo[pos or memo]
    if not mp then mp = {}; memo[pos or memo] = mp end
    for k = 1, #qItems do
      local e
      local key, h = qKey[k], qHead[k]
      local c = need[n0 + k]
      if key and (c == qAll[k] or (h and dm[h] ~= "1")) then
        e = false
      elseif key then
        key = key + c
        local slot = mp
        if qReq[k] then
          slot = mp[key]
          if not slot then slot = {}; mp[key] = slot end
          key = level
        end
        e = slot[key]
        if e == nil then e = logWalk(S, E, qItems[k], dm, pos, level); slot[key] = e end
      else
        e = logWalk(S, E, qItems[k], dm, pos, level)
      end
      if e then
        local xe = xpEnd + e[1]
        local te = tm[xe]
        if te == nil then te = tailRaw(xe); tm[xe] = te end
        local v = tail - te - e[2]
        if v > 0 then logPot = logPot - phi * v end
      end
    end
  end
  return exitLeg, tail, miss, logPot
end

-- the terms of a line that ends here, in seconds (they re-add to -J: the decision record)
local function secTerms(S, E, nd)
  local exitLeg, tail, miss, logPot = secEnd(S, E, nd)
  return { travel = nd.Tt, work = nd.T - nd.Tt, risk = E.kappa and E.kappa * sqrt(nd.sd2) or 0,
    gates = E.GATE_PEN * nd.viol, pen = nd.pen, exit = exitLeg, tail = tail, miss = miss, log = logPot }
end
local TERMS = { "travel", "work", "risk", "gates", "pen", "exit", "tail", "miss", "log" }
Search.TERMS = TERMS
local function sumTerms(t)
  local x = 0
  for _, k in ipairs(TERMS) do x = x + t[k] end
  return x
end
Search.SumTerms = sumTerms

-- J if the line ends here, in seconds (lower is better; nd.J holds minus it): J = T + kappa x sd + GATE_PEN x viol + pen + exit(end)
-- T the legs (ctx.tc memoised) and the work (it.w); viol the items done below it.req; pen = it.pen - it.v;
-- exit(end) = EXIT_W x leg(end > ctx.exitTo) + ctx.tail(XP_end) + the it.miss of items not done + the log's term
local function endValue(S, E, nd)
  -- (sumTerms(secTerms(...)) without the table: the same terms added in TERMS' order)
  local exitLeg, tail, miss, logPot = secEnd(S, E, nd)
  local x = 0 + nd.Tt
  x = x + (nd.T - nd.Tt)
  x = x + (E.kappa and E.kappa * sqrt(nd.sd2) or 0)
  x = x + E.GATE_PEN * nd.viol
  x = x + nd.pen
  x = x + exitLeg
  x = x + tail
  x = x + miss
  x = x + logPot
  nd.J = -x
  return nd.J
end

-- the bound: J so far less the least what is left can add (below). No line that goes on from here, or ends anywhere
-- after, scores more.
local function boundExact(S, E, nd, ub)
    -- the items still to do that every answer does (the whole stage) add their own seconds at least (no travel), the
    -- others only what makes them cheaper; the tail is at most what all the XP left makes it; the exit leg, the miss
    -- costs and the log's term are at least 0 (the log's is at most what the XP saves, counted)
    local xp = nd.XP
    local dm, mult, full, opt = nd.dm, nd.mult, E.full, S.OPT
    local X, W, PEN, V = S.X, S.WB or S.W, S.PEN, S.V -- (the work less the pack credits)
    for i = 1, S.n do
      if dm[i] ~= "1" then
        local s = W[i] * mult + PEN[i] - V[i]
        if full and not opt[i] then ub = ub - s elseif s < 0 then ub = ub - s end
        local x = X[i]
        if x > 0 then xp = xp + x end
      end
    end
    for _, h in ipairs(S.heldList) do xp = xp + h.x end
    if E.tail then ub = ub - E.tail(xp) end
    return ub
end

-- the bound in seconds against a threshold (bound(nd) < thr: the line is cut). At mult 1 the line's running sum
-- of what its undone items add (nd.uC) answers it at once, the XP summed as the walk sums it (the same tail), unless
-- the sum is within rounding of thr: then the item walk above does, so the answer is always the walk's.
local function boundBelow(S, E, nd, thr)
  local ub = core(E, nd)
  if S.fastB and nd.mult == 1 then
    local xp = nd.XP
    local dm, X, posX = nd.dm, S.X, S.posX
    for k = 1, #posX do local i = posX[k]; if dm[i] ~= "1" then xp = xp + X[i] end end
    for _, h in ipairs(S.heldList) do xp = xp + h.x end
    local tl = E.tail and E.tail(xp) or 0
    local a = ub - nd.uC - tl
    local tol = 1e-9 * (1 + (ub < 0 and -ub or ub) + S.absC + (tl < 0 and -tl or tl))
    if a < thr - tol then return true end
    if a > thr + tol then return false end
  end
  return boundExact(S, E, nd, ub) < thr
end

-- The forced moves: a turn-in at the stop you stand on, or with no place, as soon as it may go (no cost, never wrong; an
-- accept is not forced). Only the turn-ins are looked at, in order; the list for a place is made once (hereList).
local function hereList(S, E, pos)
  local key = pos or E -- (no place: E stands for it)
  local h = E.hereL[key]
  if h then return h end
  h = {}
  local tin, POS, PD, yd = S.tin, S.POS, E.PD, E.stopYd
  for k = 1, #tin do
    local p = POS[tin[k]]
    local here
    if not p then here = true
    elseif pos and PD then local d = PD(pos, p); here = d ~= nil and d <= yd end
    if here then h[#h + 1] = k end
  end
  E.hereL[key] = h
  return h
end

local function forced(S, E, nd)
  local tin = S.tin
  if #tin == 0 then return end
  local again = true
  while again do
    again = false
    -- one pass over the turn-ins in their order (k), each against where you stand when it comes
    local pos = nd.pos
    local h = hereList(S, E, pos)
    local k, m = 1, 1
    while true do
      while m <= #h and h[m] < k do m = m + 1 end
      if m > #h then break end
      local kk = h[m]
      local i = tin[kk]
      k, m = kk + 1, m + 1
      if nd.dm[i] ~= "1" and avail(S, nd, i) then
        apply(S, E, nd, i)
        again = true
        if nd.pos ~= pos then pos = nd.pos; h = hereList(S, E, pos); m = 1 end
      end
    end
  end
end

-- the actions from a line: per group, its items that may go now. -> { {g, items, leg, rate} }
-- (a move's group is an action only when it can save seconds: where it lands, some open group or the exit is
-- nearer by more than its own seconds; flagged move, it is always a branch and never the rollout's)
local function moveSaves(S, E, nd, i)
  local m = S.mv[i]
  local land, w
  if m == "hearth" then land, w = nd.bind, (S.open[i].w or 0) + (S.open[i].pen or 0)
  elseif m == "death" then land, w = E.warp(nd.pos, nd.level)
  else return true end
  if not (land and nd.pos) then return false end
  if E.exitTo and leg(E, nd.pos, E.exitTo) - leg(E, land, E.exitTo) > w then return true end
  for _, g in ipairs(S.groups) do
    if g.at and not g.mv then
      for _, j in ipairs(g.items) do
        if avail(S, nd, j) then
          if leg(E, nd.pos, g.at) - leg(E, land, g.at) > w then return true end
          break
        end
      end
    end
  end
  return false
end

local function actionsOf(S, E, nd)
  local out = {}
  local pos = nd.pos
  local row = pos and E.tc[pos]
  local X, W, POS, RANK, open = S.X, S.W, S.POS, S.RANK, S.open
  local groups = S.groups
  -- (avail, inline)
  local dm, need, mv = nd.dm, nd.need, S.mv
  local hearthOK = nd.bind and nd.T >= nd.hAt
  for gi = 1, #groups do
    local g = groups[gi]
    local list
    local gitems = g.items
    for k = 1, #gitems do
      local i = gitems[k]
      if dm[i] ~= "1" and need[i] == 0 and not (mv and mv[i] == "hearth" and not hearthOK) then
        list = list or {}; list[#list + 1] = i
      end
    end
    if list then
      local l, x, w = nil, 0, 0
      for k = 1, #list do
        local i = list[k]
        local p = POS[i]
        if p and pos then
          local t = row and row[p]
          if not t then t = leg(E, pos, p); row = E.tc[pos] end
          if not l or t < l then l = t end
        end
        x, w = x + X[i], w + W[i]
        if RANK[i] == 1 then
          local q = open[i].q
          if q then x, w = x + S.valQ[q], w + S.secQ[q] end
        end
      end
      l = l or 0
      if g.mv then
        if moveSaves(S, E, nd, list[1]) then out[#out + 1] = { g = g, items = list, leg = l, rate = 0, move = true } end
      else
        out[#out + 1] = { g = g, items = list, leg = l, rate = x / max(1, l + w) }
      end
    end
  end
  return out
end

-- #118: the rollout's step, actionsOf's nearest action that is not a move (the first group of the least leg), its
-- legs and moveSaves asked as actionsOf asks them (the plan's road budget), without making the others
local function nearestAction(S, E, nd)
  local pos = nd.pos
  local row = pos and E.tc[pos]
  local POS, groups = S.POS, S.groups
  local dm, need, mv = nd.dm, nd.need, S.mv
  local hearthOK = nd.bind and nd.T >= nd.hAt
  local bestG, bestL
  for gi = 1, #groups do
    local g = groups[gi]
    local gitems = g.items
    local l, first
    for k = 1, #gitems do
      local i = gitems[k]
      if dm[i] ~= "1" and need[i] == 0 and not (mv and mv[i] == "hearth" and not hearthOK) then
        first = first or i
        local p = POS[i]
        if p and pos then
          local t = row and row[p]
          if not t then t = leg(E, pos, p); row = E.tc[pos] end
          if not l or t < l then l = t end
        end
      end
    end
    if first then
      l = l or 0
      if g.mv then moveSaves(S, E, nd, first)
      elseif not bestG or l < bestL then bestG, bestL = g, l end
    end
  end
  if not bestG then return nil end
  local list = {}
  for _, i in ipairs(bestG.items) do
    if dm[i] ~= "1" and need[i] == 0 and not (mv and mv[i] == "hearth" and not hearthOK) then list[#list + 1] = i end
  end
  return { g = bestG, items = list, leg = bestL }
end

-- one action onto a copy of the line: its items nearest first from where you are (each only while it may go), then
-- the forced moves
local function act(S, E, p, a)
  local nd = child(p)
  nd.ply = p.ply + 1
  if p.ply == 0 then nd.first = a.g.id end
  local items = a.items
  if #items == 1 then
    -- (one item, which actionsOf found may go from this very state)
    apply(S, E, nd, items[1])
  else
    local POS, mv, dm, need = S.POS, S.mv, nd.dm, nd.need
    local left = {}
    for k, i in ipairs(items) do left[k] = i end
    nd.inAct = true -- (the pack credit reads the items done in this action as done together)
    while #left > 0 do
      local bk, bt
      local pos = nd.pos
      local row = pos and E.tc[pos]
      local hearthOK = nd.bind and nd.T >= nd.hAt
      for k = 1, #left do -- (avail and leg, inline)
        local i = left[k]
        if dm[i] ~= "1" and need[i] == 0 and not (mv and mv[i] == "hearth" and not hearthOK) then
          local ip, t = POS[i], 0
          if ip and pos then
            t = row and row[ip]
            if not t then t = leg(E, pos, ip); row = E.tc[pos] end
          end
          if not bt or t < bt then bk, bt = k, t end
        end
      end
      if not bk then break end
      local i = table.remove(left, bk)
      apply(S, E, nd, i)
    end
    nd.inAct = nil
    nd.actN = #(nd.add or {}) -- (new #121: the items played as one action, for hubBatch's exact replay)
  end
  forced(S, E, nd)
  return nd
end

-- the branches of a line: the NEAR nearest actions and the RATE best by rate
local function branches(acts)
  local nNear, nRate = kv("NEAR"), kv("RATE")
  if #acts <= nNear + nRate then return acts end
  local byLeg, byRate, mvs = {}, {}, nil
  for _, a in ipairs(acts) do
    if a.move then mvs = mvs or {}; mvs[#mvs + 1] = a else byLeg[#byLeg + 1], byRate[#byRate + 1] = a, a end
  end
  if #byLeg <= nNear + nRate then return acts end
  tsort(byLeg, function(x, y) if x.leg ~= y.leg then return x.leg < y.leg end return x.g.id < y.g.id end)
  tsort(byRate, function(x, y) if x.rate ~= y.rate then return x.rate > y.rate end return x.g.id < y.g.id end)
  local out, seen = {}, {}
  for k = 1, nNear do local a = byLeg[k]; seen[a] = true; out[#out + 1] = a end
  local n = 0
  for _, a in ipairs(byRate) do
    if n >= nRate then break end
    if not seen[a] then seen[a] = true; out[#out + 1] = a; n = n + 1 end
  end
  for _, a in ipairs(mvs or NO_LIST) do out[#out + 1] = a end
  return out
end

-- nearest first to the end (the incumbent's rollout, and the finish of the last ply's lines). -> the best line on
-- the way (its J set) and the number of lines made
local function rollout(S, E, nd, stats)
  local best = answer(S, E, nd) and nd or { J = -math.huge, done = -1 }
  if not nd.J then endValue(S, E, nd) end
  local guard = 0
  while guard < 200 do
    guard = guard + 1
    -- (every action's legs and line value are made even though only the nearest is taken: the legs they price, in
    -- that order, are the plan's road budget (TravelNet K.PLAN_ROADS), which a leg priced later finds)
    local a = nearestAction(S, E, nd)
    if not a then break end
    nd = act(S, E, nd, a)
    stats.nodes = stats.nodes + 1
    if E.slice then E.slice() end -- (a step is two stretches: its actions, then its value)
    endValue(S, E, nd)
    if better(S, E, nd, best) then best = nd end
    if E.slice then E.slice() end
  end
  return best, nd
end

-- a given order (items of the plan, in the order to try them) as a line: each item when it may go, the rest left out,
-- finished nearest first. -> the best line on the way
local function seedLine(S, E, root, order, stats)
  local idx = {}
  for i, it in ipairs(S.open) do idx[it] = i end
  local nd = child(root)
  nd.ply = 1
  local best = { J = -math.huge, done = -1 }
  local any = false
  for _, it in ipairs(order) do
    local i = idx[it]
    if i and avail(S, nd, i) then
      apply(S, E, nd, i)
      if not any then nd.first = S.gOf[i].id end
      any = true
      -- (every prefix of it that may be an answer)
      if answer(S, E, nd) then
        local snap = child(nd)
        snap.add, snap.parent = copyList(nd.add), root
        endValue(S, E, snap)
        if better(S, E, snap, best) then best = snap end
        if E.slice then E.slice() end -- (#118: a stretch an answer on the way)
      end
    end
  end
  if not any then return best end
  stats.nodes = stats.nodes + 1
  endValue(S, E, nd)
  local b2 = rollout(S, E, nd, stats)
  if better(S, E, b2, best) then best = b2 end
  return best
end

local function lineOf(nd)
  local rev = {}
  while nd do
    if nd.add then for k = #nd.add, 1, -1 do rev[#rev + 1] = nd.add[k] end end
    nd = nd.parent
  end
  local out = {}
  for k = #rev, 1, -1 do out[#out + 1] = rev[k] end
  return out
end

-- #153: the locals the stage part (SearchStage.lua) uses
Search._ = {}
Search._.kv, Search._.LEG_QUIET, Search._.clock, Search._.scopeOf = kv, LEG_QUIET, clock, scopeOf
Search._.memoTail, Search._.rootOf, Search._.maskOf, Search._.answer = memoTail, rootOf, maskOf, answer
Search._.better, Search._.avail, Search._.leg, Search._.apply = better, avail, leg, apply
Search._.core, Search._.questLists, Search._.secTerms, Search._.TERMS = core, questLists, secTerms, TERMS
Search._.sumTerms, Search._.endValue, Search._.boundBelow, Search._.forced = sumTerms, endValue, boundBelow, forced
Search._.actionsOf, Search._.act, Search._.branches, Search._.rollout = actionsOf, act, branches, rollout
Search._.seedLine, Search._.lineOf = seedLine, lineOf
