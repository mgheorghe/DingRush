-- Dungeon run plans (#1236): a dungeon's whole prep and run for your side, race and class, from RunPlansData.lua (made by
-- tools/run_plans.py, whose head says what a line holds). The Plans page's dungeon row runs it (Plans.Payload).
local _, DR = ...
local RP = {}
DR.RunPlans = RP

local tonumber, tostring, type, ipairs = tonumber, tostring, type, ipairs
local KIND = { [""] = "quest", ["+"] = "pickup", ["*"] = "objective", ["-"] = "turnin" }
local NEED = { k = { "kill", "npc" }, o = { "object", "object" }, t = { "talk", "npc" }, i = { "item", "item" }, q = { "quest", "q" } }

-- Is a quest with the masks behind its id ("c2r5") yours
local function mine(masks, race, class)
  local c, r = tonumber(masks:match("c(%d+)")), tonumber(masks:match("r(%d+)"))
  return (not c or DR.MaskOverlaps(c, class)) and (not r or DR.MaskOverlaps(r, race))
end

local function runStep(line, race, class)
  local key, quests, needs = line:match("^@(%w+) (.-) / (.*)$")
  local e, has = { t = "dungeon", key = key, name = (DR.PlanCode.Dungeon(key) or {}).name or key, quests = {}, needs = {} }, {}
  for q, masks in quests:gmatch("(%d+)(%w*)") do
    q = tonumber(q)
    if mine(masks, race, class) then has[q] = true; e.quests[#e.quests + 1] = q end
  end
  for word in needs:gmatch("%S+") do
    local t, id, rest = word:match("^(%l)(%d+)(.*)$")
    local n = { t = NEED[t][1] }
    n.q = tonumber(rest:match("=(%d+)"))
    n[NEED[t][2]] = tonumber(id)
    n.item, n.n = n.item or tonumber(rest:match(">(%d+)")), tonumber(rest:match("%*(%d+)"))
    if has[n.q] then e.needs[#e.needs + 1] = n end
  end
  return #e.quests > 0 and e or nil
end

-- The payload of a plan's text for a character: the steps that are theirs; nil when no run of the dungeon is left
function RP.Read(text, e, race, class)
  local v = { v = DR.PlanCode.VERSION, name = e.name, order = "router", steps = {}, goal = { t = "quests", quests = {}, taken = {} } }
  local ended, taken, runs = {}, {}, false
  for raw in text:gmatch("[^\n]+") do
    local line, _, hint = raw:match("^([^|]*)(|?)(.*)$")
    local s
    if line:sub(1, 1) == "@" then
      s = runStep(line, race, class)
      runs = runs or s ~= nil and s.key == e.key
    else
      local mark, q, masks = line:match("^([%+%*%-]?)(%d+)(%w*)$")
      if mine(masks, race, class) then
        s = { t = KIND[mark], q = tonumber(q) }
        if s.t == "quest" or s.t == "turnin" then ended[s.q] = true; v.goal.quests[#v.goal.quests + 1] = s.q
        elseif s.t == "pickup" then taken[#taken + 1] = s.q end
      end
    end
    if s then
      if hint ~= "" then s.hint = hint end
      v.steps[#v.steps + 1] = s
    end
  end
  for _, q in ipairs(taken) do if not ended[q] then v.goal.taken[#v.goal.taken + 1] = q end end
  return runs and v or nil
end

-- Dungeon entry e's plan for you, or nil: none for your side or class, or all of it is done (then the plain run is offered)
local memo = {}
function RP.For(e)
  local sides = DR.RunPlansData[e.key]
  if not sides then return nil end
  local _, _, faction = DR.Plan.CharInfo()
  local text = sides[tostring(faction or ""):sub(1, 1)] or sides.AH
  if not text then return nil end
  local _, _, raceID = UnitRace("player")
  local _, _, classID = UnitClass("player")
  if not (tonumber(raceID) and tonumber(classID)) then return nil end
  local m = memo[e.key]
  if not (m and m.text == text and m.race == raceID and m.class == classID) then
    m = { text = text, race = raceID, class = classID, v = RP.Read(text, e, DR.RaceMask(raceID), 2 ^ (classID - 1)) }
    memo[e.key] = m
  end
  if type(m.v) ~= "table" or DR.PlanCode.GoalMet(m.v.goal) then return nil end
  return m.v
end
