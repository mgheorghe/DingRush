-- Our quest brackets over Questie's database: with QuestieDB loaded, a bracket's row comes first and Questie's fills
-- what it lacks (owner, 21 Dec 2026). Questie's tables stay untouched; the globals point at a merged copy while a
-- bracket is in memory, and back at Questie's once none is (Data:Overlay, Data:Unoverlay).
local _, DR = ...
local Data = DR.Data
local pairs, next, type, rawget = pairs, next, type, rawget

local GLOBALS = { QuestDB = "quest", NpcDB = "npc", ObjectDB = "object", ItemDB = "item" }
-- Ours is the same points thinned to the bracket's cap: Questie's full list wins where it has one.
local THEIRS_FIRST = { spawns = true, waypoints = true }
local NUMBER_ZERO = 0

local function empty(v) return v == nil or (type(v) == "table" and next(v) == nil) end

-- our row of id in a loaded bracket, and the bracket
local function ours(e, id)
  for _, b in pairs(Data.brackets) do
    local row = b[e][id]
    if row then return row, b end
  end
end

local function raw(e, row, b, field)
  local i = b.idx[e][field]
  local v = i and row[i]
  if v ~= nil and b.packed[e] and b.packed[e][field] then return Data.UnpackSpawns(v) end
  return v
end

local function merged(e, Q)
  local M = setmetatable({ __over = true, base = Q }, { __index = Q })
  function M.Get(id, field)
    local row, b = ours(e, id)
    if not row then return Q.Get(id, field) end
    local v = raw(e, row, b, field)
    if THEIRS_FIRST[field] or empty(v) then
      local q = Q.Get(id, field)
      if not empty(q) then return q end
    end
    if v == nil then
      if b.num[e][field] then return NUMBER_ZERO end
      return Data.StandIn(e).Get(id, field) -- the stand-in's defaults ({} for a quest's givers and objectives)
    end
    return v
  end
  function M.GetAll(id, fields)
    local mine = ours(e, id)
    if not mine and type(Q.GetAll) == "function" then return Q.GetAll(id, fields) end
    if not (mine or M.Exists(id)) then return nil end
    fields = fields or {}
    local out = { n = #fields }
    for k = 1, out.n do out[k] = M.Get(id, fields[k]) end
    return out
  end
  function M.Exists(id)
    if ours(e, id) then return true end
    if type(Q.Exists) == "function" then return Q.Exists(id) end
    return Q.Get(id, "name") ~= nil
  end
  local cache, cacheMap, gen, base
  function M.GetAllIds(hashmap)
    local r = Q.GetAllIds and Q.GetAllIds(true)
    if not (cache and gen == Data.gen and base == r) then
      local seen, ids = {}, {}
      for id in pairs(type(r) == "table" and r or {}) do seen[id] = true; ids[#ids + 1] = id end
      for _, b in pairs(Data.brackets) do
        for id in pairs(b[e]) do
          if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
        end
      end
      table.sort(ids)
      cache, cacheMap, gen, base = ids, seen, Data.gen, r
    end
    if hashmap == true then return cacheMap end
    return cache
  end
  return M
end

Data.over = nil -- {global = Questie's table} while the merged copies are in
function Data.StandIn(e)
  for g, k in pairs(GLOBALS) do if k == e then return Data[g] end end
end

-- Point the globals at the merged copies; true when they are in.
function Data:Overlay()
  if not next(self.brackets) then return false end
  local saved, n = self.over or {}, 0
  for g, e in pairs(GLOBALS) do
    local Q = _G[g]
    if type(Q) == "table" and not rawget(Q, "__dingrush") and not rawget(Q, "__over") and type(Q.Get) == "function" then
      saved[g], n = Q, n + 1
      _G[g] = merged(e, Q)
    end
  end
  self.over = next(saved) and saved or nil
  if n > 0 then self.gen = self.gen + 1; self:Changed() end -- the indexes keyed on the data see the swap
  return self.over ~= nil
end

-- Questie's tables back in the globals.
function Data:Unoverlay()
  if not self.over then return end
  for g, Q in pairs(self.over) do
    if type(_G[g]) == "table" and rawget(_G[g], "__over") then _G[g] = Q end
  end
  self.over = nil
  self.gen = self.gen + 1
  self:Changed()
end

-- Questie's own table behind a global (the merged copy's base), or the global itself.
function Data.Base(name)
  local t = _G[name]
  return type(t) == "table" and rawget(t, "__over") and t.base or t
end

