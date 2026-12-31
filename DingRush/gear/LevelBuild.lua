-- The leveling build (#1415): the spec you say you level as (setting gear.build), else nil and your talents say it. Every
-- reader of the main gear set's spec, role and talents asks here: Live.MainTree, Live:GearRole, gear/Live.lua's groups.
local _, DR = ...
local B = { AUTO = "talents" }
DR.GearBuild = B

local ipairs, pairs, type, tostring = ipairs, pairs, type, tostring
local N = DR.Names

local function norm(s) return (tostring(s or ""):lower():gsub("[%s_%-]+", "")) end

-- {[class] = {{key = the gear data's spec, tree = the client's talent tree, short = its key in Names.SPECS, role, label}}}
B.LIST = {}
for class, trees in pairs(N.TREES) do
  local list, roles = {}, N.SPEC_ROLES[class]
  B.LIST[class] = list
  if class == "DRUID" then -- two builds in one tree
    list[1] = { key = "Feral", tree = "Feral Combat", short = "feral", role = "dps", label = "Feral cat", word = "cat" }
    list[2] = { key = "Bear", tree = "Feral Combat", short = "feral", role = "tank", label = "Feral bear", word = "bear" }
  end
  for _, tree in ipairs(trees) do
    if tree ~= "Feral Combat" then
      list[#list + 1] = { key = tree, tree = tree, short = tree:lower(), role = roles and roles[tree:lower()] or "dps", label = tree }
    end
  end
end

local function classFile()
  if type(UnitClass) ~= "function" then return nil end
  return DR.Plain((select(2, UnitClass("player"))))
end

-- The setting's options {{value, label}}: this character's class's, or (all) every class's, for the schema
function B.Options(all)
  local out, seen = { { value = B.AUTO, label = "From your talents" } }, {}
  local classes = {}
  for class in pairs(B.LIST) do if all or class == classFile() then classes[#classes + 1] = class end end
  table.sort(classes)
  for _, class in ipairs(classes) do
    for _, b in ipairs(B.LIST[class]) do
      if not seen[b.key] then seen[b.key] = true; out[#out + 1] = { value = b.key, label = b.label } end
    end
  end
  return out
end

-- The setting's value for a typed word ("bear", "feral cat", "beast mastery", "auto"), nil when the class has no such build
function B.Parse(text)
  local want = norm(text)
  if want == "auto" or want == B.AUTO then return B.AUTO end
  for _, b in ipairs(B.LIST[classFile() or ""] or {}) do
    if want == norm(b.key) or want == norm(b.label) or want == b.word then return b.key end
  end
end

-- The picked build, a row of B.LIST; nil: from the talents
function B.Pick()
  local GS = DR.GearSettings
  local v = GS and GS.Get("build")
  if v == nil or v == B.AUTO then return nil end
  for _, b in ipairs(B.LIST[classFile() or ""] or {}) do if b.key == v then return b end end
end

local function fits(pick, group)
  local t = norm((DR.Talents.Tree(group)))
  return t ~= "" and (t == norm(pick.tree) or t == pick.short)
end

-- The talent group of the main set, and whether its points are in the picked build's tree: the group in use, or with a
-- pick the other one when only that one fits it
function B.Group()
  local g, pick = DR.Talents.Group(), B.Pick()
  if not pick then return g, false end
  if fits(pick, g) then return g, true end
  local other = 3 - g
  if DR.Talents.Groups() >= 2 and fits(pick, other) then return other, true end
  return g, false
end

-- The pick changed: what the gear readers keep by the talents goes, the role you queue as and the trainer's want list are read again
function B.Changed()
  local T, M, R = DR.GearTip, DR.GearMath, DR.RoleWait
  if T then T.specGen = T.specGen + 1 end
  if M and M.ClearCache then M.ClearCache() end
  if R and R.Changed then R:Changed() end
  if DR.Train and DR.Train.BuildChanged then DR.Train.BuildChanged() end
end
