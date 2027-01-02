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
-- A step's place -> { long, zone, sub, here ("here" / "in the area"), away ("in ~12 min" or the first row's way), time
-- (the NEXT card's column: "~12 min") }, { unknown = true } with s.noPos, else nil. Texts only: the window's signature
-- compares them as you move.
local function stepPlace(Nav, s, first)
  if not s then return nil end
  if not (Nav.HasPos and Nav.HasPos(s)) then
    -- new #115: a step with no place says so, in the row, instead of silence (the reason is the hover's)
    return s.noPos and { unknown = true } or nil
  end
  local p, away = {}, nil
  p.long, p.zone, p.sub = placeNice(Nav, s.map, s.x, s.y, s)
  if first and Nav.InsideArea and Nav:InsideArea(s) then
    p.here = "in the area"
  else
    local d = first and Nav.StepDistance and Nav.StepDistance(s) or nil
    if d and d <= K.NEAR_YD then
      p.here = "here"
    else
      -- the time along the route as a when, "in ~12 min": no solve per row. Only the first row says a ride (#165, #169)
      -- by its own time
      if first and not UI.AfterRide(s) then -- (#1526: after a route hearth, flight or boat: from where it lands)
        local way, w, sec = wayPart(Nav, s.map, s.x, s.y)
        -- a walk in one go is the when below; a ride, a Hearthstone or the air keep their own time
        if way and not (type(w) == "table" and not w.ride and not w.hearthAt) then
          away = way:sub(#DOT + 1)
          p.time = sec and DR.Setup and DR.Setup.FmtMin and DR.Setup.FmtMin(sec) or nil
        end
      end
      if not away then
        away = whenAhead(Nav, s)
        p.time = away and away:gsub("^in ", "") or nil
      end
    end
  end
  p.away, p.time = away, p.here or p.time
  return p
end
stepPlace = UI.PosDep(stepPlace)
-- new #132: the place by name and the minutes, never x, y (the hover has them). Every form keeps the zone and the time;
-- the last is the stable short place (UI.StepRow's clipped forms use it).
local function whereForms(p)
  if not p then return nil end
  if p.unknown then return { "place unknown" } end
  local long, zone, away = p.long, p.zone, p.away
  local forms = {}
  if p.here then
    forms[1] = p.here .. DOT .. long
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
local function stepWhere(Nav, s, first)
  local f = whereForms(stepPlace(Nav, s, first))
  return f and f[1] or nil
end
function UI.StepRowText(Nav, s, first)
  local t = titleText(Nav, s, not first)
  local where = stepWhere(Nav, s, first)
  if where and where ~= "" then t = t .. "|cff9a9a9a" .. DOT .. where .. "|r" end
  return t
end

local function strip(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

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

-- #1343: a step's parts for the NEXT card's grouped rows, from its one-line title and place p: the type word, the name
-- (its difficulty colour stays, the [level] is the hover's), a run's own extra, the subzone, the zone, the time.
local function stepParts(s, title, text, p, part)
  local g = { full = text, part = part }
  local color, word, rest = title:match("^|cff(%x%x%x%x%x%x)%[(.-)%]|r ?(.*)$")
  g.word, g.wordColor, rest = word or "", color, rest or title
  local hex, body = rest:match("^|cff(%x%x%x%x%x%x)(.*)|r$")
  g.name, g.nameColor = strip(body or rest):gsub(s.q and "^%[%d+%] " or "^$", ""), hex
  local cut = not s.q and s.type == "DUNGEON" and g.name:find(DOT, 1, true)
  if cut then g.name, g.extra = g.name:sub(1, cut - 1), g.name:sub(cut + #DOT) end
  if p and p.unknown then g.sub = "place unknown"
  elseif p then g.zone, g.sub, g.time = p.zone, p.sub, p.time end
  return g
end

-- A step row in one line (the actions tile's; the NEXT card's hover) -> the text, the short forms for UI:FitRow, the
-- hover, its parts (stepParts). first: with the distance. inside (UI.Inside's): a quest done in this run says "inside".
-- Short forms drop the way, subzone, tag, name tail; never the zone.
function UI.StepRow(Nav, s, first, inside)
  local title = titleText(Nav, s, not first)
  if type(inside) == "table" and not inside.after and s.type == "COMPLETE" and inside.skip[tonumber(s.q) or 0] then
    local text = title .. "|cff9a9a9a" .. DOT .. "inside|r"
    local g = stepParts(s, title, text)
    g.extra = "inside"
    return text, { title }, type(s.hover) == "table" and s.hover or nil, g
  end
  local p = stepPlace(Nav, s, first)
  local wf = whereForms(p)
  local text = title
  local short = {}
  -- the chain's part, after a clipped name (new #115)
  local part = ""
  if s.q and Nav.ChainPart then
    local ci, cn = Nav.ChainPart(s.q)
    if ci and cn and cn > 1 then part = format(" %d/%d", ci, cn) end
  end
  if wf then
    text = title .. "|cff9a9a9a" .. DOT .. wf[1] .. "|r"
    for k = 2, #wf do short[#short + 1] = title .. "|cff9a9a9a" .. DOT .. wf[k] .. "|r" end
    -- the name clipped, the level tag dropped, the place kept
    local t, what = Nav:StepTitle(s)
    local name = s.q and (s.name or Nav.QuestName(s.q)) or what or ""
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
  return text, short, tip, stepParts(s, title, text, p, part)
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
      if not (s and s.lpGoto) then UI.LogDup(ns) end -- (a goto's or a focus's step is the route's own, moved up)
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
  rows.ord, rows.grp = {}, {}
  rows.nextStep = nextIsStep and true or nil -- (#121: the dungeon tile reads this, not the badge)
  if nextIsStep then rows.next = "" end
  local at = nextIsStep and 1 or 2
  local inside = UI.Inside(Nav, n)
  local used = 0
  for i = 1, steps do
    local st, key = walk[p + i - 1], UI.STEP_ROWS[at + i - 1]
    if not (st and key) then break end
    if i > 1 then UI.Slice() end -- #234
    local text, short, tip, parts = UI.StepRow(Nav, st, i == 1, inside)
    rows[key], rows.short[key], rows.grp[key] = text, short, parts -- #1343: the card draws the parts, grouped by zone
    parts.ride = UI.StepRide(walk, p + i - 1) -- #1526: how you get to its zone, on the header line
    rows.ord[key] = i + 1
    UI.NoteStep(rows, key, st) -- #1397: its right-click menu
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

-- a thin route fills the free NEXT rows with the plan's following stays, in grey, not fewer rows.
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

-- #1343: the NEXT card grouped by zone: a header line where the zone changes, each step's text on one line (#1399),
-- its time in a right-aligned column. UI.NextFit cuts the texts, UI.NextBoxes says where all of it goes (pure);
-- UI:NextPlan and UI:DrawNext are the window's. rows[key] keeps the whole one-line text: the row's hover.
UI.NEXT_LINE_H, UI.NEXT_GAP = 12, 6
do
  local ELLIPSIS = "\226\128\166"
  local GREY, SLACK = "9a9a9a", 1 -- SLACK: px a text stays under its box, so the client's rounding never cuts it
  local HEAD_COLOR, RULE_COLOR = { 0.85, 0.76, 0.48 }, { 0.29, 0.27, 0.20 }

  local PLACE_KEEP = 6 -- #1399: the fewest characters of a cut place, else it is dropped

  -- #1399: one row on one line -> { { text, plain, w } }: all of it; else the place cut with "...", then dropped; then
  -- the extra dropped; the name cut last
  local function fitRow(g, sub, width, measure)
    local function line(name, sb, extra)
      local plain, out, last = "", {}, nil
      local function put(t, c, dot)
        local lead = plain == "" and "" or dot and DOT or " "
        plain = plain .. lead .. t
        if c and c == last then out[#out] = out[#out] .. lead .. t
        else out[#out + 1] = lead .. (c and ("|cff" .. c) or "") .. t end
        last = c
      end
      if g.word ~= "" then put(g.word, g.wordColor) end
      put(name, g.nameColor)
      if sb then put(sb, GREY, true) end
      if extra then put(extra, GREY, true) end
      for i, o in ipairs(out) do if o:find("|cff", 1, true) then out[i] = o .. "|r" end end
      return { text = table.concat(out), plain = plain, w = measure(plain) }
    end
    local function fits(l) return l.w <= width - SLACK end
    local l = line(g.name, sub, g.extra)
    if fits(l) then return { l } end
    if sub then
      local chars = {}
      for c in sub:gmatch("[^\128-\191][\128-\191]*") do chars[#chars + 1] = c end
      for n = #chars - 1, PLACE_KEEP, -1 do
        local cut = table.concat(chars, "", 1, n):gsub("[%s,]+$", "")
        l = line(g.name, cut .. ELLIPSIS, g.extra)
        if fits(l) then return { l } end
      end
      l = line(g.name, nil, g.extra)
      if fits(l) then return { l } end
    end
    if g.extra then
      l = line(g.name)
      if fits(l) then return { l } end
    end
    local part = g.part or ""
    local name = part ~= "" and g.name:sub(-#part) == part and g.name:sub(1, -#part - 1) or g.name
    local cut = UI.Truncate(name, width - SLACK, function(n) return line(n .. part).w end)
    return { line(cut .. part) }
  end

  -- The grouped rows of `rows` cut to the card -> { rows = { key = { lines, w, time, timeTextW, head } }, timeW }. frozen:
  -- the layout on screen when it can't move (combat): its headers and lines are kept, a zone without a header is said in
  -- its row.
  function UI.NextFit(rows, measure, frozen)
    local fit = { rows = {}, timeW = 0 }
    local list = {}
    for _, key in ipairs(UI.STEP_ROWS) do
      local g = rows.grp and rows.grp[key]
      if g and rows.ord and rows.ord[key] and rows[key] == g.full and (not frozen or frozen.rows[key]) then
        local tw = g.time and measure(g.time)
        list[#list + 1] = { key = key, g = g, tw = tw }
        if tw then fit.timeW = max(fit.timeW, math.ceil(tw) + SLACK) end
      end
    end
    local full = UI.ROW_W - UI.BADGE_W - UI.BADGE_GAP
    local zone
    for _, e in ipairs(list) do
      local g, slot = e.g, frozen and (frozen.slots and frozen.slots[e.key] or {})
      local head, sub = nil, g.sub
      if g.zone and (slot and slot.head or not slot and g.zone ~= zone) then
        head = g.zone
      elseif g.zone and g.zone ~= zone then
        sub = sub and (sub .. ", " .. g.zone) or g.zone
      end
      zone = g.zone or zone
      local w = g.time and full - fit.timeW - UI.NEXT_GAP or full
      local r = { w = w, time = g.time, timeTextW = e.tw, lines = fitRow(g, sub, w, measure) }
      if head then
        local hw = measure(head)
        if hw > UI.ROW_W - 40 then head = UI.Truncate(head, UI.ROW_W - 40, measure); hw = measure(head) end
        for _, ride in ipairs(g.ride or {}) do -- #1526: the longest form of the ride there that fits beside the zone
          local rw = measure(head .. DOT .. ride)
          if rw <= UI.ROW_W - 2 * UI.NEXT_GAP then
            head, hw = head .. "|cff" .. GREY .. DOT .. ride .. "|r", rw
            break
          end
        end
        r.head = { text = head, w = hw }
      end
      fit.rows[e.key] = r
    end
    return fit
  end

  -- Where layout L puts a fit's pieces, from the window's top left: a list of { kind = "head" | "rule" | "badge" | "text" |
  -- "time" | "close", key, line, x, y, w, h, text, textW }, top to bottom.
  function UI.NextBoxes(L, fit)
    local out = {}
    local right, lh = UI.ROW_X + UI.ROW_W, UI.NEXT_LINE_H
    local function add(kind, key, x, y, w, h, text, textW, line)
      out[#out + 1] = { kind = kind, key = key, x = x, y = y, w = w, h = h, text = text, textW = textW, line = line }
    end
    for _, key in ipairs(L.order) do
      local r, at, hy = fit.rows[key], L.rows[key], L.heads and L.heads[key]
      if r then
        if r.head and hy then
          local hw = math.ceil(r.head.w) + SLACK
          local x = UI.ROW_X + hw + UI.NEXT_GAP
          add("head", key, UI.ROW_X, hy, hw, lh, r.head.text, r.head.w)
          add("rule", key, x, hy - lh / 2, right - x, 1)
        end
        add("badge", key, at.x, at.y - 1, UI.BADGE_W, UI.BADGE_H)
        for i, l in ipairs(r.lines) do
          add("text", key, at.x + UI.BADGE_W + UI.BADGE_GAP, at.y - (i - 1) * lh, r.w, lh, l.text, l.w, i)
        end
        if r.time then add("time", key, right - fit.timeW, at.y, fit.timeW, lh, r.time, r.timeTextW) end
      end
    end
    if L.close then add("close", nil, UI.ROW_X, L.close, UI.ROW_W, 1) end
    return out
  end

  -- a text's width in the rows' font, kept per text (UI.nextWidths, nil: measured again); a client that can't say: 5.5 px a character, never kept
  local kept, guessed = 0, false
  local function measure(t)
    local widths = UI.nextWidths
    if not widths or kept >= 400 then
      widths, kept = {}, 0
      UI.nextWidths = widths
    end
    local w = widths[t]
    if w then return w end
    local fs = UI.nextRuler
    if not fs then
      fs = UI.frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
      fs:Hide()
      UI.nextRuler = fs
    end
    fs:SetText(t)
    w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth()
    if type(w) == "number" and w > 0 then
      widths[t], kept = w, kept + 1
      return w
    end
    guessed = true
    return select(2, t:gsub("[^\128-\191]", "")) * 5.5
  end

  -- UI.NextFit for the window, made again only when a text it draws or the frozen layout changed
  function UI:NextPlan(rows, frozen)
    self.nextFits = self.nextFits or {}
    local slot, sig = frozen and 2 or 1, { tostring(frozen) }
    for _, key in ipairs(UI.STEP_ROWS) do
      local g = rows.grp and rows.grp[key]
      if g and rows[key] == g.full and rows.ord and rows.ord[key] then
        sig[#sig + 1] = key .. "=" .. g.full .. "\n" .. tostring(g.time) .. "\n" .. tostring(g.sub)
          .. "\n" .. table.concat(g.ride or {}, "\n")
      end
    end
    sig = table.concat(sig, "\n")
    local was = self.nextFits[slot]
    if was and was.sig == sig then return was end
    guessed = false
    local fit = UI.NextFit(rows, measure, frozen)
    fit.sig = not guessed and sig or nil
    self.nextFits[slot] = fit
    return fit
  end

  -- the slots a fit needs from UI.Layout: { key = { head, lines } }; an emptied row on hold (UI.ROW_HOLD) keeps its own
  function UI:NextSlots(fit, rows, shown)
    local slots, was = {}, self.layout and self.layout.slots
    for _, key in ipairs(UI.STEP_ROWS) do
      local r = fit.rows[key]
      if r then slots[key] = { head = r.head ~= nil, lines = #r.lines }
      elseif shown[key] and (rows[key] or "") == "" and was then slots[key] = was[key] end
    end
    return slots
  end

  local function piece(self, kind, key, line)
    local P = self.nextPieces or {}
    self.nextPieces = P
    local id = kind .. (key or "") .. (line or "")
    local o = P[id]
    if o then return o end
    if kind == "rule" or kind == "close" then
      o = self.frame:CreateTexture(nil, "ARTWORK")
      o:SetColorTexture(RULE_COLOR[1], RULE_COLOR[2], RULE_COLOR[3], 1)
    else
      o = self.frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
      o:SetJustifyH(kind == "time" and "RIGHT" or "LEFT")
      o:SetJustifyV("MIDDLE")
      if o.SetWordWrap then o:SetWordWrap(false) end -- (each line is a string of its own)
      if o.SetMaxLines then o:SetMaxLines(1) end
      if kind == "head" then o:SetTextColor(HEAD_COLOR[1], HEAD_COLOR[2], HEAD_COLOR[3])
      elseif kind == "time" then o:SetTextColor(0.6, 0.6, 0.6) end
    end
    P[id] = o
    return o
  end

  -- a grouped row's hover: its whole text (with the way), after the step's own lines when they have a title
  local function hoverOf(self, rows, key)
    self.fit = self.fit or {}
    local g, tip, was = rows.grp[key], rows.tips and rows.tips[key], self.fit[key]
    if was and was.grouped and was.full == g.full and was.tip == tip then return end
    local base = self.fontBase and self.fontBase[key]
    if base and was and was.size and was.size ~= base[2] then self.rows[key]:SetFont(base[1], base[2], base[3] or "") end
    local extra = tip
    if type(tip) == "table" and DR.Tip.TitleOf(tip) then
      extra = {}
      for i, l in ipairs(tip) do extra[i] = l end
      extra[#extra + 1] = strip(g.full)
    end
    self.fit[key] = { grouped = true, full = g.full, tip = tip, extra = extra, how = "short" }
  end

  -- Draw the grouped rows (self.nextFit, UI:PlaceCards'); the badges are UI:PlaceBadges', the other rows UI:FitRow's.
  function UI:DrawNext(rows)
    local L, fit, f = self.layout, self.nextFit, self.frame
    if not (L and fit and f and self.rows) then return end
    for key in pairs(fit.rows) do hoverOf(self, rows, key) end
    if self.nextDrawn == fit and self.nextDrawnL == L then return end
    self.nextDrawn, self.nextDrawnL = fit, L
    for _, o in pairs(self.nextPieces or {}) do o:Hide() end
    for _, b in ipairs(UI.NextBoxes(L, fit)) do
      if b.kind == "text" and b.line == 1 then
        self.rows[b.key]:SetWidth(b.w)
        self.rows[b.key]:SetText(b.text)
      elseif b.kind ~= "badge" then
        local o = piece(self, b.kind, b.key, b.line)
        o:ClearAllPoints()
        o:SetPoint("TOPLEFT", f, "TOPLEFT", b.x, b.y)
        o:SetSize(b.w, b.h)
        if b.text then o:SetText(b.text) end
        o:Show()
      end
    end
    for _, key in ipairs(UI.STEP_ROWS) do -- the hover covers the whole row: the text and the time
      local h, r = self.rowHover and self.rowHover[key], L.rows[key]
      if h and r then
        h:ClearAllPoints()
        if fit.rows[key] then
          h:SetPoint("TOPLEFT", f, "TOPLEFT", r.x, r.y)
          h:SetSize(r.w, r.h)
        else
          h:SetAllPoints(self.rows[key])
        end
      end
    end
  end
end
