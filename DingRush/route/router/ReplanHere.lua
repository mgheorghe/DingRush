-- Replan, part (#396): when the plan is far off, the zone you are in priced against the plan's stay by time to 60.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Replan = DR.Replan
local floor, max = math.floor, math.max
local format, tonumber, type, ipairs = string.format, tonumber, type, ipairs
local K, L, V6 = Replan._.K, Replan._.L, Replan._.V6
local travelSec, pause, detail = Replan._.travelSec, Replan._.pause, Replan._.detail
local fmtInt, SC = Replan._.fmtInt, Replan.SCORE
local questItems, nearGate, CRAFT = Replan._.questItems, Replan._.nearGate, Replan._.CRAFT -- (#491, ReplanOrder.lua)

-- Every known place of the quest (the objective while it is open, the turn-in, the giver) is on this map.
function V6.PlacesIn(c, map)
  if not (c and map) then return false end
  local n, bad = 0, false
  local function one(p)
    if type(p) ~= "table" or not p.map then return end
    n = n + 1
    if p.map ~= map then bad = true end
  end
  if not c.done then one(c.spot) end
  one(c.t)
  one(c.g)
  return n > 0 and not bad
end

V6.K = { ZONE_GIVE_MAX = 8, HANDIN_KILLS = 2, HANDIN_YD = 150, PATH_REACH_YD = 900,
  DSTAY_RERUN = 1, DSTAY_ITEM_SEC = 120,
  BESIDE_N = 3 } -- #787: a dungeon quest missed costs this many of its stay's runs

-- #662: p is on the way when near(p) or within FOLD_YD of the straight leg from here to a line step (not optional).
function V6.OnWay(p, here, items, near)
  if near(p) then return true end
  local PD = DR.Nav.PointDistance
  local a = here and PD(here, p)
  if not a then return false end
  for _, it in ipairs(items or NO_LIST) do
    local c = not it.opt and it.pos and PD(here, it.pos)
    local b = c and c > 0 and PD(p, it.pos)
    if b then
      local off
      if a * a >= b * b + c * c then off = b -- (past the step: the distance to the step)
      elseif b * b >= a * a + c * c then off = a -- (behind you)
      else
        local s = (a + b + c) / 2
        off = 2 * math.sqrt(max(0, s * (s - a) * (s - b) * (s - c))) / c
      end
      if off <= V6.FOLD_YD then return true end
    end
  end
  return false
end

-- A quest you can pick up whose own zone is the one you are in (#396). At most ZONE_GIVE_MAX, the log quests carry the rest.
function V6.ZoneGive(v6b, q, f, g)
  local n = v6b.zoneGive
  if not n then n = {}; v6b.zoneGive = n end
  if #n >= V6.K.ZONE_GIVE_MAX then return end
  n[#n + 1] = { q = q, f = f, g = g }
end

local function zoneName(map)
  local z = DR.ZoneName and DR.ZoneName(map)
  return (z and z ~= "" and z) or "this zone"
end

-- Seconds and XP to do the quests, walked from here: the sentence's figures, not the time-to-60 decision.
local function walkOf(list, here)
  local sec, xp, at = 0, 0, here
  for _, c in ipairs(list) do
    xp = xp + (tonumber(c.xp) or 0) + (tonumber(c.kxp) or 0)
    if not c.inLog and c.g then sec = sec + travelSec(at, c.g) + K.TALK_SEC; at = c.g end
    if not c.done and c.spot then
      sec = sec + travelSec(at, c.spot) + (tonumber(c.work) or 0)
      at = c.spot
    elseif not c.done then
      sec = sec + (tonumber(c.work) or 0)
    end
    if c.t then sec = sec + travelSec(at, c.t) + K.HANDIN_SEC; at = c.t end
  end
  return max(0, sec), max(0, xp)
end

-- "Riverglades: 11 quests, ~8,000 XP in ~40 min, +12 min to 60": the walk's seconds less its XP at the ask (#530)
local function bundleText(map, n, sec, xp, level)
  local r = tonumber(DR.Plan and DR.Plan.XPRate and DR.Plan.XPRate(level, "side", "ask")) or 0
  local net = sec - (r > 0 and xp / r or 0)
  local mins = floor(math.abs(net) / 60 + 0.5) -- in words, nothing under half a minute
  local tail = mins == 0 and "" or format(", %s %d min to 60", net < 0 and "saves" or "costs", mins)
  return format("%s: %d %s, ~%s XP in ~%d min%s", zoneName(map), n,
    n == 1 and "quest" or "quests", fmtInt(xp), floor(sec / 60 + 0.5), tail)
end

-- "leave Riverglades: +12.0 min to 60 if you stay" or "stay in Riverglades: +12.0 min to 60 if you leave"
local function cmpLine(map, stayWins, planSec, hereSec)
  local d = stayWins and (planSec - hereSec) or (hereSec - planSec)
  local mins = floor(math.abs(d) / 60 * 10 + 0.5) / 10
  if stayWins then return format("stay in %s: +%.1f min to 60 if you leave", zoneName(map), mins) end
  return format("leave %s: +%.1f min to 60 if you stay", zoneName(map), mins)
end

local function park(list, why)
  if not why or #list == 0 then return end
  L.later = L.later or {}
  for _, c in ipairs(list) do
    if c.inLog ~= false and c.q then
      local e = L.later[c.q] or {}
      e.why = why
      L.later[c.q] = e
    end
  end
end

-- One quest as the plan line's items (#491: ReplanOrder's, with its pen, level gates and deaths); a log quest has no accept.
local function itemsOf(c, level)
  local out = {}
  questItems(c, level, out, nil, c.inLog)
  return out
end
V6.ItemsOf = itemsOf

local function lineItems(list, level)
  local items = {}
  for _, c in ipairs(list) do questItems(c, level, items, nil, c.inLog) end
  return items
end

-- The log quests in this zone, plus the pickups gathered while the plan was built (detailed here, a few).
local function zoneQuests(v6s, ctx)
  local qs, seen = {}, {}
  for _, c in ipairs(v6s.hereQs or NO_LIST) do
    if c.q and not seen[c.q] then seen[c.q] = true; qs[#qs + 1] = c end
  end
  for _, g in ipairs(v6s.picks or NO_LIST) do
    if g.q and not seen[g.q] and detail then
      local c = detail({ q = g.q, f = g.f, g = g.g, inLog = false }, ctx.from, ctx.level)
      -- #491: the near list's gates (guards, red, elite, slow, timer) and the grey one a log quest passes
      if c and c.g and c.g.map == v6s.hereMap and (tonumber(c.xp) or 0) > 0 and nearGate(c, ctx.level)
          and not CRAFT.Low(c, ctx.level) then
        seen[g.q] = true
        qs[#qs + 1] = c
      end
      if pause then pause() end
    end
  end
  return qs
end

-- Not far off, or still on the stay's map: the log quests in this zone are parked with the bundle's price,
-- never "not on this stay's way". Called from V6.Stage.
function V6.HerePark(v6s, a)
  local qs = v6s and v6s.hereLeft or {}
  if #qs == 0 then return end
  if v6s.far and v6s.hereMap and v6s.stayMap and v6s.hereMap ~= v6s.stayMap then return end
  local sec, xp = walkOf(qs, a and a.here)
  park(qs, bundleText(v6s.hereMap, #qs, sec, xp, v6s.lv0 or (a and a.level) or 1))
end

local function doSec(rec)
  local t = rec and rec.terms or {}
  return (t.travel or 0) + (t.work or 0) + (t.risk or 0) + (t.gates or 0) + (t.pen or 0) + (t.miss or 0)
end

-- Every quest step of the line on one map (#1503)
local function allHere(seq, map)
  local n = 0
  for _, it in ipairs(seq or NO_LIST) do
    if it.q and it.pos then
      if it.pos.map ~= map then return false end
      n = n + 1
    end
  end
  return n > 0
end
-- Far off and standing in another zone: a second line of the quests here, against the plan's line. The faster
-- time to 60 wins (both seconds include the plan's tail). The line you did not take is the reason.
function V6.HerePick(self, ctx, v6s, seq, info, rec)
  if not (v6s and v6s.far and v6s.hereMap and v6s.stayMap and v6s.hereMap ~= v6s.stayMap) then return nil end
  local qs = zoneQuests(v6s, ctx)
  if #qs == 0 then return nil end
  -- (#1503: the price left the stay's far quests and the line stays here: nothing to compare)
  if v6s.held and allHere(seq, v6s.hereMap) then return nil end
  local SR = DR.Search
  local items = lineItems(qs, ctx.level)
  local planSec = info and info.rec and tonumber(info.rec.sec)
  if not (SR and SR.Stage and #items > 0 and planSec) then
    local sec, xp = walkOf(qs, ctx.from)
    park(qs, bundleText(v6s.hereMap, #qs, sec, xp, ctx.level))
    return nil
  end
  local lam = v6s.lam or (ctx and ctx.lam) or 0
  local sctx = { from = ctx.from, level = ctx.level, xpLeft = ctx.xpLeft, tc = {}, kappa = SC.STAGE_KAPPA,
    exitTo = v6s.exitTo, lam = lam, tail = v6s.tail or function(g) return -g / max(1e-6, lam) end }
  if v6s.held then -- (#1503: the plan's line was priced this way; seconds to 60 compare only when both are)
    sctx.drop, sctx.lam, sctx.tail = v6s.held.drop, v6s.held.lam, v6s.held.tail
    V6.Worth.Price(items, ctx.level, v6s, sctx.lam)
  end
  local R = DR.Router
  local seqH, _, infoH = SR.Stage(items, sctx, { travel = Replan._.yTravel or travelSec,
    xpFor = R and R._ and R._.xpFor, PD = DR.Nav.PointDistance, pause = pause,
    GATE_PEN = SC.GATE_PEN, SD_ITEM = SC.SD_ITEM, deep = Replan._.deepHooks })
  local hereSec = infoH and infoH.rec and tonumber(infoH.rec.sec)
  if not (hereSec and seqH and #seqH > 0) then
    local sec, xp = walkOf(qs, ctx.from)
    park(qs, bundleText(v6s.hereMap, #qs, sec, xp, ctx.level))
    return nil
  end
  local tie = (SR.K and SR.K.NEAR_TIE) or 0
  local stayWins = hereSec + tie < planSec
  local worked = doSec(infoH.rec)
  if worked <= 0 then worked = select(1, walkOf(qs, ctx.from)) end
  local xp = 0
  for _, c in ipairs(qs) do xp = xp + (tonumber(c.xp) or 0) + (tonumber(c.kxp) or 0) end
  local why = bundleText(v6s.hereMap, #qs, worked, xp, ctx.level)
  local line = cmpLine(v6s.hereMap, stayWins, planSec, hereSec)
  local said = why .. "; " .. line
  local function onLine(q)
    for _, it in ipairs(seq or NO_LIST) do if it.q == q then return true end end
    return false
  end
  if stayWins then
    L.hereKept = L.hereKept or {}
    for _, c in ipairs(qs) do
      if c.q then
        L.hereKept[c.q] = true
        if L.later then L.later[c.q] = nil end
      end
    end
  else
    local left = {}
    for _, c in ipairs(qs) do
      if c.inLog ~= false and c.q and not onLine(c.q) then left[#left + 1] = c end
    end
    park(left, said)
  end
  local key = tostring(v6s.hereMap) .. (stayWins and ":stay" or ":leave")
  if L.hereKey ~= key and DR.Plan and DR.Plan.Log then
    L.hereKey = key
    DR.Plan.Log("here", said, DR.Plan.Get())
  end
  if not stayWins then
    if rec then rec.hereLine = line end
    return nil
  end
  local p = DR.Plan.Get()
  local rec2 = (p and p.stays and V6.Record) and V6.Record(p, v6s, infoH, seqH) or rec
  if rec2 then rec2.hereLine = line end
  return seqH, infoH, rec2
end
