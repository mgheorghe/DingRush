-- The enemy nameplates: are they on, and what they show (moved out of core/Core.lua, #1410).
local _, DR = ...
local plain = DR.U.call
local type, pcall, ipairs, tonumber, strsplit = type, pcall, ipairs, tonumber, strsplit

-- #94: are enemy nameplates on? The nameplateShowEnemies CVar: true, false, or nil when it can't be
-- read (then nothing is assumed). Without them, an empty plate list says nothing about the world.
function DR.PlatesOn()
  local fn = (C_CVar and C_CVar.GetCVar) or _G.GetCVar
  local v = plain(fn, "nameplateShowEnemies")
  if v == nil then return nil end
  return v == true or v == 1 or v == "1"
end
-- The nameplates in view: { {unit, guid, npc, name, level, dead, tapped, player, party, hostile} }, every field
-- secret-guarded (nil when unreadable). For the Recorder (tapped mobs in a fight) and Live (contested areas).
function DR.Plates()
  local out = {}
  local units = {}
  if C_NamePlate and C_NamePlate.GetNamePlates then
    local ok, list = pcall(C_NamePlate.GetNamePlates)
    if ok and type(list) == "table" then
      for _, p in ipairs(list) do
        local u = type(p) == "table" and (p.namePlateUnitToken or (p.UnitFrame and p.UnitFrame.unit))
        u = DR.Plain(u)
        if type(u) == "string" then units[#units + 1] = u end
      end
    end
  end
  if #units == 0 and UnitExists then
    for i = 1, 40 do
      local u = "nameplate" .. i
      if plain(UnitExists, u) then units[#units + 1] = u end
    end
  end
  for _, u in ipairs(units) do
    local guid = plain(UnitGUID, u)
    local npc
    if type(guid) == "string" then
      local kind, _, _, _, _, id = strsplit("-", guid)
      if kind == "Creature" or kind == "Vehicle" then npc = tonumber(id) end
    end
    local name = plain(UnitName, u)
    out[#out + 1] = {
      unit = u, guid = type(guid) == "string" and guid or nil, npc = npc,
      name = type(name) == "string" and name or nil,
      level = plain(UnitLevel, u),
      dead = plain(UnitIsDead, u) and true or false,
      tapped = plain(UnitIsTapDenied, u) and true or false,
      player = plain(UnitIsPlayer, u) and true or false,
      party = (plain(UnitInParty, u) or plain(UnitInRaid, u)) and true or false,
      hostile = plain(UnitCanAttack, "player", u) and true or false,
    }
  end
  return out
end
