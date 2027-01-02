-- Goal plans, part 5 (#1574): the family `exalted`: every faction of your side to Exalted, met or not. A plan holds one
-- round: the quests open now, then the fastest of kills, a turn-in with its farm, or a dungeon run (DR.RepWays, made by
-- tools/rep_ways.py). The round done, the next is made (Plans.Remade), until the goal is reached.
local _, DR = ...
local Goals, PC, Rep, Nav, Plans, GearSrc = DR.Goals, DR.PlanCode, DR.Rep, DR.Nav, DR.Plans, DR.GearSrc
local Pool = DR.PlanPool

local format, tostring, tonumber, ipairs, pairs = string.format, tostring, tonumber, ipairs, pairs
local floor, ceil, max, min, huge = math.floor, math.ceil, math.max, math.min, math.huge
local K = {
  LEVEL = 50,        -- under it the farms and the dungeons of the climb are out of reach
  QUESTS = 8,        -- one-time quests a round takes
  ROUND_SEC = 3600,  -- s: the farm of one round of turn-ins
  LOOK_SEC = 1,      -- s after the bags changed, a running plan's hand-in is looked at
}
Goals.ExaltedK = K
local TOP = #Rep.NAMES
local NONE, FAMILY = {}, "made:exalted:"

local function comma(n)
  local s, k = tostring(floor(n + 0.5)), nil
  repeat s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2") until k == 0
  return s
end
local function hours(m)
  if m < 60 then return format("%d minutes", m) end
  return format("%d hour%s", floor(m / 60 + 0.5), m < 90 and "" or "s")
end

---------------------------------------------------------------- the ways
local function inRange(w, v) return v >= (w.min or -huge) and v < (w.max or huge) end
-- The turn-ins of way w you hold: by its farmed items when it has some (the others are bought on the way)
local function sets(w)
  local n = nil
  for _, x in ipairs(w.farm or w.bring or NONE) do n = min(n or huge, floor(PC.WithYou(x[1]) / x[2])) end
  return n or 0
end

-- The quests of way w: { quest, its camp's side }, ...
local function takers(w)
  local out = { { w[1], w.side } }
  for _, x in ipairs(w.also or NONE) do out[#out + 1] = x end
  return out
end
local function wayOf(W, q)
  for _, w in ipairs(W.q or NONE) do for _, x in ipairs(takers(w)) do if x[1] == q then return w end end end
  return nil
end

-- What you skipped in the running plans: { [task key, its run number left out] = true }
local function skips()
  local st, out = Pool.On() and Pool.State(), {}
  for k in pairs(st and st.skip or NONE) do out[(tostring(k):gsub("#%d+$", ""))] = true end
  return out
end
local function questSkipped(skip, q) return skip["TURNIN:" .. q] or skip["COMPLETE:" .. q] or skip["ACCEPT:" .. q] end
local function stepKey(s)
  local a = PC.Defs(s)[1]
  return a.type == "DUNGEON" and "DUNGEON:" .. tostring(a.key or tostring(a.name):lower()) or (Pool.Key(a):gsub("#%d+$", ""))
end

local function mySide() return tostring(UnitFactionGroup and UnitFactionGroup("player") or ""):sub(1, 1) end
-- The quest of way w to hand in: open to you, not in the other side's camp, the nearest; and the seconds to hand it in
local function taker(w, skip)
  local q, sec = nil, nil
  for _, x in ipairs(takers(w)) do
    if (not x[2] or x[2] == mySide()) and not questSkipped(skip, x[1]) and Rep.Open(x[1], w.inside or w.at) then
      local s = Rep.HandInSec(x[1])
      if not sec or s < sec then q, sec = x[1], s end
    end
  end
  return q, sec
end

-- A clear's reputation at standing st: the entry of the lowest last standing that is not behind you
local function clear(r, st)
  local at = nil
  for last in pairs(r[2]) do if last >= st and (not at or last < at) then at = last end end
  return at and r[2][at] or 0
end

local function dungeonOpen(name, level)
  local d = PC.Dungeon(name)
  return d ~= nil and level >= (tonumber(d.lo) or 0)
end

-- The ways open now, the one that pays the most a second first; those with no known time last
local function ways(id, W, e, left, skip)
  local st, v, level, out = e[2], e[3], tonumber(Nav.MyLevel()) or 0, {}
  local c = Rep.BestCamp(id, e, left)
  if c then out[1] = { kind = "kill", camp = c, rep = c.rep, rate = c.rep / Rep.K.KILL_SEC } end
  for _, r in ipairs(W.runs or NONE) do
    local m, rep = GearSrc.RunMinutes({ place = r[1] }, GearSrc.Role()), clear(r, st)
    if rep > 0 and dungeonOpen(r[1], level) then
      out[#out + 1] = { kind = "run", place = r[1], rep = rep, note = r.note, rate = m and m > 0 and rep / (m * 60) or 0 }
    end
  end
  for _, w in ipairs(W.q or NONE) do
    local place = w.inside or w.at and w.at[1]
    local q = inRange(w, v) and (not place or dungeonOpen(place, level)) and taker(w, skip)
    if q then out[#out + 1] = { kind = "turnin", w = w, q = q, rep = w[2], rate = w.sec and w[2] / w.sec or 0 } end
  end
  table.sort(out, function(a, b)
    if a.rate ~= b.rate then return a.rate > b.rate end
    if a.rep ~= b.rep then return a.rep > b.rep end
    return (a.q or 0) < (b.q or 0)
  end)
  return out
end

---------------------------------------------------------------- one round as steps
local function bring(s, item, n, name)
  s.bring = s.bring or {}
  s.bring[#s.bring + 1] = { t = "item", item = item, n = n, name = name }
end
local function questStep(w, q, n)
  Nav.turned[q] = nil -- (handed in this session: it can be done again, as /dr rep has it)
  local s = { t = "quest", q = q, n = n }
  for _, b in ipairs(w.bring or NONE) do bring(s, b[1], b[2] * n, b[3]) end
  return s
end
local function npcName(npc, or_) return Nav.LiveCall and Nav.LiveCall("NpcName", npc) or or_ end

-- The turn-ins of way w from v points to where it closes, or to Exalted
local function needed(w, v) return max(1, ceil((min(Rep.FLOOR[TOP], w.max or huge) - v) / w[2])) end

-- Turn-in x as steps, or nil: an item of it has no camp for you and no price
local function turnin(x, v, name, steps)
  local w, out = x.w, {}
  local need = needed(w, v)
  if w.own or not (w.farm or w.bring) then return { questStep(w, x.q, 1) } end -- (the quest itself is the farm)
  local n = min(need, w.trip or 1, w.sec and max(1, floor(K.ROUND_SEC / w.sec)) or huge)
  if w.inside then
    local have = min(sets(w), need)
    if have > 0 then return { questStep(w, x.q, have) } end
    local b = w.bring[1]
    return { { t = "dungeon", name = w.inside, hint = format("Collect %s: %d of it is one turn-in for %s (+%d)", b[3], b[2], name, w[2]) } }, true
  end
  local hand = questStep(w, x.q, n)
  if w.at then
    return { { t = "dungeon", name = w.at[1], bring = hand.bring, hint = format("Hand in %s to %s inside: +%d each time", w.bring[1][3], w.at[2], w[2]) } }, true
  end
  local after = nil
  if w.first and not Nav._.turnedIn(w.first) then -- (its items drop once that quest is done)
    for i, s in ipairs(steps) do if s.q == w.first then after = { i } end end
    if not after then
      if not Rep.OpenOnce(w.first) then return nil end
      out[1], after = { t = "quest", q = w.first }, { #steps + 1 }
    end
  end
  for _, f in ipairs(w.farm or NONE) do
    local want = f[2] * n
    if PC.WithYou(f[1]) < want then
      local c, ah = Rep.FarmCamp(f[4]), DR.Craft.AHPrice(f[1])
      if c then
        local hint = format("%d %s for %d turn-in%s", want, f[3], n, n == 1 and "" or "s")
        if w.hint then hint = hint .. "; " .. w.hint end
        if ah then hint = hint .. "; the auction house sells it too" end
        out[#out + 1] = { t = "grind", name = npcName(c.npc, f[3]), mobs = c.mobs, map = c.map, x = c.x, y = c.y, radius = 80, after = after, hint = hint,
          till = { t = "item", item = f[1], n = want, name = f[3] } }
      elseif ah then bring(hand, f[1], want, f[3])
      else return nil end
    end
  end
  out[#out + 1] = hand
  return out
end

-- Way x as steps, nil when it can't be done; and true when it is a run, which ends when you leave it
local function build(x, id, e, name, steps)
  if x.kind == "turnin" then return turnin(x, e[3], name, steps) end
  if x.kind == "run" then
    return { { t = "dungeon", name = x.place, hint = format("A full clear gives about %s reputation with %s%s", comma(x.rep), name, x.note and ": " .. x.note or "") } }, true
  end
  local c = x.camp -- (one standing at a time: the next may open quests)
  return { { t = "grind", name = npcName(c.npc, name), mobs = c.mobs, map = c.map, x = c.x, y = c.y, radius = 80, each = c.rep,
    till = { t = "rep", faction = id, standing = min(TOP, e[2] + 1, c.upto + 1), name = name } } }
end

-- All the items quest q asks for are with you (RepData names only the first of them)
local function allHeld(q)
  for _, it in ipairs(Pool.Runs.Asks(q).items) do if PC.WithYou(it) < 1 then return false end end
  return true
end

-- The hand-ins you hold that pay at least rate, each item for one of them only. -> reputation they give, { [way] = true }
local function held(W, e, rate, skip, steps)
  local got, used, out = 0, {}, {}
  for _, w in ipairs(W.q or NONE) do
    local have, free = w.at and 0 or min(sets(w), needed(w, e[3])), true
    for _, x in ipairs(w.farm or w.bring or NONE) do free = free and not used[x[1]] end
    if have > 0 and free and inRange(w, e[3]) then
      local q, sec = taker(w, skip)
      if q and have * w[2] / sec >= rate then
        steps[#steps + 1] = questStep(w, q, have)
        for _, x in ipairs(w.farm or w.bring) do used[x[1]] = true end
        got, out[w] = got + have * w[2], true
      end
    end
  end
  return got, out
end

-- Faction id to Exalted, its next round. -> payload, or nil and why
local function make(id)
  GearSrc.Times() -- (loads DingRush_Gear_Time)
  local W, e = DR.RepWays and DR.RepWays[id], Rep.Entry(id)
  if not (W and e) then return nil, "no reputation data for it" end
  local name = W[1]
  if W.why then return nil, W.why end
  local left, steps, skip = Rep.FLOOR[TOP] - e[3], {}, Pool.Holds(FAMILY .. id) and skips() or {} -- (ticked again: nothing is skipped)
  if left <= 0 then return nil, name .. " is at Exalted" end
  local list = ways(id, W, e, left, skip)
  local rate = list[1] and list[1].rate or 0
  local got, handed = held(W, e, rate, skip, steps)
  left = left - got
  local picked = 0
  for _, x in ipairs((Rep.Quests(id))) do
    if picked >= K.QUESTS or left <= 0 then break end
    if not wayOf(W, x.q) and x.rate >= rate and not questSkipped(skip, x.q) and (not x.item or allHeld(x.q)) then
      picked, left = picked + 1, left - x.rep
      steps[#steps + 1] = { t = "quest", q = x.q, n = x.item and floor(x.have / x.need) or nil }
      if x.item then Nav.turned[x.q] = nil end
    end
  end
  local run, passed = false, false
  for _, x in ipairs(picked < K.QUESTS and left > 0 and list or NONE) do
    if handed[x.w or 0] then break end
    local more, isRun = build(x, id, e, name, steps)
    for _, s in ipairs(more or NONE) do
      if s.t ~= "quest" and skip[stepKey(s)] then more, passed = nil, true break end
    end
    if more then
      for _, s in ipairs(more) do steps[#steps + 1] = s end
      run = isRun or false
      break
    end
  end
  if #steps == 0 then
    return nil, passed and "you skipped every way open to you now" or "nothing open to you now gives reputation with " .. name
  end
  -- what was won by then: the same round again goes on only after a gain (a run: always, it ends when you leave it)
  local mark = format("%d:%s%s", e[3], tostring(DR.Gen and DR.Gen.quest), run and ":" .. time() or "")
  return { v = PC.VERSION, name = format("%s to %s", name, Rep.NAMES[TOP]), order = "router", mark = mark, steps = steps,
    goal = { t = "rep", faction = id, standing = TOP, name = name } }
end
Goals.ExaltedPlan = make

---------------------------------------------------------------- the list
-- "runs of Stratholme to Revered, then runs of Scholomance", from v points on
local function path(W, v)
  local out, at = {}, {}
  for i, lo in ipairs(Rep.FLOOR) do at[lo] = Rep.NAMES[i] end
  for _, p in ipairs(W.path or NONE) do
    if p[1] > v then out[#out + 1] = p[2] .. (p[1] < Rep.FLOOR[TOP] and " to " .. (at[p[1]] or comma(p[1]) .. " reputation") or "") end
  end
  return table.concat(out, ", then ")
end

Plans.AddFamily("exalted", "Reputation to Exalted", "every faction of your side; the plan makes its next round itself until Exalted", function(faction)
  local out, level = {}, tonumber(Nav.MyLevel()) or 0
  if level < K.LEVEL then return out end
  GearSrc.Times()
  local side, role = tostring(faction):sub(1, 1), GearSrc.Role()
  for id, W in pairs(DR.RepWays or NONE) do
    local e = W.start[side] and Rep.Entry(id)
    if e and e[2] < TOP then
      local rate, now = W.rate or W[1], Rep.NAMES[e[2]]
      local row = { id = tostring(id), name = format("%s to %s", W[1], Rep.NAMES[TOP]), faction = id }
      if W.why then row.available, row.why, row.detail = false, W.why, now .. " now"
      else
        local m = GearSrc.Climb(rate, Rep.NAMES[TOP], { rep = { [rate] = now }, role = role })
        row.detail = format("%s now, %s to go, %s: %s", now, comma(Rep.FLOOR[TOP] - e[3]), m and "about " .. hours(m) or "time not known", path(W, e[3]))
        row.make = function() return make(id) end
        if W.level and level < W.level then row.available, row.why = false, format("Its work starts at level %d.", W.level) end
      end
      out[#out + 1] = row
    end
  end
  table.sort(out, function(a, b)
    if (a.available == nil) ~= (b.available == nil) then return a.available == nil end
    return a.name < b.name
  end)
  return out
end)

---------------------------------------------------------------- live
-- Plan p hands in more than you hold with no farm of it going on, or a turn-in that closed at your standing: its round is over
local function stale(p)
  local id = tonumber(tostring(p.pid):sub(#FAMILY + 1))
  local W, e = DR.RepWays and DR.RepWays[id], Rep.Entry(id)
  if not (W and e) then return false end
  local farm = {} -- the items a step still gets
  for i, s in ipairs(p.v.steps) do
    if s.t == "grind" and s.till and s.till.item and not p.done[i] and not PC.GoalMet(s.till) then farm[s.till.item] = true end
    for _, b in ipairs(s.bring or NONE) do farm[b.item] = true end
  end
  for i, s in ipairs(p.v.steps) do
    local w = s.t == "quest" and not p.done[i] and wayOf(W, s.q)
    if w then
      if e[3] >= (w.max or huge) then return true end
      for _, x in ipairs(not w.own and (w.farm or w.inside and w.bring) or NONE) do
        if PC.WithYou(x[1]) < x[2] * (s.n or 1) and (w.inside or not farm[x[1]]) then return true end
      end
    end
  end
  return false
end

local waiting = false
local function look()
  if not Pool.On() then return end
  waiting = InCombatLockdown and InCombatLockdown() and true or false
  if waiting then return end
  local new = false
  for _, p in ipairs(Pool.State().plans) do
    if tostring(p.pid):sub(1, #FAMILY) == FAMILY then
      GearSrc.Times()
      local v = stale(p) and Plans.Remade(p.pid, p.v)
      if v then p.v, p.done, new = v, {}, true end
    end
  end
  if new then DR.Only.Install("next round") end
end
Goals.ExaltedLook = look

-- Each event has its own wait: the standings are read later than the bags (data/RecorderRep.lua)
for ev, sec in pairs({ BAG_UPDATE_DELAYED = K.LOOK_SEC, UPDATE_FACTION = DR.Recorder.K.REP_DEBOUNCE + 1 }) do
  local due = false
  DR:On(ev, function()
    if due or not Pool.On() then return end
    due = true
    C_Timer.After(sec, DR.Safe("exalted round", function() due = false; look() end))
  end)
end
DR:On("PLAYER_REGEN_ENABLED", DR.Safe("exalted round", function() if waiting then look() end end))
