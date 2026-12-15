-- Live, part 7/13 (1/2): town stop errands weighed against the route (#42): the stops ahead, the vendors on the way, the rows.
-- Urgent errands (full bags #128, durability, no food or drink) go now by the cheapest detour; soft ones now within SOFT_NOW_SEC, else a tip for the first stop
-- within DEFER_SEC. Once NOW, an errand without its own latch stays NOW until done or dismissed (#364).
local _, DR = ...
local Live = DR.Live
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local tsort = table.sort
-- the earlier parts' locals
local GATHERING, NEXT_RANK, COLOR, settings = Live._.GATHERING, Live._.NEXT_RANK, Live._.COLOR, Live._.settings
local saved, npcIDFromGUID, inCombat, busy = Live._.saved, Live._.npcIDFromGUID, Live._.inCombat, Live._.busy
local dist01, TOWN_DEFAULT, NO_DRINK_LEVEL = Live._.dist01, Live._.TOWN_DEFAULT, Live._.NO_DRINK_LEVEL
do
  -- #128: urgent = the bags are full (1 slot left, or fewer than the quest items still to loot); it stays until 3 are free
  local K = {
    BAG_RATE = 14,  -- stacks an hour the plan fills (Nodes.K.BAG_FILL); the observed rate counts when larger
    URGENT_DUR = 0.2,
    URGENT_DUR_AVG = 0.3,
    SOFT_KEEP_SEC = 60,
    DEFER_KEEP_SEC = 1800,
    STOP_LOOK = 60,
    STOP_EVERY = 5,
    FLY_YPS = 25,
    SERVED_SEC = 600,  -- #103
  }
  Live.ErrandsK = K
  -- (#115: the AH stop: drinks, repair and the bank's gear fold into the capital the plan visits anyway)
  local STOP_TYPES = { ACCEPT = true, TURNIN = true, BIND = true, GETFP = true, FLY = true, TRAIN = true, BUY = true,
    AH = true }
  local FIGHT = { COMPLETE = true, GRIND = true, DUNGEON = true }
  -- DR.Tunables "TownRules" (docs/TUNABLES.md): urgent 1 slot left, until 3 free; a bag errand latched latchSec / latchYd;
  -- idle idleSec near an errand within idleNearYd: now (#66); holdYd: once NOW stays NOW within it (#364);
  -- laterSaveSec: a soft errand waits for a later leg of the line that saves more than this (#809)
  local TR = { urgentFree = 1, urgentLeave = 3, planFrac = 0.25, onWaySec = 90, latchSec = 90, latchYd = 600,
    softNowSec = 40, talkSec = 15, deferSec = 1200, stopNpcYd = 80, idleSec = 60, idleNearYd = 150,
    repairFarDur = 0.3, holdYd = 600, laterSaveSec = 10 }
  Live.TOWN_RULES, TR.nearYd = TR, Live.TownK.TOWN_NEAR_YD

  local function pt(map, x, y) return { map = map, x = x, y = y } end
  local function npcKey(n) return format("%s:%.1f:%.1f", tostring(n.id), n.x, n.y) end
  local function lowerFirst(t) return t:sub(1, 1):lower() .. t:sub(2) end

  local function yd(a, b)
    if not (a and b) then return nil end
    local N = DR.Nav
    if N and N.PointDistance then
      local d = N.PointDistance(a, b)
      if d then return d end
    end
    if a.map == b.map then return dist01(a.map, a.x / 100, a.y / 100, b.x / 100, b.y / 100) end
    return nil
  end

  local function runSec(d)
    local N = DR.Nav
    if N and N.TravelSec then return N:TravelSec(d) end
    return d * 1.3 / 7
  end

  -- Service NPCs on a map: the QuestieDB index plus the merchants you've opened.
  function Live:ServiceList(map)
    local base = self.services and self.services[map]
    local l = saved()
    local learned = l and type(l.merchants) == "table" and l.merchants
    if not (learned and next(learned)) then return base or {} end
    local c = self.svcCache
    if not c or c.base ~= self.services or c.n ~= self.merchantsN then
      c = { base = self.services, n = self.merchantsN }
      self.svcCache = c
    end
    if c[map] then return c[map] end
    local list, have = {}, {}
    for _, n in ipairs(base or {}) do list[#list + 1] = n; have[n.id] = true end
    for id, m in pairs(learned) do
      if type(m) == "table" and m.map == map and m.x and m.y and not have[id] then
        list[#list + 1] = { id = id, name = m.name, x = m.x, y = m.y, vendor = true, repair = m.repair or false }
      end
    end
    c[map] = list
    return list
  end

  -- A merchant window opened: remember who and where (you stand next to them).
  function Live:LearnMerchant()
    if IsInInstance and DR.Plain(IsInInstance()) then return end
    local id = npcIDFromGUID(UnitGUID and UnitGUID("npc"))
    local map, px, py = DR.Pos()
    local l = saved()
    if not (id and map and px and py and l) then return end
    if type(l.merchants) ~= "table" then l.merchants = {} end
    local name = DR.Plain(UnitName("npc"))
    local repair = CanMerchantRepair and DR.Plain(CanMerchantRepair()) and true or false
    local old = l.merchants[id]
    l.merchants[id] = { name = type(name) == "string" and name or nil, map = map, repair = repair, t = time(),
      x = floor(px * 10 + 0.5) / 10, y = floor(py * 10 + 0.5) / 10 }
    if type(old) == "table" then -- #54: the recipe stock Craft:ScanMerchant recorded stays
      l.merchants[id].recipes, l.merchants[id].recipesT = old.recipes, old.recipesT
    end
    self.merchantsN = (self.merchantsN or 0) + 1
  end

  -- Where the route goes next: the current step's spot (yours inside its area), else the next
  -- step with a position; nil without a route.
  function Live:RouteTarget(here)
    local N = DR.Nav
    if not (N and N.Current and N.HasPos) then return nil end
    local s, i = N:Current()
    if s and N.HasPos(s) then
      if N.InsideArea and N:InsideArea(s) then return here end
      return pt(s.map, s.x, s.y)
    end
    local nx = i and N.NextPos and N:NextPos(i)
    return nx and pt(nx.map, nx.x, nx.y) or nil
  end

  -- Seconds an errand at NPC n (on map) adds to the way to target, and the yards to it.
  function Live:DetourSec(here, n, map, target)
    local v = pt(map, n.x, n.y)
    local a = yd(here, v)
    if not a then return nil end
    local b = target and yd(v, target)
    local c = target and yd(here, target)
    local extra = (b and c) and (a + b - c) or 2 * a
    return runSec(max(0, extra)) + TR.talkSec, a
  end

  -- #809: an errand at NPC n done on a later leg of the line (after the current step, reached within deferSec): the
  -- cheapest such leg's seconds (its extra walk and the talk), nil without one. DetourSec prices doing it now.
  function Live:LaterSec(here, n, map)
    local N = DR.Nav
    if not (N and N.Current and N.steps and N.HasPos and N.Satisfied) then return nil end
    local s0, i0 = N:Current()
    if not (s0 and i0 and N.HasPos(s0)) then return nil end
    local v, prev = pt(map, n.x, n.y), pt(s0.map, s0.x, s0.y)
    local t = runSec(yd(here, prev) or 0) + (FIGHT[s0.type] and (tonumber(s0.minutes) or 5) * 30 or 5)
    local best
    for j = i0 + 1, min(#N.steps, i0 + K.STOP_LOOK) do
      if t > TR.deferSec then break end
      local s = N.steps[j]
      if s.type == "HEARTH" or s.type == "FLY" then break end
      if N.HasPos(s) and not ((N.Dead and N:Dead(s, j)) or N:Satisfied(s, false, j)) then
        local p = pt(s.map, s.x, s.y)
        local leg, a, b = yd(prev, p), yd(prev, v), yd(v, p)
        if not leg then break end
        if a and b and (not best or a + b - leg < best) then best = max(0, a + b - leg) end
        t = t + runSec(leg) + (FIGHT[s.type] and (tonumber(s.minutes) or 5) * 60 or 5)
        prev = p
      end
    end
    return best and runSec(best) + TR.talkSec or nil
  end

  -- Route stops ahead and when the plan gets there (s from now: runs plus the steps' planned minutes, half of the
  -- current one's): {map, x, y, t, s, k} in route order; k counts positioned steps (1 = the current). Rebuilt every
  -- STOP_EVERY s or on a step change.
  function Live:UpcomingStops(here, now)
    local N = DR.Nav
    if not (N and N.Current and N.steps and N.HasPos and N.Satisfied) then return {} end
    local s0, i0 = N:Current()
    if not i0 then return {} end
    local c = self.stopCache
    if c and now - c.t < K.STOP_EVERY and c.i == i0 and c.s == s0 then return c.list end
    local out, t, prev, k = {}, 0, here, 0
    local tr = N.route and N.route.travel
    local hubs = type(tr) == "table" and type(tr.hubs) == "table" and tr.hubs or nil
    for j = i0, min(#N.steps, i0 + K.STOP_LOOK) do
      local s = N.steps[j]
      local cur = j == i0
      local skip = not cur and ((N.Dead and N:Dead(s, j)) or N:Satisfied(s, false, j))
      if not skip then
        if s.type == "HEARTH" then
          local b = N.BindSpot and N:BindSpot()
          if not (b and b.map and b.x and b.y) then break end
          t, k = t + 35, k + 1
          prev = pt(b.map, b.x, b.y)
          out[#out + 1] = { map = b.map, x = b.x, y = b.y, t = t, s = s, k = k }
        elseif N.HasPos(s) then
          local p = pt(s.map, s.x, s.y)
          local d = yd(prev, p)
          if not d then break end -- another continent: past what this plans
          t, k = t + runSec(d), k + 1
          if t > K.DEFER_KEEP_SEC then break end
          if STOP_TYPES[s.type] then
            out[#out + 1] = { map = p.map, x = p.x, y = p.y, t = t, s = s, k = k }
            local h = hubs and s.hub and hubs[s.hub]
            if type(h) == "table" and h.map and h.x and h.y then
              out[#out + 1] = { map = h.map, x = h.x, y = h.y, t = t, s = s, k = k }
            end
          end
          prev = p
          if s.type == "FLY" then
            local dest = s.dest
            if not (type(dest) == "table" and dest.map and dest.x and dest.y) then break end
            local fd = yd(p, dest)
            if s.mode == "boat" then -- V9 (#64): dock wait + ride, the far dock is on another continent
              t = t + (tonumber(s.wait) or 90) + (tonumber(s.ride) or 180)
            else
              t = t + (fd and fd / K.FLY_YPS or 180) + 10
            end
            prev = pt(dest.map, dest.x, dest.y)
            out[#out + 1] = { map = dest.map, x = dest.x, y = dest.y, t = t, s = s, k = k }
          end
          t = t + (FIGHT[s.type] and (tonumber(s.minutes) or 5) * 60 * (cur and 0.5 or 1) or 5)
        end
        if t > K.DEFER_KEEP_SEC then break end
      end
    end
    self.stopCache = { t = now, i = i0, s = s0, list = out }
    return out
  end

  -- The NPC for match within STOP_NPC_YD of stop st (nearest), or nil. listOn(map): the candidates
  -- (#124: a supply errand's vendors), else the services on the map.
  function Live:NpcAtStop(st, match, listOn)
    local best, bd
    for _, n in ipairs(listOn and listOn(st.map) or self:ServiceList(st.map)) do
      if match(n) then
        local d = dist01(st.map, st.x / 100, st.y / 100, n.x / 100, n.y / 100)
        if d and d <= TR.stopNpcYd and (not bd or d < bd) then best, bd = n, d end
      end
    end
    return best
  end

  -- The first stop within DEFER_SEC where every group in gs has its NPC: stop, {[g] = npc}.
  function Live:StopFor(gs, stops)
    for _, st in ipairs(stops) do
      if st.t > TR.deferSec then break end
      local found, all = {}, true
      for _, g in ipairs(gs) do
        local n = self:NpcAtStop(st, g.match, g.listOn)
        if not n then all = false break end
        found[g] = n
      end
      if all then return st, found end
    end
    return nil
  end

  local function placeOf(st, n)
    local N = DR.Nav
    local s = st.s
    local sub = type(s) == "table" and type(s.sub) == "string" and s.sub ~= "" and s.sub or nil
    if not sub and N and N.SubzoneAt then sub = N.SubzoneAt(st.map, n.x, n.y) or N.SubzoneAt(st.map, st.x, st.y) end
    if sub then return "in " .. sub end
    return "at " .. tostring(n.name or "the vendor")
  end

  -- The town settings: route.town over the defaults; min_level also from settings.townSupplyLevel.
  function Live:TownCfg()
    local rt = self.route and type(self.route.town) == "table" and self.route.town or nil
    local st = tonumber(settings().townSupplyLevel)
    return setmetatable({}, { __index = function(_, k)
      local v = rt and rt[k]
      if v == nil and k == "min_level" then v = st end
      if v == nil then return TOWN_DEFAULT[k] end
      return v
    end })
  end

  -- #103: is a food / drink errand wanted at this level and class? kind "food" or "drink".
  function Live:SupplyWanted(kind)
    local cfg = self:TownCfg()
    local level = UnitLevel and tonumber(DR.Plain(UnitLevel("player"))) or 0
    if level < (tonumber(cfg.min_level) or 0) then return false end
    if kind == "drink" then
      local rt = self.route and type(self.route.town) == "table" and self.route.town or nil
      if not (rt and rt.drink ~= nil) then
        local _, cls = UnitClass and UnitClass("player")
        local nd = type(cls) == "string" and NO_DRINK_LEVEL[cls]
        if nd and level < nd then return false end
      end
      return cfg.drink and true or false
    end
    return cfg.food and true or false
  end

  -- #128: quest items of the current step you don't hold yet: each takes a slot once looted
  local function questItemsMissing(s)
    if not (s and s.type == "COMPLETE" and type(s.items) == "table") then return 0 end
    local count = (C_Item and C_Item.GetItemCount) or GetItemCount
    local n = 0
    for _, id in ipairs(s.items) do
      if not (count and (tonumber(count(id)) or 0) > 0) then n = n + 1 end
    end
    return n
  end

  -- in the area of the current kill/collect step: its mobs are right here
  local function inObjective(N, s)
    if not (N and s) then return false end
    if s.type == "COMPLETE" then return N.InsideArea and N:InsideArea(s) or false end
    if s.type == "GRIND" and N.HasPos and N.HasPos(s) and N.StepDistance then
      local d = N.StepDistance(s)
      return d ~= nil and d <= (s.radius or 60)
    end
    return false
  end

  -- seconds until the free slots (less the reserve) are gone: the larger of the plan's fill rate and what you saw
  -- in the last 15 min up to now
  function Live:BagSafeSec(free, reserve, now)
    if not free then return math.huge end
    local rate = K.BAG_RATE
    local NK = DR.Nodes and DR.Nodes.K
    if NK and tonumber(NK.BAG_FILL) then rate = tonumber(NK.BAG_FILL) end
    local h = self.freeHist
    if type(h) == "table" and #h >= 2 then
      now = tonumber(now) or (GetTime and GetTime()) or h[#h].t
      local from, lost = now - 900, 0
      for i = 2, #h do
        if h[i].t >= from and h[i].free < h[i - 1].free then lost = lost + h[i - 1].free - h[i].free end
      end
      local span = now - max(h[1].t, from)
      if span >= 120 and lost > 0 then rate = max(rate, lost / span * 3600) end
    end
    return max(0, (free - reserve)) / rate * 3600
  end

  -- #128: the vendor on the way: on the leg prev -> stop (here, then each stop ahead) the NPC of g whose insertion costs least (<= ON_WAY_SEC),
  -- among the legs reached before the bags are full (tSafe), else the first leg that has one. Returns stop, npc, seconds. At most 6 NPCs per
  -- leg (nearest the stop), kept per stop list, errand kind and NPC list (#144); a new services table, merchant or Supply.version starts again.
  local function wayCands(self, g, st, stops)
    local Sup = DR.Supply
    local c = self.wayCache
    if not (c and c.stops == stops and c.services == self.services and c.mn == self.merchantsN
        and c.sv == (Sup and Sup.version)) then
      c = { stops = stops, services = self.services, mn = self.merchantsN, sv = Sup and Sup.version }
      self.wayCache = c
    end
    local list = g.listOn and g.listOn(st.map) or self:ServiceList(st.map)
    local byKind = c[g.kind] or {}
    c[g.kind] = byKind
    local e = byKind[st]
    if e and e.list == list then return e.cand end
    local cand = {}
    for _, n in ipairs(list) do
      if g.match(n) then
        local d = dist01(st.map, st.x / 100, st.y / 100, n.x / 100, n.y / 100)
        if d then cand[#cand + 1] = { n = n, d = d } end
      end
    end
    tsort(cand, function(a, b) return a.d < b.d end)
    for k = #cand, 7, -1 do cand[k] = nil end
    byKind[st] = { list = list, cand = cand }
    return cand
  end
  function Live:VendorOnWay(g, stops, here, tSafe)
    local prev = here
    local bestSt, bestN, bestSec, firstSt, firstN, firstSec
    for _, st in ipairs(stops) do
      if st.t > TR.deferSec then break end
      if prev and prev.map == st.map then
        local cand = wayCands(self, g, st, stops)
        for k = 1, #cand do
          local n = cand[k].n
          local v = pt(st.map, n.x, n.y)
          local a, b, c = yd(prev, v), yd(v, st), yd(prev, st)
          if a and b and c then
            local sec = runSec(max(0, a + b - c)) + TR.talkSec
            if sec <= TR.onWaySec then
              if not firstSt then firstSt, firstN, firstSec = st, n, sec end
              if st.t <= tSafe and (not bestSec or sec < bestSec) then bestSt, bestN, bestSec = st, n, sec end
            end
          end
        end
      end
      prev = st
    end
    if bestSt then return bestSt, bestN, bestSec end
    return firstSt, firstN, firstSec
  end

  -- the cheapest grey in the bags (not a quest item) by what a vendor pays: name, copper; nil when none
  function Live:CheapestGrey()
    local best
    for _, it in ipairs(DR.Bags(4)) do
      local info = it.info
      if info.quality == 0 and not info.isLocked and not (DR.Marks and DR.Marks:IsQuestSlot(it.bag, it.slot, info)) then
        local price = tonumber(select(11, DR.ItemInfo(info.itemID or info.hyperlink))) or 0
        local v = price * (info.stackCount or 1)
        if not best or v < best.v then
          local name = info.hyperlink and info.hyperlink:match("%[(.-)%]") or DR.ItemInfo(info.itemID)
          best = { v = v, name = type(name) == "string" and name or "a grey item" }
        end
      end
    end
    return best and best.name, best and best.v
  end

  -- #169: a warlock's Soul Shards past the setting (Settings: soulShardKeep): count, the keep
  function Live:ExtraShards()
    local Sup, S = DR.Supply, DR.Settings
    if not (Sup and Sup.ClassReagent and Sup.ClassReagent(Sup.SOUL_SHARD)) then return 0 end
    local keep = tonumber(S and S.Get and S.Get("soulShardKeep")) or 10
    local f = (C_Item and C_Item.GetItemCount) or GetItemCount
    local n = f and tonumber(DR.Plain(f(Sup.SOUL_SHARD))) or 0
    return max(0, n - keep), keep
  end

  -- The full-bags line: the extra Soul Shards first (#169), else the cheapest grey; nil without either
  function Live:MakeRoomText()
    local extra, keep = self:ExtraShards()
    if extra > 0 then
      return format("Make room: destroy %d Soul Shard%s (you keep %d)", extra, extra == 1 and "" or "s", keep)
    end
    local name, v = self:CheapestGrey()
    if not name then return nil end
    return format("Make room: destroy %s (%s)", name, DR.Nav and DR.Nav.FmtMoney and DR.Nav.FmtMoney(v or 0) or tostring(v))
  end

  -- #370: a town errand's NOW card, one fact a row. The what row: g.items (itemsFor), shorter forms end "+N more"
  -- after the last whole name; else actFor, the detail, or who to talk to. The why row: whyNow, else why (or nil).
  local function townRows(g, who)
    local items = g.itemsFor and g.itemsFor(g.npc) or g.items
    local why = g.whyNow or g.why
    if why == "" then why = nil end
    if type(items) == "table" and #items > 0 then
      local short = {}
      for k = #items - 1, 1, -1 do short[#short + 1] = table.concat(items, ", ", 1, k) .. format(" +%d more", #items - k) end
      return table.concat(items, ", "), short, why
    end
    if g.actFor then return g.actFor(g.npc), nil, why end
    if g.detail and g.detail ~= "" and g.detail ~= why then return g.detail, nil, why end
    return format("Talk to %s", who), nil, why
  end
  Live.TownRows = townRows

  Live._.FIGHT, Live._.errandsK, Live._.TR, Live._.inObjective, Live._.lowerFirst, Live._.npcKey = FIGHT, K, TR, inObjective, lowerFirst, npcKey
  Live._.placeOf, Live._.pt, Live._.questItemsMissing, Live._.townRows = placeOf, pt, questItemsMissing, townRows
end
