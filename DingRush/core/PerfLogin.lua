local _, DR = ...
-- #1012: the login's steps in debug mode, in their own table DingRushLog.perfLogin ("login: <step>"), so they never
-- take the place of DingRushLog.perf's keys; /dr perf prints them after the others. Off, each step costs one Perf.On().
local Perf = DR.Perf
local MAX = 120 -- a key per login handler, step and plugin load: bounded by the code, the cap guards a runaway
Perf.LOGIN_MAX = MAX
local LOGIN = { PLAYER_LOGIN = true, PLAYER_ENTERING_WORLD = true, ADDON_LOADED = "DingRush" }
local mem, clock = Perf.Mem, Perf.Clock
local unpackT = table.unpack or unpack
local function pack(...) return { n = select("#", ...), ... } end

local function add(key, ms, kb)
  local log = DingRushLog
  if type(log) ~= "table" then return end
  local t = log.perfLogin
  -- another version's keys go (a handler's key carries its line, which moves with the code)
  if type(t) ~= "table" or t.version ~= DR.VERSION then t = { version = DR.VERSION }; log.perfLogin = t end
  local e = t[key]
  if type(e) ~= "table" then
    local n = 0
    for k in pairs(t) do if k ~= "version" then n = n + 1 end end
    if n >= MAX then return end
    e = { n = 0, sum = 0, worst = 0 }; t[key] = e
  end
  e.n, e.sum = e.n + 1, e.sum + ms
  if type(kb) == "number" and kb > 0 then e.kb = (e.kb or 0) + kb end
  if ms > (e.worst or 0) then e.worst, e.at = ms, time and time() or nil end
end
Perf.LoginAdd = add

-- fn(...) timed as "login: <step>" in debug mode; off, a plain call
function Perf.Step(step, fn, ...)
  if not Perf.On() then return fn(...) end
  local m0, t0 = mem(), clock()
  local r = pack(fn(...))
  local t1, m1 = clock(), mem()
  if t0 and t1 then add("login: " .. step, t1 - t0, m0 and m1 and (m1 - m0) or nil) end
  return unpackT(r, 1, r.n)
end

-- pcall(load, name) of an addon, timed as "login: load <name>"
function Perf.Load(load, name) return Perf.Step("load " .. tostring(name), pcall, load, name) end

-- where a handler was registered ("route/nav/Events.lua:682"), from the call stack (debugstack in the game), past the addon's folder
local function frames(level)
  local out, info = {}, debug and debug.getinfo
  if not debugstack and info then -- (outside the game: the full source names)
    for lv = level + 1, level + 8 do
      local i = info(lv, "Sl")
      if not i then break end
      local path = tostring(i.source):gsub("\\", "/"):match("^@(.-%.lua)$")
      if path then out[#out + 1] = { path, i.currentline } end
    end
    return out
  end
  for line in tostring(debugstack and debugstack(level, 8, 0) or ""):gmatch("[^\n]+") do
    local path, n = line:gsub("\\", "/"):match("([^%s\"@%[]+%.lua)[\"%]]*:(%d+)")
    if path then out[#out + 1] = { path, n } end
  end
  return out
end
local ROOT = ""
for _, f in ipairs(frames(1)) do
  local r = f[1]:match("^(.-)core/PerfLogin%.lua$")
  if r then ROOT = r break end
end
local function site()
  for _, f in ipairs(frames(2)) do
    local path = f[1]
    if path:sub(1, #ROOT) == ROOT then path = path:sub(#ROOT + 1) end
    if path ~= "core/PerfLogin.lua" then return path .. ":" .. f[2] end
  end
  return "?"
end

-- each login handler (ADDON_LOADED only for DingRush) is timed under the file and line that registered it
Perf.raw = setmetatable({}, { __mode = "k" })
local on = DR.On
Perf.RawOn = on
function DR:On(event, fn)
  local only = LOGIN[event]
  if not only or type(fn) ~= "function" then return on(self, event, fn) end
  local key = event .. " " .. site()
  local function timed(ev, ...)
    if only ~= true and ... ~= only then return fn(ev, ...) end
    return Perf.Step(key, fn, ev, ...)
  end
  Perf.raw[timed] = fn
  return on(self, event, timed)
end

-- the lines /dr perf prints for them: slowest first
function Perf.LoginLines()
  local log = DingRushLog
  local t = type(log) == "table" and type(log.perfLogin) == "table" and log.perfLogin or {}
  local list = {}
  for k, e in pairs(t) do
    if type(e) == "table" and tonumber(e.n) and e.n > 0 then list[#list + 1] = { k = k, e = e } end
  end
  table.sort(list, function(a, b) return (a.e.worst or 0) > (b.e.worst or 0) end)
  local out = {}
  for _, x in ipairs(list) do
    local e = x.e
    out[#out + 1] = string.format("%s: %d runs, average %.1f ms, slowest %.0f ms%s", x.k, e.n, e.sum / e.n, e.worst or 0,
      (tonumber(e.kb) and e.kb > 0) and string.format(", %.0f KB a run", e.kb / e.n) or "")
  end
  return out
end

-- #1079: counts by reason ("dungeon advice: <why>") in their own table DingRushLog.perfWhy. A count has no slowest run,
-- so among DingRushLog.perf's 80 keys it was the first pushed out, and which one followed the table's order.
local WHY_MAX = 300
Perf.WHY_MAX = WHY_MAX
function Perf.Count(key, ms, kb)
  local log = DingRushLog
  if type(log) ~= "table" then return end
  local t = log.perfWhy
  if type(t) ~= "table" then t = {}; log.perfWhy = t end
  local e = t[key]
  if type(e) ~= "table" then
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    if n >= WHY_MAX then return end
    e = { n = 0 }; t[key] = e
  end
  e.n = e.n + 1
  if type(ms) == "number" then e.sum = (e.sum or 0) + ms end
  if type(kb) == "number" and kb > 0 then e.kb = (e.kb or 0) + kb end
end
-- fn(...) timed into the counts by reason; off, a plain call
function Perf.CountTime(key, fn, ...)
  if not Perf.On() then return fn(...) end
  local m0, t0 = mem(), clock()
  local r = pack(fn(...))
  local t1, m1 = clock(), mem()
  if t0 and t1 then Perf.Count(key, t1 - t0, m0 and m1 and (m1 - m0) or nil) end
  return unpackT(r, 1, r.n)
end
-- the lines /dr perf all prints for them, by name
function Perf.WhyLines()
  local log = DingRushLog
  local t = type(log) == "table" and type(log.perfWhy) == "table" and log.perfWhy or {}
  local keys = {}
  for k, e in pairs(t) do if type(e) == "table" and tonumber(e.n) and e.n > 0 then keys[#keys + 1] = k end end
  table.sort(keys)
  local out = {}
  for _, k in ipairs(keys) do
    local e = t[k]
    out[#out + 1] = string.format("%s: %d times%s%s", k, e.n, tonumber(e.sum) and string.format(", average %.1f ms", e.sum / e.n) or "",
      (tonumber(e.kb) and e.kb > 0) and string.format(", %.0f KB a run", e.kb / e.n) or "")
  end
  return out
end
