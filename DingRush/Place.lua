-- Places of quest objectives (#115) when Questie's or the data plugin's spawns say nothing: ATT's objective coordinates
-- (DingRush_Data/Objectives.lua, --with-att), the hand places below and the places learned where a quest item's use
-- advanced an objective (#740). An unknown place is never priced as "here" (the Router's "place" hold, the UI's whereText).
local ADDON, DR = ...
local Place = {}
DR.Place = Place
local K = { LEARN_SEC = 5, MERGE_YD = 25, MAX_PTS = 4 }
Place.K = K

-- #740: use places no data source has, checked in the game: {quest = {[objective idx] = {{map, x, y}, ...}}}
Place.HAND = {
  [96084] = { [1] = { { 2548, 62.0, 56.2 } } }, -- Something's in the Water: the water-sample beam, Riverglades
}

local function learned()
  local d = DingRushDB
  if type(d) ~= "table" then return nil end
  if type(d.usePlaces) ~= "table" then d.usePlaces = {} end
  return d.usePlaces
end

-- The objective entry of quest q ({item, o = {[idx] = {k, t, at}}}): the overlay's with the hand and learned points added.
local merged = {}
function Place.Entry(q)
  local D = DR.Data
  local e = D and D.Objectives and D.Objectives(q)
  if type(e) ~= "table" then e = nil end
  local L = learned()
  local h, l = Place.HAND[q], L and L[q]
  if not h and not l then return e end
  local c = merged[q]
  if c and c.e == e then return c.m end
  local m = { item = e and e.item, o = {} }
  local function add(src)
    for idx, o in pairs(type(src) == "table" and src or {}) do
      local pts = type(o) == "table" and (o.at or o) or nil
      local t = m.o[idx]
      if not t then t = { k = type(o) == "table" and o.k or nil, t = type(o) == "table" and o.t or nil, at = {} }; m.o[idx] = t end
      for _, p in ipairs(type(pts) == "table" and pts or {}) do
        if type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) and tonumber(p[3]) then t.at[#t.at + 1] = { p[1], p[2], p[3] } end
      end
    end
  end
  add(e and e.o)
  add(h)
  add(l)
  merged[q] = { e = e, m = m }
  return m
end

-- Keep where quest q's objective idx advanced: points within MERGE_YD are one (its count grows), at most MAX_PTS.
function Place.Learn(q, idx, map, x, y)
  local L = learned()
  q, idx, x, y = tonumber(q), tonumber(idx), tonumber(x), tonumber(y)
  if not (L and q and idx and map and x and y) then return false end
  local e = L[q]
  if type(e) ~= "table" then e = {}; L[q] = e end
  local list = e[idx]
  if type(list) ~= "table" then list = {}; e[idx] = list end
  local PD = DR.Nav and DR.Nav.PointDistance
  local here = { map = map, x = x, y = y }
  for _, p in ipairs(list) do
    local d = p[1] == map and PD and PD({ map = p[1], x = p[2], y = p[3] }, here)
    if d and d <= K.MERGE_YD then p[4] = (tonumber(p[4]) or 1) + 1 return true end
  end
  if #list >= K.MAX_PTS then return false end
  list[#list + 1] = { map, math.floor(x * 100 + 0.5) / 100, math.floor(y * 100 + 0.5) / 100, 1 }
  merged[q] = nil
  return true
end

-- The last quest item used (the buttons) and the last spell you cast: an objective's advance right after is learned.
local used = { item = nil, at = -1e9, spell = nil, sAt = -1e9 }
function Place.Used(item) used.item, used.at = tonumber(item), GetTime() end
DR:On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if DR.Plain(unit) ~= "player" then return end
  used.spell, used.sAt = DR.Plain(spellID), GetTime()
end)

-- From the quest log scan: objective idx of quest q advanced at (map, x, y). -> true when the place was learned
function Place.Progress(q, idx, map, x, y)
  local now = GetTime()
  local byItem, bySpell = now - used.at <= K.LEARN_SEC, used.spell and now - used.sAt <= K.LEARN_SEC
  if not (byItem or bySpell) or not (map and x and y) then return false end
  local A = DR.Actions
  local spellOf = (C_Item and C_Item.GetItemSpell) or GetItemSpell
  for _, id in ipairs(A and A.SourceItems and A.SourceItems(q) or {}) do
    local hit = byItem and used.item == id
    if not hit and bySpell and spellOf then
      local ok, _, sid = pcall(spellOf, id)
      hit = ok and sid ~= nil and sid == used.spell
    end
    if hit then return Place.Learn(q, idx, map, x, y) end
  end
  return false
end

-- {{map, x, y, idx}, ...} of quest q's objective coordinates (all objectives), or nil.
function Place.Points(q)
  local e = Place.Entry(q)
  if type(e) ~= "table" or type(e.o) ~= "table" then return nil end
  local out = {}
  for idx, o in pairs(e.o) do
    for _, p in ipairs(type(o.at) == "table" and o.at or {}) do
      if type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) and tonumber(p[3]) then
        out[#out + 1] = { map = p[1], x = p[2], y = p[3], idx = idx }
      end
    end
  end
  return #out > 0 and out or nil
end

-- The overlay's point nearest to ref ({map, x, y}); {map, x, y, att = true, idx} and the yards, or nil.
function Place.Nearest(q, ref)
  local pts = Place.Points(q)
  if not pts then return nil end
  local PD = DR.Nav and DR.Nav.PointDistance
  local best, bestD
  for _, p in ipairs(pts) do
    local d = (PD and ref and PD(ref, p)) or 1e9
    if not bestD or d < bestD then best, bestD = p, d end
  end
  if not best then return nil end
  return { map = best.map, x = best.x, y = best.y, att = true, idx = best.idx }, bestD
end

-- A route step's place when it has none (an Atlas COMPLETE of a quest the plan knows no spawn for): the overlay's
-- nearest point to the player, as a copy of {map, x, y, placeKind = "exact"}; nil otherwise. Nav:StepPoint may call
-- it for any step; it never writes the step.
function Place.ForStep(s)
  if type(s) ~= "table" or not s.q or s.type ~= "COMPLETE" or (DR.U and DR.U.hasPos(s)) then return nil end
  local map, x, y = DR.Pos()
  local p = Place.Nearest(s.q, map and { map = map, x = x, y = y } or nil)
  if not p then return nil end
  p.placeKind = "exact"
  return p
end
