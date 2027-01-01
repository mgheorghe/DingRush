-- UI, part 4/12 (#153): UI.BuildRows, the NOW card's objective rows (#317) and the title click.
local _, DR = ...
local UI = DR.UI
local format, floor, max, min = string.format, math.floor, math.max, math.min
-- #153: the earlier parts' locals (UI._)
local OBJECTIVE_COLOR, DOT, ERRAND_COLOR = UI._.OBJECTIVE_COLOR, UI._.DOT, UI._.ERRAND_COLOR
local cleanObjective, whereAt, whereText, sortLive = UI._.cleanObjective, UI._.whereAt, UI._.whereText, UI._.sortLive
local whatText, titleText, nextText, thenText = UI._.whatText, UI._.titleText, UI._.nextText, UI._.thenText
local tipText, colorAll = UI._.tipText, UI._.colorAll
-- Click on the main tile's title: its quest in the quest log.
function UI:TitleClick()
  local q = self.last and self.last.titleQ
  if not q then return end
  if DR.RecUI then DR:RecUI("title-quest", q) end -- ui record (#43)
  local how, why = UI.OpenQuest(q)
  if not how then DR.Print(format("%s: %s", tostring(DR.Nav and DR.Nav.QuestName and DR.Nav.QuestName(q) or q), why)) end
end

-- #317: the NOW card's objective rows
local OBJ_TICK = "|TInterface\\Buttons\\UI-CheckBox-Check:11:11|t "
local OBJ_OPEN = "|TInterface\\Buttons\\UI-CheckBox-Up:11:11|t "
local OBJ_MARK = "|TInterface\\ChatFrame\\ChatFrameExpandArrow:11:11|t "
local OBJ_VERB = { kill = "Kill", loot = "Loot", deliver = "Deliver", talk = "Talk" } -- by DR.ObjectiveKind
local objLast = {} -- [q] = the last plain list (in combat a count can read as a secret value)

-- Quest q's objectives from the quest log, in its order: {{i, label, have, need, done, kind}}, or nil without any.
-- Read at each build, so the counts are the game's own (never a tick behind).
function UI.QuestObjectives(q)
  q = tonumber(q)
  local QL = C_QuestLog
  if not (q and QL and QL.GetQuestObjectives) then return nil end
  local ok, objs = pcall(DR.LogObjectives, q)
  if not (ok and type(objs) == "table" and #objs > 0) then return nil end
  local last, out = objLast[q], {}
  for i, o in ipairs(objs) do
    if type(o) == "table" then
      local text = DR.Plain(o.text)
      local have, need = tonumber(DR.Plain(o.numFulfilled)), tonumber(DR.Plain(o.numRequired))
      local label = type(text) == "string" and text:gsub("^%s*%d+%s*/%s*%d+%s*", ""):gsub(":?%s*%d+%s*/%s*%d+%s*$", "")
        :gsub("%s+slain$", "") or ""
      local was = last and last[#out + 1]
      if was and was.i == i then -- (unreadable now: the last plain values)
        if label == "" then label = was.label end
        if not (have and need) then have, need = was.have, was.need end
        if type(text) ~= "string" then text = was.text end
      end
      if label == "" then label = "Objective " .. i end
      local fin = DR.Plain(o.finished)
      out[#out + 1] = { i = i, label = label, have = have, need = need, kind = DR.Plain(o.type), text = text,
        done = fin == true or (have ~= nil and need ~= nil and have >= need) }
    end
  end
  if #out == 0 then return nil end
  objLast[q] = out
  return out
end

-- The objective the arrow leads to (its index): the arrow's hunt for one of q's objectives (the errand's own), else the
-- step's current action, else Live's pick, else a radar errand's mob, else the first open one. nil when all are done.
function UI.MarkedObjective(Nav, q, objs, errand, act)
  q = tonumber(q)
  local function open(i)
    i = tonumber(i)
    for _, o in ipairs(objs) do if o.i == i and not o.done then return i end end
    return nil
  end
  local a = errand or (Nav and Nav.arrow)
  if type(a) == "table" and tonumber(a.oq) == q and open(a.oi) then return open(a.oi) end
  if type(act) == "table" and act.kind == "go" and type(act.target) == "table" then act = act.target end -- #325
  if type(act) == "table" and tonumber(act.q) == q and open(act.idx) then return open(act.idx) end
  local L = DR.Live
  local oa, ho = L and L.objActive, L and L.huntObj
  if type(oa) == "table" and tonumber(oa.q) == q and open(oa.i) then return open(oa.i) end
  if type(ho) == "table" and tonumber(ho.q) == q and open(ho.i) then return open(ho.i) end
  local mob = errand and type(errand.head) == "string" and errand.head:match("^[^:]+: (.+)$")
  if mob then
    for _, ob in ipairs(L and type(L.logOpen) == "table" and L.logOpen[q] or {}) do
      if type(ob) == "table" and ((type(ob.nameSet) == "table" and ob.nameSet[mob]) or ob.label == mob) and open(ob.i) then
        return open(ob.i)
      end
    end
  end
  for _, o in ipairs(objs) do if not o.done then return o.i end end
  return nil
end

-- The marked objective's detail after its count, from Live's objective line: an item's drop % and kills left
-- (" · 27% · ~22 kills left (Gooey Spider)", its shorter forms, its hover); a kill's " · 6 left" from the log's count.
local function markDetail(q, o)
  local L = DR.Live
  if o.kind == "item" and L and L.ObjectiveLine and type(L.logOpen) == "table" then
    for _, ob in ipairs(L.logOpen[q] or {}) do
      if type(ob) == "table" and ob.i == o.i then
        local ok, line = pcall(L.ObjectiveLine, L, q, ob)
        if not ok then DR:Error("ui objective line", line) return nil end
        local head = format("%s %d/%d", tostring(ob.label), tonumber(ob.have) or 0, tonumber(ob.need) or 0)
        local function tail(t)
          t = tostring(t or "")
          if t:sub(1, #head) ~= head then return nil end
          -- (" - 3 more" without a drop rate says the count again: left out)
          return (t:sub(#head + 1):gsub("^ %- %d+ more", ""):gsub(" %- ", DOT))
        end
        local short = {}
        for _, f in ipairs(type(line.short) == "table" and line.short or {}) do short[#short + 1] = tail(f) end
        return tail(line.text), short, line.tip
      end
    end
    return nil
  end
  if o.kind == "monster" and o.have and o.need and o.need > 1 and o.need > o.have then
    return format("%s%d left", DOT, o.need - o.have), {}, nil
  end
  return nil
end

-- One objective's row: done: a tick, dimmed; the marked one: the arrow, blue, its detail; else an empty box.
-- -> text, shorter forms, hover (nil: the list's)
local function objRow(q, o, marked)
  local cnt = (o.have and o.need) and format(" %d/%d", o.have, o.need) or ""
  local base = o.label .. cnt
  if o.done then return OBJ_TICK .. "|cff808080" .. base .. "|r", {}, nil end
  if not marked then return OBJ_OPEN .. "|cffe0e0e0" .. base .. "|r", {}, nil end
  local function blue(t) return OBJ_MARK .. "|c" .. OBJECTIVE_COLOR .. t .. "|r" end
  local full, forms, tip = markDetail(q, o)
  local short = {}
  for _, f in ipairs(forms or {}) do if f ~= full then short[#short + 1] = blue(base .. f) end end
  if full and full ~= "" then short[#short + 1] = blue(base) end
  return blue(base .. (full or "")), short, tip
end

-- The objective rows (UI.OBJ_ROWS): every objective of quest q, one a row, in the log's order; past UI.CoreK.OBJ_ROWS the
-- marked and open ones keep their rows and the last sums up the rest ("+2 more: ..."). rows.objMark = the marked row's key.
function UI.ObjectiveRows(rows, Nav, q, objs, mark)
  local most = max(1, min(#UI.OBJ_ROWS, floor(tonumber(UI.CoreK.OBJ_ROWS) or 5)))
  local show, rest = objs, nil
  if #objs > most then
    show, rest = {}, {}
    local pick, room = {}, most - 1
    for pass = 1, 3 do -- the marked one, then the open ones, then the done ones
      for _, o in ipairs(objs) do
        if room > 0 and not pick[o] and ((pass == 1 and o.i == mark) or (pass == 2 and not o.done) or pass == 3) then
          pick[o], room = true, room - 1
        end
      end
    end
    for _, o in ipairs(objs) do if pick[o] then show[#show + 1] = o else rest[#rest + 1] = o end end
  end
  local name = Nav and Nav.QuestName and Nav.QuestName(q) or ("quest " .. tostring(q))
  local list = { { title = tostring(name) } }
  for _, o in ipairs(objs) do
    list[#list + 1] = { o.label, ((o.have and o.need) and format("%d/%d", o.have, o.need) or "") .. (o.done and " done" or "") }
  end
  rows.objMark = nil
  for k, key in ipairs(UI.OBJ_ROWS) do
    local o = show[k]
    if o then
      local text, short, tip = objRow(q, o, o.i == mark)
      rows[key], rows.short[key], rows.tips[key] = text, short, tip or list
      if o.i == mark then rows.objMark = key end
    elseif rest and k == #show + 1 then
      local names = {}
      for _, r in ipairs(rest) do
        names[#names + 1] = r.label .. ((r.have and r.need) and format(" %d/%d", r.have, r.need) or "")
      end
      rows[key] = format("|cff9a9a9a+%d more: %s|r", #rest, table.concat(names, ", "))
      rows.short[key], rows.tips[key] = { format("|cff9a9a9a+%d more|r", #rest) }, list
    else
      rows[key], rows.short[key], rows.tips[key] = "", nil, nil
    end
  end
end
function UI.ClearObjectiveRows(rows)
  rows.objMark, rows.nowQ = nil, nil
  for _, key in ipairs(UI.OBJ_ROWS) do rows[key], rows.short[key], rows.tips[key] = "", nil, nil end
end

-- The quest a hunt errand works for (Hunt:, Loot:, Find:, Seen:), when it is in your log with objectives: NOW is that
-- quest (#317), the mob goes to the where row. nil for any other errand (a town stop, a node, a ride...).
function UI.ErrandQuest(errand)
  if type(errand) ~= "table" or errand.kind ~= "hunt" then return nil end
  local q = tonumber(errand.q) or tonumber(errand.oq)
  if not (q and UI.QuestLogIndex(q) and UI.QuestObjectives(q)) then return nil end
  return q
end

-- #370: a town errand's NOW card, one fact a row: the NPC heads the where row (as a hunt's mob), its reason the why row
local WHY_COLOR = "ffd8c8a0"
function UI.TownWhyRows(rows, w)
  if w.kind ~= "town" then return end
  if type(w.who) == "string" and w.who ~= "" then rows.whereHead = w.who end
  if type(w.why) == "string" and w.why ~= "" then
    rows.why, rows.short.why = "|c" .. WHY_COLOR .. w.why .. "|r", colorAll(w.whyShort, WHY_COLOR)
  end
end

-- #317: a hunt errand's NOW card as its quest's: "[Kill] [8] A Favor for Evershine", the objective rows, the mob before
-- the place on the where row (rows.whereHead), its words in the where row's hover. The what row stays empty.
local function errandQuestRows(rows, Nav, errand, head, q, act)
  local objs = UI.QuestObjectives(q)
  local mark = UI.MarkedObjective(Nav, q, objs, errand, nil)
  local verb
  for _, o in ipairs(objs) do
    if o.i == mark then -- (#1439: its first NPC, from Live's open list, tells a talk from a kill)
      local npc
      for _, ob in ipairs(DR.Live and type(DR.Live.logOpen) == "table" and DR.Live.logOpen[q] or {}) do
        if type(ob) == "table" and ob.i == o.i and type(ob.npcs) == "table" then npc = ob.npcs[1] end
      end
      verb = OBJ_VERB[DR.ObjectiveKind(o.kind, o.text, npc)]
    end
  end
  verb = verb or "Do"
  rows.nowQ = q
  rows.title = "|cff" .. (UI._.TYPE_COLOR.COMPLETE or "ff9040") .. "[" .. verb .. "]|r " .. UI.QuestLabel(Nav, q, nil, true)
  rows.short.title = nil
  rows.whereHead = head
  rows.tips.where = type(errand.actTip) == "table" and errand.actTip or ((act and act ~= "") and { { title = head }, act } or nil)
  rows.what, rows.short.what, rows.tips.what = "", nil, nil
  UI.ObjectiveRows(rows, Nav, q, objs, mark)
end

-- #97: the route's age as text. The planner stamps `made` (epoch seconds) into every route.
function UI.AgeText(sec)
  sec = tonumber(sec)
  if not sec then return nil end
  if sec < 120 then return "just made" end
  if sec < 7200 then return format("%d min old", floor(sec / 60 + 0.5)) end
  if sec < 172800 then return format("%d h old", floor(sec / 3600 + 0.5)) end
  return format("%d d old", floor(sec / 86400 + 0.5))
end
-- seconds since the route was made, or nil
function UI.RouteAge(r)
  local made = type(r) == "table" and tonumber(r.made)
  if not made or made <= 0 or type(time) ~= "function" then return nil end
  return max(0, time() - made)
end
-- the header's hover lines for the route's age
function UI.RouteAgeTip(r)
  local age = UI.RouteAge(r)
  if not age then return nil end
  local lines = { { title = "Route" } }
  local ago = UI.AgeText(age)
  local when = type(date) == "function" and date("%d %b %H:%M", tonumber(r.made)) or nil
  lines[#lines + 1] = { "Made", (age < 120 and "just now" or (UI.AgeText(age):gsub(" old$", " ago"))) .. (when and (" (" .. when .. ")") or "") }
  local now, from = tonumber(UnitLevel and DR.Plain(UnitLevel("player"))), tonumber(r.fromLevel)
  if now and from and now ~= from then lines[#lines + 1] = { "Planned at", format("level %d, you are %d", from, now) } end
  if r.source == "live" then -- #102
    lines[#lines + 1] = "Planned in the game from where you stood."
  end
  -- #129: the router plans in the game; nothing here waits for a file from outside
  lines[#lines + 1] = "The router plans again as you play: when you level, finish or take a quest, walk off, die, train or group up."
  return lines, ago
end

function UI.BuildRows(Nav)
  -- short: shorter forms per row, longest first; tips: extra tooltip lines per row (#47)
  local rows = { head = "", buff = "", title = "", where = "", hint = "", what = "", why = "", next = "", tip = "",
    tipColor = "9a9a9a", short = {}, tips = {} }
  local r = Nav and Nav.route
  local n = DingRushLog and DingRushLog.nav
  if not r or not n then
    rows.head = "DingRush"
    if UI.DeathRows(rows, Nav) then return rows end
    -- #102: no route yet: the live router (DR.Replan) plans one from where you stand; the window says so, with a
    -- progress bar.
    local RP = DR.Replan
    local st = RP and RP.LiveState and RP:LiveState() or nil
    local frac, label = nil, nil
    if RP and RP.Progress then frac, label = RP:Progress() end
    if frac then
      rows.planning = true
      rows.head = "DingRush  |cff80c0ff" .. tostring(label) .. "|r"
      rows.title = "Planning your route"
      rows.what = "|c" .. OBJECTIVE_COLOR .. tostring(st and st.phase or "Looking at the quests around you") .. "|r"
      rows.next = "From your level, your quest log and where you stand"
    elseif st and st.status == "empty" then
      rows.title = "No quests for your level found from here"
      rows.what = "Looking again as you move, level or finish a quest"
    elseif st and st.status == "nodata" then
      rows.title = "No route for " .. DR.CharKey()
      rows.what = format("Planning one here needs %s (then /reload)", tostring(st.miss or "Questie and QuestieDB"))
    else
      rows.title = "No route for " .. DR.CharKey() .. " yet"
      rows.what = "Planning one from where you stand"
    end
    -- new #13: what this PC lacks for a better start (no warm start installed, none for you), under the title
    local PL = DR.Plugins
    if not frac and (rows.next or "") == "" and PL and PL.Missing then
      local ok, m = pcall(PL.Missing, PL)
      if ok and type(m) == "table" and #m > 0 then rows.next = m[#m] end
    end
    rows.bar = { scaleMax = 1, you = 0, color = { 0.5, 0.75, 1 }, labels = { "" }, bestOff = false, planning = true }
    if frac then rows.progress = { frac = frac, label = tostring(label) } end
    return rows
  end
  -- The route re-sequences as you play: no step counter, just the level band and whether a step is held by hand.
  rows.head = format("DingRush  |cff999999Level %s %s %s|r%s", tostring(UnitLevel("player") or r.fromLevel or "?"),
    "to", tostring(r.toLevel or "?"), (n.hold == n.step) and "  |cffffff00held|r" or "")
  -- #89: the live re-planner is working on a new order (GPS style)
  -- #795: the plan itself being repaired or made again (the shown route may change): "Planning..."
  local Pl = DR.Plan
  if Pl and Pl.Busy and Pl.Busy() then rows.head = rows.head .. "  |cff80c0ffPlanning...|r"
  elseif DR.Replan and DR.Replan.Busy and DR.Replan:Busy() then rows.head = rows.head .. "  |cff80c0ffRecalculating...|r" end
  -- #97: route age: always in the header's hover; on the header itself once it is an hour old
  local ageLines, ageText = UI.RouteAgeTip(r)
  if ageLines then
    rows.tips.head = ageLines
    local age = UI.RouteAge(r)
    if age and age >= 3600 and not rows.head:find("|cff80c0ff", 1, true) then
      rows.head = rows.head .. format("  |cff%sroute %s|r", age >= 7200 and "ff9040" or "999999", ageText)
    end
  end
  -- #91: the road ahead (route.outline) under the age lines in the header's hover
  local outline = UI.OutlineLines(r)
  if outline then
    local head = rows.tips.head or { { title = "Route" } }
    if #head > 1 then head[#head + 1] = { gap = true } end
    for k = 2, #outline do head[#head + 1] = outline[k] end
    rows.tips.head = head
  end
  if UI.DeathRows(rows, Nav) then return rows end
  local s = Nav.steps[n.step]
  -- new #43: inside the run of the DUNGEON step NOW is the first quest you finish there (then what follows the block)
  local inside = (DR.Perf and DR.Perf.T() or function(_, fn, ...) return fn(...) end)("rows: inside", UI.Inside, Nav, n)
  local afterNow -- the 2nd place, for the Next line
  if inside then
    s = inside.now
    afterNow = UI.Walk(Nav, n, nil, s, 2)[2] or false
  end
  UI.Slice() -- #234: a slice's end (the sliced refresh)
  local liveObj, urgent, liveRest, objLine = sortLive(Nav)
  -- #162: the objective line is the NOW step's own quest's (Live's may be another quest's, or a step ago)
  if objLine and objLine.q and objLine.q ~= (s and s.q) then liveObj, objLine = nil, nil end
  local errand = (DR.Perf and DR.Perf.T() or function(_, fn, ...) return fn(...) end)("rows: errand", UI.Errand, Nav, s)
  local pushed -- the Next row an errand's "Then:" line took: it joins the tip rotation
  -- the title's quest, when it's in your log: a click on the title opens it there (#52)
  local tq = errand and errand.q or (not errand and s and s.q) or nil
  if tq and UI.QuestLogIndex(tq) then rows.titleQ = tq end
  if errand then
    -- An errand has the arrow: title, where and what describe it, so all three and the arrow
    -- name the same target; the route step follows on the next row with its own place.
    rows.errand = errand.kind or "live"
    local head = tostring(errand.head or errand.title or "")
    rows.title = "|cff" .. (ERRAND_COLOR[errand.kind] or "ffffff") .. head .. "|r"
    rows.risk = UI.RiskChip(Nav, s) -- the step's, kept for callers; not on the errand's title
    rows.radarSkull = UI.RadarSkullFor(errand) -- #156: the "Seen:" title's click-to-mark button
    rows.where = whereAt(Nav, errand.map, errand.x, errand.y, nil)
    if errand.kind == "ride" and type(errand.ride) == "table" then UI.RideRows(rows, Nav, errand) end
    UI.HintRow(rows, Nav, s, errand)
    local act = errand.act or ("Go to " .. tostring(errand.title or ""):gsub("^[^:]*:%s*", ""))
    -- a hunt's drop rate and kills left move with every kill: Live's waypoint has the latest
    local lw = Nav.LiveCall and Nav.LiveCall("GetWaypoint")
    if type(lw) == "table" and errand.wkey and lw.key == errand.wkey then
      if type(lw.act) == "string" and lw.act ~= "" then act = lw.act end
      rows.short.what = colorAll(lw.actShort, OBJECTIVE_COLOR)
      rows.tips.what = lw.actTip
      UI.TownWhyRows(rows, lw) -- #370
    end
    rows.what = "|c" .. OBJECTIVE_COLOR .. act .. "|r"
    local eq = UI.ErrandQuest(errand)
    if eq then errandQuestRows(rows, Nav, errand, head, eq, act) end
    -- #395: a ride says the whole leg and the step it serves, and does not repeat its title
    if errand.kind == "ride" and type(errand.ride) == "table" and not errand.ride.riding then
      UI.TravelLegRows(rows, Nav, s, errand)
    end
    -- #1467: in flight the landing place is in the title already: this row says the rest of the way and the step
    if errand.kind == "ride" and type(errand.ride) == "table" and errand.ride.riding then
      local forms = UI.RideRest(Nav, errand, s)
      if forms then
        rows.tips.what = { { title = forms[1] } }
        for i = 1, #forms do forms[i] = "|c" .. OBJECTIVE_COLOR .. forms[i] .. "|r" end
        rows.what = table.remove(forms, 1)
        rows.short.what = forms
      end
    end
    rows.next = thenText(Nav, s)
    pushed = nextText(Nav, n, afterNow)
    -- the town line in Live's hints says what the title says now
    local kept = {}
    for _, l in ipairs(liveRest) do if l:sub(1, #head) ~= head then kept[#kept + 1] = l end end
    liveRest = kept
  else
    rows.title = titleText(Nav, s)
    -- version 2: a risk chip after the quest ("28-29 · packed · back at 28")
    rows.risk = UI.RiskChip(Nav, s)
    if rows.risk ~= "" then
      rows.short.title = { rows.title } -- too long: the chip goes first
      rows.title = rows.title .. DOT .. rows.risk
    end
    rows.where = whereText(Nav, s)
    -- new #43: a quest inside the run is done in there: the boss it goes with (when known), inside the dungeon
    if inside and not inside.after then
      local bn = type(inside.boss) == "table" and inside.boss.name
      rows.where = (bn and (tostring(bn) .. DOT) or "") .. "inside " .. inside.name
    end
    UI.HintRow(rows, Nav, s, nil, Nav.steps[n.step])
    UI.Slice()
    local what = whatText(Nav, s, liveObj)
    -- the current action in words where the plain objective line says nothing of where or what to do (#115)
    local okA, act = pcall(function() return DR.Actions and DR.Actions.Current(s) end)
    if not okA then DR:Error("ui action", act) act = nil end
    -- #317: an action in words keeps the what row beside the objective rows; the objective's own line does not
    local said = false
    if act and (act.kind == "go" or act.kind == "use" or act.kind == "click" or act.kind == "deliver"
      or act.kind == "collect") then what, said = act.text, true end
    rows.action = act
    -- #136: the step's own escort: the wait for its NPC, or follow and protect it
    local ea = Nav.arrow
    if type(ea) == "table" and ea.live and ea.kind == "escort" and s and ea.q == s.q and type(ea.act) == "string" then
      what, said = ea.act, true
    end
    rows.what = (what and what ~= "") and ("|c" .. OBJECTIVE_COLOR .. what .. "|r") or ""
    -- Live's objective line: its shorter forms and the drop details for the tooltip (#47)
    if liveObj and objLine and s and (s.type == "COMPLETE" or s.type == "GRIND") then
      local qname = s.q and (s.name or Nav.QuestName(s.q))
      local list = {}
      for _, f in ipairs(type(objLine.short) == "table" and objLine.short or {}) do list[#list + 1] = cleanObjective(f, qname) end
      rows.short.what = colorAll(list, OBJECTIVE_COLOR)
      rows.tips.what = objLine.tip
    end
    if s and type(s.hover) == "table" and not rows.tips.what then rows.tips.what = s.hover end -- #159: the why
    -- #317: a quest step's objectives, one a row with its count from the log; Live's own objective line (objLine.q) is
    -- the marked row's, while a chain, craft or explore line (no q) stays the action
    local objs = s and s.type == "COMPLETE" and s.q and UI.QuestObjectives(s.q)
    if objs then
      rows.nowQ = tonumber(s.q)
      UI.ObjectiveRows(rows, Nav, s.q, objs, UI.MarkedObjective(Nav, s.q, objs, nil, act))
      if not said and (not liveObj or (objLine and objLine.q)) then
        if not (objLine and rows.tips.what == objLine.tip) then rows.tips.title = rows.tips.what end -- (#159's why)
        rows.what, rows.short.what, rows.tips.what = "", nil, nil
      end
    end
    UI.Slice()
    -- #399: a TRAIN step's why row says which trainer, and why that one
    if s and s.type == "TRAIN" and type(s.why) == "string" and s.why ~= "" then
      rows.why = "|c" .. WHY_COLOR .. s.why .. "|r"
      rows.short.why = { rows.why }
    end
    if s then UI.TravelLegRows(rows, Nav, s, nil) end -- #395: a route flight, boat, hearth or a long run
    rows.next = nextText(Nav, n, afterNow)
  end
  -- #463: the step's checkpoint (Plan.K.xpCheck) on the why row when it is free; on reaching and finishing in its hover
  local cp = not errand and s and (rows.why or "") == "" and DR.Plan.CheckpointText and DR.Plan.CheckpointText(s, true)
  if cp then
    rows.why, rows.short.why = "|c" .. WHY_COLOR .. cp .. "|r", { "|c" .. WHY_COLOR .. cp .. "|r" }
    rows.tips.why = { { title = "The plan's XP" }, "On reaching this step: " .. DR.Plan.XPTotalText(s.xpIn),
      "On finishing it: " .. DR.Plan.XPTotalText(s.xpAt or s.xpIn) }
  end
  -- #324: a running quest timer: the time left and the walk on the hint row
  if DR.Live and DR.Live.Timed then DR.Live.Timed.Row(rows, Nav, s) end
  UI.Slice()
  -- A quest item to use takes the next row (orange, clickable icon); else Hearthstone advice does, which goes to the tip
  -- row beside a quest item. While an errand has the main tile the next row is its "Then:" line.
  local baseNext = rows.next -- #150: still this after the Use / Hearthstone / how rows: the steps ahead take it
  local item = (not errand) and Nav.QuestItem and Nav:QuestItem() or nil
  local hearth = Nav.hearthAdvice
  if hearth and not (s and (s.type == "HEARTH") == (hearth.step == true)) then hearth = nil end -- stale
  -- #169: NOW is the Hearthstone ride: its button on the tip row (the same secure item button; a click casts it)
  if not hearth and errand and errand.kind == "ride" and type(errand.ride) == "table" and errand.ride.mode == "hearth" then
    hearth = { text = "Use Hearthstone to " .. tostring(errand.ride.toName or errand.ride.short or "your inn"),
      to = errand.ride.toName, ride = true }
  end
  local hearthTip
  if errand then
    if hearth then rows.hearthRow, hearthTip = "tip", hearth end
  elseif item then
    rows.useItem = item -- (the secure button stays: it can't be shown in combat, UI:ApplyQuestItem)
    -- the Use row says where and why; while the way there is the action it stays out of NEXT's first place
    if not (rows.action and rows.action.kind == "go") then
      rows.next = format("|cffff9020Use: %s|r%s", item.name, item.text and ("|cffffc080" .. DOT .. item.text .. "|r") or "")
    end
    if hearth then rows.hearthRow, hearthTip = "tip", hearth end
  elseif hearth then
    rows.hearthRow = "next" -- the Hearthstone button lives on this row
    rows.next = "|cffc080ff" .. hearth.text .. "|r"
  end
  -- #143: a route BUFF step's item is the step itself, to use now: its Use row is the NOW card's buff row
  -- (the item's button goes with it) and NEXT keeps the step after it
  if item and not errand and s and s.type == "BUFF" then
    rows.buff, rows.itemRow = rows.next, "buff"
    rows.next = nextText(Nav, n)
    baseNext = rows.next
  end
  -- #90: the quest's "how" tip under the objective: on the Use row when it names that item; a use tip whose item is in
  -- your bags gets a Use row (the secure button); else the next row; with an errand or the Hearthstone there, the tip row.
  UI.Slice()
  local how = UI.HowTip(Nav, s, errand)
  -- the step's why is a line of NOW, under the hint (#115): with no hint it is the hint line, else the hint's hover
  if type(how) == "table" and how.kind == "why" then
    local whyTips = how.tips
    if (rows.hint or "") == "" then
      rows.hint = "|cffc0a060Why:|r |cffd8c8a0" .. tostring(how.plain) .. "|r"
      rows.short.hint = { rows.hint }
      rows.tips.hint = whyTips
      rows.hintKind = "why"
    else
      local lines = {}
      for _, l in ipairs(type(rows.tips.hint) == "table" and rows.tips.hint or {}) do lines[#lines + 1] = l end
      lines[#lines + 1] = "Why: " .. tostring(how.plain)
      rows.tips.hint = lines
      -- under the hint on the same line when it fits; the shorter forms keep the hint alone
      local orig = rows.hint
      local keep = type(rows.short.hint) == "table" and rows.short.hint or {}
      rows.hint = orig .. DOT .. "|cffc0a060Why:|r |cffd8c8a0" .. tostring(how.plain) .. "|r"
      local forms = { orig }
      for _, f in ipairs(keep) do forms[#forms + 1] = f end
      rows.short.hint = forms
    end
    how = nil
  end
  -- #396: far off, the priced stay-or-leave line on the NOW card ("leave Riverglades: +N min to 60 if you stay")
  local hl = Nav.route and type(Nav.route.live) == "table" and Nav.route.live.hereLine
  if type(hl) == "string" and hl ~= "" and not (type(rows.hint) == "string" and rows.hint:find(hl, 1, true)) then
    if (rows.hint or "") == "" then
      rows.hint = "|cffc0a060Why:|r |cffd8c8a0" .. hl .. "|r"
      rows.short.hint = { rows.hint }
      rows.hintKind = "why"
    elseif type(rows.tips.hint) == "table" then
      rows.tips.hint[#rows.tips.hint + 1] = "Why: " .. hl
    end
  end
  UI.RedWalkRow(rows, Nav, s, errand) -- #1504
  local howTip
  if how then
    local sameItem = item and how.item and ((item.id and item.id == how.item) or
      (item.name and how.plain:find(tostring(item.name), 1, true) ~= nil))
    if not errand and not item and not (hearth and rows.hearthRow == "next") and how.kind == "use"
      and how.item and how.count > 0 then
      local nm = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(how.item)) or
        (GetItemInfo and GetItemInfo(how.item))
      if type(nm) == "string" and nm ~= "" then
        local icon = (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(how.item)) or
          (GetItemIcon and GetItemIcon(how.item))
        item = { id = how.item, name = nm, link = "item:" .. how.item, icon = icon, text = how.at }
        rows.useItem = item
        sameItem = true
      end
    end
    if sameItem and how.kind == "use" and how.at and how.at ~= "" then
      rows.next = format("|cffff9020Use: %s|r|cffffc080%s%s|r", tostring(item.name), DOT, how.at)
      rows.short.next = { format("|cffff9020Use: %s|r", tostring(item.name)) }
      rows.tips.next = how.tips
      rows.howRow = "use"
    elseif not errand and not item and rows.hearthRow ~= "next" then
      if rows.next ~= "" then pushed = rows.next end
      rows.next = "|cff80e0ff" .. how.text .. "|r"
      rows.short.next = { "|cff80e0ff" .. how.plain .. "|r" }
      rows.tips.next = how.tips
      rows.howRow = "next"
    else
      howTip = how
    end
  end
  rows.how = how
  local T = DR.Perf and DR.Perf.T() or function(_, fn, ...) return fn(...) end -- #177: /dr perf's sections
  UI.Slice()
  T("rows: next", UI.NextRows, rows, Nav, n, errand, s, rows.next == baseNext)
  UI.Slice()
  T("rows: dungeon row", UI.DungeonRow, rows, Nav, n) -- #164
  T("rows: quests tile", UI.QuestTile, rows, Nav, n, errand, s) -- #175: dungeon mode: the NEXT card is the quests tile
  local PMC = DR.ProfModeCard
  rows.profCard = nil
  if PMC and PMC.Apply then T("rows: profession card", PMC.Apply, rows, Nav, n) end -- #827: profession mode wins
  local DQ = DR.Dungeon
  if DQ and DQ.QuestTileApply and not rows.profCard then T("rows: dungeon quests", DQ.QuestTileApply, rows, Nav, n) end -- #524: in its place
  UI.Slice()
  local dnv = not inside and UI.DungeonNowActive() -- new #115: inside a free run NOW is the dungeon (the route's own DUNGEON step has new #43's NOW)
  if dnv then
    UI.ClearObjectiveRows(rows)
    rows.whereHead, rows.why, rows.short.why = nil, "", nil
    UI.DungeonNowRows(rows, dnv)
  end
  rows.tip, rows.tipColor, rows.tipIsAnswer = T("rows: tip", tipText, Nav, urgent, liveRest, hearthTip, pushed, howTip)
  if UI._.posT.on then -- (#1009 g: the window's signature asks the tip line again with these)
    UI._.tipBuilt = { rows.tip, rows.tipColor, rows.tipIsAnswer, args = { urgent, liveRest, hearthTip, pushed, howTip } }
  end
  if rows.tipIsAnswer == "how" then
    rows.howRow = "tip"
    rows.tips.tip = howTip.tips
  end
  if rows.tipIsAnswer == "drop" and type(Nav.dropOffer) == "table" and Nav.dropOffer.entries and DR.Waste then
    rows.tips.tip = DR.Waste.TipLines(Nav.dropOffer) -- #68: each quest with why it's safe to drop
  end
  rows.short.where = UI.ShortWhere(rows.where)
  if rows.whereHead then -- #317: a hunt errand's mob before its place; the place alone when nothing else fits
    local place, forms = rows.where, {}
    for _, f in ipairs(rows.short.where) do forms[#forms + 1] = rows.whereHead .. DOT .. f end
    forms[#forms + 1] = place
    rows.where, rows.short.where = rows.whereHead .. DOT .. place, forms
  end
  if UI.DungeonCardRows and not inside and not dnv then UI.DungeonCardRows(rows, Nav, n, errand, s) end -- #1225
  if UI.WayRows and not dnv then UI.WayRows(rows, Nav, s, errand) end -- #1221
  rows.short.tip = UI.ShortTip(rows.tip)
  for _, f in ipairs(UI.TipForms(rows.tip)) do rows.short.tip[#rows.short.tip + 1] = f end -- new #115: shorter wordings, not a cut mid-word
  if rows.tipIsAnswer == "how" then rows.short.tip = { howTip.plain } end
  if (rows.tipIsAnswer == "mail" or rows.tipIsAnswer == "mailnext") and type(UI.mailShort) == "table" then -- #174
    rows.short.tip = UI.mailShort
  end
  if rows.tipIsAnswer == "replan" and DR.Replan and DR.Replan.notice then rows.tips.tip = DR.Replan.notice.tip end -- #89
  if rows.tipIsAnswer == "xpfood" and type(UI.foodTip) == "table" then rows.tips.tip = UI.foodTip end -- #78
  if rows.tipIsAnswer == "alt" and DR.Replan and DR.Replan.AltTip then rows.tips.tip = DR.Replan:AltTip() end -- #121
  if rows.tipIsAnswer == "budget" and DR.Budget then -- #79: the gold plan behind the line
    local okT, tl = pcall(DR.Budget.TipLines, DR.Budget, Nav.route)
    if okT and type(tl) == "table" then rows.tips.tip = tl elseif not okT then DR:Error("ui budget tip", tl) end
  end
  if rows.tipIsAnswer == "live" and DR.Live and type(DR.Live.offer) == "table" then rows.tips.tip = DR.Live.offer.tip end
  if rows.tipIsAnswer == "dungeon" and type(UI.dungeonTip) == "table" then -- #99: every drop and its roll on hover
    rows.tips.tip = UI.dungeonTip.tip
    if UI.dungeonTip.short then rows.short.tip = UI.dungeonTip.short end
  end
  local go = rows.tipIsAnswer == "group" and DR.Group and DR.Group.offer
  if type(go) == "table" then -- #70: shorter forms and who / what / the clicks on hover
    rows.short.tip = go.short
    rows.tips.tip = go.tip
  end
  UI.Slice()
  rows.bar = (DR.Perf and DR.Perf.T() or function(_, fn, ...) return fn(...) end)("rows: bar", UI.BarValues, Nav)
  -- #102: while the live router plans, the bar shows its progress (Refresh draws rows.progress over the XP/h bar)
  local pfrac, plabel
  if DR.Replan and DR.Replan.Progress then pfrac, plabel = DR.Replan:Progress() end
  if pfrac then
    rows.planning = true
    rows.progress = { frac = pfrac, label = tostring(plabel) }
  end
  rows.levelUp = UI.LevelUpText(Nav)
  local T2 = DR.Perf and DR.Perf.T() or function(_, fn, ...) return fn(...) end
  T2("rows: buff", UI.BuffRow, rows)
  T2("rows: nodata", UI.NoDataRow, rows) -- new #9
  T2("rows: setup", UI.SetupRows, rows)
  UI.Slice()
  if DR.PlanPage and DR.PlanPage.WindowRows then -- new #78: the Then row and the arrival time; nothing without a plan
    local okP, errP = pcall(DR.PlanPage.WindowRows, rows)
    if not okP then DR:Error("ui plan rows", errP) end
  end
  return rows
end

