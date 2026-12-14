-- PlanPage, part 5/5 (#153): the page itself: the swap buttons, the lines, the refresh, the change signature, login.
local _, DR = ...
local PP = DR.PlanPage
local format, tostring, tonumber, type, pairs, ipairs, pcall = string.format, tostring, tonumber, type, pairs, ipairs, pcall
local floor, max = math.floor, math.max
local zone, stayText = PP._.zone, PP._.stayText
local ROW_H, W = 16, 600
PP.ROW_H = { GameFontNormalLarge = 24, GameFontNormal = 18, GameFontHighlight = 17 } -- (new #116: fixed by kind; else ROW_H)
PP.expanded = {}

-- #121: the stays the zone swap is offered for (K.swap on, an Atlas plan) -> {[i] = true}
function PP.SwapAt(p)
  local Pl, at = DR.Plan, {}
  if Pl and Pl.K.swap and Pl.SwapStays then for _, i in ipairs(Pl.SwapStays(p)) do at[i] = true end end
  return at
end
-- #121: stay i's other zones under it (Plan.SwapLines: the job's figures, "pricing..." until then): rows with swap =
-- true; a zone row leaves room on its right for S2's [Insert] / [Replace] buttons and carries its hover (tip).
function PP.SwapRows(out, p, i)
  local SL = DR.Plan.SwapLines(p, i)
  if not SL then return end
  -- new #182: the swap made here; an offered zone's buttons with K.swapApply on (swapKey, swapWish, swapRep)
  if SL.chosen then out[#out + 1] = { text = "      " .. SL.chosen, swap = true, font = "GameFontHighlightSmall" } end
  local on = DR.Plan.K.swapApply and true or false
  out[#out + 1] = { text = "      " .. SL.head, swap = true, font = "GameFontDisableSmall" }
  for _, r in ipairs(SL.rows) do
    out[#out + 1] = { text = "        " .. r.text, swap = true, zone = r.zone, tip = r.tip, font = "GameFontHighlightSmall",
      swapKey = r.key, swapWish = r.wish, swapRep = r.rep, swapBtn = on and r.key ~= nil and not r.withheld,
      swapMenu = r.zone ~= nil } -- (new #183: right click: favourite, ban, clear)
  end
end
-- new #182: a zone row's [Insert] [Replace], or [Cancel] for your wish: plain buttons (no secure template, so a fight's
-- lockdown leaves them alone), made once a row of the pool and shown on zone rows only.
local function swapButton(b, label, x, w, mode)
  local s = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
  s:SetSize(w, 16)
  s:SetPoint("TOPRIGHT", b, "TOPRIGHT", x, 0)
  s:SetText(label)
  s:SetScript("OnClick", function()
    local p = PP.Record()
    if p and b.swapKey then PP.Swap(p, b.swapKey, b.swapZone, mode) end
    PP.Refresh()
  end)
  return s
end
function PP.SwapButtons(b, l)
  local on = l.swapBtn and true or false
  b.swapKey, b.swapZone = l.swapKey or false, l.zone or false
  if on and not rawget(b, "bIns") then
    b.bIns, b.bRep = swapButton(b, "Insert", -70, 56, "insert"), swapButton(b, "Replace", 0, 64, "replace")
    b.bCan = swapButton(b, "Cancel", 0, 64, nil)
  end
  if not rawget(b, "bIns") then return end
  local w = on and l.swapWish
  local rep = on and not w and l.swapRep and true or false
  b.bIns:ClearAllPoints()
  b.bIns:SetPoint("TOPRIGHT", b, "TOPRIGHT", rep and -70 or 0, 0) -- (no gap where [Replace] is not offered)
  b.bIns:SetShown(on and not w)
  b.bRep:SetShown(rep)
  b.bCan:SetShown(w and true or false)
end
-- #121: the panel asks for the zone swap's prices (its OnShow and 2 s tick only, never PP.Refresh: no guard prices)
function PP.SwapWant()
  local Pl = DR.Plan
  if Pl and Pl.K.swap and Pl.SwapWant then Pl.SwapWant() end
end

-- The page's lines top to bottom: {text, font, stay = i (a stay's header: click opens it), view, tool, pin + map, swap
-- (a zone swap row: zone, tip)}.
function PP.PageLines()
  local out = {}
  PP.sigTo, PP.legAt = nil, nil -- (PP.LoopLines sets them when the current stay is open)
  local p = PP.Record()
  out[#out + 1] = { text = "Plan  -  DingRush v" .. tostring(DR.version), font = "GameFontNormalLarge" }
  if not p then
    out[#out + 1] = { text = "No plan yet: it is made once the route is known.", font = "GameFontDisable" }
    return out
  end
  local age = DR.DataPage and DR.DataPage.CommunityLine and DR.DataPage.CommunityLine() -- #643: in the header's hover
  for _, l in ipairs(PP.PageHead(p)) do
    out[#out + 1] = { text = l, font = out[2] and "GameFontDisableSmall" or "GameFontHighlight", tip = not out[1] and age or nil }
  end
  local check -- #267: cheap checks near the next stays; a bad plan never blanks the page
  if DR.Survey and DR.Survey.Next then
    local ok, res = pcall(DR.Survey.Next, p, 3)
    if ok then check = res end
  end
  if type(check) == "table" and check[1] then
    out[#out + 1] = { text = "Check next", font = "GameFontNormal" }
    for _, l in ipairs(check) do out[#out + 1] = { text = "  " .. l, font = "GameFontHighlightSmall" } end
  end
  local goals = DR.Plan.GatherGoals and DR.Plan.GatherGoals(p) or {} -- (#202: gathering on the curve)
  for _, g in ipairs(DR.Plan.CraftGoals and DR.Plan.CraftGoals(p) or {}) do goals[#goals + 1] = g end -- (#482)
  if #goals > 0 then out[#out + 1] = { text = "Goals", font = "GameFontNormal" } end
  for _, g in ipairs(goals) do out[#out + 1] = { text = "  " .. g.text, tip = g.tip, font = "GameFontHighlightSmall" } end
  for k, l in ipairs(PP.ToolLines(p) or {}) do -- (#116: a tool in a few words, the whole line in its hover)
    out[#out + 1] = { text = l.short or l.text, tool = l.tool, tip = l.tip, font = k == 1 and "GameFontNormal" or "GameFontHighlightSmall" }
  end
  for k, l in ipairs(DR.Plan.OptionLines and DR.Plan.OptionLines(p) or {}) do -- (#260: each option on, its hours to 60)
    out[#out + 1] = { text = l.text, tip = l.tip, font = k == 1 and "GameFontNormal" or "GameFontHighlightSmall" }
  end
  local VIEWS = { plan = "View: Plan (click for the ledger)", ledger = "View: Ledger (click for the splits)", splits = "View: Splits (click for the stays)" }
  out[#out + 1] = { text = VIEWS[PP.view or "plan"] or VIEWS.plan, view = true, font = "GameFontNormal" }
  out[#out + 1] = { text = " " }
  if PP.view == "splits" then
    for _, l in ipairs(PP.SplitLines(p)) do
      out[#out + 1] = { text = l.text, font = (l.stay or l.level) and "GameFontHighlight" or (l.text:find("^%a") and "GameFontNormal" or "GameFontHighlightSmall") }
    end
    return out
  end
  if PP.view == "ledger" then
    out[#out + 1] = { text = "Ledger: each stay's quests by verdict; every number is the plan record's", font = "GameFontDisableSmall" }
    for i = 1, #p.stays do
      if type(p.stays[i]) == "table" then
        for _, l in ipairs(PP.LedgerLines(p, i, PP.expanded[i] ~= false and (i == PP.Cur(p) or PP.expanded[i]))) do
          out[#out + 1] = { text = l.head and l.text or ("   " .. l.text), stay = l.head and i or nil,
            font = l.head and "GameFontNormal" or "GameFontHighlightSmall" }
        end
      end
    end
    return out
  end
  local cur = PP.Cur(p)
  local swapAt = PP.SwapAt(p)
  for i = 1, #p.stays do
    local s = PP.Stay(p, i)
    if s then
      out[#out + 1] = { text = stayText(s), stay = i, font = (i == cur and not p.stays[i].done) and "GameFontNormal" or
        (p.stays[i].done and "GameFontDisable" or "GameFontHighlight") }
      if PP.expanded[i] == nil and i == cur then PP.expanded[i] = true end
      if PP.expanded[i] then
        -- new #116: the actions: the current stay's hub loops, a stay ahead's Atlas actions; without them (no live
        -- line, only the leaving part, a route's plan) its quests in a line and its grinds as suggestions
        local acts, own = {}, nil
        if not p.stays[i].done then
          if i == cur then acts, own = PP.LoopLines(p, i) else acts = PP.OutlineLines(p, i) end
        end
        for _, l in ipairs(acts) do out[#out + 1] = l end
        if #acts == 0 or own == 0 then for _, l in ipairs(PP.StayLines(p, i)) do out[#out + 1] = l end end
        local L = PP.Ledger(p, i)
        out[#out + 1] = { text = "      " .. (L and L.ver and ("Verified: " .. PP.VerText(L.ver)) or PP.NOVER), font = "GameFontHighlightSmall" }
        local need = not p.stays[i].done and DR.Plan.GatherNeedText and DR.Plan.GatherNeedText(p, i) -- (#202)
        if need then out[#out + 1] = { text = "      Its nodes need: " .. need, font = "GameFontHighlightSmall" } end
        local map = p.stays[i].map
        if map and not p.stays[i].done then
          out[#out + 1] = { text = "      Your wish for this zone (" .. PP.PINNOTE .. "; click to set or clear):", font = "GameFontDisableSmall" }
          for _, kind in ipairs(PP.PINS) do
            local cost = PP.Minutes(PP.PinCost(p, map, kind))
            out[#out + 1] = { text = format("        [%s] %s%s", PP.PinOn(p, kind, map) and "x" or " ", PP.PINTEXT[kind],
              "   " .. (cost or PP.NOCOST)), pin = kind, map = map, font = "GameFontHighlightSmall" }
          end
          if swapAt[i] then PP.SwapRows(out, p, i) end
        end
      end
    end
  end
  -- new #182: the maps your replaces left out, for good until you let one back
  local Pl = DR.Plan
  local ex = Pl and Pl.K.swap and Pl.SwapExcl and Pl.SwapExcl(p)
  if ex then
    local names = {}
    for map in pairs(ex) do names[#names + 1] = Pl.ZoneName(map) end
    table.sort(names)
    out[#out + 1] = { text = " " }
    out[#out + 1] = { text = "Left out by your replace: " .. table.concat(names, ", ") .. " (/dr swap clear <zone> lets "
      .. "one back)", font = "GameFontHighlightSmall", swapExcl = true }
  end
  -- new #183: your favourite and banned zones
  local marks = Pl and Pl.K.swap and PP.SwapMarks and PP.SwapMarks(p)
  if marks then
    if not ex then out[#out + 1] = { text = " " } end
    out[#out + 1] = { text = marks, font = "GameFontHighlightSmall", swapMarks = true }
  end
  local pins = PP.Pins(p)
  if #pins > 0 then
    out[#out + 1] = { text = " " }
    out[#out + 1] = { text = "Your wishes (" .. PP.PINNOTE .. "):", font = "GameFontNormal" }
    for _, w in ipairs(pins) do out[#out + 1] = { text = "  " .. PP.PinText(w), font = "GameFontHighlightSmall" } end
  end
  return out
end

function PP.Refresh()
  local f = PP.content
  if not f then return end
  PP.rowsUsed = PP.rowsUsed or {}
  local lines = PP.PageLines()
  local y = -12
  for i, l in ipairs(lines) do
    local b = PP.rowsUsed[i]
    if not b then
      b = CreateFrame("Button", nil, f)
      b.fs = b:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
      b.fs:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
      b.fs:SetJustifyH("LEFT")
      b.fs:SetWordWrap(false) -- new #116: rows have fixed heights: a long line is cut ("..."), never wrapped over the next
      if b.fs.SetMaxLines then b.fs:SetMaxLines(1) end
      b.ic = b:CreateTexture(nil, "ARTWORK") -- new #116: the action's icon
      b.ic:SetSize(14, 14)
      b.rt = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall") -- new #116: its time, on the right
      b.rt:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
      b.rt:SetJustifyH("RIGHT")
      b:SetScript("OnEnter", function(self) -- #121: a zone swap row's hover
        local T = _G.GameTooltip
        if not (self.tip and T) then return end
        T:SetOwner(self, "ANCHOR_RIGHT")
        for line in self.tip:gmatch("[^\n]+") do T:AddLine(line, 1, 1, 1, true) end
        T:Show()
      end)
      b:SetScript("OnLeave", function(self) if self.tip and _G.GameTooltip then _G.GameTooltip:Hide() end end)
      if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
      b:SetScript("OnClick", function(self, button)
        if button == "RightButton" then -- new #183: a zone line's menu; a right click does nothing elsewhere
          if self.swapMenu then PP.SwapMenu(self, self.swapMenu) end
        elseif self.view then PP.view = ({ plan = "ledger", ledger = "splits" })[PP.view or "plan"] or "plan"; PP.Refresh()
        elseif self.pinKind then
          local rec = PP.Record()
          if rec then PP.Pin(rec, self.pinKind, self.pinMap, not PP.PinOn(rec, self.pinKind, self.pinMap)) end
          PP.Refresh()
        elseif self.tool then PP.ToolToggle(self.tool); PP.Refresh()
        elseif self.stay then PP.expanded[self.stay] = not PP.expanded[self.stay]; PP.Refresh() end
      end)
      PP.rowsUsed[i] = b
    end
    b.stay, b.view, b.pinKind, b.pinMap = l.stay or false, l.view or false, l.pin or false, l.map or false
    b.tool, b.tip, b.swapMenu = l.tool or false, l.tip or false, l.swapMenu and l.zone or false
    PP.SwapButtons(b, l)
    local h = PP.ROW_H[l.font] or ROW_H
    local x = 16 + 14 * (tonumber(l.indent) or 0)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
    b:SetSize(W - 16 - x, h)
    if l.font and b.fs.SetFontObject and _G[l.font] then b.fs:SetFontObject(_G[l.font]) end
    b.fs:ClearAllPoints()
    b.fs:SetPoint("TOPLEFT", b, "TOPLEFT", l.icon and 18 or 0, 0)
    b.fs:SetPoint("RIGHT", b, "RIGHT", l.right and -64 or (l.zone and -150) or 0, 0) -- (#121: room for S2's buttons)
    b.fs:SetText(l.text)
    b.iconPath, b.rightText = l.icon or false, l.right or false
    if l.icon then
      b.ic:ClearAllPoints()
      b.ic:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 1)
      b.ic:SetTexture(l.icon)
      b.ic:Show()
    else
      b.ic:Hide()
    end
    b.rt:SetText(l.right or "")
    if l.right then b.rt:Show() else b.rt:Hide() end
    b:Show()
    y = y - h
  end
  for i = #lines + 1, #PP.rowsUsed do PP.rowsUsed[i]:Hide() end
  f:SetHeight(-y + 20)
  PP.sig, PP.dirty = PP.Sig(), false
end

-- #121: the signature's folds: numbers only, no table or string made (a 2 s check while the page is shown). The step
-- types' own codes (the fold needs a number for each).
PP.SIG_TYPE = { ACCEPT = 1, TURNIN = 2, COMPLETE = 3, GRIND = 4, DUNGEON = 5, RUN = 6, FLY = 7, BOAT = 8, HEARTH = 9,
  DEATHWARP = 10, BIND = 11, TRAIN = 12, BUY = 13, MAIL = 14, GETFP = 15, CRAFT = 16, COOK = 17, BUFF = 18, LOGOFF = 19,
  NOTE = 20 }
local SIG_M = 2147483647
PP.SIG_STEPS = 100 -- (the steps folded when the page showed none of the line: the current stay closed)
local function fold(h, v) return (h * 31 + floor(tonumber(v) or 0)) % SIG_M end
-- The line's steps from..to (default the end) as one number: each step's type, quest, map, x, y, seconds and leg, in
-- order, so a step retimed, moved or swapped in place moves it. (About 0.3 us a step: the page folds the steps it
-- showed, PP.sigTo, not a 2,000-step line.)
function PP.LineSum(steps, from, to)
  local h = 0
  if type(steps) ~= "table" then return h end
  local T = PP.SIG_TYPE
  local last = tonumber(to) and math.min(#steps, tonumber(to)) or #steps
  for j = max(1, tonumber(from) or 1), last do
    local st = steps[j]
    if type(st) == "table" then
      h = fold(h, T[st.type] or 21)
      h = fold(h, st.q)
      h = fold(h, st.map)
      h = fold(h, (tonumber(st.x) or 0) * 10)
      h = fold(h, (tonumber(st.y) or 0) * 10)
      h = fold(h, st.sec)
      h = fold(h, st.leg)
      h = fold(h, st.minutes and tonumber(st.minutes) and tonumber(st.minutes) * 10 or 0)
    end
  end
  return h
end
-- The pins as one number: each one's kind, map and whether it was applied.
function PP.PinSum(p)
  local h = 0
  local pins = type(p) == "table" and type(p.pins) == "table" and p.pins or nil
  if not pins then return h end
  local kinds = PP.PINS or {}
  for _, w in ipairs(pins) do
    if type(w) == "table" then
      local k = 0
      for i, kind in ipairs(kinds) do if kind == w.kind then k = i break end end
      h = fold(h, k)
      h = fold(h, w.map)
      h = fold(h, w.applied and 1 or 0)
      h = fold(h, w.note and 1 or 0) -- (new #182: a pin the repair did not apply, and why)
    end
  end
  return h
end

-- #121: the zone swap and the pins' costs as one number: SwapGen (a new order), the results stored (Plan.SwapVer), the
-- switch, the wishes and the swaps applied (S2), and the pins' costs (plan.costs: an order-free sum over its maps).
PP.NONE = {}
function PP.SwapSum(p)
  local Pl = DR.Plan
  local h = fold(0, Pl and Pl.SwapGen)
  h = fold(h, Pl and Pl.SwapVer)
  h = fold(h, Pl and Pl.K.swap and 1 or 0)
  h = fold(h, Pl and Pl.K.swapApply and 1 or 0) -- (new #182: the buttons come and go with it)
  local pr = type(DingRushLog) == "table" and type(DingRushLog.prefs) == "table" and DingRushLog.prefs or PP.NONE
  h = fold(h, pr.t) -- (new #183: a favourite or an avoided zone set in the Settings reorders the lines)
  local sw = type(p) == "table" and type(p.swaps) == "table" and p.swaps or nil
  local n = 0
  if sw and type(sw.wish) == "table" then for _ in pairs(sw.wish) do n = n + 1 end end
  h = fold(h, n)
  for _, e in ipairs(sw and type(sw.hist) == "table" and sw.hist or PP.NONE) do h = fold(h, type(e) == "table" and e.t) end
  local c = type(p) == "table" and type(p.costs) == "table" and p.costs or nil
  if c then
    local sum = 0
    for map, row in pairs(c) do
      if type(row) == "table" then
        local r = fold(0, map)
        for _, kind in ipairs(PP.PINS or PP.NONE) do r = fold(r, (tonumber(row[kind]) or -1e6) + 1e6) end
        sum = (sum + r) % SIG_M
      end
    end
    h = fold(h, sum)
  end
  return h
end

-- #202: the arrive-ready offers before the plan's next stop as one number (Gather.StopReady is memoised)
function PP.ReadySum()
  local G = DR.Gather
  local h = 0
  for _, o in ipairs(G and G.StopReady and G.StopReady() or PP.NONE) do
    local r = type(o.r) == "table" and o.r or PP.NONE
    h = fold(fold(fold(h, r.gap), r.nodes), r.sec)
  end
  return h
end

-- What the page is drawn from, as a string (#116): the rows are rebuilt only when it changes (the plan's stamp and stay,
-- the step and line, the view, the opened stays, the pins, your level). The panel checks it every 2 s while shown;
-- PP.Dirty() makes the next check rebuild.
function PP.Sig()
  local p = PP.Record()
  local log = type(DingRushLog) == "table" and DingRushLog or {}
  local nav = type(log.nav) == "table" and log.nav or {}
  local N = DR.Nav
  local steps = N and type(N.steps) == "table" and N.steps or nil
  local open = {}
  for k, v in pairs(PP.expanded) do if v then open[#open + 1] = tostring(k) end end
  table.sort(open)
  local pins = p and type(p.pins) == "table" and (#p.pins .. ":" .. PP.PinSum(p)) or 0
  local lvl = UnitLevel and tonumber(UnitLevel("player")) or 0
  local xp = UnitXP and tonumber(UnitXP("player")) or 0
  local e = p and type(p.eta) == "table" and p.eta or {}
  return table.concat({ tostring(p), p and tostring(p.made) or "-", p and tostring(p.cur) or "-", tostring(e.sec),
    tostring(nav.step), tostring(steps), steps and #steps or 0,
    PP.LineSum(steps, nav.step, PP.sigTo or ((tonumber(nav.step) or 1) + PP.SIG_STEPS)), DR.Craft and DR.Craft.StepGen and tostring(DR.Craft.StepGen()) or "-",
    tostring(PP.view), table.concat(open, ","), pins, lvl, xp, PP.legAt and (PP.NearNow(PP.legAt) and "near" or "far") or "-",
    PP.SwapSum(p), PP.ReadySum(), DR.Plan.GatherSum and DR.Plan.GatherSum() or 0,
    DR.Plan.CraftSum and DR.Plan.CraftSum() or 0 },
    "|")
end
function PP.Dirty() PP.dirty = true end

-- the panel's 2 s check (its OnUpdate): rebuild when the signature moved or the page was made dirty
function PP.Tick(panel, dt)
  panel.t = (panel.t or 0) + (tonumber(dt) or 0)
  if panel.t < 2 then return false end
  panel.t = 0
  PP.SwapWant()
  if PP.dirty or PP.sig ~= PP.Sig() then PP.Refresh() return true end
  return false
end

function PP.Register()
  if PP.panel then return PP.panel end
  local panel = CreateFrame("Frame", "DingRushPlanPanel")
  panel.name, panel.parent = "Plan", "DingRush"
  panel:Hide()
  -- new #116: a background of its own, else other frames show through the page
  panel.bg = panel:CreateTexture(nil, "BACKGROUND")
  panel.bg:SetAllPoints(panel)
  if panel.bg.SetColorTexture then panel.bg:SetColorTexture(0.04, 0.04, 0.05, 0.94)
  else panel.bg:SetTexture("Interface\\Buttons\\WHITE8X8"); panel.bg:SetVertexColor(0.04, 0.04, 0.05, 0.94) end
  panel.bgColor = { 0.04, 0.04, 0.05, 0.94 }
  local scroll = CreateFrame("ScrollFrame", "DingRushPlanScroll", panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
  scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 4)
  local f = CreateFrame("Frame", nil, scroll)
  f:SetSize(W, 400)
  scroll:SetScrollChild(f)
  PP.content, PP.scroll = f, scroll
  panel:SetScript("OnShow", DR.Safe("plan page show", function() PP.Refresh(); PP.SwapWant() end))
  panel.t = 0
  panel:SetScript("OnUpdate", DR.Safe("plan page update", function(p, dt) PP.Tick(p, dt) end)) -- new #116: every 2 s, on a change
  PP.panel = panel
  local S = DR.Settings
  if S and S.Register then S:Register() end
  if Settings and Settings.RegisterCanvasLayoutSubcategory and S and S.category then
    local ok, cat = pcall(Settings.RegisterCanvasLayoutSubcategory, S.category, panel, "Plan")
    if ok and cat then PP.category = cat end
  elseif InterfaceOptions_AddCategory then
    pcall(InterfaceOptions_AddCategory, panel)
  end
  return panel
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", DR.Safe("plan page login", function()
  PP.Install()
  PP.Register()
end))
