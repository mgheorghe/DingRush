-- The task pool, part 9 (#1577): a task that can't be done. Its giver is missing or does not offer the quest, its raid is not
-- open or its way is shut (#1580): it leaves the pool with what hangs on it; a plan with no way left waits and says why. docs/PLANPOOL.md.
local _, DR = ...
local Nav, PC, Pool, D = DR.Nav, DR.PlanCode, DR.PlanPool, DR.PlanDerive
local S = {}
Pool.Shut = S

local format, tostring, type, next, pairs, ipairs = string.format, tostring, type, next, pairs, ipairs
local hasPos, inLog, turnedIn = Nav._.hasPos, Nav._.inLog, Nav._.turnedIn
local NONE = {}

local K = {
  GAP_SEC = 5, -- s with no look (a fight, a flight, a pause): the time at a giver's empty spot starts again
}
S.K = K
local REFUSED = { offered = true, nodialog = true } -- Replan's kinds: the giver spoke without it, or was silent or missing

-- PlanDeriveGame.lua sets it (#1579): fn(q, block) when the game refuses quest q under a plan; true: what opens q is in the pool now, so q waits
S.Opens = nil

---------------------------------------------------------------- why
-- The game's refusal of quest q that still counts (DingRushLog.blocks), or nil
function S.Refusal(q)
  local e = DR.Replan.Blocks()[q]
  return type(e) == "table" and not e.lifted and REFUSED[e.kind] and not (inLog(q) or turnedIn(q)) and e or nil
end

-- That refusal in words, with what the data says q needs: the first reason of the list that fits (#1580)
function S.Text(q, e)
  local name = tostring(Nav.QuestName(q) or ("quest " .. q))
  local why = PC.WhyNot({ t = "accept", q = q })
  local text = e.absent and format("%s isn't there to give %s", e.npcName or "the giver", name)
    or format("%s isn't offered %s", name, e.npcName and "by " .. e.npcName or "here")
  return text .. " (" .. (why or "reason unknown") .. ")"
end

-- Why task x of pool P itself can't be done -> { why = the text, refused = by the game, raid = a raid not open, reason =
-- PlanDerive's }; nil: it can, or it waits
function S.Why(x, P)
  if x.type == "DUNGEON" then
    local text = PC.ShutRaid(x.name) or PC.ShutRaid(x.key)
    return text and { why = text, raid = true, reason = { why = "closed", state = "shut", raid = true } } or nil
  end
  local e = x.type == "ACCEPT" and x.q and S.Refusal(x.q)
  if e then return { why = S.Text(x.q, e), refused = true, reason = select(2, PC.WhyNot({ t = "accept", q = x.q })) or { q = x.q, why = "unknown", state = "shut" } } end
  return Pool.QUESTY[x.type] and S.WayShut(P, x.q) or nil
end

-- The same of the way to quest q, when it is shut for this character (#1580)
function S.WayShut(P, q)
  local w = P.ways[q]
  if not (w and w.state == "shut") or inLog(q) or turnedIn(q) then return nil end
  return { why = PC.ReasonText(w.reason, q), raid = w.reason.raid or nil, reason = w.reason }
end

---------------------------------------------------------------- what leaves the pool
-- The reason quest q can't be had: its own, or that of a quest before it
local function questShut(P, shut, q, seen)
  if seen[q] or inLog(q) or turnedIn(q) then return nil end
  seen[q] = true
  local own = shut["ACCEPT:" .. q] or S.WayShut(P, q)
  if own then return own end
  local pr, last = Nav.Prereqs(q), nil
  for _, p in ipairs(pr and pr.all or NONE) do
    local r = questShut(P, shut, p, seen)
    if r then return r end
  end
  for _, p in ipairs(pr and pr.any or NONE) do
    last = not turnedIn(p) and questShut(P, shut, p, seen)
    if not last then return nil end
  end
  return last or nil
end

-- A run goes on for the quests that can still be had; the others leave it. -> the reason when none is left
local function runShut(P, shut, x)
  for _, q in ipairs(Pool.Runs.DoorQuests(x.entry or x)) do
    if shut["TURNIN:" .. q] then return shut["TURNIN:" .. q] end
  end
  local no, why, left = {}, nil, 0
  for _, q in ipairs(x.wants or NONE) do
    local r = questShut(P, shut, q, {})
    if r then no[q], why = true, r else left = left + 1 end
  end
  if not why then return nil end
  if left == 0 then return why end
  local function keep(list, out)
    if type(list) ~= "table" then return list end
    local new = {}
    for _, v in ipairs(list) do if not out(v) then new[#new + 1] = v end end
    return new
  end
  local function gone(v) return no[v] end
  x.wants, x.quests = keep(x.wants, gone), keep(x.quests, gone)
  x.needs = keep(x.needs, function(n)
    local who = type(n.who) == "table" and n.who or NONE
    for _, w in ipairs(who) do if not no[w.q or 0] then return false end end
    return #who > 0 or no[n.q or 0]
  end)
  return nil
end

-- Which of two reasons a plan says: the game's word, then a raid not open, then the first
local function weight(r) return r.refused and 2 or r.raid and 1 or 0 end

-- Take the shut tasks of pool P out, and what hangs on them: needs[pk] = the tasks it can't do without. Fills P.stops and P.parts
-- ([pid] = S.Why's answer: no way is left; goes on without a part), P.refused and P.gone ([q] = true: by the game; its way is shut).
-- -> true when a plan stopped: the pool is to be built without it
function S.Apply(P, needs)
  local shut, any = {}, false
  for q in pairs(P.ways) do if S.WayShut(P, q) then P.gone[q] = true end end
  for _, x in ipairs(P.tasks) do
    local r = S.Why(x, P)
    if r then
      shut[x.pk], any = r, true
      if r.refused then P.refused[x.q] = true elseif not x.q then P.raids[#P.raids + 1] = x end
    end
  end
  if not any then return false end
  local more = true
  while more do
    more = false
    for _, x in ipairs(P.tasks) do
      if not shut[x.pk] then
        local r = nil
        if x.type == "DUNGEON" then r = runShut(P, shut, x)
        elseif x.need then -- (#1336: made for other steps: none of them is left)
          r = x.feeds and shut[x.feeds[1]] or nil
          for _, k in ipairs(x.feeds or NONE) do if P.byKey[k] and not shut[k] then r = nil end end
        else
          for k in pairs(needs[x.pk] or NONE) do if x.after[k] and shut[k] then r = shut[k] break end end
        end
        if r then shut[x.pk], more = r, true end
      end
    end
  end
  local kept, open, lost = {}, {}, {}
  for _, x in ipairs(P.tasks) do
    local r = shut[x.pk]
    for _, pid in ipairs(x.plans) do
      if not r then open[pid] = true elseif not lost[pid] or weight(r) > weight(lost[pid]) then lost[pid] = r end
    end
    if r then P.byKey[x.pk] = nil else kept[#kept + 1] = x end
  end
  local stopped = false
  for _, p in ipairs(P.plans) do
    local r = lost[p.pid]
    if r then
      local last, gone, ends = PC.Time.Last(p.v), false, nil -- (its last step gone: the goal is out of reach; for a raid not open what comes before is still done)
      for _, x in ipairs(P.tasks) do
        for _, i in ipairs(shut[x.pk] and x.lines[p.pid] or NONE) do
          if i == last then gone, ends = true, not shut[x.pk].raid and shut[x.pk] or ends end
        end
      end
      if ends and open[p.pid] and not r.refused then r = ends end
      if not open[p.pid] or ends then P.stops[p.pid], stopped = r, true
      elseif p.v.goal and not gone then P.parts[p.pid] = { why = r.why, refused = r.refused, reason = r.reason, dropped = true } -- #1582
      else P.parts[p.pid] = r end
    end
  end
  for _, x in ipairs(P.tasks) do if shut[x.pk] then for _, y in ipairs(kept) do y.after[x.pk] = nil end end end
  P.tasks = kept
  return stopped
end

---------------------------------------------------------------- what you see
-- Plan pid of pool P in words: "waiting: ..." (no way is left), "not possible now: ..." (a raid), "goes on without a part: ..."; nil: nothing to say
function S.Words(P, pid)
  local stop, part = P.stops[pid], P.parts[pid]
  local r = stop or part
  if not r then return nil end
  return format("%s: %s", stop and "waiting" or r.raid and "not possible now" or "goes on without a part", r.why)
end

-- What plan pid of pool P is (#1580) -> "open", "waits" or "shut"; the text; the reason; is it still led to (a stopped plan is not)
function S.State(P, pid)
  local r = P.stops[pid] or P.parts[pid] and P.parts[pid].raid and P.parts[pid]
  if r then return r.waits and "waits" or "shut", r.why, r.reason, not P.stops[pid] end
  local way = P.way[pid]
  if way and way.state == "waits" then return "waits", PC.ReasonText(way.reason), way.reason, true end -- #1581
  local p, own, state, text, why, rests = Pool.Plan(P, pid), {}, "open", nil, nil, nil
  for _, x in ipairs(p and P.tasks or NONE) do if x.lines[pid] and rests ~= false then rests = Pool.Rests(x.pk) and (rests or x) end end
  if rests then return "waits", Pool.RestWhy(rests), { q = rests.q, why = "rest", state = "waits" }, true end -- (#1578: none of it can be NOW)
  for _, x in ipairs(p and P.tasks or NONE) do
    if x.lines[pid] and (x.type == "ACCEPT" or x.type == "DUNGEON") and (state == "open" or why.why == "group") then
      if not next(own) then PC.OwnQuests(p.v.steps, own) end
      local s, t, w = PC.Way(x.type == "ACCEPT" and { t = "accept", q = x.q } or { t = "dungeon", name = x.name, key = x.key, quests = x.wants }, P.own or own)
      if s == "waits" and not (why and w.why == "group") then state, text, why = s, t, w end
    end
  end
  return state, text, why, true
end

-- The running plans' words: of the first that has any; whole: no plan has a step left to lead to
function S.Line()
  local P = Pool.On() and Pool.Get()
  for _, p in ipairs(P and P.plans or NONE) do
    local w = S.Words(P, p.pid)
    if w then return w, #P.tasks == 0, p end
  end
  return nil
end

-- The one step of a route whose plans all stopped: no place, never done
function S.Step(P)
  for _, p in ipairs(P.plans) do
    local r = P.stops[p.pid]
    if r then
      return { type = "NOTE", shut = true, lpOnly = true, name = r.why, note = format("Plan %s %s. /dr plan stop ends it.", tostring(p.name), S.Words(P, p.pid)) }
    end
  end
  return nil
end

-- The chat: what fell away, what was added, a new way (PlanSay.lua); noted in the saved record, so a reload says nothing again
function S.Say(P)
  local st = Pool.State()
  for _, p in ipairs(P.plans) do
    local rec = st and Pool.Plan(st, p.pid) or p
    local w = S.Words(P, p.pid)
    if w then PC.SayDropped(P, rec, w) end
    PC.SayAdded(P, rec)
  end
end

---------------------------------------------------------------- the giver
-- NOW is a plan's accept whose quest you have not seen offered, or a plan that can't go on: nothing is given up for it
function S.Unseen(s)
  s = s or Pool.On() and Nav:Current() or nil
  if not (s and Pool.On()) then return false end
  return s.shut or s.type == "ACCEPT" and s.q ~= nil and s.pk ~= nil and not DR.Replan.seenT[s.q]
end

-- Replan:Block under a plan: the quests are noted in DingRushLog.blocks; the route is made anew without them and says so
function S.Took(entries, kind)
  if not (REFUSED[kind] and Pool.On()) then return false end
  for _, e in ipairs(entries) do
    local b = DR.Replan.Blocks()[e.q]
    if S.Opens and S.Opens(e.q, b) then DR.Replan:Lift(e.q, "opens")
    elseif b then -- (#1580: for the upload, and for the look when a fact changes)
      local _, r = PC.WhyNot({ t = "accept", q = e.q })
      b.reason, b.ranks = r and r.why or "unknown", S.Ranks()
    end
  end
  DR.Only.Install("not offered")
  return true
end

-- A giver's list is open: a refused quest on it comes back. offered(q, lower-case name)
function S.Offered(offered)
  local P, back = Pool.On() and Pool.Get(), {}
  for _, l in ipairs(P and { P.refused, P.gone } or NONE) do -- (#1580: a way the data shuts too: the game is right)
    for q in pairs(l) do if offered(q, tostring(Nav.QuestName(q)):lower()) then back[#back + 1] = q end end
  end
  if #back > 0 then D.Forget() end
  for _, q in ipairs(back) do DR.Replan:Seen(q) end
  if #back > 0 then DR.Only.Install("offered after all") end
end

-- A refusal was lifted elsewhere (its window opened, it was taken, a level-up): the plan goes on
function S.Lifted(q)
  C_Timer.After(0, DR.Safe("plan lifted", function()
    local P = Pool.On() and Pool.Get()
    if P and P.refused[q] and not S.Refusal(q) then DR.Only.Install("offered after all") end
  end))
end

---------------------------------------------------------------- a fact changed (#1580)
-- Your rank with every faction, as one text
function S.Ranks()
  local out = {}
  for id, e in pairs(DR.Rep.Standings()) do out[#out + 1] = tostring(id) .. "=" .. tostring(e[2]) end
  table.sort(out)
  return table.concat(out, ",")
end

-- Is a way of the pool that runs shut or open again since it was built, or a refusal answered: the route is made anew. -> true then
function S.Look()
  local P = Pool.On() and Pool.Get()
  if not P then return false end
  local anew = false
  D.Forget()
  for q in pairs(P.refused) do
    local b = S.Refusal(q)
    if b and b.reason then
      local _, r = PC.WhyNot({ t = "accept", q = q })
      if b.reason == "unknown" and b.ranks ~= S.Ranks() or b.reason ~= "unknown" and b.reason ~= (r and r.why) then
        DR.Replan:Lift(q, "fact")
        anew = true
      end
    end
  end
  local function moved(q) return not (inLog(q) or turnedIn(q)) and (D.Way(q, P.own).state == "shut") ~= (P.gone[q] or false) end
  for q in pairs(P.ways) do anew = anew or moved(q) end
  for q in pairs(P.gone) do anew = anew or moved(q) or inLog(q) end -- (a plan that stopped has no ways in the pool)
  anew = anew or DR.PlanSub.Moved(P) -- #1583
  for _, x in ipairs(P.raids) do if not S.Why(x, P) then anew = true end end
  anew = anew or Pool.Ways.Moved(P) -- #1581
  if anew then DR.Only.Install("a fact changed") end
  return anew
end

-- A quest taken, handed in or given up, a level, a rank with a faction or in a profession: one look, out of combat
local due, ranks
local function look(wait)
  if due or not Pool.On() then return end
  due = true
  C_Timer.After(wait, DR.Safe("plan facts", function()
    due = nil
    if InCombatLockdown and InCombatLockdown() then due = "fight" else S.Look() end
  end))
end
for _, ev in ipairs({ "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_LEVEL_UP", "SKILL_LINES_CHANGED" }) do
  DR:On(ev, function() look(1) end)
end
DR:On("UPDATE_FACTION", function() -- (every kill may send it: only a rank counts)
  if ranks == false or not Pool.On() then return end
  local was = ranks
  ranks = false
  C_Timer.After(DR.Recorder.K.REP_DEBOUNCE + 1, DR.Safe("plan ranks", function()
    ranks = S.Ranks()
    if was ~= ranks then look(0) end
  end))
end)
DR:On("PLAYER_REGEN_ENABLED", function() if due == "fight" then due = nil; look(0) end end)

local function inSight(npc)
  for _, u in ipairs({ "target", "mouseover", "npc" }) do if DR.NpcID(u) == npc then return true end end
  for _, p in ipairs(DR.Plates()) do if p.npc == npc then return true end end
  return false
end

-- Every 2 s (Replan:NoDialogTick): you stand idle at the spot of NOW's giver and it is not there: after NODIALOG_SEC the
-- next giver, else the quest is refused. One that spoke, or is in sight, is there; an object can't be seen, so it is never judged. -> true when it was refused
local clock
function S.Tick()
  local RP, D = DR.Replan, DR.Replan.DETECT
  local s = S.Unseen() and Nav:Current() or nil
  local d = s and hasPos(s) and not s.drop and not s.nospot and Nav.StepDistance(s)
  if not (d and d <= D.NODIALOG_YARDS) or not s.npc or RP.dialogT[s.npc] or inSight(s.npc) then clock = nil return false end
  local now, key = GetTime(), format("%s:%s:%.1f:%.1f", s.q, s.map, s.x, s.y)
  if not clock or clock.key ~= key or now - clock.last > K.GAP_SEC or RP.NotIdle() then
    clock = { key = key, t = now, last = now }
    return false
  end
  clock.last = now
  if now - clock.t < D.NODIALOG_SEC then return false end
  clock = nil
  if Pool.Givers.Absent(s.q) then DR.Only.Install("its giver is not here") return true end
  local L = DR.Live
  local name = s.npc and L and L.NpcName and L:NpcName(s.npc)
  return RP:Block(s.q, "nodialog", { npc = s.npc, npcName = type(name) == "string" and name or nil, absent = true })
end
