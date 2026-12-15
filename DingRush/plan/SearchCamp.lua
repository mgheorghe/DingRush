-- PlanSearch, part 1b (#799, split from SearchBeam.lua at its size cap): the grind camps (PS.CampOf), a duo partner's
-- loss (PS.DuoLoss) and the forced grind's quest line (PS.ZqLine, PS.ZqPlay).
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local PS = DR.PlanSearch
local floor, max = math.floor, math.max
local ipairs = ipairs
local model, spend, addXP, xpBetween = PS._.model, PS._.spend, PS._.addXP, PS._.xpBetween
PS.K.zqLine = false -- #799: a forced grind plays the zone's kill quests no stage holds first, when they pay
PS.K.zqTalk = 35 -- #799: a quest's pick-up and hand-in talk, seconds (plan/Core.lua TALK_SEC 15 + HANDIN_SEC 20)

-- #215: the seconds a stage of sec seconds costs a duo's partner over the worth of its XP X2 at its own grind rate
-- (a mob of its level; memoised a level), at your level L; 0 at 60.
function PS.DuoLoss(P, L, sec, X2)
  local mate = PS.MateAt(P.duo, L)
  if mate.level >= 60 then return 0 end
  P._duoRate = P._duoRate or {}
  local r = P._duoRate[mate.level]
  if not r then
    local s1, _, x1 = model().Grind(mate.level, mate.level, false, mate.class or P.class, 1)
    r = (x1 and x1 > 0 and s1 and s1 > 0) and x1 / s1 or 0
    P._duoRate[mate.level] = r
  end
  if r <= 0 then return 0 end
  return max(0, sec - (X2 or 0) / r)
end

-- The best camp of a zone at level L (the most XP a second; mobs from 3 below to 1 above, else the nearest level), or
-- nil when none of its camps gives XP at L (#593: a town, a capital, a zone grey at L; no made-up mob 0).
function PS.CampOf(P, zone, L)
  local M = model()
  local list = P.camps and P.camps[zone]
  local best, br, near, nd
  local l = floor(L)
  for _, c in ipairs(list or NO_LIST) do
    local s1, _, x1 = M.Grind(l, c[2], c[3] == 1 or c[3] == true, P.class, 1)
    if x1 and x1 > 0 then
      if c[2] >= l - 3 and c[2] <= l + 1 then
        local r = x1 / s1
        if not br or r > br then best, br = c, r end
      else
        local dd = math.abs(c[2] - (l - 1))
        if not nd or dd < nd then near, nd = c, dd end
      end
    end
  end
  return best or near
end

-- #799: done when one key of each group is set (a part, "zq:<q>"; took: this line's own)
local function preOK(st, took, pre)
  for _, g in ipairs(pre or NO_LIST) do
    local ok = false
    for _, k in ipairs(g) do if st.up[k] or took[k] then ok = true break end end
    if not ok then return false end
  end
  return true
end

-- #799: a forced grind's quest line in zone z at L: P.zq[z]'s quests open, not played, mobs in CampOf's band, each
-- priced as a stage (walk, kills, zqTalk; its kills' XP and reward) and kept when its XP a second beats r, the camp's
-- -> {walk, kill, fix, X, qs = {q...}, kb = {{ml, elite, n}...}, yd, xq} or nil
function PS.ZqLine(P, st, z, L, r)
  local list = PS.K.zqLine and P.zq and P.zq[z]
  if not list then return nil end
  local M, l = model(), floor(L)
  local lf = PS.Lack(P, st, L)
  P._zqo = P._zqo or {}
  local line, took
  for _, e in ipairs(list) do
    local q, lo, ml = e[1], e[2], e[3]
    took = took or {}
    if lo <= L and ml >= l - 3 and ml <= l + 1 and not st.up["zq:" .. q] and preOK(st, took, e[10]) then
      local o = P._zqo[e]
      if not o then
        o = { yd = e[8] or 0, fix = PS.K.zqTalk, k = { { ml, e[4], e[5], e[6] } }, xq = 0 }
        P._zqo[e] = o
      end
      local walk, kill, fix, kx = PS.PriceOpt(P, o, L)
      kill = kill * lf
      local xq = (e[7] or 0) * M.Factor(e[9] or lo, L)
      local sec, x = walk + kill + fix, kx + xq
      if sec > 0 and x / sec > r then
        line = line or { walk = 0, kill = 0, fix = 0, X = 0, qs = {}, kb = {}, yd = 0, xq = 0 }
        line.walk, line.kill, line.fix, line.X = line.walk + walk, line.kill + kill, line.fix + fix, line.X + x
        line.yd, line.xq = line.yd + (e[8] or 0), line.xq + xq
        line.qs[#line.qs + 1] = q
        line.kb[#line.kb + 1] = { ml, e[4], e[5] }
        took["zq:" .. q] = true
      end
    end
  end
  return line
end

-- #799: before a grind from L to `to` in zone z (g: the camp's seconds), the quest line when one pays, spent on st and
-- its quests marked played -> the line (step.zl: what PS.SeqOf re-times) and the level it reached, or nil
function PS.ZqPlay(P, st, z, L, to, c, g)
  local zl = c and g > 0 and PS.ZqLine(P, st, z, L, xpBetween(L, to) / g)
  if not zl then return nil, L end
  spend(st, "travel", zl.walk)
  spend(st, "kill", zl.kill)
  spend(st, "fixed", zl.fix)
  for _, q in ipairs(zl.qs) do st.up["zq:" .. q] = true end
  return { qs = zl.qs, kb = zl.kb, yd = zl.yd, fix = zl.fix, xq = zl.xq, sec = zl.walk + zl.kill + zl.fix, xp = zl.X },
    addXP(L, zl.X)
end
