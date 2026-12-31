-- The journey window (/dr journey, the minimap menu; #1410): the sums on top, then a row per level, newest first. Its bar is the
-- level's time against the slowest one. The numbers: data/Journey.lua.
local _, DR = ...
local J = DR.Journey
if not J then return end
local ipairs, format = ipairs, string.format

local WIDE, HIGH, PAD, ROW, TOP = 430, 420, 14, 18, 92
local COLS = { { "Level", 0, 60, "LEFT" }, { "Time", 60, 90, "RIGHT" }, { "Kills", 150, 70, "RIGHT" }, { "Quests", 220, 70, "RIGHT" },
  { "Deaths", 290, 70, "RIGHT" } }

local function text(f, font, x, y, w, how)
  local fs = f:CreateFontString(nil, "OVERLAY", font)
  fs:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
  if w then fs:SetWidth(w) end
  fs:SetJustifyH(how or "LEFT")
  return fs
end

local function build()
  local f = CreateFrame("Frame", "DingRushJourney", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  f:SetSize(WIDE, HIGH)
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
  f:SetFrameStrata("DIALOG")
  f:SetToplevel(true)
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) self:StartMoving() end)
  f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
  if f.SetBackdrop then
    f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
      edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    f:SetBackdropColor(0.04, 0.04, 0.05, 0.96)
    f:SetBackdropBorderColor(0.5, 0.5, 0.5, 1)
  end
  text(f, "GameFontNormalLarge", PAD, -PAD):SetText("Your journey")
  f.sum = text(f, "GameFontHighlight", PAD, -PAD - 24, WIDE - 2 * PAD)
  for _, c in ipairs(COLS) do text(f, "GameFontNormalSmall", PAD + c[2], -TOP + 18, c[3], c[4]):SetText(c[1]) end
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)
  f.scroll = CreateFrame("ScrollFrame", "DingRushJourneyScroll", f, "UIPanelScrollFrameTemplate")
  f.scroll:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -TOP)
  f.scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -32, 34)
  f.list = CreateFrame("Frame", nil, f.scroll)
  f.list:SetSize(WIDE - PAD - 32, ROW)
  f.scroll:SetScrollChild(f.list)
  f.rows = {}
  f.foot = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.foot:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 12)
  f:Hide()
  if type(_G.UISpecialFrames) == "table" then table.insert(_G.UISpecialFrames, "DingRushJourney") end
  return f
end

local function line(f, i)
  local r = f.rows[i]
  if r then return r end
  r = { bar = f.list:CreateTexture(nil, "BACKGROUND") }
  r.bar:SetPoint("TOPLEFT", f.list, "TOPLEFT", 0, -(i - 1) * ROW)
  r.bar:SetHeight(ROW - 3)
  r.bar:SetColorTexture(1, 0.82, 0, 0.16)
  for c, col in ipairs(COLS) do r[c] = text(f.list, "GameFontHighlightSmall", col[2], -(i - 1) * ROW - 2, col[3], col[4]) end
  f.rows[i] = r
  return r
end

function J.Refresh()
  local f = J.frame
  if not (f and f:IsShown()) then return end
  local rows = J.Rows(J.Total())
  local sec, kills, quests, deaths, slow, late = 0, 0, 0, 0, 1, nil
  for _, r in ipairs(rows) do
    sec, kills, quests, deaths = sec + (r.sec or 0), kills + r.kills, quests + r.quests, deaths + r.deaths
    if (r.sec or 0) > slow then slow = r.sec end
    if r.partial then late = r.level end
  end
  f.sum:SetText(format("%s   |cff9d9d9dplayed|r   %d |cff9d9d9dkills|r   %d |cff9d9d9dquests|r   %d |cff9d9d9ddeaths|r",
    J.Dur(sec), kills, quests, deaths))
  for i = 1, #rows do
    local r, w = rows[#rows + 1 - i], line(f, i)
    w[1]:SetText(r.level .. (r.now and " (now)" or "") .. (r.partial and "*" or ""))
    w[2]:SetText(r.sec and J.Dur(r.sec) or "-")
    w[3]:SetText(tostring(r.kills)); w[4]:SetText(tostring(r.quests)); w[5]:SetText(tostring(r.deaths))
    w.bar:SetWidth(math.max(1, (WIDE - PAD - 40) * (r.sec or 0) / slow))
  end
  f.list:SetHeight(math.max(1, #rows) * ROW)
  f.foot:SetText(late and format("* counted from partway through level %d. The website has the rest: Journey.", late)
    or "Zones, mobs, gold and your play before this: the website's Journey page.")
end

function J.Toggle()
  J.frame = J.frame or build()
  if J.frame:IsShown() then J.frame:Hide() return end
  J.frame:Show()
  J.Refresh()
end
