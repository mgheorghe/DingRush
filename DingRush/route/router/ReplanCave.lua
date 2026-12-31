-- Replan, part (#1428): two objectives in one cave. The kills between them count for the hunt only while it is open, so the
-- stage search (it.wayKills) charges them to the deeper one when it comes after the hunt: the deep one goes first.
local _, DR = ...
local NO_LIST = {}
local Replan, Nav = DR.Replan, DR.Nav
local max, min, sqrt = math.max, math.min, math.sqrt
local type, ipairs, tonumber = type, ipairs, tonumber

local Cave = {}
Replan.Cave = Cave
local K = {
  WAY_YD = 5, -- ESTIMATE: a spawn this close to the line between two spots is fought on the way (30 Dec: 7 kills inside, 8 counted)
  DEEPER_YD = 25, -- the deeper of two spots is at least this much farther from the mouth
  KILL_MIN = 1, -- a kill that counts for nothing costs at least this, however well its XP pays
}
Cave.K = K

-- the reviewed cave of an objective step and the yards from its nearest mouth, or nil
function Cave.Depth(s)
  if type(s) ~= "table" or s.type ~= "COMPLETE" or s.unplaced then return nil end
  local C = DR.Caves
  local key = C and C.PointCave(s)
  local c = key and C.Get(key, s.map)
  if not c then return nil end
  local best
  for _, e in ipairs(c.mouth) do
    local d = DR.Geo.Dist(c.map, e[1], e[2], s.map, s.x, s.y)
    if d and (not best or d < best) then best = d end
  end
  return best and key or nil, best, c
end

-- the cave's spawns within WAY_YD of the line a -> b (yards by the map's own size)
function Cave.OnWay(c, a, b)
  local D, m, n = DR.Geo.Dist, c.map, 0
  local ab = D(m, a.x, a.y, m, b.x, b.y) or 0
  for i = 1, #(c.pts or NO_LIST) - 1, 2 do
    local x, y = c.pts[i], c.pts[i + 1]
    local pa, pb = D(m, x, y, m, a.x, a.y), D(m, x, y, m, b.x, b.y)
    if pa and pb then
      local d = min(pa, pb)
      if ab > 0 then
        local u = (pa * pa - pb * pb + ab * ab) / (2 * ab) -- (how far along the line it stands)
        if u > 0 and u < ab then d = sqrt(max(0, pa * pa - u * u)) end
      end
      if d <= K.WAY_YD then n = n + 1 end
    end
  end
  return n
end

-- does one of the hunt's mobs live in cave key, and none of them is the other step's own?
local function hunted(key, s, other)
  local npcs, lives = DR.CaveData and DR.CaveData.npcs or NO_LIST, false
  for _, id in ipairs(s.mobs or NO_LIST) do
    if npcs[id] == key then lives = true end
    for _, o in ipairs(other.mobs or NO_LIST) do if o == id then return false end end
  end
  return lives
end

-- items: the stage search's; lam: the line's XP a second. Sets it.wayKills = { {hunt item, seconds}, ... } on each deeper one.
function Cave.Price(items, lam)
  local list
  for _, it in ipairs(items) do
    it.wayKills = nil
    if it.rank == 2 and it.q and it.pos then
      local key, d, c = Cave.Depth(it.s)
      if key then list = list or {}; list[#list + 1] = { it = it, key = key, d = d, c = c } end
    end
  end
  for _, a in ipairs(list or NO_LIST) do
    local s, kills = a.it.s, tonumber(a.it.s.kills) or 0
    for _, b in ipairs(kills > 0 and list or NO_LIST) do
      if b.key == a.key and b.it.q ~= a.it.q and b.d >= a.d + K.DEEPER_YD and hunted(a.key, s, b.it.s) then
        local n = min(kills, Cave.OnWay(a.c, s, b.it.s))
        local each = ((a.it.w or 0) - (tonumber(s.killXP) or 0) / max(1e-6, lam or 1)) / kills
        if n > 0 then
          local l = b.it.wayKills or {}
          b.it.wayKills = l
          l[#l + 1] = { a.it, n * max(K.KILL_MIN, each) }
        end
      end
    end
  end
end

-- the line's order: a deeper one before its hunt names it on its card (s.more)
function Cave.Name(seq)
  for k, it in ipairs(seq) do
    for _, e in ipairs(it.wayKills or NO_LIST) do
      for m = k + 1, #seq do
        if seq[m] == e[1] then it.s.more = "kills on the way count for " .. (e[1].s.name or Nav.QuestName(e[1].q)) end
      end
    end
  end
end

-- NOW is an objective deeper in the cave than quest q's: q's kills on the way there don't take NOW from it
function Cave.Holds(nav, cur, q)
  if not (cur and cur.q and cur.q ~= q and nav.InLog(cur.q)) or nav.ObjectivesDone(cur.q) then return false end
  local key, d = Cave.Depth(cur)
  if not key then return false end
  for _, s in ipairs(nav.steps or NO_LIST) do
    if s.q == q then
      local k2, d2 = Cave.Depth(s)
      if k2 == key and d >= d2 + K.DEEPER_YD then return true end
    end
  end
  return false
end
