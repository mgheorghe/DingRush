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
  function M.ToggleProf() local UI = DR.UI; if UI and UI.ToggleProf then UI:ToggleProf() end end
  function M.Cleanup() if DR.Waste and DR.Waste.CleanupOpen then DR.Waste.CleanupOpen(DR.Nav) end end
  function M.OpenPlans() DR.PlansView.Open() end -- #1334
  function M.ImportPlan() DR.PlanCodeView.Open("paste") end
  M.ENTRIES = {
    { "Settings", "OpenSettings" }, { "Show / hide window", "ToggleWindow" },
    { "Plans", "OpenPlans" }, { "Import a plan code", "ImportPlan" },
    { "Professions panel", "ToggleProf" }, { "Clean up quest log", "Cleanup" },
  }

  function M.Menu(owner)
    if MenuUtil and MenuUtil.CreateContextMenu then
      local ok = pcall(MenuUtil.CreateContextMenu, owner, function(_, root)
        root:CreateTitle("DingRush")
        for _, e in ipairs(M.ENTRIES) do
          root:CreateButton(e[1], function() call(M[e[2]]) end)
        end
      end)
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
