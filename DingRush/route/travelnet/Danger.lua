-- Travel network, the danger of a walk (#1504): a walk between two places of the graph that passes a camp K.DANGER_GAP
-- levels or more above you pays COST.CAMP_PULL fights you don't win. Never a ban. TN.RedWalk: the step's advice.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local TN = DR.TravelNet
local S = TN._
local K, cost, side = S.K, S.cost, S.side
local type, format = type, string.format

K.DANGER = 1 -- a walk past a camp pays (TravelNet.DANGER); 0: off. The owner's choice (31 Dec): the gate plays no death on a walk
K.DANGER_GAP = 10 -- levels above you: from here the client shows a skull in place of a mob's level

local function level()
  local O = S.over
  if O and O.level then return O.level end
  return (UnitLevel and tonumber(DR.Plain(UnitLevel("player")))) or 1
end
-- the camps by walk of your side (tools/travel_danger.py; in the data plugin only with --travel --danger): { [key] = { up to level, top mob, ... } },
-- an elite's level negative, and .zones (TN.RedZone); nil when off, without the data or without the router's prices
local function camps()
  if K.DANGER ~= 1 then return nil end
  local P, C = DR.TRAVEL_PLUGIN, cost()
  local D = type(P) == "table" and type(P.danger) == "table" and P.danger[side()] or nil
  return D and C.PD_MAX and C.RiskSec and D or nil
end
-- is uiMap m a zone whose mobs (the middle one) are K.DANGER_GAP levels or more above you?
function TN.RedZone(m)
  local P = camps() and DR.TRAVEL_PLUGIN.danger.zones
  local z = type(P) == "table" and P[side()] or NO_LIST
  return z[m] ~= nil and z[m] >= level() + K.DANGER_GAP
end
-- the walk a way starts with (its legs up to the first ride): the red zone's uiMap it walks in, true when it only passes
-- a red camp, nil when neither. Before the legs lose their danger (TN.Way).
function TN.RedWalk(legs)
  if not camps() then return nil end
  local hit
  for _, l in ipairs(legs) do
    if l.mode ~= "walk" then break end
    if TN.RedZone(l.from.map) then return l.from.map end
    for _, v in ipairs(l.via or NO_LIST) do if TN.RedZone(v.map) then return v.map end end
    if TN.RedZone(l.to.map) then return l.to.map end
    hit = hit or (l.danger or 0) > 0 or nil
  end
  return hit
end

-- a graph node's part of a walk's key, and the key of the walk between two nodes, the same both ways
function TN.DangerNode(n)
  local k = n.dk
  if not k then k = format("%d:%.2f:%.2f", n.map, n.x, n.y); n.dk = k end
  return k
end
local function walkKey(a, b)
  a, b = TN.DangerNode(a), TN.DangerNode(b)
  if b < a then a, b = b, a end
  return a .. ">" .. b
end
TN.DangerKey = walkKey

-- what the price depends on, for the graph's signature; "" when nothing is priced (the string made again only when it
-- moves: every query asks for it)
local lastL, lastF, lastSig
function TN.DangerSig()
  if not camps() then return "" end
  local C, l = cost(), level()
  local f = C.DeathF and C.DeathF() or 1
  if l ~= lastL or f ~= lastF then lastL, lastF, lastSig = l, f, format("d%d:%.2f", l, f) end
  return lastSig
end

-- the top mob of the camp on the walk between nodes a and b at level lv: its level, elite; nil when none is that far above
function TN.DangerTop(D, a, b, lv)
  local r = D[walkKey(a, b)] or NO_LIST
  for i = 1, #r, 2 do
    if lv <= r[i] then
      local top = r[i + 1]
      local hi = top < 0 and -top or top
      if hi < lv + K.DANGER_GAP then return nil end -- (a table built for a smaller gap)
      return hi, top < 0
    end
  end
  return nil
end

-- the part of TN.Seconds(a, b) that is danger, not walking: what a clock (the played worlds of the gate) must not charge
function TN.DangerIn(a, b)
  if K.DANGER ~= 1 then return 0 end
  local p = TN.Path(a, b)
  return p and p.danger or 0
end

-- the danger of the graph under construction: seconds of the walk between two nodes; nil when nothing is priced
function TN.DangerOf()
  local D = camps()
  if not D then return nil end
  local C, lv = cost(), level()
  -- PD_MAX, not C.Raw: the kill model stops counting 6 levels up; its own PD_UP a level reaches the ceiling by 10 for every class
  local risk = C.CAMP_PULL * C.PD_MAX * (C.CAMP_SPEC and DR.SpecTraits.MyRiskMul() or 1)
  return function(a, b)
    return TN.DangerTop(D, a, b, lv) and C.RiskSec(risk, a, lv) or 0
  end
end
