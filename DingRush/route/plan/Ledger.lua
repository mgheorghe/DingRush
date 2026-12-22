-- Plan, the grind ledger (#233; docs/DESIGN-MOVERS.md 7): a stay's XP need at played rates, its top-ups, the short leave
-- (S9); #463 the steps' checkpoints; #613 the kills short at a hand-in (no catch-up block in the live addon). Pure
-- arithmetic on plain tables; route/router/ReplanLedger.lua puts its results into the live build. Off: Plan.K.ledger.
local _, DR = ...
local Plan = DR.Plan
local floor, max, min, ceil, abs = math.floor, math.max, math.min, math.ceil, math.abs
local ipairs, tonumber, tostring, type, sort, format = ipairs, tonumber, tostring, type, table.sort, string.format
local K = Plan.K

-- XP a stay still needs: from the level its line ends at, the line's XP counted at K.killShare (played over priced),
-- to its leave level. lvC: your level with what is already as good as earned. -> need XP (>= 0), the played end level
function Plan.LedgerNeed(lvC, lineXP, leave)
  local lvP = Plan.LevelAfter(lvC, (lineXP or 0) * (tonumber(K.killShare) or 1))
  local leaveLv = tonumber(leave) or 60
  if lvP >= leaveLv - 1e-9 then return 0, lvP end
  return Plan.XPBetween(lvP, leaveLv), lvP
end

-- S7 (P3): extra kills for the line's kill steps, decided once per build: the need's kills (at the steps' mean XP a
-- kill), given to the best XP a second first, at most K.topUpStep each; no step gets a minimum.
-- cands: { {x1 = XP a kill, s1 = s a kill}, ... } -> { [k] = kills } (cands' index), the total
function Plan.TopUpAlloc(cands, need)
  local n = #cands
  if n == 0 or (need or 0) <= 0 then return {}, 0 end
  local sx = 0
  for _, c in ipairs(cands) do sx = sx + c.x1 end
  local total = ceil(need / (sx / n))
  local order = {}
  for k = 1, n do order[k] = k end
  sort(order, function(a, b)
    local ra, rb = cands[a].x1 / max(1e-9, cands[a].s1), cands[b].x1 / max(1e-9, cands[b].s1)
    if ra ~= rb then return ra > rb end
    return a < b
  end)
  local out, got, cap = {}, 0, floor(tonumber(K.topUpStep) or 0)
  for _, k in ipairs(order) do
    if got >= total then break end
    local take = min(cap, total - got)
    if take > 0 then out[k], got = take, got + take end
  end
  return out, got
end

-- Your XP total (the XP from level 1; level with its fraction).
function Plan.XPTotal(level) return Plan.XPBetween(1, level) end

-- S9 (P7): a stay whose work is done leaves short of its leave level when the next stays' top-ups can carry what is
-- left: at most K.topUpStep kills of x1 XP. The keep rule: nothing done is undone (its hand-ins stay done, its log
-- quests stay in the log). -> true, the XP carried; or false
function Plan.LeaveShort(level, leave, x1)
  if not (K.ledger and K.topUp and K.topUpLeave) or not (x1 and x1 > 0) then return false end
  local short = Plan.XPBetween(level, tonumber(leave) or 60)
  if short <= 0 then return false end
  return short <= (tonumber(K.topUpStep) or 0) * x1, short
end

-- #463: the XP a step brings: a hand-in's, a kill step's kills, a grind's quota; a grind to a level target -> its
-- target as an XP total (second value). Other steps bring none.
function Plan.StepXP(s)
  local t = s.type
  if t == "TURNIN" then return tonumber(s.xp) or 0 end
  if t == "COMPLETE" then return tonumber(s.killXP) or 0 end
  if t == "GRIND" and s.v6 ~= "killmore" then
    local N = DR.Nav
    local tg = s.v6 ~= "catchup" and N and N.GrindTarget and N.GrindTarget(s) or nil
    if tg then return 0, Plan.XPTotal(tg) end
    return tonumber(s.xp) or 0
  end
  return 0
end

-- #463: the steps' checkpoints from xp0 (your XP total when the route went in): s.xpIn on reaching each step, s.xpAt
-- on finishing it (the running XP of the steps before it, at the plan's own numbers).
function Plan.Checkpoints(steps, xp0)
  local run = tonumber(xp0) or 0
  for _, s in ipairs(steps) do
    s.xpIn = floor(run + 0.5)
    local x, to = Plan.StepXP(s)
    run = to and max(run, to) or run + x
    s.xpAt = floor(run + 0.5)
  end
end

-- #613 (#463/#529): the kills short of a hand-in's checkpoint (rounded up, at its XP a kill) while at most
-- HANDIN_KILLS and their seconds (sec1 a kill) are under the shortfall's ask (Plan.XPSec); a bigger gap is left to the
-- repair, never a grind block. Works without the ledger switch. -> kills or nil, why
function Plan.KillMore(short, x1, sec1)
  if not K.killMore then return nil, "off" end
  if not ((tonumber(short) or 0) >= 1) then return nil, "ahead" end
  if not (x1 and x1 > 0) then return nil, "no kill XP" end
  local n = ceil(short / x1)
  local V6K = DR.Replan and DR.Replan.V6 and DR.Replan.V6.K
  if n > (tonumber(V6K and V6K.HANDIN_KILLS) or 2) then return nil, "gap" end
  sec1 = tonumber(sec1)
  if sec1 then
    local _, ask = Plan.XPSec()
    if n * sec1 >= short * (tonumber(ask) or 0) then return nil, "carry" end
  end
  return n
end

-- #529: the kill cycle's seconds a kill at your level (the one model's, as the waste ledger prices a kill)
local ksLv, ksFn, ksVal -- (#567: cached per level and KillSec function; a level change recomputes)
function Plan.KillSecNow()
  local W, lv = DR.Waste, Plan.LevelNow()
  local fn = W and W.KillSec
  if not fn then return nil end
  if lv ~= ksLv or fn ~= ksFn then ksLv, ksFn, ksVal = lv, fn, fn(lv, lv) end
  return ksVal
end

local function commas(n)
  local s = tostring(floor(abs(n) + 0.5))
  while true do
    local k
    s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2")
    if k == 0 then return s end
  end
end
Plan.Commas = commas

-- #463: an XP total as "level 18 + 4,350 XP"
function Plan.XPTotalText(xp)
  local lv = Plan.LevelAfter(1, tonumber(xp) or 0)
  local L = floor(lv)
  return format("level %d + %s XP", L, commas((lv - L) * (Plan.XP[L] or 0)))
end

-- #463: a step's checkpoint in words (K.xpCheck). The step you are on: its end mark ("By its end: level 18 + 4,350
-- XP"), to go or ahead (its own kills count toward it); a later step: "By here" (on reaching it), the XP to make.
function Plan.CheckpointText(s, current, xpNow)
  if not (K.xpCheck and type(s) == "table" and tonumber(s.xpIn)) then return nil end
  xpNow = tonumber(xpNow) or Plan.XPTotal(Plan.LevelNow())
  if current then
    local mark = tonumber(s.xpAt) or s.xpIn
    local d = floor(mark - xpNow + 0.5)
    local rel = (d > 0 and commas(d) .. " XP to go") or (d < 0 and commas(d) .. " XP ahead") or "on plan"
    return format("By its end: %s \194\183 %s", Plan.XPTotalText(mark), rel)
  end
  local d = floor(s.xpIn - xpNow + 0.5)
  local rel = d > 0 and ("+" .. commas(d) .. " XP from now") or "reached"
  return format("By here: %s \194\183 %s", Plan.XPTotalText(s.xpIn), rel)
end

-- #463: a kill-more step in words while it asks for kills -> "Kill 1 more Scout", "50 XP short of the plan's XP here:
-- level 18 + 4,350 XP"; nil when it asks for none
function Plan.KillMoreText(s)
  local N = DR.Nav
  local left = N and N.GrindXPLeft and N.GrindXPLeft(s) or 0
  local n = Plan.KillMore(left, s.x1, Plan.KillSecNow())
  if not n then return nil end
  return format("Kill %d more %s", n, tostring(s.name or "here")),
    format("%s XP short of the plan's XP here: %s", commas(left), Plan.XPTotalText(s.xpIn or 0))
end
