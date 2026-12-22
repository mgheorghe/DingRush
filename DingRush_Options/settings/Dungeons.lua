-- DingRush settings, part 8: the Dungeons page (Esc > Options > AddOns > DingRush > Dungeons, /dr settings dungeons).
local DR = DingRush
local S = DR.Settings
local format, tostring, tonumber, ipairs = string.format, tostring, tonumber, ipairs
local COL = 290

-- The elite row's labels come from the schema, read when the page is made (the schema loads after this file).
local eliteNames = setmetatable({}, { __index = function(_, v)
  local e = DR.SettingsSchema.Entry("elite")
  for _, o in ipairs(e and e.options or {}) do if o.value == v then return o.label end end
end })

-- Whether the boxes show: the schema's showIf of dungeonSkip (not while the mode is Off).
local function boxesShown()
  local e = DR.SettingsSchema.Entry("dungeonSkip")
  local c = e and e.showIf
  if not c then return true end
  local v = DR.DungeonMode()
  for _, x in ipairs(c.values or {}) do if x == v then return true end end
  return false
end

-- One box per dungeon with its levels, two columns; ticked = in the plan.
local function boxes(h, dx)
  local list = S.Dungeons()
  for i, e in ipairs(list) do
    local col = (i - 1) % 2
    local key, area = e.key, tonumber(e.area)
    local c = S._.check(h, format("%s (%s-%s)", tostring(e.name), tostring(e.lo or "?"), tostring(e.hi or "?")),
      32 + dx + col * COL, -math.floor((i - 1) / 2) * 24,
      function() return DR.DungeonWanted(key) end,
      function(v) DR.SetPrefMember("dungeonSkip", key, (not v) and (area or true) or nil) end)
    c.dungeon = key
  end
  if #list == 0 then S._.label(h, "No dungeon data (DungeonData.lua).", "GameFontDisable", 32, -4) return 24 end
  return math.ceil(#list / 2) * 24 + 10
end

S.AddPage({ id = "dungeons", name = "Dungeons", area = "dungeons", rows = {
  { kind = "cycle", entry = "dungeons", label = "Dungeons", values = S.DUNGEON_MODES, names = S.DUNGEON_MODE_LABEL,
    get = function() return DR.DungeonMode() end, set = function(v) DR.SetDungeonMode(v) end,
    tip = "When they pay: a run is offered when its XP, money and gear an hour beat your quests' by a tenth; the plan takes dungeon stages once your group wait is measured. Every one once: the plan with dungeon stages, a first clear of each a goal. Off: left out unless you group up or walk in." },
  { kind = "cycle", entry = "role", label = "Role", values = S.ROLE_ORDER, names = S.ROLE_LABEL,
    get = function() return DR.Pref("role") end, set = function(v) DR.SetPref("role", v) end,
    tip = "The role you queue as. From your spec: read from your talents." },
  { kind = "cycle", entry = "role2", label = "Dual spec", values = S.ROLE2_ORDER, names = S.ROLE_LABEL,
    get = function() return DR.Pref("role2") end, set = function(v) DR.SetPref("role2", v) end,
    tip = "A second role you can also queue as (a tank with a healing spec finds groups at once)." },
  { kind = "cycle", entry = "elite", label = "Elite group quests", values = { "groups", "solo" }, names = eliteNames,
    get = function() return DR.Pref("elite") end, set = function(v) DR.SetPref("elite", v) end,
    tip = "Offer the quests a group can do only with an elite, or leave them out." },
  { build = boxes, entry = "dungeonSkip", shownIf = boxesShown },
  { key = "dungeonSetNeed", label = "Roll NEED on every piece of a set you collect" },
} })
