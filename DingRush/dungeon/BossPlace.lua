-- The boss a quest or a spot is near, one distance rule (#43, #1168; moved out of Inside.lua, #1181): D.QuestRank (the
-- dungeon tile's kill order), D.PlaceOf and D.QuestPlace (the route's place line inside: "Near <boss>, before <boss>").
local _, DR = ...
local D = DR.Dungeon
local tonumber, type, ipairs, pairs, pcall = tonumber, type, ipairs, pairs, pcall

-- D.QuestRank(e, q) -> rank, boss: the last boss that lists q or owns its objective mobs; else just before the boss
-- nearest its spawns (i - 0.5); nil unknown.
local function has(list, q)
  for _, x in ipairs(type(list) == "table" and list or {}) do if tonumber(x) == q then return true end end
  return false
end
local function spawnsIn(id, area)
  local db = _G.NpcDB
  if not (id and area and type(db) == "table" and type(db.Get) == "function") then return nil end
  local ok, sp = pcall(db.Get, id, "spawns")
  local t = ok and type(sp) == "table" and sp[area] or nil
  return type(t) == "table" and #t > 0 and t or nil
end
-- q's objective mobs (DR.Live:QuestSources): {[npc] = true}, any
local function questNpcs(q)
  local npcs, any = {}, false
  local Lv = DR.Live
  if Lv and Lv.QuestSources then
    local ok, list = pcall(Lv.QuestSources, Lv, q)
    for _, o in ipairs(ok and type(list) == "table" and list or {}) do
      for _, id in ipairs(type(o.npcs) == "table" and o.npcs or {}) do
        id = tonumber(id)
        if id then npcs[id], any = true, true end
      end
    end
  end
  return npcs, any
end
-- The one distance rule (#43, #1181): the boss whose spawns (at[i]) lie nearest any of the points pts:
-- its index, and each boss's least squared distance ({[i] = d}).
local function nearest(pts, at)
  local best, bi, dist = nil, nil, {}
  for _, p in ipairs(pts) do
    for i, list in ipairs(at) do
      for _, bp in ipairs(list) do
        local px, py, bx, by = tonumber(p[1]), tonumber(p[2]), tonumber(bp[1]), tonumber(bp[2])
        if px and py and bx and by then
          local d = (px - bx) ^ 2 + (py - by) ^ 2
          if not dist[i] or d < dist[i] then dist[i] = d end
          if not best or d < best then best, bi = d, i end
        end
      end
    end
  end
  return bi, dist
end
local function rankOf(e, q, bosses)
  local npcs, any = questNpcs(q)
  local rank, boss
  for i, b in ipairs(bosses) do
    if has(b.quests, q) or (b.npc and npcs[tonumber(b.npc)]) then rank, boss = i, b end
  end
  if rank then return rank, boss end
  local area = tonumber(e.area)
  if not (any and area) then return nil end
  local at = {} -- #1168: each boss's spawns read once (a read copies the npc's spawns), not once per spawn of each mob
  for i, b in ipairs(bosses) do at[i] = spawnsIn(tonumber(b.npc), area) or {} end
  local pts = {}
  for id in pairs(npcs) do
    for _, p in ipairs(spawnsIn(id, area) or {}) do pts[#pts + 1] = p end
  end
  local bi = nearest(pts, at)
  if bi then return bi - 0.5, nil end
  return nil
end
-- #1168: a quest's rank reads only the data: kept per dungeon entry until a database or the dungeon data is swapped
local ranks, ranksOf = setmetatable({}, { __mode = "k" }), nil
local function memo(e)
  local NDB, QDB, DD, ODB, SP = _G.NpcDB, DR.Data.Quests(), D.Data(), _G.ObjectDB, DR.DungeonSpawns
  local m = ranksOf
  if not (m and m[1] == NDB and m[2] == QDB and m[3] == DD and m[4] == DR.Live and m[5] == ODB and m[6] == SP) then
    ranks, ranksOf = setmetatable({}, { __mode = "k" }), { NDB, QDB, DD, DR.Live, ODB, SP }
  end
  local t = ranks[e]
  if not t then t = {}; ranks[e] = t end
  return t
end
function D.QuestRank(e, q)
  q = tonumber(q)
  local bosses = type(e) == "table" and type(e.bosses) == "table" and e.bosses or {}
  if not q or #bosses == 0 then return nil end
  local t = memo(e)
  local r = t[q]
  if not r then r = { rankOf(e, q, bosses) }; t[q] = r end
  return r[1], r[2]
end
function D.ResetQuestRanks() ranksOf = nil end -- tests: after a QuestDB or NpcDB fixture changes in place

-- The spawns of creature (kind 1) or object (kind 2) id in dungeon e as points: the server data's yards
-- (DR.DungeonSpawns, only once its module is loaded: never loaded for this) when src is "yd", else QuestieDB's.
local function placePts(e, kind, id, src)
  id = tonumber(id)
  if not id then return {} end
  local out = {}
  if src == "yd" then
    local t = DR.DungeonSpawns[tonumber(e.instance)][id]
    for i = 1, type(t) == "table" and #t - 1 or 0, 2 do out[#out + 1] = { t[i], t[i + 1] } end
    return out
  end
  local db = kind == 2 and _G.ObjectDB or _G.NpcDB
  if not (type(db) == "table" and type(db.Get) == "function") then return out end
  local ok, sp = pcall(db.Get, id, "spawns")
  local t = ok and type(sp) == "table" and sp[tonumber(e.area)] or nil
  for _, p in ipairs(type(t) == "table" and t or {}) do
    if tonumber(p[1]) and tonumber(p[2]) and p[1] >= 0 and p[2] >= 0 then out[#out + 1] = p end -- -1, -1: no spot
  end
  return out
end
local function eligible(b) return type(b) == "table" and not b.rare and not b.trash end

-- -> { near = boss, before = boss?, after = boss? } or false: the nearest boss; then the run's neighbour of it the
-- spot is closer to (after the one before it, before the one after it).
local function placeOf(e, kind, ids, bosses)
  local SP = DR.DungeonSpawns
  local yd = type(SP) == "table" and type(SP[tonumber(e.instance)]) == "table"
  for _, s in ipairs(yd and { "yd", "db" } or { "db" }) do
    local pts = {}
    for _, id in ipairs(ids) do for _, p in ipairs(placePts(e, kind, id, s)) do pts[#pts + 1] = p end end
    if pts[1] then
      local at = {}
      for i, b in ipairs(bosses) do at[i] = eligible(b) and placePts(e, 1, b.npc, s) or {} end
      local bi, dist = nearest(pts, at)
      if bi then
        local r = { near = bosses[bi] }
        local pi, ni = bi - 1, bi + 1
        while pi >= 1 and not dist[pi] do pi = pi - 1 end
        while ni <= #bosses and not dist[ni] do ni = ni + 1 end
        local dp, dn = dist[pi], dist[ni]
        if dp and (not dn or dp <= dn) then r.after = bosses[pi] elseif dn then r.before = bosses[ni] end
        return r
      end
    end
  end
  return false
end

-- Where creatures (kind 1) or objects (kind 2) ids stand in dungeon e: { near, before?, after? } bosses, or nil (no
-- placed boss, no spawn). Worked out once per entry and ids (D.QuestRank's memo).
function D.PlaceOf(e, kind, ids)
  local bosses = type(e) == "table" and type(e.bosses) == "table" and e.bosses or {}
  if #bosses == 0 or type(ids) ~= "table" or not ids[1] then return nil end
  local t = memo(e)
  local key = (kind == 2 and "o" or "n") .. table.concat(ids, ",")
  local r = t[key]
  if r == nil then r = placeOf(e, kind, ids, bosses); t[key] = r end
  return r or nil
end

-- Where quest q's work stands in dungeon e: { at = boss } for a boss of the quest, else PlaceOf its mobs.
function D.QuestPlace(e, q)
  local _, boss = D.QuestRank(e, q)
  if boss then return { at = boss } end
  local ids = {}
  for id in pairs((questNpcs(tonumber(q)))) do ids[#ids + 1] = id end
  table.sort(ids)
  return D.PlaceOf(e, 1, ids)
end
