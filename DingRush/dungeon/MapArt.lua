-- Dungeon floor art (#846): the client's WMO minimap tiles (DR.DungeonArt, MapArtData.lua) drawn to scale in the
-- map window: drag to pan, wheel to zoom, right-click to fit, bosses at their spawn spots, a floor picker; and
-- D.MapToPx, world yards to map pixels, for the position dot (#847). Without art the window keeps its boxes.
local _, DR = ...
local D = DR.Dungeon

local format, min, max, ipairs, type, tostring, tonumber, unpack, floor, concat = string.format, math.min, math.max,
  ipairs, type, tostring, tonumber, unpack, math.floor, table.concat
local pcall, tinsert = pcall, table.insert

local ZOOM, ZMIN, ZMAX = 1.25, 0.5, 16 -- wheel step, and the zoom range as multiples of the fitted scale
local WING = 150 -- yards around the next boss the default view fits (one wing, not the whole of Dire Maul)
local MERGE, LABEL_H = 10, 12 -- marks closer than MERGE px share one label; a label's height
D.artViews = D.artViews or {} -- [key] = the last view of a dungeon, kept while the session lasts

function D.ArtOf(key) return key and DR.DungeonArt and DR.DungeonArt[key] or nil end

-- World box of a floor's tiles (all floors when fl is nil), only those within r yards of (fx, fy) when given:
-- south x0, north x1, east y0, west y1.
local function bounds(a, fl, fx, fy, r)
  local t, sz, x0, x1, y0, y1 = a.t, a.size, nil, nil, nil, nil
  for i = 1, #t, 4 do
    local x, y = t[i + 1], t[i + 2]
    if (fl == nil or t[i + 3] == fl) and (not fx or (x - sz < fx + r and x > fx - r and y - sz < fy + r and y > fy - r)) then
      x0, x1 = min(x0 or x - sz, x - sz), max(x1 or x, x)
      y0, y1 = min(y0 or y - sz, y - sz), max(y1 or y, y)
    end
  end
  return x0, x1, y0, y1
end

-- A view of dungeon key fitted to a w x h map on floor fl, to the tiles within r yards of (fx, fy) when given:
-- {key, a, w, h, cx, cy (world centre), s (px per yard), fit (the whole floor's scale), floor}.
function D.ArtFit(key, w, h, fl, fx, fy, r)
  local a = D.ArtOf(key)
  if not a or type(a.t) ~= "table" or #a.t < 4 then return nil end
  fl = fl or 0
  local x0, x1, y0, y1 = bounds(a, fl)
  if not x0 then fl = 0; x0, x1, y0, y1 = bounds(a) end
  local fit = min(w / max(1, y1 - y0), h / max(1, x1 - x0))
  if fx and fy then
    local f0, f1, g0, g1 = bounds(a, fl, fx, fy, r or WING)
    if f0 then x0, x1, y0, y1 = f0, f1, g0, g1 end
  end
  local s = min(w / max(1, y1 - y0), h / max(1, x1 - x0), fit * ZMAX)
  local v = { key = key, a = a, w = w, h = h, cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, s = s, fit = fit, floor = fl }
  D.artViews[key] = v
  return v
end

-- D.MapToPx(x, y) -> px right, py down from the map's top-left, of cMaNGOS yards x (north) and y (west), the same
-- order as UnitPosition's first two returns; nil when no art is shown. D.PxToMap is its inverse.
function D.MapToPx(x, y)
  local v = D.artView
  if not v or type(x) ~= "number" or type(y) ~= "number" then return nil end
  return v.w / 2 + (v.cy - y) * v.s, v.h / 2 + (v.cx - x) * v.s
end

function D.PxToMap(px, py)
  local v = D.artView
  if not v then return nil end
  return v.cx - (py - v.h / 2) / v.s, v.cy - (px - v.w / 2) / v.s
end

-- Zoom by `steps` wheel clicks, keeping the point under (px, py) (default the centre) where it is.
function D.ArtZoom(steps, px, py)
  local v = D.artView
  if not v then return nil end
  px, py = px or v.w / 2, py or v.h / 2
  local x, y = D.PxToMap(px, py)
  v.s = min(v.fit * ZMAX, max(v.fit * ZMIN, v.s * ZOOM ^ steps))
  v.cx, v.cy = x + (py - v.h / 2) / v.s, y + (px - v.w / 2) / v.s
  return v.s
end

function D.ArtPan(dx, dy) -- the map follows a drag of dx right, dy down (pixels)
  local v = D.artView
  if not v then return end
  v.cx, v.cy = v.cx + dy / v.s, v.cy + dx / v.s
end

-- The tiles of the view's floor that touch the map: {fid, px, py, size} in pixels (a reused list), and its count.
local vis, visN = {}, 0
function D.ArtVisible(v)
  v = v or D.artView
  visN = 0
  if not v then return vis, 0 end
  local a, t = v.a, v.a.t
  local size = a.size * v.s
  for i = 1, #t, 4 do
    if t[i + 3] == v.floor then
      local px, py = v.w / 2 + (v.cy - t[i + 2]) * v.s, v.h / 2 + (v.cx - t[i + 1]) * v.s
      if px < v.w and py < v.h and px + size > 0 and py + size > 0 then
        visN = visN + 1
        local r = vis[visN] or {}
        vis[visN] = r
        r[1], r[2], r[3], r[4] = t[i], px, py, size
      end
    end
  end
  for i = visN + 1, #vis do vis[i] = nil end
  return vis, visN
end

-- The floor a boss stands on, else 0.
local function bossFloor(a, npc)
  local b = npc and a.bosses and a.bosses[npc]
  return b and b[3] or 0
end

---------------------------------------------------------------------------------------------------- drawing
local function canvas(f)
  local have = rawget(f, "art")
  if have then return have end
  local c = CreateFrame("Frame", nil, f.map)
  c:SetAllPoints(f.map)
  if c.SetClipsChildren then c:SetClipsChildren(true) end
  c:EnableMouse(true)
  if c.EnableMouseWheel then c:EnableMouseWheel(true) end
  c.tiles, c.marks = {}, {}
  c.ring = c:CreateTexture(nil, "ARTWORK")
  c.ring:SetColorTexture(0.2, 1, 0.3, 0.25)
  c.dot = c:CreateTexture(nil, "OVERLAY", nil, 7)
  c.dot:SetSize(8, 8)
  c.dot:SetColorTexture(0.2, 1, 0.3, 1)
  local function cursor()
    local x, y = GetCursorPosition()
    local sc = c:GetEffectiveScale() or 1
    return (x or 0) / sc - (c:GetLeft() or 0), (c:GetTop() or 0) - (y or 0) / sc
  end
  c:SetScript("OnMouseWheel", function(_, delta)
    local px, py = cursor()
    D.ArtZoom(delta, px, py); D.ArtLayout(f)
  end)
  c:SetScript("OnMouseDown", function(_, btn)
    if btn == "RightButton" then
      local v = D.artView
      if v then D.artView = D.ArtFit(v.key, v.w, v.h, v.floor); D.ArtLayout(f) end
      return
    end
    c.drag = { cursor() }
  end)
  c:SetScript("OnMouseUp", function() c.drag = nil end)
  c:SetScript("OnUpdate", function()
    local d = rawget(c, "drag")
    if not d then return end
    local px, py = cursor()
    if px ~= d[1] or py ~= d[2] then D.ArtPan(px - d[1], py - d[2]); d[1], d[2] = px, py; D.ArtLayout(f) end
  end)
  local fb = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  fb:SetSize(70, 18)
  fb:SetPoint("TOPRIGHT", f.map, "TOPRIGHT", -2, -2)
  fb:SetScript("OnClick", function() D.ArtFloor() end)
  c.floorBtn = fb
  f.art = c
  return c
end

-- Places the tiles and boss marks of the open view (no MapState: pan and zoom call it every frame they move).
function D.ArtLayout(f)
  local c, v = f and rawget(f, "art"), D.artView
  if not (c and v) then return end
  local list, n = D.ArtVisible(v)
  local tc = v.a.tc
  for i = 1, n do
    local r, tx = list[i], c.tiles[i]
    if not tx then tx = c:CreateTexture(nil, "BACKGROUND"); c.tiles[i] = tx end
    tx:SetTexture(r[1])
    if tc then tx:SetTexCoord(unpack(tc)) end
    tx:ClearAllPoints(); tx:SetPoint("TOPLEFT", c, "TOPLEFT", r[2], -r[3]); tx:SetSize(r[4] + 0.5, r[4] + 0.5)
    tx:Show()
  end
  for i = n + 1, #c.tiles do c.tiles[i]:Hide() end
  c.shown = n
  local p = v.pos -- #847's estimate {x, y, yards}: the dot and its accuracy square, set by D.MapPosPx
  local qx, qy
  if p then qx, qy = D.MapToPx(p[1], p[2]) end
  if qx then
    local d = max(8, 2 * p[3] * v.s)
    c.dot:ClearAllPoints(); c.dot:SetPoint("CENTER", c, "TOPLEFT", qx, -qy); c.dot:Show()
    c.ring:ClearAllPoints(); c.ring:SetPoint("CENTER", c, "TOPLEFT", qx, -qy); c.ring:SetSize(d, d); c.ring:Show()
    c.posAt = { qx, qy, d }
  else
    c.dot:Hide(); c.ring:Hide(); c.posAt = nil
  end
  for _, m in ipairs(c.marks) do
    local b = m.spot
    local px, py
    if b then px, py = D.MapToPx(b[1], b[2]) end
    if px and b[3] == v.floor and px >= 0 and py >= 0 and px <= v.w and py <= v.h then
      m.btn:ClearAllPoints(); m.btn:SetPoint("CENTER", c, "TOPLEFT", px, -py); m.btn:Show()
      m.at = { px, py }
    else
      m.btn:Hide(); m.at = nil
    end
  end
  D.ArtLabels(c, v)
  if D.RouteLayout then D.RouteLayout(c, v) end
  D.ArtZoneLayout(c, v)
end

local function plainOf(g)
  local t = {}
  for _, m in ipairs(g.marks) do t[#t + 1] = m.name end
  return concat(t, ", ")
end

-- The marks on the map in spots: marks closer than MERGE px share one (the next boss first). Only the next boss's
-- spot and the hovered one get a label, kept inside the map and off each other; the rest have a tooltip.
function D.ArtLabels(c, v)
  local spots = {}
  for _, m in ipairs(c.marks) do
    m.label:Hide(); m.lab, m.group = nil, nil
    local at = m.at
    if at then
      local g
      for _, s in ipairs(spots) do
        if (s.px - at[1]) ^ 2 + (s.py - at[2]) ^ 2 < MERGE * MERGE then g = s; break end
      end
      if not g then g = { px = at[1], py = at[2], marks = {} }; spots[#spots + 1] = g end
      if m.next then tinsert(g.marks, 1, m) else g.marks[#g.marks + 1] = m end
      m.group = g
    end
  end
  local placed, hover = {}, rawget(c, "hover")
  for _, g in ipairs(spots) do
    local head, show = g.marks[1], false
    local names = {}
    for _, m in ipairs(g.marks) do
      names[#names + 1] = m.text
      if m.next or m == hover then show = true end
    end
    g.text = concat(names, ", ")
    if show then
      local fs = head.label
      fs:SetText(g.text)
      local w = tonumber(fs:GetStringWidth()) or 0
      if w <= 0 then w = #plainOf(g) * 5.5 end
      local lx = g.px + 6
      if lx + w > v.w - 2 then lx = g.px - 6 - w end
      lx = max(2, min(lx, v.w - w - 2))
      local ly = max(2, min(g.py - LABEL_H / 2, v.h - LABEL_H - 2))
      for _, o in ipairs(placed) do
        if lx < o[1] + o[3] and o[1] < lx + w and ly < o[2] + LABEL_H and o[2] < ly + LABEL_H then
          ly = o[2] + LABEL_H + 1
          if ly > v.h - LABEL_H - 2 then ly = o[2] - LABEL_H - 1 end
        end
      end
      placed[#placed + 1] = { lx, ly, w }
      fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", c, "TOPLEFT", lx, -ly); fs:Show()
      head.lab = { lx, ly, w, g.text }
    end
  end
  c.spots = spots
  return spots
end


local markButton
local MARK = { down = { 0.5, 0.5, 0.5 }, next = { 1, 0.82, 0 }, up = { 0.9, 0.25, 0.2 } }

-- A boss mark: a dot that names its spot on hover (a label, and every boss there in the tooltip).
markButton = function(f, c, m)
  local b = CreateFrame("Button", nil, c)
  b:SetSize(12, 12)
  m.dot = b:CreateTexture(nil, "OVERLAY")
  m.dot:SetSize(7, 7); m.dot:SetPoint("CENTER", b, "CENTER", 0, 0)
  b:SetScript("OnEnter", function(self)
    c.hover = m
    D.ArtLayout(f)
    local tt, g = GameTooltip, m.group
    if tt and tt.SetOwner and g then
      tt:SetOwner(self, "ANCHOR_RIGHT")
      tt:SetText(m.group.marks[1].name)
      for i = 2, #g.marks do tt:AddLine(g.marks[i].name, 1, 1, 1) end
      tt:Show()
    end
  end)
  b:SetScript("OnLeave", function()
    if rawget(c, "hover") == m then c.hover = nil end
    if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
    D.ArtLayout(f)
  end)
  return b
end

-- With art shown (WMO tiles or the game's map): a solid dark ground behind it and a fully opaque backdrop.
function D.MapOpaque(f, on)
  local bg = rawget(f, "mapBg")
  if not bg and on then
    bg = f.map:CreateTexture(nil, "BACKGROUND", nil, -8)
    bg:SetAllPoints(f.map)
    bg:SetColorTexture(0.04, 0.04, 0.05, 1)
    f.mapBg = bg
  end
  if bg then if on then bg:Show() else bg:Hide() end end
  local a = on and 1 or 0.85
  if f.SetBackdropColor then f:SetBackdropColor(0, 0, 0, a) end
  f.backdropAlpha = a
end

-- The sub-zone's WMO group boxes (#850) outlined in faint gold on the art: c.zoneAt = {{px0, py0, px1, py1}, ...}.
function D.ArtZoneLayout(c, v)
  local b = rawget(c, "zoneBoxes")
  local edges = rawget(c, "zoneEdges") or {}
  local at = {}
  c.zoneEdges, c.zoneAt = edges, at
  local k = 0
  for i = 1, b and #b - 3 or 0, 4 do
    local ax, ay = D.MapToPx(b[i + 2], b[i + 3]) -- the box's north-west corner is its top-left
    local bx, by = D.MapToPx(b[i], b[i + 1])
    if ax and bx then
      at[#at + 1] = { ax, ay, bx, by }
      local w, h = bx - ax, by - ay
      for e = 1, 4 do
        k = k + 1
        local t = edges[k]
        if not t then t = c:CreateTexture(nil, "ARTWORK", nil, -1); t:SetColorTexture(1, 0.82, 0, 0.4); edges[k] = t end
        t:ClearAllPoints()
        if e == 1 then t:SetPoint("TOPLEFT", c, "TOPLEFT", ax, -ay); t:SetSize(w, 1)
        elseif e == 2 then t:SetPoint("TOPLEFT", c, "TOPLEFT", ax, -by); t:SetSize(w, 1)
        elseif e == 3 then t:SetPoint("TOPLEFT", c, "TOPLEFT", ax, -ay); t:SetSize(1, h)
        else t:SetPoint("TOPLEFT", c, "TOPLEFT", bx, -ay); t:SetSize(1, h) end
        t:Show()
      end
    end
  end
  for i = k + 1, #edges do edges[i]:Hide() end
  return #at
end

-- Draws st's dungeon art into the window f; false (the boxes draw) when the dungeon has no art.
function D.ArtDraw(f, st, w, h)
  local a = st and not st.outer and D.ArtOf(st.key)
  if not a then
    local c = rawget(f, "art")
    if c then c:Hide(); c.floorBtn:Hide() end
    D.artView = nil
    return false
  end
  local c = canvas(f)
  local v = D.artViews[st.key]
  if v and (v.w ~= w or v.h ~= h) then
    v.fit, v.w, v.h = v.fit * min(w / v.w, h / v.h), w, h -- a resize keeps the centre and the zoom
  elseif not v then
    local spot = st.next and st.next.npc and a.bosses and a.bosses[st.next.npc]
    if spot then
      v = D.ArtFit(st.key, w, h, spot[3], spot[1], spot[2])
    else
      local ok, px, py = pcall(D.MapPos or function() end)
      v = D.ArtFit(st.key, w, h, 0, ok and px or nil, ok and py or nil)
    end
  end
  D.artView = v
  local k = 0
  for _, b in ipairs(st.bosses or {}) do
    local spot = b.npc and a.bosses and a.bosses[b.npc]
    if spot then
      k = k + 1
      local m = c.marks[k]
      if not m then
        m = { label = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") }
        m.btn = markButton(f, c, m)
        c.marks[k] = m
      end
      local col = b.down and MARK.down or (b.next and MARK.next or MARK.up)
      m.dot:SetColorTexture(col[1], col[2], col[3], 1)
      m.text = format("|cff%s%s|r", b.down and "808080" or (b.next and "ffd100" or "ffffff"), tostring(b.name))
      m.spot, m.npc, m.name, m.next = spot, b.npc, tostring(b.name), b.next and true or false
    end
  end
  for i = k + 1, #c.marks do c.marks[i].spot = nil end
  local hv = rawget(c, "hover")
  if hv and not hv.spot then c.hover = nil end
  c.floorBtn:SetText(format("Floor %d/%d", v.floor + 1, a.floors or 1))
  if (a.floors or 1) > 1 then c.floorBtn:Show() else c.floorBtn:Hide() end
  c.route = st.route
  c.zoneBoxes = D.MapAreaBoxes and D.MapAreaBoxes(st.e and tonumber(st.e.instance), st.zone) or nil
  c:Show()
  D.ArtLayout(f)
  return true
end

-- The floor picker: floor n (0-based), else the next one round.
function D.ArtFloor(n)
  local v = D.artView
  if not v then return nil end
  local nf = v.a.floors or 1
  n = n or (v.floor + 1) % nf
  D.artView = D.ArtFit(v.key, v.w, v.h, n % nf)
  if D.mapFrame then D.MapDraw() end
  return D.artView.floor
end

---------------------------------------------------------------------------------------------------- window size
-- The map's size: the one saved from the corner grip (settings.dungeonMapSize = {w, h}), else larger with art.
D.MAP_SIZE = { art = { 560, 420 }, boxes = { 320, 230 }, min = { 260, 180 }, max = { 1400, 1000 }, chromeW = 20, chromeH = 100 }
local Z = D.MAP_SIZE

local function settings() return DR.U and DR.U.settings and DR.U.settings() or {} end

function D.MapSize(f, st)
  local z = settings().dungeonMapSize
  local w, h
  local live = f and rawget(f, "sizing") -- mid-drag: the map follows the frame
  if live then
    w, h = (f:GetWidth() or 0) - Z.chromeW, (f:GetHeight() or 0) - Z.chromeH
  elseif type(z) == "table" and tonumber(z[1]) and tonumber(z[2]) then
    w, h = tonumber(z[1]), tonumber(z[2])
  else
    local d = (st and not st.outer and D.ArtOf(st.key)) and Z.art or Z.boxes
    w, h = d[1], d[2]
  end
  w, h = floor(max(Z.min[1], min(Z.max[1], w))), floor(max(Z.min[2], min(Z.max[2], h)))
  if f and (rawget(f, "mapW") ~= w or rawget(f, "mapH") ~= h) then
    if not live then f:SetSize(w + Z.chromeW, h + Z.chromeH) end
    f.map:SetSize(w, h)
    f.info:SetWidth(w)
    f.mapW, f.mapH = w, h
  end
  return w, h
end

-- The corner grip: drag to resize; the size is saved on release.
function D.MapGrip(f)
  if f.SetResizable then f:SetResizable(true) end
  if f.SetResizeBounds then
    f:SetResizeBounds(Z.min[1] + Z.chromeW, Z.min[2] + Z.chromeH, Z.max[1] + Z.chromeW, Z.max[2] + Z.chromeH)
  elseif f.SetMinResize then
    f:SetMinResize(Z.min[1] + Z.chromeW, Z.min[2] + Z.chromeH)
  end
  local g = CreateFrame("Button", nil, f)
  g:SetSize(16, 16)
  g:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -2, 2)
  g:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  g:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  g:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  g:SetScript("OnMouseDown", function() f.sizing = true; f:StartSizing("BOTTOMRIGHT") end)
  g:SetScript("OnMouseUp", function() D.MapSizeDone(f) end)
  f:SetScript("OnSizeChanged", function() if rawget(f, "sizing") then D.MapDraw() end end)
  f.grip = g
  return g
end

-- The end of a corner drag: the new map size saved, the window redrawn at it.
function D.MapSizeDone(f)
  if f.StopMovingOrSizing then f:StopMovingOrSizing() end
  f.sizing = nil
  local w, h = (f:GetWidth() or 0) - Z.chromeW, (f:GetHeight() or 0) - Z.chromeH
  if w > 0 and h > 0 then settings().dungeonMapSize = { floor(w + 0.5), floor(h + 0.5) } end
  f.mapW = nil
  D.MapDraw()
end
