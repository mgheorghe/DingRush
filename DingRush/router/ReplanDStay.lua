-- Replan (#656): a dungeon stay's quests: their ACCEPT before the run (priced by the walk), the run does the rest.
local _, DR = ...
local Replan = DR.Replan
local floor = math.floor
local NO_LIST = {}
local V6, K, travelSec, nearestOf = Replan._.V6, Replan._.K, Replan._.travelSec, Replan._.nearestOf
local facts, status, PEN, tagged, pause = Replan._.facts, Replan._.status, Replan._.PEN, Replan._.tagged, Replan._.pause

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

-- In a dungeon stay: each of its dungeon quests not in the log nor turned in is an optional ACCEPT at its nearest giver;
-- missing it costs its XP at the stay's price (v6s.lam), so the search takes it when the walk costs less. -> added
function V6.DungeonAcceptItems(v6b, a, v6s, items, level, room)
  local set = V6.DungeonAccepts(v6b.stay)
  local N, Pl6, n = DR.Nav, v6b.Pl, 0
  local lam = (v6s.lam and v6s.lam > 0) and v6s.lam or a.lam
  for _, q in ipairs(set and v6b.stay.accepts or NO_LIST) do
    if n >= room then break end
    local f = set[q] and not a.inPlan[q] and not N.InLog(q) and not N.TurnedIn(q) and facts(q) or nil
    if f then
      Pl6.rt.unheld = true
      local st2 = status(q, f, level)
      Pl6.rt.unheld = nil
      local g = st2 == "now" and nearestOf(f.sb, a.here) or nil
      local xq = N:QuestValueXP(q) or 0
      if g and travelSec(a.here, g) and xq > 0 and lam and lam > 0 then
        local st = { type = "ACCEPT", q = q, name = f.name, npc = g.npc, object = g.object, map = g.map, x = g.x, y = g.y,
          dstay = v6b.stay.dungeon, why = "for the dungeon run: the run does its objectives" }
        items[#items + 1] = { s = st, q = q, rank = 1, pos = st, w = K.TALK_SEC, x = 0, opt = true, miss = xq / lam }
        a.quests[q] = { name = f.name, xp = floor(xq + 0.5), level = f.ql > 0 and f.ql or nil,
          req = f.req > 0 and f.req or nil, later = true }
        a.inPlan[q] = true
        n = n + 1
      end
      pause()
    end
  end
  return n
end
