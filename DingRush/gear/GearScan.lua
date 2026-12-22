-- Live, the gear scan (#1012, split from gear/live/Gear.lua): the tooltips of the gear in your bags, read and judged. In the
-- game it runs as a job in slices (a coroutine that yields between model calls, out of combat); its result lands once.
local _, DR = ...
local Live = DR.Live
local format, ipairs, select, pcall, tonumber, pairs = string.format, ipairs, select, pcall, tonumber, pairs
local co_create, co_resume, co_yield, co_status = coroutine.create, coroutine.resume, coroutine.yield, coroutine.status
local COLOR, inCombat, bagInfo = Live._.COLOR, Live._.inCombat, Live._.bagInfo
local numSlots, itemInstant, itemFull = Live._.numSlots, Live._.itemInstant, Live._.itemFull
local EQUIP_SLOTS, tied, compare = Live._.EQUIP_SLOTS, Live._.tied, Live._.compare
local tipLines, naowh, margin, setOfLines = Live._.tipLines, Live._.naowh, Live._.margin, Live._.setOfLines
-- #261: registered as LiveGearScan. SLICE_MS on the game's clock (debugprofilestop); MEMO_MAX links kept per state
local K = { SLICE_MS = 4, MEMO_MAX = 300 }
Live.GearScanK = K

-- the model's verdict per item link, kept while its inputs (gear/Tip.lua T.Inputs) and the worn links stay the same
local function memo(self, spec)
  local Tip, m = DR.GearTip, self.gearMemo
  if not (Tip and Tip.Inputs) then return nil end
  local t = Tip.Inputs(spec, {})
  local worn = {}
  for s = 1, 19 do worn[s] = GetInventoryItemLink and GetInventoryItemLink("player", s) or "" end
  t[#t + 1] = table.concat(worn, ";")
  local same = m and m.n < K.MEMO_MAX
  for i = 1, #t do if not same or m.stamp[i] ~= t[i] then same = false break end end
  if not same then m = { stamp = t, byLink = {}, n = 0 }; self.gearMemo = m end
  return m
end

local function copy(e)
  local c = {}
  for k, v in pairs(e) do c[k] = v end
  if type(e.cmp) == "table" then c.cmp = {}; for k, v in pairs(e.cmp) do c.cmp[k] = v end end
  return c
end

local function begin(self, now)
  self.gearT, self.gearDirty, self.gearBags = now, false, nil -- (#844: a bag change from here on is seen after it lands)
  local spec = self:GearSpec()
  local S = { spec = spec, eval = {}, pieces = {}, level = UnitLevel("player") or 0, bag = 0, slot = 0,
    retry = false, eqCache = {}, memo = memo(self, spec), evals = 0, held = {} } -- (held: the model's worn reads)
  local spec, cache = S.spec, S.eqCache
  function S.eq(slot)
    if cache[slot] == nil then cache[slot] = self:EquippedEval(slot, spec) or false end
    return cache[slot] or nil
  end
  return S
end

-- one bag piece of gear: its tooltip read and judged against what is worn (S.eval[key], S.best, S.pieces)
local function piece(self, S, bag, slot, info)
  local spec, eval, level, eq, pieces = S.spec, S.eval, S.level, S.eq, S.pieces
  local classID, _, equipLoc = itemInstant(info.itemID)
  local slots = (classID == 2 or classID == 4) and EQUIP_SLOTS[equipLoc]
  if slots then
    local link = info.hyperlink
    local key = bag .. ":" .. slot
    local name, _, _, minLevel = itemFull(link or info.itemID)
    local lines = tipLines("bag", bag, slot, link)
    if not name then -- new #115: not loaded yet (after a /reload): ask (3 times at most), look again when it comes
      S.retry = true
      self.gearAsk = self.gearAsk or {}
      local tries = self.gearAsk[info.itemID] or 0
      if tries < 3 then
        self.gearAsk[info.itemID] = tries + 1
        if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, info.itemID) end
      end
    end
    pieces[#pieces + 1] = { key = key, bag = bag, slot = slot, id = info.itemID, link = link, name = name,
      minLevel = minLevel, equipLoc = equipLoc, slots = slots, quality = info.quality, bound = info.isBound,
      lines = lines, classID = classID, info = info }
    local ranks = self:ReadRanks(lines, spec, info.itemID)
    local future = minLevel and minLevel > level or nil
    local usable = not ranks.red and not future
    if usable and C_PlayerInfo and C_PlayerInfo.CanUseItem then
      local ok, can = pcall(C_PlayerInfo.CanUseItem, info.itemID)
      if ok and can == false then usable = false end
    end
    -- #125: what can't be worn is known too (Live:GearSellAdvice): a level to reach, or never
    if not usable then
      eval[key] = { upgrade = false, unusable = true, future = future, unsure = not name or nil,
        red = self.RedWhy(lines, self.SubTypeName(info.itemID)), minLevel = minLevel }
      -- #172: a piece for a level to reach that beats what you wear in its slot then (the stats at your
      -- weights, the weaker of two slots): held for that level (the bank alt keeps it until then)
      local ev = eval[key]
      local cls, sub = itemInstant(info.itemID)
      if future and name and ev.red ~= "other" and self:ClassCanUse(cls, sub) ~= false then
        local sc = self:GearScore(link)
        local worst, worstE
        for _, sl in ipairs(slots) do
          local e = eq(sl)
          local s2 = e and e.score or 0
          if not worst or s2 < worst then worst, worstE = s2, e end
        end
        if sc > 0 and sc > (worst or 0) * margin() then
          ev.later = minLevel
          ev.laterVs = worstE and (itemFull(worstE.link)) or nil -- new #115: what it will beat, by name
        end
      end
    elseif self:Novelty(link, equipLoc, ranks, lines) then
      -- a stat-less "Held In Off-hand" item (a 10 Pound Mud Snapper): no upgrade, even for an empty hand
      eval[key] = { upgrade = false, novelty = true, unsure = not name or nil }
      usable = false
    end
    if usable then
      -- #384: the bag scan decides from the model when it can score the piece (GearModel.Scan, on by
      -- default). Tests of the stand-in weights set Scan false: the path below.
      local A = DR.GearAdvise
      local M = A and A.Model and A.Model()
      if A and A.Fill and M and M.Scan then
        local byLink = S.memo and link and name and S.memo.byLink
        local e = byLink and byLink[link]
        if e == nil then -- (#1012: a link judged in the same state is not asked again)
          S.evals = S.evals + 1
          e = A.Fill(self, { link = link, lines = lines, name = name, equipLoc = equipLoc,
            id = info.itemID, slots = slots, minLevel = minLevel, pause = S.pause, held = S.held }) or false
          if byLink then byLink[link], S.memo.n = e, S.memo.n + 1 end
        end
        e = e and copy(e)
        if e then
          e.set, e.setHave = setOfLines(lines)
          eval[key] = e
          if e.upgrade then
            local d = e.model and tonumber(e.model.delta) or 0
            if not S.best or d > (S.best.delta or -1) then
              S.best = { bag = bag, slot = slot, link = link, name = name or "item", equipSlot = e.into,
                reason = e.model and e.model.rule, rank = 0, delta = d }
            end
          end
        end
      end
    end
    if usable and not eval[key] and not self:HasWeights() then -- (#1047: no gear data for the class: no verdict, never a sale)
      eval[key] = { upgrade = false, unsure = true, minLevel = minLevel }
    end
    if usable and not eval[key] then
      local b = { ranks = ranks, score = self:GearScore(link) + self:ProcScore(link, lines) }
      -- the slot to compare with: the weaker of two (rings, trinkets, a one-hander vs two weapons)
      local target
      if equipLoc == "INVTYPE_WEAPON" then
        local off = eq(17)
        local offLoc = off and select(3, itemInstant(off.link))
        if off and (offLoc == "INVTYPE_WEAPON" or offLoc == "INVTYPE_WEAPONOFFHAND") then target = { 16, 17 }
        else target = { 16 } end
      else
        target = slots
      end
      local up, better, reason, into = false, false, nil, nil
      local tie = false -- #132: no better than an identical piece worn
      local skip, skipWorse = false, false
      if equipLoc == "INVTYPE_2HWEAPON" and eq(17) then
        -- two-hander vs main + off hand: only when both ranks are known
        local m, o = eq(16), eq(17)
        if not (ranks.rank and m and m.ranks.rank and o.ranks.rank) then
          skip = true
          -- new #115: a two-hander that scores no more than the main hand and the off hand together is plainly worse
          skipWorse = m and o and b.score <= m.score + o.score or false
        end
      end
      if not eq(17) and (equipLoc == "INVTYPE_SHIELD" or equipLoc == "INVTYPE_HOLDABLE" or equipLoc == "INVTYPE_WEAPONOFFHAND") then
        -- #665: a two-hander in the main hand fills the off hand: not an empty slot
        local m = eq(16)
        if m and select(3, itemInstant(m.link)) == "INVTYPE_2HWEAPON" then skip, skipWorse = true, true end
      end
      if not skip then
        -- against the weakest of the target slots; an empty slot wins at once
        local weakest
        for _, sl in ipairs(target) do
          local e = eq(sl)
          -- #125: an empty slot wins at once, but only for an item that adds something for you
          if not e and b.score <= 0 and not naowh(ranks) then break end
          local u, bt, why = compare(b, e, spec)
          if bt and not u and e and tied(b, e) then bt, tie = false, true end -- (#132: the tie is not "better")
          if bt then better = true end
          if not e then up, reason, into = true, why, sl break end
          local weak = (e.ranks.rank and -e.ranks.rank or -1000) * 10000 + e.score
          if u and (not weakest or weak < weakest) then weakest, up, reason, into = weak, true, why, sl end
        end
      end
      local e = { upgrade = up, unsure = ((skip and not skipWorse) or not name) or nil, minLevel = minLevel }
      e.set, e.setHave = setOfLines(lines)
      if tie and not better and not up then e.same = true end -- #132: the wording says "same as your ..."
      if better and not up then e.tie = true end -- #753: inside the margin: the worn one stays, this one is sold
      -- #125: not kept for this spec: kept for the other one (GearReview.Scan fills e.off after the scan)
      if not up then
        -- new #40: what it lost to, for the sale reasons: the weaker worn item of its slots, both scores,
        -- ranks and item levels
        local vs
        for _, sl in ipairs(target) do
          local w = eq(sl)
          if w and (not vs or w.score < vs.score) then vs = w end
        end
        local _, _, ilvl = itemFull(link or info.itemID)
        e.cmp = { score = b.score, rank = ranks.rank, ilvl = ilvl, spec = spec, req = minLevel, same = e.same, tie = e.tie }
        if vs then
          local vn, _, vl, vreq = itemFull(vs.link)
          e.cmp.vs = { slot = vs.slot, name = vn, score = vs.score, rank = vs.ranks and vs.ranks.rank, ilvl = vl, req = vreq }
          if skipWorse then -- the main hand and the off hand together are what a two-hander replaces
            local o = eq(17)
            e.cmp.vs.score = vs.score + (o and o.score or 0)
          end
        end
      end
      eval[key] = e
      if up then
        local rank = ranks.rank or 99
        if not S.best or rank < S.best.rank then
          S.best = { bag = bag, slot = slot, link = link, name = name or "item", equipSlot = into,
            reason = reason, rank = rank }
        end
      end
    end
  end
end

-- every slot in bag order; S.pause (the job's) between pieces and model calls
local function run(self, S)
  while S.bag <= 4 do
    S.slot = S.slot + 1
    if S.slot > numSlots(S.bag) then
      S.bag, S.slot = S.bag + 1, 0
    else
      local info = bagInfo(S.bag, S.slot)
      if info then
        piece(self, S, S.bag, S.slot, info)
        if S.pause then S.pause() end
      end
    end
  end
  return true
end

-- the result, published at once: the tooltip blocks (gear/Tip.lua) and the bag marks see one new scan, never half of one
local function finish(self, S)
  local eval, best, pieces, eq, level = S.eval, S.best, S.pieces, S.eq, S.level
  self.gearRetry, self.gearEval, self.gearEvals = S.retry, eval, S.evals
  local seen = {} -- #844: the gear read, by place (Live:GearStale)
  for _, p in ipairs(pieces) do seen[p.bag * 1000 + p.slot] = p.link or p.id end
  self.gearSeen = seen
  if best then best.rank = nil end
  self.gearOffer = best
  -- new #115: the review of everything you own (the other spec's keeps, the surplus soulbound copies, the sets)
  local GR = DR.GearReview
  if GR and GR.Scan then
    local okG, errG = pcall(GR.Scan, self, pieces, eq, eval, level, S.pre)
    if not okG then DR:Error("gear review", errG) end
  end
  local MS = DR.MountSwap -- #776: the mount trinket and the one it swapped out: kept, never offered
  if MS then MS.Guard(self, eval, pieces) end
end

local function scanAll(self, now)
  local S = begin(self, now)
  run(self, S)
  finish(self, S)
end
-- #177: timed as "gear: scan" with /dr debug on. All of it now: a scan in slices still running is dropped (a caller
-- that needs the result at once: a merchant, the bank, the review window)
-- (#1012: in debug mode timed by its caller, "gear: scan by gear/Review.lua:555", so a whole scan left is named)
local function byKey()
  local st = (debugstack and debugstack(3, 3, 0)) or (debug and debug.traceback and debug.traceback("", 3)) or ""
  for f in tostring(st):gsub('"%]', ""):gmatch("([%w_]+/[%w_]+%.lua:%d+)") do
    if not f:find("GearScan.lua", 1, true) then return "gear: scan by " .. f end
  end
  return "gear: scan by ?"
end
function Live:ScanGear(now)
  self.gearJob = nil
  local P = DR.Perf
  if P and P.On() then return P.Time(byKey(), scanAll, self, now) end
  return scanAll(self, now)
end

-- #1012: one slice a frame; in combat it waits (Live:TickGear starts it again after). Each job has its own timer
-- chain: a slice queued for a dropped job does nothing; an error drops the job and the gear is read again later.
local function kick(S)
  if S.queued then return end
  S.queued = true
  C_Timer.After(0, S.step)
end
-- two verdict tables alike, nested reasons too (no table made); one nested too deep counts as changed
local function same(a, b, depth)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" or depth > 5 then return false end
  for k, v in pairs(a) do if not same(v, b[k], depth + 1) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end
local function slice(S)
  if Live.gearJob ~= S then return end
  S.queued = false
  if inCombat() then return end
  local t0 = debugprofilestop()
  S.stopAt, S.lastAt = t0 + K.SLICE_MS, t0
  if not S.read then
    S.inside = true
    local okC, errC = co_resume(S.co)
    S.inside = false
    if not okC then Live.gearJob, Live.gearDirty = nil, true; error(errC, 0) end
    S.read = co_status(S.co) == "dead"
    -- (the read spent this slice: the review and the mount guard land in the next one)
    if not S.read or debugprofilestop() >= S.stopAt then return kick(S) end
  end
  -- (the rank's last model calls, the review and the mount guard in one slice: one new scan lands, never half of one)
  Live.gearJob = nil
  local wasEval, wasSeen = Live.gearEval, Live.gearSeen
  local ok, err = pcall(finish, Live, S)
  if not ok then Live.gearDirty = true; error(err, 0) end
  Live.gearLanded = (Live.gearLanded or 0) + 1
  if same(wasEval, Live.gearEval, 0) and same(wasSeen, Live.gearSeen, 0) then return end
  local B, U = DR.Bank, DR.UI -- (#1021: the bank alt's decisions read the verdicts by place: only a changed one decides again)
  if B and B.DecideChanged then B.DecideChanged() end
  if U and U.BagsRepaintSoon then U.BagsRepaintSoon() end -- (#1012: bags painted in a fight lacked the new piece's mark)
end
-- the scan as a job across frames on the frame's side of the game (else all of it now); a scan already running goes on
function Live:ScanGearSliced(now)
  local S = self.gearJob
  if S then return kick(S) end
  if not (debugprofilestop and C_Timer and C_Timer.After and DR.FrameSide()) then return self:ScanGear(now) end
  S = begin(self, now)
  S.co = co_create(function()
    if DR.GearStandIn then DR.GearStandIn.Warm(self, S.pause) end -- (#1047: the weights in slices too)
    run(self, S)
    local GR = DR.GearReview -- (the rank of all you own, in slices: GR.Scan in finish then asks the model nothing)
    if GR and GR.RankPre then S.pre = GR.RankPre(self, S.pieces, S.eq, S.eval, S.level, S.pause) end
  end)
  -- (inside: the job's resume; a yield from GearRank.PcallY's own coroutine is passed up to it)
  -- (a step as long as the last one would cross the budget: it waits for the next slice)
  function S.pause()
    if not S.inside then return end
    local t = debugprofilestop()
    local step = t - S.lastAt
    S.lastAt = t
    if t >= S.stopAt or t + step > S.stopAt then co_yield() end
  end
  S.step = DR.Safe("gear scan slice", function() slice(S) end)
  self.gearJob = S
  kick(S)
end

function Live:TickGear(out, now)
  if inCombat() then return end
  local J = self.gearJob
  if J then
    kick(J)
  elseif self:GearStale() or (self.gearT and now - self.gearT > 60) then
    if not self.gearT or now - self.gearT >= Live.GearK.GEAR_THROTTLE then self:ScanGearSliced(now) end
  end
  local g = self.gearOffer
  if g then -- (#1021: the text made once per offer)
    if self.gearOfferText ~= g then self.gearOfferText, self.gearOfferLine = g, format("Equip %s (%s)", g.name, g.reason) end
    out[#out + 1] = { text = self.gearOfferLine, c = COLOR.gather, prio = 62 }
  end
end
-- #1012: a scan a fight held (or a bag change in it made stale) goes on when it ends, with the live hints off too
DR:On("PLAYER_REGEN_ENABLED", function() Live:GearWant() end)
