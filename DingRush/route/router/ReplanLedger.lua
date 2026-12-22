-- Replan, part (#233): the grind ledger in the live build (docs/DESIGN-MOVERS.md 7): the stay's need at played rates
-- (Plan.LedgerNeed), paid by top-ups on the line's own kill steps (S7); the short leave (S9); #463 the checkpoints and
-- #613 the kill-more steps before each hand-in (V6.Checkpoints, at install). No catch-up block.
local _, DR = ...
local Replan = DR.Replan
local floor, max, ceil = math.floor, math.max, math.ceil
local format, type, ipairs, tonumber = string.format, type, ipairs, tonumber
local L, qget, COST, V6 = Replan._.L, Replan._.qget, Replan._.COST, Replan._.V6

-- The line's kill steps on a hostile, non-elite mob, each mob once: { {it, npc, spot, x1, s1} }
local function killCands(items, level, cls)
  local M = DR.Model
  local out, seen = {}, {}
  if not (M and M.Grind and V6.MobInfo) then return out end
  local gf, spec, pf = COST.GrindArgs()
  for _, it in ipairs(items) do
    local st = it.s
    local npc = it.rank == 2 and it.pos and not it.opt and type(st) == "table" and type(st.mobs) == "table"
      and tonumber(st.mobs[1]) or nil
    if npc and not seen[npc] then
      seen[npc] = true
      local lo, hi, elite, hostile = V6.MobInfo(npc)
      if lo and hostile and not elite then
        local s1, _, x1 = M.Grind(floor(level), (lo + hi) / 2, false, cls, 1, gf, spec, pf)
        if s1 and x1 and x1 > 0 then
          out[#out + 1] = { it = it, npc = npc, spot = it.pos, x1 = x1, s1 = s1 }
        end
      end
    end
  end
  return out
end

-- A mandatory GRIND item of n kills at camp c: kind "topup" (by its kill step).
local function grindItem(c, n, kind, level, note)
  local name = qget("NpcDB", c.npc, "name")
  name = type(name) == "string" and name or ("npc " .. tostring(c.npc))
  local gs = { type = "GRIND", map = c.spot.map, x = c.spot.x, y = c.spot.y, radius = 60, mobs = { c.npc }, name = name,
    kills = n, minutes = n * c.s1 / 60, xp = ceil(n * c.x1), v6 = "catchup", ledger = kind,
    lvl = floor(level * 100) / 100, note = format(note, n, name) }
  return { s = gs, rank = 2, pos = gs, w = n * c.s1, x = n * c.x1, kill = true, ledger = kind }
end

-- V6.Stage's ledger (K.ledger, the stay's last line: nothing of it left after this one): top-ups (K.topUp) on the
-- line's kill steps; what is left is the repair's, no block. Appends to items; v6s.ledger says what it did. -> nil
function V6.LedgerItems(v6b, a, v6s, items, level, cls)
  local Pl, K6 = v6b.Pl, v6b.K
  local lineXP = 0
  for _, it in ipairs(items) do if not it.opt then lineXP = lineXP + (it.x or 0) end end
  local need = Pl.LedgerNeed(v6s.lvC, lineXP, v6s.leave)
  local led = { need = floor(need + 0.5), topUps = 0, block = 0 }
  v6s.ledger = led
  if need <= 0 then return end
  local cands = killCands(items, level, cls)
  if K6.topUp and #cands > 0 then
    local alloc = Pl.TopUpAlloc(cands, need)
    for k, c in ipairs(cands) do -- (in the line's order: a build is the same every time)
      local n = alloc[k]
      if n then
        items[#items + 1] = grindItem(c, n, "topup", level, "%d more %s here while you are at it (the stay's grind, spread)")
        need, led.topUps = need - n * c.x1, led.topUps + n
      end
    end
  end
end

-- S9: the stay's work is done short of its leave level: leave it when the next stays' top-ups carry the rest
-- (Plan.LeaveShort), logged with its reason. -> true when it left
function V6.LedgerLeave(p, level, cls)
  local Pl = DR.Plan
  local st = p and Pl.Current(p)
  if not st then return false end
  local M = DR.Model
  local gf, spec, pf = COST.GrindArgs()
  local _, _, x1 = M.Grind(floor(level), max(1, floor(level) - 1), false, cls, 1, gf, spec, pf)
  local ok, short = Pl.LeaveShort(level, st.leave, x1)
  if not ok then return false end
  local i = p.cur
  Pl._.leave(p, i, "ledger", false)
  Pl.Log("left", format("stay %d (%s) left at level %.2f: its work is done and the next stays' top-ups carry the %d XP "
    .. "to its leave level %s (kept: %d hand-ins done)", i, DR.ZoneName(st.map), level, floor(short + 0.5),
    DR.Lv(st.leave), st.got or 0), p)
  Pl.Sync(p)
  return true
end

-- #463: a kill step (a quest's kills or an N-kill grind) on a placed camp -> its mob, XP a kill; else nil
local function killOf(s)
  if not (s.map and s.x and s.y and type(s.mobs) == "table" and tonumber(s.mobs[1])) then return nil end
  local x, n
  if s.type == "COMPLETE" then x, n = tonumber(s.killXP), tonumber(s.kills)
  elseif s.type == "GRIND" and s.v6 == "catchup" then x, n = tonumber(s.xp), tonumber(s.kills) end
  if not (x and n and n > 0 and x > 0) then return nil end
  return tonumber(s.mobs[1]), x / n
end
-- #613: before each hand-in (a TURNIN with XP) a GRIND "killmore" aimed at the hand-in's checkpoint, on the mob of the
-- kill step nearest the hand-in within V6.K.HANDIN_YD (a kill step before it in the route: already in reach or on the
-- way). Plan.KillMore says how many kills (at most HANDIN_KILLS), or passes it. -> the new steps list
local BACK = 40 -- (steps looked at, going back from the hand-in)
local function withKillMore(steps)
  local out, PD, yd = {}, DR.Nav and DR.Nav.PointDistance, tonumber(V6.K.HANDIN_YD) or 150
  for k, s in ipairs(steps) do
    if s.type == "TURNIN" and (tonumber(s.xp) or 0) > 0 and s.map and PD then
      local best, bd
      for j = k - 1, max(1, k - BACK), -1 do
        local c = steps[j]
        if killOf(c) and c.map == s.map then
          local d = PD(c, s) or 1e9
          if d <= yd and (not bd or d < bd) then best, bd = c, d end
        end
      end
      if best then
        local npc, x1 = killOf(best)
        local name = best.type == "GRIND" and best.name or qget("NpcDB", npc, "name")
        name = type(name) == "string" and name or "the camp's mobs"
        local km = { type = "GRIND", v6 = "killmore", map = best.map, x = best.x, y = best.y, radius = 60,
          mobs = { npc }, name = name, x1 = x1, after = best.q, val = {}, -- (a book row of no value, as every step has one)
          note = format("Kill more %s before the hand-in, to the plan's XP here", name) }
        out[#out + 1] = km
        if s.leg and s.legFrom and V6.LegKey then s.legFrom = V6.LegKey(km) end -- (the hand-in's leg now starts at the kills, in reach)
      end
    end
    out[#out + 1] = s
  end
  return out
end

-- #463: the live route's checkpoints (Plan.Checkpoints, from your XP total now) and, with K.killMore on, the kill-more
-- steps before the hand-ins, each aimed at the hand-in's checkpoint. -> nil
function V6.Checkpoints(route)
  local Pl = DR.Plan
  if type(route) ~= "table" or type(route.steps) ~= "table" or not Pl.Checkpoints then return end
  if Pl.K.killMore then route.steps = withKillMore(route.steps) end
  Pl.Checkpoints(route.steps, Pl.XPTotal(Pl.LevelNow()))
  for _, s in ipairs(route.steps) do
    if s.v6 == "killmore" then
      local lv = Pl.LevelAfter(1, s.xpIn)
      local L = floor(lv)
      s.untilLevel, s.untilXP = L, floor((lv - L) * (Pl.XP[L] or 0) + 0.5)
    end
  end
end
