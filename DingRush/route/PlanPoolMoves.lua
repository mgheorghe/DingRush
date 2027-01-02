-- The task pool, part 6 (#1231): the travel moves of an order: a bind, a Hearthstone or a flight goes in as a step of its
-- own when it pays, with its minutes. Found by the search's job for the order in hand; saved as hand.moves = { move, ... },
-- move = { t, before = the key of the goal after it, prev = the key before that, save = s, ... }. docs/PLANPOOL.md.
local _, DR = ...
local Nav, Pool = DR.Nav, DR.PlanPool
local Cost, K = Pool.Cost, Pool.K
local Mv = {}
Pool.Moves = Mv

local format, type, tostring, ipairs, pcall = string.format, type, tostring, ipairs, pcall
local insert, max, min, floor = table.insert, math.max, math.min, math.floor
local hasPos, flag = Nav._.hasPos, Nav._.flag
local TYPE = { bind = "BIND", hearth = "HEARTH", fly = "FLY" }
local NONE = {}

local function minutes(sec) return format("%d min", max(1, floor(sec / 60 + 0.5))) end
local function refused(S, m)
  local no = type(S.st) == "table" and S.st.noMove
  return type(no) == "table" and no[m.key .. ">" .. m.before] or DR.Moves.Refused(m.key)
end

-- The inn of p's map nearest p that serves your side (Moves.InnOn's table has Alliance inns), or nil
local function innAt(p)
  local inn = DR.Moves.InnOn(p.map, p)
  local db = _G.NpcDB
  local ok, fr = pcall(function() return inn and inn.npc and db and db.Get(inn.npc, "friendlyToFaction") end)
  if not (inn and ok and type(fr) == "string") then return nil end -- (unknown: no advice)
  return fr:find(UnitFactionGroup("player") == "Horde" and "H" or "A", 1, true) and inn or nil
end
-- The same of a spot of S, looked up once a search
local function innBy(S, p)
  local t = S.inns or {}
  S.inns = t
  if t[p] == nil then t[p] = innAt(p) or false end
  return t[p] or nil
end
local function apart(a, b, yd) return not (a and b and a.map == b.map) or (Nav.PointDistance(a, b) or 1e9) > yd end

-- A bind at inn as an element of a line, or nil: you are bound there, or passed it in front of goal before
local function bindAt(S, inn, before)
  local el = { at = Cost.Spot(S, inn), w = DR.Moves.C.BIND_SEC, bind = inn.name or tostring(inn.npc), inn = inn, pre = NONE }
  el.move = { t = "bind", key = "move:bind:" .. tostring(inn.npc), before = before }
  return el.at and not refused(S, el.move) and apart(S.bind, inn, DR.Moves.C.BIND_YD) and el or nil
end
local function withAt(line, k, el)
  local new = {}
  for j, x in ipairs(line) do
    if j == k then new[#new + 1] = el end
    new[#new + 1] = x
  end
  return new
end

-- One more bind in line (sec) that saves BIND_GAIN or more on the Hearthstone after it -> the line with it, sec, or nil
local function bindIn(S, line, sec)
  local best, bs, at
  local tried = {}
  for k = 1, #line do
    local a, b = line[k - 1] and line[k - 1].at or S.from, line[k].at
    local gap = k == 1 or apart(a, b, DR.Search.K.STOP_YD) -- (a stop is not left for the inn before it is done)
    local bound = line[k].inn or line[k - 1] and line[k - 1].inn
    for _, p in ipairs(gap and not bound and { b, a } or NONE) do -- (never a bind next to a bind)
      local inn = p and innBy(S, p)
      local id = inn and tostring(inn.npc) .. ":" .. k
      if id and not tried[id] then
        tried[id] = true
        local el = bindAt(S, inn, line[k].key)
        if el then
          local new = withAt(line, k, el)
          local s = Cost.Play(S, new)
          if sec - s >= K.BIND_GAIN and (not bs or s < bs) then best, bs, at = new, s, el end
        end
        if S.step then S.step() end
      end
    end
  end
  if best then at.move.save = sec - bs end
  return best, bs
end

-- #1417: line with one bind in it at each inn near its stops, where it plays fastest, also when it does not pay yet: what
-- the search orders anew round the bind. The fastest BIND_INNS of them -> { { line, sec }, ... }
function Mv.Tries(S, line)
  local out, seen = {}, {}
  if K.BIND_INNS <= 0 then return out end
  for _, v in ipairs(line) do
    local inn = innBy(S, v.at)
    if inn and not seen[inn.npc] then
      seen[inn.npc] = true
      local best, bs
      for k = 1, #line do
        local el = not (k > 1 and line[k - 1].at == line[k].at) and bindAt(S, inn, line[k].key)
        if el then
          local new = withAt(line, k, el)
          local s = Cost.Play(S, new)
          if not bs or s < bs then best, bs = new, s end
          if S.step then S.step() end
        end
      end
      if best then out[#out + 1] = { line = best, sec = bs, n = #out } end
    end
  end
  table.sort(out, function(a, b) if a.sec ~= b.sec then return a.sec < b.sec end return a.n < b.n end)
  for k = #out, K.BIND_INNS + 1, -1 do out[k] = nil end
  return out
end

-- A flight that is the first ride of the way a -> b and beats the way on foot by FLY_GAIN -> its move, or nil
local function flight(a, b)
  local T = DR.TravelNet
  if not (a and T and T.Way) then return nil end
  local ok, w = pcall(T.Way, a, b, true)
  local r = ok and type(w) == "table" and w.ride
  if not (r and r.mode == "flight" and r.from and r.to) then return nil end
  local okF, f = pcall(T.Way, a, b, "all")
  if not (okF and type(f) == "table" and f.sec - w.sec >= K.FLY_GAIN) then return nil end
  return { t = "fly", key = "move:fly:" .. tostring(r.name), save = f.sec - w.sec, name = r.name, npc = r.npc,
    map = r.from.map, x = r.from.x, y = r.from.y, dest = { map = r.to.map, x = r.to.x, y = r.to.y } }
end

---------------------------------------------------------------- #1525: does a move still pay from where you stand
-- The s move m in front of goal (its place) saves from here now; nil: nothing prices it, or this is no moment to ask
local function worth(m, here, goal)
  local T, leg, far = DR.TravelNet, DR.Only.LegSec, DR.Only.K.FAR_SEC
  if not (here and goal and hasPos(goal)) or flag(UnitOnTaxi) or T and T.Waits and T.Waits() then return nil end
  local way = leg(here, goal)
  if way == far then return nil end
  if m.t == "hearth" then
    local h = DR.Moves.Hearth()
    local on = h and h.bind and leg(h.bind, goal) or far
    return on ~= far and way - (Cost.State(here).cast + on) or nil
  end
  if not hasPos(m) then return nil end
  local f = m.t == "fly" and flight(here, goal)
  if f and f.key == m.key and f.npc == m.npc then return f.save end
  local out, on = leg(here, m), leg(m, goal)
  if out == far or on == far then return nil end
  local more = out + on - way -- (what going by m adds to the way)
  if m.t == "bind" then return m.cost and m.save + m.cost - more - DR.Moves.C.BIND_SEC or nil end
  local ok, foot = pcall(T.Way, here, goal, "all")
  return min(K.FLY_GAIN - more, ok and type(foot) == "table" and foot.sec - out - on or K.FLY_GAIN)
end
-- Less than MOVE_KEEP of what it had to save to go in: the move is stale. The share keeps it from coming and going
local function stale(m, here, goal)
  local w = worth(m, here, goal)
  local need = m.t == "hearth" and Cost.State(here).gain or m.t == "bind" and K.BIND_GAIN or K.FLY_GAIN
  return w ~= nil and w < need * K.MOVE_KEEP, w
end
-- A stale move is out of the order (gone); only a new search puts one in again
local function drop(key, before)
  local st = Pool.State()
  local moves = type(st) == "table" and type(st.hand) == "table" and st.hand.moves or NONE
  for _, m in ipairs(moves) do if m.key == key and m.before == before then m.gone = true end end
end

-- line (sec) with the binds that pay in it, sec
local function binds(S, line, sec)
  for _ = 1, S.stone and K.BINDS or 0 do
    local new, s = bindIn(S, line, sec)
    if not new then break end
    line, sec = new, s
  end
  return line, sec
end
Mv.Binds = binds
-- Can a bind of ours go in
function Mv.Pays(S) return K.MOVES ~= 0 and S.stone and not S.own and K.BINDS > 0 end

-- The moves of line, in order. own: the code has its own bind or Hearthstone lines, so no bind of ours
function Mv.Find(S, line, own)
  if K.MOVES == 0 then return {} end
  local play = own and line or binds(S, line, Cost.Play(S, line))
  local out, prev, last = {}, S.from, nil
  local function put(m, el)
    m.before, m.prev = el.key, last
    if not refused(S, m) then out[#out + 1] = m end
  end
  local name = S.bindName
  local legs = {}
  Cost.Play(S, play, function(k, _, saved) legs[k] = saved or false end)
  for k, el in ipairs(play) do
    if el.inn then
      local m, inn, nx = el.move, el.inn, play[k + 1]
      m.npc, m.name, m.map, m.x, m.y = inn.npc, inn.name, inn.map, inn.x, inn.y
      m.cost = prev and Cost.Leg(S, prev, el.at) + el.w + Cost.Leg(S, el.at, nx.at) - Cost.Leg(S, prev, nx.at) or nil
      put(m, nx)
      name = inn.name
    else
      if legs[k] then put({ t = "hearth", key = "move:hearth", save = legs[k], name = name }, el)
      else
        local m = flight(prev, el.at)
        if m then put(m, el) end
        if S.step then S.step() end
      end
      last = el.key
      if el.bind then name = el.bind end
    end
    prev = el.at or prev
  end
  return out
end

local function inZone(map)
  local i = map and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map)
  return i and i.name and "the inn in " .. i.name or "the inn"
end

local function step(m)
  local s = { type = TYPE[m.t], pcHint = "travel", mkey = m.key, before = m.before, npc = m.npc, map = m.map, x = m.x, y = m.y,
    save = m.save, cost = m.cost, lpOnly = true }
  local min = minutes(m.save)
  if m.t == "bind" then
    s.at, s.line = m.name, format("Bind at %s: saves %s on the way back.", m.name or inZone(m.map), min)
  elseif m.t == "hearth" then
    s.to, s.line = m.name, format("Hearthstone to %s: saves %s.", tostring(m.name or "your inn"), min)
  else s.to, s.dest, s.line = m.name, m.dest, format("Fly to %s: saves %s over the way on foot.", tostring(m.name), min) end
  s.note = s.line
  return s
end

-- The move steps for list (goals in route order, each with key): { [key] = { step, ... } }. A move goes in only while the
-- goal before it is still that one, or done by now; in front of the first goal only when it pays from here (#1525), the
-- Hearthstone only when it is ready
function Mv.Steps(S, list)
  local h, out, at = type(S.st) == "table" and S.st.hand, {}, {}
  for i, n in ipairs(list) do at[n.key] = i end
  for _, m in ipairs(type(h) == "table" and h.moves or NONE) do
    local i = at[m.before]
    local prev = i and i > 1 and list[i - 1].key or nil
    local ok = i and (prev == m.prev or (prev == nil and not at[m.prev or ""]))
    if ok and m.t == "hearth" and i == 1 and S.hAt > 0 then ok = false end
    if ok and m.t == "bind" and not apart(S.bind, m, DR.Moves.C.BIND_YD) then ok = false end
    if ok and i == 1 and stale(m, S.from, list[1].at) then m.gone = true end
    if ok and not m.gone and not refused(S, m) then
      local t = out[m.before] or {}
      out[m.before] = t
      t[#t + 1] = step(m)
    end
  end
  return out
end

-- The moves in front of goal d whose own travel hints are lead: none of a kind the code has there itself
function Mv.Before(d, lead)
  local out = {}
  for _, s in ipairs(Mv.now and Mv.now[Pool.Search.Key(d)] or NONE) do
    local own = false
    for _, h in ipairs(lead or NONE) do own = own or h.type == s.type end
    if not own then out[#out + 1] = s end
  end
  return out
end

-- The moves you passed with Next stay out for that goal
function Mv.Fold(st)
  local n = DingRushLog.nav
  for _, j in ipairs(type(n) == "table" and type(n.skipped) == "table" and n.skipped or NONE) do
    local s = Nav.steps[j]
    if s and s.mkey and s.before then
      st.noMove = type(st.noMove) == "table" and st.noMove or {}
      st.noMove[s.mkey .. ">" .. s.before] = true
    end
  end
end

-- The same moves? (their minutes may differ; one that is gone makes the route out of date, as the one you used did)
function Mv.Sig(moves)
  local t = {}
  for _, m in ipairs(moves or NONE) do insert(t, m.key .. ">" .. m.before .. (m.gone and "-" or "")) end
  return table.concat(t, "|")
end

local KIND = { BIND = "bind", HEARTH = "hearth", FLY = "fly" }
local function moveOf(s)
  return { t = KIND[s.type], key = s.mkey, npc = s.npc, map = s.map, x = s.x, y = s.y, save = s.save or 0, cost = s.cost }
end
-- stale() for step s, asked once a second at most -> is it, the s it saves now (nil: not known)
local asked = {}
local function staleNow(s)
  local t, m = GetTime(), DR.Pos()
  if asked.s == s and asked.map == m and t - asked.t < 1 then return asked.late, asked.w end
  local n, goal, late, w = DingRushLog.nav, nil, false, nil
  for j = type(n) == "table" and tonumber(n.step) or 1, #Nav.steps do
    local g = Nav.steps[j]
    if not g.pcHint then goal = Pool.Search.Key(g) == s.before and g or nil break end
  end
  if goal then late, w = stale(moveOf(s), Cost.State().from, goal) end
  asked = { s = s, map = m, t = t, late = late, w = w }
  return late, w
end

-- NOW is a move that is passed: it no longer saves what it must from where you stand (#1525); a Hearthstone whose wait costs
-- more than it saves (you were faster, or used it), or that lands elsewhere by now (the bind before it was passed)
function Mv.Late(s)
  if not s.mkey or s.pcHint == nil then return false end
  local late, w = false, nil
  if s.before then late, w = staleNow(s) end
  if late then drop(s.mkey, s.before) return true end
  if s.mkey ~= "move:hearth" then return false end
  local h = DR.Moves.Hearth()
  local at = h and h.bind and h.bind.name
  return h == nil or h.cd > (w or s.save or 0) or (s.to and at and tostring(at):lower() ~= tostring(s.to):lower()) or false
end
