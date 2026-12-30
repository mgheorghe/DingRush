-- UI, part 6/12 (#153): the XP card's level bar and pace gauge (#143), UI:Create.
local _, DR = ...
local UI = DR.UI
local floor, max, min = math.floor, math.max, math.min
-- #153: the earlier parts' locals (UI._)
local WIDTH, HEIGHT, INNER, DOT, settings = UI._.WIDTH, UI._.HEIGHT, UI._.INNER, UI._.DOT, UI._.settings
local LAYOUT, ROW_X, ROW_W, layoutY, draggable = UI._.LAYOUT, UI._.ROW_X, UI._.ROW_W, UI._.layoutY, UI._.draggable
-- #143: the XP card's level bar and pace gauge (design: UI.XPBarValues). Textures from media/ (tools/xp_bar.py);
-- a new texture file needs a full game restart, not a /reload.
UI.LABEL_W = INNER - UI.PACE_W - 8
do
  local MEDIA = "Interface\\AddOns\\DingRush\\media\\"
  local SLICE = { { 0, 0.125 }, { 0.125, 0.875 }, { 0.875, 1 } } -- 64 x 16 art: 8 texels a round end
  local GLOW = 26

  function UI:CreateXPBar(f)
    local W, H = UI.XPBAR_W, UI.XPBAR_H
    local bar = CreateFrame("Frame", nil, f)
    bar:SetPoint("TOPLEFT", f, "TOPLEFT", 10, UI.LAYOUT_FULL.bar) -- UI:ApplyLayout moves it
    bar:SetSize(W, H)
    local function slices(layer, sub, file)
      local t = {}
      for k = 1, 3 do
        local x = bar:CreateTexture(nil, layer, nil, sub)
        x:SetTexture(MEDIA .. file)
        x:SetTexCoord(SLICE[k][1], SLICE[k][2], 0, 1)
        x:Hide()
        t[k] = x
      end
      return t
    end
    local c = UI.XPBAR_COLOR
    bar.track = slices("BACKGROUND", 2, "XPBarTrack")
    bar.rested = slices("ARTWORK", 1, "XPBarFill")
    for _, x in ipairs(bar.rested) do x:SetVertexColor(c.rested[1], c.rested[2], c.rested[3], c.rested[4]) end
    bar.fill = slices("ARTWORK", 2, "XPBarFill")
    for _, x in ipairs(bar.fill) do x:SetVertexColor(c.fill[1], c.fill[2], c.fill[3], 1) end
    local glow = bar:CreateTexture(nil, "OVERLAY", nil, 1)
    glow:SetTexture(MEDIA .. "XPBarGlow")
    if glow.SetBlendMode then glow:SetBlendMode("ADD") end
    glow:SetVertexColor(c.glow[1], c.glow[2], c.glow[3], c.glow[4])
    glow:SetSize(GLOW, GLOW)
    glow:Hide()
    bar.glow = glow
    local spark = bar:CreateTexture(nil, "OVERLAY", nil, 2)
    spark:SetColorTexture(0.88, 0.94, 1, 0.9)
    spark:SetSize(1, H - 4)
    spark:Hide()
    bar.spark = spark
    local text = bar:CreateFontString(nil, "OVERLAY", "DingRushBarFont")
    text:SetPoint("CENTER", bar, "CENTER", 0, 0)
    text:SetJustifyH("CENTER")
    if text.SetWordWrap then text:SetWordWrap(false) end
    bar.text = text
    self.bar = bar
    -- the pace gauge: track, the plan's P10-P90 strip, your XP/h, the plan and median markers, best
    local g = CreateFrame("Frame", nil, f)
    g:SetSize(UI.PACE_W, UI.PACE_H)
    g:SetPoint("TOPLEFT", f, "TOPLEFT", 10 + INNER - UI.PACE_W, UI.LAYOUT_FULL.pace)
    local function ctex(layer, sub, r, gg, bb, a)
      local t = g:CreateTexture(nil, layer, nil, sub)
      t:SetColorTexture(r, gg, bb, a)
      return t
    end
    g.track = ctex("BACKGROUND", 1, 1, 1, 1, 0.16)
    g.track:SetAllPoints(g)
    g.band = ctex("BORDER", 1, 1, 0.82, 0.25, 0.28)
    g.band:Hide()
    g.you = ctex("ARTWORK", 1, 1, 1, 1, 1)
    g.you:Hide()
    local function marker(r, gg, bb)
      local m = g:CreateTexture(nil, "OVERLAY", nil, 2)
      m:SetTexture(MEDIA .. "XPBarMarker")
      m:SetVertexColor(r, gg, bb, 1)
      m:SetSize(8, 7)
      m:Hide()
      local l = ctex("OVERLAY", 1, r, gg, bb, 1)
      l:SetSize(1, UI.PACE_H + 2)
      l:Hide()
      return { tri = m, line = l }
    end
    g.marks = { plan = marker(1, 0.82, 0.25), median = marker(0.85, 0.85, 0.85) }
    g.best = ctex("OVERLAY", 1, 0.38, 0.82, 1, 1)
    g.best:SetSize(1, UI.PACE_H + 4)
    g.best:Hide()
    local off = g:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    off:SetPoint("LEFT", g, "RIGHT", 1, 0)
    off:SetText("|cff60d0ff>|r") -- best is past the right end
    off:Hide()
    self.bestOff = off
    self.pace = g
  end

  -- three slices (round ends) over x .. x + w of the bar, h high; hidden when w < 1
  local function slice3(bar, t, x, w, h)
    if w < 1 then
      for k = 1, 3 do t[k]:Hide() end
      return
    end
    local cap = min(floor(h / 2), floor(w / 2))
    local mid = w - 2 * cap
    local top = -floor((UI.XPBAR_H - h) / 2)
    local function put(tex, px, pw)
      if pw < 1 then tex:Hide() return end
      tex:ClearAllPoints()
      tex:SetPoint("TOPLEFT", bar, "TOPLEFT", px, top)
      tex:SetSize(pw, h)
      tex:Show()
    end
    put(t[1], x, max(cap, 1))
    put(t[2], x + cap, mid)
    put(t[3], x + cap + mid, cap)
  end

  -- #1246: a plan bar's milestone ticks at fractions xs of width W (done ones gold, the rest grey); the pool grows
  local pools = setmetatable({}, { __mode = "k" }) -- (by bar: a frame answers every unknown field in the harness)
  function UI.TickPool(bar) return pools[bar] end
  function UI.DrawTicks(bar, xs, done, W)
    pools[bar] = pools[bar] or {}
    local pool = pools[bar]
    xs = type(xs) == "table" and xs or {}
    for k = 1, math.max(#xs, #pool) do
      local t = pool[k]
      local x = xs[k]
      if x and not t then
        t = { tri = bar:CreateTexture(nil, "OVERLAY", nil, 3), line = bar:CreateTexture(nil, "OVERLAY", nil, 3) }
        t.tri:SetTexture(MEDIA .. "XPBarMarker")
        t.tri:SetSize(8, 7)
        t.line:SetColorTexture(1, 1, 1, 1)
        t.line:SetSize(1, UI.XPBAR_H)
        pool[k] = t
      end
      if t and x then
        local px = floor(max(0, min(1, x)) * W + 0.5)
        local c = done and done[k] and { 1, 0.82, 0.25 } or { 0.8, 0.8, 0.8 }
        t.tri:SetVertexColor(c[1], c[2], c[3], 1)
        t.line:SetVertexColor(c[1], c[2], c[3], 0.9)
        t.tri:ClearAllPoints()
        t.tri:SetPoint("BOTTOM", bar, "TOPLEFT", px, -2)
        t.line:ClearAllPoints()
        t.line:SetPoint("CENTER", bar, "LEFT", px, 0)
        t.tri:Show()
        t.line:Show()
      elseif t then
        t.tri:Hide()
        t.line:Hide()
      end
    end
  end

  -- the level bar for UI.XPBarValues v: track, rested (from under the fill's round end), fill, glow and
  -- spark at the leading edge, the numbers. Keeps v and the segments (self.xpValues, self.xpSeg).
  function UI:DrawXPBar(v)
    local bar = self.bar
    if not (bar and bar.fill and type(v) == "table") then return end
    local sig = v.sigx or UI.Sig(v) -- #177: the same values as painted: nothing to do (#1246: a plan bar's own sig)
    if sig == self.xpSig then return end
    self.xpSig = sig
    local W, H = UI.XPBAR_W, UI.XPBAR_H
    local seg = UI.BarSegments(v, W)
    slice3(bar, bar.track, 0, W, H)
    local cap = floor(H / 2)
    local rx = max(0, seg.rested.x - cap)
    slice3(bar, bar.rested, rx, seg.rested.w > 0 and (seg.rested.x + seg.rested.w - rx) or 0, H - 2)
    slice3(bar, bar.fill, 0, seg.fill.w, H)
    if seg.spark then
      bar.glow:ClearAllPoints()
      bar.glow:SetPoint("CENTER", bar, "LEFT", seg.spark, 0)
      bar.glow:Show()
      bar.spark:ClearAllPoints()
      bar.spark:SetPoint("CENTER", bar, "LEFT", seg.spark - 1, 0)
      bar.spark:Show()
    else
      bar.glow:Hide()
      bar.spark:Hide()
    end
    UI.DrawTicks(bar, v.ticks, v.tickDone, W)
    local text = tostring(v.text or "")
    if v.restText then text = text .. "|cffaaccff" .. DOT .. v.restText .. "|r" end
    bar.text:SetText(text)
    self.xpValues, self.xpSeg, self.xpText = v, seg, text
  end

  -- the pace gauge for UI.BarValues b (or the plan's progress while planning). Keeps the marks (self.paceMarks).
  function UI:DrawPace(b)
    local g = self.pace
    if not (g and type(b) == "table") then return end
    local sig = UI.Sig(b) -- #177: the same values as painted: nothing to do
    if sig == self.paceSig then return end
    self.paceSig = sig
    local m = UI.PaceMarks(b, UI.PACE_W)
    if m.you >= 1 then
      g.you:ClearAllPoints()
      g.you:SetPoint("TOPLEFT", g, "TOPLEFT", 0, 0)
      g.you:SetSize(m.you, UI.PACE_H)
      local col = b.color or { 1, 1, 1 }
      g.you:SetColorTexture(col[1], col[2], col[3], 1)
      g.you:Show()
    else
      g.you:Hide()
    end
    if m.band and not b.planning then
      g.band:ClearAllPoints()
      g.band:SetPoint("TOPLEFT", g, "TOPLEFT", m.band.x, 0)
      g.band:SetSize(m.band.w, UI.PACE_H)
      g.band:Show()
    else
      g.band:Hide()
    end
    for name, mk in pairs(g.marks) do
      local x = (not b.planning) and m[name] or nil
      if x then
        mk.tri:ClearAllPoints()
        mk.tri:SetPoint("BOTTOM", g, "TOPLEFT", x, -1)
        mk.tri:Show()
        mk.line:ClearAllPoints()
        mk.line:SetPoint("CENTER", g, "LEFT", x, 0)
        mk.line:Show()
      else
        mk.tri:Hide()
        mk.line:Hide()
      end
    end
    if m.best and not b.planning then
      g.best:ClearAllPoints()
      g.best:SetPoint("CENTER", g, "LEFT", m.best, 0)
      g.best:Show()
    else
      g.best:Hide()
    end
    if self.bestOff then self.bestOff:SetShown(b.bestOff and not b.planning and true or false) end
    self.paceMarks = m
  end
end

-- #1012: UI:Create's parts in build order, each timed in debug mode as "login: UI:Create <part>". At login (sliced) one
-- part a frame, the window hidden until the last one shows it; UI:Create() while that runs builds the rest now.
local function lineMaker(f)
  return function(font, y, h, width)
    local fs = f:CreateFontString(nil, "OVERLAY", font)
    fs:SetJustifyH("LEFT")
    fs:SetJustifyV("MIDDLE")
    fs:SetPoint("TOPLEFT", f, "TOPLEFT", 10, y)
    fs:SetSize(width or INNER, h)
    if fs.SetWordWrap then fs:SetWordWrap(false) end -- truncate with "..." instead of wrapping
    if fs.SetMaxLines then fs:SetMaxLines(1) end
    return fs
  end
end
local PARTS = {
  { "rows", function(self, f)
    local line = lineMaker(f)
    self.rows, self.rowW = {}, {}
    for _, l in ipairs(LAYOUT) do
      local r = UI.LAYOUT_FULL.rows[l[1]] or UI.LAYOUT_ALL.rows[l[1]]
      self.rows[l[1]] = line(l[2], l[3], l[4], r.w)
      self.rows[l[1]]:SetPoint("TOPLEFT", f, "TOPLEFT", r.x, r.y)
      self.rowW[l[1]] = r.w
    end
  end },
  { "cards", function(self, f) self:CreateCards(f) end },
  { "badges", function(self, f) self:CreateBadges(f) end },
  { "hover", function(self, f)
    -- Hover over a row: its full text when it didn't fit (the tip row's button does the same).
    self.rowHover = {}
    local hoverRows = { "title" } -- (the tip row's hover is its button, below)
    for _, k in ipairs(UI.SHOWN_ROWS) do if k ~= "tip" then hoverRows[#hoverRows + 1] = k end end
    for _, key in ipairs(hoverRows) do
      local setup = key:find("^setup") ~= nil
      local dq = key:find("^dq%d") ~= nil -- #175: a quests tile row
      local dc = key:find("^dc%d") ~= nil -- #1233: the stop card's "I have a group"
      local step = key:find("^next%d*$") ~= nil
      local h = CreateFrame((key == "title" or key == "buff" or key == "dungeon" or setup or dq or dc or step) and "Button" or "Frame", nil, f)
      if key == "what" then -- the lure button (Fishing.lua) sits at the start of this row: leave it the clicks
        h:SetPoint("TOPLEFT", self.rows[key], "TOPLEFT", 20, 0)
        h:SetPoint("BOTTOMRIGHT", self.rows[key], "BOTTOMRIGHT", 0, 0)
      else
        h:SetAllPoints(self.rows[key])
      end
      draggable(h)
      h:SetScript("OnEnter", DR.Safe("nav row tip", function() UI:ShowRowTooltip(key) end))
      h:SetScript("OnLeave", DR.Safe("nav row tip", function() UI:HideRowTooltip() end))
      if key == "title" then -- a click opens the step's quest in the quest log (#52)
        if h.RegisterForClicks then h:RegisterForClicks("LeftButtonUp", "RightButtonUp") end -- new #115: right: boss down
        h:SetScript("OnClick", DR.Safe("nav title click", function(_, button)
          if button == "RightButton" then UI:TitleRightClick() else UI:TitleClick() end
        end))
      end
      if key == "dungeon" then -- #164: a click opens the dungeon guide (/dr dungeon: a plain function)
        if h.RegisterForClicks then h:RegisterForClicks("LeftButtonUp") end
        h:SetScript("OnClick", DR.Safe("nav dungeon click", function() UI:DungeonClick() end))
      end
      if dq then -- #175: a click opens the row's quest in the quest log (a plain call)
        if h.RegisterForClicks then h:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
        h:SetScript("OnClick", DR.Safe("nav quest row click", function(self, button)
          if button == "RightButton" then UI:StepRowMenu(key, self) else UI:QuestRowClick(key) end
        end))
      end
      if step then -- #1397: right-click: "Focus this quest"
        if h.RegisterForClicks then h:RegisterForClicks("RightButtonUp") end
        h:SetScript("OnClick", DR.Safe("nav step menu", function(self) UI:StepRowMenu(key, self) end))
      end
      if dc then
        if h.RegisterForClicks then h:RegisterForClicks("LeftButtonUp") end
        h:SetScript("OnClick", DR.Safe("nav card click", function() UI:DungeonCardClick(key) end))
      end
      if setup then -- #148: click or right-click on a setup row: "Do this now"
        if h.RegisterForClicks then h:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
        h:SetScript("OnClick", DR.Safe("nav setup click", function(self) UI:SetupClick(key, self) end))
      end
      if key == "buff" then -- #143: right-click on the XP buff's row: not for 30 min (the icon uses it)
        if h.RegisterForClicks then h:RegisterForClicks("RightButtonUp") end
        h:SetScript("OnClick", DR.Safe("nav buff click", function(_, button)
          if button == "RightButton" and UI.last and UI.last.buffKind == "xpbuff" and DR.XPBuff then
            DR.XPBuff:Dismiss()
            UI:Refresh()
          end
        end))
      end
      self.rowHover[key] = h
    end
    -- #175: hover on the next card's caption ("ACTIONS", new #38): the rows the tile left out, the guide's skipped quests
    do
      local cap = self.cards and self.cards.next and self.cards.next.caption
      if cap then
        local h = CreateFrame("Frame", nil, f)
        h:SetAllPoints(cap)
        draggable(h)
        h:SetScript("OnEnter", DR.Safe("nav caption tip", function() UI:ShowCaptionTooltip() end))
        h:SetScript("OnLeave", DR.Safe("nav caption tip", function() UI:HideRowTooltip() end))
        self.rowHover.nextCaption = h
      end
    end
    -- #97: hover on the header text (#142: the xp card's caption): how old the route is
    do
      local h = CreateFrame("Frame", nil, f)
      h:SetAllPoints(self.rows.head)
      draggable(h)
      h:SetScript("OnEnter", DR.Safe("nav head tip", function() UI:ShowHeadTooltip() end))
      h:SetScript("OnLeave", DR.Safe("nav head tip", function() UI:HideRowTooltip() end))
      self.rowHover.head = h
    end

  end },
  { "tip buttons", function(self, f)
    -- The tip row doubles as the answer: click to dismiss Claude's answer.
    local tb = CreateFrame("Button", nil, f)
    tb:SetPoint("TOPLEFT", f, "TOPLEFT", ROW_X, layoutY("tip"))
    tb:SetSize(ROW_W, 12)
    if tb.RegisterForClicks then tb:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    tb:SetScript("OnClick", DR.Safe("nav answer", function(_, button)
      local Nav = DR.Nav
      if UI.tipKind == "group" and DR.Group then -- #70: whisper the poster (right-click: not now)
        DR.Group:Click(button)
      elseif UI.tipKind == "live" and DR.Live and DR.Live.OfferClick then -- #85: tracking on; right-click: not now
        DR.Live:OfferClick(button)
      elseif UI.tipKind == "replan" and DR.Replan then -- #89: either click hides the "Route updated" line
        DR.Replan:Dismiss()
      elseif UI.tipKind == "alt" and DR.Replan and DR.Replan.TakeAlt then -- #121: the alternative becomes the route
        if button ~= "RightButton" then DR.Replan:TakeAlt() end
      elseif UI.tipKind == "dungeon" and DR.Dungeon then -- #99: the advice in chat; right-click: boss down / the list
        DR.Dungeon:Click(button)
      elseif button == "RightButton" then
        local me = UI.OfferMenuEntries()
        if me then UI:ShowMenu(UI.tipButton, me) end -- new #106: the same two choices as the x and next
        return -- the other offers take a left-click only
      elseif UI.tipKind == "drop" and Nav and Nav.dropOffer then
        UI:ConfirmDrop(Nav.dropOffer)
      elseif UI.tipKind == "gear" and Nav then
        Nav:EquipOffer(Nav:GearOffer())
      elseif UI.tipKind == "buy" and Nav and Nav.buyOffer then
        Nav:Buy(Nav.buyOffer)
      elseif UI.tipKind == "recipe" and DR.Craft and DR.Craft.BuyMerchantTip then
        DR.Craft:BuyMerchantTip()
      elseif UI.tipKind == "mail" and Nav and Nav.mailOffer then
        UI:ConfirmMail(Nav.mailOffer)
      elseif UI.tipKind == "account" and DR.Account then -- new #89: send, take or the offer's how
        DR.Account.Click(DR.Account, Nav)
      elseif UI.tipKind == "mailnext" and Nav and Nav.MailNext then -- #172: the click sends the next letter
        Nav:MailNext()
      elseif UI.tipIsAnswer and Nav then
        Nav.answer = nil
      elseif DR.Plans.Running() then -- #1334: the plan's line is the way to the plans
        DR.Plans.Menu(tb)
        return
      end
      UI:Refresh()
    end))
    tb:SetScript("OnEnter", DR.Safe("nav row tip", function() UI:ShowRowTooltip("tip") end))
    tb:SetScript("OnLeave", DR.Safe("nav row tip", function() UI:HideRowTooltip() end))
    self.tipButton = tb
    -- #70: "LFG" at the right end of the tip row while it shows a group offer: posts "LFG <quest>" in
    -- LookingForGroup (else General). A plain button: a channel post needs the click's hardware event.
    local lfg = CreateFrame("Button", nil, f)
    lfg:SetSize(UI.LFG_W - 4, 12)
    lfg:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, layoutY("tip"))
    local lt = lfg:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lt:SetAllPoints(lfg)
    lt:SetText("|cff60e0ffLFG|r")
    if lfg.SetFontString then lfg:SetFontString(lt) end
    lfg:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    lfg:SetScript("OnClick", DR.Safe("nav lfg", function()
      if DR.Group then DR.Group:PostLFG() end
      UI:Refresh()
    end))
    lfg:SetScript("OnEnter", DR.Safe("nav lfg tip", function(self)
      local o = DR.Group and DR.Group.offer
      if GameTooltip and o then
        local _, chan = DR.Group.LFGChannel()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        DR.Tip.Title(GameTooltip, "Post to LFG")
        DR.Tip.Row(GameTooltip, "Message", DR.Group.LFGText(o.w))
        DR.Tip.Row(GameTooltip, "Channel", chan or "LookingForGroup")
        GameTooltip:Show()
      end
    end))
    lfg:SetScript("OnLeave", DR.Safe("nav lfg tip", function()
      if GameTooltip then GameTooltip:Hide() end
      UI:UpdateControls()
    end))
    lfg:Hide()
    self.lfgButton = lfg
    -- new #106: "x" at the right end of the tip row while it shows an offer that can be refused: don't offer it again.
    local tx = CreateFrame("Button", nil, f)
    tx:SetSize(UI.TIPX_W - 2, 12)
    tx:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, layoutY("tip"))
    local xt = tx:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    xt:SetAllPoints(tx)
    xt:SetText("|cffff6050x|r")
    if tx.SetFontString then tx:SetFontString(xt) end
    tx:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    tx:SetScript("OnClick", DR.Safe("nav offer x", function()
      UI:BlockOffer()
      UI:Refresh()
    end))
    tx:SetScript("OnEnter", DR.Safe("nav offer x tip", function(self)
      if GameTooltip then
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        DR.Tip.Title(GameTooltip, "Don't offer this again")
        DR.Tip.Row(GameTooltip, "Next", "puts it off for now")
        DR.Tip.Row(GameTooltip, "/dr advice", "lists what is blocked; reset offers it again")
        GameTooltip:Show()
      end
    end))
    tx:SetScript("OnLeave", DR.Safe("nav offer x tip", function()
      if GameTooltip then GameTooltip:Hide() end
      UI:UpdateControls()
    end))
    tx:Hide()
    self.tipXButton = tx

  end },
  { "xp bar", function(self, f)
    local line = lineMaker(f)
    -- #143: the xp card's level bar and pace gauge (UI:CreateXPBar), then the label row left of the gauge
    self:CreateXPBar(f)
    self.barLabel = line("GameFontHighlightSmall", UI.LAYOUT_FULL.label, 12, UI.LABEL_W)
    -- Hover over the bar or its label: what the numbers mean ("~" = uncalibrated).
    local lh = CreateFrame("Frame", nil, f)
    lh:SetPoint("TOPLEFT", f, "TOPLEFT", 10, UI.LAYOUT_FULL.hover.y) -- UI:ApplyLayout moves it (#1206)
    lh:SetSize(INNER, UI.LAYOUT_FULL.hover.h)
    draggable(lh)
    lh:SetScript("OnEnter", DR.Safe("nav bar tip", function(self) UI:ShowBarTooltip(self) end))
    lh:SetScript("OnLeave", DR.Safe("nav bar tip", function()
      if GameTooltip then GameTooltip:Hide() end
      UI:UpdateControls()
    end))
    self.barHover = lh

  end },
  { "controls", function(self, f)
    -- Small controls in the top-right corner, shown only while the mouse is over the
    -- window: the route advances by itself; these are for the odd correction.
    local controls = {}
    self.controls = controls
    -- spec: a texture path (a "<path>-Up/-Down" pair) or a UI.ICONS entry (atlas with a texture fallback)
    local function iconButton(spec, tip, fn)
      local b = CreateFrame("Button", nil, f)
      b:SetSize(16, 16)
      UI.ApplyIcon(b, spec)
      b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
      b:SetScript("OnClick", DR.Safe("nav button " .. tip, fn))
      b:SetScript("OnEnter", DR.Safe("nav tip", function(self)
        if GameTooltip then
          GameTooltip:SetOwner(self, "ANCHOR_TOP")
          DR.Tip.Title(GameTooltip, tip)
          GameTooltip:Show()
        end
      end))
      b:SetScript("OnLeave", DR.Safe("nav tip", function()
        if GameTooltip then GameTooltip:Hide() end
        UI:UpdateControls()
      end))
      controls[#controls + 1] = b
      return b
    end
    local close = iconButton(UI.ICONS.close, "Hide (/dr to show)",
      function() UI:SetShown(false) end)
    local nxt = iconButton(UI.ICONS.next, "Skip for now",
      function()
        UI:SkipOffer() -- new #106: moving on is skip for now
        DR.commands.next("")
      end)
    local skip = iconButton(UI.ICONS.skip, "Don't suggest this again (/dr advice reset undoes it)",
      function()
        local bkey = UI:BlockStep() -- new #106: the step's quest, grind or errand is taken out of the plan for this character
        DR.commands.skip("")
        -- #131: skip past every step of that quest, not onto its turn-in
        local bq = type(bkey) == "string" and tonumber(bkey:match("^step:q:(%d+)$"))
        for _ = 1, 4 do
          local okC, cs = pcall(function() return DR.Nav and DR.Nav.Current and DR.Nav:Current() end)
          if bq and okC and type(cs) == "table" and tonumber(cs.q) == bq then DR.commands.skip("") else break end
        end
      end)
    self.skipButton = skip
    local back = iconButton(UI.ICONS.back, "Previous step (/dr back)",
      function() DR.commands.back("") end)
    close:SetPoint("RIGHT", f, "TOPRIGHT", -8, UI.LAYOUT_FULL.captions.now) -- #142: on the now card's top border
    self.nextButton = nxt
    nxt:SetPoint("RIGHT", close, "LEFT", -2, 0)
    skip:SetPoint("RIGHT", nxt, "LEFT", -2, 0)
    back:SetPoint("RIGHT", skip, "LEFT", -2, 0)
    local prof = iconButton(UI.ICONS.prof, "Professions panel (/dr prof)",
      function() UI:ToggleProf() end)
    local wrong = self:CreateWrongButton(f, back) -- #646, #782: an icon between back and prof
    prof:SetPoint("RIGHT", wrong, "LEFT", -2, 0)
    -- #86: clean up the quest log; the badge is the count of quests worth dropping
    local clean = iconButton(UI.ICONS.clean, "Clean up quest log (/dr cleanup)",
      function() if DR.Waste then DR.Waste.CleanupOpen(DR.Nav) end end)
    -- #1334: the plans without a chat line: the list, import a code, export, stop
    local plans = iconButton(UI.ICONS.plans, "Plans: the list, import a plan code (/dr plans)",
      function(btn) DR.Plans.Menu(btn) end)
    plans:SetPoint("RIGHT", prof, "LEFT", -2, 0)
    self.plansBtn = plans
    clean:SetPoint("RIGHT", plans, "LEFT", -2, 0)
    clean:SetScript("OnEnter", DR.Safe("nav cleanup tip", function(self)
      if GameTooltip and DR.Waste then
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        DR.Waste.CleanupTip(GameTooltip, DR.Nav)
        GameTooltip:Show()
      end
    end))
    local badge = clean:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    badge:SetPoint("BOTTOMRIGHT", clean, "BOTTOMRIGHT", 3, -3)
    badge:SetTextColor(1, 0.6, 0)
    badge:Hide()
    self.cleanBadge, self.cleanBtn, self.profBtn = badge, clean, prof
    -- #167: the override chip, left of the clean-up icon (DR.Overrides in Settings.lua): "D: Gnomeregan" in the
    -- dungeon purple, else "2 overrides". Hover: the list; right-click: clear the one shown. Not one of the
    -- hover-only icons: it stays while an override is active.
    local chip = CreateFrame("Button", nil, f)
    chip:SetHeight(14)
    chip:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    local chipBg = chip:CreateTexture(nil, "BACKGROUND")
    chipBg:SetAllPoints(chip)
    chipBg:SetColorTexture(0, 0, 0, 0.6)
    local chipFs = chip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    chipFs:SetPoint("CENTER", chip, "CENTER", 0, 0)
    chip:SetScript("OnClick", DR.Safe("override chip click", function(_, button)
      local l = UI.overrideChipList
      if button == "RightButton" or (l and l[1].kind == "focus") then DR.Overrides.ClearFirst() end -- #1397: any click
    end))
    chip:SetScript("OnEnter", DR.Safe("override chip tip", function(btn)
      if GameTooltip and DR.Overrides then
        local lines = DR.Overrides.Tip()
        GameTooltip:SetOwner(btn, "ANCHOR_BOTTOMRIGHT")
        DR.Tip.Title(GameTooltip, DR.Tip.TitleOf(lines) or "Active overrides")
        DR.Tip.Lines(GameTooltip, lines)
        GameTooltip:Show()
      end
    end))
    chip:SetScript("OnLeave", DR.Safe("override chip tip", function()
      if GameTooltip then GameTooltip:Hide() end
      UI:UpdateControls()
    end))
    chip:Hide()
    self.overrideChip, self.overrideChipText = chip, chipFs
    f:SetScript("OnEnter", DR.Safe("nav hover", function()
      UI:UpdateControls()
      UI:ShowDeferredTooltip() -- quests held for later, with the reason
    end))
    f:SetScript("OnLeave", DR.Safe("nav hover", function()
      UI:UpdateControls()
      if UI.deferTip and GameTooltip then GameTooltip:Hide() end
      UI.deferTip = false
    end))
  end },
  { "controls update", function(self) self:UpdateControls() end },
  { "dungeon", function(self, f) self:CreateDungeon(f) end }, -- #173
  { "here", function(self, f) self:CreateHere(f) end },
  { "prof", function(self, f) self:CreateProf(f, true) end },
  -- one (the login's slices): the rows are painted by the sliced first refresh's professions part (UI.profDue)
  { "prof show", function(self, f, one)
    local on = not settings().profHidden
    if not (one and on and DR.Nav and not settings().navHidden and UI.Sliceable()) then return self:ShowProf(on) end
    self.profShown, self.profDue = true, true
    self.profTile:SetShown(true)
    self:LayoutTiles()
  end },
  -- #102: there from the first frame, route or not: without one it says "Planning..." while the live router makes it
  { "show", function(self, f, one)
    f:SetShown(DR.Nav ~= nil and not settings().navHidden)
    if one then return self:FirstRefresh() end -- #1012: in slices
    DR.Perf.Step("UI:Refresh (first)", self.Refresh, self)
  end },
}
UI.CREATE_PARTS = PARTS

-- the parts from B.next on, one (sliced) or all; self.frame is the window once every frame of it exists
local function build(self, B, one)
  while self.building == B and B.next <= #PARTS do
    local p = PARTS[B.next]
    B.next = B.next + 1
    if p[1] == "controls update" then self.frame = B.f end
    local ok, err = pcall(DR.Perf.Step, "UI:Create " .. p[1], p[2], self, B.f, one)
    if not ok then DR:Error("ui create " .. p[1], err) end
    if one then break end
  end
  if B.next > #PARTS and self.building == B then self.building = nil end
end

local function slice()
  local B = UI.building
  if not B then return end
  build(UI, B, true)
  if UI.building == B then C_Timer.After(0, DR.Safe("ui create", slice)) end
end

-- sliced (the login): the window's frame now, hidden; its parts in the frames after
function UI:Create(sliced)
  if self.frame and not self.building then return end
  if self.building then return build(self, self.building) end
  local f = CreateFrame("Frame", "DingRushNavFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  local B = { f = f, next = 1 }
  self.building = B
  f:SetSize(WIDTH, HEIGHT)
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  draggable(f)
  -- #142: no backdrop: the cards (UI:CreateCards) are the boxes, the gaps between them see-through
  local pos = settings().navPos
  f:ClearAllPoints()
  if type(pos) == "table" and pos[1] then
    f:SetPoint(pos[1], UIParent, pos[2] or pos[1], pos[3] or 0, pos[4] or 0)
  else
    f:SetPoint("RIGHT", UIParent, "RIGHT", -40, 120)
  end
  if sliced and C_Timer and C_Timer.After then
    f:Hide()
    C_Timer.After(0, DR.Safe("ui create", slice))
    return
  end
  self.frame = f
  build(self, B)
end
