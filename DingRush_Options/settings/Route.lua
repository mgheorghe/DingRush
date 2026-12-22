-- DingRush settings, part 8: the Route page (Esc > Options > AddOns > DingRush > Route, /dr settings route).
local DR = DingRush
local S = DR.Settings
local format, tonumber = string.format, tonumber

local function pref(key) return function() return DR.Pref(key) end end
local function setPref(key) return function(v) DR.SetPref(key, v) end end
local function names(order, label)
  local out = {}
  for _, v in ipairs(order) do out[v] = label[v] or v end
  return out
end
local function atLevel(v) return v == 0 and "No goal" or format("At level %d", v) end
local function levelNames()
  local out = {}
  for _, v in ipairs(S.MOUNT_LEVELS) do out[v] = atLevel(v) end
  return out
end
local function free() local out = {} for i = 1, 5 do out[i] = format("%d free", i) end return out end
local function mailNames() local out = {} for _, v in ipairs(S.MAIL_IN) do out[v] = format("%dg", v) end return out end
local function noPartner()
  local D = DR.Duo
  local d = D and D.DB and D.DB()
  return not (d and d.partner)
end
local function zones(kind, label, tipText)
  return { kind = "zones", entry = kind, label = label, tip = tipText, scope = "character",
    get = function() return DR.Pref(kind) end,
    add = function() local id, name = S.HereZone() if id then S.SetZone(kind, id, name, true) end end,
    drop = function(id) S.SetZone(kind, id, nil, false) end }
end

local classQuests = DR.Plan.ClassQuestEntry()
classQuests.entry = "classQuests"

local rows = {
  { head = "How you play" },
  { kind = "cycle", entry = "group", label = "How you play", scope = "character", values = { "solo", "group", "party" },
    names = setmetatable({}, { __index = function(_, k) return DR.SettingsSchema.GROUP_LABEL[k] end }), -- (the schema loads later)
    get = pref("group"), set = setPref("group"),
    tip = "Solo only: group quests and dungeons cost a wait. Beta: a party of 5." },
  { kind = "cycle", entry = "objective", label = "Objective", scope = "character", values = S.OBJECTIVE_ORDER,
    names = S.OBJECTIVE_LABEL, get = pref("objective"), set = setPref("objective"),
    tip = "Least play time: time logged off does not count, so log-offs at an inn are planned for rested XP. Race to 60: real time to the first 60 (a new realm's launch): no log-offs planned, a log-off is lost time, every camp is crowded from the first hour." },
  { kind = "cycle", entry = "appetite", label = "Appetite", scope = "character", values = S.APPETITE_ORDER, names = S.APPETITE_LABEL,
    get = function() return (DR.Appetite()) end, set = setPref("appetite"),
    tip = "Level only: nothing, the fastest plan. Level first: a fifth of Complete's. Balanced: half. Complete: the rest, within 10 to 30 percent of play." },
  { kind = "cycle", entry = "logFree", label = "Free log slots", scope = "character", values = { 1, 2, 3, 4, 5 }, names = free(),
    get = function() return DR.LogFree() end, set = setPref("logFree"),
    tip = "The route picks up quests on the way, but always leaves this many quest log slots free (a breadcrumb or the next quest of a chain fits). Below that it offers the least useful quests to drop." },
  classQuests,
  { key = "autoQuest", label = "Accept and hand in route quests" },
  { key = "autoReroute", label = "Re-plan the route by itself" },
  { kind = "check", entry = "duo", label = "Duo: one plan with a partner", scope = "account", grey = noPartner, gnote = "Needs a partner: /dr duo <name>",
    tip = "One plan for you and a partner. Needs the partner's character name, set in the game: /dr duo <name>.",
    get = function() return DR.SettingsSchema.Entry("duo").get() end,
    set = function(v) return DR.SettingsSchema.Entry("duo").set(v) end },
  { head = "Goals" },
  { kind = "cycle", entry = "mount", label = "Mount", scope = "character", values = S.MOUNT_LEVELS, names = levelNames(),
    get = function() return DR.MountBy() or 0 end,
    set = function(v) DR.SetObjective("mount", nil, v ~= 0 and { by = v } or nil) end,
    tip = "The level you want to ride at: the gold for it is a goal." },
  { kind = "cycle", entry = "epicMount", label = "Epic at 60", scope = "character", values = { "off", "on" },
    names = { off = "No goal", on = "Wanted" },
    get = function() return DR.Pref("epicMount") == true and "on" or "off" end,
    set = function(v) DR.SetPref("epicMount", v == "on") end,
    tip = "The epic mount at 60 (the class quest, else epic riding): its gold is held from the auction house's buys." },
  { kind = "cycle", entry = "goldPriority", label = "Priority", scope = "character", values = S.PRIORITY_ORDER, names = S.PRIORITY_LABEL,
    get = pref("goldPriority"), set = setPref("goldPriority"),
    tip = "Fastest to 60: the epic mount may slip, nothing is held. Balanced and Gold at 60: the gold it is short is held, and gold is priced by an hour farming it at 60." },
  { kind = "cycle", entry = "ah", label = "Auction house", scope = "character", values = S.AH_ORDER, names = S.AH_LABEL,
    get = pref("ah"), set = setPref("ah"),
    tip = "None: no auction house stop. Buy only: buys, no sales (a fresh realm or a race to 60)." },
  { kind = "cycle", entry = "mailIn", label = "Gold from outside", scope = "character", values = S.MAIL_IN, names = mailNames(),
    get = pref("mailIn"), set = setPref("mailIn"),
    tip = "Gold you expect from other characters before 60: it pays toward the epic mount first." },
  { key = "copperPerMin", label = "Your time's worth in copper a minute",
    show = function(v) return (tonumber(v) or -1) < 0 and "From your level" or tostring(v) end },
  { head = "Zones" },
  zones("preferZones", "Preferred zones", "Quests here cost a little less in the route's picks and come first in the swap list; the plan's stays do not change."),
  zones("avoidZones", "Zones to avoid", "Quests here cost more in the route's picks (each must then earn half the rate around it) and come last in the swap list; the plan's stays do not change."),
  { head = "Realm" },
  { key = "pvpRealm", label = "PvP realm" },
  { key = "ignoreBattlegrounds", label = "Ignore battleground quests" },
}

S.AddPage({ id = "route", name = "Route", area = "route", rows = rows })
