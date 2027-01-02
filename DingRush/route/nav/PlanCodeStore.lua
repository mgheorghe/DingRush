-- Plan codes, part 2 (#857): the character's saved custom plans (DingRushLog.lpCodes) and /dr plan's code words:
-- paste, run, saved, rename, delete, export, stop, or a DRP1 code itself.
local _, DR = ...
local PC = DR.PlanCode
local Nav = DR.Nav

local format, tonumber, tostring, type, ipairs = string.format, tonumber, tostring, type, ipairs
local tremove = table.remove
local say = Nav._.say

-- The saved plans: { {name, text, n = steps, t = saved}, ... }
function PC.Saved()
  if type(DingRushLog) ~= "table" then return {} end
  local L = DingRushLog.lpCodes
  if type(L) ~= "table" then L = {}; DingRushLog.lpCodes = L end
  return L
end

-- A saved plan by its number or name: index, entry
function PC.Find(word)
  local L = PC.Saved()
  local i = tonumber(word)
  if i and L[i] then return i, L[i] end
  local w = tostring(word or ""):lower()
  for k, p in ipairs(L) do if tostring(p.name):lower() == w then return k, p end end
  return nil
end

-- #1241: one code, several plans: {v = 2, plans = {payload, ...}}; a reader from before refuses v 2 as newer
PC.SET_VERSION = 2

-- The code of a list of payloads (one payload: its own plain code), or nil and why
function PC.EncodeSet(list)
  if #list == 1 then return PC.Encode(list[1]) end
  if #list == 0 then return nil, "no plans" end
  for _, v in ipairs(list) do
    local code, why = PC.Validate(v)
    if code then return nil, why end
  end
  local T = DR.Text
  local out = T and T.Pack(PC.KIND, { v = PC.SET_VERSION, plans = list }, false)
  if not out then return nil, "LibDeflate is not loaded" end
  return out[1]
end

-- The payloads of a code holding several plans; {} for any other text (PC.Decode reads it); nil and why when broken
function PC.DecodeSet(text)
  text = tostring(text or "")
  local T = DR.Text
  if not T or #text > PC.K.MAX_CHARS then return {} end
  local v = T.Unpack(text, PC.KIND)
  if type(v) ~= "table" or v.v ~= PC.SET_VERSION or type(v.plans) ~= "table" then return {} end
  if #v.plans == 0 then return nil, "the code holds no plan" end
  for i, p in ipairs(v.plans) do
    local code, why = PC.Validate(p)
    if code then return nil, format("plan %d: %s", i, why) end
  end
  return v.plans
end

-- Save every plan of a set under its own name. -> the saved names, or nil and why
local function saveSet(list)
  local names = {}
  for _, p in ipairs(list) do
    local one, why = PC.Encode(p)
    if not one then return nil, why end
    local i, no = PC.Save(tostring(p.name or ""), one)
    if not i then return nil, no end
    names[#names + 1] = PC.Saved()[i].name
  end
  return names
end

-- Save and tick every plan of a set (/dr plan paste, Run); only: every other plan is unticked. -> the step count, or nil and why
local function runSet(list, only)
  local names, why = saveSet(list)
  if not names then return nil, why end
  local Pl, n, ticked, last = DR.Plans, 0, 0, nil
  for k, name in ipairs(names) do
    for _, e in ipairs(Pl.List()) do
      if e.kind == "custom" and e.name == name then
        local ok, no = Pl[only and ticked == 0 and "Select" or "Tick"](e)
        if ok then ticked, n = ticked + 1, n + #list[k].steps
        else last = no; say(format("plan code: %s not ticked: %s", name, tostring(no))) end
        break
      end
    end
  end
  if ticked == 0 then return nil, last or "none of its plans could be ticked" end
  say(format("plan code: %d plans saved, %d ticked", #names, ticked))
  return n
end

-- Save a code under a name -> index, or nil and why. The same name is replaced; ticked, it goes on from where it was (#1338)
-- A code of several plans saves each under its own name (the given one is not used). -> the first's index
function PC.Save(name, text)
  local set, broken = PC.DecodeSet(text)
  if not set then return nil, broken end
  if set[1] then
    local names, why = saveSet(set)
    if not names then return nil, why end
    return (PC.Find(names[1]))
  end
  local v, _, msg = PC.Decode(text)
  if not v then return nil, msg end
  name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then name = tostring(v.name or "") end
  if name == "" then name = format("plan %d", #PC.Saved() + 1) end
  local L = PC.Saved()
  local i = PC.Find(name)
  if tonumber(name) then return nil, "a name can't be a number" end
  i = i or #L + 1
  local was = L[i]
  text = text:gsub("%s+", "")
  if not (was and was.name == name and was.text == text) then L[i] = { name = name, text = text, n = #v.steps, t = time() } end
  if was and DR.Plans then DR.Plans.NewVersion(tostring(was.name), name, v) end
  return i
end

function PC.Delete(word)
  local i, p = PC.Find(word)
  if not i then return nil, "no saved plan " .. tostring(word) end
  local on = PC.Running() == p.name
  tremove(PC.Saved(), i)
  if DR.Plans and not on then DR.Plans.Moved(p.name) end -- #1229: its tick goes too
  if on then DR.Only.Clear() end -- (#860: you were on it: back to your plan)
  return p.name
end

-- The saved plan that runs now by itself, by name; nil when several run, a built-in one or none
function PC.Running()
  local p = DR.PlanPool.Lone()
  return p and tostring(p.pid):match("^custom:(.+)$") or nil
end

function PC.Rename(word, name)
  local i, p = PC.Find(word)
  if not i then return nil, "no saved plan " .. tostring(word) end
  name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" or tonumber(name) then return nil, "give a name (not a number)" end
  local j = PC.Find(name)
  if j and j ~= i then return nil, "a plan is called that already" end
  if DR.Plans then DR.Plans.Moved(p.name, name) end -- #1229: it keeps its tick
  p.name = name
  return name
end

-- Run saved plan i: ticked, it joins the ticked ones; only: the others are unticked. -> the route steps in now (0: it
-- waits, or nothing is left), or nil and why
function PC.RunSaved(i, only)
  local Pl, p = DR.Plans, PC.Saved()[i]
  for _, e in ipairs(p and Pl.List() or {}) do
    if e.kind == "custom" and e.index == i then
      local ok, why = Pl[only and "Select" or "Tick"](e)
      if not ok then return nil, why end
      if DR.PlanPool.Holds(e.pid) then return #Nav.steps end
      if DR.Only.Active() then say(format("plan %s is ticked: it starts after your quest list", e.name)) end
      return 0
    end
  end
  return nil, "no such plan"
end

-- Run a code's text: saved under its name and ticked (#1338); only: the others are unticked. -> as PC.RunSaved
function PC.RunText(text, name, only)
  local set, broken = PC.DecodeSet(text)
  if not set then return nil, broken end
  if set[1] then return runSet(set, only) end
  local i, why = PC.Save(name, tostring(text or ""))
  if not i then return nil, why end
  return PC.RunSaved(i, only)
end

-- The code of the route running now (the plan, /dr only or a plan code): text, steps; or nil, why
function PC.ExportRoute(name)
  local v = Nav.steps and PC.FromRoute(Nav.steps, name or "my route")
  if not v then return nil, "no route steps to export" end
  local text, why = PC.Encode(v)
  if not text then return nil, why end
  return text, #v.steps
end

local function list()
  local L = PC.Saved()
  if #L == 0 then say("plan codes: none saved - the Plans icon or /dr plan import opens the window") return end
  for i, p in ipairs(L) do say(format("  %d. %s (%d steps)", i, tostring(p.name), tonumber(p.n) or 0)) end
end

local function open(mode, text)
  local V = DR.PlanCodeView
  if V and V.Open then V.Open(mode, text) return true end
  say("plan code: the window is not loaded")
  return false
end

local HELP = "plan code: /dr plan import | quest <id or name> | run <n> | saved | rename <n> <name> | delete <n> | export | stop (or the Plans icon)"

-- #1582: /dr plan quest <id or name>: a goal-only plan for it, saved and ticked
local function planQuest(what)
  local q = tonumber(what) or what ~= "" and DR.Goto.FindQuest(what) or nil
  local name = q and Nav.QuestName(q)
  if not name then say("/dr plan quest <id or name>: no such quest") return end
  local goal = { t = "quest", q = q }
  if PC.GoalMet(goal) then say("plan code: " .. tostring(name) .. " is handed in already") return end
  local code, why = PC.Encode({ v = PC.VERSION, name = tostring(name), order = "router", goal = goal, steps = {} })
  local i, p = PC.Find(tostring(name))
  if i and p.text ~= code then name = format("%s (%d)", name, q) end -- (never over a plan of the player's own)
  local n
  if code then n, why = PC.RunText(code, tostring(name)) end
  if not n then say("plan code: " .. tostring(why)) end
end

-- /dr plan <word> ... -> true when it was a plan-code word
function PC.Command(rest)
  rest = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local T = DR.Text
  if T and T.Looks and T.Looks(rest) then
    local n, why = PC.RunText(rest)
    if not n then say("plan code: " .. tostring(why)) end
    return true
  end
  local w, more = rest:match("^(%S*)%s*(.-)$")
  w = w:lower()
  if w == "paste" or w == "code" or w == "add" or w == "import" or w == "load" then open("paste") return true end -- (#1334)
  if w == "quest" then planQuest(more) return true end -- #1582
  if w == "saved" or w == "codes" then list() return true end
  if w == "stop" then
    local R = DingRushLog and DingRushLog.lpOnly
    if type(R) == "table" and R.code then DR.Only.Clear() else say("plan code: none running") end
    return true
  end
  if w == "run" then
    local i, p = PC.Find(more)
    if not p then say("plan code: no saved plan " .. tostring(more) .. " - /dr plan saved") return true end
    local n, why = PC.RunSaved(i)
    if not n then say("plan code: " .. tostring(why)) end
    return true
  end
  if w == "delete" then
    local name, why = PC.Delete(more)
    say(name and ("plan code: deleted " .. name) or ("plan code: " .. tostring(why)))
    return true
  end
  if w == "rename" then
    local which, name = more:match("^(%S+)%s+(.+)$")
    local got, why = PC.Rename(which, name)
    say(got and ("plan code: renamed to " .. got) or ("plan code: " .. tostring(why)))
    return true
  end
  if w == "export" then
    local text, n = PC.ExportRoute(more ~= "" and more or nil)
    if not text then say("plan code: " .. tostring(n)) return true end
    if not open("export", text) then say(text) end
    say(format("plan code: %d steps, %d characters", n, #text))
    return true
  end
  if w == "help" then say(HELP) return true end
  return false
end
