-- The bank alt, part 2/3: what to hold or sell (Decide, Candidates), the ledger and what is due.
local _, DR = ...
local Live = DR.Live
local floor, max = math.floor, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- the earlier parts' locals
local inCombat, qdb, bagInfo, numSlots = Live._.inCombat, Live._.qdb, Live._.bagInfo, Live._.numSlots
local itemInstant, itemFull = Live._.itemInstant, Live._.itemFull
local Bank = DR.Bank
local K, plainv, money, itemCount, myLevel, nameOf = Bank._.K, Bank._.plainv, Bank._.money, Bank._.itemCount, Bank._.myLevel, Bank._.nameOf
local db, altDesc, openEntry = Bank._.db, Bank._.altDesc, Bank._.openEntry
do

  -- Decisions
  -- A later quest wants item id: {q, name, level} for the first quest (QuestieDB) not done, not in the log, that
  -- needs it (or that the item starts: startQ) and is K.QUEST_LEVELS levels or K.QUEST_STEPS route steps ahead.
  function Bank:QuestHold(id, startQ)
    local N = DR.Nav
    local level = myLevel()
    local rel = qdb("ItemDB", id, "relatedQuests")
    local list = {}
    if startQ then list[1] = startQ end
    for _, q in ipairs(type(rel) == "table" and rel or {}) do list[#list + 1] = q end
    if #list == 0 then return nil end
    local ahead
    local function stepsAhead(q)
      if not ahead then
        ahead = {}
        if N and type(N.steps) == "table" and N.Current then
          local okC, _, cur = pcall(N.Current, N)
          cur = okC and tonumber(cur) or 1
          for i = cur, #N.steps do
            local s = N.steps[i]
            local sq = type(s) == "table" and tonumber(s.q)
            if sq and not ahead[sq] then ahead[sq] = i - cur end
          end
        end
      end
      return ahead[q]
    end
    for _, q in ipairs(list) do
      q = tonumber(q)
      local okD, done = pcall(function() return N and N.TurnedIn and N.TurnedIn(q) end)
      local okL, inLog = pcall(function() return N and N.InLog and N.InLog(q) end)
      if q and not (okD and done) and not (okL and inLog) and (q == startQ or Live:QuestNeedsItem(q, id)) then
        local req = tonumber(qdb("QuestDB", q, "requiredLevel")) or tonumber(qdb("QuestDB", q, "questLevel")) or 0
        local far = stepsAhead(q)
        if req >= level + K.QUEST_LEVELS or (far and far >= K.QUEST_STEPS) then
          local name = qdb("QuestDB", q, "name")
          return { q = q, name = type(name) == "string" and name or ("quest " .. q), level = req > 0 and req or nil }
        end
      end
    end
    return nil
  end

  -- What to do with the item in bag, slot: nil (keep it or sell it: not the bank alt's business), or
  -- {kind = "hold" | "ah", why, need = {kind = "gear" | "craft" | "quest", level, prof, skill, q}, value = copper}.
  function Bank:Decide(bag, slot, info)
    info = info or bagInfo(bag, slot)
    if not info or info.isBound then return nil end -- soulbound: no mail
    local id = info.itemID
    local Sup = DR.Supply
    if Sup and Sup.ClassReagent and Sup.ClassReagent(id) then return nil end -- #169: your class reagents stay
    local classID, sub = itemInstant(id)
    -- #398: a profession tool is never mailed or posted. A pole a better pole you own replaces may be.
    if Live:KeepTool(id, classID, sub) then return nil end
    local level = myLevel()
    local C = DR.Craft
    local okV, vendor = pcall(function() return C and C.SellPrice and C.SellPrice(id) end)
    vendor = okV and type(vendor) == "number" and vendor or 0
    local count = info.stackCount or 1
    -- an XP buff kept for its uptime stays in the bags
    local okX, xw = pcall(function() return DR.XPBuff and DR.XPBuff:KeepWhy(id) end)
    if okX and xw then return nil end
    -- gear
    if classID == 2 or classID == 4 then
      -- (#1012: no scan here: a piece the job has not read stays; its landing decides again)
      if Live:GearUnread(bag, slot, info) then return nil end
      local ge = Live.gearEval and Live.gearEval[bag .. ":" .. slot]
      if not ge or ge.upgrade then return nil end -- #753: only an upgrade stays out of it
      if ge.later then
        if ge.later - level < K.GEAR_LEVELS then return nil end -- soon enough: it waits in the bags
        -- value: what selling it now would lose, its AH price over the vendor's
        return { kind = "hold", why = format("an upgrade at level %d", ge.later), need = { kind = "gear", level = ge.later },
          value = max(0, (Live:AHNet(id, vendor) or vendor) - vendor) }
      end
      local okG, a = pcall(Live.GearSellAdvice, Live, bag, slot, info, ge)
      if okG and type(a) == "table" and a.kind == "ah" then
        local net = Live:AHWorthIt(id, vendor) -- #765: the net it names beats the vendor, or no AH sale
        if not net then return nil end
        local _, ah = Live:AHNet(id, vendor)
        return { kind = "ah", why = format("to sell on the AH (~%s)", money(net)), price = ah, value = max(0, net - vendor) }
      end
      return nil
    end
    -- quest items and items a later quest needs (a quest starter: the quest it starts)
    local startQ
    local QI = C_Container and C_Container.GetContainerItemQuestInfo
    if QI then
      local okQ, qi = pcall(QI, bag, slot)
      local qid = okQ and type(qi) == "table" and tonumber(plainv(qi.questID)) or nil
      if qid and qid > 0 and not plainv(qi.isActive) then startQ = qid end
    end
    local qh = self:QuestHold(id, startQ)
    if qh then
      return { kind = "hold", why = format("for %s%s", qh.name, qh.level and format(" (level %d)", qh.level) or ""),
        need = { kind = "quest", q = qh.q, level = qh.level, name = qh.name }, value = 50 * max(1, qh.level or level) }
    end
    if classID == 12 then return nil end
    -- #169: a quest in the log (or one on the route) needs it: it stays for that quest
    local qu = Live:QuestUse(id)
    if type(qu) == "table" and qu.keep then return nil end
    -- needed now: a recipe you use (orange, yellow, green), one Craft keeps, a chain, First Aid's cloth
    local uses = Live:ReagentIndex()[id]
    for _, u in ipairs(uses or {}) do
      if u.color == "orange" or u.color == "yellow" or u.color == "green" then return nil end
    end
    if C and C.KeepFor then
      local okK, k = pcall(C.KeepFor, C, id)
      if okK and k then return nil end
    end
    if classID == 7 and sub == 5 and Live:FirstAidWantsCloth() then return nil end
    local okCh, ch = pcall(Live.ChainKeep, Live, id)
    if okCh and ch then return nil end
    -- mats for a skill-up the profession reaches later
    if C and C.LaterFor then
      local okL, e = pcall(C.LaterFor, C, id)
      if okL and type(e) == "table" then
        local ah = Live:AHNet(id, vendor)
        return { kind = "hold", why = format("%s %d: %s", tostring(e.prof), tonumber(e.skill) or 0, tostring(e.recipe or "a later recipe")),
          need = { kind = "craft", prof = e.prof, skill = tonumber(e.skill) }, value = max(0, (ah or vendor) - vendor) * count }
      end
    end
    -- trade goods the AH pays clearly more for
    if classID == 7 and not info.hasNoValue then
      local net = Live:AHWorthIt(id, vendor)
      if net then
        local _, ah = Live:AHNet(id, vendor)
        return { kind = "ah", why = format("to sell on the AH (~%s each)", money(net)), price = ah, value = (net - vendor) * count }
      end
    end
    return nil
  end

  -- Decide costs up to a second for full bags (#177): each stack's decision is kept (by link, size, bound flag, count carried) until the events below,
  -- your level or the route change, at most K.DECIDE_SEC. Bank.cand = nil drops them. A build runs in K.SLICE_MS slices; meanwhile Candidates gives the last list.
  K.DECIDE_SEC, K.SLICE_MS = 60, 6
  local decideGen = 0
  function Bank.DecideChanged() decideGen = decideGen + 1 end
  -- #1021: not TRADE_SKILL_LIST_UPDATE (the window re-lists on every cast): Live.recipeVer, when a recipe or color moved
  for _, ev in ipairs({ "PLAYER_LEVEL_UP", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "SKILL_LINES_CHANGED",
    "PLAYER_EQUIPMENT_CHANGED", "TRAINER_CLOSED" }) do
    DR:On(ev, Bank.DecideChanged)
  end
  local function gen() return decideGen + (Live.recipeVer or 0) * 4294967296 end
  -- #1021: a decision made on a craft memo served stale is kept until that memo's cut generation moves (as the memo's own)
  local function cutGen() local C = DR.Craft; local m = C and C.MEMO return m and m.cutGen or 0 end
  local function decideKey(info)
    return tostring(info.hyperlink or info.itemID) .. "|" .. tostring(info.stackCount or 1) .. "|" ..
      tostring(info.isBound and 1 or 0) .. "|" .. tostring(itemCount(info.itemID))
  end
  local function routeOf() local N = DR.Nav return N and N.route or false end
  local clockMs = function() return debugprofilestop and debugprofilestop() or nil end

  -- one build: the bags walked from where the job stopped; true when it reached the end
  local function runJob(self, job)
    local t0 = clockMs()
    while job.bag <= 4 do
      local n = numSlots(job.bag)
      while job.slot <= n do
        local bag, slot = job.bag, job.slot
        job.slot = slot + 1
        local info = bagInfo(bag, slot)
        if info then
          local k = decideKey(info)
          local d = job.memo[k]
          if d ~= nil and job.cut[k] and job.cut[k] ~= cutGen() then d = nil end
          if d == nil then
            local M = DR.Craft and DR.Craft.Memo
            local snap = M and M.Begin()
            local ok, v = pcall(DR.Perf and DR.Perf.Time or function(_, f, ...) return f(...) end, "bank: decide", self.Decide,
              self, bag, slot, info)
            if not ok then DR:Error("bank decide", v); v = nil end
            d = v or false
            -- a decision made on a craft memo served as it was (its new value in a job) is not kept (#108)
            job.memo[k], job.cut[k] = d, (M and DR.Craft.JOBS.On() and snap ~= M.Begin()) and cutGen() or nil
            job.decided = job.decided + 1
          end
          if d then
            job.list[#job.list + 1] = { bag = bag, slot = slot, itemID = info.itemID, link = info.hyperlink,
              count = info.stackCount or 1, reason = d.kind == "ah" and "to sell on the AH" or "held for later",
              why = d.why, kind = d.kind, need = d.need, value = d.value, price = d.price }
          end
          if t0 and job.sliced then
            local t1 = clockMs()
            if t1 and t1 - t0 >= K.SLICE_MS then return false end
          end
        end
      end
      job.bag, job.slot = job.bag + 1, 1
    end
    return true
  end

  -- Every bag item the bank alt gets, cached K.CACHE_SEC: {bag, slot, itemID, link, count, reason, why, kind, need, value, price}; none on the bank alt itself.
  -- Never a build inside a build (Decide -> Craft:KeepFor -> Nav:TrainerStops -> a MAIL step -> Candidates overflowed the C stack, #177):
  -- inside one, the last list answers (nil before the first: a MAIL step is not done yet).
  function Bank:Candidates()
    local now = GetTime()
    local c = self.cand
    if c and not c.stale and now - c.t < K.CACHE_SEC then return c.list, c.to end
    if self.building then
      if c then return c.list, c.to end
      return nil, nil
    end
    local to = self:Alt()
    local level, route = myLevel(), routeOf()
    local job = self.candJob
    if job and not (job.cand == c and job.to == to and job.gen == gen() and job.level == level and job.route == route) then
      job = nil
    end
    if not job then
      local keep = c and c.memo and c.to == to and c.gen == gen() and c.level == level and c.route == route
        and now - (c.memoT or 0) < K.DECIDE_SEC
      job = { cand = c, to = to, gen = gen(), level = level, route = route, bag = 0, slot = 1, list = {},
        memo = keep and c.memo or {}, cut = keep and c.cut or {}, memoT = keep and c.memoT or now, decided = 0,
        sliced = clockMs() ~= nil }
      if not (to and to ~= Bank.Me()) then job.bag = 5 end
    end
    local done
    self.building = true
    local okJ, errJ = pcall(function()
      if DR.Perf then
        DR.Perf.Time("bank: candidates", function() done = runJob(self, job) end)
      else
        done = runJob(self, job)
      end
    end)
    self.building = false
    if not okJ then
      DR:Error("bank candidates", errJ)
      self.candJob = nil
      if c then return c.list, c.to end
      return nil, to
    end
    if not done then
      self.candJob = job
      if not job.queued and C_Timer and C_Timer.After then
        job.queued = true
        C_Timer.After(0, DR.Safe("bank candidates", function()
          job.queued = false
          if Bank.candJob == job then Bank:Candidates() end
        end))
      end
      if c then return c.list, c.to end
      return nil, to
    end
    self.candJob = nil
    self.cand = { t = now, list = job.list, to = to, memo = job.memo, cut = job.cut, memoT = job.memoT, gen = job.gen,
      level = level, route = route }
    return job.list, to
  end

  -- With no bank alt yet: how many bag items one would take (hold or sell) and the free slots, cached 30 s; the setup row suggests one only when it helps
  -- (Setup.BankItems). Each stack's decision is kept as Candidates keeps it (#111).
  function Bank:WouldTake()
    local now = GetTime()
    local c = self.would
    if c and now - c.t < 30 then return c.n, c.free end
    local level, route = myLevel(), routeOf()
    local keep = c and c.memo and c.gen == gen() and c.level == level and c.route == route
      and now - (c.memoT or 0) < K.DECIDE_SEC
    local memo, memoT = keep and c.memo or {}, keep and c.memoT or now
    local n = 0
    for bag = 0, 4 do
      for slot = 1, numSlots(bag) do
        local info = bagInfo(bag, slot)
        if info then
          local k = decideKey(info)
          local d = memo[k]
          if d == nil then
            local M = DR.Craft and DR.Craft.Memo
            local snap = M and M.Begin()
            local ok, v = pcall(self.Decide, self, bag, slot, info)
            d = ok and v or false
            if not (M and DR.Craft.JOBS.On() and snap ~= M.Begin()) then memo[k] = d end -- not one made on a stale craft memo (#108)
          end
          if d then n = n + 1 end
        end
      end
    end
    local free = tonumber(Live.freeSlots)
    self.would = { t = now, n = n, free = free, memo = memo, memoT = memoT, gen = gen(), level = level, route = route }
    return n, free
  end

  -- Ledger
  function Bank:Ledger()
    local b = db()
    if not b then return {} end
    local k = Bank.Key()
    if type(b.ledger[k]) ~= "table" then b.ledger[k] = {} end
    return b.ledger[k]
  end

  -- the finished entries go first, then the oldest that is not a held item (#247: an open hold is dropped last)
  local function trimLedger(L)
    for i = #L, 1, -1 do
      if #L <= K.LEDGER_MAX then break end
      if not openEntry(L[i]) then table.remove(L, i) end
    end
    local i = 1
    while #L > K.LEDGER_MAX and i <= #L do
      if L[i].kind ~= "hold" then table.remove(L, i) else i = i + 1 end
    end
    while #L > K.LEDGER_MAX do table.remove(L, 1) end
  end

  -- A letter went out (Nav's MAIL_SEND_SUCCESS): items = {{id, name, count, why, kind, need}}. To the bank alt:
  -- new ledger entries. From the bank alt back to a main (kind "back"): those entries are done.
  function Bank:Sent(to, items, kind)
    if type(items) ~= "table" or #items == 0 then return 0 end
    -- #1258: the name tags beside the names; a name alone is mailed under the sender's own tag
    local toTag
    to, toTag = Bank.Split(to)
    local me, myTag = Bank.Me(), Bank.Tag()
    toTag = toTag or myTag
    local _, src, pick = self:Alt()
    local L = self:Ledger()
    local n = 0
    if kind == "back" then
      for _, it in ipairs(items) do
        local left = tonumber(it.count) or 1
        for _, e in ipairs(L) do
          if left <= 0 then break end
          if e.id == it.id and Bank.IsMe(e.to, e.toTag) and Bank.Is(e.from, e.fromTag, to, toTag) and e.state ~= "back"
            and e.kind ~= "ah" and e.kind ~= "buy" then
            e.state, e.backT = "back", time()
            left = left - (tonumber(e.n) or 1)
            n = n + 1
          end
        end
      end
    else
      for _, it in ipairs(items) do
        L[#L + 1] = { id = it.id, name = it.name, n = tonumber(it.count) or 1, from = me, to = to, t = time(),
          fromTag = myTag, toTag = toTag, why = it.why, kind = it.kind or "mats", need = it.need }
        n = n + 1
      end
      trimLedger(L)
    end
    Bank.cand, Bank.altsC = nil, nil
    -- #174: a letter to a roster pick makes it the setting, so the pick does not hop between alts afterwards
    if kind ~= "back" and src == "roster" and pick and Bank.Is(pick.name, pick.tag ~= "" and pick.tag or nil, to, toTag) then
      local b = db()
      if b then
        b.alts[Bank.Key()] = Bank.Full(to, pick.tag)
        b.picked[Bank.Key()] = true
        DR.Print(format("Bank alt: %s (%s). Change it in Settings > Bags and alts (/dr settings bags).", tostring(pick.to or to), altDesc(pick)))
      end
    end
    if DR.Setup then DR.Setup.cache = nil end
    return n
  end

  -- This character posted `count` of item id: the open entries a main mailed here for it close (sent -> listed), oldest first (#247).
  -- A buy errand is not one (#248: it closes when the main has the item).
  function Bank:Posted(id, count)
    id = tonumber(id)
    if not id then return 0 end
    local left, n = tonumber(count) or 1, 0
    for _, e in ipairs(self:Ledger()) do
      if left <= 0 then break end
      if e.id == id and Bank.IsMe(e.to, e.toTag) and e.kind ~= "buy" and openEntry(e) then
        e.state, e.listT, e.posted = "listed", time(), true
        left, n = left - (tonumber(e.n) or 1), n + 1
      end
    end
    if n > 0 then Bank.cand, Bank.altsC = nil, nil end
    return n
  end

  -- #247: a routed item (cloth for the tailor, a green to disenchant, a recipe to learn) this character had in its bags
  -- and has no more was used up: its entry closes (listed). Run after a bag change, on the character it went to.
  function Bank:CloseUsed()
    local n = 0
    for _, e in ipairs(self:Ledger()) do
      if Bank.IsMe(e.to, e.toTag) and e.kind == "route" and openEntry(e) then
        if itemCount(e.id) > 0 then e.had = true
        elseif e.had then e.state, e.listT, e.used = "listed", time(), true; n = n + 1 end
      end
    end
    return n
  end

  -- #248: a buy errand a main asks of an alt ({id, name, from, to, max, gain, have0, n, q}); one open errand per item
  function Bank:AddBuy(b)
    if type(b) ~= "table" or not tonumber(b.id) then return nil end
    local L = self:Ledger()
    -- #1257: the name tags beside the names; a bare `to` is under the asker's tag. An errand saved without one is claimed.
    local to, toTag = Bank.Split(b.to)
    local fromTag = b.fromTag ~= "" and b.fromTag or nil
    toTag = toTag or fromTag
    local old
    for _, e in ipairs(L) do
      if e.kind == "buy" and e.id == tonumber(b.id) and e.from == b.from and openEntry(e) then
        if e.fromTag == fromTag then return e end
        if e.fromTag == nil then old = old or e end
      end
    end
    if old then
      old.fromTag, old.toTag = fromTag, old.toTag or toTag
      return old
    end
    local e = { kind = "buy", id = tonumber(b.id), name = b.name, n = tonumber(b.n) or 1, from = b.from, t = time(),
      to = to, fromTag = fromTag, toTag = toTag, max = tonumber(b.max), gain = tonumber(b.gain),
      have0 = tonumber(b.have0) or 0, state = "asked", q = tonumber(b.q) } -- (#483: q, the quest a staged item is for)
    L[#L + 1] = e
    trimLedger(L)
    return e
  end

  -- Is a held entry needed now (the main's plan got there)? why or nil.
  function Bank.DueWhy(e, level, rank)
    local nd = type(e) == "table" and e.need
    if type(nd) ~= "table" then return nil end
    if nd.kind == "gear" and nd.level and level >= nd.level - K.DUE_LEVELS then
      return format("level %d", nd.level)
    elseif nd.kind == "quest" then
      local N = DR.Nav
      local okL, inLog = pcall(function() return N and N.InLog and N.InLog(nd.q) end)
      if (okL and inLog) or (nd.level and level >= nd.level - K.DUE_LEVELS) then return tostring(nd.name or "a quest") end
    elseif nd.kind == "craft" and nd.prof and nd.skill then
      local r = rank and rank(nd.prof)
      if r and r >= nd.skill - K.DUE_SKILL then return format("%s %d", nd.prof, nd.skill) end
    end
    return nil
  end

  -- On a main: the held entries it needs back now (marked "due" for the bank alt's panel), oldest first.
  function Bank:Due()
    local level = myLevel()
    local C = DR.Craft
    local function rank(prof)
      if not (C and C.ProfRank) then return nil end
      local ok, r = pcall(C.ProfRank, prof)
      return ok and tonumber(r) or nil
    end
    local out, fresh = {}, {}
    for _, e in ipairs(self:Ledger()) do
      if Bank.IsMe(e.from, e.fromTag) and e.kind == "hold" and e.state ~= "back" then
        local why = e.dueWhy or Bank.DueWhy(e, level, rank)
        if why then
          if e.state ~= "due" then e.state, e.dueT, e.dueWhy = "due", time(), why; fresh[#fresh + 1] = e end
          out[#out + 1] = e
        end
      end
    end
    -- once, in chat, when something turns due
    if #fresh > 0 then
      local alt = tostring(Bank.Addr(fresh[1].to, fresh[1].toTag))
      DR.Print(format("%s holds what you need now: %s. Log in %s at a mailbox to send it back.", alt, Bank.ItemList(fresh, 4), alt))
    end
    return out
  end

  -- "Copper Ore x20, Heavy Axe" (at most `most` names, then "and N more").
  local function itemList(entries, most)
    local agg, order = {}, {}
    for _, e in ipairs(entries) do
      local k = e.id
      if not agg[k] then agg[k] = { name = e.name or nameOf(e.id), n = 0 }; order[#order + 1] = k end
      agg[k].n = agg[k].n + (tonumber(e.n) or 1)
    end
    local parts = {}
    for i, k in ipairs(order) do
      if most and i > most then parts[#parts + 1] = format("and %d more", #order - most) break end
      local a = agg[k]
      parts[#parts + 1] = a.n > 1 and format("%s x%d", a.name, a.n) or a.name
    end
    return table.concat(parts, ", ")
  end
  Bank.ItemList = itemList

  -- The main's tip: "On Testbank: mail Copper Ore x20 to Testchar", the why ("Mining 65"), the entries; nil when
  -- nothing is due.
  function Bank:DueText()
    local due = self:Due()
    if #due == 0 then return nil end
    local whys, seen = {}, {}
    for _, e in ipairs(due) do
      local w = e.dueWhy
      if w and not seen[w] then seen[w] = true; whys[#whys + 1] = w end
    end
    local alt = due[1].to and Bank.Addr(due[1].to, due[1].toTag) or self:Alt() or "your bank alt"
    return format("On %s: mail %s to %s", alt, itemList(due, 4), Bank.MyAddrFor(due[1].toTag)), table.concat(whys, ", "), due
  end

  Bank._.itemList = itemList
end
