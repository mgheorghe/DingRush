-- Travel network, the danger of a walk (#1504): a walk between two places of the graph that passes a camp above your
-- level pays the camp price of the router (ReplanGuard's campPrice): COST.CAMP_PULL fights with its top mob. Never a ban.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local TN = DR.TravelNet
local S = TN._
local K, cost, side = S.K, S.cost, S.side
local type, format = type, string.format

K.DANGER = 0 -- 1: a walk past a camp pays (TravelNet.DANGER); off: no gain measured, the gate plays no death on a walk

local function level()
  local O = S.over
  if O and O.level then return O.level end
  return (UnitLevel and tonumber(DR.Plain(UnitLevel("player")))) or 1
end
-- the camps by walk of your side (tools/travel_danger.py; in the data plugin only with --travel --danger): { [key] = { up to level, top mob, ... } },
-- an elite's level negative; nil when off, without the data or without the router's prices
local function camps()
  if K.DANGER ~= 1 then return nil end
  local P, C = DR.TRAVEL_PLUGIN, cost()
  local D = type(P) == "table" and type(P.danger) == "table" and P.danger[side()] or nil
  return D and C.Raw and C.RiskSec and D or nil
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

-- the top mob of the camp on the walk between nodes a and b at level lv: its level, elite; nil when none is above you
function TN.DangerTop(D, a, b, lv)
  local r = D[walkKey(a, b)] or NO_LIST
  for i = 1, #r, 2 do
    if lv <= r[i] then
      local top = r[i + 1]
      return top < 0 and -top or top, top < 0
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
  local mul = C.CAMP_SPEC and DR.SpecTraits.MyRiskMul() or 1
  return function(a, b)
    local top, elite = TN.DangerTop(D, a, b, lv)
    if not top then return 0 end
    local _, pd = C.Raw(lv, top, elite)
    return C.RiskSec(C.CAMP_PULL * (pd or 0) * mul, a, lv)
  end
end
