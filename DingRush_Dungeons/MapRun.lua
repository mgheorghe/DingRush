-- Dungeon run list (#902, #1019): under the map, the next boss with its yards and the way in plain words, the two after
-- it quieter, and the rest (count, skips, help, position) behind "More"; the window's height follows the lines.
local DR = DingRush
local D = DR.Dungeon

local format, floor, max, ipairs, pcall, tonumber, tostring, concat = string.format, math.floor, math.max, ipairs, pcall,
  tonumber, tostring, table.concat

-- SHOW: rows (the next + the quieter ones); ROW_H/NEXT_H: line heights; CHAR_W/NEXT_CW: a letter's width for the wrap
-- estimate; GAP/TOP/PAD_B/MORE_W: pixels; LINK_YD: a plan stairs mark this near a level change names it; ROOM_YD: a raid boss this near a room label is in that room.
D.RUN = { SHOW = 3, ROW_H = 13, LOOT_SEC = 5, NEXT_H = 15, CHAR_W = 5.5, NEXT_CW = 6.5, GAP = 6, TOP = 26, PAD_B = 20,
  MORE_W = 40, LINK_YD = 20, ROOM_YD = 15 }
local RUN = D.RUN
local WORD = { [0] = "same level", [1] = "up", [-1] = "down" }
local AMBER, GREY, DIM = "|cffffd100", "|cffb0b0b0", "|cff808080"

local lootSeen = {} -- [npc] = {time, upgrade}: D.BossLoot prices every item, too much for each redraw
local function upgrade(b)
  if not (b.src and D.BossLoot) then return false end
  local now = GetTime and GetTime() or 0
  local c = b.npc and lootSeen[b.npc]
  if c and c[3] == b.src and now - c[1] < RUN.LOOT_SEC then return c[2] end
  local ok, loot = pcall(D.BossLoot, b.src)
  local up = false
  for _, l in ipairs(ok and loot or {}) do if l.roll == "NEED" then up = true end end
  if b.npc then lootSeen[b.npc] = { now, up, b.src } end
  return up
end

-- #1557: the plan's room whose label boss spot {x, y, z} lies at (a raid's boss is placed by its room), or nil.
local function roomAt(map, spot)
  local plan = spot and D.PlanOf and D.PlanOf(map)
  local name, bd
  for _, m in ipairs(plan and plan.rooms or {}) do
    local d = (m[1] - spot[1]) ^ 2 + (m[2] - spot[2]) ^ 2 + (m[3] - (spot[3] or m[3])) ^ 2
    if d <= RUN.ROOM_YD ^ 2 and (not bd or d < bd) then name, bd = m.name, d end
  end
  return name
end

-- D.RunList(st, lz) -> rows {{order, name, npc, yd, room, level, quest, upgrade}} for the next RUN.SHOW plan bosses, and the
-- names of the alive bosses the plan skips (a one-of group the plan takes counts as taken). lz: your level, or nil.
function D.RunList(st, lz)
  local rows, skip = {}, {}
  if not st or st.outer then return rows, skip end
  local legOf, taken = {}, {}
  for _, l in ipairs(st.route and st.route.legs or {}) do legOf[l.boss] = l end
  for _, b in ipairs(st.bosses) do if b.plan and b.one then taken[b.one] = true end end
  local a, map = D.ArtOf and D.ArtOf(st.key), st.e and tonumber(st.e.instance)
  local sum, rough = 0, false
  for _, b in ipairs(st.bosses) do
    if b.order then
      local l = legOf[b]
      sum = sum and l and sum + l.yd or nil -- a boss with no leg breaks the sum for the rest
      rough = rough or (D.WalkApprox and D.WalkApprox(map, b.npc)) or false -- #1059: room-placed, yards are rough
      if b.order <= RUN.SHOW then
        local spot = lz and a and D.BossSpot(a, map, b)
        local room = st.e.raid and a and roomAt(map, spot or D.BossSpot(a, map, b)) or nil
        local q = b.src and D.NeedsBoss and D.NeedsBoss(b.src)
        rows[#rows + 1] = { order = b.order, name = tostring(b.name), npc = b.npc, yd = sum, ap = rough or nil,
          room = room, level = not room and spot and spot[3] and WORD[D.ArtBand(spot[3], lz)] or nil, quest = q or nil, upgrade = upgrade(b) }
      end
    elseif not b.down and not b.plan and not (b.one and taken[b.one]) then
      skip[#skip + 1] = tostring(b.name)
    end
  end
  return rows, skip
end

local function tags(r, level)
  local t = {}
  if r.yd and not (r.ap and r.yd < 1) then t[#t + 1] = format("%s%d yd", r.ap and "~" or "", floor(r.yd + 0.5)) end
  if r.room then t[#t + 1] = r.room end
  if level and r.level then t[#t + 1] = r.level end
  if r.quest then t[#t + 1] = AMBER .. "quest|r" end
  if r.upgrade then t[#t + 1] = "|cff40ff40upgrade|r" end
  return #t > 0 and (", " .. concat(t, ", ")) or ""
end

-- "Next: 1 Gerstahn, 316 yd" (amber; its level word only when no way line says it), else the next boss without a route,
-- "All bosses down." or nil. #1059: "~316 yd" to a room-placed boss, no yards under 1.
function D.NextText(st, row, way)
  if row then return format("%sNext: %d %s|r%s", AMBER, row.order, row.name, tags(row, not way)) end
  if st and st.next then
    local yd = st.route and st.route.nextYd
    local ap = yd and D.WalkApprox and D.WalkApprox(st.route.map, st.next.npc)
    return AMBER .. "Next: " .. tostring(st.next.name) .. "|r" .. (yd and format(", %s%d yd", ap and "~" or "", floor(yd + 0.5)) or "")
  end
  if st and st.total > 0 and st.down >= st.total then return AMBER .. "All bosses down.|r" end
  return nil
end

local function rowText(r) return format("%s%d %s%s|r", GREY, r.order, r.name, tags(r, true)) end

---------------------------------------------------------------------------------------------------- the way
-- "the Detention Block"; a name with its own "The", a city or an owner's ('s) takes none.
function D.The(n)
  n = tostring(n)
  return (n:find("^The ") or n:find(" City$") or n:find("'s ")) and n or ("the " .. n)
end
local the = D.The

local function nextLeg(st)
  for _, l in ipairs(st and st.route and st.route.legs or {}) do if l.kind == "next" then return l end end
  return nil
end

-- A level change in words ("down the stairs") and the plan level it reaches, from the plan's nearest stairs mark.
local function stepWords(map, s)
  local plan = D.PlanOf and D.PlanOf(map)
  local dir, kind, bd = s[3] > 0 and "up" or "down", nil, nil
  for _, k in ipairs(plan and plan.link or {}) do
    local d = (k[1] - s[1]) ^ 2 + (k[2] - s[2]) ^ 2
    if d <= RUN.LINK_YD ^ 2 and (not bd or d < bd) then bd, kind = d, k.kind end
  end
  if s.how then kind = s.how end -- #1060: a declared link
  local w = (kind == "stairs" or kind == "ramp") and (dir .. " the " .. kind) or (kind == "drop" and dir == "down"
    and "drop down") or (kind == "jump" and ("jump " .. dir)) or (kind == "dive" and (dir == "down" and "dive down"
    or "swim up")) or (dir .. " a level") -- #1077: a dive from the water's surface to the floor under it
  local L = plan and not s.how and D.PlanLevelAt and D.PlanLevelAt(plan, s[1], s[2], s[4]) -- a jump lands in a room
  return w, L and plan.levels[L] and plan.levels[L].name or nil
end

-- D.WayText(st) -> the next leg in plain words: "Through the Detention Block, then down the stairs to the Halls of the
-- Law." At most two rooms and one level change; nil without a leg or when its rooms are unknown.
function D.WayText(st)
  local leg = nextLeg(st)
  if not leg or st.outer then return nil end
  if #leg.nodes < 2 and not D.MapPos() then return nil end -- no entrance known, no place of yours: nothing to walk
  local map = st.route.map
  local rooms = D.LegZones and D.LegZones(map, leg.nodes) or {}
  local n = #rooms
  if n == 0 then return nil end
  local s = D.LegSteps and D.LegSteps(map, leg.nodes)[1]
  local w, lv = nil, nil
  if s then w, lv = stepWords(map, s) end
  local here = st.zone ~= "" and st.zone == rooms[1]
  if n == 1 then
    local where = here and "In this room" or ("In " .. the(rooms[1]))
    if not w then return format("%s, %d yd ahead.", where, floor((leg.yd or 0) + 0.5)) end
    return where .. ", " .. w .. (lv and lv ~= rooms[1] and (" to " .. the(lv)) or "") .. "."
  end
  local first, last = rooms[1], rooms[n]
  if not w then return "Through " .. the(first) .. " to " .. the(last) .. "." end
  local at = D.ZoneAt and D.ZoneAt(map, s[1], s[2])
  local i
  for k, r in ipairs(rooms) do if r == at and not i then i = k end end
  if not i then -- where the change is along the leg is unknown: say it without an order
    return "Through " .. the(first) .. " to " .. the(last) .. format(", one level %s.", s[3] > 0 and "up" or "down")
  end
  if i < n then return "Through " .. the(first) .. ", then " .. w .. (i == n - 1 and " to " or " towards ") .. the(last) .. "." end
  return "Through " .. the(first) .. " to " .. the(last) .. ", then " .. w .. (lv and lv ~= last and (" to " .. the(lv)) or "") .. "."
end

---------------------------------------------------------------------------------------------------- the frames
-- Lines a text wraps to at width w with cw pixels a letter (word wrap, as the game does); colour codes take no room.
local function nLines(text, w, cw)
  local n = 0
  for line in (tostring(text) .. "\n"):gmatch("(.-)\n") do
    local plain, x, k = line:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), 0, 1
    for word in plain:gmatch("%S+") do
      local ww = #word * cw
      if x > 0 and x + cw + ww > w then k, x = k + 1, ww else x = x + (x > 0 and cw or 0) + ww end
    end
    n = n + k
  end
  return n
end

-- Sets fs's text at width w and returns its height: the game's when it counts wrapped lines, else the estimate.
local function fit(fs, text, w, lh, cw)
  fs:SetWidth(w); fs:SetText(text)
  local real = tonumber(fs.GetStringHeight and fs:GetStringHeight()) or 0
  if real > 0 and (tonumber(fs.GetNumLines and fs:GetNumLines()) or 0) > 0 then return real end
  return max(real, nLines(text, w, cw) * lh)
end

-- Hovering a row hovers its boss's mark on the art: its label and its leg show (D.RouteLayout).
local function hoverBoss(f, npc, on)
  local c = rawget(f, "art")
  if not c then return end
  local m
  for _, o in ipairs(c.marks or {}) do if o.spot and o.npc == npc then m = o end end
  if on and m then c.hover = m elseif not on and rawget(c, "hover") == m then c.hover = nil end
  if D.ArtLayout and D.artView then D.ArtLayout(f) end
end

local function rowFrame(f, i)
  local rs = rawget(f, "runRows") or {}
  f.runRows = rs
  local r = rs[i]
  if r then return r end
  r = CreateFrame("Button", nil, f)
  r:SetSize(rawget(f, "mapW") or 320, RUN.ROW_H)
  r.text = r:CreateFontString(nil, "OVERLAY", i == 1 and "GameFontHighlight" or "GameFontHighlightSmall")
  r.text:SetPoint("TOPLEFT", r, "TOPLEFT", 0, 0)
  r.text:SetJustifyH("LEFT")
  if r.text.SetWordWrap then r.text:SetWordWrap(true) end
  r:SetScript("OnEnter", function(self) if self.npc then hoverBoss(f, self.npc, true) end end)
  r:SetScript("OnLeave", function(self) if self.npc then hoverBoss(f, self.npc, false) end end)
  rs[i] = r
  return r
end

D.mapMore = D.mapMore or false -- "More" open; kept for the session

local function moreButton(f)
  local b = rawget(f, "more")
  if b then return b end
  b = CreateFrame("Button", nil, f)
  b:SetSize(RUN.MORE_W, RUN.ROW_H)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
  b.text:SetJustifyH("RIGHT")
  b:SetScript("OnClick", function() D.mapMore = not D.mapMore; if D.MapDraw then D.MapDraw() end end)
  f.more = b
  return b
end

local function put(f, r, y) r:ClearAllPoints(); r:SetPoint("TOPLEFT", f.map, "BOTTOMLEFT", 0, -y) end

-- The text under the map in window f for st (nil: none): the next line, the way, the quieter rows, "More" and behind it
-- the lines `more`; w the map's width, mh its height. The window's height follows (f.chromeH, D.MapSize).
function D.RunRows(f, st, lz, more, w, mh)
  w = w or rawget(f, "mapW") or 320
  local rows, skip = D.RunList(st, lz)
  local way = st and D.WayText(st) or nil
  local nextT = st and D.NextText(st, rows[1], way) or nil
  local y, shown = RUN.GAP, 0
  local function row(i, text, npc, lh, cw, width)
    local r = rowFrame(f, i)
    r.npc = npc
    local h = fit(r.text, text, width, lh, cw)
    r:SetSize(width, h); put(f, r, y); r:Show()
    y, shown = y + h, i
  end
  if nextT then row(1, nextT, rows[1] and rows[1].npc, RUN.NEXT_H, RUN.NEXT_CW, w - RUN.MORE_W) end
  local wayFs = rawget(f, "way")
  if way then
    if not wayFs then
      wayFs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      wayFs:SetJustifyH("LEFT")
      if wayFs.SetWordWrap then wayFs:SetWordWrap(true) end
      f.way = wayFs
    end
    local h = fit(wayFs, way, w, RUN.ROW_H, RUN.CHAR_W)
    put(f, wayFs, y); wayFs:Show()
    y = y + h + 2
  elseif wayFs then
    wayFs:SetText(""); wayFs:Hide()
  end
  if nextT then for i = 2, #rows do row(i, rowText(rows[i]), rows[i].npc, RUN.ROW_H, RUN.CHAR_W, w) end end
  local rs = rawget(f, "runRows") or {}
  for i = shown + 1, #rs do rs[i].npc = nil; rs[i]:Hide() end
  local b = moreButton(f)
  local m = {}
  for i, l in ipairs(more or {}) do m[i] = l end
  if skip[1] then table.insert(m, math.min(2, #m + 1), DIM .. "Skip: " .. concat(skip, ", ") .. "|r") end
  if st and #m > 0 then
    b.text:SetText(DIM .. (D.mapMore and "Less" or "More") .. "|r")
    b:ClearAllPoints(); b:SetPoint("TOPRIGHT", f.map, "BOTTOMRIGHT", 0, -RUN.GAP); b:Show()
    if shown == 0 and not way then y = y + RUN.ROW_H end -- the button's own row
  else
    b:Hide()
  end
  local open = st and D.mapMore and #m > 0
  f.info:ClearAllPoints(); put(f, f.info, y + (open and 4 or 0))
  if open then y = y + 4 + fit(f.info, concat(m, "\n"), w, RUN.ROW_H, RUN.CHAR_W) else f.info:SetText("") end
  f.chromeH = RUN.TOP + y + RUN.PAD_B
  if mh and not rawget(f, "sizing") then f:SetHeight(mh + f.chromeH) end
  return skip[1] and (DIM .. "Skip: " .. concat(skip, ", ") .. "|r") or nil
end
