-- The weaker of two worn rings or trinkets (#971): which one to replace first, said on both worn pieces, and what a new
-- piece changes against each. The order is the model's: the worn set without the one against the set without the other.
local _, DR = ...

local P = { memo = {}, calls = 0 }
DR.GearPair = P

local format, abs, floor = string.format, math.abs, math.floor
local ipairs, tostring, tonumber, pcall, type = ipairs, tostring, tonumber, pcall, type
local KIND = { [11] = "ring", [13] = "trinket" }
local WEAKER, BETTER, PLAIN = { 1, 0.82, 0 }, { 0.3, 1, 0.3 }, { 0.45, 0.75, 1 }

local function norm(s) return (tostring(s or ""):lower():gsub("[%s_%-]+", " ")) end
local function nameOf(link) return tostring(link):match("%[(.-)%]") or "the other one" end

-- "+0.6%", and "0.0%" with no sign
local function pct(d)
  local p = floor(abs(d) * 1000 + 0.5) / 10
  return p == 0 and "0.0%" or format("%s%.1f%%", d < 0 and "-" or "+", p)
end

-- Item id and random suffix: a tooltip's link differs from the worn one's in level and spec fields
local function keyOf(link)
  local s = tostring(link):match("item:([%-%d:]*)")
  if not s then return nil end
  return tonumber(s:match("^%-?%d+")), DR.RollOf(link), s:find(":", 1, true) and 2 or 1
end

P.KeyOf = keyOf

local function links(slots)
  if not (slots and #slots == 2 and KIND[slots[1]]) then return nil end
  local okA, a = pcall(DR.WornLink, slots[1]) -- (#1048: the real trinkets, the ones the verdict compares)
  local okB, b = pcall(DR.WornLink, slots[2])
  if okA and okB and a and b then return { a, b } end
end

-- 1 or 2: the worn piece of the pair this tooltip shows; a bare item id ("item:123") matches by id alone
local function wornAt(link, pair)
  local id, suffix, fields = keyOf(link)
  for i, w in ipairs(pair) do
    local wid, wsuffix = keyOf(w)
    if id and id == wid and (fields == 1 or suffix == wsuffix) then return i end
  end
end

-- How far the first slot's piece is ahead of the second's, as a fraction of the goal. GearModel.Gains wears a ring in
-- place of both worn ones, so a worn one's gain is the set without the other. nil: one is unread or a riding trinket.
local function ahead(spec, slots)
  local A, E = DR.GearAdvise, DR.GearMath and DR.GearMath.Effects
  local a, b = A.Hand(DR.Live, slots[1]), A.Hand(DR.Live, slots[2])
  if not (a and b and E) or E.Rides(a) or E.Rides(b) then return nil end
  P.calls = P.calls + 1
  local g = DR.GearModel:Gains(spec, { a, b })
  return g and g[1] and g[2] and (g[1] - g[2]) / 100 or nil
end

-- {slots, links, kind, rows = {{word, d}}}, the main spec's row first; d: how far the first slot's piece is ahead.
-- Kept until the worn gear, the level, a talent or a gear setting changes.
function P.Verdict(slots)
  local T, GM, GS, L = DR.GearTip, DR.GearModel, DR.GearSettings, DR.Live
  local pair = links(slots)
  if not (pair and T and GM and GM.Gains and GM.Kept) then return nil end
  local stamp = format("%d:%d:%d:%s:%s", T.wornGen, T.specGen, GS and GS.gen or 0, pair[1], pair[2])
  local got = P.memo[slots[1]]
  if got and got.stamp == stamp then return got end
  local _, cls = UnitClass("player")
  local active, rows = norm(L and L.GearSpec and L:GearSpec()), {}
  for _, spec in ipairs(GM:Kept()) do
    local d = ahead(spec, slots)
    if not d then return nil end -- a piece not loaded yet, or a riding trinket: asked again
    local word = spec.name
    for _, s in ipairs(DR.Names.SPECS[cls] or {}) do if s[1] == norm(spec.key) then word = s[2] end end
    local row = { word = word, key = spec.key, d = d }
    if norm(spec.key) == active then table.insert(rows, 1, row) else rows[#rows + 1] = row end
  end
  if #rows == 0 then return nil end
  got = { stamp = stamp, slots = slots, links = pair, kind = KIND[slots[1]], rows = rows }
  P.memo[slots[1]] = got
  return got
end

-- 1 ahead, -1 behind, 0 inside the tie margin
local function side(d)
  if abs(d) < DR.GearRank.Margin() then return 0 end
  return d > 0 and 1 or -1
end
P.Side = side

local function on()
  local GS, T = DR.GearSettings, DR.GearTip
  return T and T.On() and not (GS and GS.ShowPve and not GS.ShowPve())
end

-- The lines of a worn ring or trinket beside another one: {{text, color}}, or nil when this is not one
function P.WornLines(link, slots)
  local pair = on() and links(slots)
  local at = pair and wornAt(link, pair)
  local v = at and P.Verdict(slots)
  if not v then return nil end
  local other, out, main = nameOf(pair[3 - at]), {}, nil
  for i, r in ipairs(v.rows) do
    local d = at == 1 and r.d or -r.d
    local s, gap = side(d), pct(abs(d)):gsub("^%+", "")
    if i == 1 then
      main = s
      if s == 0 then out[1] = { format("Your two %ss are equal for %s%s", v.kind, r.word, gap == "0.0%" and "" or format(" (%s apart)", gap)), PLAIN }
      elseif s < 0 then out[1] = { format("Weaker %s: replace this one first (%s %s behind %s)", v.kind, r.word, gap, other), WEAKER }
      else out[1] = { format("Better %s: keep it (%s %s ahead of %s)", v.kind, r.word, gap, other), BETTER } end
    elseif s ~= 0 and s ~= main then
      out[#out + 1] = { format("For %s this is the %s one (%s %s)", r.word, s > 0 and "better" or "weaker", gap,
        s > 0 and "ahead" or "behind"), PLAIN }
    end
  end
  return out
end

local function rowFor(v, key)
  for _, r in ipairs(v.rows or {}) do if r.spec and r.spec.key == key then return r end end
end

-- A ring or trinket not worn, against both worn ones, the weaker first. verdict.each: Advise.Against's answer per slot.
function P.NewLines(verdict, slots)
  local each = type(verdict) == "table" and verdict.each
  local v = each and #each == 2 and on() and P.Verdict(slots)
  if not v then return {} end
  local out, mainUp = {}, nil
  for i, r in ipairs(v.rows) do
    local s = side(r.d)
    local first = s > 0 and 2 or 1
    local a, b = rowFor(each[first], r.key), rowFor(each[3 - first], r.key)
    if a and b and a.delta and b.delta then
      local up = a.upgrade or b.upgrade or false
      if i == 1 then mainUp = up end
      if i == 1 or up ~= mainUp then
        local function change(x) return pct(x.delta) .. (x.tie and ", a tie" or "") end
        out[#out + 1] = { format("If it replaces %s%s: %s %s · %s: %s", nameOf(v.links[first]),
          s ~= 0 and format(" (your weaker %s)", v.kind) or "", r.word, change(a), nameOf(v.links[3 - first]), change(b)), PLAIN }
      end
    end
  end
  return out
end

function P.Paint(tt, rows)
  for _, l in ipairs(rows or {}) do DR.Tip.Line(tt, l[1], l[2]) end
end
