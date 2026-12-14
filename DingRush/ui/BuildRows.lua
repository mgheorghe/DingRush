-- UI, part 4b (#153): the no-data, setup, buff and death rows, the ETA.
local _, DR = ...
local UI = DR.UI
local format, floor, max, min = string.format, math.floor, math.max, math.min
local DOT, OBJECTIVE_COLOR = UI._.DOT, UI._.OBJECTIVE_COLOR
local whereAt = UI._.whereAt
-- #9: neither Questie nor the DingRush data plugin: a route you have still runs, but the live router can't plan. The
-- NOW card's top row says so (unless an XP buff has the row); hover: what to install. UI.noDataOff skips it (tests).
function UI.NoDataRow(rows)
  if UI.noDataOff then return end
  if type(rows.buff) == "string" and rows.buff ~= "" then return end
  local RP = DR.Replan
  if not (RP and RP.LiveCan) then return end
  local ok, can = pcall(RP.LiveCan, RP)
  if not ok or can then return end
  local line = DR.Data and DR.Data.NEEDS_LINE or "Install Questie or the DingRush data plugin for live re-planning"
  rows.buff, rows.buffKind = "|cffff9040" .. line .. "|r", "nodata"
  rows.short.buff = { "|cffff9040Install Questie for live re-planning|r" }
  rows.tips.buff = { { title = "No live re-planning" },
    "DingRush follows the route it has (a planner route or a warm start), but planning one here, in the game, needs "
      .. "Questie (QuestieDB) or the DingRush data plugin (the DingRush_Data folders, built by tools/plugin.py).",
    "Install one, then exit and restart the game." }
end

-- #148: the setup a fresh or low character still needs (Setup.lua: professions to pick up, the class and
-- weapon trainers, the pattern buys the route folds in), each with when the route gets there, as NEXT rows
-- under the next row: rows.setup1.. with their shorter forms and hovers; rows.setupItems the items.
function UI.SetupRows(rows)
  local S = DR.Setup
  if not (S and S.Rows) then return end
  local ok, list = pcall(S.Rows, S)
  if not ok then DR:Error("ui setup", list) return end
  rows.setupItems = list
  for k, key in ipairs(UI.SETUP_ROWS) do
    local it = list[k]
    if it then
      rows[key] = "|cffc8c8be" .. tostring(it.text) .. "|r"
      local short = {}
      for _, t in ipairs(type(it.short) == "table" and it.short or {}) do short[#short + 1] = "|cffc8c8be" .. t .. "|r" end
      rows.short[key] = short
      rows.tips[key] = it.tips
    else
      rows[key] = ""
    end
  end
end

-- #148: the menu of a setup row: "Do this now" (it becomes the NOW action until done or dismissed), and
-- "Back to the route" while one is NOW.
function UI.SetupMenuEntries(it)
  local out = {}
  local S = DR.Setup
  if type(it) == "table" and type(it.menu) == "table" then -- #172: the bank alt rows have their own
    out[#out + 1] = { title = true, text = tostring(it.title or it.label or "") }
    for _, e in ipairs(it.menu) do out[#out + 1] = e end
    return out
  end
  if type(it) == "table" then
    out[#out + 1] = { title = true, text = tostring(it.title or it.label or "") }
    out[#out + 1] = { key = "now", text = "Do this now", func = function() if S then S:Promote(it) end end }
  end
  local p = S and S.promoted
  if p then
    out[#out + 1] = { key = "back", text = format("Back to the route (%s)", tostring(p.label)),
      func = function() S:Back("back") end }
  end
  return out
end

function UI:SetupClick(key, owner)
  local k = tonumber(tostring(key):match("^setup(%d)$"))
  local it = k and self.last and type(self.last.setupItems) == "table" and self.last.setupItems[k]
  if not it then return nil end
  if DR.RecUI then DR:RecUI("setup-menu", it.key) end
  return self:ShowMenu(owner or self.frame, UI.SetupMenuEntries(it))
end

-- #143: an XP buff to use now (XPBuff.lua's offer) is the buff row on top of the NOW card, green, with the item's
-- button (left-click uses it, right-click: not for 30 min); hover: the buff. A BUFF step's Use row has it already.
function UI.BuffRow(rows)
  local XB = DR.XPBuff
  local o = XB and XB.offer
  if type(o) ~= "table" or type(o.text) ~= "string" or o.text == "" then return end
  if type(rows.buff) == "string" and rows.buff ~= "" then return end
  rows.buff, rows.buffKind = "|cff80ff80" .. o.text .. "|r", "xpbuff"
  local ok, tl = pcall(XB.TipLines, XB, o)
  if ok and type(tl) == "table" then rows.tips.buff = tl elseif not ok then DR:Error("ui buff tip", tl) end
  local short = o.text:gsub(" for [%d%.]+ %a+$", "")
  if short ~= o.text then rows.short.buff = { "|cff80ff80" .. short .. "|r" } end
end

-- #135: dead or a ghost, the main tile is the way back to life (Death.lua): "Release spirit", then the
-- cheaper of the corpse run and the spirit healer, the other on the next row with the time between
-- them, and the tip row says the route waits. Fills rows and returns true; false while alive.
function UI.DeathRows(rows, Nav)
  local D = DR.Death
  if not (D and D.Rows) then return false end
  local ok, t = pcall(D.Rows, D, Nav)
  if not ok then DR:Error("ui death", t) return false end
  if type(t) ~= "table" then return false end
  rows.death = t.state
  rows.title = "|cffff6050" .. tostring(t.title or "") .. "|r"
  -- the place and distance; the run's time is the title's (a ghost's speed), not the walking estimate
  rows.where = (t.map and t.x and t.y) and (whereAt(Nav, t.map, t.x, t.y, nil):gsub(DOT .. "~[^ ]+$", "")) or ""
  rows.what = (t.what and t.what ~= "") and ("|c" .. OBJECTIVE_COLOR .. t.what .. "|r") or ""
  rows.next = (t.next and t.next ~= "") and ("|cffc0c0c0" .. t.next .. "|r") or ""
  rows.tips.next = t.tips
  rows.tips.title = t.tips
  rows.tip, rows.tipColor = tostring(t.tip or ""), "9a9a9a"
  rows.short.where = UI.ShortWhere(rows.where)
  rows.short.tip = UI.ShortTip(rows.tip)
  local okB, b = pcall(UI.BarValues, Nav)
  if okB then rows.bar = b end
  if Nav and Nav.route then rows.levelUp = UI.LevelUpText(Nav) end
  return true
end

-- "level up in 2h45m" for the header: XP to the next level over UI.LevelUpRate. Recomputed at most every
-- UI.CoreK.LEVELUP_EVERY s and blended with the previous estimate counted down, so it doesn't jump with each kill.
-- Empty at max level or without a rate.
function UI.FmtETA(sec)
  local m = sec / 60
  if m < 1 then return "<1m" end
  if m < 15 then return floor(m + 0.5) .. "m" end
  local r = floor(m / 5 + 0.5) * 5 -- 5-minute steps from a quarter hour on
  if r < 60 then return r .. "m" end
  if r >= 600 then return floor(r / 60 + 0.5) .. "h" end
  if r % 60 == 0 then return floor(r / 60) .. "h" end
  return format("%dh%02dm", floor(r / 60), r % 60)
end

-- The pace row's "Plan" number: the plan's XP an hour (DR.PlanXPH: the current stay's, else the band's P50).
function UI.PlanXPH(Nav)
  return DR.PlanXPH(Nav.route)
end

-- The level-up XP/h and its source: "pace" (your last 30 active minutes), "session" (when they are a town window: under
-- 30 % of the plan's), "blend", "plan" or "median"; nil without one. The plan's rate counts only early in a session
-- (#158), blended into yours over UI.CoreK.LEVELUP_OWN_MIN active minutes.
function UI.LevelUpRate(Nav)
  local r = Nav.route or {}
  local plan = UI.PlanXPH(Nav)
  local own, src = Nav.Pace30 and Nav:Pace30(), "pace"
  local sxph, activeMin = Nav:Pace()
  activeMin = max(0, tonumber(activeMin) or 0)
  if own and plan and plan > 0 and own < 0.3 * plan then
    own = (activeMin >= 5 and sxph and sxph >= 0.3 * plan) and sxph or nil
    src = "session"
  end
  if own and own > 0 then
    if plan and plan > 0 and activeMin < UI.CoreK.LEVELUP_OWN_MIN then
      local w = activeMin / UI.CoreK.LEVELUP_OWN_MIN
      return (1 - w) * plan + w * own, "blend"
    end
    return own, src
  end
  if plan and plan > 0 then return plan, "plan" end
  local x = type(r.xph) == "table" and r.xph or {}
  local median = tonumber(x.median)
  if median and median > 0 then return median, "median" end
  return nil
end

function UI.LevelUpText(Nav)
  local lvl = Nav.MyLevel and Nav.MyLevel() or nil
  local maxLevel = GetMaxPlayerLevel and DR.Plain(GetMaxPlayerLevel())
  if type(maxLevel) ~= "number" or maxLevel <= 1 then maxLevel = 60 end
  if not lvl or lvl >= maxLevel then UI.lvlEst = nil return "" end
  local now = GetTime()
  local e = UI.lvlEst
  if e and e.level == lvl and now - e.t < UI.CoreK.LEVELUP_EVERY then return e.text end
  local rate, src = UI.LevelUpRate(Nav)
  local need = max(0, (Nav.MyXPMax() or 0) - (Nav.MyXP() or 0))
  if not rate or need <= 0 then
    UI.lvlEst = { t = now, level = lvl, text = "" }
    return ""
  end
  local sec = need / rate * 3600
  -- the median and plan rates come from the plan's average mix; your pace already is real time
  local R, c = DR.Router, type(Nav.route) == "table" and Nav.route.calib
  if src ~= "pace" and src ~= "session" and R and R.CalibFor and type(c) == "table" and tonumber(c.factor) and tonumber(c.factor) > 0 then
    local cur = Nav.Current and Nav:Current()
    if cur and cur.type then sec = sec * R:CalibFor(cur.type, Nav.route) / tonumber(c.factor) end
  end
  if e and e.level == lvl and e.sec then
    sec = 0.7 * max(0, e.sec - (now - e.t)) + 0.3 * sec -- the old estimate, counted down, keeps most weight
  end
  local text = sec < 100 * 3600 and ("level up in " .. UI.FmtETA(sec)) or ""
  UI.lvlEst = { t = now, level = lvl, sec = sec, text = text }
  return text
end

