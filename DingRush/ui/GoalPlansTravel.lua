-- Goal plans, part 4 (#1239): the family `travel`: every flight point of a continent your side has, and the quest lines
-- that end in a bag bigger than one you carry. Goals: the taxi map's known nodes, the quest.
local _, DR = ...
local Goals, PC, Nav, Plans = DR.Goals, DR.PlanCode, DR.Nav, DR.Plans

local format, tonumber, ipairs, min = string.format, tonumber, ipairs, math.min
local K = {
  FP_LEVEL = 50, -- ESTIMATE: from here quests and dungeons send you to every part of both continents
}
Goals.TravelK = K
local HIGH = { [2859] = "This flight master stands high above the ground" } -- (tools/goal_plans.py HIGH)
local CONTINENTS = { { 1414, "Kalimdor", "kalimdor" }, { 1415, "the Eastern Kingdoms", "eastern-kingdoms" } }

-- The flight points of a continent you do not know yet, each until the taxi map shows it as known
local function flights(c)
  local _, _, rest = PC.TaxiCount(c[1])
  local steps = {}
  for _, f in ipairs(rest) do
    steps[#steps + 1] = { t = "goto", name = f[6], npc = f[1], map = f[2], x = f[3], y = f[4], hint = HIGH[f[1]],
      till = { t = "fp", name = f[6] } }
  end
  if #steps == 0 then return nil, "you know every flight point there" end
  return { v = PC.VERSION, name = "Every flight point of " .. c[2], order = "router", goal = { t = "taxi", map = c[1] }, steps = steps }
end

-- The slots of your smallest bag (0: an empty bag slot), or of the reagent bag
local function smallest(reagent)
  local C = _G.C_Container
  local f = C and C.GetContainerNumSlots or _G.GetContainerNumSlots
  if not f then return 0 end
  if reagent then return tonumber(f(5)) or 0 end
  local n = tonumber(f(1)) or 0
  for bag = 2, 4 do n = min(n, tonumber(f(bag)) or 0) end
  return n
end
Goals.extra.travel = function(p) return p.bag > smallest(p.reagent) end

Plans.AddFamily("travel", "Travel and bags", "flight points and bags from quests", function(faction)
  local out = {}
  if (tonumber(Nav.MyLevel()) or 0) >= K.FP_LEVEL then
    for _, c in ipairs(CONTINENTS) do
      local n, all = PC.TaxiCount(c[1])
      if all > n then
        out[#out + 1] = { id = c[3], name = "Every flight point of " .. c[2],
          detail = format("you know %d of %d", n, all), make = function() return flights(c) end }
      end
    end
  end
  for _, e in ipairs(Goals.Curated("travel", faction)) do out[#out + 1] = e end
  return out
end)
