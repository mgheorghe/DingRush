-- DingRush: the planner's per-spec knobs (#598): raceCrowd from tagging, aoeKills from AoE, death risk from survivability.
-- By class and talent tree; the global value when the spec is unknown; the Warrior is the reference. All ESTIMATE (the
-- risk's shape is gear/Cast.lua's DEATH_SAFE, DEATH_SPAN and PET_HOLD: health lost per kill against the Warrior's).
local _, DR = ...
local ST = { size = 0 }
DR.SpecTraits = ST

local max, min = math.max, math.min
local type, tonumber, pairs, ipairs, tostring = type, tonumber, pairs, ipairs, tostring

ST.K = {
  TAG_REF = 3,    -- s: the reference spec's time to tag a contested mob (run in to melee range)
  SURV_MIN = 0.4, -- the least survivability counted (a spec against its class's leveling tree, #590)
  SURV_MAX = 2.5, -- the most
  AOE_NONE = 0.5, -- the party share of a spec with no AoE: one mage's pulls of the mage party's two
  MY_SEC = 10,    -- s: the player's own multiplier is read again after this (a talent change shows within it)
  TANK_LOOP = 1.5, -- #797: a tank spec's share of the grind's kill-loop excess (PlanSearch.K.grindLoop - 1)
}

-- tag: seconds to tag a mob another player is walking to (range in yd; an instant opener is its cast time);
-- aoe: share of a mage party's AoE kills an hour the spec brings (frost mage 1, none ST.K.AOE_NONE);
-- surv: health lost per kill against the Warrior's (1), the larger the safer (read against the class's tree). ESTIMATE all.
local T = {
  WARRIOR = { _ = "arms", arms = { tag = 3, range = 5, surv = 1 }, fury = { tag = 3, range = 5, surv = 1 },
    protection = { tag = 3, range = 5, aoe = 0.6, surv = 1.4, tank = true } },
  PALADIN = { _ = "retribution", retribution = { tag = 3, range = 5, surv = 0.95 },
    holy = { tag = 3, range = 5, surv = 0.9 }, protection = { tag = 3, range = 5, aoe = 0.8, surv = 1.25, tank = true } },
  HUNTER = { _ = "beastmastery", beastmastery = { tag = 0.5, range = 35, surv = 0.9 },
    marksmanship = { tag = 0.5, range = 35, surv = 0.85 }, survival = { tag = 0.5, range = 35, surv = 0.85 } },
  ROGUE = { _ = "combat", combat = { tag = 3, range = 5, surv = 0.7 }, assassination = { tag = 3, range = 5, surv = 0.7 },
    subtlety = { tag = 2.5, range = 5, surv = 0.75 } },
  PRIEST = { _ = "shadow", shadow = { tag = 0.8, range = 30, surv = 0.75 },
    holy = { tag = 1.5, range = 30, surv = 0.8 }, discipline = { tag = 1.5, range = 30, surv = 0.8 } },
  MAGE = { _ = "frost", frost = { tag = 1.2, range = 30, aoe = 1, surv = 0.6 },
    fire = { tag = 1.5, range = 30, aoe = 0.8, surv = 0.55 }, arcane = { tag = 1.5, range = 30, aoe = 0.8, surv = 0.55 } },
  WARLOCK = { _ = "affliction", affliction = { tag = 0.5, range = 30, surv = 0.8 },
    demonology = { tag = 0.8, range = 30, aoe = 0.6, surv = 0.85 }, destruction = { tag = 1.5, range = 30, aoe = 0.7, surv = 0.8 } },
  SHAMAN = { _ = "elemental", elemental = { tag = 1.2, range = 30, surv = 0.8 },
    enhancement = { tag = 3, range = 5, surv = 0.95 }, restoration = { tag = 1.5, range = 30, surv = 0.85 } },
  DRUID = { _ = "balance", balance = { tag = 1.2, range = 30, surv = 0.8 }, feral = { tag = 3, range = 5, surv = 1.1 },
    restoration = { tag = 1.5, range = 30, surv = 0.85 } },
}
ST.Table = T

local function norm(tree) return type(tree) == "string" and tree:lower():gsub("[%s_%-]", "") or nil end

-- the spec's row: its tree's, else the class's leveling tree's; nil for an unknown class
function ST.Row(class, tree)
  local c = type(class) == "string" and T[class:upper()] or nil
  if not c then return nil end
  tree = norm(tree)
  return (tree and c[tree]) or c[c._], (tree and c[tree]) and tree or c._
end

-- the active talent tree ("Retribution"), or nil (Role.lua's DR.RoleWait; DR.Role is the role function)
function ST.ActiveTree()
  local R = DR.RoleWait
  local ok, t = pcall(function() return R and R.ActiveTree and R.ActiveTree() end)
  return ok and type(t) == "string" and t or nil
end

-- ST.Value(field, class, tree, global): the spec's field, the global when the spec is unknown or lacks it
function ST.Value(field, class, tree, global)
  local row = ST.Row(class, tree)
  local v = row and tonumber(row[field])
  if v == nil then return global end
  return v
end

-- the race objective's crowd: 1 + (global - 1) x tag time over the reference's; the Warrior's is the global value
function ST.RaceCrowd(class, tree)
  local g = DR.PlanSearch.K.raceCrowd
  local tag = ST.Value("tag", class, tree, nil)
  if not tag then return g end
  return max(1, 1 + (g - 1) * tag / ST.K.TAG_REF) -- (g <= 1: the crowd is off for all)
end

-- a party AoE spot's kills an hour: the global x the spec's share (a spec with no AoE: AOE_NONE)
function ST.AoeKills(class, tree)
  local g = DR.PlanSearch.K.aoeKills
  local row = ST.Row(class, tree)
  if not row then return g end
  return g * (tonumber(row.aoe) or ST.K.AOE_NONE)
end

-- #797: the grind's kill-loop factor: 1 + (grindLoop - 1) x the spec's share (a tank's TANK_LOOP: above its class)
function ST.GrindLoop(class, tree)
  local PS = DR.PlanSearch
  local g = PS and tonumber(PS.K.grindLoop) or 1
  local row = ST.Row(class, tree)
  return max(1, 1 + (g - 1) * (row and row.tank and ST.K.TANK_LOOP or 1))
end

local function surv(class, tree) return max(ST.K.SURV_MIN, min(ST.K.SURV_MAX, ST.Value("surv", class, tree, 1))) end
-- the multiplier on a quest's expected deaths: the class's leveling tree's survivability over the spec's. #590: the
-- class's own death chance is already Model.K.CLASS's row, so only the spec moves it (the class is not counted twice).
function ST.RiskMul(class, tree)
  local c = type(class) == "string" and T[class:upper()] or nil
  if not c then return 1 end
  return surv(class, c._) / surv(class, tree)
end

-- the player's class and tree, read again after MY_SEC (the router asks per candidate quest)
local myC, myTree, myT
local function me()
  local now = GetTime and GetTime()
  if myT and now and now - myT < ST.K.MY_SEC then return myC, myTree end
  local ok, _, c = pcall(UnitClass, "player")
  c = ok and DR.Plain and DR.Plain(c) or c
  myC, myTree, myT = type(c) == "string" and c or nil, ST.ActiveTree(), now
  return myC, myTree
end

-- the player's own risk multiplier (nil class: 1)
function ST.MyRiskMul()
  local c, tree = me()
  return c and ST.RiskMul(c, tree) or 1
end

-- The override table (#598): a Plan.K value by class ("MAGE") or spec ("MAGE.frost") where the model cannot derive
-- it; name = { v = value, why = "the gate table that justifies it (#N)" }. Empty: no knob needs one yet.
ST.Over = {}
ST.Play = {} -- a play's overrides (tools' --plan-k "MAGE.frost.priceRisk=true"; ST.SetOver)

local function overOf(class, tree, name)
  local c = type(class) == "string" and class:upper() or nil
  if not (c and T[c]) then return nil end
  local _, t = ST.Row(c, tree)
  for _, src in ipairs({ ST.Play, ST.Over }) do
    local e = (src[c .. "." .. t] or {})[name]
    if e == nil then e = (src[c] or {})[name] end
    if e ~= nil then return e end
  end
end

-- ST.KOf(name, class, tree, K): the spec's override, else the class's, else K[name] (K: DR.Plan.K)
function ST.KOf(name, class, tree, K)
  local e = overOf(class, tree, name)
  if e ~= nil then return e.v end
  K = K or (DR.Plan and DR.Plan.K) or {}
  return K[name]
end

-- the player's own; a value the player set (/dr plan set, DingRushDB.planK) wins over the table
function ST.MyK(name, K)
  local saved = type(DingRushDB) == "table" and type(DingRushDB.planK) == "table" and DingRushDB.planK or nil
  K = K or (DR.Plan and DR.Plan.K) or {}
  if saved and saved[name] ~= nil then return K[name] end
  local c, tree = me()
  return ST.KOf(name, c, tree, K)
end

-- ST.SetOver("MAGE.frost" or "MAGE", name, v): a play's override -> true, or nil and why
function ST.SetOver(key, name, v)
  local c, t = tostring(key):match("^(%u+)%.?(%l*)$")
  if not (c and T[c]) then return nil, "no class " .. tostring(key) end
  if t ~= "" and not T[c][t] then return nil, "no tree " .. tostring(key) end
  key = t ~= "" and (c .. "." .. t) or c
  ST.Play[key] = ST.Play[key] or {}
  ST.Play[key][name] = { v = v, why = "a play's --plan-k" }
  return true
end

function ST.ResetOver() ST.Play = {} end

-- every spec's row for the class sweep: { class, tree, tag, range, aoeKills, raceCrowd, riskMul }
function ST.Rows()
  local out = {}
  for class, c in pairs(T) do
    for tree in pairs(c) do
      if tree ~= "_" then
        local r = c[tree]
        out[#out + 1] = { class = class, tree = tree, tag = r.tag, range = r.range, aoeKills = ST.AoeKills(class, tree),
          raceCrowd = ST.RaceCrowd(class, tree), riskMul = ST.RiskMul(class, tree) }
      end
    end
  end
  table.sort(out, function(a, b) if a.class ~= b.class then return a.class < b.class end return a.tree < b.tree end)
  return out
end
