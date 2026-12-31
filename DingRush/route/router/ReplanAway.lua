-- Replan, part (#1393): off the stay's land with no way back known: your log's quests and the next stay's, a grind here, or the Hearthstone back (#1501).
local _, DR = ...
local NO_LIST = {}
local V6 = DR.Replan._.V6
local format, max, floor, tonumber, type, ipairs = string.format, math.max, math.floor, tonumber, type, ipairs
local fmtInt = DR.Replan._.fmtInt

-- The stay's map is on another land than you, with no ride to it in the travel network (Zephras Isle once you sailed).
function V6.Away(stay, here)
  if not (stay and stay.map and here and here.map ~= stay.map) then return false end
  local at, T = { map = stay.map, x = 50, y = 50 }, DR.TravelNet
  return not DR.Nav.PointDistance(here, at) and not (T and T.Yards and T.Yards(here, at))
end

-- The live router's line held to your log and the next stay's quests (Plan.Hold reads rt.away until the next plan)
-- -> route, why; or nil, nil and the camp here whose XP a second is better, the leg on to the next stay counted.
function V6.AwayLine(self, inner, p, stay, here, level, cls)
  local rt, set = DR.Plan.rt, {}
  local nx = V6.NextStay(p)
  for _, key in ipairs({ "quests", "accepts", "free" }) do
    for _, q in ipairs(nx and nx[key] or NO_LIST) do set[q] = true end
  end
  rt.away = { stay = stay, set = set }
  -- #1501: going on never lands on the stay's land for a short cut: no way out of it is in the travel network
  local h = DR.Plan.K.awayBack and DR.Moves and DR.Moves.Hearth()
  rt.hearthed = h and h.bind and not V6.Away(stay, h.bind) or nil
  local route, why = self:LiveBuild(inner)
  rt.hearthed = nil
  local lv = type(route) == "table" and #(route.steps or NO_LIST) > 0 and route.live
  local c = lv and V6.FallbackCamp(here, level, cls, here, V6.NextPlace(p))
  local rate = lv and (tonumber(lv.xp) or 0) / max(1, tonumber(lv.sec) or 1)
  if lv and not (c and c.rate and c.rate > rate) then
    local key = format("%s:%s", tostring(p.cur), tostring(here.map))
    if V6.awaySaid ~= key then
      V6.awaySaid = key
      DR.Plan.Log("away", format("away from stay %d (%s): the quests of your log and of the next stay here",
        p.cur or 0, DR.ZoneName(stay.map)), p)
    end
    return route, why
  end
  rt.away = nil
  return nil, nil, c
end

local SET = { "quests", "accepts", "completes", "handins" }
-- The stay's quests not handed in: a set, and their states as text (part of what holds the choice).
local function openQuests(stay)
  local N, set, out = DR.Nav, {}, {}
  for _, key in ipairs(SET) do
    for _, q in ipairs(stay[key] or NO_LIST) do
      if not set[q] and not N.TurnedIn(q) then
        set[q] = true
        out[#out + 1] = q .. (N.InLog(q) and (N.ObjectivesDone(q) and "c" or "a") or "")
      end
    end
  end
  table.sort(out)
  return set, table.concat(out, ",")
end

-- #1501: back with the Hearthstone for the stay's open quests, or on (the next stay's quests are in the plan's tail both
-- ways) -> the route back or nil, the sentence for the note. The choice holds (p.awayPick, saved) until your level, a
-- quest of the stay or the Hearthstone changes.
function V6.BackLine(self, inner, p, stay, here, level, ahead)
  local Pl, MV = DR.Plan, DR.Moves
  if not (Pl.K.awayBack and MV) or ahead then return nil end
  local h = MV.Hearth()
  local bind = h and h.bind
  if not bind or V6.Away(stay, bind) then return nil end
  local set, states = openQuests(stay)
  if not next(set) then return nil end
  local zone = DR.ZoneName(stay.map)
  local ready = h.cd <= 0 and not MV.Refused("move:hearth") and not MV.HearthHeld({ here = here }, h)
  local key = format("%d:%d:%d:%s:%s:%s", p.cur or 0, stay.map, floor(level), bind.map, tostring(ready), states)
  local pick = p.awayPick
  if not (type(pick) == "table" and pick.key == key) then pick = nil end
  if pick and not pick.back then return nil, pick.line end
  if not ready then
    p.awayPick = { key = key, line = h.cd > 0 and format("leave %s: the Hearthstone is on cooldown", zone) or nil }
    return nil, p.awayPick.line
  end
  local from = { map = bind.map, x = bind.x, y = bind.y }
  local req = {}
  for k, v in pairs(inner) do req[k] = v end
  req.from = from
  local ended = Pl.PricedEnd(p)
  Pl.rt.hearthed = true
  local route, why = self:LiveBuild(req)
  Pl.rt.hearthed = nil
  local n, last, gsec, gxp = 0, from, 0, 0
  for _, s in ipairs(type(route) == "table" and route.steps or NO_LIST) do
    if s.type == "TURNIN" and set[s.q] then n = n + 1 end
    if s.type == "GRIND" then -- (the line's own grind is no reason to go back: it is out of the price)
      gsec, gxp = gsec + (tonumber(s.minutes) or 0) * 60, gxp + (tonumber(s.xp) or 0)
    end
    if s.map and s.x and s.y then last = s end
  end
  local NK = DR.Nodes.K
  if n > 0 then
    local lv = route.live
    local xp = max(0, lv.xp - gxp)
    local sec = NK.HEARTH_SEC + NK.HEARTH_PEN + max(0, lv.sec - gsec) + DR.Replan.LiveTravel(last, here)
    -- (sec: the Hearthstone, the stay's quests from the inn, the trip out to where you are now)
    local back = sec + (Pl.TailAt(p, p.cur, Pl.LevelAfter(level, xp)) or 0)
    local on = Pl.TailAt(p, p.cur, level) or 0
    if not pick then
      local wins = back + DR.Search.K.NEAR_TIE < on
      local d = math.abs(on - back) / 60
      pick = { key = key, back = wins or nil, line = wins
        and format("back to %s: %d %s, ~%s XP in ~%d min with the trip out; +%.1f min to 60 if you go on", zone, n,
          n == 1 and "quest" or "quests", fmtInt(xp), floor(sec / 60 + 0.5), d)
        or format("leave %s: +%.1f min to 60 if you hearth back for its %d %s", zone, back > on and d or 0, n,
          n == 1 and "quest" or "quests") }
      p.awayPick = pick
      Pl.Log("away", pick.line, p)
    end
    if pick.back then
      local s = { type = "HEARTH", node = "hearth", minutes = NK.HEARTH_SEC / 60, pen = NK.HEARTH_PEN, mkey = "move:hearth",
        move = "hearth", to = bind.name or zone, tp = from, note = pick.line }
      s.line = format("Hearthstone to %s", s.to)
      table.insert(route.steps, 1, s)
      lv.sec, lv.hereLine = lv.sec + NK.HEARTH_SEC + NK.HEARTH_PEN, pick.line
      return route, pick.line
    end
  elseif why ~= "questie" and not req.unready then -- (Questie not ready: asked again at the next plan)
    p.awayPick = { key = key } -- (only a grind left there)
  end
  Pl.SetPricedEnd(p, p.cur, ended)
  return nil, pick and pick.line
end
