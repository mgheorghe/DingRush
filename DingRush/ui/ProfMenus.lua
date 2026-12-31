-- UI, part 9/12 (#153): the secure spell buttons, the right-click menus, /dr prof, /dr why.
local _, DR = ...
local UI = DR.UI
local format, floor = string.format, math.floor
-- #153: the earlier parts' locals (UI._)
local INNER, settings, ageOf, dragStart = UI._.INNER, UI._.settings, UI._.ageOf, UI._.dragStart
local dragStop, PROF_MODES, MODE_LABEL, PROF_SPELL = UI._.dragStop, UI._.PROF_MODES, UI._.MODE_LABEL, UI._.PROF_SPELL
-- Secure spell buttons over the rows (#52), only when OpenTradeSkill is missing or failed. Like the quest item button:
-- on UIParent at the row's absolute position, changed only out of combat (hidden at PLAYER_REGEN_DISABLED, back at
-- ENABLED). Left-click casts the spell that opens the window; right-click is OnMouseUp, so it never casts.
function UI:EnsureProfButton(k)
  self.profButtons = self.profButtons or {}
  local b = self.profButtons[k]
  if b then return b end
  if InCombatLockdown and InCombatLockdown() then return nil end
  b = CreateFrame("Button", "DingRushProfButton" .. k, UIParent, "SecureActionButtonTemplate")
  b:SetFrameStrata("MEDIUM")
  local t = self.profTile
  if t and t.GetFrameLevel and b.SetFrameLevel then b:SetFrameLevel((t:GetFrameLevel() or 1) + 5) end
  -- left only, up and down like the quest item button (the client acts on the one its key-down
  -- setting picks); right-click: OnMouseUp below, so it never casts
  if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "LeftButtonDown") end
  b:SetAttribute("type", "spell")
  if b.SetHighlightTexture then b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD") end
  if b.RegisterForDrag then b:RegisterForDrag("LeftButton") end
  b:SetScript("OnDragStart", DR.Safe("nav drag", dragStart))
  b:SetScript("OnDragStop", DR.Safe("nav drag", dragStop))
  b:SetScript("PostClick", function(self, _, down)
    if not down and DR.RecUI then DR:RecUI("prof-open", self.row and self.row.p and self.row.p.name) end
  end)
  b:SetScript("OnMouseUp", DR.Safe("prof menu", function(self, button)
    if button == "RightButton" then UI:ShowProfMenu(self.row, self) end
  end))
  b:SetScript("OnEnter", DR.Safe("prof tip", function(self) UI:ProfTooltip(self.row, self) end))
  b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  b:Hide()
  self.profButtons[k] = b
  return b
end

function UI:ApplyProfButtons()
  if InCombatLockdown and InCombatLockdown() then
    self.profBtnPending = true
    return
  end
  self.profBtnPending = nil
  local tile, f = self.profTile, self.frame
  local on = UI.ProfSecure() and self.profShown and tile and tile:IsShown() and f and f:IsShown()
  for k, r in ipairs(self.profRows or {}) do
    local spell = r.p and PROF_SPELL[r.p.name]
    local want = on and spell and r.h and r.hover:IsShown()
    local b = want and self:EnsureProfButton(k) or (self.profButtons and self.profButtons[k])
    if b then
      if want then
        local left, top = r.hover:GetLeft(), r.hover:GetTop()
        local key = format("%s|%s|%s|%s", spell, tostring(left), tostring(top), tostring(r.h))
        b.row = r
        if b.lpKey ~= key then
          b.lpKey = key
          b:SetAttribute("spell", spell)
          if left and top then
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
          end
          b:SetSize(INNER, r.h)
        end
        b:Show()
      elseif b:IsShown() then
        b:Hide()
        b.lpKey = nil
      end
    end
  end
end

-- Combat starts: hide the spell buttons while that's still allowed (in combat the row's plain
-- click says "out of combat"); afterwards they come back where the rows are now.
DR:On("PLAYER_REGEN_DISABLED", function()
  if InCombatLockdown and InCombatLockdown() then UI.profBtnPending = true return end
  for _, b in pairs(UI.profButtons or {}) do
    if b:IsShown() then b:Hide(); b.lpKey = nil end
  end
  UI.profBtnPending = true
end)
DR:On("PLAYER_REGEN_ENABLED", function() if UI.profBtnPending then UI:ApplyProfButtons() end end)

-- Right-click menus (#52). Entries: {text, func, checked = fn (radio = true for a radio), title, divider, sub =
-- {entries}, key (tests)}, shown with MenuUtil.CreateContextMenu, pcall'd. #138: never the old dropdown menus: their
-- DropDownList frames are shared with the game's unit menus, and an addon's entries there taint them.
local function runEntry(e)
  if type(e.func) ~= "function" then return end
  local ok, err = pcall(e.func)
  if not ok then DR:Error("menu " .. tostring(e.key or e.text), err) end
end
local function isChecked(e)
  if type(e.checked) ~= "function" then return false end
  local ok, v = pcall(e.checked)
  return ok and v and true or false
end

local function menuUtilAdd(parent, list)
  for _, e in ipairs(list) do
    if e.divider then
      if parent.CreateDivider then parent:CreateDivider() end
    elseif e.title then
      if parent.CreateTitle then parent:CreateTitle(e.text) end
    elseif e.sub then
      local b = parent:CreateButton(e.text)
      if b then menuUtilAdd(b, e.sub) end
    elseif e.checked and e.radio and parent.CreateRadio then
      parent:CreateRadio(e.text, function() return isChecked(e) end, function() runEntry(e) end, e.key)
    elseif e.checked and parent.CreateCheckbox then
      parent:CreateCheckbox(e.text, function() return isChecked(e) end, function() runEntry(e) end, e.key)
    else
      parent:CreateButton(e.text, function() runEntry(e) end)
    end
  end
end
UI.MenuAdd = menuUtilAdd -- the minimap button's menu builds with it too

-- Show a menu at the cursor: "menuutil", or nil when the client has no MenuUtil.
function UI:ShowMenu(owner, entries)
  local M = _G.MenuUtil
  if type(M) == "table" and type(M.CreateContextMenu) == "function" then
    local ok, err = pcall(M.CreateContextMenu, owner or UIParent, function(_, root) menuUtilAdd(root, entries) end)
    if ok then return "menuutil" end
    DR:Error("menu", err)
  end
  DR.Print("no menu on this client: /dr prof smart | all | on | off")
  return nil
end

-- The professions menu: the clicked row's actions, then Smart / Always / Never per profession,
-- smart mode, and the "most urgent" fallback.
function UI.ProfMenuEntries(r)
  local out = {}
  local p = r and r.p
  if p then
    local go = DR.Craft and DR.Craft.go
    local back = go and go.prof == p.name
    out[#out + 1] = { title = true, text = format("%s %d/%d", p.name, p.rank, p.max) }
    if not back then -- #148: its task becomes the NOW action, and the route plans around it
      out[#out + 1] = { key = "now", text = "Do this now", func = function() if DR.Setup then DR.Setup:PromoteProf(r) end end }
    end
    out[#out + 1] = { key = "go", text = back and "Back to the route's arrow" or "Go to source",
      func = function() UI:ProfGo(r, false) end }
    out[#out + 1] = { key = "list", text = "List sources", func = function() UI:ProfGo(r, true) end }
    out[#out + 1] = { divider = true }
  end
  out[#out + 1] = { title = true, text = "Show professions" }
  local ok, all = pcall(UI.ReadProfessions)
  for _, q in ipairs(ok and type(all) == "table" and all or {}) do
    local name = q.name
    local sub = {}
    for _, m in ipairs(PROF_MODES) do
      sub[#sub + 1] = { key = name .. ":" .. m, text = MODE_LABEL[m], radio = true,
        checked = function() return UI.ProfMode(name) == m end, func = function() UI:SetProfMode(name, m) end }
    end
    out[#out + 1] = { key = name, text = format("%s: %s", name, MODE_LABEL[UI.ProfMode(name)]), sub = sub }
  end
  out[#out + 1] = { key = "smart", text = "Smart mode (only what matters here)",
    checked = function() return UI.ProfVis().smart end, func = function() UI:SetProfSmart(not UI.ProfVis().smart) end }
  out[#out + 1] = { key = "urgent", text = "Nothing matters: show the most urgent",
    checked = function() return UI.ProfVis().urgent == true end, func = function() UI:SetProfUrgent(not UI.ProfVis().urgent) end }
  return out
end

function UI:ShowProfMenu(r, owner)
  if DR.RecUI then DR:RecUI("prof-menu", r and r.p and r.p.name) end -- ui record (#43)
  return self:ShowMenu(owner or (r and r.hover) or self.profTile, UI.ProfMenuEntries(r))
end

function UI:ToggleProf()
  self:Create() -- (#1012: also finishes one under way)
  local s = settings()
  s.profHidden = not s.profHidden
  self:ShowProf(not s.profHidden)
end

local profPending = false
local function queueProf()
  if profPending then return end
  profPending = true
  C_Timer.After(1, DR.Safe("prof refresh", function()
    profPending = false
    UI:RefreshProf()
  end))
end
for _, e in ipairs({ "SKILL_LINES_CHANGED", "CHAT_MSG_SKILL", "TRADE_SKILL_LIST_UPDATE" }) do
  DR:On(e, queueProf)
end
UI.QueueProf = queueProf -- new #108: Craft's jobs, once the new advice is in

-- /dr prof [on | off | smart | all]: the professions tile (no argument toggles it); smart shows
-- only the rows that matter here (#52), all shows every profession (but those set to Never).
DR.commands.prof = function(rest)
  local m = (rest or ""):lower()
  if m == "on" or m == "off" then
    UI:Create() -- (#1012: also finishes one under way)
    settings().profHidden = (m == "off")
    UI:ShowProf(m == "on")
  elseif m == "smart" or m == "all" then
    UI:Create() -- (#1012: also finishes one under way)
    UI:SetProfSmart(m == "smart")
    return
  elseif m == "" then
    UI:ToggleProf()
  else
    DR.Print("usage: /dr prof on | off | smart | all")
    return
  end
  DR.Print("professions tile: " .. (settings().profHidden and "off" or
    (UI.ProfVis().smart and "on (smart: shows the professions that matter here)" or "on (all professions)")))
end

-- /dr why's value lines: NOW and NEXT from the plan's books (route.value, each step's s.val): XP and other value by component, the step's seconds, the hurdle it beat; then the plan's XPE per hour
-- (with the books' price, #290: its worth in minutes at that price instead). An errand NOW makes the route's step NEXT. No step numbers or counters. Pure (tested headless); a route without books gives no lines.
local WHY_PART = { spells = "new spells", weapon = "the weapon", bind = "the bind", bags = "bag room", copper = "gold" }
function UI.WhyValue(Nav)
  local out = {}
  local r = Nav and Nav.route
  local book = type(r) == "table" and type(r.value) == "table" and r.value or nil
  if not (book and Nav.Current) then return out end
  local cur, i = Nav:Current()
  if type(cur) ~= "table" then return out end
  local fmtT = Nav.FmtTime or function(x) return floor(x) .. "s" end
  local fmtK = Nav.FmtK or function(x) return tostring(floor(x + 0.5)) end
  local lam, hurdle = tonumber(book.lam) or 0, tonumber(book.hurdle)
  -- #290 (Plan.K.hurdleBid): the books carry the price, seconds an XP: every line in minutes, never XP/h
  local bid = tonumber(book.bid)
  local at = book.priceFrom == "line" and "the line's price" or "the plan's price"
  local function signT(x) return (x < 0 and "-" or "") .. fmtT(math.abs(x)) end
  local function title(s)
    if s.node and DR.Nodes and DR.Nodes.Line then return DR.Nodes.Line(s) end
    local t, what = Nav:StepTitle(s)
    if s.q and Nav.ChatName then what = Nav.ChatName(s.q, what) end
    return tostring(t) .. ((what and what ~= "") and (" " .. tostring(what)) or "")
  end
  local function entry(tag, s, j)
    out[#out + 1] = tag .. ": " .. title(s)
    local e = s.val
    if type(e) ~= "table" then
      out[#out + 1] = "  not on the plan's books"
      return
    end
    local x, v, pen, t = tonumber(e.x) or 0, tonumber(e.v) or 0, tonumber(e.pen) or 0, tonumber(e.t) or 0
    local worth = format("  worth %s XP", fmtK(x))
    if v ~= 0 then
      local parts = {}
      local keys = {}
      for k in pairs(type(e.p) == "table" and e.p or {}) do keys[#keys + 1] = k end
      table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
      for _, k in ipairs(keys) do
        parts[#parts + 1] = format("%s %s%s", WHY_PART[k] or tostring(k), e.p[k] < 0 and "-" or "", fmtT(math.abs(e.p[k])))
      end
      worth = worth .. format(" + %s of other value%s", signT(v), bid and "" or format(" (~%s XPE)", fmtK(lam * v)))
        .. (#parts > 0 and (": " .. table.concat(parts, ", ")) or "")
    else
      worth = worth .. ", nothing else"
    end
    if pen ~= 0 then worth = worth .. format("; your settings price it at %s", fmtT(math.abs(pen))) end
    out[#out + 1] = worth
    local line = format("  takes %s", fmtT(t))
    local need = DR.Nodes and DR.Nodes.K and DR.Nodes.K.MARGIN_SEC
    if s.node and tonumber(s.gain) and need and bid then
      line = line .. format("; put in: it saves %s at %s, it needed %s", signT(tonumber(s.gain)), at, fmtT(need))
    elseif s.node and tonumber(s.gain) and need then
      line = line .. format("; put in: it saves %s at the plan's hurdle%s, it needed %s", signT(tonumber(s.gain)),
        hurdle and format(" (%s XP/h)", fmtK(hurdle)) or "", fmtT(need))
    elseif s.q and j and type(Nav.steps) == "table" then
      local qx, qt = 0, 0
      for k = j, #Nav.steps do
        local st = Nav.steps[k]
        if type(st) == "table" and st.q == s.q and type(st.val) == "table" then
          qx, qt = qx + (tonumber(st.val.x) or 0), qt + (tonumber(st.val.t) or 0)
        end
      end
      if qx <= 0 then
        line = line .. "; its quest brings no XP in this plan"
      elseif qt > 0 and bid then
        line = line .. format("; its quest from here: %s XP in %s, worth %s at %s", fmtK(qx), fmtT(qt), fmtT(qx * bid), at)
      elseif qt > 0 then
        local rate = qx / qt * 3600
        line = line .. format("; its quest from here: %s XP in %s, %s XP/h", fmtK(qx), fmtT(qt), fmtK(rate))
        if hurdle and hurdle > 0 then
          line = line .. format(" %s the plan's hurdle of %s XP/h", rate >= hurdle and "over" or "under", fmtK(hurdle))
        end
      end
    end
    out[#out + 1] = line
    -- new #45: what the live router's estimate is made of ("25 Bloody Bone Necklace at 16% drop = ~154 kills, 6 camps, ...")
    if type(s.est) == "string" and s.est ~= "" then out[#out + 1] = "  estimate: " .. s.est end
    if type(s.why) == "string" and s.why ~= "" then out[#out + 1] = "  why: " .. s.why end
  end
  local errand = UI.Errand and UI.Errand(Nav, cur)
  if errand then
    out[#out + 1] = "NOW: " .. tostring(errand.head or errand.title or "an errand") .. " (an errand, off the plan's books)"
    entry("NEXT", cur, i)
  else
    entry("NOW", cur, i)
    local ns, nj
    if Nav.NextOpen then ns, nj = Nav:NextOpen(i) end
    if type(ns) == "table" then entry("NEXT", ns, nj) end
  end
  local T = tonumber(book.t) or 0
  if T > 0 and bid then
    local xp, v = tonumber(book.xp) or 0, tonumber(book.v) or 0
    out[#out + 1] = format("the plan: %s XP + %s of other value in %s, worth %s at %s (%.2f s an XP)", fmtK(xp), signT(v),
      fmtT(T), signT(xp * bid + v), at, bid)
  elseif T > 0 then
    local xph, other = (tonumber(book.xp) or 0) / T * 3600, (tonumber(book.xpe) or 0) / T * 3600
    out[#out + 1] = format("the plan: %s XPE/h: %s XP + %s other", fmtK(xph + other), fmtK(xph), fmtK(other))
  end
  return out
end

-- /dr why: NOW and NEXT from the plan's books (UI.WhyValue), the router's last five decisions in plain words,
-- then what is held for later and why.
DR.commands.why = function()
  local say, Nav = DR.Print, DR.Nav
  local fmtT = (Nav and Nav.FmtTime) or function(s) return floor(s) .. "s" end
  local books = UI.WhyValue(Nav)
  for _, line in ipairs(books) do say(line) end
  -- new #85: the stage search's decision record of the plan in hand (NOW, the stay, the runner-up line, the arrival)
  local V6W = DR.Replan and DR.Replan.V6WhyLines
  if V6W then for _, line in ipairs(V6W(Nav and Nav.route)) do say(line) end end
  -- new #39: the hub decision of the live plan (Hubs.lua: leaving here, the next hub's block against the next best)
  local live = Nav and Nav.route and Nav.route.source == "live" and type(Nav.route.live) == "table" and Nav.route.live or nil
  if live and type(live.transition) == "string" then say("hub: " .. live.transition) end
  -- the last node, corpse and water offers, taken or declined, and the side time against its budget
  if DR.Value and DR.Value.OfferLines then
    for _, line in ipairs(DR.Value.OfferLines()) do say(line) end
  end
  local R = DR.Live and DR.Live.Radar -- new #36: the radar's last alert and whether it took NOW
  local rl = R and R.WhyLine and R:WhyLine()
  if rl then say(rl) end
  if not (DR.RouterOn and DR.RouterOn()) then
    local r = Nav and Nav.route
    if #books == 0 then
      say(r and format("why: the route is version %s; router decisions need a version 2 route", tostring(r.version or 1))
        or "why: no route loaded")
    end
  else
    local list = UI.RouterWhy(5)
    if #list == 0 then say("why: no router decisions yet this session") end
    for _, d in ipairs(list) do
      if type(d) == "table" then
        local age = ageOf(d.t)
        say(format("%s%s", age < math.huge and (fmtT(age) .. " ago: ") or "", tostring(d.text or d.kind or "?")))
      end
    end
  end
  if Nav then
    for k, d in ipairs(UI.Deferred(Nav)) do
      if k > 5 then break end
      say(format("held: %s%s%s", d.name, d.level and (" (back at level " .. d.level .. ")") or "",
        (d.why and d.why ~= "") and (": " .. d.why) or ""))
    end
  end
end

