-- DingRush settings, part 8: the Professions page (Esc > Options > AddOns > DingRush > Professions, /dr settings professions).
local DR = DingRush
local S = DR.Settings
local format, tonumber, ipairs, pcall = string.format, tonumber, ipairs, pcall
local label, cycle, shownIf = S._.label, S._.cycle, S._.shownIf

local PACE_TIP = "No opinion: Mining or Herbalism once learned is kept on the curve; any other is priced like any profession you have. On the curve: keep the skill up with your level. Max by a level: the target by then. Some day: when it is cheapest. Not interested: its quests and errands cost more."

-- One row a profession: its pace, then the target and the level while they matter.
local function profRow(name)
  return { entry = { "prof." .. name, "prof." .. name .. ".target", "prof." .. name .. ".by" }, build = function(h)
    local function pace() return DR.ProfPace(name) or "none" end
    local function rec() return DR.Objective("prof", name) or {} end
    label(h, name, "GameFontHighlight", 32, -4)
    local c = cycle(h, 170, 0, 130, function(v) return S.PACE_LABEL[v] or v end, S.PACE_ORDER, pace,
      function(v) DR.SetProfPace(name, v) end, PACE_TIP)
    c.prof = name
    local t = shownIf(cycle(h, 306, 0, 80, function(v) return format("to %s", tostring(v)) end, S.TARGETS,
      function() return tonumber(rec().target) or 300 end, function(v) DR.SetProfPace(name, pace(), nil, v) end,
      "The skill you want."), function() local p = pace(); return p ~= "none" and p ~= "off" end)
    local b = shownIf(cycle(h, 392, 0, 110, function(v) return format("by level %s", tostring(v)) end, S.BY_LEVELS,
      function() return tonumber(rec().by) or 60 end, function(v) DR.SetProfPace(name, "by", v) end,
      "The level you want it by."), function() return pace() == "by" end)
    t.profTarget, b.profBy = name, name
    return 26
  end }
end

-- A /dr gather switch (nudge, sound, track): the row goes through the command's own code.
local function gatherRow(key, what, text, tipText)
  return { kind = "check", entry = key, label = text, tip = tipText, scope = "account",
    get = function() return S.Get(key) end,
    set = function(v) if DR.commands.gather then DR.commands.gather(what .. (v and " on" or " off")) end end }
end

-- /dr gather soft: the command can refuse (in a fight); its line is kept so the row says why.
local softWhy
local function softSet(v)
  local cmd = DR.commands.gather
  if not cmd then return end
  local say0, line = DR.Print, nil
  DR.Print = function(m) line = m end
  local ok = pcall(cmd, "soft " .. (v and "on" or "off"))
  DR.Print = say0
  if line then say0(line) end
  softWhy = nil
  if ok and (S.Entry("liveSoft").get() == true) ~= (v and true or false) then
    softWhy = tostring(line or "refused"):gsub("^soft target: ", "")
  end
end

local rows = {
  { kind = "check", entry = "professions", label = "Plan professions", scope = "character", words = function()
      local P = DR.Plan
      return P and P.OptionWords and P.OptionWords("learn") or nil
    end,
    tip = "On: from level 5 a character learns its class's profession pair, and First Aid and Fishing below 20, as errands. Off: none, and profession quests cost more.",
    get = function() return DR.Pref("professions") ~= false end,
    set = function(v) DR.SetPref("professions", v) end },
}
for _, n in ipairs(S.PRIMARY) do rows[#rows + 1] = profRow(n) end
for _, n in ipairs(S.SECONDARY) do rows[#rows + 1] = profRow(n) end
local more = {
  { head = "Tile" },
  { kind = "check", entry = "profHidden", label = "Show the professions tile", scope = "account",
    tip = "The tile of your professions beside the step window (/dr prof on | off).",
    get = function() return not S.Get("profHidden") end,
    set = function(v) if DR.commands.prof then DR.commands.prof(v and "on" or "off") end end },
  { key = "profVis", label = "Only what matters here" },
  { head = "Gathering" },
  { key = "liveGatherData", label = "Load mining and herb spots" },
  gatherRow("liveNudge", "nudge", "Nudge at a node you ride past", "A tip for a node that gives you a skill point, when you pass it (/dr gather nudge)."),
  gatherRow("liveGatherSound", "sound", "Sound on a node", "A sound when a node comes in range (/dr gather sound)."),
  gatherRow("liveTrack", "track", "Tracking hint", "Says when Find Minerals or Find Herbs is off while nodes are near (/dr gather track)."),
  { kind = "check", entry = "liveSoft", label = "Soft target for nodes (changes the game's Interact Key settings)", scope = "account",
    tip = "Nodes within about 15 yd are confirmed as you pass. It changes three Interact Key settings; off puts yours back (/dr gather soft).",
    get = function() return S.Get("liveSoft") == true end, set = softSet },
  { note = function() return softWhy and ("Not changed: " .. softWhy) or nil end, indent = true,
    shownIf = function() return softWhy ~= nil end },
  { key = "skin", label = "Skinning marks on beasts and corpses" },
}
for _, r in ipairs(more) do rows[#rows + 1] = r end

S.AddPage({ id = "professions", name = "Professions", area = "professions", rows = rows })
