-- Dungeon map guide (#903): for the next leg, the sub-zones it crosses as a breadcrumb ticked as you pass them, a
-- compass word and arrow from your dot, up/down marks where the route changes level, and the level button.
local DR = DingRush
local D = DR.Dungeon

local format, floor, sqrt, abs, pi, sin, cos = string.format, math.floor, math.sqrt, math.abs, math.pi, math.sin, math.cos
local ipairs, pairs, pcall, tostring, concat = ipairs, pairs, pcall, tostring, table.concat
local atan2 = math.atan2 or math.atan

-- LOOK: yd the compass aims along the leg; MAX_R: no compass past it; CRUMBS: names; ARROW/STEP/LABEL_H: px sizes;
-- CLIMB_DZ yd within CLIMB_D yd: a stairs mark (STEP_GAP yd apart the same way, a room within ROOM_R yd, LABELS at most);
-- LEVEL_CHARS: bytes of a plan level's name on the level button.
D.GUIDE = { LOOK = 30, MAX_R = 60, CRUMBS = 4, ARROW = 18, ARROW_OFF = 14, STEP = 16, BTN_W = 130,
  CLIMB_DZ = 3, CLIMB_D = 25, STEP_GAP = 30, ROOM_R = 80, LABELS = 3, LABEL_H = 12, LEVEL_CHARS = 16 }
local G = D.GUIDE
local WORD = { [1] = "up", [-1] = "down" }
local WIND = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }

local function nextLeg(st)
  for _, l in ipairs(st and st.route and st.route.legs or {}) do if l.kind == "next" then return l end end
  return nil
end

---------------------------------------------------------------------------------------------------- breadcrumb
-- The sub-zone whose boxes (AreaData.lua) hold x, y: prev while it still does (rooms overlap in plan), else the one
-- with the smallest box there; nil in none.
function D.ZoneAt(map, x, y, prev)
  local best, ba
  for name, b in pairs(map and DR.DungeonAreas and DR.DungeonAreas[map] or {}) do
    for i = 1, #b - 3, 4 do
      if x >= b[i] and x <= b[i + 2] and y >= b[i + 1] and y <= b[i + 3] then
        if name == prev then return prev end
        local ar = (b[i + 2] - b[i]) * (b[i + 3] - b[i + 1])
        if not ba or ar < ba or (ar == ba and name < best) then best, ba = name, ar end
      end
    end
  end
  return best
end

-- D.LegZones(map, nodes) -> {name, ...}: the sub-zones a walk path crosses, in order (a node in none keeps the last).
function D.LegZones(map, nodes)
  local g = map and DR.DungeonWalk and DR.DungeonWalk[map]
  local out, prev = {}, nil
  for _, n in ipairs(g and nodes or {}) do
    local z = D.ZoneAt(map, g.n[2 * n - 1], g.n[2 * n], prev)
    if z and z ~= prev then out[#out + 1] = z; prev = z end
  end
  return out
end

-- The trail to the next boss: kept while the boss and the trail's end stay, so the sub-zones behind you stay ticked.
local trail = { key = nil, who = nil, names = {}, at = 1 }
D.guideTrail = trail

-- D.Crumbs(st, lz) -> {{name, done, here}} for the next leg and the boss's level word ("up", "down" or nil); nil
-- without a next leg or sub-zone boxes. The game's sub-zone text ticks: every name before it is done.
function D.Crumbs(st, lz)
  local leg = nextLeg(st)
  if not leg then trail.who = nil; return nil end
  local map, zone = st.route.map, st.zone or ""
  local fresh = D.LegZones(map, leg.nodes)
  if #fresh == 0 then trail.who = nil; return nil end
  local who = leg.boss.npc or leg.boss.name
  local at
  if trail.key == st.key and trail.who == who and trail.names[#trail.names] == fresh[#fresh] then
    for i = trail.at, #trail.names do if trail.names[i] == zone then at = i; break end end
    if not at and zone == "" then at = trail.at end
  end
  if not at then -- a new boss, a new way, or a sub-zone off the trail: start again from here
    local names = {}
    if zone ~= "" and fresh[1] ~= zone then
      local on = false
      for _, n in ipairs(fresh) do on = on or n == zone end
      if not on then names[1] = zone end
    end
    for _, n in ipairs(fresh) do names[#names + 1] = n end
    trail.key, trail.who, trail.names, at = st.key, who, names, 1
    for i, n in ipairs(names) do if n == zone then at = i; break end end
  end
  trail.at = at
  local rows = {}
  for i, n in ipairs(trail.names) do rows[i] = { name = n, done = i < at, here = i == at } end
  local a = D.ArtOf and D.ArtOf(st.key)
  local spot = lz and a and D.BossSpot and D.BossSpot(a, map, leg.boss)
  return rows, spot and spot[3] and WORD[D.ArtBand(spot[3], lz)] or nil
end

-- "Detention Block > Halls of the Law > Ring of the Law (up)": the passed ones grey, yours gold; at most CRUMBS names
-- from the one before yours, the last always shown.
function D.CrumbText(rows, word)
  if not rows or #rows == 0 then return nil end
  local at = 1
  for i, r in ipairs(rows) do if r.here then at = i end end
  local from = math.max(1, at - 1)
  local idx = {}
  for i = from, math.min(#rows, from + G.CRUMBS - 1) do idx[#idx + 1] = i end
  idx[#idx] = #rows
  local t, last = {}, from - 1
  for _, i in ipairs(idx) do
    if i > last + 1 or (i == from and from > 1) then t[#t + 1] = "|cff808080...|r" end
    local r = rows[i]
    t[#t + 1] = (r.done and "|cff808080" or (r.here and "|cffffd100" or "|cffffffff")) .. tostring(r.name) .. "|r"
    last = i
  end
  return concat(t, " > ") .. (word and (" (" .. word .. ")") or "")
end

---------------------------------------------------------------------------------------------------- compass
-- D.Compass(st) -> word ("NE"), the leg's walk yards, bearing (radians clockwise from north); nil without a next leg or
-- with an estimate wider than MAX_R. It aims LOOK yards along the leg: the corridor's way, not the boss through walls.
function D.Compass(st)
  local leg = nextLeg(st)
  local ok, px, py, pr = pcall(D.MapPos or function() end)
  if not (leg and ok and px) or (pr or 0) > G.MAX_R then return nil end
  local g = DR.DungeonWalk and DR.DungeonWalk[st.route.map]
  if not g then return nil end
  local tx, ty, left, lx, ly = nil, nil, G.LOOK, px, py
  for _, n in ipairs(leg.nodes) do
    local x, y = g.n[2 * n - 1], g.n[2 * n]
    local d = sqrt((x - lx) ^ 2 + (y - ly) ^ 2)
    if d > 0 then tx, ty = x, y end
    if d >= left then break end
    left, lx, ly = left - d, x, y
  end
  if not tx or (tx == px and ty == py) then return nil end
  local b = atan2(-(ty - py), tx - px) -- east over north (y runs west)
  if b < 0 then b = b + 2 * pi end
  return WIND[floor(b / (pi / 4) + 0.5) % 8 + 1], leg.yd, b
end

-- The footer's guide lines for st: the compass ("NE, 120 yd") and the breadcrumb; lz your level. With the art canvas c
-- the compass arrow is set beside your dot (D.GuideLayout).
function D.GuideLines(st, lz, c)
  local out = {}
  if c then c.bearing = nil end
  if not st or st.outer then return out end
  local word, yd, bearing = D.Compass(st)
  local leg = word and nextLeg(st)
  local ap = leg and leg.boss and D.WalkApprox and D.WalkApprox(st.route.map, leg.boss.npc) -- #1059: rough yards
  if word then out[#out + 1] = format("Head |cffffd100%s|r, %s%d yd", word, ap and "~" or "", floor((yd or 0) + 0.5)) end
  local text = D.CrumbText(D.Crumbs(st, lz))
  if text then out[#out + 1] = text end
  if c then
    c.bearing = bearing
    if D.artView then D.GuideLayout(c, D.artView) end
  end
  return out
end

---------------------------------------------------------------------------------------------------- level changes
-- The name a stairs mark leads to: level L's name, else the room on L nearest x, y within ROOM_R yd, else nil.
local function farName(plan, L, x, y, byLevel)
  local l = byLevel and L and plan.levels[L]
  if l and l.name and l.name ~= "" then return l.name end
  local best, bd = nil, G.ROOM_R * G.ROOM_R
  for _, m in ipairs(plan.rooms or {}) do
    if m.name and m[1] and (not L or m.L == L) then
      local d = (m[1] - x) ^ 2 + (m[2] - y) ^ 2
      if d <= bd then best, bd = m.name, d end
    end
  end
  return best
end

-- With a plan (#1003): a mark where consecutive nodes lie on other plan levels, or where the path climbs or drops
-- CLIMB_DZ yd within CLIMB_D yd (once per climb, STEP_GAP yd from the last mark the same way); to = the level it leads
-- to, name = that level's name, else the room at the climb's far end.
local function planSteps(plan, g, nodes)
  local out, n, gz = {}, g.n, g.z
  local cum, lv = {}, {}
  for q, a in ipairs(nodes) do
    local x, y = n[2 * a - 1], n[2 * a]
    lv[q] = D.PlanLevelAt(plan, x, y, gz[a])
    if q == 1 then cum[q] = 0 else
      local p = nodes[q - 1]
      cum[q] = cum[q - 1] + sqrt((x - n[2 * p - 1]) ^ 2 + (y - n[2 * p]) ^ 2)
    end
  end
  local j, climb, last = 1, nil, nil
  for q = 2, #nodes do
    local a, b = nodes[q - 1], nodes[q]
    while cum[q] - cum[j] > G.CLIMB_D and j < q - 1 do j = j + 1 end
    local za, zb, zj = gz[a], gz[b], gz[nodes[j]]
    local dz = (zb and zj) and zb - zj or 0
    local seg = cum[q] - cum[q - 1]
    if za and zb and seg > G.CLIMB_D then dz = (zb - za) * G.CLIMB_D / seg end
    local way = (dz >= G.CLIMB_DZ and 1) or (dz <= -G.CLIMB_DZ and -1) or nil
    local La, Lb = lv[q - 1], lv[q]
    local switch = La and Lb and La ~= Lb and abs(dz) >= 1 -- a flat seam between two levels is no stairs
    if switch and not way then way = dz > 0 and 1 or -1 end
    if switch or (way and way ~= climb) then
      if last and last[3] == way and cum[q] - last.d < G.STEP_GAP then
        if switch then last.to, last.level = Lb, true end
      else
        last = { (n[2 * a - 1] + n[2 * b - 1]) / 2, (n[2 * a] + n[2 * b]) / 2, way, za and zb and (za + zb) / 2 or zb,
          to = Lb, d = cum[q], q = q,
          level = switch or nil }
        out[#out + 1] = last
      end
    end
    if last and last.q and way == last[3] then last.q = q end -- the climb's far end so far
    climb = way
  end
  for _, s in ipairs(out) do
    local e = nodes[s.q]
    s.name, s.q, s.d = farName(plan, s.to, n[2 * e - 1], n[2 * e], s.level), nil, nil
  end
  return out
end

-- #1060: the leg's declared links (g.l = {a, b, kind, ...}) as marks {x, y, dir, z landing, how = kind}; stairs
-- marks within STEP_GAP yd of one are dropped, the link says it.
local function linkSteps(g, nodes, out)
  local l = g and g.l
  if not (l and nodes) then return out end
  local kind = {}
  for i = 1, #l - 2, 3 do kind[l[i] .. ":" .. l[i + 1]], kind[l[i + 1] .. ":" .. l[i]] = l[i + 2], l[i + 2] end
  local n, z, marks = g.n, g.z or {}, {}
  for q = 2, #nodes do
    local a, b = nodes[q - 1], nodes[q]
    local k = kind[a .. ":" .. b]
    if k and n[2 * a] and n[2 * b] then
      marks[#marks + 1] = { (n[2 * a - 1] + n[2 * b - 1]) / 2, (n[2 * a] + n[2 * b]) / 2,
        (z[b] or 0) >= (z[a] or 0) and 1 or -1, z[b], how = k }
    end
  end
  if #marks == 0 then return out end
  local keep = {}
  for _, s in ipairs(out) do
    local near = false
    for _, m in ipairs(marks) do
      if (s[1] - m[1]) ^ 2 + (s[2] - m[2]) ^ 2 < G.STEP_GAP ^ 2 then near = true end
    end
    if not near then keep[#keep + 1] = s end
  end
  for i, m in ipairs(marks) do table.insert(keep, i, m) end
  return keep
end

-- D.LegSteps(map, nodes, h, plan) -> {{x, y, dir, z, to=, name=, how=}}: with a plan its stairs marks (planSteps);
-- without, where a path's height leaves the band (h yards, ART_LEVEL.H) of the level it was on, at the middle of that
-- edge; dir 1 up; declared links first (how = "jump" | "drop" | "dive", linkSteps).
function D.LegSteps(map, nodes, h, plan)
  local g = map and DR.DungeonWalk and DR.DungeonWalk[map]
  local out, base, pn = {}, nil, nil
  if plan and plan.levels and g and g.z and nodes and D.PlanLevelAt then
    return linkSteps(g, nodes, planSteps(plan, g, nodes))
  end
  h = h or (D.ART_LEVEL and D.ART_LEVEL.H) or 12
  for _, n in ipairs(g and g.z and nodes or {}) do
    local z = g.z[n]
    if z and base == nil then
      base = z
    elseif z and abs(z - base) > h then
      local m = pn or n
      out[#out + 1] = { (g.n[2 * m - 1] + g.n[2 * n - 1]) / 2, (g.n[2 * m] + g.n[2 * n]) / 2, z > base and 1 or -1, z }
      base = z
    end
    pn = n
  end
  return linkSteps(g, nodes, out)
end

---------------------------------------------------------------------------------------------------- level button
-- D.ArtLevels(a) -> lo, hi: the lowest and highest tile height of art a (cached on it); nil without tiles.
function D.ArtLevels(a)
  if not a then return nil end
  local r = rawget(a, "zr")
  if not r then
    local lo, hi
    for i = 4, #(a.t or {}), 4 do
      local z = a.t[i]
      lo, hi = (not lo or z < lo) and z or lo, (not hi or z > hi) and z or hi
    end
    r = { lo, hi }
    a.zr = r
  end
  return r[1], r[2]
end

D.levelPick = D.levelPick or {} -- [dungeon key] = a plan level (1 = lowest) | "low" | "mid" | "high"; nil = auto
local ORDER = { "low", "mid", "high" }

-- The heights a pick names on art a: lo, hi. A third of the art's height each; halves (no mid) when the art is under
-- four bands (ART_LEVEL.H) high; nil when it is one level (two bands or less) or the pick is none.
local function pickRange(a, pick)
  local lo, hi = D.ArtLevels(a)
  local h = (D.ART_LEVEL and D.ART_LEVEL.H) or 12
  if not lo or hi - lo <= 2 * h then return nil end
  local parts = hi - lo > 4 * h and 3 or 2
  local k = (pick == "low" and 1) or (pick == "high" and parts) or (pick == "mid" and parts == 3 and 2) or nil
  if not k then return nil end
  local step = (hi - lo) / parts
  return lo + (k - 1) * step, lo + k * step
end

-- D.LevelPick(key, a, auto) -> lz, only: the middle of the picked level and its range {lo, hi} (the tiles outside it
-- are hidden, D.ViewBand); without a pick auto, nil.
function D.LevelPick(key, a, auto)
  local lo, hi = pickRange(a, key and D.levelPick[key])
  if lo then return (lo + hi) / 2, { lo, hi } end
  if key and type(D.levelPick[key]) ~= "number" then D.levelPick[key] = nil end -- a plan level stays (PlanActive)
  return auto, nil
end

-- D.LevelNext(key, a, plan): auto -> low -> mid -> high -> auto (mid only with three levels); with a plan auto -> 1 ->
-- ... -> its top level -> auto (#1031); returns the new pick or nil.
function D.LevelNext(key, a, plan)
  if plan then
    local p, n = D.levelPick[key], plan.levels and #plan.levels or 0
    p = type(p) == "number" and p + 1 or 1
    D.levelPick[key] = (n > 1 and p <= n) and p or nil
    return D.levelPick[key]
  end
  local at = 0
  for i, p in ipairs(ORDER) do if D.levelPick[key] == p then at = i end end
  local pick
  for i = at + 1, #ORDER do
    if not pick and pickRange(a, ORDER[i]) then pick = ORDER[i] end
  end
  D.levelPick[key] = pick
  return pick
end

-- D.LevelWords(plan, L) -> short, full: the level's name cut to G.LEVEL_CHARS with "...", and whole; a nameless
-- level "2 of 5" and "Level 2 of 5".
function D.LevelWords(plan, L)
  local l = plan.levels[L]
  if not (l and type(l.name) == "string" and l.name ~= "") then
    return format("%d of %d", L, #plan.levels), format("Level %d of %d", L, #plan.levels)
  end
  local full = l.name
  if #full <= G.LEVEL_CHARS then return full, full end
  local k = G.LEVEL_CHARS - 1
  while k > 1 and (full:byte(k + 1) or 0) >= 128 and full:byte(k + 1) < 192 do k = k - 1 end -- not inside a UTF-8 char
  return (full:sub(1, k):gsub("%s+$", "")) .. "\226\128\166", full
end

local function tip(b)
  local tt = GameTooltip
  local full = rawget(b, "full")
  if not (full and tt and tt.SetOwner) then return end
  tt:SetOwner(b, "ANCHOR_BOTTOMLEFT")
  tt:SetText(full, 1, 1, 1)
  tt:Show()
end
local function untip() if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end end

-- With a plan (#1031): auto and the plan's levels by name; hidden with one level. Returns the button.
local function planButton(b, key, plan)
  local n, p = #plan.levels, D.levelPick[key]
  if n <= 1 then b.full = nil; b:Hide(); return b end
  if p ~= nil and type(p) ~= "number" then p = D.PlanActive and D.PlanActive(plan, p) or nil; D.levelPick[key] = p end
  local short, full = "auto", nil
  if p then short, full = D.LevelWords(plan, p) end
  b.full = full
  b.text:SetText("|cffb0b0b0Level:|r " .. short)
  b:Show()
  return b
end

-- The button in the window's title row: shown with art more than one level high, or a plan of more than one level.
local function levelButton(f, key, a)
  local b = rawget(f, "levelBtn")
  if not b then
    if type(CreateFrame) ~= "function" then return nil end
    b = CreateFrame("Button", nil, f)
    b:SetSize(G.BTN_W, 16)
    b:SetPoint("TOPRIGHT", f, "TOPRIGHT", -28, -7)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    b:SetScript("OnClick", function(self)
      if not self.key then return end
      D.LevelNext(self.key, self.a, rawget(self, "plan"))
      if D.MapDraw then D.MapDraw() end
      if rawget(self, "full") and GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then tip(self) end
    end)
    b:SetScript("OnEnter", tip)
    b:SetScript("OnLeave", untip)
    f.levelBtn = b
  end
  local v = D.artView
  local plan = key and v and v.key == key and v.plan or nil
  b.key, b.a, b.plan = key, a, plan
  if plan and plan.levels then return planButton(b, key, plan) end
  b.full = nil
  if key and type(D.levelPick[key]) == "number" then D.levelPick[key] = nil end
  if not (a and pickRange(a, "low")) then b:Hide(); return b end
  b.text:SetText("|cffb0b0b0Level:|r " .. (D.levelPick[key] or "auto"))
  b:Show()
  return b
end

function D.LevelButton(f, key, a)
  local b = levelButton(f, key, a)
  if D.PlanRow then D.PlanRow(f) end -- #1062: the 2D/3D row follows the level button
  return b
end

---------------------------------------------------------------------------------------------------- drawing
local function tex(c, pool, k, layer)
  local list = rawget(c, pool) or {}
  c[pool] = list
  local t = list[k]
  if not t then t = c:CreateTexture(nil, "OVERLAY", nil, layer); list[k] = t end
  return t
end

-- Boxes {x, y, w, h} (px) the stairs labels keep off: the next boss's badge and name, the chevrons, placed labels.
local keep, nk = {}, 0
local function hold(x, y, w, h)
  nk = nk + 1
  local o = keep[nk] or {}
  keep[nk] = o
  o[1], o[2], o[3], o[4] = x, y, w, h
end
local function free(x, y, w, h, vw, vh, dots)
  if x < 2 or y < 2 or x + w > vw - 2 or y + h > vh - 2 then return false end
  for i = 1, nk do
    local o = keep[i]
    if x < o[1] + o[3] and o[1] < x + w and y < o[2] + o[4] and o[2] < y + h then return false end
  end
  for _, l in ipairs(dots) do -- the next leg's path pieces (the dots march along them), sampled every 4 px
    if l[5] == "next" then
      local dx, dy = l[3] - l[1], l[4] - l[2]
      local n = floor(sqrt(dx * dx + dy * dy) / 4) + 1
      for i = 0, n do
        local px, py = l[1] + dx * i / n, l[2] + dy * i / n
        if px > x - 4 and px < x + w + 4 and py > y - 4 and py < y + h + 4 then return false end
      end
    end
  end
  return true
end

-- The first free spot for a w px label beside a chevron of size sz at px, py: above, below, right, left; nil if none.
local function spotFor(px, py, w, sz, vw, vh, dots)
  local off, lh = sz / 2 + 2, G.LABEL_H
  for i = 1, 4 do
    local x = (i == 3 and px + off) or (i == 4 and px - off - w) or px - w / 2
    local y = (i >= 3 and py - lh / 2) or (i == 1 and py - off - lh) or py + off
    if free(x, y, w, lh, vw, vh, dots) then return x, y end
  end
  return nil
end

-- The next leg's stairs marks (#1003): an amber MapArrow turned up or down, at most LABELS labels "up to <name>" that
-- keep off the next boss; records c.steps = {{x, y, dir, text=, lab={x, y, w}}} (pixels).
local function stairs(c, v, r)
  local steps, k, RS = {}, 0, D.ROUTE or {}
  local amber, turn = RS.next or { 1, 0.85, 0.1 }, DR.Map and DR.Map.Turn
  nk = 0
  for _, m in ipairs(rawget(c, "marks") or {}) do
    if m.next and m.at then
      local s = ((D.ART_MARK and D.ART_MARK.next[4]) or 18) * (D.ArtScale and D.ArtScale(v) or 1)
      hold(m.at[1] - s / 2, m.at[2] - s / 2, s, s)
      if m.lab then hold(m.lab[1], m.lab[2], m.lab[3], G.LABEL_H) end
    end
  end
  local leg = r and nextLeg({ route = r })
  local sz = G.STEP * (D.ArtScale and D.ArtScale(v) or 1)
  for _, s in ipairs(leg and D.LegSteps(r.map, leg.nodes, nil, v.plan) or {}) do
    local px, py = D.MapToPx(s[1], s[2], s[4])
    if px and px >= 0 and py >= 0 and px <= v.w and py <= v.h then
      k = k + 1
      local t = tex(c, "guideSteps", k, 6)
      t:SetTexture(RS.ARROW_TEX)
      t:SetSize(sz, sz)
      t:SetVertexColor(amber[1], amber[2], amber[3], 1)
      t:ClearAllPoints(); t:SetPoint("CENTER", c, "TOPLEFT", px, -py)
      local ang = s[3] > 0 and pi / 2 or -pi / 2
      if turn then turn(t, ang) elseif t.SetRotation then t:SetRotation(ang) end
      t:Show()
      hold(px - sz / 2, py - sz / 2, sz, sz)
      steps[k] = { px, py, s[3], how = s.how, -- #1060: a declared link says its kind; no name: the chevron alone
        text = s.how or (s.name and (WORD[s[3]] .. " to " .. s.name)) or nil }
    end
  end
  local labs, nl = rawget(c, "guideLabels") or {}, 0
  c.guideLabels = labs
  for _, s in ipairs(steps) do
    if nl < G.LABELS and s.text then
      local fs = labs[nl + 1]
      if not fs then fs = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); labs[nl + 1] = fs end
      fs:SetText(format("|cff%02x%02x%02x%s|r", floor(amber[1] * 255), floor(amber[2] * 255), floor(amber[3] * 255), s.text))
      local w = tonumber(fs:GetStringWidth()) or 0
      if w <= 0 then w = #s.text * 5.5 end
      local x, y = spotFor(s[1], s[2], w, sz, v.w, v.h, rawget(c, "routeLines") or {})
      if x then
        nl = nl + 1
        hold(x, y, w, G.LABEL_H)
        fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", c, "TOPLEFT", x, -y); fs:Show()
        s.lab = { x, y, w }
      end
    end
  end
  for i = nl + 1, #labs do labs[i]:Hide() end
  local pool = rawget(c, "guideSteps") or {}
  for i = k + 1, #pool do pool[i]:Hide() end
  c.steps = steps
end

-- On the art canvas c at view v (D.ArtLayout calls it): the compass arrow beside your dot and the stairs marks of the
-- next leg; records c.compass = {x, y, bearing} and c.steps (stairs).
function D.GuideLayout(c, v)
  local r, at = v and rawget(c, "route"), rawget(c, "posAt")
  local bearing = rawget(c, "bearing")
  local a = tex(c, "guideArrow", 1, 7)
  if bearing and at and not at[4] then
    local x, y = at[1] + sin(bearing) * G.ARROW_OFF, at[2] - cos(bearing) * G.ARROW_OFF
    a:SetTexture(D.ROUTE and D.ROUTE.ARROW_TEX)
    a:SetSize(G.ARROW, G.ARROW)
    a:ClearAllPoints(); a:SetPoint("CENTER", c, "TOPLEFT", x, -y)
    local turn = DR.Map and DR.Map.Turn
    if turn then turn(a, pi / 2 - bearing) elseif a.SetRotation then a:SetRotation(pi / 2 - bearing) end
    a:SetVertexColor(0.2, 1, 0.3, 1)
    a:Show()
    c.compass = { x, y, bearing }
  else
    a:Hide(); c.compass = nil
  end
  stairs(c, v, r)
end
