-- DingRush settings page (#119): Esc > Options > AddOns > DingRush, and /dr settings.
-- Per character DingRushLog.prefs (keys: Core's DR.Pref; objectives: DR.SetObjective; tools/newchar.py reads it),
-- for all characters DingRushDB.settings. Preferences price the route (Router, Dungeon, ProfPick); a change replans.
local _, DR = ...

local S = { controls = {} }
DR.Settings = S

local format, tostring, tonumber, type, pairs, ipairs, pcall = string.format, tostring, tonumber, type, pairs, ipairs, pcall
local floor, min, max = math.floor, math.min, math.max
local tsort, tconcat = table.sort, table.concat

local function say(msg) DR.Print(msg) end
local function st()
  if type(DingRushDB) ~= "table" then return {} end
  DingRushDB.settings = DingRushDB.settings or {}
  return DingRushDB.settings
end

S.PRIMARY = { "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Herbalism", "Leatherworking", "Mining",
  "Skinning", "Tailoring" }
S.SECONDARY = { "Cooking", "First Aid", "Fishing" }
S.ROLE_LABEL = { auto = "From your spec", tank = "Tank", healer = "Healer", dps = "Damage", none = "None" }
S.ROLE_ORDER = { "auto", "tank", "healer", "dps" }
S.ROLE2_ORDER = { "none", "tank", "healer", "dps" }
-- The objective rows (DR.SetObjective): appetite, profession pace and target, mount level, dungeon mode.
S.APPETITE_ORDER = { "only", "level", "balanced", "complete" }
S.APPETITE_LABEL = { only = "Level only", level = "Level first", balanced = "Balanced", complete = "Complete" }
S.OBJECTIVE_ORDER = { "play", "race" } -- #481
S.OBJECTIVE_LABEL = { play = "Least play time", race = "Race to 60" }
S.PACE_ORDER = { "none", "curve", "by", "eventually", "off" }
S.PACE_LABEL = { none = "No opinion", curve = "On the curve", by = "Max by a level", eventually = "Some day",
  off = "Not interested" }
S.PACE_WORDS = { curve = "on the curve", eventually = "some day" } -- "by": "max by <level>"
S.TARGETS = { 75, 150, 225, 300 }
S.BY_LEVELS = { 20, 25, 30, 35, 40, 45, 50, 55, 60 }
S.MOUNT_LEVELS = { 0, 40, 45, 50, 55, 60 } -- 0: no goal
S.PRIORITY_ORDER = { "fast", "balanced", "gold" } -- #779: Model.GOAL's W_*
S.PRIORITY_LABEL = { fast = "Fastest to 60", balanced = "Balanced", gold = "Gold at 60" }
S.AH_ORDER = { "both", "buy", "none" }
S.AH_LABEL = { both = "Buy and sell", buy = "Buy only", none = "None" }
S.MAIL_IN = { 0, 50, 100, 250, 500, 1000 } -- gold from outside before 60
S.DUNGEON_MODES = { "pay", "once", "off" }
S.DUNGEON_MODE_LABEL = { pay = "When they pay", once = "Every one once", off = "Off" }

-- The account toggles: get / set with the same side effects as their slash commands
S.ACCOUNT = {
  { key = "arrow", label = "Arrow", kind = "cycle", values = { "auto", "journeys", "tomtom", "both" },
    names = { auto = "Auto", journeys = "Journeys pin", tomtom = "TomTom arrow", both = "Both" },
    tip = "Auto: the Journeys pin with Naowh Forever Utilities, else TomTom's arrow, else the game's own waypoint (no addon needed).",
    get = function() return st().arrow or "auto" end,
    set = function(v) if DR.commands.arrow then DR.commands.arrow(v) else st().arrow = v end end },
  { key = "autoQuest", label = "Accept and hand in route quests", kind = "check",
    tip = "Hold Shift at the quest giver to do it yourself.",
    get = function() return st().autoQuest ~= false end,
    set = function(v) st().autoQuest = v and true or false end },
  { key = "autoReroute", label = "Re-plan the route by itself", kind = "check",
    tip = "Off: the route changes only when you ask (/dr replan).",
    get = function() return st().autoReroute ~= false end,
    set = function(v) st().autoReroute = v and true or false end },
  { key = "mapRoute", label = "Route on the world map", kind = "check",
    tip = "Lines for the next legs and a pin at each stop, the alternative route fainter (/dr map).",
    get = function() return st().mapRoute ~= false end,
    set = function(v)
      if DR.commands.map then DR.commands.map(v and "on" or "off") else st().mapRoute = v and true or false end
    end },
  { key = "mapArrows", label = "Map direction arrows", kind = "cycle", values = { "small", "off" },
    names = { small = "Small", off = "Off" },
    tip = "A small chevron and number on each leg of the world-map route; Off keeps the coloured dots only.",
    get = function() return st().mapArrows == "off" and "off" or "small" end,
    set = function(v)
      st().mapArrows = v == "off" and "off" or nil -- nil = small
      if DR.Map and DR.Map.Mark then DR.Map:Mark() end -- redraw on the next map pass
    end },
  { key = "minimapRoute", label = "Minimap route dots", kind = "check",
    tip = "The leg you are on and the next two as small dots on the minimap, in the world map's leg colours, along the roads (Naowh Journeys' walking maps when installed).",
    get = function() return st().minimapRoute ~= false end,
    set = function(v)
      if v then st().minimapRoute = nil else st().minimapRoute = false end -- nil = on
      local MR = DR.MiniRoute
      if MR then
        MR:Mark()
        if not v and MR.Hide then MR:Hide() end
      end
    end },
  { key = "townSupplyLevel", label = "Food and drink errands from level", kind = "number", lo = 1, hi = 60,
    tip = "Below it, mobs die fast and food is not worth the walk.",
    get = function() return tonumber(st().townSupplyLevel) or 6 end,
    set = function(v) st().townSupplyLevel = v end },
  { key = "soulShardKeep", label = "Soul Shards to keep (warlock)", kind = "number", lo = 0, hi = 40,
    tip = "Past it, full bags offer the extra shards to destroy. Shards never get a bag mark and are never mailed.",
    get = function() return tonumber(st().soulShardKeep) or 10 end,
    set = function(v) st().soulShardKeep = v end },
  { key = "skin", label = "Skinning marks on beasts and corpses", kind = "check",
    tip = "Only for a character with Skinning.",
    get = function() return st().skin ~= false end,
    set = function(v)
      if DR.commands.skin then DR.commands.skin(v and "on" or "off")
      elseif v then st().skin = nil else st().skin = false end -- nil = on ("x and false or nil" is always nil)
    end },
  { key = "uploadNote", label = "Chat notice to upload your play", kind = "check",
    tip = "A line in chat once a day while recorded play is not reaching the website (/dr uploadnote). Off: /dr status and the Data page still show it; a warning that play was dropped still shows.",
    get = function() return st().uploadNote ~= false end,
    set = function(v)
      if DR.commands.uploadnote then DR.commands.uploadnote(v and "on" or "off")
      elseif v then st().uploadNote = nil else st().uploadNote = false end -- nil = on
    end },
  { key = "questieFocus", label = "Questie shows only the current quest", kind = "check",
    get = function() return st().questieFocus ~= false end,
    set = function(v)
      if DR.commands.focus then DR.commands.focus(v and "on" or "off") else st().questieFocus = v and true or false end
    end },
  { key = "profVis", label = "Professions tile: only what matters here", kind = "check",
    tip = "Off: every profession is always on the tile.",
    get = function()
      local UI = DR.UI
      if UI and UI.ProfVis then return UI.ProfVis().smart ~= false end
      return true
    end,
    set = function(v)
      local UI = DR.UI
      if UI and UI.SetProfSmart then UI:SetProfSmart(v) end
    end },
  { key = "radarSkull", label = "Radar: skull button on a sighting", kind = "check",
    tip = "A skull at the end of the \"Seen:\" title. Click it to target the mob and mark it; the game lets only your click put a mark on, so the radar never marks by itself.",
    get = function() return st().radarSkull ~= false end,
    set = function(v)
      if DR.commands.radar then DR.commands.radar("skull " .. (v and "on" or "off"))
      elseif v then st().radarSkull = nil else st().radarSkull = false end -- nil = on
    end },
  { key = "radarNames", label = "Radar: named mobs to watch for", kind = "names",
    tip = "Type a name and press Enter; click a name to drop it.",
    get = function() return type(st().radarNames) == "table" and st().radarNames or {} end,
    set = function(name, on)
      if DR.commands.radar then DR.commands.radar((on and "add " or "remove ") .. name)
      else
        st().radarNames = type(st().radarNames) == "table" and st().radarNames or {}
        st().radarNames[name:lower()] = on and name or nil
      end
    end },
  { key = "minimapButton", label = "Minimap button", kind = "check",
    tip = "A button on the minimap ring: click for these settings, right click for a menu.",
    get = function() return not (DR.Minimap and DR.Minimap.Hidden()) end,
    set = function(v) if DR.Minimap then DR.Minimap.SetHidden(not v) end end },
  -- #172: the bank alt of this realm and faction (DingRushDB.bank.alts, DR.Bank)
  { key = "bankAlt", label = "Bank alt (this account's characters here)", kind = "text",
    tip = "A low-level alt parked at a city mailbox and auction house. Your characters mail it what a later level or skill needs (it comes back when the plan gets there) and what sells better on the auction house, so the bags stay free for loot. Every letter and every auction is your click. Empty: the route profile's mail alt, else the best of your other characters in this world and faction (from level 8, one lower than the character you play), and the first letter to it makes it the setting. Pick lists them; Clear goes back to the automatic pick.",
    get = function() return DR.Bank and DR.Bank:Setting() or "" end,
    set = function(v) if DR.Bank then DR.Bank:SetAlt(v) end end },
  -- new #115: which of your other characters take what (DR.AltMail): the learnt defaults from their professions
  { key = "mailCloth", label = "Mail cloth to an alt with Tailoring", kind = "check",
    tip = "Cloth in your bags is marked with a letter and goes to the alt that has Tailoring (not when you have Tailoring yourself, or First Aid uses it).",
    get = function() return DR.AltMail and DR.AltMail.Pref("cloth") or false end,
    set = function(v) if DR.AltMail then DR.AltMail.SetPref("cloth", v) end end },
  { key = "mailGreens", label = "Mail BoE gear to an alt with Enchanting", kind = "check",
    tip = "Unbound green and blue gear you have no use for is marked with a letter and goes to the alt that has Enchanting, to disenchant.",
    get = function() return DR.AltMail and DR.AltMail.Pref("greens") or false end,
    set = function(v) if DR.AltMail then DR.AltMail.SetPref("greens", v) end end },
  { key = "mailRecipes", label = "Mail recipes to an alt", kind = "check",
    tip = "A recipe for a profession you do not have goes to the alt that has it (to learn), else to the alt that posts on the auction house.",
    get = function() return DR.AltMail and DR.AltMail.Pref("recipes") or false end,
    set = function(v) if DR.AltMail then DR.AltMail.SetPref("recipes", v) end end },
  { key = "mailOwn", label = "Use DingRush's mail send even with TSM", kind = "check",
    tip = "With TradeSkillMaster loaded, its Mailing sends the marked items and DingRush only marks them. Tick this to get DingRush's one-click send as well.",
    get = function() return DR.AltMail and DR.AltMail.Pref("own") or false end,
    set = function(v) if DR.AltMail then DR.AltMail.SetPref("own", v) end end },
  -- #279: battleground quests are won in a battleground, which the plan does not route. Locked on in 0.6.
  { key = "ignoreBattlegrounds", label = "Ignore battleground quests", kind = "check", locked = true,
    note = "Locked on: they are won in battlegrounds, which the plan does not route. One in your log is left alone.",
    tip = "No battleground quest is planned, offered or priced. One you take yourself stays in your log: never offered for dropping, never abandoned by the clean-up.",
    get = function() return S.IgnoreBG() end,
    set = function(v) if not S.BG_LOCKED then st().ignoreBattlegrounds = v and true or false end end },
  -- #478: the realm type prices a dungeon across the other side's land (Model.HostileRisk); off: PvE, the default
  { key = "pvpRealm", label = "PvP realm", kind = "check",
    tip = "On a PvP realm the other side's players can attack you on their whole land, not only while you are flagged: a dungeon across it costs more.",
    get = function() return S.PvPRealm() == true end,
    set = function(v) -- (a new realm replans: the dungeon stages' price moves)
      st().pvpRealm = v and true or false
      if DR.PrefsChanged then DR.PrefsChanged("pvpRealm") end
    end },
  { key = "debug", label = "Debug messages in chat", kind = "check",
    get = function() return st().debug and true or false end,
    set = function(v) st().debug = v and true or false end },
}
-- The one place that reads "Ignore battleground quests" (#279): on by default and, while BG_LOCKED, always on.
S.BG_LOCKED = true
function S.IgnoreBG() return S.BG_LOCKED or st().ignoreBattlegrounds ~= false end
DR.IgnoreBG = S.IgnoreBG
-- true / false when set, nil: not set (Model.HOSTILE.PVP decides, PvE by default)
function S.PvPRealm() local v = st().pvpRealm if type(v) == "boolean" then return v end return nil end
DR.PvPRealm = S.PvPRealm
S.byKey = {}
for _, e in ipairs(S.ACCOUNT) do S.byKey[e.key] = e end

-- Read or set an account toggle by key (the page and the tests use these).
function S.Get(key)
  local e = S.byKey[key]
  if not e then return nil end
  return e.get() -- (not "e and e.get() or nil": a false would read as nil)
end
function S.Set(key, v, on)
  local e = S.byKey[key]
  if not e then return false end
  e.set(v, on)
  S.ver = (S.ver or 0) + 1 -- (the bag census's kept judgements read it, #1021)
  if DR.RecUI then DR:RecUI("settings", key) end
  S:Refresh()
  return true
end

-- Zones: the zone-level map you stand in, or one by name
local ZONE_TYPE = (Enum and Enum.UIMapType and Enum.UIMapType.Zone) or 3
local function mapInfo(id)
  if not (C_Map and C_Map.GetMapInfo and id) then return nil end
  local ok, info = pcall(C_Map.GetMapInfo, id)
  return ok and type(info) == "table" and info or nil
end
-- The zone you're in (a town or cave map climbs to its zone): uiMapID, name.
function S.HereZone()
  local id = C_Map and C_Map.GetBestMapForUnit and DR.Plain(C_Map.GetBestMapForUnit("player"))
  id = tonumber(id)
  local guard = 0
  while id and guard < 6 do
    local info = mapInfo(id)
    if not info then break end
    local t = tonumber(info.mapType)
    if t == nil or t == ZONE_TYPE or t < ZONE_TYPE then return id, info.name end
    local parent = tonumber(info.parentMapID)
    if not parent or parent == 0 then return id, info.name end
    id, guard = parent, guard + 1
  end
  return id, id and (mapInfo(id) or {}).name or nil
end
-- A zone by name ("westfall", "Elwynn Forest"): uiMapID, name; zone maps first.
S.MAX_MAP_ID = 3000
function S.FindZone(text)
  local want = tostring(text or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if want == "" then return nil end
  local part
  for id = 1, S.MAX_MAP_ID do
    local info = mapInfo(id)
    local name = info and type(info.name) == "string" and info.name
    if name then
      local n = name:lower()
      local zone = info.mapType == nil or tonumber(info.mapType) == ZONE_TYPE
      if n == want and zone then return id, name end
      if not part and zone and n:find(want, 1, true) then part = { id, name } end
    end
  end
  if part then return part[1], part[2] end
  return nil
end
-- prefer / avoid a zone (kind "preferZones" | "avoidZones"); a zone is in one list at most.
function S.SetZone(kind, id, name, on)
  id = tonumber(id)
  if not id or (kind ~= "preferZones" and kind ~= "avoidZones") then return false end
  local other = kind == "preferZones" and "avoidZones" or "preferZones"
  if on and DR.Pref(other)[id] ~= nil then DR.PrefSet(other)[id] = nil end
  return DR.SetPrefMember(kind, id, on and (name or tostring(id)) or nil)
end

-- The character's choices in words (chat and the page's header)
local function names(set)
  local out = {}
  for _, v in pairs(set) do out[#out + 1] = tostring(v) end
  tsort(out)
  return out
end
function S.Dungeons()
  local d = _G.DingRushDungeons
  local list = {}
  for _, e in ipairs(type(d) == "table" and type(d.list) == "table" and d.list or {}) do
    if type(e) == "table" and e.key then list[#list + 1] = e end
  end
  tsort(list, function(a, b)
    if (tonumber(a.lo) or 0) ~= (tonumber(b.lo) or 0) then return (tonumber(a.lo) or 0) < (tonumber(b.lo) or 0) end
    return tostring(a.name) < tostring(b.name)
  end)
  return list
end
function S.Summary()
  local out = {}
  local role, role2 = DR.Pref("role"), DR.Pref("role2")
  out[#out + 1] = format("%s, role %s%s%s", (DR.SettingsSchema.GROUP_LABEL[DR.Pref("group")] or "solo"):lower(),
    S.ROLE_LABEL[role] or role, role2 ~= "none" and (" and " .. (S.ROLE_LABEL[role2] or role2)) or "",
    DR.Pref("elite") == "solo" and ", no elite-only group tips" or "")
  local skip = {}
  for k in pairs(DR.Pref("dungeonSkip")) do
    local name = k
    for _, e in ipairs(S.Dungeons()) do if e.key == k then name = e.name end end
    skip[#skip + 1] = tostring(name)
  end
  tsort(skip)
  local once = DR.DungeonMode and DR.DungeonMode() == "once" and ", every one once" or ""
  if DR.Pref("dungeons") == false then out[#out + 1] = "dungeons off"
  elseif #skip > 0 then out[#out + 1] = "dungeons on" .. once .. ", not " .. tconcat(skip, ", ")
  else out[#out + 1] = "dungeons on" .. once end
  local offP, onP = {}, {}
  for k, v in pairs(DR.Pref("profs")) do if v == false then offP[#offP + 1] = k elseif v == true then onP[#onP + 1] = k end end
  tsort(offP); tsort(onP)
  for i, k in ipairs(onP) do onP[i] = k .. S.PaceWords(k) end
  if DR.Pref("professions") == false then out[#out + 1] = "professions off"
  else
    local t = "professions on"
    if #onP > 0 then t = t .. ", wanted " .. tconcat(onP, ", ") end
    if #offP > 0 then t = t .. ", not " .. tconcat(offP, ", ") end
    out[#out + 1] = t
  end
  local pz, az = names(DR.Pref("preferZones")), names(DR.Pref("avoidZones"))
  if #pz > 0 then out[#out + 1] = "prefer " .. tconcat(pz, ", ") end
  if #az > 0 then out[#out + 1] = "avoid " .. tconcat(az, ", ") end
  local mount = DR.MountBy and DR.MountBy()
  if mount then out[#out + 1] = format("mount at level %d", mount) end
  if DR.Pref("epicMount") == true then -- #779
    out[#out + 1] = format("epic mount at 60 (%s)", (S.PRIORITY_LABEL[DR.Pref("goldPriority")] or "?"):lower())
  end
  if DR.Pref("ah") ~= "both" then out[#out + 1] = "auction house: " .. (S.AH_LABEL[DR.Pref("ah")] or "?"):lower() end
  if (tonumber(DR.Pref("mailIn")) or 0) > 0 then out[#out + 1] = format("%dg from outside before 60", DR.Pref("mailIn")) end
  if DR.Appetite then
    out[#out + 1] = format("appetite %s, side work up to %d%% of play", (S.APPETITE_LABEL[DR.Appetite()] or "?"):lower(),
      floor(DR.SideBudget() * 100 + 0.5))
  end
  out[#out + 1] = format("%d quest log slots kept free", DR.LogFree())
  if DR.Race and DR.Race() then out[#out + 1] = "objective: race to 60 (real time, no log-offs planned)" end
  return tconcat(out, "; ")
end
-- A wanted profession's pace in words: " (on the curve)", " (to 225, max by 40)"; "" without an objective.
function S.PaceWords(name)
  local o = DR.Objective and DR.Objective("prof", name)
  if not (o and o.pace) then return "" end
  local w = o.pace == "by" and format("max by %d", tonumber(o.by) or 60) or S.PACE_WORDS[o.pace] or o.pace
  if tonumber(o.target) and tonumber(o.target) < 300 then w = format("to %d, %s", o.target, w) end
  return " (" .. w .. ")"
end

S._ = { say = say, st = st }
