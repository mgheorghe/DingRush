-- UI, part 5/12 (#153): the frame, the tiles, the cards' looks (#142).
local _, DR = ...
local UI = DR.UI
local format, floor, max, min = string.format, math.floor, math.max, math.min
-- #153: the earlier parts' locals (UI._)
local WIDTH, HEIGHT, INNER, DOT, ERRAND_COLOR = UI._.WIDTH, UI._.HEIGHT, UI._.INNER, UI._.DOT, UI._.ERRAND_COLOR
local settings = UI._.settings
-- Frame
-- name, font, y offset (with every row shown: UI.Layout fills it in), height
local LAYOUT = {
  { "head", "GameFontHighlightSmall", -1, 10 }, -- #142: the XP card's caption, in its top border
  { "buff", "GameFontHighlightSmall", 0, 12 },  -- #143: an XP buff to use now (the NOW card's first row)
  { "title", "DingRushTitleFont", 0, 17 },     -- #142: larger
  { "where", "GameFontHighlightSmall", 0, 13 },
  { "hint", "GameFontHighlightSmall", 0, 12 }, -- #126: where exactly (inside, upstairs, in the cave)
  -- #317: the NOW quest's objectives, one a row (UI.ObjectiveRows)
  { "obj1", "GameFontHighlight", 0, 14 }, { "obj2", "GameFontHighlight", 0, 14 }, { "obj3", "GameFontHighlight", 0, 14 },
  { "obj4", "GameFontHighlight", 0, 14 }, { "obj5", "GameFontHighlight", 0, 14 }, { "obj6", "GameFontHighlight", 0, 14 },
  { "what", "DingRushObjectiveFont", 0, 18 }, -- the action: bigger, outlined, blue
  { "why", "GameFontHighlightSmall", 0, 12 }, -- #370: a town errand's reason
  -- #1225: the dungeon stop card's lines (ui/DungeonCard.lua)
  { "dc1", "GameFontHighlightSmall", 0, 12 }, { "dc2", "GameFontHighlightSmall", 0, 12 },
  { "dc3", "GameFontHighlightSmall", 0, 12 }, { "dc4", "GameFontHighlightSmall", 0, 12 },
  { "dc5", "GameFontHighlightSmall", 0, 12 }, { "dc6", "GameFontHighlightSmall", 0, 12 },
  { "dc7", "GameFontHighlightSmall", 0, 12 }, { "dc8", "GameFontHighlightSmall", 0, 12 },
  { "dc9", "GameFontHighlightSmall", 0, 12 }, { "dc10", "GameFontHighlightSmall", 0, 12 },
  { "dc11", "GameFontHighlightSmall", 0, 12 }, { "dc12", "GameFontHighlightSmall", 0, 12 },
  { "dc13", "GameFontHighlightSmall", 0, 12 }, { "dc14", "GameFontHighlightSmall", 0, 12 },
  { "dc15", "GameFontHighlightSmall", 0, 12 }, { "dc16", "GameFontHighlightSmall", 0, 12 },
  { "next", "GameFontDisableSmall", 0, 12 },
  -- #150, #317: the steps ahead, a 2nd/3rd/4th... badge at their start (UI.CoreK.NEXT_STEPS of them)
  { "next2", "GameFontDisableSmall", 0, 12 }, { "next3", "GameFontDisableSmall", 0, 12 },
  { "next4", "GameFontDisableSmall", 0, 12 }, { "next5", "GameFontDisableSmall", 0, 12 },
  { "next6", "GameFontDisableSmall", 0, 12 }, { "next7", "GameFontDisableSmall", 0, 12 },
  { "next8", "GameFontDisableSmall", 0, 12 },
  -- #175: dungeon mode's quests tile, one dungeon quest a row (in place of the step rows)
  { "dq1", "GameFontDisableSmall", 0, 12 }, { "dq2", "GameFontDisableSmall", 0, 12 },
  { "dq3", "GameFontDisableSmall", 0, 12 }, { "dq4", "GameFontDisableSmall", 0, 12 },
  { "dq5", "GameFontDisableSmall", 0, 12 }, { "dq6", "GameFontDisableSmall", 0, 12 },
  { "dq7", "GameFontDisableSmall", 0, 12 }, { "dq8", "GameFontDisableSmall", 0, 12 },
  { "dungeon", "GameFontDisableSmall", 0, 12 }, -- #164: the dungeon the plan heads to ("D" badge), after the steps
  { "then", "GameFontDisableSmall", 0, 12 }, -- new #78: "Then: <zone> (<from> to <to>) · <time>", the next stay
  { "tip", "GameFontDisableSmall", 0, 12 },
  -- #148: the setup a fresh or low character still needs (Setup.lua), in the NEXT card between next and tip
  { "setup1", "GameFontDisableSmall", 0, 12 }, { "setup2", "GameFontDisableSmall", 0, 12 },
  { "setup3", "GameFontDisableSmall", 0, 12 }, { "setup4", "GameFontDisableSmall", 0, 12 },
  { "setup5", "GameFontDisableSmall", 0, 12 }, { "setup6", "GameFontDisableSmall", 0, 12 },
}
UI.STEP_ROWS = { "next", "next2", "next3", "next4", "next5", "next6", "next7", "next8" } -- #150: the rows the steps ahead go in
UI.BADGE_ROWS = { "next", "next2", "next3", "next4", "next5", "next6", "next7", "next8", "dq1", "dq2", "dq3", "dq4", "dq5", "dq6",
  "dq7", "dq8", "dungeon" } -- #164: the rows that take a badge (#175: the quests tile's too)
UI.OBJ_ROWS = { "obj1", "obj2", "obj3", "obj4", "obj5", "obj6" } -- #317
UI.DC_ROWS = { "dc1", "dc2", "dc3", "dc4", "dc5", "dc6", "dc7", "dc8", "dc9", "dc10", "dc11", "dc12", "dc13", "dc14", "dc15", "dc16" } -- #1225
UI.SETUP_ROWS = { "setup1", "setup2", "setup3", "setup4", "setup5", "setup6" }
local BAR_H = 12 -- #143: the level bar (UI.XPBAR_H)
local ROW_X = 12               -- #142: the card rows start this far in (the cards span 2 to 338)
local ROW_W = WIDTH - ROW_X - 12
-- a row's y in the layout on screen; a row without a slot there: its place with every row shown
local function layoutY(key)
  local L = UI.layout or UI.LAYOUT_FULL
  local r = L and (L.rows[key] or (UI.LAYOUT_FULL and UI.LAYOUT_FULL.rows[key]))
  return r and r.y or 0
end

-- #142: the main tile is three cards on a see-through frame: xp (#143: the head row as its caption, the level bar, the pace gauge), now (accent border, "NOW": buff, title, where, hint,
-- the objectives (#317), what, why) and next ("NEXT", dimmer: the steps ahead with their badges, then the Use / Hearthstone / how row, setup and tip). An empty card hides; the tile's height follows.
UI.CARD_ORDER = { "xp", "now", "next" }
UI.CARD_ROWS = { xp = { "head" }, now = { "buff", "title", "where", "hint", "obj1", "obj2", "obj3", "obj4", "obj5", "obj6", "what",
  "why", "dc1", "dc2", "dc3", "dc4", "dc5", "dc6", "dc7", "dc8", "dc9", "dc10", "dc11", "dc12", "dc13", "dc14", "dc15", "dc16" },
  next = { "next", "next2", "next3", "next4", "next5", "next6", "next7", "next8", "dq1", "dq2", "dq3", "dq4", "dq5", "dq6", "dq7",
    "dq8", "dungeon", "then", "setup1", "setup2", "setup3", "setup4", "setup5", "setup6", "tip" } }
-- the NOW and NEXT rows that take a slot by their text (UI:RowsShown) and have a hover (the title too)
UI.SHOWN_ROWS = {}
for _, card in ipairs({ "now", "next" }) do
  for _, k in ipairs(UI.CARD_ROWS[card]) do if k ~= "title" then UI.SHOWN_ROWS[#UI.SHOWN_ROWS + 1] = k end end
end
-- #317: the next row while it is no step (a Use, Hearthstone or how row): under the numbered rows, before "then"
UI.NEXT_BELOW = {}
for _, k in ipairs(UI.CARD_ROWS.next) do
  if k == "then" then UI.NEXT_BELOW[#UI.NEXT_BELOW + 1] = "next" end
  if k ~= "next" then UI.NEXT_BELOW[#UI.NEXT_BELOW + 1] = k end
end
-- seconds an emptied row keeps its slot, so a row that blinks doesn't make the window jump
UI.ROW_HOLD = 2
UI.ROW_X, UI.ROW_W = ROW_X, ROW_W
UI.CARD_X, UI.CARD_W = 2, WIDTH - 4
UI.CARD_GAP = 8          -- between the cards: the captions sit half in it
UI.CAPTION_X = 10        -- a caption's left edge (the card's left + 8)
do
  local H = {}
  for _, l in ipairs(LAYOUT) do H[l[1]] = l[4] end
  local TOP = -6          -- the now card's top border, from the tile's top (room for its caption)
  local CAP_PAD = 7       -- a card's top border to its first row (under the caption's lower half)
  local NEXT_PAD = 6      -- the same in the next card (its caption is smaller)
  local PAD = 5           -- the last row to the card's bottom border
  local NEXT_BOTTOM = 4
  local WHAT_GAP = 1      -- above the objective
  local BUFF_GAP = 1      -- #143: under the buff row
  local LATER_GAP = 1     -- between the next and tip rows
  local HEAD_H, HEAD_GAP = 13, 2 -- #1343: a zone header with the px under it; above one that is not the card's first
  local CLOSE_TOP, CLOSE_H = 2, 3 -- #1343: the rule under the grouped rows: above it, itself with the px under it
  local BAR_PAD = 8       -- the xp card's top border to the level bar
  local LABEL_GAP = 4     -- the bar to its label row (and the pace gauge)
  local LABEL_H = 12
  local XP_BOTTOM = 3     -- the label to the xp card's bottom border
  local XP_CAPTION_ONLY = 9 -- #1206: the xp card's height with only its caption (max level, no label)
  -- shown: {key = true} for the rows with text (the title always has a slot); shown.caption = false: no "NEXT" caption; shown.nextBelow: the next row is no step and goes under the numbered rows (#317). shown.slots (#1343, UI:NextSlots): a grouped step row's { head, lines } -> L.heads[key] (a header's y), L.close (the rule's y).
  -- #1206: shown.maxLevel: no bar, then shown.barLabel keeps the label row, shown.planning the gauge; #1246: shown.planBar keeps the bar.
  -- -> {rows = {key = {y, h, x, w}}, order, cards = {name = {top, bottom}} (no next without rows), captions = {name = y of its middle on the top border}, bar, label, pace (the gauge, mid-label at its right end), hover {y, h}, height, sig}
  function UI.Layout(shown)
    shown = type(shown) == "table" and shown or {}
    local slots = shown.slots or {}
    local L = { rows = {}, order = {}, cards = {}, captions = {}, heads = {}, slots = slots, shown = shown,
      nextBelow = shown.nextBelow }
    local function put(k, y, x, w)
      local h = H[k] * (slots[k] and slots[k].lines or 1)
      L.rows[k] = { y = y, h = h, x = x, w = w }
      L.order[#L.order + 1] = k
      return y - h
    end
    -- #143: the xp card first
    local y = TOP
    local top = y
    L.captions.xp = y
    put("head", y + H.head / 2, UI.CAPTION_X, UI.CARD_W - 16) -- the caption: its middle on the border
    if not shown.maxLevel or shown.planBar then
      L.bar = y - BAR_PAD
      L.label = L.bar - BAR_H - LABEL_GAP
      L.hover = { y = L.bar + 2, h = (L.bar + 2) - (L.label - LABEL_H) } -- the bar's top to the label's bottom
    elseif shown.barLabel then -- #1206: at max level no bar; the label row only while it has text
      L.label = y - BAR_PAD
      L.hover = { y = L.label + 2, h = LABEL_H + 2 }
    end
    if L.label and ((L.bar and not shown.maxLevel) or shown.planning) then L.pace = L.label - floor((LABEL_H - UI.PACE_H) / 2) end
    y = L.label and (L.label - LABEL_H - XP_BOTTOM) or (y - XP_CAPTION_ONLY)
    L.cards.xp = { top = top, bottom = y }
    y = y - UI.CARD_GAP
    top = y
    L.captions.now = y
    y = y - CAP_PAD
    for _, k in ipairs(UI.CARD_ROWS.now) do
      if k == "title" or shown[k] then
        if k == "what" then y = y - WHAT_GAP end
        y = put(k, y, ROW_X, ROW_W)
        if k == "buff" then y = y - BUFF_GAP end
      end
    end
    y = y - PAD
    L.cards.now = { top = top, bottom = y }
    local anyNext = false -- #148: the setup rows alone make a next card too
    for _, k in ipairs(UI.CARD_ROWS.next) do if shown[k] then anyNext = true end end
    if anyNext then
      y = y - UI.CARD_GAP
      top = y
      if shown.caption ~= false then -- no caption without a route or when dead: those rows aren't "next"
        L.captions.next = y
        y = y - NEXT_PAD
      else
        y = y - NEXT_BOTTOM
      end
      local first, grouped = true, false
      for _, k in ipairs(shown.nextBelow and UI.NEXT_BELOW or UI.CARD_ROWS.next) do
        if shown[k] then
          if not first then y = y - LATER_GAP end
          if slots[k] and slots[k].head then
            if not first then y = y - HEAD_GAP end
            L.heads[k] = y
            y = y - HEAD_H
            grouped = true
          elseif grouped and not slots[k] then
            L.close = y - CLOSE_TOP
            y = L.close - CLOSE_H
            grouped = false
          end
          first = false
          y = put(k, y, ROW_X, ROW_W)
        end
      end
      y = y - NEXT_BOTTOM
      L.cards.next = { top = top, bottom = y }
    end
    L.height = -y + 1
    L.sig = table.concat(L.order, ",") .. (L.captions.next and ",caption" or "")
    if not L.bar then L.sig = L.sig .. ",nobar" .. (L.label and ",label" or "") .. (L.pace and ",pace" or "") end
    if shown.maxLevel and L.bar then L.sig = L.sig .. ",planbar" end
    for _, k in ipairs(UI.STEP_ROWS) do
      local g = slots[k]
      if g then L.sig = L.sig .. "," .. k .. (g.head and ":head" or ":") .. g.lines end
    end
    return L
  end
  -- the full layout: every row but the #148 setup rows (a fresh character's list); UI.LAYOUT_SETUP has them too
  local full, all, setup = {}, {}, {}
  for _, l in ipairs(LAYOUT) do
    all[l[1]] = true
    local extra = l[1]:find("^next%d") or l[1]:find("^dq%d") or l[1] == "dungeon" or l[1] == "then" -- #175: the quests tile's rows too
      or l[1]:find("^obj%d") or l[1] == "why" or l[1]:find("^dc%d") -- #317, #370, #1225
    if not extra then setup[l[1]] = true end
    if not (l[1]:find("^setup") or extra) then full[l[1]] = true end
  end
  UI.LAYOUT_FULL = UI.Layout(full)
  UI.LAYOUT_SETUP = UI.Layout(setup)
  UI.LAYOUT_ALL = UI.Layout(all) -- #150: and the steps ahead's rows: where every row sits at most
  for _, l in ipairs(LAYOUT) do l[3] = (UI.LAYOUT_FULL.rows[l[1]] or UI.LAYOUT_ALL.rows[l[1]]).y end
  HEIGHT = UI.LAYOUT_FULL.height
end

-- #142: the xp card's caption. With a plan (rows.eta) it leads with the arrival and the drift (#296): "60 in ~200 h of play - 12 min behind - Level 31 -> 32", then what the
-- header said besides the level band ("held", "Recalculating...", "route 3 h old"). Without one: "Level 31 -> 32 - level up in 2h10m". Without a route (or a level in the header) the header as it is.
-- variant: the arrival form (rows.eta[variant], 0 none); dropUp, or a row under the bar (#1420: it says the level-up time there), leaves that time out. Pure.
function UI.XPCaption(rows, variant, dropUp)
  rows = type(rows) == "table" and rows or {}
  local head = tostring(rows.head or "")
  local lvl = head:match("|cff999999Level (%d+) to [^|]*|r")
  lvl = tonumber(lvl)
  if not lvl then return head end
  local rest = head:gsub("^DingRush", "", 1):gsub("|cff999999Level %d+ to [^|]*|r", "", 1)
  rest = rest:gsub("^%s+", ""):gsub("%s+$", "")
  local maxLevel = UI.MaxLevel()
  local text = lvl < maxLevel and format("|cffe0e0e0Level %d -> %d|r", lvl, lvl + 1) or format("|cffe0e0e0Level %d|r", lvl)
  local up = (dropUp or type(rows.bar) == "table") and "" or tostring(rows.levelUp or "")
  if up ~= "" then text = text .. "|cff999999" .. DOT .. up .. "|r" end
  -- the arrival ("60 in ~200 h of play (155 to 240)") when the plan has one; its forms (rows.eta) run longest to shortest.
  -- A form's drift tail ("· 12 min behind") is the one coloured part (rows.driftText, rows.driftHex).
  local eta = type(rows.eta) == "table" and rows.eta[variant or 1]
  if eta and variant ~= 0 then
    local d = rows.driftText and (DOT .. rows.driftText)
    local arrival = "|cff9fd0ff" .. eta .. "|r"
    if d and eta:sub(-#d) == d then
      arrival = "|cff9fd0ff" .. eta:sub(1, -#d - 1) .. "|r|cff" .. (rows.driftHex or "9fd0ff") .. d .. "|r"
    end
    text = arrival .. DOT .. text
  end
  if rest ~= "" then text = text .. "  " .. rest end
  return text
end

-- The xp card caption's forms, longest first. With an arrival the level-up time goes first and the arrival stays: its
-- longest form with and without the time, then its shorter forms (the level-up time is the hover's), last the caption
-- without the arrival. One form without a plan's arrival.
function UI.XPCaptionForms(rows)
  if not (type(rows) == "table" and type(rows.eta) == "table" and #rows.eta > 0) then return { UI.XPCaption(rows) } end
  local out = { UI.XPCaption(rows, 1), UI.XPCaption(rows, 1, true) }
  for k = 2, #rows.eta do out[#out + 1] = UI.XPCaption(rows, k, true) end
  out[#out + 1] = UI.XPCaption(rows, 0)
  return out
end

-- Objective font: the standard font at 14 with an outline, which reads as bold.
if not _G.DingRushObjectiveFont then
  local fo = CreateFont("DingRushObjectiveFont")
  local path = (GameFontNormal and GameFontNormal.GetFont and GameFontNormal:GetFont()) or STANDARD_TEXT_FONT
  fo:SetFont(path, 14, "OUTLINE")
end
-- #142: the cards' "NOW" / "NEXT" captions: the standard font at 9, with a shadow
if not _G.DingRushCaptionFont then
  local fo = CreateFont("DingRushCaptionFont")
  local path = (GameFontNormal and GameFontNormal.GetFont and GameFontNormal:GetFont()) or STANDARD_TEXT_FONT
  fo:SetFont(path, 9, "")
  if fo.SetShadowOffset then fo:SetShadowOffset(1, -1) end
  if fo.SetShadowColor then fo:SetShadowColor(0, 0, 0, 1) end
end
-- #143: the numbers on the level bar: the standard font at 9, outlined
if not _G.DingRushBarFont then
  local fo = CreateFont("DingRushBarFont")
  local path = (GameFontNormal and GameFontNormal.GetFont and GameFontNormal:GetFont()) or STANDARD_TEXT_FONT
  fo:SetFont(path, 9, "OUTLINE")
  if fo.SetTextColor then fo:SetTextColor(1, 1, 1) end
end
-- #142: the now card's title: the standard font at 15, white, with a shadow
if not _G.DingRushTitleFont then
  local fo = CreateFont("DingRushTitleFont")
  local path = (GameFontNormal and GameFontNormal.GetFont and GameFontNormal:GetFont()) or STANDARD_TEXT_FONT
  fo:SetFont(path, 15, "")
  if fo.SetTextColor then fo:SetTextColor(1, 1, 1) end
  if fo.SetShadowOffset then fo:SetShadowOffset(1, -1) end
  if fo.SetShadowColor then fo:SetShadowColor(0, 0, 0, 1) end
end

-- The group moves as one: every tile drags the main frame (the tiles are its children), and
-- the main frame's position is what's saved. /dr lock stops dragging.
local function dragStart()
  local f = UI.frame
  if f and not settings().navLocked then f:StartMoving(); UI.dragging = true end
end
local function dragStop()
  local f = UI.frame
  if not (f and UI.dragging) then return end
  UI.dragging = false
  f:StopMovingOrSizing()
  local p, _, rp, x, y = f:GetPoint()
  settings().navPos = { p, rp, x, y }
  UI.itemKey, UI.hearthKey = nil, nil
  UI:ApplyQuestItem() -- the quest item and Hearthstone buttons follow the window
  if UI.ApplyProfButtons then UI:ApplyProfButtons() end -- and the professions' spell buttons (#52)
end
local function backdrop(f)
  if not f.SetBackdrop then return end
  f:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  f:SetBackdropColor(0, 0, 0, 0.75)
  f:SetBackdropBorderColor(0.5, 0.5, 0.5, 1)
end
local function draggable(f)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", DR.Safe("nav drag", dragStart))
  f:SetScript("OnDragStop", DR.Safe("nav drag", dragStop))
end
-- A tile under the main frame: same width and style, one fixed height.
local TILE_GAP = 2
local function makeTile(name, parent, height)
  local t = CreateFrame("Frame", name, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  t:SetSize(WIDTH, height)
  draggable(t)
  backdrop(t)
  t:Hide()
  return t
end

-- Stack the shown tiles under the main frame: dungeon (#173), here, then professions.
function UI:LayoutTiles()
  local f = self.frame
  if not f then return end
  local below = f
  for _, t in ipairs({ self.dungeonTile or false, self.hereTile or false, self.profTile or false }) do
    if t and t:IsShown() then
      t:ClearAllPoints()
      t:SetPoint("TOPLEFT", below, "BOTTOMLEFT", 0, -TILE_GAP)
      below = t
    end
  end
  if self.ApplyProfButtons then self:ApplyProfButtons() end -- the rows' spell buttons follow (#52)
end

-- #142: the cards' looks: textures on the main frame itself (a child frame would draw over the rows and the buttons
-- on them), BACKGROUND fill and BORDER edges; the top edge is two pieces around the caption, a tab of the fill behind
-- its upper half. now: 2 px border in UI.AccentColor; next: 1 px grey, caption grey-blue; xp: 1 px darker grey.
UI.ACCENT = { step = { 1, 0.82, 0 }, death = { 1, 0.38, 0.31 }, planning = { 0.5, 0.75, 1 } }
UI.CARD_LOOK = {
  now = { fill = { 0.03, 0.03, 0.03, 0.8 }, edge = 2, alpha = 0.95, caption = "NOW" },
  next = { fill = { 0, 0, 0, 0.62 }, edge = 1, color = { 0.55, 0.55, 0.55, 0.55 }, caption = "NEXT" },
  xp = { fill = { 0, 0, 0, 0.7 }, edge = 1, color = { 0.45, 0.45, 0.45, 0.65 } },
}
do
  local NEXT_CAPTION_COLOR = { 0.62, 0.68, 0.78 }
  local CAPTION_H = 10
  local function hexRGB(h)
    h = tostring(h or "")
    local r, g, b = h:match("^(%x%x)(%x%x)(%x%x)$")
    if not r then return nil end
    return tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255
  end
  -- the now card's border: the errand's own colour (the title's), red when dead, blue while planning
  function UI.AccentColor(rows)
    rows = type(rows) == "table" and rows or {}
    if rows.death then return UI.ACCENT.death end
    if rows.errand then
      local r, g, b = hexRGB(ERRAND_COLOR[rows.errand])
      if r then return { r, g, b } end
    end
    if not (DR.Nav and DR.Nav.route) then return UI.ACCENT.planning end
    return UI.ACCENT.step
  end

  -- UI.cards[name] = {fill, tab, left, right, bottom, top1, top2, caption (a font string; the xp
  -- card's is the head row)}
  function UI:CreateCards(f)
    local function tex(layer, sub)
      local t = f:CreateTexture(nil, layer, nil, sub)
      t:SetColorTexture(1, 1, 1, 1)
      t:Hide()
      return t
    end
    local C = {}
    for _, name in ipairs(UI.CARD_ORDER) do
      local look = UI.CARD_LOOK[name]
      local c = { fill = tex("BACKGROUND", 1), tab = tex("BACKGROUND", 2) }
      for _, k in ipairs({ "left", "right", "bottom", "top1", "top2" }) do c[k] = tex("BORDER", 0) end
      local fl = look.fill
      c.fill:SetColorTexture(fl[1], fl[2], fl[3], fl[4])
      c.tab:SetColorTexture(fl[1], fl[2], fl[3], fl[4])
      if look.caption then
        local cap = f:CreateFontString(nil, "OVERLAY", "DingRushCaptionFont")
        cap:SetJustifyH("LEFT")
        cap:SetJustifyV("MIDDLE")
        cap:SetText(look.caption)
        if name == "next" then cap:SetTextColor(NEXT_CAPTION_COLOR[1], NEXT_CAPTION_COLOR[2], NEXT_CAPTION_COLOR[3]) end
        cap:Hide()
        c.caption = cap
      else
        c.caption = self.rows and self.rows.head
      end
      C[name] = c
    end
    self.cards = C
    self:CardColors(UI.ACCENT.step)
  end

  -- the edges' colours: the now card's border and caption take the accent
  function UI:CardColors(accent)
    local C = self.cards
    if not C then return end
    -- #177: the same colour as the last time: nothing to paint
    if self.accent and accent and self.accent[1] == accent[1] and self.accent[2] == accent[2] and self.accent[3] == accent[3] then
      self.accent = accent
      return
    end
    for name, c in pairs(C) do
      local look = UI.CARD_LOOK[name]
      local col = look.color or { accent[1], accent[2], accent[3], look.alpha or 1 }
      for _, k in ipairs({ "left", "right", "bottom", "top1", "top2" }) do c[k]:SetColorTexture(col[1], col[2], col[3], col[4]) end
      if name == "now" and c.caption then c.caption:SetTextColor(accent[1], accent[2], accent[3]) end
    end
    self.accent = accent
  end

  -- Which rows get a slot: those with text, and for UI.ROW_HOLD s those that just emptied.
  function UI:RowsShown(rows, now)
    self.rowSeen = self.rowSeen or {}
    local shown = {}
    for _, k in ipairs(UI.SHOWN_ROWS) do
      local t = rows and rows[k]
      if type(t) == "string" and t ~= "" then
        shown[k] = true
        self.rowSeen[k] = now
      elseif type(self.rowSeen[k]) == "number" and now - self.rowSeen[k] < UI.ROW_HOLD then
        shown[k] = true
      end
    end
    shown.caption = not (rows and rows.death) and (DR.Nav and DR.Nav.route) ~= nil
    shown.nextBelow = rows ~= nil and rows.nextStep ~= true and shown.next == true -- #317
    if UI.AtMaxLevel(DR.Nav) then -- #1206: no level bar at max level; the label row while it says something
      shown.maxLevel = true
      shown.planBar = DR.PlanCode and DR.PlanCode.Time and DR.PlanCode.Time.Running() ~= nil or nil -- #1246
      local labels = UI.BarLabels(rows)
      if type(labels) == "table" and type(labels[1]) == "string" and labels[1] ~= "" then
        shown.barLabel = true
        self.rowSeen.barLabel = now
      elseif type(self.rowSeen.barLabel) == "number" and now - self.rowSeen.barLabel < UI.ROW_HOLD then
        shown.barLabel = true
      end
      shown.planning = rows ~= nil and type(rows.bar) == "table" and (rows.progress ~= nil or rows.bar.planning == true)
    end
    return shown
  end

  local function place(t, x, y, w, h)
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", UI.frame, "TOPLEFT", x, y)
    t:SetSize(max(1, w), max(1, h))
    t:Show()
  end
  -- a caption's width on screen (the client's measure, else about 6 px a letter)
  local function captionW(fs)
    local w = fs and fs.GetStringWidth and fs:GetStringWidth()
    if type(w) ~= "number" or w <= 0 then
      local t = fs and fs.GetText and fs:GetText() or ""
      t = tostring(t):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
      w = #t * 6
    end
    return floor(w + 0.5)
  end

  -- Draw the cards of the layout on screen (self.layout): a card the layout has no room for hides
  -- with its caption. Again after the texts change (the top edge leaves room for the caption).
  function UI:DrawCards()
    local C, L, f = self.cards, self.layout, self.frame
    if not (C and L and f) then return end
    -- #177: the same layout and captions as drawn: nothing to do
    local sig = tostring(L) .. "|" .. tostring(self.last and self.last.nextCaption) .. "|" ..
      tostring(self.rows and self.rows.head and self.rows.head:GetText())
    if sig == self.cardsSig then return end
    self.cardsSig = sig
    local x0, w = UI.CARD_X, UI.CARD_W
    for _, name in ipairs(UI.CARD_ORDER) do
      local c, card, capY = C[name], L.cards[name], L.captions[name]
      local e = UI.CARD_LOOK[name].edge
      if card then
        local h = card.top - card.bottom
        place(c.fill, x0, card.top, w, h)
        place(c.left, x0, card.top, e, h)
        place(c.right, x0 + w - e, card.top, e, h)
        place(c.bottom, x0, card.bottom + e, w, e)
        local half = floor(e / 2)
        if capY and c.caption then
          local cap, cx = c.caption, UI.CAPTION_X
          if name == "next" then -- #175: "ACTIONS" (new #38) while dungeon mode's tile has the card
            cap:SetText((self.last and self.last.nextCaption) or UI.CARD_LOOK.next.caption)
          end
          local cw = captionW(cap)
          if name ~= "xp" then -- the xp card's caption is the head row: ApplyLayout placed it
            cap:ClearAllPoints()
            cap:SetPoint("TOPLEFT", f, "TOPLEFT", cx, capY + CAPTION_H / 2)
            cap:SetHeight(CAPTION_H)
          end
          cap:Show()
          cw = min(cw, w - 24)
          place(c.top1, x0, card.top + half, cx - 3 - x0, e)
          place(c.top2, cx + cw + 3, card.top + half, x0 + w - (cx + cw + 3), e)
          place(c.tab, cx - 3, capY + CAPTION_H / 2, cw + 6, CAPTION_H / 2 + half)
        else
          place(c.top1, x0, card.top + half, w, e)
          c.top2:Hide()
          c.tab:Hide()
          if c.caption and name ~= "xp" then c.caption:Hide() end
        end
      else
        for _, k in ipairs({ "fill", "tab", "left", "right", "bottom", "top1", "top2" }) do c[k]:Hide() end
        if c.caption and name ~= "xp" then c.caption:Hide() end
      end
    end
  end

  -- #150: the 2nd / 3rd / 4th badge at the start of a step row in the NEXT card: a small rounded plate
  -- (a body with a column at each end, one pixel shorter, so the corners are cut), the ordinal in it.
  -- Drawn from colour textures and the caption font: nothing new to ship, a /reload is enough.
  UI.BADGE_W, UI.BADGE_H, UI.BADGE_GAP = 21, 10, 4
  local BADGE_COLOR = { 0.24, 0.30, 0.42, 1 } -- without the map
  -- the badge takes the colour of its leg on the map (#145, Map.LegColor: 2 blue, 3 yellow, 4 orange)
  UI.DUNGEON_COLOR = { 0.62, 0.38, 0.88, 1 } -- #164: the dungeon's "D" badge: purple, not one of the map's leg colours
  function UI.BadgeColor(ord)
    if ord == "D" then return UI.DUNGEON_COLOR end
    local M = DR.Map
    local c = M and M.LegColor and M.LegColor(ord)
    if type(c) == "table" then return c end
    return BADGE_COLOR
  end
  function UI:CreateBadges(f)
    self.badges = {}
    for _, key in ipairs(UI.BADGE_ROWS) do
      local function tex()
        local t = f:CreateTexture(nil, "ARTWORK")
        t:SetColorTexture(BADGE_COLOR[1], BADGE_COLOR[2], BADGE_COLOR[3], BADGE_COLOR[4])
        t:Hide()
        return t
      end
      local b = { mid = tex(), l = tex(), r = tex() }
      b.fs = f:CreateFontString(nil, "OVERLAY", "DingRushCaptionFont")
      b.fs:SetJustifyH("CENTER")
      b.fs:SetJustifyV("MIDDLE")
      b.fs:SetTextColor(0.86, 0.91, 0.98)
      b.fs:Hide()
      self.badges[key] = b
    end
  end

  -- Badges for the rows that hold a step ahead (rows.ord); their text moves right to make room, and
  -- goes back when the badge goes. After SetQuestItem (which sets the next row's own place).
  function UI:PlaceBadges(rows)
    local L, f = self.layout, self.frame
    if not (f and self.badges) then return end
    local W, H = UI.BADGE_W, UI.BADGE_H
    local off = W + UI.BADGE_GAP
    for _, key in ipairs(UI.BADGE_ROWS) do
      local b, r, fs = self.badges[key], L and L.rows[key], self.rows and self.rows[key]
      local label = rows and rows.ord and (UI.ORDINAL[rows.ord[key]] or (rows.ord[key] == "D" and "D" or nil))
      local row = rows and type(rows[key]) == "string" and rows[key] ~= ""
      if b and r and fs and label and row then
        local x, y = r.x, r.y - 1
        local col = UI.BadgeColor(rows.ord[key])
        -- #177: the badge's own textures only when its place, label or colour changed (16 calls into the game)
        local sig = x .. ":" .. y .. ":" .. label .. ":" .. col[1] .. ":" .. col[2] .. ":" .. col[3]
        if b.vis ~= true or b.sig ~= sig then
          b.sig = sig
          for _, t in ipairs({ b.mid, b.l, b.r }) do t:SetColorTexture(col[1], col[2], col[3], 1) end
          b.fs:SetTextColor(0.06, 0.06, 0.08)
          b.mid:ClearAllPoints(); b.mid:SetPoint("TOPLEFT", f, "TOPLEFT", x + 1, y); b.mid:SetSize(W - 2, H); b.mid:Show()
          b.l:ClearAllPoints(); b.l:SetPoint("TOPLEFT", f, "TOPLEFT", x, y - 1); b.l:SetSize(1, H - 2); b.l:Show()
          b.r:ClearAllPoints(); b.r:SetPoint("TOPLEFT", f, "TOPLEFT", x + W - 1, y - 1); b.r:SetSize(1, H - 2); b.r:Show()
          b.fs:ClearAllPoints()
          b.fs:SetPoint("CENTER", f, "TOPLEFT", x + W / 2, y - H / 2)
          b.fs:SetText(label)
          b.fs:Show()
        end
        b.col = col
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", f, "TOPLEFT", x + off, r.y)
        local g = self.nextFit and self.nextFit.rows[key] -- #1343: a grouped row leaves its time column free
        fs:SetWidth(g and g.w or max(1, r.w - off))
        self.rowW[key] = max(1, r.w - off)
        b.on, b.shift, b.vis = true, false, true
      else
        if b then
          -- #177: hidden once, not again every second
          if b.vis ~= false then b.mid:Hide(); b.l:Hide(); b.r:Hide(); b.fs:Hide(); b.vis = false end
          local moved = b.on or b.shift
          b.on, b.shift = false, false
          if row and r and fs and key:find("^dq%d") then
            -- #175: a quest row without a badge keeps the badge's indent, so the names line up
            fs:ClearAllPoints()
            fs:SetPoint("TOPLEFT", f, "TOPLEFT", r.x + off, r.y)
            fs:SetWidth(max(1, r.w - off))
            self.rowW[key] = max(1, r.w - off)
            b.shift = true
          elseif moved and r and fs and key ~= "next" then -- the next row's own place is SetQuestItem's
            fs:ClearAllPoints()
            fs:SetPoint("TOPLEFT", f, "TOPLEFT", r.x, r.y)
            fs:SetWidth(r.w)
            self.rowW[key] = r.w
          end
        end
      end
    end
  end

  -- Put the rows, the bar and the cards where layout L says; the tile takes L's height.
  function UI:ApplyLayout(L)
    local f = self.frame
    if not (f and L and self.rows) then return end
    local moved = self.layout ~= nil and self.layout.height ~= L.height
    self.layout = L
    f:SetHeight(L.height)
    for _, l in ipairs(LAYOUT) do
      local k = l[1]
      local r, fs, hv = L.rows[k], self.rows[k], self.rowHover and self.rowHover[k]
      if fs then
        if r then
          fs:ClearAllPoints()
          fs:SetPoint("TOPLEFT", f, "TOPLEFT", r.x, r.y)
          fs:SetWidth(r.w)
          self.rowW[k] = r.w
        end
        fs:SetShown(r ~= nil)
      end
      if hv then hv:SetShown(r ~= nil) end
    end
    if self.tipButton then self.tipButton:SetShown(L.rows.tip ~= nil) end
    if self.lfgButton then
      self.lfgButton:ClearAllPoints()
      self.lfgButton:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, layoutY("tip"))
    end
    if self.tipXButton then
      self.tipXButton:ClearAllPoints()
      self.tipXButton:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, layoutY("tip"))
    end
    -- #1206: a piece the layout has no place for (max level) hides
    if self.bar then
      self.bar:ClearAllPoints()
      if L.bar then self.bar:SetPoint("TOPLEFT", f, "TOPLEFT", 10, L.bar) end
      self.bar:SetShown(L.bar ~= nil)
    end
    if self.barLabel then
      self.barLabel:ClearAllPoints()
      if L.label then self.barLabel:SetPoint("TOPLEFT", f, "TOPLEFT", 10, L.label) end
      self.barLabel:SetShown(L.label ~= nil)
    end
    if self.pace then -- #143: the pace gauge at the label row's right end
      self.pace:ClearAllPoints()
      if L.pace then self.pace:SetPoint("TOPLEFT", f, "TOPLEFT", 10 + INNER - UI.PACE_W, L.pace) end
      self.pace:SetShown(L.pace ~= nil)
    end
    if self.barHover then
      self.barHover:ClearAllPoints()
      if L.hover then
        self.barHover:SetPoint("TOPLEFT", f, "TOPLEFT", 10, L.hover.y)
        self.barHover:SetSize(INNER, L.hover.h)
      end
      self.barHover:SetShown(L.hover ~= nil)
    end
    self:DrawCards()
    -- the secure buttons placed by absolute position follow on their next apply (their keys carry
    -- the row's y); the tiles below moved with the tile's bottom: their spell buttons too
    if moved and self.ApplyProfButtons then self:ApplyProfButtons() end
    if DR.Fishing and DR.Fishing.ApplyButton then DR.Fishing:ApplyButton() end
  end

  -- #1431: a frozen layout whose "next" row changed between step and how row: the step rows change places inside the same
  -- height (font strings and hovers only, nothing secure), else the 2nd is drawn under the rule
  function UI:ReorderNext(cur, below)
    local shown, slots = {}, {}
    for k, v in pairs(cur.shown) do shown[k] = v end
    for k, v in pairs(cur.slots) do slots[k] = { head = v.head, lines = v.lines } end
    if below then -- the first header passes to next2
      if slots.next and slots.next.head and slots.next2 then slots.next2.head = true end
      slots.next = nil
    else -- and back up to next
      local head = false
      for _, k in ipairs(UI.STEP_ROWS) do
        if k ~= "next" and slots[k] and slots[k].head then slots[k].head, head = false, true; break end
      end
      slots.next = { head = head, lines = 1 }
    end
    shown.slots, shown.nextBelow = slots, below
    local L = UI.Layout(shown)
    L.moved = true -- the rest of the card waits for the end of combat
    self.layout = L
    for _, k in ipairs(UI.STEP_ROWS) do
      local r, fs = L.rows[k], self.rows[k]
      if r and fs then
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", self.frame, "TOPLEFT", r.x, r.y)
      end
    end
    return L
  end

  -- Refresh: the layout for these rows and the accent's colour. In combat the layout stays (the quest item,
  -- Hearthstone, XP buff and lure buttons are secure and can't move) until PLAYER_REGEN_ENABLED.
  function UI:PlaceCards(rows, now)
    local shown, cur = self:RowsShown(rows, now), self.layout
    self.nextFit = self:NextPlan(rows)
    shown.slots = self:NextSlots(self.nextFit, rows, shown)
    local L = UI.Layout(shown)
    if cur and cur.sig == L.sig and not cur.moved then
      self.layoutPending = nil
    elseif cur and InCombatLockdown and InCombatLockdown() then
      self.layoutPending = true
      if shown.next and cur.rows.next and cur.nextBelow ~= shown.nextBelow then cur = self:ReorderNext(cur, shown.nextBelow) end
      self.nextFit = self:NextPlan(rows, cur) -- #1343: the texts cut to the lines on screen
    else
      self.layoutPending = nil
      self:ApplyLayout(L)
    end
    if self.cards then self:CardColors(UI.AccentColor(rows)) end
  end
end
DR:On("PLAYER_REGEN_ENABLED", function() if UI.layoutPending and UI.frame then UI:Refresh() end end)

-- #153: the locals the later parts use (each re-localizes them from UI._)
UI._.HEIGHT, UI._.LAYOUT, UI._.ROW_X, UI._.ROW_W, UI._.layoutY = HEIGHT, LAYOUT, ROW_X, ROW_W, layoutY
UI._.dragStart, UI._.dragStop, UI._.backdrop, UI._.draggable = dragStart, dragStop, backdrop, draggable
UI._.makeTile = makeTile
