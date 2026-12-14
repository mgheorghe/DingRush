-- Gear sources (#390, G15): where an item comes from and what it costs, in the planner's seconds.
-- The rows come from a data plugin (DR.GearSrc.rows). Nothing here reads GearQuest. The numbers match
-- tools/gear_sources.py. The loot table stays out of this file.
local _, DR = ...
local GearSrc = {}
DR.GearSrc = GearSrc

local K = {
  CLEAR_SEC = 4500,     -- an unmeasured dungeon run, Model's 75 min estimate
  KILL_SEC = 30,        -- one world mob
  QUEST_SEC = 600,      -- a quest, when the route has not priced the trip
  VENDOR_SEC = 120,     -- the walk to a vendor
  AH_SEC = 180,         -- a trip to the auction house
  CRAFT_SEC = 60,       -- making the item once the materials are in the bags
  REP_SEC = 3600,       -- standing not met yet. ESTIMATE
  WIN_SHARE = 0.6,      -- a need roll in a party of 5
  AHEAD = 5,            -- required level at most this far above you
  BEHIND = 10,          -- a place score ignores a required level this far below you
  TIME_VALUE_25 = 100,  -- copper a minute at level 25
  TIME_VALUE_MIN = 10,
  SKILL_WINDOW = 30,    -- craft goals at most this many skill points away
}
GearSrc.K = K

local floor = math.floor
local format, tonumber = string.format, tonumber
local STANDING = { Hated = 1, Hostile = 2, Unfriendly = 3, Neutral = 4, Friendly = 5,
  Honored = 6, Revered = 7, Exalted = 8 }
local SLOT_INV = { Back = { 15 }, Chest = { 5 }, Feet = { 8 }, Finger = { 11, 12 }, Hands = { 10 }, Head = { 1 },
  Legs = { 7 }, MainHand = { 16 }, Neck = { 2 }, Ranged = { 18 }, SecondaryHand = { 17 }, Shoulder = { 3 },
  Trinket = { 13, 14 }, Waist = { 6 }, Wrist = { 9 } }
local SLOT_LABEL = { MainHand = "Main hand", SecondaryHand = "Off hand" }

function GearSrc.CopperPerMin(level)
  local v = K.TIME_VALUE_25 * 2 ^ (((tonumber(level) or 25) - 25) / 10)
  if v < K.TIME_VALUE_MIN then return K.TIME_VALUE_MIN end
  return v
end

function GearSrc.CopperSec(copper, level)
  copper = tonumber(copper) or 0
  if copper <= 0 then return 0 end
  return copper * 60 / GearSrc.CopperPerMin(level)
end

local function standingShort(src, ctx)
  local need = src.standing
  if not need then return false end
  local have = ctx and ctx.rep and src.rep and ctx.rep[src.rep]
  return (STANDING[need] or 0) > (STANDING[have] or 0)
end

function GearSrc.Eligible(src, level, ctx)
  if type(src) ~= "table" or not src.kind then return false end
  ctx = ctx or {}
  if src.faction and src.faction ~= "" and ctx.faction and src.faction ~= ctx.faction then return false end
  local req = tonumber(src.req)
  if req and req > (tonumber(level) or 1) + K.AHEAD then return false end
  if src.kind == "craft" then
    local have = ctx.skill and ctx.skill[src.profession]
    if not have or (tonumber(src.skill) or 0) - have > K.SKILL_WINDOW then return false end
  end
  if src.kind == "drop" and (tonumber(src.chance) or 0) <= 0 then return false end
  if src.kind == "ah" and (tonumber(src.gold) or 0) <= 0 then return false end
  return true
end

function GearSrc.Obtain(src)
  if src.kind == "drop" then
    local ch = tonumber(src.chance) or 0
    if src.place_kind == "dungeon" then return ch * K.WIN_SHARE end
    return ch
  end
  if src.kind == "quest" or src.kind == "vendor" or src.kind == "craft" or src.kind == "reputation" or src.kind == "ah" then
    return 1
  end
  return 0
end

local function goldOf(src)
  local gold = tonumber(src.gold) or 0
  if type(src.materials) == "table" then
    for _, m in ipairs(src.materials) do gold = gold + (tonumber(m.gold) or 0) end
  end
  return gold
end

function GearSrc.Seconds(src, level, ctx)
  if not GearSrc.Eligible(src, level, ctx) then return nil end
  local sec
  local kind = src.kind
  if kind == "drop" then
    local ch = tonumber(src.chance)
    if src.place_kind == "dungeon" then sec = K.CLEAR_SEC / (ch * K.WIN_SHARE) else sec = K.KILL_SEC / ch end
  elseif kind == "quest" then sec = K.QUEST_SEC
  elseif kind == "vendor" or kind == "reputation" then sec = K.VENDOR_SEC
  elseif kind == "ah" then sec = K.AH_SEC
  elseif kind == "craft" then sec = K.CRAFT_SEC
  else return nil end
  sec = sec + GearSrc.CopperSec(goldOf(src), level)
  if standingShort(src, ctx) then sec = sec + K.REP_SEC end
  return sec
end

local function priceText(copper)
  copper = tonumber(copper)
  if not copper or copper <= 0 then return nil end
  local g = floor(copper / 10000)
  local s = floor((copper - g * 10000) / 100)
  local c = copper - g * 10000 - s * 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = g .. "g" end
  if s > 0 then parts[#parts + 1] = s .. "s" end
  if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
  return table.concat(parts, " ")
end

function GearSrc.Line(src)
  local kind = src.kind
  if kind == "quest" then
    local s = "quest " .. tostring(src.quest or "?")
    if src.choice then s = s .. ", one of several rewards" end
    return s
  elseif kind == "drop" then
    local pct = tonumber(src.chance) and format("%g%%", src.chance * 100) or "chance not in the data"
    return format("%s, %s, %s", src.place or "world", src.who or "a drop", pct)
  elseif kind == "vendor" then
    return format("vendor %s, %s", src.who or "a vendor", priceText(src.gold) or "price not in the data")
  elseif kind == "craft" then
    return format("%s %d", src.profession or "craft", tonumber(src.skill) or 0)
  elseif kind == "reputation" then
    local s = format("reputation %s %s", src.rep or "?", src.standing or "")
    local price = priceText(src.gold)
    if price then s = s .. ", " .. price end
    return s
  elseif kind == "ah" then
    return "auction house, " .. (priceText(src.gold) or "no price")
  end
  return tostring(kind)
end

function GearSrc.Where(src, level, ctx)
  local line = GearSrc.Line(src)
  local sec = level and GearSrc.Seconds(src, level, ctx) or nil
  if not sec then return line end
  return format("%s, about %d min", line, floor(sec / 60 + 0.5))
end

local function withAh(sources, item, ctx)
  local list = {}
  for i, s in ipairs(sources or {}) do list[i] = s end
  local price = ctx and ctx.ah and item and tonumber(ctx.ah[item])
  if not price and item and not (ctx and ctx.ah_off) then
    local C = DR.Craft
    if C and C.AHPrice then
      local ok, v = pcall(C.AHPrice, item)
      if ok then price = tonumber(v) end
    end
  end
  if not (price and price > 0) then return list end
  for _, s in ipairs(list) do if s.kind == "ah" then return list end end
  list[#list + 1] = { kind = "ah", gold = price, place = "auction house", place_kind = "ah", chance = 1, item = item }
  return list
end

function GearSrc.Cheapest(sources, level, ctx, item)
  local best, bestSec
  for _, src in ipairs(withAh(sources, item, ctx)) do
    local sec = GearSrc.Seconds(src, level, ctx)
    if sec and (not best or sec < bestSec) then best, bestSec = src, sec end
  end
  if not best then return nil end
  local out = {}
  for k, v in pairs(best) do out[k] = v end
  out.seconds = bestSec
  return out
end

-- places, best first. scores = { spec = { [item] = upgrade } }, items = { [item] = {name, sources} }.
function GearSrc.RankPlaces(items, scores, level, ctx)
  local acc = {}
  for spec, gains in pairs(scores or {}) do
    for item, gain in pairs(gains) do
      gain = tonumber(gain) or 0
      local rec = items and items[tonumber(item)]
      local req = rec and tonumber(rec.req)
      if gain > 0 and rec and not (req and req < (tonumber(level) or 1) - K.BEHIND) then
        for _, src in ipairs(rec.sources or {}) do
          local p = GearSrc.Eligible(src, level, ctx) and GearSrc.Obtain(src) or 0
          if p > 0 then
            local place = src.place or src.who or src.kind
            local e = acc[place]
            if not e then
              e = { place = place, score = 0, specs = {}, items = {} }
              acc[place] = e
            end
            local add = gain * p
            e.score = e.score + add
            e.specs[spec] = (e.specs[spec] or 0) + add
            e.items[#e.items + 1] = { item = tonumber(item), name = rec.name, spec = spec, gain = gain, kind = src.kind }
          end
        end
      end
    end
  end
  local list = {}
  for _, e in pairs(acc) do list[#list + 1] = e end
  table.sort(list, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.place < b.place
  end)
  return list
end

function GearSrc.Active()
  return GearSrc.on == true
end

local function wornIds(slot)
  local worn, empty = {}, false
  for _, inv in ipairs(SLOT_INV[slot] or {}) do
    local id = GetInventoryItemID and tonumber(GetInventoryItemID("player", inv))
    if id then worn[id] = true else empty = true end
  end
  return worn, empty
end

local function myFaction()
  local f = UnitFactionGroup and UnitFactionGroup("player")
  if f == "Horde" or f == "Alliance" then return f end
  return "Alliance"
end

-- One goal a slot, from GearSrc.rows, the cheapest source on the pick. No GearQuest.
function GearSrc.Goals()
  local ctx = { faction = myFaction(), ah = GearSrc.ah, rep = GearSrc.rep, skill = GearSrc.skill }
  local level = DR.U.level()
  local bySlot = {}
  for _, row in ipairs(GearSrc.rows or {}) do
    if row.slot and SLOT_INV[row.slot] then
      local list = bySlot[row.slot] or {}
      bySlot[row.slot] = list
      list[#list + 1] = row
    end
  end
  local out = {}
  for slot, list in pairs(bySlot) do
    local worn, empty = wornIds(slot)
    local best, bestScore, bestSrc
    for _, row in ipairs(list) do
      if not worn[row.item] then
        local src = GearSrc.Cheapest(row.sources, level, ctx, row.item)
        local sc = tonumber(row.score) or 0
        if src and (not best or sc > bestScore) then best, bestScore, bestSrc = row, sc, src end
      end
    end
    if best then
      out[#out + 1] = {
        slot = slot, label = SLOT_LABEL[slot] or slot, gain = bestScore,
        eq = empty and { empty = true } or {},
        pick = { item = best.item, name = best.name or ("item " .. best.item), how = "src", score = bestScore,
          where = GearSrc.Where(bestSrc, level, ctx) },
      }
    end
  end
  table.sort(out, function(a, b)
    if a.gain ~= b.gain then return a.gain > b.gain end
    return a.slot < b.slot
  end)
  return out
end
