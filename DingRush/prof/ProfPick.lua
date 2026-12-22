-- DingRush: which professions to learn, and the gathering tool or fishing pole to buy (#105): town errands for
-- the class's profession pair (less the alts'), First Aid and Fishing, a missing tool, a pole upgrade that pays.
local _, DR = ...

local P = {}
DR.ProfPick = P

local format, tonumber, type, pairs, ipairs, pcall = string.format, tonumber, type, pairs, ipairs, pcall

P.TOOLS = {
  Skinning = { item = 7005, name = "Skinning Knife", spells = { 8613, 8617, 8618, 10768 },
    subs = { "skinning", "leatherworking supplies" } },
  Mining = { item = 2901, name = "Mining Pick", spells = { 2575, 2576, 3564, 10248 }, subs = { "mining" } },
  Fishing = { item = 6256, name = "Fishing Pole", spells = { 7620, 7731, 7732, 18248 }, subs = { "fish" } },
}
local GENERAL = { "general" }

local PRIMARY = { Blacksmithing = true, Mining = true, Tailoring = true, Enchanting = true, Herbalism = true,
  Skinning = true, Alchemy = true, Leatherworking = true, Engineering = true }
-- a gatherer and the crafter that uses what it gathers, then how well each class takes them (0-3)
local PAIRS = { { "Skinning", "Leatherworking" }, { "Mining", "Blacksmithing" }, { "Mining", "Engineering" },
  { "Herbalism", "Alchemy" }, { "Tailoring", "Enchanting" } }
local FIT = {
  HUNTER = { 3, 1, 2, 1, 0 }, ROGUE = { 3, 1, 2, 1, 0 }, WARRIOR = { 2, 3, 1, 0, 0 }, PALADIN = { 1, 3, 1, 1, 0 },
  SHAMAN = { 2, 2, 1, 2, 0 }, DRUID = { 3, 0, 0, 3, 1 }, PRIEST = { 0, 0, 0, 2, 3 }, MAGE = { 0, 0, 1, 1, 3 },
  WARLOCK = { 0, 0, 1, 1, 3 },
}
local DEFAULT_FIT = { 1, 1, 1, 1, 1 }
-- #261: registered as ProfPick; WANT_BONUS is more than any class fit (3 x 3): you asked for it
P.K = { ALT_PENALTY = 2, WANT_BONUS = 10 }
P.MIN_LEVEL = 5

local plain = DR.Plain

local function db() return type(DingRushDB) == "table" and DingRushDB or nil end

-- The class token of the character ("HUNTER").
local function classFile()
  if not UnitClass then return nil end
  local ok, _, file = pcall(UnitClass, "player")
  file = ok and plain(file) or nil
  return type(file) == "string" and file:upper() or nil
end

-- Writes this character's primary professions to DingRushDB.chars, where the other characters read them (each
-- character on login and when its skills change).
function P.Remember(profs, level)
  local d = db()
  if not (d and DR.CharKey) then return end
  local names = {}
  for _, p in ipairs(profs or {}) do if type(p) == "table" and PRIMARY[p.name] then names[#names + 1] = p.name end end
  if type(d.chars) ~= "table" then d.chars = {} end
  local key = DR.CharKey()
  local old = d.chars[key]
  local same = type(old) == "table" and type(old.profs) == "table" and #old.profs == #names and old.class == classFile()
  if same then for i, n in ipairs(names) do if old.profs[i] ~= n then same = false end end end
  if same then return end
  -- #174: update in place; the roster fields DR.Bank:Remember wrote (name, tag, world, faction, ...) stay
  local c = type(old) == "table" and old or {}
  c.class, c.level, c.profs, c.t = classFile(), tonumber(level), names, time and time() or 0
  d.chars[key] = c
end

-- {[profession] = character key} for the other characters' primary professions.
local function altHas(me)
  local have = {}
  local d = db()
  for key, c in pairs(d and type(d.chars) == "table" and d.chars or {}) do
    if key ~= me and type(c) == "table" and type(c.profs) == "table" then
      for _, n in ipairs(c.profs) do have[n] = key end
    end
  end
  return have
end

-- The profession to learn next: {prof, partner, pair, why, score} or nil (two primary professions, or ones outside every
-- pair). known: names; class: token; alts: {[profession] = character key}. Score: class fit x 3, K.WANT_BONUS per ticked
-- profession, less K.ALT_PENALTY per one an alt has (an unticked one is out).
function P.Recommend(class, known, alts)
  local mine, n = {}, 0
  local ticked = DR.Pref and DR.Pref("profs") or {}
  for _, name in ipairs(known or {}) do if PRIMARY[name] and not mine[name] then mine[name] = true; n = n + 1 end end
  if n >= 2 then return nil end
  alts = alts or {}
  local fit = FIT[class] or DEFAULT_FIT
  local best, bestScore
  for i, pair in ipairs(PAIRS) do
    local ok = true
    for name in pairs(mine) do if name ~= pair[1] and name ~= pair[2] then ok = false end end
    for _, name in ipairs(pair) do
      if not mine[name] and DR.ProfWanted and not DR.ProfWanted(name) then ok = false end
    end
    if ok then
      local score = fit[i] * 3
      for _, name in ipairs(pair) do if ticked[name] == true then score = score + P.K.WANT_BONUS end end
      for _, name in ipairs(pair) do if alts[name] then score = score - P.K.ALT_PENALTY end end
      if not bestScore or score > bestScore then best, bestScore = pair, score end
    end
  end
  if not best then return nil end
  local prof, partner
  if mine[best[1]] then prof, partner = best[2], best[1]
  elseif mine[best[2]] then prof, partner = best[1], best[2]
  else prof, partner = best[1], best[2] end
  local why
  if mine[partner] then why = format("goes with your %s", partner)
  else why = format("%s and %s fit a %s", best[1], best[2], (class or "character"):lower()) end
  local taken = {}
  for _, name in ipairs(best) do if alts[name] then taken[#taken + 1] = name end end
  if not mine[partner] and next(alts) and #taken == 0 then why = why .. ", no other character has them" end
  return { prof = prof, partner = partner, pair = best, why = why, score = bestScore }
end

-- Is the tool in the bags or worn?
local function haveItem(id)
  local f = C_Item and C_Item.GetItemCount or GetItemCount
  if f then
    local ok, c = pcall(f, id)
    c = ok and plain(c) or nil
    if type(c) == "number" and c > 0 then return true end
  end
  if IsEquippedItem then
    local ok, v = pcall(IsEquippedItem, id)
    if ok and plain(v) == true then return true end
  end
  return false
end

-- true / false when a known rank spell says whether the skill can be used now (Forever may not ask for the tool: no
-- nag then), nil when none is known or there is no API: then the bags decide.
local function usableWithout(tool)
  if not IsPlayerSpell then return nil end
  for _, id in ipairs(tool.spells) do
    local okK, known = pcall(IsPlayerSpell, id)
    if okK and plain(known) == true then
      local usable
      if C_Spell and C_Spell.IsSpellUsable then
        local ok, u = pcall(C_Spell.IsSpellUsable, id)
        if ok then usable = plain(u) end
      elseif IsUsableSpell then
        local ok, u = pcall(IsUsableSpell, id)
        if ok then usable = plain(u) end
      end
      if usable == true or usable == false then return usable end
    end
  end
  return nil
end

-- #151: any fishing pole (Fishing's OwnedPole: equipped, bags, bank), else Fishing above 1 (p: the profession row)
local function ownsPole(p)
  local F = DR.Fishing
  if F and F.OwnedPole then
    local ok, own = pcall(F.OwnedPole)
    if ok and own then return true end
  end
  return type(p) == "table" and (tonumber(p.rank) or 0) > 1
end
P.OwnsPole = ownsPole

-- The tool of a gathering profession when it is missing, else nil. p: the profession row ({name, rank}).
function P.ToolMissing(prof, p)
  local tool = P.TOOLS[prof]
  if not tool or haveItem(tool.item) then return nil end
  if prof == "Fishing" and ownsPole(p) then return nil end
  if usableWithout(tool) == true then return nil end
  return tool
end

function P.IsTool(id)
  for _, t in pairs(P.TOOLS) do if t.item == id then return true end end
  local F = DR.Fishing
  if F and F.IsPole then local ok, v = pcall(F.IsPole, id) return ok and v == true end -- #152: every pole
  return false
end

-- A merchant read says: true (sells it), false (a full read that includes tools, without it), nil.
local function seen(npc, item)
  local d = db()
  local m = d and type(d.offers) == "table" and type(d.offers.merchants) == "table" and d.offers.merchants[npc]
  if type(m) ~= "table" then return nil end
  if type(m.items) == "table" and m.items[item] ~= nil then return true end
  if m.full and m.tools then return false end
  return nil
end

local function subHas(n, pats)
  local sub = (type(n.trainer) == "string" and n.trainer) or (type(n.sub) == "string" and n.sub) or ""
  if sub == "" then return false end
  sub = sub:lower()
  for _, p in ipairs(pats) do if sub:find(p, 1, true) then return true end end
  return false
end

-- function(n) over the services index: the vendors that sell tool: a merchant seen selling it (a full read without it
-- is out), else a subname fit ("Mining Supplier"), else general goods only when no vendor of `list` (the map's) fits.
function P.ToolMatch(tool, list)
  local tier1
  for _, n in ipairs(list or {}) do
    if n.vendor then
      local s = seen(n.id, tool.item)
      if s == true or (s == nil and subHas(n, tool.subs)) then tier1 = true; break end
    end
  end
  return function(n)
    if not n.vendor then return false end
    local s = seen(n.id, tool.item)
    if s ~= nil then return s end
    if subHas(n, tool.subs) then return true end
    return not tier1 and subHas(n, GENERAL)
  end
end

-- #152: function(n) over the services index: the vendors that sell pole item id: a merchant read decides, else
-- QuestieDB's vendor list (Fishing's Vendors); neither: none (a subname doesn't say which poles it sells)
function P.PoleMatch(id)
  local F, set = DR.Fishing, nil
  local ok, list = pcall(function() return F and F.Vendors and F:Vendors(id) end)
  if ok and type(list) == "table" then
    for _, v in ipairs(list) do if v.id then set = set or {}; set[v.id] = true end end
  end
  return function(n)
    if not n.vendor then return false end
    local s = seen(n.id, id)
    if s ~= nil then return s end
    return set ~= nil and set[n.id] == true
  end
end

-- The professions a character still picks up, in order: the recommended pair's missing ones, then First Aid and Fishing
-- (P.SECONDARY) while below P.SETUP_MAX, and a secondary one chosen in the settings (P.CHOSEN) at any level. {{prof, why, primary}}; none with professions off.
P.SECONDARY = { "First Aid", "Fishing" }
P.CHOSEN = { "First Aid", "Cooking", "Fishing" }
P.SETUP_MAX = 20
P.SECONDARY_WHY = { ["First Aid"] = "bandages heal between fights for the cloth you loot",
  Fishing = "food on the road, and fishing spots on the way", Cooking = "Well Fed food from the meat you loot" }
function P.ToLearn(profs, class, level)
  local out, known, mine = {}, {}, {}
  for _, p in ipairs(profs or {}) do
    if type(p) == "table" and p.name then known[#known + 1] = p.name; mine[p.name] = true end
  end
  if DR.Pref and DR.Pref("professions") == false then return out end
  local ticked = DR.Pref and DR.Pref("profs") or {}
  local me = DR.CharKey and DR.CharKey() or "?"
  local r = P.Recommend(class or classFile(), known, altHas(me))
  if r then
    out[#out + 1] = { prof = r.prof, why = "recommended: " .. r.why, primary = true }
    if not mine[r.partner] and r.partner ~= r.prof then
      out[#out + 1] = { prof = r.partner, why = "recommended: " .. r.why, primary = true }
    end
  end
  local low = (tonumber(level) or 0) < P.SETUP_MAX
  local default = {}
  for _, name in ipairs(P.SECONDARY) do default[name] = true end
  for _, name in ipairs(P.CHOSEN) do
    local want = ticked[name] == true or (low and default[name] and (not DR.ProfWanted or DR.ProfWanted(name)))
    if not mine[name] and want then
      out[#out + 1] = { prof = name, why = P.SECONDARY_WHY[name] }
    end
  end
  return out
end

-- The errands for the town tick: {kind, what, detail, prof, tool, match (tool and pole errands), learn, worth (a pole's
-- value in seconds: caps the detour the town tick takes for it)}.
function P.Errands(profs, level, list, class)
  local out = {}
  for _, p in ipairs(profs or {}) do
    if type(p) == "table" and p.name then
      local tool = P.ToolMissing(p.name, p)
      if tool then
        out[#out + 1] = { kind = "tool:" .. p.name, tool = tool.name, prof = p.name,
          what = "Buy a " .. tool.name, detail = p.name .. " needs one", match = P.ToolMatch(tool, list) }
      elseif p.name == "Fishing" and DR.Fishing and DR.Fishing.PoleUpgrade then
        local ok, up = pcall(DR.Fishing.PoleUpgrade, level)
        if ok and type(up) == "table" then -- #152
          out[#out + 1] = { kind = "pole:" .. up.id, prof = p.name, what = format("Buy a %s (+%d)", up.name, up.bonus),
            detail = format("saves ~%d min of fishing", math.max(1, math.floor(up.saveSec / 60 + 0.5))),
            match = P.PoleMatch(up.id), worth = up.worth }
        elseif not ok and DR.Error then DR:Error("pole upgrade", up) end
      end
    end
  end
  if (tonumber(level) or 0) >= P.MIN_LEVEL then
    -- #148: the pair's both professions for a fresh character, First Aid and Fishing while low
    for _, e in ipairs(P.ToLearn(profs, class, level)) do
      out[#out + 1] = { kind = "learn:" .. e.prof, learn = e.prof, prof = e.prof,
        what = "Learn " .. e.prof, detail = e.why or "" }
    end
  end
  return out
end
