-- PlansPage, part 1/2 (#860): the Plans page of the settings, as logic: every plan the player can choose in one list (the
-- built-in plan with and without dungeon runs, a part of it between two levels, the dungeons, your own plan codes), select,
-- add, rename, delete, export. PlansPageView.lua draws it; your own plans are DingRushLog.lpCodes (DR.PlanCode, #857).
local _, DR = ...
local Plans = {}
DR.Plans = Plans

local format, tostring, tonumber, type, ipairs, pcall = string.format, tostring, tonumber, type, ipairs, pcall
local floor = math.floor
local TOP, SPAN = 60, 10 -- the built-in plans' last level, the levels a listed part covers
local DUNGEONS = ":dungeons"

local function say(msg) DR.Print(msg) end
local function onlyRec()
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  return type(R) == "table" and R or nil
end
local function dungeonOn()
  local D = DR.Dungeon
  return D and D.Active and (D:Active()) or nil
end

-- Your race and class's built-in plan: the faction and key, and whether it also comes with dungeon runs
local function builtin()
  local race, cls, faction = DR.Plan.CharInfo()
  local key = tostring(race) .. ":" .. cls
  return faction, key, DR.Plan.AtlasHas(faction, key .. DUNGEONS) and true or false
end
-- The built-in plan the live router plays takes the dungeon runs in (your dungeons setting)
local function withRuns(has) return has and DR.Plan.DungeonStagesOn() end

local function ownName()
  local race = UnitRace and UnitRace("player")
  local class = UnitClass and UnitClass("player")
  return format("DingRush plan 1-60%s", race and class and format(", %s %s", tostring(race), tostring(class)) or "")
end

-- The stays of a built-in plan: the plan you play (with your zone swaps) when it is that one, else the Atlas's
local function staysOf(runs)
  local faction, key, has = builtin()
  local want = runs and has and key .. DUNGEONS or key
  local p = DR.Plan.Get()
  if p and (p.key == want or p.source ~= "atlas" or (p.duo and runs == withRuns(has))) then return p.stays end
  local ap = DR.Plan.AtlasPlan(faction, want)
  return ap and ap.stays
end
function Plans.RangeName(lo, hi) return format("Levels %d-%d", lo, hi) end
local function rangeCode(lo, hi, left)
  local _, _, has = builtin()
  return DR.PlanCode.FromStays(staysOf(withRuns(has)), { name = Plans.RangeName(lo, hi), lo = lo, hi = hi, left = left })
end

local function dungeonRow(e, lo, hi, dm, mine)
  local lv = lo and format("levels %s-%s", tostring(lo), tostring(hi or TOP)) or ""
  return { kind = "dungeon", id = "dungeon:" .. tostring(e.key), key = e.key, name = tostring(e.name),
    detail = mine and lv .. ", your level" or lv, active = dm ~= nil and dm.key == e.key }
end
local function ofSide(e, faction) return type(e.side) ~= "string" or e.side:sub(1, 1) == tostring(faction):sub(1, 1) end
-- Your side's dungeons outside your level, by level (#1160: always listed)
local function otherDungeons(out, seen, dm)
  local d = DR.Dungeon and DR.Dungeon.Data and DR.Dungeon.Data()
  local _, _, faction = DR.Plan.CharInfo()
  local more = {}
  for _, e in ipairs(d and d.list or {}) do
    if not seen[e.key] and ofSide(e, faction) then more[#more + 1] = e end
  end
  table.sort(more, function(a, b)
    local x, y = tonumber(a.lo) or TOP, tonumber(b.lo) or TOP
    if x ~= y then return x < y end
    return tostring(a.name) < tostring(b.name)
  end)
  for _, e in ipairs(more) do out[#out + 1] = dungeonRow(e, e.lo, e.hi, dm) end
end

-- #1161: your side's built-in attunement and key plans (DR.AttunePlans), by the level they open at
local function attuneRows(add, R)
  local _, _, faction = DR.Plan.CharInfo()
  local f = tostring(faction or ""):sub(1, 1)
  for _, p in ipairs(DR.AttunePlans or {}) do
    if p.side:find(f, 1, true) then
      add({ kind = "attune", id = "attune:" .. p.id, plan = p, name = p.v.name,
        detail = format("from level %d: %s", p.level, p.unlocks), active = R ~= nil and R.code ~= nil and R.name == p.v.name })
    end
  end
end

-- Every plan, in the page's order: { kind = "builtin" | "range" | "custom" | "attune" | "dungeon", id, name, detail, active,
-- custom (can rename, delete) }. #1160: every dungeon of your side, those of your level first
function Plans.List()
  local out = {}
  local function add(e) out[#out + 1] = e end
  local R, dm = onlyRec(), dungeonOn()
  local _, _, has = builtin()
  local live, runs = not R and not dm, withRuns(has)
  add({ kind = "builtin", id = "builtin", name = ownName(), detail = has and "without planned dungeon runs" or "made for you",
    active = live and not runs })
  if has then
    add({ kind = "builtin", id = "builtin-dungeons", runs = true, name = ownName() .. ", with dungeons",
      detail = "dungeon runs planned in", active = live and runs })
  end
  local range = R and R.code and R.range or nil
  for lo = floor(DR.Nav.MyLevel() / SPAN) * SPAN, TOP - SPAN, SPAN do
    local from, to = math.max(1, lo), lo + SPAN
    add({ kind = "range", id = format("range:%d-%d", from, to), lo = from, hi = to, name = Plans.RangeName(from, to),
      detail = "this part of your built-in plan", active = range ~= nil and range.lo == from and range.hi == to })
  end
  local on = DR.PlanCode.Running()
  for i, p in ipairs(DR.PlanCode.Saved()) do
    add({ kind = "custom", id = "code:" .. i, index = i, name = tostring(p.name), custom = true,
      detail = format("%d steps", tonumber(p.n) or 0), active = on ~= nil and on == p.name })
  end
  attuneRows(add, R)
  local seen = {}
  local D = DR.Dungeon
  local _, _, faction = DR.Plan.CharInfo()
  for _, r in ipairs(D and D.List and D:List() or {}) do
    if ofSide(r.e, faction) then
      seen[r.e.key] = true
      add(dungeonRow(r.e, r.lo, r.hi, dm, true))
    end
  end
  otherDungeons(out, seen, dm)
  return out
end

-- What runs now, in words, and whether that is your built-in plan
function Plans.Now(list)
  for _, e in ipairs(list or Plans.List()) do
    if e.active then return e.name, e.kind == "builtin" end
  end
  local R, dm = onlyRec(), dungeonOn()
  if dm then return tostring(dm.name), false end
  if R and R.code then return tostring(R.name or "a plan code") .. " (not saved)", false end
  return "a list of quests (/dr only)", false
end

-- An entry by its number in the list, its id or its name (a dungeon outside your level too)
function Plans.Find(word)
  local w = tostring(word or ""):lower()
  local i = tonumber(w)
  if i then
    local e = Plans.List()[i]
    return e, e and i
  end
  for k, e in ipairs(Plans.List()) do
    if e.id:lower() == w or e.name:lower() == w then return e, k end
  end
  return nil
end

-- Back to the built-in plan the live router plays: ends a plan code, a level range, /dr only and dungeon mode
function Plans.Back()
  local D = DR.Dungeon
  if D and D.Stop then D:Stop("plan chosen") end
  if onlyRec() then DR.Only.Clear() end
end

-- The dungeons setting a built-in plan needs: "every one once" plans the runs in; without them "when they pay" is
-- enough unless your measured group wait plans them in there too
local function setRuns(runs)
  local _, _, has = builtin()
  if withRuns(has) == runs or (not has and not runs) then return true end
  if runs then DR.SetDungeonMode("once")
  else
    if DR.DungeonMode() == "once" then DR.SetDungeonMode("pay") end
    if withRuns(has) then DR.SetDungeonMode("off") end
  end
  if withRuns(has) ~= runs then return false, "the dungeon runs are switched off in this plan's values (/dr plan values)" end
  say("plans: your Dungeons setting is now: " .. tostring(DR.Settings.DUNGEON_MODE_LABEL[DR.DungeonMode()]))
  return true
end

-- Make the entry the active plan. -> true, or false and why
function Plans.Select(e)
  if type(e) ~= "table" then return false, "no such plan" end
  local D, PC = DR.Dungeon, DR.PlanCode
  if e.kind == "custom" or e.kind == "range" or e.kind == "attune" then
    local v, why
    if e.kind == "range" then v, why = rangeCode(e.lo, e.hi, true)
    elseif e.kind == "attune" then v = e.plan.v
    else
      local p = PC.Saved()[e.index]
      if not p then return false, "no such plan" end
      local _
      v, _, why = PC.Decode(p.text)
    end
    if not v then return false, tostring(why) end
    if D and D.Stop then D:Stop("plan chosen") end
    local n
    n, why = PC.Run(v, e.name)
    if not n then return false, tostring(why) end
    local R = onlyRec()
    if R and e.kind == "range" then R.range = { lo = e.lo, hi = e.hi } end
    return true
  end
  if e.kind == "dungeon" then
    if not (D and D.Start) then return false, "dungeon mode is not loaded" end
    if onlyRec() then DR.Only.Clear() end
    local de = D.Entry(e.key)
    if not de then return false, "no such dungeon" end
    if not D.Guide(e.key) then -- #1160: no prep guide of yours: the dungeon's own plan holds its quests
      local n, why = DR.PlanCode.Run(DR.PlanCode.FromDungeon(de), de.name)
      if not n then return false, tostring(why) end
      local R = onlyRec()
      if R then R.dungeon = e.key end
    end
    if not D:Start(e.key) then return false, "no such dungeon" end
    return true
  end
  local ok, why = setRuns(e.runs == true)
  if not ok then return false, why end
  Plans.Back()
  say("plans: your plan is " .. e.name)
  return true
end

-- Save a pasted code under a name. -> true and the name, or false and why
function Plans.Add(name, text)
  local i, why = DR.PlanCode.Save(name, text)
  if not i then return false, tostring(why) end
  return true, DR.PlanCode.Saved()[i].name
end

-- Save the part of your built-in plan between two levels as a plan of your own. -> true and its name, or false and why
function Plans.AddRange(lo, hi)
  lo, hi = tonumber(lo), tonumber(hi)
  if not (lo and hi) or lo < 1 or hi > TOP or lo >= hi then return false, "give two levels from 1 to 60, the lower first" end
  lo, hi = floor(lo), floor(hi)
  local v, why = rangeCode(lo, hi)
  if not v then return false, why end
  local text
  text, why = DR.PlanCode.Encode(v)
  if not text then return false, tostring(why) end
  return Plans.Add(v.name, text)
end

function Plans.Rename(e, name)
  if not (e and e.custom) then return false, "only your own plans can be renamed" end
  local got, why = DR.PlanCode.Rename(e.index, name)
  if not got then return false, tostring(why) end
  return true, got
end

function Plans.Delete(e)
  if not (e and e.custom) then return false, "only your own plans can be deleted" end
  local name, why = DR.PlanCode.Delete(e.index)
  if not name then return false, tostring(why) end
  return true, name
end

-- Any plan as a DRP1 code, active or not. -> text, step count; or nil, why
function Plans.Export(e)
  if type(e) ~= "table" then return nil, "no such plan" end
  local PC = DR.PlanCode
  if e.custom then
    local p = PC.Saved()[e.index]
    if not p then return nil, "no such plan" end
    return p.text, tonumber(p.n)
  end
  local v, why
  if e.kind == "attune" then v = e.plan.v
  elseif e.kind == "dungeon" then v = PC.FromDungeon(DR.Dungeon.Entry(e.key))
  elseif e.kind == "range" then v, why = rangeCode(e.lo, e.hi)
  else v, why = PC.FromStays(staysOf(e.runs == true), { name = e.name }) end
  if not v then return nil, why end
  local text
  text, why = PC.Encode(v)
  if not text then return nil, why end
  return text, #v.steps
end

local HELP = "plans: /dr plans | select <n> | add | range <from> <to> | rename <n> <name> | delete <n> | export <n> | open"

-- "Levels 20-30 new name" -> the entry and the rest: a number or the longest name in front
local function pick(text)
  local w, rest = text:match("^(%S+)%s*(.-)$")
  if w and tonumber(w) then return Plans.Find(w), rest end
  local low = text:lower()
  local best
  for _, e in ipairs(Plans.List()) do
    for _, n in ipairs({ e.name:lower(), e.id:lower() }) do
      local after = low:sub(#n + 1, #n + 1)
      if low:sub(1, #n) == n and (after == "" or after == " ") and (not best or #n > best.n) then best = { e = e, n = #n } end
    end
  end
  if not best then return nil end
  return best.e, (text:sub(best.n + 2):gsub("^%s+", ""))
end

local function told(ok, what, got)
  say("plans: " .. (ok and format(what, tostring(got)) or tostring(got)))
end

function Plans.Command(rest)
  rest = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local w, more = rest:match("^(%S*)%s*(.-)$")
  w = w:lower()
  if w == "" or w == "list" or w == "all" then
    for i, e in ipairs(Plans.List()) do
      say(format("  %d. %s%s%s", i, e.name, e.active and " [active]" or "", e.detail ~= "" and " (" .. e.detail .. ")" or ""))
    end
    say(HELP)
    return
  end
  if w == "open" then DR.PlansView.Open() return end
  if w == "add" or w == "paste" then DR.PlanCodeView.Open("paste") return end
  if w == "range" then
    local lo, hi = more:match("^(%d+)[%s%-]+(%d+)$")
    local ok, got = Plans.AddRange(lo, hi)
    told(ok, "saved as %s", got)
    return
  end
  if not (w == "select" or w == "run" or w == "rename" or w == "delete" or w == "export") then say(HELP) return end
  local e, name = pick(more)
  if not e then say("plans: no plan " .. more .. " - /dr plans lists them") return end
  if w == "rename" then
    local ok, got = Plans.Rename(e, name)
    told(ok, "renamed to %s", got)
  elseif w == "delete" then
    local ok, got = Plans.Delete(e)
    told(ok, "deleted %s", got)
  elseif w == "export" then
    local text, n = Plans.Export(e)
    if not text then say("plans: " .. tostring(n)) return end
    DR.PlanCodeView.Open("export", text)
  else
    local ok, why = Plans.Select(e)
    if not ok then say("plans: " .. tostring(why)) end
  end
end
DR.commands.plans = function(rest)
  local ok, err = pcall(Plans.Command, rest)
  if not ok then DR:Error("plans command", err) end
  if DR.PlansView then DR.PlansView.Changed() end
end
