-- UI, part 8/12 (#153): the professions tile: its rows, layout and creation (#52).
local _, DR = ...
local UI = DR.UI
local format, floor, max, min = string.format, math.floor, math.max, math.min
-- #153: the earlier parts' locals (UI._)
local WIDTH, HEIGHT, INNER, DOT, settings = UI._.WIDTH, UI._.HEIGHT, UI._.INNER, UI._.DOT, UI._.settings
local draggable, makeTile = UI._.draggable, UI._.makeTile
-- Professions tile: up to 5 rows under the step window. A row: a big icon, a 2 px bar (gold, green at the route's goal,
-- grey unlearned), the text under it wrapped once (UI.WrapText); 30 px, 42 px with two lines. Smart display
-- (UI.ProfWhy, #52): only the rows that matter here. Left-click opens the profession.
local PROF_ROWS, PROF_ROW_H = 5, 30
local PROF_LINE_H = 12                 -- each extra text line adds this to the row
local PROF_MAX_LINES = 2
local PROF_SHRINK_SEC = 60             -- a row gives back its second line after this long unused
local PROF_Y0 = -6                     -- first row, from the tile's top
local PROF_PAD = 4                     -- under the last row
local PROF_ICON_SIZE = 28              -- spans the row
local PROF_X = 10 + PROF_ICON_SIZE + 6 -- bar and text, from the tile's left
local PROF_BAR_W = WIDTH - PROF_X - 10 -- bar and text share this width
local PROF_BAR_H, PROF_BAR_Y = 2, -6   -- the thin bar, from the row's top
local PROF_TICK_W, PROF_TICK_H = 2, 6  -- rank / goal ticks, centred on the bar
local PROF_TEXT_Y, PROF_TEXT_H = -10, 14 -- the text line under the bar
local HEIGHT_PROF = -PROF_Y0 + PROF_ROWS * PROF_ROW_H + PROF_PAD -- the tile: 5 one-line rows
local SECONDARY = { Cooking = 1, ["First Aid"] = 2, Fishing = 3 }
local SECONDARY_LINE = { [185] = "Cooking", [129] = "First Aid", [356] = "Fishing" } -- skill line ids
local PROF_ICON = {
  Mining = "Trade_Mining", Blacksmithing = "Trade_BlackSmithing", Tailoring = "Trade_Tailoring",
  Enchanting = "Trade_Engraving", Herbalism = "Trade_Herbalism", Skinning = "INV_Misc_Pelt_Wolf_01",
  Alchemy = "Trade_Alchemy", Engineering = "Trade_Engineering", Leatherworking = "Trade_LeatherWorking",
  Cooking = "INV_Misc_Food_15", ["First Aid"] = "Spell_Holy_SealOfSacrifice", Fishing = "Trade_Fishing",
}
UI.PROF_ICON = PROF_ICON -- (#116: the Plan page's craft rows)
-- By the current cap: the rank to train next and the skill it needs.
local NEXT_RANK = DR.Craft and DR.Craft.NEXT_RANK or { [75] = { "Journeyman", 50 }, [150] = { "Expert", 125 },
  [225] = { "Artisan", 200 } } -- new #109: Craft.lua's one table (no Master)
-- new #109: the level holds the next trainer rank back (Craft.RankGate): {rank, level, me} or nil
local function rankGated(p, myLevel)
  local C = DR.Craft
  if not (C and C.RankGate) then return nil end
  local ok, g = pcall(C.RankGate, p, myLevel)
  return ok and type(g) == "table" and g.gated and g or nil
end
UI.RankGated = rankGated
-- #83: the next rank when a trainer teaches it, else nil and its book or quest source (Craft.RankSource).
local function nextRank(p)
  local nr = NEXT_RANK[p.max]
  if not nr then return nil end
  local C = DR.Craft
  if C and C.RankSource then
    local ok, rs = pcall(C.RankSource, p.name, p.max)
    if ok and rs then return nil, rs end
  end
  return nr
end
UI.HEIGHT, UI.HEIGHT_PROF = HEIGHT, HEIGHT_PROF
UI.PROF_ROWS, UI.PROF_ROW_H, UI.PROF_BAR_H, UI.PROF_BAR_W = PROF_ROWS, PROF_ROW_H, PROF_BAR_H, PROF_BAR_W
UI.PROF_LINE_H, UI.PROF_MAX_LINES, UI.PROF_SHRINK_SEC, UI.PROF_Y0, UI.PROF_PAD =
  PROF_LINE_H, PROF_MAX_LINES, PROF_SHRINK_SEC, PROF_Y0, PROF_PAD

local function packN(...) return { n = select("#", ...), ... } end

-- {name, rank, max, primary}: primary A-Z, then Cooking, First Aid, Fishing; only learned ones. GetProfessions'
-- slots differ by client (WoW Forever puts First Aid in the archaeology slot), so every slot is read and secondaries
-- are told by name or skill line (#50); ones it doesn't return come from the skill lines.
function UI.ReadProfessions()
  local list = {}
  if GetProfessions and GetProfessionInfo then
    local slots, seen, have = packN(GetProfessions()), {}, {}
    for k = 1, max(slots.n, 6) do
      local idx = slots[k]
      if idx and not seen[idx] then
        seen[idx] = true
        local name, icon, rank, maxRank, _, _, line = GetProfessionInfo(idx)
        name = SECONDARY_LINE[tonumber(line) or -1] or name
        if name and not have[name] then
          have[name] = true
          list[#list + 1] = { name = name, icon = icon, rank = tonumber(rank) or 0, max = tonumber(maxRank) or 0,
            primary = k <= 2 and not SECONDARY[name], line = tonumber(line) }
        end
      end
    end
    if GetNumSkillLines and GetSkillLineInfo then
      local ok, n = pcall(GetNumSkillLines)
      for i = 1, ok and tonumber(n) or 0 do
        local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
        if name and not isHeader and SECONDARY[name] and not have[name] and (tonumber(maxRank) or 0) > 0 then
          have[name] = true
          list[#list + 1] = { name = name, rank = tonumber(rank) or 0, max = tonumber(maxRank) or 0, primary = false }
        end
      end
    end
  elseif GetNumSkillLines and GetSkillLineInfo then
    for i = 1, GetNumSkillLines() do
      local name, isHeader, _, rank, _, _, maxRank, abandonable = GetSkillLineInfo(i)
      if name and not isHeader and (abandonable or SECONDARY[name]) then
        list[#list + 1] = { name = name, rank = tonumber(rank) or 0, max = tonumber(maxRank) or 0,
          primary = abandonable and not SECONDARY[name] and true or false }
      end
    end
  end
  for _, p in ipairs(list) do
    if not p.icon and PROF_ICON[p.name] then p.icon = "Interface\\Icons\\" .. PROF_ICON[p.name] end
  end
  table.sort(list, function(a, b)
    if a.primary ~= b.primary then return a.primary end
    if a.primary then return a.name < b.name end
    return (SECONDARY[a.name] or 9) < (SECONDARY[b.name] or 9)
  end)
  while #list > PROF_ROWS do table.remove(list) end
  return list
end

local function sideOf(p, side)
  local s = type(side) == "table" and side[p.name] or nil
  return type(s) == "table" and s or nil
end

-- When the route reaches this profession's trainer, from Nav:TrainerStops()[name]:
-- "train now" (that stop is the current step, or you stand at the trainer), "trainer at level N"
-- (a level or more away), "trainer in ~N quests", "trainer in ~N min", "trainer next".
function UI.TrainerPhrase(info, myLevel)
  if info.current or info.here then return "train now" end
  local lvl = tonumber(info.level) and floor(info.level)
  if lvl and myLevel and lvl >= myLevel + 1 then return "trainer at level " .. lvl end
  -- new #132: minutes first (a count of quests says nothing the player can plan with), the quests only without a time
  local m = floor((tonumber(info.minutes) or 0) + 0.5)
  if m >= 1 then return format("trainer in ~%d min", m) end
  local q = tonumber(info.quests) or 0
  if q >= 1 then return format("trainer in ~%d quest%s", q, q == 1 and "" or "s") end
  return "trainer next"
end

-- What to do next: route.side[name].note, else training and the goal.
-- ahead (optional): the route's trainer stop for it (Nav:TrainerStops()[name]), false when the
-- route has none, nil when there's no route to ask; it replaces "train X now" / "capped: train X".
function UI.ProfNote(p, side, ahead, myLevel)
  local s = sideOf(p, side)
  if s and s.note then return tostring(s.note) end
  if p.max <= 0 then return "not learned" end
  local parts = {}
  local nr, rs = nextRank(p)
  if rs then -- #83: capped is the book or the quest; below that the row is skill-ups (Craft's text)
    if p.rank >= p.max then parts[#parts + 1] = format("capped: %s needs %s", rs.rank, rs.kind == "book" and "the book" or "a quest") end
  end
  local due = nr and p.rank >= nr[2]
  local gt = nr and rankGated(p, myLevel)
  if gt then -- new #109: never a Train nag the level holds back
    if p.rank >= p.max then parts[#parts + 1] = format("capped: %s at level %d", gt.rank, gt.level or 0)
    elseif due then parts[#parts + 1] = format("%s at level %d", gt.rank, gt.level or 0) end
    due, nr = false, nil
  end
  if due and type(ahead) == "table" then
    parts[#parts + 1] = UI.TrainerPhrase(ahead, myLevel)
  elseif due and ahead == false then
    parts[#parts + 1] = "train " .. nr[1] .. " (no stop)"
  elseif nr and p.rank >= p.max then
    parts[#parts + 1] = "capped: train " .. nr[1]
  elseif nr then
    parts[#parts + 1] = due and ("train " .. nr[1] .. " now") or ("train " .. nr[1] .. " at " .. nr[2])
  end
  local goal = s and tonumber(s.goal)
  if goal then
    if p.rank >= goal then parts[#parts + 1] = "goal reached"
    elseif goal < p.max then parts[#parts + 1] = "goal " .. goal end
  end
  return table.concat(parts, DOT)
end

-- The route's trainer stop per profession row: info table, false (no stop), or nil (no route).
function UI.ProfAhead(Nav, p)
  local stops = Nav and Nav.route and Nav.TrainerStops and Nav:TrainerStops()
  if type(stops) ~= "table" then return nil end
  return stops[p.name] or false
end

-- Tips for professions whose next rank is due but whose trainer the route never visits
-- (routes come from the planner, so this is a tip, not a new step). Cached on what it reads: the skills, the level, the
-- route and the steps ahead (Nav:TrainerStops' own key; #1009: no clock, so a skipped window rebuild hides nothing).
local function profTips(Nav)
  local list = {}
  local ok, profs = pcall(UI.ReadProfessions)
  for _, p in ipairs(ok and profs or {}) do
    local nr, sd = nextRank(p), sideOf(p, Nav.route.side)
    if nr and p.rank >= nr[2] and not (sd and sd.note) and not rankGated(p) then -- a planner note overrides the row
      if UI.ProfAhead(Nav, p) == false then
        list[#list + 1] = format("%s %d/%d: train %s in town - no trainer stop on the route", p.name, p.rank, p.max, nr[1])
      end
    end
  end
  return list
end
function UI.ProfTips(Nav)
  local G, route = DR.Gen or {}, Nav and Nav.route
  local n, steps = DingRushLog and DingRushLog.nav, Nav and Nav.steps
  local step, len, trained = n and n.step, type(steps) == "table" and #steps, Nav and Nav.flags and Nav.flags.trained
  local c, sk, lv = UI.profTipCache, G.skills, G.level
  if c and c.sk == sk and c.lv == lv and c.route == route and c.steps == steps and c.step == step and c.len == len
    and c.trained == trained then return c.list end
  local list = {}
  if route then
    local pt = UI._.posT -- (whether a stop exists, never how near: no position text of the window)
    if pt then pt.depth = pt.depth + 1 end
    local ok, l = pcall(profTips, Nav)
    if pt then pt.depth = pt.depth - 1 end
    if ok then list = l else DR:Error("ui prof tips", l) end
  end
  UI.profTipCache = { list = list, sk = sk, lv = lv, route = route, steps = steps, step = step, len = len, trained = trained }
  return list
end

-- Bar values for one profession: fill colour and the tick positions (skill values).
function UI.ProfBar(p, side, ahead, myLevel)
  local s = sideOf(p, side)
  local goal = s and tonumber(s.goal)
  local color
  if p.max <= 0 then color = { 0.5, 0.5, 0.5 }
  elseif goal and p.rank >= goal then color = { 0.25, 0.85, 0.3 }
  else color = { 0.95, 0.75, 0.2 } end
  local nr, rs = nextRank(p)
  local rankTick = nr and nr[2] > p.rank and nr[2] < p.max and nr[2] or nil
  if rs and rs.skill > p.rank and rs.skill < p.max then rankTick = rs.skill end
  local goalTick = goal and goal > 0 and goal <= p.max and goal ~= rankTick and goal or nil
  local note = UI.ProfNote(p, side, ahead, myLevel)
  if DR.Craft then -- #41: what to craft, which pattern to get where (Craft.lua)
    local ok, cn = pcall(DR.Craft.Note, DR.Craft, p, side, ahead, myLevel, note)
    if ok and type(cn) == "string" and cn ~= "" then note = cn end
  end
  return {
    max = math.max(1, p.max), value = p.rank, color = color, rankTick = rankTick, goalTick = goalTick,
    label = format("%s %d/%d%s", p.name, p.rank, p.max, note ~= "" and (DOT .. note) or ""),
    short = format("%d/%d%s", p.rank, p.max, note ~= "" and (DOT .. note) or ""), note = note,
    long = (note:gsub("%(no stop%)", "(no trainer stop planned on the route)")), -- the hover text
  }
end

-- A row's text in at most maxLines lines of `width` px (#50): at the longest " · " head that fits when the rest fits
-- or the head fills half the line, else at the last space that fits; "..." when line 2 doesn't fit.
-- measure(text) -> px, or nil when the client can't measure (the text stays on one line).
local function trimBreak(head, rest)
  head = head:gsub("[%s\194\183]+$", "")
  rest = rest:gsub("^[%s\194\183]+", "")
  return head, rest
end
function UI.WrapText(text, width, measure, maxLines)
  text = tostring(text or "")
  maxLines = maxLines or PROF_MAX_LINES
  local w0 = measure(text)
  if type(w0) ~= "number" or w0 <= width or maxLines < 2 or text:find("|c", 1, true) then return { text } end
  local function fits(t) local w = measure(t); return type(w) ~= "number" or w <= width end
  local best, a = nil, 0
  while true do -- 1. at a " · "
    a = text:find(DOT, a + 1, true)
    if not a then break end
    if fits(text:sub(1, a - 1)) then best = a else break end
  end
  if best then -- the rest fits, or line 1 is at least half full: break there
    local head, rest = trimBreak(text:sub(1, best - 1), text:sub(best + #DOT))
    if head ~= "" and rest ~= "" then
      if fits(rest) then return { head, rest } end
      local hw = measure(head)
      if type(hw) == "number" and hw >= width / 2 then return { head, UI.Truncate(rest, width, measure) } end
    end
  end
  local cut, s = nil, 0
  while true do -- 2. at a space
    s = text:find(" ", s + 1, true)
    if not s then break end
    local head = trimBreak(text:sub(1, s - 1), "")
    if head ~= "" then
      if fits(head) then cut = s else break end
    end
  end
  if not cut then return { UI.Truncate(text, width, measure) } end -- one long word
  local head, rest = trimBreak(text:sub(1, cut - 1), text:sub(cut + 1))
  if rest == "" then return { head } end
  if not fits(rest) then rest = UI.Truncate(rest, width, measure) end
  return { head, rest }
end

-- Height of a profession row with `lines` text lines.
function UI.ProfRowH(lines)
  return PROF_ROW_H + (max(1, min(PROF_MAX_LINES, lines or 1)) - 1) * PROF_LINE_H
end

-- Place the rows from the top, each as tall as its lines; rows past #lines hide. Sets the
-- tile's height (the rows plus padding) and re-stacks the tiles under the main frame.
function UI:PlaceProfRows(lines)
  local f = self.profTile
  if not (f and self.profRows) then return end
  local y = PROF_Y0
  for k, r in ipairs(self.profRows) do
    local n = lines[k]
    if n then
      local h = UI.ProfRowH(n)
      r.icon:ClearAllPoints()
      r.icon:SetPoint("TOPLEFT", f, "TOPLEFT", 10, y - (h - PROF_ICON_SIZE) / 2)
      r.bar:ClearAllPoints()
      r.bar:SetPoint("TOPLEFT", f, "TOPLEFT", PROF_X, y + PROF_BAR_Y)
      r.label:ClearAllPoints()
      r.label:SetPoint("TOPLEFT", f, "TOPLEFT", PROF_X, y + PROF_TEXT_Y)
      r.label2:ClearAllPoints()
      r.label2:SetPoint("TOPLEFT", f, "TOPLEFT", PROF_X, y + PROF_TEXT_Y - PROF_LINE_H)
      r.label2:SetShown(n >= 2)
      r.hover:ClearAllPoints()
      r.hover:SetPoint("TOPLEFT", f, "TOPLEFT", 10, y)
      r.hover:SetSize(INNER, h) -- the whole row
      r.hover:Show()
      r.h = h
      y = y - h
    else
      r.label2:Hide()
      r.hover:Hide()
      r.h = nil
    end
  end
  self.profHeight = -y + PROF_PAD
  f:SetHeight(self.profHeight)
  self:LayoutTiles()
end

-- Rows' line counts: a new set of rows or a row that needs another line applies at once; a
-- row that needs fewer lines keeps them until it has wanted fewer for PROF_SHRINK_SEC.
-- want: lines per shown row; sig: which rows (names). Returns the applied line counts.
function UI:ProfLayout(want, sig)
  local cur, now = self.profLines, GetTime()
  local new = {}
  if not cur or self.profSig ~= sig or #cur ~= #want then
    for k, n in ipairs(want) do new[k] = n end
    self.profShrinkT = nil
  else
    local shrink = false
    for k, n in ipairs(want) do if n < cur[k] then shrink = true end end
    if shrink then self.profShrinkT = self.profShrinkT or now else self.profShrinkT = nil end
    local due = self.profShrinkT and now - self.profShrinkT >= PROF_SHRINK_SEC
    for k, n in ipairs(want) do new[k] = (n < cur[k] and not due) and cur[k] or n end
    if due then self.profShrinkT = nil end
  end
  local changed = not cur or #cur ~= #new
  for k = 1, #new do if not changed and cur[k] ~= new[k] then changed = true end end
  self.profLines, self.profSig = new, sig
  if changed then self:PlaceProfRows(new) end
  return new
end

-- later (#1012: UI:Create's parts): the rows without the first show, a part of its own
function UI:CreateProf(main, later)
  if self.profRows then return end
  local f = makeTile("DingRushProfFrame", main, HEIGHT_PROF)
  self.profTile = f
  self.profRows = {}
  self.profLines, self.profSig, self.profShrinkT = nil, nil, nil
  local function textLine()
    local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetSize(PROF_BAR_W, PROF_TEXT_H)
    fs:SetJustifyH("LEFT")
    fs:SetJustifyV("MIDDLE")
    if fs.SetWordWrap then fs:SetWordWrap(false) end -- UI.WrapText does the wrapping
    if fs.SetMaxLines then fs:SetMaxLines(1) end
    return fs
  end
  for k = 1, PROF_ROWS do
    local r = {}
    r.bar = CreateFrame("StatusBar", nil, f)
    r.icon = f:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(PROF_ICON_SIZE, PROF_ICON_SIZE)
    r.bar:SetSize(PROF_BAR_W, PROF_BAR_H)
    r.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    r.bar:SetMinMaxValues(0, 1)
    r.bar:SetValue(0)
    local bg = r.bar:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(r.bar)
    bg:SetColorTexture(1, 1, 1, 0.12)
    local function tick(cr, cg, cb)
      local t = r.bar:CreateTexture(nil, "OVERLAY")
      t:SetColorTexture(cr, cg, cb, 0.95)
      t:SetSize(PROF_TICK_W, PROF_TICK_H)
      t:Hide()
      return t
    end
    r.rankTick, r.goalTick = tick(0.82, 0.82, 0.82), tick(0.25, 0.85, 0.3)
    -- the text under the bar, as wide as the bar: one line, or two when it doesn't fit (#50)
    r.label, r.label2 = textLine(), textLine()
    -- Full name and note on mouseover anywhere on the row. A plain Button (no secure template):
    -- left-click opens the profession window (#52; a secure spell button covers the row when
    -- the window only opens by casting), right-click the menu. Works in combat too.
    r.hover = CreateFrame("Button", nil, f)
    if r.hover.RegisterForClicks then r.hover:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    draggable(r.hover) -- the tile still drags from here
    if r.hover.SetHighlightTexture then r.hover:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD") end
    r.hover:SetScript("OnClick", DR.Safe("prof click", function(_, button) UI:ProfClick(r, button) end))
    r.hover:SetScript("OnEnter", DR.Safe("prof tip", function(self) UI:ProfTooltip(r, self) end))
    r.hover:SetScript("OnLeave", DR.Safe("prof tip", function() if GameTooltip then GameTooltip:Hide() end end))
    self.profRows[k] = r
  end
  -- Right-click on the tile itself (between and under the rows): the same menu, no row actions.
  if f.SetScript then
    f:SetScript("OnMouseUp", DR.Safe("prof menu", function(_, button)
      if button == "RightButton" then UI:ShowProfMenu(nil, f) end
    end))
  end
  local five = {}
  for k = 1, PROF_ROWS do five[k] = 1 end
  self:PlaceProfRows(five) -- until the first refresh: five one-line rows
  if not later then self:ShowProf(not settings().profHidden) end
end


-- the locals the later parts use (UI._)
UI._.PROF_BAR_W, UI._.rankGated, UI._.nextRank = PROF_BAR_W, rankGated, nextRank
