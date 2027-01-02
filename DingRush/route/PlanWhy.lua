-- Why a plan's step can't be done (#1580): the reasons of route/PlanDerive.lua for this character in words, and what a step
-- and a whole code are: open, waits or shut. docs/PLANPOOL.md, "Why not".
local _, DR = ...
local Nav, PC, D = DR.Nav, DR.PlanCode, DR.PlanDerive

local format, tostring, tonumber, type, ipairs = string.format, tostring, tonumber, type, ipairs
local inLog, turnedIn = Nav._.inLog, Nav._.turnedIn
local NONE = {}

---------------------------------------------------------------- not open yet
-- "Blackwing Lair is not open in Forever yet" for a raid or world boss of tools/raids_open.py whose day has not come (the
-- places of gear/NotYetData.lua), else nil
function PC.ShutPlace(name)
  local want, day = tostring(name):lower(), _G.date and _G.date("%Y-%m-%d")
  for _, p in ipairs(DR.GearNotYet and DR.GearNotYet.places or NONE) do
    if p.name:lower() == want and not (p.opens and day and p.opens <= day) then return p.name .. " is not open in Forever yet" end
  end
  return nil
end
function PC.ShutRaid(name) return name and PC.ShutPlace((PC.Dungeon(name) or NONE).name or name) or nil end -- (#1577: by name or key)

---------------------------------------------------------------- the words
local function questName(q) return tostring(Nav.QuestName(q) or ("quest " .. tostring(q))) end
local function factionName(id)
  local e = DR.Rep.Entry(id)
  local f = C_Reputation and C_Reputation.GetFactionDataByID
  local ok, t = pcall(function() return f and f(id) end)
  return tostring(e and e[1] or ok and type(t) == "table" and DR.Plain(t.name) or "faction " .. id)
end
local function standingName(v) -- "Friendly", "Friendly + 500"
  local R, st = DR.Rep, 1
  for i, lo in ipairs(R.FLOOR) do if v >= lo then st = i end end
  return R.NAMES[st], v - R.FLOOR[st]
end
local function needName(v) local n, more = standingName(v); return more > 0 and format("%s + %d", n, more) or n end
function PC.NeedName(r) return format("%s with %s", needName(r.need), factionName(r.faction)) end -- #1583
function PC.SkillName(r) return format("%s %d", r.skill == 762 and "Riding" or tostring(DR.Live._.PROF_LINE[r.skill]), r.need) end -- (the server runs this file alone, #1585)

local SAY = {
  closed = function(r) return r.place and PC.ShutPlace(r.place) or format("%s is not in Forever yet", questName(r.q)) end,
  level = function(r) return format("needs level %d", r.level) end,
  race = function() return "not for your race" end,
  class = function() return "not for your class" end,
  standing = function(r)
    local who = factionName(r.faction)
    if r.over then return format("only below %s with %s, you are %s", needName(r.need), who, (standingName(r.have))) end
    return format("needs %s with %s%s", needName(r.need), who, r.have and ", you are " .. standingName(r.have) or "")
  end,
  quest = function(r) return format("needs %s first", questName(r.quest)) end,
  branch = function(r) return format("you took %s instead", questName(r.quest)) end,
  skill = function(r) return format("needs %s, you have %d", PC.SkillName(r), r.have or 0) end,
  gate = function(r) return format("first %s", D.GateWords(r.any) or "something that is no quest") end,
  loop = function(r) return format("the quests before %s go round in a ring in the data", questName(r.q)) end,
  group = function() return "needs a group" end,
  gold = function(r) return format("costs %s, you have %s", DR.Craft.Money(r.need), DR.Craft.Money(r.have)) end,
  noway = function() return "we know no way to get it" end,
}
SAY.deep = SAY.loop

-- Reason r in words; q: the quest asked about, when r may be that of one before it
function PC.ReasonText(r, q)
  local text = r.text or SAY[r.why](r)
  if r.noway then text = format("%s, no way known%s", text, type(r.noway) == "string" and ": " .. r.noway or "") end -- #1583
  if q and r.q and r.q ~= q and not (r.why == "closed" or r.why == "loop" or r.why == "deep") then return format("%s (%s)", text, questName(r.q)) end
  return text
end

---------------------------------------------------------------- one step
-- Why entry e of a code can't be done now, by the game's word -> text, the reason (PlanDerive's shape, or closed, key,
-- recipe of a run or craft); nil: nothing known is in the way. own: the quests the plan hands in (#1337)
function PC.WhyNot(e, own)
  local q, r = PC.QUEST[e.t] and tonumber(e.q), nil
  if q then r = D.Why(q, D.Who(own), D.Facts)
  elseif e.t == "dungeon" then -- (a raid not open, or one you are not attuned to)
    local shut, d = PC.ShutRaid(e.name or e.key), PC.Dungeon(e.name or e.key)
    local m = d and d.kind == "raid" and _G.DingRushDungeons.maps[d.key]
    local k = m and m.key
    if shut then r = { why = "closed", state = "shut", raid = true, text = shut }
    elseif k and k.word == "Attunement" and PC.WithYou(k.item) == 0 then r = { why = "key", state = "waits", item = k.item, text = "needs " .. k.name } end
  elseif e.t == "craft" and tonumber(e.item) and not e.till and not DR.PlanPool.Items.Known(e.item) then -- #1384
    local books = type(DingRushLog.recipes) == "table" and DingRushLog.recipes or NONE
    r = { why = "recipe", state = "waits", item = tonumber(e.item), text = e.prof and not books[e.prof]
      and format("open your %s window once: its recipes were never read", tostring(e.prof)) or "its recipe is not known" }
  end
  if r then return PC.ReasonText(r), r end
  return nil
end

-- The way of entry e: "open" (can be done today, with what the router puts before it), "waits" or "shut" -> that, the text, the reason
function PC.Way(e, own)
  local q = PC.QUEST[e.t] and tonumber(e.q)
  if q then
    if inLog(q) or turnedIn(q) then return "open" end
    local w = D.Way(q, own)
    return w.state, w.reason and PC.ReasonText(w.reason, q), w.reason
  end
  local text, r = PC.WhyNot(e, own)
  if r and r.why == "key" then -- (#1583: open when the key's own way is known)
    local n = DR.PlanSub.RunNeed(e)
    if n and DR.PlanSub.Has(n) then r = nil elseif n then r, text = n, PC.ReasonText(n) end
  end
  if r then return r.state, text, r end
  if e.t ~= "dungeon" then return "open" end
  local shut, waits, left, last = nil, nil, 0, nil
  for _, x in ipairs(PC.RunQuests(e) or NONE) do
    x = tonumber(x)
    if x and not turnedIn(x) then
      local w = D.Way(x, own)
      if w.state == "shut" and not inLog(x) then shut, last = shut or w.reason, x
      else left = left + 1; waits = waits or not inLog(x) and w.reason and { w.reason, x } or nil end
    end
  end
  if shut and left == 0 then return "shut", PC.ReasonText(shut, last), shut end
  if waits then return "waits", PC.ReasonText(waits[1], waits[2]), waits[1] end
  if not (IsInGroup and IsInGroup()) then return "waits", SAY.group(), { why = "group", state = "waits" } end
  return "open"
end

---------------------------------------------------------------- a whole code
-- Does entry e, a code's last, hang on run r: one of its quests is e's or on e's way; a run that names none: yes
local function hangs(e, r, own)
  local q, quests = e and PC.QUEST[e.t] and tonumber(e.q), PC.RunQuests(r)
  if not (q and quests and quests[1]) then return true end
  local on = { [q] = true }
  for _, x in ipairs(D.Way(q, own).quests) do on[x.q] = true end
  for _, x in ipairs(quests) do if on[tonumber(x)] then return true end end
  return false
end

-- What PC.Look's rows make of code v, onto out: state, reason, shut (why it is not possible now: a raid not open first, else its
-- last step's or the only reason left), part (why a step of it falls away), waits (what it waits for, a group last)
function PC.LookWay(v, out)
  local last, raid, ends, first, left, waits, group = PC.Time.Last(v), nil, nil, nil, false, nil, nil
  for i, r in ipairs(out.rows) do
    if r.state ~= "done" and r.way == "shut" then
      first, raid, ends = first or r, raid or r.reason.raid and r or nil, i == last and r or ends
    elseif r.state ~= "done" then
      left = true
      if r.way == "waits" then if r.reason.why == "group" then group = group or r else waits = waits or r end end
    end
  end
  if raid and v.goal and left and not ends and raid.e.t == "dungeon" and not hangs(v.steps[last], raid.e, PC.OwnQuests(v.steps)) then raid = nil end -- (#1582: dropped)
  local no = raid or ends or not left and first or nil
  local wait = waits or group
  out.shut, out.part, out.waits = no and no.wayWhy, not no and first and first.wayWhy or nil, wait and wait.wayWhy
  out.state = no and "shut" or wait and "waits" or "open"
  out.reason = no and no.reason or wait and wait.reason or nil
  local stop = out.ways and out.ways.stop -- #1581: an item none of whose ways has a step to do
  if stop then out.state, out.reason, out.shut, out.waits = stop.waits and "waits" or "shut", stop.reason, not stop.waits and stop.why or nil, stop.waits and stop.why
  elseif #v.steps == 0 and v.goal and not PC.GoalMet(v.goal) then out.state, out.shut = "shut", PC.NoWay(v.goal) end -- #1582
  local way = out.ways and out.ways.way
  if way and way.state == "waits" and not out.shut then out.state, out.reason, out.waits = "waits", way.reason, PC.ReasonText(way.reason) end
end
