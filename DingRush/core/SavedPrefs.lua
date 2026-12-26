-- Core, part 3/3 (#437): this character's preferences and objectives (DR.Pref, DR.SetObjective, DR.MigratePrefs).
local _, DR = ...
local tostring, type = tostring, type

-- #119: this character's preferences (the settings page, /dr settings), in DingRushLog.prefs: only what you set is
-- stored, DR.Pref gives the default. The objectives are the store, the old keys their mirror. Fields: docs/PREFS.md.
do
  local PREF_DEFAULTS = { dungeons = true, group = "solo", professions = true, role = "auto", role2 = "none", logFree = 2,
    appetite = "balanced", elite = "groups", classQuests = true, objective = "play",
    epicMount = false, goldPriority = "balanced", ah = "both", mailIn = 0 } -- #779: goals at 60 (mailIn: gold)
  local SETS = { dungeonSkip = true, profs = true, preferZones = true, avoidZones = true }
  DR.PREF_DEFAULTS, DR.PREF_SETS = PREF_DEFAULTS, SETS
  DR.ROLES = { auto = true, tank = true, healer = true, dps = true }
  DR.ROLES2 = { none = true, tank = true, healer = true, dps = true }
  local APPETITE = { only = 0, level = 0.2, balanced = 0.5, complete = 1.0 }
  local KINDS = { prof = true, mount = true, dungeon = true, zone = true, gold = true, rep = true }
  local PACES = { curve = true, by = true, eventually = true }
  local GATHERING = { Mining = true, Herbalism = true, Skinning = true }
  local STANDINGS = { neutral = true, friendly = true, honored = true, revered = true, exalted = true }
  -- the design's defaults (section 10, Q4 and Q5): a goal's share of play, the side budget's base and cap
  local OBJ = { SHARE = 0.05, SIDE_BASE = 0.10, SIDE_MAX = 0.30, TARGET = 300, BY = 60, MOUNT_BY = 40 }
  DR.APPETITE, DR.OBJ_KINDS, DR.OBJ_PACES, DR.GATHERING, DR.OBJ = APPETITE, KINDS, PACES, GATHERING, OBJ
  local scratch, EMPTY = {}, {}
  local tsort, floor, mmin, mmax = table.sort, math.floor, math.min, math.max

  local function sortedKeys(t, onlyType)
    local out = {}
    for k in pairs(t) do if not onlyType or type(k) == onlyType then out[#out + 1] = k end end
    tsort(out, function(a, b) return tostring(a) < tostring(b) end)
    return out
  end
  -- The key a record is filed under: none for mount and gold (one each), a uiMapID for a zone, else a string.
  local function objKey(kind, key)
    if kind == "mount" or kind == "gold" then return nil end
    if kind == "zone" then return tonumber(key) end
    if key == nil then return nil end
    return tostring(key)
  end
  local function findObj(list, kind, key)
    for i, o in ipairs(list) do
      if type(o) == "table" and o.kind == kind and o.key == key then return o, i end
    end
    return nil
  end
  local function int(v, lo, hi, def)
    v = tonumber(v)
    if not v then return def end
    return mmax(lo, mmin(hi, floor(v)))
  end
  -- A goal (not an aversion, not a mere preferred zone): it adds its share to the side budget.
  local function isGoal(o)
    return type(o) == "table" and KINDS[o.kind] ~= nil and not o.avoid and not (o.kind == "zone" and not o.what)
  end

  -- The views: what the old keys said, read from the objectives.
  local function buildIndex(objs)
    local I = { objs = objs, prof = {}, dungeon = {}, zone = {}, profs = {}, dungeonSkip = {}, preferZones = {},
      avoidZones = {}, profsOff = false, dungeonsOff = false }
    for _, o in ipairs(objs) do
      if type(o) == "table" then
        if o.kind == "prof" and o.key ~= nil then
          if o.key == "*" then
            if o.avoid then I.profsOff = true end
          else
            I.prof[o.key] = o
            I.profs[o.key] = not o.avoid
          end
        elseif o.kind == "dungeon" and o.key ~= nil then
          if o.key == "*" then
            if o.avoid then I.dungeonsOff = true else I.dungeonAll = o end
          else
            I.dungeon[o.key] = o
            if o.avoid then I.dungeonSkip[o.key] = tonumber(o.area) or true end
          end
        elseif o.kind == "zone" and tonumber(o.key) then
          local m = tonumber(o.key)
          I.zone[m] = o
          if o.avoid then I.avoidZones[m] = o.name or DR.ZoneName(m) end
          if o.prefer then I.preferZones[m] = o.name or DR.ZoneName(m) end
        elseif o.kind == "mount" or o.kind == "gold" then
          I[o.kind] = o
        end
      end
    end
    return I
  end
  local gen, idx = 0, nil
  local function index()
    local p = DR.Prefs()
    local objs = type(p.objectives) == "table" and p.objectives or EMPTY
    local I = idx
    if I and I.p == p and I.objs == objs and I.gen == gen then return I end
    I = buildIndex(objs)
    I.p, I.gen = p, gen
    idx = I
    return I
  end

  -- The old keys in one string (sorted): what the objectives were last synced with.
  local function setSig(t)
    if type(t) ~= "table" then return "" end
    local parts = {}
    for _, k in ipairs(sortedKeys(t)) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(t[k]) end
    return table.concat(parts, ",")
  end
  local function legacySig(p)
    local s = {}
    if p.dungeons ~= nil then s[#s + 1] = "d:" .. tostring(p.dungeons) end
    if p.professions ~= nil then s[#s + 1] = "p:" .. tostring(p.professions) end
    for _, k in ipairs({ "profs", "dungeonSkip", "preferZones", "avoidZones" }) do
      local v = setSig(p[k])
      if v ~= "" then s[#s + 1] = k .. ":" .. v end
    end
    return table.concat(s, "|")
  end

  -- A profession objective with the design's defaults (Q4): a gathering one on the curve, the rest max by 60.
  function DR.ProfObjective(name, pace, by, target)
    pace = PACES[pace] and pace or (GATHERING[name] and "curve" or "by")
    local o = { kind = "prof", key = name, target = int(target, 1, OBJ.TARGET, OBJ.TARGET), pace = pace, share = OBJ.SHARE }
    if pace == "by" then o.by = int(by, 1, 60, OBJ.BY) end
    return o
  end

  -- The old keys into the objectives. Idempotent; the old keys decide what is wanted and what is avoided,
  -- a record's own fields (pace, target, by) stay while the old keys still want it.
  local function importLegacy(p)
    local list = type(p.objectives) == "table" and p.objectives or {}
    local function put(kind, key, rec)
      local _, i = findObj(list, kind, key)
      if rec == nil then
        if i then table.remove(list, i) end
      elseif i then list[i] = rec
      else list[#list + 1] = rec end
    end
    local function drop(test)
      for i = #list, 1, -1 do
        if type(list[i]) == "table" and test(list[i]) then table.remove(list, i) end
      end
    end
    -- professions
    local all = findObj(list, "prof", "*")
    if p.professions == false then
      if not (all and all.avoid) then put("prof", "*", { kind = "prof", key = "*", avoid = true }) end
    elseif all then put("prof", "*", nil) end
    local profs = type(p.profs) == "table" and p.profs or EMPTY
    drop(function(o) return o.kind == "prof" and o.key ~= "*" and profs[o.key] == nil end)
    for _, name in ipairs(sortedKeys(profs, "string")) do
      local v, o = profs[name], findObj(list, "prof", name)
      if v == false then
        if not (o and o.avoid) then put("prof", name, { kind = "prof", key = name, avoid = true }) end
      elseif v == true and (not o or o.avoid) then
        put("prof", name, DR.ProfObjective(name))
      end
    end
    -- dungeons
    all = findObj(list, "dungeon", "*")
    if p.dungeons == false then
      if not (all and all.avoid) then put("dungeon", "*", { kind = "dungeon", key = "*", avoid = true }) end
    elseif all and all.avoid then put("dungeon", "*", nil) end
    local skip = type(p.dungeonSkip) == "table" and p.dungeonSkip or EMPTY
    drop(function(o) return o.kind == "dungeon" and o.key ~= "*" and o.avoid and skip[o.key] == nil end)
    for _, k in ipairs(sortedKeys(skip, "string")) do
      local o, area = findObj(list, "dungeon", k), tonumber(skip[k])
      if not (o and o.avoid and tonumber(o.area) == area) then
        put("dungeon", k, { kind = "dungeon", key = k, avoid = true, area = area })
      end
    end
    -- zones (uiMapIDs; a zone in both lists keeps both flags, and ZonePref reads it as avoided, as it always did)
    local av = type(p.avoidZones) == "table" and p.avoidZones or EMPTY
    local pr = type(p.preferZones) == "table" and p.preferZones or EMPTY
    for _, o in ipairs(list) do
      if type(o) == "table" and o.kind == "zone" then
        local m = tonumber(o.key)
        if o.avoid and av[m] == nil then o.avoid = nil end
        if o.prefer and pr[m] == nil then o.prefer = nil end
      end
    end
    drop(function(o) return o.kind == "zone" and not (o.avoid or o.prefer or o.what) end)
    for _, m in ipairs(sortedKeys(av, "number")) do
      local o = findObj(list, "zone", m)
      if o then o.avoid, o.name = true, av[m]
      else list[#list + 1] = { kind = "zone", key = m, name = av[m], avoid = true } end
    end
    for _, m in ipairs(sortedKeys(pr, "number")) do
      local o = findObj(list, "zone", m)
      if o then
        o.prefer = true
        if not o.avoid then o.name = pr[m] end
      else
        list[#list + 1] = { kind = "zone", key = m, name = pr[m], prefer = true }
      end
    end
    p.objectives = #list > 0 and list or nil
  end
  -- The objectives into the old keys (the mirror the planner and an older addon read).
  local function exportLegacy(p)
    local I = buildIndex(type(p.objectives) == "table" and p.objectives or EMPTY)
    if I.profsOff then p.professions = false elseif p.professions == false then p.professions = true end
    if I.dungeonsOff then p.dungeons = false elseif p.dungeons == false then p.dungeons = true end
    p.profs = next(I.profs) and I.profs or nil
    p.dungeonSkip = next(I.dungeonSkip) and I.dungeonSkip or nil
    p.preferZones = next(I.preferZones) and I.preferZones or nil
    p.avoidZones = next(I.avoidZones) and I.avoidZones or nil
  end
  local function mark(p)
    local s = legacySig(p)
    p.objSig = s ~= "" and s or nil
    gen = gen + 1
  end
  -- Bring the old keys into the objectives when they changed since the last sync (a save from before the objectives,
  -- or an older addon that wrote them). True when it did; safe any time.
  function DR.MigratePrefs(p)
    if type(p) ~= "table" then return false end
    if legacySig(p) == (p.objSig or "") then return false end
    importLegacy(p)
    mark(p)
    return true
  end

  local lastP
  -- The table itself (DingRushLog.prefs, made on first use); before the saved variables load, a
  -- scratch table that is never saved. A table seen for the first time is migrated (DR.MigratePrefs).
  function DR.Prefs()
    if type(DingRushLog) ~= "table" then return scratch end
    local p = DingRushLog.prefs
    if type(p) ~= "table" then
      p = {}
      DingRushLog.prefs = p
    end
    if p ~= lastP then
      lastP = p
      DR.MigratePrefs(p)
    end
    return p
  end
  -- A preference or its default. The old sets and on/off keys are views over the objectives (read only:
  -- change them with SetPref, SetPrefMember or SetObjective).
  local VIEWS = { profs = true, dungeonSkip = true, preferZones = true, avoidZones = true }
  function DR.Pref(k)
    if VIEWS[k] then return index()[k] end
    if k == "dungeons" then return not index().dungeonsOff end
    if k == "professions" then return not index().profsOff end
    local v = DR.Prefs()[k]
    if k == "appetite" then return APPETITE[v] and v or PREF_DEFAULTS.appetite end
    if k == "objective" then return v == "race" and v or PREF_DEFAULTS.objective end
    if SETS[k] then return type(v) == "table" and v or {} end
    if v == nil then return PREF_DEFAULTS[k] end
    return v
  end
  -- A set preference's stored table (the old key, the objectives' mirror). A change to it must go through
  -- DR.SetPrefMember, which brings it into the objectives.
  function DR.PrefSet(k)
    local p = DR.Prefs()
    if type(p[k]) ~= "table" then p[k] = {} end
    return p[k]
  end
  DR.prefListeners = {}
  function DR.OnPrefChange(fn) DR.prefListeners[#DR.prefListeners + 1] = fn end
  -- Say the preferences changed: the router plans again (the Router listens).
  function DR.PrefsChanged(k)
    DR.Prefs().t = time and time() or 0
    for _, fn in ipairs(DR.prefListeners) do
      local ok, err = pcall(fn, k)
      if not ok then DR:Error("pref change", err) end
    end
  end
  -- Set a plain preference (nil = back to the default) and tell the listeners. false for a bad value.
  function DR.SetPref(k, v)
    if SETS[k] or PREF_DEFAULTS[k] == nil then return false end
    if (k == "role" and v ~= nil and not DR.ROLES[v]) or (k == "role2" and v ~= nil and not DR.ROLES2[v])
      or (k == "group" and v ~= nil and v ~= "solo" and v ~= "group" and v ~= "party")
      or (k == "elite" and v ~= nil and v ~= "solo" and v ~= "groups")
      or (k == "logFree" and v ~= nil and not (type(v) == "number" and v >= 1 and v <= 5))
      or (k == "appetite" and v ~= nil and not APPETITE[v])
      or (k == "objective" and v ~= nil and v ~= "play" and v ~= "race")
      or (k == "goldPriority" and v ~= nil and v ~= "fast" and v ~= "balanced" and v ~= "gold")
      or (k == "ah" and v ~= nil and v ~= "none" and v ~= "buy" and v ~= "both")
      or (k == "mailIn" and v ~= nil and not (type(v) == "number" and v >= 0 and v <= 1e6)) then return false end
    if (k == "logFree" or k == "mailIn") and v ~= nil then v = math.floor(v) end
    if (k == "dungeons" or k == "professions" or k == "classQuests" or k == "epicMount") and v ~= nil then
      v = v and true or false
    end
    local p = DR.Prefs()
    p[k] = v
    if k == "dungeons" or k == "professions" then
      importLegacy(p)
      mark(p)
    end
    DR.PrefsChanged(k)
    return true
  end
  -- One member of a set preference: v = nil removes it.
  function DR.SetPrefMember(k, member, v)
    if not SETS[k] or member == nil then return false end
    DR.PrefSet(k)[member] = v
    if next(DR.PrefSet(k)) == nil then DR.Prefs()[k] = nil end
    importLegacy(DR.Prefs())
    mark(DR.Prefs())
    DR.PrefsChanged(k)
    return true
  end

  -- The objectives (read only; DR.SetObjective changes them).
  function DR.Objectives()
    local v = DR.Prefs().objectives
    return type(v) == "table" and v or EMPTY
  end
  -- The record of (kind, key), or nil. key: a profession, "*", a dungeon key, a uiMapID; none for mount, gold.
  function DR.Objective(kind, key)
    return (findObj(DR.Objectives(), kind, objKey(kind, key)))
  end
  -- A record checked and in its stored shape, or nil when it does not make sense.
  local function cleanObjective(r)
    local kind = r.kind
    local key = objKey(kind, r.key)
    if not KINDS[kind] or ((kind == "prof" or kind == "dungeon" or kind == "zone" or kind == "rep") and key == nil) then
      return nil
    end
    local o = { kind = kind, key = key }
    if r.avoid then
      if kind == "dungeon" then o.area = tonumber(r.area)
      elseif kind == "zone" then o.name = r.name
      elseif kind ~= "prof" then return nil end
      o.avoid = true
      return o
    end
    local share = tonumber(r.share)
    if share then o.share = mmax(0, mmin(OBJ.SIDE_MAX, share)) end
    if kind == "prof" then
      if key == "*" or not PACES[r.pace] then return nil end
      o.pace, o.target = r.pace, int(r.target, 1, OBJ.TARGET, OBJ.TARGET)
      if r.pace == "by" then o.by = int(r.by, 1, 60, OBJ.BY) end
    elseif kind == "mount" then
      o.by = int(r.by, 1, 60, OBJ.MOUNT_BY)
    elseif kind == "dungeon" then
      o.n, o.area = int(r.n, 1, 99, 1), tonumber(r.area)
    elseif kind == "zone" then
      o.name, o.prefer = r.name, r.prefer and true or nil
      o.what = (r.what == "quests" or r.what == "explore") and r.what or nil
      o.by = r.by and int(r.by, 1, 60, nil) or nil
      if not (o.prefer or o.what) then return nil end
      if not o.what then o.share = nil end
    elseif kind == "gold" then
      o.target, o.by = int(r.target, 0, 1e9, nil), int(r.by, 1, 60, OBJ.BY)
      if not o.target then return nil end
    elseif kind == "rep" then
      o.target = STANDINGS[r.target] and r.target or "honored"
    end
    if isGoal(o) and not o.share then o.share = OBJ.SHARE end
    return o
  end
  -- Set the objective of (kind, key) to rec (its kind and key are these; the old keys follow), or remove it
  -- (rec = nil). The router plans again. false for a record that does not make sense.
  function DR.SetObjective(kind, key, rec)
    if not KINDS[kind] then return false end
    key = objKey(kind, key)
    local o
    if rec ~= nil then
      if type(rec) ~= "table" then return false end
      local r = {}
      for k, v in pairs(rec) do r[k] = v end
      r.kind, r.key = kind, key
      o = cleanObjective(r)
      if not o then return false end
    end
    local p = DR.Prefs()
    local list = type(p.objectives) == "table" and p.objectives or {}
    local _, i = findObj(list, kind, key)
    if o then
      if i then list[i] = o else list[#list + 1] = o end
    elseif i then
      table.remove(list, i)
    else
      return true -- nothing to remove
    end
    p.objectives = #list > 0 and list or nil
    exportLegacy(p)
    mark(p)
    DR.PrefsChanged("objectives")
    return true
  end
  -- A profession's pace: "curve" | "by" | "eventually" (an objective), "off" (not interested), or nil (no opinion).
  function DR.ProfPace(name)
    local o = index().prof[name]
    if not o then return nil end
    return o.avoid and "off" or o.pace
  end
  -- Set a profession's pace ("none" or nil: no opinion; "off": not interested); by and target are kept from the
  -- record when not given (the design's defaults for a new one).
  function DR.SetProfPace(name, pace, by, target)
    if type(name) ~= "string" or name == "*" then return false end
    if pace == nil or pace == "none" then return DR.SetObjective("prof", name, nil) end
    if pace == "off" then return DR.SetObjective("prof", name, { avoid = true }) end
    if not PACES[pace] then return false end
    local o = index().prof[name]
    local was = o and not o.avoid and o or nil
    local rec = DR.ProfObjective(name, pace, by or (was and was.by), target or (was and was.target))
    if was and was.share then rec.share = was.share end
    return DR.SetObjective("prof", name, rec)
  end
  -- The appetite ("only" | "level" | "balanced" | "complete") and its alpha (0 | 0.2 | 0.5 | 1.0). "only" is the
  -- fastest plan; it is a choice, not the default (#260).
  function DR.Appetite()
    local a = DR.Pref("appetite")
    return a, APPETITE[a]
  end
  -- The mount objective's level, or nil (no goal).
  -- #481: the race objective (real time to the first 60) is on: no log-offs planned, a log-off is lost time.
  function DR.Race() return DR.Pref("objective") == "race" end
  function DR.MountBy()
    local o = index().mount
    return o and tonumber(o.by) or nil
  end
  -- "off" (dungeons off), "once" (every dungeon once), or "pay" (when they pay: no objective).
  function DR.DungeonMode()
    local I = index()
    if I.dungeonsOff then return "off" end
    return I.dungeonAll and "once" or "pay"
  end
  -- #1240: a dungeon that is a goal of its own (its tick), or one of "every one once"; off and left out: false
  function DR.DungeonTicked(key)
    local I = index()
    if I.dungeonsOff or I.dungeonSkip[key] ~= nil then return false end
    return I.dungeonAll ~= nil or I.dungeon[key] ~= nil
  end
  local function dropGoals(list) -- the single dungeon goals out of the list. -> were there any
    local n = #list
    for i = n, 1, -1 do
      local o = list[i]
      if type(o) == "table" and o.kind == "dungeon" and o.key ~= "*" and not o.avoid then table.remove(list, i) end
    end
    return #list < n
  end
  -- #1240: these dungeons, and no others, are goals (keys: a list); the mode becomes "pay", the ones left out stay so
  function DR.SetDungeonGoals(keys)
    local p = DR.Prefs()
    local list = type(p.objectives) == "table" and p.objectives or {}
    dropGoals(list)
    local _, all = findObj(list, "dungeon", "*")
    if all then table.remove(list, all) end
    for _, k in ipairs(keys) do
      local o, i = cleanObjective({ kind = "dungeon", key = tostring(k), n = 1 }), select(2, findObj(list, "dungeon", tostring(k)))
      list[i or #list + 1] = o
    end
    p.objectives = #list > 0 and list or nil
    exportLegacy(p)
    mark(p)
    DR.PrefsChanged("objectives")
    return true
  end
  -- A mode other than today's takes the single goals with it: "pay" leaves every dungeon to its price (#1240)
  function DR.SetDungeonMode(mode)
    if (mode or "pay") ~= DR.DungeonMode() and type(DR.Prefs().objectives) == "table" then dropGoals(DR.Prefs().objectives) end
    if mode == "off" then return DR.SetObjective("dungeon", "*", { avoid = true }) end
    if mode == "once" then return DR.SetObjective("dungeon", "*", { n = 1 }) end
    if mode == "pay" or mode == nil then return DR.SetObjective("dungeon", "*", nil) end
    return false
  end
  -- The side-time budget: 10 % of play, 5 % more per objective (its share), 30 % at
  -- most. Aversions and preferred zones add nothing; goals of a kind that is off (professions, dungeons) neither.
  function DR.SideBudget()
    local I = index()
    local b = OBJ.SIDE_BASE
    for _, o in ipairs(I.objs) do
      if isGoal(o) and not (o.kind == "prof" and I.profsOff) and not (o.kind == "dungeon" and I.dungeonsOff) then
        b = b + (tonumber(o.share) or OBJ.SHARE)
      end
    end
    return mmin(OBJ.SIDE_MAX, b)
  end

  -- A dungeon by DingRushDungeons key: is it in the plan? (dungeons off, or this one left out: false)
  function DR.DungeonWanted(key)
    local I = index()
    if I.dungeonsOff then return false end
    return key == nil or I.dungeonSkip[key] == nil
  end
  -- A profession by name ("Leatherworking", "First Aid"): off, or this one unticked: false.
  function DR.ProfWanted(name)
    local I = index()
    if I.profsOff then return false end
    return name == nil or I.profs[name] ~= false
  end
  -- #144: the quest log slots to keep free, 1..5 (default 2).
  function DR.LogFree()
    local v = tonumber(DR.Pref("logFree")) or 2
    return math.max(1, math.min(5, math.floor(v)))
  end
  -- 1 for a preferred zone, -1 for one to avoid, 0 otherwise (uiMapID).
  function DR.ZonePref(map)
    map = tonumber(map)
    if not map then return 0 end
    local I = index()
    if I.avoidZones[map] ~= nil then return -1 end
    if I.preferZones[map] ~= nil then return 1 end
    return 0
  end
  -- The roles you can queue as, {tank = true, ...} (main and dual-spec role), or nil while the role is
  -- "auto" (then #120 reads them from the spec).
  function DR.Roles()
    local r, r2 = DR.Pref("role"), DR.Pref("role2")
    if r == "auto" or not DR.ROLES[r] then return nil end
    local out = { [r] = true }
    if r2 ~= "none" and DR.ROLES2[r2] then out[r2] = true end
    return out
  end
  -- The main role: the setting, else the route's (the profile's), else nil.
  function DR.Role(route)
    local r = DR.Pref("role")
    if r ~= "auto" and DR.ROLES[r] then return r end
    local rr = type(route) == "table" and route.role or nil
    if type(rr) == "string" and rr ~= "" then return rr end
    return nil
  end
  -- What you are doing right now, which wins over the preferences: {party (2+ players), size,
  -- instance (inside a dungeon or raid), kind ("party", "raid"), id (instance map ID), name}.
  function DR.Situation()
    local n = DR.Num(GetNumGroupMembers) or 0
    local s = { size = math.max(1, n), party = n >= 2 }
    if type(IsInInstance) == "function" then
      local ok, inside, kind = pcall(IsInInstance)
      inside, kind = ok and DR.Plain(inside), ok and DR.Plain(kind)
      if inside and (kind == "party" or kind == "raid") then
        s.instance, s.kind = true, kind
        if type(GetInstanceInfo) == "function" then
          local ok2, name, _, _, _, _, _, _, id = pcall(GetInstanceInfo)
          if ok2 then
            name, id = DR.Plain(name), DR.Plain(id)
            s.name, s.id = type(name) == "string" and name or nil, tonumber(id)
          end
        end
      end
    end
    return s
  end
end
