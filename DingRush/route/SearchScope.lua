-- DingRush: the stage search, part 2 of 3: the scope (the items' facts in arrays for the hot loops), the plan's tail
-- memoised and the quests' lists. Part 1 (Search.lua) holds the line, its terms, bounds and actions; part 3 (SearchStage.lua)
-- Search.Stage.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Search = DR.Search

local max, min = math.max, math.min
local ipairs, pairs, type = ipairs, pairs, type
local tsort = table.sort
local kv = Search._.kv

-- #736: a grind at pos until the line has gained untilX XP, spx seconds an XP: it plays max(0, untilX - the line's XP),
-- so one camp of a grind offered several times is played once. x, w: its size at the line's start (it.x, it.w readers).
function Search.Until(pos, untilX, spx, extra)
  local it = { rank = 2, pos = pos, untilX = untilX, spx = spx, x = untilX, w = untilX * spx, opt = true, kill = true }
  for k, v in pairs(extra or NO_LIST) do it[k] = v end
  return it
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
  local byQ, turnOf, idx = {}, {}, {}
  for i, it in ipairs(open) do
    idx[it] = i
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
    for _, o in ipairs(it.waitFor or NO_LIST) do -- #787: an item step waits for the step that makes what it uses
      local j = idx[o]
      if j and j ~= i then needs[i] = needs[i] or {}; needs[i][#needs[i] + 1] = j end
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
  local UNT, SPX, anyU = {}, {}, false -- #736: an until item's XP target from the line's start, its seconds an XP
  local LR, anyL = {}, false -- #736 E5: {level, work x at +1, at +2} (V6.LevelW)
  for i, it in ipairs(open) do
    X[i], W[i], PEN[i], V[i], DTH[i] = it.x or 0, it.w or 0, it.pen or 0, it.v or 0, it.dr or false
    REQ[i], POS[i], RANK[i], OPT[i] = it.req or false, it.pos or false, it.rank or false, it.opt and true or false
    WORK[i], TP[i], SPEED[i] = (it.rank == 2 or it.kill) and true or false, it.tp or false, it.speed or false
    local u = it.untilX
    UNT[i], SPX[i] = u or false, u and (it.spx or 0) or 0
    if u then X[i], W[i], anyU = u, 0, true end -- (the bounds: its most XP, its least work)
    LR[i] = it.lr or false
    if it.lr then anyL = true end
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
  local AFTER -- #1428: per item {hunt, seconds, ...} added when that hunt is done before it (Replan.Cave); only more: the bounds hold
  for i, it in ipairs(open) do
    for _, e in ipairs(it.wayKills or NO_LIST) do
      local j = idx[e[1]]
      if j then
        AFTER = AFTER or {}
        local l = AFTER[i] or {}
        AFTER[i] = l
        l[#l + 1], l[#l + 2] = j, e[2]
      end
    end
  end
  if anyL then -- (the bounds: a level-priced item's least work)
    if WB == W then WB = {}; for i = 1, #open do WB[i] = W[i] end end
    for i = 1, #open do local r = LR[i]; if r then WB[i] = WB[i] * min(1, r[2], r[3]) end end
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
  local must
  for i, it in ipairs(open) do if it.must and not it.opt then must = must or {}; must[#must + 1] = i end end
  return { open = open, held = held, n = n, must = must, byQ = byQ, before = before, needs = needs, groups = groups, gOf = gOf,
    nMand = nMand, heldList = heldList, missing = missing, mv = mv, hearth = hearth, X = X, W = W, PEN = PEN, V = V,
    REQ = REQ, POS = POS, RANK = RANK, OPT = OPT, WORK = WORK, TP = TP, SPEED = SPEED, DTH = DTH, deps = deps, tin = tin, Cb = Cb,
    uC0 = uC, absC = absC, posX = posX, need0 = need0, rdeps = rdeps, AFTER = AFTER, PK = PK, WB = WB, accOf = accOf,
    UNT = anyU and UNT or nil, SPX = SPX, LR = anyL and LR or nil }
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

Search._.scopeOf, Search._.memoTail, Search._.questLists = scopeOf, memoTail, questLists
