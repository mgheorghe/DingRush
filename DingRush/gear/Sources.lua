-- Gear sources (#390): where an item comes from and the time it takes; its rows come from a data plugin (GearSrc.rows).
-- A dungeon, a quest line and a reputation climb take the website's minutes (#1053: DingRush_Gear_Time, loaded on first use).
-- K is the one home of these constants: the tools and the server read them from docs/TUNABLES.md.
local _, DR = ...
local GearSrc = {}
DR.GearSrc = GearSrc

local K = {
  KILL_SEC = 30,        -- one world mob
  VENDOR_SEC = 120,     -- the walk to a vendor
  AH_SEC = 180,         -- a trip to the auction house
  CRAFT_SEC = 60,       -- making the item once the materials are in the bags
  WIN_SHARE = 0.6,      -- a place score's need roll in a party of 5 (the time counts runs to the drop)
  AHEAD = 5,            -- required level at most this far above you
  BEHIND = 10,          -- a place score ignores a required level this far below you
  SKILL_WINDOW = 30,    -- craft goals at most this many skill points away
}
GearSrc.K = K

local floor, max = math.floor, math.max
local format, tonumber = string.format, tonumber
local STANDING = { Hated = 1, Hostile = 2, Unfriendly = 3, Neutral = 4, Friendly = 5,
  Honored = 6, Revered = 7, Exalted = 8 }
local STANDING_NAME = {}
for name, n in pairs(STANDING) do STANDING_NAME[n] = name end
local SLOT_INV, SLOT_LABEL = DR.Names.SLOT_INV, DR.Names.SLOT_LABEL

function GearSrc.CopperPerMin(level)
  local V = DR.Value.K
  return max(V.TIME_VALUE_MIN, V.TIME_VALUE_25 * 2 ^ (((tonumber(level) or 25) - 25) / 10))
end

function GearSrc.CopperSec(copper, level)
  copper = tonumber(copper) or 0
  if copper <= 0 then return 0 end
  return copper * 60 / GearSrc.CopperPerMin(level)
end

-- The site's minutes (DingRush_Gear_Time/TimeData.lua, tools/gear_time_lua.py), {} when the folder is not installed.
local NONE = {}
local function times()
  if not DR.GearTime then
    local C = _G.C_AddOns
    local load = (type(C) == "table" and C.LoadAddOn) or _G.LoadAddOn
    if type(load) == "function" then DR.Perf.Load(load, "DingRush_Gear_Time") end
    DR.GearTime = DR.GearTime or NONE
  end
  return DR.GearTime
end

local function packed(text, key)
  return text and key and text:match(";" .. key .. "=([^;]+)") or nil
end

-- "12/17/32" (tank, healer, dps) or "9"; no role counts the longest wait, dps.
local function forRole(v, role)
  local tank, healer, dps = tostring(v):match("^(%d+)/(%d+)/(%d+)")
  return tonumber(role == "tank" and tank or role == "healer" and healer or dps or tostring(v):match("^%d+"))
end

-- Minutes from the standing you have (Neutral when not known) to the one asked; 0 when reached, nil with no rate.
-- By role (#1211): a stretch climbed by dungeon clears takes the role's wait.
local function climb(rep, need, ctx)
  local from, to = STANDING[ctx and ctx.rep and ctx.rep[rep]] or STANDING.Neutral, STANDING[need]
  if not to then return nil end
  if from >= to then return 0 end
  local v = packed((times().rep or NONE)[rep], from * 10 + to)
  return v and forRole(v, ctx and ctx.role) or nil
end

GearSrc.Times, GearSrc.Climb = times, climb -- (#1239: the reputation goals of the Plans list)

-- Minutes of one run: by the boss (a wing), else by the dungeon's name.
function GearSrc.RunMinutes(src, role)
  local t = times()
  local run = t.runs and (t.runs[t.places[tonumber(packed(t.bosses, tonumber(src.npc)))]] or t.runs[src.place])
  return run and forRole(run, role) or nil
end

-- Minutes of the whole quest line up to the reward, its standings climbed on top.
local function questMinutes(src, ctx)
  local t = times()
  local v = packed(t.quests and t.quests[ctx.faction or "Alliance"], tonumber(src.quest_id))
  if not v then return nil end
  local m = forRole(v, ctx.role)
  for rep, to in v:gmatch("%+(%d+)%.(%d+)") do
    local more = climb(t.reps[tonumber(rep)], STANDING_NAME[tonumber(to)], ctx)
    if not more then return nil end
    m = m + more
  end
  return m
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
  if src.kind == "event" then return false end -- #1154: a world-event boss is never a goal while the event is off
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

-- Seconds to get the item this way. nil: out of reach, or a way our data has no time for (the site shows none either).
function GearSrc.Seconds(src, level, ctx)
  if not GearSrc.Eligible(src, level, ctx) then return nil end
  if src.raid or src.world_boss or src.pvp_rank then return nil end -- a raid, a rank: no time of ours
  ctx = ctx or NONE
  local sec
  local kind = src.kind
  if kind == "drop" and src.place_kind == "dungeon" then
    local run = GearSrc.RunMinutes(src, ctx.role)
    sec = run and run * 60 / tonumber(src.chance)
  elseif kind == "drop" then -- a mob of a level band, kills back to back; a named mob's respawn is not priced
    if tostring(src.place):find("^mobs level") then sec = floor(1 / tonumber(src.chance) + 0.5) * K.KILL_SEC end
  elseif kind == "quest" then
    local m = questMinutes(src, ctx)
    sec = m and m * 60
  elseif kind == "vendor" or kind == "reputation" then sec = K.VENDOR_SEC
  elseif kind == "ah" then sec = K.AH_SEC
  elseif kind == "craft" then sec = K.CRAFT_SEC end
  if not sec then return nil end
  if src.standing then
    local m = climb(src.rep, src.standing, ctx)
    if not m then return nil end
    sec = sec + m * 60
  end
  return sec + GearSrc.CopperSec(goldOf(src), level)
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
  elseif kind == "event" then
    return src.place or "Scourge Invasion event only" -- #1154: no run, no time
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

-- The quickest way; one without a time only when no way has one.
function GearSrc.Cheapest(sources, level, ctx, item)
  local best, bestSec, untimed
  for _, src in ipairs(withAh(sources, item, ctx)) do
    local sec = GearSrc.Seconds(src, level, ctx)
    if sec and (not best or sec < bestSec) then best, bestSec = src, sec end
    if not sec and not untimed and GearSrc.Eligible(src, level, ctx) then untimed = src end
  end
  best = best or untimed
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

-- The role you group as, the one with the shortest wait (Role.lua), as the dungeon offers take it.
local function myRole()
  local R = DR.RoleWait
  local ok, _, role = pcall(function() return R:Wait((R:Roles())) end)
  return ok and role or nil
end
GearSrc.Role = myRole

-- One goal a slot, from GearSrc.rows, the cheapest source on the pick. No GearQuest.
function GearSrc.Goals()
  local ctx = { faction = myFaction(), role = myRole(), ah = GearSrc.ah, rep = GearSrc.rep, skill = GearSrc.skill }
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
