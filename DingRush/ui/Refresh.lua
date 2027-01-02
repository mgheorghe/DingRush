-- UI, part 7/12: the corner icons, the chip, UI:Refresh, the hold, the dialogs.
local _, DR = ...
local UI = DR.UI
local format, max = string.format, math.max
-- #153: the earlier parts' locals (UI._)
local settings, LAYOUT, backdrop = UI._.settings, UI._.LAYOUT, UI._.backdrop
-- #153: the corner icons. Atlas names are retail's; a client without one falls back to the texture.
UI.ICONS = {
  close = { atlas = "common-icon-minus", tex = "Interface\\Buttons\\UI-Panel-MinimizeButton-Up", legacy = true },
  next  = { atlas = "common-icon-forwardarrow", tex = "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up", legacy = true },
  skip  = { atlas = "common-icon-redx", tex = "Interface\\Buttons\\UI-GroupLoot-Pass-Up", legacy = true },
  back  = { atlas = "common-icon-backarrow", tex = "Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up", legacy = true },
  prof  = { tex = "Interface\\Icons\\INV_Misc_Book_09" },
  plans = { tex = "Interface\\Icons\\INV_Misc_Map_01" }, -- #1334: the plans menu
  wrong = { tex = "Interface\\Icons\\INV_Misc_QuestionMark" }, -- #646, #782: "this step is wrong"
  -- grow: the bag sort atlas has empty margins; drawn this many px past each edge it matches the arrows in the same
  -- 16 px button (the button and its click area stay 16 px)
  clean = { atlas = "bags-button-autosort-up", pushedAtlas = "bags-button-autosort-down",
            tex = "Interface\\Icons\\INV_Misc_Bag_10", grow = 4 },
}

local function atlasFound(name)
  if not name or not (C_Texture and C_Texture.GetAtlasInfo) then return false end
  local ok, info = pcall(C_Texture.GetAtlasInfo, name)
  return ok and info ~= nil and info ~= false
end

-- Puts the icon on button b; returns the form it took: "atlas", "legacy" (a -Up/-Down pair) or "icon".
function UI.ApplyIcon(b, spec)
  if type(spec) == "string" then spec = { tex = spec .. "-Up", pushedTex = spec .. "-Down", legacy = true } end
  if atlasFound(spec.atlas) and b.SetNormalAtlas then
    b:SetNormalAtlas(spec.atlas)
    if atlasFound(spec.pushedAtlas) then
      b:SetPushedAtlas(spec.pushedAtlas)
    else
      b:SetPushedAtlas(spec.atlas)
      local t = b:GetPushedTexture()
      if t and t.SetVertexColor then t:SetVertexColor(0.65, 0.65, 0.65) end
    end
    local g = tonumber(spec.grow)
    if g and g > 0 then
      for _, t in ipairs({ b:GetNormalTexture() or false, b:GetPushedTexture() or false }) do
        if t then
          t:ClearAllPoints()
          t:SetPoint("TOPLEFT", b, "TOPLEFT", -g, g)
          t:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", g, -g)
        end
      end
    end
    b.iconKind = "atlas"
  elseif spec.legacy then
    b:SetNormalTexture(spec.tex)
    b:SetPushedTexture(spec.pushedTex or (spec.tex:gsub("%-Up$", "-Down")))
    b.iconKind = "legacy"
  else
    -- a plain icon (no -Up/-Down): thin border behind it, the icon inset by 1 px, darkened when pushed
    local ring = b:CreateTexture(nil, "BACKGROUND")
    ring:SetAllPoints(b)
    ring:SetColorTexture(0.45, 0.45, 0.45, 1)
    b.ring = ring
    b:SetNormalTexture(spec.tex)
    b:SetPushedTexture(spec.tex)
    local nt, pt = b:GetNormalTexture(), b:GetPushedTexture()
    for _, t in ipairs({ nt or false, pt or false }) do
      if t then
        t:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", b, "TOPLEFT", 1, -1)
        t:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -1, 1)
      end
    end
    if pt then pt:SetVertexColor(0.6, 0.6, 0.6) end
    b.iconKind = "icon"
  end
  b.iconSpec = spec
  return b.iconKind
end

-- On/off look: off = dimmed and desaturated, grey border; on = full colour, gold border.
function UI.SetIconOn(b, on)
  if not b then return end
  b.iconOn = on and true or false
  local t = b:GetNormalTexture()
  if t then
    t:SetDesaturated(not on)
    if on then t:SetVertexColor(1, 1, 1) else t:SetVertexColor(0.7, 0.7, 0.7) end
  end
  if b.ring then
    if on then b.ring:SetColorTexture(1, 0.82, 0, 1) else b.ring:SetColorTexture(0.45, 0.45, 0.45, 1) end
  end
end

function UI:UpdateControls()
  local f = self.frame
  if not f or not self.controls then return end
  local over = f.IsMouseOver and f:IsMouseOver() and true or false
  for _, b in ipairs(self.controls) do b:SetShown(over) end
  local due = self:UpdateCleanBadge()
  UI.SetIconOn(self.profBtn, self.profShown) -- #153: the professions icon shows whether the panel is up
  -- #142: the icons sit on the NOW card's top border, right of its caption. #86: with quests worth dropping, the
  -- clean-up button and its count stay at the border's right end without the mouse over the window.
  local cb = self.cleanBtn
  if cb then
    cb:ClearAllPoints()
    if over or not due then
      cb:SetPoint("RIGHT", self.profBtn, "LEFT", -2, 0)
    else
      cb:SetPoint("RIGHT", f, "TOPRIGHT", -8, UI.LAYOUT_FULL.captions.now)
    end
    cb:SetShown(over or due)
  end
  self:UpdateOverrideChip()
end

-- #167: the chip's text, colour and place. Left of the clean-up icon when that shows (hovered, or with a
-- count), else at the border's right end; never over the icons.
function UI:UpdateOverrideChip()
  local chip, fs, f = self.overrideChip, self.overrideChipText, self.frame
  if not (chip and fs and f) then return end
  local text, color, list = nil, nil, nil
  if DR.Overrides then
    local ok, a, b, c = pcall(DR.Overrides.Chip)
    if ok then text, color, list = a, b, c end
  end
  if not text then
    chip:Hide()
    self.overrideChipList = nil
    return
  end
  fs:SetText("|cff" .. tostring(color) .. text .. "|r")
  local w = (fs.GetStringWidth and tonumber(fs:GetStringWidth())) or (6 * #text)
  chip:SetWidth(w + 10)
  chip:ClearAllPoints()
  local cb = self.cleanBtn
  if cb and cb.IsShown and cb:IsShown() then
    chip:SetPoint("RIGHT", cb, "LEFT", -4, 0)
  else
    chip:SetPoint("RIGHT", f, "TOPRIGHT", -8, UI.LAYOUT_FULL.captions.now)
  end
  chip:Show()
  self.overrideChipList = list
end

-- #86: the number on the clean-up button: 3+ candidates or the log within 3 of its cap.
function UI:UpdateCleanBadge()
  local b = self.cleanBadge
  if not b then return end
  local n, show = 0, false
  if DR.Waste and DR.Waste.CleanupBadge and DR.Nav and DR.Nav.route then
    local ok, a, s = pcall(DR.Waste.CleanupBadge, DR.Nav)
    if ok then n, show = a, s end
  end
  b:SetText(tostring(n))
  b:SetShown(show)
  return show
end

function UI:SetShown(on)
  settings().navHidden = not on
  self:Create() -- (#1012: also finishes one under way)
  self.frame:SetShown(on)
  if on then self:Refresh() else self:ApplyQuestItem() end -- hides the quest item button too
  self:ApplyProfButtons()
end

function UI:Toggle()
  self:Create() -- (#1012: also finishes one under way)
  self:SetShown(not self.frame:IsShown())
end

-- #177: with /dr debug on, each part is a section of /dr perf ("window: rows", "window: fit rows", ...); a plain call
-- otherwise.
local function refreshButtons(self, rows)
  self:UpdateOverrideChip() -- #167
  self.buffShown = rows.buffKind == "xpbuff" -- #143: XPBuff.lua's button on the buff row
  self:SetQuestItem(rows.useItem, rows.hearthRow, self.buffShown, rows.itemRow) -- then: the buff, next and tip rows' widths
  if self.BigItemUpdate then self:BigItemUpdate() end -- #740: the big quest item button
  self:SetRadarSkull(rows.radarSkull) -- #156: the skull button at the "Seen:" title's end (the title's width)
  self:ApplyLFG(rows.tipIsAnswer == "group") -- #70: the LFG button takes the tip row's right end
  self:ApplyTipX(UI.offerKey ~= nil) -- new #106: so does the x of a refusable offer
end
local function fitHead(self, rows)
  local fs = self.rows and self.rows.head
  if not fs then return end
  local cap
  if type(rows.eta) == "table" and #rows.eta > 0 then
    -- new #78: the arrival's forms, the longest that fits the caption (measured again only when they change)
    local forms = UI.XPCaptionForms(rows)
    local sig = table.concat(forms, "\n")
    if sig ~= self.headSig or not self.headCap then
      self.headSig = sig
      self.headCap = UI.FitText(forms, (self.rowW and self.rowW.head) or UI.CARD_W - 16, nil, nil, function(t)
        fs:SetText(t)
        if t == "" then return 0 end
        local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth()
        return type(w) == "number" and w or nil
      end)
    end
    cap = self.headCap
  else
    self.headSig, self.headCap = nil, nil
    cap = UI.XPCaption(rows) -- #142: the xp card's caption
  end
  if fs:GetText() ~= cap then fs:SetText(cap) end -- #177: only a new text
end
UI._.fitHead = fitHead
local function fitRows(self, rows)
  self:DrawNext(rows) -- #1343: the step rows grouped by zone
  local grouped = self.nextFit and self.nextFit.rows or {}
  for _, l in ipairs(LAYOUT) do
    local key = l[1]
    local text = rows[key] or ""
    if key == "head" then
      fitHead(self, rows)
    elseif not grouped[key] then
      local forms = { text }
      for _, f in ipairs(rows.short and rows.short[key] or {}) do forms[#forms + 1] = f end
      if key == "tip" and text ~= "" then
        for k, f in ipairs(forms) do forms[k] = "|cff" .. (rows.tipColor or "9a9a9a") .. f .. "|r" end
      end
      self:FitRow(key, forms, rows.tips and rows.tips[key])
      if self.strike and self.strike[key] or (rows.dqStrike and rows.dqStrike[key]) then
        self:StrikeRow(key, rows.dqStrike and rows.dqStrike[key] and text ~= "")
      end
    end
  end
end
-- #524: a struck-through row (a done dungeon quest): font strings have none, so a 1 px grey line across the text
function UI:StrikeRow(key, on)
  local fs = self.rows and self.rows[key]
  if not fs then return end
  self.strike = self.strike or {}
  local t = self.strike[key]
  local par = not t and on and fs.GetParent and fs:GetParent() -- nil: a row not parented yet
  if par and par.CreateTexture then
    t = par:CreateTexture(nil, "OVERLAY")
    t:SetColorTexture(0.6, 0.6, 0.6, 0.9)
    t:SetHeight(1)
    t:SetPoint("LEFT", fs, "LEFT", 14, 0) -- past the check mark
    self.strike[key] = t
  end
  if not t then return end
  local w = on and fs.GetStringWidth and fs:GetStringWidth()
  if type(w) == "number" and w > 16 then
    if fs.GetWidth and fs:GetWidth() > 0 then w = math.min(w, fs:GetWidth()) end
    t:SetWidth(w - 14)
    t:Show()
  else
    t:Hide()
  end
end
local function drawBars(self, rows)
  local b = rows.bar
  if b and rows.progress then -- #102: "Planning..." / "Recalculating..." with its progress
    b = { scaleMax = 1, you = rows.progress.frac, color = { 0.5, 0.75, 1 }, labels = { rows.progress.label },
      bestOff = false, planning = true }
  end
  -- #143: the level bar always shows your XP; the pace gauge and its label the XP/h (or the plan's progress)
  local okX, xv = pcall(UI.XPBarValues, DR.Nav)
  if okX then self:DrawXPBar(xv) else DR:Error("ui xp bar", xv) end
  if okX and type(xv) == "table" and xv.plan and not (b and b.planning) then -- #1246: the next milestone under the plan's bar
    b = { scaleMax = 1, you = 0, labels = xv.heads or { xv.head or "" }, planning = true, planBar = true }
  end
  if b then
    if not b.planBar then self:DrawPace(b) end
    local lbl = self.barLabel
    -- #177: the labels measured again only when they changed (each try is a SetText and a measure in the game)
    -- #1420: the row under the bar says the level-up time (UI.BarLabels); the XP/h readouts are the bar's hover
    local labels = b.planBar and b.labels or UI.BarLabels(rows) or { "" }
    local lsig = table.concat(labels, "\n")
    if lsig ~= self.barLabelSig or not self.barText then
      self.barLabelSig = lsig
      self.barText = UI.FitLabel(labels, UI.LABEL_W, function(t)
        lbl:SetText(t)
        return lbl.GetUnboundedStringWidth and lbl:GetUnboundedStringWidth()
      end)
      lbl:SetText(self.barText)
    elseif lbl:GetText() ~= self.barText then
      lbl:SetText(self.barText)
    end
    self.barValues = b
  end
end
UI._.drawBars = drawBars

-- new #114: UI.Hold() / UI.Release(): the refreshes asked in between are one, made at the last Release (a live plan's
-- install asks for three in one frame). Release on every path: Replan:LiveDone releases after a pcall.
-- #203: Release(true) leaves the refresh to the next frame (UI.due, UI.RefreshDue); true when one is due.
function UI.Hold() UI.held = (UI.held or 0) + 1 end
function UI.Release(later)
  UI.held = math.max(0, (UI.held or 1) - 1)
  if UI.held == 0 and UI.heldAsk then
    UI.heldAsk = nil
    if later then
      UI.due = true
      return true
    end
    UI:Refresh()
  end
  return false
end
-- #203: the refresh a Release(true) left, unless one ran since. #234: made in slices (UI:Soon) where it can be
function UI.RefreshDue()
  if UI.due then UI:Soon() end
  UI.due = nil
end

UI.SLOW_SEC = 20

-- #234: the window's refresh in slices. UI:Soon() makes it in a coroutine run a slice a frame (C_Timer.After(0)):
-- UI.Slice() between its parts yields once UI.SLICE_MS of the game's clock is spent, and the drawing starts in a frame
-- of its own. The window shows what it showed meanwhile. UI:Refresh() stays whole (clicks, events, tests).
UI.SLICE_MS = 4
local build -- the refresh in slices under way: { co, t0, again, byT, at, memo }
local function sliceable()
  if UI.sliceOff or not (debugprofilestop and C_Timer and C_Timer.After) then return false end
  local co, main = coroutine.running()
  return co == nil or main == true
end
-- a slice's end (no-op outside the sliced refresh); force: yield whatever the clock says (the drawing's own frame)
function UI.Slice(force)
  local b = build
  if not (b and b.co) or coroutine.running() ~= b.co then return end
  local t = debugprofilestop and debugprofilestop()
  if not force and (not t or t - (b.t0 or t) < UI.SLICE_MS) then return end
  -- (the build's quest answers stay its own: put away while other frames run)
  local N = DR.Nav
  if N then b.memo, N.qMemo = N.qMemo, nil end
  coroutine.yield()
  if N then N.qMemo, b.memo = b.memo, nil end
end
function UI.Building() return build ~= nil end
function UI.InSlices(co) return build ~= nil and build.co == co end
UI.Sliceable = sliceable
-- #1012: the login's first refresh (b.first) is drawn see-through; it shows when it ends or is dropped
local function endFirst(b)
  if b and b.first and UI.frame then UI.frame:SetAlpha(1) end
end

-- the refresh: the rows (UI.BuildRows), then the drawing; slices between the parts when sliced
local function whole(self)
  local T = DR.Perf and DR.Perf.T() or function(_, fn, ...) return fn(...) end
  -- new #114: the quests' turned-in and in-the-log answers asked of the game once per build (Nav.qMemo)
  local N = DR.Nav
  if UI.SigTake then UI.SigTake(N) end -- #1009: the inputs this build reads
  local own = not N.qMemo
  if own then N.qMemo = {} end
  local okR, rows
  if build and coroutine.running() == build.co then
    okR, rows = true, T("window: rows", UI.SigRows or UI.BuildRows, N) -- (an error ends the coroutine: no pcall to yield across)
  else
    okR, rows = pcall(T, "window: rows", UI.SigRows or UI.BuildRows, N)
  end
  if own then N.qMemo = nil end
  if not okR then error(rows, 0) end
  UI.Slice(true)
  self.last = rows
  T("window: place cards", self.PlaceCards, self, rows, GetTime()) -- #140/#142: first: which rows have a slot, and where
  T("window: buttons", refreshButtons, self, rows)
  T("window: badges", self.PlaceBadges, self, rows) -- #150: the 2nd / 3rd / 4th badges, the step rows' text beside them
  UI.Slice()
  T("window: fit rows", fitRows, self, rows)
  T("window: cards", self.DrawCards, self) -- #142: the top borders leave room for the captions as they read now
  if self.StripRefresh then T("window: strip", self.StripRefresh, self) end -- #1234
  self.tipIsAnswer = rows.tipIsAnswer == true
  self.tipKind = rows.tipIsAnswer
  if DR.XPBuff then T("window: xp buff button", DR.XPBuff.ApplyButton, DR.XPBuff) end -- #77: its secure button (#143)
  T("window: bars", drawBars, self, rows)
  UI.Slice()
  T("window: controls", self.UpdateControls, self)
  -- The bag marks and the profession rows depend on what DR.Gen counts: repaint when a counter moved, else at most every
  -- UI.SLOW_SEC (the in-game cost of both is 60-80 ms; #2). #234: each in a slice of its own when sliced.
  local now = GetTime()
  local gk = DR.Gen and DR.Gen.Key() or ""
  local bt, pt = now - (self.bagT or 0), now - (self.profT or 0)
  if bt >= 5 and (gk ~= self.bagKey or bt >= UI.SLOW_SEC) then
    self.bagT, self.bagKey = now, gk
    UI.Slice(true)
    T("window: bags", self.RepaintBags, self)
  end
  if self.profDue or (pt >= 5 and (gk ~= self.profKey or pt >= UI.SLOW_SEC)) then
    self.profT, self.profKey, self.profDue = now, gk, nil -- (#1012 profDue: the login's rows, left to this part)
    UI.Slice(true)
    T("window: professions", self.RefreshProf, self)
  end
  UI.Slice()
  local okH, errH = pcall(T, "window: here tile", self.HereTick, self, now)
  if not okH then DR:Error("ui here", errH) end
  UI.Slice(true) -- (#234: the dungeon tile in a frame of its own: about 6 client-ms on 5.1)
  local okD, errD = pcall(T, "window: dungeon tile", self.DungeonTick, self, now) -- #173
  if not okD then DR:Error("ui dungeon card", errD) end
end

function UI:Refresh()
  if (UI.held or 0) > 0 then UI.heldAsk = true return end
  UI.due = nil
  if build and coroutine.running() == build.co then return end -- (asked from inside the sliced one: that one is it)
  -- #1012: the login's events during the first one: it again after it, never a whole one in their frame
  if build and build.first and self.frame and self.frame:IsShown() then build.again = true return end
  endFirst(build)
  build = nil -- (this one is newer than a sliced one under way)
  local f = self.frame
  if not f or not f:IsShown() or not DR.Nav then return end
  whole(self)
end

-- #1020: what the rows show of a plan's progress (its phase line, the bar on or off, Recalculating); WindowSig's too
function UI.ProgressKey(N)
  local RP, Pl = DR.Replan, DR.Plan
  local st = not N.route and RP.LiveState and RP:LiveState() or nil
  local frac = RP:Progress()
  return tostring(st and st.phase) .. (frac and "|bar" or "|") .. (RP.Busy and RP:Busy() and "|busy" or "|")
    .. (Pl and Pl.Busy and Pl.Busy() and "|plan" or "")
end
-- #1020: a plan's progress: the bar redrawn on the rows as built; rebuilt in slices (UI:Soon, never in the plan's frame)
-- when what the rows show of the plan moved (phase line, bar on or off, Recalculating). A sliced one under way draws first.
function UI:RefreshProgress()
  local rows, RP, f, N = self.last, DR.Replan, self.frame, DR.Nav
  if not (f and f:IsShown() and N) or build then return end
  if (UI.held or 0) > 0 or type(rows) ~= "table" or not (RP and RP.Progress) then return self:Soon() end
  local frac, label = RP:Progress()
  local key = UI.ProgressKey(N)
  if key ~= self.progKey or (frac and not rows.progress) then
    self.progKey = key
    return self:Soon()
  end
  local p = rows.progress
  if not (frac and p) then return end
  label = tostring(label)
  if p.frac == frac and p.label == label then return end
  p.frac, p.label = frac, label
  drawBars(self, rows)
end

-- #234: one frame of the sliced refresh -> true while one is under way. by: who drives it ("timer", or the live plan's
-- frames after an install): a frame the other one ran a slice in does not run another.
local kick
function UI.BuildStep(by)
  local b = build
  if not b then return false end
  local f = UI.frame
  if not f or not f:IsShown() or not DR.Nav then endFirst(b) build = nil return false end
  local now = GetTime()
  if b.byT and b.byT ~= by and b.at == now then return true end
  b.byT, b.at = by, now
  local N = DR.Nav
  local saved = N.qMemo
  N.qMemo = nil
  b.t0 = debugprofilestop and debugprofilestop() or nil
  local ok, err
  if b.first then -- #1012: each slice of the login's first refresh timed (n = its slices, slowest = the worst frame)
    ok, err = DR.Perf.Step("UI:Refresh (first, a slice)", coroutine.resume, b.co)
  else
    ok, err = coroutine.resume(b.co)
  end
  N.qMemo = saved
  if not ok or coroutine.status(b.co) == "dead" then
    if build == b then endFirst(b) build = nil end
    if not ok then error(err, 0) end
    if b.again then UI:Soon() end
  end
  return build ~= nil
end
local send = DR.StepChain("window slices", function()
  UI.kicked = nil
  if UI.BuildStep("timer") then kick() end
end)
function kick()
  local now = GetTime()
  if UI.kicked and now - (UI.kickT or -1e9) < 1 and now >= (UI.kickT or 0) then return end -- (a lost step: again)
  local again = UI.kicked
  UI.kicked, UI.kickT = true, now
  send(0, again)
end
-- the nav tick's refresh (and an install's): in slices from the next frame on; one asked meanwhile follows it
function UI:Soon()
  if not sliceable() then return self:Refresh() end
  if (UI.held or 0) > 0 then UI.heldAsk = true return end
  UI.due = nil
  if build then
    build.again = true
    kick()
    return
  end
  local f = self.frame
  if not f or not f:IsShown() or not DR.Nav then return end
  build = { co = coroutine.create(function() whole(UI) end) }
  kick()
end
-- #1012: the login's first refresh (UI:Create's last part): in slices, see-through until its last one (the rows, cards
-- and tiles appear together, as from one whole refresh); whole where it cannot be sliced
function UI:FirstRefresh()
  local f = self.frame
  if build or (UI.held or 0) > 0 or not (sliceable() and f and f:IsShown() and DR.Nav) then
    return DR.Perf.Step("UI:Refresh (first)", self.Refresh, self)
  end
  UI.due = nil
  f:SetAlpha(0)
  build = { co = coroutine.create(function() whole(UI) end), first = true }
  kick()
end


-- #138: DingRush's own yes / no dialog (Esc closes it as No). Never the game's shared popups: an addon's dialog there
-- taints the frame the death popup reuses, and "Release Spirit" fails (ADDON_ACTION_FORBIDDEN). One frame, reused;
-- a new question replaces an open one (that one counts as No). Returns the frame.
function UI:Confirm(text, onYes, onNo, yesText, noText)
  local f = self.confirmFrame
  if not f then
    f = CreateFrame("Frame", "DingRushConfirm", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(380, 140)
    f:SetPoint("TOP", UIParent, "TOP", 0, -160)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    backdrop(f)
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.text:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -16)
    f.text:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -16)
    f.text:SetJustifyH("LEFT")
    local function button(x)
      local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
      b:SetSize(110, 22)
      b:SetPoint("BOTTOM", f, "BOTTOM", x, 12)
      return b
    end
    f.yes, f.no = button(-60), button(60)
    f.yes:SetScript("OnClick", function() UI:ConfirmAnswer(true) end)
    f.no:SetScript("OnClick", function() UI:ConfirmAnswer(false) end)
    -- hidden any other way (Esc): No
    f:SetScript("OnHide", function() UI:ConfirmAnswer(false) end)
    -- Esc: the addon frame's name in UISpecialFrames (the drop popup does the same)
    if type(_G.UISpecialFrames) == "table" then table.insert(_G.UISpecialFrames, "DingRushConfirm") end
    f:Hide()
    self.confirmFrame = f
  end
  if f.onYes or f.onNo then self:ConfirmAnswer(false) end
  f.onYes, f.onNo = onYes, onNo
  f.text:SetText(tostring(text or ""))
  f.yes:SetText(yesText or YES or "Yes")
  f.no:SetText(noText or NO or "No")
  local h = f.text.GetStringHeight and tonumber(f.text:GetStringHeight()) or nil
  f:SetHeight(max(90, (h or 60) + 64))
  f:Show()
  return f
end

-- The dialog's answer: hides it and runs onYes or onNo once (an error is recorded, not thrown).
function UI:ConfirmAnswer(yes)
  local f = self.confirmFrame
  if not f then return end
  local cb = yes and f.onYes or f.onNo
  f.onYes, f.onNo = nil, nil
  if f:IsShown() then f:Hide() end
  if type(cb) == "function" then
    local ok, err = pcall(cb)
    if not ok then DR:Error("ui confirm", err) end
  end
end

-- Confirm before mailing: who gets it and what goes (12 names, then "and N more"), each with why (#172: held for
-- a later level or skill, to sell on the AH), and the postage.
function UI.MailConfirmText(offer)
  if type(offer) ~= "table" or type(offer.items) ~= "table" then return "" end
  local names = {}
  for k, it in ipairs(offer.items) do
    if k > 12 then names[#names + 1] = format("and %d more", #offer.items - 12) break end
    local n = it.count and it.count > 1 and format("%s x%d", tostring(it.name), it.count) or tostring(it.name)
    if it.why and it.kind ~= "mats" then n = n .. " (" .. tostring(it.why) .. ")" end
    names[#names + 1] = n
  end
  local post = DR.Nav and DR.Nav.MailPostage and DR.Nav.MailPostage(offer) or 0
  local fm = DR.Nav and DR.Nav.FmtMoney or tostring
  -- new #115: several alts in one run: the Yes is the consent to every letter, so each recipient is named with its items
  if type(offer.recipients) == "table" and #offer.recipients > 1 then
    local blocks = {}
    for _, who in ipairs(offer.recipients) do
      local l = {}
      for _, it in ipairs(offer.items) do
        if (it.to or offer.to) == who then
          local n = it.count and it.count > 1 and format("%s x%d", tostring(it.name), it.count) or tostring(it.name)
          if it.why and it.kind ~= "mats" then n = n .. " (" .. tostring(it.why) .. ")" end
          l[#l + 1] = "  " .. n
        end
      end
      blocks[#blocks + 1] = who .. ":\n" .. table.concat(l, "\n")
    end
    return format("DingRush: mail these to %s?\n\n%s\n\nPostage: %s", table.concat(offer.recipients, " and "),
      table.concat(blocks, "\n"), fm(post))
  end
  return format("DingRush: mail these to %s?\n\n%s\n\nPostage: %s", tostring(offer.to), table.concat(names, "\n"), fm(post))
end

function UI:ConfirmMail(offer)
  if type(offer) ~= "table" or type(offer.items) ~= "table" then return end
  return self:Confirm(UI.MailConfirmText(offer),
    function() if DR.Nav then DR.Nav:MailStart(offer) end end,
    function() if DR.AdviceSkip then DR:AdviceSkip("mail:" .. tostring(offer.to)) end end) -- No: skip for now (new #106)
end

-- The drop popup's text (pure, tested headless): the off-route list, or (#68) one block per quest
-- with why it's safe to drop, at most Waste.POPUP_MAX blocks, then "and N more".
function UI.DropPopupText(offer)
  if type(offer) ~= "table" then return "" end
  if offer.blocks and DR.Waste then
    return "DingRush: abandon these quests? Not worth the time now.\n\n" .. DR.Waste.PopupText(offer)
  end
  return "DingRush: abandon these quests? They aren't on your route.\n\n" .. table.concat(offer.names or {}, "\n")
end

-- Confirm before abandoning: list exactly which quests go (and why, #68).
function UI:ConfirmDrop(offer)
  if type(offer) == "table" and offer.blocks and DR.Waste and DR.Waste.PopupOpen and DR.Waste.PopupOpen(offer) then
    return -- #73: the paged popup with a checkbox and a Drop button per quest
  end
  if type(offer) ~= "table" then return end
  local ids = offer.ids
  return self:Confirm(UI.DropPopupText(offer),
    function() if DR.Nav then DR.Nav:DropQuests(ids) end end,
    function()
      if DR.AdviceSkip then DR:AdviceSkip("drop") end -- No: skip for now (new #106)
      if DR.Waste and type(ids) == "table" then DR.Waste:Decline(ids) end -- #68: quiet for a while
    end)
end

