-- The "Raids" family of the Plans page (#1237): a plan to the door of each raid Forever has opened, and the closed raids
-- greyed with their reason. The plans are DR.RaidPlans (RaidPlansData.lua, tools/raid_plans.py).
local _, DR = ...
local format, tostring, ipairs = string.format, tostring, ipairs

local rows = {} -- per side, made once
local function list(faction)
  local f = tostring(faction or ""):sub(1, 1)
  if rows[f] then return rows[f] end
  local out = {}
  for _, p in ipairs(f ~= "" and DR.RaidPlans or {}) do
    if p.side:find(f, 1, true) then
      out[#out + 1] = { id = p.id, name = p.name, v = p.v, available = p.available, why = p.why,
        detail = p.v and format("level %d raid: %s", p.level, p.unlocks) or "raid" }
    end
  end
  rows[f] = out
  return out
end

DR.Plans.AddFamily("raid", "Raids", "to the door, with the quests for it; bring a raid group", list)
