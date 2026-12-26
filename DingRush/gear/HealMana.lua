-- Gear model (#1309): the mana a healer has for a boss fight: its own, and what the raid or dungeon group gives.
-- Rows are {level, value}, the client's spells and items (build 71619); docs/gear/score.md, "A healer's mana".
local _, DR = ...
local M = DR.GearMath
local G = M._
local spirit_regen, fight_s = G.spirit_regen, M.fight_s

local RANKS = {
  WISDOM = { { 14, 12 }, { 24, 18 }, { 34, 24 }, { 44, 30 }, { 54, 36 } }, -- mana per 5 s; rank 6 (40) is a libram of a closed raid
  SPRING = { { 26, 10 }, { 36, 15 }, { 46, 20 }, { 56, 25 } }, -- mana per 5 s: 4, 6, 8, 10 every 2 s
  INTELLECT = { { 1, 2 }, { 14, 7 }, { 28, 15 }, { 42, 22 }, { 56, 31 } },
  MARK = { { 10, 3 }, { 20, 5 }, { 30, 8 }, { 40, 11 }, { 50, 14 }, { 60, 16 } }, -- every attribute
  SPIRIT = { { 30, 17 }, { 40, 23 }, { 50, 33 }, { 60, 40 } },
  KINGS = { { 20, 0.1 } }, -- of every attribute
  JUDGEMENT = { { 38, 33 }, { 48, 46 }, { 58, 59 } }, -- mana a proc
  POTION = { { 5, 160 }, { 14, 320 }, { 22, 520 }, { 31, 800 }, { 41, 1200 }, { 49, 1800 } }, -- the mean
}
G.HEAL_RANKS = RANKS

local function build(level)
  local out = {}
  for name, rows in pairs(RANKS) do
    out[name] = 0
    for _, r in ipairs(rows) do if level >= r[1] then out[name] = r[2] end end
  end
  return out
end

local atLevel = {}
local function ranks(level)
  local got = atLevel[level]
  if not got then got = build(level); atLevel[level] = got end
  return got
end

-- The mana for a boss fight of `secs`. A healer always has its own class's buff; a raid has every class, a group of five
-- each other class at HEAL_PARTY_SHARE. Totems reach the party alone, a second blessing (Kings) needs a second paladin.
function G.heal_mana(sh, k, secs)
  local raid = secs == k.RAID_FIGHT_S and k.USE_RAID >= 0.5
  local r, class, party = ranks(sh.level), sh.class, k.HEAL_PARTY_SHARE
  local other = raid and k.HEAL_RAID_BUFFS or party
  local mark = r.MARK * (class == "DRUID" and 1 or other)
  local kings = 1 + (raid and r.KINGS * other or 0)
  local int = (sh.int + (r.INTELLECT * other + mark) * (sh.int_mult or 1)) * kings - sh.int
  local spi = (sh.spi + (r.SPIRIT * (class == "PRIEST" and 1 or other) + mark) * (sh.spi_mult or 1)) * kings - sh.spi
  local mp5 = sh.mp5 + r.WISDOM * (class == "PALADIN" and 1 or other) + r.SPRING * (class == "SHAMAN" and 1 or party)
  local lost = (raid and k.HEAL_REGEN_LOSS_RAID or k.HEAL_REGEN_LOSS_DUNGEON) * (1 - (sh.cast_regen or 0))
  local regen = mp5 / 5 + spirit_regen(sh, k, spi) * (1 - lost)
  if class == "PALADIN" then -- plate beside the boss: its swings on another paladin's Judgement of Wisdom
    regen = regen + r.JUDGEMENT * other * k.HEAL_SWING_SHARE / k.SEAL_REF_SPEED_S * k.HEAL_WISDOM_PROC
  end
  regen = regen + r.POTION * (raid and k.HEAL_POTIONS_RAID or k.HEAL_POTIONS_DUNGEON) / k.POTION_COOLDOWN_S
  return sh.mana + int * k.MANA_PER_INT * (sh.mana_mult or 1) + regen * secs
end
