-- Waste, part 3/3: zones (#115), the tip row, the stay hook.
local _, DR = ...
local Waste = DR.Waste
local floor, max, min = math.floor, math.max, math.min
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
-- the earlier parts' locals
local PAGE_SIZE, DOT, dbGet, questDB = Waste._.PAGE_SIZE, Waste._.DOT, Waste._.dbGet, Waste._.questDB
local baseXP, dungeonZone, listKey, fmtK = Waste._.baseXP, Waste._.dungeonZone, Waste._.listKey, Waste._.fmtK
local fmtMin = Waste._.fmtMin
-- Zones (#115): which maps a quest's work and turn-in lie in, which maps the plan still visits, and the offer when a stay is left for good or the log is full.
-- While the plan works in a quest's maps it is not waste ("here", never part of e.exempt, so the log-cap list and the clean-up still see it).
local CAPITALS = { [1453] = true, [1455] = true, [1457] = true, [1454] = true, [1456] = true, [1458] = true }
local K = Waste.K  -- #261: DROPPER_MAX, STAY_QUESTS_MAX and LEVEL_GAP are registered with the rest of Waste.K
-- the hub batch of accepts (the router's settle, DR.Replan.SETTLE: QUIET s quiet, HUB_YD yd away, MAX s at most), read when asked
local function settleK() local S = DR.Replan and DR.Replan.SETTLE or {} return S.QUIET or 150, S.HUB_YD or 120, S.MAX or 600 end
local qmCache = {}
local pmCache = nil
local qmDB, qmGen = false, false
-- The maps are read from the quest data, which DR.Data swaps per level bracket: both caches go with it (#115).
local function syncMaps()
  local db, gen = questDB(), DR.Data and DR.Data.gen
  if db ~= qmDB or gen ~= qmGen then qmCache, pmCache, qmDB, qmGen = {}, nil, db, gen end
end

local function areaUiOf(area)
  local R = DR.Replan
  local h = R and R.LiveHelp
  if h and h.areaUi then return h.areaUi(area) end
  return nil
end
local function spawnMaps(db, id, into)
  local sp = dbGet(db, id, "spawns")
  if type(sp) ~= "table" then return false end
  local any = false
  for area in pairs(sp) do
    local ui = areaUiOf(area)
    if ui then into[ui] = true; any = true end
  end
  return any
end
local function idsOf(list)
  local out = {}
  for _, m in ipairs(type(list) == "table" and list or {}) do
    local id = type(m) == "table" and tonumber(m[1]) or tonumber(m)
    if id then out[#out + 1] = id end
  end
  return out
end
function Waste.ResetMaps() qmCache = {}; pmCache = nil end

-- {obj = {map = true}, turn = {map = true}, objKnown, turnKnown}. objKnown only when every objective resolves to a map
-- (triggers, kill credit, reputation, vendors and items that drop from many mobs read as unknown). Kept per quest.
function Waste.QuestMaps(q, Nav)
  syncMaps()
  local c = qmCache[q]
  if c then return c end
  Nav = Nav or DR.Nav
  c = { obj = {}, turn = {}, objKnown = true, turnKnown = false }
  local DB = questDB()
  local o = dbGet(DB, q, "objectives")
  if type(o) ~= "table" then
    c.objKnown = false
  else
    if (type(o[4]) == "table" and #o[4] > 0) or (type(o[5]) == "table" and #o[5] > 0) or dbGet(DB, q, "triggerEnd") then
      c.objKnown = false
    end
    local n = 0
    for _, id in ipairs(idsOf(o[1])) do
      n = n + 1
      if not spawnMaps(_G.NpcDB, id, c.obj) then c.objKnown = false end
    end
    for _, id in ipairs(idsOf(o[2])) do
      n = n + 1
      if not spawnMaps(_G.ObjectDB, id, c.obj) then c.objKnown = false end
    end
    for _, id in ipairs(idsOf(o[3])) do
      n = n + 1
      local IDB = _G.ItemDB
      local drops, objs, vend = dbGet(IDB, id, "npcDrops"), dbGet(IDB, id, "objectDrops"), dbGet(IDB, id, "vendors")
      local got = false
      if type(vend) == "table" and #vend > 0 then c.objKnown = false end
      if type(drops) == "table" and #drops > 0 then
        if #drops > K.DROPPER_MAX then c.objKnown = false end
        for k, npc in ipairs(drops) do
          if k > K.DROPPER_MAX then break end
          if spawnMaps(_G.NpcDB, tonumber(npc), c.obj) then got = true end
        end
      end
      if type(objs) == "table" then
        for _, ob in ipairs(objs) do if spawnMaps(_G.ObjectDB, tonumber(ob), c.obj) then got = true end end
      end
      if not got then c.objKnown = false end
    end
    if n == 0 then c.objKnown = false end
  end
  local t = Nav and Nav.QuestieTurnin and Nav.QuestieTurnin(q)
  if type(t) == "table" and t.map then
    c.turn[t.map] = true; c.turnKnown = true
  else
    local fb = dbGet(DB, q, "finishedBy")
    if type(fb) == "table" then
      local any = false
      for _, id in ipairs(idsOf(fb[1])) do if spawnMaps(_G.NpcDB, id, c.turn) then any = true end end
      for _, id in ipairs(idsOf(fb[2])) do if spawnMaps(_G.ObjectDB, id, c.turn) then any = true end end
      c.turnKnown = any
    end
  end
  -- a result made without the data or the zone table is not kept: it would stay "unknown" until a /reload
  local R = DR.Replan
  if questDB() and R and R.LiveHelp and R.LiveHelp.areaUi then qmCache[q] = c end
  return c
end

-- The maps the plan still visits: the one you stand in, and for every stay not done from the current one on its map, entry
-- place, grind maps and the maps of its own quests. nil without a stay plan (nothing then says where the plan goes).
-- Returns {set, stays (the not-done stays in order), cur}.
function Waste.PlanMaps(Nav)
  local Pl = DR.Plan
  local p = Pl and Pl.Get and Pl.Get()
  if not (p and type(p.stays) == "table" and #p.stays > 0 and tonumber(p.cur)) then return nil end
  syncMaps()
  local here = DR.Pos and DR.Pos() or nil
  if pmCache and pmCache.p == p and pmCache.cur == p.cur and pmCache.n == #p.stays and pmCache.here == here then
    return pmCache
  end
  local set, stays = {}, {}
  if here then set[here] = true end
  for i = p.cur, #p.stays do
    local s = p.stays[i]
    if type(s) == "table" and not s.done then
      stays[#stays + 1] = s
      if s.map then set[s.map] = true end
      if type(s.at) == "table" and s.at.map then set[s.at.map] = true end
      for _, g in ipairs(type(s.grinds) == "table" and s.grinds or {}) do if g.map then set[g.map] = true end end
      for k, q in ipairs(type(s.quests) == "table" and s.quests or {}) do
        if k > K.STAY_QUESTS_MAX then break end
        local qm = Waste.QuestMaps(q, Nav)
        for m in pairs(qm.obj) do set[m] = true end
        for m in pairs(qm.turn) do set[m] = true end
      end
    end
  end
  pmCache = { p = p, cur = p.cur, n = #p.stays, here = here, set = set, stays = stays }
  return pmCache
end

-- #120 (B-a): PlanMaps' quests made ahead, in the live plan's slices (pause() between quests), so the install's
-- frame finds them made. Stops at a result that could not be kept. Returns the number made.
function Waste.WarmMaps(Nav, pause)
  local Pl = DR.Plan
  local p = Pl and Pl.Get and Pl.Get()
  if not (p and type(p.stays) == "table" and tonumber(p.cur)) then return 0 end
  syncMaps()
  local n = 0
  for i = p.cur, #p.stays do
    local s = p.stays[i]
    if type(s) == "table" and not s.done then
      for k, q in ipairs(type(s.quests) == "table" and s.quests or {}) do
        if k > K.STAY_QUESTS_MAX then break end
        if not qmCache[q] then
          Waste.QuestMaps(q, Nav)
          if not qmCache[q] then return n end
          n = n + 1
          if pause then pause() end
        end
      end
    end
  end
  if pause then pause() end
  Waste.PlanMaps(Nav)
  return n
end
function Waste.MapsKept(q) return qmCache[q] ~= nil end -- (tests)

local function zoneName(map)
  local i = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map)
  return i and i.name and tostring(i.name) or "that zone"
end
local function zoneList(set)
  local ids = {}
  for m in pairs(set) do ids[#ids + 1] = m end
  table.sort(ids)
  local names = {}
  for k = 1, min(2, #ids) do names[k] = zoneName(ids[k]) end
  if #names == 0 then return "that zone" end
  return table.concat(names, " and ")
end
local function meets(a, set)
  for m in pairs(a) do if set[m] then return m end end
  return nil
end

-- Why quest q is not waste while the plan works in its maps: the zone text, or nil. Grey quests have no such cover.
function Waste.HereWhy(Nav, q, grey)
  if grey then return nil end
  local pm = Waste.PlanMaps(Nav)
  if not pm then return nil end
  local qm = Waste.QuestMaps(q, Nav)
  local QL = C_QuestLog
  local done = QL and QL.IsComplete and QL.IsComplete(q) or false
  local mo = (not done) and meets(qm.obj, pm.set) or nil
  local m = mo or meets(qm.turn, pm.set)
  if not m then return nil end
  return (mo and "its work is on your route: " or "its hand-in is on your route: ") .. zoneName(m)
end

-- The accepts of a hub batch: the offer waits until they settle (quiet, away from the hub, at most: DR.Replan.SETTLE).
local batch = nil
function Waste.NoteAccept()
  local now = GetTime()
  local m, x, y
  if DR.Pos then m, x, y = DR.Pos() end
  local SETTLE_QUIET = settleK()
  if not (batch and now - batch.last < SETTLE_QUIET) then batch = { first = now } end
  batch.last = now
  batch.m, batch.x, batch.y = m, x, y -- the place of the last accept: the wait measures from there
end
function Waste.Settled()
  if not batch then return true end
  local SETTLE_QUIET, SETTLE_YD, SETTLE_MAX = settleK()
  local now = GetTime()
  if now - batch.last >= SETTLE_QUIET or now - batch.first >= SETTLE_MAX then return true end
  local m, x, y
  if DR.Pos then m, x, y = DR.Pos() end
  local N = DR.Nav
  if m and batch.m and N and N.PointDistance and batch.x and x then
    local d = N.PointDistance({ map = batch.m, x = batch.x, y = batch.y }, { map = m, x = x, y = y })
    if d and d >= SETTLE_YD then return true end
  end
  return false
end
if DR.On then DR:On("QUEST_ACCEPTED", function() Waste.NoteAccept() end) end

local lvText = DR.Lv -- the one level format (one decimal at most, floored)
-- the level to do a quest above yours at: DR.DoAt when it is there, else two below the quest
local function doAtOf(q, ql)
  if DR.DoAt then
    local ok, v = pcall(DR.DoAt, q)
    if ok and tonumber(v) then return floor(tonumber(v) + 0.5) end
  end
  return ql - 2
end
-- Is quest q one the plan uses: in a stay not done, or a step of the live route?
local function planUses(Nav, q, pm)
  if (Nav.acceptAt and Nav.acceptAt[q]) or (Nav.turninAt and Nav.turninAt[q]) then return true end
  local Pl = DR.Plan
  local p = pm and pm.p
  if p and Pl and Pl.QuestStays then
    for _, i in ipairs(Pl.QuestStays(p).any[q] or {}) do
      local st = p.stays[i]
      if st and not st.done then return true end
    end
  end
  return false
end
-- A keep rule that holds for a quest in a zone the plan leaves: every failed check but a chain's "worth doing now".
local function hardKeep(self, Nav, q, info, e)
  if e then
    for _, c in ipairs(e.checks or {}) do
      if c.ok == false and not (c.key == "chain" and tostring(c.text):find("worth doing now", 1, true)) then return c.text end
    end
    return nil
  end
  local k = self:KeepWhy(Nav, q, info, nil)
  if k and k:find("worth doing now", 1, true) then return nil end
  return k
end

-- The clean-up offer for a stay left for good (kind "enter") or a full log ("cap"). Rows: pre-ticked candidates (all
-- work and the hand-in where the plan does not go), unticked judgement calls (above your level and waiting, or work
-- off the route with a hand-in on it). Quests the plan uses are not listed. Never abandons: the popup does, on a click.
function Waste:StayOffer(Nav, kind, mark)
  local pm = Waste.PlanMaps(Nav)
  local QL = C_QuestLog
  if not (pm and Nav and QL and QL.GetInfo) then return nil end
  local have, cap = nil, nil
  if Nav.LogCount then have, cap = Nav.LogCount() end
  local pl = Nav.MyLevel and Nav.MyLevel() or 1
  local now = GetTime()
  local rows, keptN = {}, 0
  local infos = DR.QuestLogInfos()
  local function nameOf(q, info)
    return tostring((info and DR.Plain(info.title)) or Nav.QuestName(q))
  end
  for k = 1, infos.n do
    local info = infos[k]
    local q = info and tonumber(DR.Plain(info.questID))
    if q and q > 0 and not info.isHeader and not info.isHidden then
      local dt = self.declined[q]
      if not (dt and now - dt < Waste.K.DECLINE_SEC) and not self:Kept(q) then
        local qm = Waste.QuestMaps(q, Nav)
        local done = QL.IsComplete and QL.IsComplete(q) or false
        local inWork = (not done) and meets(qm.obj, pm.set) ~= nil
        local inTurn = meets(qm.turn, pm.set) ~= nil
        local _, ql = baseXP(Nav, q, info)
        ql = ql or tonumber(DR.Plain(info.level))
        local okE, e = pcall(self.Eval, self, Nav, q, info)
        if not okE then e = nil end
        local keep = hardKeep(self, Nav, q, info, e)
        local sort = tonumber(dbGet(questDB(), q, "zoneOrSort"))
        local capital = false
        for m in pairs(qm.turn) do if CAPITALS[m] then capital = true end end
        local here0 = pm.here
        local row
        if keep or dungeonZone(sort) or capital or DR.Plain(info.isTask) or planUses(Nav, q, pm) then
          keptN = keptN + 1 -- a keep rule, or the plan uses it: never a row
        elseif done then
          if inTurn or not qm.turnKnown then
            keptN = keptN + 1 -- the hand-in is on the route, or nobody knows where it is: kept
          else
            -- finished, the hand-in away from the route: the trip's time against its XP (#282, priced: at the ask)
            local worth
            if e and e.ask then worth = e.sec <= e.xp * e.ask
            else worth = e and e.rate and e.lam and e.rate >= Waste.K.THRESHOLD * e.lam end
            local cost = e and e.bid and (": " .. Waste.PriceText(e)) or ""
            row = { q = q, name = nameOf(q, info), tick = not worth, ql = ql, e = e,
              why = worth and format("done: handing in at %s is worth the trip%s", zoneList(qm.turn), cost)
                or format("done, but its hand-in is in %s, not on your route%s", zoneList(qm.turn), cost) }
          end
        elseif inWork then
          if ql and ql >= pl + K.LEVEL_GAP then
            local doAt = doAtOf(q, ql)
            local back
            for _, s in ipairs(pm.stays) do
              if s.map and qm.obj[s.map] and (tonumber(s.leave) or 60) >= doAt then back = s break end
            end
            if back then
              row = { q = q, name = nameOf(q, info), tick = false, ql = ql, e = e,
                why = format("do at ~%d: your plan is in %s at levels %s-%s", doAt, zoneName(back.map),
                  lvText(back.enter), lvText(back.leave)) }
            else
              -- work in the zone you stand in is at most the player's call
              row = { q = q, name = nameOf(q, info), tick = not (here0 and qm.obj[here0]), ql = ql, e = e,
                why = format("do at ~%d, but your plan leaves %s before that", doAt, zoneList(qm.obj)) }
            end
          else
            keptN = keptN + 1
          end
        elseif inTurn then
          if qm.objKnown then
            row = { q = q, name = nameOf(q, info), tick = false, ql = ql, e = e,
              why = format("its work is in %s, off your route; the hand-in is on it", zoneList(qm.obj)) }
          else
            keptN = keptN + 1
          end
        elseif qm.objKnown and qm.turnKnown then
          row = { q = q, name = nameOf(q, info), tick = true, ql = ql, e = e,
            why = format("%s: not on your route again", zoneList(qm.obj)) }
        else
          keptN = keptN + 1 -- unknown: never accused
        end
        if row then rows[#rows + 1] = row end
      end
    end
  end
  local ticked = 0
  for _, r in ipairs(rows) do if r.tick then ticked = ticked + 1 end end
  -- a full log always gets something to look at: the least valuable first, unticked
  if kind == "cap" and #rows == 0 then
    local list = {}
    for k = 1, infos.n do
      local info = infos[k]
      local q = info and tonumber(DR.Plain(info.questID))
      if q and q > 0 and not info.isHeader and not info.isHidden and not self:Kept(q) then
        local okE, e = pcall(self.Eval, self, Nav, q, info)
        if okE and e and not e.exempt then list[#list + 1] = e end
      end
    end
    table.sort(list, function(a, b) if a.rate ~= b.rate then return a.rate < b.rate end return a.q < b.q end)
    for k = 1, min(5, #list) do
      local e = list[k]
      rows[#rows + 1] = { q = e.q, name = e.name, tick = false, ql = e.level, e = e,
        why = format("lowest value in your log (~%d XP for %s)%s", floor(e.xp + 0.5), fmtMin(e.sec),
          e.here and (", " .. e.here) or "") }
    end
  end
  if #rows == 0 then return nil end
  table.sort(rows, function(a, b)
    if a.tick ~= b.tick then return a.tick end
    local ra, rb = a.e and a.e.rate or 0, b.e and b.e.rate or 0
    if ra ~= rb then return ra < rb end
    return a.q < b.q
  end)
  local leaving = mark and mark.oldMap and zoneName(mark.oldMap) or nil
  local offer = { ids = {}, names = {}, plain = {}, blocks = {}, entries = {}, wasteSet = {}, zoneRows = {},
    have = have, cap = cap, extra = 0, proactive = true, kind = kind, leaving = leaving, ticked = ticked, mark = mark,
    footer = keptN > 0 and format("%d other%s stay: your route uses them", keptN, keptN == 1 and "" or "s") or nil }
  for _, r in ipairs(rows) do
    local tail = r.ql and format(" (%d)", r.ql) or ""
    offer.ids[#offer.ids + 1] = r.q
    offer.plain[#offer.plain + 1] = r.name
    offer.names[#offer.names + 1] = r.name .. tail
    offer.blocks[#offer.blocks + 1] = r.name .. tail .. ": " .. r.why
    offer.zoneRows[r.q] = { name = r.name, tail = tail, why = r.why, tick = r.tick }
    if r.e then offer.entries[#offer.entries + 1] = r.e end
  end
  if kind == "cap" then
    offer.title = format("DingRush: quest log full (%s/%s). The least useful:", tostring(have or "?"), tostring(cap or "?"))
  else
    local back
    if mark and mark.oldMap then
      for _, st in ipairs(pm.stays) do if st.map == mark.oldMap then back = st break end end
    end
    if not leaving then
      offer.title = "DingRush: abandon the quests you won't come back for?"
    elseif back then
      offer.title = format("DingRush: leaving %s. Your plan is back at levels %s-%s. Abandon what it has no use for?",
        leaving, lvText(back.enter), lvText(back.leave))
    else
      offer.title = format("DingRush: leaving %s for good. Abandon what you won't come back for?", leaving)
    end
  end
  offer.tip = Waste.TipText(offer)
  return offer
end

-- The tip row's one line, naming the quests: "Leaving Stranglethorn Vale: drop A, B, C +4 - not on your route again".
-- Up to three names, each cut to 22 characters.
function Waste.Cut(s, n)
  s = tostring(s)
  if #s <= n then return s end
  return s:sub(1, n - 1) .. "..."
end
function Waste.TipText(offer)
  local names = offer.plain or {}
  local pick = {}
  for k, q in ipairs(offer.ids or {}) do
    local zr = offer.zoneRows and offer.zoneRows[q]
    if not offer.zoneRows or (zr and zr.tick) then pick[#pick + 1] = names[k] or tostring(q) end
  end
  if #pick == 0 then pick = names end
  local parts = {}
  for k = 1, min(3, #pick) do parts[k] = Waste.Cut(pick[k], 22) end
  local list = table.concat(parts, ", ") .. (#pick > 3 and format(" +%d", #pick - 3) or "")
  if offer.kind == "cap" then
    return format("Quest log %s/%s: drop %s", tostring(offer.have or "?"), tostring(offer.cap or "?"), list)
  end
  return format("%s: drop %s - not on your route again", offer.leaving and ("Leaving " .. offer.leaving) or "Quest log", list)
end

-- A quiet moment for an unprompted popup: out of combat, alive, not in flight or an instance.
local function quiet()
  if InCombatLockdown and InCombatLockdown() then return false end
  if _G.UnitIsDeadOrGhost and DR.Plain(_G.UnitIsDeadOrGhost("player")) then return false end
  if _G.UnitOnTaxi and DR.U and DR.U.flag(_G.UnitOnTaxi) then return false end
  if _G.IsInInstance and DR.Plain((_G.IsInInstance())) then return false end
  return true
end

local hooked = false
local function stayKey(p, c) return format("%s:%s", tostring(p.made or p.id or p.key or "plan"), tostring(c)) end
-- Plan.OnStay: the caches go (they were keyed without the stay), and the stay left is remembered for the arrival.
-- (old is nil on a plan's first look: a new plan starts at its first stay, which is no stay left)
function Waste.StayHook(p, c, old, quiet)
  Waste:Forget()
  pmCache = nil
  if quiet then return end -- a repair's adopt, a re-sync: no arrival
  if not (c and old and p and p.stays) then return end
  local s, o = p.stays[c], p.stays[old]
  Waste.stayMark = { i = c, map = s and s.map, oldMap = o and o.map, key = stayKey(p, c) }
end

-- Navigator (g), each adjust: a stay left for good (the new stay's map reached) or a full log: build the offer once per
-- stay and open the popup at a quiet moment. Returns the offer while it waits (the tip row shows it), else nil.
function Waste:Proactive(Nav, have, cap)
  if not hooked and DR.Plan and DR.Plan.OnStay then
    hooked = true
    DR.Plan.OnStay(Waste.StayHook)
  end

  if not (Nav and Nav.route and CreateFrame) then return nil end
  local lt = self.later
  if lt and not Waste.PopupState() and GetTime() >= lt.t and quiet() and not (DR.AdviceRefused and DR.AdviceRefused("drop")) then
    self.later = nil
    local again = self:StayOffer(Nav, lt.kind, lt.mark)
    if again and again.ticked > 0 then again.laterN = lt.n; Waste.PopupOpen(again) end
    return nil
  end
  local mark = self.stayMark
  local kind
  if have and cap and have >= cap then kind = "cap" elseif mark then kind = "enter" end
  if not kind then self.pend = nil return nil end
  if DR.AdviceRefused and DR.AdviceRefused("drop") then return nil end
  local pm = Waste.PlanMaps(Nav)
  if not pm then return nil end
  local key
  if kind == "enter" then
    if not (mark.map and pm.here == mark.map) then return nil end -- not there yet (a flight, a boat): the stay changed on paper
    key = mark.key
  else
    key = "cap:" .. tostring(pm.cur)
  end
  local L = _G.DingRushLog
  if type(L) == "table" and L.wasteOnce == key then
    if kind == "enter" then self.stayMark = nil end
    return nil
  end
  if kind == "enter" and not Waste.Settled() then return nil end
  local now = GetTime()
  if not (self.pend and self.pend.key == key and now - self.pend.t < 20) then
    self.pend = { key = key, t = now, offer = self:StayOffer(Nav, kind, mark) }
  end
  local offer = self.pend.offer
  local function once()
    if type(L) == "table" then L.wasteOnce = key end
    if kind == "enter" then self.stayMark = nil end
  end
  if not offer or (kind == "enter" and offer.ticked == 0) then once() return nil end
  if Waste.PopupState() or not quiet() then return offer end
  once()
  self.pend = nil
  Waste.PopupOpen(offer)
  return nil
end
