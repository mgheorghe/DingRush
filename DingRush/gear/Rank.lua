-- Gear rank (#684): each slot's candidates (worn, bags, bank) on one score, /api/gear/rank's: one best per slot, two
-- for rings, trinkets and a dual-wield pair; the rest say how far below. The comparison line matches the site's.
local _, DR = ...

local Rank = {}
DR.GearRank = Rank

local format, abs, floor, tsort = string.format, math.abs, math.floor, table.sort

local GROUP = {
  INVTYPE_HEAD = "head", INVTYPE_NECK = "neck", INVTYPE_SHOULDER = "shoulder", INVTYPE_CHEST = "chest",
  INVTYPE_ROBE = "chest", INVTYPE_WAIST = "waist", INVTYPE_LEGS = "legs", INVTYPE_FEET = "feet",
  INVTYPE_WRIST = "wrist", INVTYPE_HAND = "hands", INVTYPE_FINGER = "finger", INVTYPE_TRINKET = "trinket",
  INVTYPE_CLOAK = "cloak", INVTYPE_WEAPON = "mainhand", INVTYPE_WEAPONMAINHAND = "mainhand",
  INVTYPE_2HWEAPON = "mainhand", INVTYPE_WEAPONOFFHAND = "offhand", INVTYPE_SHIELD = "offhand",
  INVTYPE_HOLDABLE = "offhand", INVTYPE_RANGED = "ranged", INVTYPE_RANGEDRIGHT = "ranged",
  INVTYPE_THROWN = "ranged", INVTYPE_RELIC = "ranged",
}
local TWO = { finger = 2, trinket = 2 }
local DUAL = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true }
local WHERE = { worn = 0, bag = 1, bank = 2 }
local WEAPON = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_2HWEAPON = true,
  INVTYPE_WEAPONOFFHAND = true, INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true }

-- The group a piece competes in and how many of it you wear. dual: two one-handers are worn now (a two-hander
-- against that pair stays the loadout verdict of gear/Advise.lua).
function Rank.GroupOf(equipLoc, dual)
  if dual and DUAL[equipLoc] then return "onehand", 2 end
  local g = GROUP[equipLoc]
  if not g then return nil end
  return g, TWO[g] or 1
end

-- #777: the hands as one loadout: the best two-hander against the best main hand + off hand (shield, held item, or a
-- second one-hander when dual). cands: {score, loc, where}. needMain: no pair without a main hand. nil: nothing to compare.
local MAIN_OK = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true }
local OFF_OK = { INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }
function Rank.Hands(cands, dual, needMain)
  local two, main, off
  for _, c in ipairs(cands) do
    if c.loc == "INVTYPE_2HWEAPON" then
      if not two or c.score > two.score then two = c end
    elseif MAIN_OK[c.loc] and (not main or c.score > main.score) then main = c end
  end
  for _, c in ipairs(cands) do
    local fits = OFF_OK[c.loc] or (dual and (c.loc == "INVTYPE_WEAPON" or c.loc == "INVTYPE_WEAPONOFFHAND"))
    if fits and c ~= main and (not off or c.score > off.score) then off = c end
  end
  if not two or not (main or (off and not needMain)) then return nil end
  local pair = (main and main.score or 0) + (off and off.score or 0)
  return { two = two, main = main, off = off, pair = pair,
    twoWins = two.score > pair or (two.score == pair and two.where == "worn") }
end

-- The upgrade margin a piece must beat a worn one by: Advise's 0.3% of the goal on the model's score ("%"), else
-- the Gear page's factor on stat points (live/Gear.lua's rule). nil unit: no margin.
function Rank.Edge(c)
  if c.where ~= "worn" or not c.unit then return c.score end
  if c.unit == "%" then
    local A = DR.GearAdvise
    return c.score + (A and A.Margin and A.Margin() or 0.003) * 100
  end
  local m = DR.Live and DR.Live.GearMargin and DR.Live.GearMargin() or 1.10
  return c.score > 0 and c.score * m or c.score
end

-- Best first (worn before bags before bank on a tie; a worn piece keeps its place inside the margin); the first `cap`
-- are best, one main-hand-only and one off-hand-only at most. Each other one gets below (the weakest best's score
-- minus its own, negative inside the margin) and vs (that best).
function Rank.Pick(cands, cap)
  for _, c in ipairs(cands) do c.edge = Rank.Edge(c) end
  tsort(cands, function(a, b)
    if a.edge ~= b.edge then return a.edge > b.edge end
    local wa, wb = WHERE[a.where] or 3, WHERE[b.where] or 3
    if wa ~= wb then return wa < wb end
    return tostring(a.key) < tostring(b.key)
  end)
  local picked, only, weakest = 0, {}, nil
  for i, c in ipairs(cands) do
    c.pos = i
    local hand = (c.loc == "INVTYPE_WEAPONMAINHAND" or c.loc == "INVTYPE_WEAPONOFFHAND") and c.loc or nil
    if picked < cap and not (hand and only[hand]) then
      c.best, picked, weakest = true, picked + 1, c
      if hand then only[hand] = true end
    else
      c.best = false
    end
  end
  for _, c in ipairs(cands) do
    if not c.best and weakest then c.below, c.vs = weakest.score - c.score, weakest end
  end
  return cands
end

-- The site's rank score: the goal with the item worn against the goal now, in percent (server/app/gearlive.py _gain).
function Rank.Gain(M, char, item, ctx)
  local base = M.Goal(char, ctx)
  local den = (base ~= nil and base ~= 0) and base or 1
  return (M.Goal(M.Wear(char, item), ctx) - base) / den * 100
end

local ORDER = { "str", "agi", "sta", "int", "spi", "ap", "sp", "healing", "defense", "armor" }

-- The site's "If you replace" block: item level, each stat change with its worth (weight x change, percent of the
-- goal), and the score change. a, b: {ilvl, stats, armor, score}; weights: GearMath weights; goal: the goal now.
function Rank.Diff(a, b, weights, goal)
  local out = { stats = {} }
  if a.ilvl and b.ilvl then out.ilvl = a.ilvl - b.ilvl end
  local den = (goal and goal ~= 0) and goal or nil
  for _, k in ipairs(ORDER) do
    local va = k == "armor" and a.armor or (a.stats or {})[k]
    local vb = k == "armor" and b.armor or (b.stats or {})[k]
    local d = (tonumber(va) or 0) - (tonumber(vb) or 0)
    if d ~= 0 then
      local w = weights and tonumber(weights[k])
      out.stats[#out.stats + 1] = { k = k, d = d, worth = (w and den) and w * d / den * 100 or nil }
    end
  end
  if a.score and b.score then out.total = a.score - b.score end
  return out
end

local function signed(x, fmt) return (x >= 0 and "+" or "") .. format(fmt, x) end

-- noSets: leave out the set bonuses (gear/Advise.lua paints them as their own lines)
function Rank.DiffText(diff, unit, noSets)
  local parts = {}
  if diff.ilvl and diff.ilvl ~= 0 then parts[#parts + 1] = "item level " .. signed(diff.ilvl, "%d") end
  for _, s in ipairs(diff.stats) do
    local t = signed(s.d, "%d") .. " " .. s.k
    if s.worth then t = t .. " (" .. signed(s.worth, "%.2f") .. "%)" end
    parts[#parts + 1] = t
  end
  if diff.total then
    parts[#parts + 1] = "score " .. (unit == "%" and signed(diff.total, "%.1f") .. "%" or signed(diff.total, "%.1f"))
  end
  local S = DR.GearSets
  if S and not noSets then for _, c in ipairs(diff.sets or {}) do parts[#parts + 1] = S.Text(c) end end
  return table.concat(parts, ", ")
end

---------------------------------------------------------------------------
-- The scan: rank every group, demote the bag upgrades that are not best, keep the comparison per item.
---------------------------------------------------------------------------
local function wornLoc(L, link)
  local f = L._ and L._.itemInstant
  if not (f and link) then return nil end
  local ok, _, _, loc = pcall(f, link)
  return ok and loc or nil
end

local function itemId(c)
  return tonumber(c.id) or tonumber(tostring(c.link or ""):match("item:(%d+)"))
end

-- #694: each candidate's set change against the worn piece it replaces (the best of its group's), the worth added
-- to a model score; cands of one group share the worn slots.
local function setWorth(all, groups, dual, ws, goal)
  local S = DR.GearSets
  if not S then return end
  local worn = {}
  for _, c in ipairs(all) do
    local slot = c.where == "worn" and tonumber(tostring(c.key):match("^worn:(%d+)"))
    if slot then worn[slot] = itemId(c) end
  end
  for _, c in ipairs(all) do
    local id = c.where ~= "worn" and itemId(c)
    local g = id and Rank.GroupOf(c.loc, dual)
    if g then
      local slots = {}
      for _, o in ipairs(groups[g] or {}) do
        local s = o.where == "worn" and tonumber(tostring(o.key):match("^worn:(%d+)"))
        if s then slots[#slots + 1] = s end
      end
      local ch, w = S.Swap(worn, slots, id, ws, goal)
      c.sets = #ch > 0 and ch or nil
      if c.unit == "%" and w ~= 0 then c.score = c.score + w end
    end
  end
end

Rank.SetWorth = setWorth

local function facts(L, c)
  local f = L._ and L._.itemFull
  local ok, name, _, ilvl = false, nil, nil, nil
  if f then ok, name, _, ilvl = pcall(f, c.link) end
  c.name = c.name or (ok and name) or tostring(c.link):match("%[(.-)%]") or "item"
  c.ilvl = ok and tonumber(ilvl) or nil
end

-- The kept spec of the active talent group (the main spec the bag marks are for), else the model's first
function Rank.ActiveSpec(GM)
  if not (GM and GM.Kept) then return nil end
  local ok, kept = pcall(GM.Kept, GM)
  if not (ok and type(kept) == "table") then return nil end
  local f = _G.GetActiveTalentGroup
  local okA, g = pcall(function() return f and f() end)
  for _, s in ipairs(kept) do if okA and g and s.group == g then return s end end
  return kept[1]
end

-- cands: {key, where, link, loc, lines, name, stat, item}; fills c.score (model gain % or stat points) and c.unit.
local function score(L, cands)
  local A = DR.GearAdvise
  local GM = A and A.Model and A.Model()
  local items = {}
  for i, c in ipairs(cands) do
    c.item = c.item or (A and A.Piece and A.Piece(c.link, c.lines, c.loc, c.name)) or nil
    items[i] = c.item
  end
  local got, ws, goal
  local spec = Rank.ActiveSpec(GM)
  if GM and GM.Gains and #items == #cands then
    local ok, g, b = pcall(GM.Gains, GM, spec, items)
    if ok and type(g) == "table" and #g == #cands then got, goal = g, b end
    if got and GM.Worth then
      local okW, w = pcall(GM.Worth, GM, spec)
      ws = okW and w or nil
    end
  end
  for i, c in ipairs(cands) do
    if got then c.score, c.unit = got[i], "%" else c.score, c.unit = tonumber(c.stat) or 0, "points" end
  end
  return ws, goal
end

-- #777: "your best loadout: A + B (+1.2%) beats C (+0.8%)"
local function handsLine(lo)
  local function amt(x, c) return c.unit == "%" and format("%+.1f%%", x) or format("score %d", floor(x + 0.5)) end
  local pairName = lo.off and format("%s + %s", lo.main.name, lo.off.name) or lo.main.name
  local a = format("%s (%s)", pairName, amt(lo.pair, lo.main))
  local b = format("%s (%s)", lo.two.name, amt(lo.two.score, lo.two))
  if lo.twoWins then a, b = b, a end
  return format("your best loadout: %s beats %s", a, b)
end

-- #777: the main spec's hands as one loadout. Model gains add up (a worn piece's is 0) and stat points are absolute,
-- so the sums compare either way. The winner's pieces are best; the other best hand pieces lose with the line.
local HANDS = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true,
  INVTYPE_2HWEAPON = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }
local function handsPick(all, dual)
  local hands = {}
  for _, c in ipairs(all) do if HANDS[c.loc] then hands[#hands + 1] = c end end
  local lo = Rank.Hands(hands, dual, true)
  if not lo then return end
  local win = lo.twoWins and { [lo.two] = true } or { [lo.main] = true, [lo.off or false] = true }
  local line = handsLine(lo)
  for _, c in ipairs(hands) do
    if win[c] then
      if not c.best then c.best, c.below, c.vs = true, nil, nil end
    elseif c.best or c == lo.two or c == lo.main or c == lo.off then
      c.best, c.lost = false, line
    end
  end
end

-- pieces/eval: Live:ScanGear's; eq(slot): the worn reader; bank: {{str}} wearable now. Returns {[key] = cand}.
function Rank.Run(L, pieces, eq, eval, bank)
  local off = eq(17)
  local offLoc = off and wornLoc(L, off.link)
  local dual = offLoc == "INVTYPE_WEAPON" or offLoc == "INVTYPE_WEAPONOFFHAND"
  local A = DR.GearAdvise
  local all = {}
  for slot = 1, 18 do
    local e = eq(slot)
    local loc = e and wornLoc(L, e.link)
    if loc then
      all[#all + 1] = { key = "worn:" .. slot, where = "worn", link = e.link, loc = loc, lines = e.lines, stat = e.score,
        item = A and A.Hand and A.Hand(L, slot) or nil }
    end
  end
  for _, p in ipairs(pieces or {}) do
    local ev = eval[p.key]
    if ev and not ev.unusable and not ev.novelty and p.link then
      all[#all + 1] = { key = p.key, where = "bag", link = p.link, loc = p.equipLoc, lines = p.lines, name = p.name,
        id = p.id, stat = L.GearScore and L:GearScore(p.link) or 0 }
    end
  end
  for _, b in ipairs(bank or {}) do -- #688: read like a bag piece; a weapon without its damage and speed is not ranked
    local loc = wornLoc(L, b.str)
    local lines = loc and A and A.ChoiceLines and A.ChoiceLines(b.str) or nil
    local item = loc and A and A.Piece and A.Piece(b.str, lines, loc) or nil
    if loc and not (WEAPON[loc] and not (item and item.weapon)) then
      all[#all + 1] = { key = "bank:" .. b.str, where = "bank", link = b.str, loc = loc, id = b.id, lines = lines,
        item = item, stat = L.GearScore and L:GearScore(b.str) or 0 }
    end
  end
  for _, c in ipairs(all) do
    facts(L, c)
    if c.item and not c.item.name then c.item.name = c.name end
  end
  local ws, goal = score(L, all)
  local groups, byKey = {}, {}
  for _, c in ipairs(all) do
    local g, cap = Rank.GroupOf(c.loc, dual)
    if g then
      groups[g] = groups[g] or { cap = cap }
      local list = groups[g]
      list[#list + 1] = c
    end
    byKey[c.key] = c
  end
  setWorth(all, groups, dual, ws, goal)
  for _, list in pairs(groups) do Rank.Pick(list, list.cap) end
  handsPick(all, dual)
  for _, c in ipairs(all) do
    local vs = c.vs or nil
    if c.best then -- a best piece compares with the worn one of its group it would replace (the weakest)
      local list = groups[(Rank.GroupOf(c.loc, dual))] or {}
      for i = #list, 1, -1 do if list[i].where == "worn" and list[i] ~= c then vs = list[i] break end end
    end
    if vs and c.item and vs.item then
      local a = { ilvl = c.ilvl, stats = c.item.stats, armor = c.item.armor, score = c.score }
      local b = { ilvl = vs.ilvl, stats = vs.item.stats, armor = vs.item.armor, score = vs.score }
      c.diff = Rank.Diff(a, b, ws, goal)
      c.diff.sets = c.sets
      c.diffVs = vs.name
      c.text = format("vs %s: %s", vs.name, Rank.DiffText(c.diff, c.unit, true))
    end
    if c.where == "bag" and not c.best then
      local ev = eval[c.key]
      if ev and ev.upgrade then
        ev.upgrade, ev.tie = false, false
        ev.outranked = { vs = c.vs and c.vs.name, where = c.vs and c.vs.where, below = c.below or 0, unit = c.unit,
          line = c.lost }
      end
    end
  end
  local byId = {}
  for _, c in ipairs(all) do if c.id and c.where ~= "worn" and not byId[c.id] then byId[c.id] = c end end
  Rank.byKey, Rank.byId, Rank.ws, Rank.goal = byKey, byId, ws, goal
  return byKey
end

-- "3.2% below your best shoulder, X (in the bags)" for an outranked piece; inside the margin, a tie with it
function Rank.BelowText(o, slot)
  if type(o) ~= "table" then return nil end
  if o.line then return o.line end -- #777: lost the hands loadout
  local where = o.where == "bank" and " (in the bank)" or (o.where == "bag" and " (in the bags)" or "")
  if (o.below or 0) < 0 then
    return format("a tie with your best %s, %s%s (inside the upgrade margin)", slot or "piece", tostring(o.vs or "?"), where)
  end
  local amount = o.unit == "%" and format("%.1f%%", abs(o.below or 0)) or format("%d points", floor(abs(o.below or 0) + 0.5))
  return format("%s below your best %s, %s%s", amount, slot or "piece", tostring(o.vs or "?"), where)
end

function Rank.SlotOf(equipLoc) return GROUP[equipLoc] end

-- The tooltip's line for a bag or bank piece from the last scan, or nil
function Rank.TipLine(id)
  local c = Rank.byId and Rank.byId[tonumber(id) or -1]
  if not (c and c.text) then return nil end
  if c.best then return "Best you own for its slot; " .. c.text end
  local o = { vs = c.vs and c.vs.name, where = c.vs and c.vs.where, below = c.below, unit = c.unit, line = c.lost }
  return Rank.BelowText(o, GROUP[c.loc]) .. "; " .. c.text
end
