-- Dungeon map window (#783): the dungeon you're in as an area map (no position inside an instance), the sub-zone's
-- area lit, bosses down / next and the next objective from the run the dungeon card keeps, a dot in the open-world
-- caves; D.LiveFields puts the same into the Live line (#504, docs/LIVE.md).
local DR = DingRush
local D = DR.Dungeon

local format, lower, tostring, tonumber, type, ipairs, pairs, pcall, min, max, floor = string.format, string.lower,
  tostring, tonumber, type, ipairs, pairs, pcall, math.min, math.max, math.floor

-- The sub-zone text ("" outside any): GetSubZoneText, else GetMinimapZoneText (both work inside instances).
function D.SubZone()
  local s = type(GetSubZoneText) == "function" and DR.Plain(GetSubZoneText()) or nil
  if type(s) ~= "string" or s == "" then s = type(GetMinimapZoneText) == "function" and DR.Plain(GetMinimapZoneText()) end
  return type(s) == "string" and s or ""
end

-- In a dungeon's open-world caves: key, map x, y (percent); nil elsewhere.
local function outerCave()
  local map, x, y = DR.Pos()
  map, x, y = tonumber(map), tonumber(x), tonumber(y)
  if not (map and x and y) then return nil end
  for key, m in pairs(DR.DungeonMaps or {}) do
    local o = m.outer
    if o and o.map == map and x >= o.x0 and x <= o.x1 and y >= o.y0 and y <= o.y1 then return key, x, y end
  end
  return nil
end

-- A quest's objective counts summed: done, need (the Live line's q); nil without counted objectives.
-- (D.QuestProgress, Inside.lua, is the HUD's "objectives finished of all" text.)
local function counts(q)
  local get = C_QuestLog and C_QuestLog.GetQuestObjectives
  if not q or type(get) ~= "function" then return nil end
  local ok, list = pcall(get, q)
  if not ok or type(list) ~= "table" then return nil end
  local have, need = 0, 0
  for _, o in ipairs(list) do
    local h, n = tonumber(DR.Plain(o.numFulfilled)), tonumber(DR.Plain(o.numRequired))
    if h and n and n > 0 then have, need = have + min(h, n), need + n end
  end
  if need == 0 then return nil end
  return have, need
end

local function sameName(a, b) return type(a) == "string" and type(b) == "string" and lower(a) == lower(b) end

-- The area of map m that sub-zone text `zone` names (its name or an `also` alias), or nil.
function D.MapArea(m, zone)
  for i, a in ipairs(m and m.areas or {}) do
    if sameName(a.name, zone) then return a, i end
    for _, n in ipairs(a.also or {}) do if sameName(n, zone) then return a, i end end
  end
  return nil
end

local seenZones = {} -- [key] = {names in visit order}: the areas of a dungeon with no layout, as you meet them
D.mapSeen = seenZones

-- D:MapState() -> nil outside a dungeon and its caves; else {key, name, e, m (layout or nil), zone, area (index),
-- bosses = {{name, npc, down, next, rare, plan, area, one, src (the entry's row), order}}, down, total, next (boss),
-- obj = {q, name, have, need}, outer, x, y}.
function D:MapState()
  local e, outer, x, y = self:MapHere(), false, nil, nil
  if not e then
    local key
    key, x, y = outerCave()
    if not key then return nil end
    e, outer = D.Entry(key) or { key = key, name = key, bosses = {} }, true
  end
  local m = DR.DungeonMaps and DR.DungeonMaps[e.key]
  local zone = D.SubZone()
  local _, ai = D.MapArea(m, zone)
  if not m and zone ~= "" then
    local seen = seenZones[e.key] or {}
    seenZones[e.key] = seen
    local have
    for i, n in ipairs(seen) do if n == zone then have = i end end
    if not have then seen[#seen + 1] = zone; have = #seen end
    ai = have
  end
  local list = type(e.bosses) == "table" and e.bosses or {}
  local killed = D.OneDown(list, D.RunKilled(e))
  local nb = (not outer) and self:NextBoss(e) or nil
  local from = D.LastDown(list, killed)
  local st = { key = e.key, name = e.name or e.key, e = e, m = m, zone = zone, area = ai, bosses = {}, down = 0,
    total = 0, next = nb, outer = outer, x = x, y = y }
  local nOrder = 0
  for i, b in ipairs(list) do
    if not b.trash then
      local down = b.npc and killed[b.npc] and true or false
      -- #901: plan = a boss D:NextBoss names (or one down): the route's; area: its anchor without a spawn
      local row = { name = b.name, npc = b.npc, down = down, next = (b == nb), rare = b.rare,
        plan = down or (not outer and D.WillName(b, i, from)), area = b.area, one = b.one, src = not e.raid and b or nil } -- #1557: no loot advice in a raid
      if row.plan and not down then nOrder = nOrder + 1; row.order = nOrder end -- #902: run order, 1 = next
      st.bosses[#st.bosses + 1] = row
      if not b.rare and not b.optional and not D.Spared(b) then
        st.total = st.total + 1
        if down then st.down = st.down + 1 end
      end
    end
  end
  if not outer then
    local ok, iq = pcall(D.InsideQuests, { type = "DUNGEON", key = e.key })
    local o = ok and type(iq) == "table" and iq.open and iq.open[1]
    if o then
      local have, need = counts(o.q)
      st.obj = { q = o.q, name = o.name, have = have, need = need }
    end
  end
  return st
end

-- The Live line's dungeon fields (#783; docs/LIVE.md): put(key, value), clean(text, n) from Stream.Line.
function D.LiveFields(put, clean)
  local ok, st = pcall(D.MapState, D)
  if not ok or not st then return end
  put("u", clean(st.key, 32))
  if st.zone ~= "" then put("ua", clean(st.zone, 32)) end
  local ids = {}
  for _, b in ipairs(st.bosses) do if b.down and b.npc then ids[#ids + 1] = tostring(b.npc) end end
  put("ub", #ids > 0 and table.concat(ids, ",") or "-")
  if st.next and st.next.npc and not st.e.raid then put("un", tonumber(st.next.npc)) end
  local o = st.obj
  if o then put("uo", o.have and format("%d:%d/%d", o.q, o.have, o.need) or tostring(o.q)) end
  local wx, wy, r = D.MapPos()
  if wx and not st.outer then put("ux", floor(wx + 0.5)); put("uy", floor(wy + 0.5)); put("ur", floor(r + 0.5)) end
end

---------------------------------------------------------------------------------------------------- the window
local W, H, MAPH = 340, 330, 230
local LIT, DIM, BOX = { 0.95, 0.75, 0.2, 0.45 }, { 0.3, 0.3, 0.35, 0.35 }, { 0.12, 0.12, 0.16, 0.9 }

local function bossText(b)
  local c = b.down and "808080" or (b.next and "ffd100" or "ffffff")
  return format("|cff%s%s%s%s|r", c, b.down and "x " or (b.next and "> " or ""), b.order and (b.order .. ". ") or "",
    tostring(b.name or "?"))
end

D.MAP_PLACE = { "CENTER", "CENTER", 300, 0 } -- the window's place until dragged (D.MapReset puts it back)
local frame
local function build()
  if frame or type(CreateFrame) ~= "function" then return frame end
  local f = CreateFrame("Frame", "DingRushDungeonMap", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  f:SetSize(W, H)
  f:SetPoint(D.MAP_PLACE[1], UIParent, D.MAP_PLACE[2], D.MAP_PLACE[3], D.MAP_PLACE[4])
  f:SetFrameStrata("MEDIUM")
  f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  if f.SetBackdrop then
    f:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    f:SetBackdropColor(0, 0, 0, 0.85)
  end
  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.title:SetPoint("TOPLEFT", 10, -8)
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)
  f.map = CreateFrame("Frame", nil, f)
  f.map:SetSize(W - 20, MAPH)
  f.map:SetPoint("TOPLEFT", 10, -26)
  f.boxes = {}
  f.dot = f.map:CreateTexture(nil, "OVERLAY")
  f.dot:SetSize(8, 8)
  f.dot:SetColorTexture(0.2, 1, 0.3, 1)
  f.ring = f.map:CreateTexture(nil, "ARTWORK")
  f.ring:SetColorTexture(0.2, 1, 0.3, 0.18)
  f.info = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.info:SetPoint("TOPLEFT", f.map, "BOTTOMLEFT", 0, -6)
  f.info:SetWidth(W - 20)
  f.info:SetJustifyH("LEFT")
  f.wait = 0
  f:SetScript("OnUpdate", function(self, dt)
    self.wait = self.wait - (dt or 0)
    if self.wait > 0 then return end
    self.wait = 0.5
    D.MapDraw()
  end)
  if D.MapGrip then D.MapGrip(f) end
  f:Hide()
  frame = f
  D.mapFrame = f
  return f
end

local function box(f, i)
  local b = f.boxes[i]
  if b then return b end
  b = { tex = f.map:CreateTexture(nil, "BACKGROUND"), edge = f.map:CreateTexture(nil, "BORDER"),
    label = f.map:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"),
    list = f.map:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") }
  b.label:SetJustifyH("LEFT"); b.list:SetJustifyH("LEFT")
  f.boxes[i] = b
  return b
end

-- The areas to draw: the layout's, else the sub-zones met in this dungeon stacked in visit order.
local function areasOf(st)
  if st.m then return st.m.areas end
  local out, seen = {}, seenZones[st.key] or {}
  local n = #seen
  for i, name in ipairs(seen) do
    out[i] = { name = name, x = 0.02, y = 0.02 + (i - 1) * 0.96 / n, w = 0.96, h = 0.96 / n - 0.02 }
  end
  return out
end

-- Boss names placed in an area; with no layout, every boss goes in the info text.
local function bossesIn(st, a)
  local t = {}
  for _, n in ipairs(a.bosses or {}) do
    for _, b in ipairs(st.bosses) do if sameName(b.name, n) then t[#t + 1] = bossText(b) end end
  end
  return table.concat(t, "\n")
end

-- The estimate (Pos.lua) in map pixels: px, py, radius px. D.MapToPx (#846) when it exists; else the box of
-- the instance's spawns scaled to the map (north up, west left).
local bounds = {}
function D.MapPosPx(st, mw, mh)
  local wx, wy, r = D.MapPos()
  if not wx then return nil end
  local v = D.artView -- #846: on the floor art, at its pan and zoom (D.ArtLayout keeps the marks there)
  if v and v.key == st.key then
    local px, py = D.MapToPx(wx, wy)
    v.pos = px and { wx, wy, r } or nil
    if px then return px, py, r * v.s end
  end
  local map = st.e and tonumber(st.e.instance)
  local sp = map and DR.DungeonSpawns and DR.DungeonSpawns[map]
  if not sp then return nil end
  local b = bounds[map]
  if not b then
    b = { 1e9, 1e9, -1e9, -1e9 }
    for _, pts in pairs(sp) do
      for i = 1, #pts - 1, 2 do
        b[1], b[2], b[3], b[4] = min(b[1], pts[i]), min(b[2], pts[i + 1]), max(b[3], pts[i]), max(b[4], pts[i + 1])
      end
    end
    bounds[map] = b
  end
  local s = min(mw / max(1, b[4] - b[2]), mh / max(1, b[3] - b[1]))
  return (b[4] - wy) * s, (b[3] - wx) * s, r * s
end

function D.MapDraw()
  local f = build()
  if not f then return nil end
  local st = D:MapState()
  if not st then
    f.title:SetText("Dungeon map: not in a dungeon"); f.info:SetText("")
    if D.RunRows then D.RunRows(f, nil, nil, nil, nil, rawget(f, "mapH") or MAPH) end
    if D.LevelButton then D.LevelButton(f) end
    return nil
  end
  f.title:SetText(format("%s%s", tostring(st.name), st.zone ~= "" and (" - " .. st.zone) or ""))
  local mw, mh = W - 20, MAPH
  if D.MapSize then mw, mh = D.MapSize(f, st) end -- #846: saved from the corner grip, larger with art
  if D.RoutePlan then D.RoutePlan(st) end -- #849: the walk to the next boss and on
  local art = D.ArtDraw and D.ArtDraw(f, st, mw, mh) -- #846: the floor art replaces the boxes
  if D.MapOpaque then D.MapOpaque(f, art) end -- #849: nothing of the world shows through the art
  local av = art and D.artView or nil
  if D.LevelButton then D.LevelButton(f, av and av.key, av and av.a) end -- #903: auto / low / mid / high
  local areas = art and {} or areasOf(st)
  for i, a in ipairs(areas) do
    local b = box(f, i)
    local lit = (i == st.area)
    b.tex:ClearAllPoints(); b.tex:SetPoint("TOPLEFT", f.map, "TOPLEFT", a.x * mw, -a.y * mh)
    b.tex:SetSize(a.w * mw, a.h * mh)
    b.tex:SetColorTexture(BOX[1], BOX[2], BOX[3], BOX[4])
    b.edge:ClearAllPoints(); b.edge:SetPoint("TOPLEFT", b.tex, "TOPLEFT", -2, 2)
    b.edge:SetPoint("BOTTOMRIGHT", b.tex, "BOTTOMRIGHT", 2, -2)
    local c = lit and LIT or DIM
    b.edge:SetColorTexture(c[1], c[2], c[3], c[4])
    b.label:ClearAllPoints(); b.label:SetPoint("TOPLEFT", b.tex, "TOPLEFT", 4, -3)
    b.label:SetText((lit and "|cffffd100" or "|cffb0b0b0") .. tostring(a.label or a.name) .. "|r")
    b.list:ClearAllPoints(); b.list:SetPoint("TOPLEFT", b.label, "BOTTOMLEFT", 0, -2)
    b.list:SetText(bossesIn(st, a))
    b.lit = lit
    for _, r in pairs(b) do if type(r) == "table" and r.Show then r:Show() end end
  end
  for i = #areas + 1, #f.boxes do
    for _, r in pairs(f.boxes[i]) do if type(r) == "table" and r.Hide then r:Hide() end end
  end
  -- the dot: only in the open-world caves, the box of the outer area scaled from the map percent
  local o = st.m and st.m.outer
  local oa = o and D.MapArea(st.m, o.area)
  f.dotAt = nil
  if st.outer and oa and st.x then
    local fx, fy = (st.x - o.x0) / (o.x1 - o.x0), (st.y - o.y0) / (o.y1 - o.y0)
    local px, py = (oa.x + fx * oa.w) * mw, (oa.y + fy * oa.h) * mh
    f.dot:ClearAllPoints(); f.dot:SetPoint("CENTER", f.map, "TOPLEFT", px, -py); f.dot:Show()
    f.dotAt = { px, py }
  else
    f.dot:Hide()
  end
  local ppx, ppy, pr
  if D.artView then D.artView.pos = nil end
  if not st.outer then ppx, ppy, pr = D.MapPosPx(st, mw, mh) end
  f.ring:Hide()
  if art then
    if ppx then f.dot:Hide(); f.dotAt = { ppx, ppy, pr } end
    D.ArtLayout(f)
  elseif ppx then
    f.dot:ClearAllPoints(); f.dot:SetPoint("CENTER", f.map, "TOPLEFT", ppx, -ppy); f.dot:Show()
    f.ring:ClearAllPoints(); f.ring:SetPoint("CENTER", f.map, "TOPLEFT", ppx, -ppy)
    f.ring:SetSize(max(8, 2 * pr), max(8, 2 * pr)); f.ring:Show()
    f.dotAt = { ppx, ppy, pr }
  end
  -- #1019: behind "More": the count, the guide, the skips (D.RunRows), the quest, the help, your place
  local lines = { format("Bosses down: %d of %d.", st.down, st.total) }
  local you = av and av.you or nil -- your level, whatever the level button shows
  for _, l in ipairs(D.GuideLines and D.GuideLines(st, you, av and rawget(f, "art") or nil) or {}) do -- #903
    lines[#lines + 1] = l
  end
  if not st.m and not art then
    local t = {}
    for _, b in ipairs(st.bosses) do t[#t + 1] = bossText(b) end
    if #t > 0 then lines[#lines + 1] = table.concat(t, ", ") end
  end
  if st.obj then
    lines[#lines + 1] = "Quest: " .. tostring(st.obj.name) ..
      (st.obj.have and format(" %d/%d", st.obj.have, st.obj.need) or "")
  end
  local _, _, pyd, src, _, who = D.MapPos()
  if art then lines[#lines + 1] = "|cff808080Drag to pan, wheel to zoom, right-click to fit, shift-click: you are here.|r" end
  if not st.outer then
    local note = D.MapPosNote and D.MapPosNote()
    lines[#lines + 1] = "|cff808080" .. (st.zone ~= "" and ("You are in " .. D.The(st.zone) .. ". ") or "")
      .. (pyd and format("Your place is %s, within %d yd.", D.MapPosWords(src, who), floor(pyd + 0.5))
      or tostring(D.MapPosWhy and D.MapPosWhy() or "No position yet.")) .. (note and (" " .. note) or "") .. "|r"
  end
  if D.RunRows then D.RunRows(f, st, you, lines, mw, mh) end -- #902, #1019: the next boss, the way, the rest
  return st
end

function D.MapShow(on)
  local f = build()
  if not f then return false end
  if on == nil then on = not f:IsShown() end
  if on then f:Show(); D.MapDraw() else f:Hide() end
  return on
end

-- Opens by itself on entering a dungeon (settings.dungeonMapAuto, default on). A plan not ready yet (#1067): its addon's
-- load, decode, level grid, the walk route, then the window, each on its own frame (D.PlanCold, D.PlanWarm).
local opening, stepOpen, steps, routed -- the key of the dungeon whose window is opening, the steps done, route warm
local function open(e, s)
  local map = tonumber(e.instance)
  if map and D.PlanCold and s.dungeonMapStyle ~= "tiles" and not (D.planUi and D.planUi.broken) and D.PlanCold(map)
    and C_Timer and C_Timer.After then
    opening, steps, routed = e.key, 0, false
    C_Timer.After(0, stepOpen)
    return
  end
  opening = nil
  D.MapShow(true)
end
stepOpen = DR.Safe("dungeonmap open", function()
  local e = D:MapHere()
  if not (e and opening and e.key == opening) then opening = nil; return end
  local map = tonumber(e.instance)
  if map and D.PlanCold(map) and steps < 5 then
    steps = steps + 1
    D.PlanWarm(map)
    C_Timer.After(0, stepOpen)
    return
  end
  if not routed then -- the walk graph's trees, built once per map
    routed = true
    local st = D:MapState()
    if st and D.RoutePlan then D.RoutePlan(st) end
    C_Timer.After(0, stepOpen)
    return
  end
  opening = nil
  D.MapShow(true)
end)

local function auto()
  local s = DR.U and DR.U.settings and DR.U.settings() or {}
  if s.dungeonMapAuto == false then return end
  local e = D:MapHere()
  if e and not D.mapWasIn then open(e, s) end
  D.mapWasIn = e ~= nil
end
local safe = function(fn) return DR.Safe("dungeonmap", fn) end
DR:On("PLAYER_ENTERING_WORLD", safe(auto))
DR:On("ZONE_CHANGED_NEW_AREA", safe(auto))
DR.MapAuto = auto

-- /dr dungeon map (and /dr map dungeon): the window on or off (dungeon/Module.lua loads this file first).
local base = DR.commands.dungeon
DR.commands.dungeon = function(rest, mode)
  local cmd = lower(tostring(rest or "")):gsub("^%s+", ""):gsub("%s+$", "")
  if cmd == "map" then
    local on = D.MapShow()
    DR.Print("the dungeon map is " .. (on and "open" or "closed"))
    return
  end
  return base(rest, mode)
end
