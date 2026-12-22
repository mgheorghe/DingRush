-- Replan, part (#295): what a death costs you: your learned death factor (your solo deaths over the deaths the model
-- expected, Plan.K.deathLearn) and a death priced by the way back from the graveyard that serves its place
-- (Plan.K.deathPlace). Both switches off: every price is the flat one; the counts and graveyards are learned anyway.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Replan = DR.Replan
local Router = DR.Router
local floor, min, max = math.floor, math.min, math.max
local type, ipairs, tonumber = type, ipairs, tonumber
local COST = Replan._.COST

-- DingRushLog.liveDeath {e, d}: the model's expected deaths of your solo kills and your solo deaths to a mob. The
-- 4 Dec priest died 14 times in 145 solo fights where the model expected 0.18.
local function deathStore()
  if type(DingRushLog) ~= "table" then return nil end
  local st = DingRushLog.liveDeath
  if type(st) ~= "table" then st = { e = 0, d = 0 }; DingRushLog.liveDeath = st end
  return st
end
local function learnOn()
  local Pl = DR.Plan
  return Pl and Pl.K and Pl.K.deathLearn
end

-- The factor (d + DEATH_PRIOR) / (e + DEATH_PRIOR) in DEATH_F_LO..DEATH_F_HI, learned whatever the switch.
function COST.DeathFLearned()
  local st = type(DingRushLog) == "table" and DingRushLog.liveDeath
  if type(st) ~= "table" then return 1 end
  local a = COST.DEATH_PRIOR
  local f = ((tonumber(st.d) or 0) + a) / ((tonumber(st.e) or 0) + a)
  return max(COST.DEATH_F_LO, min(COST.DEATH_F_HI, f))
end
-- The factor the prices use: the learned one with Plan.K.deathLearn, else 1. Never a gate's (G3, G7 stay the model's).
function COST.DeathF()
  if not learnOn() then return 1 end
  return COST.DeathFLearned()
end

-- A solo fight's kills {ml, elite} at your level: the model's p(death) of each is added to e.
function COST.NoteRisk(mobs, level)
  local st = deathStore()
  if not st then return end
  level = level or DR.Nav.MyLevel()
  for _, m in ipairs(mobs or NO_LIST) do
    if m.ml and m.ml > 0 then
      local _, pd = COST.Raw(level, m.ml, m.elite)
      st.e = (tonumber(st.e) or 0) + (pd or 0)
    end
  end
end

-- A death to a mob of level ml (a recent hostile NPC; nil: a fall, drowning or not known, not counted, as NoteRisk
-- counts only mob fights): solo and outside an instance, d + 1 and the lost fight's p(death) on e. -> counted
local diedAt
function COST.NoteDeath(ml, elite, level)
  ml = tonumber(ml)
  local sit = DR.Situation()
  if not ml or ml <= 0 or sit.party or sit.instance then return false end
  local st = deathStore()
  if not st then return false end
  local now = GetTime()
  if diedAt and now - diedAt < COST.DEATH_ONCE then return false end
  diedAt = now
  st.d = (tonumber(st.d) or 0) + 1
  COST.NoteRisk({ { ml = ml, elite = elite } }, level)
  return true
end
-- A level gained: the counts keep DEATH_DECAY of their weight (your power changed).
function COST.DeathStale()
  local st = type(DingRushLog) == "table" and DingRushLog.liveDeath
  if type(st) ~= "table" then return end
  st.e, st.d = (tonumber(st.e) or 0) * COST.DEATH_DECAY, (tonumber(st.d) or 0) * COST.DEATH_DECAY
end

-- The way back from graveyard gy to p at `level`: the cheaper of the corpse run (ghost speed) and the spirit healer
-- (alive, the sickness that walk does not cover, the repair), straight yards x the path factor: no road search here,
-- it may run inside a pcall where a road A* could not yield (Lua 5.1).
local function backSec(gy, p, level)
  local D = DR.Death
  local d = D.Yards(gy, p)
  if not d then return nil end
  local path, run = Router:Model("pathFactor"), Router:Model("runSpeed")
  local corpse = d * path / D.GhostSpeed() + D.K.CORPSE_SEC
  local after = d * path / run
  local healer = D.K.HEALER_SEC + after + max(0, D.SickSec(level) - after)
    + D.RepairCopper(level) / DR.Plan.CopperPerSec(level, "buys")
  return min(corpse, healer)
end

-- The memo, by value (map, x, y to a tenth, level), so it outlives the plan's tables; dropped when a graveyard is
-- learned (COST.DeathMemoReset, Death:LearnGraveyard) or past DEATH_MEMO_N places.
local memo, memoN = {}, 0
function COST.DeathMemoReset() memo, memoN = {}, 0 end
local function memoKey(p, level)
  local m, x, y = tonumber(p.map), tonumber(p.x), tonumber(p.y)
  if not (m and x and y) then return nil end
  return ((floor(m) * 1001 + floor(x * 10 + 0.5)) * 1001 + floor(y * 10 + 0.5)) * 64 + (floor(level or 0) % 64)
end

-- A death at place p with Plan.K.deathPlace: the way back from the graveyard that serves p (learned: Death's
-- ServedGraveyard, else Moves.Graveyard) plus DEATH_REST; the flat COST.DeathSec off, or with no graveyard known.
function COST.DeathSecAt(p, level)
  local Pl, D = DR.Plan, DR.Death
  if not (type(p) == "table" and p.map and Pl and Pl.K and Pl.K.deathPlace and D and D.Yards) then
    return COST.DeathSec()
  end
  local key = memoKey(p, level)
  local v = key and memo[key]
  if v then return v end
  local gy = D.ServedGraveyard and D:ServedGraveyard(p, COST.DEATH_SERVE_YD)
  if not gy and DR.Moves and DR.Moves.Graveyard then gy = DR.Moves.Graveyard(p) end
  local back = gy and backSec(gy, p, level)
  v = back and (back + COST.DEATH_REST) or COST.DeathSec()
  if key then
    if memoN >= COST.DEATH_MEMO_N then memo, memoN = {}, 0 end
    memo[key], memoN = v, memoN + 1
  end
  return v
end

-- `risk` expected deaths x your death factor (RiskF) and their seconds at p (RiskSec). qmul: the per-quest factor
-- already in risk (COST.Deaths' 2^n): the larger of it and the death factor counts, not both (one death, two signs).
function COST.RiskF(risk, qmul)
  risk = tonumber(risk) or 0
  local f = COST.DeathF()
  if f == 1 or risk <= 0 then return risk end
  qmul = tonumber(qmul) or 1
  return risk / qmul * max(qmul, f)
end
function COST.RiskSec(risk, p, level, qmul)
  risk = COST.RiskF(risk, qmul)
  if risk <= 0 then return 0 end
  return risk * COST.DeathSecAt(p, level)
end
