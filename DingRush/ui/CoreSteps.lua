-- UI, part 1b (#153): the step rows and the route walk: the ordinal badges, UI.StepRow, UI.Walk, the NEXT rows.
local _, DR = ...
local UI = DR.UI
local format, floor, max, min = string.format, math.floor, math.max, math.min
-- the earlier parts' locals (UI._)
local DOT = UI._.DOT
local K = UI._.K
local label = UI._.label
local wayPart = UI._.wayPart
local placeNice, whenAhead = UI._.placeNice, UI._.whenAhead
local titleText = UI._.titleText
-- The ordinal badges, 1st to 9th, the map's places: the one place the window counts steps (#175; new #38: the actions
-- tile starts at 2nd).
UI.ORDINAL = { [1] = "1st", [2] = "2nd", [3] = "3rd", [4] = "4th", [5] = "5th", [6] = "6th", [7] = "7th", [8] = "8th",
  [9] = "9th" }
local function stepWhereForms(Nav, s, first)
  if not s then return nil end
  if not (Nav.HasPos and Nav.HasPos(s)) then
    -- new #115: a step with no place says so, in the row, instead of silence (the reason is the hover's)
    if s.noPos then return { "place unknown" } end
    return nil
  end
  -- new #132: the place by name and the minutes, never x, y (the hover has them). Every form keeps the zone and the
  -- time; the last is the stable short place (UI.StepRow's clipped forms use it).
  local long, zone = placeNice(Nav, s.map, s.x, s.y, s)
  local parts = {}
  local away -- "in ~12 min", or nil
  local here
  if first and Nav.InsideArea and Nav:InsideArea(s) then
    parts[1] = "in the area"
    here = true
  else
    local d = first and Nav.StepDistance and Nav.StepDistance(s) or nil
    if d and d <= K.NEAR_YD then
      parts[1] = "here"
      here = true
    else
      -- the time along the route as a when, "in ~12 min": no solve per row. Only the first row says a ride (#165, #169)
      -- by its own time
      if first then
        local way, w = wayPart(Nav, s.map, s.x, s.y)
        -- a walk in one go is the when below; a ride, a Hearthstone or the air keep their own time
        if way and not (type(w) == "table" and not w.ride and not w.hearthAt) then away = way:sub(#DOT + 1) end
      end
      away = away or whenAhead(Nav, s)
    end
  end
  local forms = {}
  if here then
    parts[2] = long
    forms[1] = table.concat(parts, DOT)
    if long ~= zone then forms[2] = zone end
    return forms
  end
  local function with(place, a) return a and (place .. DOT .. a) or place end
  forms[1] = with(long, away)
  if long ~= zone then forms[2] = with(zone, away) end
  -- the last form (the stable short place): the zone and the time, "in" left out
  local bare = away and away:gsub("^in ", "") or nil
  local last = with(zone, bare)
  if last ~= forms[#forms] then forms[#forms + 1] = last end
  return forms
end
stepWhereForms = UI.PosDep(stepWhereForms)
local function stepWhere(Nav, s, first)
  local f = stepWhereForms(Nav, s, first)
  return f and f[1] or nil
end
function UI.StepRowText(Nav, s, first)
  local t = titleText(Nav, s, not first)
  local where = stepWhere(Nav, s, first)
  if where and where ~= "" then t = t .. "|cff9a9a9a" .. DOT .. where .. "|r" end
  return t
end

-- new #115: a row's name cut to n characters (on a character boundary) with an ellipsis
local function clipName(name, n)
  name = tostring(name or "")
  if #name <= n then return name end
  local cut = n - 1
  while cut > 0 do
    local b = name:byte(cut + 1)
    if not b or b < 0x80 or b >= 0xC0 then break end
    cut = cut - 1
  end
  return name:sub(1, cut) .. "\226\128\166"
end

-- A step row as UI.NextRows draws it (also the actions tile's) -> the text, the short forms for UI:FitRow, the hover.
-- first: with the distance. inside (UI.Inside's): a quest done in this run says "inside". Short forms drop the way,
-- subzone, tag, name tail; never the zone.
function UI.StepRow(Nav, s, first, inside)
  local title = titleText(Nav, s, not first)
  if type(inside) == "table" and not inside.after and s.type == "COMPLETE" and inside.skip[tonumber(s.q) or 0] then
    return title .. "|cff9a9a9a" .. DOT .. "inside|r", { title }, type(s.hover) == "table" and s.hover or nil
  end
  local wf = stepWhereForms(Nav, s, first)
  local text = title
  local short = {}
  if wf then
    text = title .. "|cff9a9a9a" .. DOT .. wf[1] .. "|r"
    for k = 2, #wf do short[#short + 1] = title .. "|cff9a9a9a" .. DOT .. wf[k] .. "|r" end
    -- the name clipped, the level tag dropped, the place kept
    local t, what = Nav:StepTitle(s)
    local name = s.q and (s.name or Nav.QuestName(s.q)) or what or ""
    -- and the chain's part, after the clipped name (new #115)
    local part = ""
    if s.q and Nav.ChainPart then
      local ci, cn = Nav.ChainPart(s.q)
      if ci and cn and cn > 1 then part = format(" %d/%d", ci, cn) end
    end
    for _, n in ipairs({ 24, 16, 10 }) do
      short[#short + 1] = label(t) .. " " .. clipName(name, n) .. part .. "|cff9a9a9a" .. DOT .. wf[#wf] .. "|r"
    end
  else
    short[1] = title
  end
  local tip = type(s.hover) == "table" and s.hover or nil
  if not tip and s.noPos and wf and wf[1] == "place unknown" then
    tip = { { title = "Place unknown" }, tostring(s.noPos) }
  end
  return text, short, tip
end

do
  local made = {}
  local function stepFor(o, key)
    if o.step then return o.step end
    local m = made[o.q]
    if not (m and m.name == o.name and m.dungeonInside == key) then
      m = { type = "COMPLETE", q = o.q, name = o.name, dungeonInside = key }
      made[o.q] = m
    end
    return m
  end

  -- inside the current DUNGEON step's dungeon NOW is the first open quest (D.InsideQuests), its route COMPLETE step, else
  -- one made here, kept per quest for D.Memo. -> {now, first, from, skip, key, name, boss, block}; all done: after = true.
  function UI.Inside(Nav, n)
    local D = DR.Dungeon
    local s = n and n.step and Nav and type(Nav.steps) == "table" and Nav.steps[n.step]
    if not (D and D.InsideQuests and type(s) == "table" and s.type == "DUNGEON") then return nil end
    local ok, inq
    if D.Memo then ok, inq = pcall(D.Memo, "inside", D.InsideQuests, s) else ok, inq = pcall(D.InsideQuests, s) end
    if not ok then DR:Error("ui inside", inq) return nil end
    if type(inq) ~= "table" then return nil end
    local name = tostring((inq.e and inq.e.name) or s.name or "the dungeon")
    if #inq.open > 0 then
      local first, skip = {}, {}
      for k, o in ipairs(inq.open) do
        first[k] = stepFor(o, inq.key)
        skip[o.q] = true
      end
      return { now = first[1], first = first, from = n.step, skip = skip, key = inq.key, name = name,
        boss = inq.open[1].boss, block = s }
    end
    if inq.had and Nav.NextOpen then
      local ns, nj = Nav:NextOpen(n.step)
      if ns and nj then return { now = ns, first = { ns }, from = nj, skip = {}, key = inq.key, name = name, after = true,
        block = s } end
    end
    return nil
  end
end

-- The same quest and kind twice in the walk is a real duplicate (#163; a step with its own objective subset, s.obj, is
-- a part): drawn once (#317) and logged once per key to the record, for whoever builds the route.
function UI.LogDup(st)
  UI.dupLogged = UI.dupLogged or {}
  local k = tostring(st.type) .. ":" .. tostring(st.q)
  if UI.dupLogged[k] then return end
  UI.dupLogged[k] = true
  local text = format("the same step twice in the route ahead, drawn once: %s %s (%s)", tostring(st.type), tostring(st.q),
    tostring(st.name))
  local Pl, R = DR.Plan, DR.Router
  local pl = Pl and Pl.Get and Pl.Get()
  if pl and Pl.Log then Pl.Log("steps", text, pl) elseif R and R.Decide then R:Decide("steps", text) end
end
local walkSeen = {} -- [type] = { [q] = true }, reused by every walk
local function seenStep(st)
  if type(st) ~= "table" or not st.q or not st.type or type(st.obj) == "table" then return false end
  local byT = walkSeen[st.type]
  if not byT then byT = {}; walkSeen[st.type] = byT end
  if byT[st.q] then return true end
  byT[st.q] = true
  return false
end

-- The route's places from NOW as NEXT and the actions tile count them: walk[place] = step, to place `most`; NOW is the
-- 1st (with an errand NOW, the errand is the 1st and the route step s the 2nd). new #43: inside a run its open quests
-- come first, then the route after the block without their COMPLETE steps. A duplicate step is left out (#163).
function UI.Walk(Nav, n, errand, s, most)
  local walk, at = {}, 1
  for _, byT in pairs(walkSeen) do for q in pairs(byT) do byT[q] = nil end end
  if errand and s then at = 2 end
  local j = n and n.step
  local inside = UI.Inside(Nav, n)
  local skip
  if inside then
    for k, st in ipairs(inside.first) do walk[at + k - 1] = st; seenStep(st) end
    at = at + #inside.first - 1
    j, skip = inside.from, inside.skip
  elseif s then
    walk[at] = s
    seenStep(s)
  end
  while j and at < most do
    local ns, nj
    if Nav.NextOpen then ns, nj = Nav:NextOpen(j) else nj = j + 1; ns = Nav.steps[nj] end
    if not ns or not nj or nj <= j then break end
    if skip and ns.type == "COMPLETE" and skip[tonumber(ns.q) or 0] then -- (done in the run)
    elseif seenStep(ns) then
      UI.LogDup(ns)
    else
      at = at + 1
      walk[at] = ns
    end
    j = nj
  end
  UI.walkNow = walk -- new #132: the NEXT and Then rows' clock (whenAhead) reads this walk
  return walk
end

-- #317: the step rows on the NEXT card, UI.CoreK.NEXT_STEPS of them (1 to one less than UI.STEP_ROWS)
function UI.NextSteps()
  local k = floor(tonumber(K.NEXT_STEPS) or 5)
  return max(1, min(#UI.STEP_ROWS - 1, k))
end

-- The steps after NOW on the step rows in UI.Walk's places, one step a row (#317), badged 2nd, 3rd, 4th... (rows.ord).
-- With an errand NOW the route step it waits on is first, unless NOW shows its quest (rows.nowQ). nextIsStep: the next
-- row's text is replaced (rows.nextStep), else the steps start under it. Inside a run (#43) its quests share one pin.
function UI.NextRows(rows, Nav, n, errand, s, nextIsStep)
  local steps = UI.NextSteps()
  local walk = UI.Walk(Nav, n, errand, s, steps + 2)
  local p = 2
  if errand and s and walk[2] == s and rows.nowQ and rows.nowQ == tonumber(s.q) then p = 3 end
  rows.ord = {}
  rows.nextStep = nextIsStep and true or nil -- (#121: the dungeon tile reads this, not the badge)
  if nextIsStep then rows.next = "" end
  local at = nextIsStep and 1 or 2
  local inside = UI.Inside(Nav, n)
  local used = 0
  for i = 1, steps do
    local st, key = walk[p + i - 1], UI.STEP_ROWS[at + i - 1]
    if not (st and key) then break end
    if i > 1 then UI.Slice() end -- #234
    local text, short, tip = UI.StepRow(Nav, st, i == 1, inside)
    rows[key], rows.short[key] = text, short
    rows.ord[key] = i + 1
    -- #159: a step's own why on hover (a weapon master stop: the weapon, what it replaces, the skill-up)
    local cp = DR.Plan.CheckpointText and DR.Plan.CheckpointText(st, false) -- #463: and its checkpoint
    if cp then
      local t2 = { tip and tip[1] or { title = "The plan's XP" } }
      for k = 2, tip and #tip or 0 do t2[k] = tip[k] end
      t2[#t2 + 1] = cp
      tip = t2
    end
    if tip and type(rows.tips) == "table" then rows.tips[key] = tip end
    used = i
  end
  UI.PreviewRows(rows, used, at, steps + 1)
end

-- new #115 (owner): a thin route fills the free NEXT rows with the plan's following stays, in grey, not fewer rows.
function UI.PreviewRows(rows, used, at, most)
  local PP = DR.PlanPage
  local p = PP and PP.Active and PP.Active()
  if not (p and PP.NextStay and PP.PreviewRow) or used >= most - 1 then return end
  local i = PP.NextStay(p)
  for k = used + 1, most - 1 do
    local key = UI.STEP_ROWS[at + k - 1]
    local text, forms
    if i and p.stays[i] then text, forms = PP.PreviewRow(p, i) end
    if not (key and text) then break end
    rows[key], rows.short[key] = "|cff9a9a9a" .. text .. "|r", { "|cff9a9a9a" .. forms[2] .. "|r" }
    i = i + 1
    while p.stays[i] and p.stays[i].done do i = i + 1 end
  end
end
