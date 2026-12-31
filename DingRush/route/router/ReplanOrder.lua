-- The second half of Replan:LiveBuild's assemble (#153): the chosen quests and the log as items, their order (the
-- stage search), the pins, the pickups on the way, the node types, the drop advice and the route table.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Replan = DR.Replan
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, type, pairs, ipairs = string.format, tonumber, type, pairs, ipairs
local tremove = table.remove
-- the earlier parts' locals (Router._, Replan._)
local RK = DR.Router.K
local xpFor = DR.Router._.xpFor
local QSTEP, K, L, pause, zoneMapOf = Replan._.QSTEP, Replan._.K, Replan._.L, Replan._.pause, Replan._.zoneMapOf
local COST, GUARD, HUNT, CRAFT = Replan._.COST, Replan._.GUARD, Replan._.HUNT, Replan._.CRAFT
local levelLam = Replan._.levelLam
-- One quest as the stage search's items, priced as the plan line prices them (#491: the here line shares it).
local function questItems(c, level, items, needs, noAccept)
  local q, f, n0 = c.q, c.f, #items
  if c.g and not noAccept then
    local s = { type = "ACCEPT", q = q, name = f.name, npc = c.g.npc, object = c.g.object, item = c.g.item, map = c.g.map,
      x = c.g.x, y = c.g.y, why = c.why }
    items[#items + 1] = { s = s, q = q, rank = 1, pos = s, w = K.TALK_SEC, x = 0, needs = needs }
  end
  local ex = not c.done and c.explore or nil -- #115: the explore objective is a step of its own
  -- #160: so is each item a profession makes (a craft step at its station, or anywhere)
  local crafts = not c.done and c.crafts or nil
  local craftSec, noCraft = 0, nil
  for _, cr in ipairs(crafts or NO_LIST) do
    craftSec = craftSec + (cr.sec or 0)
    noCraft = noCraft or {}
    noCraft[#noCraft + 1] = cr.name
  end
  if not c.done and (c.kinds or 0) > (ex and 1 or 0) + (crafts and #crafts or 0) then
    local work = max(0, (c.work or 0) - craftSec)
    local s = { type = "COMPLETE", q = q, name = f.name, minutes = floor(work / 6 + 0.5) / 10,
      why = c.why, noExplore = ex and true or nil, noCraft = noCraft }
    if c.mobs and #c.mobs > 0 then s.mobs = c.mobs end
    if s.mobs and c.est and c.est.w then s.mobW = c.est.w end -- #735: kills per mob id (the premise world's risk)
    -- #112 / #129: scored, never shown: the kills' XP (COST.Kill), how many, the deaths expected
    if (c.kills or 0) > 0 then s.killXP, s.kills = floor((c.kxp or 0) + 0.5), math.ceil(c.kills) end
    if (c.risk or 0) >= 0.005 then s.risk = floor(c.risk * 1000 + 0.5) / 1000 end
    if c.estText then s.est = c.estText end -- new #45: /dr why's estimate ("25 X at 16% drop = ~154 kills, ...")
    if c.spot then
      s.map, s.x, s.y, s.radius = c.spot.map, c.spot.x, c.spot.y, K.RADIUS
      s.placeKind = c.spot.att and "exact" or "camp" -- new #115
    elseif not c.hasSpawns then
      -- new #115: no place is known: the step says so, and costs time in the order (never "here", never 0)
      s.unplaced, s.zoneMap = true, zoneMapOf(f)
    end
    if c.spot and c.caveKey then s.caveKey = c.caveKey end -- #134: done inside a cave (its entrance first)
    -- #363: the hunts' chosen camps ({map, x, y} each): the hunt arrow walks their spawns first
    if c.spot and c.huntAt then s.huntAt = c.huntAt end
    local rpen = s.risk and COST.RiskSec(s.risk, c.spot, level, c.dmul) or 0 -- (#295: PriceItems takes it back)
    items[#items + 1] = { s = s, q = q, rank = 2, pos = c.spot and s or nil, w = work, x = c.kxp or 0, rpen = rpen,
      pen = rpen + ((c.spot or c.hasSpawns) and 0 or RK.UNPLACED_SEC), req = c.gate,
      top = c.est and c.est.hi or nil, unplaced = s.unplaced, unreachable = (not c.spot and c.hasSpawns) or nil, qrisk = c.risk,
      byMob = HUNT.ByMob(c.hunt, c.huntShare) }
  end
  for _, cr in ipairs(crafts or NO_LIST) do
    local s = { type = "COMPLETE", q = q, name = f.name, craft = CRAFT.Step(cr), minutes = floor((cr.sec or 0) / 6 + 0.5) / 10,
      why = c.why }
    if cr.at then s.map, s.x, s.y, s.radius = cr.at.map, cr.at.x, cr.at.y, 15 else s.anywhere = true end -- new #115
    items[#items + 1] = { s = s, q = q, rank = 2, pos = cr.at and s or nil, w = cr.sec or 0, x = 0, req = c.gate }
  end
  if ex then
    local s = { type = "COMPLETE", q = q, name = f.name, explore = ex.name, map = ex.p.map, x = ex.p.x,
      y = ex.p.y, radius = K.EXPLORE_R, minutes = floor(K.EXPLORE_SEC / 6 + 0.5) / 10, why = c.why }
    items[#items + 1] = { s = s, q = q, rank = 2, pos = s, w = K.EXPLORE_SEC, x = 0, req = c.gate }
  end
  local s = { type = "TURNIN", q = q, name = f.name, xp = c.xp > 0 and floor(c.xp + 0.5) or nil }
  if c.t then
    s.npc, s.object, s.map, s.x, s.y = c.t.npc, c.t.object, c.t.map, c.t.x, c.t.y
  else
    s.note = "turn in at the quest's end"
  end
  -- #119: the preferences' price rides on the turn-in (scored, never shown; planItems reads it back)
  local pen = (c.pen and c.pen ~= 0) and floor(c.pen + 0.5) or nil
  s.pen = pen
  local preq = (c.placeGate and c.placeGate > level) and c.placeGate or nil -- new #115: its turn-in stands in a camp
  items[#items + 1] = { s = s, q = q, rank = 3, pos = c.t and s or nil, w = K.HANDIN_SEC, x = c.xp, pen = pen,
    req = preq, preq = preq, pwhy = preq and c.placeWhy or nil, ptop = preq and c.placeTop or nil }
  if c.priced then GUARD.PriceItems(c, items, n0) end -- #295: a gate priced, not a ban
  return n0
end
Replan._.questItems = questItems

-- The near list's gates (#491: the here line's pickups pass them too) -> taken, why, gated reason, a guard's fail
local function nearGate(c, level)
  local ok, why, fail = GUARD.Gate(c, level)
  if not ok then return false, nil, fail or "gate", fail or "gate" end
  local slow, whySlow = HUNT.Slow(c, level)
  if slow then return false, nil, "slow: " .. whySlow end -- new #45: honestly slow, it doesn't pay its time
  local TQ = Replan.Timed
  if TQ then
    local fits, whyLate = TQ.Fits(c)
    if not fits then return false, nil, whyLate end -- #328: its timer would run out on the way
  end
  return true, why
end
Replan._.nearGate = nearGate

do
  do
    -- assemble's state from LiveBuild (ReplanBuild.lua), passed as it stands when the quests are chosen
    local function orderRoute(self, req, N, PD, TQ, alt, anchor, cands, cap, chosen, free, gated, have, here, hop, inPlan,
      keepFree, level, logged, m, nLog, near, noHome, ref, v6b)
      -- 5. the order: the re-planner's scorer on accept < objective < turn-in items
      if not alt then L.phase, L.frac = "Ordering the route", 0.93 end
      local items, turninIn, quests = {}, {}, {}
      local function add(c)
        local q, f = c.q, c.f
        local needs
        if c.needs then
          needs = {}
          for _, p in ipairs(c.needs.all) do needs[#needs + 1] = p end
          for _, p in ipairs(c.needs.any) do if inPlan[p] then needs[#needs + 1] = p end end
        end
        local n0 = questItems(c, level, items, needs)
        for k = n0 + 1, #items do
          if items[k].unplaced then L.stats.unplaced = (L.stats.unplaced or 0) + 1 end
        end
        turninIn[q] = true
        local qi = { name = f.name, xp = c.xp > 0 and floor(c.xp + 0.5) or nil, level = f.ql > 0 and f.ql or nil,
          req = f.req > 0 and f.req or nil }
        if c.needs and #c.needs.all > 0 then qi.requires = c.needs.all end
        if c.needs and #c.needs.any > 0 then qi.requiresAny = c.needs.any end
        quests[q] = qi
      end
      L.stats.unplaced = 0
      for k = 1, nLog do add(logged[k]) end
      for _, c in ipairs(chosen) do add(c) end
      -- new #115: a quest step with no place that does not say so (unplaced), is not a craft anywhere and has no explore
      -- point would be priced as "here". Counted, never fatal.
      L.stats.noPos = 0
      for _, it in ipairs(items) do
        local st = it.s
        if it.rank == 2 and not it.pos and not it.unplaced and not it.unreachable and not (type(st) == "table" and (st.anywhere or st.craft)) then
          L.stats.noPos = L.stats.noPos + 1
        end
      end
      for q, qi in pairs(quests) do
        for _, key in ipairs({ "requires", "requiresAny" }) do
          for _, p in ipairs(qi[key] or NO_LIST) do
            local pi = quests[p]
            if pi then
              pi.unlocks = pi.unlocks or {}
              pi.unlocks[#pi.unlocks + 1] = q
            end
          end
        end
      end
      local lam = levelLam(level)
      local ctx = { from = here, level = level, xpLeft = max(1, N.MyXPMax() - N.MyXP()), lam = lam, tc = {},
        turninIn = turninIn }
      -- the objective you're on stays first ("never fight the player")
      local head
      local cur = N.route and N:Current()
      local pin = cur and cur.type == "COMPLETE" and cur.q
      -- #136: a running escort too (its NPC walks off at the accept; live/Escort.lua)
      local esc = DR.Live and DR.Live.Escort and DR.Live.Escort.RunningQ()
      -- #328: a running quest timer: its objective, else its hand-in (the escort's NPC walks off sooner)
      local tq = TQ and TQ.Running()
      if tq then pin = tq end
      if esc then pin = esc end
      if pin and N.InLog(pin) and (pin == esc or pin == tq or pin == N.activeQ or N:Sticky(pin) or N:RecentProgress(pin, 120)) then
        for k, it in ipairs(items) do
          if it.q == pin and it.rank == 2 then head = tremove(items, k) break end
        end
        for k, it in ipairs(head == nil and pin == tq and items or NO_LIST) do
          if it.q == pin and it.rank == 3 then head = tremove(items, k) break end
        end
        if head and head.pos then ctx.from, ctx.fromStep = head.pos, head.s end
      end
      -- the order (new #85): the stage search in seconds (Replan.V6.Order) from where you are, the objective you are on
      -- first; held to the plan, the stage first (Replan.V6.Stage)
      local v6s
      if v6b and not alt then
        v6s, items = Replan.V6.Stage(v6b, { items = items, near = near, chosen = chosen, logged = logged, nLog = nLog,
          inPlan = inPlan, quests = quests, free = free, here = here, level = level, lam = lam, add = add })
      end
      Replan.Cave.Price(items, lam) -- #1428: two objectives in one cave
      local seq, sinfo, why6 = Replan.V6.Order(self, items, ctx, v6s, lam)
      Replan.Cave.Name(seq)
      if not alt then L.frac = 0.96 end
      -- new #115: a step whose place is not known goes after the placed objectives, before its own turn-in ("here" is not a
      -- place)
      if L.stats.unplaced and L.stats.unplaced > 0 then
        local moved = {}
        for k = #seq, 1, -1 do
          if seq[k].unplaced and seq[k].rank == 2 then moved[#moved + 1] = tremove(seq, k) end
        end
        for _, u in ipairs(moved) do
          local last, ti = 0, #seq + 1
          for k, it in ipairs(seq) do
            if it.rank == 2 and not it.unplaced then last = k end
            if it.rank == 3 and it.q == u.q and ti > #seq then ti = k end
          end
          -- (no placed objective before it: at its own turn-in, never first)
          table.insert(seq, last == 0 and ti or math.min(last + 1, ti), u)
        end
      end
      -- #129: an objective that waits for a level and still comes before that level in the best order is left for the next
      -- plan, with its turn-in; the quest is taken now and its accept says why. #123: when only the hand-in waits (its end
      -- stands in a camp: it.preq), only the hand-in is left out.
      do
        local lv, left, drop = level, ctx.xpLeft, nil
        local function handInOnly(d) return d.rank == 3 end
        for _, it in ipairs(seq) do
          if (it.rank == 2 and it.req and lv < it.req) or (it.rank == 3 and it.preq and lv < it.preq) then
            drop = drop or {}
            if not drop[it.q] or it.rank == 2 then drop[it.q] = it end
            -- new #115: DR.DoAt
            L.later = L.later or {}
            local e = L.later[it.q] or {}
            L.later[it.q] = e
            -- (#123: the later of the quest's waits: its objectives' level and its hand-in's camp)
            e.doAt, e.map = max(e.doAt or 0, it.preq or it.req), it.s and it.s.map or nil
            if not e.why or e.why == "" then e.why = it.pwhy or format("its mobs are level %s", tostring(it.top or "?")) end
          end
          local d = drop and drop[it.q]
          if not (d and it.rank ~= 1 and (it.rank == 3 or not handInOnly(d))) then
            left = left - (it.x or 0)
            while left <= 0 and lv < 60 do
              lv = lv + 1
              left = left + xpFor(lv)
            end
          end
        end
        if drop then
          local kept = {}
          for _, it in ipairs(seq) do
            local d = drop[it.q]
            local only = d and handInOnly(d)
            if not d or it.rank == 1 or (only and it.rank == 2) then
              kept[#kept + 1] = it
              if only then -- #250: after the step's own why, unless that is the camp's already
                local w, own = format("a camp of level %s mobs stands at its end: hand it in at level %d", tostring(d.ptop or "?"), d.preq), it.s.why
                if type(own) == "string" and own ~= "" and not (d.pwhy and own:find(d.pwhy, 1, true)) then w = own .. "; " .. w end
                it.s.why = w
              elseif d then
                if d.preq then
                  it.s.why = format("%s: do it at level %d", tostring(d.pwhy), d.preq) -- replaces "you only talk to its end"
                else
                  it.s.why = it.s.why or format("its mobs are level %s: do it at level %d", tostring(d.top or "?"), d.req)
                end
              end
            end
          end
          seq = kept
        end
      end
      -- #144: pick up on the way: a quest the plan leaves out whose giver is within K.PICK_YD of a stop is taken there while
      -- the log keeps its free slots; one for a later level waits for it (DingRushLog.livePicked).
      local pickedNow = {}
      do
        local room = min(K.PICK_MAX, max(0, free - #chosen))
        local opts = {}
        for k = 1, min(#cands, K.NEAR_MAX) do
          local c = cands[k]
          local why = gated[c.q]
          if room > 0 and c.g and c.t and not inPlan[c.q] and (c.xp or 0) > 0 and not (c.pen and c.pen > 0)
            and (why == nil or why == "hard" or why == "risk") and not (TQ and TQ.Limit(c.q)) then -- (#328: never an accept alone)
            local lv = level
            if why then
              lv = (why == "hard" and c.est and c.est.hi) and (c.est.hi - COST.G2) or (level + COST.GATE_AHEAD + 1)
            elseif c.gate then
              lv = c.gate
            end
            if lv <= level + K.PICK_LEVELS then
              opts[#opts + 1] = { c = c, lv = lv, rate = (c.val or 0) / max(1, c.sec or 1) }
            end
          end
        end
        table.sort(opts, function(a, b) if a.rate ~= b.rate then return a.rate > b.rate end return a.c.q < b.c.q end)
        for _, o in ipairs(opts) do
          if room <= 0 then break end
          local c, at = o.c, nil
          for k, it in ipairs(seq) do
            local d = it.pos and PD(it.pos, c.g)
            if d and d <= K.PICK_YD then at = k break end
          end
          if at then
            local why = o.lv > level and format("on the way: for level %d (its mobs are level %s)", o.lv,
              tostring(c.est and c.est.hi or "?")) or "on the way: for when this plan runs thin"
            local s = { type = "ACCEPT", q = c.q, name = c.f.name, npc = c.g.npc, object = c.g.object, item = c.g.item, map = c.g.map,
              x = c.g.x, y = c.g.y, why = why, pickup = true }
            table.insert(seq, at + 1, { s = s, q = c.q, rank = 1, pos = s, w = K.TALK_SEC, x = 0 })
            quests[c.q] = { name = c.f.name, xp = c.xp > 0 and floor(c.xp + 0.5) or nil, level = c.f.ql > 0 and c.f.ql or nil,
              req = c.f.req > 0 and c.f.req or nil, later = true }
            pickedNow[c.q] = o.lv
            inPlan[c.q] = true
            room = room - 1
          end
        end
      end
      -- #158: no step of a quest you don't have before its prerequisite is turned in, by you or earlier in this plan; the
      -- search only sees prerequisites whose turn-in is in the plan, so the left-out chain goes here (Nav.OpenPrereqs).
      seq, L.cutPre = Replan.CutPrereqs(seq)
      -- new #115: the open stay actions this plan holds, the objective you are on included: written BEFORE the node types,
      -- which read it (Nodes.Grind, K.grindHeld); V6.StayHasWork() reads it after
      do
        local nWork, nFold = 0, 0
        local function count(it)
          local s = it and it.s
          if s and s.q and QSTEP[s.type] and not (s.fold or s.reserve or s.pickup or s.ahead) then nWork = nWork + 1 end
          if s and s.q and QSTEP[s.type] and s.fold then nFold = nFold + 1 end -- (#233 P9: Nodes.K.grindHeldFold)
        end
        count(head)
        for _, it in ipairs(seq) do count(it) end
        if not alt then L.stayWork, L.stayFold = nWork, nFold end -- the #121 alternative is planned after the main one and must not overwrite it
      end
      -- #129: the node types (Nodes.lua): trainers, bind and Hearthstone, grind blocks, a dungeon run, supplies and death as
      -- travel, each put in where it pays, priced by time
      local nodeInfo
      if DR.Nodes and DR.Nodes.Place then
        L.phase = alt and L.phase or "Adding trainers, travel and supplies"
        -- (new #114: a stale keep index, which the bags' node reads under a pcall, is rebuilt first in its own job; #127: its
        -- first slice, J.MS, runs in this one, which ends first when that would pass the budget)
        if DR.Craft and DR.Craft.KeepAhead then
          pause(nil, DR.Craft.JOBS and DR.Craft.JOBS.MS or nil)
          DR.Craft.KeepAhead(function() pause(true) end)
        end
        -- (no pcall: the node builders yield, and Lua 5.1 can't yield across one; LiveResume reports an error)
        -- (new #86: held to the plan, the builders a move in the search has taken over do not run: Moves.NodeOrder)
        local order
        if v6s and DR.Moves and DR.Moves.NodeOrder then
          local p6 = DR.Plan.Get()
          order = DR.Moves.NodeOrder(DR.Nodes.ORDER, true, p6 and p6.atlas and p6.atlas.seq and true or false)
        end
        local s2, info2 = DR.Nodes:Place(seq, ctx,
          { here = here, level = level, anchor = anchor and anchor.g or nil, alt = alt, head = head, order = order })
        if type(s2) == "table" then seq, nodeInfo = s2, info2 end
        -- (new #86, Moves.Batch: an errand that is a stop of its own and that the plan's next stop does too waits for it)
        if v6s and DR.Moves and DR.Moves.K.moveBatch then
          local p6 = DR.Plan.Get()
          local ns = p6 and DR.Moves.NextStop(p6, v6s.cur)
          local nsAt = ns and ns.town and DR.Moves.NpcAt(ns.town)
          if nsAt then
            local s3, left = DR.Moves.Batch(seq, ctx, ns, nsAt)
            if #left > 0 then
              seq = s3
              nodeInfo = nodeInfo or {}
              nodeInfo.skip = nodeInfo.skip or {}
              for _, e in ipairs(left) do nodeInfo.skip[e.it.node] = e.why end
            end
          end
        end
      end
      if TQ then seq = TQ.Together(seq) end -- #328: nothing between a timed accept and its hand-in, nodes included
      local _, T, _, _, planXP = self:Score(seq, ctx) -- (the quests, their kills and the nodes)
      -- the plan's books: what each step is worth and why (s.val, route.value: /dr why)
      local book
      if DR.Routers and DR.Routers.Ledger then
        pause() -- (a slice of its own: the walk asks the way between every step)
        local all = {}
        if head then all[1] = head end
        for _, it in ipairs(seq) do all[#all + 1] = it end
        book = DR.Routers:Ledger(all, { from = here, level = level, xpLeft = ctx.xpLeft, lam = ctx.lam },
          nodeInfo and nodeInfo.hurdle or nil, nodeInfo and nodeInfo.price or nil)
      end
      -- #144: the log by value: what to drop when it can't keep its free slots, the battleground quests first, then what
      -- pays least per second from here, with why
      local abandon, abandonWhy
      do
        local planRate = planXP / max(60, T)
        local need = (have and cap) and max(0, keepFree - (cap - have)) or 0
        for _ in pairs(pickedNow) do need = need + 1 end
        local rank = {}
        for _, e in ipairs(L.logRank or NO_LIST) do
          if e.held == "pvp" then -- #279: left in the log untouched: not offered, not counted
          elseif not (e.done or e.later or e.held == "deferred" or e.held == "left" or e.held == "prof" or e.held == "place" -- new #131: waits for its mats; place: not a reason to abandon
              or ((e.held == "camp" or e.held == "level") and DR.DoAtReturns(e.q)) -- new #115: a camp or a level it waits for, while the plan returns
              or (inPlan[e.q] and not e.held)
              or (e.held == "dungeon" and not e.dungeonOff)) then -- #168: it waits for the dungeon's run
            rank[#rank + 1] = e
          end
        end
        table.sort(rank, function(a, b) if a.rate ~= b.rate then return a.rate < b.rate end return a.q < b.q end)
        for _, e in ipairs(rank) do
          if need <= 0 then break end
          abandon, abandonWhy = abandon or {}, abandonWhy or {}
          abandon[#abandon + 1] = e.q
          local pct = floor(100 * e.rate / max(1e-6, planRate) + 0.5)
          abandonWhy[e.q] = (e.held == "guard" and "its object is guarded by a mob you can't get past")
            or ((e.held == "camp" or e.held == "level") and format("it waits for level %s and this stay ends before", tostring(DR.DoAt(e.q) or "?")))
            or (e.held == "deaths" and "you died on it twice")
            or (e.held == "craft" and "you can't make the items it asks for") -- #160
            or (e.held == "dungeon" and format("it is done inside %s, and your settings leave that dungeon out",
              tostring(e.dungeon or "a dungeon"))) -- #168
            or (e.held == "low" and format("%s: not worth its time", tostring(L.lowWhy and L.lowWhy[e.q] or "far below your level")))
            or (type(e.held) == "string" and e.held:find("^slow") and format("%s: not worth its time", -- new #45
              tostring(L.lowWhy and L.lowWhy[e.q] or "its objectives are slow")))
            or (e.d == nil and format("not on this plan, %d%% of the plan's XP per hour", pct))
            or format("far off the plan: %d%% of the plan's XP per hour", pct)
          need = need - 1
        end
      end
      -- new #115: the log quests this plan leaves for later (stay hold, not folded in): route.later[q] = {why, doAt}, shared
      -- with the drop advice and the stay's "do at" (not the held code "later": a quest picked up for a later level)
      local later = L.later
      for _, e in ipairs(L.logRank or NO_LIST) do
        if (e.held == "deferred" or e.held == "prof") and not inPlan[e.q]
            and not (L.hereKept and L.hereKept[e.q]) then -- #396: staying here keeps these
          later = later or {}
          local x = later[e.q] or {}
          x.why = x.why or (e.held == "prof" and L.profWhy and L.profWhy[e.q]) or "the plan does it in another stay"
          later[e.q] = x
        end
      end
      L.later = later
      local steps, sumRisk = {}, head and head.qrisk or 0 -- (#250: the deaths of the objectives the plan keeps)
      if head then steps[1] = head.s end
      for _, it in ipairs(seq) do steps[#steps + 1] = it.s; sumRisk = sumRisk + (it.qrisk or 0) end
      Replan.V6.ClockFix(steps, here) -- new #116: the clock holds only where the line is still the search's

      -- the route's rate (the router's lambda, Replan.LineXPH); new #158: the panel's Plan is the stay's (DR.PlanXPH)
      local lineXP = planXP + (head and head.x or 0)
      local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(ref.map)
      return {
        made = time(), version = 1, source = "live", fromLevel = level, toLevel = min(60, level + 1),
        predictedXPH = Replan.LineXPH(lineXP, T + (head and head.w or 0), lam),
        steps = steps, quests = quests, value = book,
        -- supplies for a route made in the game: no food or drink stops before level 10, then drinks for a mana class
        town = { repair_below = 0.6, min_free_slots = level < 10 and 2 or 4, food = false, min_food = 0,
          drink = level >= 10, min_drinks = level >= 10 and 10 or 0 },
        live = { why = req.why, level = level, map = m, hub = type(info) == "table" and info.name or nil,
          -- #121: the hub's giver (what tells an alternative apart) and its quest
          anchor = anchor and { map = anchor.g.map, x = anchor.g.x, y = anchor.g.y } or nil,
          first = anchor and anchor.f.name or nil, noHome = noHome or nil,
          -- #129: the plan's own numbers: its seconds, the deaths expected, your measured kill factor
          party = (L.sit and tonumber(L.sit.size) or 1) > 1 and L.sit.size or nil, -- new #130: planned in a party
          sec = floor(T + (head and head.w or 0) + 0.5), xp = floor(lineXP + 0.5), deaths = floor(sumRisk * 100 + 0.5) / 100,
          fix = floor((COST.Fix()) * 100 + 0.5) / 100,
          -- #144: quests picked up for a later level; #129: what the node types added and why
          picked = next(pickedNow) and pickedNow or nil, nodes = nodeInfo,
          -- new #85: the stage search's decision record (/dr why) and what it searched
          why6 = why6, hereLine = why6 and why6.hereLine or nil, -- #396: stay or leave, on /dr why and the NOW card
          search = sinfo and { ms = floor(sinfo.ms * 100 + 0.5) / 100, nodes = sinfo.nodes,
            plies = sinfo.plies, stopped = sinfo.stopped } or nil },
        abandon = abandon, abandonWhy = abandonWhy, later = later, makeRoom = L.makeRoom,
      }, inPlan, hop
    end
    Replan._.orderRoute = orderRoute
  end
end
