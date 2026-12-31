-- The journey strip above the NOW card (#1234): the stops ahead of the plans, the current one marked, done ones ticked,
-- and the hops of the travel net's own way to the next one. A click folds it to one line.
local _, DR = ...
local UI = DR.UI
local format, floor, max, min = string.format, math.floor, math.max, math.min
local ipairs, type, tonumber, tostring, pcall, concat = ipairs, type, tonumber, tostring, pcall, table.concat
local WIDTH, DOT, settings = UI._.WIDTH, UI._.DOT, UI._.settings

local K = { DONE = 2, AHEAD = 4, WALK_SEC = 60 } -- ticked and coming stops shown; a shorter walk is not a hop of its own
UI.STRIP = K
local SEP = " > " -- (the game font has no arrow glyph)
local TICK = " |TInterface\\Buttons\\UI-CheckBox-Check:11:11|t"
local NOW, DIM, END = "|cffffd200", "|cff9a9a9a", "|r"
local STOP = { ACCEPT = true, TURNIN = true, COMPLETE = true, DUNGEON = true, GRIND = true, BUY = true, CRAFT = true,
  TRAIN = true }
local RIDE = { flight = "fly", boat = "boat to", zeppelin = "zeppelin to", tram = "tram to", portal = "portal to",
  hearth = "hearth to" }

local function npcName(id)
  local t = id and DR.Data.DB("NpcDB")
  if not (t and t.Get) then return nil end
  local ok, v = pcall(t.Get, id, "name")
  return ok and type(v) == "string" and v ~= "" and v or nil
end

-- what a step's stop is called, and whether it needs a group (#1233's mark, else any dungeon run)
local function stopName(s)
  local group = (s.group or s.needsGroup) and true or false
  if s.type == "DUNGEON" then
    local e = DR.Dungeon and DR.Dungeon.Entry and s.key and DR.Dungeon.Entry(s.key)
    return tostring(DR.Sides and DR.Sides.Name(s) or e and e.name or s.name or "a dungeon"), true
  end
  local name = npcName(tonumber(s.npc))
  if not name and s.map and DR.ZoneName then
    local z = DR.ZoneName(s.map)
    if z ~= "an unnamed zone" then name = z end
  end
  if name and s.npc then return name, group end
  return name or (type(s.name) == "string" and s.name) or nil, group, true
end

-- the same spot (percent of the map): a step with no one to name there is part of the stop beside it
local function sameSpot(a, b)
  return a.map == b.map and a.x and b.x and a.y and b.y and math.abs(a.x - b.x) + math.abs(a.y - b.y) < 1.5
end

-- The stops of Nav.steps in route order, the same place twice running as one: { name, group, done, current, step }.
-- cur: the step shown; a stop is done when every step of it is behind cur.
function UI.StripStops(steps, cur)
  local out = {}
  for i, s in ipairs(steps or {}) do
    if STOP[s.type] then
      local name, group, bare = stopName(s)
      if name then
        local last = out[#out]
        if not (last and ((last.name == name and last.group == group) or (bare and sameSpot(s, last.step)))) then
          last = { name = name, group = group, done = true, step = s }
          out[#out + 1] = last
        end
        if i >= cur and last.done then last.done, last.step = false, s end
      end
    end
  end
  for _, st in ipairs(out) do
    if not st.done then st.current = true break end
  end
  return out
end

-- "Onyxia attunement + 2 more": the ticked plans, the first by name
function UI.StripTitle()
  local list = DR.Plans and DR.Plans.Active and DR.Plans.Active()
  if not (list and list[1]) then return nil end
  local first = tostring(list[1].name or "Plan")
  return #list > 1 and format("%s + %d more", first, #list - 1) or first
end

local function label(st)
  return st.group and (st.name .. DOT .. "needs a group") or st.name
end

-- The strip's words. folded: no ticked stops and one coming, for one line.
function UI.StripLine(title, stops, folded)
  local at
  for i, st in ipairs(stops) do if st.current then at = i break end end
  if not at then return nil end
  local parts = {}
  if not folded then
    for i = max(1, at - K.DONE), at - 1 do parts[#parts + 1] = DIM .. label(stops[i]) .. END .. TICK end
  end
  parts[#parts + 1] = NOW .. "[" .. label(stops[at]) .. "]" .. END
  local last = min(#stops, at + (folded and 1 or K.AHEAD))
  for i = at + 1, last do parts[#parts + 1] = label(stops[i]) end
  if #stops > last then parts[#parts + 1] = DIM .. (#stops - last) .. " more" .. END end
  local line = concat(parts, SEP)
  return title and (DIM .. title .. ":" .. END .. " " .. line) or line
end

local function short(name)
  return (tostring(name or "?"):gsub("%s*%b()", ""):match("^([^,]+)")) or "?"
end
local function minutes(sec) return format("%d min", max(1, floor((tonumber(sec) or 0) / 60 + 0.5))) end

-- The hops of a way (TN.Way's legs, never worked out here): { "fly Auberdine 4 min", "boat to Menethil Harbor 5 min" }
function UI.TripHops(way)
  local out = {}
  for _, l in ipairs(way and way.legs or {}) do
    if l.mode == "walk" then
      if (l.sec or 0) >= K.WALK_SEC then out[#out + 1] = "walk " .. minutes(l.sec) end
    else
      local what = l.words or ((RIDE[l.mode] or l.mode) .. " " .. short(l.name))
      out[#out + 1] = what .. " " .. minutes(l.sec)
    end
  end
  return out
end

function UI.TripLine(way)
  local hops = UI.TripHops(way)
  if #hops == 0 or not tonumber(way.sec) then return nil end
  return concat(hops, SEP) .. DOT .. "~" .. minutes(way.sec) .. " in all"
end

-- The rides after the first one ("boat, flight"), nil when there is none: the card must not call them a walk.
function UI.TripThen(legs)
  local out, seen = {}, false
  for _, l in ipairs(legs or {}) do
    if l.mode ~= "walk" then
      if seen then out[#out + 1] = l.mode == "hearth" and "Hearthstone" or l.mode end
      seen = true
    end
  end
  return out[1] and concat(out, ", ") or nil
end

-- #1467: in flight or on board, what the ride is for: the rest of the way from where it lands, then the step.
local OWN_RIDE = { FLY = true, BOAT = true, HEARTH = true, RUN = true } -- the step is a way there: name the one after
local STEP_VERB = { TURNIN = "Turn in", ACCEPT = "Accept", COMPLETE = "Do", GRIND = "Grind", TRAIN = "Train", BUY = "Buy",
  BIND = "Bind" }
local NEXT_RIDE = { flight = "fly", boat = "boat", zeppelin = "zeppelin", tram = "tram", portal = "portal",
  hearth = "Hearthstone" }

local function restLegs(legs)
  local out = {}
  for i, l in ipairs(legs or {}) do
    local nxt = legs[i + 1]
    if l.mode ~= "walk" then
      out[#out + 1] = l.words or ((NEXT_RIDE[l.mode] or l.mode) .. " to " .. short(l.name))
    elseif nxt then
      if (l.sec or 0) >= K.WALK_SEC then
        out[#out + 1] = "on foot" .. (nxt.fromName and (" to " .. short(nxt.fromName)) or "")
      end
    elseif (l.sec or 0) >= (tonumber(UI.CoreK.TRAVEL_SHOW_SEC) or 120) then
      out[#out + 1] = "on foot" -- the last walk ends at the step: said only when it is a leg of its own
    end
  end
  return out
end

-- The texts for the card, longest first (middle legs are cut before the step); nil when the step has no name.
function UI.RideRest(Nav, errand, s)
  local n = DingRushLog and DingRushLog.nav
  if s and OWN_RIDE[s.type] and Nav.NextOpen and n and n.step then s = Nav:NextOpen(n.step) end
  if not s then return nil end
  local name = s.name
  if (type(name) ~= "string" or name == "") and s.q and Nav.QuestName then name = Nav.QuestName(s.q) end
  if type(name) ~= "string" or name == "" then return nil end
  local step = (STEP_VERB[s.type] or "Do") .. " " .. name
  local T, legs = DR.TravelNet, {}
  if T and T.Way and errand.map and s.map and s.x and s.y then
    local off = Nav.HearthRideOff and Nav:HearthRideOff() or false
    local ok, w = pcall(T.Way, { map = errand.map, x = errand.x, y = errand.y }, { map = s.map, x = s.x, y = s.y }, off)
    if not ok then DR:Error("ui ride rest", w)
    elseif type(w) == "table" then legs = restLegs(w.legs) end
  end
  local forms, k = {}, #legs
  local function add(list) forms[#forms + 1] = "then " .. concat(list, ", ") .. ": " .. step end
  if k > 0 then add(legs) end
  if k > 2 then add({ legs[1], legs[k] }) end
  if k > 1 then add({ legs[1] }) end
  forms[#forms + 1] = step
  return forms
end

local function wayTo(Nav, s)
  local T = DR.TravelNet
  if not (T and T.Way and s and s.map and s.x and s.y) or (Nav.Flag and Nav.Flag(UnitOnTaxi)) then return nil end
  local m, x, y = DR.Pos()
  if not m then return nil end
  local off = Nav.HearthRideOff and Nav:HearthRideOff() or false
  local ok, w = pcall(T.Way, { map = m, x = x, y = y, player = true }, { map = s.map, x = s.x, y = s.y }, off)
  if not ok then DR:Error("ui strip way", w) return nil end
  if type(w) ~= "table" or not (w.ride or (tonumber(w.sec) or 0) >= (tonumber(UI.CoreK.TRAVEL_SHOW_SEC) or 120)) then
    return nil
  end
  return w
end

-- the stops and the title, kept until the route, the step or the ticked plans change (a leveling route is long)
local kept
if DR.Plans and DR.Plans.OnChange then DR.Plans.OnChange(function() kept = nil end) end
local function current(steps, cur)
  if not (kept and kept.steps == steps and kept.cur == cur and kept.n == #steps) then
    kept = { steps = steps, cur = cur, n = #steps, stops = UI.StripStops(steps, cur), title = UI.StripTitle() }
  end
  return kept.stops, kept.title
end

-- The strip's two texts: the stops and the trip line (nil: nothing to show). folded: one line, no trip.
function UI.StripText(Nav, folded)
  local n = DingRushLog and DingRushLog.nav
  if not (Nav and Nav.steps and n and n.step) then return nil end
  local stops, title = current(Nav.steps, n.step)
  local line = UI.StripLine(title, stops, folded)
  if not line then return nil end
  local trip
  if not folded then
    for _, st in ipairs(stops) do
      if st.current then trip = UI.TripLine(wayTo(Nav, st.step) or {}) break end
    end
  end
  return line, trip
end

local PAD = 6
local function create(self)
  local f = CreateFrame("Frame", nil, self.frame, BackdropTemplateMixin and "BackdropTemplate" or nil)
  f:SetPoint("BOTTOMLEFT", self.frame, "TOPLEFT", 0, 2)
  f:SetWidth(WIDTH)
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(f)
  bg:SetColorTexture(0, 0, 0, 0.7)
  local function text(under)
    local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", under or f, under and "BOTTOMLEFT" or "TOPLEFT", under and 0 or PAD, under and -2 or -4)
    fs:SetWidth(WIDTH - 2 * PAD)
    fs:SetJustifyH("LEFT")
    return fs
  end
  f.line = text()
  f.trip = text(f.line)
  f:EnableMouse(true)
  f:SetScript("OnMouseUp", DR.Safe("strip fold", function()
    settings().stripFolded = not settings().stripFolded or nil
    UI:Refresh()
  end))
  return f
end

local function height(fs, on)
  if not on then return 0 end
  local h = fs.GetStringHeight and fs:GetStringHeight()
  return type(h) == "number" and h > 0 and h or 12
end

-- From the window's refresh. Folded by a click, and by itself on the small frame (no NEXT card).
function UI:StripRefresh()
  if not self.frame then return end
  local L = self.layout
  local folded = (settings().stripFolded or (L and L.cards and not L.cards.next)) and true or false
  local line, trip = UI.StripText(DR.Nav, folded)
  if not line then
    if self.strip then self.strip:Hide() end
    return
  end
  local f = self.strip or create(self)
  self.strip = f
  if f.line.SetWordWrap then f.line:SetWordWrap(not folded) end
  f.line:SetText(line)
  f.trip:SetText(trip or "")
  f.trip:SetShown(trip ~= nil)
  f:SetHeight(height(f.line, true) + height(f.trip, trip ~= nil) + 10)
  f:Show()
end
