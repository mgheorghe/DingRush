-- Travel network replay (#611): recorded legs { kind, a, b, sec, min, max } against TravelNet.Seconds, per leg kind;
-- a leg passes within K.TOL_SEC of the computed seconds, a wait (min/max) when its seconds fall inside the window.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local TN = DR.TravelNet
local abs, type, tonumber, ipairs = math.abs, type, tonumber, ipairs

local K = { TOL_SEC = 1 } -- s a leg may differ from the network's seconds
TN.ReplayK = K

-- the recorder's "fl" row [kind, t, kind, from, to, secs, map, x, y] and "wt" row [kind, t, q, secs, map, x, y, npc] as
-- legs: a flight/boat row holds only where it ended, so it is a leg only when the row's own start ({map,x,y}, 10-12) is there.
function TN.LegsFromRecords(recs)
  local legs = {}
  for _, r in ipairs(type(recs) == "table" and recs or NO_LIST) do
    if type(r) == "table" and r[1] == "fl" and tonumber(r[6]) and tonumber(r[10]) then
      local kind = r[3] == "taxi" and "flight" or r[3]
      legs[#legs + 1] = { kind = kind, sec = tonumber(r[6]),
        a = { map = r[10], x = r[11], y = r[12] }, b = { map = r[7], x = r[8], y = r[9] } }
    end
  end
  return legs
end

-- compare(legs, seconds) -> { byKind = { kind = { n, bad, worst } }, bad = { leg, ... }, n, skipped }; seconds defaults
-- to TravelNet.Seconds. A leg with a min/max window passes inside it; the others within K.TOL_SEC of the computed seconds.
function TN.Replay(legs, seconds)
  seconds = seconds or TN.Seconds
  local out = { byKind = {}, bad = {}, n = 0, skipped = 0 }
  for _, l in ipairs(legs or NO_LIST) do
    local k = l.kind or "foot"
    local s = out.byKind[k] or { n = 0, bad = 0, worst = 0 }
    out.byKind[k] = s
    local calc = l.a and l.b and seconds(l.a, l.b)
    if l.min or l.max then
      s.n, out.n = s.n + 1, out.n + 1
      local m = tonumber(l.sec) or 0
      if m < (l.min or 0) or m > (l.max or math.huge) then s.bad = s.bad + 1; out.bad[#out.bad + 1] = l end
    elseif calc and tonumber(l.sec) then
      local d = abs(calc - l.sec)
      s.n, out.n = s.n + 1, out.n + 1
      if d > s.worst then s.worst = d end
      if d > K.TOL_SEC then s.bad = s.bad + 1; out.bad[#out.bad + 1] = l; l.calc = calc end
    else
      out.skipped = out.skipped + 1
    end
  end
  out.ok = #out.bad == 0
  return out
end
