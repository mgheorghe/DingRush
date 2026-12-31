-- The stand-in weights (#1047): what a point of each stat is worth in the gear model now, as a weights table over the
-- GetItemStats keys. For what the model cannot read, the second set's keeps and the weapon plans. No hand-written numbers.
local _, DR = ...
local M, GM = DR.GearMath, DR.GearModel

local W = { memo = {}, unit = setmetatable({}, { __mode = "k" }), runs = 0 }
DR.GearStandIn = W

local type, tonumber, tostring, pairs, ipairs, pcall, max = type, tonumber, tostring, pairs, ipairs, pcall, math.max
local format = string.format
local PLUS = { crit = "spell_crit", hit = "spell_hit" } -- one stat on gear for melee and spells (#965)

local SP = DR.Names.KEY.sp
local KEYS = DR.Names.API -- the model's stat per GetItemStats key, the weapon's DPS and the armor with it

local function stampNow()
  local T, GS = DR.GearTip, DR.GearSettings
  local _, cls = UnitClass("player")
  return format("%s:%d:%d:%d:%d", tostring(cls), T and T.specGen or 0, GS and GS.gen or 0, tonumber(UnitLevel("player")) or 0, M.loads or 0)
end

-- What the set is scored for: the main spec's by the settings' mix, a kept tank's or healer's by its role (in a
-- dungeon while the settings say questing), a damage set's questing alone
local function shares(spec, role, set)
  if not set then return (GM.MixNow(nil, spec)) end
  if role ~= "tank" and role ~= "healer" then return { { priority = "questing", w = 1 } } end
  local p = DR.GearSettings and DR.GearSettings.Get("priority")
  return { { priority = p == "raid" and "raid" or "dungeon", w = 1 } }
end

local function work(tree, role, set, pause)
  local spec = GM.SpecOf(tree, role)
  if not spec then return nil end
  W.runs = W.runs + 1
  local pct = {} -- percent of the goal a point
  for _, m in ipairs(shares(spec, role, set)) do
    local ws, goal = GM:Worth(spec, m, pause, role)
    if not (ws and type(goal) == "number" and goal > 0) then return nil end
    for stat, v in pairs(ws) do pct[stat] = (pct[stat] or 0) + m.w * v / goal * 100 end
  end
  -- the unit: the stat worth the most for its item budget counts 1 a point (a weapon's DPS apart)
  local unit = 0
  for stat, cost in pairs(M._.budget) do
    if stat ~= "weapon_dps" and stat ~= "faster_swing" and cost > 0 then unit = max(unit, (pct[stat] or 0) / cost) end
  end
  if unit <= 0 then return nil end
  local out = {}
  for key, stat in pairs(KEYS) do
    local v = (pct[stat] or 0) + (PLUS[stat] and pct[PLUS[stat]] or 0)
    if key == SP and role == "healer" then v = v + (pct.healing or 0) end -- #1290: "damage and healing" (Live.HealerStats)
    if v > 0 then out[key] = v / unit end
  end
  W.unit[out] = unit
  return out
end

-- The weights of a talent tree in a role, or nil (no gear data for the class). Kept until a talent, the level, a gear
-- setting or the class data changes; what is worn moves them little and does not (the model itself sees it at once).
function W.For(tree, role, set)
  local at = stampNow()
  if W.at ~= at then W.at, W.memo = at, {} end
  local key = format("%s|%s|%s", tostring(tree), tostring(role), set and "set" or "")
  local got = W.memo[key]
  if got ~= nil then return got or nil end
  local ok, w
  if W.pause then ok, w = DR.GearRank.PcallY(work, tree, role, set, W.pause) else ok, w = pcall(work, tree, role, set) end
  if not ok then w = nil end
  if W.at == at then W.memo[key] = w or false end
  return w
end

-- The percent of the goal `points` at these weights stand for, or nil (a player's own numbers have no goal)
function W.Percent(w, points) return W.unit[w] and points * W.unit[w] or nil end

-- The weights the bag scan's job will ask for, worked out with its pause (#1012)
function W.Warm(live, pause)
  W.pause = pause
  local _, role = live:GearWeights()
  local GR = DR.GearReview
  if GR and GR.OffspecInfo then GR.OffspecInfo(live) end
  if GR and GR.ExtraInfo then GR.ExtraInfo(live, role) end
  W.pause = nil
end
