-- DingRush settings, part 2: the page, its controls and the panel.
local _, DR = ...
local S = DR.Settings
local format, tostring, tonumber, type, pairs, ipairs, pcall = string.format, tostring, tonumber, type, pairs, ipairs, pcall
local min, max = math.min, math.max
local tsort = table.sort
local say = S._.say

-- The page
local W, COL = 600, 290
local function label(parent, text, font, x, y, w)
  local fs = parent:CreateFontString(nil, "ARTWORK", font or "GameFontHighlight")
  fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  if w then fs:SetWidth(w) end
  fs:SetJustifyH("LEFT")
  fs:SetText(text)
  return fs
end
local function tip(frame, title, text)
  if not text then return end
  frame:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    DR.Tip.Title(GameTooltip, title)
    DR.Tip.Note(GameTooltip, text)
    GameTooltip:Show()
  end)
  frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end
-- A checkbox: get() -> bool, set(bool). Returns the control {frame, refresh}.
local function check(parent, text, x, y, get, set, tipText)
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  cb:SetSize(24, 24)
  local fs = rawget(cb, "Text") or rawget(cb, "text")
  if type(fs) ~= "table" then
    fs = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    fs:SetPoint("LEFT", cb, "RIGHT", 2, 0)
  end
  fs:SetText(text)
  cb:SetScript("OnClick", DR.Safe("settings check", function(self) set(self:GetChecked() and true or false); S:Refresh() end))
  tip(cb, text, tipText)
  local c = { frame = cb, refresh = function() cb:SetChecked(get() and true or false) end }
  S.controls[#S.controls + 1] = c
  return c
end
-- A button that steps through values: left-click next, right-click back.
local function cycle(parent, x, y, w, textOf, values, get, set, tipText)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  b:SetSize(w, 22)
  if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
  b:SetScript("OnClick", DR.Safe("settings cycle", function(_, button)
    local cur, k = get(), 1
    for i, v in ipairs(values) do if v == cur then k = i end end
    k = button == "RightButton" and (k - 2) % #values + 1 or k % #values + 1
    set(values[k])
    S:Refresh()
  end))
  tip(b, textOf(get()), tipText)
  local c = { frame = b, refresh = function() b:SetText(textOf(get())) end }
  S.controls[#S.controls + 1] = c
  return c
end
-- Removable name buttons in a row: list() -> {{id, name}}, drop(id). Up to `most` shown.
local function tokens(parent, x, y, w, most, list, drop, empty)
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  holder:SetSize(w, 24)
  local none = label(holder, empty or "none", "GameFontDisable", 0, -4)
  local btns = {}
  local c = { frame = holder }
  function c.refresh()
    local items = list()
    tsort(items, function(a, b) return tostring(a[2]) < tostring(b[2]) end)
    none:SetShown(#items == 0)
    local cx, cy = 0, 0
    for i = 1, most do
      local b = btns[i]
      local it = items[i]
      if it then
        if not b then
          b = CreateFrame("Button", nil, holder, "UIPanelButtonTemplate")
          b:SetHeight(20)
          btns[i] = b
        end
        local text = tostring(it[2]) .. "  x"
        local bw = min(w, 24 + 7 * #text)
        if cx > 0 and cx + bw > w then cx, cy = 0, cy - 22 end
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", holder, "TOPLEFT", cx, cy)
        b:SetWidth(bw)
        b:SetText(text)
        b:SetScript("OnClick", DR.Safe("settings token", function() drop(it[1]); S:Refresh() end))
        b:Show()
        cx = cx + bw + 4
      elseif b then
        b:Hide()
      end
    end
  end
  S.controls[#S.controls + 1] = c
  return c
end
local function button(parent, text, x, y, w, fn)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  b:SetSize(w, 22)
  b:SetText(text)
  b:SetScript("OnClick", DR.Safe("settings button", function() fn(); S:Refresh() end))
  return b
end
-- A control shown only while visible() says it matters (a deadline only for "max by a level").
local function shownIf(c, visible)
  local refresh = c.refresh
  c.refresh = function()
    refresh()
    c.frame:SetShown(visible() and true or false)
  end
  return c
end

function S:Build(panel)
  if self.content then return self.content end
  self.controls = {}
  local scroll = CreateFrame("ScrollFrame", "DingRushSettingsScroll", panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
  scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 4)
  local f = CreateFrame("Frame", nil, scroll)
  f:SetSize(W, 1200)
  scroll:SetScrollChild(f)
  self.scroll, self.content = scroll, f
  local y = -12
  self.versionHead = label(f, "DingRush v" .. tostring(DR.version), "GameFontNormalLarge", 12, y)
  y = y - 24
  label(f, "Preferences steer the route; what you do in the game always wins. A change plans the route again.",
    "GameFontHighlightSmall", 12, y, W - 24)
  y = y - 26
  self.charHead = label(f, "", "GameFontNormal", 12, y, W - 24)
  y = y - 26

  -- #167: what you told the router that differs from its plain plan
  if DR.Overrides then y = DR.Overrides.Section(f, y) end

  -- how you play
  label(f, "How you play", "GameFontHighlight", 16, y - 4)
  cycle(f, 150, y, 190, function(v) return DR.SettingsSchema.GROUP_LABEL[v] or v end, { "solo", "group", "party" },
    function() return DR.Pref("group") end, function(v) DR.SetPref("group", v) end,
    "Solo only: group quests and dungeons cost a wait. Beta: a party of 5.")
  y = y - 28
  label(f, "Role", "GameFontHighlight", 16, y - 4)
  cycle(f, 150, y, 130, function(v) return S.ROLE_LABEL[v] or v end, S.ROLE_ORDER,
    function() return DR.Pref("role") end, function(v) DR.SetPref("role", v) end,
    "The role you queue as. From your spec: read from your talents.")
  label(f, "Dual spec", "GameFontHighlight", 300, y - 4)
  cycle(f, 380, y, 130, function(v) return S.ROLE_LABEL[v] or v end, S.ROLE2_ORDER,
    function() return DR.Pref("role2") end, function(v) DR.SetPref("role2", v) end,
    "A second role you can also queue as (a tank with a healing spec finds groups at once).")
  y = y - 28
  -- #144: quest log slots the router keeps free
  label(f, "Free log slots", "GameFontHighlight", 16, y - 4)
  cycle(f, 150, y, 130, function(v) return format("%d free", tonumber(v) or 2) end, { 1, 2, 3, 4, 5 },
    function() return DR.LogFree() end, function(v) DR.SetPref("logFree", v) end,
    "The route picks up quests on the way, but always leaves this many quest log slots free (a breadcrumb or the next quest of a chain fits). Below that it offers the least useful quests to drop.")
  label(f, "Objective", "GameFontHighlight", 300, y - 4) -- #481
  cycle(f, 380, y, 130, function(v) return S.OBJECTIVE_LABEL[v] or v end, S.OBJECTIVE_ORDER,
    function() return DR.Pref("objective") end, function(v) DR.SetPref("objective", v) end,
    "Least play time: time logged off does not count, so log-offs at an inn are planned for rested XP. Race to 60: real time to the first 60 (a new realm's launch): no log-offs planned, a log-off is lost time, every camp is crowded from the first hour.")
  y = y - 28
  -- the appetite and the mount goal
  label(f, "Appetite", "GameFontHighlight", 16, y - 4)
  S.appetiteRow = cycle(f, 150, y, 130, function(v) return S.APPETITE_LABEL[v] or v end, S.APPETITE_ORDER,
    function() return (DR.Appetite()) end, function(v) DR.SetPref("appetite", v) end,
    "Level only: nothing, the fastest plan. Level first: a fifth of Complete's. Balanced: half. Complete: the rest, within 10 to 30 percent of play.")
  label(f, "Mount", "GameFontHighlight", 300, y - 4)
  S.mountRow = cycle(f, 380, y, 130, function(v) return v == 0 and "No goal" or format("At level %d", v) end, S.MOUNT_LEVELS,
    function() return DR.MountBy() or 0 end,
    function(v) DR.SetObjective("mount", nil, v ~= 0 and { by = v } or nil) end,
    "The level you want to ride at: the gold for it is a goal.")
  y = y - 28
  -- #779: the epic mount at 60 and its priority, the auction house
  label(f, "Epic at 60", "GameFontHighlight", 16, y - 4)
  S.epicRow = cycle(f, 150, y, 130, function(v) return v == "on" and "Wanted" or "No goal" end, { "off", "on" },
    function() return DR.Pref("epicMount") == true and "on" or "off" end,
    function(v) DR.SetPref("epicMount", v == "on") end,
    "The epic mount at 60 (the class quest, else epic riding): its gold is held from the auction house's buys.")
  label(f, "Priority", "GameFontHighlight", 300, y - 4)
  S.priorityRow = cycle(f, 380, y, 130, function(v) return S.PRIORITY_LABEL[v] or v end, S.PRIORITY_ORDER,
    function() return DR.Pref("goldPriority") end, function(v) DR.SetPref("goldPriority", v) end,
    "Fastest to 60: the epic mount may slip, nothing is held. Balanced and Gold at 60: the gold it is short is held, and gold is priced by an hour farming it at 60.")
  y = y - 28
  label(f, "Auction house", "GameFontHighlight", 16, y - 4)
  S.ahRow = cycle(f, 150, y, 130, function(v) return S.AH_LABEL[v] or v end, S.AH_ORDER,
    function() return DR.Pref("ah") end, function(v) DR.SetPref("ah", v) end,
    "None: no auction house stop. Buy only: buys, no sales (a fresh realm or a race to 60).")
  label(f, "From outside", "GameFontHighlight", 300, y - 4)
  S.mailInRow = cycle(f, 380, y, 130, function(v) return format("%dg", tonumber(v) or 0) end, S.MAIL_IN,
    function() return DR.Pref("mailIn") end, function(v) DR.SetPref("mailIn", v) end,
    "Gold you expect from other characters before 60: it pays toward the epic mount first.")
  y = y - 34

  -- dungeons
  label(f, "Dungeons", "GameFontHighlight", 16, y - 4)
  S.dungeonRow = cycle(f, 150, y, 130, function(v) return S.DUNGEON_MODE_LABEL[v] or v end, S.DUNGEON_MODES,
    function() return DR.DungeonMode() end, function(v) DR.SetDungeonMode(v) end,
    "When they pay: a run is offered when its XP, money and gear an hour beat your quests' by a tenth; the plan takes dungeon stages once your group wait is measured. Every one once: the plan with dungeon stages, a first clear of each a goal. Off: left out unless you group up or walk in.")
  y = y - 28
  local list = S.Dungeons()
  for i, e in ipairs(list) do
    local col = (i - 1) % 2
    local text = format("%s (%s-%s)", tostring(e.name), tostring(e.lo or "?"), tostring(e.hi or "?"))
    local key, area = e.key, tonumber(e.area)
    local c = check(f, text, 32 + col * COL, y, function() return DR.DungeonWanted(key) end,
      function(v) DR.SetPrefMember("dungeonSkip", key, (not v) and (area or true) or nil) end)
    c.dungeon = key
    if col == 1 or i == #list then y = y - 24 end
  end
  if #list == 0 then label(f, "No dungeon data (DungeonData.lua).", "GameFontDisable", 32, y - 4); y = y - 24 end
  y = y - 10

  -- professions
  check(f, "Plan professions", 12, y, function() return DR.Pref("professions") ~= false end,
    function(v) DR.SetPref("professions", v) end,
    "On: from level 5 a character learns its class's profession pair, and First Aid and Fishing below 20, as errands. Off: none, and profession quests cost more.")
  y = y - 26
  if DR.Plan then y = DR.Plan.ClassQuestRow(f, y, check) end
  -- one row per profession: its pace, then the target and the deadline while they matter
  local profs = {}
  for _, n in ipairs(S.PRIMARY) do profs[#profs + 1] = n end
  for _, n in ipairs(S.SECONDARY) do profs[#profs + 1] = n end
  for _, n in ipairs(profs) do
    local name = n
    local function pace() return DR.ProfPace(name) or "none" end
    local function rec() return DR.Objective("prof", name) or {} end
    label(f, n, "GameFontHighlight", 32, y - 4)
    local c = cycle(f, 170, y, 130, function(v) return S.PACE_LABEL[v] or v end, S.PACE_ORDER, pace,
      function(v) DR.SetProfPace(name, v) end,
      "No opinion: Mining or Herbalism once learned is kept on the curve; any other is priced like any profession you have. On the curve: keep the skill up with your level. Max by a level: the target by then. Some day: when it is cheapest. Not interested: its quests and errands cost more.")
    c.prof = name
    local t = shownIf(cycle(f, 306, y, 80, function(v) return format("to %s", tostring(v)) end, S.TARGETS,
      function() return tonumber(rec().target) or 300 end, function(v) DR.SetProfPace(name, pace(), nil, v) end,
      "The skill you want."), function() local p = pace(); return p ~= "none" and p ~= "off" end)
    local b = shownIf(cycle(f, 392, y, 110, function(v) return format("by level %s", tostring(v)) end, S.BY_LEVELS,
      function() return tonumber(rec().by) or 60 end, function(v) DR.SetProfPace(name, "by", v) end,
      "The level you want it by."), function() return pace() == "by" end)
    t.profTarget, b.profBy = name, name
    y = y - 26
  end
  y = y - 8

  -- zones
  local function zoneRows(kind, title, tipText)
    label(f, title, "GameFontHighlight", 16, y - 4)
    local b = button(f, "Add this zone", 150, y, 120, function()
      local id, name = S.HereZone()
      if id then S.SetZone(kind, id, name, true) end
    end)
    tip(b, title, tipText)
    y = y - 26
    tokens(f, 32, y, W - 48, 12, function()
      local out = {}
      for id, name in pairs(DR.Pref(kind)) do out[#out + 1] = { id, name } end
      return out
    end, function(id) S.SetZone(kind, id, nil, false) end)
    y = y - 50
  end
  zoneRows("preferZones", "Preferred zones", "Quests here cost a little less in the route's picks and come first in the swap list; the plan's stays do not change.")
  zoneRows("avoidZones", "Zones to avoid", "Quests here cost more in the route's picks (each must then earn half the rate around it) and come last in the swap list; the plan's stays do not change.")
  if DR.Plan and DR.Plan.OptionsSection then y = DR.Plan.OptionsSection(f, y, label, W, S.controls) end

  -- all characters
  label(f, "All characters", "GameFontNormal", 12, y)
  y = y - 26
  for _, e in ipairs(S.ACCOUNT) do
    if e.kind == "check" then
      local c = check(f, e.label, 12, y, e.get, function(v) S.Set(e.key, v) end, e.tip)
      y = y - 26
      if e.locked and S.BG_LOCKED then -- #279: shown ticked, cannot be changed; a line says why
        if c.frame.Disable then c.frame:Disable() end
        label(f, e.note, "GameFontDisableSmall", 36, y + 6, W - 60)
        y = y - 26
      end
    elseif e.kind == "cycle" then
      label(f, e.label, "GameFontHighlight", 16, y - 4)
      cycle(f, 150, y, 130, function(v) return e.names[v] or v end, e.values, e.get, function(v) S.Set(e.key, v) end, e.tip)
      y = y - 28
    elseif e.kind == "number" then
      label(f, e.label, "GameFontHighlight", 16, y - 4)
      local val = label(f, "", "GameFontHighlight", 300, y - 4)
      button(f, "-", 260, y, 30, function() S.Set(e.key, max(e.lo, e.get() - 1)) end)
      button(f, "+", 330, y, 30, function() S.Set(e.key, min(e.hi, e.get() + 1)) end)
      S.controls[#S.controls + 1] = { refresh = function() val:SetText(tostring(e.get())) end }
      y = y - 28
    elseif e.kind == "text" then -- #172: one name (the bank alt): type it, or "This character", or Clear
      label(f, e.label, "GameFontHighlight", 16, y - 4)
      local box = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
      box:SetPoint("TOPLEFT", f, "TOPLEFT", 300, y)
      box:SetSize(140, 22)
      box:SetAutoFocus(false)
      box:SetScript("OnEnterPressed", DR.Safe("settings text", function(self)
        S.Set(e.key, tostring(self:GetText() or ""))
        self:ClearFocus()
      end))
      box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
      tip(box, e.label, e.tip)
      S.controls[#S.controls + 1] = { refresh = function()
        if not (box.HasFocus and box:HasFocus()) then box:SetText(tostring(e.get() or "")) end
      end }
      y = y - 26
      local me = button(f, "This character", 300, y, 110, function()
        S.Set(e.key, DR.Bank and DR.Bank.Me() or (UnitName and UnitName("player")) or "")
      end)
      tip(me, e.label, "This character is the bank alt: it shows what to send back, list and collect at the mailbox.")
      button(f, "Clear", 414, y, 60, function() S.Set(e.key, "") end)
      y = y - 26
      local pick
      pick = button(f, "Pick", 300, y, 110, function()
        local B = DR.Bank
        local list = B and B.Alts and B:Alts() or {}
        local entries = { { title = true, text = "Bank alt" } }
        for _, a in ipairs(list) do
          entries[#entries + 1] = { key = "alt:" .. a.name, text = B.AltLine(a), func = function() S.Set(e.key, a.name) end }
        end
        if #list == 0 then entries[#entries + 1] = { key = "none", text = "No other character of yours here yet", func = function() end } end
        if DR.UI and DR.UI.ShowMenu then DR.UI:ShowMenu(pick, entries) end
      end)
      tip(pick, e.label, "Choose one of your other characters in this world and faction.")
      y = y - 30
    elseif e.kind == "names" then
      label(f, e.label, "GameFontHighlight", 16, y - 4)
      local box = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
      box:SetPoint("TOPLEFT", f, "TOPLEFT", 300, y)
      box:SetSize(180, 22)
      box:SetAutoFocus(false)
      box:SetScript("OnEnterPressed", DR.Safe("settings name", function(self)
        local t = tostring(self:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if t ~= "" then S.Set(e.key, t, true) end
        self:SetText("")
        self:ClearFocus()
      end))
      box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
      tip(box, e.label, e.tip)
      y = y - 26
      tokens(f, 32, y, W - 48, 12, function()
        local out = {}
        for k, v in pairs(e.get()) do out[#out + 1] = { k, v } end
        return out
      end, function(k) S.Set(e.key, tostring(e.get()[k] or k), false) end, "none added")
      y = y - 50
    end
  end
  if DR.Survey then y = DR.Survey.Section(f, y, check, label, W) end -- #267
  f:SetHeight(-y + 20)
  return f
end

function S:Refresh()
  if self.charHead then
    self.charHead:SetText(format("This character: %s", tostring(DR.CharKey and DR.CharKey() or "?")))
  end
  for _, c in ipairs(self.controls) do
    if c.refresh then
      local ok, err = pcall(c.refresh)
      if not ok then DR:Error("settings refresh", err) end
    end
  end
end

-- The panel in Esc > Options > AddOns (the Settings API, else the old interface options list).
function S:Register()
  if self.panel then return self.panel end
  local panel = CreateFrame("Frame", "DingRushSettingsPanel")
  panel.name = "DingRush"
  panel:Hide()
  panel:SetScript("OnShow", DR.Safe("settings show", function(p)
    S:Build(p)
    S:Refresh()
  end))
  -- #167: the overrides list follows the game while the page is open (twice a second)
  panel.ovT = 0
  panel:SetScript("OnUpdate", DR.Safe("settings overrides", function(p, dt)
    p.ovT = (p.ovT or 0) + (tonumber(dt) or 0)
    if p.ovT < 0.5 or not S.content then return end
    p.ovT = 0
    S:Refresh()
  end))
  self.panel = panel
  if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
    local ok, cat = pcall(Settings.RegisterCanvasLayoutCategory, panel, "DingRush")
    if ok and cat then
      self.category = cat
      pcall(Settings.RegisterAddOnCategory, cat)
    end
  elseif InterfaceOptions_AddCategory then
    pcall(InterfaceOptions_AddCategory, panel)
  end
  return panel
end

-- Open the page (the Settings window is not opened in a fight: after it).
function S:Open()
  if InCombatLockdown and InCombatLockdown() then
    self.openAfterCombat = true
    say("settings open after the fight")
    return false
  end
  self:Register()
  local cat = self.category
  if cat and Settings and Settings.OpenToCategory then
    local id = cat.GetID and cat:GetID() or cat.ID
    local ok = pcall(Settings.OpenToCategory, id)
    if ok then return true end
  end
  if InterfaceOptionsFrame_OpenToCategory then
    pcall(InterfaceOptionsFrame_OpenToCategory, self.panel)
    pcall(InterfaceOptionsFrame_OpenToCategory, self.panel) -- the old list needs it twice to scroll there
    return true
  end
  say("no settings window on this client: " .. S.Summary())
  return false
end

S._.W, S._.label, S._.button = W, label, button
