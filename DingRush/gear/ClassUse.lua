-- The weapon and armour types a class can ever learn: one gate for the roll advice, the tooltip, the bag marks and the
-- site's rankings (the server runs this file too, tools/gearlua.py).
local _, DR = ...

local U = {}
DR.GearClassUse = U

U.BIT = { WARRIOR = 1, PALADIN = 2, HUNTER = 4, ROGUE = 8, PRIEST = 16, SHAMAN = 64, MAGE = 128, WARLOCK = 256, DRUID = 1024 }
local ALL = 1503
-- Forever client 1.60.1.71427, SkillLineAbility.ClassMask of each weapon skill line (the ATT Forever weapon masters agree)
U.WEAPON = { [0] = 79, [1] = 71, [2] = 13, [3] = 13, [4] = 1115, [5] = 1091, [6] = 1031, [7] = 399, [8] = 7, [10] = 1493,
  [13] = 1101, [14] = ALL, [15] = 1501, [16] = 13, [18] = 13, [19] = 400, [20] = ALL }
-- the same table's armour lines (cloth 415, leather 414, mail 413, plate 293, shield 433) and the relic passives
-- (spells 27762, 27764, 27763: paladin libram, druid idol, shaman totem); misc (held in off-hand, jewellery) is anyone's
U.ARMOR = { [0] = ALL, [1] = 1503, [2] = 1103, [3] = 71, [4] = 3, [6] = 67, [7] = 2, [8] = 1024, [9] = 64 }

local function has(mask, bit) return bit > 0 and mask % (bit + bit) >= bit end

-- true / false: can the class (its file name, "PALADIN") ever use this item class (2 weapon, 4 armour) and subclass;
-- nil when the class or the type is not in the table.
function U.Can(class, itemClass, sub)
  local bit = U.BIT[type(class) == "string" and class:upper() or ""]
  local t = (itemClass == 2 and U.WEAPON) or (itemClass == 4 and U.ARMOR) or nil
  local mask = t and bit and t[tonumber(sub) or -1]
  if not mask then return nil end
  return has(mask, bit)
end

-- The weapon subclasses the class can ever use, as a list (the server's rankings read it).
function U.Weapons(class)
  local out = {}
  for sub = 0, 20 do
    if U.Can(class, 2, sub) then out[#out + 1] = sub end
  end
  return out
end

-- The player's class file name, or nil (no game client: the server).
function U.Mine()
  local f = _G and _G.UnitClass
  if not f then return nil end
  local ok, _, file = pcall(f, "player")
  return ok and type(file) == "string" and file:upper() or nil
end

-- True when the player's class can never use the item (an id or a link): never NEED, never an upgrade.
function U.Never(item, class)
  local f = (_G.C_Item and _G.C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
  if not (f and item) then return false end
  local ok, _, _, _, _, _, cls, sub = pcall(f, item)
  if not ok then return false end
  return U.Can(class or U.Mine(), tonumber(cls), tonumber(sub)) == false
end
