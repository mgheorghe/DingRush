-- DingRush: learned group content (#138). Per quest, the deaths on it and the active seconds spent on it (fighting
-- or moving at its step; waiting, dead, in town and AFK are not on the clock), kept account-wide in
-- DingRushDB.groupLearn. Waits.Verdict says when that makes the quest group content; Waits.GroupNeed prices it so.
local _, DR = ...
local Waits = DR.Waits
local tonumber, type, pairs, time = tonumber, type, pairs, time

local Learn = { sess = {}, MAX = 200 }
DR.WaitsLearn = Learn

local function store()
  local db = DingRushDB
  if type(db) ~= "table" then return nil end
  -- groupLearnV 2: no record counts a death to mobs DEATH_GAP+ up; a store without the mark starts empty
  if type(db.groupLearn) ~= "table" or db.groupLearnV ~= 2 then db.groupLearn, db.groupLearnV = {}, 2 end
  return db.groupLearn
end

-- Keeps at most MAX records: the oldest not-yet-learned ones go first.
local function trim(t)
  local n, old, oldq = 0, nil, nil
  for q, r in pairs(t) do
    n = n + 1
    if not r.g and (not old or (r.t or 0) < old) then old, oldq = r.t or 0, q end
  end
  if n > Learn.MAX and oldq then t[oldq] = nil end
end

local function judge(r)
  if not r.g and Waits.Verdict(r) then r.g = true end
end

-- dt active seconds on quest q's step (the recorder's tick, fight or travel class only).
function Learn.Active(q, dt)
  q = tonumber(q)
  if not q or not dt then return end
  local t = store()
  local r = t and t[q]
  if r then
    r.s, r.t = r.s + dt, time()
    judge(r)
  else
    Learn.sess[q] = (Learn.sess[q] or 0) + dt
  end
end

-- A death on quest q's step; gap = the killer's level over yours. A death to mobs DEATH_GAP+ up is not counted: #173
-- holds that quest until the gap closes.
function Learn.Died(q, gap)
  q = tonumber(q)
  local t = store()
  if not (q and t) then return end
  local C = DR.Replan and DR.Replan._ and DR.Replan._.COST
  if tonumber(gap) and gap >= ((C and C.DEATH_GAP) or 2) then return end
  local r = t[q]
  if not r then
    r = { d = 0, s = Learn.sess[q] or 0 }
    t[q] = r
    trim(t)
  end
  r.d, r.t = r.d + 1, time()
  judge(r)
end

-- The party q needs from what happened to you, else from the run logs' verdict: need, words. nil for neither.
function Learn.Need(q)
  q = tonumber(q)
  if not q then return nil end
  local t = store()
  local r = t and t[q]
  if r then
    local need, why = Waits.Verdict(r)
    if need or r.g then return need or 2, why or "learned group quest" end
  end
  local m = Waits.Mined("group", q)
  m = tonumber(m)
  if m and m >= 2 then return m, "group quest in the run logs" end
  return nil
end
