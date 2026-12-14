-- PlanSearch's leg on the travel network (#625): PS.NetLeg prices a leg of an imagined state by TN.LegSeconds, keyed
-- by the state's signature (side, mount tier, speed factor, known flight masters), made again only when one moved.
local _, DR = ...
local PS = DR.PlanSearch
local pairs, type, setmetatable = pairs, type, setmetatable

-- net: price legs on the travel network (false: the straight line x PlanSearch.path, as before #625)
PS.LegK = { net = false }
PS.legStats = { net = 0, line = 0, sigs = 0 }

-- a search point { inst, wx, wy, map, x, y } -> the network's { map, x, y } (nil: no map position, the line prices it)
local MP = setmetatable({}, { __mode = "k" })
local function mapPt(p)
  if type(p) ~= "table" then return nil end
  local m = MP[p]
  if m == nil then
    m = p[4] and p[5] and p[6] and { map = p[4], x = p[5], y = p[6] } or false
    MP[p] = m
  end
  return m or nil
end
PS.MapPt = mapPt

-- the state's signature: kept on the state (copies carry it) while its speed band and its count of known zones stay
-- (st.fz only grows: the same count is the same set)
local function sigOf(P, st)
  local K, SM, TN = PS.K, DR.SpeedMod, DR.TravelNet
  local mounted = st.L >= K.mountLevel
  local f = mounted and 1 or (SM and SM.Factor({ class = P.class, race = P.race }, st.L) or 1)
  local band = (mounted and "m" or "f") .. f
  local n = 0
  for _ in pairs(st.fz) do n = n + 1 end
  if st._ns and st._nsB == band and st._nsN == n then return st._ns end
  local sg = TN.LegSig(P.side or "A", mounted and K.run * K.mountF or nil, f, st.L, st.fz)
  st._ns, st._nsB, st._nsN = sg, band, n
  PS.legStats.sigs = PS.legStats.sigs + 1
  return sg
end
PS.LegSigOf = sigOf

-- seconds a -> b on the network for state st, or nil (off, or a point the network can't place: the line's fallback)
function PS.NetLeg(P, st, a, b)
  local TN = DR.TravelNet
  if not (PS.LegK.net or P.net) or not (TN and TN.LegSeconds) then return nil end
  local LS = PS.legStats
  local ma, mb = mapPt(a), mapPt(b)
  local sec = ma and mb and TN.LegSeconds(ma, mb, sigOf(P, st)) or nil
  if sec then LS.net = LS.net + 1 else LS.line = LS.line + 1 end
  return sec
end

-- #598: on foot x the spec's speed at level L (DR.SpeedMod: Ghost Wolf, Cheetah, Travel Form; 1 without it); camp:
-- walking in a camp (in combat and hit: no Travel Form, a daze ends Cheetah)
local floor = math.floor
local FOOT, CAMP = {}, { combat = true, hit = true }
local function footF(cls, tree, L, camp)
  local SM = DR.SpeedMod
  if not (SM and SM.Factor and cls) then return 1 end
  local key = tostring(cls) .. ":" .. tostring(tree) .. ":" .. floor(L) .. (camp and "c" or "")
  local f = FOOT[key]
  if not f then
    f = SM.Factor({ class = cls, spec = tree }, floor(L), camp and CAMP or nil)
    FOOT[key] = f
  end
  return f
end
PS.FootF = footF
