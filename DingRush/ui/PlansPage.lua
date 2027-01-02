-- PlansPage, part 1/2 (#860): every plan the player can choose, in one list (the built-in plan with and without dungeon
-- runs, its level ranges, the dungeons, your own codes in DingRushLog.lpCodes): run, add, rename, delete, export.
-- PlansPageView.lua draws it. Which are ticked: PlansActive.lua (#1229); what is left of each: PlansLeft.lua.
local _, DR = ...
local Plans = {}
DR.Plans = Plans

local format, tostring, tonumber, type, ipairs, pairs, pcall = string.format, tostring, tonumber, type, ipairs, pairs, pcall
local floor = math.floor
local TOP, SPAN = 60, 10 -- the built-in plans' last level, the levels a listed part covers
local DUNGEONS = ":dungeons"
Plans.TOP = TOP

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
Plans.OfSide = ofSide
-- Your side's dungeons outside your level, by level (#1160: always listed)
local function otherDungeons(add, seen, dm)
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
  for _, e in ipairs(more) do add(dungeonRow(e, e.lo, e.hi, dm)) end
end

-- #1161: your side's built-in attunement and key plans (DR.AttunePlans), by the level they open at
local function attuneRows(add)
  local _, _, faction = DR.Plan.CharInfo()
  local f = tostring(faction or ""):sub(1, 1)
  for _, p in ipairs(DR.AttunePlans or {}) do
    if p.side:find(f, 1, true) then
      add({ kind = "attune", id = "attune:" .. p.id, plan = p, name = p.v.name, available = p.available, why = p.why, -- (#1227)
        detail = format("from level %d: %s", p.level, p.unlocks)
          .. (p.available ~= false and p.why and ". " .. p.why or "") })
    end
  end
end

-- #1218: plan families made by other files (runs, gear, mounts): fn(faction) -> { { id, name, detail, v = payload or
-- make = function(left) -> payload or nil, why; available, why } }; a row's key in the saved set: "made:<family>:<id>"
local families = {}
Plans.families = families
function Plans.AddFamily(family, title, note, fn) families[#families + 1] = { id = family, title = title, note = note, fn = fn } end
-- #1239: plan pid's steps v are all done and its goal is not reached: its steps made anew; nil when they are the same, or nil and why
local function stepsKey(v)
  local out = {}
  for i, e in ipairs(v.steps) do
    out[i] = format("%s:%s:%s:%s", e.t, tostring(e.q or e.item or e.npc or e.name), tostring(e.q and e.n), tostring(DR.PlanCode.GoalText(e.till)))
  end
  return table.concat(out, "|") .. tostring(v.mark) -- (#1574: the same steps again, with something won since)
end
function Plans.Remade(pid, v)
  local fam, id = tostring(pid):match("^made:([^:]+):(.+)$")
  local _, _, faction = DR.Plan.CharInfo()
  for _, f in ipairs(fam and families or {}) do
    local ok, list = false, nil
    if f.id == fam then ok, list = pcall(f.fn, faction) end
    for _, p in ipairs(ok and list or {}) do
      if tostring(p.id) == id and p.make then
        local okM, new, why = pcall(p.make, true)
        if not okM then DR:Error("plans " .. fam, new) return nil end
        if not new then return nil, why end
        return stepsKey(new) ~= stepsKey(v) and new or nil
      end
    end
  end
  return nil
end
local function madeRows(add)
  local _, _, faction = DR.Plan.CharInfo()
  for _, f in ipairs(families) do
    local ok, list = pcall(f.fn, faction)
    if not ok then DR:Error("plans " .. f.id, list) end
    for _, p in ipairs(ok and type(list) == "table" and list or {}) do
      local id = "made:" .. f.id .. ":" .. tostring(p.id)
      add({ kind = "made", id = id, family = f.id, plan = p, name = p.name, available = p.available, why = p.why,
        detail = tostring(p.detail or "") .. (p.available ~= false and p.why and ". " .. p.why or "") })
    end
  end
end

-- Every plan, in the page's order: { kind = "builtin" | "range" | "custom" | "attune" | "made" | "dungeon", id, name, detail, active,
-- custom (can rename, delete), pid (its key in the saved set), on (ticked), since, available and why (#1227) }. active: it runs
-- now. #1240: goal (ticked as a leveling goal), beside (runs beside leveling), lev (what its tick means there). #1160: every dungeon of your side, those of your level first
function Plans.List()
  local out = {}
  local function add(e)
    e.pid = Plans.Key(e)
    e.on, e.since = Plans.IsOn(e), Plans.Since(e)
    if e.kind ~= "builtin" and Plans.Runs(e.pid) then e.active = true end -- #1230
    Plans.LevelMark(e) -- #1240
    out[#out + 1] = e
  end
  local R, dm = onlyRec(), dungeonOn()
  local _, _, has = builtin()
  local live, runs = not R and not dm, withRuns(has)
  add({ kind = "builtin", id = "builtin", name = "Level 60", variant = not runs,
    detail = ownName() .. (has and ", without planned dungeon runs" or ""), active = live and not runs })
  if has then
    add({ kind = "builtin", id = "builtin-dungeons", runs = true, name = "Level 60, with dungeons", variant = runs,
      detail = ownName() .. ", dungeon runs planned in", active = live and runs })
  end
  for lo = floor(DR.Nav.MyLevel() / SPAN) * SPAN, TOP - SPAN, SPAN do
    local from, to = math.max(1, lo), lo + SPAN
    add({ kind = "range", id = format("range:%d-%d", from, to), lo = from, hi = to, name = Plans.RangeName(from, to),
      detail = "this part of your built-in plan" })
  end
  for k in pairs(Plans.OnKeys()) do -- (#1229: a ticked part under your level keeps its row)
    local a, b = k:match("^range:(%d+)%-(%d+)$")
    a, b = tonumber(a), tonumber(b)
    if a and floor(a / SPAN) < floor(DR.Nav.MyLevel() / SPAN) then
      add({ kind = "range", id = k, lo = a, hi = b, name = Plans.RangeName(a, b), detail = "this part of your built-in plan" })
    end
  end
  for i, p in ipairs(DR.PlanCode.Saved()) do
    add({ kind = "custom", id = "code:" .. i, index = i, name = tostring(p.name), custom = true,
      detail = format("%d steps", tonumber(p.n) or 0) })
  end
  attuneRows(add)
  madeRows(add)
  local seen = {}
  local D = DR.Dungeon
  local _, _, faction = DR.Plan.CharInfo()
  for _, r in ipairs(D and D.List and D:List() or {}) do
    if ofSide(r.e, faction) then
      seen[r.e.key] = true
      add(dungeonRow(r.e, r.lo, r.hi, dm, true))
    end
  end
  otherDungeons(add, seen, dm)
  return out
end

-- What runs now, in words, and whether that is your built-in plan
function Plans.Now(list)
  if DR.PlanPool.On() then
    local names = {}
    for _, p in ipairs(DR.PlanPool.State().plans) do names[#names + 1] = tostring(p.name) end
    return table.concat(names, ", "), false
  end
  for _, e in ipairs(list or Plans.List()) do
    if e.active then return e.name, e.kind == "builtin" end
  end
  local dm = dungeonOn()
  if dm then return tostring(dm.name), false end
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

-- Ends a plan code, a level range, /dr only and dungeon mode (Plans.Back also takes the ticks off)
function Plans.StopAll()
  local D = DR.Dungeon
  if D and D.Stop then D:Stop("plan chosen") end
  if onlyRec() then DR.Only.Clear() end
end

-- The dungeons setting a built-in plan needs: "every one once" plans the runs in; without them "when they pay" is
-- enough unless your measured group wait plans them in there too
function Plans.SetRuns(runs)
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

-- An entry's steps as a plan code payload; left: without what is done. -> v, or nil and why
function Plans.Payload(e, left)
  local PC = DR.PlanCode
  if e.kind == "attune" then return e.plan.v end
  if e.kind == "made" then
    if e.plan.v then return e.plan.v end
    return e.plan.make(left)
  end
  if e.kind == "range" then return rangeCode(e.lo, e.hi, left) end
  if e.kind == "dungeon" then
    local de = DR.Dungeon and DR.Dungeon.Entry(e.key)
    if not de then return nil, "no such dungeon" end
    -- #1236: a prep guide of yours is never replaced; else the made run plan, else the dungeon's quest list
    return not DR.Dungeon.Guide(e.key) and DR.RunPlans.For(de) or PC.FromDungeon(de)
  end
  if e.kind == "custom" then
    local p = PC.Saved()[e.index]
    if not p then return nil, "no such plan" end
    local v, _, why = PC.Decode(p.text)
    return v, why
  end
  return PC.FromStays(staysOf(e.runs == true), { name = ownName() .. (e.runs and ", with dungeons" or "") })
end

-- Built-in plan e is the one the live router plays, nothing else runs. -> true, or false and why
function Plans.ToLeveling(e)
  local ok, why = Plans.SetRuns(e.runs == true)
  if not ok then return false, why end
  Plans.StopAll()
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
  local v, why = Plans.Payload(e)
  if not v then return nil, why end
  local text
  text, why = PC.Encode(v)
  if not text then return nil, why end
  return text, #v.steps
end

local HELP = "plans: /dr plans | on <n> | off <n> | select <n> (only that one) | add | range <from> <to> | rename <n> <name> | delete <n> | export <n> | group <dungeon>|off | open"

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
      local left = e.available == false and "not now: " .. tostring(e.why) or e.on and not e.goal and Plans.LeftText(e) or nil
      say(format("  %d. [%s] %s%s%s%s", i, e.on and "x" or " ", e.name, e.active and " [active]" or e.goal and " [leveling goal]" or e.beside and " [beside leveling]" or "",
        e.detail ~= "" and " (" .. e.detail .. ")" or "", left and ": " .. left or ""))
    end
    local head, under = Plans.Head()
    say("plans: " .. head)
    say(under)
    say(HELP)
    return
  end
  if w == "open" then DR.PlansView.Open() return end
  if w == "group" then DR.PlanGroup.Command(more) return end -- #1233
  if w == "add" or w == "paste" then DR.PlanCodeView.Open("paste") return end
  if w == "range" then
    local lo, hi = more:match("^(%d+)[%s%-]+(%d+)$")
    local ok, got = Plans.AddRange(lo, hi)
    told(ok, "saved as %s", got)
    return
  end
  if not (w == "on" or w == "off" or w == "select" or w == "run" or w == "rename" or w == "delete" or w == "export") then say(HELP) return end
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
  elseif w == "on" or w == "off" then
    local ok, why = Plans[w == "on" and "Tick" or "Untick"](e)
    told(ok, e.name .. " is " .. w .. ". %s", ok and Plans.Head() or why)
  else
    local ok, why = Plans.Select(e)
    if not ok then say("plans: " .. tostring(why)) end
  end
end
-- Ticked plans run now
function Plans.Running()
  local R = onlyRec()
  return R ~= nil and R.code ~= nil
end

-- #1334: the plans without a chat line, one menu for the step window's icon, its plan line and the minimap button.
-- -> { {text, fn} }: the list, import a code, export the route, and Stop while a plan runs
function Plans.MenuEntries()
  local out = { { "Plans", function() DR.PlansView.Open() end },
    { "Import a plan code", function() DR.PlanCodeView.Open("paste") end },
    { "Export my route", function() DR.PlanCode.Command("export") end } }
  local R = Plans.Running() and onlyRec()
  if R then
    local many = #(R.pids or {}) > 1
    out[#out + 1] = { many and "Stop the plans" or ("Stop " .. tostring(R.name or "the plan")), function()
      if many then Plans.Back() else DR.Only.Clear() end
      if DR.PlansView then DR.PlansView.Changed() end
    end }
  end
  return out
end

-- The menu at owner (MenuUtil: no dropdown template, no popup, #138); none: the Plans page. In a fight: after it.
function Plans.Menu(owner)
  if InCombatLockdown and InCombatLockdown() then say("plans: after the fight") return false end
  if MenuUtil and MenuUtil.CreateContextMenu then
    local ok = pcall(MenuUtil.CreateContextMenu, owner, function(_, root)
      root:CreateTitle("DingRush plans")
      for _, e in ipairs(Plans.MenuEntries()) do root:CreateButton(e[1], DR.Safe("plans menu", e[2])) end
      if root.CreateCheckbox then -- #1569
        root:CreateCheckbox("Class quests", Plans.ClassOn, DR.Safe("plans menu", function() Plans.SetClass(not Plans.ClassOn()) end))
      end
    end)
    if ok then return true end
  end
  DR.PlansView.Open()
  return false
end

DR.commands.plans = function(rest)
  local ok, err = pcall(Plans.Command, rest)
  if not ok then DR:Error("plans command", err) end
  if DR.PlansView then DR.PlansView.Changed() end
end
