-- GearReview part 2/2: the kept sets, the scan, the advice and the bank rows.
local _, DR = ...
local GR = DR.GearReview
local format, floor, max, min = string.format, math.floor, math.max, math.min
local type, tonumber, tostring, pairs, ipairs, pcall = type, tonumber, tostring, pairs, ipairs, pcall
local tsort = table.sort
local margin, gs, liveCall, itemString = GR._.margin, GR._.gs, GR._.liveCall, GR._.itemString
local idOf, ginfo, instant, statsOf = GR._.idOf, GR._.ginfo, GR._.instant, GR._.statsOf
local myClass, myLevel, SLOT_WORD = GR._.myClass, GR._.myLevel, GR._.SLOT_WORD
local groupOf, SKIP_LOOKS, mine, wearLevel = GR._.groupOf, GR._.SKIP_LOOKS, GR._.mine, GR._.wearLevel
local activeGroup, applyMemory, offspec = GR._.activeGroup, GR._.applyMemory, GR._.offspec
local kindOf, bestStats, sellPrice = GR._.kindOf, GR._.bestStats, GR._.sellPrice
local scanSurplus, copyKey = GR._.scanSurplus, GR._.copyKey

-- #777: the hands as one loadout at the set's weights (gear/Rank.lua Rank.Hands); a lone off hand counts here
local function handsLoadout(cands, dual) return DR.GearRank.Hands(cands, dual) end
GR._.handsLoadout = handsLoadout

-- The loadout's line, "your best holy loadout: A + B (score 24) beats C (score 18)"
local function loadoutLine(lo, label)
  local function nm(c) return (ginfo(c.str)) or ("item " .. tostring(c.id)) end
  local pairName = (lo.main and lo.off) and (nm(lo.main) .. " + " .. nm(lo.off)) or nm(lo.main or lo.off)
  local a = format("%s (score %d)", pairName, floor(lo.pair + 0.5))
  local b = format("%s (score %d)", nm(lo.two), floor(lo.two.score + 0.5))
  if lo.twoWins then a, b = b, a end
  return format("your best %s loadout: %s beats %s", label or "", a, b)
end

-- #1290: a piece's stats with what only its Equip and Use lines give, as the model reads it. lines: its tooltip, else the
-- link's. Kept with the client's stat table.
local folded = setmetatable({}, { __mode = "k" })
local function fullStats(str, lines, role)
  local st = statsOf(str)
  local kept = st and folded[st]
  local hit = kept and kept[role]
  if hit and hit.str == str and (not lines or hit.lines == lines) then return hit.stats end
  local A, E = DR.GearAdvise, DR.GearMath and DR.GearMath.Effects
  if not lines and A and A.ChoiceLines then lines = A.ChoiceLines(str) end
  local out = E and E.Fold and lines and E.Fold(st or {}, lines, role) or st
  if not out or next(out) == nil then return nil end
  if st and lines and #lines > 1 then -- (a shorter tooltip is not loaded yet)
    folded[st] = kept or {}
    folded[st][role] = { str = str, lines = lines, stats = out }
  end
  return out
end

-- The set takes the piece: its kind by the stat table or with its lines (Dungeon's roll kinds). #1290: a healer's also
-- takes mana per 5 sec, but on no defense piece.
local MP5 = DR.Names.KEY.mp5
local function setTakes(off, str, stats, shield)
  local plainKind, kind = kindOf(statsOf(str), shield), kindOf(stats, shield)
  if off.allowed[plainKind or false] or off.allowed[kind or false] then return true end
  return off.role == "healer" and plainKind ~= "tank" and kind ~= "tank" and (tonumber(stats[MP5]) or 0) > 0
end

-- The other spec's keeps (dual spec): a piece with that spec's stats (Dungeon's roll kinds), among the best you own for
-- its slot at its weights (top 1; top 2 for rings, trinkets, dual one-handers) and beating what you wear by the margin.
-- off: offspec(L) or the damage set (GR.ExtraInfo); a piece any set keeps is kept. Rule 1 of the Gear page can turn it off.
local function scanSet(L, off, pieces, eval, res, level, second)
  local ruleOn = not gs() or gs().Rule("keepSpecs")
  local cands, byGroup = {}, {}
  local function add(c)
    local stats = c.str and fullStats(c.str, c.lines, off.role)
    if not stats then return end
    c.stats = off.role == "healer" and L.HealerStats(stats, off.weights) or stats
    c.score = L.ScoreAt(stats, off.weights, off.role, off.cls)
    c.gate = setTakes(off, c.str, stats, c.loc == "INVTYPE_SHIELD") and floor(c.score + 0.5) >= 1
    local g, cap, word = groupOf(c.loc, off.cls)
    if not g then return end
    c.group, c.cap, c.word = g, cap, word
    cands[#cands + 1] = c
    byGroup[g] = byGroup[g] or {}
    byGroup[g][#byGroup[g] + 1] = c
  end
  for slot, e in pairs(GR.worn) do
    local str = itemString(e.link)
    local _, _, loc = instant(str)
    add({ where = "worn", order = 1, str = str, id = idOf(str), loc = loc, slot = slot, usable = true,
      lines = e.lines })
  end
  for _, b in ipairs(GR.BankGear()) do
    local lv = wearLevel(L, b.str)
    local _, _, loc = instant(b.str)
    add({ where = "bank", order = 2, str = b.str, id = b.id, loc = loc, usable = lv ~= nil and lv <= level, bank = b })
  end
  for _, p in ipairs(pieces) do
    local ge = eval[p.key]
    local str = itemString(p.link) or ("item:" .. tostring(p.id))
    add({ where = "bag", order = 3 + (p.bag * 100 + p.slot) / 10000, str = str, id = p.id, loc = p.equipLoc, piece = p,
      lines = p.lines,
      usable = ge and not ge.unusable and not ge.novelty and true or false })
  end
  for _, list in pairs(byGroup) do
    local ranked, wornScores = {}, {}
    for _, c in ipairs(list) do
      if c.where == "worn" then wornScores[#wornScores + 1] = c.score end
      if c.gate and c.usable then ranked[#ranked + 1] = c end
    end
    tsort(ranked, function(a, b)
      if a.score ~= b.score then return a.score > b.score end
      if a.order ~= b.order then return a.order < b.order end
      return (a.id or 0) < (b.id or 0)
    end)
    local cap = list[1].cap
    tsort(wornScores)
    local floorScore = #wornScores < cap and 0 or wornScores[1] -- the weakest of the slots you would fill
    local word, label = list[1].word, off.label
    for idx, c in ipairs(ranked) do
      c.idx = idx
      if ruleOn and idx <= cap and c.where ~= "worn" and c.score > (floorScore or 0) * margin() then
        local say = bestStats(c.stats, off.weights)
        local one = c.cap == 1 and word or (word:gsub("s$", ""))
        local rank = idx == 1 and format("your best %s %s", label, one)
          or format("one of your %s best %s %s", cap == 2 and "two" or tostring(cap), label, word)
        c.say, c.why = say, format("%s%s%s (%s)", say, say ~= "" and ", " or "", rank, off.tag or "dual spec")
      end
    end
  end
  -- #777: the winning hands loadout keeps its pieces for this set; the other loadout's lose the keep
  local hands = {}
  for _, g in ipairs({ "weapon", "2h", "offhand" }) do
    for _, c in ipairs(byGroup[g] or {}) do if c.gate and c.usable then hands[#hands + 1] = c end end
  end
  local lo = handsLoadout(hands, select(2, groupOf("INVTYPE_WEAPON", off.cls)) == 2)
  if lo then
    local line = loadoutLine(lo, off.label)
    local win = lo.twoWins and { [lo.two] = true } or { [lo.main or false] = true, [lo.off or false] = true }
    for _, c in ipairs(hands) do
      if not win[c] then c.why, c.lost = nil, line
      elseif c.why then c.why = format("%s%s%s (%s)", c.say, c.say ~= "" and ", " or "", line, off.tag or "dual spec") end
    end
  end
  for _, list in pairs(byGroup) do
    local cap, word, label = list[1].cap, list[1].word, off.label
    for _, c in ipairs(list) do
      if c.where == "bag" then
        local r = res[c.piece.key] or {}
        res[c.piece.key] = r
        if c.why then
          r.off, r.offNo = r.off or c.why, nil
          if second then r.forSecond = true end
          GR.offById[c.id] = GR.offById[c.id] or c.why
        elseif not r.off then
          local no
          if not ruleOn then no = "rule 1 (keep each kept spec's best) is off in the Gear settings"
          elseif not c.gate then no = format("no %s stats", off.role == "healer" and "healing" or off.role)
          elseif not c.usable then no = "can't wear it yet"
          elseif c.lost then no = c.lost
          elseif not c.idx or c.idx > cap then no = format("you hold better %s for %s", word, label)
          else no = format("no better than what you'd wear for %s", label) end
          r.offNo = r.offNo or no
          if r.offNo == c.lost then r.offLost = c.lost end
        end
      elseif c.where == "bank" and c.why then
        GR.bankOff[c.str] = GR.bankOff[c.str] or c.why
      elseif c.where == "worn" then
        GR.wornOff = GR.wornOff or {}
        GR.wornOff[c.slot] = GR.wornOff[c.slot] or (c.idx and c.idx <= cap and not c.lost or false)
      end
    end
  end
end

-- The kept sets other than the main one: the second spec (dual spec) and, when on, the damage set for questing alone.
local function scanOffspec(L, pieces, eval, res, level)
  local off = offspec(L)
  GR.off = off
  if off then scanSet(L, off, pieces, eval, res, level, true) end
  local _, role = L:GearWeightsModel()
  local extra = GR.ExtraInfo(L, role)
  if extra then scanSet(L, extra, pieces, eval, res, level, false) end
end

-- Pieces the second spec was keeping, named once when that spec is turned off (#385). Not silent.
function GR.ReleaseSecond()
  local prev = GR.secondKept
  GR.secondKept = nil
  if type(prev) ~= "table" then return end
  local names = {}
  for _, name in pairs(prev) do
    if type(name) == "string" and name ~= "" then names[#names + 1] = name end
  end
  if #names == 0 then return end
  tsort(names)
  DR.Print(format("Second spec off: %s %s no longer kept.", table.concat(names, ", "), #names == 1 and "is" or "are"))
end

local function hookRelease()
  if GR.releaseHooked then return end
  local G = gs()
  if not (G and G.OnChange) then return end
  GR.releaseHooked = true
  G.OnChange(function(key)
    if key == "spec2" and not G.SpecKept(2) then GR.ReleaseSecond() end
  end)
end

-- #1012: the rank of every piece you own (GearRank.Run), before GR.Scan: the scan job runs it in slices (pause) and
-- hands the answer {ok, byKey} to GR.Scan, which then asks the model nothing.
function GR.RankPre(L, pieces, eq, eval, level, pause)
  local R = DR.GearRank
  if not (R and R.Run) then return nil end
  local bank = {}
  for _, b in ipairs(GR.BankGear()) do
    local req = b.str and wearLevel(L, b.str)
    if req and req <= (level or 0) then bank[#bank + 1] = b end
  end
  return { (pause and R.PcallY or pcall)(R.Run, L, pieces, eq, eval, bank, pause) }
end

-- #1253: off-spec gear worn: the bag piece with the biggest gain over the main spec's own pieces; none past the margin: nil
function GR.OfferOwn(pieces, eval, byKey)
  local best, top
  for _, p in ipairs(pieces) do
    local e = eval[p.key]
    local m = e and e.upgrade and byKey[p.key] and e.model
    if m and m.upgrade and (not top or (m.delta or 0) > (top.delta or 0)) then best, top = p, m end
  end
  return best and { bag = best.bag, slot = best.slot, link = best.link, name = best.name or "item",
    equipSlot = eval[best.key].into, reason = top.rule, delta = top.delta } or nil
end

-- #684: rank each slot's worn, bag and bank pieces; a bag offer that is not its slot's best moves to the best bag upgrade
local function rankAll(L, pieces, eq, eval, level, pre)
  pre = pre or GR.RankPre(L, pieces, eq, eval, level)
  if not pre then return end
  local ok, byKey = pre[1], pre[2]
  GR.rank = ok and byKey or {}
  if not ok then DR:Error("gear rank", byKey) return end
  local offer = L.gearOffer
  local st = DR.GearOffSpec and DR.GearOffSpec.state
  if offer and st then L.gearOffer = GR.OfferOwn(pieces, eval, byKey) return end -- #1253
  local ev = offer and eval[offer.bag .. ":" .. offer.slot]
  if not offer or (ev and ev.upgrade) then return end
  local best, bestScore
  for _, p in ipairs(pieces) do
    local e, c = eval[p.key], byKey[p.key]
    if e and e.upgrade and c and (not bestScore or c.score > bestScore) then best, bestScore = p, c.score end
  end
  L.gearOffer = best and { bag = best.bag, slot = best.slot, link = best.link, name = best.name or "item",
    equipSlot = (eval[best.key].into) or offer.equipSlot, reason = offer.reason } or nil
end

-- #688: the scan's bank item string for a slot's link, by id and suffix (a link's level field moves with yours)
local function bankStr(str)
  local rank, off = GR.rank, GR.bankOff
  if (rank and rank["bank:" .. str]) or (off and off[str]) then return str end
  if GR.ckRank ~= rank or GR.ckOff ~= off then
    local idx = {}
    for k in pairs(rank or {}) do
      local s = k:match("^bank:(.+)$")
      if s then idx[copyKey(s) or s] = s end
    end
    for s in pairs(off or {}) do idx[copyKey(s) or s] = idx[copyKey(s) or s] or s end
    GR.ckIdx, GR.ckRank, GR.ckOff = idx, rank, off
  end
  return GR.ckIdx[copyKey(str) or str] or str
end

-- #684: a bank slot's mark from the last scan: the main role on its slot's best, the other spec's on its keep, else
-- vendor for a piece outranked by one you own. nil for what the scan did not rank.
function GR.BankMark(link)
  local str = itemString(link)
  if not str then return nil end
  str = bankStr(str)
  local c = GR.rank and GR.rank["bank:" .. str]
  local offWhy = GR.bankOff and GR.bankOff[str]
  local roles = {}
  if c and c.best and GR.mainRole then roles[#roles + 1] = GR.mainRole end
  local offRole = GR.off and GR.off.role
  if offWhy and offRole and offRole ~= GR.mainRole then roles[#roles + 1] = offRole end
  if c and c.pvp and #roles == 0 then return { kind = "keep", why = c.pvp } end -- #950
  if #roles > 0 then return { kind = "keep", roles = roles, why = offWhy or (c and c.text) or "your best for its slot" } end
  if c and c.best == false and (c.vs or c.lost) then
    local o = { vs = c.vs and c.vs.name, where = c.vs and c.vs.where, below = c.below, unit = c.unit, line = c.lost }
    return { kind = "vendor", why = DR.GearRank.BelowText(o, DR.GearRank.SlotOf(c.loc)) }
  end
  return nil
end

-- Scan: called by Live:ScanGear with the bag pieces, the equipped-slot reader and the evaluation table; fills
-- eval[key].off / .offNo and the GR tables above. pre: GR.RankPre's answer for these pieces (the scan job's), or nil.
function GR.Scan(L, pieces, eq, eval, level, pre)
  local res = {}
  GR.res, GR.offById, GR.bankOff, GR.wornOff = res, {}, {}, {}
  GR.worn, GR.pieces, GR.setCount = {}, pieces or {}, {}
  GR.level = level
  GR.scanT = GetTime and GetTime() or 0
  for slot = 1, 18 do
    local e = eq(slot)
    if e then GR.worn[slot] = e end
  end
  rankAll(L, pieces, eq, eval, level, pre)
  local cls = myClass()
  for _, p in ipairs(pieces) do
    local ge = eval[p.key]
    if ge and ge.set then GR.setCount[ge.set] = (GR.setCount[ge.set] or 0) + 1 end
  end
  scanSurplus(L, pieces, res, cls)
  local okW, _, role = pcall(L.GearWeights, L)
  GR.mainRole = okW and role or nil -- #386: the role the worn set is for
  scanOffspec(L, pieces, eval, res, level)
  applyMemory(pieces, res) -- #385: worn for a kept spec, whatever the score said
  for _, p in ipairs(pieces) do
    local ge, r = eval[p.key], res[p.key]
    if ge and r and not ge.upgrade then ge.off, ge.offNo, ge.offLost = r.off, r.offNo, not r.off and r.offLost or nil end
  end
  for _, p in ipairs(pieces) do
    if res[p.key] then res[p.key].id = p.id end -- (the slot's item: a mark is for it only)
  end
  -- Remember what the second spec kept, until that spec is turned off (the scan then leaves this list alone).
  if not gs() or gs().SpecKept(2) then
    local kept = {}
    for _, p in ipairs(pieces) do
      local r, ge = res[p.key], eval[p.key]
      if r and r.forSecond and not (ge and ge.upgrade) then
        kept[p.id or p.key] = p.name or ("item " .. tostring(p.id))
      end
    end
    GR.secondKept = kept
  end
  hookRelease()
  local sig = {}
  for slot = 1, 18 do if GR.worn[slot] then sig[#sig + 1] = slot .. "=" .. tostring(GR.worn[slot].link):match("item:[%-%d:]+") end end
  GR.wornSig = table.concat(sig, ",")
end

function GR.OffspecWhyOf(id) return GR.offById[tonumber(id) or -1] end

-- The advice
-- before Live's own marks: an extra soulbound copy is vendor; a piece for a level to reach is banked until then
function GR.Pre(L, bag, slot, info, ge)
  local r = GR.res and GR.res[bag .. ":" .. slot]
  if r and r.id ~= info.itemID then r = nil end
  if r and r.surplus then
    if gs() and not gs().Rule("vendor") then -- #387: rule 4 is off: the extra copy is kept
      return { kind = "keep", why = "an extra copy: kept, the vendor rule is off in the Gear settings", verdict = "keep" }
    end
    return { kind = "vendor", why = r.surplus, full = r.surplusFull, verdict = "vendor", surplus = true }
  end
  if ge and ge.later and ge.unusable and (not gs() or gs().Rule("keepOther")) then
    -- (a piece the bank alt takes by mail keeps that mark: Live:MailSet)
    local okM, mail = pcall(L.MailSet, L)
    if okM and type(mail) == "table" and mail[bag .. ":" .. slot] then return nil end
    local level = myLevel()
    local why
    if ge.later - level < GR.K.SOON_LEVELS then why = format("keep, wear at level %d", ge.later)
    else why = format("bank until level %d: better than your %s then", ge.later, ge.laterVs or "gear") end
    return { kind = "keep", why = why, verdict = "bank", untilLevel = ge.later }
  end
  return nil
end

-- a piece of a set you wear a piece of, or hold two of, or kept for a raid fight (#938, gear/Situational.lua) or for PvP
-- (#950, its own setting: rule 2 does not end it): no sale, no AH (Live:GearSellAdvice asks, Bank:Decide too)
function GR.SetKeep(ge)
  local s = ge and ge.set
  local rule = not gs() or gs().Rule("keepOther")
  if rule and ge and ge.situ then return { kind = "keep", why = ge.situ, verdict = "keep", situ = true } end
  if ge and ge.pvp then return { kind = "keep", why = ge.pvp, verdict = "keep", pvp = true } end
  if not rule then return nil end -- #387: rule 2 is off
  if s and ((ge.setHave or 0) >= 1 or (GR.setCount[s] or 0) >= 2) then
    return { kind = "keep", why = format("part of the %s set you are collecting", s), verdict = "keep", set = s }
  end
  return nil
end

-- On what Live:GearSellAdvice said (r may be nil): r's verdict word.
function GR.Post(L, bag, slot, info, ge, r)
  if type(r) ~= "table" then return r end
  if r.kind == "vendor" then
    r.verdict = "vendor"
  elseif r.kind == "keep" and ge and ge.off and r.why == ge.off then
    r.verdict = "keep_off"
  elseif r.kind == "ah" then
    r.verdict = "ah"
  end
  return r
end

-- #386: the sets a kept piece is for, from the last scan: the main spec's role when the piece is an upgrade for it, the
-- other spec's role when that spec keeps it too (the same role twice counts once). The bag marks draw them as the
-- tank, damage and healing icons. Returns a with a.roles (the role in use first, #1289, then ROLE_ORDER), else a itself.
local ROLE_ORDER = { "tank", "dps", "healer" }
function GR.WithRoles(L, bag, slot, info, a)
  if type(a) ~= "table" or (a.verdict ~= "wear" and a.verdict ~= "keep_off") then return a end
  local key = bag .. ":" .. slot
  local ge = L.gearEval and L.gearEval[key]
  local r = GR.res and GR.res[key]
  if r and r.id ~= (info and info.itemID) then r = nil end
  local have = {}
  if ge and ge.upgrade and GR.mainRole then have[GR.mainRole] = true end
  if r and r.memRole then have[r.memRole] = true end -- #385: the set it was worn for, even when the score disagrees
  if r and r.off and not r.memRole and GR.off then have[GR.off.role] = true end
  if r and r.forSecond and GR.off then have[GR.off.role] = true end
  local roles = { have[GR.mainRole or false] and GR.mainRole or nil }
  for _, k in ipairs(ROLE_ORDER) do if have[k] and k ~= roles[1] then roles[#roles + 1] = k end end
  if #roles == 0 then return a end
  local c = {}
  for k, v in pairs(a) do c[k] = v end
  c.roles = roles
  return c
end

-- Item 12: gear in the bank that is (or will be) an upgrade
-- {wait = {{name, id, str, req, slot}} (nearest level first), ready = {...}}; cached on the bank snapshot, the level
-- and the worn gear
function GR.Pending(L)
  if not GR.scanT then return { wait = {}, ready = {} } end -- (the first gear scan has not run: nothing is worn yet)
  local e = mine()
  local level = myLevel()
  local A = DR.Account
  local key = format("%s|%d|%s|%s|%s", tostring(e and e.bankGearT), level, tostring(A and A.eqGen or 0), tostring(GR.wornSig),
    tostring(GR.scanT))
  if GR.pend and GR.pendKey == key then return GR.pend end
  local out = { wait = {}, ready = {} }
  local seen, incomplete = {}, false
  for _, b in ipairs(GR.BankGear()) do
    if b.str and not seen[b.str] then
      seen[b.str] = true
      local req, why = wearLevel(L, b.str)
      local classID, _, loc = instant(b.str)
      local slots = L.EQUIP_SLOTS and L.EQUIP_SLOTS[loc]
      if req and slots and not SKIP_LOOKS[loc] then
        local sc = L:GearScore(b.str)
        local worst, wornE
        for _, sl in ipairs(slots) do
          local w = GR.worn[sl]
          local s2 = w and w.score or 0
          if not worst or s2 < worst then worst, wornE = s2, w end
        end
        local ranked = GR.rank and GR.rank["bank:" .. b.str]
        if sc > 0 and sc > (worst or 0) * margin() and not (ranked and ranked.best == false) then
          local name = ginfo(b.str)
          if not name then incomplete = true end
          name = name or ("item " .. tostring(b.id))
          -- #370: the worn piece it beats and both scores, for the errand's why
          local wornName = wornE and (ginfo(wornE.link) or tostring(wornE.link):match("%[(.-)%]")) or nil
          local ent = { name = name, id = b.id, str = b.str, req = req, slot = SLOT_WORD[slots[1]],
            score = sc, wornScore = worst or 0, worn = wornName }
          if level < req then out.wait[#out.wait + 1] = ent else out.ready[#out.ready + 1] = ent end
        end
      end
    end
  end
  tsort(out.wait, function(a, b) if a.req ~= b.req then return a.req < b.req end return a.name < b.name end)
  tsort(out.ready, function(a, b) return a.name < b.name end)
  -- (a list built while a banked item's data was missing is not kept)
  if incomplete then GR.pend, GR.pendKey = nil, nil else GR.pend, GR.pendKey = out, key end
  return out
end

local function names(list, most)
  local t = {}
  for i, e in ipairs(list) do
    if i > most then t[#t + 1] = format("+%d more", #list - most) break end
    t[#t + 1] = e.name
  end
  return table.concat(t, ", ")
end

local function refused(list)
  local ids = {}
  for _, e in ipairs(list) do ids[#ids + 1] = tostring(e.id) end
  local key = "bankpick:" .. table.concat(ids, ",")
  return DR.AdviceRefused and DR.AdviceRefused(key) or false
end

-- "Wearable now, in the bank: A, B", or nil
function GR.ReadyLine(L)
  L = L or liveCall()
  if not L then return nil end
  local p = GR.Pending(L)
  if #p.ready == 0 or refused(p.ready) then return nil end
  return format("Wearable now, in the bank: %s", names(p.ready, 3))
end

-- "Wearable now, in the bank: A, B", else "In the bank for 39: A, B" (the nearest level), or nil
function GR.TileLine(L)
  L = L or liveCall()
  if not L then return nil end
  local p = GR.Pending(L)
  if #p.ready > 0 then return GR.ReadyLine(L) end
  if #p.wait == 0 then return nil end
  local lvl, same = p.wait[1].req, {}
  for _, e in ipairs(p.wait) do if e.req == lvl then same[#same + 1] = e end end
  return format("In the bank for %d: %s", lvl, names(same, 3))
end

-- the town errand for Live:TickTownRun: gear in the bank that is an upgrade now. Attached to the next stop with a
-- banker (the group machinery's deferred stops) or a banker in reach; never a dedicated trip (noFar).
-- #162: a bank visit ends the errand: gear left in the bank when it closed is not asked for again this session
GR.leftInBank = {}
function GR.BankGroup(L)
  local p = GR.Pending(L)
  local ready = {}
  for _, e in ipairs(p.ready) do if not GR.leftInBank[e.id] then ready[#ready + 1] = e end end
  if #ready == 0 or refused(ready) then return nil end
  local items, why, whyShort = GR.BankWhat(ready)
  return { kind = "bankpick", what = "Take from the bank", detail = names(ready, 3), urgent = false, rank = 6, noFar = true,
    prio = 55, match = function(n) return n.bank end, items = items, whyNow = why, whyShort = whyShort }
end

-- #370: the NOW card's rows for ready entries: items {"Name ×1 (slot)"}; why "Wear it now: chest upgrade, 54 vs 41
-- (Old Tunic)" for the biggest gain (+N more); the why's shorter forms
function GR.BankWhat(ready)
  local items, top = {}, nil
  for _, e in ipairs(ready) do
    items[#items + 1] = format("%s \195\1511 (%s)", e.name, e.slot or "gear")
    if not top or (e.score or 0) - (e.wornScore or 0) > (top.score or 0) - (top.wornScore or 0) then top = e end
  end
  if not top then return items, nil, nil end
  local sc, ws = floor((top.score or 0) + 0.5), floor((top.wornScore or 0) + 0.5)
  local more = #ready > 1 and format(" +%d more", #ready - 1) or ""
  local base = format("Wear it now: %s upgrade, %d vs ", top.slot or "gear", sc)
  if not top.worn then return items, format("%san empty slot%s", base, more), nil end
  return items, format("%s%d (%s)%s", base, ws, top.worn, more), { format("%s%d%s", base, ws, more) }
end
-- #385: the worn set is that talent group's, written when the gear changes and when the group changes (the gear still
-- on the body belongs to the group just left, and only if it changed while that group was active). A swap away and
-- straight back does not replace the set that group last wore. Kept 30 days, so a /reload still has it.
local seenGroup, geared
DR:On("PLAYER_EQUIPMENT_CHANGED", DR.Safe("gear review worn", function()
  seenGroup = activeGroup()
  geared = true
  GR.NoteWorn(seenGroup)
end))
DR:On("ACTIVE_TALENT_GROUP_CHANGED", DR.Safe("gear review spec", function()
  local now = activeGroup()
  if seenGroup and seenGroup ~= now and geared then GR.NoteWorn(seenGroup) end
  seenGroup, geared = now, false
end))
DR:On("BANKFRAME_CLOSED", DR.Safe("gear review bank", function()
  local L = liveCall()
  if not L then return end
  for _, e in ipairs(GR.Pending(L).ready) do if e.id then GR.leftInBank[e.id] = true end end
end))

-- a low-priority tip while something waits in the bank and no errand shows it. #173: only within TIP_LEVELS of its
-- level, and once per bank visit: a bank snapshot newer than the one the tip came up with (bankGearT) quiets it
GR.tipBank = {}
function GR.PendingTip(L)
  local p = GR.Pending(L)
  if #p.ready > 0 then return nil end
  if #p.wait == 0 or refused(p.wait) then return nil end
  if p.wait[1].req - myLevel() > GR.K.TIP_LEVELS then return nil end
  local ids = {}
  for _, e in ipairs(p.wait) do ids[#ids + 1] = tostring(e.id) end
  local sig, e = table.concat(ids, ","), mine()
  local bt = tostring(e and e.bankGearT)
  local at = GR.tipBank[sig]
  if at == nil then GR.tipBank[sig] = bt elseif at ~= bt then return nil end
  return GR.TileLine(L)
end

---------------------------------------------------------------------------
-- /dr gear review
---------------------------------------------------------------------------
local VERDICT = { wear = "WEAR", keep_off = "KEEP for the other spec", bank = "BANK", vendor = "VENDOR", ah = "AH IT", keep = "KEEP" }

-- why the bag piece got no mark at all, naming the gate
local function noMarkWhy(L, p, ge)
  local q = tonumber(p.quality)
  if not ge then return "no gear data yet" end
  if ge.mountSwap then return "kept: " .. ge.mountSwap end
  if ge.unsure then return "no mark: item data isn't loaded yet" end
  if not q or q < 1 or q > 3 then return "no mark: only white, green and blue gear is judged" end
  if ge.novelty then return "no mark: a stat-less novelty" end
  if ge.unusable then
    return ge.future and format("no mark: needs level %d", ge.minLevel or 0) or "no mark: you can't wear it"
  end
  if sellPrice(p.id) <= 0 or (p.info and p.info.hasNoValue) then return "no mark: a vendor pays nothing for it" end
  return "no mark"
end

local function mainText(ge, slot)
  if not ge then return "?" end
  if ge.upgrade then return "upgrade" end
  if ge.same then -- #132: an identical piece: named, so the tooltip says what it is the same as
    local vs = ge.cmp and ge.cmp.vs
    return format("same as your %s", tostring(vs and (vs.name or SLOT_WORD[vs.slot]) or "gear"))
  end
  if ge.outranked then return DR.GearRank.BelowText(ge.outranked, slot) end
  if ge.later then return format("better at level %d", ge.later) end
  if ge.unusable then return ge.future and format("needs level %d", ge.minLevel or 0) or "can't wear" end
  if ge.tie then return "a tie inside the margin: the worn one stays" end -- #753
  local vs = ge.cmp and ge.cmp.vs
  if vs then return format("below your %s", tostring(vs.name or SLOT_WORD[vs.slot] or "gear")) end
  return "no use"
end

-- rows: {where, slot, name, main, off, verdict, kind, why, bag, slotn}; bag rows are exactly the bag marks
function GR.Rows(L)
  L = L or liveCall()
  local rows = {}
  if not L then return rows end
  if L.ScanGear and (L.GearStale and L:GearStale() or (not L.GearStale and L.gearDirty ~= false)) then pcall(L.ScanGear, L, GetTime and GetTime() or 0) end
  local off = GR.off
  for slot = 1, 18 do
    local w = GR.worn[slot]
    if w then
      local name = ginfo(w.link) or tostring(w.link):match("%[(.-)%]") or "?"
      rows[#rows + 1] = { where = "worn", slot = SLOT_WORD[slot], name = name, main = "worn",
        off = off and (GR.wornOff and GR.wornOff[slot] and format("also your best %s", off.label) or "-") or "-",
        verdict = "wear", why = "you wear it" }
    end
  end
  for _, p in ipairs(GR.pieces) do
    if p.bound then
      local ge = L.gearEval and L.gearEval[p.key]
      local a = L:ItemAdvice(p.bag, p.slot)
      local r = GR.res[p.key] or {}
      local row = { where = "bag", bag = p.bag, slotn = p.slot, slot = SLOT_WORD[p.slots and p.slots[1] or 0] or "gear",
        name = p.name or tostring(p.id), main = mainText(ge, SLOT_WORD[p.slots and p.slots[1] or 0]), off = r.off or r.offNo or (off and "-" or "no other spec set") }
      if a then
        row.kind, row.verdict, row.why = a.kind, a.verdict or (a.kind == "vendor" and "vendor" or "keep"), a.why
      else
        row.verdict, row.why = "keep", noMarkWhy(L, p, ge)
      end
      row.cmp = GR.rank and GR.rank[p.key] and GR.rank[p.key].text -- #684: the site's comparison
      rows[#rows + 1] = row
    end
  end
  local pend = GR.Pending(L)
  for _, e in ipairs(pend.wait) do
    rows[#rows + 1] = { where = "bank", slot = e.slot or "gear", name = e.name, main = format("better at level %d", e.req),
      off = "-", verdict = "bank", why = format("in the bank until level %d", e.req) }
  end
  for _, e in ipairs(pend.ready) do
    rows[#rows + 1] = { where = "bank", slot = e.slot or "gear", name = e.name, main = "upgrade", off = "-", verdict = "wear",
      why = "take it out of the bank and wear it" }
  end
  for str, why in pairs(GR.bankOff) do
    rows[#rows + 1] = { where = "bank", slot = "gear", name = ginfo(str) or str, main = "-", off = why, verdict = "keep_off",
      why = "in the bank for the other spec" }
  end
  return rows
end

local ORDER = { vendor = 1, bank = 2, keep_off = 3, ah = 4, keep = 5, wear = 6 }
function GR.ReviewLines(L)
  local rows = GR.Rows(L)
  tsort(rows, function(a, b)
    local oa, ob = ORDER[a.verdict] or 9, ORDER[b.verdict] or 9
    if oa ~= ob then return oa < ob end
    return tostring(a.name) < tostring(b.name)
  end)
  local out = {}
  for i, r in ipairs(rows) do
    if i > GR.K.ROWS then out[#out + 1] = format("... and %d more", #rows - GR.K.ROWS) break end
    out[#out + 1] = format("%s | %s (%s) | main: %s | other spec: %s | %s: %s", r.slot, r.name, r.where, r.main, r.off,
      VERDICT[r.verdict] or r.verdict, tostring(r.why)) .. (r.cmp and (" | " .. r.cmp) or "")
  end
  if #out == 0 then out[1] = "nothing worn and no soulbound gear in the bags" end
  return out
end

local prev = DR.commands and DR.commands.gear
DR.commands = DR.commands or {}
DR.commands.gear = function(rest)
  if tostring(rest or ""):lower():match("^%s*review") then
    local L = liveCall()
    if not L then return end
    DR.Print("gear review (worn gear and every soulbound piece in your bags):")
    for _, l in ipairs(GR.ReviewLines(L)) do DR.Print("  " .. l) end
    local bankE = mine()
    local A = DR.Account
    if bankE and bankE.bankGearT and A and A.AgeText then
      DR.Print("  (the bank as of " .. tostring(A.AgeText(bankE.bankGearT)) .. ")")
    else
      DR.Print("  (the bank has not been seen yet: open it once)")
    end
    return
  end
  if prev then prev(rest) end
  DR.Print("/dr gear review: what to wear, bank, keep or sell from what you wear and carry")
end
