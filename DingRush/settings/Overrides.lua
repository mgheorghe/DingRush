-- DingRush settings, part 5: the active overrides list (#167).
local _, DR = ...
local S = DR.Settings
local format, tostring, type, pairs, ipairs, pcall = string.format, tostring, type, pairs, ipairs, pcall
local min = math.min
local tsort, tconcat = table.sort, table.concat
local say, W, label, button = S._.say, S._.W, S._.label, S._.button

-- #167: the active overrides (what you told the router that differs from its plain plan): one list for the NOW
-- card's chip and the settings page's section. Each clears through its own command's path, which replans.
-- Not listed: zone, dungeon and profession choices, the radar's names, the router's own deferrals.
do
  local O = {}
  DR.Overrides = O
  O.COLOR = "e0a0ff" -- UI.DUNGEON_COLOR as hex

  local function nav() local l = DingRushLog; return type(l) == "table" and type(l.nav) == "table" and l.nav or nil end
  local function qname(q)
    local N = DR.Nav
    return tostring(N and N.QuestName and N.QuestName(q) or q)
  end
  local function sortedNames(set)
    local out = {}
    for q in pairs(set) do out[#out + 1] = { q, qname(q) } end
    tsort(out, function(a, b) return a[2] < b[2] end)
    return out
  end
  local function join(list, n)
    local t = {}
    for i = 1, min(n, #list) do t[i] = list[i][2] end
    local s = tconcat(t, ", ")
    if #list > n then s = s .. format(" +%d", #list - n) end
    return s
  end
  local function again(why)
    local R = DR.Replan
    if R and R.LiveWant then pcall(R.LiveWant, R, why, true) end
    local N = DR.Nav
    if N and N.StepChanged then pcall(N.StepChanged, N) end
    if DR.UI and DR.UI.Refresh then pcall(DR.UI.Refresh, DR.UI) end
  end

  -- {kind, short (one line), tip (what it does), clear = function} in a fixed order
  function O.List()
    local out = {}
    local D = DR.Dungeon
    local mode, ms = nil, nil
    if D and D.Active then mode, ms = D:Active() end
    if mode then
      local only = type(ms) == "table" and ms.mode == "only" -- new #42: /dr dungeon! <name>
      out[#out + 1] = { kind = "dungeon", name = tostring(mode.name),
        short = "Dungeon mode: " .. tostring(mode.name) .. (only and " only" or ""),
        tip = (only and "The route is in dungeon mode, this dungeon alone: its pickups, the run and its turn-ins, nothing else."
          or "The route is in dungeon mode: the dungeon's quests and the runs come first, quests on their way come along.")
          .. " Clear: back to the plain route (/dr dungeon off).",
        clear = function() DR.commands.dungeon("off") end }
    end
    local Su = DR.Setup
    local p = Su and Su.promoted
    if type(p) == "table" then
      out[#out + 1] = { kind = "now", short = "Do this now: " .. tostring(p.head or p.label or "?"),
        tip = "You made this the NOW action; the route plans around it. Clear: back to the route.",
        clear = function() Su:Back("cleared") end }
    end
    local R = DR.Replan
    local held = R and R.Held and R:Held()
    if held then
      out[#out + 1] = { kind = "alt", short = "Route you chose: " .. tostring(held.name or "the other way"),
        tip = "You took the alternative route; its hub is kept as the main one for a while. Clear: the router picks the best hub again.",
        clear = function() R:ClearHeld() end }
    end
    local n = nav()
    if n and type(n.defer) == "table" then
      local set = {}
      for q, e in pairs(n.defer) do if type(e) == "table" and e.user then set[q] = true end end
      if next(set) then
        local list = sortedNames(set)
        out[#out + 1] = { kind = "leave", count = #list, short = "Put off: " .. join(list, 3),
          tip = "You left these for later (/dr leave); the route skips them until the next level or about 20 minutes. Clear: they are open again.",
          clear = function()
            local nn = nav()
            if nn and type(nn.defer) == "table" then
              for q in pairs(set) do nn.defer[q] = nil end
            end
            local Rt = DR.Router
            if Rt and type(Rt.reopened) == "table" then for q in pairs(set) do Rt.reopened[q] = true end end
            again("you cleared the quests you put off")
          end }
      end
    end
    do
      local set = {}
      if n and type(n.failed) == "table" then
        for q, w in pairs(n.failed) do if w == "skipped" and type(q) == "number" then set[q] = true end end
      end
      local sk = type(DingRushLog) == "table" and DingRushLog.liveSkips
      if type(sk) == "table" then for q in pairs(sk) do if type(q) == "number" then set[q] = true end end end
      if next(set) then
        local list = sortedNames(set)
        out[#out + 1] = { kind = "skip", count = #list, short = "Skipped: " .. join(list, 3),
          tip = "You skipped these (/dr skip); the plan leaves them out for a few levels. Clear: the plan may take them again.",
          clear = function()
            local nn = nav()
            local s2 = type(DingRushLog) == "table" and DingRushLog.liveSkips
            for q in pairs(set) do
              if nn and type(nn.failed) == "table" and nn.failed[q] == "skipped" then nn.failed[q] = nil end
              if type(s2) == "table" then s2[q] = nil end
            end
            again("you cleared the quests you skipped")
          end }
      end
    end
    do -- new #59: the class trainer you skipped (Train:RememberSkip)
      local r = type(DingRushLog) == "table" and DingRushLog.trainSkip
      if type(r) == "table" and r.key == DR.CharKey() then
        out[#out + 1] = { kind = "trainskip", count = 1,
          short = format("Skipped: class trainer (level %s)", tostring(r.level or "?")),
          tip = "You skipped the class trainer; the plan leaves it out until a level brings spells you'd train. "
            .. "Clear: the plan may send you there again.",
          clear = function()
            if type(DingRushLog) == "table" then DingRushLog.trainSkip = nil end
            again("you cleared the trainer you skipped")
          end }
      end
    end
    do -- new #65: the trainer spells you marked train or skip (right-click in the trainer window: Train.SetPick)
      local T = DR.Train
      local list = T and T.Picks and T.Picks() or {}
      if #list > 0 then
        local t = {}
        for i = 1, min(3, #list) do t[i] = list[i].pick .. " " .. list[i].name end
        local s = tconcat(t, ", ") .. (#list > 3 and format(" +%d", #list - 3) or "")
        out[#out + 1] = { kind = "trainpick", count = #list, short = "Trainer: " .. s,
          tip = "Spells you marked train or skip in the class trainer window (right-click a spell); they win over "
            .. "DingRush's want list. Clear: back to the want list.",
          clear = function() T.ClearPicks() end }
      end
    end
    local L = DR.Live
    if L and type(L.dismissed) == "table" then
      local byT, now = {}, GetTime()
      for k, t in pairs(L.dismissed) do
        if type(t) == "number" and t > now then
          local g = byT[t] or { keys = {}, name = nil }
          byT[t] = g
          g.keys[#g.keys + 1] = k
          local ks = tostring(k)
          if not g.name or (g.name:find(":", 1, true) and not ks:find(":", 1, true)) then g.name = ks end
        end
      end
      local ts = {}
      for t in pairs(byT) do ts[#ts + 1] = t end
      tsort(ts)
      if #ts > 0 then
        local names2, keys = {}, {}
        for _, t in ipairs(ts) do
          names2[#names2 + 1] = { 0, byT[t].name }
          for _, k in ipairs(byT[t].keys) do keys[#keys + 1] = k end
        end
        out[#out + 1] = { kind = "hidden", count = #ts, short = "Hidden stops: " .. join(names2, 3),
          tip = "Next/Skip hid these side stops for 30 minutes. Clear: they show again.",
          clear = function()
            for _, k in ipairs(keys) do L.dismissed[k] = nil end
            if L.Tick then pcall(L.Tick, L) end
            again("you cleared the hidden stops")
          end }
      end
    end
    return out
  end

  function O.Count() return #O.List() end

  -- The chip: text, hex colour, the list. Dungeon mode first ("D: Gnomeregan", "+N" with others), else a
  -- neutral "N overrides". nil when there is none.
  function O.Chip(list)
    list = list or O.List()
    if #list == 0 then return nil end
    if list[1].kind == "dungeon" then
      local t = "D: " .. list[1].name
      if #list > 1 then t = t .. format(" +%d", #list - 1) end
      return t, O.COLOR, list
    end
    return format("%d override%s", #list, #list == 1 and "" or "s"), "c8c8c8", list
  end

  -- The hover lines for the chip (title, one line per override with what it does, the hint).
  function O.Tip(list)
    list = list or O.List()
    local lines = { { title = "Active overrides" } }
    for _, e in ipairs(list) do
      lines[#lines + 1] = e.short
      lines[#lines + 1] = "  " .. e.tip
    end
    lines[#lines + 1] = "|cff8cbfffRight-click: clear " .. (list[1] and list[1].short or "the first") .. "|r"
    lines[#lines + 1] = "|cff8cbfffEsc > Options > AddOns > DingRush: all of them|r"
    return lines
  end

  local function done()
    if DR.UI and DR.UI.Refresh then pcall(DR.UI.Refresh, DR.UI) end
    if S.panel and S.panel.IsShown and S.panel:IsShown() then S:Refresh() end
  end

  -- Clear one entry (as O.List built it), a plain function.
  function O.Clear(e)
    if type(e) ~= "table" or type(e.clear) ~= "function" then return false end
    local ok, err = pcall(e.clear)
    if not ok then DR:Error("override clear", err) return false end
    done()
    return true
  end
  -- The first one (what the chip shows).
  function O.ClearFirst()
    local l = O.List()
    return l[1] and O.Clear(l[1]) or false
  end
  function O.ClearAll()
    local n = 0
    for _, e in ipairs(O.List()) do if O.Clear(e) then n = n + 1 end end
    return n
  end

  DR.commands.overrides = function(rest)
    if tostring(rest or ""):lower():find("^clear") then
      local n = O.ClearAll()
      say(format("cleared %d override%s", n, n == 1 and "" or "s"))
      return
    end
    local list = O.List()
    if #list == 0 then say("no active overrides") return end
    for _, e in ipairs(list) do say(e.short) end
    say("/dr overrides clear - clears them all")
  end

  -- The settings page's section: a header with "Clear all" and ROWS rows (label + Clear), refreshed with the page.
  O.ROWS = 6
  function O.Section(f, y)
    local clearAll = button(f, "Clear all", 150, y + 4, 90, function() O.ClearAll() end)
    label(f, "Active overrides", "GameFontNormal", 12, y)
    y = y - 26
    local none = label(f, "None: the route is the router's own plan.", "GameFontDisable", 32, y - 4, W - 60)
    local rows = {}
    for i = 1, O.ROWS do
      local ry = y - (i - 1) * 24
      local txt = label(f, "", "GameFontHighlight", 32, ry - 4, W - 160)
      local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
      b:SetPoint("TOPLEFT", f, "TOPLEFT", W - 110, ry + 2)
      b:SetSize(80, 22)
      b:SetText("Clear")
      b:SetScript("OnClick", DR.Safe("settings override clear", function() if b.entry then O.Clear(b.entry) end end))
      b:SetScript("OnEnter", DR.Safe("settings override tip", function(self)
        if GameTooltip and self.entry then
          GameTooltip:SetOwner(self, "ANCHOR_TOP")
          GameTooltip:AddLine(tostring(self.entry.tip), 1, 1, 1, true)
          GameTooltip:Show()
        end
      end))
      b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
      rows[i] = { text = txt, btn = b }
    end
    S.controls[#S.controls + 1] = { refresh = function()
      local list = O.List()
      none:SetShown(#list == 0)
      clearAll:SetShown(#list > 0)
      for i, r in ipairs(rows) do
        local e = list[i]
        r.btn.entry = e
        r.text:SetText(e and e.short or "")
        r.btn:SetShown(e ~= nil)
      end
    end }
    S.overrideRows = rows
    return y - O.ROWS * 24 - 8
  end
end
