-- DingRush: the tunables registry (#261): every constant that decides, listed by module with its value, unit, what it
-- decides and whether it is measured, readable and settable by name without a code edit (docs/TUNABLES.md is made from it).
-- /dr k lists and sets them in the game; the tools' --k and tools/sweep.py reach them through Apply (a harness play).
local _, DR = ...

local Tn = { mods = {}, order = {}, hooks = {} }
DR.Tunables = Tn

local type, pairs, ipairs, tostring, tonumber = type, pairs, ipairs, tostring, tonumber
local sort, concat, format = table.sort, table.concat, string.format

-- Tn.Register(module, tbl, docs, refresh): the table is kept by reference, so a set shows at once. Every number, boolean and
-- string field is an entry. docs[NAME] = "unit|what it decides|status" ("measured" or "ESTIMATE", or empty). refresh(name, value)
-- runs after each set or reset (a module that caches a field in a local re-reads it there).
function Tn.Register(mod, tbl, docs, refresh)
  if type(mod) ~= "string" or type(tbl) ~= "table" then return nil end
  local m = Tn.mods[mod]
  if not m then
    m = { name = mod, tbl = tbl, docs = {}, defaults = {} }
    Tn.mods[mod] = m
    Tn.order[#Tn.order + 1] = mod
  end
  m.tbl, m.refresh = tbl, refresh or m.refresh
  for name, d in pairs(docs or {}) do m.docs[name] = d end
  for name, v in pairs(tbl) do
    local t = type(v)
    if m.defaults[name] == nil and (t == "number" or t == "boolean" or t == "string") then m.defaults[name] = v end
  end
  return m
end

local function split(d)
  if not d then return "", "", "" end
  local unit, what, status = d:match("^([^|]*)|([^|]*)|?(.*)$")
  return unit or "", what or "", status or ""
end

local function entry(m, name)
  local unit, what, status = split(m.docs[name])
  local v = m.tbl[name]
  return { key = m.name .. "." .. name, module = m.name, name = name, value = v, default = m.defaults[name],
    type = type(v), unit = unit, what = what, status = status, doc = m.docs[name] ~= nil }
end

-- the entries of a module (nil: all), in module registration order and name order
function Tn.List(mod)
  local out = {}
  for _, mn in ipairs(Tn.order) do
    local m = Tn.mods[mn]
    if not mod or mod == mn then
      local names = {}
      for name in pairs(m.defaults) do names[#names + 1] = name end
      sort(names)
      for _, name in ipairs(names) do out[#out + 1] = entry(m, name) end
    end
  end
  return out
end

local function find(key)
  local mn, name = tostring(key or ""):match("^([^.]+)%.(.+)$")
  local m = mn and Tn.mods[mn]
  if m and m.defaults[name] ~= nil then return m, name end
  return nil
end

function Tn.Get(key)
  local m, name = find(key)
  if not m then return nil end
  return m.tbl[name], entry(m, name)
end

-- Tn.Set("Module.NAME", value): the value takes the entry's type ("on", "off", "true", "false", "1", "0" for a boolean).
-- Returns true, or false and why.
function Tn.Set(key, value)
  local m, name = find(key)
  if not m then return false, "unknown tunable " .. tostring(key) end
  local want, v = type(m.defaults[name]), value
  if want == "number" then
    v = tonumber(value)
    if not v or v ~= v or v == 1 / 0 or v == -1 / 0 then return false, key .. " takes a number" end
  elseif want == "boolean" then
    if type(value) == "string" then
      local s = value:lower()
      if s == "true" or s == "on" or s == "1" then v = true elseif s == "false" or s == "off" or s == "0" then v = false else v = nil end
    elseif type(value) == "number" then v = value ~= 0 end
    if type(v) ~= "boolean" then return false, key .. " takes true or false" end
  else
    v = tostring(value)
  end
  m.tbl[name] = v
  if m.refresh then m.refresh(name, v) end
  return true
end

function Tn.Reset(key)
  local m, name = find(key)
  if not m then return false, "unknown tunable " .. tostring(key) end
  m.tbl[name] = m.defaults[name]
  if m.refresh then m.refresh(name, m.defaults[name]) end
  return true
end

-- the entries that carry no doc line yet (the list to work down)
function Tn.Undocumented()
  local out = {}
  for _, e in ipairs(Tn.List()) do if not e.doc then out[#out + 1] = e.key end end
  return out
end

local function show(v)
  if type(v) == "number" then return format("%.12g", v) end
  return tostring(v)
end
Tn.Show = show

-- Tn.ResetAll(): every constant back to its default (a harness play starts from this); returns how many were changed.
function Tn.ResetAll()
  local n = 0
  for _, mn in ipairs(Tn.order) do
    local m = Tn.mods[mn]
    for name, d in pairs(m.defaults) do
      if m.tbl[name] ~= d then n = n + 1; Tn.Reset(mn .. "." .. name) end
    end
  end
  return n
end

-- Tn.Apply({ ["Module.NAME"] = value, ... }): sets each (in name order), remembering what it found; returns true, or false
-- and the first refusal. A harness play (tests/block_premise76.lua, block_scen39.lua) takes its `--k` values through this.
function Tn.Apply(map)
  local names = {}
  for k in pairs(map or {}) do names[#names + 1] = k end
  sort(names)
  Tn.was = Tn.was or {}
  for _, k in ipairs(names) do
    local v0 = Tn.Get(k)
    local ok, why = Tn.Set(k, map[k])
    if not ok then return false, why end
    if Tn.was[k] == nil then Tn.was[k] = v0 end
  end
  return true
end

-- Tn.Restore(): what Apply changed goes back to what it found (not to the defaults: a harness may have set its own).
function Tn.Restore()
  for k, v in pairs(Tn.was or {}) do
    local m, name = find(k)
    m.tbl[name] = v
    if m.refresh then m.refresh(name, v) end
  end
  Tn.was = nil
end

-- the entries that differ from their default
function Tn.Changed()
  local out = {}
  for _, e in ipairs(Tn.List()) do if e.value ~= e.default then out[#out + 1] = e end end
  return out
end

-- /dr k: list and set the constants that decide (this session only; a reload puts every default back)
local function say(msg) if DR.Print then DR.Print(msg) end end
local function line(e)
  local d = e.value ~= e.default and format(" (default %s)", show(e.default)) or ""
  return format("%s = %s%s%s%s", e.key, show(e.value), d, e.unit ~= "" and " " .. e.unit or "", e.what ~= "" and ": " .. e.what or "")
end
local function kcmd(rest)
  rest = tostring(rest or "")
  local cmd, a, b = rest:match("^(%S*)%s*(%S*)%s*(%S*)")
  if cmd == "" then
    local ch = Tn.Changed()
    say(format("k: %d constants in %d modules; /dr k <Module> lists one, /dr k set <Module.NAME> <value>, /dr k reset [<Module.NAME>]",
      #Tn.List(), #Tn.order))
    say("modules: " .. concat(Tn.order, ", "))
    for _, e in ipairs(ch) do say("changed: " .. line(e)) end
  elseif cmd == "set" then
    local ok, why = Tn.Set(a, b)
    local v, e = Tn.Get(a)
    say(ok and line(e) or ("k set: " .. tostring(why)))
  elseif cmd == "reset" then
    if a == "" or a == "all" then
      say(format("k: %d put back", Tn.ResetAll()))
    else
      local ok, why = Tn.Reset(a)
      local v, e = Tn.Get(a)
      say(ok and line(e) or ("k reset: " .. tostring(why)))
    end
  elseif Tn.mods[cmd] then
    for _, e in ipairs(Tn.List(cmd)) do say(line(e)) end
  else
    local v, e = Tn.Get(cmd)
    say(e and line(e) or ("k: no module or constant called " .. cmd))
  end
end
DR.commands = DR.commands or {}
DR.commands.k = kcmd
if DR.COMMAND_HELP then
  DR.COMMAND_HELP.k = "[<Module> | set <Module.NAME> <value> | reset [<Module.NAME>]] - the constants that decide, by module (this session)"
end

-- docs/TUNABLES.md (tools/tunables.py writes it from this)
function Tn.Markdown()
  local o = { "# DingRush tunables", "",
    "Generated by `py -3.14 tools/tunables.py` from the registry (`DR.Tunables`, `DingRush/Tunables.lua`, #261): every",
    "constant that decides something, by module: its value, unit, what it decides and whether it is measured. Do not edit.",
    "A set through `DR.Tunables.Set(\"Module.NAME\", value)` changes the value the code reads; `Reset` puts it back.",
    "In the game `/dr k` lists and sets them (this session only). In the tools `--k \"Module.NAME=value\"` (tools/premise.py,",
    "marathon.py, scenarios.py, gate.py) plays with a value and `py -3.14 tools/sweep.py run --grid \"Module.NAME=a,b,c\"`",
    "sweeps one or two of them on the gate, with no code edit.", "" }
  local n, nd = 0, 0
  for _, e in ipairs(Tn.List()) do n = n + 1; if e.doc then nd = nd + 1 end end
  o[#o + 1] = format("%d tunables in %d modules; %d have a doc line (the others show a dash).", n, #Tn.order, nd)
  o[#o + 1] = ""
  for _, mn in ipairs(Tn.order) do
    o[#o + 1] = "## " .. mn
    o[#o + 1] = ""
    o[#o + 1] = "| Name | Value | Unit | What it decides | Status |"
    o[#o + 1] = "| --- | --- | --- | --- | --- |"
    for _, e in ipairs(Tn.List(mn)) do
      local what = e.what ~= "" and e.what:gsub("|", "/") or "-"
      o[#o + 1] = format("| `%s` | `%s` | %s | %s | %s |", e.name, show(e.default), e.unit ~= "" and e.unit or "-", what,
        e.status ~= "" and e.status or "-")
    end
    o[#o + 1] = ""
  end
  return concat(o, "\n")
end
