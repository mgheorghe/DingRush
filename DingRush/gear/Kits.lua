-- #1301, #1304: the gear of each kept spec for the website, in full: every saved equipment set with the spec it is for, and
-- what each talent group last wore. A piece is {slot, item, suffix, enchant}; the last two are left out when its link is not known.
local _, DR = ...

local Kits = {}
DR.GearKits = Kits

local ipairs, pairs, pcall, tonumber, tostring, type = ipairs, pairs, pcall, tonumber, tostring, type
local PVP = { pvp = true, bg = true, arena = true }

-- {[item id] = {link, ...}} of what is worn, in the bags, in the bank at its last visit, and in the specs' memory
local function links()
  local out = {}
  local function put(link)
    link = DR.Plain(link)
    local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
    if id then out[id] = out[id] or {}; out[id][#out[id] + 1] = link end
  end
  for slot = 1, 18 do
    local ok, link = pcall(DR.WornLink, slot)
    if ok then put(link) end
  end
  local ok, bags = pcall(DR.Bags, 4)
  for _, it in ipairs(ok and type(bags) == "table" and bags or {}) do
    if type(it.info) == "table" then put(it.info.hyperlink) end
  end
  local GR = DR.GearReview
  for _, b in ipairs(GR.BankGear() or {}) do put(b.str) end
  for _, w in ipairs(GR.SpecWorn()) do for _, s in ipairs(w.items) do put(s) end end
  return out
end

local function piece(slot, id, link)
  if not link then return { slot, id } end
  return { slot, id, DR.RollOf(link), DR.EnchantOf(link) }
end

-- A set's pieces by slot. Two of one item take two links, while there are two.
local function setItems(items, known)
  local out, used = {}, {}
  for slot = 1, 18 do
    local id = tonumber(items[slot])
    if id and id > 1 and slot ~= 4 then
      local n = (used[id] or 0) + 1
      used[id] = n
      local list = known[id] or {}
      out[#out + 1] = piece(slot, id, list[n] or list[1])
    end
  end
  return out
end

local function sorted(keys)
  local out = {}
  for k in pairs(keys) do out[#out + 1] = k end
  table.sort(out)
  return out
end

local WORN_SHARE, FIT_SHARE = 0.5, 0.75 -- of a set's pieces: last worn in a spec; of use to its role

-- The spec {tree, role} of a set whose name says none: the one that last wore the most of it, else the one kept role that
-- has use for the most of its pieces. Nil when no spec stands out.
local function specOf(got, known)
  local ids = {}
  for _, w in ipairs(DR.GearReview.SpecWorn()) do
    local on = { who = { tree = w.tree, role = w.role } }
    for _, s in ipairs(w.items) do on[tonumber(tostring(s):match("item:(%d+)")) or 0] = true end
    ids[#ids + 1] = on
  end
  local function top(list, min, count)
    local best, most, tie = nil, 0, false
    for _, x in ipairs(list) do
      local n = 0
      for _, p in ipairs(got) do if count(x, p) then n = n + 1 end end
      if n > most then best, most, tie = x, n, false elseif n == most then tie = true end
    end
    return best and not tie and most >= min * #got and best.who or nil
  end
  local who = top(ids, WORN_SHARE, function(on, p) return on[p[2]] end)
  if who then return who end
  local GM, specs = DR.GearModel, {}
  local ok, kept = pcall(function() return GM:Kept() end)
  for _, k in ipairs(ok and type(kept) == "table" and kept or {}) do
    specs[#specs + 1] = { who = { tree = tostring(k.key):lower():gsub("_", " "), role = k.role } }
  end
  return top(specs, FIT_SHARE, function(k, p)
    return not DR.GearReview.Unfit((known[p[2]] or {})[1] or ("item:" .. p[2]), k.who.role)
  end)
end

-- {{how, {key...}, {piece...}}}, the sets in the manager's order first; never a set's name. {} with one spec. how: "set" its
-- name says the spec, "match" its pieces do, "other" neither, "worn" no set but what the spec last wore.
function Kits.Export()
  local GR, Off, out = DR.GearReview, DR.GearOffSpec, {}
  if not (GR and Off and GR.OffspecWho and GR.OffspecWho(DR.Live)) then return out end
  local ES, known = _G.C_EquipmentSet, links()
  if ES and ES.GetEquipmentSetIDs and ES.GetEquipmentSetInfo and ES.GetItemIDs then
    local _, _, cls = pcall(UnitClass, "player")
    local ok, list = pcall(ES.GetEquipmentSetIDs)
    for _, set in ipairs(ok and type(list) == "table" and list or {}) do
      local okN, name = pcall(ES.GetEquipmentSetInfo, set)
      local okI, items = pcall(ES.GetItemIDs, set)
      local keys = Off.Keys(okN and name or "", cls)
      local got = okI and type(items) == "table" and setItems(items, known) or {}
      if #got > 0 then
        local how = next(keys) and "set"
        local who = not how and specOf(got, known)
        if who then how, keys = "match", { [who.tree] = true, [who.role or who.tree] = true } end
        for t in tostring(okN and name or ""):lower():gmatch("%a+") do if PVP[t] then keys.pvp = true end end
        out[#out + 1] = { how or "other", sorted(keys), got }
      end
    end
  end
  for _, w in ipairs(GR.SpecWorn()) do
    local got = {}
    for i, s in ipairs(w.items) do
      local id, slot = tonumber(tostring(s):match("item:(%d+)")), w.slots[i] or 0
      if id and slot ~= 4 then got[#got + 1] = piece(slot, id, s) end
    end
    if #got > 0 then out[#out + 1] = { "worn", sorted({ [w.tree] = true, [w.role or w.tree] = true }), got } end
  end
  return out
end

-- The upload is made at PLAYER_LOGOUT, when the game answers no sets and no talents any more: what it says is noted while
-- playing, in DingRushDB.stock[char].kits = {t, sets, kits}. A moment without talents to read keeps the last note.
local NOTE_SEC, LOGIN_SEC = 2, 15 -- s: one note for a whole set put on; at login the talents come late
function Kits.Note()
  local okK, key = pcall(DR.CharKey)
  local Off, L, stock = DR.GearOffSpec, DR.Live, type(DingRushDB) == "table" and DingRushDB.stock
  local e = okK and key and type(stock) == "table" and stock[key]
  if type(e) ~= "table" or not (Off and L and L.ActiveTree) then return false end
  local okT, tree = pcall(L.ActiveTree)
  if not (okT and tree) then return false end
  e.kits = { t = time(), sets = Off.Export(), kits = Kits.Export() }
  return true
end

local waiting = false
local function soon(sec)
  if waiting then return end
  waiting = true
  C_Timer.After(sec, DR.Safe("gear kits", function() waiting = false; Kits.Note() end))
end
if DR.On then
  for _, ev in ipairs({ "EQUIPMENT_SETS_CHANGED", "PLAYER_EQUIPMENT_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED", "BANKFRAME_CLOSED" }) do
    DR:On(ev, function() soon(NOTE_SEC) end)
  end
  DR:On("PLAYER_LOGIN", function() soon(LOGIN_SEC) end)
end
