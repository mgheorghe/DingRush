-- ProfPage, part 2/2 (new #116, new #121): the Professions page, a child of the DingRush options beside Plan: the frame,
-- its rebuild check (numbers and table refs only: no garbage while nothing changes) and the registration.
local _, DR = ...
local PF = DR.ProfPage
local tonumber, type, pcall = tonumber, type, pcall
local W, ROW_H, BAR_W = 600, 16, 220
PF.ROW_H = { GameFontNormalLarge = 24, GameFontNormal = 18, GameFontHighlight = 17 } -- fixed by font; else ROW_H
PF.BAR_H = 10
PF.TIP_CHARS = 84 -- a line longer than this may be cut: its hover shows it whole

-- What the page was drawn from: the counters and each profession's memo (Craft.cache[name]) and advice. Reused
-- arrays, so PF.Changed makes no table or string.
PF.seen = { n = 0, names = {}, memo = {}, adv = {} }
function PF.Remember(seen, done)
  seen = seen or PF.seen
  if not done then
    seen.n, seen.built = 0, false
    return seen
  end
  local C, G = DR.Craft, DR.Gen
  local cache = C and C.cache
  for i = 1, seen.n do
    local m = cache and cache[seen.names[i]]
    seen.memo[i] = m or false
    seen.adv[i] = type(m) == "table" and m.adv or false
  end
  for i = seen.n + 1, #seen.names do seen.names[i], seen.memo[i], seen.adv[i] = nil, nil, nil end
  seen.gen, seen.hold = C and C.gen or 0, C and C.holdVer or 0
  seen.skills, seen.level, seen.money = G and G.skills or 0, G and G.level or 0, G and G.money or 0
  seen.bag = G and G.bag or 0 -- (the mats rows print the advice's bag counts: a bag change asks for new advice)
  seen.built = true
  return seen
end

-- true when the page would show something else: a counter moved or a profession's memo or advice was replaced
function PF.Changed()
  local s = PF.seen
  if PF.dirty or not s.built then return true end
  local C, G = DR.Craft, DR.Gen
  if (C and C.gen or 0) ~= s.gen or (C and C.holdVer or 0) ~= s.hold then return true end
  if G and (G.skills ~= s.skills or G.level ~= s.level or G.money ~= s.money or G.bag ~= s.bag) then return true end
  local cache = C and C.cache
  for i = 1, s.n do
    local m = cache and cache[s.names[i]]
    if (m or false) ~= s.memo[i] or ((type(m) == "table" and m.adv) or false) ~= s.adv[i] then return true end
  end
  return false
end
function PF.Dirty() PF.dirty = true end

---------------------------------------------------------------------------
-- The frame: a pool of rows (icon, text, the right-hand text, a skill bar), fixed heights, no wrap
---------------------------------------------------------------------------
local function paintTex(t, r, g, b, a)
  if t.SetColorTexture then t:SetColorTexture(r, g, b, a)
  else t:SetTexture("Interface\\Buttons\\WHITE8X8"); t:SetVertexColor(r, g, b, a) end
end
local function tex(parent, layer, r, g, b, a)
  local t = parent:CreateTexture(nil, layer)
  paintTex(t, r, g, b, a)
  return t
end

local function onEnter(self)
  if not (self.tipText and GameTooltip) then return end
  GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
  GameTooltip:SetText(self.tipText, 1, 1, 1, 1, true)
  GameTooltip:Show()
end
local function onLeave() if GameTooltip then GameTooltip:Hide() end end

local function newRow(f)
  local b = CreateFrame("Button", nil, f)
  b.fs = b:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  b.fs:SetJustifyH("LEFT")
  b.fs:SetWordWrap(false)
  if b.fs.SetMaxLines then b.fs:SetMaxLines(1) end
  b.ic = b:CreateTexture(nil, "ARTWORK")
  b.rt = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.rt:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
  b.rt:SetJustifyH("RIGHT")
  b.barBg = tex(b, "BACKGROUND", 0.16, 0.13, 0.10, 1)
  b.barBg:SetPoint("TOPLEFT", b, "TOPLEFT", 0, -1)
  b.barBg:SetSize(BAR_W, PF.BAR_H - 3)
  b.barFill = tex(b, "ARTWORK", 0.24, 0.44, 0.82, 1)
  b.barFill:SetPoint("TOPLEFT", b.barBg, "TOPLEFT", 0, 0)
  b:SetScript("OnEnter", onEnter)
  b:SetScript("OnLeave", onLeave)
  return b
end

local function fillBar(b, bar)
  local mx = tonumber(bar.max) or 0
  local frac = mx > 0 and math.min(1, (tonumber(bar.value) or 0) / mx) or 0
  b.barFill:SetSize(math.max(1, BAR_W * frac), PF.BAR_H - 3)
  if bar.cap then paintTex(b.barFill, 1, 0.82, 0, 1) else paintTex(b.barFill, 0.24, 0.44, 0.82, 1) end
  b.barBg:Show(); b.barFill:Show()
end

function PF.Refresh()
  local f = PF.content
  if not f then return end
  PF.rowsUsed = PF.rowsUsed or {}
  local lines = PF.PageLines()
  local y = -12
  for i, l in ipairs(lines) do
    local b = PF.rowsUsed[i]
    if not b then b = newRow(f); PF.rowsUsed[i] = b end
    local h = l.bar and PF.BAR_H or (PF.ROW_H[l.font] or ROW_H)
    local x = 16 + 14 * (tonumber(l.indent) or 0) + (l.bar and 24 or 0)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
    b:SetSize(W - 16 - x, h)
    b.kind, b.iconPath, b.rightText = l.kind, l.icon or false, l.right or false
    if l.bar then
      b.fs:SetText(""); b.fs:Hide(); b.ic:Hide(); b.rt:Hide()
      fillBar(b, l.bar)
      b.tipText = nil
    else
      b.barBg:Hide(); b.barFill:Hide()
      if l.font and b.fs.SetFontObject and _G[l.font] then b.fs:SetFontObject(_G[l.font]) end
      local isz = l.kind == "head" and 20 or 14
      b.fs:ClearAllPoints()
      b.fs:SetPoint("TOPLEFT", b, "TOPLEFT", l.icon and (isz + 4) or 0, l.kind == "head" and -2 or 0)
      b.fs:SetPoint("RIGHT", b, "RIGHT", l.right and -90 or 0, 0)
      b.fs:SetText(l.text or "")
      b.fs:Show()
      if l.icon then
        b.ic:SetSize(isz, isz)
        b.ic:ClearAllPoints()
        b.ic:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 1)
        b.ic:SetTexture(l.icon)
        b.ic:Show()
      else
        b.ic:Hide()
      end
      b.rt:SetText(l.right or "")
      if l.right then b.rt:Show() else b.rt:Hide() end
      b.tipText = (#(l.text or "") > PF.TIP_CHARS) and l.text or nil
    end
    b:Show()
    y = y - h
  end
  for i = #lines + 1, #PF.rowsUsed do PF.rowsUsed[i]:Hide() end
  f:SetHeight(-y + 20)
  PF.dirty = false
end

-- the panel's 2 s check (its OnUpdate): rebuild when PF.Changed
function PF.Tick(panel, dt)
  panel.t = (panel.t or 0) + (tonumber(dt) or 0)
  if panel.t < 2 then return false end
  panel.t = 0
  if PF.Changed() then PF.Refresh() return true end
  return false
end

function PF.Register()
  if PF.panel then return PF.panel end
  local panel = CreateFrame("Frame", "DingRushProfPanel")
  panel.name, panel.parent = "Professions", "DingRush"
  panel:Hide()
  panel.bg = tex(panel, "BACKGROUND", 0.04, 0.04, 0.05, 0.94) -- its own background, else other frames show through
  panel.bg:SetAllPoints(panel)
  panel.bgColor = { 0.04, 0.04, 0.05, 0.94 }
  local scroll = CreateFrame("ScrollFrame", "DingRushProfScroll", panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
  scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 4)
  local f = CreateFrame("Frame", nil, scroll)
  f:SetSize(W, 400)
  scroll:SetScrollChild(f)
  PF.content, PF.scroll = f, scroll
  panel:SetScript("OnShow", DR.Safe("prof page show", function() PF.Refresh() end))
  panel.t = 0
  panel:SetScript("OnUpdate", DR.Safe("prof page update", function(p, dt) PF.Tick(p, dt) end))
  PF.panel = panel
  local S = DR.Settings
  if S and S.Register then S:Register() end
  if Settings and Settings.RegisterCanvasLayoutSubcategory and S and S.category then
    local ok, cat = pcall(Settings.RegisterCanvasLayoutSubcategory, S.category, panel, "Professions")
    if ok and cat then PF.category = cat end
  elseif InterfaceOptions_AddCategory then
    pcall(InterfaceOptions_AddCategory, panel)
  end
  return panel
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", DR.Safe("prof page login", function() PF.Register() end))
