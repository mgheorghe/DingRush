-- Travel network for an imagined state (#625): TN.LegSig / TN.LegSeconds price a leg for the plan search's states from
-- a signature (side, speeds, known flight masters, level) in place of the live character, cached per signature.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local TN = DR.TravelNet
local S = TN._
local pairs, ipairs, type, tostring, format, sort, concat = pairs, ipairs, type, tostring, string.format, table.sort, table.concat

-- SIGS: signatures kept (graph and price cache each; past it all are dropped), CACHE: prices kept per signature
TN.LegK = { SIGS = 8, CACHE = 4000 }
local LK = TN.LegK
TN.legStats = { calls = 0, hits = 0, misses = 0, none = 0, sigs = 0, builds = 0 }
local ents, nEnts = {}, 0

-- The signature of a state: side "A"/"H", mount (yd/s or nil), speedF (SpeedMod factor on foot), level, fmZones (the
-- set of zones whose flight masters are known, the search's st.fz; npcs: flight masters known by NPC ID) -> { key, side, mount, speedF, level, byName, ... }
function TN.LegSig(side, mount, speedF, level, fmZones, npcs)
  local D = DR.TRAVEL_DATA
  local byName, byTown, names = {}, {}, {}
  for _, f in ipairs(type(D) == "table" and D.fms or NO_LIST) do
    local name = f[6]
    if type(name) == "string" and (fmZones and fmZones[f[2]] or npcs and npcs[f[1]]) and not byName[name] then
      byName[name] = true
      byTown[name:match("^([^,]+)") or name] = true
      names[#names + 1] = name
    end
  end
  sort(names)
  local tk = TN.TrickSig and TN.TrickSig() ~= "" and tostring(level) or "" -- (a warp's death prices by level)
  local key = format("leg|%s|%s|%s|%s|%s", side, tostring(mount), tostring(speedF or 1), tk, concat(names, ";"))
  return { key = key, side = side, mount = mount, speedF = speedF or 1, level = level, byName = byName,
    byTown = byTown, n = #names }
end

-- Seconds from a to b ({map, x, y}) for sig, or nil when the network can't place a point or knows no way. The live
-- graph, caches and memo are swapped out for the signature's own while it prices, and back after.
function TN.LegSeconds(a, b, sig)
  local LS = TN.legStats
  LS.calls = LS.calls + 1
  if not (sig and S.hasPos(a) and S.hasPos(b)) then LS.none = LS.none + 1 return nil end
  local c, ws = S.viaWay(a, b, (S.cost().RUN or S.DEF.RUN) * sig.speedF) -- #1220: through a way's chain
  if c then
    if not c.from then return ws end
    local v = TN.LegSeconds(c.from, c.to, sig)
    return v and v + ws
  end
  local E = ents[sig.key]
  if E and E.fv ~= TN.flyVer then E = nil end
  if not E then
    if nEnts >= LK.SIGS then ents, nEnts = {}, 0 end
    E = { fv = TN.flyVer, cache = {}, n = 0, rc = {}, nr = 0 }
    if not ents[sig.key] then nEnts = nEnts + 1 end
    ents[sig.key] = E
    LS.sigs = LS.sigs + 1
  end
  local ck = S.cellKey(a, b)
  local v = E.cache[ck]
  if v ~= nil then LS.hits = LS.hits + 1 return v or nil end
  LS.misses = LS.misses + 1
  local G0, c0, n0, r0, nr0, o0 = S.G, S.cache, S.nCache, S.rcache, S.nR, S.over
  local b0 = TN.stats.builds
  S.over, S.G, S.cache, S.nCache, S.rcache, S.nR = sig, E.g, E.cache, E.n, E.rc, E.nr
  local ok, sec = pcall(S.solve, a, b)
  E.g, E.cache, E.rc, E.nr = S.G, S.cache, S.rcache, S.nR
  if TN.stats.builds ~= b0 then LS.builds = LS.builds + 1 end
  S.over, S.G, S.cache, S.nCache, S.rcache, S.nR = o0, G0, c0, n0, r0, nr0
  if not ok then error(sec, 0) end
  if E.n >= LK.CACHE then E.cache, E.n = {}, 0 end
  E.cache[ck] = sec or false
  E.n = E.n + 1
  return sec
end

-- drop every signature's graph and prices (TN.Reset does too)
function TN.LegReset()
  ents, nEnts = {}, 0
  for k in pairs(TN.legStats) do TN.legStats[k] = 0 end
end
local reset0 = TN.Reset
function TN.Reset(...)
  TN.LegReset()
  return reset0(...)
end
