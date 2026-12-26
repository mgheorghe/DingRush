-- The task pool, part 4 (#1231): what an order costs in seconds (docs/ALGORITHM.md 4): the travel network's legs for this
-- character now (flight points, boats, ways), the Hearthstone's bind and cooldown, each task's own time, a run's wait and clear.
local _, DR = ...
local Nav, PC, Pool = DR.Nav, DR.PlanCode, DR.PlanPool
local Cost = {}
Pool.Cost = Cost

local format, tonumber, ipairs, pcall = string.format, tonumber, ipairs, pcall
local max = math.max
local hasPos = Nav._.hasPos

local K = {
  ON = 1,            -- 0: today's order alone (nearest stop first, then 2-opt and or-opt)
  SLICE_MS = 3,      -- ms of a frame the search takes at most
  LNS_MS = 40,       -- ms of CPU the repair takes at most, after the beam's Search.K.STAGE_MS
  LNS_TRIES = 200,   -- neighbourhoods tried at most
  LNS_STOPS = 5,     -- stops one try takes out at most
  LNS_WORSE = 0.02,  -- a try this share dearer than the line in work is still gone on from, falling to 0
  GAIN_SEC = 120,    -- a running order is replaced only by one that saves more than this (route/PlanPoolHold.lua) ...
  GAIN_SHARE = 0.1,  -- ... and more than this share of the time left
  MOVES = 1,         -- 0: no travel move goes in
  BINDS = 2,         -- binds put in one order at most
  BIND_GAIN = 120,   -- s a bind saves at least, its own time taken off
  FLY_GAIN = 120,    -- s a flight saves at least over the way on foot to be a step of its own
}
Pool.K = K

-- The seconds of doing route step or task x at its place: the plan bar's price (PC.Time.DoSec: a run by DR.Dungeon.Price
-- with its wait and risk), the router's own talk and hand-in seconds
function Cost.Work(x, level)
  local L = DR.Replan and DR.Replan.LIVE or {}
  if tonumber(x.sec) then return max(0, tonumber(x.sec)) end
  if x.type == "ACCEPT" then return tonumber(L.TALK_SEC) or 0 end
  if x.type == "TURNIN" then return tonumber(L.HANDIN_SEC) or 0 end
  local e = PC.RouteEntry(x)
  return e and PC.Time.DoSec(e, level or Nav.MyLevel()) or 0
end

-- The state an order starts from: { from, bind = the inn's spot with its name, hAt = s until the Hearthstone is ready, cd,
-- cast, spots, tc }. from nil: where you stand. One spot table a place, so legs are kept by the two places (tc[a][b]).
function Cost.State(from)
  local S = { spots = {}, tc = {}, hAt = 0 }
  if not from then
    local m, x, y = DR.Pos()
    if m and x and y then from = { map = m, x = x, y = y } end
  end
  S.from = Cost.Spot(S, from)
  local M = DR.Moves
  local ok, h = pcall(M.Hearth)
  if ok and h and h.bind and not M.Refused("move:hearth") then
    S.bind, S.bindName, S.hAt = Cost.Spot(S, h.bind), h.bind.name, h.cd
  end
  S.stone = ok and h ~= nil
  S.cd = tonumber(Nav.hearthDur) or 0
  if S.cd <= 0 then S.cd = M.C.HEARTH_CD end
  local TK = DR.TravelNet and DR.TravelNet.K or {} -- (the window's own two: what it takes is what is priced)
  S.cast, S.gain = TK.HEARTH_CAST or DR.Nodes.K.HEARTH_SEC, TK.HEARTH_GAIN or DR.Nodes.K.HEARTH_PEN
  return S
end

function Cost.Spot(S, p)
  if not (p and hasPos(p)) then return nil end
  local key = format("%s:%.1f:%.1f", p.map, p.x, p.y)
  local s = S.spots[key]
  if not s then s = { map = p.map, x = p.x, y = p.y, key = key }; S.spots[key] = s end
  return s
end

-- The seconds a -> b without the Hearthstone (S.pause runs before a leg not priced yet)
function Cost.Leg(S, a, b)
  if a == b or not (a and b) then return 0 end
  local row = S.tc[a]
  if not row then row = {}; S.tc[a] = row end
  local t = row[b]
  if not t then
    if S.pause then S.pause() end
    t = DR.Only.LegSec(a, b)
    row[b] = t
  end
  return t
end

-- Play line, a list of { at = spot or nil, w = seconds, bind = the name the Hearthstone is bound to there }, from state S.
-- The Hearthstone is used as the window does: when it is ready and beats the way by S.gain. each(k, leg, saved): the leg to
-- line[k]; saved: what the Hearthstone took off it, else nil. -> seconds
function Cost.Play(S, line, each)
  local leg, far = Cost.Leg, DR.Only.K.FAR_SEC
  local T, pos, bind, hAt = 0, S.from, S.bind, S.hAt
  for k = 1, #line do
    local el = line[k]
    local at = el.at
    if at then
      local t, saved = leg(S, pos, at), nil
      if bind and T >= hAt and t > S.cast + S.gain and t ~= far then -- (far: a leg nothing prices proves no gain)
        local h = S.cast + leg(S, bind, at)
        if h + S.gain < t then hAt, saved, t = T + S.cd, t - h, h end
      end
      if each then each(k, t, saved) end
      T, pos = T + t, at
    end
    T = T + el.w
    if el.bind and S.stone then bind = at or bind end
  end
  if S.exit then T = T + leg(S, pos, S.exit) end
  return T
end

-- The seconds of a list of tasks or route steps in that order, from a place (nil: where you are). For #1232 and #1240.
function Cost.Of(list, from, level)
  local S, line = Cost.State(from), {}
  for _, x in ipairs(list) do
    if not x.pcHint then
      line[#line + 1] = { at = Cost.Spot(S, x), w = Cost.Work(x, level), bind = x.type == "BIND" and (x.at or x.name) or nil }
    end
  end
  return Cost.Play(S, line)
end
