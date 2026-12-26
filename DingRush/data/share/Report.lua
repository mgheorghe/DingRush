-- Report, the bug report (#645): /dr report packs the version, the step, the router's last decisions, the caught
-- errors and the changed settings into a DRR1 in the /dr share copy box. No name, realm, guild or GUID; under 4,000 characters.
local _, DR = ...

local Report = DR.Report or {}
DR.Report = Report

local type, tostring, tonumber, pcall, format = type, tostring, tonumber, pcall, string.format
local concat, sort = table.concat, table.sort

Report.MAX = 4000   -- the whole text: the header line and the packed part
Report.STR = 160    -- one free-text field
local PLAYER_GUID = "Player%-[%w%-]+"

-- s with every name (case-blind), "Name-Realm" and GUID replaced; cut to Report.STR characters.
function Report.Scrub(s, names)
  s = tostring(s or "")
  s = s:gsub(PLAYER_GUID, "<guid>")
  for _, n in ipairs(names or {}) do
    if type(n) == "string" and #n >= 2 then
      local pat = n:lower()
      local out, low, i = {}, s:lower(), 1
      while true do
        local a, b = low:find(pat, i, true)
        if not a then break end
        out[#out + 1] = s:sub(i, a - 1)
        out[#out + 1] = "<name>"
        i = b + 1
      end
      out[#out + 1] = s:sub(i)
      s = concat(out)
    end
  end
  if #s > Report.STR then s = s:sub(1, Report.STR) end
  return s
end

local function clean(v, names, depth)
  if type(v) == "string" then return Report.Scrub(v, names) end
  if type(v) ~= "table" or (depth or 0) > 4 then
    return (type(v) == "number" or type(v) == "boolean") and v or nil
  end
  local out = {}
  for k, x in pairs(v) do
    local c = clean(x, names, (depth or 0) + 1)
    if c ~= nil then out[type(k) == "string" and Report.Scrub(k, names) or k] = c end
  end
  return out
end

local function safe(fn, ...)
  local ok, a = pcall(fn, ...)
  if ok then return a end
end

local function names()
  local n = {}
  local function add(x) if type(x) == "string" and x ~= "" then n[#n + 1] = x end end
  add(safe(UnitName, "player"))
  add(safe(GetRealmName))
  add(safe(GetNormalizedRealmName))
  add(safe(function() return (GetGuildInfo("player")) end))
  return n
end

-- The caught Lua errors, newest first: DingRushLog.errors (DR:Error), then BugSack's that name DingRush.
local function errors(limit)
  local list = {}
  local log = type(DingRushLog) == "table" and DingRushLog.errors
  for key, e in pairs(type(log) == "table" and log or {}) do
    if type(e) == "table" then list[#list + 1] = { key, tonumber(e.n) or 1, tonumber(e.last) or 0 } end
  end
  sort(list, function(a, b) if a[3] ~= b[3] then return a[3] > b[3] end return a[1] < b[1] end)
  local out = {}
  for i = 1, math.min(limit, #list) do out[i] = { tostring(list[i][1]), list[i][2] } end
  local bs = _G and _G.BugSack
  local got = type(bs) == "table" and bs.GetErrors and safe(bs.GetErrors, bs)
  if type(got) == "table" then
    local k = 0
    for i = #got, 1, -1 do
      local m = type(got[i]) == "table" and got[i].message
      if type(m) == "string" and m:find("DingRush", 1, true) then
        out[#out + 1] = { "BugSack: " .. m, 1 }
        k = k + 1
        if k >= limit then break end
      end
    end
  end
  return out
end

-- The settings and preferences that are not the defaults: { key = value }.
local function changed()
  local out = {}
  local s, d = type(DingRushDB) == "table" and DingRushDB.settings, DR.SETTING_DEFAULTS
  for k, v in pairs(type(s) == "table" and type(d) == "table" and s or {}) do
    if d[k] ~= nil and v ~= d[k] and type(v) ~= "table" then out[k] = v end
  end
  local p, pd = type(DingRushLog) == "table" and DingRushLog.prefs, DR.PREF_DEFAULTS
  for k, v in pairs(type(p) == "table" and type(pd) == "table" and p or {}) do
    if pd[k] ~= nil and v ~= pd[k] and type(v) ~= "table" then out[k] = v end
  end
  return out
end

-- The "this is wrong" clicks (#646, DingRushLog.wrong: kind, name, what was done after), last n.
local function wrong(n)
  local log = DingRushLog and DingRushLog.wrong
  local out = {}
  if type(log) ~= "table" then return out end
  for i = #log, math.max(1, #log - n + 1), -1 do
    local r = log[i]
    if type(r) == "table" then
      out[#out + 1] = tostring(r.kind or "no step") .. " " .. tostring(r.name or r.q or "")
        .. (r.did and r.did ~= "" and (" -> " .. r.did) or "")
    end
  end
  return out
end

-- The plain table the report is made of, read from the game.
function Report.Gather()
  local map = safe(function() return C_Map.GetBestMapForUnit("player") end)
  local st = { v = 1, addon = tostring(DR.version or ""), plan = DR.PLAN_VERSION, atlas = DR.ATLAS_BUILD,
    log = DR.LOG_VERSION, map = tonumber(map), zone = DR.ZoneName and safe(DR.ZoneName, map) or nil,
    race = select(2, UnitRace("player")), class = select(2, UnitClass("player")),
    level = UnitLevel("player"), names = names() }
  local data = safe(function() return C_AddOns.GetAddOnMetadata("DingRush_Data", "Version") end)
    or safe(function() return GetAddOnMetadata("DingRush_Data", "Version") end)
  st.data = data
  local Nav, UI = DR.Nav, DR.UI
  if UI and UI.WhyValue then
    for _, line in ipairs(safe(UI.WhyValue, Nav) or {}) do
      if line:find("^NOW:") then st.now = line elseif line:find("^NEXT:") then st.next = line end
    end
  end
  local why = UI and UI.RouterWhy and safe(UI.RouterWhy, 3)
  st.why = {}
  for i, d in ipairs(type(why) == "table" and why or {}) do
    if i <= 3 and type(d) == "table" then st.why[i] = tostring(d.text or d.kind or "?") end
  end
  st.errors, st.set, st.wr = errors(5), changed(), wrong(3)
  return st
end

local FIELDS = { "wr", "set", "errors", "why", "next" }   -- dropped in this order when the text is too long

-- state -> { header, parts, text }; or nil, code. state.names are scrubbed out of every field and never kept.
function Report.Build(state)
  local text = DR.Text
  if not (text and text.Pack) then return nil, "lib" end
  local nm = state.names or {}
  local s = clean(state, nm)
  s.names = nil
  local header = Report.Scrub(format("DingRush bug report: v%s, %s %s level %s, %s (map %s)", tostring(s.addon or "?"),
    tostring(s.race or "?"), tostring(s.class or "?"), tostring(s.level or "?"), tostring(s.zone or "?"),
    tostring(s.map or "?")), nm)
  for step = 0, #FIELDS do
    if step > 0 then s[FIELDS[step]] = nil end
    local parts, err = text.Pack("DRR1", s, Report.MAX * 100)
    if not parts then return nil, err end
    local whole = header .. "\n" .. parts[1]
    if #whole <= Report.MAX then return { header = header, parts = { whole }, text = whole, dropped = step } end
  end
  return nil, "size"
end

function Report.Show()
  local r, err = Report.Build(Report.Gather())
  if not r then DR.Print("The bug report could not be built (" .. tostring(err) .. ").") return end
  DR.Print(r.header .. ". Copy the text and paste it into the bug report. It is not sent.")
  if DR.Share and DR.Share.ShowText then DR.Share.ShowText(r.parts, "It holds no names, and nothing has been sent. Paste it into the bug report.", "Bug report") end
end

DR.commands = DR.commands or {}
DR.commands.report = function() Report.Show() end

if type(DR.COMMAND_HELP) == "table" then
  DR.COMMAND_HELP.report = "- a bug report as a text you copy (no names, under 4,000 characters)"
end
