-- DingRush XP buffs (#77): items whose buff raises XP, found in the bags and on the player, the nudge to use one,
-- its secure use button and the "xb" record for the planner; also the campfire's Boosted Rest (new #131) and the
-- XP food cook and AH tips (#78). Bags and auras are read out of combat only.
local _, DR = ...
local XB = {}
DR.XPBuff = XB
XB._ = {}

local format, floor, max, min, tonumber, tostring, type = string.format, math.floor, math.max, math.min, tonumber, tostring, type
local function P(v) return DR.Plain and DR.Plain(v) or v end

XB.FOOD_LEFT = 60        -- food with under this many seconds left counts as missing
XB.FOOD_LEAD = 3         -- food: kills start within this many route minutes
XB.AHEAD_MIN = 15        -- bag at a stop: kills within this many route minutes
XB.LONG_KILL = 30        -- bag anywhere: this many kill minutes within the next hour of route
XB.DISMISS = 1800        -- right-click: not for 30 min
XB.SCAN_EVERY = 10       -- bags and auras, out of combat
XB.SCAN_FLOOR = 30       -- #182: they change only with an event (XB.dirty); read again at least this often
XB.HEARTH_STOP = 120     -- just hearthed: a stop for this long
XB.USE_WINDOW = { food = 60, bag = 300, item = 120 }

-- What a tooltip doesn't say. pct = at full stacks; setup = seconds for every stack.
XB.KNOWN = {
  -- #78: raw = what it is cooked from (Clam Meat, and the Small Barnacled Clam that holds one): counted in the
  -- bags for the planner (live.xpBuffs[id].raw)
  ["Boiled Clams"] = { item = 5525, kind = "food", pct = 5, scope = "kills", dur = 900, setup = 10, stacks = 1,
    aura = "Well Fed", raw = { 5503, 5523 } },
  -- measured on a paladin's turn-ins: x1.03 with all three stacks (x1.01 with one); the buff lasts 2 h of play
  ["Cozy Sleeping Bag"] = { kind = "bag", pct = 3, scope = "all", dur = 7200, setup = 180, stacks = 3,
    aura = "Well-Rested", spell = 429959, rest = 1331671 },
}
XB.STOP_TYPES = { TURNIN = true, ACCEPT = true, HEARTH = true, BIND = true, LOGOFF = true, TRAIN = true, BUY = true,
  AH = true } -- (new #115: the auction house is a town stop, as a BUY)
XB.KILL_TYPES = { GRIND = true, DUNGEON = true }

XB.cache = {}     -- itemID -> parsed tooltip, or false (no XP)
XB.auraCache = {} -- spellID -> parsed aura tooltip, or false
XB.active = {}    -- itemID -> {left, stacks, spell, at = GetTime()}
XB.counts = {}    -- itemID -> count in the bags (last scan)
XB.slots = {}     -- itemID -> {bag, slot}
XB.dismissed = {} -- itemID -> GetTime() until which no nudge
XB.aurasOk = false

-- A food's buff is always "Well Fed". Older versions tied whatever aura came up after a meal to the food (Righteous Fury,
-- Find Minerals), and learned recipes as food; the saved link credited that aura with the food's bonus ever after.
local healed
local function heal(s)
  healed = s
  for id, rec in pairs(s) do
    if type(rec) ~= "table" or XB.IsRecipe(nil, rec.name) then s[id] = nil
    elseif rec.kind == "food" and rec.aura ~= nil and rec.aura ~= "Well Fed" then
      rec.spell, rec.aura, rec.left = nil, nil, nil
      if type(rec.src) == "table" and rec.src.dur == "aura" then rec.dur, rec.src.dur = nil, nil end
    end
  end
end

-- DingRushLog.live.xpBuffs[itemID] = {name, item, kind, spell, aura, pct (at full stacks), scope ("kills" | "all"),
-- dur, stacks, setup, cd, count (in the bags), left (seconds still up at logout), raw (#78), seen,
-- src = {field = "tooltip" | "aura" | "known" | "seen"}}.
local function store()
  if not DingRushLog then return nil end
  local l = DingRushLog.live
  if type(l) ~= "table" then l = {}; DingRushLog.live = l end
  l.xpBuffs = type(l.xpBuffs) == "table" and l.xpBuffs or {}
  if healed ~= l.xpBuffs then heal(l.xpBuffs) end
  return l.xpBuffs
end
XB.Store = store

local function inCombat()
  local L = DR.Live
  if L and L.tc and L.InCombat then return L.InCombat() and true or false end -- #182: inside the live tick, its answer
  return (InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and P(UnitAffectingCombat("player"))) or false
end

local function itemName(id)
  local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
  if not n and GetItemInfo then n = GetItemInfo(id) end
  return P(n)
end

local function itemIcon(id)
  return (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)) or (GetItemIcon and GetItemIcon(id)) or nil
end

-- Tooltip text -> {pct, scope, stacks, dur, setup, cd, kind} (nil when it says nothing about experience)
local WORDNUM = { one = 1, two = 2, three = 3, four = 4, five = 5, ten = 10 }
local function numOf(s) return tonumber(s) or WORDNUM[s or ""] end

-- #147: a recipe is no food: its tooltip carries the dish's "experience gained" text, but eating means the dish
-- (itemClass 9 = Recipe; "Recipe: ", "Pattern: " ... names when the class isn't known yet).
local RECIPE_PREFIX = { "Recipe: ", "Pattern: ", "Plans: ", "Formula: ", "Schematic: ", "Design: ", "Manual: " }
function XB.IsRecipe(id, name)
  local inst = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if inst and id then
    local ok, _, _, _, _, _, class = pcall(inst, id)
    if ok and class == 9 then return true end
  end
  if type(name) == "string" then
    for _, p in ipairs(RECIPE_PREFIX) do if name:sub(1, #p) == p then return true end end
  end
  return false
end

-- Reads "increased by 5%", "from kills", "stacking up to 3 times", "for 15 min", "at least 10 sec eating" or "at
-- least one minute" a stack (setup), "(1 Sec Cooldown)". KNOWN fills what a tooltip doesn't say.
function XB.ParseText(lines)
  local parts = {}
  for _, l in ipairs(lines or {}) do
    local t = P(l)
    if type(t) == "string" and t ~= "" then parts[#parts + 1] = t end
  end
  local text = table.concat(parts, " "):lower()
  if not text:find("experience", 1, true) then return nil end
  local r = {}
  local seg = text:match("experience[^%.]-(%d+%.?%d*)%%") or text:match("(%d+%.?%d*)%%[^%.]-experience")
  r.pct = tonumber(seg)
  r.scope = (text:find("from kills", 1, true) or text:find("experience gained from kill", 1, true)
    or text:find("killing", 1, true)) and "kills" or "all"
  r.stacks = numOf(text:match("stack[s]?[^%.]-up to (%w+) times") or text:match("up to (%w+) stacks"))
  local n, unit = text:match("for (%d+) (%a+)")
  n = tonumber(n)
  if n and unit then
    if unit:find("^hour") or unit == "hr" or unit == "hrs" then r.dur = n * 3600
    elseif unit:find("^min") then r.dur = n * 60
    elseif unit:find("^sec") then r.dur = n end
  end
  local sn, su = text:match("at least (%w+) (%a+)")
  sn = numOf(sn)
  if sn and su then
    local per = su:find("^min") and sn * 60 or su:find("^sec") and sn or nil
    if per then r.setup = per * (r.stacks or 1) end
  end
  local cn, cu = text:match("%((%d+) (%a+) cooldown%)")
  cn = tonumber(cn)
  if cn and cu then r.cd = cu:find("^min") and cn * 60 or cu:find("^hour") and cn * 3600 or cn end
  if text:find("well fed", 1, true) or text:find("eating", 1, true) then r.kind = "food"
  elseif text:find("rest", 1, true) then r.kind = "bag" end
  return r
end

-- Tooltip lines of a bag slot: C_TooltipInfo, else the hidden scanner (out of combat).
local scanner
local function slotLines(bag, slot)
  local out = {}
  if C_TooltipInfo and C_TooltipInfo.GetBagItem then
    local ok, data = pcall(C_TooltipInfo.GetBagItem, bag, slot)
    if ok and type(data) == "table" and type(data.lines) == "table" then
      for _, l in ipairs(data.lines) do out[#out + 1] = P(l.leftText) end
      return out
    end
  end
  if inCombat() or not CreateFrame then return out end
  if not scanner then
    scanner = CreateFrame("GameTooltip", "DingRushXPBuffScan", nil, "GameTooltipTemplate")
    if scanner and scanner.SetOwner then scanner:SetOwner(WorldFrame or UIParent, "ANCHOR_NONE") end
  end
  if not (scanner and scanner.SetBagItem) then return out end
  scanner:ClearLines()
  pcall(scanner.SetBagItem, scanner, bag, slot)
  for i = 1, (scanner.NumLines and scanner:NumLines() or 0) do
    local fs = _G["DingRushXPBuffScanTextLeft" .. i]
    out[#out + 1] = fs and P(fs:GetText()) or nil
  end
  return out
end

-- The saved record of an XP-buff item, merged with KNOWN and a parsed tooltip.
function XB:Learn(id, name, parsed, src)
  local s = store()
  if not (s and id) then return nil end
  local rec = s[id] or { item = id, src = {} }
  s[id] = rec
  rec.src = type(rec.src) == "table" and rec.src or {}
  rec.name = name or rec.name
  local k = XB.KNOWN[rec.name or ""]
  for _, f in ipairs({ "kind", "pct", "scope", "dur", "stacks", "setup", "cd", "aura", "spell" }) do
    local v = parsed and parsed[f]
    -- an aura's reading wins over the tooltip, except a food's bonus: Well Fed's numbers are its stats (#78)
    if v ~= nil and (rec.src[f] ~= "aura" or src == "aura" or (f == "pct" and rec.kind == "food")) then
      rec[f], rec.src[f] = v, src
    elseif rec[f] == nil and k and k[f] ~= nil then
      rec[f], rec.src[f] = k[f], "known"
    end
  end
  rec.kind = rec.kind or "item"
  rec.seen = time and time() or nil
  return rec
end

-- Bags
-- #1021: the raw lists' size (a list changed in place moves it), the same food -> list tables, a kept raw count
local function listsLen(t) local n = 0; for _, l in pairs(t) do n = n + 1 + #l end return n end
local function sameLists(a, b, bLen)
  if type(b) ~= "table" or listsLen(a) ~= bLen then return false end
  for k, v in pairs(a) do if b[k] ~= v then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end
local function sameRaw(r, list, rawN)
  if type(r) ~= "table" then return false end
  for _, ri in ipairs(list) do if r[ri] ~= (rawN[ri] or 0) then return false end end
  for k in pairs(r) do
    local inList = false
    for _, ri in ipairs(list) do if ri == k then inList = true break end end
    if not inList then return false end
  end
  return true
end

function XB:ScanBags()
  if inCombat() then return end
  local info = C_Container and C_Container.GetContainerItemInfo
  local nslots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  if not (info and nslots) then return end
  local spellOf = (C_Item and C_Item.GetItemSpell) or GetItemSpell
  local counts, slots = {}, {}
  local rawOf, rawN = XB.RawLists(), {}   -- #78: what each XP food is cooked from
  local rawSet = sameLists(rawOf, self.rawOf, self.rawLen) and self.rawSet or nil -- #1021: kept while the lists are
  if not rawSet then
    rawSet = {}
    for _, list in pairs(rawOf) do for _, r in ipairs(list) do rawSet[r] = true end end
  end
  self.rawOf, self.rawLen = rawOf, listsLen(rawOf)
  for _, e in ipairs(DR.Bags(4)) do -- #1021: the shared bags snapshot (a slot read makes a table)
    local bag, slot, it = e.bag, e.slot, e.info
    do
      local id = type(it) == "table" and P(it.itemID) or nil
      if id and rawSet[id] then rawN[id] = (rawN[id] or 0) + (P(it.stackCount) or 1) end
      if id then
        local c = self.cache[id]
        if c == nil then
          local name = itemName(id) or (type(it.hyperlink) == "string" and it.hyperlink:match("%[(.-)%]")) or nil
          local usable = ((spellOf and spellOf(id)) or XB.KNOWN[name or ""]) and not XB.IsRecipe(id, name)
          local lines = usable and slotLines(bag, slot) or {}
          local parsed = #lines > 0 and XB.ParseText(lines) or nil
          if not parsed and XB.KNOWN[name or ""] then parsed = {} end
          if parsed then self:Learn(id, name, parsed, "tooltip"); c = true else c = false end
          if #lines > 0 or not usable then self.cache[id] = c end -- no tooltip yet: try again next scan
        end
        if c then
          counts[id] = (counts[id] or 0) + (P(it.stackCount) or 1)
          slots[id] = slots[id] or { bag = bag, slot = slot }
        end
      end
    end
  end
  local s = store()
  -- food eaten by hand: a stack of XP food went down, so a Well Fed in the next minute is its own
  for id, n in pairs(self.counts or {}) do
    local rec = s and s[id]
    if rec and rec.kind == "food" and (counts[id] or 0) < n and not (self.used and self.used.item == id
      and GetTime() - self.used.t <= XB.USE_WINDOW.food) then
      self.used = { item = id, t = GetTime(), kind = "food" }
    end
  end
  self.counts, self.slots, self.raw, self.rawSet = counts, slots, rawN, rawSet
  for id, rec in pairs(s or {}) do
    rec.count = counts[id] or 0
    local list = rawOf[id]
    if list and not sameRaw(rec.raw, list, rawN) then -- #78: the raw this food is cooked from, as counted now
      local r = {}
      for _, ri in ipairs(list) do r[ri] = rawN[ri] or 0 end
      rec.raw = r
    end
    if counts[id] then
      local cdf = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
      if cdf then
        local okc, st, dur = pcall(cdf, id)
        st, dur = okc and P(st) or nil, okc and P(dur) or nil
        if type(dur) == "number" and dur > 1.5 then rec.cd = max(tonumber(rec.cd) or 0, floor(dur + 0.5)); rec.src.cd = "seen" end
      end
    end
  end
end

-- Seconds until the item can be used again (0 = ready, nil = unknown).
function XB:Cooldown(id)
  local cdf = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
  if not cdf then return nil end
  local ok, st, dur = pcall(cdf, id)
  st, dur = ok and P(st) or nil, ok and P(dur) or nil
  if type(st) ~= "number" or type(dur) ~= "number" then return nil end
  if st <= 0 or dur <= 1.5 then return 0 end -- the global cooldown doesn't count
  return max(0, st + dur - GetTime())
end

-- Auras
local function auraLines(a, i)
  local out = {}
  local TI = C_TooltipInfo
  local data
  if TI and TI.GetUnitBuffByAuraInstanceID and a.auraInstanceID then
    local ok, d = pcall(TI.GetUnitBuffByAuraInstanceID, "player", a.auraInstanceID)
    if ok then data = d end
  end
  if not data and TI and TI.GetUnitAura then
    local ok, d = pcall(TI.GetUnitAura, "player", i, "HELPFUL")
    if ok then data = d end
  end
  if type(data) == "table" and type(data.lines) == "table" then
    for _, l in ipairs(data.lines) do out[#out + 1] = P(l.leftText) end
  end
  return out
end

-- The item an XP aura comes from: by spell, by the item just used (our button, or a food stack
-- that went down), by an aura tooltip that names an XP bonus of the same kind, by KNOWN's aura
-- name (not for a plain "Well Fed": any food gives that one).
function XB:ItemForAura(spell, name, parsed)
  local s = store() or {}
  -- new #131: a plain "Well Fed" in the food window is the food just eaten, before any spell match: every food
  -- shares that spell, so the spell would hand it to the first food that learned it
  local u0 = self.used
  if name == "Well Fed" and u0 and u0.kind == "food" and GetTime() - u0.t <= XB.USE_WINDOW.food then
    local r0 = s[u0.item]
    if r0 and r0.kind == "food" then return u0.item end
  end
  for id, rec in pairs(s) do if rec.spell and rec.spell == spell then return id end end
  local u = self.used
  if u and GetTime() - u.t <= (XB.USE_WINDOW[u.kind] or 120) then
    local rec = s[u.item]
    local k = rec and XB.KNOWN[rec.name or ""]
    -- With no aura known yet, the aura's own tooltip has to name an XP bonus (#147: a Righteous Fury cast just
    -- after eating is not the food's); a plain "Well Fed" in the window of a food stack going down is its (new #131)
    local fed = u.kind == "food" and rec and rec.kind == "food" and name == "Well Fed"
    if rec and (fed or (rec.aura == nil and parsed and parsed.pct) or rec.aura == name or (k and k.aura == name)) then return u.item end
  end
  for id, rec in pairs(s) do
    local k = XB.KNOWN[rec.name or ""]
    if (self.counts[id] or 0) > 0 then
      if parsed and parsed.pct and rec.kind == "food" and name == (rec.aura or (k and k.aura)) then return id end
      if name ~= "Well Fed" and (rec.aura == name or (k and (k.aura == name or k.spell == spell))) then return id end
    end
  end
  return nil
end

function XB:ScanAuras()
  if inCombat() or DR.U.aurasSecret() or not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return end
  local now = GetTime()
  local seen, sit = {}, nil
  for i = 1, 40 do
    if DR.U.aurasSecret(i, "HELPFUL") then return end -- #851: a secret moment keeps the known state
    local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
    if not ok then
      if not DR.U.secretErr(a) then self.aurasOk = false end
      return
    end
    if type(a) ~= "table" then break end
    local spell, name = P(a.spellId), P(a.name)
    if name == "Welcoming Campfire" then -- new #131: the campfire's sit timer (ScanFire's, the same pass)
      local exp = P(a.expirationTime)
      sit = { left = (type(exp) == "number" and exp > 0) and max(0, exp - now) or nil, at = now }
    end
    if spell and name then
      local parsed = self.auraCache[spell]
      if parsed == nil then
        local lines = auraLines(a, i)
        parsed = #lines > 0 and XB.ParseText(lines) or false
        -- an XP aura is read again each scan (its number grows with the stacks); the rest once
        if #lines > 0 and not parsed then self.auraCache[spell] = false end
      end
      local id = self:ItemForAura(spell, name, parsed or nil)
      local prec = id and (store() or {})[id]
      if id and not parsed and type(a.points) == "table" and not (prec and prec.kind == "food") and name ~= "Well Fed" then
        -- no text: an XP aura of a known item with one number in its points is the bonus now (not a food's
        -- Well Fed: its first number is the stat it gives, #78)
        local v = P(a.points[1])
        if type(v) == "number" and v > 0 and v < 100 then parsed = { pct = v } end
      end
      if id then
        seen[id] = true
        local rec = (store() or {})[id]
        local stacks = max(1, P(a.applications) or 1)
        local exp, dur = P(a.expirationTime), P(a.duration)
        local left = (type(exp) == "number" and exp > 0) and max(0, exp - now) or nil
        local old = self.active[id]
        self.active[id] = { left = left, stacks = stacks, spell = spell, at = now }
        if rec then
          rec.spell, rec.aura = spell, name
          if type(dur) == "number" and dur > 0 then rec.dur, rec.src.dur = floor(dur + 0.5), "aura" end
          if stacks > (tonumber(rec.stacks) or 1) then rec.stacks, rec.src.stacks = stacks, "aura" end
          local pctNow = parsed and parsed.pct
          if pctNow then
            local full = (tonumber(rec.stacks) or 1)
            local v = floor(pctNow * full / stacks * 100 + 0.5) / 100
            rec.pct, rec.src.pct = (v == floor(v)) and floor(v) or v, "aura"
            if parsed.scope then rec.scope, rec.src.scope = parsed.scope, "aura" end
          end
          local u = self.used
          if u and u.button and u.item == id and not old then -- first stack after a click: the setup it took
            local took = now - u.t
            if took >= 3 and took <= 600 then
              rec.setup, rec.src.setup = floor(took * (tonumber(rec.stacks) or 1) / stacks + 0.5), "seen"
            end
          end
          -- the "xb" record when the buff is applied or gains a stack: spell, item, pct now, scope, dur, stacks,
          -- max stacks, setup, cooldown, pct at full stacks, aura name
          if not old or stacks > (old.stacks or 1) then
            DR:Rec("xb", spell, id, pctNow or (rec.pct and rec.pct * stacks / (tonumber(rec.stacks) or 1)), rec.scope,
              rec.dur, stacks, rec.stacks, rec.setup, rec.cd, rec.pct, name)
            if DR.AdviceHit then DR:AdviceHit("item", id) end
          end
        end
      end
    end
  end
  for id in pairs(self.active) do if not seen[id] then self.active[id] = nil end end
  self:ScanFire(now, sit)
  self.aurasOk = true
end

-- The campfire's buff, UNVERIFIED (frames and the log, no tooltip read): sitting near a Basic Campfire (Questie object 460003) puts
-- up "Welcoming Campfire", then "The Great Outdoors" pays "Boosted Rest". Effect, length and radius are unknown: the offer says so,
-- and the aura's numbers are saved (DingRushLog.live.boostedRest).
XB.FIRE_YD = 30
function XB:ScanFire(now, sit)
  local rest
  for i = 1, 40 do
    if DR.U.aurasSecret(i, "HARMFUL") then return end
    local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HARMFUL")
    if not ok and DR.U.secretErr(a) then return end
    if not ok or type(a) ~= "table" then break end
    if P(a.name) == "Boosted Rest" then
      local exp, dur = P(a.expirationTime), P(a.duration)
      rest = { left = (type(exp) == "number" and exp > 0) and max(0, exp - now) or nil, spell = P(a.spellId), at = now }
      local live = type(DingRushLog) == "table" and DingRushLog.live
      if type(live) == "table" then
        live.boostedRest = { spell = rest.spell, dur = type(dur) == "number" and dur > 0 and floor(dur + 0.5) or nil,
          seen = time and time() or 0 }
      end
    end
  end
  self.sit, self.boosted = sit, rest
  if rest then
    self.fireDone = now
    if DR.AdviceDone then DR:AdviceDone("xpbuff:fire", "followed") end -- (session only: a /reload offers it again)
  end
end

-- The campfire offer (the tip row): sit still while the timer runs, or sit by a fire for it. Not while Boosted Rest is up
-- (seen up: not again for an hour), in combat, or when the player pressed the X on it.
local FIRE_KEY = "xpbuff:fire"
function XB:FireOffer(Nav)
  if inCombat() or not self.aurasOk or self.boosted then return nil end
  local now = GetTime()
  if self.fireDone and now - self.fireDone < 3600 then return nil end
  if DR.AdviceRefused and DR.AdviceRefused(FIRE_KEY) then return nil end
  local text
  if self.sit then
    local s = self.sit.left and (self.sit.left - (now - self.sit.at)) or nil
    text = (s and s > 1) and format("Stay by the campfire about %d s more for Boosted Rest", floor(s + 0.5))
      or "Stay by the campfire for Boosted Rest"
  else
    local C = DR.Craft
    local N = DR.Nav
    local near = false
    if C and C.Stations and N and N.Vector then
      for _, st in ipairs(C.Stations("Basic Campfire") or {}) do
        local d = N.Vector(st.map, st.x, st.y)
        if d and d <= XB.FIRE_YD then near = true break end
      end
    end
    if not near then return nil end
    text = "Campfire here: sit about a minute for Boosted Rest (an XP bonus; not verified)"
  end
  if DR.Advice then pcall(DR.Advice, DR, "xpbuff", FIRE_KEY, text, nil) end
  return { text = text, key = FIRE_KEY }
end

-- Seconds left on the item's buff now (0 = not up), stacks, or nil when auras can't be read.
function XB:Left(id)
  if not self.aurasOk then return nil end
  local a = self.active[id]
  if not a then return 0, 0 end
  if not a.left then return math.huge, a.stacks end
  return max(0, a.left - (GetTime() - a.at)), a.stacks
end

-- #607: the XP bonus % of the buffs up now that count for a kill (scope "kills" or "all"; quest = true: "all" only),
-- summed at their stacks now; 0 for none, nil when auras can't be read. The k record's xpbuff field.
function XB:BonusPct(quest)
  if not self.aurasOk then return nil end
  local st, sum, now = store() or {}, 0, GetTime()
  for id, a in pairs(self.active) do
    local rec = st[id]
    local full = type(rec) == "table" and tonumber(rec.pct)
    local up = not a.left or a.left - (now - (a.at or now)) > 0
    if full and up and (rec.scope == "all" or (not quest and rec.scope == "kills")) then
      sum = sum + full * (tonumber(a.stacks) or 1) / (tonumber(rec.stacks) or 1)
    end
  end
  local pct = floor(sum * 100 + 0.5) / 100
  return pct == floor(pct) and floor(pct) or pct -- (5.5: a whole 7, not 7.0, in the k record)
end

XB._.P, XB._.store, XB._.inCombat, XB._.itemName = P, store, inCombat, itemName
XB._.itemIcon = itemIcon
