-- Replan (#483): a drop item the helper buys and mails ahead instead of its hunt (DR.Market.Stage).
local _, DR = ...
local Replan = DR.Replan
local max = math.max
local COST, HUNT = Replan._.COST, Replan._.HUNT

-- the seconds n kills of these mobs take, less their XP at the router's price (what a buy forgoes); #678: + their deaths
function HUNT.FarmSec(ids, n, level, ql, party)
  local lo, hi, elite, k = 0, 0, false, 0
  for _, id in ipairs(ids) do
    local a, b, e = COST.Mob(id)
    if a then lo, hi, k = lo + a, hi + b, k + 1; if e then elite = true end end
  end
  local ml = k > 0 and (lo + hi) / (2 * k) or ((ql or 0) > 0 and ql or level)
  local s1, pd, xp = COST.Kill(level, ml, elite, party or 1)
  local rate = DR.Plan.XPRate(level, "router", nil, DR.Router._.xpFor(level)) -- #530: the XP price (#262); no plan: this level's own XP
  local sec = n * max(0, s1 - (xp or 0) / max(1e-6, rate or 0))
  if not HUNT.FARM_RISK then return sec end
  pd = COST.MobsPD(level, ids, party or 1) or pd * DR.SpecTraits.MyRiskMul() -- (the hunt's own p(death), ReplanSpot)
  return sec + COST.RiskSec(n * pd, nil, level)
end

-- Staged: drops the places the item added past m0 / l0 and adds its part, returns the buy's seconds; else nil
function HUNT.Staged(q, item, n, kills, ids, name, level, ql, party, mobs, m0, loot, l0, parts)
  local MK = DR.Market
  local st = MK and MK.Stage and MK.Stage(q, item, n, HUNT.FarmSec(ids, kills, level, ql, party), level, name)
  if not st then return nil end
  for i = #mobs, m0 + 1, -1 do mobs[i] = nil end
  for i = #loot, l0 + 1, -1 do loot[i] = nil end
  parts[#parts + 1] = { kind = "staged", name = name or "item", n = n, sec = st.sec, kills = 0, id = item }
  return st.sec
end
