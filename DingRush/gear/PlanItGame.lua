-- Plan it in the game (#1238): gear/PlanIt.lua's plan for this character, saved in the Plans list and ticked (#1229).
-- /dr gear plan <item link or id>, and the box on the Gear options page (DingRush_Options/ui/GearPage.lua).
local _, DR = ...
local G = DR.GearPlan
local format, tonumber, tostring, type, ipairs, pairs = string.format, tonumber, tostring, type, ipairs, pairs
local PROFS = { "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Leatherworking", "Tailoring", "Cooking", "First Aid", "Mining" }

-- The plan data (DingRush_Gear_Time, loaded on first use); false when the folder is not installed
function G.Load()
  if not DR.GearPlanData then
    local C = _G.C_AddOns
    local load = (type(C) == "table" and C.LoadAddOn) or _G.LoadAddOn
    if type(load) == "function" then DR.Perf.Load(load, "DingRush_Gear_Time") end
  end
  return DR.GearPlanData ~= nil
end

function G.Done(q) return DR.Nav._.turnedIn(q) and true or false end

-- This character, as PlanIt.lua's `who`
function G.Who()
  local _, _, faction = DR.Plan.CharInfo()
  local _, class = UnitClass("player")
  local _, _, race = UnitRace("player")
  local mask = DR.RaceMask(race)
  local who = { side = tostring(faction or ""):sub(1, 1), race = mask > 0 and mask or nil, class = DR.GearClassUse.BIT[class],
    level = DR.Nav.MyLevel(), done = G.Done, have = function(id) return tonumber(DR.Nav._.itemCount(id)) or 0 end,
    knows = DR.Craft._.knownSpell, profs = {}, reps = {} }
  for _, p in ipairs(PROFS) do who.profs[p] = tonumber((DR.Craft.ProfRank(p))) or 0 end -- (it returns the max too)
  for id, r in pairs(DR.Rep and DR.Rep.Standings() or {}) do who.reps[id] = tonumber(r[3]) end
  return who
end

-- Save the plan for an item (a link or an id) and tick it: true and its name, or false and why. kind: the source to start with.
function G.PlanIt(item, kind)
  local id = tonumber(item) or tonumber(tostring(item or ""):match("item:(%d+)"))
  if not id then return false, "no item given" end
  if not G.Load() then return false, "the DingRush_Gear_Time folder is not installed" end
  local PC = DR.PlanCode
  if PC.GoalMet({ t = "item", item = id }) then return false, "you have it already" end
  local called = GetItemInfo and GetItemInfo(id) or "item " .. id
  local v = { v = 1, name = "Get " .. called, order = "router", goal = { t = "item", item = id, name = called }, via = kind, steps = {} }
  local out = DR.PlanPool.Ways.Ask(v) -- (#1581: the goal alone; the pool finds the way and keeps it right)
  if not out.pick then return false, PC.ReasonText(out.reason) end
  local name, why = v.name, nil
  for _, p in ipairs(PC.Saved()) do if p.gear == id then name = p.name end end -- (a plan of it, renamed or not)
  local i, p = PC.Find(name)
  if p and p.gear ~= id then name = format("%s (%d)", name, id) end -- (never over a plan of the player's own)
  local code
  code, why = PC.Encode(v)
  if code then i, why = PC.Save(name, code) end
  if not (code and i) then return false, tostring(why) end
  PC.Saved()[i].gear = id
  for _, e in ipairs(DR.Plans.List()) do
    if e.pid == "custom:" .. name then
      local ok, no = DR.Plans.Tick(e)
      if not ok then return false, format("saved as %s, not ticked: %s", name, tostring(no)) end
      return true, name
    end
  end
  return false, "saved as " .. name .. ", not ticked"
end

function G.Say(item)
  local ok, text = G.PlanIt(item)
  DR.Print(ok and format("%s: saved in your Plans and ticked", text) or "no plan: " .. tostring(text))
  return ok
end

local prev = DR.commands and DR.commands.gear
DR.commands = DR.commands or {}
function DR.commands.gear(rest)
  local item = type(rest) == "string" and rest:match("^%s*[Pp][Ll][Aa][Nn]%s+(.+)$")
  if item then return G.Say(item) end
  if prev then prev(rest) end
  if tostring(rest or ""):match("^%s*$") then DR.Print("/dr gear plan <item link or id>: a plan to get that item") end
end
