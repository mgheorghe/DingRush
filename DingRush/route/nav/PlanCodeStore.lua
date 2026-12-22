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

-- Save a code under a name (the same name is replaced). -> index, or nil and why
function PC.Save(name, text)
  local v, _, msg = PC.Decode(text)
  if not v then return nil, msg end
  name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then name = tostring(v.name or "") end
  if name == "" then name = format("plan %d", #PC.Saved() + 1) end
  local L = PC.Saved()
  local i = PC.Find(name)
  if tonumber(name) then return nil, "a name can't be a number" end
  i = i or #L + 1
  L[i] = { name = name, text = text:gsub("%s+", ""), n = #v.steps, t = time() }
  return i
end

function PC.Delete(word)
  local i, p = PC.Find(word)
  if not i then return nil, "no saved plan " .. tostring(word) end
  local on = PC.Running() == p.name
  tremove(PC.Saved(), i)
  if on then DR.Only.Clear() end -- (#860: you were on it: back to your plan)
  return p.name
end

-- The saved plan that runs now, by name; nil when another code, a level range or none does
function PC.Running()
  local R = type(DingRushLog) == "table" and DingRushLog.lpOnly
  return type(R) == "table" and R.code and not R.range and not R.dungeon and R.name or nil
end

function PC.Rename(word, name)
  local i, p = PC.Find(word)
  if not i then return nil, "no saved plan " .. tostring(word) end
  name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" or tonumber(name) then return nil, "give a name (not a number)" end
  local j = PC.Find(name)
  if j and j ~= i then return nil, "a plan is called that already" end
  if PC.Running() == p.name then DingRushLog.lpOnly.name = name end
  p.name = name
  return name
end

-- Run a code's text. -> the step count, or nil and why
function PC.RunText(text, name)
  local v, _, msg = PC.Decode(text)
  if not v then return nil, msg end
  return PC.Run(v, name)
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
  if #L == 0 then say("plan codes: none saved - /dr plan paste opens the window") return end
  for i, p in ipairs(L) do say(format("  %d. %s (%d steps)", i, tostring(p.name), tonumber(p.n) or 0)) end
end

local function open(mode, text)
  local V = DR.PlanCodeView
  if V and V.Open then V.Open(mode, text) return true end
  say("plan code: the window is not loaded")
  return false
end

local HELP = "plan code: /dr plan paste | run <n> | saved | rename <n> <name> | delete <n> | export | stop"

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
  if w == "paste" or w == "code" or w == "add" then open("paste") return true end
  if w == "saved" or w == "codes" then list() return true end
  if w == "stop" then
    local R = DingRushLog and DingRushLog.lpOnly
    if type(R) == "table" and R.code then DR.Only.Clear() else say("plan code: none running") end
    return true
  end
  if w == "run" then
    local _, p = PC.Find(more)
    if not p then say("plan code: no saved plan " .. tostring(more) .. " - /dr plan saved") return true end
    local n, why = PC.RunText(p.text, p.name)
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
