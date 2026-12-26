-- Replan (#656): a dungeon stay's quests: their ACCEPT before the run (priced by the walk), the run does the rest.
-- #787: a quest with an open chain gets the chain's front first; a miss costs a second run.
local _, DR = ...
local Replan = DR.Replan
local floor, tonumber, type, pairs, format, tostring = math.floor, tonumber, type, pairs, string.format, tostring
local NO_LIST = {}
local V6, K, travelSec, nearestOf = Replan._.V6, Replan._.K, Replan._.travelSec, Replan._.nearestOf
local facts, status, PEN, tagged, pause = Replan._.facts, Replan._.status, Replan._.PEN, Replan._.tagged, Replan._.pause
local detail = Replan._.detail
local CHAIN_DEPTH = 6

-- The dungeon quests of stay st that the run completes (st.accepts in a dungeon stay) -> {[q] = true}, or nil
function V6.DungeonAccepts(st)
  if not (st and st.dungeon and st.accepts) then return nil end
  local set, sit
  for _, q in ipairs(st.accepts) do
    local f = facts(q)
    sit = sit or DR.Situation()
    if f and PEN.DungeonOf(f, tagged(q), sit) then set = set or {}; set[q] = true end
  end
  return set
end

-- #787: what a dungeon quest left out costs besides its XP: a second run (the stay's seconds x DSTAY_RERUN)
function V6.DungeonMissSec(st)
  local k = V6.K and tonumber(V6.K.DSTAY_RERUN) or 1
  return st and (tonumber(st.sec) or 0) * k or 0
end

local function statusOf(Pl6, q, f, level)
  Pl6.rt.unheld = true
  local st2, needs = status(q, f, level)
  Pl6.rt.unheld = nil
  return st2, needs
end

local function allPlanned(needs, planned)
  for _, p in ipairs(needs.all or NO_LIST) do if not planned(p) then return false end end
  if not (needs.any and needs.any[1]) then return true end
  for _, p in ipairs(needs.any) do if planned(p) then return true end end
  return false
end

-- #787: the next links of q's chain (back to depth CHAIN_DEPTH): those open now, and those whose own prerequisites are
-- all planned -> out {[p] = {f, needs}}; nil when a link can't be done in this run (a level gate, the other faction, put off)
local function chainFront(Pl6, needs, level, planned, out, seen, depth)
  if depth > CHAIN_DEPTH then return nil end
  local function one(p)
    if seen[p] then return true end
    seen[p] = true
    if planned(p) then return true end
    local fp = facts(p)
    if not fp then return nil end
    local s, nx = statusOf(Pl6, p, fp, level)
    if s == "now" then out[p] = { f = fp } return true end
    if s ~= "later" or type(nx) ~= "table" then return nil end
    if allPlanned(nx, planned) then out[p] = { f = fp, needs = nx } return true end
    return chainFront(Pl6, nx, level, planned, out, seen, depth + 1)
  end
  for _, p in ipairs(needs.all or NO_LIST) do
    if not one(p) then return nil end
  end
  if needs.any and needs.any[1] then
    local ok
    for _, p in ipairs(needs.any) do
      if one(p) then ok = true break end
    end
    if not ok then return nil end
  end
  return out
end

V6.StatusOf, V6.ChainFront = statusOf, chainFront -- (#1240: ReplanBeside.lua)

-- #787: a chain link as a full optional quest (accept, objectives, hand-in) through assemble's add -> its TURNIN item
local function addLink(a, items, p, fp, needs, level, dst, why)
  local g, d = nearestOf(fp.sb, a.here)
  if not (g and travelSec(a.here, g)) then return nil end
  local c = { q = p, f = fp, g = g, d = d, why = why }
  if needs then c.needs = { all = needs.all or {}, any = needs.any or {} } end
  detail(c, a.here, level)
  if not c.t then return nil end
  local n0, t = #a.items, nil
  a.add(c)
  for k = n0 + 1, #a.items do
    local it = a.items[k]
    it.opt = true
    if it.s then it.s.dstay = dst end
    if it.rank == 3 then t = it end
    items[#items + 1] = it
  end
  for k = #a.items, n0 + 1, -1 do a.items[k] = nil end
  a.inPlan[p] = true
  return t
end

-- #787 (#747's Goto.Need): the steps that make the item a dungeon quest's objective needs (a summon item, a key), in
-- order, before the run; the last carries the miss. -> how many
local function addItemSteps(q, f, items, dst, miss)
  local G = DR.Goto
  local need = G and G.Need and G.Need(q)
  if not (need and not need.have and need.steps and need.steps[1]) then return 0 end
  local prev
  for k, s in ipairs(need.steps) do
    s.dstay, s.note = dst, format("before the dungeon run: %s needs the %s", tostring(f.name), tostring(need.name))
    local it = { s = s, pos = (s.map and s.x and s.y) and s or nil, w = V6.K.DSTAY_ITEM_SEC or 120, x = 0, opt = true,
      waitFor = prev and { prev } or nil, miss = k == #need.steps and miss or nil, itemStep = need.item }
    items[#items + 1] = it
    prev = it
  end
  return #need.steps
end

-- In a dungeon stay: each of its dungeon quests not in the log nor turned in is an optional ACCEPT at its nearest giver,
-- after its open prerequisites (#787: the whole chain as full quests, then the item it needs from outside); missing one costs its XP at the stay's price (v6s.lam)
-- and a second run (V6.DungeonMissSec), so the search takes it unless the walk costs more. -> added
function V6.DungeonAcceptItems(v6b, a, v6s, items, level, room)
  local set = V6.DungeonAccepts(v6b.stay)
  local N, Pl6, n = DR.Nav, v6b.Pl, 0
  local lam = (v6s.lam and v6s.lam > 0) and v6s.lam or a.lam
  local rerun = V6.DungeonMissSec(v6b.stay)
  local function planned(p) return N.TurnedIn(p) or N.InLog(p) or a.inPlan[p] end
  local function add(q, f, miss0, needs, why)
    local g = nearestOf(f.sb, a.here)
    if not (g and travelSec(a.here, g)) then return false end
    local xq = N:QuestValueXP(q) or 0
    local st = { type = "ACCEPT", q = q, name = f.name, npc = g.npc, object = g.object, item = g.item, map = g.map, x = g.x,
      y = g.y, dstay = v6b.stay.dungeon, why = why }
    items[#items + 1] = { s = st, q = q, rank = 1, pos = st, w = K.TALK_SEC, x = 0, opt = true, needs = needs,
      miss = miss0 + xq / lam + rerun }
    a.quests[q] = { name = f.name, xp = floor(xq + 0.5), level = f.ql > 0 and f.ql or nil,
      req = f.req > 0 and f.req or nil, later = true }
    a.inPlan[q] = true
    n = n + 1
    return true
  end
  local dst = v6b.stay.dungeon
  for _, q in ipairs(set and lam and lam > 0 and v6b.stay.accepts or NO_LIST) do
    if n >= room then break end
    local f = set[q] and not N.TurnedIn(q) and facts(q) or nil
    local miss = f and (N:QuestValueXP(q) or 0) / lam + rerun
    if f and (a.inPlan[q] or N.InLog(q)) then
      if not N.ObjectivesDone(q) then addItemSteps(q, f, items, dst, miss) end -- taken already: its item from outside
    elseif f then
      local st2, needs = statusOf(Pl6, q, f, level)
      local ok
      if st2 == "now" then
        ok = add(q, f, 0, nil, "for the dungeon run: the run does its objectives")
      elseif st2 == "later" and type(needs) == "table" then
        local tins = {} -- the chain's links, round by round (each after the last round's hand-ins), then the ACCEPT
        for _ = 0, CHAIN_DEPTH do
          local front = chainFront(Pl6, needs, level, planned, {}, { [q] = true }, 0)
          if not front then break end
          if next(front) == nil then -- the whole chain is planned or in the log: the ACCEPT after its hand-ins
            local after = {}
            for _, p in ipairs(needs.all or NO_LIST) do after[#after + 1] = p end
            for _, p in ipairs(needs.any or NO_LIST) do if a.inPlan[p] then after[#after + 1] = p end end
            ok = add(q, f, 0, after, "for the dungeon run: after its prerequisite, the run does its objectives")
            break
          end
          local ps, cut = {}, false
          for p in pairs(front) do ps[#ps + 1] = p end
          table.sort(ps)
          for _, p in ipairs(ps) do
            local t = n < room and addLink(a, items, p, front[p].f, front[p].needs, level, dst,
              "before the dungeon run: " .. tostring(f.name) .. " needs it first")
            if not t then cut = true break end
            n = n + 1
            tins[#tins + 1] = t
          end
          if cut then break end
        end
        if not ok then -- the chain cut short: its hand-ins carry the miss
          for _, t in ipairs(tins) do t.miss = (t.miss or 0) + miss end
        end
      end
      if ok then addItemSteps(q, f, items, dst, miss) end
      pause()
    end
  end
  return n
end
