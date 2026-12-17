-- The game's own dungeon map (#850): when the client has a UiMap for the instance (Alcaz Prison does), its art layers
-- and floors in the map window, the player arrow turned by facing, boss marks, the #849 route and D.MapToPx on that art; the WMO
-- tiles (MapArt.lua, #846) draw only when the game has no map. D.GameMapPos reads the game's position inside.
local _, DR = ...
local D = DR.Dungeon

local min, floor, ceil, ipairs, type, tonumber, pcall, format, tostring = math.min, math.floor, math.ceil, ipairs,
  type, tonumber, pcall, string.format, tostring

local function plain(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v, w = pcall(fn, ...)
  if not ok then return nil end
  return DR.Plain(v), DR.Plain(w)
end

-- D.GameMapPos(inst) -> uiMap, fx, fy (0-1), wx, wy: the game's position inside instance map inst. World yards when
-- the map converts onto that instance, else nil; nil in all when the client gives none or only the zone outside.
function D.GameMapPos(inst)
  local okp, map, x, y = pcall(DR.Pos)
  if not (okp and map and x and y) then return nil end
  local fx, fy = x / 100, y / 100
  local cont, wx, wy
  if DR.Geo and DR.Geo.Read then cont, wx, wy = DR.Geo.Read(map, fx, fy) end
  if inst and cont == inst then return map, fx, fy, wx, wy end
  local info = plain(C_Map and C_Map.GetMapInfo, map)
  local mt = type(info) == "table" and tonumber(DR.Plain(info.mapType)) or nil
  if mt and mt >= 4 then return map, fx, fy, nil, nil end -- Enum.UIMapType: Dungeon 4, Micro 5, Orphan 6
  return nil
end

-- World yards <-> map fractions of a UiMap: an affine read from three corners, cached; nil when it can't place it.
local fits = {}
local function fitOf(map, inst)
  local t = fits[map]
  if t ~= nil then return t or nil end
  local read = DR.Geo and DR.Geo.Read
  local c0, n0, w0, c1, n1, w1, c2, n2, w2
  if read then
    c0, n0, w0 = read(map, 0, 0)
    c1, n1, w1 = read(map, 1, 0)
    c2, n2, w2 = read(map, 0, 1)
  end
  t = false
  if n0 and n1 and n2 and c0 == inst and c1 == inst and c2 == inst then
    local a, b, c, d = n1 - n0, n2 - n0, w1 - w0, w2 - w0 -- north = n0 + a u + b v, west = w0 + c u + d v
    local det = a * d - b * c
    if det ~= 0 then t = { n0, w0, a, b, c, d, det } end
  end
  fits[map] = t
  return t or nil
end
D.uiFits = fits

-- The fractions u, v of world yards x (north), y (west) on the view's UiMap; nil without a fit.
local function toFrac(v, x, y)
  local t = v and fitOf(v.map, v.inst)
  if not t then return nil end
  local dn, dw = x - t[1], y - t[2]
  return (t[6] * dn - t[4] * dw) / t[7], (t[3] * dw - t[5] * dn) / t[7]
end

-- D.UiToPx(x, y) -> px right, py down from the map's top-left, of world yards on the game's map; nil off it.
function D.UiToPx(x, y)
  local v = D.uiView
  if not v or type(x) ~= "number" or type(y) ~= "number" then return nil end
  local u, w = toFrac(v, x, y)
  if not u then return nil end
  return v.ox + u * v.lw * v.s, v.oy + w * v.lh * v.s
end

-- D.MapToPx on the game's art when it is shown, else on the WMO tiles (MapArt.lua): one converter for marks and routes.
local artToPx = D.MapToPx
function D.MapToPx(x, y)
  if D.uiView then return D.UiToPx(x, y) end
  if artToPx then return artToPx(x, y) end
  return nil
end

-- The floors of a map's group: {{map, name}}, or nil when it has one floor.
local function floorsOf(map)
  local g = plain(C_Map and C_Map.GetMapGroupID, map)
  local list = g and plain(C_Map.GetMapGroupMembersInfo, g)
  if type(list) ~= "table" or #list < 2 then return nil end
  local out = {}
  for i, m in ipairs(list) do out[i] = { map = tonumber(m.mapID), name = tostring(m.name or i) } end
  return out
end

local function canvas(f)
  local c = rawget(f, "uiArt")
  if c then return c end
  c = CreateFrame("Frame", nil, f.map)
  c:SetAllPoints(f.map)
  if c.SetClipsChildren then c:SetClipsChildren(true) end
  c.tiles, c.marks = {}, {}
  c.arrow = c:CreateTexture(nil, "OVERLAY", nil, 7)
  c.arrow:SetSize(20, 20)
  local fb = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  fb:SetSize(110, 18)
  fb:SetPoint("TOPRIGHT", f.map, "TOPRIGHT", -2, -2)
  fb:SetScript("OnClick", function() D.UiFloor() end)
  c.floorBtn = fb
  f.uiArt = c
  return c
end

local function hide(f)
  local c = f and rawget(f, "uiArt")
  if c then c:Hide(); c.floorBtn:Hide() end
  D.uiView = nil
end

-- The player arrow (a dot when facing is unreadable) at the game's position, when it is on the floor shown.
local function arrow(c, v, g)
  local a = c.arrow
  if not (g and g.map == v.map) then a:Hide(); c.arrowAt = nil; return end
  local px, py = v.ox + g.fx * v.lw * v.s, v.oy + g.fy * v.lh * v.s
  local facing = plain(GetPlayerFacing)
  if type(facing) == "number" then
    a:SetTexture("Interface\\Minimap\\MinimapArrow"); a:SetSize(20, 20)
    if a.SetRotation then a:SetRotation(facing) end
  else
    a:SetColorTexture(0.2, 1, 0.3, 1); a:SetSize(8, 8)
  end
  a:ClearAllPoints(); a:SetPoint("CENTER", c, "TOPLEFT", px, -py); a:Show()
  c.arrowAt = { px, py, facing }
end

-- Boss marks at their spawns (the WMO art's spots, else the first cMaNGOS spawn) when they fall on the map shown.
local function marks(c, v, st)
  local art = DR.DungeonArt and DR.DungeonArt[st.key]
  local sp = DR.DungeonSpawns and DR.DungeonSpawns[v.inst]
  local k = 0
  for _, b in ipairs(st.bosses or {}) do
    local s = b.npc and art and art.bosses and art.bosses[b.npc]
    local pts = b.npc and sp and sp[b.npc]
    local x, y = s and s[1] or (pts and pts[1]), s and s[2] or (pts and pts[2])
    local px, py
    if x then px, py = D.UiToPx(x, y) end
    if px and px >= 0 and py >= 0 and px <= v.w and py <= v.h then
      k = k + 1
      local m = c.marks[k]
      if not m then
        m = { dot = c:CreateTexture(nil, "OVERLAY"), label = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") }
        m.dot:SetSize(8, 8)
        c.marks[k] = m
      end
      m.dot:SetColorTexture(b.down and 0.5 or 1, b.down and 0.5 or (b.next and 0.82 or 0.3), b.down and 0.5 or 0.2, 1)
      m.dot:ClearAllPoints(); m.dot:SetPoint("CENTER", c, "TOPLEFT", px, -py); m.dot:Show()
      m.label:ClearAllPoints(); m.label:SetPoint("LEFT", m.dot, "RIGHT", 2, 0)
      m.label:SetText(format("|cff%s%s|r", b.down and "808080" or (b.next and "ffd100" or "ffffff"), tostring(b.name)))
      m.label:Show()
      m.at, m.npc = { px, py }, b.npc
    end
  end
  for i = k + 1, #c.marks do local m = c.marks[i]; m.dot:Hide(); m.label:Hide(); m.at = nil end
  c.nMarks = k
end

-- Draws the game's map of st's dungeon into window f; false (the WMO tiles or boxes draw) when the game has none.
function D.UiArtDraw(f, st, w, h)
  local g = D.Pos and D.Pos.game
  local inst = st and not st.outer and st.e and tonumber(st.e.instance)
  local map = inst and g and g.map
  local fl = map and D.uiFloor
  if fl and fl.from == map and fl.map then map = fl.map end
  local layers = map and plain(C_Map and C_Map.GetMapArtLayers, map)
  local L = type(layers) == "table" and layers[1]
  local ids = L and plain(C_Map.GetMapArtLayerTextures, map, 1)
  if type(ids) ~= "table" or #ids == 0 or not (L.layerWidth and L.tileWidth) then hide(f); return false end
  local c = canvas(f)
  local lw, lh, tw, th = L.layerWidth, L.layerHeight, L.tileWidth, L.tileHeight
  local cols, s = ceil(lw / tw), min(w / lw, h / lh)
  local v = { map = map, inst = inst, key = st.key, w = w, h = h, s = s, lw = lw, lh = lh,
    ox = (w - lw * s) / 2, oy = (h - lh * s) / 2 }
  D.uiView = v
  for i, id in ipairs(ids) do
    local tx = c.tiles[i]
    if not tx then tx = c:CreateTexture(nil, "BACKGROUND"); c.tiles[i] = tx end
    local col, row = (i - 1) % cols, floor((i - 1) / cols)
    tx:SetTexture(id)
    tx:ClearAllPoints(); tx:SetPoint("TOPLEFT", c, "TOPLEFT", v.ox + col * tw * s, -(v.oy + row * th * s))
    tx:SetSize(tw * s + 0.5, th * s + 0.5); tx:Show()
  end
  for i = #ids + 1, #c.tiles do c.tiles[i]:Hide() end
  c.shown = #ids
  marks(c, v, st)
  c.route = st.route -- #849: the dotted walk, on this art through D.UiToPx
  c.nDots = D.RouteDots and D.RouteDots(c, st.route, D.UiToPx, w, h) or 0
  arrow(c, v, g)
  local list = floorsOf(map)
  if list then
    local name = list[1].name
    for _, m in ipairs(list) do if m.map == map then name = m.name end end
    c.floorBtn:SetText(name); c.floorBtn:Show()
  else
    c.floorBtn:Hide()
  end
  local wmo = rawget(f, "art")
  if wmo then wmo:Hide(); wmo.floorBtn:Hide() end
  D.artView = nil
  c:Show()
  return true
end

-- The floor picker: the next floor of the game map's group (the player's floor is the default).
function D.UiFloor()
  local g, v = D.Pos and D.Pos.game, D.uiView
  if not (g and v) then return nil end
  local list = floorsOf(g.map)
  if not list then return nil end
  local at = 1
  for i, m in ipairs(list) do if m.map == v.map then at = i end end
  local nxt = list[at % #list + 1].map
  D.uiFloor = (nxt ~= g.map) and { from = g.map, map = nxt } or nil
  if D.mapFrame then D.MapDraw() end
  return nxt
end

-- MapDraw's art call: the game's map first, the WMO tiles (#846) when the game has none.
local wmoDraw = D.ArtDraw
function D.ArtDraw(f, st, w, h)
  if D.UiArtDraw(f, st, w, h) then return true end
  return wmoDraw and wmoDraw(f, st, w, h) or false
end
