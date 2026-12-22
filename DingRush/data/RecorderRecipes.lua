-- Recorder, known recipes: the recipes of a profession when its window is open (record rk: docs/RECORDS.md, tools/ingest.py).
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local tonumber, pcall = tonumber, pcall
local K = Recorder.K
K.RECIPES_DEBOUNCE = 2 -- s after the last list update before the list is read

local open, pending = false, false
local mem = {} -- profession -> { rank, ids = set, key } of the last rk, when DingRushLog is missing

local function store()
  if type(DingRushLog) ~= "table" then return mem end
  DingRushLog.rk = DingRushLog.rk or {}
  return DingRushLog.rk
end

local function linkID(link)
  if type(link) ~= "string" then return nil end
  return tonumber(link:match("enchant:(%d+)") or link:match("spell:(%d+)") or link:match("item:(%d+)"))
end

-- Known recipe ids of the open window; headers are skipped, the window's filters and headers are not touched.
local function readTrade()
  local ids, T = {}, C_TradeSkillUI
  if T and T.GetAllRecipeIDs and T.GetRecipeInfo then
    local L = DR.TradeList.Read()
    if not L then return ids end
    for i = 1, L.n do
      local rid = L.ids[i]
      local row = L.rows[rid]
      if row.info and row.learned then ids[tonumber(rid)] = true end
    end
  elseif GetNumTradeSkills and GetTradeSkillInfo then
    for i = 1, tonumber(GetNumTradeSkills()) or 0 do
      local name, kind = GetTradeSkillInfo(i)
      if name and kind ~= "header" and kind ~= "subheader" then
        local id = GetTradeSkillRecipeLink and linkID(GetTradeSkillRecipeLink(i))
        if id then ids[id] = true end
      end
    end
  end
  return ids
end

local function readCraft()
  local ids = {}
  for i = 1, tonumber(GetNumCrafts and GetNumCrafts()) or 0 do
    local name, _, kind = GetCraftInfo(i)
    if name and kind ~= "header" then
      local id = GetCraftItemLink and linkID(GetCraftItemLink(i))
      if id then ids[id] = true end
    end
  end
  return ids
end

local function profName()
  local T = C_TradeSkillUI
  if T and T.GetBaseProfessionInfo then
    local ok, info = pcall(T.GetBaseProfessionInfo)
    if ok and type(info) == "table" and type(DR.Plain(info.professionName)) == "string" and info.professionName ~= "" then
      return DR.Plain(info.professionName), tonumber(DR.Plain(info.skillLevel))
    end
  end
  if GetTradeSkillLine then
    local ok, name, rank = pcall(GetTradeSkillLine)
    if ok and type(name) == "string" and name ~= "" and name ~= "UNKNOWN" then return name, tonumber(rank) end
  end
  if GetCraftDisplaySkillLine then
    local ok, name, rank = pcall(GetCraftDisplaySkillLine)
    if ok and type(name) == "string" and name ~= "" then return name, tonumber(rank) end
  end
end

-- Writes rk when this profession's list differs from its last rk. Recipes already seen stay in the list (a filter or a
-- collapsed header hides rows; a recipe is never forgotten), so only growth writes.
local function snapshot(ids, name, rank)
  if not name or next(ids) == nil then return false end
  local s = store()
  local was = s[name]
  local seen = {}
  for id in pairs(was and was.ids or {}) do seen[tonumber(id)] = true end
  local grew = not was
  for id in pairs(ids) do
    if not seen[id] then seen[id], grew = true, true end
  end
  if not grew then return false end
  local list = {}
  for id in pairs(seen) do list[#list + 1] = id end
  table.sort(list)
  local out = {}
  for i, id in ipairs(list) do out[i] = tostring(id) end
  s[name] = { ids = seen, rank = rank }
  Rec("rk", name, rank or "", #list, table.concat(out, ";"))
  return true
end

-- #1022: a trade list whose learned set did not move since the last snapshot of this profession is not read again
local skip = {}
function DR:RecipesSnapshot()
  if not open then return false end
  local name, rank = profName()
  local T = open ~= "craft" and C_TradeSkillUI
  local L = T and T.GetAllRecipeIDs and T.GetRecipeInfo and DR.TradeList.Read()
  if L and name and skip.name == name and skip.gen == L.learnGen and skip.rec == store()[name] then return false end
  local ids = open == "craft" and readCraft() or readTrade()
  local wrote = snapshot(ids, name, rank)
  if L then skip.name, skip.gen, skip.rec = name, L.learnGen, store()[name] end
  return wrote
end

local function later(kind)
  open = kind
  if pending then return end
  pending = true
  C_Timer.After(K.RECIPES_DEBOUNCE, DR.Safe("known recipes", function()
    pending = false
    DR:RecipesSnapshot()
  end))
end

function DR.RecipesReset() open, pending = false, false; mem = {}; skip = {} end
DR:On("TRADE_SKILL_SHOW", function() later("trade") end)
DR:On("TRADE_SKILL_LIST_UPDATE", function() if open == "trade" then later("trade") end end)
DR:On("TRADE_SKILL_CLOSE", function() if open == "trade" then open = false end end)
DR:On("CRAFT_SHOW", function() later("craft") end)
DR:On("CRAFT_UPDATE", function() if open == "craft" then later("craft") end end)
DR:On("CRAFT_CLOSE", function() if open == "craft" then open = false end end)
