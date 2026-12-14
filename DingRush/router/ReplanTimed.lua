-- Replan, part (#328): a quest with a time limit. Its accept is offered only when the way from its giver to its hand-in
-- (through its objectives) fits the limit (QuestFlags.lua's, before the accept); in the order nothing comes between its
-- accept and its hand-in, and a quest whose timer runs has its steps first (ReplanBuild's pin, live/Timed.lua).
local _, DR = ...
local Replan = DR.Replan
local floor = math.floor
local format, tonumber, type, ipairs = string.format, tonumber, type, ipairs

local TQ = { K = { FIT_X = 1 } }
Replan.Timed = TQ

-- q's time limit in seconds (DR.Waits.TimeLimit), nil when it has none or the data part is not loaded.
function TQ.Limit(q)
  local W = DR.Waits
  return q and W and W.TimeLimit and W.TimeLimit(q) or nil
end

-- The quest whose timer runs now (live/Timed.lua), or nil.
function TQ.Running()
  local T = DR.Live and DR.Live.Timed
  return T and T.RunningQ and T.RunningQ() or nil
end

local function mmss(sec)
  sec = floor((tonumber(sec) or 0) + 0.5)
  return format("%d:%02d", floor(sec / 60), sec % 60)
end

-- Does candidate c (Replan detail(): c.g its giver, c.t its hand-in, c.spot its objectives' place) fit its limit? The
-- walk giver -> objectives -> hand-in times FIT_X (the objectives' own seconds are priced as any quest's). -> true, or
-- false and why
function TQ.Fits(c)
  local lim = type(c) == "table" and TQ.Limit(c.q)
  if not (lim and c.g and c.t) then return true end
  local tsec = Replan._.travelSec
  local walk = (c.spot and not c.done) and tsec(c.g, c.spot) + tsec(c.spot, c.t) or tsec(c.g, c.t)
  walk = walk * TQ.K.FIT_X
  if walk <= lim then return true end
  return false, format("timed: the walk to its hand-in is ~%s, it allows %s", mmss(walk), mmss(lim))
end

-- The order with each timed quest's steps right after its accept (its timer runs from there), and the running timer's
-- quest's steps first; a timed accept whose hand-in is not in the order goes, with its objectives. seq: the ordered items
-- ({q, rank 1 accept, 2 objective, 3 hand-in}). -> the new order (seq itself when nothing is timed)
function TQ.Together(seq)
  local run = TQ.Running()
  local want, turn, any = {}, {}, run ~= nil
  for _, it in ipairs(seq) do
    local q = it.q
    if q and it.rank == 1 and TQ.Limit(q) then want[q], any = true, true end
    if q and it.rank == 3 then turn[q] = true end
  end
  if not any then return seq end
  local out = {}
  if run then
    for _, it in ipairs(seq) do if it.q == run and it.rank then out[#out + 1] = it end end
  end
  for _, it in ipairs(seq) do
    local q = it.q
    if q and it.rank and (q == run or want[q]) then
      if q ~= run and it.rank == 1 and turn[q] then
        out[#out + 1] = it
        for _, o in ipairs(seq) do if o.q == q and (o.rank or 0) > 1 then out[#out + 1] = o end end
      end
    else
      out[#out + 1] = it
    end
  end
  return out
end
