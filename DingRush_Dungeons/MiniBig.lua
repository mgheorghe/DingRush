-- A big minimap inside dungeons (#1096): the game's own minimap scaled up (the route's frame keeps its size, so the
-- dots get finer, not bigger) with every boss left as a numbered ring with its name, the legs to the later bosses in
-- grey and a mark where the way changes level. Changed outside fights only; leaving puts the minimap back exactly.
local DR = DingRush
local D = DR.Dungeon
local Pos, Mini = D.Pos, D.Mini
local K = Mini.K
local put, texture, dotsInto, inside = Mini._.put, Mini._.texture, Mini._.dotsInto, Mini._.inside

local cos, sin, pi, min, type, tonumber, tostring, ipairs, pcall, lower = math.cos, math.sin, math.pi, math.min, type, tonumber,
  tostring, ipairs, pcall, string.lower
local unpack = table.unpack or unpack

local Big = { on = false, pending = false, saved = nil, goals = {}, legs = {}, key = nil, dots = {}, dotTex = {}, nd = 0,
  rings = {}, nums = {}, names = {}, nr = 0, stepTex = {}, stepFs = {}, ns = 0, marks = {}, steps = {}, nLater = 0 }
Mini.Big = Big

local function settings() return DR.U and DR.U.settings and DR.U.settings() or {} end
function Big.Want() return settings().dungeonBig == true end

---------------------------------------------------------------------------------------------------- the minimap's size
local function scaleOf(f) return f and f.GetEffectiveScale and tonumber(f:GetEffectiveScale()) or 1 end

local function enlarge()
  local mm, f = Mini.mm, Mini.frame
  local s = { scale = tonumber(mm:GetScale()) or 1, pts = {} }
  for i = 1, tonumber(mm:GetNumPoints()) or 0 do s.pts[i] = { mm:GetPoint(i) } end
  mm:SetScale(s.scale * K.BIG)
  local es = scaleOf(mm) / scaleOf(UIParent) -- the offsets are in the minimap's own (now larger) units
  mm:ClearAllPoints()
  mm:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -K.BIG_X / es, -K.BIG_Y / es)
  f:SetScale(1 / K.BIG)
  Big.saved, Big.on = s, true
end

local function restore()
  local mm, f, s = Mini.mm, Mini.frame, Big.saved
  if s then
    mm:SetScale(s.scale)
    if #s.pts > 0 then
      mm:ClearAllPoints()
      for _, p in ipairs(s.pts) do mm:SetPoint(unpack(p)) end
    end
  end
  f:SetScale(1)
  Big.saved, Big.on = nil, false
  Big.Hide()
end

-- Big.Apply() -> the minimap big when it should be (inside a dungeon, the route on, the setting on), small otherwise.
-- In a fight nothing is touched: it waits for the fight's end (Big.pending).
function Big.Apply()
  if not (Mini.mm and Mini.frame) then return Big.on end
  local want = Mini.inside and Mini.On() and Big.Want() and true or false
  Big.Button()
  if want == Big.on then Big.pending = false; return Big.on end
  if InCombatLockdown and InCombatLockdown() then Big.pending = true; return Big.on end
  Big.pending = false
  local ok, err = pcall(want and enlarge or restore)
  if not ok then
    DR:Error("dungeon big minimap", err)
    if Big.saved then pcall(restore) end
    settings().dungeonBig = nil
    DR.Print("the big dungeon minimap could not be set up here and is off")
  end
  Mini.half = nil
  Mini:Mark()
  Big.Button()
  return Big.on
end

-- The small button at the minimap's corner, inside a dungeon with the route on: + for big, - for small again.
function Big.Button()
  local f = Mini.frame
  if not f then return nil end
  local b = Big.btn
  if not b then
    b = CreateFrame("Button", nil, f)
    b:SetSize(K.BIG_BTN, K.BIG_BTN)
    b:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(b)
    bg:SetColorTexture(0, 0, 0, 0.6)
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
    b:SetScript("OnClick", DR.Safe("dungeon big button", function() Big.Set(not Big.Want()) end))
    b:SetScript("OnEnter", DR.Safe("dungeon big tip", function(self)
      if not GameTooltip then return end
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine(Big.Want() and "Small minimap again" or "Big minimap for this dungeon", 1, 1, 1)
      GameTooltip:AddLine("/dr dungeon big", 0.6, 0.6, 0.6)
      GameTooltip:Show()
    end))
    b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    Big.btn = b
  end
  b.label:SetText(Big.Want() and "-" or "+")
  if Mini.inside and Mini.On() then b:Show() else b:Hide() end
  return b
end

-- Big.Set(on): the setting, then the minimap (after the fight when in one). Returns what the minimap is now.
function Big.Set(on)
  local S = DR.Settings
  if S and S.Set and S.byKey and S.byKey.dungeonBig then S.Set("dungeonBig", on and true or false)
  else settings().dungeonBig = on and true or nil; Big.Apply() end
  return Big.on
end

---------------------------------------------------------------------------------------------------- what it adds
-- The bosses still to kill that the walk graph places, in the run's order (Pos.Goal's rule, all of them): Big.goals =
-- {{node, x, y, z, name, nth}}, and the walks between them: Big.legs[k] = {P, Z, np} from goal k - 1 to goal k.
local function plan(map, e)
  local g = DR.DungeonWalk and DR.DungeonWalk[map]
  local goals, legs = {}, {}
  Big.goals, Big.legs = goals, legs
  if not (g and e and D.OneDown) then return end
  local list = type(e.bosses) == "table" and e.bosses or {}
  local killed = D.OneDown(list, D.RunKilled(e))
  local from, nth = D.LastDown(list, killed), 0
  for i, b in ipairs(list) do
    if #goals >= K.BIG_BOSSES then break end
    if not (b.npc and killed[b.npc]) and D.WillName(b, i, from) then
      nth = nth + 1
      local to = b.npc and g.b and g.b[b.npc]
      if not to and D.WalkNearest and D.BossAnchor then to = D.WalkNearest(map, D.BossAnchor(map, b)) end
      if to then goals[#goals + 1] = { node = to, x = g.n[2 * to - 1], y = g.n[2 * to], z = g.z and g.z[to], name = b.name, nth = nth } end
    end
  end
  for k = 2, min(#goals, K.BIG_LEGS + 1) do
    local path = D.WalkPath and D.WalkPath(map, goals[k - 1].node, goals[k].node)
    if path then
      local P, Z = {}, {}
      for i, n in ipairs(path) do P[2 * i - 1], P[2 * i], Z[i] = g.n[2 * n - 1], g.n[2 * n], g.z and g.z[n] end
      legs[#legs + 1] = { P = P, Z = Z, np = #path, nodes = path }
    end
  end
end

-- The marks where leg f changes level ahead of s yards: {x, y, dir, text}, at most BIG_STEPS (cached on the leg).
local function stepsOf(map, f, s, cut)
  local all = f.steps
  if not all then
    all = {}
    f.steps = all
    local cold = D.PlanCold and D.PlanCold(map)
    local planOf = not cold and D.PlanOf and D.PlanOf(map) or nil -- a plan not loaded yet is not loaded for this
    local ok, list = pcall(D.LegSteps, map, f.nodes, nil, planOf)
    local project = Pos.Fight and Pos.Fight.Project
    for _, m in ipairs(ok and list or {}) do
      local dir = tonumber(m[3]) or 0
      local word = m.how or (dir > 0 and "up") or (dir < 0 and "down") or nil
      if word and m[1] and m[2] then
        all[#all + 1] = { x = m[1], y = m[2], dir = dir, at = project and project(f, m[1], m[2]) or 0,
          text = word .. (m.name and (" to " .. tostring(m.name)) or "") }
      end
    end
  end
  local out = Big.steps
  for k = #out, 1, -1 do out[k] = nil end
  for _, m in ipairs(all) do
    if m.at >= s and not (cut and m.at > s + cut) and #out < K.BIG_STEPS then out[#out + 1] = m end
  end
  return out
end

local function fontString(f, pool, k, font)
  local t = pool[k]
  if not t then
    t = f:CreateFontString(nil, "OVERLAY", font)
    t:Hide()
    pool[k] = t
  end
  return t
end

-- Big.Draw(M, leg, s, radius, half, facing, square, a, ox, oy): the extras of the big minimap, from MiniRoute's draw
-- (the same projection): the later legs' grey dots, a numbered ring and a name at every boss in view, the level marks.
function Big.Draw(M, leg, s, radius, half, facing, square, a, ox, oy)
  local f, map = M.frame, M.map
  local key = tostring(map) .. ":" .. tostring(M.who)
  if Big.key ~= key then Big.key = key; plan(map, M.e) end
  local hx, hy, hz = M.P[1], M.P[2], M.Z[1]
  local ppy, lim = half / radius, half * K.EDGE
  local cs, sn = cos(facing or 0), sin(facing or 0)
  -- the legs to the later bosses
  local n = 0
  for _, L in ipairs(M.cut and {} or Big.legs) do -- #1259: none past the stairs
    local np = M.floor and D.PaintStay(map, L.nodes, M.floor) or L.np
    n = dotsInto(Big.dots, L.P, L.Z, np, radius, half, facing, square, n, hx, hy, hz)
    if np < L.np then break end
  end
  for k = 1, n do
    local d = Big.dots[k]
    put(texture(f, Big.dotTex, k, D.ROUTE.DOT_TEX, K.DOT - 1), f, d.x + ox, d.y + oy, d.a * a * K.LATER_A, K.LATER)
  end
  for k = n + 1, Big.nd do put(Big.dotTex[k]) end
  Big.nd, Big.nLater = n, n
  -- the bosses
  local marks, nr = Big.marks, 0
  local pd = M.floor and D.PaintData(map)
  for _, g in ipairs(Big.goals) do
    local north, east = g.x - hx, hy - g.y
    local x, y = (east * cs + north * sn) * ppy, (north * cs - east * sn) * ppy
    if inside(x, y, lim, square) and not (pd and D.PaintNode(pd, g.node) ~= M.floor) then
      nr = nr + 1
      local c = (g.nth == 1) and K.COLOR or K.LATER
      local ring = texture(f, Big.rings, nr, D.ART_MARK and D.ART_MARK.RING_TEX or "Interface\\AddOns\\DingRush\\media\\MapBadge", K.BIG_RING)
      put(ring, f, x + ox, y + oy, a, c)
      local num, name = fontString(f, Big.nums, nr, "GameFontNormalSmall"), fontString(f, Big.names, nr, "GameFontHighlightSmall")
      num:SetText(tostring(g.nth)); num:SetTextColor(c[1], c[2], c[3], a)
      num:SetPoint("CENTER", f, "CENTER", x + ox, y + oy); num:Show()
      name:SetText(tostring(g.name)); name:SetTextColor(c[1], c[2], c[3], a)
      name:ClearAllPoints()
      if x > 0 then name:SetPoint("RIGHT", f, "CENTER", x + ox - K.BIG_RING / 2 - 2, y + oy)
      else name:SetPoint("LEFT", f, "CENTER", x + ox + K.BIG_RING / 2 + 2, y + oy) end
      name:Show()
      local m = marks[nr]
      if not m then m = {}; marks[nr] = m end
      m.x, m.y, m.nth, m.name = x, y, g.nth, g.name
    end
  end
  for k = nr + 1, Big.nr do put(Big.rings[k]); Big.nums[k]:Hide(); Big.names[k]:Hide() end
  for k = #marks, nr + 1, -1 do marks[k] = nil end
  Big.nr = nr
  -- where the way changes level
  local ns, turn = 0, DR.Map and DR.Map.Turn
  for _, m in ipairs(stepsOf(map, leg, s, M.cut)) do
    local north, east = m.x - hx, hy - m.y
    local x, y = (east * cs + north * sn) * ppy, (north * cs - east * sn) * ppy
    if inside(x, y, lim, square) then
      ns = ns + 1
      local t = texture(f, Big.stepTex, ns, D.ROUTE.ARROW_TEX, K.ARROW)
      local ang = m.dir < 0 and -pi / 2 or pi / 2
      if t.drAng ~= ang then
        t.drAng = ang
        if turn then turn(t, ang) elseif t.SetRotation then t:SetRotation(ang) end
      end
      put(t, f, x + ox + 10, y + oy, a, K.COLOR)
      local fs = fontString(f, Big.stepFs, ns, "GameFontNormalSmall")
      fs:SetText(m.text); fs:SetTextColor(K.COLOR[1], K.COLOR[2], K.COLOR[3], a)
      fs:ClearAllPoints(); fs:SetPoint("LEFT", f, "CENTER", x + ox + 18, y + oy); fs:Show()
    end
  end
  for k = ns + 1, Big.ns do put(Big.stepTex[k]); Big.stepFs[k]:Hide() end
  Big.ns = ns
end

function Big.Hide()
  for k = 1, Big.nd do put(Big.dotTex[k]) end
  for k = 1, Big.nr do put(Big.rings[k]); Big.nums[k]:Hide(); Big.names[k]:Hide() end
  for k = 1, Big.ns do put(Big.stepTex[k]); Big.stepFs[k]:Hide() end
  Big.nd, Big.nr, Big.ns, Big.nLater, Big.key = 0, 0, 0, 0, nil
  for k = #Big.marks, 1, -1 do Big.marks[k] = nil end
end

local safe = function(fn) return DR.Safe("dungeon big minimap", fn) end
local apply = safe(function() Big.Apply() end)
DR:On("PLAYER_LOGIN", function() if C_Timer and C_Timer.After then C_Timer.After(0, apply) end end)
DR:On("PLAYER_ENTERING_WORLD", apply)
DR:On("ZONE_CHANGED_NEW_AREA", apply)
DR:On("PLAYER_REGEN_ENABLED", safe(function() if Big.pending then Big.Apply() end end))
DR:On("PLAYER_LEAVING_WORLD", safe(function()
  if Big.on and not (InCombatLockdown and InCombatLockdown()) then
    pcall(restore)
    Mini.half = nil
    Mini:Mark()
  end
end))

-- /dr dungeon big [on | off]: the big minimap for dungeons on or off.
local base = DR.commands.dungeon
DR.commands.dungeon = function(rest, mode)
  local cmd = lower(tostring(rest or "")):gsub("^%s+", ""):gsub("%s+$", "")
  local arg = cmd:match("^big%s*(.*)$")
  if not arg then return base(rest, mode) end
  local on = not Big.Want()
  if arg == "on" or arg == "off" then on = arg == "on" end
  Big.Set(on)
  local note = ""
  if Big.pending then note = ". It changes when the fight is over."
  elseif on and not Mini.inside then note = ". It grows when you are inside a dungeon." end
  DR.Print("the big dungeon minimap is " .. (on and "on" or "off") .. note)
end
