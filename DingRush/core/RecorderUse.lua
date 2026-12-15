-- Recorder, consumables used (record cu: docs/RECORDS.md, tools/ingest_records.py RECORD_FIELDS): a potion, elixir, scroll, bandage, food or drink.
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local tonumber = tonumber
local K = Recorder.K
K.USE_DEDUP = 1 -- s: the same item at the same count again inside this is one use

-- Consumable subclasses kept: potion, elixir, flask, scroll, food and drink, bandage.
local KEEP = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [7] = true }
local bySpell, dirty, built = {}, false, false
local sent, lastId, lastN, lastT = {}, nil, nil, -100

local function consumable(id)
  local info = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
  if type(info) ~= "function" then return false end
  local ok, _, _, _, _, _, class, sub = pcall(info, id)
  return ok and class == 0 and KEEP[sub] == true
end

-- Rebuild the spell-to-item map from the bags (a bag scan, so never mid-fight).
local function rebuild()
  local C = C_Container
  local spellOf = (C_Item and C_Item.GetItemSpell) or GetItemSpell
  if not (C and C.GetContainerNumSlots and C.GetContainerItemID and spellOf) then return end
  bySpell, dirty, built = {}, false, true
  for bag = 0, 4 do
    for slot = 1, C.GetContainerNumSlots(bag) or 0 do
      local id = C.GetContainerItemID(bag, slot)
      local sid
      if id then _, sid = spellOf(id) end
      if sid and not bySpell[sid] and consumable(id) then bySpell[sid] = id end
    end
  end
end

-- (#567: no login event is handled here, so the first cast before the map exists scans once per session.)
-- The bag item whose use spell is spellID, or nil; in combat only the map built before the fight is read.
local function itemFor(spellID)
  if (dirty or not built) and not (built and InCombatLockdown()) then rebuild() end
  return bySpell[spellID]
end

-- HP/mana percent of the player, "" when a value is secret or not a number (math on a secret throws).
local function pct(cur, max)
  local ok, v = pcall(function()
    local c, m = DR.Plain(cur()), DR.Plain(max())
    if type(c) ~= "number" or type(m) ~= "number" or m <= 0 then return "" end
    return math.floor(c / m * 100 + 0.5)
  end)
  return ok and v or ""
end

DR:On("UNIT_SPELLCAST_SENT", function(_, unit, _, _, spellID)
  unit, spellID = DR.Plain(unit), tonumber(DR.Plain(spellID))
  if unit ~= "player" or not spellID then return end
  local id = itemFor(spellID)
  sent[spellID] = id and { id = id, hp = pct(function() return UnitHealth("player") end, function() return UnitHealthMax("player") end),
    mp = pct(function() return UnitPower("player", 0) end, function() return UnitPowerMax("player", 0) end) } or nil
end)

DR:On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  unit, spellID = DR.Plain(unit), tonumber(DR.Plain(spellID))
  local s = spellID and sent[spellID]
  if unit ~= "player" or not s then return end
  sent[spellID] = nil
  local count = (C_Item and C_Item.GetItemCount or GetItemCount)(s.id) or 0
  local now = GetTime()
  if s.id == lastId and count == lastN and now - lastT < K.USE_DEDUP then return end
  lastId, lastN, lastT = s.id, count, now
  Rec("cu", s.id, count, InCombatLockdown() and 1 or 0, s.hp, s.mp)
end)

DR:On("BAG_UPDATE_DELAYED", function() dirty = true end)
DR:On("PLAYER_REGEN_ENABLED", function() if dirty then rebuild() end end)
