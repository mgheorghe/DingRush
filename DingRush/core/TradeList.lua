-- Trade list (#1022): the open trade-skill window's recipes, read once per list update into reused rows for the craft
-- scan (prof/Recipes.lua), Live's recipes (bags/Bags.lua) and the known recipes (data/RecorderRecipes.lua).
local _, DR = ...
local pcall, type, ipairs, pairs = pcall, type, ipairs, pairs
local TL = { gen = 0, learnGen = 0, rows = {}, ids = {}, n = 0, reads = { full = 0, rank = 0, quick = 0, rows = 0, static = 0 } }
DR.TradeList = TL

local ev, readAt, api = 1, 0, nil -- the update counter, the counter of the last read, the API table it read
local full = true -- a full read is due: a window shown, a data source changed, a recipe learned
local dirty, sig = {}, {} -- recipe ids cast since the last read; the list's signature
local EMPTY = {}

local function bump() ev = ev + 1 end
local function fullNext() full = true; ev = ev + 1 end

-- GetRecipeInfo's fields into row; true when one moved (row.info: the call gave a table)
local function readInfo(T, rid, row)
  TL.reads.rows = TL.reads.rows + 1
  local ok, ri = pcall(T.GetRecipeInfo, rid)
  local info = ok and type(ri) == "table"
  local r = info and ri or EMPTY
  local learned = info and ri.learned ~= false
  if row.info == info and row.name == r.name and row.learned == learned and row.rd == r.relativeDifficulty
    and row.df == r.difficulty and row.grey == r.maxTrivialLevel and row.ups == r.numSkillUps then
    return false, false
  end
  local learnMoved = row.info ~= info or row.learned ~= learned
  row.info, row.name, row.learned, row.rd, row.df = info, r.name, learned, r.relativeDifficulty, r.difficulty
  row.grey, row.ups = r.maxTrivialLevel, r.numSkillUps
  return true, learnMoved
end

-- the schematic (slots: item of the first reagent, quantity, required; the product) and the stations, in reused arrays
local function readStatic(T, rid, row)
  TL.reads.static = TL.reads.static + 1
  local okS, sch = pcall(function() return T.GetRecipeSchematic and T.GetRecipeSchematic(rid, false) end)
  row.sch = okS and type(sch) == "table"
  local si, sq, sr = row.si or {}, row.sq or {}, row.sr or {}
  row.si, row.sq, row.sr = si, sq, sr
  local n = 0
  local slots = row.sch and type(sch.reagentSlotSchematics) == "table" and sch.reagentSlotSchematics or EMPTY
  row.slots = row.sch and type(sch.reagentSlotSchematics) == "table"
  for _, rs in ipairs(slots) do
    if type(rs) == "table" then
      local r = type(rs.reagents) == "table" and rs.reagents[1]
      n = n + 1
      si[n], sq[n], sr[n] = r and r.itemID or false, rs.quantityRequired, rs.required
    end
  end
  for k = n + 1, #si do si[k], sq[k], sr[k] = nil, nil, nil end
  row.ns = n
  row.out, row.qmin = row.sch and sch.outputItemID or nil, row.sch and sch.quantityMin or nil
  row.req = false
  if T.GetRecipeRequirements then
    local okR, reqs = pcall(T.GetRecipeRequirements, rid)
    if okR and type(reqs) == "table" then
      local tools, k = row.tools or {}, 0
      for _, q in ipairs(reqs) do
        if type(q) == "table" and type(q.name) == "string" then k = k + 1; tools[k] = q.name end
      end
      for j = k + 1, #tools do tools[j] = nil end
      row.req, row.tools = true, tools
    end
  end
end

local function profSig(T)
  local b, c
  if T.GetBaseProfessionInfo then local ok, v = pcall(T.GetBaseProfessionInfo); b = ok and type(v) == "table" and v or nil end
  if T.GetChildProfessionInfo then local ok, v = pcall(T.GetChildProfessionInfo); c = ok and type(v) == "table" and v or nil end
  b, c = b or EMPTY, c or EMPTY
  return b.professionID, b.professionName, b.skillLevel, b.maxSkillLevel, c.professionID, c.skillLevel, c.maxSkillLevel
end

-- TradeList.Read() -> TL, or nil when the list can't be read. TL.ids (the list's order), TL.rows[id] (reused);
-- TL.gen moves when any row or the list moved, TL.learnGen when the learned set did; a row's ver is the gen it moved at.
function TL.Read()
  local T = C_TradeSkillUI
  if not (T and T.GetAllRecipeIDs and T.GetRecipeInfo) then return nil end
  if readAt == ev and api == T and not full then return TL end
  local okIDs, all = pcall(T.GetAllRecipeIDs)
  if not (okIDs and type(all) == "table") then return nil end
  local n = #all
  local p1, p2, p3, p4, p5, p6, p7 = profSig(T)
  local s = sig
  local same = not full and api == T and s.n == n and s.first == all[1] and s.last == all[n] and s.p1 == p1 and s.p2 == p2
    and s.p5 == p5
  local rank = same and (s.p3 ~= p3 or s.p4 ~= p4 or s.p6 ~= p6 or s.p7 ~= p7)
  s.n, s.first, s.last, s.p1, s.p2, s.p3, s.p4, s.p5, s.p6, s.p7 = n, all[1], all[n], p1, p2, p3, p4, p5, p6, p7
  readAt, api, full = ev, T, false
  local gen = TL.gen + 1
  local moved, learnMoved = false, false
  local rows, ids = TL.rows, TL.ids
  if same then
    -- after a craft: a rank changes every recipe's colour, otherwise only the cast recipes are read again
    TL.reads[rank and "rank" or "quick"] = TL.reads[rank and "rank" or "quick"] + 1
    for i = 1, n do
      local rid = all[i]
      local row = rows[rid]
      if row and (rank or dirty[rid]) then
        local m, l = readInfo(T, rid, row)
        if m then row.ver, moved = gen, true end
        learnMoved = learnMoved or l
      end
    end
  else
    TL.reads.full = TL.reads.full + 1
    local keep = {}
    for i = 1, n do
      local rid = all[i]
      local row = rows[rid]
      if not row then row = { id = rid }; rows[rid] = row end
      keep[rid] = true
      readInfo(T, rid, row)
      readStatic(T, rid, row)
      row.ver = gen
      ids[i] = rid
    end
    for k = n + 1, #ids do ids[k] = nil end
    for rid in pairs(rows) do if not keep[rid] then rows[rid] = nil end end
    moved, learnMoved = true, true
  end
  TL.n = n
  for rid in pairs(dirty) do dirty[rid] = nil end
  if moved then TL.gen = gen end
  if learnMoved then TL.learnGen = TL.learnGen + 1 end
  return TL
end

-- the next read reads everything (tests; a window that changed outside the events)
function TL.Reset() fullNext() end

for _, e in ipairs({ "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_UPDATE", "SKILL_LINES_CHANGED" }) do DR:On(e, bump) end
for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_DATA_SOURCE_CHANGED", "NEW_RECIPE_LEARNED" }) do
  DR:On(e, fullNext)
end
DR:On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if unit == "player" and spellID and TL.rows[spellID] then dirty[spellID] = true; ev = ev + 1 end
end)
