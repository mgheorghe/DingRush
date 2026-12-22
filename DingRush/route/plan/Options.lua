-- Plan, the options' ledger (#260; docs/ALGORITHM.md 4.6): every preference on is an option with its cost in seconds to 60,
-- from the plan's own numbers (plan.atlas.opt, the gathering re-time, profession walks, side budget, class quests, mount goal).
-- Read-only on the plan record; shown by the Plan page, /dr plan options, the settings page and tests/block_premise76.lua.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local Plan = DR.Plan
local floor, abs = math.floor, math.abs
local format, ipairs, type, tonumber, tostring = string.format, ipairs, type, tonumber, tostring

-- The Atlas's options (plan.atlas.opt's keys) in the ledger's order: id, name, what it does.
local PK = DR.PlanSearch and DR.PlanSearch.K or {}
Plan.OPTIONS = {
  { id = "home", name = "Home continent first",
    tip = format("Below level %d (the Undead: 18) a stay on another continent costs %d h in the plan search's score. "
      .. "Built into the Atlas plan; its cost is the search with it off.", PK.homeLevel or 20, (PK.homeSec or 14400) / 3600) },
  { id = "start", name = "Start zone first",
    tip = format("Below level %d a stay outside the start zone costs %d h in the plan search's score. Built into the "
      .. "Atlas plan; its cost is the search with it off.", PK.startLevel or 10, (PK.startSec or 7200) / 3600) },
  { id = "dungeons", name = "Dungeon stages",
    tip = "The Atlas plan with dungeon stages (dungeons \"Every one once\", or your group wait measured) against the "
      .. "plan without them." },
}

-- Seconds to 60 in words: "+5.2 h to 60", "+25 min to 60", "saves 1.5 h to 60", "nothing on this plan".
function Plan.OptionCostText(sec)
  sec = tonumber(sec) or 0
  local a = abs(sec)
  if a < 60 then return "nothing on this plan" end
  local t = a < 3600 and format("%d min", floor(a / 60 + 0.5)) or (Plan.Hours(a / 3600) .. " h")
  return (sec > 0 and "+" or "saves ") .. t .. " to 60"
end

-- The Atlas's costs of plan p: plan.atlas.opt, else (a plan taken from a plugin built before #260, the same build)
-- the plugin's record, read once a plan and kept in plan.atlas.opt. -> the table or nil
local tried = setmetatable({}, { __mode = "k" })
local function atlasOpt(p)
  local a = type(p) == "table" and type(p.atlas) == "table" and p.atlas
  if not a then return nil end
  if type(a.opt) == "table" then return a.opt end
  if tried[p] or not (Plan.AtlasPlan and p.faction and p.key) then return nil end
  tried[p] = true
  local ok, ap, build = pcall(Plan.AtlasPlan, p.faction, p.key)
  if ok and type(ap) == "table" and type(ap.opt) == "table" and (build == nil or build == p.srcMade) then
    a.opt = ap.opt
  end
  return a.opt
end
Plan.AtlasOpt = atlasOpt

-- This route build's class-quest seconds (#260 P10). V6Build starts one; the grey gate adds a quest it keeps only
-- because class quests are on. Nil until a build has looked.
function Plan.ClassKeepBegin() Plan.classKeep = 0 end
function Plan.NoteClassKeep(sec)
  sec = tonumber(sec)
  if Plan.classKeep == nil or not sec or sec <= 0 then return end
  Plan.classKeep = Plan.classKeep + sec
end

local APPETITE_NAME = { only = "Level only", level = "Level first", balanced = "Balanced", complete = "Complete" }

local function planLeft(p)
  if type(p.eta) == "table" and tonumber(p.eta.sec) then return tonumber(p.eta.sec) end
  if tonumber(p.eta) then return tonumber(p.eta) end
  local s, stays = 0, p.stays
  if type(stays) == "table" then
    for i = 1, #stays do s = s + (tonumber(type(stays[i]) == "table" and stays[i].sec) or 0) end
  end
  return s > 0 and s or nil
end

local function row(id, name, sec, tip, flags)
  flags = flags or {}
  return { id = id, name = name, sec = sec or 0, tip = tip, upto = flags.upto, unpriced = sec == nil }
end

-- The walks still to learn the class's pair (and First Aid and Fishing while low): one town errand each. -> seconds,
-- true when Plan professions is on.
function Plan.LearnSec()
  if DR.Pref and DR.Pref("professions") == false then return nil, false end
  local P = DR.ProfPick
  if not (P and P.ToLearn) then return nil, true end
  local level = (DR.U and DR.U.level and DR.U.level()) or 1
  local class
  if UnitClass then
    local okC, _, file = pcall(UnitClass, "player")
    class = okC and type(file) == "string" and file:upper() or nil
  end
  local okL, list = pcall(P.ToLearn, DR.Live and DR.Live.profs, class, level)
  if not okL or type(list) ~= "table" then return nil, true end
  return #list * ((Plan.GATHER_K and Plan.GATHER_K.errandSec) or 60), true
end

-- The side-budget room of the hours left, when appetite prices side progress above nothing. -> seconds, the choice.
function Plan.AppetiteSec(p)
  if not (DR.Appetite and DR.SideBudget) then return nil, nil end
  local name, alpha = DR.Appetite()
  if not alpha or alpha <= 0 then return nil, name end
  local left = planLeft(p)
  if not left or left < 60 then return nil, name end
  return DR.SideBudget() * left, name
end

-- Seconds the class-quest protections add on this build, or nil when not measured yet. -> seconds, true when the
-- option is on.
function Plan.ClassQuestSec(p)
  if DR.Pref and DR.Pref("classQuests") == false then return nil, false end
  local o = atlasOpt(p)
  if o and tonumber(o.class) then return tonumber(o.class), true end
  if Plan.classKeep == nil then return nil, true end
  return Plan.classKeep, true
end

-- A mount goal's extra seconds: nothing when the re-time already buys the mount because it pays, else the seconds it
-- adds. -> seconds, true when a goal is set.
function Plan.MountGoalSec(p)
  if not (DR.MountBy and DR.MountBy()) then return nil, false end
  local tl = type(p) == "table" and type(p.tools) == "table" and type(p.tools.list) == "table" and p.tools.list
  local mt = tl and tl.mount
  if type(mt) ~= "table" or mt.payback == nil then return nil, true end
  if mt.done or mt.pays then return 0, true end
  local back = tonumber(mt.payback) or 0
  return back < 0 and -back or 0, true
end

-- The options on for plan p: {id, name, sec (to 60; below 0 saves), tip} each, in the ledger's order; {} with none.
-- upto: a ceiling (the appetite's room), left out of the total. unpriced: on, and this plan has no number yet.
function Plan.Options(p)
  local out = {}
  if type(p) ~= "table" then return out end
  local o = atlasOpt(p) or {}
  for _, d in ipairs(Plan.OPTIONS) do
    local s = tonumber(o[d.id])
    if s then out[#out + 1] = { id = d.id, name = d.name, sec = s, tip = d.tip } end
  end
  for _, prof in ipairs(Plan.GATHER_K and Plan.GATHER_K.profs or NO_LIST) do
    local c = Plan.GatherPlan and Plan.GatherPlan(p, prof)
    if c and tonumber(c.sec) then
      out[#out + 1] = { id = "gather:" .. prof, name = prof .. " on the curve", sec = tonumber(c.sec),
        tip = "Keeping " .. prof .. " up with your level: its nodes on the way, catch-up farms and trainer walks "
          .. "(Settings: its pace; \"No opinion\" on a learned gathering profession is on the curve)." }
    end
  end
  local learn, learnOn = Plan.LearnSec()
  if learnOn then
    out[#out + 1] = row("learn", "Learn the class professions", learn,
      "Plan professions is on: a walk inside a town stop for each profession still to learn (the class's pair, and "
        .. "First Aid and Fishing below 20). Leveling a gathering profession is its own line.")
  end
  local asec, aname = Plan.AppetiteSec(p)
  if aname and APPETITE_NAME[aname] and aname ~= "only" then
    out[#out + 1] = row("appetite", "Appetite, " .. APPETITE_NAME[aname], asec,
      "Level only prices side progress at nothing, so that plan is the fastest. Any other appetite lets side work "
        .. "take up to the side budget of the hours left (10% of play, 5% more a goal, 30% at most). This is that "
        .. "room, not a measured spend.", { upto = true })
  end
  local csec, con = Plan.ClassQuestSec(p)
  if con then
    out[#out + 1] = row("class", "Do the class quests", csec,
      "On: a class quest the price would drop is kept, and these are the seconds it takes past the gate on this "
        .. "build of the route. Off: a class quest is priced like any other quest.")
  end
  local msec, mon = Plan.MountGoalSec(p)
  if mon then
    out[#out + 1] = row("mount", "Mount by a level", msec,
      "A mount the plan already buys because it saves time costs nothing more. One that does not pay, kept because "
        .. "the goal says so, costs the seconds the re-time says it adds.")
  end
  return out
end

-- The options' total in seconds to 60: the Atlas's together (opt.none, not their sum: they overlap) and the rest.
function Plan.OptionsTotal(p, list)
  list = list or Plan.Options(p)
  local o, sum, atlas = atlasOpt(p) or {}, 0, false
  for _, e in ipairs(list) do
    if e.unpriced or e.upto then -- a ceiling, or no number yet: not in the sum
    elseif e.id == "home" or e.id == "start" then atlas = true
    else sum = sum + e.sec end
  end
  if atlas then sum = sum + (tonumber(o.none) or 0) end
  return sum
end

-- The ledger's lines: a head, one line an option ("  Home continent first: +1.3 h to 60"), the total; nil with none.
function Plan.OptionLines(p)
  local list = Plan.Options(p)
  if #list == 0 then return nil end
  local out = { { text = "Options (each one's cost in hours to 60; all off is the fastest plan)",
    tip = "The best plan is the fastest; each option on is a choice that costs time, priced on the plan's own numbers." } }
  for _, e in ipairs(list) do
    local words = e.unpriced and "not measured on this plan" or Plan.OptionCostText(e.sec)
    if e.upto and not e.unpriced and (tonumber(e.sec) or 0) >= 60 then words = "up to " .. words:gsub("^%+", "") end
    out[#out + 1] = { text = "  " .. e.name .. ": " .. words, tip = e.tip, id = e.id }
  end
  if #list > 1 then
    out[#out + 1] = { text = "  All of them: " .. Plan.OptionCostText(Plan.OptionsTotal(p, list)) }
  end
  return out
end

-- {id = seconds} of the options on (the marathon's play record, #260).
function Plan.OptionSecs(p)
  local out = {}
  for _, e in ipairs(Plan.Options(p)) do if not e.unpriced then out[e.id] = floor(e.sec + 0.5) end end
  local o = atlasOpt(p)
  if o and tonumber(o.none) then out.none = floor(tonumber(o.none) + 0.5) end
  return out
end

-- One option of plan p (nil: the plan in hand), or nil.
function Plan.OptionById(p, id)
  for _, e in ipairs(Plan.Options(p or (Plan.Get and Plan.Get()))) do
    if e.id == id then return e end
  end
end

-- Hours on a checkbox label (#260). The control's refresh keeps the number current.
local function stamp(c, base, id)
  local fs = c and c.frame and (rawget(c.frame, "Text") or rawget(c.frame, "text"))
  if not (fs and fs.SetText and c.refresh) then return end
  local prev = c.refresh
  c.refresh = function()
    prev()
    fs:SetText(base .. (Plan.OptionWords(id) or ""))
  end
  c.refresh()
end

-- The cost words on the Plan professions checkbox (c: its control).
function Plan.StampLearn(c) stamp(c, "Plan professions", "learn") end

-- The class-quest row of the Route page (settings/Route.lua).
function Plan.ClassQuestEntry()
  return { kind = "check", label = "Do the class quests", scope = "character",
    tip = "On: a class quest stays when its price would drop it. Off: priced like any other quest.",
    get = function() return not (DR.Pref and DR.Pref("classQuests") == false) end,
    set = function(v) DR.SetPref("classQuests", v) end,
    after = function(c) stamp(c, "Do the class quests", "class") end }
end

-- /dr settings classquests on | off. say prints the result.
function Plan.ClassQuestCmd(arg, onOff, say)
  local v = onOff((arg or ""):lower())
  if v == nil then say("usage: /dr settings classquests on | off") return end
  DR.SetPref("classQuests", v)
  say(DR.Settings.Summary())
end

-- The words beside a settings checkbox (#260): "  (+2 min to 60)", "  (up to 1.0 h to 60)", or "".
function Plan.OptionWords(id)
  local e = Plan.OptionById(nil, id)
  if not e then return "" end
  if e.unpriced then return "  (not measured on this plan)" end
  local words = Plan.OptionCostText(e.sec)
  if e.upto and (tonumber(e.sec) or 0) >= 60 then words = "up to " .. words:gsub("^%+", "") end
  return "  (" .. words .. ")"
end

-- The settings page's rows (Settings.lua calls it with its helpers): the ledger of your plan, refreshed with the page.
-- label(parent, text, font, x, y, w) -> a font string; controls: the page's refresh list. -> the next y
function Plan.OptionsSection(f, y, label, W, controls, rows)
  rows = rows or 12
  label(f, "What your options cost", "GameFontNormal", 12, y)
  y = y - 24
  local lines = {}
  for i = 1, rows do lines[i] = label(f, "", "GameFontHighlightSmall", 32, y - (i - 1) * 18, W - 60) end
  controls[#controls + 1] = { refresh = function()
    local p = Plan.Get and Plan.Get()
    local ls = p and Plan.OptionLines(p) or { { text = "No plan yet, or no option on: the plan is the fastest." } }
    for i, fs in ipairs(lines) do fs:SetText(ls[i] and tostring(ls[i].text) or "") end
  end }
  return y - rows * 18 - 8
end
