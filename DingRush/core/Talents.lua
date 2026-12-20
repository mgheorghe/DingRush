-- Talents, the shared reader (#490): the talent trees of a spec group, by position, for the recorder and the gear advice.
local _, DR = ...
local T = {}
DR.Talents = T

local function plain(v) return DR.Plain(v) end
-- fn(...)'s first result; nil for no function, an error or a secret
local function call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if ok then return plain(v) end
end

-- Old API: a tree's name and the points spent in it (WotLK passes the group last; the fallback reads the old return order).
function T.Tab(tab, group)
  if type(GetTalentTabInfo) ~= "function" then return nil end
  local ok, a, b, c, d, e = pcall(GetTalentTabInfo, tab, false, false, group)
  if not ok then return nil end
  a, b = plain(a), plain(b)
  if type(a) == "string" then return a, tonumber(c) or 0 end
  if type(b) == "string" then return b, tonumber(e) or 0 end
end

-- Every talent with points in a group: { { tab, name, tier, col, rank }, ... } in tab and talent order (the trait API's
-- have a spell in place of the name; empty also when the group can't be read: T.Build tells the two apart).
function T.Read(group)
  if T.Traits() then return T.Build(group) or {} end
  local out = {}
  if type(GetTalentInfo) ~= "function" then return out end
  local tabs = tonumber(type(GetNumTalentTabs) == "function" and GetNumTalentTabs()) or 3
  for tab = 1, math.min(tabs, 4) do
    local n = 0
    if type(GetNumTalents) == "function" then
      local ok, v = pcall(GetNumTalents, tab, false, false)
      n = ok and tonumber(v) or 0
    end
    for i = 1, n do
      -- WotLK passes the group last; a client that takes the group as the third argument is the fallback.
      local ok, name, _, tier, col, rank = pcall(GetTalentInfo, tab, i, false, false, group)
      if not (ok and type(plain(name)) == "string") then
        ok, name, _, tier, col, rank = pcall(GetTalentInfo, tab, i, group)
      end
      name, rank = plain(name), tonumber(rank) or 0
      if ok and type(name) == "string" and rank > 0 then
        out[#out + 1] = { tab = tab, name = name, tier = tonumber(tier) or 0, col = tonumber(col) or 0, rank = rank }
      end
    end
  end
  return out
end

-- The talent group in use (1/2), and how many the character has (2: dual spec).
function T.Group()
  local SI = C_SpecializationInfo
  local g = tonumber(call(GetActiveTalentGroup)) or tonumber(call(GetActiveSpecGroup))
    or tonumber(call(SI and SI.GetActiveSpecGroup))
  return g == 2 and 2 or 1
end
function T.Groups()
  local n = tonumber(call(GetNumTalentGroups)) or tonumber(call(GetNumSpecGroups)) or 1
  -- the count functions can be missing on 1.60: a second group whose own build reads counts too
  return (n >= 2 or T.Group() == 2 or T.Build(2)) and 2 or 1
end

-- #967: the Forever client keeps the trees as one trait config per spec group: a display group per tree, in tree order,
-- its nodes on a T.SQUARE grid. Tree names by that order (data/gear/talents.json): the client's own are localized.
T.SQUARE = 600
T.EMPTY_SEC = 5 -- a read with no points is kept this long only: at login the ranks can come after the config
T.TREES = DR.Names.TREES

function T.Traits()
  local CT, TR = C_ClassTalents, C_Traits
  return CT and CT.GetActiveConfigID and TR and TR.GetConfigInfo and TR.GetGroupDisplayInfoByTreeID and true or false
end

-- The group's trait config. The other group's is the one the talent window's second tab shows; nil when there is none.
local function configOf(group)
  local SI = C_SpecializationInfo
  local get = SI and SI.GetCombatConfigIDForSpecGroup
  local id = call(get, group)
  if group == T.Group() then
    local now = call(C_ClassTalents.GetActiveConfigID)
    if id and now == call(get, 3 - group) then return id end -- mid-switch: still the old group's
    return now or id
  end
  if id and id ~= call(get, T.Group()) then return id end
end

-- The spell of a node's talent: the spell's name is the talent's, for all but one definition of the client.
local function spellOf(TR, id, n)
  local e = n.entryIDs and n.entryIDs[1] and TR.GetEntryInfo and TR.GetEntryInfo(id, n.entryIDs[1])
  local d = e and e.definitionID and TR.GetDefinitionInfo and TR.GetDefinitionInfo(e.definitionID)
  return d and plain(d.spellID) or nil
end

local function walk(id)
  local TR = C_Traits
  local config = TR.GetConfigInfo(id)
  local tree = config and config.treeIDs and config.treeIDs[1]
  if not tree then return nil end
  local tabs, nodes, left, top = {}, {}, {}, nil
  for i, g in ipairs(TR.GetGroupDisplayInfoByTreeID(tree) or {}) do tabs[g.groupID] = i end
  for _, nodeID in ipairs(TR.GetTreeNodes(tree) or {}) do
    local n, tab = TR.GetNodeInfo(id, nodeID), nil
    for _, g in ipairs(n and n.groupIDs or {}) do tab = tab or tabs[g] end
    if tab and n.posX and n.posY then
      local rank = tonumber(plain(n.activeRank))
      if not rank then return nil end -- a secret rank is unknown, not 0
      nodes[#nodes + 1] = { tab = tab, x = n.posX, y = n.posY, rank = rank, spell = rank > 0 and spellOf(TR, id, n) or nil }
      left[tab], top = math.min(left[tab] or n.posX, n.posX), math.min(top or n.posY, n.posY)
    end
  end
  if #nodes == 0 then return nil end
  local list = {}
  for _, n in ipairs(nodes) do
    if n.rank > 0 then
      list[#list + 1] = { tab = n.tab, tier = math.floor((n.y - top) / T.SQUARE + 1.5),
        col = math.floor((n.x - left[n.tab]) / T.SQUARE + 1.5), rank = n.rank, spell = n.spell }
    end
  end
  table.sort(list, function(a, b)
    if a.tab ~= b.tab then return a.tab < b.tab end
    if a.tier ~= b.tier then return a.tier < b.tier end
    return a.col < b.col
  end)
  return list
end

local cache = {} -- group -> { id = config, list, till = an empty list's end }; a talent event clears it
-- A group's talents through the trait API, { { tab, tier, col, rank, spell }, ... }: {} for no points spent, nil when the
-- group can't be read. The group not in use with no points reads as unknown: its ranks may just not be loaded.
function T.Build(group)
  if not T.Traits() then return nil end
  group = group or T.Group()
  local id = configOf(group)
  if not id then return nil end
  local c, now = cache[group], GetTime and GetTime() or 0
  if not (c and c.id == id and (not c.till or now < c.till)) then
    local ok, list = pcall(walk, id)
    if not (ok and list) then return nil end
    c = { id = id, list = list, till = #list == 0 and now + T.EMPTY_SEC or nil }
    cache[group] = c
  end
  if #c.list == 0 and group ~= T.Group() then return nil end
  return c.list
end

-- The group in use and its list, or nil without a trait config (the recorder).
function T.Active()
  local group = T.Group()
  local list = T.Build(group)
  if list then return group, list end
end

-- The tree with the most points in a group and those points ("Retribution", 31); nil, 0 with none spent; nil, nil when
-- the group can't be read.
function T.Tree(group)
  group = group or T.Group()
  local best, pts
  if T.Traits() then
    local list = T.Build(group)
    if not list then return nil end
    local _, class = UnitClass("player")
    local names, per = T.TREES[plain(class) or ""] or {}, {}
    pts = 0
    for _, t in ipairs(list) do per[t.tab] = (per[t.tab] or 0) + t.rank end
    for tab = 1, #names do
      if (per[tab] or 0) > pts then best, pts = names[tab], per[tab] end
    end
    return best, pts
  end
  for tab = 1, math.min(tonumber(call(GetNumTalentTabs)) or 3, 4) do
    local name, p = T.Tab(tab, group)
    if name then
      pts = pts or 0
      if p > pts then best, pts = name, p end
    end
  end
  return best, pts
end

-- name -> rank, for the gear advice. A trait talent goes by its spell's name, as the client tells it.
function T.Ranks(group)
  local out = {}
  for _, t in ipairs(T.Read(group)) do
    local name = t.name or (t.spell and call(C_Spell and C_Spell.GetSpellName or GetSpellInfo, t.spell))
    if name then out[name] = t.rank end
  end
  return out
end

-- Loaded before every module that caches talents, so the cache is empty when they read again. The client's trait events
-- reach them as PLAYER_TALENT_UPDATE, when the build in use really changed (other trait systems fire them too).
local function clear() cache = {} end
T.Clear = clear
for _, ev in ipairs({ "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED" }) do DR:On(ev, clear) end
local seen
function T.OnTraits()
  clear()
  local group, list = T.Active()
  if not group then return end
  local parts = { group }
  for _, t in ipairs(list) do parts[#parts + 1] = t.tab .. ":" .. t.tier .. ":" .. t.col .. ":" .. t.rank end
  local sig = table.concat(parts, ";")
  if sig == seen then return end
  seen = sig
  DR.Emit("PLAYER_TALENT_UPDATE")
end
if T.Traits() then
  for _, ev in ipairs({ "TRAIT_CONFIG_UPDATED", "ACTIVE_COMBAT_CONFIG_CHANGED" }) do DR:On(ev, T.OnTraits) end
end
