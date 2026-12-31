-- DingRush settings, part 3: the minimap button.
local _, DR = ...
local S = DR.Settings
local tostring, tonumber, type, ipairs, pcall = tostring, tonumber, type, ipairs, pcall

-- #154: the minimap button, our own (no LibDBIcon): left click opens this page, right click a menu.
-- DingRushDB.minimap = { hide = true when off, minimapPos = angle in degrees }. The menu is MenuUtil, else the
-- window toggle: never a dropdown-menu template or a static popup (taint, #138).
do
  local M = {}
  DR.Minimap = M
  local ICON = "Interface\\AddOns\\DingRush\\media\\Minimap"
  local cos, sin, atan2, rad, deg = math.cos, math.sin, math.atan2 or function(y, x) return math.atan(y, x) end, math.rad, math.deg

  local function db()
    if type(DingRushDB) ~= "table" then return nil end
    if type(DingRushDB.minimap) ~= "table" then DingRushDB.minimap = {} end
    return DingRushDB.minimap
  end
  function M.Hidden() local d = db(); return d and d.hide and true or false end

  local function call(fn, ...) local ok, e = pcall(fn, ...); if not ok and DR.Error then DR:Error("minimap: " .. tostring(e)) end return ok end

  -- the actions (each one guarded: a missing piece is not an error)
  function M.OpenSettings() return S:Open() end
  function M.ToggleWindow() local UI = DR.UI; if UI and UI.Toggle then UI:Toggle() end end
  function M.ToggleArrow() if DR.commands.arrow then DR.commands.arrow(S.Get("arrowHidden") and "show" or "hide") end end -- #1441
  function M.ToggleProf() local UI = DR.UI; if UI and UI.ToggleProf then UI:ToggleProf() end end
  function M.Cleanup() if DR.Waste and DR.Waste.CleanupOpen then DR.Waste.CleanupOpen(DR.Nav) end end
  function M.Dungeons() if DR.commands.dungeon then DR.commands.dungeon("") end end
  function M.GearReview() if DR.commands.gear then DR.commands.gear("review") end end
  function M.Journey() if DR.commands.journey then DR.commands.journey("") end end
  function M.DataPage() return S.OpenPage("data") end
  function M.BugReport() if DR.Report and DR.Report.Show then DR.Report.Show() end end
  function M.Help() if DR.PrintHelp then DR.PrintHelp() end end

  -- #1406: the tick rows. cmd: the slash command that sets it (its side effects, its chat line), else S.Set;
  -- off: the setting stores the opposite (hereHidden).
  M.SWITCHES = {
    stream = { text = "Live on the website", cmd = "stream" },
    navLocked = { text = "Lock the window", cmd = "lock" },
    live = { text = "Live hints", cmd = "live" },
    autoQuest = { text = "Accept and hand in quests" },
    radar = { text = "Named-mob radar", cmd = "radar" },
    mapRoute = { text = "Route on the world map", cmd = "map" },
    hereHidden = { text = "Here tile", cmd = "here", off = true },
  }
  function M.IsOn(key) return (S.Get(key) == true) ~= (M.SWITCHES[key].off == true) end
  function M.Flip(key)
    local sw, on = M.SWITCHES[key], not M.IsOn(key)
    local cmd = sw.cmd and DR.commands[sw.cmd]
    if cmd then
      cmd(on and "on" or "off")
      S:Refresh()
    else
      S.Set(key, on ~= (sw.off == true))
      DR.Print(sw.text .. ": " .. (on and "on" or "off"))
    end
  end

  local function row(text, name) return { key = name, text = text, func = function() return M[name]() end } end
  local function tick(key)
    return { key = key, text = M.SWITCHES[key].text, checked = function() return M.IsOn(key) end, func = function() M.Flip(key) end }
  end
  -- The menu's rows (UI.MenuAdd's entries): the window, the plans (the step window's own list), Live on the website, then two submenus.
  function M.Entries()
    local out = { { title = true, text = "DingRush" }, row("Settings", "OpenSettings"), row("Show / hide window", "ToggleWindow"),
      row("Show / hide arrow", "ToggleArrow"), tick("navLocked"), row("Professions panel", "ToggleProf"), { divider = true } }
    for _, e in ipairs(DR.Plans and DR.Plans.MenuEntries() or {}) do out[#out + 1] = { key = e[1], text = e[1], func = e[2] } end
    out[#out + 1] = row("Clean up quest log", "Cleanup")
    out[#out + 1] = { divider = true }
    out[#out + 1] = tick("stream")
    out[#out + 1] = { key = "switches", text = "Switches",
      sub = { tick("live"), tick("autoQuest"), tick("radar"), tick("mapRoute"), tick("hereHidden") } }
    out[#out + 1] = { key = "more", text = "More", sub = { row("Dungeons for my level", "Dungeons"), row("Gear review", "GearReview"),
      row("Your journey", "Journey"),      row("Data page", "DataPage"), row("Bug report", "BugReport"), row("Commands", "Help") } }
    return out
  end

  function M.Menu(owner)
    local add = DR.UI and DR.UI.MenuAdd
    if add and MenuUtil and MenuUtil.CreateContextMenu then
      local ok = pcall(MenuUtil.CreateContextMenu, owner, function(_, root) add(root, M.Entries()) end)
      if ok then return true end
    end
    call(M.ToggleWindow)
    return false
  end

  function M.Click(owner, button)
    if button == "RightButton" then M.Menu(owner) else call(M.OpenSettings) end
  end

  function M.Tooltip(tt)
    tt:AddLine("DingRush")
    tt:AddLine("|cffffffffLeft click|r: settings", 0.8, 0.8, 0.8)
    tt:AddLine("|cffffffffRight click|r: menu", 0.8, 0.8, 0.8)
    tt:AddLine("|cffffffffDrag|r: move round the minimap", 0.8, 0.8, 0.8)
  end

  ---------------------------------------------------------------- own button
  local function place(b)
    local d = db()
    local a = rad(tonumber(d and d.minimapPos) or 215)
    local r = ((Minimap and Minimap.GetWidth and tonumber(Minimap:GetWidth())) or 140) / 2 + 5
    b:ClearAllPoints()
    b:SetPoint("CENTER", Minimap, "CENTER", cos(a) * r, sin(a) * r)
  end
  local function dragging(b)
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local sc = (Minimap.GetEffectiveScale and Minimap:GetEffectiveScale()) or 1
    if not (mx and cx and sc and sc > 0) then return end
    local d = db()
    if not d then return end
    d.minimapPos = (deg(atan2(cy / sc - my, cx / sc - mx))) % 360
    place(b)
  end
  function M.MakeOwn()
    if M.button then return M.button end
    if not (CreateFrame and Minimap) then return nil end
    local b = CreateFrame("Button", "DingRushMinimapButton", Minimap)
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetSize(20, 20)
    bg:SetPoint("TOPLEFT", 7, -5)
    local ic = b:CreateTexture(nil, "ARTWORK")
    ic:SetTexture(ICON)
    ic:SetSize(18, 18)
    ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    ic:SetPoint("TOPLEFT", 7, -6)
    local ring = b:CreateTexture(nil, "OVERLAY")
    ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    ring:SetSize(53, 53)
    ring:SetPoint("TOPLEFT")
    b.icon, b.bg, b.ring = ic, bg, ring
    b:SetScript("OnClick", function(self, button) M.Click(self, button) end)
    b:SetScript("OnEnter", function(self)
      if not GameTooltip then return end
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      call(M.Tooltip, GameTooltip)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    b:SetScript("OnDragStart", function(self)
      self:SetScript("OnUpdate", function(s) dragging(s) end)
      if GameTooltip then GameTooltip:Hide() end
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    M.button = b
    place(b)
    return b
  end

  -- Build or refresh the button from the setting (our own button only).
  function M.Apply()
    if not db() then return end
    local hide = M.Hidden()
    if hide then
      if M.button then M.button:Hide() end
    else
      local b = M.MakeOwn()
      if b then place(b); b:Show() end
    end
  end

  function M.SetHidden(v)
    local d = db()
    if not d then return end
    d.hide = v and true or nil
    M.Apply()
  end

  DR:On("PLAYER_LOGIN", DR.Safe and DR.Safe("minimap button", M.Apply) or M.Apply)

  -- addon compartment (## AddonCompartmentFunc in the .toc)
  function DingRush_OnAddonCompartmentClick(_, button)
    M.Click(AddonCompartmentFrame, button)
  end
  function DingRush_OnAddonCompartmentEnter(_, frame)
    if not GameTooltip then return end
    GameTooltip:SetOwner(frame or UIParent, "ANCHOR_LEFT")
    call(M.Tooltip, GameTooltip)
    GameTooltip:Show()
  end
  function DingRush_OnAddonCompartmentLeave() if GameTooltip then GameTooltip:Hide() end end
end
