-- Replan (#1240): the quests of the plans ticked beside leveling (DR.Beside) in the stay's line: optional items, each worth
-- its XP and the trip back it saves. The search takes one where that beats its time; without such a plan nothing is read.
local _, DR = ...
local Replan = DR.Replan
local max, tostring, ipairs, pairs, type = math.max, tostring, ipairs, pairs, type
local tremove = table.remove
local NO_LIST = {}
local V6, K, travelSec, nearestOf = Replan._.V6, Replan._.K, Replan._.travelSec, Replan._.nearestOf
local facts, detail, GUARD, PEN = Replan._.facts, Replan._.detail, Replan._.GUARD, Replan._.PEN
local tagged, pause = Replan._.tagged, Replan._.pause

-- Is p in reach of you or of a step of the line (as a reserve's giver is)
local function inReach(p, here, items)
  local PD = DR.Nav.PointDistance
  local d = here and PD(here, p)
  if d and d <= K.REACH_YD then return true end
  for _, it in ipairs(items) do
    d = not it.opt and it.pos and PD(it.pos, p)
    if d and d <= K.REACH_YD then return true end
  end
  return false
end

-- The wanted quests open now or in the log, in no stay of the plan ahead: V6.K.BESIDE_N at most, `room` log slots.
-- todo: the log quests V6.Stage left out (one taken here leaves it). -> the log slots used
function V6.BesideItems(v6b, a, v6s, items, todo, addOpt, room)
  local want = DR.Beside and DR.Beside.Quests() or NO_LIST
  if #want == 0 then return 0 end
  local N, Pl6 = DR.Nav, v6b.Pl
  local np = V6.NextPlace(v6b.p)
  local function back(p) return np and p and 2 * (travelSec(p, np) or 0) or 0 end -- coming back from the next stay
  local byQ, logged = {}, {}
  for _, w in ipairs(want) do byQ[w.q] = w end
  for k, c in ipairs(todo) do logged[c.q] = k end
  for _, it in ipairs(items) do -- (one folded in already, as on the way: it is worth the trip back too)
    if it.opt and byQ[it.q] then
      if it.s then it.s.beside = true end
      if it.rank == 3 and it.pos then it.miss = max(it.miss or 0, back(it.pos)) end
    end
  end
  local n, used = 0, 0
  local function add(c, w)
    if not (c.t and c.t.map and GUARD.Gate(c, a.level)) then return false end
    c.why = "for " .. tostring(w.name)
    local n0 = #items
    addOpt(c)
    for k = n0 + 1, #items do
      local it = items[k]
      it.opt = true
      if it.s then it.s.fold, it.s.beside = true, true end
      if it.rank == 3 then it.miss = back(it.pos or c.t) end
    end
    a.inPlan[c.q] = true
    n = n + 1
    return true
  end
  -- a quest not in the log: its accept, objectives and hand-in; one done in a dungeon: its accept, the run does the rest
  local function take(q, f, w)
    if n >= V6.K.BESIDE_N or used >= room or a.inPlan[q] or N.InLog(q) or Pl6.StayFor(v6b.p, q, "any") then return end
    local g, d = nearestOf(f.sb, a.here)
    if not (g and inReach(g, a.here, items)) then return end
    if PEN.DungeonOf(f, tagged(q), DR.Situation()) then
      local s = { type = "ACCEPT", q = q, name = f.name, npc = g.npc, object = g.object, item = g.item, map = g.map, x = g.x,
        y = g.y, why = "for " .. tostring(w.name) .. ": the run does its objectives", fold = true, beside = true }
      items[#items + 1] = { s = s, q = q, rank = 1, pos = s, w = K.TALK_SEC, x = 0, opt = true, miss = back(g) }
      a.quests[q] = { name = f.name, level = f.ql > 0 and f.ql or nil, req = f.req > 0 and f.req or nil, later = true }
      a.inPlan[q] = true
      n, used = n + 1, used + 1
    else
      local c = { q = q, f = f, g = g, d = d }
      detail(c, a.here, a.level)
      if add(c, w) then used = used + 1 end
    end
    pause()
  end
  local gone = {}
  for _, w in ipairs(want) do
    if n >= V6.K.BESIDE_N then break end
    local c = logged[w.q] and todo[logged[w.q]]
    if c then
      local p = (not c.done and c.spot) or c.t
      if c.fromHold and p and p.map and inReach(p, a.here, items) and add(c, w) then gone[c.q] = true end
    elseif not N.InLog(w.q) and not a.inPlan[w.q] then
      local f = facts(w.q)
      local st, needs
      if f then st, needs = V6.StatusOf(Pl6, w.q, f, a.level) end
      if st == "now" then take(w.q, f, w)
      elseif st == "later" and type(needs) == "table" then -- the quests before it that are open now
        local front = V6.ChainFront(Pl6, needs, a.level, function(p) return N.TurnedIn(p) or N.InLog(p) or a.inPlan[p] end, {},
          { [w.q] = true }, 0)
        local qs = {}
        for q, e in pairs(front or NO_LIST) do if not e.needs then qs[#qs + 1] = q end end
        table.sort(qs)
        for _, q in ipairs(qs) do take(q, front[q].f, w) end
      end
    end
  end
  for k = #todo, 1, -1 do if gone[todo[k].q] then tremove(todo, k) end end
  return used
end
