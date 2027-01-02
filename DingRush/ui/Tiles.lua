-- UI, part 10/12: the Here tile, the dungeon card, /dr here.
local _, DR = ...
local UI = DR.UI
local format, min = string.format, math.min
-- #153: the earlier parts' locals (UI._)
local INNER, DOT, settings, questLevel = UI._.INNER, UI._.DOT, UI._.settings, UI._.questLevel
local difficultyColor, draggable, makeTile = UI._.difficultyColor, UI._.draggable, UI._.makeTile
-- Here tile (#39): up to 4 quests in your log with open objectives around you (DR.Live:HereScan), shown with 2 or more, one fixed height. A row: "* [24] Ira's Dagger - Young Black Ravager 6/10"
-- (* = the route's quest). Hover: each objective's "how to get it". Click: the quest log; Shift-click: the hunt arrow; right-click: a menu (focus first).
-- Scanned on QUEST_LOG_UPDATE and every HERE_EVERY s once moved HERE_MOVE_YD (else HERE_IDLE s); /dr here on | off.
local HERE_ROWS, HERE_ROW_H, HERE_TOP = 4, 14, -19
local HEIGHT_HERE = -HERE_TOP + HERE_ROWS * HERE_ROW_H + 6
local K = {
  HERE_EVERY = 3,
  HERE_IDLE = 15,
  HERE_MOVE_YD = 5,
}
UI.TilesK = K
local HERE_CHARS = 66 -- about what fits in a row at GameFontHighlightSmall
UI.HEIGHT_HERE = HEIGHT_HERE

local function plainLen(s)
  return #(tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function shorten(s, n)
  s = tostring(s or "")
  if #s > n then s = s:sub(1, n - 2):gsub("[\128-\255]+$", ""):gsub("%s+$", "") .. ".." end
  return s
end

-- The rows to show: { show, rows = { {text, q, pick (objective index), current, quest} } }.
-- Pure (tested headless): the scan result and the navigator are its only inputs.
function UI.HereRows(here, Nav)
  local out = { show = false, rows = {} }
  local list = type(here) == "table" and type(here.list) == "table" and here.list or nil
  if not list or #list < 2 then return out end
  out.show = true
  local cur = Nav and Nav.Current and Nav:Current()
  local curQ = type(cur) == "table" and cur.q or nil
  local my = Nav and Nav.MyLevel and Nav.MyLevel()
  for k = 1, min(HERE_ROWS, #list) do
    local e = list[k]
    local ql, gray = nil, nil
    if Nav then ql, gray = questLevel(Nav, e.q) end
    ql = ql or e.level
    local name = shorten(e.title, 26)
    -- #68: a waste of time shows grey with "(drop?)"
    local waste = Nav and type(Nav.dropOffer) == "table" and type(Nav.dropOffer.wasteSet) == "table"
      and Nav.dropOffer.wasteSet[e.q] or nil
    -- #143: the level in front, Questie style: "[26] Name"
    if waste then name = format("|cff909090%s%s (drop?)|r", ql and format("[%d] ", ql) or "", name)
    elseif ql and my then name = format("|cff%s[%d] %s|r", difficultyColor(ql, my, gray, e.q), ql, name)
    elseif ql then name = format("[%d] %s", ql, name) end
    local mark = (curQ and curQ == e.q) and "|cff40ff40\194\187|r " or ""
    local parts, pick, pickD = {}, nil, nil
    for _, ob in ipairs(e.objs or {}) do
      if not ob.done then
        parts[#parts + 1] = { ob = ob, text = format("%s %d/%d", shorten(ob.label, 24), ob.have, ob.need) }
        -- the click goes to the nearest open objective (else the first)
        if ob.d and (not pickD or ob.d < pickD) then pick, pickD = ob.i, ob.d end
        pick = pick or ob.i
      end
    end
    -- short hints where they fit, first objective first
    local texts = {}
    for i, p in ipairs(parts) do texts[i] = p.text end
    local function total() return plainLen(mark .. name .. DOT .. table.concat(texts, DOT)) end
    for i, p in ipairs(parts) do
      local short = type(p.ob.hint) == "table" and p.ob.hint.short
      if type(short) == "string" and short ~= "" and total() + #short + 3 <= HERE_CHARS then
        texts[i] = p.text .. " |cff9a9a9a(" .. short .. ")|r"
      end
    end
    local plain = {}
    for i, p in ipairs(parts) do plain[i] = p.text end
    out.rows[k] = { text = mark .. name .. (#texts > 0 and (DOT .. table.concat(texts, DOT)) or ""), q = e.q,
      base = mark .. name .. (#plain > 0 and (DOT .. table.concat(plain, DOT)) or ""), -- without the hints
      pick = pick, current = curQ == e.q, quest = e, waste = waste }
  end
  return out
end

-- Tooltip lines for one Here row: { {text, r, g, b} } (pure, tested headless).
function UI.HereTipLines(row)
  local e = row and row.quest
  local lines = {}
  if type(e) ~= "table" then return lines end
  local function add(t, r, g, b) lines[#lines + 1] = { t, r or 1, g or 1, b or 1 } end
  local function orow(label, value, c) lines[#lines + 1] = { label, value, row = true, c = c } end -- #82
  if row.current then add("On your route now", 0.25, 1, 0.25) end
  local w = row.waste
  if type(w) == "table" and DR.Waste then -- #68
    add("Waste of time: drop " .. DR.Waste.Short(w), 1, 0.69, 0)
    add(DR.Waste.Header(w), 0.85, 0.85, 0.85)
    add("   " .. DR.Waste.Checklist(w), 0.75, 0.75, 0.75)
  end
  if e.inArea then add("You're in its hunt area", 0.5, 0.8, 1) end
  for _, ob in ipairs(e.objs or {}) do
    if ob.done then
      orow(ob.label, format("%d/%d (done)", ob.have, ob.need), { 0.5, 0.75, 0.5 })
    else
      orow(ob.label, format("%d/%d", ob.have, ob.need))
      local h = type(ob.hint) == "table" and ob.hint.lines or {}
      for _, l in ipairs(h) do add("   " .. tostring(l), 0.75, 0.75, 0.75) end
      if #h == 0 then add("   no source known (QuestieDB has none here)", 0.55, 0.55, 0.55) end
    end
  end
  lines[#lines + 1] = { " ", gap = true }
  add("Click: open in the quest log" .. DOT .. "Shift-click: arrow" .. DOT .. "Right-click: focus, arrow, Questie"
    .. (type(w) == "table" and ", drop" or ""), 0.55, 0.55, 0.55)
  return lines
end

function UI:CreateHere(main)
  if self.hereTile then return end
  local t = makeTile("DingRushHereFrame", main, HEIGHT_HERE)
  self.hereTile = t
  local head = t:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  head:SetPoint("TOPLEFT", t, "TOPLEFT", 10, -6)
  head:SetSize(80, 12)
  head:SetJustifyH("LEFT")
  head:SetText("Here")
  local hint = t:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  hint:SetPoint("TOPRIGHT", t, "TOPRIGHT", -10, -6)
  hint:SetSize(INNER - 84, 12)
  hint:SetJustifyH("RIGHT")
  hint:SetText("click: quest log" .. DOT .. "right: focus, arrow")
  self.hereRows = {}
  for k = 1, HERE_ROWS do
    local b = CreateFrame("Button", nil, t)
    b:SetPoint("TOPLEFT", t, "TOPLEFT", 10, HERE_TOP - (k - 1) * HERE_ROW_H)
    b:SetSize(INNER, HERE_ROW_H)
    if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    draggable(b)
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    fs:SetSize(INNER, HERE_ROW_H)
    fs:SetJustifyH("LEFT")
    fs:SetJustifyV("MIDDLE")
    if fs.SetWordWrap then fs:SetWordWrap(false) end
    if fs.SetMaxLines then fs:SetMaxLines(1) end
    b.text = fs
    b:SetScript("OnClick", DR.Safe("here click", function(self, button) UI:HereClick(self.row, button) end))
    b:SetScript("OnEnter", DR.Safe("here tip", function(self) UI:HereTooltip(self) end))
    b:SetScript("OnLeave", DR.Safe("here tip", function() if GameTooltip then GameTooltip:Hide() end end))
    self.hereRows[k] = b
  end
end

function UI:HereTooltip(b)
  local row = b and b.row
  if not (GameTooltip and row and row.quest) then return end
  GameTooltip:SetOwner(b, "ANCHOR_LEFT")
  local e = row.quest
  local Nav = DR.Nav
  local ql, gray = nil, nil
  if Nav then ql, gray = questLevel(Nav, e.q) end
  ql = ql or e.level
  local my = Nav and Nav.MyLevel and Nav.MyLevel()
  local title = (ql and format("[%d] ", ql) or "") .. tostring(e.title or "?") -- #143
  if ql and my then title = "|cff" .. difficultyColor(ql, my, gray, e.q) .. title .. "|r" end
  DR.Tip.Title(GameTooltip, title)
  for _, l in ipairs(UI.HereTipLines(row)) do
    if l.row then DR.Tip.Row(GameTooltip, l[1], l[2], l.c)
    elseif l.gap then DR.Tip.Gap(GameTooltip)
    else DR.Tip.Note(GameTooltip, l[1], { l[2], l[3], l[4] }) end
  end
  GameTooltip:Show()
end

-- Click (#52): open the quest in the quest log. Shift-click: the hunt arrow (below). Right-click:
-- a menu with the arrow, the Questie focus and the quest log.
function UI:HereClick(row, button)
  if not (row and row.q) then return end
  if button == "RightButton" then return self:ShowHereMenu(row) end
  if IsShiftKeyDown and IsShiftKeyDown() then return self:HereArrow(row) end
  if DR.RecUI then DR:RecUI("here-quest", row.q) end -- ui record (#43)
  local how, why = UI.OpenQuest(row.q)
  if not how then DR.Print(format("%s: %s", row.quest and row.quest.title or ("quest " .. row.q), tostring(why))) end
end

-- Focus the quest in Questie (Navigator's Questie focus code).
function UI:HereQuestie(row)
  if not (row and row.q) then return end
  local Nav = DR.Nav
  local name = row.quest and row.quest.title or ("quest " .. row.q)
  if DR.RecUI then DR:RecUI("here-shift", row.q) end -- ui record (#43)
  local ok = Nav and Nav.FocusQuestInQuestie and Nav:FocusQuestInQuestie(row.q)
  DR.Print(ok and ("Questie focus: " .. name) or "Questie focus needs Questie")
end

-- The menu of a Here row, or a NEXT row's quest in the log (RowMenu.lua; kind: its step's type): focus it (#1397), open
-- the quest, point the arrow (or back to the route), Questie focus.
function UI.HereMenuEntries(row, kind)
  local L = DR.Live
  local picked = L and type(L.pick) == "table" and L.pick.q == row.q
  return {
    { title = true, text = tostring(row.quest and row.quest.title or ("quest " .. tostring(row.q))) },
    UI.FocusEntry(row.q, kind),
    { key = "quest", text = "Open in the quest log", func = function()
      if DR.RecUI then DR:RecUI("here-quest", row.q) end
      local how, why = UI.OpenQuest(row.q)
      if not how then DR.Print(tostring(why)) end
    end },
    { key = "arrow", text = picked and "Back to the route's arrow" or "Point the arrow here", func = function() UI:HereArrow(row) end },
    { key = "questie", text = "Focus in Questie", func = function() UI:HereQuestie(row) end },
    -- #68: a waste of time can be dropped from here, through the same confirm popup
    type(row.waste) == "table" and DR.Waste and { key = "drop", text = "Drop it (waste of time)", func = function()
      local W = DR.Waste
      UI:ConfirmDrop({ ids = { row.q }, names = { W.Short(row.waste) }, blocks = { W.Block(row.waste) }, entries = { row.waste } })
    end } or nil,
  }
end

function UI:ShowHereMenu(row)
  if DR.RecUI then DR:RecUI("here-menu", row and row.q) end -- ui record (#43)
  local owner
  for _, b in ipairs(self.hereRows or {}) do if b.row == row then owner = b end end
  return self:ShowMenu(owner or self.hereTile, UI.HereMenuEntries(row))
end

-- The hunt arrow to the row's nearest open objective (again: back to the usual arrow).
function UI:HereArrow(row)
  if not (row and row.q) then return end
  local Nav, L = DR.Nav, DR.Live
  local name = row.quest and row.quest.title or ("quest " .. row.q)
  if DR.RecUI then DR:RecUI("here-click", row.q) end -- ui record (#43)
  if not (L and L.HuntFor) then return end
  local on = L:HuntFor(row.q, row.pick)
  local okT, errT = pcall(L.Tick, L) -- the waypoint now, not on the next tick
  if not okT then DR:Error("here pick", errT) end
  if Nav and Nav.UpdateArrow then Nav:UpdateArrow(true) end
  local wp = L.pickWp
  if on and wp then
    DR.Print(format("Arrow: %s - Shift-click the row again for the route's arrow", tostring(wp.title)))
  elseif on and InCombatLockdown and InCombatLockdown() then
    DR.Print(format("Arrow: %s, once you're out of combat", name))
  elseif on then
    DR.Print(format("%s: no known spawn on this map for that objective", name))
    L:HuntFor(row.q, row.pick) -- nothing to point at: off again
  else
    DR.Print("Arrow: back to the route")
  end
  self:Refresh()
end

-- Rescan when due (quest log changed, moved HERE_MOVE_YD for HERE_EVERY s, or HERE_IDLE s), then
-- paint the rows; the tile shows only with 2+ quests and stays hidden with /dr here off.
function UI:HereTick(now)
  local t = self.hereTile
  if not t then return end
  local show, view = false, nil
  if not settings().hereHidden then
    local L = DR.Live
    if L and L.HereScan then
      local h = L.here
      local due = self.hereDirty or type(h) ~= "table"
      if not due and now - (h.t or 0) >= K.HERE_EVERY then
        local d = DR.Nav and DR.Nav.Vector and h.map and h.x and DR.Nav.Vector(h.map, h.x, h.y)
        due = not d or d >= K.HERE_MOVE_YD or now - h.t >= K.HERE_IDLE
      end
      if due then
        self.hereDirty = false
        local ok, err = pcall(L.HereScan, L)
        if not ok then DR:Error("here scan", err) end
      end
      view = UI.HereRows(L.here, DR.Nav)
      show = view.show
    end
  end
  if show then
    for k, b in ipairs(self.hereRows or {}) do
      local r = view.rows[k]
      b.row = r
      b.text:SetText(r and r.text or "")
      -- the hints only where they really fit: measured, the guess in HereRows is by characters
      local measure = b.text.GetUnboundedStringWidth or b.text.GetStringWidth
      local w = r and r.text ~= r.base and measure and measure(b.text)
      if type(w) == "number" and w >= INNER - 1 then b.text:SetText(r.base) end
      b:SetShown(r ~= nil)
    end
  end
  self.hereLast = view
  if t:IsShown() ~= show then
    t:SetShown(show)
    self:LayoutTiles()
  end
end

local herePending = false
DR:On("QUEST_LOG_UPDATE", DR.Safe("here quest log", function()
  UI.hereDirty = true
  if herePending then return end
  herePending = true
  C_Timer.After(0.5, DR.Safe("here refresh", function()
    herePending = false
    if UI.frame and UI.frame:IsShown() then UI:HereTick(GetTime()) end
  end))
end))

-- The dungeon card, under the window (above Here and the professions) in dungeon mode or inside: "GEAR - Gnomeregan - run 1 of 2" with fold and x (/dr dungeon off), then each boss in kill order
-- with, indented, its items worth a roll (need: green with the dice, greed: yellow with the coin, so it reads without colour; chance in grey). The next boss has the purple band.
-- Nothing protected; in combat a height change waits for PLAYER_REGEN_ENABLED.
do
  local DHEAD, DROW_H, DMAX_ROWS = 18, 12, 22
  local TICK = "|TInterface\\Buttons\\UI-CheckBox-Check:12:12|t"
  local DICE = "|TInterface\\Buttons\\UI-GroupLoot-Dice-Up:11:11|t"
  local COIN = "|TInterface\\Buttons\\UI-GroupLoot-Coin-Up:11:11|t"
  local ITEM_INDENT = 14
  -- new #115 item 5: the fold control is the game's minus / plus button; a bare "-" read as a stray dash with no x
  local FOLD = { [false] = "|TInterface\\Buttons\\UI-MinusButton-Up:12:12|t",
    [true] = "|TInterface\\Buttons\\UI-PlusButton-Up:12:12|t" }
  -- the colour table of #175's design
  UI.GEAR_COLOR = { need = "4ade80", greed = "ffd24a", chance = "9a9a9a", next = "e0a0ff", boss = "dddddd",
    down = "808080", text = "d9d9d9" }
  UI.GEAR_INDENT, UI.GEAR_ROWS = ITEM_INDENT, DMAX_ROWS
  local function gainText(g) return g >= 10 and string.format("%.0f", g) or string.format("%.1f", g) end
  local function rgb(h)
    local r, g, b = tostring(h or ""):match("^(%x%x)(%x%x)(%x%x)$")
    if not r then return 0.85, 0.85, 0.85 end
    return tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255
  end
  local function specWord(s) return (tostring(s or ""):gsub("_", " "):gsub("^%l", string.upper)) end

  -- "Holy off-spec: +14.9 wrist · drops 40%" (the spec the etiquette measured the upgrade for; new #27: "by stats"
  -- when its own stat score measured it: no GearQuest score)
  function UI.GearGainLine(it)
    local et, up = type(it.et) == "table" and it.et or {}, type(it.up) == "table" and it.up or nil
    local spec = specWord(et.spec)
    local head = et.kind == "off" and (spec .. " off-spec") or (et.kind == "talent" and (spec .. " talents") or spec)
    local parts = {}
    if up then
      parts[1] = string.format("+%s %s", gainText(tonumber(up.gain) or 0), tostring(DR.Names.SLOT_LABEL[up.slot] or up.slot or "?"):lower())
      if up.src == "stats" then parts[#parts + 1] = "by stats" end
    end
    local pct = math.floor((tonumber(it.chance) or 0) + 0.5)
    if pct > 0 then parts[#parts + 1] = string.format("drops %d%%", pct) end
    if #parts == 0 then return nil end
    return (head ~= "" and (head .. ": ") or "") .. table.concat(parts, DOT)
  end

  -- An item row's own lines after the game's tooltip: {text, hex} in order.
  function UI.GearItemLines(it)
    local et = type(it.et) == "table" and it.et or {}
    local C = UI.GEAR_COLOR
    local out = {}
    if et.why then out[#out + 1] = { tostring(et.why), it.roll == "NEED" and C.need or C.greed } end
    if et.more then out[#out + 1] = { tostring(et.more), C.text } end
    local g = UI.GearGainLine(it)
    if g then out[#out + 1] = { g, C.text } end
    out[#out + 1] = { "Advice only: DingRush never rolls for you.", C.chance }
    return out
  end

  -- the budget: rows with the highest prio go first, from the bottom, until DMAX_ROWS are left
  local function budget(rows)
    local over = #rows - DMAX_ROWS
    for p = 3, 1, -1 do
      for i = #rows, 1, -1 do
        if over <= 0 then return rows end
        if (rows[i].prio or 0) == p then table.remove(rows, i); over = over - 1 end
      end
    end
    return rows
  end

  -- {title ("GEAR · Gnomeregan · run 2 of 2"), mode (dungeon mode is on), key, rows = {{text, kind = "boss" |
  -- "item", state = "next" | "done" | "", indent, tip (a boss: its lines; an
  -- item: UI.GearItemLines), boss, item, et, up, roll, chance}}} from D.GearCard(), or nil.
  local function cardRows(card)
    if type(card) ~= "table" then return nil end
    local C = UI.GEAR_COLOR
    local rows = {}
    for _, b in ipairs(type(card.bosses) == "table" and card.bosses or {}) do
      local name = tostring(b.name or "?")
      local mark = b.mark and ("  |cff" .. C.chance .. tostring(b.mark) .. "|r") or ""
      local text
      if b.state == "done" then
        text = string.format("%s |cff%s%s%s|r", TICK, C.down, name, b.mark and (" " .. tostring(b.mark)) or "")
      elseif b.state == "next" then
        text = string.format("|cff%s%s|r%s  |cff%snext|r", C.next, name, mark, C.chance)
      else
        text = string.format("|cff%s%s|r%s", C.boss, name, mark)
      end
      -- #887: a boss with loot and no upgrade row shows its drop count, so it never looks empty
      local nd = tonumber(b.drops) or 0
      if b.state ~= "done" and nd > 0 and #(type(b.items) == "table" and b.items or {}) == 0 then
        text = text .. string.format("  |cff%s%d drop%s|r", C.chance, nd, nd == 1 and "" or "s")
      end
      rows[#rows + 1] = { text = text, kind = "boss", state = b.state or "", indent = 0, tip = b.tip, boss = b.boss, prio = 0 }
      local items = type(b.items) == "table" and b.items or {}
      for k, it in ipairs(items) do
        local need = it.roll == "NEED"
        local t = string.format("%s |cff%s%s|r", need and DICE or COIN, need and C.need or C.greed, tostring(it.name or "?"))
        local pct = math.floor((tonumber(it.chance) or 0) + 0.5)
        if pct > 0 then t = t .. string.format("  |cff%s%d%%|r", C.chance, pct) end
        if k == #items and (tonumber(b.more) or 0) > 0 then t = t .. string.format("  |cff%s+%d more|r", C.chance, b.more) end
        rows[#rows + 1] = { text = t, kind = "item", state = b.state or "", indent = ITEM_INDENT, item = it.item, et = it.et,
          up = it.up, roll = it.roll, chance = it.chance, name = it.name, tip = UI.GearItemLines(it), prio = k == 1 and 1 or 2 }
      end
    end
    return { title = "GEAR" .. DOT .. tostring(card.title or ""), mode = card.mode, key = card.key, rows = budget(rows),
      way = card.way } -- #294: the way in, in the title's hover
  end
  -- #177: D.GearCardNow (built again only when something changed) and its rows, the same table until then
  local lastCard, lastRows
  function UI.DungeonCard()
    local D = DR.Dungeon
    if not (D and D.GearCard) then return nil end
    local ok, card = pcall(D.GearCardNow or D.GearCard)
    if not ok then DR:Error("ui gear card", card) return nil end
    if type(card) ~= "table" then return nil end
    if card ~= lastCard or not D.GearCardNow then lastCard, lastRows = card, cardRows(card) end
    return lastRows
  end

  function UI:CreateDungeon(main)
    if self.dungeonTile then return end
    local t = makeTile("DingRushDungeonFrame", main, DHEAD + DROW_H + 6)
    self.dungeonTile = t
    local head = t:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    head:SetPoint("TOPLEFT", t, "TOPLEFT", 10, -6)
    head:SetSize(INNER - 62, 12)
    head:SetJustifyH("LEFT")
    if head.SetWordWrap then head:SetWordWrap(false) end
    head:SetTextColor(UI.DUNGEON_COLOR[1], UI.DUNGEON_COLOR[2], UI.DUNGEON_COLOR[3])
    self.dungeonHead = head
    -- #176: a click on the title starts a new run of the dungeon, after a yes (the same D:NewRun as /dr dungeon newrun)
    local hb = CreateFrame("Button", nil, t)
    hb:SetAllPoints(head)
    hb:RegisterForClicks("LeftButtonUp")
    draggable(hb)
    hb:SetScript("OnClick", DR.Safe("dungeon card title", function()
      local D, c = DR.Dungeon, UI.dungeonLast
      local e = D and c and D.Entry(c.key)
      if not e then return end
      UI:Confirm(string.format("Start a new run of %s?", tostring(e.name)), function() D:NewRun("you asked") end)
    end))
    hb:SetScript("OnEnter", DR.Safe("dungeon card tip", function(self)
      if GameTooltip then
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Click: start a new run (/dr dungeon newrun)", 1, 1, 1)
        -- #294: outside the dungeon, the entrance with its source and what it still needs
        local c = UI.DungeonCard and UI.DungeonCard()
        for _, w in ipairs(c and type(c.way) == "table" and c.way or {}) do GameTooltip:AddLine(tostring(w), 0.85, 0.85, 0.85, true) end
        GameTooltip:Show()
      end
    end))
    hb:SetScript("OnLeave", DR.Safe("dungeon card tip", function() if GameTooltip then GameTooltip:Hide() end end))
    self.dungeonHeadButton = hb
    local function small(label, tipText, fn)
      local b = CreateFrame("Button", nil, t)
      b:SetSize(16, 14)
      b:RegisterForClicks("LeftButtonUp")
      local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
      fs:SetPoint("CENTER", b, "CENTER", 0, 0)
      fs:SetText(label)
      b.label = fs
      b:SetScript("OnClick", DR.Safe("dungeon card button", fn))
      b:SetScript("OnEnter", DR.Safe("dungeon card tip", function(self)
        if GameTooltip then
          GameTooltip:SetOwner(self, "ANCHOR_TOP")
          GameTooltip:AddLine(tipText, 1, 1, 1)
          GameTooltip:Show()
        end
      end))
      b:SetScript("OnLeave", DR.Safe("dungeon card tip", function() if GameTooltip then GameTooltip:Hide() end end))
      return b
    end
    self.dungeonClose = small("x", "End dungeon mode (/dr dungeon off)", function() UI:DungeonClose() end)
    self.dungeonClose:SetPoint("TOPRIGHT", t, "TOPRIGHT", -6, -4)
    self.dungeonFold = small(FOLD[false], "Collapse or expand this card", function()
      settings().dungeonCardFolded = not settings().dungeonCardFolded
      UI.DungeonMark()
      UI:DungeonTick(GetTime())
    end)
    self.dungeonFold:SetPoint("RIGHT", self.dungeonClose, "LEFT", -2, 0)
    -- #783: the dungeon map window
    self.dungeonMapBtn = small("M", "Open or close the dungeon map (/dr dungeon map)", function()
      local D = DR.Dungeon
      -- #1116: the map is its own addon
      if D and D.LoadMap and not D.LoadMap() then DR.Modules.Tell(D.MAP_ADDON) end
      if D and D.MapShow then D.MapShow() end
    end)
    self.dungeonMapBtn:SetPoint("RIGHT", self.dungeonFold, "LEFT", -2, 0)
    self.dungeonRows = {}
    for k = 1, DMAX_ROWS do
      local b = CreateFrame("Button", nil, t)
      b:SetPoint("TOPLEFT", t, "TOPLEFT", 10, -DHEAD - (k - 1) * DROW_H)
      b:SetSize(INNER, DROW_H)
      draggable(b)
      local hl = b:CreateTexture(nil, "BACKGROUND")
      hl:SetAllPoints(b)
      hl:SetColorTexture(UI.DUNGEON_COLOR[1], UI.DUNGEON_COLOR[2], UI.DUNGEON_COLOR[3], 0.22)
      hl:Hide()
      b.hl = hl
      local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      fs:SetPoint("TOPLEFT", b, "TOPLEFT", 2, 0)
      fs:SetSize(INNER - 4, DROW_H)
      fs:SetJustifyH("LEFT")
      fs:SetJustifyV("MIDDLE")
      if fs.SetWordWrap then fs:SetWordWrap(false) end
      if fs.SetMaxLines then fs:SetMaxLines(1) end
      b.text = fs
      b:SetScript("OnEnter", DR.Safe("dungeon row tip", function(self) UI:DungeonRowTip(self) end))
      b:SetScript("OnLeave", DR.Safe("dungeon row tip", function() if GameTooltip then GameTooltip:Hide() end end))
      b:Hide()
      self.dungeonRows[k] = b
    end
  end

  -- Hover on a row of the tile: an item's own tooltip (SetHyperlink) and the etiquette's lines; a boss's list.
  function UI:DungeonRowTip(b)
    local r = b and b.row
    if not (r and GameTooltip) then return end
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    if r.kind == "item" then
      if r.item and GameTooltip.SetHyperlink then GameTooltip:SetHyperlink("item:" .. tostring(r.item)) end
      GameTooltip:AddLine(" ")
      for _, l in ipairs(type(r.tip) == "table" and r.tip or {}) do
        local cr, cg, cb = rgb(l[2])
        GameTooltip:AddLine(tostring(l[1]), cr, cg, cb, true)
      end
    else
      for i, l in ipairs(type(r.tip) == "table" and r.tip or {}) do
        if i == 1 then GameTooltip:AddLine(tostring(l), 1, 0.82, 0)
        elseif type(l) == "table" then -- #217: {text, hex}
          local cr, cg, cb = rgb(l[2])
          GameTooltip:AddLine(tostring(l[1]), cr, cg, cb, true)
        else GameTooltip:AddLine(tostring(l), 0.85, 0.85, 0.85) end
      end
    end
    GameTooltip:Show()
  end

  -- the x: the same path as /dr dungeon off (a plain function call)
  function UI:DungeonClose()
    if DR.commands and DR.commands.dungeon then DR.commands.dungeon("off") end
    UI.DungeonMark()
    self:DungeonTick(GetTime())
    self:Refresh()
  end

  -- #1024: a mark is a new number the paint takes note of, never clears: the window's signature moves once a mark
  function UI.DungeonMark()
    UI.dungeonMarks = (UI.dungeonMarks or 0) + 1
    UI.dungeonDirty = UI.dungeonMarks
  end
  -- Paint when due (changed gear, bags or party, every 2 s otherwise); the tile shows only in dungeon mode or
  -- inside. In combat a paint that would change the tile's height (or show or hide it) waits for the end of combat.
  function UI:DungeonTick(now)
    local t = self.dungeonTile
    if not t then return end
    local d = self.dungeonDirty
    local dirty = d == true or (type(d) == "number" and d ~= self.dungeonSeen) -- (a plain true: set by hand, cleared)
    if not (dirty or now - (self.dungeonT or 0) >= 2) then return end
    if d == true then self.dungeonDirty = false end
    if type(d) == "number" then self.dungeonSeen = d end
    self.dungeonT = now
    local card = UI.DungeonCard()
    local folded = settings().dungeonCardFolded and true or false
    -- #177: the same card as painted (D.Memo had nothing new) and nothing else changed: the tile stays as it is
    if not dirty and not self.dungeonPending and card ~= nil and card == self.dungeonLast and folded == self.dungeonFolded
      and t:IsShown() then return end
    self.dungeonFolded = folded
    local n = (card and not folded) and math.min(#card.rows, DMAX_ROWS) or 0
    local combat = InCombatLockdown and InCombatLockdown()
    if combat and ((card ~= nil) ~= (t:IsShown() and true or false) or (card and n ~= self.dungeonN)) then
      self.dungeonPending = true
      return
    end
    self.dungeonPending = nil
    self.dungeonLast = card
    if not card then
      self.dungeonN = nil
      if t:IsShown() then t:Hide(); self:LayoutTiles() end
      return
    end
    self.dungeonHead:SetText(card.title)
    self.dungeonClose:SetShown(card.mode)
    self.dungeonFold.label:SetText(FOLD[folded])
    for k, b in ipairs(self.dungeonRows) do
      local r = (k <= n) and card.rows[k] or nil
      b.row = r
      if r then
        local ind = tonumber(r.indent) or 0
        b.text:ClearAllPoints()
        b.text:SetPoint("TOPLEFT", b, "TOPLEFT", 2 + ind, 0)
        b.text:SetSize(INNER - 4 - ind, DROW_H)
        b.text:SetText(r.text)
        b.hl:SetShown(r.kind == "boss" and r.state == "next")
        b:Show()
      else
        b:Hide()
      end
    end
    self.dungeonN = n
    t:SetHeight(DHEAD + n * DROW_H + (n > 0 and 4 or 2))
    if not t:IsShown() then t:Show() end
    self:LayoutTiles()
  end
  DR:On("PLAYER_EQUIPMENT_CHANGED", UI.DungeonMark)
  -- #175: the roll verdict follows the party (D.Party's cache goes with it)
  DR:On("GROUP_ROSTER_UPDATE", function()
    local gv = UI._.groupVersion and UI._.groupVersion() -- #1009 (d): a roster event with the same party marks nothing
    if gv == nil or gv ~= UI.dungeonRosterV then UI.dungeonRosterV = gv; UI.DungeonMark() end
    if DR.Dungeon then DR.Dungeon.party = nil end
  end)
  DR:On("PLAYER_REGEN_ENABLED", function() if UI.dungeonPending then UI.DungeonMark() end end)
end

-- /dr here [on | off]: the Here tile (no argument toggles it).
DR.commands.here = function(rest)
  local m = (rest or ""):lower()
  local s = settings()
  if m == "on" or m == "off" then s.hereHidden = (m == "off")
  elseif m == "" then s.hereHidden = not s.hereHidden
  else DR.Print("usage: /dr here on | off") return end
  UI.hereDirty = true
  if UI.frame then UI:HereTick(GetTime()) end
  DR.Print("Here tile: " .. (s.hereHidden and "off" or "on (shows when 2 or more quests are around you)"))
end

-- /dr lock [on | off]: stop (or allow) dragging the window.
DR.commands.lock = function(rest)
  local m = (rest or ""):lower()
  local s = settings()
  if m == "on" or m == "off" then s.navLocked = (m == "on")
  elseif m == "" then s.navLocked = not s.navLocked
  else DR.Print("usage: /dr lock on | off") return end
  DR.Print("window " .. (s.navLocked and "locked" or "unlocked (drag any tile to move it)"))
end

