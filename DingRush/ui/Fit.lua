-- UI, part 3/12 (#153): fitting a row (#47), the captions, the hovers, the where row.
local _, DR = ...
local UI = DR.UI
local format, floor, max, min = string.format, math.floor, math.max, math.min
-- #153: the earlier parts' locals (UI._)
local INNER, DOT, EM, EN, fmtK, refusedKey = UI._.INNER, UI._.DOT, UI._.EM, UI._.EN, UI._.fmtK, UI._.refusedKey
-- Fitting a row (#47; the grouped step rows are UI.NextFit's). It never wraps or resizes: the first form that fits its
-- width at the row's font size; else the shortest form at a smaller size, a point at a time down to the
-- row's floor; else that form cut with an ellipsis. The full text goes in the row's tooltip.
local ELLIPSIS = "\226\128\166"
local FIT_FLOOR = { what = 12, title = 12 } -- the objective 14 to 12, the title 15 to 12 (#142); the others 2 points down, never under 9

-- #177: a table's values as one string (its own values and one level of tables in it), to skip a repaint when
-- nothing it draws from changed: each texture and font string call is a call into the game.
function UI.Sig(t)
  if type(t) ~= "table" then return tostring(t) end
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = tostring(k) end
  table.sort(keys)
  local out = {}
  for i, k in ipairs(keys) do
    local v = t[k]
    if v == nil then v = t[tonumber(k)] end
    if type(v) == "table" then
      local sub = {}
      for kk, vv in pairs(v) do sub[#sub + 1] = tostring(kk) .. "=" .. tostring(vv) end
      table.sort(sub)
      v = "{" .. table.concat(sub, ",") .. "}"
    end
    out[i] = k .. "=" .. tostring(v)
  end
  return table.concat(out, ";")
end

-- A UI string as tokens { text, visible }: colour codes and |r are invisible; a texture or a
-- link is one visible token, so a cut never splits it.
local function uiTokens(s)
  local out, i, n = {}, 1, #s
  while i <= n do
    local c = s:sub(i, i)
    if c == "|" and i < n then
      local nx = s:sub(i + 1, i + 1)
      if nx == "c" then out[#out + 1] = { s:sub(i, i + 9), false }; i = i + 10
      elseif nx == "r" then out[#out + 1] = { "|r", false }; i = i + 2
      elseif nx == "T" or nx == "A" or nx == "H" then
        local close = nx == "H" and "|h" or ("|" .. nx:lower())
        local e = s:find(close, i + 2, true)
        if e and nx == "H" then e = s:find("|h", e + 2, true) end -- |H...|h[text]|h
        local j = e and e + 1 or n
        out[#out + 1] = { s:sub(i, j), true }; i = j + 1
      else out[#out + 1] = { s:sub(i, i + 1), true }; i = i + 2 end
    else
      local b = s:byte(i)
      local len = b >= 240 and 4 or b >= 224 and 3 or b >= 192 and 2 or 1
      out[#out + 1] = { s:sub(i, i + len - 1), true }; i = i + len
    end
  end
  return out
end

local function visLen(s)
  local n = 0
  for _, t in ipairs(uiTokens(tostring(s or ""))) do if t[2] then n = n + 1 end end
  return n
end

-- text cut to the most characters that, with the ellipsis, fit width px by measure(text).
function UI.Truncate(text, width, measure)
  local toks = uiTokens(tostring(text or ""))
  local vis = {}
  for k, t in ipairs(toks) do if t[2] then vis[#vis + 1] = k end end
  local function cut(nv)
    local last = nv > 0 and vis[nv] or 0
    local parts, open = {}, false
    for k = 1, last do
      local t = toks[k][1]
      parts[#parts + 1] = t
      if t:sub(1, 2) == "|c" then open = true elseif t == "|r" then open = false end
    end
    local s = table.concat(parts):gsub("%s+$", "")
    while s:sub(-2) == "\194\183" or s:sub(-1) == "," or s:sub(-1) == "-" do
      s = s:gsub("\194\183$", ""):gsub("[,%-]$", ""):gsub("%s+$", "")
    end
    return s .. ELLIPSIS .. (open and "|r" or "")
  end
  local lo, hi = 0, #vis
  while lo < hi do
    local mid = floor((lo + hi + 1) / 2)
    local w = measure(cut(mid))
    if type(w) ~= "number" or w <= width then lo = mid else hi = mid - 1 end
  end
  return cut(lo)
end

-- The forms to try: the producer's (full first, each shorter than the one before); a row whose
-- producer gave none also tries dropping its trailing " · ..." parts.
function UI.FitForms(forms)
  local out, lastLen = {}, nil
  for _, f in ipairs(forms or {}) do
    if type(f) == "string" then
      local n = visLen(f)
      if not lastLen or n < lastLen then out[#out + 1], lastLen = f, n end
    end
  end
  if #out == 1 and #forms == 1 then
    local cur = out[1]
    while true do
      local a, last = 0, nil
      repeat
        a = cur:find(DOT, a + 1, true)
        if a then last = a end
      until not a
      if not last or last <= 1 then break end
      cur = cur:sub(1, last - 1)
      if cur:find("|c", 1, true) and not cur:find("|r", 1, true) then cur = cur .. "|r" end
      out[#out + 1] = cur
    end
  end
  if #out == 0 then out[1] = "" end
  return out
end

-- forms: full text first, then shorter ones. size: the row's font size (nil: can't change it),
-- minSize its floor; measure(text, size) -> px (nil: can't measure, so the full form stays).
-- Returns text, size, how ("full", "short", "small" or "cut").
function UI.FitText(forms, width, size, minSize, measure)
  local w = measure(forms[1], size)
  if type(w) ~= "number" or w <= width then return forms[1], size, "full" end
  for k = 2, #forms do
    w = measure(forms[k], size)
    if type(w) == "number" and w <= width then return forms[k], size, "short" end
  end
  local last = forms[#forms]
  if size and minSize then
    for sz = size - 1, minSize, -1 do
      w = measure(last, sz)
      if type(w) == "number" and w <= width then return last, sz, "small" end
    end
  end
  local sz = (size and minSize) and minSize or size
  return UI.Truncate(last, width, function(t) return measure(t, sz) end), sz, "cut"
end

-- Put a row's text on screen, fitted to its box (the box keeps its size). extra: more lines for
-- the row's tooltip (the objective's drop rate, kills left and P80).
function UI:FitRow(key, forms, extra)
  local fs = self.rows and self.rows[key]
  if not fs then return nil end
  local width = (self.rowW and self.rowW[key]) or INNER
  self.fit, self.fontBase = self.fit or {}, self.fontBase or {}
  local prev = self.fit[key]
  -- #177: the same forms at the same width as last time: nothing to fit again (FitForms cuts every form into
  -- tokens, a table per character, and this ran for every row every second)
  if prev and prev.width == width and type(prev.raw) == "table" and type(forms) == "table" and #prev.raw == #forms then
    local same = true
    for i, f in ipairs(forms) do if prev.raw[i] ~= f then same = false break end end
    if same then prev.extra = extra; return prev end
  end
  local all = UI.FitForms(forms)
  local ck = table.concat(all, "\n") .. "\n" .. width
  local raw = {}
  for i, f in ipairs(type(forms) == "table" and forms or {}) do raw[i] = f end
  if prev and prev.ck == ck then prev.extra, prev.raw, prev.width = extra, raw, width; return prev end
  local base = self.fontBase[key]
  if base == nil then
    local path, size, flags
    if fs.GetFont then path, size, flags = fs:GetFont() end
    base = (type(path) == "string" and type(size) == "number" and size > 0) and { path, floor(size + 0.5), flags } or false
    self.fontBase[key] = base
  end
  local size = base and base[2] or nil
  local minSize = size and max(9, min(size, FIT_FLOOR[key] or (size - 2))) or nil
  local cur = self.fit[key] and self.fit[key].size or size
  local function measure(t, sz)
    if base and sz and sz ~= cur then fs:SetFont(base[1], sz, base[3] or ""); cur = sz end
    fs:SetText(t)
    if t == "" then return 0 end
    local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth()
    return type(w) == "number" and w or nil
  end
  local text, sz, how = UI.FitText(all, width, size, minSize, measure)
  if base and sz and sz ~= cur then fs:SetFont(base[1], sz, base[3] or "") end
  fs:SetText(text)
  local r = { ck = ck, full = all[1], shown = text, size = sz, how = how, extra = extra, raw = raw, width = width }
  self.fit[key] = r
  return r
end

-- Hover over a row: its full text when the row shows less (shorter, smaller or cut) and its
-- extra lines; otherwise the window's own hover (quests held for later).
function UI:ShowRowTooltip(key)
  local fit = self.fit and self.fit[key]
  local extra = fit and type(fit.extra) == "table" and fit.extra or {}
  if key == "title" and self.last and self.last.titleQ then -- #52: what a click on the title does
    local more = {}
    for _, l in ipairs(extra) do more[#more + 1] = l end
    more[#more + 1] = "|cff8cbfffClick: open the quest in your quest log|r"
    extra = more
  end
  if not (fit and fit.full ~= "" and (fit.how ~= "full" or #extra > 0)) then
    self:ShowDeferredTooltip()
    return false
  end
  if not (GameTooltip and self.frame) then return false end
  GameTooltip:SetOwner(self.frame, "ANCHOR_TOP")
  -- #82: the list's own short title when it has one; else the row's full text, wrapped (that text is
  -- the point of hovering a cut row), colour codes stripped, in the plain header font
  local title = DR.Tip.TitleOf(extra)
  local own = title ~= nil
  title = title or fit.full
  if key == "tip" and self.tipKind == "drop" then title = title:gsub(" %- click$", "") end -- #74
  DR.Tip.Title(GameTooltip, title, not own)
  DR.Tip.Lines(GameTooltip, extra)
  GameTooltip:Show()
  self.rowTip = true
  return true
end

-- #175: the quests tile's caption: what its rows left out (else the window's own hover)
function UI:ShowCaptionTooltip()
  local lines = self.last and self.last.nextCaption and self.last.tips and self.last.tips.nextCaption
  if not (lines and GameTooltip and self.frame) then
    self:ShowDeferredTooltip()
    return false
  end
  GameTooltip:SetOwner(self.frame, "ANCHOR_TOP")
  DR.Tip.Title(GameTooltip, DR.Tip.TitleOf(lines) or "Dungeon actions")
  DR.Tip.Lines(GameTooltip, lines)
  GameTooltip:Show()
  self.rowTip = true
  return true
end

function UI:ShowHeadTooltip()
  local lines = self.last and self.last.tips and self.last.tips.head
  if not (lines and GameTooltip and self.frame) then
    self:ShowDeferredTooltip()
    return false
  end
  GameTooltip:SetOwner(self.frame, "ANCHOR_TOP")
  DR.Tip.Title(GameTooltip, DR.Tip.TitleOf(lines) or "Route")
  DR.Tip.Lines(GameTooltip, lines)
  GameTooltip:Show()
  self.rowTip = true
  return true
end

-- #129: the road ahead as the live router sees it (Replan:Outlook: time to the next level, the next 5 and 10 levels,
-- dungeons, trainer levels, milestones) plus what only the planner's outline `p` knows: quests picked up for later,
-- dungeon pickups, a trainer visit's gold and place, profession ranks, a milestone's gold. nil without an outlook.
function UI.LiveOutline(p)
  local RP = DR.Replan
  if not (RP and RP.Outlook) then return nil end
  local ok, o = pcall(RP.Outlook, RP)
  if not ok then DR:Error("ui outlook", o) return nil end
  if type(o) ~= "table" then return nil end
  p = type(p) == "table" and p or {}
  local function by(list, key)
    local t = {}
    for _, e in ipairs(type(list) == "table" and list or {}) do
      if e[key] ~= nil then t[e[key]] = e end
    end
    return t
  end
  local out = { live = true, toNext = o.toNext, level = o.level, h1 = o.h1, h2 = o.h2, profs = p.profs, stops = o.stops }
  if type(p.h1) == "table" and type(p.h1.later) == "table" and type(o.h1) == "table" then
    out.h1 = { to = o.h1.to, hours = o.h1.hours, zones = o.h1.zones, later = p.h1.later }
  end
  local pd, pt, pm = by(p.dungeons, "name"), by(p.trainer, "level"), by(p.milestones, "level")
  out.dungeons, out.trainer, out.milestones = {}, {}, {}
  for _, d in ipairs(o.dungeons or {}) do
    local e = pd[d.name]
    out.dungeons[#out.dungeons + 1] = { name = d.name, lo = d.lo, hi = d.hi, best = d.best, pickups = e and e.pickups or nil }
  end
  for _, v in ipairs(o.trainer or {}) do
    local e = pt[v.level]
    out.trainer[#out.trainer + 1] = { level = v.level, rows = v.rows, gold = e and e.gold or nil,
      saves = e and e.saves or nil, where = e and e.where or nil }
  end
  for _, m in ipairs(o.milestones or {}) do
    local e = pm[m.level]
    out.milestones[#out.milestones + 1] = { level = m.level, eta = m.eta, gold = e and e.gold or nil,
      what = (e and type(e.what) == "table" and #e.what > 0) and e.what or m.what }
  end
  return out
end

-- #91: the road ahead (next 5 and 10 levels, dungeons and their pickups, trainer visits, milestones) as DR.Tip lines.
-- #129: from the live router (UI.LiveOutline); the planner's route.outline (tools/horizon.py) is the warm start until
-- the live router has read the quest index. nil when neither has one.
function UI.OutlineLines(r)
  local o = type(r) == "table" and type(r.outline) == "table" and r.outline or nil
  o = UI.LiveOutline(o) or o
  if not o then return nil end
  local lines = { { title = "The road ahead" } }
  if o.live and tonumber(o.toNext) and tonumber(o.level) then
    lines[#lines + 1] = { format("Level %d on this route", o.level + 1), "~" .. DR.Nav.FmtTime(o.toNext) }
  end
  local function lv(v) return floor(tonumber(v) or 0) end
  local function hrs(h) h = tonumber(h); return h and DR.Nav.FmtTime(h * 3600) or "?" end
  local function money(c) return (tonumber(c) or 0) > 0 and DR.Nav.FmtMoney(c) or nil end
  local function zones(list, head)
    if type(list) ~= "table" or #list == 0 then return end
    lines[#lines + 1] = { head = head }
    for _, z in ipairs(list) do
      local a, b = lv(z.from), lv(z.to)
      lines[#lines + 1] = { tostring(z.zone or "?"), a == b and format("level %d", a) or format("levels %d-%d", a, b) }
    end
  end
  local h1, h2 = type(o.h1) == "table" and o.h1 or {}, type(o.h2) == "table" and o.h2 or {}
  zones(h1.zones, format("Next 5 levels: to %d, ~%s", lv(h1.to), hrs(h1.hours)))
  if type(h1.later) == "table" and #h1.later > 0 then
    local names = {}
    for k, e in ipairs(h1.later) do
      if k > 4 then break end
      names[#names + 1] = e.q and UI.QuestLabel(DR.Nav, e.q, e.name) or tostring(e.name) -- #143: "[26] Name"
    end
    lines[#lines + 1] = { note = "Picked up for later: " .. table.concat(names, ", "), color = DR.Tip.NOTE }
  end
  zones(h2.zones, format("Next 10 levels: to %d, ~%s", lv(h2.to), hrs(h2.hours)))
  if type(o.dungeons) == "table" and #o.dungeons > 0 then
    lines[#lines + 1] = { head = "Dungeons" }
    for k, d in ipairs(o.dungeons) do
      if k > 5 then break end
      lines[#lines + 1] = { tostring(d.name), format("levels %d-%d, best at %d", lv(d.lo), lv(d.hi), lv(d.best)) }
      for j, p in ipairs(type(d.pickups) == "table" and d.pickups or {}) do
        if j > 2 then break end
        lines[#lines + 1] = { note = format("  pick up %s: %s, %s (level %d)", p.q and UI.QuestLabel(DR.Nav, p.q, p.name) or tostring(p.name), tostring(p.npc or "?"),
          tostring(p.zone or "?"), lv(p.req)), color = DR.Tip.NOTE }
      end
    end
  end
  local tv, pv = type(o.trainer) == "table" and o.trainer or {}, type(o.profs) == "table" and o.profs or {}
  if #tv > 0 or #pv > 0 then
    lines[#lines + 1] = { head = "Trainer visits" }
    for _, v in ipairs(tv) do
      local bits = {}
      if v.where then bits[#bits + 1] = tostring(v.where) end
      if tonumber(v.rows) and not v.gold then bits[#bits + 1] = format("%d new", v.rows) end
      if money(v.gold) then bits[#bits + 1] = money(v.gold) end
      if (tonumber(v.saves) or 0) >= 1 then bits[#bits + 1] = format("saves ~%dm", floor(v.saves + 0.5)) end
      lines[#lines + 1] = { format("Level %d: class trainer", lv(v.level)), table.concat(bits, ", ") }
    end
    for _, p in ipairs(pv) do
      lines[#lines + 1] = { format("%s %s", tostring(p.prof), tostring(p.rank)),
        p.with and format("level %d, with the level %d visit", lv(p.level), lv(p.with)) or format("level %d", lv(p.level)) }
    end
  end
  -- #129: the stops the live route makes besides its quests, now and next, in plain words
  if type(o.stops) == "table" and #o.stops > 0 then
    lines[#lines + 1] = { head = "Stops on this route" }
    for k, st in ipairs(o.stops) do
      lines[#lines + 1] = { tostring(st.text), st.now and "now" or (k == 1 and "next" or "later") }
    end
  end
  if type(o.milestones) == "table" and #o.milestones > 0 then
    lines[#lines + 1] = { head = "Milestones" }
    for _, m in ipairs(o.milestones) do
      local what = type(m.what) == "table" and #m.what > 0 and table.concat(m.what, ", ") or nil
      local bits = {}
      if money(m.gold) then bits[#bits + 1] = money(m.gold) end
      bits[#bits + 1] = "~" .. hrs(m.eta)
      lines[#lines + 1] = { format("Level %d%s", lv(m.level), what and (": " .. what) or ""), table.concat(bits, ", ") }
    end
  end
  if o.live then
    lines[#lines + 1] = { note = "Worked out in the game from your level, pace and quests; it follows you as you play.",
      color = DR.Tip.NOTE }
  end
  return lines
end

function UI:HideRowTooltip()
  if (self.rowTip or self.deferTip) and GameTooltip then GameTooltip:Hide() end
  self.rowTip, self.deferTip = false, false
  self:UpdateControls()
end

-- Hover over the XP/h bar: the numbers in full, and what "~" means.
function UI:ShowBarTooltip(owner)
  local b = self.barValues
  if not (GameTooltip and b) then return end
  GameTooltip:SetOwner(owner or self.frame, "ANCHOR_BOTTOM")
  if b.planning then -- #102: the bar is the plan's progress right now
    DR.Tip.Title(GameTooltip, "Planning the route")
    DR.Tip.Note(GameTooltip, "From your level, your quest log, the quests you've done and where you stand.")
    GameTooltip:Show()
    return
  end
  for _, l in ipairs(UI.BarTipLines(self.xpValues, b)) do
    if type(l) == "table" and l.title then DR.Tip.Title(GameTooltip, l.title)
    elseif type(l) == "table" and l.head then DR.Tip.Head(GameTooltip, l.head)
    elseif type(l) == "table" and l.gap then DR.Tip.Gap(GameTooltip)
    elseif type(l) == "table" and l.note then DR.Tip.Note(GameTooltip, l.note, l.color)
    elseif type(l) == "table" then DR.Tip.Row(GameTooltip, l[1], l[2], l.color) end
  end
  GameTooltip:Show()
end

-- #1246: a plan bar's hover: the plan, its time spent (played) and left, each milestone with its time. Pure.
function UI.PlanTipLines(v)
  local PT = DR.PlanCode and DR.PlanCode.Time
  local fmt = PT and PT.Fmt or tostring
  local out = { { title = format("Plan: %s", tostring(v.name or "plan")) } }
  out[#out + 1] = { "Spent (played time)", fmt(v.spent) }
  out[#out + 1] = { "Left (estimated)", "~" .. fmt(v.left) }
  if type(v.ms) == "table" and #v.ms > 0 then
    out[#out + 1] = { gap = true }
    out[#out + 1] = { head = "Milestones" }
    for _, m in ipairs(v.ms) do
      local when = m.done and ("done at " .. fmt(m.sec)) or ("~" .. fmt(m.sec) .. ", in ~" .. fmt(math.max(0, m.sec - (v.spent or 0))))
      out[#out + 1] = { m.name, when, color = m.done and { 1, 0.82, 0.25 } or { 0.82, 0.82, 0.82 } }
    end
  end
  out[#out + 1] = { note = "The fill is the plan's time done: played time spent over spent plus the time left.",
    color = DR.Tip and DR.Tip.NOTE }
  return out
end

-- #143: the XP card's hover: the level bar's numbers (rested: the lighter part), then the pace gauge with
-- what each marker is. xv: UI.XPBarValues, b: UI.BarValues. A list of lines, pure.
function UI.BarTipLines(xv, b)
  local out = {}
  xv = type(xv) == "table" and xv or nil
  b = type(b) == "table" and b or {}
  if xv and xv.plan then return UI.PlanTipLines(xv) end
  if xv and xv.max and xv.max > 0 then
    out[#out + 1] = { title = format("Experience: %s / %s (%d%%)", UI.Commas(xv.cur), UI.Commas(xv.max), xv.pct) }
    out[#out + 1] = { "To the next level", UI.Commas(max(0, xv.max - xv.cur)) .. " XP" }
    if xv.rested > 0 then
      out[#out + 1] = { "Rested (the lighter part)", format("%s XP (%d%%)", UI.Commas(xv.rested), floor(xv.rested / xv.max * 100 + 0.5)),
        color = { 0.62, 0.78, 1 } }
    end
    out[#out + 1] = { gap = true }
    if b.drift ~= nil then
      local long = UI.DriftWords(b.drift)
      local rgb = UI.DRIFT_RGB[b.tone]
      out[#out + 1] = { "Against the plan", long, color = rgb }
      out[#out + 1] = { note = "The fill is the plan's drift in time: green on the plan or ahead, yellow up to 10 min behind, red past that.",
        color = DR.Tip and DR.Tip.NOTE }
      out[#out + 1] = { gap = true }
    end
    out[#out + 1] = { head = "XP per hour (a readout)" }
  else
    out[#out + 1] = { title = "XP per hour" }
  end
  local function row(name, v, col, note)
    out[#out + 1] = { name, (v and (fmtK(v) .. "/h") or EM) .. (note or ""), color = col }
  end
  row("You (last 30 active min)", b.you, { 1, 1, 1 }, (not b.you) and " (after 5 min)" or nil)
  if b.plan then
    row("Plan, gold marker", b.plan, { 1, 0.82, 0.25 }, (b.p10 and b.p90) and format(" (%s%s%s)", fmtK(b.p10), EN, fmtK(b.p90)) or nil)
  end
  if b.median then row("Median of your sessions, silver marker", b.median, { 0.82, 0.82, 0.82 }) end
  if b.best then row("Best 30 minutes, blue tick", b.best, { 0.38, 0.82, 1 }, b.bestOff and " (off the scale)" or nil) end
  if b.p10 and b.p90 then out[#out + 1] = { note = "The gold strip: the plan's likely range (P10 to P90).", color = DR.Tip and DR.Tip.NOTE } end
  if b.uncalibrated then
    out[#out + 1] = { gap = true }
    out[#out + 1] = { note = "~ uncalibrated: the backtest needs five of your sessions of 20+ minutes; treat the plan as a rough guide." }
  end
  return out
end

-- The router's view of the current step and its recent decisions. Every call is guarded: the UI
-- renders the same with DR.Router absent, a version 1 route, or a version 2 one.
local function routerCall(name, ...)
  local R = DR.RouterOn and DR.RouterOn()
  -- #129: the leave rule and contested camps run on a route planned in the game too (Router:On)
  if not R and (name == "LeaveOffer" or name == "Advice") then
    local RR = DR.Router
    local okOn, on = pcall(function() return RR and RR.On and RR:On() end)
    R = (okOn and on) and RR or nil
  end
  local f = R and R[name]
  if type(f) ~= "function" then return nil end
  local ok, a = pcall(f, R, ...)
  if ok then return a end
  DR:Error("router " .. name, a) -- saved and shown once; the window carries on without it
  return nil
end

-- "28-29 · packed · back at 28" for the step, from Router:StepRisk; "" when nothing to say.
function UI.RiskChip(Nav, s)
  if not s then return "" end
  local k = routerCall("StepRisk", s)
  if type(k) ~= "table" then return "" end
  local my = Nav.MyLevel and Nav.MyLevel()
  local gate = tonumber(k.gate)
  local held = gate and my and my < gate
  local col = held and "ff6050" or (k.packed or (tonumber(k.risk) or 0) >= 0.2) and "ff9040" or "a0a0a0"
  -- the router words it itself ("28-29 · packed · contested · back at 28")
  if type(k.why) == "string" and k.why ~= "" then return "|cff" .. col .. k.why .. "|r" end
  local parts = {}
  local a = routerCall("Area", s)
  local lvl = type(a) == "table" and type(a.lvl) == "table" and a.lvl
  if lvl and lvl[1] then
    parts[#parts + 1] = (lvl[2] and lvl[2] ~= lvl[1]) and format("%d-%d", lvl[1], lvl[2]) or tostring(lvl[1])
  end
  if k.packed then parts[#parts + 1] = "packed" end
  if held then parts[#parts + 1] = "back at " .. gate
  elseif tonumber(k.risk) and k.risk >= 0.2 then parts[#parts + 1] = format("risky (%d%%)", floor(k.risk * 100 + 0.5)) end
  if #parts == 0 then return "" end
  return "|cff" .. col .. table.concat(parts, DOT) .. "|r"
end

-- Recent router decisions as plain text, newest first: { {t, kind, text} } (Router:Why(n)).
function UI.RouterWhy(n)
  local list = routerCall("Why", n or 5)
  return type(list) == "table" and list or {}
end

-- Age in seconds of a decision time that may be GetTime() or epoch based.
local function ageOf(t)
  t = tonumber(t)
  if not t then return math.huge end
  if t > 1e8 then return (time and time() or t) - t end
  return GetTime() - t
end

-- Router lines for the tip row: Router:Advice() when it has one (leave rule, contested, gate
-- guard: strings or {text, kind}), then decisions from the last 2 minutes.
function UI.RouterTips()
  local advice, decisions = {}, {}
  local keys = {}
  UI.routerKeys = keys
  local leave = routerCall("LeaveOffer") -- the leave rule, a line of text
  local okS, cs = pcall(function() return DR.Nav and DR.Nav.Current and DR.Nav:Current() end)
  cs = okS and type(cs) == "table" and cs or nil
  if type(leave) == "string" and leave ~= "" and not refusedKey("leave:" .. tostring(cs and cs.q)) then
    advice[#advice + 1] = leave
    keys[#advice] = "leave:" .. tostring(cs and cs.q)
  end
  local adv = routerCall("Advice")
  if type(adv) == "string" then adv = { adv } end
  for _, a in ipairs(type(adv) == "table" and adv or {}) do
    local text = type(a) == "table" and a.text or a
    local akey = tostring(type(a) == "table" and a.kind or "router") .. ":" .. tostring(cs and cs.area)
    if type(text) == "string" and text ~= "" and not refusedKey(akey) then
      advice[#advice + 1] = text
      keys[#advice] = akey
    end
  end
  for _, d in ipairs(UI.RouterWhy(3)) do
    if type(d) == "table" and type(d.text) == "string" and ageOf(d.t) <= UI.CoreK.ADVICE_FRESH then decisions[#decisions + 1] = d.text end
  end
  return advice, decisions
end

-- Quests held for later (version 2): the route's deferred list and the navigator's live
-- defers (nav.defer[q] = { untilLevel, why }). { {q, name, level, why} }, lowest level first.
function UI.Deferred(Nav)
  local seen, out = {}, {}
  local function add(q, level, why)
    q = tonumber(q)
    if not q or seen[q] then return end
    if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(q) then return end
    seen[q] = true
    out[#out + 1] = { q = q, name = Nav.QuestName and Nav.QuestName(q) or ("quest " .. q), level = tonumber(level), why = why }
  end
  local n = DingRushLog and DingRushLog.nav
  for q, d in pairs(type(n) == "table" and type(n.defer) == "table" and n.defer or {}) do
    if type(d) == "table" then add(q, d.untilLevel or d.level or d.gate, d.why) else add(q, nil, nil) end
  end
  local r = Nav.route
  for _, d in ipairs(type(r) == "table" and type(r.deferred) == "table" and r.deferred or {}) do
    if type(d) == "table" then add(d.q, d.gate, d.why) end
  end
  table.sort(out, function(a, b) return (a.level or 99) < (b.level or 99) end)
  return out
end

-- Mouse-over tooltip on the step window: what is held for later and why (no step numbers).
function UI:ShowDeferredTooltip()
  if not (GameTooltip and self.frame and DR.Nav) then return end
  local list = UI.Deferred(DR.Nav)
  if #list == 0 then return end
  GameTooltip:SetOwner(self.frame, "ANCHOR_BOTTOM")
  DR.Tip.Title(GameTooltip, "Held for later")
  for k, d in ipairs(list) do
    if k > 8 then DR.Tip.Note(GameTooltip, format("and %d more", #list - 8), DR.Tip.GREY) break end
    DR.Tip.Row(GameTooltip, d.name, d.level and ("level " .. d.level) or "-", { 1, 0.82, 0.25 })
    if d.why and d.why ~= "" then DR.Tip.Note(GameTooltip, "  " .. tostring(d.why), { 0.75, 0.75, 0.75 }) end
  end
  GameTooltip:Show()
  self.deferTip = true
end

local function colorAll(list, color)
  if type(list) ~= "table" then return nil end
  local out = {}
  for _, t in ipairs(list) do out[#out + 1] = "|c" .. color .. tostring(t) .. "|r" end
  return out
end

-- Shorter forms of known long tips (#47), longest first.
local PROF_VERB = { Fishing = "just fish", Mining = "just mine", Herbalism = "just pick herbs", Skinning = "just skin",
  Cooking = "just cook", ["First Aid"] = "just make bandages" }
function UI.ShortTip(text)
  text = tostring(text or "")
  local out = {}
  -- "Fishing 101/150: no training needed for the goal 150, just skill up"
  local prof, nums = text:match("^(.-) (%d+/%d+): no training needed for the goal %d+, just skill up$")
  if prof then out[#out + 1] = format("%s %s: %s, no trainer needed", prof, nums, PROF_VERB[prof] or "just craft") end
  -- "Cooking 51/75 (goal 150): Journeyman at skill 50 and level 10"
  local p2, n2, rest = text:match("^(.-) (%d+/%d+) %(goal %d+%): (.+)$")
  if p2 then
    out[#out + 1] = format("%s %s: %s", p2, n2, (rest:gsub(" at skill (%d+) and level (%d+)", " at %1, level %2")))
  end
  -- other prose: without the asides in brackets
  local np = text:gsub("%s*%b()", "")
  if np ~= text and np ~= "" then out[#out + 1] = np end
  return out
end

-- The where row without the target's zone ("Westbrook Garrison · 1.4 km S · ~3m"), then also
-- without the walking time.
function UI.ShortWhere(text)
  text = tostring(text or "")
  local out = {}
  local a = text:find(DOT, 1, true)
  local first, rest = a and text:sub(1, a - 1) or text, a and text:sub(a) or ""
  -- new #132: the place is "Sub, Zone" or "Zone" (no x, y): the shorter form drops the subzone
  local zone = first:match("^[^,|]+, ([^,|]+)$")
  local cur = text
  if zone then cur = zone .. rest; out[#out + 1] = cur end
  local noTime = cur:gsub(DOT .. "~[%dhms<]+$", "")
  if noTime ~= cur then out[#out + 1] = noTime end
  return out
end

-- #126: the hint row under the where row: where exactly the target stands (Hints.lua), in a soft
-- gold; its shorter forms and the source on hover. Empty for a step with no hint (#317: the quest's objectives have
-- their own rows under it).
local HINT_COLOR = "ffe0cc90"
UI.HINT_LABEL = "|cffb070ffHint:|r "
-- step: the route's step when s is a quest inside its run. A plan step's own hint (#1224) stays until the step is done,
-- on the ride to it too; where the target stands is then in the hover.
function UI.HintRow(rows, Nav, s, errand, step)
  local H = DR.Hints
  local ok, h = false, nil
  if H and H.Line then ok, h = pcall(H.Line, H, Nav, s, errand) end
  if H and H.Line and not ok then DR:Error("ui hint", h) end
  local known = ok and type(h) == "table" and type(h.text) == "string" and h.text ~= ""
  local own = (not errand or errand.kind == "ride") and (s and s.hint or step and step.hint)
  if type(own) == "string" and own ~= "" then
    rows.hint = UI.HINT_LABEL .. "|c" .. HINT_COLOR .. own .. "|r"
    rows.short.hint = { rows.hint }
    rows.tips.hint = { { title = "Your plan" }, own, known and h.text or nil }
    rows.hintKind = "plan"
    return
  end
  if not known then return end
  -- #143: "Hint:" in purple, then the hint in its soft gold (its shorter forms too)
  rows.hint = UI.HINT_LABEL .. "|c" .. HINT_COLOR .. h.text .. "|r"
  local short = colorAll(h.short or {}, HINT_COLOR)
  for k, t in ipairs(short) do short[k] = UI.HINT_LABEL .. t end
  rows.short.hint = short
  rows.tips.hint = h.tips
  rows.hintKind = h.kind
end

-- A route tip the professions tile already says ("Fishing 101/150: no training needed ..."):
-- dropped while the tile shows that profession. names: profession names (default: yours).
function UI.ProfTileSays(tip, names)
  local prof = tostring(tip or ""):match("^(.-) %d+/%d+: no training needed")
  if not prof then return false end
  if names == nil then
    local t = UI.profTile
    if not (t and t.IsShown and t:IsShown()) then return false end
    names = UI.profNames -- the rows on screen (#52: smart mode shows only some)
    if type(names) ~= "table" then
      local ok, profs = pcall(UI.ReadProfessions)
      names = {}
      for _, p in ipairs(ok and type(profs) == "table" and profs or {}) do names[#names + 1] = p.name end
    end
  end
  for _, n in ipairs(names) do if n == prof then return true end end
  return false
end

-- The quest's index in your quest log, or nil.
function UI.QuestLogIndex(q)
  q = tonumber(q)
  if not q then return nil end
  local idx
  if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then
    local ok, v = pcall(C_QuestLog.GetLogIndexForQuestID, q)
    idx = ok and tonumber(DR.Plain(v)) or nil
  end
  if not idx and GetQuestLogIndexByID then
    local ok, v = pcall(GetQuestLogIndexByID, q)
    idx = ok and tonumber(DR.Plain(v)) or nil
  end
  return (idx and idx > 0) and idx or nil
end

-- Open a quest in the quest log (#52): QuestMapFrame_OpenToQuestDetails (Mainline's map and quest
-- log) when the client has it, else the classic QuestLogFrame with the quest selected, else
-- OpenQuestLog. Everything pcall'd. Returns how ("map", "log", "open") or nil and why.
function UI.OpenQuest(q)
  if InCombatLockdown and InCombatLockdown() then return nil, "in combat" end -- #650: ShowUIPanel taints in combat
  q = tonumber(q)
  local idx = UI.QuestLogIndex(q)
  if not idx then return nil, "not in your quest log" end
  if type(QuestMapFrame_OpenToQuestDetails) == "function" and pcall(QuestMapFrame_OpenToQuestDetails, q) then
    return "map"
  end
  local f = _G.QuestLogFrame
  if type(f) == "table" then
    local shown = f.IsShown and f:IsShown()
    if not shown then
      if type(ShowUIPanel) == "function" then pcall(ShowUIPanel, f)
      elseif type(ToggleQuestLog) == "function" then pcall(ToggleQuestLog)
      elseif f.Show then pcall(f.Show, f) end
    end
    if type(SelectQuestLogEntry) == "function" then pcall(SelectQuestLogEntry, idx) end
    if type(QuestLog_SetSelection) == "function" then pcall(QuestLog_SetSelection, idx) end
    if type(QuestLog_Update) == "function" then pcall(QuestLog_Update) end
    return "log"
  end
  if type(OpenQuestLog) == "function" and pcall(OpenQuestLog, q) then return "open" end
  if type(ToggleQuestLog) == "function" and pcall(ToggleQuestLog) then return "open" end
  return nil, "no quest log to open"
end

-- #153: the locals the later parts use (each re-localizes them from UI._)
UI._.ageOf, UI._.colorAll = ageOf, colorAll
