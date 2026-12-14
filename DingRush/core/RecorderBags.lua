-- Recorder, bag and bank contents: record bs (docs/RECORDS.md, tools/ingest.py RECORD_FIELDS), written only when changed.
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local K = Recorder.K
K.BAGS_EVERY = 300 -- s after a bag change before the bags are read (and the least between two bs)
K.BAGS_RETRY = 30  -- s to wait again in combat, or when the bags read empty

local lastBags, lastBank, pending = nil, nil, false
local BANK_BAGS = { -1, 5, 6, 7, 8, 9, 10, 11 }

-- One list for the given container ids: "bag:slot:item:count;..." and the number of filled slots.
local function walk(bags)
  local slots = C_Container and C_Container.GetContainerNumSlots
  local get = C_Container and C_Container.GetContainerItemInfo
  local parts, n = {}, 0
  if not (slots and get) then return parts, 0 end
  for _, bag in ipairs(bags) do
    for slot = 1, (DR.Num(slots, bag) or 0) do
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

-- The bag items themselves: "invslot:item:slots;..." (bags 1-4 are worn in slots 20-23; the bank's by their id).
local function holders(bags)
  local out = {}
  local inv = C_Container and C_Container.ContainerIDToInventoryID
  for _, bag in ipairs(bags) do
    if bag > 0 then
      local islot = bag <= 4 and bag + 19 or (inv and DR.Num(inv, bag))
      local id = islot and GetInventoryItemID and GetInventoryItemID("player", islot)
      if id then out[#out + 1] = islot .. ":" .. id .. ":" .. (DR.Num(C_Container.GetContainerNumSlots, bag) or 0) end
    end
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

-- Writes bs (bags 0-4) when the contents differ from the last one written; false when unchanged or unreadable.
function DR:BagsSnapshot(why) return write(why, { 0, 1, 2, 3, 4 }, "bags") end
-- Bank (bags -1, 5-11), read while the bank frame is open.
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
