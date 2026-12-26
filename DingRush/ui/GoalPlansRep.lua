-- Goal plans, part 3 (#1239): the family `rep`: a faction you have met, to its next standing that opens gear you can use
-- (DingRush_Gear_Time/RepGear.lua). The steps are /dr rep's own list (Rep.Plan), the hours the Gear page's (#1211).
local _, DR = ...
local Goals, PC, Rep, Nav, Plans, GearSrc = DR.Goals, DR.PlanCode, DR.Rep, DR.Nav, DR.Plans, DR.GearSrc

local format, tostring, tonumber, ipairs, pairs, floor = string.format, tostring, tonumber, ipairs, pairs, math.floor
local K = {
  LEVEL = 20,  -- the lowest level of RepGear.lua's gear: under it the data is not loaded
  SHOW = 2,    -- items a row names
}
Goals.RepK = K
local BIT = { WARRIOR = 1, PALADIN = 2, HUNTER = 4, ROGUE = 8, PRIEST = 16, SHAMAN = 64, MAGE = 128, WARLOCK = 256, DRUID = 1024 }

-- The next standing above st that opens gear for this class and level: standing, { item names }
local function nextGear(g, st, bit, level)
  local target, items = nil, {}
  for i = 2, #g do
    local x = g[i]
    if x[1] > st and x[2] <= level and (x[3] == 0 or floor(x[3] / bit) % 2 == 1) and (not target or x[1] == target) then
      target = x[1]
      items[#items + 1] = x[4]
    end
  end
  return target, items
end

local function hours(minutes)
  if minutes < 60 then return format("%d minutes", minutes) end
  return (format("%.1f", minutes / 60):gsub("%.0$", "")) .. " hours"
end

-- Faction id from standing e to target as steps: the quests open now, then the kills. -> payload, or nil and why
local function make(id, name, target)
  local key = tostring(id)
  local e = Rep.Standings()[key]
  if not e then return nil, name .. " is not in your reputation list" end
  local goal = { t = "rep", faction = id, standing = target, name = name }
  local p, steps = Rep.Plan(key, e, target), {}
  for _, x in ipairs(p.quests) do
    local s = { t = "quest", q = x.q }
    if x.item then
      s.n = floor(x.have / x.need) -- a repeatable: the hand-ins your bags hold
      Nav.turned[x.q] = nil -- (handed in this session: it can be done again, as /dr rep has it)
    end
    steps[#steps + 1] = s
  end
  local c = p.camp
  if c then
    local till = math.min(target, c.upto + 1)
    steps[#steps + 1] = { t = "grind", name = Nav.LiveCall and Nav.LiveCall("NpcName", c.npc) or name, mobs = c.mobs, map = c.map, x = c.x,
      y = c.y, radius = 80, each = c.rep, till = { t = "rep", faction = id, standing = till, name = name } }
  end
  if #steps == 0 then return nil, "no quest or kill open to you now gives reputation with " .. name end
  return { v = PC.VERSION, name = format("%s: %s", name, Rep.NAMES[target]), order = "router", goal = goal, steps = steps }
end
Goals.RepPlan = make

Plans.AddFamily("rep", "Reputation", "factions you have met, to the next standing that opens gear for you", function()
  local level, out = tonumber(Nav.MyLevel()) or 0, {}
  if level < K.LEVEL then return out end
  GearSrc.Times() -- (loads DingRush_Gear_Time)
  local _, cls = DR.Plan.CharInfo()
  local all, ctx = Rep.Standings(), { rep = {} }
  for id, g in pairs(DR.RepGear or {}) do
    local e = all[tostring(id)]
    local target, items = nil, nil
    if e then target, items = nextGear(g, e[2], BIT[cls] or 1, level) end
    if target then
      local name = tostring(e[1])
      ctx.rep[g[1]] = Rep.NAMES[e[2]]
      local m = GearSrc.Climb(g[1], Rep.NAMES[target], ctx)
      local more = #items > K.SHOW and format(" and %d more", #items - K.SHOW) or ""
      out[#out + 1] = { id = tostring(id), name = format("%s: %s", name, Rep.NAMES[target]), target = target,
        detail = format("%s now%s: %s%s", Rep.NAMES[e[2]], m and ", about " .. hours(m) or "", table.concat(items, ", ", 1, math.min(K.SHOW, #items)), more),
        make = function() return make(id, name, target) end }
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end)
