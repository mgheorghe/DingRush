-- Dungeon floor art (#846): the client's WMO minimap tiles (DR.DungeonArt, MapArtData.lua) drawn to scale in the
-- map window: drag to pan, wheel to zoom, right-click to fit, bosses at their spawn spots, levels by band (#900); and
-- D.MapToPx, world yards to map pixels, for the position dot (#847). Without art the window keeps its boxes.
local DR = DingRush
local D = DR.Dungeon

local format, min, max, ipairs, type, tostring, tonumber, unpack, floor, concat = string.format, math.min, math.max,
  ipairs, type, tostring, tonumber, unpack, math.floor, table.concat
local pcall, tinsert = pcall, table.insert

local ZOOM, ZMIN, ZMAX = 1.25, 0.5, 16 -- wheel step, and the zoom range as multiples of the fitted scale
local WING = 150 -- yards around the next boss the default view fits (one wing, not the whole of Dire Maul)
local MERGE, LABEL_H = 10, 12 -- marks closer than MERGE px share one label; a label's height
D.artViews = D.artViews or {} -- [key] = the last view of a dungeon, kept while the session lasts

function D.ArtOf(key) return key and DR.DungeonArt and DR.DungeonArt[key] or nil end

-- Level bands (#900): a height within H yards of your level is yours (0), lower -1, higher +1. Others are dimmed to
-- DIM, desaturated and tinted (cool below, warm above); yours draws on top.
D.ART_LEVEL = { H = 12, DIM = 0.45, [-1] = { 0.55, 0.7, 1 }, [1] = { 1, 0.7, 0.45 } }
local LV = D.ART_LEVEL
function D.ArtBand(z, lz)
  if not (z and lz) then return 0 end
  return z < lz - LV.H and -1 or (z > lz + LV.H and 1 or 0)
end

-- #903: height z's band in view v: by the level button's range (v.only = {lo, hi}) when one level is picked.
function D.ViewBand(v, z)
  if v.floor then return 0 end -- #1259: a painted floor shows only its own marks
  local o = v.only
  if o and z then return z < o[1] and -1 or (z > o[2] and 1 or 0) end
  return D.ArtBand(z, v.lz)
end

-- Colour (r, g, b, a) of band b: yours as given, the others mixed half toward the band's tint and dimmed.
function D.ArtTint(b, r, g, bl, al)
  local t = LV[b]
  if not t then return r, g, bl, al end
  return (r + t[1]) / 2, (g + t[2]) / 2, (bl + t[3]) / 2, al * LV.DIM
end

-- World box of the tiles in level lz's band (all when lz is nil), only those within r yards of (fx, fy) when given:
-- south x0, north x1, east y0, west y1.
local function bounds(a, lz, fx, fy, r)
  local t, sz, x0, x1, y0, y1 = a.t, a.size, nil, nil, nil, nil
  for i = 1, #t, 4 do
    local x, y = t[i + 1], t[i + 2]
    if (lz == nil or D.ArtBand(t[i + 3], lz) == 0) and (not fx or (x - sz < fx + r and x > fx - r and y - sz < fy + r and y > fy - r)) then
      x0, x1 = min(x0 or x - sz, x - sz), max(x1 or x, x)
      y0, y1 = min(y0 or y - sz, y - sz), max(y1 or y, y)
    end
  end
  return x0, x1, y0, y1
end

-- A view of dungeon key fitted to a w x h map on your level lz's tiles (#900), to those within r yards of (fx, fy)
-- when given: {key, a, w, h, cx, cy (world centre), s (px per yard), fit (your level's scale), lz}.
function D.ArtFit(key, w, h, lz, fx, fy, r)
  local a = D.ArtOf(key)
  if not a or type(a.t) ~= "table" or #a.t < 4 then return nil end
  local fl = lz
  local x0, x1, y0, y1 = bounds(a, fl)
  if not x0 then fl = nil; x0, x1, y0, y1 = bounds(a) end
  local fit = min(w / max(1, y1 - y0), h / max(1, x1 - x0))
  if fx and fy then
    local f0, f1, g0, g1 = bounds(a, fl, fx, fy, r or WING)
    if f0 then x0, x1, y0, y1 = f0, f1, g0, g1 end
  end
  local s = min(w / max(1, y1 - y0), h / max(1, x1 - x0), fit * ZMAX)
  local v = { key = key, a = a, w = w, h = h, cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, s = s, fit = fit, lz = lz }
  v.min = fit * ZMIN -- #1080: a plan with a main level zooms out until its whole box fits
  local wb = a.whole
  if wb then v.min = min(v.min, w / max(1, wb[4] - wb[2]), h / max(1, wb[3] - wb[1])) end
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
  v.s = min(v.fit * ZMAX, max(v.min or v.fit * ZMIN, v.s * ZOOM ^ steps))
  v.cx, v.cy = x + (py - v.h / 2) / v.s, y + (px - v.w / 2) / v.s
  return v.s
end

function D.ArtPan(dx, dy) -- the map follows a drag of dx right, dy down (pixels)
  local v = D.artView
  if not v then return end
  v.cx, v.cy = v.cx + dy / v.s, v.cy + dx / v.s
end

-- The tiles that touch the map: {fid, px, py, size, band} in pixels (a reused list), and its count.
local vis, visN = {}, 0
function D.ArtVisible(v)
  v = v or D.artView
  visN = 0
  if not v or v.plan then return vis, 0 end -- #1002: the plan replaces the tiles
  local a, t = v.a, v.a.t
  local size = a.size * v.s
  for i = 1, #t, 4 do
    local px, py = v.w / 2 + (v.cy - t[i + 2]) * v.s, v.h / 2 + (v.cx - t[i + 1]) * v.s
    if px < v.w and py < v.h and px + size > 0 and py + size > 0 then
      visN = visN + 1
      local r = vis[visN] or {}
      vis[visN] = r
      r[1], r[2], r[3], r[4], r[5] = t[i], px, py, size, D.ViewBand(v, t[i + 3])
    end
  end
  for i = visN + 1, #vis do vis[i] = nil end
  return vis, visN
end

-- Your level (#900): the median height of the tiles under the sub-zone's boxes, else the next boss's, else your
-- position's nearest walk node's; nil when none is known.
function D.ArtLevel(a, boxes, nextSpot, map, px, py)
  local zs, t, sz = {}, a.t, a.size
  for k = 1, boxes and #boxes - 3 or 0, 4 do
    for i = 1, #t, 4 do
      local x, y = t[i + 1], t[i + 2]
      if x - sz < boxes[k + 2] and x > boxes[k] and y - sz < boxes[k + 3] and y > boxes[k + 1] then zs[#zs + 1] = t[i + 3] end
    end
  end
  if #zs > 0 then table.sort(zs); return zs[floor((#zs + 1) / 2)] end
  if nextSpot and nextSpot[3] then return nextSpot[3] end
  local g = map and DR.DungeonWalk and DR.DungeonWalk[map]
  local node = px and g and g.z and D.WalkNearest and D.WalkNearest(map, px, py)
  return node and g.z[node] or nil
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
  c.youDisc = c:CreateTexture(nil, "OVERLAY", nil, 5) -- the you-marker: a dot in a ring, a soft disc behind when unsure
  c.youDisc:SetTexture(D.ART_MARK.DISC_TEX)
  c.youRing = c:CreateTexture(nil, "OVERLAY", nil, 6)
  c.youRing:SetTexture(D.ART_MARK.RING_TEX)
  c.dot = c:CreateTexture(nil, "OVERLAY", nil, 7)
  c.dot:SetTexture(D.ART_MARK.DISC_TEX)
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
      if v then D.artView = D.ArtFit(v.key, v.w, v.h, v.lz); D.ArtLayout(f) end
      return
    end
    if (IsShiftKeyDown and IsShiftKeyDown()) or (IsControlKeyDown and IsControlKeyDown()) then -- #880: I'm here
      if D.MapClickHere then D.MapClickHere(cursor()) end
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
  f.art = c
  return c
end

-- Places the tiles and boss marks of the open view (no MapState: pan and zoom call it every frame they move).
function D.ArtLayout(f)
  local c, v = f and rawget(f, "art"), D.artView
  if not (c and v) then return end
  if D.PlanLayout then D.PlanLayout(c, v) end -- #1002: the floor plan under the route
  local list, n = D.ArtVisible(v)
  local tc = v.a.tc
  for i = 1, n do
    local r, tx = list[i], c.tiles[i]
    if not tx then tx = c:CreateTexture(nil, "BACKGROUND"); c.tiles[i] = tx end
    tx:SetTexture(r[1])
    if tc then tx:SetTexCoord(unpack(tc)) end
    local on = r[5] == 0 -- #900: your level on top in full colour, the others dimmed and tinted
    if tx.SetDrawLayer then tx:SetDrawLayer("BACKGROUND", on and 1 or -1) end
    if tx.SetDesaturated then tx:SetDesaturated(not on) end
    tx:SetVertexColor(D.ArtTint(r[5], 1, 1, 1, 1))
    tx:ClearAllPoints(); tx:SetPoint("TOPLEFT", c, "TOPLEFT", r[2], -r[3]); tx:SetSize(r[4] + 0.5, r[4] + 0.5)
    if v.only and not on then tx:Hide() else tx:Show() end -- #903: a picked level alone
  end
  for i = n + 1, #c.tiles do c.tiles[i]:Hide() end
  c.shown = n
  local p, YM = v.pos, D.ART_MARK -- #847's estimate {x, y, yards}, set by D.MapPosPx
  local qx, qy
  if p and not (v.floor and v.mine and v.mine ~= v.floor) then qx, qy = D.MapToPx(p[1], p[2], v.posZ) end
  local ring, disc = rawget(c, "youRing"), rawget(c, "youDisc")
  if qx then -- always the dot in its ring (#1256); past YOU_TIGHT yd a soft disc of at most YOU_DISC px behind it
    local wide = p[3] > YM.YOU_TIGHT
    local d = wide and min(YM.YOU_DISC, max(YM.YOU_RING, 2 * p[3] * v.s)) or YM.YOU_DOT
    c.dot:SetSize(YM.YOU_DOT, YM.YOU_DOT); c.dot:SetVertexColor(1, 1, 1, 1)
    c.dot:ClearAllPoints(); c.dot:SetPoint("CENTER", c, "TOPLEFT", qx, -qy); c.dot:Show()
    if ring then
      ring:SetSize(YM.YOU_RING, YM.YOU_RING); ring:SetVertexColor(1, 1, 1, 0.9)
      ring:ClearAllPoints(); ring:SetPoint("CENTER", c, "TOPLEFT", qx, -qy); ring:Show()
    end
    if disc and wide then
      disc:SetSize(d, d); disc:SetVertexColor(1, 1, 1, YM.YOU_DISC_A)
      disc:ClearAllPoints(); disc:SetPoint("CENTER", c, "TOPLEFT", qx, -qy); disc:Show()
    elseif disc then disc:Hide() end
    c.posAt = { qx, qy, d, wide }
  else
    c.dot:Hide(); c.posAt = nil
    if ring then ring:Hide() end
    if disc then disc:Hide() end
  end
  local z = D.ArtScale(v)
  for _, m in ipairs(c.marks) do
    local b = m.spot
    if b then D.MarkStyle(m, m.btn, m.kind, z) end
    local px, py
    if b and not (v.floor and D.PaintOff(v, b)) then px, py = D.MapToPx(b[1], b[2], b[3]) end
    if px and px >= 0 and py >= 0 and px <= v.w and py <= v.h then
      m.band = D.ViewBand(v, b[3]) -- #900: a mark off your level is dimmed
      m.btn:ClearAllPoints(); m.btn:SetPoint("CENTER", c, "TOPLEFT", px, -py); m.btn:Show()
      if m.btn.SetAlpha then m.btn:SetAlpha(m.band == 0 and 1 or LV.DIM + 0.15) end
      m.at = { px, py }
    else
      m.btn:Hide(); m.at = nil
    end
  end
  D.ArtSideBySide(c, z)
  D.ArtLabels(c, v)
  if D.RouteLayout then D.RouteLayout(c, v) end
  if D.GuideLayout then D.GuideLayout(c, v) end -- #903: the compass arrow and the level-change marks
  D.ArtZoneLayout(c, v)
end

-- #1070: badges closer than one badge's width sit side by side in boss order, centred on the shared spot (m.at stays
-- the centre); one soft ring for the group, drawn by its first badge.
function D.ArtSideBySide(c, z)
  local w, done = D.ART_MARK.next[4] * z, {}
  for i, m in ipairs(c.marks) do
    m.span = nil
    if m.at and m.btn:IsShown() and not done[m] then
      local g = { m }
      for j = i + 1, #c.marks do
        local o = c.marks[j]
        if o.at and not done[o] and (o.at[1] - m.at[1]) ^ 2 + (o.at[2] - m.at[2]) ^ 2 < w * w then g[#g + 1] = o end
      end
      local n, ring = #g, nil
      for k, o in ipairs(g) do
        done[o] = true
        local dx = (k - (n + 1) / 2) * (w + 1)
        o.dx = dx -- m.at stays the group's centre
        o.btn:ClearAllPoints(); o.btn:SetPoint("CENTER", c, "TOPLEFT", m.at[1] + dx, -m.at[2])
        o.span = n > 1 and (n * (w + 1) - 1) / 2 or nil
        if o.halo and o.halo:IsShown() then
          if ring then o.halo:Hide() else
            ring = o
            if n > 1 then
              o.halo:ClearAllPoints(); o.halo:SetPoint("CENTER", c, "TOPLEFT", m.at[1], -m.at[2])
              o.halo:SetSize(o.size * D.ART_MARK.HALO + (n - 1) * (w + 1), o.size * D.ART_MARK.HALO)
            end
          end
        end
      end
    end
  end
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
      local off = (head.ringSize or head.size) and (head.ringSize or head.size) / 2 + 3 or 6 -- clear of the mark
      off = max(off, (head.span or 0) + 3)
      local lx = g.px + off -- right of the group; left when it does not fit there and fits there, else the roomier side
      if lx + w > v.w - 2 then
        local ll = g.px - off - w
        if ll >= 2 or g.px - off > v.w - lx then lx = ll end
      end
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
-- Boss badges (#1003): colour and size (px at zoom 1) per kind: the next boss an amber disc, a later one a pale ring,
-- both with the run number; a boss the plan skips a small hollow ring; a dead one the skull, dimmed (a: alpha).
D.ART_MARK = { next = { 1, 0.85, 0.1, 18 }, up = { 0.85, 0.86, 0.88, 15 }, skip = { 0.85, 0.86, 0.88, 7, a = 0.6 },
  down = { 1, 1, 1, 14, a = 0.5 }, ZMAX = 2, SKULL = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8",
  DISC_TEX = "Interface\\AddOns\\DingRush\\media\\MapDot", RING_TEX = "Interface\\AddOns\\DingRush\\media\\MapBadge",
  YOU_TIGHT = 15, YOU_DOT = 7, YOU_RING = 15, YOU_DISC = 40, YOU_DISC_A = 0.22, HALO = 3, HALO_A = 0.45 }
local MARK = D.ART_MARK

-- A mark's label: a skull for a dead boss, the name (its run number is on the badge).
function D.MarkText(b)
  return format("%s|cff%s%s|r", b.down and ("|T" .. MARK.SKULL .. ":0|t ") or "",
    b.down and "808080" or (b.next and "ffd100" or "ffffff"), tostring(b.name))
end

-- How much marks and route grow at view v's zoom: 1 at the whole floor, the root of the zoom past it, capped.
function D.ArtScale(v)
  if not (v and v.s and v.fit and v.fit > 0) then return 1 end
  return min(MARK.ZMAX, max(1, (v.s / v.fit) ^ 0.5))
end

-- Styles mark m on holder frame h as kind "next" | "up" | "skip" | "down" at size factor z (D.ART_MARK): the badge
-- texture tinted, m.order written on next and up badges (dark on amber, white in the ring), the skull for a dead boss.
function D.MarkStyle(m, h, kind, z)
  local st = MARK[kind] or MARK.up
  local size = st[4] * (z or 1)
  if not m.dot then m.dot = h:CreateTexture(nil, "ARTWORK"); m.dot:SetPoint("CENTER", h, "CENTER", 0, 0) end
  if kind == "down" then
    if not m.icon then
      m.icon = h:CreateTexture(nil, "OVERLAY"); m.icon:SetTexture(MARK.SKULL); m.icon:SetPoint("CENTER", h, "CENTER", 0, 0)
    end
    m.dot:Hide(); m.icon:SetSize(size, size); m.icon:SetVertexColor(1, 1, 1, st.a or 1); m.icon:Show()
  else
    if m.icon then m.icon:Hide() end
    m.dot:SetTexture(kind == "next" and MARK.DISC_TEX or MARK.RING_TEX)
    m.dot:SetVertexColor(st[1], st[2], st[3], st.a or 1); m.dot:SetSize(size, size); m.dot:Show()
  end
  if m.order and (kind == "next" or kind == "up") then
    if not m.num then
      m.num = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); m.num:SetPoint("CENTER", h, "CENTER", 0, 0)
    end
    local c = kind == "next" and 0.08 or 1
    m.num:SetText(tostring(m.order)); m.num:SetTextColor(c, c, c)
    m.num:Show()
  elseif m.num then m.num:Hide() end
  if m.ap and kind ~= "down" then -- #1059: placed by its room only: a soft ring reads "somewhere around here"
    if not m.halo then m.halo = h:CreateTexture(nil, "BACKGROUND"); m.halo:SetPoint("CENTER", h, "CENTER", 0, 0) end
    m.halo:ClearAllPoints(); m.halo:SetPoint("CENTER", h, "CENTER", 0, 0)
    m.halo:SetTexture(MARK.RING_TEX); m.halo:SetVertexColor(st[1], st[2], st[3], MARK.HALO_A)
    m.halo:SetSize(size * MARK.HALO, size * MARK.HALO); m.halo:Show()
  elseif m.halo then m.halo:Hide() end
  if h.SetSize then h:SetSize(size + 4, size + 4) end
  m.kind, m.size, m.ringSize = kind, size, kind == "next" and size or nil
  return size
end

-- A boss mark that names its spot on hover (a label, and every boss there in the tooltip; dead ones grey).
markButton = function(f, c, m)
  local b = CreateFrame("Button", nil, c)
  b:SetSize(12, 12)
  b:SetScript("OnEnter", function(self)
    c.hover = m
    D.ArtLayout(f)
    local tt, g = GameTooltip, m.group
    if tt and tt.SetOwner and g then
      tt:SetOwner(self, "ANCHOR_RIGHT")
      for i, o in ipairs(g.marks) do
        local nm, grey = o.down and (o.name .. " (dead)") or o.name, o.down and 0.5 or 1
        if i == 1 then tt:SetText(nm, grey, grey, grey) else tt:AddLine(nm, grey, grey, grey) end
      end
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
  local b = not v.floor and rawget(c, "zoneBoxes") or nil -- (the painting shows the rooms itself)
  local edges = rawget(c, "zoneEdges") or {}
  local at, pa = {}, rawget(c, "posAt")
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
        if not t then t = c:CreateTexture(nil, "ARTWORK", nil, -1); edges[k] = t end
        t:SetColorTexture(1, 0.82, 0, pa and pa[4] and 0.9 or 0.4) -- #900: brighter when they outline a wide estimate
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
    if c then c:Hide() end
    D.artView = nil
    return false
  end
  local c = canvas(f)
  local v = D.artViews[st.key]
  if v and (v.w ~= w or v.h ~= h) then
    local k = min(w / v.w, h / v.h)
    v.fit, v.w, v.h = v.fit * k, w, h -- a resize keeps the centre and the zoom
    if v.min then v.min = v.min * k end
  end
  local map = st.e and tonumber(st.e.instance)
  c.zoneBoxes = D.MapAreaBoxes and D.MapAreaBoxes(map, st.zone) or nil
  c.zoneName = st.zone
  local spot = st.next and D.BossSpot(a, map, st.next) -- #901: or its anchor
  local ok, px, py = pcall(D.MapPos or function() end)
  if not ok then px, py = nil, nil end
  local you
  if st.e.raid then -- #1557: a raid has no tiles to take a height from: your place's, else the plan level shown
    you = D.ArtLevel(a, nil, nil, map, px, py) or D.PlanShownZ()
  else
    you = D.ArtLevel(a, rawget(c, "zoneBoxes"), spot, map, px, py)
  end
  local lz, only = you, nil
  if D.LevelPick then lz, only = D.LevelPick(st.key, a, you) end -- #903: the level button's pick, shown alone
  if not v then
    if spot then v = D.ArtFit(st.key, w, h, lz, spot[1], spot[2]) else v = D.ArtFit(st.key, w, h, lz, px, py) end
  end
  v.lz, v.only, v.you = lz, only, you
  D.artView = v
  local k = 0
  for _, b in ipairs(st.bosses or {}) do
    local spot = b.npc and a.bosses and a.bosses[b.npc] or (b.plan and D.BossSpot(a, map, b)) -- #901: or its anchor
    if spot then
      k = k + 1
      local m = c.marks[k]
      if not m then
        m = { label = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") }
        m.btn = markButton(f, c, m)
        c.marks[k] = m
      end
      m.kind, m.order = b.down and "down" or (b.next and "next" or (b.plan and "up" or "skip")), b.order
      m.ap = D.WalkApprox and D.WalkApprox(map, b.npc) or nil
      m.text = (m.ap and "~ " or "") .. D.MarkText(b)
      m.spot, m.npc, m.name, m.next, m.down = spot, b.npc, tostring(b.name), b.next and true or false, b.down and true or false
    end
  end
  for i = k + 1, #c.marks do c.marks[i].spot = nil end
  local hv = rawget(c, "hover")
  if hv and not hv.spot then c.hover = nil end
  c.route = st.route
  c:Show()
  D.ArtLayout(f)
  return true
end

---------------------------------------------------------------------------------------------------- window size
-- The map's size: the one saved from the corner grip (settings.dungeonMapSize = {w, h}), else larger with art.
D.MAP_SIZE = { art = { 560, 420 }, boxes = { 320, 230 }, min = { 260, 180 }, max = { 1400, 1000 }, chromeW = 20, chromeH = 145 }
local Z = D.MAP_SIZE

local function settings() return DR.U and DR.U.settings and DR.U.settings() or {} end
local function chrome(f) return f and rawget(f, "chromeH") or Z.chromeH end -- #1019: the text under the map sets it

function D.MapSize(f, st)
  local z = settings().dungeonMapSize
  local w, h
  local live = f and rawget(f, "sizing") -- mid-drag: the map follows the frame
  if live then
    w, h = (f:GetWidth() or 0) - Z.chromeW, (f:GetHeight() or 0) - chrome(f)
  elseif type(z) == "table" and tonumber(z[1]) and tonumber(z[2]) then
    w, h = tonumber(z[1]), tonumber(z[2])
  else
    local d = (st and not st.outer and D.ArtOf(st.key)) and Z.art or Z.boxes
    w, h = d[1], d[2]
  end
  w, h = floor(max(Z.min[1], min(Z.max[1], w))), floor(max(Z.min[2], min(Z.max[2], h)))
  if f and (rawget(f, "mapW") ~= w or rawget(f, "mapH") ~= h) then
    if not live then f:SetSize(w + Z.chromeW, h + chrome(f)) end
    f.map:SetSize(w, h)
    f.info:SetWidth(w)
    for _, r in ipairs(rawget(f, "runRows") or {}) do r:SetWidth(w) end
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
  local w, h = (f:GetWidth() or 0) - Z.chromeW, (f:GetHeight() or 0) - chrome(f)
  if w > 0 and h > 0 then settings().dungeonMapSize = { floor(w + 0.5), floor(h + 0.5) } end
  f.mapW = nil
  D.MapDraw()
end

-- The Maps page's reset: the window back to its first size and place, the minimap line under the minimap, at once.
function D.MapReset()
  local s = settings()
  s.dungeonMapSize, s.dungeonStripPos = nil, nil
  local f = D.mapFrame
  if f then
    if f.SetUserPlaced then f:SetUserPlaced(false) end -- (the client's own layout cache of a dragged frame)
    local p = D.MAP_PLACE
    f:ClearAllPoints()
    f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    f.mapW = nil
    if f:IsShown() and D.MapDraw then D.MapDraw() else D.MapSize(f) end
  end
  local Strip = D.Mini and D.Mini.Strip
  if Strip and Strip.Place then Strip.Place() end
end
