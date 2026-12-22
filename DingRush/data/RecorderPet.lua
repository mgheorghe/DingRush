-- Recorder, pet: a hunter's or warlock's pet state (record pt: docs/RECORDS.md, tools/ingest_records.py). Never its name.
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local K = Recorder.K
K.PET_DEBOUNCE = 2 -- s after a pet event before the pet is read (a summon fires several)

local last, pending = nil, false

local function call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c = pcall(fn, ...)
  if ok then return a, b, c end
end

-- Creature family ID from its name (the name is the species, "Wolf", not the player's name for the pet).
local function familyId(name)
  if not name or not (C_CreatureInfo and C_CreatureInfo.GetCreatureFamilyInfo) then return name or "" end
  for id = 1, 60 do
    local info = call(C_CreatureInfo.GetCreatureFamilyInfo, id)
    if type(info) == "table" and info.name == name then return id end
  end
  return name
end

local function read(class)
  local out = call(UnitExists, "pet") and 1 or 0
  if out == 0 then return { 0, "", "", "", "", "", "" } end
  local fam = call(UnitCreatureFamily, "pet")
  local happy = call(GetPetHappiness)
  local loyal = call(UnitLoyalty, "pet") or call(GetPetLoyalty)
  if class == "WARLOCK" then
    return { 1, fam or "", call(UnitLevel, "pet") or "", "", "", "", "" }
  end
  local xp, xpMax = call(GetPetExperience)
  return { 1, familyId(fam), call(UnitLevel, "pet") or "", xp or "", xpMax or "", loyal or "", happy or "" }
end

-- Writes pt when the pet differs from the last one written (a class without a pet writes nothing).
function DR:PetSnapshot(why)
  local _, class = UnitClass("player")
  if class ~= "HUNTER" and class ~= "WARLOCK" then return false end
  local f = read(class)
  local key = table.concat({ f[1], f[2], f[3], f[6], f[7] }, ",") -- XP alone does not write
  if key == last then return false end
  last = key
  Rec("pt", UnitLevel("player"), why, class == "WARLOCK" and "demon" or "beast", (table.unpack or unpack)(f))
  return true
end

function DR.PetReset() last, pending = nil, false end

local function later(why)
  if pending then return end
  pending = true
  C_Timer.After(K.PET_DEBOUNCE, DR.Safe("pet state", function()
    pending = false
    DR:PetSnapshot(why)
  end))
end
DR.PetQueue = later

DR:On("UNIT_PET", function(_, unit) if unit == nil or unit == "player" then later("summon") end end)
DR:On("UNIT_LEVEL", function(_, unit) if unit == "pet" then later("level") end end)
DR:On("UNIT_HAPPINESS", function() later("happiness") end)
