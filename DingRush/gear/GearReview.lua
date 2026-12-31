-- DingRush gear review (#115 items 12, 13): the gear advice in the bags, from everything the character owns.
-- Worn, bags and the bank as last seen (DingRushDB.stock[CharKey].bankGear). Live:ScanGear calls GR.Scan once per scan;
-- Live:ItemAdviceNow calls GR.Pre before its own marks and GR.Post on Live:GearSellAdvice's. #385: each talent group's worn set stays.

local _, DR = ...
local GR = {}
DR.GearReview = GR
GR._ = {} -- locals shared with gear/Review.lua

local format, floor, max, min = string.format, math.floor, math.max, math.min
local type, tonumber, tostring, pairs, ipairs, pcall = type, tonumber, tostring, pairs, ipairs, pcall
local tsort = table.sort

-- the same margin as Live's upgrade rule (the Gear page's, #387)
local function margin()
  local L = DR.Live
  return L and L.GearMargin and L.GearMargin() or 1.10
end
local function gs() return DR.GearSettings end
GR.K = { SOON_LEVELS = 2, ROWS = 40, TIP_LEVELS = 2, MEM_DAYS = 30, MEM_SAME = 0.75 }

local function plain(v) if DR.Plain then return DR.Plain(v) end return v end
local function liveCall() return DR.Live end

-- Reading items
-- "item:12345:0:0:0:0:0:0:0" cut from a link (the suffix stays in it); nil for anything else
local function itemString(x)
  if type(x) == "number" then return "item:" .. x end
  return type(x) == "string" and x:match("(item:[%-%d:]+)") or nil
end
GR.ItemString = itemString

-- the copies of one item are the same id and the same random suffix
local function copyKey(str)
  local id = tostring(str or ""):match("^item:(%d+)")
  if not id then return nil end
  return id .. ":" .. DR.RollOf(str)
end

local function idOf(str) return tonumber(tostring(str or ""):match("^item:(%d+)")) end

-- An item string's facts never change once the client has them: cached (a banked piece is asked about once).
local infoCache, instantCache = {}, {}
-- name, quality, item level, required level, equip location of an item (link, string or id)
local function ginfo(x)
  local c = infoCache[x]
  if c then return c[1], c[2], c[3], c[4], c[5] end
  local f = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
  if not f then return nil end
  local ok, name, _, q, ilvl, req, _, _, _, loc = pcall(f, x)
  if not ok then return nil end
  name = plain(name)
  if type(name) ~= "string" then return nil end
  local r = { name, tonumber(plain(q)), tonumber(plain(ilvl)), tonumber(plain(req)), type(loc) == "string" and loc or nil }
  if type(x) == "string" then infoCache[x] = r end
  return r[1], r[2], r[3], r[4], r[5]
end

-- classID, subclassID, equipLoc
local function instant(x)
  local c = instantCache[x]
  if c then return c[1], c[2], c[3] end
  local f = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
  if not f then return nil end
  local ok, _, _, _, loc, _, classID, sub = pcall(f, x)
  if not ok then return nil end
  local r = { tonumber(plain(classID)), tonumber(plain(sub)), type(loc) == "string" and loc or nil }
  if type(x) == "string" and r[1] then instantCache[x] = r end
  return r[1], r[2], r[3]
end

local statCache = {}
GR.statCache = statCache
-- the stats of an item string (cached once the client has them: a table with something in it)
local function statsOf(str)
  if not str then return nil end
  local c = statCache[str]
  if c then return c end
  local t = DR.ItemStats(str)
  if t and next(t) ~= nil then statCache[str] = t return t end
  return nil
end
GR.StatsOf = statsOf

local function myClass()
  local ok, _, file = pcall(UnitClass, "player")
  return ok and type(plain(file)) == "string" and plain(file):upper() or nil
end

local myLevel = DR.U.level

-- slot groups: what competes for the same place. Rings and trinkets are two slots; one-hand weapons are two for a
-- class that dual wields. word: what the tooltip calls it.
local DUAL = { WARRIOR = true, ROGUE = true, HUNTER = true, SHAMAN = true }
local GROUPS = {
  INVTYPE_HEAD = { "head", 1, "head" }, INVTYPE_NECK = { "neck", 1, "neck" }, INVTYPE_SHOULDER = { "shoulder", 1, "shoulders" },
  INVTYPE_CHEST = { "chest", 1, "chest" }, INVTYPE_ROBE = { "chest", 1, "chest" }, INVTYPE_WAIST = { "waist", 1, "belt" },
  INVTYPE_LEGS = { "legs", 1, "legs" }, INVTYPE_FEET = { "feet", 1, "boots" }, INVTYPE_WRIST = { "wrist", 1, "wrists" },
  INVTYPE_HAND = { "hands", 1, "gloves" }, INVTYPE_FINGER = { "ring", 2, "rings" }, INVTYPE_TRINKET = { "trinket", 2, "trinkets" },
  INVTYPE_CLOAK = { "cloak", 1, "cloak" }, INVTYPE_WEAPON = { "weapon", "dual", "one-hand weapons" },
  INVTYPE_WEAPONMAINHAND = { "weapon", "dual", "one-hand weapons" }, INVTYPE_WEAPONOFFHAND = { "weapon", "dual", "one-hand weapons" },
  INVTYPE_2HWEAPON = { "2h", 1, "two-hander" }, INVTYPE_SHIELD = { "offhand", 1, "shield" },
  INVTYPE_HOLDABLE = { "offhand", 1, "off-hand" }, INVTYPE_RANGED = { "ranged", 1, "ranged weapon" },
  INVTYPE_RANGEDRIGHT = { "ranged", 1, "ranged weapon" }, INVTYPE_THROWN = { "ranged", 1, "ranged weapon" },
  INVTYPE_RELIC = { "ranged", 1, "relic" },
}
local SLOT_WORD = DR.Names.INV_WORD
local function groupOf(loc, cls)
  local g = GROUPS[loc]
  if not g then return nil end
  local cap = g[2]
  if cap == "dual" then cap = DUAL[cls or ""] and 2 or 1 end
  return g[1], cap, g[3]
end

local SKIP_LOOKS = { INVTYPE_BODY = true, INVTYPE_TABARD = true }

local function money(c)
  local N = DR.Nav
  return (N and N.FmtMoney and N.FmtMoney(c)) or (tostring(c) .. "c")
end

---------------------------------------------------------------------------
-- what you own
---------------------------------------------------------------------------
local function mine()
  if type(DingRushDB) ~= "table" or type(DingRushDB.stock) ~= "table" or not DR.CharKey then return nil end
  local ok, key = pcall(DR.CharKey)
  local e = ok and DingRushDB.stock[key]
  return type(e) == "table" and e or nil
end

-- The bank's weapons and armour as last seen: {{id, str, bound}}, each capped by what GetItemCount still counts in the
-- bank (with and without it, as Chain.Held does), so a moment-old snapshot never holds a piece you just took out.
function GR.BankGear()
  local e = mine()
  local list = e and type(e.bankGear) == "table" and e.bankGear or {}
  local count = (C_Item and C_Item.GetItemCount) or _G.GetItemCount
  if not count then return list end
  local out, left = {}, {}
  for _, b in ipairs(list) do
    local id = b.id
    if left[id] == nil then
      local ok1, all = pcall(count, id, true)
      local ok2, inBags = pcall(count, id)
      left[id] = (ok1 and ok2) and max(0, (tonumber(plain(all)) or 0) - (tonumber(plain(inBags)) or 0)) or 1000
    end
    if left[id] > 0 then
      left[id] = left[id] - 1
      out[#out + 1] = b
    end
  end
  return out
end

-- is a bank / worn piece one you can wear now (class, level; plate at 40 and mail at 40 count as not yet)
local ARMOR_AT_40 = { HUNTER = 3, SHAMAN = 3, WARRIOR = 4, PALADIN = 4 }
local function wearLevel(L, str)
  local classID, sub = instant(str)
  local _, _, _, req = ginfo(str)
  local cls = myClass()
  if L and L.ClassCanUse and L:ClassCanUse(classID, sub) == false then return nil, "class" end
  req = req or 0
  if classID == 4 and cls and ARMOR_AT_40[cls] == sub then req = max(req, 40) end
  return req
end

---------------------------------------------------------------------------
-- talent groups and the memory of what each one wore (#385)
---------------------------------------------------------------------------
local function numGroups() return DR.Talents.Groups() end
local function activeGroup() return DR.Talents.Group() end
local function mainGroup() return (DR.GearBuild.Group()) end -- the main set's: the picked build's (#1415), else the one in use
local function treeOf(group) return (DR.Talents.Tree(group)) end

local function roleOfTree(tree)
  local RW = DR.RoleWait
  if not (RW and RW.SpecRoles and tree) then return nil end
  local ok, rs = pcall(RW.SpecRoles, myClass(), tree)
  if not (ok and type(rs) == "table") then return nil end
  local role, n
  for r in pairs(rs) do role, n = r, (n or 0) + 1 end
  if n ~= 1 then return nil end
  if role == "tank" or role == "healer" or role == "dps" then return role end
  return nil
end

-- The other spec's name (the talent tree's own capitals) and its group when the client has two. Else the profile's off.
local function offName()
  if numGroups() >= 2 then
    local other = 3 - mainGroup()
    local tree = treeOf(other)
    if type(tree) == "string" and tree ~= "" then return tree:gsub("_", " "), other end
  end
  local D = DR.Dungeon
  local okC, c = pcall(function() return D and D.Char and D.Char() end)
  c = okC and type(c) == "table" and c or nil
  local off = c and type(c.off) == "string" and c.off ~= "" and c.off ~= c.spec and c.off or nil
  return off and off:gsub("_", " ") or nil, nil
end

-- #1290: list ("Heal, Off Heal") names only sets of the second spec while no gear is kept for it: its tree ("Holy"), the
-- tooltip's word for it ("Heal") or its role, when the talents in use have another.
local ROLE_SETS = { tank = { "tank" }, healer = { "heal", "healer", "healing" }, dps = { "dps", "damage" } }
function GR.DroppedSets(list)
  local off = gs() and not gs().SpecKept(2) and offName()
  if not off then return false end
  off = off:lower()
  local words, role = { [off] = true }, roleOfTree(off)
  for _, s in ipairs(DR.Names.SPECS[myClass() or ""] or {}) do if s[1] == off then words[s[2]:lower()] = true end end
  if role ~= roleOfTree(DR.Live.MainTree()) then
    for _, w in ipairs(ROLE_SETS[role or ""] or {}) do words[w] = true end
  end
  local any = false
  for name in list:gmatch("[^,]+") do
    if not words[name:match("^%s*(.-)%s*$"):lower()] then return false end
    any = true
  end
  return any
end

local function stock(create)
  if type(DingRushDB) ~= "table" or not DR.CharKey then return nil end
  local ok, key = pcall(DR.CharKey)
  if not (ok and key) then return nil end
  if type(DingRushDB.stock) ~= "table" then
    if not create then return nil end
    DingRushDB.stock = {}
  end
  local e = DingRushDB.stock[key]
  if type(e) ~= "table" then
    if not create then return nil end
    e = {}
    DingRushDB.stock[key] = e
  end
  return e
end

-- the kind of an item by its stats (Dungeon's roll kinds): "tank", "heal", "caster", "str", "agi" or "any"
local function kindOf(stats, shield)
  local R = DR.Dungeon and DR.Dungeon.ROLL
  if not (R and type(stats) == "table") then return nil end
  local s = {}
  for k, v in pairs(stats) do
    local key = DR.Names.API[k]
    if key and type(v) == "number" then s[key] = (s[key] or 0) + v end
  end
  local p = { shield = shield }
  for _, kd in ipairs(R.KINDS) do
    if kd.test(s, p) then return kd.kind end
  end
  return "any"
end

-- What this talent group last wore, if it is still a kept spec and the memory is inside MEM_DAYS.
local function groupKept(g)
  if g == mainGroup() then return true end
  if gs() and not gs().SpecKept(2) then return false end
  return numGroups() >= 2
end

local function memoryFresh(rec)
  local t = type(rec) == "table" and tonumber(rec.t) or nil
  if not t then return false end
  local now = time and time() or 0
  return now - t <= (GR.K.MEM_DAYS or 30) * 86400
end

-- #1166: a group's memory that is mostly the other's newer one is a stale copy (gear swapped before the spec)
local function staleGroup(wear)
  local a, b = wear[1], wear[2]
  if type(a) ~= "table" or type(b) ~= "table" or type(a.items) ~= "table" or type(b.items) ~= "table" then return nil end
  local ta, tb = tonumber(a.t) or 0, tonumber(b.t) or 0
  if ta == tb or a.role == b.role then return nil end -- #1179: two sets of one role share most pieces by right
  local old, new, g = a, b, 1
  if ta > tb then old, new, g = b, a, 2 end
  local inNew, same = {}, 0
  for _, s in ipairs(new.items) do local k = copyKey(s) if k then inNew[k] = true end end
  for _, s in ipairs(old.items) do if inNew[copyKey(s) or false] then same = same + 1 end end
  if #old.items > 0 and same / #old.items >= (GR.K.MEM_SAME or 0.75) then return g end
  return nil
end

-- #1166: the role takes this kind of piece (Dungeon's roll table); a plain piece ("any") or one not yet read counts
local function roleTakes(role, str)
  local R = DR.Dungeon and DR.Dungeon.ROLL
  local allowed = R and R.CLASS and R.CLASS[myClass() or ""] and R.CLASS[myClass() or ""][role or ""]
  local stats = allowed and statsOf(str)
  if not stats then return true end
  local _, _, loc = instant(str)
  local kind = kindOf(stats, loc == "INVTYPE_SHIELD")
  if kind == nil or kind == "any" or allowed[kind] == true then return true end
  if kind == "tank" then return false end -- a defense piece is a tank's only
  -- #1179: a hybrid piece (strength with intellect and spirit) counts for every role that takes one of its kinds
  local s = {}
  for k, v in pairs(stats) do
    local key = DR.Names.API[k]
    if key and type(v) == "number" then s[key] = (s[key] or 0) + v end
  end
  for _, kd in ipairs(R.KINDS) do
    if allowed[kd.kind] and kd.test(s, { shield = loc == "INVTYPE_SHIELD" }) then return true end
  end
  return false
end

-- why, role, true when the piece belongs to the other talent group. Nil when nothing remembered matches.
local function memoryOf(str)
  local wear = stock()
  wear = wear and wear.specWear
  if type(wear) ~= "table" then return nil end
  local ck = copyKey(str)
  if not ck then return nil end
  local stale = staleGroup(wear)
  local why, role, second
  for g, rec in pairs(wear) do
    local n = tonumber(g) -- g is the loop name: Lua 5.5 will not assign to it
    if n and n ~= stale and groupKept(n) and memoryFresh(rec) then
      for _, s in ipairs(type(rec.items) == "table" and rec.items or {}) do
        if copyKey(s) == ck and roleTakes(rec.role, str) then
          local label = tostring(rec.tree or rec.role or "spec"):lower():gsub("_", " ")
          if not why then why, role = format("worn for your %s set", label), rec.role end
          if n ~= mainGroup() then second = true end
        end
      end
    end
  end
  if role ~= "tank" and role ~= "healer" and role ~= "dps" then role = nil end
  return why, role, second
end

-- #1253: the other talent group's memory names this piece (a stale copy too: GR.Unfit is asked with it)
function GR.OtherWore(link)
  local e = stock()
  local ck = copyKey(itemString(link))
  for g, rec in pairs(ck and e and type(e.specWear) == "table" and e.specWear or {}) do
    if tonumber(g) and tonumber(g) ~= activeGroup() and groupKept(tonumber(g)) and memoryFresh(rec) then
      for _, s in ipairs(type(rec.items) == "table" and rec.items or {}) do if copyKey(s) == ck then return true end end
    end
  end
  return false
end
-- The role has no use for this kind of piece
function GR.Unfit(link, role) return not roleTakes(role, itemString(link)) end

-- The worn set of one talent group, kept on the character (DingRushDB) so a /reload still has it.
function GR.NoteWorn(group)
  group = tonumber(group) or activeGroup()
  if group < 1 or group > 2 then return end
  local items, slots = {}, {}
  for slot = 1, 18 do
    local ok, link = pcall(DR.WornLink, slot)
    local str = ok and itemString(link)
    if str then items[#items + 1], slots[#slots + 1] = str, slot end
  end
  if #items == 0 then return end
  local e = stock(true)
  if not e then return end
  local tree, pick = treeOf(group), DR.GearBuild.Pick()
  local role = roleOfTree(tree)
  if pick and group == mainGroup() then tree, role = pick.tree, pick.role end
  e.specWear = type(e.specWear) == "table" and e.specWear or {}
  e.specWear[group] = { t = time and time() or 0, tree = tree, role = role, items = items, slots = slots }
end

-- #1301: what each kept talent group last wore, {{tree, role, items, slots}}; a stale copy of the other's is left out
function GR.SpecWorn()
  local e, out = stock(), {}
  local wear = e and type(e.specWear) == "table" and e.specWear or {}
  local stale = staleGroup(wear)
  for g = 1, 2 do
    local rec = wear[g]
    if type(rec) == "table" and type(rec.items) == "table" and g ~= stale and rec.tree and groupKept(g) then
      local tree = tostring(rec.tree):lower():gsub("_", " ")
      out[#out + 1] = { tree = tree, role = rec.role, items = rec.items, slots = rec.slots or {} }
    end
  end
  return out
end

-- Bag and bank pieces a kept group's memory names are that spec's gear, ahead of the score (#375's first verdict).
local function applyMemory(pieces, res)
  for _, p in ipairs(pieces or {}) do
    local str = itemString(p.link) or (p.id and ("item:" .. p.id))
    local why, role, second = memoryOf(str)
    if why then
      local r = res[p.key] or {}
      res[p.key] = r
      r.off, r.offNo, r.memRole, r.id = why, nil, role, p.id
      if second then r.forSecond = true end
      GR.offById[p.id] = why
    end
  end
  for _, b in ipairs(GR.BankGear()) do
    local why = memoryOf(b.str)
    if why then GR.bankOff[b.str] = why end
  end
end

-- The other spec
-- {role, label, allowed (the kinds Dungeon's roll table gives that role for this class), cls, tag} or nil
local function offspecWho(L)
  local D = DR.Dungeon
  local R = D and D.ROLL
  local off = offName()
  if not (off and R) then return nil end
  if gs() and not gs().SpecKept(2) then return nil end -- #387: no gear kept for a second spec
  local tree = L.MainTree and L.MainTree()
  if tree and tree:lower():gsub("_", " ") == off:lower():gsub("_", " ") then return nil end -- the talents are in it: that is the main spec
  local cls = myClass()
  local RW = DR.RoleWait
  local okR, rs = pcall(function() return RW and RW.SpecRoles and RW.SpecRoles(cls, off) end)
  local role, n
  for r in pairs(okR and type(rs) == "table" and rs or {}) do role, n = r, (n or 0) + 1 end
  if n ~= 1 then return nil end
  local allowed = R.CLASS[cls or ""] and R.CLASS[cls][role]
  if not allowed then return nil end
  return { role = role, label = (off:gsub("_", " ")), allowed = allowed, cls = cls, tag = "dual spec" }
end
GR.OffspecWho = offspecWho

-- The same with its weights: {weights (own or worked out), model (worked out)}
local function offspec(L)
  local off = offspecWho(L)
  if not (off and L.ModelWeights) then return nil end
  local G = gs()
  off.model = L.ModelWeights(off.label, off.role, true)
  off.weights = G and G.Own(2) or off.model
  return off
end
GR.OffspecInfo = offspec

-- #387: the damage set kept for questing alone ({role, label, weights, allowed, cls, tag}), or nil: off, or the main
-- spec (mainRole) is the damage set already, or the second spec is, or the class has no damage kinds
function GR.ExtraInfo(L, mainRole)
  local G = gs()
  if not (G and G.On("extra")) then return nil end
  local R = DR.Dungeon and DR.Dungeon.ROLL
  local cls = myClass()
  local allowed = R and R.CLASS[cls or ""] and R.CLASS[cls].dps
  if not (allowed and L and L.ModelWeights) or mainRole == "dps" then return nil end
  local off = offspecWho(L)
  if off and off.role == "dps" then return nil end
  local w = L.ModelWeights(L.MainTree and L.MainTree() or (L.route and L.route.spec), "dps", true)
  return { role = "dps", label = "damage", weights = w, allowed = allowed, cls = cls, tag = "questing set" }
end

-- "+11 spell power" (the stat that earns it most at these weights; Stamina only when nothing else counts). Not said: its
-- armor and DPS, the chances in percent
local function sayStat(k)
  local stat = DR.Names.API[k]
  return not DR.Names.RATING[k] and stat ~= "armor" and stat ~= "weapon_dps" and DR.Names.WORD[stat] or nil
end
local function bestStats(stats, w)
  local list = {}
  for k, v in pairs(stats) do
    if type(v) == "number" and v > 0 and w[k] and sayStat(k) then list[#list + 1] = { k = k, c = w[k] * v, v = v } end
  end
  tsort(list, function(a, b) if a.c ~= b.c then return a.c > b.c end return a.k < b.k end)
  local out, sta = {}, nil
  for _, e in ipairs(list) do
    if e.k == "ITEM_MOD_STAMINA_SHORT" then sta = sta or e
    elseif #out < 2 then out[#out + 1] = e end
  end
  if #out == 0 and sta then out[1] = sta end
  local parts = {}
  for _, e in ipairs(out) do parts[#parts + 1] = format("+%d %s", floor(e.v + 0.5), sayStat(e.k)) end
  return table.concat(parts, ", ")
end

---------------------------------------------------------------------------
-- the scan (once per Live:ScanGear)
---------------------------------------------------------------------------
GR.res = {}       -- "bag:slot" -> {surplus, surplusFull, off, offNo, idx}
GR.offById = {}   -- itemID -> why (the other spec keeps it)
GR.bankOff = {}   -- item string -> why (a banked piece the other spec keeps)
GR.setCount = {}  -- set name -> pieces in the bags
GR.worn = {}      -- slot -> Live:EquippedEval entry
GR.pieces = {}

local function sellPrice(id)
  local C = DR.Craft
  local ok, v = pcall(function() return C and C.SellPrice and C.SellPrice(id) end)
  return ok and tonumber(v) or 0
end

-- Soulbound copies beyond the slots they fill (1; 2 for rings, trinkets and a dual-wielder's one-handers; worn and
-- banked copies count): res[key].surplus says vendor them (a soulbound item can't be mailed or posted). A copy in an
-- equipment set is kept first; one sold anyway says to update the set (#753).
local function scanSurplus(L, pieces, res, cls)
  local byKey = {}
  for _, p in ipairs(pieces) do
    local q = tonumber(p.quality)
    if p.bound and q and q >= 1 and q <= 3 and p.id and not SKIP_LOOKS[p.equipLoc or ""] then
      local ck = copyKey(itemString(p.link) or ("item:" .. p.id))
      if ck then
        byKey[ck] = byKey[ck] or {}
        byKey[ck][#byKey[ck] + 1] = p
      end
    end
  end
  local wornN, bankN = {}, {}
  for _, e in pairs(GR.worn) do
    local ck = copyKey(itemString(e.link))
    if ck then wornN[ck] = (wornN[ck] or 0) + 1 end
  end
  for _, b in ipairs(GR.BankGear()) do
    local ck = b.bound and copyKey(b.str)
    if ck then bankN[ck] = (bankN[ck] or 0) + 1 end
  end
  for ck, list in pairs(byKey) do
    local first = list[1]
    local _, cap = groupOf(first.equipLoc, cls)
    cap = cap or 1
    local keepBag = max(0, cap - (wornN[ck] or 0) - (bankN[ck] or 0))
    if #list > keepBag then
      for _, p in ipairs(list) do p.setNote = L.EquipSetNote and L.EquipSetNote(p.bag, p.slot) or false end
      tsort(list, function(a, b)
        if (a.setNote and 1 or 0) ~= (b.setNote and 1 or 0) then return a.setNote and true or false end
        if a.bag ~= b.bag then return a.bag < b.bag end
        return a.slot < b.slot
      end)
      for k = keepBag + 1, #list do
        local p = list[k]
        local info = p.info
        local price = sellPrice(p.id) * (tonumber(info and info.stackCount) or 1)
        if not (info and info.hasNoValue) and price > 0 then
          local held = (wornN[ck] or 0) + (bankN[ck] or 0) + keepBag
          p.surplusRes = true
          res[p.key] = res[p.key] or {}
          res[p.key].surplus = format("an extra copy (soulbound: no mail or auction): keep %d, sell this one for %s", max(held, 1), money(price))
            .. (p.setNote and ("; " .. p.setNote) or "")
          res[p.key].surplusFull = format("You hold more copies of this than you can wear (%d). A soulbound item can't be mailed, posted or disenchanted by this character, so the vendor is the only use of the extra one.", max(held, 1))
        end
      end
    end
  end
end

GR._.margin, GR._.gs, GR._.liveCall, GR._.itemString = margin, gs, liveCall, itemString
GR._.idOf, GR._.ginfo, GR._.instant, GR._.statsOf = idOf, ginfo, instant, statsOf
GR._.myClass, GR._.myLevel, GR._.SLOT_WORD = myClass, myLevel, SLOT_WORD
GR._.groupOf, GR._.SKIP_LOOKS, GR._.mine, GR._.wearLevel = groupOf, SKIP_LOOKS, mine, wearLevel
GR._.activeGroup, GR._.applyMemory, GR._.offspec = activeGroup, applyMemory, offspec
GR._.kindOf, GR._.bestStats, GR._.sellPrice = kindOf, bestStats, sellPrice
GR._.scanSurplus, GR._.copyKey = scanSurplus, copyKey
