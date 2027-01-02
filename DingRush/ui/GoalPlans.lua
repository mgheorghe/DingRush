-- Goal plans, part 1 (#1239): the family `mount` (riding and the class mounts), and what the families prof, rep and travel
-- share. A row shows only when it makes sense for this character; GoalPlansData.lua (tools/goal_plans.py) has the chains.
local _, DR = ...
local Goals = {}
DR.Goals = Goals
local PC, Nav, Plans, Model = DR.PlanCode, DR.Nav, DR.Plans, DR.Model

local format, tonumber, type, ipairs = string.format, tonumber, type, ipairs
local RIDING = "Riding"

-- 1000000 copper -> "100g"
function Goals.Gold(c) return math.floor(c / 10000) .. "g" end
local gold = Goals.Gold
function Goals.Money() return GetMoney and tonumber(GetMoney()) or 0 end

-- The riding you own: 0, 75 (x1.6) or 150 (x2); a speed only seen on the road is no proof
function Goals.RidingRank()
  local f, src = Nav:MountFactor()
  if src ~= "skill" and src ~= "spell" then return 0 end
  return f >= 2 and 150 or f >= 1.6 and 75 or 0
end

-- One more test a family has for its curated chains: extra[family](p) -> false hides the row
local extra = {}
Goals.extra = extra

-- The curated chains of a family for this character (side, level, class, not done, no other of its kind done) as rows
function Goals.Curated(family, faction)
  local out, taken, on = {}, {}, Plans.OnKeys()
  local _, cls = DR.Plan.CharInfo()
  local side, level = faction:sub(1, 1), tonumber(Nav.MyLevel()) or 0
  for _, p in ipairs(DR.GoalPlans) do
    if p.oneof and PC.GoalMet(p.v.goal) then taken[p.oneof] = true end
  end
  for _, p in ipairs(DR.GoalPlans) do
    if p.family == family and p.side:find(side, 1, true) and level >= p.level and (not p.classes or p.classes[cls])
      and not taken[p.oneof] and not PC.GoalMet(p.v.goal)
      and (on["made:" .. family .. ":" .. p.id] or not extra[family] or extra[family](p)) then -- (a ticked row stays)
      out[#out + 1] = { id = p.id, name = p.v.name, detail = p.detail, v = p.v, available = p.available, why = p.why }
    end
  end
  return out
end

---------------------------------------------------------------- mount: riding and the class mounts
-- Riding at your race's trainer. rank: 75 or 150; cost: copper with the mount; least: what the trainer asks at best
local function riding(rank, cost, least)
  local t = DR.GoalPlans.riding[(DR.Plan.CharInfo())]
  if not t then return nil end
  local goal = { t = "skill", prof = RIDING, rank = rank }
  local have = Goals.Money()
  local row = { id = "riding-" .. rank, name = rank > 75 and "Fast riding and mount" or "Riding and your first mount",
    detail = format("about %s with the mount, at %s", gold(cost), t[2]) }
  if have < least then row.available, row.why = false, format("You need %s, you have %s.", gold(least), gold(have)) end
  row.v = { v = PC.VERSION, name = row.name, order = "router", goal = goal, steps = {
    { t = "train", prof = RIDING, npc = t[1], name = t[2], map = t[3], x = t[4], y = t[5], till = goal,
      hint = t[6] and format("Then buy your mount from %s, close by", t[6]) or nil } } }
  return row
end

-- #1583: the row that gets riding to rank (75 or 150); nil: no trainer of your race is known
function Goals.RidingPlan(rank)
  local _, cls = DR.Plan.CharInfo()
  if rank > 75 then return riding(150, Model.EpicCost(cls), Model.EpicCost(cls)) end
  return riding(75, Model.MountCost(cls), Model.MountCost(cls, true))
end

Plans.AddFamily("mount", "Mounts and riding", "While you level, a tick on riding makes it a goal of leveling.", function(faction)
  local _, cls = DR.Plan.CharInfo()
  local level, rank = tonumber(Nav.MyLevel()) or 0, Goals.RidingRank()
  if rank >= 150 then return {} end
  local out = {}
  if (tonumber(Model.MountCost(cls)) or 0) > 0 then
    if rank < 75 then
      out[1] = riding(75, Model.MountCost(cls), Model.MountCost(cls, true))
      local at = Model.TOOLS.MOUNT.level
      if out[1] and level < at then -- #1240: before its level it is a goal of leveling only
        out[1].available, out[1].why = false, format("It opens at level %d.", at)
      end
    elseif rank >= 75 and level >= Model.GOAL.LEVEL then
      out[1] = riding(150, Model.EpicCost(cls), Model.EpicCost(cls))
    end
  end
  for _, e in ipairs(Goals.Curated("mount", faction)) do out[#out + 1] = e end
  return out
end)
extra.mount = function(p) return Goals.RidingRank() < (p.level >= Model.GOAL.LEVEL and 150 or 75) end
