-- Recorder, bag and bank contents: record bs (docs/RECORDS.md, tools/ingest.py RECORD_FIELDS), written only when changed.
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local K = Recorder.K
K.BAGS_EVERY = 300 -- s after a bag change before the bags are read (and the least between two bs)
K.BAGS_RETRY = 30  -- s to wait again in combat, or when the bags read empty

local lastBags, lastBank, pending = nil, nil, false
local WORN_BAGS, BANK_BAGS = { 0, 1, 2, 3, 4, 5 }, { -1, 6, 7, 8, 9, 10, 11 } -- 5 is the worn reagent bag (#968)

-- The inventory slot a worn or bank bag sits in: the client's own answer (31-34, the reagent bag 35 on 1.60), else the
-- older clients' 20-23.
function DR.BagInvSlot(bag)
  local f = (C_Container and C_Container.ContainerIDToInventoryID) or _G.ContainerIDToInventoryID
  if f then
    local ok, v = pcall(f, bag)
    if ok and tonumber(v) then return tonumber(v) end
  end
  return bag >= 1 and bag <= 4 and 19 + bag or nil
end

-- The slots of a container; 0 when it can't be read.
local function slotsOf(bag)
  local f = C_Container and C_Container.GetContainerNumSlots
  return f and DR.Num(f, bag) or 0
end

-- One list for the given container ids: "bag:slot:item:count;..." and the number of filled slots.
local function walk(bags)
  local get = C_Container and C_Container.GetContainerItemInfo
  local parts, n = {}, 0
  if not get then return parts, 0 end
  for _, bag in ipairs(bags) do
    for slot = 1, slotsOf(bag) do
      local ok, info = pcall(get, bag, slot)
      if ok and type(info) == "table" then
        local id, count = DR.Plain(info.itemID), DR.Plain(info.stackCount)
        if type(id) == "number" then
          n = n + 1
          parts[#parts + 1] = bag .. ":" .. slot .. ":" .. id .. ":" .. (type(count) == "number" and count or 1)
        end
      end
    end
  end
  return parts, n
end

-- The bag items themselves: "invslot:item:slots;..."; the backpack, which is no item, is "0:0:slots".
local function holders(bags)
  local out = {}
  for _, bag in ipairs(bags) do
    local islot = bag > 0 and DR.BagInvSlot(bag)
    local id = islot and GetInventoryItemID and DR.Plain(GetInventoryItemID("player", islot))
    if bag == 0 then islot, id = 0, 0 end
    if id then out[#out + 1] = islot .. ":" .. id .. ":" .. slotsOf(bag) end
  end
  return out
end

-- #968: the worn bags: {backpack = slots, bags = {{item, slots} x 4}, reagent = {item, slots} or nil}, item 0 for an
-- empty slot; nil while the bags can't be read (the backpack has no slots then).
function DR.WornBags()
  local pack = slotsOf(0)
  if pack <= 0 then return nil end
  local out = { backpack = pack, bags = {} }
  for bag = 1, 5 do
    local islot, n = DR.BagInvSlot(bag), slotsOf(bag)
    local id = islot and GetInventoryItemID and DR.Plain(GetInventoryItemID("player", islot)) or 0
    if bag <= 4 then out.bags[bag] = { id, n } elseif id > 0 then out.reagent = { id, n } end
  end
  return out
end

local function write(why, bags, which)
  local parts, n = walk(bags)
  if n == 0 and which == "bags" then return false end -- #87: bags read empty at logout; 0 items means unreadable
  local key = table.concat(parts, ";") .. "|" .. table.concat(holders(bags), ";")
  if key == (which == "bags" and lastBags or lastBank) then return false end
  if which == "bags" then lastBags = key else lastBank = key end
  Rec("bs", UnitLevel("player"), why, table.concat(parts, ";"), table.concat(holders(bags), ";"))
  return true
end

-- Writes bs (bags 0-5) when the contents differ from the last one written; false when unchanged or unreadable.
function DR:BagsSnapshot(why) return write(why, WORN_BAGS, "bags") end
-- Bank (bags -1, 6-11), read while the bank frame is open.
function DR:BankSnapshot() return write("bank", BANK_BAGS, "bank") end

local gen = 0 -- BagsReset drops a timer already queued
local function queue(why, wait)
  if pending then return end
  pending = true
  local g = gen
  C_Timer.After(wait or K.BAGS_EVERY, DR.Safe("bag snapshot", function()
    if g ~= gen then return end
    pending = false
    if DR.Plain(UnitAffectingCombat("player")) then return queue(why, K.BAGS_RETRY) end
    if not DR:BagsSnapshot(why) and not lastBags then queue(why, K.BAGS_RETRY) end -- not readable yet
  end))
end
DR.BagsQueue = queue

DR:On("PLAYER_LEVEL_UP", function() DR:BagsSnapshot("level") end)
DR:On("BAG_UPDATE_DELAYED", function() queue("bags") end)
DR:On("BANKFRAME_OPENED", DR.Safe("bank snapshot", function() DR:BankSnapshot() end))
function DR.BagsReset() lastBags, lastBank, pending, gen = nil, nil, false, gen + 1 end
