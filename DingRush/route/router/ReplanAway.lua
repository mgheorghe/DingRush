-- Replan, part (#1393): off the stay's land with no way back known: your log's quests and the next stay's, or a grind here.
local _, DR = ...
local NO_LIST = {}
local V6 = DR.Replan._.V6
local format, max, tonumber, type, ipairs = string.format, math.max, tonumber, type, ipairs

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
  local route, why = self:LiveBuild(inner)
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
