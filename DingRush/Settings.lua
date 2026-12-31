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
  { key = "arrow", area = "maps", label = "Arrow", kind = "cycle", values = { "auto", "journeys", "tomtom", "both", "dingrush" },
    names = { auto = "Auto", journeys = "Journeys pin", tomtom = "TomTom arrow", both = "Both", dingrush = "DingRush arrow" },
    tip = "Auto: the Journeys pin with Naowh Forever Utilities, else TomTom's arrow, else DingRush's own arrow when neither TomTom nor Naowh's Waypoint Pin draws one (drag it to move; /dr lock).",
    get = function() return st().arrow or "auto" end,
    set = function(v) if DR.commands.arrow then DR.commands.arrow(v) else st().arrow = v end end },
  { key = "autoQuest", area = "route", label = "Accept and hand in route quests", kind = "check",
    tip = "Hold Shift at the quest giver to do it yourself.",
    get = function() return st().autoQuest ~= false end,
    set = function(v) st().autoQuest = v and true or false end },
  { key = "autoReroute", area = "route", label = "Re-plan the route by itself", kind = "check",
    tip = "Off: the route changes only when you ask (/dr replan).",
    get = function() return st().autoReroute ~= false end,
    set = function(v) st().autoReroute = v and true or false end },
  { key = "mapRoute", area = "maps", label = "Route on the world map", kind = "check",
    tip = "Lines for the next legs and a pin at each stop, the alternative route fainter (/dr map).",
    get = function() return st().mapRoute ~= false end,
    set = function(v)
      if DR.commands.map then DR.commands.map(v and "on" or "off") else st().mapRoute = v and true or false end
    end },
  { key = "mapArrows", area = "maps", label = "Map direction arrows", kind = "cycle", values = { "small", "off" },
    names = { small = "Small", off = "Off" },
    tip = "A small chevron and number on each leg of the world-map route; Off keeps the coloured dots only.",
    get = function() return st().mapArrows == "off" and "off" or "small" end,
    set = function(v)
      st().mapArrows = v == "off" and "off" or nil -- nil = small
      if DR.Map and DR.Map.Mark then DR.Map:Mark() end -- redraw on the next map pass
    end },
  { key = "minimapRoute", area = "maps", label = "Minimap route dots", kind = "check",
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
  { key = "dungeonMapAuto", area = "maps", label = "Dungeon map window", kind = "check",
    tip = "Opens by itself when you enter a dungeon: the floor plan with your place, the bosses and the way. Off: it opens only from the M button on the dungeon card or /dr dungeon map.",
    get = function() return st().dungeonMapAuto ~= false end,
    set = function(v)
      if v then st().dungeonMapAuto = nil else st().dungeonMapAuto = false end -- nil = on
      local D = DR.Dungeon
      if not (D and D.MapShow) then return end
      if not v then D.MapShow(false) elseif DR.MapAuto then D.mapWasIn = nil; DR.MapAuto() end
    end },
  -- the map window's View button (D.PlanTiltToggle) writes the same key, so the two stay in step
  { key = "dungeonMapTilt", area = "maps", label = "3D view of the floor plan", kind = "check",
    tip = "The dungeon map's floor plan seen from an angle, with its levels stacked. Off: flat, seen from above. The View button in the map window does the same.",
    get = function() return st().dungeonMapTilt and true or false end,
    set = function(v)
      if (st().dungeonMapTilt and true or false) == (v and true or false) then return end
      local D = DR.Dungeon
      if D and D.PlanTiltToggle then D.PlanTiltToggle() else st().dungeonMapTilt = v and true or nil end
    end },
  { key = "dungeonMinimap", area = "maps", label = "Dungeon route on the minimap", kind = "check",
    tip = "Inside a dungeon: amber dots on the minimap from you to the next boss on the dungeon card, a ring at the boss, and under the minimap one line with the boss, the yards and the direction (drag that strip to move it). The game gives no position inside, so the line is placed from an estimate and can sit a little off: hold Alt over the minimap and turn the wheel to slide it along the way, or drag it onto the corridor. It needs a minimap that does not turn (/dr dungeon minimap).",
    get = function() return st().dungeonMinimap ~= false end,
    set = function(v)
      if v then st().dungeonMinimap = nil else st().dungeonMinimap = false end -- nil = on
      local M = DR.Dungeon and DR.Dungeon.Mini
      if M then
        M:Mark()
        if not v and M.frame then M:Hide() end
        if M.Strip then M.Strip.Draw() end
        if M.Big then M.Big.Apply() end
      end
    end },
  { key = "dungeonMiniWords", area = "maps", label = "One line under the minimap: boss, yards, direction", kind = "check",
    tip = "Inside a dungeon with the route shown: the next boss, its yards and the direction in one line under the minimap (drag it to move it). Off: the line goes, the dots stay.",
    get = function() return st().dungeonMiniWords ~= false end,
    set = function(v)
      if v then st().dungeonMiniWords = nil else st().dungeonMiniWords = false end -- nil = on
      local M = DR.Dungeon and DR.Dungeon.Mini
      if M and M.Strip then M.Strip.Draw() end
    end },
  { key = "dungeonBig", area = "maps", label = "Big minimap inside dungeons", kind = "check",
    tip = "Inside a dungeon the game's minimap is shown large, with every boss left as a numbered ring with its name, the ways to the later bosses in grey and a mark where the way changes level. The + button at the minimap's corner and /dr dungeon big do the same. It changes size outside fights only and goes back when you leave.",
    get = function() return st().dungeonBig == true end,
    set = function(v)
      st().dungeonBig = v and true or nil
      local B = DR.Dungeon and DR.Dungeon.Mini and DR.Dungeon.Mini.Big
      if B then B.Apply() end
    end },
  { key = "dungeonMiniZoom", area = "maps", label = "Dungeon minimap zooms by itself", kind = "check",
    tip = "Inside a dungeon with the route shown, the minimap zooms out when the next turn of the way or the boss leaves the view, and in again only after a closer view has been enough for a while. A zoom you set by hand is left alone for a while, and your own zoom comes back when you leave.",
    get = function() return st().dungeonMiniZoom ~= false end,
    set = function(v)
      if v then st().dungeonMiniZoom = nil else st().dungeonMiniZoom = false end -- nil = on
      local Z = DR.Dungeon and DR.Dungeon.Mini and DR.Dungeon.Mini.Zoom
      if Z and not v then Z.Restore() end
    end },
  { key = "townSupplyLevel", area = "bags", label = "Food and drink errands from level", kind = "number", lo = 1, hi = 60,
    tip = "Below it, mobs die fast and food is not worth the walk.",
    get = function() return tonumber(st().townSupplyLevel) or 6 end,
    set = function(v) st().townSupplyLevel = v end },
  { key = "soulShardKeep", area = "bags", label = "Soul Shards to keep (warlock)", kind = "number", lo = 0, hi = 40,
    tip = "Past it, full bags offer the extra shards to destroy. Shards never get a bag mark and are never mailed.",
    get = function() return tonumber(st().soulShardKeep) or 10 end,
    set = function(v) st().soulShardKeep = v end },
  { key = "skin", area = "professions", label = "Skinning marks on beasts and corpses", kind = "check",
    tip = "Only for a character with Skinning.",
    get = function() return st().skin ~= false end,
    set = function(v)
      if DR.commands.skin then DR.commands.skin(v and "on" or "off")
      elseif v then st().skin = nil else st().skin = false end -- nil = on ("x and false or nil" is always nil)
    end },
  { key = "uploadNote", area = "data", label = "Chat notice to upload your play", kind = "check",
    tip = "A line in chat once a day while recorded play is not reaching the website (/dr uploadnote). Off: /dr status and the Data page still show it; a warning that play was dropped still shows.",
    get = function() return st().uploadNote ~= false end,
    set = function(v)
      if DR.commands.uploadnote then DR.commands.uploadnote(v and "on" or "off")
      elseif v then st().uploadNote = nil else st().uploadNote = false end -- nil = on
    end },
  { key = "journeyLine", area = "data", label = "Chat line at a level-up: how the level went", kind = "check",
    tip = "How long the level took against the one before, its kills, quests and deaths. All your levels: /dr journey.",
    get = function() return st().journeyLine ~= false end,
    set = function(v) if v then st().journeyLine = nil else st().journeyLine = false end end }, -- nil = on
  { key = "questieFocus", area = "maps", label = "Questie shows only the current quest", kind = "check",
    get = function() return st().questieFocus ~= false end,
    set = function(v)
      if DR.commands.focus then DR.commands.focus(v and "on" or "off") else st().questieFocus = v and true or false end
    end },
  { key = "profVis", area = "professions", label = "Professions tile: only what matters here", kind = "check",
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
  { key = "radarSkull", area = "window", label = "Radar: skull button on a sighting", kind = "check",
    tip = "A skull at the end of the \"Seen:\" title. Click it to target the mob and mark it; the game lets only your click put a mark on, so the radar never marks by itself.",
    get = function() return st().radarSkull ~= false end,
    set = function(v)
      if DR.commands.radar then DR.commands.radar("skull " .. (v and "on" or "off"))
      elseif v then st().radarSkull = nil else st().radarSkull = false end -- nil = on
    end },
  { key = "radarNames", area = "window", label = "Radar: named mobs to watch for", kind = "names",
    tip = "Type a name and press Enter; click a name to drop it.",
    get = function() return type(st().radarNames) == "table" and st().radarNames or {} end,
    set = function(name, on)
      if DR.commands.radar then DR.commands.radar((on and "add " or "remove ") .. name)
      else
        st().radarNames = type(st().radarNames) == "table" and st().radarNames or {}
        st().radarNames[name:lower()] = on and name or nil
      end
    end },
  { key = "minimapButton", area = "window", label = "Minimap button", kind = "check",
    tip = "A button on the minimap ring: click for these settings, right click for a menu.",
    get = function() return not (DR.Minimap and DR.Minimap.Hidden()) end,
    set = function(v) if DR.Minimap then DR.Minimap.SetHidden(not v) end end },
  -- #172: the bank alt of this realm and faction (DingRushDB.bank.alts, DR.Bank)
  { key = "bankAlt", area = "bags", label = "Bank alt (this account's characters here)", kind = "text",
    tip = "A low-level alt parked at a city mailbox and auction house. Your characters mail it what a later level or skill needs (it comes back when the plan gets there) and what sells better on the auction house, so the bags stay free for loot. Every letter and every auction is your click. Empty: the route profile's mail alt, else the best of your other characters in this world and faction (from level 8, one lower than the character you play), and the first letter to it makes it the setting. Pick lists them; Clear goes back to the automatic pick.",
    get = function() return DR.Bank and DR.Bank:Setting() or "" end,
    set = function(v) if DR.Bank then DR.Bank:SetAlt(v) end end },
  -- new #115: which of your other characters take what (DR.AltMail): the learnt defaults from their professions
  { key = "mailCloth", area = "bags", label = "Mail cloth to an alt with Tailoring", kind = "check",
    tip = "Cloth in your bags is marked with a letter and goes to the alt that has Tailoring (not when you have Tailoring yourself, or First Aid uses it).",
    get = function() return DR.AltMail and DR.AltMail.Pref("cloth") or false end,
    set = function(v) if DR.AltMail then DR.AltMail.SetPref("cloth", v) end end },
  { key = "mailGreens", area = "bags", label = "Mail BoE gear to an alt with Enchanting", kind = "check",
    tip = "Unbound green and blue gear you have no use for is marked with a letter and goes to the alt that has Enchanting, to disenchant.",
    get = function() return DR.AltMail and DR.AltMail.Pref("greens") or false end,
    set = function(v) if DR.AltMail then DR.AltMail.SetPref("greens", v) end end },
  { key = "mailRecipes", area = "bags", label = "Mail recipes to an alt", kind = "check",
    tip = "A recipe for a profession you do not have goes to the alt that has it (to learn), else to the alt that posts on the auction house.",
    get = function() return DR.AltMail and DR.AltMail.Pref("recipes") or false end,
    set = function(v) if DR.AltMail then DR.AltMail.SetPref("recipes", v) end end },
  { key = "mailOwn", area = "bags", label = "Use DingRush's mail send even with TSM", kind = "check",
    tip = "With TradeSkillMaster loaded, its Mailing sends the marked items and DingRush only marks them. Tick this to get DingRush's one-click send as well.",
    get = function() return DR.AltMail and DR.AltMail.Pref("own") or false end,
    set = function(v) if DR.AltMail then DR.AltMail.SetPref("own", v) end end },
  -- #279: battleground quests are won in a battleground, which the plan does not route. Locked on in 0.6.
  { key = "ignoreBattlegrounds", area = "route", label = "Ignore battleground quests", kind = "check", locked = true,
    note = "Locked on: they are won in battlegrounds, which the plan does not route. One in your log is left alone.",
    tip = "No battleground quest is planned, offered or priced. One you take yourself stays in your log: never offered for dropping, never abandoned by the clean-up.",
    get = function() return S.IgnoreBG() end,
    set = function(v) if not S.BG_LOCKED then st().ignoreBattlegrounds = v and true or false end end },
  -- #478: the realm type prices a dungeon across the other side's land (Model.HostileRisk); off: PvE, the default
  { key = "pvpRealm", area = "route", label = "PvP realm", kind = "check",
    tip = "On a PvP realm the other side's players can attack you on their whole land, not only while you are flagged: a dungeon across it costs more.",
    get = function() return S.PvPRealm() == true end,
    set = function(v) -- (a new realm replans: the dungeon stages' price moves)
      st().pvpRealm = v and true or false
      if DR.PrefsChanged then DR.PrefsChanged("pvpRealm") end
    end },
  { key = "debug", area = "data", label = "Debug messages in chat", kind = "check",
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

-- The entry of a key: an account toggle, else a Schema.PLAIN setting (S.Hidden, settings/Pages.lua).
function S.Entry(key) return S.byKey[key] or (S.Hidden and S.Hidden(key)) or nil end
-- Read or set an account setting by key (the pages and the tests use these).
function S.Get(key)
  local e = S.Entry(key)
  if not e then return nil end
  return e.get() -- (not "e and e.get() or nil": a false would read as nil)
end
function S.Set(key, v, on)
  local e = S.Entry(key)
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
