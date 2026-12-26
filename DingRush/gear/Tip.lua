-- Item tooltip block (#754): item level and the gear model's percent per spec of the class, and the PvP model's under it.
-- A piece not worn: the change against what it replaces. A worn one: what it adds over an empty slot. One score: the advice's.
-- T.Hover is the item tooltip hook: what it draws is kept per link until an input of the block moves (#1010).
local _, DR = ...

local T = { memo = {}, size = 0, specGen = 0, built = 0, pvp = {}, pvpSize = 0, wornGen = 0, itemGen = 0, readGen = 0, unread = {}, pvpBuilt = 0 }
DR.GearTip = T

local floor, format, tconcat = math.floor, string.format, table.concat
local type, tonumber, tostring, pairs, ipairs, pcall = type, tonumber, tostring, pairs, ipairs, pcall
local MEMO_MAX = 400
local SKIP_LOC = { INVTYPE_BODY = true, INVTYPE_TABARD = true, INVTYPE_BAG = true, INVTYPE_QUIVER = true }
-- {talent tree, the short word the tooltip shows}; a paladin reads Tank, Heal, Ret
local SPECS = DR.Names.SPECS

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

-- Every spec of the class: {tree, word, role, cls, main, kept, n (the kept spec's number in the Gear settings)}, main first.
function T.Specs()
  local L, GR = DR.Live, DR.GearReview
  local cls = myClass()
  local list = cls and SPECS[cls]
  if not (list and L) then return nil end
  local active = norm(L.ActiveTree and L.ActiveTree() or (L.GearSpec and L:GearSpec()))
  local okO, off = pcall(function() return GR and GR.OffspecWho and GR.OffspecWho(L) end)
  off = okO and type(off) == "table" and off or nil
  local out, mainAt = {}, nil
  for i, s in ipairs(list) do
    local tree = s[1]
    local e = { tree = tree, word = s[2], cls = cls }
    if active ~= "" and (active == tree or active:find(tree, 1, true)) then
      local _, role = L:GearRole()
      e.role, e.main, e.kept, e.n = role, true, true, 1
      mainAt = i
    elseif off and norm(off.label) == tree then
      e.role, e.kept, e.n = off.role, true, 2
    else
      e.role = roleOf(cls, tree)
    end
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
  return id, itemLevel(link), DR.GearAdvise and DR.GearAdvise.LinkStats(link), equipLoc
end

-- The inventory slot among `slots` this very piece is worn in, or nil; a bare "item:123" is matched by its id alone
function T.WornAt(link, slots)
  local key = DR.GearPair and DR.GearPair.KeyOf
  if not key then return nil end
  local id, roll, fields = key(link)
  for _, sl in ipairs(id and slots or {}) do
    local ok, w = pcall(DR.WornLink, sl) -- (#1048: the real trinket during a swap, as the model wears it)
    local wid, wroll = nil, nil
    if ok and w then wid, wroll = key(w) end
    if wid == id and (fields == 1 or wroll == roll) then return sl end
  end
end

-- The points of what is worn, {[slot] = points, total}, at a weights table: what a player's own numbers and the stand-in
-- weights measure a change against
local wornPts = {}
local function wornPoints(w, s)
  if wornPts[w] then return wornPts[w] end
  local L, E, out = DR.Live, DR.GearMath.Effects, { total = 0 }
  for sl = 1, 18 do
    local e = L:EquippedEval(sl, L:GearSpec())
    if e then
      out[sl] = L.ScoreAt(E.Fold(DR.ItemStats(e.link) or {}, e.lines, s.role), w, s.role, s.cls)
      out.total = out.total + out[sl]
    end
  end
  wornPts[w] = out
  return out
end

-- The same change by weights: percent of everything worn for a player's own numbers, of the goal for the stand-in
local function byWeights(w, s, stats, lines, loc, slots, at)
  local L, E, A = DR.Live, DR.GearMath.Effects, DR.GearAdvise
  local pts, on = L.ScoreAt(E.Fold(stats, lines, s.role), w, s.role, s.cls), wornPoints(w, s)
  local gone
  if at then gone = 0
  elseif loc == "INVTYPE_2HWEAPON" then gone = (on[16] or 0) + (on[17] or 0)
  elseif A.WantsLoadout(loc, L) then gone = on[16] or 0
  else
    for _, sl in ipairs(A.Targets(L, loc, slots)) do gone = math.min(gone or math.huge, on[sl] or 0) end
  end
  local d = pts - (gone or 0)
  local SI = DR.GearStandIn
  return SI and SI.Percent(w, d) or (on.total > 0 and d / on.total * 100) or nil
end

-- The verdict's change for a spec, percent: against the worn piece it replaces best (two rings)
local function ofVerdict(v, tree)
  local best
  local function take(rows)
    for _, r in ipairs(rows or {}) do
      local k = norm(r.spec and (r.spec.key or r.spec.name))
      if not r.stub and r.delta and (k == tree or (tree == "feral" and k == "bear")) and (not best or r.delta > best) then best = r.delta end
    end
  end
  for _, e in ipairs(v and v.each or {}) do take(e.rows) end
  if not best then take(v and v.rows) end
  return best and best * 100
end

-- One cell a spec: {tree, word, main, kept, pct, own (a player's own weights), est (the stand-in weights)}; the model's
-- where it reads the piece. shown: the advice's verdict for this link, so its numbers are these.
local function cellsOf(link, lines, stats, loc, shown)
  local A, GM, GS, L = DR.GearAdvise, DR.GearModel, DR.GearSettings, DR.Live
  local slots, specs = L.EQUIP_SLOTS[loc], T.Specs()
  if not (slots and specs and GM and GM.SpecOf) then return nil end
  local at = T.WornAt(link, slots)
  local ask, askTree = {}, {}
  for _, s in ipairs(specs) do
    s.own = s.n and GS and GS.Own(s.n) or nil
    s.spec = not s.own and GM.SpecOf(s.tree, s.role) or nil
    if s.spec and at then
      local ok, d = pcall(GM.Adds, GM, s.spec, at)
      s.pct = ok and d and d * 100 or nil
    elseif s.spec then
      s.pct = ofVerdict(shown, s.tree)
      if not s.pct then ask[#ask + 1], askTree[#askTree + 1] = s.spec, s end
    end
  end
  if #ask > 0 then
    local v = A.Judge(L, A.Piece(link, lines, loc), loc, slots, nil, ask, true)
    for _, s in ipairs(askTree) do s.pct = v and not v.stub and ofVerdict(v, s.tree) or nil end
  end
  local cells = {}
  for _, s in ipairs(specs) do
    local w = s.own or not s.pct and L.ModelWeights(s.tree, s.role)
    if w and next(w) then s.pct, s.est = byWeights(w, s, stats, lines, loc, slots, at), not s.own or nil end
    if s.pct then
      cells[#cells + 1] = { tree = s.tree, word = s.word, main = s.main, kept = s.kept, pct = s.pct, own = s.own and true or nil, est = s.est }
    end
  end
  return #cells > 0 and cells or nil, at
end

-- The percents by spec for a link, kept until an input of the model's verdict changes (T.Inputs)
local scoreStamp, scoreNow = {}, {}
function T.Scores(link, lines)
  local A = DR.GearAdvise
  local shown = A and A.shown
  if A then A.shown = nil end
  T.Inputs(false, scoreNow)
  scoreNow[3] = T.readGen
  local Off = DR.GearOffSpec
  scoreNow[11] = Off and Off.state and Off.state.sig or false -- #1253: the main spec's own pieces, off-spec gear worn
  local same = true
  for i = 1, 11 do if scoreStamp[i] ~= scoreNow[i] then same, scoreStamp[i] = false, scoreNow[i] end end
  if not same then T.memo, T.size, wornPts = {}, 0, {} end
  local got = T.memo[link]
  if got ~= nil then return got or nil end
  local id, ilvl, stats, loc = readItem(link)
  if not id then
    T.memo[link], T.size = false, T.size + 1
    return nil
  end
  if not stats then T.unread[id] = true return { id = id, ilvl = ilvl } end -- not loaded yet: not kept
  if not (A and A.Model and A.Model() and DR.Live) then return { id = id, ilvl = ilvl } end
  local ok, cells, at = pcall(cellsOf, link, lines, stats, loc, shown and shown.link == link and shown.v or nil)
  if not ok then DR:Error("gear tooltip score", cells) cells = nil end
  got = { id = id, ilvl = ilvl, cells = cells or nil, worn = at }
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

-- Tip.Line with a tab in its text (#1298): the name on the left, its number in the tooltip's right column
local oneLine = DR.Tip.Line
function DR.Tip.Line(tt, text, color)
  text = DR.Plain(text) -- (a secret value is skipped before anything reads it)
  local a, b = tostring(text):match("^(.-)\t(.*)$")
  if not a then return oneLine(tt, text, color) end
  if not (tt and tt.AddDoubleLine) then return oneLine(tt, a .. "  " .. b, color) end
  local c = color or DR.Tip.NOTE
  tt:AddDoubleLine(a, b, c[1], c[2], c[3], c[1], c[2], c[3])
end

-- A change in percent, green up, red down, grey for none or a tie; bare: what a worn piece adds, no sign
function DR.Tip.Pct(p, tie, bare)
  if math.abs(p) < 0.05 then p = 0 end
  local c = (p == 0 or tie) and "9d9d9d" or p > 0 and "4dff4d" or "ff6666"
  return format((p == 0 or bare) and "|cff%s%.1f%%|r" or "|cff%s%+.1f%%|r", c, p)
end

-- A spec's word: the main one in gold, one you do not keep in grey
local function specName(c, more)
  local text = c.word .. (more or "")
  return c.main and "|cffffd100" .. text .. "|r" or c.kept and text or "|cff9d9d9d" .. text .. "|r"
end

-- #950: the PvP score of each spec for a link, {cells = {{word, main, kept, score, gain, vs, worn}}}. Kept by link until the
-- type or another setting, a talent, the level or the worn gear changes; one model call per spec (a ring: two).
T.PVP_WORD = { bg = "battlegrounds", duel = "duels", world = "world" }
function T.PvpScores(link, lines)
  local GS, GM, A, L = DR.GearSettings, DR.GearModel, DR.GearAdvise, DR.Live
  if not (GS and GS.ShowPvp and GS.ShowPvp() and GM and GM.PvpScore and A and L) then return nil end
  local kind = GS.PvpType()
  if T.pvpType ~= kind or T.pvpSet ~= GS.gen or T.pvpSpec ~= T.specGen or T.pvpWorn ~= T.wornGen then
    T.pvp, T.pvpSize, T.pvpType, T.pvpSet, T.pvpSpec, T.pvpWorn = {}, 0, kind, GS.gen, T.specGen, T.wornGen
    GM.PvpClear()
  end
  local got = T.pvp[link]
  if got ~= nil then return got or nil end
  local id, _, stats = readItem(link)
  if id and not stats then return nil end -- not loaded yet: not kept
  local specs = id and T.Specs()
  local cells = {}
  if specs then
    local _, _, loc = L._.itemInstant(id)
    local item, slots = A.Piece(link, lines, loc), L.EQUIP_SLOTS[loc]
    for _, s in ipairs(slots and specs or {}) do
      local ok, r = pcall(GM.PvpScore, GM, s, item, loc, slots, s.kept)
      if not ok then DR:Error("gear pvp score", r) break end
      if r then
        r.word, r.main, r.kept = s.word, s.main, s.kept
        cells[#cells + 1] = r
      end
    end
  end
  got = #cells > 0 and { kind = kind, cells = cells } or false
  T.pvpBuilt = T.pvpBuilt + 1
  if T.pvpSize >= MEMO_MAX then T.pvp, T.pvpSize = {}, 0 end
  T.pvp[link], T.pvpSize = got, T.pvpSize + 1
  return got or nil
end

-- "PvP (battlegrounds)", then a row a spec: "Tank vs Lawbringer Helm  +1.2%" for each kept spec, or what a worn piece
-- adds over an empty slot, "Tank  3.1%", for every spec.
function T.PvpLines(link, lines)
  local s = T.PvpScores(link, lines)
  local out = {}
  for _, c in ipairs(s and s.cells or {}) do
    if c.worn then
      out[#out + 1] = specName(c) .. "\t" .. DR.Tip.Pct(c.score, nil, true)
    elseif c.kept then
      local names = {}
      for i, l in ipairs(c.vs) do names[i] = tostring(l):match("%[(.-)%]") or "the worn piece" end
      out[#out + 1] = format("%s%s\t%s", specName(c), #names > 0 and " vs " .. tconcat(names, " and ") or ", empty slot", DR.Tip.Pct(c.gain))
    end
  end
  if #out > 0 then table.insert(out, 1, format("PvP (%s)%s", T.PVP_WORD[s.kind] or s.kind, s.cells[1].worn and ", worn, adds:" or "")) end
  return out
end

local function showPve()
  local GS = DR.GearSettings
  return not (GS and GS.ShowPve) or GS.ShowPve()
end

function T.Never(link) local A = DR.GearAdvise return A and A.Never and A.Never(link) or false end

-- The lines (#1298): a row a spec, "Tank  +3.7%", the main one first (a worn piece: "Worn, adds over an empty slot:" above
-- them), the PvP rows, then the gear set's (#1040) and "Item level 47". "~": the stand-in weights. Then how many are PvE
-- rows, and how many come before those last two. showPve and showPvp pick the score rows (#950).
function T.Lines(link, lines)
  local s = T.Scores(link, lines)
  local set = DR.GearSetLabel and DR.GearSetLabel.Line(tostring(link):match("item:(%d+)"))
  if not s then
    if set then return { set }, 0, 0 end
    return nil
  end
  local out, head, foot = {}, 0, 0
  if not T.Never(link) then -- (a type the class never learns: no spec's percent)
    if s.cells and showPve() then
      if s.worn then out[1] = "Worn, adds over an empty slot:" end
      for _, c in ipairs(s.cells) do
        local rank = rankOf(c, s.id, lines)
        out[#out + 1] = specName(c, (rank and format(" #%d", rank) or "") .. (c.own and " (your own weights)" or "")) .. "\t"
          .. (c.est and "~" or "") .. DR.Tip.Pct(c.pct, nil, s.worn)
      end
    end
    head = #out
    for _, l in ipairs(T.PvpLines(link, lines)) do out[#out + 1] = l end
    foot = #out
  end
  out[#out + 1] = set
  out[#out + 1] = s.ilvl and format("Item level %d", s.ilvl) or nil
  if #out == 0 then return nil end
  return out, head, foot
end

-- Called for every item tooltip (gear/live/Gear.lua's hook): the block under the verdict; the advice's own rows
-- (A.after: the worn pieces, the stats) go under the PvE scores
function T.Paint(tt, id, lines)
  local A = DR.GearAdvise
  local after = A and A.after
  if A then A.after = nil end
  if not (T.On() and tt and DR.Tip and DR.Tip.Line) then return end
  local shut = A and A.NotYet and A.NotYet(id) and DR.Tip.GREY -- #1184: grey, no colours
  local function line(text, color) DR.Tip.Line(tt, shut and DR.Tip.Strip(text) or text, shut or color) end
  local okL, _, link = pcall(function() if tt.GetItem then return tt:GetItem() end end)
  link = okL and type(link) == "string" and link:find("item:", 1, true) and link or (id and "item:" .. tostring(id))
  local text, head, foot
  if link then text, head, foot = T.Lines(link, lines) end
  text = text or {}
  for i = 1, head or 0 do line(text[i], { 0.75, 0.85, 1 }) end
  for _, l in ipairs(after and after.id == id and after or {}) do line(l[1], l[2]) end
  for i = (head or 0) + 1, #text do line(text[i], i <= foot and { 0.75, 0.85, 1 } or DR.Tip.GREY) end
end

-- #1010: what the hook drew for a link and its count of data lines (a compare tooltip has one more), drawn again while
-- nothing it reads moved (the game repaints a shown tooltip about 5 times a second). Two halves of MEMO_MAX / 2 links: a
-- full new half makes the old one go. fight: the links whose ranks a fight's hover read (it draws nothing).
local drawn = { new = {}, old = {}, n = 0, gone = {}, goneOld = {}, why = "forget", linkOf = {}, fight = {} }
local stamp, now = {}, {}
-- why: the input that moved (the debug timings' "miss after <why>" for a link drawn before it)
function T.Forget(why)
  drawn.gone, drawn.goneOld, drawn.why = drawn.new, drawn.old, "miss after " .. (why or "a forget")
  drawn.new, drawn.old, drawn.n, drawn.linkOf, drawn.fight = {}, {}, 0, {}, {}
end
local INPUT = { "talents", "worn gear", "item read", "gear settings", "level", "class data", "spec", "PvE shown", "PvP shown",
  "PvP type", "route", "gear scan", "gear ranks" }

-- The inputs of a piece's model verdict into t[1..10]: talents, worn gear and level, a loaded item, the gear settings
-- and mode, the class data, the spec (the bag scan's memo keeps a piece's verdict by them, #1012)
function T.Inputs(spec, t)
  local GS = DR.GearSettings
  t[1], t[2], t[3], t[4] = T.specGen, T.wornGen, T.itemGen, GS and GS.gen or 0
  t[5], t[6], t[7] = tonumber(UnitLevel("player")) or 0, DR.GearMath and DR.GearMath.loads or 0, spec or false
  t[8] = GS and GS.ShowPve and GS.ShowPve() or false
  t[9] = GS and GS.ShowPvp and GS.ShowPvp() or false
  t[10] = GS and GS.PvpType and GS.PvpType() or false
  return t
end

-- Every input of the block: the verdict's (T.Inputs), the route and the last gear scan (ranks, sets). A change forgets
-- every link.
local function current(L, spec)
  local R = DR.GearRank
  T.Inputs(spec, now)
  now[3] = T.readGen
  now[11], now[12], now[13] = L.route or false, L.gearEval or false, R and R.byId or false
  local moved
  for i = 1, 13 do
    if stamp[i] ~= now[i] then moved, stamp[i] = moved or i, now[i] end
  end
  if moved then T.Forget(INPUT[moved]) end
end

local function draw(tt, list)
  local line = DR.Tip.Line
  for i = 1, #list, 2 do line(tt, list[i], list[i + 1] or nil) end
end

-- #1010: an item the block and the advice say nothing of (no slot, no gear class, no set): a reagent, a quest item
local function gearish(L, id)
  local ok, classID, _, loc = pcall(L._.itemInstant, id)
  if not ok then return false end
  if loc and L.EQUIP_SLOTS[loc] then return true end
  if (classID == 2 or classID == 4) and loc and loc ~= "" and not SKIP_LOC[loc] then return true end
  local S = DR.GearSetLabel
  return S and S.Of and S.Of(id) ~= nil or false
end

-- The hook's work; returns what the run was, for the debug timings: hit, a miss and its reason, not gear, in a fight
local function hover(L, tt, data, id)
  if not gearish(L, id) then return "not gear" end
  local spec = L:GearSpec()
  local okL, _, link = false, nil, nil
  if tt.GetItem then okL, _, link = pcall(tt.GetItem, tt) end
  link = okL and type(link) == "string" and link:find("item:", 1, true) and link or ("item:" .. tostring(id))
  local fight = L._.inCombat() or not (DR.Tip and DR.Tip.Line)
  current(L, spec)
  local rows = #data.lines
  local new, old = drawn.new[link], drawn.old[link]
  local got = new and new[rows] or old and old[rows]
  if got then -- (its lines and ranks were read when it was drawn: the same data, the same spec)
    if fight then return "fight, kept" end
    T.hits = (T.hits or 0) + 1
    draw(tt, got)
    return "hit"
  end
  if fight and drawn.fight[link] == rows then return "fight, read" end
  local why = (new or old) and "miss rows" or T.unread[id] and "miss not loaded"
    or (drawn.gone[link] or drawn.goneOld[link]) and drawn.why
    or drawn.linkOf[id] and "miss link differs" or "miss new link"
  local okv = L._.okv
  local lines = {}
  for _, l in ipairs(data.lines) do
    if type(l) == "table" then
      lines[#lines + 1] = { left = okv(l.leftText) and l.leftText or "", right = okv(l.rightText) and l.rightText or "" }
    end
  end
  if spec then L:ReadRanks(lines, spec, id) end
  if fight then drawn.fight[link] = rows return "fight" end
  local A, line, report, failed = DR.GearAdvise, DR.Tip.Line, DR.Error, false
  local rec = {}
  DR.Tip.Line = function(t, text, color)
    rec[#rec + 1], rec[#rec + 2] = text, color or false
    return line(t, text, color)
  end
  DR.Error = function(...) failed = true; return report(...) end
  local ok, err = pcall(function()
    local shut = A and A.NotYet and A.NotYet(id) -- #1184: first, the site's line for a raid not open yet
    if shut then DR.Tip.Line(tt, shut, DR.Tip.GREY) end
    if spec and A and A.Hover and A.Model and A.Model() then A.Hover(L, tt, id, lines) end
    T.Paint(tt, id, lines)
  end)
  DR.Tip.Line, DR.Error = line, report
  if not ok then error(err, 0) end
  if failed or not (A and A.LinkStats(link)) then T.unread[id] = true return why end -- an error or an item not loaded yet: not kept
  if drawn.n >= MEMO_MAX / 2 then drawn.old, drawn.new, drawn.n, drawn.linkOf, drawn.fight = drawn.new, {}, 0, {}, {} end
  local e = drawn.new[link]
  if not e then e, drawn.n = {}, drawn.n + 1; drawn.new[link] = e end
  e[rows], drawn.linkOf[id] = rec, link
  return why
end

-- Debug mode (/dr debug): each run is timed as "item tooltip: <what it was>" and "item tooltip: on <tooltip>" (#1010)
local KNOWN_TT = { GameTooltip = true, ShoppingTooltip1 = true, ShoppingTooltip2 = true, ItemRefTooltip = true,
  ItemRefShoppingTooltip1 = true, ItemRefShoppingTooltip2 = true }
local function note(Perf, key, ms, kb) Perf.Count(key, ms, kb) end -- (#1079: counts by reason, DingRushLog.perfWhy)
local function timed(Perf, L, tt, data, id, name)
  local m0, t0 = Perf.Mem(), Perf.Clock()
  local what = hover(L, tt, data, id)
  local t1, m1 = Perf.Clock(), Perf.Mem()
  if not (t0 and t1) then return end
  local kb = m0 and m1 and m1 - m0 or nil
  note(Perf, "item tooltip: " .. what, t1 - t0, kb)
  note(Perf, "item tooltip: on " .. name, t1 - t0, kb)
end
local function run(L, tt, data, id, name)
  local Perf = DR.Perf
  if Perf and Perf.On() then return timed(Perf, L, tt, data, id, name) end
  hover(L, tt, data, id)
end

-- #1010: another addon's tooltip off screen when its item is set (an auction or bag addon's scan) gets nothing; one that
-- comes on screen with that item still set gets the block then (its OnShow, hooked once a frame).
local waiting = setmetatable({}, { __mode = "k" }) -- tooltip -> {L, data, id}
local hooked = setmetatable({}, { __mode = "k" })
local function call(tt, m)
  local f = tt[m]
  if not f then return nil end
  local ok, v = pcall(f, tt)
  return ok and v or nil
end
-- Visible, and placed: a scan tooltip is ANCHOR_NONE with no point (the client may show it, it is never drawn)
local function onScreen(tt)
  if not tt.IsVisible then return true end
  if not call(tt, "IsVisible") then return false end
  local a = call(tt, "GetAnchorType")
  return not ((a == nil or a == "ANCHOR_NONE") and tt.GetNumPoints and (call(tt, "GetNumPoints") or 0) == 0)
end
local function shownLate(tt)
  local w = waiting[tt]
  if not (w and w.data) or not onScreen(tt) then return end
  local L, data, id = w.L, w.data, w.id
  w.data = nil
  local okL, _, link = false, nil, nil
  if tt.GetItem then okL, _, link = pcall(tt.GetItem, tt) end
  if not (okL and type(link) == "string" and tonumber(link:match("item:(%d+)")) == id) then return end -- (its content moved on)
  local n = call(tt, "NumLines")
  run(L, tt, data, id, "other shown")
  if tt.Show and call(tt, "NumLines") ~= n then pcall(tt.Show, tt) end -- (lines added to a shown tooltip: its size again)
end
local onShow = DR.Safe and DR.Safe("live item tooltip shown", shownLate) or shownLate
local function wait(L, tt, data, id)
  if hooked[tt] == nil then hooked[tt] = tt.HookScript and pcall(tt.HookScript, tt, "OnShow", onShow) or false end
  if not hooked[tt] then return false end
  local w = waiting[tt]
  if not w then w = {}; waiting[tt] = w end
  w.L, w.data, w.id = L, data, id
  return true
end

-- The tooltip hook (gear/live/Gear.lua): the advice (with a spec to advise for, #971) and the block, drawn again from what was
-- kept while nothing it reads moved
function T.Hover(L, tt, data)
  if not (type(data) == "table" and type(data.lines) == "table") then return end
  local id = L._.okv(data.id) and data.id or nil
  if type(id) ~= "number" then return end
  local name = call(tt, "GetName")
  if not KNOWN_TT[name] then
    local w = waiting[tt]
    if w then w.data = nil end
    local seen = onScreen(tt)
    if not seen and wait(L, tt, data, id) then
      local Perf = DR.Perf
      if Perf and Perf.On() then note(Perf, "item tooltip: skipped hidden", 0) end
      return
    end
    name = seen and "other shown" or "other hidden" -- (hidden: a frame that takes no OnShow hook, drawn as before)
  end
  run(L, tt, data, id, name)
end

for _, ev in ipairs({ "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "CHARACTER_POINTS_CHANGED" }) do
  DR:On(ev, function() T.specGen = T.specGen + 1 end)
end
for _, ev in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP" }) do
  DR:On(ev, function() T.wornGen = T.wornGen + 1 end) -- what a PvP score is measured against (#950)
end
-- A piece read before it loaded. T.readGen (#1010): only an item the kept lines read moves it, one worn or one hovered
-- before it loaded; every other item the client loads (a vendor, an auction page) leaves the kept lines.
local wornIds = {}
DR:On("GET_ITEM_INFO_RECEIVED", function(_, itemID)
  T.itemGen = T.itemGen + 1
  local id = tonumber(itemID)
  if wornIds.gen ~= T.wornGen or not wornIds.any then
    wornIds = { gen = T.wornGen }
    for slot = 1, 18 do
      local ok, w = pcall(DR.WornId, slot)
      if ok and w then wornIds[w], wornIds.any = true, true end
    end
  end
  if not id or not wornIds.any or wornIds[id] or T.unread[id] then
    if id then T.unread[id] = nil end
    T.readGen = T.readGen + 1
  end
end)
