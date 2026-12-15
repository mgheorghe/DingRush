-- Item Use and Equip effects in the gear model (#693): the tooltip lines read as spell auras and priced as
-- tools/gear_effects.py does it for an item spell (#691): absorbs, speed, stuns and stats by cooldown and uptime.
local _, DR = ...
local M = DR.GearMath
local E = {}
M.Effects = E
local max, min = math.max, math.min

local AURA_STAT = { [85] = "mp5", [99] = "ap", [124] = "rap", [13] = "sp", [34] = "health" }
local EQUIP_FOLDED = { [85] = true, [99] = true, [124] = true, [13] = true } -- the item's stats already have them
local MODS = { health = true, shield_ps = true, run_speed = true, mount_speed = true }
local FIVE = { strength = "str", agility = "agi", stamina = "sta", intellect = "int", spirit = "spi" }
-- a priced stat as GetItemStats names it, for the stat-table scores (#775)
local KEY = { str = "ITEM_MOD_STRENGTH_SHORT", agi = "ITEM_MOD_AGILITY_SHORT", sta = "ITEM_MOD_STAMINA_SHORT",
  int = "ITEM_MOD_INTELLECT_SHORT", spi = "ITEM_MOD_SPIRIT_SHORT", ap = "ITEM_MOD_ATTACK_POWER_SHORT",
  rap = "ITEM_MOD_RANGED_ATTACK_POWER_SHORT", sp = "ITEM_MOD_SPELL_POWER_SHORT", mp5 = "ITEM_MOD_MANA_REGENERATION_SHORT",
  armor = "RESISTANCE0_NAME", dps = "ITEM_MOD_DAMAGE_PER_SECOND_SHORT" }
local PURPOSE = { tank = "tank", healer = "heal", dps = "leveling" }

local function avg(lo, hi)
  lo = tonumber(lo) or 0
  return (lo + (tonumber(hi) or lo)) / 2
end

local function aura(id, lo, hi) return { kind = "aura", aura = id, min = tonumber(lo), max = tonumber(hi or lo) } end

-- "(3 Min Cooldown)", "(30 Sec Cooldown)", "(1 Hour Cooldown)", "1 min cooldown" in seconds.
local function cooldown(low)
  local n, unit = low:match("(%d+%.?%d*)%s*(%a+)%s+cooldown")
  n = tonumber(n)
  if not n then return nil end
  if unit:find("^hour") then return n * 3600 elseif unit:find("^min") then return n * 60 end
  return n
end

local function duration(low)
  local n, unit = low:match("lasts%s+(%d+%.?%d*)%s*(%a+)")
  if not n then n, unit = low:match("for%s+(%d+%.?%d*)%s*(%a+)") end
  n = tonumber(n)
  if not n or not unit then return nil end
  if unit:find("^min") then return n * 60 elseif unit:find("^sec") then return n end
  return nil
end

-- One "Use:" or "Equip:" line as a spell record of the catalog's shape (gear_forever.py), or nil.
function E.ReadLine(text)
  local trig, body = tostring(text or ""):match("^%s*(%a+):%s*(.*)$")
  local on, chance
  if not trig then -- "Chance on hit: ..." (#775)
    body = tostring(text or ""):match("^%s*[Cc]hance on hit:%s*(.*)$")
    trig, on = body and "equip", body and "hit"
  end
  trig = trig and trig:lower()
  if trig ~= "use" and trig ~= "equip" then return nil end
  local low = body:lower()
  local extra = {}
  if trig == "equip" then -- procs (#775): when struck, on hit, on block
    chance = tonumber(low:match("(%d+%.?%d*)%%%s+chance"))
    if low:find("when struck", 1, true) then on = "struck"
    elseif low:find("chance on %a*%s*hit") then on = "hit"
    elseif low:find("every time you block", 1, true) then on = "block" end
  end
  local all = low:match("all%s+stats%s+by%s+(%d+)")
  if all then
    local n = tonumber(all)
    extra[#extra + 1] = { kind = "stats", stats = { str = n, agi = n, sta = n, int = n, spi = n } }
  else
    for word, s in pairs(FIVE) do
      local n = low:match(word .. "%s+by%s+(%d+)")
      if n then extra[#extra + 1] = { kind = "stats", stats = { [s] = tonumber(n) } } end
    end
  end
  if on == "block" then
    local dlo, dhi = low:match("(%d+)%s+to%s+(%d+)%s+%a*%s*damage")
    if dlo then extra[#extra + 1] = { kind = "damage", min = tonumber(dlo), max = tonumber(dhi) } end
  end
  local lo, hi = low:match("absorbs?%s+(%d+)%s+to%s+(%d+)%s+damage")
  if not lo then lo = low:match("absorbs?%s+(%d+)%s+damage") end
  if lo then extra[#extra + 1] = aura(69, lo, hi) end
  lo, hi = low:match("heals?%s+%a*%s*%a*%s*(%d+)%s+to%s+(%d+)")
  if not lo then lo, hi = low:match("restores%s+(%d+)%s+to%s+(%d+)%s+health") end
  if lo and trig == "use" then extra[#extra + 1] = { kind = "heal", min = tonumber(lo), max = tonumber(hi) } end
  lo, hi = low:match("restores%s+(%d+)%s+to%s+(%d+)%s+mana")
  if lo and trig == "use" then extra[#extra + 1] = { kind = "mana", min = tonumber(lo), max = tonumber(hi) } end
  local pct = low:match("mount%a*%s+%a*%s*speed%s+by%s+(%d+)%%") -- "mounted speed", "mount speed" (#775)
  if pct then extra[#extra + 1] = aura(130, pct)
  else
    pct = low:match("run%s+speed%s+by%s+(%d+)%%") or low:match("movement%s+speed%s+by%s+(%d+)%%")
    if pct then extra[#extra + 1] = aura(33, pct) end
  end
  if (low:find("^stuns?%s") or low:find("stuns?%s+%a*%s*target")) and not low:find("resist", 1, true) then
    extra[#extra + 1] = aura(12, 1)
  end
  local ap = low:match("attack%s+power%s+by%s+(%d+)")
  if ap and not low:find("ranged attack power", 1, true) then extra[#extra + 1] = aura(99, ap) end
  local rap = low:match("ranged%s+attack%s+power%s+by%s+(%d+)")
  if rap then extra[#extra + 1] = aura(124, rap) end
  local sp = low:match("damage%s+and%s+healing%s+done%s+by%s+magical%s+spells%s+and%s+effects%s+by%s+up%s+to%s+(%d+)")
  if sp then extra[#extra + 1] = aura(13, sp) end
  local mp5 = low:match("(%d+)%s+mana%s+per%s+5%s+sec")
  if mp5 then extra[#extra + 1] = aura(85, mp5) end
  local hp = low:match("maximum%s+health%s+by%s+(%d+)")
  if hp then extra[#extra + 1] = aura(34, hp) end
  local armor = low:match("increases%s+armor%s+by%s+(%d+)") or low:match("increases%s+your%s+armor%s+by%s+(%d+)")
  if armor then extra[#extra + 1] = { kind = "aura", aura = 22, misc = 1, min = tonumber(armor), max = tonumber(armor) } end
  if #extra == 0 then return nil end
  local dur = duration(low)
  if not dur and trig == "equip" then dur = -1 end
  return { trigger = trig, extra = extra, cooldown = cooldown(low), duration = dur, text = text, on = on, chance = chance }
end

-- The item's effect spells from its tooltip rows ({left=...} or strings).
function E.Read(lines)
  local out
  for _, row in ipairs(lines or {}) do
    local text = type(row) == "table" and (row.left or row.leftText) or row
    local rec = type(text) == "string" and E.ReadLine(text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
    if rec then out = out or {}; out[#out + 1] = rec end
  end
  return out
end

local function situational(when, k)
  if when ~= "use" then return 1 end
  return max(0, min(1, tonumber(k.USE_SITUATIONAL) or 0.7))
end

-- gear_effects._uptime for a use or equip spell; nil when the cooldown is missing.
local function uptime(when, cd, dur)
  if when == "equip" or (dur and dur < 0) then return 1 end
  if dur == nil then return nil end
  if cd <= 0 then return nil end
  return dur ~= 0 and min(1, dur / cd) or 0
end

-- Mob swings a second at the character, by purpose: Cast's defense mob (a tank holds PACK_SIZE), off the tank
-- in a group STRUCK_OFF_TANK of one mob's (#775).
function E.StruckPerS(purpose, k)
  local per = 1 / k.MOB_SWING_S
  if purpose == "tank" then return per * k.PACK_SIZE end
  if purpose == "heal" or purpose == "group" then return per * k.STRUCK_OFF_TANK end
  return per
end

-- A proc's rate a second (gear_effects.per_second): a "Chance on hit:" line is the default weapon proc.
local function rate(rec, k, opt)
  local chance = tonumber(rec.chance)
  if rec.on == "struck" then return chance and chance / 100 * E.StruckPerS(opt.purpose, k) or 0 end
  if rec.on == "block" then return E.StruckPerS(opt.purpose, k) * k.BLOCK_SHARE end
  if chance then return opt.speed and chance / 100 / opt.speed or 0 end
  return k.PROC_CHANCE_PER_SPEED
end

-- A proc's stats by its uptime, dur / (dur + the mean wait); its damage only for the stat table (opt.dps).
local function priceProc(rec, k, out, opt)
  local r, dur = rate(rec, k, opt), tonumber(rec.duration) or 0
  local stats, stun = {}, false
  for _, ex in ipairs(rec.extra or {}) do
    local a = ex.kind == "aura" and ex.aura or nil
    if ex.kind == "stats" then
      for s, n in pairs(ex.stats) do stats[s] = (stats[s] or 0) + n end
    elseif ex.kind == "damage" and opt.dps then
      out[#out + 1] = { stats = { dps = avg(ex.min, ex.max) * r }, uptime = 1 }
    elseif AURA_STAT[a] or (a == 22 and ex.misc == 1) then
      local s = AURA_STAT[a] or "armor"
      stats[s] = (stats[s] or 0) + avg(ex.min, ex.max)
    elseif a == 12 then stun = true end
  end
  if r <= 0 or dur <= 0 then return end
  local up = min(1, dur / (dur + 1 / r))
  if next(stats) then out[#out + 1] = { stats = stats, uptime = up } end
  if stun then out[#out + 1] = { stun = up } end
end

-- The payloads of one spell record (gear_effects._item_auras) as resolved effects: {stats, uptime} or {stun}.
local function price(rec, k, out, opt)
  if rec.on then return priceProc(rec, k, out, opt or {}) end
  local when = rec.trigger == "use" and "use" or "equip"
  local equip = when == "equip"
  local cd, dur = tonumber(rec.cooldown) or 0, rec.duration
  if dur == nil then dur = 0 end
  local sit = situational(when, k)
  local stunned = false
  for _, ex in ipairs(rec.extra or {}) do
    local a = ex.kind == "aura" and ex.aura or nil
    local amt = avg(ex.min, ex.max)
    if ex.kind == "heal" or a == 69 or a == 8 then
      local ticks = (a == 8 and dur > 0) and max(1, dur / 3) or 1
      local per = (when == "use" and cd > 0) and 1 / cd or 0 -- an equip absorb has no rate: not valued
      if per > 0 then out[#out + 1] = { stats = { shield_ps = amt * ticks * per * sit }, uptime = 1 } end
    elseif ex.kind == "mana" then
      if when == "use" and cd > 0 then out[#out + 1] = { stats = { mp5 = amt / cd * 5 * sit }, uptime = 1 } end
    elseif a == 33 or a == 130 then
      local up = uptime(when, cd, dur)
      if up then out[#out + 1] = { stats = { [a == 33 and "run_speed" or "mount_speed"] = amt / 100 * up * sit }, uptime = 1 } end
    elseif a == 12 then
      local up = uptime(when, cd, dur)
      if not stunned and up then out[#out + 1] = { stun = up * sit } end
      stunned = true
    elseif AURA_STAT[a] and not (equip and EQUIP_FOLDED[a]) then
      local up = uptime(when, cd, dur)
      local folded = equip and rec.stats and rec.stats[AURA_STAT[a]]
      if up and not folded then out[#out + 1] = { stats = { [AURA_STAT[a]] = amt }, uptime = up * sit } end
    elseif ex.kind == "stats" and not equip then
      local up = uptime(when, cd, dur)
      if up then out[#out + 1] = { stats = ex.stats, uptime = up * sit } end
    elseif a == 22 and ex.misc == 1 and not equip then
      local up = uptime(when, cd, dur)
      if up then out[#out + 1] = { stats = { armor = amt }, uptime = up * sit } end
    end
  end
end

-- An equip spell whose whole effect the item's stats already carry (gear_effects.is_plain_equip).
local function plain(rec)
  return rec.trigger == "equip" and not rec.extra and rec.min == nil and rec.stats ~= nil
end

-- Every priced effect of one item: its catalog `use`/`equip` records, else the ones its tooltip gave (`effects`).
-- opt: {purpose, speed} for the procs (#775).
function E.Of(item, k, opt)
  local out = {}
  local any = false
  for _, key in ipairs({ "use", "equip" }) do
    for _, rec in ipairs(type(item[key]) == "table" and item[key] or {}) do
      any = true
      if not plain(rec) then price(rec, k, out) end
    end
  end
  if not any then
    for _, rec in ipairs(item.effects or {}) do price(rec, k, out, opt) end
  end
  return out
end

-- gearmath_sheet._apply_effect for these kinds: stats into the gear totals, the rest into mods.
function E.Apply(g, mods, eff)
  if eff.stun then mods.stun = mods.stun + eff.stun end
  local up = tonumber(eff.uptime) or 0
  for stat, amt in pairs(eff.stats or {}) do
    if MODS[stat] then mods[stat] = mods[stat] + amt * up
    elseif g[stat] ~= nil then g[stat] = g[stat] + amt * up end
  end
end

-- A stat table (GetItemStats keys) plus the tooltip lines' effects as average stats, for a role (#775: the bag
-- scan's and the tooltip's scores). Mount and run speed are no stats; a block proc's damage is weapon DPS.
function E.Fold(stats, lines, role, k)
  local recs = E.Read(lines)
  if not recs then return stats end
  local out = {}
  for key, v in pairs(stats or {}) do out[key] = v end
  local got = {}
  for _, rec in ipairs(recs) do price(rec, k or M.K, got, { purpose = PURPOSE[role] or "leveling", dps = true }) end
  for _, eff in ipairs(got) do
    for s, n in pairs(eff.stats or {}) do
      if KEY[s] then out[KEY[s]] = (out[KEY[s]] or 0) + n * (tonumber(eff.uptime) or 0) end
    end
  end
  return out
end

-- An item with a mount speed effect (#775: ride-only, swapped on to ride).
function E.Rides(item)
  for _, key in ipairs({ "use", "equip", "effects" }) do
    for _, rec in ipairs(type(item) == "table" and type(item[key]) == "table" and item[key] or {}) do
      for _, ex in ipairs(rec.extra or {}) do if ex.aura == 130 then return true end end
    end
  end
  return false
end

-- The item without its mount speed: a combat comparison against a ride-only trinket (#775).
function E.Unmounted(item)
  if not E.Rides(item) then return item end
  local out = {}
  for key, v in pairs(item) do out[key] = v end
  for _, key in ipairs({ "use", "equip", "effects" }) do
    if type(item[key]) == "table" then
      local recs = {}
      for _, rec in ipairs(item[key]) do
        local r, extra = {}, {}
        for f, v in pairs(rec) do r[f] = v end
        for _, ex in ipairs(rec.extra or {}) do if ex.aura ~= 130 then extra[#extra + 1] = ex end end
        r.extra = extra
        recs[#recs + 1] = r
      end
      out[key] = recs
    end
  end
  return out
end

function E.Mods()
  return { health = 0, shield_ps = 0, run_speed = 0, mount_speed = 0, stun = 0, slow = 0 }
end

-- The sheet's share of the mob's damage still landing after stuns and slows (gearmath_sheet "stopped").
function E.Stopped(mods)
  return max(0.2, 1 - min(mods.stun, 0.8)) * max(0.2, 1 - min(mods.slow, 0.8))
end
