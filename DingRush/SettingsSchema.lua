-- The settings schema: every preference that changes the plan or the advice, with options, default, scope and whether it
-- re-plans, built from Settings.lua, DR.PREF_DEFAULTS and Survey.ITEMS. The site reads docs/settings.schema.json; the addon
-- reads and writes a settings object by it ({v = 1, [key] = value}; Check, Diff, Apply, Undo). A paste sets only the site's entries.
local _, DR = ...
local S = DR.Settings

local Schema = { VERSION = 1 }
DR.SettingsSchema = Schema
-- How you play (#452): "party" is a full party of 5, Beta (no full party has leveled with it yet).
Schema.GROUP_LABEL = { solo = "Solo only", group = "Group opportunistically", party = "Level as a group (Beta)" }

local format, tostring, tonumber, type, pairs, ipairs, pcall = string.format, tostring, tonumber, type, pairs, ipairs, pcall
local floor, tsort, tconcat = math.floor, table.sort, table.concat
local unpack = table.unpack or unpack
local function st()
  if type(DingRushDB) ~= "table" then return {} end
  DingRushDB.settings = DingRushDB.settings or {}
  return DingRushDB.settings
end

-- The groups, in the site's order: the character, then the areas (S.AREAS).
Schema.GROUPS = {
  { id = "character", label = "Who you are leveling" },
  { id = "route", label = "Route" },
  { id = "maps", label = "Maps" },
  { id = "dungeons", label = "Dungeons" },
  { id = "professions", label = "Professions" },
  { id = "gear", label = "Gear" },
  { id = "bags", label = "Bags and alts" },
  { id = "window", label = "Window and alerts" },
  { id = "data", label = "Data" },
}
-- The old group of an entry with no area, and its group now.
local OLD_GROUP = { play = "route", zones = "route", goals = "route", advice = "route", display = "window", recording = "data" }

-- The account toggles of Settings.lua (S.ACCOUNT) by key: default and whether the site offers it. A key missing here
-- has no default and fails tests/block_settings334.lua.
Schema.ACCOUNT_META = {
  arrow = { display = true, default = "auto", site = true },
  autoQuest = { default = true, site = true },
  autoReroute = { default = true, site = true },
  mapRoute = { display = true, default = true, site = true },
  mapArrows = { display = true, default = "small", site = true },
  minimapRoute = { display = true, default = true, site = true },
  dungeonMapAuto = { display = true, default = true, site = false, cmd = "/dr dungeon map" },
  dungeonMapTilt = { display = true, default = false, site = false },
  dungeonMinimap = { display = true, default = true, site = false, cmd = "/dr dungeon minimap on | off" },
  dungeonMiniWords = { display = true, default = true, site = false },
  dungeonMiniZoom = { display = true, default = true, site = false },
  dungeonBig = { display = true, default = false, site = false, cmd = "/dr dungeon big on | off" },
  townSupplyLevel = { default = 6, site = true },
  soulShardKeep = { default = 10, site = true },
  skin = { display = true, default = true, site = true },
  uploadNote = { default = true, site = false },
  questieFocus = { display = true, default = true, site = true },
  profVis = { display = true, default = true, site = true, scope = "character",
    store = "DingRushDB.settings.profVis[<character>].smart" },
  radarSkull = { display = true, default = true, site = true },
  radarNames = { display = true, default = {}, site = false },
  minimapButton = { display = true, default = true, site = true, store = "DingRushDB.minimap.hide (inverted)" },
  bankAlt = { default = "", site = false, scope = "realm", cmd = "/dr settings bankalt <name> | me | clear",
    store = "DingRushDB.bank.alts[<realm and faction>]",
    note = "A character's name: set in the game." },
  mailCloth = { default = true, site = true, store = "DingRushDB.account.mailRoutes.global.cloth" },
  mailGreens = { default = true, site = true, store = "DingRushDB.account.mailRoutes.global.greens" },
  mailRecipes = { default = true, site = true, store = "DingRushDB.account.mailRoutes.global.recipes" },
  mailOwn = { default = false, site = true, store = "DingRushDB.account.mailRoutes.global.own" },
  ignoreBattlegrounds = { default = true, site = false },
  pvpRealm = { default = false, site = false }, -- #478: off = PvE (Model.HOSTILE.PVP)
  debug = { default = false, site = false },
}
-- The account settings with no entry in S.ACCOUNT (DingRushDB.settings.<key>): an area page's row draws each (S.Entry).
-- clear: the value that stores nothing; onNil: on is stored as nil (read as "not false"); area: its page (S.AREAS).
Schema.PLAIN = {
  { key = "autoSellJunk", area = "bags", label = "Sell grey items at a vendor", kind = "check", default = true },
  { key = "autoRepair", area = "bags", label = "Repair at a vendor", kind = "check", default = true },
  { key = "live", area = "window", label = "Live hints (/dr live)", kind = "check", default = true, cmd = "/dr live on | off" },
  { key = "stream", area = "data", label = "Go live: status lines for the uploader (/dr stream)", kind = "check", default = false,
    cmd = "/dr stream on | off",
    get = function() return st().stream == true end,
    set = function(v) if DR.Stream then DR.Stream.Set(v == true) else st().stream = v == true or nil end end },
  { key = "verChannel", area = "data", label = "Version check channel", kind = "check", default = true,
    tip = "Hear of a newer DingRush from any player who runs it, over a hidden channel that carries only the version. Skipped when your channel list is nearly full.",
    get = function() return st().verChannel ~= false end,
    set = function(v)
      if DR.VersionCheck then DR.VersionCheck.SetChan(v == true)
      elseif v then st().verChannel = nil else st().verChannel = false end
    end },
  { key = "streamCombat", area = "data", label = "Go live: combat log positions (/dr stream combat)", kind = "check", default = false,
    cmd = "/dr stream combat on | off",
    get = function() return st().streamCombat == true end,
    set = function(v) st().streamCombat = v == true or nil end },
  { key = "liveSoft", area = "professions", label = "Soft target for gathering nodes (changes the Interact Key settings)", kind = "check",
    default = false, cmd = "/dr gather soft on | off",
    get = function() return st().liveSoft == true end,
    set = function(v)
      local L = DR.Live
      if not (L and L.SetSoftTarget and L:SetSoftTarget(v)) then return false end
      st().liveSoft = v and true or nil
      return true
    end },
  { key = "liveGatherData", area = "professions", label = "Load mining and herb spots", kind = "check", default = true, onNil = true, },
  { key = "liveNudge", area = "professions", label = "Gathering node nudge", kind = "check", default = true, onNil = true, display = true,
    cmd = "/dr gather nudge on | off" },
  { key = "liveGatherSound", area = "professions", label = "Sound on a gathering node", kind = "check", default = true, onNil = true,
    display = true, cmd = "/dr gather sound on | off" },
  { key = "liveTrack", area = "professions", label = "Gathering tracking hint", kind = "check", default = true, onNil = true, display = true,
    cmd = "/dr gather track on | off" },
  { key = "dropTip", area = "window", label = "Drop rates on a mob's tooltip", kind = "check", default = true, onNil = true,
    tip = "On a mob that drops an item you need: its drop rate, kills left and dry run." },
  { key = "radar", area = "window", label = "Named-mob radar", kind = "check", default = true, onNil = true, display = true,
    cmd = "/dr radar on | off" },
  { key = "radarSound", area = "window", label = "Radar: sound on a sighting", kind = "check", default = true, onNil = true,
    display = true, cmd = "/dr radar sound on | off" },
  { key = "radarRares", area = "window", label = "Radar: rares of the client", kind = "check", default = true, onNil = true,
    display = true, cmd = "/dr radar rares on | off" },
  { key = "hereHidden", area = "window", label = "Here tile hidden", kind = "check", default = false, display = true,
    cmd = "/dr here on | off" },
  { key = "navHidden", area = "window", label = "Step window hidden", kind = "check", default = false, display = true },
  { key = "navLocked", area = "window", label = "Step window locked", kind = "check", default = false, display = true,
    cmd = "/dr lock on | off" },
  { key = "bigItemOff", area = "window", label = "Big quest item button off", kind = "check", default = false, display = true,
    cmd = "/dr useitem on | off" },
  { key = "profHidden", area = "professions", label = "Professions tile hidden", kind = "check", default = false, display = true },
  { key = "dungeonMapStyle", area = "maps", label = "Dungeon map style", kind = "choice", default = "painted", display = true,
    options = { { value = "painted", label = "Painted map" }, { value = "plan", label = "Floor plan" }, { value = "tiles", label = "Map tiles" } },
    note = "Painted (#1259), else the plan (#1002).",
    tip = "Painted map: the game's own, your floor alone; elsewhere the floor plan. Map tiles: old minimap pictures.",
    set = function(v)
      st().dungeonMapStyle = v
      local D = DR.Dungeon
      if D and D.MapDraw and D.mapFrame and D.mapFrame:IsShown() then D.MapDraw() end
      return true
    end },
  { key = "dungeonSetNeed", area = "dungeons", label = "Roll NEED on every piece of a set you collect", kind = "check", default = false, },
  { key = "copperPerMin", area = "route", label = "Your time's worth in copper a minute (-1: from your level)", kind = "number",
    lo = -1, hi = 1000000, default = -1, clear = -1, note = "-1: from your level (Value.CopperPerMin)." },
  { key = "posMoving", area = "data", label = "Seconds between position records while moving", kind = "number", lo = 1, hi = 60,
    default = 5 },
  { key = "posIdle", area = "data", label = "Seconds between position records standing still", kind = "number", lo = 1, hi = 600,
    default = 60 },
}

local function sortedKeys(t)
  local out = {}
  for k in pairs(type(t) == "table" and t or {}) do out[#out + 1] = k end
  tsort(out, function(a, b) return tostring(a) < tostring(b) end)
  return out
end
local function opts(values, labelOf)
  local out = {}
  for _, v in ipairs(values) do out[#out + 1] = { value = v, label = labelOf and labelOf(v) or tostring(v) } end
  return out
end
local function isList(v) return type(v) == "table" end

-- The character: the game decides; the object carries it. The planner's race names (tools/atlas.py PLAN_PAIRS) for the race tokens.
Schema.RACE_PLAN = { Scourge = "Undead" }
Schema.RACE_ID_PLAN = { [95] = "SkyborneAlliance", [96] = "SkyborneHorde" }

local function call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local r = { pcall(fn, ...) }
  if not r[1] then return nil end
  for i = 2, #r do r[i] = DR.Plain(r[i]) end
  return unpack(r, 2)
end
-- {faction, race, class, spec} of the character played (nil fields when the game does not say).
function Schema.Identity()
  local _, race, raceID = call(UnitRace, "player")
  local _, class = call(UnitClass, "player")
  race = Schema.RACE_ID_PLAN[tonumber(raceID)] or Schema.RACE_PLAN[race] or race
  local T = DR.Train
  return { faction = (call(UnitFactionGroup, "player")), race = race, class = class,
    spec = T and T.Spec and call(T.Spec) or nil }
end
-- The talent trees of each class (TrainRules' trees, Train.RULES): {CLASS = {"Arms", ...}}.
local function specsByClass()
  local out = {}
  local rules = DR.Train and DR.Train.RULES or {}
  for _, class in ipairs(sortedKeys(rules)) do
    local trees = {}
    for _, t in ipairs(sortedKeys(rules[class])) do if t ~= "_" and type(t) == "string" then trees[#trees + 1] = t end end
    out[class] = opts(trees)
  end
  return out
end

---------------------------------------------------------------------------
-- The entries
---------------------------------------------------------------------------
local PREF = "DingRushLog.prefs."
local entries, byKey

local function prefEntry(e)
  e.scope, e.replans, e.site = e.scope or "character", true, e.site ~= false
  if e.pref and e.store == nil then e.store = PREF .. e.pref end
  if e.default == nil and e.pref then e.default = DR.PREF_DEFAULTS[e.pref] end
  if e.get == nil and e.pref then local k = e.pref; e.get = function() return DR.Pref(k) end end
  if e.set == nil and e.pref then local k = e.pref; e.set = function(v) return DR.SetPref(k, v) end end
  return e
end

-- The zone sets (uiMapIDs): the value is the sorted list of IDs; names come from the game.
local function zoneEntry(key, label, cmd, tip)
  return prefEntry({ key = key, label = label, group = "zones", kind = "zones", pref = key, default = {}, cmd = cmd,
    tip = tip,
    get = function()
      local out = {}
      for id in pairs(DR.Pref(key)) do if tonumber(id) then out[#out + 1] = tonumber(id) end end
      tsort(out)
      return out
    end,
    set = function(list)
      local want = {}
      for _, id in ipairs(list) do want[id] = true end
      for id in pairs(DR.Pref(key)) do
        if not want[tonumber(id)] then S.SetZone(key, tonumber(id) or id, nil, false) end
      end
      for _, id in ipairs(list) do
        if DR.Pref(key)[id] == nil then S.SetZone(key, id, DR.ZoneName(id), true) end
      end
      return true
    end })
end

-- The goals no row or command sets yet (DR.SetObjective): gold, reputation, a zone's quests or exploring.
local GOAL_KINDS = { gold = true, rep = true, zone = true }
local function isGoalRec(o)
  return type(o) == "table" and GOAL_KINDS[o.kind] and not o.avoid and (o.kind ~= "zone" or o.what ~= nil)
end
local GOAL_FIELDS = { "kind", "key", "target", "by", "what", "share" }
local function goalCopy(o)
  local c = {}
  for _, f in ipairs(GOAL_FIELDS) do c[f] = o[f] end
  return c
end
local function goalSig(o)
  local parts = {}
  for _, f in ipairs(GOAL_FIELDS) do parts[#parts + 1] = tostring(o[f]) end
  return tconcat(parts, ",")
end
local function goalsEntry()
  return prefEntry({ key = "goals", label = "Gold, reputation and zone goals", group = "goals", kind = "goals",
    store = PREF .. "objectives", objKinds = { "gold", "rep", "zone" }, default = {}, site = false,
    note = "Records as DR.SetObjective takes them: {kind = gold, target = copper, by}, {kind = rep, key = faction, "
      .. "target = honored}, {kind = zone, key = uiMapID, what = quests | explore, by}. No page or command sets them yet.",
    get = function()
      local out = {}
      for _, o in ipairs(DR.Objectives()) do if isGoalRec(o) then out[#out + 1] = goalCopy(o) end end
      tsort(out, function(a, b) return goalSig(a) < goalSig(b) end)
      return out
    end,
    set = function(list)
      local want = {}
      for _, o in ipairs(list) do want[goalSig(o)] = true end
      local drop = {}
      for _, o in ipairs(DR.Objectives()) do if isGoalRec(o) and not want[goalSig(goalCopy(o))] then drop[#drop + 1] = o end end
      for _, o in ipairs(drop) do
        if o.kind == "zone" and o.prefer then -- keep the preferred zone, drop the goal
          DR.SetObjective("zone", o.key, { prefer = true, name = o.name })
        else
          DR.SetObjective(o.kind, o.key, nil)
        end
      end
      local ok = true
      for _, o in ipairs(list) do
        local rec = goalCopy(o)
        local was = DR.Objective(o.kind, o.key)
        if o.kind == "zone" and was then rec.prefer, rec.name = was.prefer, was.name end
        if was and was.avoid then ok = false -- an avoided zone holds no goal (cleanObjective)
        else ok = DR.SetObjective(o.kind, o.key, rec) and ok end
      end
      return ok
    end })
end

local function professionEntries(add)
  add(prefEntry({ key = "professions", label = "Plan professions", group = "professions", kind = "check",
    pref = "professions", costId = "learn", cmd = "/dr settings professions on | off" }))
  local gather = {}
  for _, p in ipairs(DR.Plan and DR.Plan.GATHER_K and DR.Plan.GATHER_K.profs or {}) do gather[p] = true end
  local names = {}
  for _, n in ipairs(S.PRIMARY) do names[#names + 1] = n end
  for _, n in ipairs(S.SECONDARY) do names[#names + 1] = n end
  for _, n in ipairs(names) do
    local name, k = n, "prof." .. n
    local function rec() return DR.Objective("prof", name) or {} end
    local function pace() return DR.ProfPace(name) or "none" end
    add(prefEntry({ key = k, label = name, group = "professions", kind = "choice", pref = "profs", prof = name,
      store = PREF .. "objectives", default = "none", options = opts(S.PACE_ORDER, function(v) return S.PACE_LABEL[v] end),
      costId = gather[name] and ("gather:" .. name) or nil, showIf = { key = "professions", values = { true } },
      cmd = "/dr settings professions <name> on | off | curve | by <level> | eventually | none",
      get = pace, set = function(v) return DR.SetProfPace(name, v) end }))
    add(prefEntry({ key = k .. ".target", label = name .. ": skill wanted", group = "professions", kind = "number",
      lo = 1, hi = 300, options = opts(S.TARGETS), default = 300, store = PREF .. "objectives", prof = name,
      showIf = { key = k, values = { "curve", "by", "eventually" } },
      get = function() return tonumber(rec().target) or 300 end,
      set = function(v) return DR.SetProfPace(name, pace(), nil, v) end }))
    add(prefEntry({ key = k .. ".by", label = name .. ": by level", group = "professions", kind = "number",
      lo = 1, hi = 60, options = opts(S.BY_LEVELS), default = 60, store = PREF .. "objectives", prof = name,
      showIf = { key = k, values = { "by" } }, cmd = "/dr settings professions <name> by <level>",
      get = function() return tonumber(rec().by) or 60 end,
      set = function(v) return DR.SetProfPace(name, "by", v) end }))
  end
end

local function accountEntries(add)
  local KIND = { cycle = "choice", check = "check", number = "number", text = "text", names = "names" }
  for _, a in ipairs(S.ACCOUNT) do
    local m = Schema.ACCOUNT_META[a.key] or { unlisted = true }
    local e = { key = a.key, label = a.label, kind = KIND[a.kind] or a.kind, scope = m.scope or "account",
      default = m.default, site = m.site and true or false, replans = false, display = m.display == true,
      fixed = a.locked and S.BG_LOCKED or nil, lo = a.lo, hi = a.hi, tip = a.tip, note = m.note or a.note, area = a.area,
      store = m.store or ("DingRushDB.settings." .. a.key), cmd = m.cmd, unlisted = m.unlisted, get = a.get }
    if a.values then e.options = opts(a.values, function(v) return a.names and a.names[v] end) end
    if e.kind == "names" then
      e.get = function()
        local out = {}
        for _, v in pairs(a.get()) do out[#out + 1] = tostring(v) end
        tsort(out)
        return out
      end
      e.set = function(list)
        local want, have = {}, {}
        for _, v in ipairs(list) do want[tostring(v):lower()] = tostring(v) end
        for k, v in pairs(a.get()) do have[tostring(k):lower()] = v end
        for k, v in pairs(have) do if not want[k] then S.Set(a.key, tostring(v), false) end end
        for k, v in pairs(want) do if not have[k] then S.Set(a.key, v, true) end end
        return true
      end
    else
      e.set = function(v) return S.Set(a.key, v) end
    end
    add(e)
  end
  for _, h in ipairs(Schema.PLAIN) do
    local key = h.key
    add({ key = key, label = h.label, kind = h.kind, lo = h.lo, hi = h.hi, default = h.default,
      options = h.options, scope = "account", site = false, replans = false, cmd = h.cmd, note = h.note, area = h.area,
      tip = h.tip,
      display = h.display == true, store = "DingRushDB.settings." .. key,
      get = h.get or function()
        local v = st()[key]
        if h.onNil then return v ~= false end
        if v == nil then return h.default end
        return v
      end,
      set = h.set or function(v)
        if (h.clear ~= nil and v == h.clear) or (h.onNil and v == true) then v = nil end
        st()[key] = v
        return true
      end })
  end
  local Survey = DR.Survey
  for _, it in ipairs(Survey and Survey.ITEMS or {}) do
    local item = it.key
    add({ key = "survey." .. item, label = "Survey: " .. it.label, kind = "check", area = "data",
      default = (Survey.DEFAULT and not it.off) and true or false, scope = "account", site = false, replans = false,
      store = "DingRushDB.settings.survey." .. item,
      get = function() return Survey.On(item) end,
      set = function(v) Survey.Set(item, v); return true end })
  end
end

-- The Gear page's settings (#387, DR.GearSettings.DEFS): per character, read by the advisor at once, never a re-plan.
local function gearEntries(add)
  local GS = DR.GearSettings
  if not GS then return end
  for _, d in ipairs(GS.DEFS) do
    local key = d.key
    local e = { key = "gear." .. key, label = d.label, group = "gear", kind = d.kind, scope = "character",
      default = d.default, replans = false, site = true, display = false, tip = d.tip, lo = d.lo, hi = d.hi,
      store = "DingRushLog.prefs.gear." .. key, cmd = "/dr settings gear " .. d.cmd .. " <value>",
      get = function() return GS.Get(key) end, set = function(v) return GS.Set(key, v) end }
    if d.steps then e.options = opts(d.steps)
    elseif d.options then
      local values, label = {}, {}
      for _, o in ipairs(d.options) do values[#values + 1] = o.value; label[o.value] = o.label end
      e.options = opts(values, function(v) return label[v] end)
    end
    if d.showIf then e.showIf = { key = "gear." .. d.showIf, values = { "own" } } end
    add(e)
  end
end

local function build()
  entries, byKey = {}, {}
  local function add(e)
    e.group = (e.area and e.group ~= "character" and e.group ~= "gear" and e.area) or OLD_GROUP[e.group] or e.group
    entries[#entries + 1] = e
    byKey[e.key] = e
    return e
  end
  -- the character
  local specs = specsByClass()
  local classes = sortedKeys(specs)
  local function idEntry(key, label, extra)
    local e = { key = key, label = label, group = "character", kind = "choice", scope = "character", fixed = true,
      replans = true, site = true, store = "the game",
      get = function() return Schema.Identity()[key] end }
    for k, v in pairs(extra or {}) do e[k] = v end
    return add(e)
  end
  idEntry("faction", "Faction", { options = opts({ "Alliance", "Horde" }) })
  idEntry("race", "Race", { note = "The planner's race names (tools/atlas.py PLAN_PAIRS)." })
  idEntry("class", "Class", { options = opts(classes) })
  idEntry("spec", "Talent tree", { optionsBy = "class", optionsByValue = specs,
    note = "The tree with the most points; the role follows it while the role is \"From your spec\"." })
  -- how you play
  add(prefEntry({ key = "group", label = "How you play", group = "play", kind = "choice", pref = "group",
    options = opts({ "solo", "group", "party" }, function(v) return Schema.GROUP_LABEL[v] end),
    note = "Level as a group is Beta: the math is untested, as no full party has leveled with it yet.",
    cmd = "/dr settings solo | group | party" }))
  add({ key = "duo", label = "Duo: one plan with a partner", group = "play", kind = "check", scope = "account",
    default = false, replans = true, site = false, store = "DingRushDB.duo.on", cmd = "/dr duo <name> | on | off",
    note = "Needs the partner's character name, set in the game (/dr duo <name>).",
    get = function() return DR.Duo and DR.Duo.On and DR.Duo.On() and true or false end,
    set = function(v)
      local D = DR.Duo
      local d = D and D.DB and D.DB()
      if not d or (v and not d.partner) then return false end
      D.Command(v and "on" or "off")
      return true
    end })
  local function roleLabel(v) return S.ROLE_LABEL[v] end
  add(prefEntry({ key = "role", label = "Role", group = "play", kind = "choice", pref = "role",
    options = opts(S.ROLE_ORDER, roleLabel), cmd = "/dr settings role <role> [<dual-spec role>]" }))
  add(prefEntry({ key = "role2", label = "Dual-spec role", group = "play", kind = "choice", pref = "role2",
    options = opts(S.ROLE2_ORDER, roleLabel), cmd = "/dr settings role <role> <dual-spec role>" }))
  add(prefEntry({ key = "elite", label = "Elite group quests", group = "play", kind = "choice", pref = "elite",
    options = opts({ "groups", "solo" }, function(v)
      return v == "groups" and "Offer them for a group" or "Leave out the ones a group needs only for an elite"
    end), cmd = "/dr settings elite groups | solo" }))
  add(prefEntry({ key = "logFree", label = "Free quest log slots", group = "play", kind = "choice", pref = "logFree",
    options = opts({ 1, 2, 3, 4, 5 }), cmd = "/dr settings logfree 1-5" }))
  add(prefEntry({ key = "appetite", label = "Appetite", group = "play", kind = "choice", pref = "appetite",
    options = opts(S.APPETITE_ORDER, function(v) return S.APPETITE_LABEL[v] end), costId = "appetite",
    get = function() return (DR.Appetite()) end, cmd = "/dr settings appetite only | level | balanced | complete" }))
  add(prefEntry({ key = "objective", label = "Objective", group = "play", kind = "choice", pref = "objective",
    options = opts(S.OBJECTIVE_ORDER, function(v) return S.OBJECTIVE_LABEL[v] end),
    tip = "Race: real time to the first 60 (a new realm's launch): no log-offs planned for rested XP.",
    cmd = "/dr settings objective play | race" }))
  add(prefEntry({ key = "classQuests", label = "Do the class quests", group = "play", kind = "check",
    pref = "classQuests", costId = "class", cmd = "/dr settings classquests on | off" }))
  add(prefEntry({ key = "mount", label = "Mount goal (level, 0: no goal)", group = "play", kind = "number", lo = 0,
    hi = 60, options = opts(S.MOUNT_LEVELS, function(v) return v == 0 and "No goal" or format("At level %d", v) end),
    default = 0, store = PREF .. "objectives", objKinds = { "mount" }, cmd = "/dr settings mount <level> | none",
    costId = "mount", get = function() return DR.MountBy() or 0 end,
    set = function(v) return DR.SetObjective("mount", nil, v ~= 0 and { by = v } or nil) end }))
  -- #779: the goals at 60 and what is available; priced by the budget (Model.GoalReserve), never a route switch
  add(prefEntry({ key = "epicMount", label = "Epic mount at 60", group = "goals", kind = "check", pref = "epicMount",
    cmd = "/dr settings epic on | off",
    tip = "Its gold (the class quest, else epic riding) is held from the auction house's buys and prices gold." }))
  add(prefEntry({ key = "goldPriority", label = "Priority", group = "goals", kind = "choice", pref = "goldPriority",
    options = opts(S.PRIORITY_ORDER, function(v) return S.PRIORITY_LABEL[v] end),
    cmd = "/dr settings priority fast | balanced | gold",
    tip = "Fastest to 60: the goal may slip, nothing is held. Balanced and Gold at 60: its shortfall is held, an hour "
      .. "farming its gold at 60 costs 1 or 2 hours of leveling." }))
  add(prefEntry({ key = "ah", label = "Auction house", group = "goals", kind = "choice", pref = "ah",
    options = opts(S.AH_ORDER, function(v) return S.AH_LABEL[v] end), cmd = "/dr settings ah both | buy | none" }))
  add(prefEntry({ key = "mailIn", label = "Gold from outside before 60", group = "goals", kind = "number", lo = 0,
    hi = 1000000, pref = "mailIn", options = opts(S.MAIL_IN, function(v) return format("%dg", v) end),
    cmd = "/dr settings mailin <gold>" }))
  add({ key = "deathwarp", label = "Die on purpose to reach a graveyard (deathwarp)", group = "play", kind = "check",
    default = true, scope = "character", replans = true, site = false, page = false, pref = "deathwarp",
    store = PREF .. "deathwarp", note = "No page or command sets it (DR.SetPref refuses it): a yes/no on a route choice, which the router prices; off makes the warp cost more.",
    get = function() return DR.Pref("deathwarp") ~= false end,
    set = function(v)
      DR.Prefs().deathwarp = (v == false) and false or nil
      DR.PrefsChanged("deathwarp")
      return true
    end })
  -- dungeons
  add(prefEntry({ key = "dungeons", label = "Dungeons", group = "dungeons", kind = "choice", pref = "dungeons",
    options = opts(S.DUNGEON_MODES, function(v) return S.DUNGEON_MODE_LABEL[v] end), default = "pay",
    store = PREF .. "objectives", objKinds = { "dungeon" }, costId = "dungeons",
    cmd = "/dr settings dungeons on | off | once",
    get = function() return DR.DungeonMode() end, set = function(v) return DR.SetDungeonMode(v) end }))
  local dungeons = {}
  for _, d in ipairs(S.Dungeons()) do
    dungeons[#dungeons + 1] = { value = d.key, label = tostring(d.name), lo = tonumber(d.lo), hi = tonumber(d.hi),
      area = tonumber(d.area) }
  end
  local area = {}
  for _, d in ipairs(dungeons) do area[d.value] = d.area end
  add(prefEntry({ key = "dungeonSkip", label = "Dungeons left out", group = "dungeons", kind = "set",
    pref = "dungeonSkip", options = dungeons, default = {}, showIf = { key = "dungeons", values = { "pay", "once" } },
    cmd = "/dr settings dungeons <name> on | off",
    get = function() return sortedKeys(DR.Pref("dungeonSkip")) end,
    set = function(list)
      local want = {}
      for _, k in ipairs(list) do want[k] = true end
      for _, k in ipairs(sortedKeys(DR.Pref("dungeonSkip"))) do
        if not want[k] then DR.SetPrefMember("dungeonSkip", k, nil) end
      end
      for _, k in ipairs(list) do
        if DR.Pref("dungeonSkip")[k] == nil then DR.SetPrefMember("dungeonSkip", k, area[k] or true) end
      end
      return true
    end }))
  professionEntries(add)
  add(zoneEntry("preferZones", "Preferred zones", "/dr settings prefer | unprefer [here | <zone>]",
    "Quests here cost a little less in the route's picks; the plan's stays do not change."))
  add(zoneEntry("avoidZones", "Zones to avoid", "/dr settings avoid | unavoid [here | <zone>]",
    "Quests here cost more (a price, never a ban); the plan's stays do not change."))
  add(goalsEntry())
  gearEntries(add)
  accountEntries(add)
end

-- Every entry in the site's order (built once; Schema.Reset builds them again, for the tests).
function Schema.Entries()
  if not entries then build() end
  return entries
end
function Schema.Entry(key)
  if not entries then build() end
  return byKey[key]
end
function Schema.Reset() entries, byKey = nil, nil end

---------------------------------------------------------------------------
-- The schema as plain data (tests/dump_settings334.lua writes it as JSON)
---------------------------------------------------------------------------
local EXPORT = { "key", "label", "group", "kind", "scope", "default", "options", "lo", "hi", "replans", "display",
  "site", "fixed", "showIf", "costId", "cmd", "store", "pref", "prof", "objKinds", "tip", "note", "optionsBy",
  "optionsByValue", "unlisted" }
local function copy(v)
  if type(v) ~= "table" then return v end
  local c = {}
  for k, x in pairs(v) do c[k] = copy(x) end
  return c
end
function Schema.Export()
  local out = { version = Schema.VERSION, groups = copy(Schema.GROUPS), entries = {} }
  for _, e in ipairs(Schema.Entries()) do
    local x = { page = e.page ~= false }
    for _, f in ipairs(EXPORT) do x[f] = copy(e[f]) end
    if x.display == nil then x.display = false end
    out.entries[#out.entries + 1] = x
  end
  return out
end

---------------------------------------------------------------------------
-- The settings object: {v = VERSION, [key] = value}
---------------------------------------------------------------------------
local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  if #a ~= #b then return false end
  for i = 1, #a do
    if type(a[i]) == "table" then
      if goalSig(a[i]) ~= goalSig(b[i] or {}) then return false end
    elseif a[i] ~= b[i] then return false end
  end
  return true
end
Schema.Same = same

local function hasOption(e, v)
  for _, o in ipairs(e.options or {}) do if o.value == v then return true end end
  return false
end
local STANDINGS = { neutral = true, friendly = true, honored = true, revered = true, exalted = true }
local function whole(v, lo, hi)
  v = tonumber(v)
  return v ~= nil and v == floor(v) and v >= lo and v <= hi and v or nil
end
-- A goal record as DR.SetObjective would store it, or nil and why (a record it would refuse or change).
local function cleanGoal(o)
  if not (type(o) == "table" and GOAL_KINDS[o.kind]) then return nil, "gold, rep or zone records" end
  local c = goalCopy(o)
  if c.by ~= nil and not whole(c.by, 1, 60) then return nil, "a goal's level from 1 to 60" end
  if c.share ~= nil and not tonumber(c.share) then return nil, "a goal's share is a number" end
  if c.kind == "zone" then
    c.key = whole(c.key, 1, 1e9)
    if not c.key or (c.what ~= "quests" and c.what ~= "explore") then return nil, "a zone goal: a uiMapID and quests or explore" end
  elseif c.kind == "gold" then
    c.key, c.target = nil, whole(c.target, 0, 1e9)
    if not c.target then return nil, "a gold goal: its target in copper" end
  else
    if type(c.key) ~= "string" or c.key == "" then return nil, "a reputation goal: its faction" end
    c.target = c.target or "honored"
    if not STANDINGS[c.target] then return nil, "a reputation goal: neutral to exalted" end
  end
  if c.kind ~= "zone" then c.what = nil end
  -- the defaults DR.SetObjective fills in, so a record without them reads back the same
  local OBJ = DR.OBJ or {}
  c.share = tonumber(c.share) or OBJ.SHARE
  if c.kind == "gold" then c.by = c.by or OBJ.BY end
  return c
end

-- A value made valid for its entry, or nil and why.
local function clean(e, v)
  local k = e.kind
  if k == "check" then
    if type(v) ~= "boolean" then return nil, "on or off" end
    return v
  elseif k == "choice" then
    if not hasOption(e, v) then return nil, "not one of its options" end
    return v
  elseif k == "number" then
    v = whole(v, e.lo or -math.huge, e.hi or math.huge)
    if not v then return nil, format("a whole number from %s to %s", tostring(e.lo), tostring(e.hi)) end
    return v
  elseif k == "text" then
    if type(v) ~= "string" then return nil, "a text" end
    return v
  elseif k == "set" or k == "names" or k == "zones" then
    if not isList(v) then return nil, "a list" end
    local out, seen = {}, {}
    for _, x in ipairs(v) do
      if k == "zones" then x = whole(x, 1, 1e9) end
      if x == nil or (k == "set" and not hasOption(e, x)) or (k == "names" and type(x) ~= "string") then
        return nil, k == "zones" and "a list of uiMapIDs" or "a list of its options"
      end
      if not seen[x] then seen[x], out[#out + 1] = true, x end
    end
    if k == "zones" then tsort(out) else tsort(out, function(a, b) return tostring(a) < tostring(b) end) end
    return out
  elseif k == "goals" then
    if not isList(v) then return nil, "a list" end
    local out = {}
    for _, o in ipairs(v) do
      local c, why = cleanGoal(o)
      if not c then return nil, why end
      out[#out + 1] = c
    end
    tsort(out, function(a, b) return goalSig(a) < goalSig(b) end)
    return out
  end
  return nil, "unknown kind " .. tostring(k)
end
Schema.Clean = clean

-- The settings now. all = every entry, else the site's (site = true) only.
function Schema.Read(all)
  local out = { v = Schema.VERSION }
  for _, e in ipairs(Schema.Entries()) do
    if (all or e.site) and e.get then
      local ok, v = pcall(e.get)
      if ok then out[e.key] = v end
    end
  end
  return out
end
-- The settings object of this character (the site's entries; all = every one), for the text formats (#341).
function DR.SettingsObject(all) return Schema.Read(all) end

-- The problems that stop Apply (unless opts.force for "other").
Schema.BLOCKING = { version = true, other = true }

-- obj checked: -> the values to apply {key = value} and the problems {key, kind, why}. Kinds: "version", "other" (not this
-- character's: nothing applies without opts.force), "spec" (a note), "unknown", "bad", "notsite" (needs opts.all), "locked".
-- Changes nothing. opts: all (every entry, for in-game use), force (another character's object).
function Schema.Check(obj, opts)
  opts = opts or {}
  local vals, problems = {}, {}
  local function bad(k, kind, why) problems[#problems + 1] = { key = k, kind = kind, why = why } end
  if type(obj) ~= "table" then
    bad("", "version", "not a settings object")
    return vals, problems
  end
  if obj.v ~= nil and tonumber(obj.v) ~= Schema.VERSION then
    bad("v", "version", format("version %s; this addon reads %d", tostring(obj.v), Schema.VERSION))
    return vals, problems
  end
  local id = Schema.Identity()
  for _, k in ipairs(sortedKeys(obj)) do
    local e = Schema.Entry(k)
    if k == "v" then -- the version, checked above
    elseif not e then
      bad(k, "unknown", "not a setting of this addon version")
    elseif e.fixed then
      local mine = e.group == "character"
      local have
      if mine then have = id[k] elseif e.get then have = e.get() end
      if have ~= nil and obj[k] ~= have then
        bad(k, mine and (k == "spec" and "spec" or "other") or "locked", format(mine and "this character's is %s, not %s"
          or "locked at %s, not %s", tostring(have), tostring(obj[k])))
      end
    elseif not (e.site or opts.all) then
      bad(k, "notsite", "set in the game only")
    else
      local v, why = clean(e, obj[k])
      if v == nil then bad(k, "bad", why) else vals[k] = v end
    end
  end
  -- a zone is preferred or avoided, never both; an avoided zone holds no goal (DR.SetObjective)
  local pz, az = vals.preferZones, vals.avoidZones
  if pz and az then
    local inAvoid = {}
    for _, id2 in ipairs(az) do inAvoid[id2] = true end
    for _, id2 in ipairs(pz) do
      if inAvoid[id2] then
        bad("avoidZones", "bad", format("zone %d is in both lists", id2))
        vals.preferZones, vals.avoidZones = nil, nil
        break
      end
    end
  end
  if vals.goals then
    local avoided = {}
    if az then for _, m in ipairs(az) do avoided[m] = true end
    else for m in pairs(DR.Pref("avoidZones")) do avoided[tonumber(m) or m] = true end end
    for _, g in ipairs(vals.goals) do
      if g.kind == "zone" and avoided[g.key] then
        bad("goals", "bad", format("zone %d is avoided: it holds no goal", g.key))
        vals.goals = nil
        break
      end
    end
  end
  return vals, problems
end

-- Is entry e shown (its showIf met) with the values vals, else the current ones (now(key))?
local function shown(e, vals, now)
  local c = e.showIf
  if not c then return true end
  local v = vals[c.key]
  if v == nil then v = now(c.key) end
  for _, w in ipairs(c.values) do if v == w then return true end end
  return false
end
local function current(key)
  local e = Schema.Entry(key)
  if not (e and e.get) then return nil end
  local ok, v = pcall(e.get)
  if ok then return v end
  return nil
end

-- What applying obj would change: {key, label, from, to} in the schema's order, and the problems (Check's).
-- opts as Check's, and exact (rows hidden by showIf too: the undo).
function Schema.Diff(obj, opts)
  opts = opts or {}
  local vals, problems = Schema.Check(obj, opts)
  local now = Schema.Read(true)
  local out = {}
  for _, e in ipairs(Schema.Entries()) do
    local to = vals[e.key]
    if to ~= nil and not e.fixed and (opts.exact or shown(e, vals, function(k) return now[k] end))
      and not same(now[e.key], to) then
      out[#out + 1] = { key = e.key, label = e.label, from = now[e.key], to = to }
    end
  end
  return out, problems
end

-- Apply obj (opts as Diff's): each setting through the setter its page row or slash command uses (the router plans again),
-- compared with its value at that moment, as one setter can move another. -> the changes ({key, label, from, to, ok}), the
-- problems, and the undo object (nil when a blocking problem stopped it before any change).
function Schema.Apply(obj, opts)
  opts = opts or {}
  local vals, problems = Schema.Check(obj, opts)
  for _, p in ipairs(problems) do
    if p.kind == "version" or (Schema.BLOCKING[p.kind] and not opts.force) then return {}, problems, nil end
  end
  local undo = Schema.Read(true)
  for _, e in ipairs(Schema.Entries()) do if e.fixed then undo[e.key] = nil end end
  local changes = {}
  for _, e in ipairs(Schema.Entries()) do
    local to = vals[e.key]
    if to ~= nil and not e.fixed and (opts.exact or shown(e, vals, current)) then
      local from = current(e.key)
      if not same(from, to) then
        local ok, res = pcall(e.set, to)
        local c = { key = e.key, label = e.label, from = from, to = to, ok = ok and res ~= false }
        changes[#changes + 1] = c
        if not c.ok then
          problems[#problems + 1] = { key = e.key, kind = "bad", why = ok and "the addon refused it" or tostring(res) }
        end
      end
    end
  end
  return changes, problems, undo
end
-- Put back what an Apply changed (its undo object: every entry, hidden rows too).
function Schema.Undo(undo)
  return Schema.Apply(undo, { all = true, force = true, exact = true })
end
