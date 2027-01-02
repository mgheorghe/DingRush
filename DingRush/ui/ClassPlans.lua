-- Two families of the Plans page (#1238): the dungeon set 2 plan of your class, and your class's quest chains that give gear
-- or an ability. The rows are DR.ClassPlans (ClassPlansData.lua, tools/gear_plans.py); gear/PlanIt.lua makes the steps.
local _, DR = ...
local format, tostring, ipairs = string.format, tostring, ipairs

local function payload(p, left)
  local G = DR.GearPlan
  if not G.Load() then return nil, "the DingRush_Gear_Time folder is not installed" end
  return G.Chain(p, left and G.Done or nil)
end

local function family(fam)
  local rows = {} -- per side, made once
  return function(faction)
    local side = tostring(faction or ""):sub(1, 1)
    if rows[side] then return rows[side] end
    local _, class = UnitClass("player")
    local _, _, race = UnitRace("player")
    local mine, out = DR.RaceMask(race), {}
    for _, p in ipairs(DR.ClassPlans or {}) do
      if p.fam == fam and p.side == side and p.class == class and (not p.races or DR.MaskOverlaps(p.races, mine)) then
        out[#out + 1] = { id = p.id, name = p.name, available = p.available, why = p.why,
          detail = format("from level %d: %s", p.level, p.detail), level = p.level, q = p.q, gives = p.detail,
          make = function(left) return payload(p, left) end }
      end
    end
    rows[side] = out
    return out
  end
end

DR.Plans.AddFamily("set2", "Dungeon set 2", "the quest chain that upgrades your class's first dungeon set", family("set2"))
DR.Plans.AddFamily("class", "Class quests", "your class's quests that give gear or an ability", family("class"))
