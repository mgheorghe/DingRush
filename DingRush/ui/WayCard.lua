-- UI, the NOW card on a way (#1221): the link you are on, its place and leg count, and its hint on two lines.
local _, DR = ...
local UI = DR.UI
local format = string.format
local DOT, distPart, TYPE_COLOR, K = UI._.DOT, UI._.distPart, UI._.TYPE_COLOR, UI._.K

local HINT_COLOR = "ffe0cc90"
local ONE_LINE = 55 -- a hint over this many characters takes both lines

-- "600 yd SW" from you to a spot, "" when unknown
local function distance(Nav, map, x, y)
  local d, dx, dy = Nav.Vector(map, x, y)
  local text = distPart(Nav, d, dx, dy, map, x, y):gsub(DOT .. "~[^ ]+$", "")
  return (text:sub(1, #DOT) == DOT and text:sub(#DOT + 1) or text), d
end

-- text as two lines: at the first sentence's end, else (a long one) at the space nearest the middle
local function twoLines(text)
  local a, b = text:match("^(.-[%.!?])%s+(.+)$")
  if a then return a, b end
  if #text <= ONE_LINE then return text, nil end
  local best
  for i in text:gmatch("() ") do
    if not best or math.abs(i - #text / 2) < math.abs(best - #text / 2) then best = i end
  end
  if not best then return text, nil end
  return text:sub(1, best - 1), text:sub(best + 1)
end

-- The words of the card on link t.wayLink: title, where row, its shorter form, the two hint lines. A rune or portal you
-- are at says what it does in place of the distance.
local function words(Nav, t)
  local l = t.wayLink
  local title = (l.kind == "rune" and "Step on the " or "") .. l.title
  local leg = format("leg %d of %d", t.wayAt, t.wayN)
  local to = (t.wayAt == 1 and t.wayTo) and (" to " .. t.wayTo) or ""
  local dist, d = distance(Nav, t.map, t.x, t.y)
  local hint, place = l.hint, nil
  if l.to and hint and d and d <= K.NEAR_YD then
    local a, b = twoLines(hint)
    place, hint, to = a:gsub("%.$", ""), b, ""
  end
  if not place then place = dist .. ((l.kind == "inside" and dist ~= "") and ", deep in the cave" or "") end
  local lead = place ~= "" and (place .. DOT) or ""
  local one, two = twoLines(hint or (t.wayTo and ("On the way to " .. t.wayTo)) or "On the way")
  return title, lead .. leg .. to, lead .. leg, one, two
end
words = UI.PosDep(words)

-- the chain is behind you and you are at the target: "Haleh · 8 yd", else nil
local function arrived(Nav, s)
  local W = DR.Ways
  if not (W and s and s.map and W.byMap[s.map]) then return nil end
  local c = W.For(s)
  if not (c and not c.link and c.dir == "in" and c.target) then return nil end
  local d = Nav.Vector(s.map, s.x, s.y)
  if not (d and d <= K.NEAR_YD) then return nil end
  return c.target .. DOT .. UI.FmtDist(d)
end
arrived = UI.PosDep(arrived)

-- The hook of UI.BuildRows. The link's hint wins over the step's own (#1224); the card keeps four rows on every link.
function UI.WayRows(rows, Nav, s, errand)
  if rows.profCard or rows.dungeonCard then return end
  local t = Nav.arrow
  if not (type(t) == "table" and t.wayLink) then
    local there = not errand and arrived(Nav, s)
    if there then rows.where, rows.short.where, rows.whereHead = there, { there }, nil end
    return
  end
  local title, where, short, one, two = words(Nav, t)
  UI.ClearObjectiveRows(rows)
  rows.tips.title = rows.title ~= "" and { { title = rows.title } } or nil
  rows.title = "|cff" .. (TYPE_COLOR.RUN or "ffffff") .. "[" .. t.wayLink.verb .. "]|r " .. title
  rows.short.title, rows.risk, rows.titleQ = nil, "", nil
  rows.where, rows.short.where, rows.tips.where, rows.whereHead = where, { short }, nil, nil
  rows.what, rows.short.what, rows.tips.what = "", nil, nil
  local function gold(text) return text and ("|c" .. HINT_COLOR .. text .. "|r") or " " end
  local full = t.wayLink.hint and { { title = "The way" }, t.wayLink.hint } or nil
  if rows.hintKind == "timer" then -- a running quest timer keeps its row
    rows.why = gold(t.wayLink.hint or one)
  else
    rows.hint, rows.why = gold(one), gold(two)
    rows.short.hint, rows.tips.hint, rows.hintKind = { rows.hint }, full, "way"
  end
  rows.short.why, rows.tips.why = { rows.why }, full
end
