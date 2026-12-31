-- Gear rank (#684): each slot's candidates (worn, bags, bank) on one score, /api/gear/rank's: one best per slot, two
-- for rings, trinkets and a dual-wield pair; the rest say how far below. The comparison line matches the site's.
local _, DR = ...

local Rank = {}
DR.GearRank = Rank

local format, abs, floor, max, tsort = string.format, math.abs, math.floor, math.max, table.sort
local co_create, co_resume, co_status, co_yield = coroutine.create, coroutine.resume, coroutine.status, coroutine.yield
local unpackT = table.unpack or unpack

local function pack(...) return { n = select("#", ...), ... } end
-- #1012: pcall that passes a coroutine's yields through (Lua 5.1 cannot yield across pcall): the gear scan job's pause
function Rank.PcallY(f, ...)
  local co = co_create(f)
  local r = pack(co_resume(co, ...))
  while r[1] and co_status(co) ~= "dead" do r = pack(co_resume(co, co_yield(unpackT(r, 2, r.n)))) end
  return unpackT(r, 1, r.n)
end

local GROUP = DR.Names.LOC_SLOT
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

function Rank.Margin()
  local A, M = DR.GearAdvise, DR.GearMath
  return A and A.Margin and A.Margin() or M and M.K and M.K.TIE_MARGIN or 0.003
end

-- The upgrade margin a piece must beat a worn one by: Advise's 0.3% of the goal on the model's score ("%"), else
-- the Gear page's factor on stat points (gear/live/Gear.lua's rule). nil unit: no margin.
function Rank.Edge(c)
  if c.where ~= "worn" or not c.unit then return c.score end
  if c.unit == "%" then -- #1385: a share of what the worn piece adds (c.adds, percent); not known: the fixed margin
    local Ed = DR.GearEdge
    c.enchanted = c.enchanted or Ed and Ed.Enchanted(c.link) or nil
    return c.score + (Ed and Ed.Margin(c.adds and c.adds / 100, c.enchanted) or Rank.Margin()) * 100
  end
  local m = DR.Live and DR.Live.GearMargin and DR.Live.GearMargin() or 1.10
  return c.score > 0 and c.score * m or c.score
end

-- Best first (worn before bags before bank on a tie; a worn piece keeps its place inside the margin); the first `cap`
-- are best, one main-hand-only and one off-hand-only at most. Each other one gets below (the weakest best's score
-- minus its own, negative inside the margin) and vs (that best).
function Rank.Pick(cands, cap)
  for _, c in ipairs(cands) do c.edge = Rank.Edge(c) end
  for _, c in ipairs(cands) do -- #938: equal but for more resistance beats the worn piece, margin or not
    for _, w in ipairs(c.where ~= "worn" and c.tie and cands or {}) do
      if w.where == "worn" and w.tie and c.tie > w.tie and abs((c.score - c.tie) - (w.score - w.tie)) < 1e-7 then
        c.edge, c.resWin = max(c.edge, w.edge + c.tie - w.tie), true
      end
    end
  end
  local Ed = DR.GearEdge
  for _, c in ipairs(cands) do -- #1385: strictly better than a worn piece (not an enchanted one) beats it, margin or not
    c.size = Ed and c.item and Ed.Size(c.item) or 0
    for _, w in ipairs(Ed and c.where ~= "worn" and c.item and cands or {}) do
      if w.where == "worn" and w.item and not w.enchanted and c.edge <= w.edge and c.score > w.score - 1e-7
        and Ed.Beats(c.item, w.item) > 0 then
        c.edge, c.domWin = w.edge + 1e-7 + max(0, c.score - w.score), true
      end
    end
  end
  tsort(cands, function(a, b)
    if a.edge ~= b.edge then return a.edge > b.edge end
    local wa, wb = WHERE[a.where] or 3, WHERE[b.where] or 3
    if wa ~= wb then return wa < wb end
    if a.size ~= b.size then return a.size > b.size end -- the bigger of two the model prices the same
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
function Rank.Gain(M, char, item, ctx, partner)
  local base = M.Goal(char, ctx)
  local worn, loadout = M.WearLoadout(char, item, partner)
  local goal = M.Goal(worn, ctx)
  if loadout then
    base = math.max(base, M.Goal(M.Wear(char, partner), ctx))    -- an off-hand is judged against the best without it
  end
  local den = (base ~= nil and base ~= 0) and base or 1
  return (goal - base) / den * 100
end

local ORDER = { "str", "agi", "sta", "int", "spi", "ap", "sp", "healing", "defense", "armor" }
local IN_ORDER = {}
for _, k in ipairs(ORDER) do IN_ORDER[k] = true end

local function statOf(x, k) return tonumber(k == "armor" and x.armor or (x.stats or {})[k]) or 0 end

-- The site's "If you replace" block: item level, each stat change with its worth (weight x change, percent of the
-- goal), and the score change. a, b: {ilvl, stats, armor, score}; weights: GearMath weights; goal: the goal now.
-- #1130: the ten of ORDER first, then every other stat the two differ in, the biggest worth first, none-weighted last.
function Rank.Diff(a, b, weights, goal)
  local out = { stats = {} }
  if a.ilvl and b.ilvl then out.ilvl = a.ilvl - b.ilvl end
  local den = (goal and goal ~= 0) and goal or nil
  local keys, rest, seen = {}, {}, {}
  for _, k in ipairs(ORDER) do keys[#keys + 1] = k end
  for _, x in ipairs({ a, b }) do
    for k in pairs(x.stats or {}) do
      if not IN_ORDER[k] and not seen[k] then seen[k] = true rest[#rest + 1] = k end
    end
  end
  local function add(k, list)
    local d = statOf(a, k) - statOf(b, k)
    if d == 0 then return end
    local w = weights and tonumber(weights[k])
    list[#list + 1] = { k = k, d = d, worth = (w and den) and w * d / den * 100 or nil }
  end
  for _, k in ipairs(keys) do add(k, out.stats) end
  local more = {}
  for _, k in ipairs(rest) do add(k, more) end
  tsort(more, function(x, y)
    local wx, wy = x.worth and abs(x.worth) or -1, y.worth and abs(y.worth) or -1
    if wx ~= wy then return wx > wy end
    return x.k < y.k
  end)
  for _, s in ipairs(more) do out.stats[#out.stats + 1] = s end
  if a.score and b.score then out.total = a.score - b.score end
  return out
end

local function signed(x, fmt) return (x >= 0 and "+" or "") .. format(fmt, x) end

-- #1130: a chance reads as percent ("+2% dodge"); a stat outside the ten reads in words ("-17 holy spell damage")
local PCT = { dodge = true, parry = true, block = true, crit = true, hit = true, spell_crit = true, spell_hit = true }
local function statText(s)
  local k = s.k
  if PCT[k] then
    local N = DR.Names
    return signed(s.d, "%g") .. "% " .. ((N and N.WORD and N.WORD[k]) or k:gsub("_", " "))
  end
  if IN_ORDER[k] then return signed(s.d, "%d") .. " " .. k end
  local school = k:match("^(%a+)_sp$")
  local res = k:match("^(%a+)_res$")
  local name = school and school .. " spell damage" or res and res .. " resistance" or k:gsub("_", " ")
  return signed(s.d, "%g") .. " " .. name
end

-- noSets: leave out the set bonuses (gear/Advise.lua paints them as their own lines)
function Rank.DiffText(diff, unit, noSets)
  local parts = {}
  if diff.ilvl and diff.ilvl ~= 0 then parts[#parts + 1] = "item level " .. signed(diff.ilvl, "%d") end
  for _, s in ipairs(diff.stats) do
    local t = statText(s)
    if s.worth then
      local w = tonumber(format("%.2f", s.worth)) -- #1130: a loss that rounds to zero prints "0.00", never "+-0.00"
      t = t .. " (" .. (w == 0 and s.worth < 0 and "0.00" or signed(s.worth, "%.2f")) .. "%)"
    end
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

-- #694: each candidate's set change against the worn piece it replaces (the best of its group's); the worth is added to
-- a PvP model score, a PvE one has it already (Sets.With, #898). cands of one group share the worn slots. pvpType: ws and goal are a PvP goal's, the PvP sets count.
local function setWorth(all, groups, dual, ws, goal, pvpType)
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
      local ch, w = S.Swap(worn, slots, id, ws, goal, pvpType)
      c.sets = #ch > 0 and ch or nil
      if pvpType and c.unit == "%" and w ~= 0 then c.score = c.score + w end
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

-- The picked leveling build (#1415), else the kept spec of the active talent group (the main spec the bag marks are for), else the model's first
function Rank.ActiveSpec(GM)
  if not (GM and GM.Kept) then return nil end
  local ok, kept = pcall(GM.Kept, GM)
  if not (ok and type(kept) == "table") then return nil end
  local g = DR.Talents.Group()
  for _, s in ipairs(kept) do if s.picked then return s end end
  for _, s in ipairs(kept) do if s.group == g then return s end end
  return kept[1]
end

-- #1012: the model's gains are kept while the model, the verdict's inputs (gear/Tip.lua T.Inputs), the worn links and
-- every candidate's link stay the same: a scan with nothing changed ranks nothing again. Rank.gainRuns counts the runs.
local gainMemo = {}
Rank.gainRuns = 0
function Rank.ForgetGains() gainMemo = {} end
local function gainSig(GM, spec, cands)
  local Tip = DR.GearTip
  if not (Tip and Tip.Inputs) then return nil end
  local t = Tip.Inputs(spec and spec.key, {})
  t[#t + 1] = GM
  for i = 1, #t do t[i] = tostring(t[i]) end
  for s = 1, 19 do t[#t + 1] = GetInventoryItemLink and GetInventoryItemLink("player", s) or "" end
  for _, c in ipairs(cands) do t[#t + 1] = c.key .. "=" .. tostring(c.link) end
  return table.concat(t, ";")
end

-- cands: {key, where, link, loc, lines, name, stat, item}; fills c.score (model gain % or stat points) and c.unit.
-- pause: the gear scan job's, between model calls (then the model runs under Rank.PcallY).
local function score(L, cands, pause)
  local A = DR.GearAdvise
  local GM = A and A.Model and A.Model()
  local items = {}
  for i, c in ipairs(cands) do
    c.item = c.item or (A and A.Piece and A.Piece(c.link, c.lines, c.loc, c.name)) or nil
    items[i] = c.item
  end
  local got, ws, goal
  local spec = Rank.ActiveSpec(GM)
  local sig = GM and GM.Gains and #items == #cands and gainSig(GM, spec, cands)
  if sig and gainMemo.sig == sig then
    got, goal, ws = gainMemo.got, gainMemo.goal, gainMemo.ws
  elseif GM and GM.Gains and #items == #cands then
    local pc = pause and Rank.PcallY or pcall
    Rank.gainRuns = Rank.gainRuns + 1
    local ok, g, b = pc(GM.Gains, GM, spec, items, nil, pause)
    if ok and type(g) == "table" and #g == #cands then got, goal = g, b end
    if got and GM.Worth then
      if pause then pause() end
      local okW, w = pc(GM.Worth, GM, spec, nil, pause)
      ws = okW and w or nil
    end
    gainMemo = got and { sig = sig, got = got, goal = goal, ws = ws } or {}
  end
  for i, c in ipairs(cands) do
    if got then c.score, c.unit = got[i], "%" else c.score, c.unit = tonumber(c.stat) or 0, "points" end
    local S = DR.GearSituational
    c.tie = S and S.Points(c.item) * S.K.RES_TIE or 0
    c.score = c.score + c.tie
  end
  return ws, goal, spec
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

-- {[group] = its candidates, cap, worn} of candidates on one score
function Rank.Groups(all, dual)
  local groups = {}
  for _, c in ipairs(all) do
    local g, cap = Rank.GroupOf(c.loc, dual)
    if g then
      local list = groups[g] or { cap = cap }
      groups[g] = list
      list[#list + 1], list.worn = c, list.worn or c.where == "worn"
    end
  end
  return groups
end

-- Marks the best of each group, the hands as one loadout
function Rank.Best(all, groups, dual)
  for _, list in pairs(groups) do Rank.Pick(list, list.cap) end
  handsPick(all, dual)
end

-- #950: {[key] = line} of the pieces to keep for PvP: the best you own per slot for each kept spec, by the PvP model
-- for the settings' type. all: Run's candidates, left alone; the answer is kept while they and the settings are the same.
local pvpKept = {}
function Rank.PvpKeep(all, dual, spec, pause)
  local A, GS = DR.GearAdvise, DR.GearSettings
  local GM = A and A.Model and A.Model()
  if not (GM and GM.Gains and GM.PVP_MIX and spec) then return {} end
  local specs, sig = { spec }, { GS.gen, GS.PvpType(), tostring(UnitLevel and UnitLevel("player")), DR.GearTip and DR.GearTip.specGen or 0 }
  for _, s in ipairs(GM.Kept and GS.SpecKept(2) and GM:Kept() or {}) do if s.key ~= spec.key then specs[#specs + 1] = s end end
  local list = {}
  for _, c in ipairs(all) do if c.item then list[#list + 1] = c end end
  for _, s in ipairs(specs) do sig[#sig + 1] = tostring(s.key) end
  for _, c in ipairs(list) do sig[#sig + 1] = c.key .. "=" .. tostring(c.link) end
  sig = table.concat(sig, ";")
  if pvpKept.sig == sig then return pvpKept.out end
  local items, out = {}, {}
  local kind = DR.GearTip and DR.GearTip.PVP_WORD[GS.PvpType()] or GS.PvpType()
  for i, c in ipairs(list) do items[i] = c.item end
  for _, s in ipairs(specs) do
    local gains, goal = GM:Gains(s, items, GM.PVP_MIX, pause)
    if pause then pause() end
    local ws = gains and GM:Worth(s, GM.PVP_MIX[1], pause)
    local cands = {}
    for i, c in ipairs(gains and list or {}) do
      cands[i] = { key = c.key, where = c.where, link = c.link, loc = c.loc, id = c.id, name = c.name, score = gains[i], unit = "%" }
    end
    local groups = Rank.Groups(cands, dual)
    setWorth(cands, groups, dual, ws, goal, GS.PvpType())
    Rank.Best(cands, groups, dual)
    local best = {}
    for g, group in pairs(groups) do
      for _, n in ipairs(group) do
        if n.best and n.where ~= "worn" and (group.worn or n.score > 0) then best[n.where .. n.link] = GROUP[n.loc] or g end
      end
    end
    for _, n in ipairs(cands) do -- (by link: of two equal copies the surplus rule sells one, whichever it is)
      local slot = best[n.where .. n.link]
      if slot and not out[n.key] then
        out[n.key] = format("your best %s for PvP as %s (%s)", slot, s.name or s.key, kind)
      end
    end
  end
  pvpKept.sig, pvpKept.out = sig, out
  return out
end

local WHERE_TEXT = { bag = " (in the bags)", bank = " (in the bank)", worn = "" }
local function worst(list, c, two)
  local Off = DR.GearOffSpec
  if Off then return Off.Baseline(list, c, two) end
  for i = #list, 1, -1 do if list[i].where == "worn" and list[i] ~= c then return list[i] end end
end

-- #1253: the scan's verdict of a best bag piece, its main-spec row against the main spec's own pieces. It stays kept
-- (ev.upgrade) inside the margin too: it is the slot's best owned. Kept with the gains while nothing moves.
local function rebase(L, st, c, ev, pause)
  local A = DR.GearAdvise
  if not (ev.model and c.item and A and A.Rebase) then return end
  local memo = gainMemo.based or {}
  gainMemo.based = memo
  local m = memo[c.key]
  if not (m and m.was == ev.model and m.sig == st.sig) then
    m = { was = ev.model, sig = st.sig, now = A.Rebase(L, ev.model, st, c.item, c.loc, L.EQUIP_SLOTS and L.EQUIP_SLOTS[c.loc], pause) }
    memo[c.key] = m
  end
  ev.model = m.now
end

-- pieces/eval: Live:ScanGear's; eq(slot): the worn reader; bank: {{str}} wearable now; pause: the scan job's (#1012).
-- Returns {[key] = cand}.
-- #1385: what a worn piece adds, asked only where an owned piece is inside the fixed margin of it (Rank.Edge reads it)
local function wornAdds(groups, spec, pause)
  local A = DR.GearAdvise
  local GM = A and A.Model and A.Model()
  if not (GM and GM.AddsNow) then return end
  local cap, pc = Rank.Margin() * 100, pause and Rank.PcallY or pcall
  for _, list in pairs(groups) do
    for _, w in ipairs(list) do
      local slot = w.where == "worn" and w.unit == "%" and tonumber(tostring(w.key):match("^worn:(%d+)$"))
      for _, c in ipairs(slot and list or {}) do
        local d = c.where ~= "worn" and c.score - w.score
        if d and d > -1e-7 and d < cap then
          local ok, adds = pc(GM.AddsNow, GM, spec, slot)
          w.adds = ok and adds and adds * 100 or nil
          break
        end
      end
    end
  end
end

function Rank.Run(L, pieces, eq, eval, bank, pause)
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
  local ws, goal, spec = score(L, all, pause)
  local groups, byKey = Rank.Groups(all, dual), {}
  for _, c in ipairs(all) do byKey[c.key] = c end
  setWorth(all, groups, dual, ws, goal)
  wornAdds(groups, spec, pause)
  Rank.Best(all, groups, dual)
  local Off = DR.GearOffSpec
  local st = Off and Off.Mark(all, spec, dual)
  for _, c in ipairs(all) do
    local vs, based = c.vs or nil, false
    if c.best then -- a best piece compares with the worn one of its group it would replace (the weakest); #1253: or, off-spec worn, the next best owned
      vs, based = worst(groups[(Rank.GroupOf(c.loc, dual))] or {}, c, st and st.two)
      based = based and vs.where
    end
    if vs and c.item and vs.item then
      local a = { ilvl = c.ilvl, stats = c.item.stats, armor = c.item.armor, score = c.score }
      local b = { ilvl = vs.ilvl, stats = vs.item.stats, armor = vs.item.armor, score = vs.score }
      c.diff = Rank.Diff(a, b, ws, goal)
      c.diff.sets = c.sets
      c.diffVs, c.vsWorn = vs.name, vs.where == "worn"
      c.based = based or nil
      c.text = format("vs %s%s: %s", vs.name, based and WHERE_TEXT[based] or "", Rank.DiffText(c.diff, c.unit, true))
    end
    if c.where == "bag" and c.best and c.resWin and eval[c.key] and not eval[c.key].upgrade then -- the stat-points path
      local ev = eval[c.key]
      ev.upgrade, ev.tie, ev.same, ev.cmp = true, false, nil, nil
    end
    if st and c.where == "bag" and c.best and eval[c.key] then rebase(L, st, c, eval[c.key], pause) end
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
  if Off then Off.state = st end
  if DR.GearSituational then DR.GearSituational.Mark(all, dual, eval, spec) end
  local GS = DR.GearSettings
  if GS and GS.KeepPvp and GS.KeepPvp() then
    local okP, keep = (pause and Rank.PcallY or pcall)(Rank.PvpKeep, all, dual, spec, pause)
    if not okP then DR:Error("gear pvp keep", keep) keep = {} end
    for key, why in pairs(keep) do
      byKey[key].pvp = why
      if eval[key] then eval[key].pvp = why end
    end
  end
  return byKey
end

-- "3.2% below your best shoulder, X (in the bags)" for an outranked piece; inside the margin, a tie with it
function Rank.BelowText(o, slot)
  if type(o) ~= "table" then return nil end
  if o.line then return o.line end -- #777: lost the hands loadout
  local where = o.where == "bank" and " (in the bank)" or (o.where == "bag" and " (in the bags)" or "")
  if (o.below or 0) < (o.unit == "%" and 0.05 or 0) then -- never "0.0% below"
    return format("a tie with your best %s, %s%s (inside the upgrade margin)", slot or "piece", tostring(o.vs or "?"), where)
  end
  local amount = o.unit == "%" and format("%.1f%%", abs(o.below or 0)) or format("%d points", floor(abs(o.below or 0) + 0.5))
  return format("%s below your best %s, %s%s", amount, slot or "piece", tostring(o.vs or "?"), where)
end

-- The one-handers in the bags and the bank at the last scan, as the model reads them: what an off-hand goes with over a
-- worn two-hander (gear/Live.lua loadoutAt).
function Rank.OneHanders()
  local out = {}
  for _, c in pairs(Rank.byKey or {}) do
    local it = c.item
    if c.where ~= "worn" and it and it.weapon and it.slot == "mainhand" and it.hands ~= "2h" then out[#out + 1] = it end
  end
  return out
end

function Rank.SlotOf(equipLoc) return GROUP[equipLoc] end

-- The stats won (green) and lost (red), as many a line as fit: "+6 Strength, +12 Stamina"
local function inWords(s)
  local word = not PCT[s.k] and DR.Names.WORD[s.k]
  return word and signed(s.d, "%g") .. " " .. word or statText(s)
end
local function statLines(stats, out)
  for _, up in ipairs({ true, false }) do
    local color, cur = up and { 0.3, 1, 0.3 } or { 1, 0.4, 0.4 }, nil
    for _, s in ipairs(stats) do
      if (s.d > 0) == up then
        local text = inWords(s)
        if cur and #cur[1] + 2 + #text <= 42 then cur[1] = cur[1] .. ", " .. text
        else cur = { text, color }; out[#out + 1] = cur end
      end
    end
  end
end

-- The tooltip's lines for a bag or bank piece from the last scan (#1298): {{text, color}}. The best piece of the slot where
-- it is not the worn one (the score rows are against that), then the stats that change.
local AT = { bag = " (bags)", bank = " (bank)" }
function Rank.TipLines(id)
  local c = Rank.byId and Rank.byId[tonumber(id) or -1]
  if not (c and c.text) then return {} end
  local GS, T, out, NOTE = DR.GearSettings, DR.GearTip, {}, { 0.8, 0.8, 0.8 }
  local scored = T and T.On() and not (GS and GS.Own(1))
  local slot, vs = GROUP[c.loc] or "piece", c.vs
  if slot == "finger" then slot = "ring" end
  if c.best then out[1] = { "Best you own for its slot", NOTE }
  elseif c.lost then out[1] = { c.lost, NOTE }
  elseif vs and not (c.vsWorn and scored) then
    local below = c.below or 0
    out[1] = { format("Your best %s: %s%s\t%s", slot, tostring(vs.name or "?"), AT[vs.where or 0] or "",
      c.unit == "%" and DR.Tip.Pct(-below) or format("%d points", -floor(below + 0.5))), NOTE }
  end
  if c.diff and #c.diff.stats > 0 then
    if #out == 0 or c.best or c.lost then out[#out + 1] = { format("Stats vs %s%s:", tostring(c.diffVs), AT[c.based or 0] or ""), NOTE } end -- (#1253: based, a piece not worn)
    statLines(c.diff.stats, out)
  end
  return out
end
