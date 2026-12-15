-- Item tooltip block (#754): item level and one score per spec of the class, at the weights the sell advice uses.
-- Score = Live.ScoreAt (the bag scan's StatScore); weights = the main spec's, the second spec's, else the stock table.
local _, DR = ...

local T = { memo = {}, size = 0, specGen = 0, built = 0 }
DR.GearTip = T

local floor, format, tconcat = math.floor, string.format, table.concat
local type, tonumber, tostring, pairs, ipairs, pcall = type, tonumber, tostring, pairs, ipairs, pcall
local MEMO_MAX = 400
local SKIP_LOC = { INVTYPE_BODY = true, INVTYPE_TABARD = true, INVTYPE_BAG = true, INVTYPE_QUIVER = true }
-- {talent tree, the short word the tooltip shows}; a paladin reads Tank, Heal, Ret
local SPECS = {
  PALADIN = { { "protection", "Tank" }, { "holy", "Heal" }, { "retribution", "Ret" } },
  WARRIOR = { { "arms", "Arms" }, { "fury", "Fury" }, { "protection", "Tank" } },
  DRUID = { { "balance", "Bal" }, { "feral", "Feral" }, { "restoration", "Resto" } },
  PRIEST = { { "discipline", "Disc" }, { "holy", "Holy" }, { "shadow", "Shadow" } },
  SHAMAN = { { "elemental", "Ele" }, { "enhancement", "Enh" }, { "restoration", "Resto" } },
  HUNTER = { { "beast mastery", "BM" }, { "marksmanship", "MM" }, { "survival", "Surv" } },
  ROGUE = { { "assassination", "Assn" }, { "combat", "Combat" }, { "subtlety", "Sub" } },
  MAGE = { { "arcane", "Arcane" }, { "fire", "Fire" }, { "frost", "Frost" } },
  WARLOCK = { { "affliction", "Aff" }, { "demonology", "Demo" }, { "destruction", "Destro" } },
}
T.SPECS = SPECS

local function norm(s) return tostring(s or ""):lower():gsub("[%s_%-]+", " ") end

local function myClass()
  local ok, _, cls = pcall(UnitClass, "player")
  return ok and cls or nil
end

-- The tree's one role (feral, with two, counts as damage)
local function roleOf(cls, tree)
  local RW = DR.RoleWait
  local ok, rs = pcall(function() return RW and RW.SpecRoles and RW.SpecRoles(cls, tree) end)
  local role, n
  for r in pairs(ok and type(rs) == "table" and rs or {}) do role, n = r, (n or 0) + 1 end
  if n == 1 and (role == "tank" or role == "healer" or role == "dps") then return role end
  return "dps"
end

-- Every spec of the class: {tree, word, role, weights, main, kept} in the order main first, then the table's.
function T.Specs()
  local L, GS, GR = DR.Live, DR.GearSettings, DR.GearReview
  local cls = myClass()
  local list = cls and SPECS[cls]
  if not (list and L and L.SpecWeights) then return nil end
  local active = norm(L.ActiveTree and L.ActiveTree() or (L.GearSpec and L:GearSpec()))
  local okO, off = pcall(function() return GR and GR.OffspecInfo and GR.OffspecInfo(L) end)
  off = okO and type(off) == "table" and off or nil
  local out, mainAt = {}, nil
  for i, s in ipairs(list) do
    local tree = s[1]
    local e = { tree = tree, word = s[2] }
    if active ~= "" and (active == tree or active:find(tree, 1, true)) then
      local w, role = L:GearWeights()
      e.weights, e.role, e.main, e.kept = w, role, true, true
      mainAt = i
    elseif off and norm(off.label) == tree then
      e.weights, e.role, e.kept = off.weights, off.role, true
    else
      e.role = roleOf(cls, tree)
      local base = L.SpecWeights(cls, tree, e.role, e.role)
      e.weights = GS and GS.Adjust and GS.Adjust(base, e.role) or base
    end
    e.cls = cls
    out[i] = e
  end
  if mainAt and mainAt > 1 then table.insert(out, 1, table.remove(out, mainAt)) end
  return out
end

function T.On()
  local GS = DR.GearSettings
  return not GS or GS.Get("itemTip") ~= false
end

local function itemLevel(link)
  local f = C_Item and C_Item.GetDetailedItemLevelInfo
  local ok, v = pcall(function() return f and f(link) end)
  if not (ok and tonumber(v)) then
    ok, v = pcall(function() return select(4, GetItemInfo(link)) end)
  end
  v = ok and tonumber(v) or nil
  return v and v > 0 and v or nil
end

-- Weapons and armor only: {id, ilvl, stats} for the link, or nil
local function readItem(link)
  local id = tonumber(tostring(link):match("item:(%d+)"))
  if not id then return nil end
  local f = DR.Live and DR.Live._ and DR.Live._.itemInstant
  if not f then return nil end
  local ok, classID, _, equipLoc = pcall(f, id)
  if not ok then return nil end
  if not ((classID == 2 or classID == 4) and equipLoc and equipLoc ~= "" and not SKIP_LOC[equipLoc]) then return nil end
  return id, itemLevel(link), DR.GearAdvise and DR.GearAdvise.LinkStats(link)
end

-- Scores by spec for a link, cached until a setting, a talent or the gear weights change.
function T.Scores(link, lines)
  local gen = (DR.GearSettings and DR.GearSettings.gen or 0) * 1000 + T.specGen
  if T.memoGen ~= gen then T.memo, T.size, T.memoGen = {}, 0, gen end
  local got = T.memo[link]
  if got ~= nil then return got or nil end
  local id, ilvl, stats = readItem(link)
  if not id then
    T.memo[link], T.size = false, T.size + 1
    return nil
  end
  if not stats then return { id = id, ilvl = ilvl } end -- not loaded yet: not kept
  local L = DR.Live
  local specs = T.Specs()
  if not (specs and L and L.ScoreAt) then return { id = id, ilvl = ilvl } end
  local cells = {}
  local E = DR.GearMath and DR.GearMath.Effects
  for i, s in ipairs(specs) do
    local st = E and E.Fold and E.Fold(stats, lines, s.role) or stats -- procs and on-use stats (#775)
    cells[i] = { tree = s.tree, word = s.word, main = s.main, kept = s.kept,
      score = floor(L.ScoreAt(st, nil, s.weights, s.role, s.cls) + 0.5) }
  end
  got = { id = id, ilvl = ilvl, cells = cells }
  T.built = T.built + 1
  if T.size >= MEMO_MAX then T.memo, T.size = {}, 0 end
  T.memo[link], T.size = got, T.size + 1
  return got
end

-- GearQuest's rank for a spec: the tooltip's own for the main spec, the cached read for the others
local function rankOf(cell, id, lines)
  local L = DR.Live
  if not (L and id) then return nil end
  if cell.main then
    local ok, r = pcall(L.ReadRanks, L, lines or {}, L:GearSpec(), id)
    return ok and type(r) == "table" and r.rank or nil
  end
  local ok, saved = pcall(function() return L._.saved() end)
  local by = ok and type(saved) == "table" and type(saved.gearRanks) == "table" and saved.gearRanks or {}
  for name, c in pairs(by) do
    if norm(name) == cell.tree and type(c) == "table" and type(c[id]) == "table" then return c[id].rank end
  end
  return nil
end

-- The two lines: "Item level 47" and "Tank* 60 [#3] · Heal 22 · Ret 35" (* = a kept spec; the main spec first, in gold)
function T.Lines(link, lines)
  local s = T.Scores(link, lines)
  if not s then return nil end
  local out = { s.ilvl and format("Item level %d", s.ilvl) or nil }
  if s.cells then
    local parts, anyKept = {}, false
    for _, c in ipairs(s.cells) do
      local rank = rankOf(c, s.id, lines)
      local text = format("%s%s %d%s", c.word, c.kept and "*" or "", c.score, rank and format(" [#%d]", rank) or "")
      parts[#parts + 1] = c.main and ("|cffffd100" .. text .. "|r") or text
      anyKept = anyKept or c.kept
    end
    out[#out + 1] = tconcat(parts, " · ") .. (anyKept and "  (* kept)" or "")
  end
  return #out > 0 and out or nil
end

-- Called for every item tooltip (live/Gear.lua's hook): the block under the other DingRush lines
function T.Paint(tt, id, lines)
  if not (T.On() and tt and DR.Tip and DR.Tip.Line) then return end
  local okL, _, link = pcall(function() return tt.GetItem and tt:GetItem() end)
  link = okL and type(link) == "string" and link:find("item:", 1, true) and link or (id and "item:" .. tostring(id))
  if not link then return end
  local text = T.Lines(link, lines)
  for _, l in ipairs(text or {}) do DR.Tip.Line(tt, l, { 0.75, 0.85, 1 }) end
end

for _, ev in ipairs({ "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "CHARACTER_POINTS_CHANGED" }) do
  DR:On(ev, function() T.specGen = T.specGen + 1 end)
end
