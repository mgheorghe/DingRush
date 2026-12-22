-- Plan, the zone swap applied (#182, #121): your wish for a stay (a zone, insert or replace), kept in the plan and in
-- DingRushLog.planSwaps, put in by Plan.Ladder after its fight check from the swap job's priced re-flow: the new order's
-- stays, actions and stops, the drift kept, the stays' own seconds; the history, the lapses, swaps applied again on a rebuilt plan.
local _, DR = ...
local Plan = DR.Plan
local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local format, ipairs, pairs, type, tonumber, tostring, sort = string.format, ipairs, pairs, type, tonumber, tostring,
  table.sort
-- #153: the earlier parts' locals (Plan._)
local K, levelNow, xpTo = Plan._.K, Plan._.levelNow, Plan._.xpTo
local arith, turnedIn, install = Plan._.arith, Plan._.turnedIn, Plan._.install
local EMPTY = {}
local LISTS = { "quests", "handins", "accepts", "completes" }

local function inFight()
  local U = DR.U
  return U and U.flag and U.flag(UnitAffectingCombat) or false
end
local function say(m) if DR.Print then DR.Print(m) end end
local function r2(x) return floor(x * 100 + 0.5) / 100 end
local function copyOf(t)
  local o = {}
  for k, v in pairs(t) do o[k] = v end
  return o
end
local function clock() return time and time() or 0 end

-- The book. p.swaps = {wish = {[stay key] = {zone, mode, t}}, hist, reapply}; wish, hist and excl (the maps your replaces
-- left out) are DingRushLog.planSwaps' own tables, so a rebuilt plan finds them. A history entry: {n, key, stay, zone,
-- was, mode, level, t, played, lvAll, lvIn, cost, about, measured, excl, upto, state = "on"|"over"|"again"|"lapsed", why}.
function Plan.SwapBook(p)
  local sw = type(p.swaps) == "table" and p.swaps or nil
  if not sw then sw = {}; p.swaps = sw end
  local L = type(DingRushLog) == "table" and DingRushLog or nil
  local keep = L and type(L.planSwaps) == "table" and L.planSwaps or nil
  if not keep then
    keep = { wish = type(sw.wish) == "table" and sw.wish or {}, hist = type(sw.hist) == "table" and sw.hist or {} }
    if L then L.planSwaps = keep end
  end
  keep.wish = type(keep.wish) == "table" and keep.wish or {}
  keep.hist = type(keep.hist) == "table" and keep.hist or {}
  keep.excl = type(keep.excl) == "table" and keep.excl or {}
  sw.wish, sw.hist = keep.wish, keep.hist
  return sw
end

-- Your wish for the stay with key: zone Z in mode "insert" or "replace" (any other mode: the wish dropped) -> the wish
function Plan.SwapWish(p, key, zone, mode)
  if not (type(p) == "table" and key) then return nil end
  local sw = Plan.SwapBook(p)
  if mode ~= "insert" and mode ~= "replace" then sw.wish[key] = nil return nil end
  local w = { zone = zone, mode = mode, t = clock() }
  sw.wish[key] = w
  return w
end

-- Plan.Ensure's mark on a rebuilt plan (no apply there: Ensure runs before the fight check): the swaps in
-- force and the wishes come back through Plan.SwapStep. -> true when marked
function Plan.SwapMark(np)
  local keep = type(DingRushLog) == "table" and DingRushLog.planSwaps or nil
  if not (type(np) == "table" and arith(np) and type(keep) == "table") then return false end
  local any = type(keep.wish) == "table" and next(keep.wish) ~= nil
  for _, e in ipairs(type(keep.hist) == "table" and keep.hist or EMPTY) do
    if type(e) == "table" and e.state == "on" then any = true end
  end
  if not any then return false end
  np.swaps = { reapply = true }
  return true
end

-- The maps your replaces left out ({[map] = true}, or nil), but pick (a zone you choose again names it explicitly).
-- Read from the log, so a plan with no swap book (a rebuilt one) keeps them out too.
function Plan.SwapExcl(p, pick)
  local keep = type(DingRushLog) == "table" and DingRushLog.planSwaps or nil
  local ex
  for map in pairs(type(keep) == "table" and type(keep.excl) == "table" and keep.excl or EMPTY) do
    if map ~= pick then ex = ex or {}; ex[map] = true end
  end
  return ex
end
-- Let a map your replace left out back into the re-flows (/dr swap clear <zone>) -> true when it was left out
function Plan.SwapAllow(map)
  local keep = type(DingRushLog) == "table" and DingRushLog.planSwaps or nil
  local ex = type(keep) == "table" and type(keep.excl) == "table" and keep.excl or nil
  if not (ex and ex[map]) then return false end
  ex[map] = nil
  Plan.Log("swap", format("%s is no longer left out of the re-flows (your replace's exclusion lifted).",
    Plan.ZoneName(map)))
  return true
end

local function stayIndex(p, key)
  for i, s in ipairs(p.stays) do if Plan.StayKey(s) == key then return i end end
  return nil
end

---------------------------------------------------------------------------------------------------- 1. the stays
-- The new order's groups: consecutive stages in one zone make one stay; a grind goes with the next stage's stay, those
-- after the last stage (the forced grind's tail too) with the last. -> {{zone, ks = {k...}}}
local function groupsOf(res)
  local gs, pend, g = {}, {}, nil
  for k, a in ipairs(res.seq) do
    if a.k == "stage" then
      if not g or g.zone ~= a.zone then g = { zone = a.zone, ks = {} }; gs[#gs + 1] = g end
      for _, x in ipairs(pend) do g.ks[#g.ks + 1] = x end
      pend = {}
      g.ks[#g.ks + 1] = k
    else
      pend[#pend + 1] = k
    end
  end
  if g then for _, x in ipairs(pend) do g.ks[#g.ks + 1] = x end end
  return gs
end

-- The stays kept as they are: those before the swapped one; the swapped one, done, when you played some of its actions
-- (they stay its own, its quest lists, leave and seconds trimmed to them; its play is in the history); the stays done
-- out of turn after it. -> stays, first new index, remap
local function keptStays(p, S, W, list, level)
  local stays, remap = {}, {}
  for k = 1, S.i - 1 do stays[k] = p.stays[k]; remap[k] = k end
  local played, sec = {}, 0
  for j = 1, S.j0 - 1 do
    local a = list[j]
    if tonumber(a.st) == S.i then
      sec = sec + (tonumber(a.sec) or 0)
      for _, q in ipairs(type(a.q) == "table" and a.q or EMPTY) do played[q] = true end
    end
  end
  if next(played) or sec > 0 then
    local s = copyOf(p.stays[S.i])
    for _, key in ipairs(LISTS) do
      if type(s[key]) == "table" then
        local o = {}
        for _, q in ipairs(s[key]) do if played[q] then o[#o + 1] = q end end
        s[key] = o
      end
    end
    s.done, s.why, s.leave, s.sec = true, "your swap", r2(max(level, tonumber(s.enter) or level)), floor(sec + 0.5)
    stays[#stays + 1] = s
    remap[S.i] = #stays
  end
  for k = S.i + 1, #p.stays do
    if p.stays[k].done then stays[#stays + 1] = p.stays[k]; remap[k] = #stays end
  end
  return stays, #stays + 1, remap
end

-- The catch-up grinds of a stay cut at its new leave level, or one more to it at the last one's camp (as ApplyRepair).
local function cutGrinds(s, lv, was)
  if type(s.grinds) ~= "table" then return end
  local g2, top = {}, nil
  for _, g in ipairs(s.grinds) do
    local tg = Plan.Target(g)
    if tg <= lv + 1e-6 then g2[#g2 + 1] = g end
    if not top or tg > Plan.Target(top) then top = g end
  end
  if top and lv > was + 1e-6 and abs(Plan.Target(top) - was) < 1e-6 then
    local g = copyOf(top)
    local ul = floor(lv)
    g.untilLevel, g.untilXP = ul, ul < 60 and floor((lv - ul) * xpTo(ul) + 0.5) or 0
    g2[#g2 + 1] = g
  end
  s.grinds = g2
end

-- #222: a quest's field in the quest database (QuestDB.Get), nil without it.
local function qdb(q, field)
  local D = DR.Data.Quests()
  if not (type(D) == "table" and D.Get) then return nil end
  local ok, v = pcall(D.Get, q, field)
  return ok and v or nil
end
local function setOfDb(q, field)
  local t, v = {}, qdb(q, field)
  for _, x in ipairs(type(v) == "table" and v or EMPTY) do t[x] = true end
  return t
end
-- (copies, never the lists in place: a stay record may share them with the plan before the swap)
local function without(t, q)
  local o = {}
  for _, x in ipairs(t) do if x ~= q then o[#o + 1] = x end end
  return o
end
local function withQ(t, q)
  local o = {}
  for _, x in ipairs(type(t) == "table" and t or EMPTY) do
    if x == q then return t end
    o[#o + 1] = x
  end
  o[#o + 1] = q
  return o
end

-- #410: a quest moved into a stay (#208, in its lists, in none of its stages) whose stages the re-flow all dropped goes
-- to the first new stay of its map (no dungeon stay); without one it is dropped, as the stay is.
local function rehome(p, i0, res, jOf, stays, first, stageQ, taken)
  local inRes, kept = {}, {}
  for _, a in ipairs(res.seq) do
    if a.k == "stage" then
      if jOf[a] and tonumber(a.st) then kept[tonumber(a.st)] = true end
      for _, q in ipairs(type(a.q) == "table" and a.q or EMPTY) do inRes[q] = true end
    end
  end
  for k = i0, #p.stays do
    local rec = p.stays[k]
    if stageQ[k] and not kept[k] and not rec.done then
      local tgt, moved = nil, {}
      for j = first, #stays do
        if stays[j].map == rec.map and not stays[j].dungeon then tgt = stays[j] break end
      end
      for _, key in ipairs(tgt and LISTS or EMPTY) do
        for _, q in ipairs(type(rec[key]) == "table" and rec[key] or EMPTY) do
          if not (stageQ[k][q] or taken[q] or inRes[q]) then
            moved[q] = true
            tgt[key] = withQ(tgt[key], q)
            local b = type(rec.qb) == "table" and rec.qb[q]
            if b and not (type(tgt.qb) == "table" and tgt.qb[q]) then
              tgt.qb = copyOf(type(tgt.qb) == "table" and tgt.qb or EMPTY)
              tgt.qb[q] = b
            end
          end
        end
      end
      for q in pairs(moved) do taken[q] = true end
    end
  end
end

-- Plan.LateQuests(stays, first): #222, atlas.py's late_quests (#208) on the stays from first on: a quest whose required
-- level (QuestDB) is past its stay's leave level moves to the first later stay of its map (no dungeon stay) reaching it,
-- else it is dropped; a quest of the stay that needs a moved one (preQuestGroup, preQuestSingle) moves with it.
function Plan.LateQuests(stays, first)
  for i = first or 1, #stays do
    local st = stays[i]
    local to, order = {}, {} -- {[quest] = target stay index, false: dropped}
    local leave = tonumber(st.leave) or 60
    for _, q in ipairs(type(st.quests) == "table" and st.quests or EMPTY) do
      local req = tonumber(qdb(q, "requiredLevel")) or 0
      local after, gone, pre = i + 1, false, false
      local all = next(to) ~= nil and setOfDb(q, "preQuestGroup") or EMPTY
      local any1 = next(to) ~= nil and setOfDb(q, "preQuestSingle") or EMPTY
      for p0, j in pairs(to) do
        if all[p0] or any1[p0] then
          pre = true
          if j then after = max(after, j) elseif all[p0] then gone = true end
        end
      end
      if req > leave + 1e-6 or pre then
        local tgt = false
        if not gone then
          for j = after, #stays do
            local s2 = stays[j]
            if s2.map == st.map and not s2.dungeon and (tonumber(s2.leave) or 60) >= req - 1e-6 then tgt = j break end
          end
        end
        to[q] = tgt
        order[#order + 1] = q
      end
    end
    for _, q in ipairs(order) do
      local s2 = to[q] and stays[to[q]]
      for _, key in ipairs(LISTS) do
        if type(st[key]) == "table" then
          st[key] = without(st[key], q)
          if s2 then s2[key] = withQ(s2[key], q) end
        end
      end
      if type(st.grinds) == "table" then
        local gs = {}
        for n, g in ipairs(st.grinds) do
          gs[n] = g
          if type(g.before) == "table" then gs[n] = copyOf(g); gs[n].before = without(g.before, q) end
        end
        st.grinds = gs
      end
      local b = type(st.qb) == "table" and st.qb[q] or nil
      if b ~= nil then
        st.qb = copyOf(st.qb)
        st.qb[q] = nil
        if s2 then s2.qb = copyOf(type(s2.qb) == "table" and s2.qb or EMPTY); s2.qb[q] = b end
      end
    end
  end
end

-- Leave levels from the first new stay on: the next stay's enter + Plan.LEAVE_SLACK, the last 60; grinds cut there.
local function setLeaves(stays, first)
  for k = first, #stays do
    local s, nx = stays[k], stays[k + 1]
    local lv = nx and min(60, (tonumber(nx.enter) or 60) + Plan.LEAVE_SLACK) or 60
    lv = floor(max(lv, (tonumber(s.enter) or 1) + 0.01) * 100 + 0.5) / 100
    local was = tonumber(s.leave) or 60
    s.leave = lv
    cutGrinds(s, lv, was)
  end
end

---------------------------------------------------------------------------------------------------- 3. the fields
-- The quests' catalogue blocks for an option-made stage (the hubs the live router's steps carry, Plan.TagHubs): an
-- option of one block gives it to all its quests; else the option's own (qbi, #410), else the plan's where it has one.
local function addQb(qb, p, a, planQb)
  local o = Plan.AtlasOption(a.opt, p.faction)
  local bl = o and type(o.blocks) == "table" and o.blocks or EMPTY
  local own = {}
  if #bl > 1 and type(o.qbi) == "table" and type(o.q) == "table" then
    for i, q in ipairs(o.q) do own[q] = bl[tonumber(o.qbi[i]) or 0] end
  end
  for _, q in ipairs(type(a.q) == "table" and a.q or EMPTY) do
    local b = #bl == 1 and bl[1] or own[q] or planQb[q]
    if b ~= nil and qb[q] == nil then qb[q] = b end
  end
end
-- An option-made stay's entry NPC or object: its first quest's starter (QuestDB), for Plan.StayAt.
local function entryOf(s, q)
  local h = DR.Replan and DR.Replan.LiveHelp
  local sb = q and h and h.qget and h.qget("QuestDB", q, "startedBy")
  if type(sb) ~= "table" then return end
  if type(sb[1]) == "table" and sb[1][1] then s.en = sb[1][1]
  elseif type(sb[2]) == "table" and sb[2][1] then s.eno = sb[2][1] end
end

-- Group g's stay record: a stay of the plan's own stages keeps its record (the first one's), its quest lists trimmed to the
-- group's quests and the options' added, the ledger reset, catch-up grinds kept to its hand-ins; else a new record from the
-- options. #222: the lists are those of every plan stay the group's stages come from; quests moved into a stay (#208) go in its first group.
local function groupStay(p, res, g, jOf, oldI, planQb, stageQ, taken)
  local qs, seenQ, extra, opts, s0 = {}, {}, {}, {}, nil
  local sts, seenSt = {}, {}
  local yd, fix = 0, 0
  for _, k in ipairs(g.ks) do
    local a = res.seq[k]
    if a.k == "stage" then
      local own = jOf[a] ~= nil
      local st = own and tonumber(a.st)
      if st and not seenSt[st] then seenSt[st] = true; sts[#sts + 1] = st end
      if own and not s0 then s0 = st end
      for _, q in ipairs(type(a.q) == "table" and a.q or EMPTY) do
        if not seenQ[q] then
          seenQ[q] = true
          qs[#qs + 1] = q
          if not own then extra[#extra + 1] = q end
        end
      end
      if not own then
        opts[#opts + 1] = a.opt
        yd, fix = yd + (tonumber(a.yd) or 0), fix + (tonumber(a.fix) or 0)
      end
    end
  end
  local old = s0 and p.stays[s0]
  local s
  if old then
    s = copyOf(old)
    local keep = {}
    for _, st in ipairs(sts) do
      local sq, rec = stageQ[st] or EMPTY, p.stays[st]
      for _, key in ipairs(LISTS) do
        for _, q in ipairs(type(rec[key]) == "table" and rec[key] or EMPTY) do
          if not keep[q] and (seenQ[q] or not (sq[q] or taken[q])) then keep[q] = true end
        end
      end
    end
    for q in pairs(keep) do taken[q] = true end
    for _, key in ipairs(LISTS) do
      if type(old[key]) == "table" then
        local o, has = {}, {}
        for _, st in ipairs(sts) do
          for _, q in ipairs(type(p.stays[st][key]) == "table" and p.stays[st][key] or EMPTY) do
            if keep[q] and not has[q] then o[#o + 1] = q; has[q] = true end
          end
        end
        for _, q in ipairs(extra) do if not has[q] then o[#o + 1] = q end end
        s[key] = o
      end
    end
    for n = 2, #sts do
      for q, b in pairs(type(p.stays[sts[n]].qb) == "table" and p.stays[sts[n]].qb or EMPTY) do
        if keep[q] then
          if s.qb == old.qb then s.qb = copyOf(type(old.qb) == "table" and old.qb or EMPTY) end
          if s.qb[q] == nil then s.qb[q] = b end
        end
      end
    end
    local hin = {}
    for _, q in ipairs(s.handins or EMPTY) do hin[q] = true end
    if type(old.grinds) == "table" then
      s.grinds = {}
      for gi, gr in ipairs(old.grinds) do
        local g2 = copyOf(gr)
        if type(gr.before) == "table" then
          g2.before = {}
          for _, q in ipairs(gr.before) do if hin[q] then g2.before[#g2.before + 1] = q end end
        end
        s.grinds[gi] = g2
      end
    end
    s.ledger, s.ledgerAt, s.ledgerLv = nil, nil, nil
    s.sec0 = old.sec0 or old.sec
    if #opts > 0 then
      s.opts = copyOf(type(old.opts) == "table" and old.opts or EMPTY)
      for _, id in ipairs(opts) do s.opts[#s.opts + 1] = id end
    end
    if s0 == oldI then s.played, s.lvAll, s.lvIn, s.got, s.done, s.why, s.chosen = 0, nil, nil, 0, false, nil, nil end
  else
    s = { map = g.zone, grinds = {}, opts = opts, price = { yd = yd, fix = fix, kills = {} }, free = {}, done = false,
      got = 0, played = 0 }
    for _, key in ipairs(LISTS) do s[key] = copyOf(qs) end
    entryOf(s, qs[1])
  end
  if #extra > 0 then
    s.qb = copyOf(type(s.qb) == "table" and s.qb or EMPTY)
    for _, k in ipairs(g.ks) do
      local a = res.seq[k]
      if a.k == "stage" and not jOf[a] then addQb(s.qb, p, a, planQb) end
    end
  end
  for _, k in ipairs(g.ks) do
    if res.seq[k].k == "stage" then s.enter = r2(res.at[k] or 1) break end
  end
  return s
end

---------------------------------------------------------------------------------------------------- 2. the actions
local function isStop(st, kind) return type(st) == "table" and type(st.todo) == "table" and st.todo[1] == kind end
-- The stops of the plan's sequence before each action (by the action's index), and those after the last.
local function stopsOf(A)
  local before, pend, li = {}, {}, 0
  for _, a in ipairs(A.seq) do
    if type(a) == "table" and (a.k == "stage" or a.k == "grind") then
      li = li + 1
      before[li] = pend
      pend = {}
    else
      pend[#pend + 1] = a
    end
  end
  return before, pend
end

-- The new sequence and its edges: the actions before the swapped stay (and those of stays done out of turn) as they were,
-- then the re-flow's actions with its legs. A training stop goes before the first action entering at or above its level;
-- a bind stop with its stage. An option-made action gets the plan's fields; a part-done action that comes back keeps its share (cs).
local function orderOf(p, res, S, W, stIdx, remap, jOf, m)
  local A = p.atlas
  local list, edge = m.list, A.edge or EMPTY
  local before, pend = stopsOf(A)
  local seq, edges = {}, {}
  local function put(a, e) seq[#seq + 1] = a; edges[#edges + 1] = e or false end
  local skip = W.from and W.from.skip or EMPTY
  local trains = {}
  for j = 1, #list do
    if j < S.j0 or skip[j] then
      for _, st in ipairs(before[j] or EMPTY) do seq[#seq + 1] = st end
      local a = copyOf(list[j])
      if tonumber(a.st) then a.st = remap[tonumber(a.st)] or a.st end
      put(a, edge[j])
    else
      for _, st in ipairs(before[j] or EMPTY) do if not isStop(st, "bind") then trains[#trains + 1] = st end end
    end
  end
  for _, st in ipairs(pend) do trains[#trains + 1] = st end
  local nt = 1
  local share = res.share or EMPTY
  for k, a in ipairs(res.seq) do
    local L = res.at[k]
    while L and trains[nt] and L >= (tonumber(type(trains[nt].need) == "table" and trains[nt].need.level) or 0) - 1e-6 do
      seq[#seq + 1] = trains[nt]
      nt = nt + 1
    end
    local j = jOf[a]
    if j then for _, st in ipairs(before[j] or EMPTY) do if isStop(st, "bind") then seq[#seq + 1] = st end end end
    local b = copyOf(a)
    b.st = stIdx[k]
    if not j then
      b.at, b.to = r2(L or res.L or 60), r2(res.at[k + 1] or res.L or 60)
    elseif (tonumber(share[k]) or 1) < 1 then
      b.cs = true
    end
    put(b, res.edge[k])
  end
  for n = nt, #trains do seq[#seq + 1] = trains[n] end
  for i, e in ipairs(edges) do if e == false then edges[i] = nil end end
  return seq, edges
end

-- 4. The timing, after the new order is in: the drift's schedule kept (a0.left moves by the new plan's re-time from here,
-- the swapped stay's progress not credited, less the old one); the stays' own seconds from the swapped one on as
-- Plan.BuildAtlas prices them; the option-made actions' sec. -> new0 (s)
local function timing(p, i, a0, old, wasCur, level)
  local PS = DR.PlanSearch
  local A = p.atlas
  A.at0 = a0
  local s = p.stays[i]
  local isDone = turnedIn
  if wasCur then
    local zq = {}
    for _, q in ipairs(s.quests or EMPTY) do zq[q] = true end
    isDone = function(q) return not zq[q] and turnedIn(q) end
  end
  local from = Plan.AtlasFrom(p, level, isDone)
  if wasCur then from.here = nil end
  local c = type(a0) == "table" and type(a0.ctx) == "table" and a0.ctx or EMPTY
  -- (#372: the schedule's whole context, its partner and learned factors too: old was priced with them)
  from.f, from.spec, from.pf, from.dg, from.mate, from.kf = c.f, c.spec, c.pf, c.dg, c.mate, c.kf
  from.race = c.race -- (#481)
  local new0 = PS.Retime(A, from).mean
  if type(a0) == "table" then a0.left = (tonumber(a0.left) or 0) + (new0 - old) end
  local list = PS.RetimeMeta(A).list
  local j1
  for j, a in ipairs(list) do if tonumber(a.st) == i then j1 = j break end end
  if j1 then
    local r = PS.Retime(A, { i = j1, L = tonumber(s.enter) or level, per = true })
    local sec = {}
    for j = j1, #list do
      local a, t = list[j], r.sec[j]
      local st = tonumber(a.st)
      if st and t then sec[st] = (sec[st] or 0) + t end
      if a.k == "stage" and a.sec == nil then a.sec = floor((t or 0) + 0.5) end
    end
    sec[#p.stays] = (sec[#p.stays] or 0) + (r.fin or 0)
    for k = i, #p.stays do p.stays[k].sec = floor((sec[k] or 0) + 0.5) end
  end
  return new0
end

-- Plan.ApplyReflow(p, W, S, Z, mode, res, level, chosen): the priced re-flow res of stay S (the job's state W) put in
-- as the plan from S on, Z's stay marked chosen (the table given). -> {i (the chosen stay's index), new0, old (the
-- re-times from here after and before, s), oldRec (the stay swapped away from), wasCur}
function Plan.ApplyReflow(p, W, S, Z, mode, res, level, chosen)
  local PS = DR.PlanSearch
  local A = p.atlas
  local e0 = Plan.AtlasRetime(p, level)
  local old, a0 = tonumber(e0 and e0.sec) or 0, A.at0
  local wasCur = S.i == p.cur
  local oldRec = p.stays[S.i]
  local m = PS.RetimeMeta(A)
  local jOf, planQb, stageQ, taken = {}, {}, {}, {}
  for j, a in ipairs(m.list) do
    jOf[a] = j
    local st = a.k == "stage" and tonumber(a.st)
    if st then
      stageQ[st] = stageQ[st] or {}
      for _, q in ipairs(type(a.q) == "table" and a.q or EMPTY) do stageQ[st][q] = true end
    end
  end
  for _, s in ipairs(p.stays) do for q, b in pairs(type(s.qb) == "table" and s.qb or EMPTY) do planQb[q] = b end end
  local stays, first, remap = keptStays(p, S, W, m.list, level)
  local stIdx = {}
  for _, g in ipairs(groupsOf(res)) do
    stays[#stays + 1] = groupStay(p, res, g, jOf, S.i, planQb, stageQ, taken)
    for _, k in ipairs(g.ks) do stIdx[k] = #stays end
  end
  setLeaves(stays, first)
  rehome(p, S.i, res, jOf, stays, first, stageQ, taken)
  Plan.LateQuests(stays, first) -- #222
  for k, s in ipairs(stays) do s.id = k end
  stays[first].chosen = chosen
  local seq, edges = orderOf(p, res, S, W, stIdx, remap, jOf, m)
  install(p, A, seq, edges, stays)
  local new0 = timing(p, first, a0, old, wasCur, level)
  Plan.Sync(p, nil, level, true)
  return { i = first, new0 = new0, old = old, oldRec = oldRec, wasCur = wasCur }
end

---------------------------------------------------------------------------------------------------- the step
local function lapse(p, sw, key, w, why)
  sw.wish[key] = nil
  local line = format("Your zone swap to %s (%s) lapsed: %s.", Plan.ZoneName(w.zone), tostring(w.mode), why)
  Plan.Log("swap", line, p)
  say(line)
end
-- new #183: a ban on map lapses your pending wishes for it, at once (logged) -> how many
function Plan.SwapBanned(p, map)
  local keep = type(DingRushLog) == "table" and DingRushLog.planSwaps or nil
  if not (type(p) == "table" and (type(p.swaps) == "table" or type(keep) == "table")) then return 0 end
  local sw, n = Plan.SwapBook(p), 0
  for key, w in pairs(sw.wish) do
    if type(w) == "table" and w.zone == map then
      lapse(p, sw, key, w, "your never pin on " .. Plan.ZoneName(map))
      n = n + 1
    end
  end
  return n
end

-- A rebuilt plan (Plan.SwapMark): each swap in force whose stay is still ahead becomes a wish again at its stay (the
-- job prices it); one played past is over; one whose stay is gone lapses (logged).
local function reapply(p, sw, level)
  sw.reapply = nil
  for _, e in ipairs(sw.hist) do
    if type(e) == "table" and e.state == "on" then
      local i = e.key and stayIndex(p, e.key)
      if level >= (tonumber(e.upto) or 60) - 1e-6 then
        e.state = "over"
      elseif i and not p.stays[i].done then
        e.state = "again"
        if not sw.wish[e.key] then sw.wish[e.key] = { zone = e.zone, mode = e.mode, t = e.t, again = e.n } end
      else
        e.state, e.why = "lapsed", "its stay is not in the rebuilt plan"
        Plan.Log("swap", format("Your zone swap to %s instead of %s lapsed: %s.", Plan.ZoneName(e.zone),
          Plan.ZoneName(e.was), e.why), p)
      end
    end
  end
end

-- The swaps in force: one whose stay is done is over; one whose stay left the plan (a never pin on its zone beats it:
-- the repair drops the stay) lapses, in the history and the log.
local function audit(p, sw)
  for _, e in ipairs(sw.hist) do
    if type(e) == "table" and e.state == "on" then
      local s
      for _, x in ipairs(p.stays) do if type(x.chosen) == "table" and x.chosen.n == e.n then s = x break end end
      if s then
        if s.done then e.state = "over" end
      else
        local never = Plan.PinSet(p).never
        e.state = "lapsed"
        e.why = never[e.zone] and ("your never pin on " .. Plan.ZoneName(e.zone)) or "its stay left the plan"
        local line = format("Your zone swap to %s instead of %s lapsed: %s.", Plan.ZoneName(e.zone),
          Plan.ZoneName(e.was), e.why)
        Plan.Log("swap", line, p)
        say(line)
      end
    end
  end
end

-- The words of an apply: the swap, the zones after it, the arrival's measured move and the like-for-like price.
local function lineOf(p, i, Z, M, mode, res, cost, mins)
  local zn = Plan.ZoneName
  local th = {}
  for _, z in ipairs(res.thenZones or EMPTY) do th[#th + 1] = zn(z) end
  local pace = Plan.Pace(p)
  local h = (tonumber(p.eta and p.eta.sec) or 0) * pace / 3600
  local lfl = cost and (cost.about and "about the same" or format("%+d min", cost.min or 0)) or "?"
  return format("Your swap: %s instead of %s (stay %d, %s).%s 60 ~%d min %s than the plan before (like for like: %s); "
    .. "the arrival now reads ~%s h.", zn(Z), zn(M), i, mode, #th > 0 and (" Then " .. table.concat(th, ", ") .. ".") or "",
    abs(mins), mins >= 0 and "later" or "sooner", lfl, Plan.Hours(h))
end

-- One wish applied (its result priced, still on the plan as it is) -> the line said
local function apply(p, sw, key, w, W, S, a, res, level, pause)
  local Z, mode = w.zone, w.mode
  local cost = mode == "replace" and a.repCost or a.cost
  local oldRec = p.stays[S.i]
  local n = #sw.hist + 1
  -- (z0: the zone the swap was priced from; Plan.AtlasFrom takes the change of zone from it until the stay starts)
  local chosen = { zone = Z, was = S.map, mode = mode, t = clock(), n = n, cost = cost and cost.min,
    about = cost and cost.about or nil, z0 = S.zone0 }
  local info = Plan.ApplyReflow(p, W, S, Z, mode, res, level, chosen)
  -- (the arrival's measured move: the re-time with your progress in Z credited, as the arrival reads it)
  local mins = floor(((tonumber(p.eta and p.eta.sec) or info.new0) - info.old) * Plan.Pace(p) / 60 + 0.5)
  sw.wish[key] = nil
  -- the history: the stay swapped away from (its play, when it was the current one), the map left out
  local keep = type(DingRushLog) == "table" and type(DingRushLog.planSwaps) == "table" and DingRushLog.planSwaps
  local ex = keep and type(keep.excl) == "table" and keep.excl or nil
  if ex then
    ex[Z] = nil -- (you chose it again: no longer left out)
    if mode == "replace" then ex[S.map] = { t = chosen.t, level = r2(level) } end
  end
  for _, e in ipairs(sw.hist) do
    if type(e) == "table" then
      if type(oldRec.chosen) == "table" and e.n == oldRec.chosen.n and e.state == "on" then e.state, e.why = "over", "swapped again" end
    end
  end
  sw.hist[n] = { n = n, key = key, stay = info.i, zone = Z, was = S.map, mode = mode, level = r2(level), t = chosen.t,
    played = info.wasCur and tonumber(oldRec.played) or 0, lvAll = info.wasCur and oldRec.lvAll or nil,
    lvIn = info.wasCur and oldRec.lvIn or nil, cost = chosen.cost, about = chosen.about, measured = mins,
    excl = mode == "replace" and S.map or nil, upto = Plan.StayEnd(p, info.i) or 60, state = "on" }
  local line = lineOf(p, info.i, Z, S.map, mode, res, cost, mins)
  chosen.line = line
  say(line)
  Plan.Log("swap", line, p)
  Plan.Tail(p, pause)
  return line
end

-- Plan.SwapStep(p, pause, level): in Plan.Ladder after its fight check (K.swap and K.swapApply on). A rebuilt plan's swaps
-- become wishes again; then your wishes, nearest stay first: a gone or done stay, a zone a never pin names, or one no longer
-- offered lapses (logged); one with no priced result waits ("pricing..."); else it is applied, one a build. -> the line said, or nil
function Plan.SwapStep(p, pause, level)
  if not (K.swap and K.swapApply and type(p) == "table" and type(p.swaps) == "table" and arith(p)) then return nil end
  if inFight() then return nil end
  level = level or levelNow()
  local sw = Plan.SwapBook(p)
  if sw.reapply then reapply(p, sw, level) end
  audit(p, sw)
  local todo = {}
  for key, w in pairs(sw.wish) do
    local i = stayIndex(p, key)
    if type(w) ~= "table" then sw.wish[key] = nil
    elseif not i then lapse(p, sw, key, w, "its stay left the plan")
    elseif p.stays[i].done or (p.cur and i < p.cur) then lapse(p, sw, key, w, "its stay is done")
    else todo[#todo + 1] = { i = i, key = key, w = w } end
  end
  sort(todo, function(x, y) return x.i < y.i end)
  local never = Plan.PinSet(p).never
  for _, x in ipairs(todo) do
    local w = x.w
    local W = Plan.SwapCosts(p)
    local S = W and W.byI[x.i]
    local a = S and S.alts[w.zone]
    local offered = false
    for _, z in ipairs(S and S.zones or EMPTY) do if z.zone == w.zone then offered = true end end
    if never[w.zone] then
      lapse(p, sw, x.key, w, "your never pin on " .. Plan.ZoneName(w.zone))
    elseif S and S.why then
      lapse(p, sw, x.key, w, S.why)
    elseif W and W.complete and not S then
      lapse(p, sw, x.key, w, "it is no longer among the next stays offered")
    elseif S and S.zones and not offered then
      lapse(p, sw, x.key, w, "it is not offered for that stay at your level")
    elseif S and S.withheld[w.zone] then
      lapse(p, sw, x.key, w, S.withheld[w.zone])
    elseif w.mode == "replace" and a and a.repWhy then
      lapse(p, sw, x.key, w, "replace is not offered there: " .. a.repWhy)
    else
      local res = Plan.SwapResult(a, w.mode)
      if not res then
        Plan.SwapWant()
        return nil
      end
      return apply(p, sw, x.key, w, W, S, a, res, level, pause)
    end
  end
  return nil
end

-- In a fight Plan.Ladder stops before SwapStep: with a wish or a rebuilt plan's swaps pending, the live router plans
-- again when the fight ends (PLAYER_REGEN_ENABLED), so the swap goes in then rather than at some later re-plan.
function Plan.SwapHeld(p)
  local sw = type(p) == "table" and type(p.swaps) == "table" and p.swaps or nil
  if sw and K.swapApply and (sw.reapply or (type(sw.wish) == "table" and next(sw.wish) ~= nil)) then
    Plan.rt.swapRegen = true
  end
end
function Plan.SwapRegen()
  if not Plan.rt.swapRegen then return false end
  Plan.rt.swapRegen = nil
  local RP = DR.Replan
  if RP and RP.LiveWant then RP:LiveWant("your zone swap") end
  return true
end
if CreateFrame then
  local ev = CreateFrame("Frame")
  ev:RegisterEvent("PLAYER_REGEN_ENABLED")
  ev:SetScript("OnEvent", function() Plan.SwapRegen() end)
end

return Plan
