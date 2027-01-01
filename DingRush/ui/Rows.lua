-- UI, part 2/12 (#153): the dungeon row, the boss-down click, the ride and travel rows.
local _, DR = ...
local UI = DR.UI
local format, floor, max, min = string.format, math.floor, math.max, math.min
-- the earlier parts' locals (UI._)
local DOT, ERRAND_COLOR, distPart, titleText = UI._.DOT, UI._.ERRAND_COLOR, UI._.distPart, UI._.titleText
local TYPE_COLOR, label = UI._.TYPE_COLOR, UI._.label
local questLevel = UI._.questLevel
-- #164: the dungeon the plan heads to, after the step rows: a "D" badge, "Gnomeregan · at level 33 · 2 runs". The level
-- is the plan's at that step (step.lvl), else the dungeon's from your level; no dungeon in the plan: no row.
function UI.DungeonStep(Nav, n)
  local D = DR.Dungeon
  local steps = Nav and Nav.steps
  if not (n and n.step and type(steps) == "table" and D) then return nil end
  if DR.DungeonWanted and not DR.DungeonWanted() then return nil end
  if D.State and D:State() then return nil end
  local nextJ
  if Nav.NextOpen then
    local okN, _, nj = pcall(Nav.NextOpen, Nav, n.step)
    if okN then nextJ = nj end
  end
  for j = n.step + 1, #steps do
    local st = steps[j]
    if type(st) == "table" and st.type == "DUNGEON" and not st.dprep then
      local key = st.key
      if not key and D.Find and st.name then
        local fe = D.Find(st.name)
        key = fe and fe.key
      end
      if key and (not DR.DungeonWanted or DR.DungeonWanted(key)) then
        local okS, sat = pcall(Nav.Satisfied, Nav, st, false, j)
        if not (okS and sat) then return st, (nextJ == j), key end
      end
    end
  end
  return nil
end

function UI.Thousands(v)
  local t = format("%d", floor(v + 0.5))
  local out = t:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  return (out:gsub("^,", ""))
end

function UI.DungeonLines(st, level, runs, g, e)
  local D = DR.Dungeon
  local lines = { { title = "Dungeon: " .. tostring(st.name or (e and e.name) or "?") } }
  local function add(t) if t and t ~= "" then lines[#lines + 1] = t end end
  if level then add(format("The plan heads there at level %d", level)) end
  if type(g) == "table" then
    add(g.why)
    local qxp = tonumber(g.qxp)
    if qxp and qxp > 0 and not g.why then add(format("Quests: ~%s XP for you", UI.Thousands(qxp))) end
    for k, key in ipairs(type(g.keys) == "table" and g.keys or {}) do
      if k > 4 then break end
      add(format("Upgrade: %s (%s, %s), %d%% a run", tostring(key.name or "?"), tostring(key.slot or "?"),
        tostring(key.boss or "?"), floor((tonumber(key.p) or 0) * 100 + 0.5)))
    end
  elseif tonumber(st.xp) then
    add(format("~%s XP in the run", UI.Thousands(tonumber(st.xp))))
  end
  if runs and runs > 0 then add(format("%d run%s recommended", runs, runs == 1 and "" or "s")) end
  if D and D.Wait then
    local okW, w, role = pcall(D.Wait)
    local R = DR.RoleWait
    if okW and tonumber(w) then
      add((R and R.Label and R.Label(w, role)) or format("Group: ~%d min wait", floor(w + 0.5)))
    end
  end
  add("|cff8cbfffClick: the dungeon guide (/dr dungeon)|r")
  return lines
end

function UI.DungeonRow(rows, Nav, n)
  rows.dungeon = ""
  local ok, st, isNext, key = pcall(UI.DungeonStep, Nav, n)
  if not ok then DR:Error("ui dungeon row", st) return end
  if not st then return end
  local D = DR.Dungeon
  local e = D.Entry and D.Entry(key)
  local g = D.Guide and D.Guide(key)
  local level = tonumber(st.lvl) and floor(tonumber(st.lvl)) or nil
  if not level and e and tonumber(e.lo) then
    local my = Nav.MyLevel and tonumber(Nav.MyLevel()) or 1
    level = max(tonumber(e.lo), my)
  end
  local runs
  if g and D.Live then
    local okL, lv = pcall(D.Live, g, e)
    runs = okL and type(lv) == "table" and tonumber(lv.runs) or nil
  end
  if not runs and g then runs = tonumber(g.runs) end
  local parts = {}
  if isNext then parts[1] = "next" elseif level then parts[1] = "at level " .. level end
  if runs and runs > 0 then parts[#parts + 1] = format("%d run%s", runs, runs == 1 and "" or "s") end
  local name = tostring(st.name or (e and e.name) or "Dungeon")
  local grey = #parts > 0 and ("|cff9a9a9a" .. DOT .. table.concat(parts, DOT) .. "|r") or ""
  rows.dungeon = "|cffd0a8ff" .. name .. "|r" .. grey
  rows.short.dungeon = { "|cffd0a8ff" .. name .. "|r" .. (parts[1] and ("|cff9a9a9a" .. DOT .. parts[1] .. "|r") or ""),
    "|cffd0a8ff" .. name .. "|r" }
  rows.tips.dungeon = UI.DungeonLines(st, level, runs, g, e)
  rows.ord = rows.ord or {}
  rows.ord.dungeon = "D"
  rows.dungeonKey = key
end

-- A click on the dungeon row: the dungeon guide in chat (/dr dungeon), a plain call.
function UI:DungeonClick()
  local cmd = DR.commands and DR.commands.dungeon
  if type(cmd) == "function" then cmd("") end
end

-- #175: in dungeon mode the NEXT card is the quests tile (caption "ACTIONS"): rows dq1..dq8 from D.QuestRows in place of
-- the step rows. A quest row: status tag, "[level] name", the place in grey; its badge (rows.ord) is the route place of
-- the quest's next step as NEXT counts it, starting at 2nd (NOW has its card), with action rows (UI.StepRow) in between.
UI.QUEST_ROWS = { "dq1", "dq2", "dq3", "dq4", "dq5", "dq6", "dq7", "dq8" }
do
  local DONE_COLOR, LATER_COLOR, WHERE_COLOR = "7aa2d6", "808080", "9a9a9a"
  local TICK = "|TInterface\\Buttons\\UI-CheckBox-Check:11:11|t"
  local TAG = { turnin = "TURNIN", ["do"] = "COMPLETE", accept = "ACCEPT" }
  local QSTEP = { ACCEPT = true, COMPLETE = true, TURNIN = true }
  UI.QUEST_STATUS_COLOR = { turnin = TYPE_COLOR.TURNIN, ["do"] = TYPE_COLOR.COMPLETE, accept = TYPE_COLOR.ACCEPT,
    done = DONE_COLOR, later = LATER_COLOR }

  -- The dungeon mode's key when step s is that dungeon's (its prep block's, or the same dungeon), else nil.
  local function modeKey(s)
    local D = DR.Dungeon
    local st = D and D.State and D:State()
    if not (st and st.key and type(s) == "table") then return nil end
    local key = s.dprep or s.key
    if not key and D.Find and s.name then
      local okF, e = pcall(D.Find, s.name)
      key = okF and type(e) == "table" and e.key or nil
    end
    return key == st.key and st.key or nil
  end

  -- The NOW objective row's words for a DUNGEON step in dungeon mode: D.QuestRows' summary, nil otherwise.
  function UI.DungeonSummary(s)
    local key = modeKey(s)
    local D = DR.Dungeon
    if not (key and D.QuestRows) then return nil end
    local ok, err, sum = pcall(D.QuestRowsNow or D.QuestRows, key, {}) -- #177: built again only when something changed
    if not ok then DR:Error("ui dungeon summary", err) return nil end
    if type(sum) ~= "table" or type(sum.text) ~= "string" or sum.text == "" then return nil end
    local any = 0
    for _, k in ipairs({ "turnin", "todo", "accept", "later", "done" }) do any = any + (tonumber(sum[k]) or 0) end
    return any > 0 and sum.text or nil -- a dungeon without quests keeps the old line
  end

  -- ordOf[q] = the route place (to the 9th) of quest q's next ACCEPT / COMPLETE / TURNIN step on UI.Walk's walk; the
  -- DUNGEON step badges no quest. stepAt[place] = the route step at each place from 2nd on (the action rows).
  function UI.QuestOrd(Nav, n, errand, s)
    local ordOf, stepAt = {}, {}
    local function take(st, at)
      if type(st) ~= "table" then return end
      if at > 1 then stepAt[at] = st end
      local q = QSTEP[st.type] and tonumber(st.q) or nil
      if q and not ordOf[q] then ordOf[q] = at end
    end
    local walk = UI.Walk(Nav, n, errand, s, #UI.ORDINAL)
    for at = 1, #UI.ORDINAL do take(walk[at], at) end
    return ordOf, stepAt
  end

  local function plainLabel(Nav, q, name)
    local lv = questLevel(Nav, q)
    return lv and format("[%d] %s", lv, name) or name
  end

  -- A quest row's forms for UI:FitRow, longest first.
  function UI.QuestRowForms(Nav, r)
    local name = tostring(r.name or ("quest " .. tostring(r.q)))
    if r.status == "done" then
      local c = "|cff" .. DONE_COLOR .. TICK .. " "
      return { c .. plainLabel(Nav, r.q, name) .. "|r", c .. name .. "|r" }
    end
    local tag = TAG[r.status] and label(TAG[r.status]) or ("|cff" .. LATER_COLOR .. "[Later]|r")
    local lab = UI.QuestLabel(Nav, r.q, name)
    local where = (type(r.where) == "string" and r.where ~= "") and ("|cff" .. WHERE_COLOR .. DOT .. r.where .. "|r") or ""
    return { tag .. " " .. lab .. where, tag .. " " .. lab, tag .. " " .. name,
      "|cff" .. (UI.QUEST_STATUS_COLOR[r.status] or "ffffff") .. name .. "|r" }
  end

  -- The caption's hover: what the 8 rows left out, and the guide's skipped quests with the reason.
  local function captionTip(Nav, sum)
    if type(sum) ~= "table" then return nil end
    local lines = { { title = "Dungeon actions" } }
    local D = DR.Dungeon
    local ms = D and D.State and D:State()
    if ms and D.MODE_TEXT then -- new #42: which dungeon mode
      lines[#lines + 1] = "Mode: " .. tostring(D.MODE_TEXT[ms.mode == "only" and "only" or "onway"])
    end
    for _, r in ipairs(type(sum.left) == "table" and sum.left or {}) do
      if type(r.step) == "table" then
        lines[#lines + 1] = "Not shown: " .. titleText(Nav, r.step)
      else
        lines[#lines + 1] = format("Not shown: %s (%s)", tostring(r.name), r.status == "do" and "to do" or
          (r.status == "turnin" and "to turn in" or tostring(r.status)))
      end
    end
    for _, x in ipairs(type(sum.skipped) == "table" and sum.skipped or {}) do
      lines[#lines + 1] = format("Left out: %s%s", tostring(x.name or ("quest " .. tostring(x.q))),
        x.why and (" - " .. tostring(x.why)) or "")
    end
    return #lines > 1 and lines or nil
  end

  -- The tile's rows from D.QuestRows: {{text, short, ord, tip, q}} (an action row is {step, ord}, drawn on every call so
  -- its distance stays live), the summary, the caption's hover. Built again only when the log, route or mode changed (#177).
  local tileNav -- the Nav of the call (DR.Nav): not an argument of D.Memo, which compares tables by their contents
  local function tileRows(key, ordOf, stepAt)
    local Nav = tileNav
    local list, sum = DR.Dungeon.QuestRows(key, ordOf, stepAt)
    if type(list) ~= "table" or #list == 0 then return nil end
    local out = {}
    for i = 1, #UI.QUEST_ROWS do
      local r = list[i]
      if not r then break end
      if type(r.step) == "table" then
        out[i] = { step = r.step, ord = tonumber(r.ord) }
      else
        local forms = UI.QuestRowForms(Nav, r)
        local short = {}
        for k = 2, #forms do short[#short + 1] = forms[k] end
        local tip = {}
        for _, l in ipairs(type(r.tip) == "table" and r.tip or {}) do tip[#tip + 1] = l end
        if UI.QuestLogIndex(r.q) then tip[#tip + 1] = "|cff8cbfffClick: open the quest in your quest log|r" end
        out[i] = { text = forms[1], short = short, ord = tonumber(r.ord), tip = tip, q = r.q, kind = TAG[r.status], name = r.name }
      end
    end
    return out, sum, captionTip(Nav, sum)
  end

  -- Called from UI.BuildRows after UI.NextRows and UI.DungeonRow; without dungeon mode or quests the NEXT card stays.
  function UI.QuestTile(rows, Nav, n, errand, s)
    rows.nextCaption, rows.dqQuest = nil, {}
    local D = DR.Dungeon
    local st = D and D.State and D:State()
    if not (st and st.key and D.QuestRows and n) then return end
    local okO, ordOf, stepAt = pcall(UI.QuestOrd, Nav, n, errand, s)
    if not okO then DR:Error("ui quest tile", ordOf); ordOf, stepAt = {}, {} end
    local ok, list, sum, capTip
    tileNav = Nav
    if D.Memo then ok, list, sum, capTip = pcall(D.Memo, "questTile", tileRows, st.key, ordOf, stepAt)
    else ok, list, sum, capTip = pcall(tileRows, st.key, ordOf, stepAt) end
    if not ok then DR:Error("ui quest tile", list) return end
    if type(list) ~= "table" or #list == 0 then return end
    rows.ord = rows.ord or {}
    -- the step rows go; a Use / Hearthstone / how row (not UI.NextRows' rows.nextStep) keeps the next row
    for _, k in ipairs(UI.STEP_ROWS) do
      if k ~= "next" or rows.nextStep then
        rows[k], rows.ord[k], rows.short[k], rows.tips[k] = "", nil, nil, nil
      end
    end
    for i, key in ipairs(UI.QUEST_ROWS) do
      local r = list[i]
      if r and r.step then -- new #38: an action row, as on the NEXT card (the first after NOW with its distance)
        rows[key], rows.short[key], rows.tips[key] = UI.StepRow(Nav, r.step, r.ord == 2, UI.Inside(Nav, n))
        rows.ord[key] = r.ord
        UI.NoteStep(rows, key, r.step)
      elseif r then
        rows[key] = r.text
        rows.short[key] = r.short
        rows.ord[key] = r.ord
        rows.tips[key] = r.tip
        rows.dqQuest[key] = r.q
        if r.kind then UI.NoteStep(rows, key, r, r.kind) end
      else
        rows[key] = ""
      end
    end
    rows.nextCaption = "ACTIONS"
    rows.tips.nextCaption = capTip
    rows.questSummary = sum
  end

  -- A click on a quest row: that quest in the quest log (a plain call; not in the log: a chat line says so).
  function UI:QuestRowClick(key)
    local q = self.last and self.last.dqQuest and self.last.dqQuest[key]
    if not q then return end
    if DR.RecUI then DR:RecUI("dungeon-quest", q) end
    local D = DR.Dungeon
    if self.last.dqGoto and D and D.GotoQuest then D.GotoQuest(q) return end -- #767: class mode
    local how, why = UI.OpenQuest(q)
    if not how then DR.Print(format("%s: %s", tostring(DR.Nav and DR.Nav.QuestName and DR.Nav.QuestName(q) or q), why)) end
  end
end

-- Right-click on NOW's title while it names a dungeon boss marks that boss down (D.NowBossDown). A plain call.
function UI:TitleRightClick()
  local D = DR.Dungeon
  local v = UI.DungeonNowActive() -- only when the title is the dungeon's boss line: any other NOW title does nothing
  if v and v.now.kind == "boss" and D and D.NowBossDown then
    local ok, done = pcall(D.NowBossDown)
    if ok and done then self:Refresh() elseif not ok then DR:Error("ui title right click", done) end
  end
end

-- #165: the ride NOW's title and where rows: "[Fly] Ironforge" / "Shellei Brondir, gryphon master · here"; in the air
-- "Landing in Ironforge ~1:20".
-- a ride's where row: at its master, "here" or the distance (#1009: follows the position)
UI.RideWhere = UI.PosDep(function(Nav, errand, hearth)
  local r = errand.ride
  local place = tostring(r.place or r.short or "")
  -- #169: cast where you stand (the Hearthstone button on the tip row)
  if hearth then return place .. DOT .. format("%d s cast", tonumber(r.cast) or 10) end
  local d, dx, dy = Nav.Vector(errand.map, errand.x, errand.y)
  if d and d <= UI.CoreK.RIDE_NEAR then return place .. DOT .. "here" end
  return place .. distPart(Nav, d, dx, dy, errand.map, errand.x, errand.y)
end)

function UI.RideRows(rows, Nav, errand)
  local r = errand.ride
  if r.riding then
    local left = tonumber(r.eta) and (tonumber(r.eta) - GetTime()) or nil
    local head = tostring(errand.head or "")
    if left and left > 0 then
      head = head .. format(" ~%d:%02d", floor(left / 60), floor(left % 60))
    end
    rows.title = "|cff" .. ERRAND_COLOR.ride .. head .. "|r"
    rows.short.title = { "|cff" .. ERRAND_COLOR.ride .. tostring(errand.head or "") .. "|r" }
    rows.where = tostring(r.toName or r.short or "") .. DOT .. (r.mode == "flight" and "in flight" or "on the way")
    return
  end
  local hearth = r.mode == "hearth"
  rows.title = format("|cff%s[%s]|r %s", hearth and TYPE_COLOR.HEARTH or TYPE_COLOR.FLY, tostring(r.label),
    tostring(r.short or ""))
  rows.where = UI.RideWhere(Nav, errand, hearth)
  local tip = { { title = format("%s to %s", tostring(r.label), tostring(r.toName or r.short)) } }
  if r.says then tip[#tip + 1] = "The way: " .. tostring(r.says) end
  if tonumber(r.sec) then tip[#tip + 1] = format("~%s to the step, the ride included", Nav.FmtTime(r.sec)) end
  rows.tips.title = tip
end

-- #395: a travel leg's NOW card. Row 3 is the leg (flight, then the run). Row 4 is the step it serves,
-- its XP, the door-to-door time, and the quests the router left in the zone you are leaving.
local WHY_COLOR = "ffd8c8a0"
local TRAVEL_VERB = { TURNIN = "hand in", ACCEPT = "accept", COMPLETE = "do", GRIND = "grind", RUN = "run",
  FLY = "fly", HEARTH = "hearth", BOAT = "boat", TRAIN = "train", BUY = "buy", BIND = "bind" }
local TRAVEL_WORD = { flight = "flight", boat = "boat", zeppelin = "zeppelin", tram = "tram", portal = "portal",
  hearth = "hearth" }

local function travelPlain(s)
  return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function travelClock(sec)
  sec = floor((tonumber(sec) or 0) + 0.5)
  if sec < 60 then return format("~%ds", max(0, sec)) end
  local m = floor(sec / 60 + 0.5)
  if m < 60 then return format("~%d min", max(1, m)) end
  local h, r = floor(m / 60), m % 60
  if r == 0 then return format("~%dh", h) end
  return format("~%dh %d min", h, r)
end

local function groundWord()
  local C = DR.Replan and DR.Replan.COST
  local m = C and tonumber(C.mount)
  if m and m > 7 then return "ride" end
  return "walk"
end

local function travelLimits()
  local K = UI.CoreK or {}
  return tonumber(K.TRAVEL_SHOW_SEC) or 120, tonumber(K.TRAVEL_AFTER_SEC) or 60
end

-- "Swamp of Sorrows (22.9, 48.2)" and the zone, or nil
local function travelDest(step)
  if type(step) ~= "table" then return nil end
  local map, x, y = tonumber(step.map), tonumber(step.x), tonumber(step.y)
  if not (map and x and y) then return nil end
  local zone = DR.ZoneName and DR.ZoneName(map) or nil
  if type(zone) ~= "string" or zone == "" or zone == "an unnamed zone" then return nil end
  return format("%s (%.1f, %.1f)", zone, x, y), zone
end

function UI.TravelHow(ride, at)
  if type(ride) ~= "table" then return nil end
  local show, afterSec = travelLimits()
  local dest = travelDest(at)
  local mode = ride.mode
  if mode == "walk" or mode == "ride" then
    local sec = tonumber(ride.sec) or 0
    if sec < show then return nil end
    local line = mode .. " " .. travelClock(sec)
    if dest then line = line .. " to " .. dest end
    return line
  end
  local word = TRAVEL_WORD[mode]
  if not word then return nil end
  local rideSec = tonumber(ride.rideSec) or 0
  local total = tonumber(ride.sec) or rideSec
  local walkTo = tonumber(ride.walkTo) or 0
  local after = tonumber(ride.after)
  if not after then after = max(0, total - walkTo - rideSec) end
  local head = rideSec >= 1 and (word .. " " .. travelClock(rideSec)) or nil
  local tail = ride.legs and UI.TripThen and UI.TripThen(ride.legs) -- #1234: more rides are not a walk
  if tail then
    tail = "then " .. tail
    return head and (head .. ", " .. tail) or tail
  end
  if after >= afterSec then
    tail = groundWord() .. " " .. travelClock(after)
    if dest then tail = tail .. " to " .. dest end
  end
  if head and tail then return head .. ", then " .. tail end
  if head then
    local short = ride.short
    if dest and not (type(short) == "string" and short ~= "" and dest:find(short, 1, true)) then
      return head .. " to " .. dest
    end
    return head
  end
  return tail
end

local function stepXP(Nav, step)
  local x = type(step.val) == "table" and tonumber(step.val.x) or nil
  if x and x > 0 then return x end
  if step.type ~= "TURNIN" and step.type ~= "GRIND" then return nil end
  x = tonumber(step.xp)
  if x and x > 0 then return x end
  local r = Nav and Nav.route
  local qi = r and step.q and type(r.quests) == "table" and r.quests[step.q]
  x = type(qi) == "table" and tonumber(qi.xp) or nil
  if x and x > 0 then return x end
  return nil
end

local function laterMap(q, e)
  local map = type(e) == "table" and tonumber(e.map) or nil
  if map then return map end
  local R = DR.Replan
  if not (R and R.LiveFacts and R.ZoneMapOf) then return nil end
  local ok, f = pcall(R.LiveFacts, q)
  if not (ok and type(f) == "table") then return nil end
  local okZ, z = pcall(R.ZoneMapOf, f)
  if okZ then return tonumber(z) end
  return nil
end

-- Log quests the router left in the zone you are standing in. The row, and the longer hover line.
local function travelLeaves(Nav, step)
  if type(step) ~= "table" or not tonumber(step.map) then return nil end
  local hereName = GetRealZoneText and DR.Plain(GetRealZoneText()) or nil
  if type(hereName) ~= "string" or hereName == "" then hereName = nil end
  local hereMap = DR.Pos and DR.Pos() or nil
  if not hereName and hereMap then hereName = DR.ZoneName(hereMap) end
  local destName = select(2, travelDest(step))
  if not (hereName and destName) or hereName == destName or hereName == "an unnamed zone" then return nil end
  local later = Nav and Nav.route and Nav.route.later
  if type(later) ~= "table" or not hereMap then return nil end
  local n, skip = 0, tonumber(step.q)
  for id, e in pairs(later) do
    local q = tonumber(id)
    if q and q ~= skip and Nav.InLog then
      local ok, on = pcall(Nav.InLog, q)
      if ok and on and laterMap(q, e) == hereMap then n = n + 1 end
    end
  end
  if n < 1 then return nil end
  local word = n == 1 and "quest" or "quests"
  local be = n == 1 and "is" or "are"
  return format("leaves %d %s %s for later (see /dr why)", n, hereName, word),
    format("leaves %s: %d %s in your log %s parked (see /dr why)", hereName, n, word, be)
end
travelLeaves = UI.PosDep(travelLeaves)

function UI.TravelFor(Nav, step, ride, rows)
  if type(step) ~= "table" then return nil end
  local name = step.name
  if (type(name) ~= "string" or name == "") and Nav and Nav.QuestName and step.q then name = Nav.QuestName(step.q) end
  name = type(name) == "string" and name ~= "" and name or nil
  local title = travelPlain(rows and rows.title)
  local head
  if name and not title:find(name, 1, true) then
    head = "for: " .. (TRAVEL_VERB[step.type] or "do") .. " " .. name
  end
  local xp = stepXP(Nav, step)
  if xp then
    local xpt = UI.Thousands(xp) .. " XP"
    head = head and (head .. ", " .. xpt) or xpt
  end
  local total = type(ride) == "table" and tonumber(ride.sec) or nil
  if not (total and total >= 1) then
    total = tonumber(step.leg) or (type(step.val) == "table" and tonumber(step.val.t))
  end
  local leave, tip = travelLeaves(Nav, step)
  local bits = {}
  if head and head ~= "" then bits[#bits + 1] = head end
  if total and total >= 1 then bits[#bits + 1] = travelClock(total) .. " in all" end
  if leave then bits[#bits + 1] = leave end
  if #bits == 0 then return nil end
  local text = table.concat(bits, DOT)
  local forms = {}
  if #bits >= 2 then forms[#forms + 1] = table.concat(bits, DOT, 1, #bits - 1) end
  if #bits >= 3 then forms[#forms + 1] = bits[1] end
  return text, tip, forms
end

-- A route FLY, BOAT, HEARTH or a run over TRAVEL_SHOW_SEC: the ride descriptor, where it delivers you, the step it serves.
function UI.TravelRide(Nav, step)
  if type(step) ~= "table" or not Nav then return nil end
  local t = step.type
  if not (t == "RUN" or t == "FLY" or t == "BOAT" or t == "HEARTH") then return nil end
  local n = DingRushLog and DingRushLog.nav
  local served
  if n and n.step and Nav.NextOpen then
    local ok, s = pcall(Nav.NextOpen, Nav, n.step)
    if ok and type(s) == "table" then served = s end
  end
  if not served and n and Nav.steps then served = Nav.steps[n.step + 1] end
  served = type(served) == "table" and served or step
  local show = travelLimits()
  local function way(a, b)
    local T = DR.TravelNet
    if not (T and T.Way and type(a) == "table" and type(b) == "table" and tonumber(b.map)) then return nil end
    local off = Nav.HearthRideOff and Nav:HearthRideOff() or false
    local ok, w = pcall(T.Way, a, { map = b.map, x = b.x, y = b.y }, off)
    if ok and type(w) == "table" then return w end
    return nil
  end
  local function here()
    local m, x, y = DR.Pos()
    if not m then return nil end
    return { map = m, x = x, y = y, player = true }
  end
  if t == "RUN" then
    local w = way(here(), step)
    if not (w and not w.ride and tonumber(w.sec) and w.sec >= show) then return nil end
    return { mode = groundWord(), sec = w.sec, rideSec = w.sec, walkTo = 0, after = 0 }, step, served
  end
  local mode = "flight"
  if t == "HEARTH" then mode = "hearth"
  elseif t == "BOAT" or step.mode == "boat" then mode = "boat"
  elseif step.mode == "zeppelin" then mode = "zeppelin" end
  local rideSec = tonumber(step.ride) or 0
  local howAt = served
  if served == step and type(step.dest) == "table" then howAt = step.dest end
  if not (type(howAt) == "table" and tonumber(howAt.map) and tonumber(howAt.x)) then howAt = step end
  local after = 0
  if type(step.dest) == "table" and howAt ~= step and DR.TravelNet and DR.TravelNet.Seconds then
    local ok, sec = pcall(DR.TravelNet.Seconds, step.dest, howAt)
    if ok and tonumber(sec) then after = sec end
  end
  if rideSec < 1 then
    local w = way(here(), howAt)
    local l = w and w.ride
    if type(l) == "table" then
      local rs, wt = tonumber(l.sec) or 0, tonumber(w.walkTo) or 0
      local short = type(l.name) == "string" and (l.name:match("^([^,]+)") or l.name) or step.to
      return { mode = l.mode or mode, legs = w.legs, sec = w.sec, rideSec = rs, walkTo = wt, after = max(0, (tonumber(w.sec) or 0) - wt - rs),
        short = short }, howAt, served
    end
    rideSec = tonumber(step.leg) or 0
    if rideSec < 1 and after < 1 then return nil end
  end
  return { mode = mode, rideSec = rideSec, sec = rideSec + after, walkTo = 0, after = after, short = step.to }, howAt, served
end
UI.TravelRide = UI.PosDep(UI.TravelRide)

-- #1504: the walk you are on goes among mobs TravelNet.DANGER_GAP levels or more above you (TN.Way's red): the line that
-- says so, the zone named while you are not in it; nil on a ride, in town or on a walk under TRAVEL_SHOW_SEC.
function UI.RedWalkText(Nav, step, errand)
  local T = DR.TravelNet
  local at = type(errand) == "table" and errand.kind ~= "ride" and errand or step
  if type(errand) == "table" and type(errand.ride) == "table" and errand.ride.riding then return nil end
  if not (T and T.Way and type(at) == "table" and tonumber(at.map) and at.x and at.y) then return nil end
  if DR.Nav and DR.Nav.Flag and DR.Nav.Flag(UnitOnTaxi) then return nil end
  local m, x, y = DR.Pos()
  if not m then return nil end
  local ok, w = pcall(T.Way, { map = m, x = x, y = y, player = true }, { map = at.map, x = at.x, y = at.y },
    Nav and Nav.HearthRideOff and Nav:HearthRideOff() or false)
  if not (ok and type(w) == "table" and w.red) then return nil end
  if (tonumber(w.ride and w.walkTo or w.sec) or 0) < travelLimits() then return nil end
  local where = "Mobs on the way"
  if w.red == m then where = "Mobs here"
  elseif w.red ~= true and DR.ZoneName then where = "Mobs in " .. DR.ZoneName(w.red) end
  return format("%s are %d+ levels above you: stay on the road.", where, T.K.DANGER_GAP)
end
UI.RedWalkText = UI.PosDep(UI.RedWalkText)
-- ... on the hint line of NOW, before the hint (which stays in the hover)
function UI.RedWalkRow(rows, Nav, step, errand)
  local t = UI.RedWalkText(Nav, step, errand)
  if not t then return end
  local red = "|cffff6050" .. t .. "|r"
  local had = rows.hint or ""
  local tips = { { title = "A dangerous walk" }, t }
  for _, l in ipairs(type(rows.tips.hint) == "table" and rows.tips.hint or {}) do tips[#tips + 1] = l end
  if #tips == 2 and had ~= "" then tips[3] = had end
  rows.hint = had ~= "" and (red .. DOT .. had) or red
  rows.short.hint = { red, format("|cffff6050Mobs %d+ levels above you: stay on the road.|r", DR.TravelNet.K.DANGER_GAP) }
  rows.tips.hint = tips
end

function UI.TravelLegRows(rows, Nav, step, errand)
  if type(rows) ~= "table" then return end
  local ride, howAt, served
  if type(errand) == "table" and type(errand.ride) == "table" then
    if errand.ride.riding then return end
    ride, howAt, served = errand.ride, step, step
    -- a run is the way there: the step it serves is the one after it
    if step and step.type == "RUN" and Nav and Nav.NextOpen then
      local n = DingRushLog and DingRushLog.nav
      if n and n.step then
        local ok, s = pcall(Nav.NextOpen, Nav, n.step)
        if ok and type(s) == "table" then served = s end
      end
    end
  else
    if travelPlain(rows.what):find("ready in", 1, true) then return end
    ride, howAt, served = UI.TravelRide(Nav, step)
  end
  if not ride then return end
  local how = UI.TravelHow(ride, howAt or served or step)
  if type(how) ~= "string" or how == "" then return end
  local title = travelPlain(rows.title)
  if title ~= "" and (how == title or title:find(how, 1, true)) then return end
  local c = UI._.OBJECTIVE_COLOR or "ff4db8ff"
  rows.what = "|c" .. c .. how .. "|r"
  local shortHow = how:match("^(.-) to %S.-%([%d%.]+, [%d%.]+%)$")
  if shortHow and shortHow ~= "" and shortHow ~= how then rows.short.what = { "|c" .. c .. shortHow .. "|r" } end
  local why, tip, forms = UI.TravelFor(Nav, served or step, ride, rows)
  if type(why) ~= "string" or why == "" then return end
  rows.why = "|c" .. WHY_COLOR .. why .. "|r"
  local out = {}
  for _, f in ipairs(type(forms) == "table" and forms or {}) do
    if f ~= "" and f ~= why then out[#out + 1] = "|c" .. WHY_COLOR .. f .. "|r" end
  end
  if #out > 0 then rows.short.why = out end
  if tip then rows.tips.why = { { title = "This leg" }, tip } end
end

