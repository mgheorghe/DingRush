-- Live, part (#161): quest-log room as a resource. An ACCEPT on a full log gets a make-room step as NOW first: the
-- hand-in of a complete quest whose turn-in is on the route and in reach, else the drop of the log quest worth least
-- per slot (never one the route works on or hands in soon). Near full, a hand-in close by goes before the accept.
local _, DR = ...
local Live = DR.Live
local format, tonumber, tostring, type, ipairs, pcall = string.format, tonumber, tostring, type, ipairs, pcall
local tsort = table.sort

local LOG = {
  HANDIN_SEC = 180, -- full log: a complete quest's turn-in this many seconds of detour away beats a drop
  NEAR_SLOTS = 3,   -- this few slots free or fewer: a hand-in close by goes before the accept
  NEAR_SEC = 45,    -- ... when its detour is at most this
  SOON_SEC = 1200,  -- a quest the route hands in within this many planned seconds is never dropped
  SOON_STEPS = 12,  -- ... nor one with a step this few steps ahead
  EVERY_SEC = 5,    -- the pick is worked out again at most this often while the log and the step stay
  PRIO = 58,        -- the arrow's priority (the town stop's)
}
Live.LOG = LOG

local function pt(map, x, y) return { map = map, x = x, y = y } end

-- q has a TURNIN on the route within SOON_SEC (Live:UpcomingStops), or any step within SOON_STEPS of step i.
local function soonSet(self, N, i, here, now)
  local set = {}
  local okU, stops = pcall(self.UpcomingStops, self, here, now)
  for _, st in ipairs(okU and type(stops) == "table" and stops or {}) do
    if st.t and st.t <= LOG.SOON_SEC and type(st.s) == "table" and st.s.type == "TURNIN" and st.s.q then
      set[st.s.q] = true
    end
  end
  for j = i + 1, i + LOG.SOON_STEPS do
    local t = N.steps[j]
    if not t then break end
    if t.q and (t.type == "COMPLETE" or t.type == "TURNIN") then set[t.q] = true end
  end
  return set
end

-- The hand-in candidates: complete log quests with a live TURNIN step after i, cheapest detour first.
local function handins(self, N, i, ids, here, target)
  local out = {}
  for _, q in ipairs(ids) do
    local j = N.turninAt[q]
    local t = j and j > i and N.steps[j]
    if t and t.type == "TURNIN" and N.ObjectivesDone(q) and N.HasPos(t) and not N:Dead(t, j) then
      local sec = self:DetourSec(here, t, t.map, target)
      if sec then out[#out + 1] = { q = q, t = t, sec = sec } end
    end
  end
  tsort(out, function(a, b) if a.sec ~= b.sec then return a.sec < b.sec end return a.q < b.q end)
  return out
end

-- The drop candidates: log quests not complete, not kept, not due soon, worth least per slot first (off the route
-- before on it, then by XP per second still to earn).
local function drops(N, i, ids, infos, soon, skip)
  local W, out = DR.Waste, {}
  if not (W and W.Eval) then return out end
  for _, q in ipairs(ids) do
    if q ~= skip and not soon[q] and not N.ObjectivesDone(q) and not (W.Kept and W:Kept(q)) then
      local ok, e = pcall(W.Eval, W, N, q, infos[q])
      if ok and type(e) == "table" and not e.exempt then
        local j = N.turninAt[q]
        e.onRoute = (j ~= nil and j >= i) or false
        out[#out + 1] = e
      elseif not ok then
        DR:Error("live log room", e)
      end
    end
  end
  tsort(out, function(a, b)
    if a.onRoute ~= b.onRoute then return not a.onRoute end
    if a.rate ~= b.rate then return a.rate < b.rate end
    return a.q < b.q
  end)
  return out
end

local function questName(N, q, t)
  local QL = C_QuestLog
  local n = (t and t.name) or (QL and QL.GetTitleForQuestID and DR.Plain(QL.GetTitleForQuestID(q))) or N.QuestName(q)
  return tostring(n or ("quest " .. tostring(q)))
end

local function handinWp(N, h, have, cap, take)
  local name = questName(N, h.q, h.t)
  return { map = h.t.map, x = h.t.x, y = h.t.y, prio = LOG.PRIO, kind = "room", key = "logroom:turnin:" .. h.q,
    title = "Make room: hand in " .. name, head = format("Hand in %s first", name),
    act = format("Quest log %d/%d: hand in %s, then take %s", have, cap, name, take) }
end

local function dropWp(N, e, map, px, py, have, cap, take)
  local W, r = DR.Waste, N.route or {}
  local xp = (W.QuestXPFor and W.QuestXPFor(N, e.q)) or e.xp
  local why = not e.onRoute and "not on your route"
    or (type(r.abandonWhy) == "table" and r.abandonWhy[e.q]) or "pays least for its slot"
  local what = xp and format("-%s XP, %s", N.FmtK(xp), why) or why
  local name = questName(N, e.q)
  return { map = map, x = px, y = py, atYou = true, prio = LOG.PRIO, kind = "room", key = "logroom:drop:" .. e.q,
    title = "Make room: abandon " .. name, head = format("Abandon %s (%s)", name, what),
    act = format("Quest log %d/%d: abandon %s in the quest log, then take %s", have, cap, name, take) }
end

-- The first quest step after i of a quest in the log (full log, nothing to hand in or drop): finish it first.
local function finishWp(N, i, have, cap, take)
  for j = i + 1, #N.steps do
    local t = N.steps[j]
    if t.q and (t.type == "COMPLETE" or t.type == "TURNIN") and N.InLog(t.q) and N.HasPos(t) and not N:Dead(t, j) then
      local name = questName(N, t.q, t)
      return { map = t.map, x = t.x, y = t.y, prio = LOG.PRIO, kind = "room", key = "logroom:finish:" .. t.q,
        title = "Make room: finish " .. name, head = format("Finish %s first", name),
        act = format("Quest log %d/%d: finish and hand in %s, then take %s", have, cap, name, take) }
    end
  end
  return nil
end

-- The make-room step for the current ACCEPT, nil when it isn't needed. Kept EVERY_SEC per log count, level and step
-- (a quest log update comes with every kill: Waste:Eval of 40 quests isn't run for each).
function Live:LogRoom(now, map, px, py)
  local N = DR.Nav
  if not (N and N.Current and N.LogCount and N.steps and map and px and py) then return nil end
  local s, i = N:Current()
  if not (type(s) == "table" and s.type == "ACCEPT" and s.q and i) or N.InLog(s.q) or N.TurnedIn(s.q) then
    self.logRoomC = nil
    return nil
  end
  local have, cap = N.LogCount()
  if not (have and cap) or have < cap - LOG.NEAR_SLOTS then return nil end
  local unseen = DR.PlanPool and DR.PlanPool.Shut.Unseen(s) or false -- #1577: a plan's quest not seen offered yet: nothing is dropped for it
  local G, c = DR.Gen, self.logRoomC
  if c and c.unseen == unseen and c.gl == G.level and c.i == i and c.have == have and c.s == s and now - c.t < LOG.EVERY_SEC
      and not (c.wp and self:Dismissed(c.wp)) then
    if c.wp and c.wp.atYou then c.wp.map, c.wp.x, c.wp.y = map, px, py end -- (a drop is done where you stand)
    return c.wp
  end
  local here = pt(map, px, py)
  local target = N.HasPos(s) and pt(s.map, s.x, s.y) or nil
  local infos, ids = DR.QuestLogInfos(), {}
  local byQ = {}
  for k = 1, infos.n do
    local info = infos[k]
    local q = info and not info.isHeader and not info.isHidden and tonumber(DR.Plain(info.questID))
    if q and q > 0 and q ~= s.q then ids[#ids + 1] = q; byQ[q] = info end
  end
  local take = questName(N, s.q, s)
  local hs = handins(self, N, i, ids, here, target)
  local wp
  local function first(list, mk)
    for _, x in ipairs(list) do
      local w = mk(x)
      if not self:Dismissed(w) then return w end
    end
    return nil
  end
  if have < cap then
    -- near full: only a hand-in close by
    local near = {}
    for _, h in ipairs(hs) do if h.sec <= LOG.NEAR_SEC then near[#near + 1] = h end end
    wp = first(near, function(h) return handinWp(N, h, have, cap, take) end)
  else
    local close = {}
    for _, h in ipairs(hs) do if h.sec <= LOG.HANDIN_SEC then close[#close + 1] = h end end
    wp = first(close, function(h) return handinWp(N, h, have, cap, take) end)
    if not wp and not unseen then
      local ds = drops(N, i, ids, byQ, soonSet(self, N, i, here, now), s.q)
      wp = first(ds, function(e) return dropWp(N, e, map, px, py, have, cap, take) end)
    end
    wp = wp or not unseen and first(hs, function(h) return handinWp(N, h, have, cap, take) end)
    if not wp and not unseen then
      local f = finishWp(N, i, have, cap, take)
      if f and not self:Dismissed(f) then wp = f end
    end
  end
  wp = wp or nil
  self.logRoomC = { unseen = unseen, gl = G.level, i = i, have = have, s = s, t = now, wp = wp }
  return wp
end
