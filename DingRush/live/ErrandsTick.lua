-- Live, part 7/13 (2/2): the town stop tick (TickTownRun, TickTown): which errand is NOW, a tip or deferred.
local _, DR = ...
local Live = DR.Live
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local tsort = table.sort
-- the earlier parts' locals
local GATHERING, NEXT_RANK, COLOR, settings = Live._.GATHERING, Live._.NEXT_RANK, Live._.COLOR, Live._.settings
local saved, npcIDFromGUID, inCombat, busy = Live._.saved, Live._.npcIDFromGUID, Live._.inCombat, Live._.busy
local dist01, TOWN_DEFAULT, NO_DRINK_LEVEL = Live._.dist01, Live._.TOWN_DEFAULT, Live._.NO_DRINK_LEVEL
local K, FIGHT, TR, pt, npcKey, lowerFirst = Live._.errandsK, Live._.FIGHT, Live._.TR, Live._.pt, Live._.npcKey, Live._.lowerFirst
local placeOf, questItemsMissing, inObjective, townRows = Live._.placeOf, Live._.questItemsMissing, Live._.inObjective, Live._.townRows
do
  function Live:TickTownRun(out, map, px, py, now)
    self.townActive, self.townWp = false, nil
    self.townPlans, self.townNow = self.townPlans or {}, self.townNow or {}
    if self.townLatchOf ~= self.townNow then self.townLatch, self.townLatchOf = {}, self.townNow end -- (#128: with the state)
    local latches = self.townLatch
    self.makeRoom = nil
    local cfg = self:TownCfg()
    self:RefreshUpkeep(now)
    self:RefreshFood(now)
    if not self.services and not self.servicesBuilding and (not self.servicesTry or now - self.servicesTry > 60) then
      self:BuildServices()
    end
    local dur, avg, free = self.durability, self.durabilityAvg, self.freeSlots
    local mana = UnitPowerType and DR.Plain(UnitPowerType("player")) == 0
    local s = self.step
    -- fights ahead: the current step, or the next one, kills things (or there's no route)
    local fights = (not s) or FIGHT[s.type] or false
    local N = DR.Nav
    if not fights and N and N.Current and N.NextPos then
      local _, i = N:Current()
      local s2 = i and N:NextPos(i)
      fights = s2 ~= nil and FIGHT[s2.type] or false
    end
    -- #128: one rule. Full = 1 slot left, or fewer than the quest items of this step still to loot (a held stack
    -- takes no new slot); once full it stays so until 3 are free. The reserve (those items + 1 for a pickup off the
    -- plan) is what the planned stop keeps free.
    local missing = questItemsMissing(s)
    local reserve = min(5, missing + 1)
    if free and (free <= TR.urgentFree or (missing > 0 and free <= missing)) then self.bagUrgent = true
    elseif not free or free >= TR.urgentLeave then self.bagUrgent = false end
    local urgentBags = free and self.bagUrgent or false
    local objective = inObjective(N, s) and fights
    local total = tonumber(self.totalSlots) or 0
    local softAt = cfg.min_free_slots or 6
    local planAt = max(softAt, ceil(total * TR.planFrac)) + reserve
    -- early: the profile's mark is not reached yet (and more than 2 are free): a stop is planned, nothing takes NOW
    local earlyBags = free and free >= softAt and free > 2 or false
    -- #160: the step needs a slot now (no slot left); the bags read when short or the alts' marks may fill a letter
    local R = Live.ROOM
    local roomNeed = free == 0 and self:RoomNeed(s) or nil
    self.bagShort = free and (free <= planAt or urgentBags) or false
    local scan = free and self:RoomScan(now, not self.bagShort) or nil
    local sellable = self.junkCount ~= 0 -- #756: only what shows a vendor mark (nil: the bags can't be read)
    local urgentDur = (dur and dur < K.URGENT_DUR) or (avg and avg < K.URGENT_DUR_AVG) or false
    -- #103: a merchant used lately (any, auto-sell addons included) ends the sell and supply errands
    local served = self.merchantT and now - self.merchantT < K.SERVED_SEC
    local need = {
      repair = (dur and dur < (cfg.repair_below or 0.6)) or urgentDur,
      -- nothing a vendor takes (greys, #160: vendor marks), when we can tell: nothing to sell
      bags = not served and sellable and ((free and free <= planAt) or urgentBags),
      drink = not served and self:SupplyWanted("drink") and mana and (self.drinks or 0) < (cfg.min_drinks or 0),
      food = not served and self:SupplyWanted("food") and (self.foods or 0) < (cfg.min_food or 0),
    }
    local innNeed = need.drink or need.food
    local innUrgent = (need.drink and (self.drinks or 0) == 0 and fights) or (need.food and (self.foods or 0) == 0 and fights)
    -- train: a profession at its rank cap (gathering: within 25 of it), level high enough for the next rank
    local trains = {}
    local level = DR.U.level() -- (#1442: not the low read around a loading screen)
    for _, p in ipairs(self.profs or {}) do
      local nr = p.max and NEXT_RANK[p.max]
      if nr and DR.Craft and DR.Craft.RankSource then -- #83: a book or a quest rank is no trainer errand
        local okR, rsrc = pcall(DR.Craft.RankSource, p.name, p.max)
        if okR and rsrc then nr = nil end
      end
      if nr and level >= nr[2] and p.rank >= (GATHERING[p.name] and p.max - 25 or p.max) then
        trains[#trains + 1] = { prof = p, rankName = nr[1] }
      elseif self:SecondaryTrainWanted(p) then
        trains[#trains + 1] = { prof = p } -- Cooking / First Aid with nothing left that gives skill: new recipes
      end
    end
    self.trainShown = {}

    -- the errands, one per NPC kind; selling goes with the repair, else with the innkeeper
    local groups = {}
    local slots = need.bags and format("%d slot%s free", free, free == 1 and "" or "s") or nil
    local sellAtInn = need.bags and not need.repair and innNeed
    if (need.repair or need.bags) and not sellAtInn then
      local what = (need.repair and need.bags) and "Sell junk + repair" or need.repair and "Repair" or "Sell junk"
      local detail = {}
      if need.repair then detail[#detail + 1] = format("lowest piece %d%%", floor(dur * 100 + 0.5)) end
      if slots then detail[#detail + 1] = slots end
      local ur, ub = need.repair and urgentDur, need.bags and urgentBags
      local bagsy = need.bags and not (need.repair and urgentDur) or nil
      local farWait = need.repair and not urgentDur and (dur or 1) >= TR.repairFarDur -- #366: a far vendor only below it
      local items, whys = {}, {} -- #370: the NOW card's what and why rows
      if need.repair then
        items[#items + 1] = format("Your gear: lowest piece %d%%", floor(dur * 100 + 0.5))
          .. (avg and format(", average %d%%", floor(avg * 100 + 0.5)) or "")
        whys[#whys + 1] = urgentDur and "gear about to break" -- (#1444: the mark is the lowest piece's)
          or format("lowest piece under your %d%% repair mark", floor((cfg.repair_below or 0.6) * 100 + 0.5))
      end
      if need.bags then
        local nj = tonumber(self.junkCount)
        items[#items + 1] = (nj and nj > 0) and format("%d junk item%s", nj, nj == 1 and "" or "s") or "Your junk"
        whys[#whys + 1] = "bags: " .. slots
      end
      groups[#groups + 1] = { kind = need.repair and "repair" or "sell", what = what, detail = table.concat(detail, ", "),
        items = items, whyNow = table.concat(whys, "; "),
        urgent = (ur or ub) and true or false, rank = ur and 1 or ub and 2 or need.repair and 3 or 4,
        bagsy = bagsy, noFar = bagsy or farWait or nil, early = bagsy and not ub and not need.repair and earlyBags or nil,
        match = need.repair and function(n) return n.repair end or function(n) return n.repair or n.inn or n.vendor end }
    end
    -- #160: the slots marked for an alt leave by letter: the mailbox once they are many, or the bags are short
    local mailG = scan and self:RoomMailGroup(scan, urgentBags and not need.bags, earlyBags, slots)
    if mailG then groups[#groups + 1] = mailG end
    if innNeed then
      local what = (need.drink and need.food) and "Buy food + drinks" or need.drink and "Buy drinks" or "Buy food"
      local detail = {}
      if sellAtInn then what = "Sell junk + " .. lowerFirst(what); detail[#detail + 1] = slots end
      if need.drink then detail[#detail + 1] = format("%d/%d drinks", self.drinks or 0, cfg.min_drinks or 0) end
      if need.food then detail[#detail + 1] = format("%d/%d food", self.foods or 0, cfg.min_food or 0) end
      local urgent = (innUrgent or (sellAtInn and urgentBags)) and true or false
      local items, whys = {}, {} -- #370
      if need.drink then items[#items + 1] = format("Drinks: %d of %d", self.drinks or 0, cfg.min_drinks or 0) end
      if need.food then items[#items + 1] = format("Food: %d of %d", self.foods or 0, cfg.min_food or 0) end
      if innUrgent then whys[#whys + 1] = "none left and fights ahead" end
      if sellAtInn then whys[#whys + 1] = "bags: " .. slots end
      groups[#groups + 1] = { kind = "inn", what = what, detail = table.concat(detail, ", "), urgent = urgent,
        items = items, whyNow = table.concat(whys, "; "),
        bagsy = sellAtInn or nil, early = sellAtInn and not urgentBags and earlyBags or nil,
        rank = urgent and 2 or 5, match = function(n) return n.inn end }
    end
    for _, t in ipairs(trains) do
      local p = t.prof -- #370: the why row: the skill against its rank's cap
      local why = format("%s %d/%d: %s", p.name, p.rank or 0, p.max or 0, not t.rankName and "no recipe you know gives skill"
        or (p.rank or 0) >= (p.max or 0) and "at the rank cap" or "near the rank cap")
      groups[#groups + 1] = { kind = "train:" .. t.prof.name, prof = t.prof.name, detail = "", urgent = false, rank = 5,
        whyNow = why,
        prio = 57, what = t.rankName and format("Train %s %s", t.rankName, t.prof.name) or format("Train %s", t.prof.name),
        match = self:TrainMatch(t.prof, t.rankName) }
    end
    -- #125: class spells due now (Train:TownGroup: rank 3, ahead of the profession errands; NOW from its own reach)
    if DR.Train and DR.Train.TownGroup then
      local okC, cg = pcall(DR.Train.TownGroup, DR.Train, level, map and px and pt(map, px, py) or nil)
      if not okC then DR:Error("live class train", cg) elseif cg then groups[#groups + 1] = cg end
    end
    if DR.ProfPick and map then -- #105: a profession to learn, the gathering tool to buy
      local okE, errs = pcall(DR.ProfPick.Errands, self.profs, level, self:ServiceList(map))
      for _, e in ipairs(okE and errs or {}) do
        -- (#364: a profession to learn waits for a stop on the route, never a far trainer now)
        groups[#groups + 1] = { kind = e.kind, what = e.what, detail = e.detail, urgent = false, rank = e.tool and 4 or 6,
          match = e.match or self:TrainMatch({ name = e.learn }), worth = e.worth, whyNow = e.detail, -- (#370: a reason)
          noFar = e.learn and true or nil }
      end
    end
    if DR.Supply and map then -- #124: ammo, pet food, reagents, poisons (Supply.lua)
      local okS, sg = pcall(DR.Supply.Groups, DR.Supply, map, px, py, now)
      if not okS then DR:Error("live supply", sg) end
      for _, e in ipairs(okS and sg or {}) do
        -- #160: half the planned stop's mark left (the stop did not come) and a bag vendor within a few minutes: the
        -- bag takes NOW (not with no slot to put it in). #1426: bags short, a vendor you pass takes NOW too
        if e.kind == "bag" and free and free > 0 and self.bagShort then
          e.passNow = true
          if free <= ceil(planAt * R.BAG_NOW_SHARE) and not e.passOnly then
            e.early, e.noFar, e.nowSec, e.reach = nil, nil, R.BAG_NOW_SEC, R.BAG_REACH_YD
          end
        end
        groups[#groups + 1] = e
      end
    end
    -- #115: gear in the bank that is an upgrade now: a stop at the next banker (never a dedicated trip);
    -- while it waits for a level, a low-priority tip
    local GRb, bankG = DR.GearReview, nil
    if GRb then
      local okB, bg = pcall(GRb.BankGroup, self)
      if not okB then DR:Error("live bank gear", bg)
      elseif bg then groups[#groups + 1] = bg; bankG = bg
      else
        local okT, tl = pcall(GRb.PendingTip, self)
        if okT and tl then out[#out + 1] = { text = tl, c = COLOR.gate, prio = 20, kind = "bank-pending" } end
      end
    end
    local plans, nowKeys = self.townPlans, self.townNow
    local present = {}
    for _, g in ipairs(groups) do present[g.kind] = g end
    for kind in pairs(plans) do if not present[kind] then plans[kind] = nil end end
    for kind in pairs(nowKeys) do if not present[kind] then nowKeys[kind] = nil end end
    for kind in pairs(latches) do if not present[kind] then latches[kind] = nil end end
    self:ErrandWaitsKeep(present) -- #1444
    -- #115: no map position (inside a dungeon): the ready line still shows
    if bankG and not (map and px) then
      local okR, rl = pcall(GRb.ReadyLine, self)
      if okR and rl then out[#out + 1] = { text = rl, c = COLOR.gate, prio = 20, kind = "bank-pending" } end
    end
    if #groups == 0 then self:ErrandHoldEnd(now, "done") end
    if #groups == 0 or not (map and px) then return end

    local here = pt(map, px, py)
    local list = self:ServiceList(map)
    local x, y = px / 100, py / 100
    local anyD
    for _, n in ipairs(list) do
      -- (#128: a trainer or banker is no town: only the NPCs that sell, repair or house you open the whole map)
      local d = (n.vendor or n.repair or n.inn) and dist01(map, x, y, n.x / 100, n.y / 100)
      if d and (not anyD or d < anyD) then anyD = d end
    end
    local resting = IsResting and DR.Plain(IsResting())
    local inTown = resting or (anyD and anyD <= Live.TownK.TOWN_YD)
    local quiet = inCombat() or busy()
    local target = self:RouteTarget(here)
    -- #66: a break (idle or AFK for a minute, out of combat) is the time for a pending errand
    local idle = not quiet and N and N.IdleSec and N:IdleSec() >= TR.idleSec or false
    self.townIdle = idle
    local hold1 = self:ErrandHeld(present, map, px, py, now, idle) -- #1395: the errand that has NOW
    local made = N and N.route and N.route.made

    local nowG, later = {}, {}
    for _, g in ipairs(groups) do
      -- the cheapest detour among the NPCs in reach (in town anywhere on this map, else 300 yd)
      local best, bestSec, bestD, keep, keepSec, keepD, hold
      for _, n in ipairs(g.listOn and g.listOn(map) or list) do
        if g.match(n) then
          local sec, d = self:DetourSec(here, n, map, target)
          -- #152: an errand that is worth seconds (a better fishing pole) takes no detour longer than that
          local worthIt, shown = sec and not (g.worth and sec > g.worth), nowKeys[g.kind] == npcKey(n)
          if worthIt and (inTown or d <= (g.reach or Live.TownK.TOWN_NEAR_YD)) then
            if not bestSec or sec < bestSec then best, bestSec, bestD = n, sec, d end
            if shown then keep, keepSec, keepD = n, sec, d end
          end
          -- #364: the NPC already NOW is held within holdYd, whatever the detour or the town's reach say now (a bag
          -- errand and class training keep their own latch's rules)
          if worthIt and shown and not (g.bagsy or g.latch) and d <= TR.holdYd then keep, keepSec, keepD, hold = n, sec, d, true end
        end
      end
      local plan = plans[g.kind]
      -- urgency changed: a plan made soft is dropped when it turns urgent (the cheapest NPC now); #128: urgent to soft keeps it
      if plan and plan.urgent ~= g.urgent then
        if g.urgent then plans[g.kind], plan = nil, nil else plan.urgent = g.urgent end
      end
      local lat = (g.bagsy or g.latch) and latches[g.kind] or nil -- (#125: class training latches too)
      if lat and not (now - lat.t < TR.latchSec and lat.map == map and not served
          and (dist01(map, x, y, lat.x / 100, lat.y / 100) or 0) <= TR.latchYd) then
        latches[g.kind], lat = nil, nil
      end
      local pick, pickD, pickSec
      local mine = hold1 ~= nil and hold1.kind == g.kind
      -- (#1444: a repair passed over waits for a town, unless the gear is about to break)
      g.kept, g.rests = nil, not mine and (self:ErrandRests(g.kind, now)
        or (not g.urgent and not inTown and self:ErrandWaits(g.kind))) or nil
      if mine then -- #1395: it keeps its NPC (a nearer one, a slot more or a dearer detour does not swap it)
        pick, g.kept = hold1.npc, true
        pickSec, pickD = self:DetourSec(here, pick, map, target)
      elseif g.rests then
        pick = nil
      elseif g.urgent or (g.passNow and bestSec and bestSec <= TR.softNowSec) then
        pick, pickD, pickSec = best, bestD, bestSec
      elseif not g.early and keep and (hold or keepSec <= K.SOFT_KEEP_SEC) then
        pick, pickD, pickSec, g.kept = keep, keepD, keepSec, hold
      elseif not g.early and idle and best and bestD and bestD <= TR.idleNearYd then
        pick, pickD, pickSec = best, bestD, bestSec
      elseif not g.early and best and bestSec <= (g.nowSec or TR.softNowSec) then -- (#125: a group's own reach, class training's)
        pick, pickD, pickSec = best, bestD, bestSec
      elseif plan and plan.map == map then
        -- at the chosen stop: its NPC takes the tile
        local d = dist01(map, x, y, plan.npc.x / 100, plan.npc.y / 100)
        if d and d <= Live.TownK.TOWN_YD then pick, pickD = plan.npc, d end
      end
      g.best, g.bestD, g.bestSec = best, bestD, bestSec
      -- #128: a bag errand already shown stays (through a fight, a loot that moves the slot count) until served,
      -- done, you are off or LATCH_SEC passed without it being picked
      if (g.bagsy or g.latch) and lat and not pick and not g.rests then
        for _, n in ipairs(g.listOn and g.listOn(map) or list) do
          if npcKey(n) == lat.key then
            local sec, d = self:DetourSec(here, n, map, target)
            if d then pick, pickD, pickSec, g.latched = n, d, sec, true end
            break
          end
        end
      end
      -- #809: a soft errand a later leg of the line passes for less waits for it (a step 30 yd off goes first)
      -- (#1395: the one that has NOW is asked again only on a new route)
      if pick and pickSec and not g.urgent and not g.bagsy and not g.near and g.kind ~= "bag" and not (mine and hold1.made == made) then
        local ls = self:LaterSec(here, pick, map)
        if ls and ls + TR.laterSaveSec < pickSec then
          g.held, g.latched, pick = true, nil, nil; latches[g.kind] = nil
          if mine then self:ErrandHoldEnd(now, "moved"); hold1 = nil end
        elseif mine then hold1.made = made end
      end
      -- #128: inside the area of the kill or collect step the mobs are right here: a bag errand takes NOW only when
      -- the bags are full (1 slot) and the vendor is close or on the way; else a tip (and the make-room line below)
      if pick and g.bagsy and objective then
        local close = (pickD or math.huge) <= Live.TownK.TOWN_NEAR_YD or (pickSec or math.huge) <= TR.onWaySec
        if not (g.urgent and free and free <= TR.urgentFree and close) then
          g.held, pick = true, nil
          latches[g.kind] = nil -- #144: held here, so off the area it does not come back from behind
        end
      end
      -- #125: class training keeps the same hold: inside the kill or collect area it takes no NOW it did not have
      -- (one already shown or latched stays), the route's TRAIN step places the visit
      if pick and g.latch and objective and not g.latched and nowKeys[g.kind] ~= npcKey(pick) then
        g.held, pick = true, nil
      end
      -- #1427: a quest purchase waits while you hunt, unless it is all that step still wants
      if pick and g.near and objective and not (s and g.only[s.q]) and nowKeys[g.kind] ~= npcKey(pick) then
        g.held, pick = true, nil
      end
      -- #160: a bag is no NOW inside the objective, nor with no slot to put it in (make room first)
      if pick and g.kind == "bag" and (objective or free == 0) then g.held, pick = true, nil end
      if mine and hold1 and not pick then self:ErrandHoldEnd(now, "left"); hold1, g.rests = nil, true end -- #1395
      if pick and (g.bagsy or g.latch) and not g.latched and not mine then -- (a latched pick does not renew its own latch)
        latches[g.kind] = { key = npcKey(pick), t = now, map = map, x = px, y = py }
      end
      if pick then
        g.npc, g.d, g.sec = pick, pickD, pickSec
        if g.whatFor then g.what = g.whatFor(pick) end -- #124: the best item this vendor sells
        nowG[#nowG + 1] = g
      elseif not g.passOnly then -- (#1426: a resting bag tip is no tip)
        later[#later + 1] = g
      end
    end

    -- the rest waits for a stop on the route; one stop for as many of them as it can serve
    local deferred, trainAt = {}, {}
    if #later > 0 then
      local stops = self:UpcomingStops(here, now)
      for _, e in ipairs(stops) do
        if e.t <= TR.deferSec and e.s.type == "TRAIN" and e.s.npc then trainAt[e.s.npc] = true end
      end
      local open, kept = {}, {}
      for _, g in ipairs(later) do
        local plan, st = plans[g.kind], nil
        if plan then
          for _, e in ipairs(stops) do
            if e.s == plan.s and e.map == plan.map and e.x == plan.stX and e.y == plan.stY then st = e break end
          end
        end
        if st then g.plan, g.st = plan, st; kept[#kept + 1] = g else plans[g.kind] = nil; open[#open + 1] = g end
      end
      local function assign(g, st, n, onWay)
        local plan = { s = st.s, map = st.map, stX = st.x, stY = st.y, npc = n, urgent = g.urgent, onWay = onWay or nil }
        plans[g.kind], g.plan, g.st = plan, plan, st
      end
      local rest = {}
      for _, g in ipairs(open) do -- a stop already chosen for another errand, when it serves this one too
        local done
        for _, k in ipairs(kept) do
          local n = k.st.t <= TR.deferSec and self:NpcAtStop(k.st, g.match, g.listOn)
          if n then assign(g, k.st, n); done = true break end
        end
        if not done then rest[#rest + 1] = g end
      end
      -- #128: the bag errands choose their own stop: one reached before the bags are full, a vendor at a stop or on
      -- the leg to it (a small detour), else the first stop that has one
      do
        local keepRest = {}
        local tSafe = self:BagSafeSec(free, reserve, now)
        for _, g in ipairs(rest) do
          if g.bagsy or g.kind == "bag" then
            local lim = tSafe
            if g.kind == "bag" then lim = math.huge end
            local early = {}
            for _, e in ipairs(stops) do if e.t <= lim then early[#early + 1] = e end end
            local st1, f1 = self:StopFor({ g }, early)
            if st1 then
              assign(g, st1, f1[g])
            else
              local st2, n2 = self:VendorOnWay(g, stops, here, lim)
              if st2 then
                -- (a vendor at the stop itself is the stop's: no "on the way" wording)
                assign(g, st2, n2, (dist01(st2.map, st2.x / 100, st2.y / 100, n2.x / 100, n2.y / 100) or 0) > TR.stopNpcYd)
              else
                local st3, f3 = self:StopFor({ g }, stops)
                if st3 then assign(g, st3, f3[g]) end
              end
            end
          else
            keepRest[#keepRest + 1] = g
          end
        end
        rest = keepRest
      end
      if #rest > 0 then
        local st, found = self:StopFor(rest, stops)
        if st then
          for _, g in ipairs(rest) do assign(g, st, found[g]) end
        else
          for _, g in ipairs(rest) do
            local st1, f1 = self:StopFor({ g }, stops)
            if st1 then assign(g, st1, f1[g]) end
          end
        end
      end
      for _, g in ipairs(later) do
        if g.plan then
          deferred[#deferred + 1] = g
        else
          -- no stop within DEFER_SEC: the cheapest NPC in reach now (#103: not a far supply errand ahead of
          -- the quests). #128: a bag errand takes NOW from a far vendor only when the bags are full and you are
          -- off the objective; held, early or far it is a tip ("... soon")
          local far = (g.bestD or 0) > Live.TownK.TOWN_NEAR_YD
          local blockFar = far and (((g.kind == "inn" or g.noFar) and not g.urgent) or (g.bagsy and g.urgent and objective))
          -- (inside the objective area: only full bags (1 slot) and a close vendor, as for a pick)
          local objBlock = (g.bagsy and objective and not (g.urgent and free and free <= TR.urgentFree
            and ((g.bestD or math.huge) <= Live.TownK.TOWN_NEAR_YD or (g.bestSec or math.huge) <= TR.onWaySec)))
            or (g.latch and objective) -- (#125: class training, as its pick)
            or (g.kind == "bag" and (objective or free == 0)) -- (#160: as its pick)
          if g.best and not g.held and not g.rests and not g.early and not g.near and not blockFar and not objBlock then
            g.npc, g.d, g.sec = g.best, g.bestD, g.bestSec
            if g.whatFor then g.what = g.whatFor(g.best) end
            nowG[#nowG + 1] = g
          elseif g.best and (g.rests or g.bagsy and (g.held or blockFar or objBlock)) then
            out[#out + 1] = { text = format("%s soon: %s %d yd", g.what, g.best.name or "vendor", floor((g.bestD or 0) + 0.5)),
              c = g.urgent and COLOR.urgent or COLOR.gate, prio = 40, kind = "town-soon" }
          end
        end
      end
    end

    for _, g in ipairs(groups) do
      nowKeys[g.kind] = (g.npc and not g.urgent) and npcKey(g.npc) or nil
    end
    -- #115: wearable gear in the bank and no banker in reach or on a stop ahead: say so (no dedicated trip)
    if bankG and not bankG.npc and not bankG.plan then
      local okR, rl = pcall(GRb.ReadyLine, self)
      if okR and rl then out[#out + 1] = { text = rl, c = COLOR.gate, prio = 20, kind = "bank-pending" } end
    end
    if not inTown and quiet then -- in combat or on a taxi out of town: not now
      -- #128: except a bag errand already on the tile through a fight (not on a taxi, in an instance, dead); #364: or
      -- any errand held NOW
      local stay = {}
      if not busy() then
        for _, g in ipairs(nowG) do
          if g.kept or g.latched or ((g.bagsy or g.latch) and latches[g.kind]) then stay[#stay + 1] = g end
        end
      end
      nowG = stay
    end
    -- #160: no slot left and the step needs one (loot, an accept that hands you an item): the cheapest way to make
    -- room, priced in seconds: a destroy (its seconds and the item's worth; #1426: a tip, the step stays NOW) or the
    -- detour to the vendor or the mailbox (NOW). Text only: the player destroys it, nothing is destroyed from here.
    if roomNeed and not busy() then
      if hold1 then self:RoomTip(out, scan, roomNeed) -- (#1395: another errand has NOW)
      else self:RoomNow(out, groups, nowG, deferred, scan, roomNeed, level) end
    end
    -- #128: full bags on the objective: the vendor is not taken now, so say what to throw away (text only: the
    -- player deletes it, nothing is destroyed from here)
    if objective and free and self.bagUrgent and not self.makeRoom then
      local taken
      for _, g in ipairs(nowG) do if g.bagsy then taken = true end end
      if not taken then
        local text = self:MakeRoomText()
        if text then
          out[#out + 1] = { text = text, c = COLOR.urgent, prio = 66, kind = "makeroom" }
          self.makeRoom = text
        end
      end
    end
    for k, g in ipairs(nowG) do g.order = k end
    local first = hold1 and hold1.kind -- #1395
    tsort(nowG, function(a, b)
      if (a.kind == first) ~= (b.kind == first) then return a.kind == first end
      if a.rank ~= b.rank then return a.rank < b.rank end
      return a.order < b.order
    end)
    -- #1427: the stop that has NOW names the quest items its NPC sells
    local top = nowG[1]
    for _, g in ipairs(top and groups or {}) do
      if g.near and g ~= top and g.match(top.npc) then
        g.folded = true
        top.what = top.what .. " + " .. lowerFirst(g.what)
        if top.itemsFor then top.items, top.itemsFor = top.itemsFor(top.npc), nil end
        if top.items then top.items[#top.items + 1] = g.items[1] end
      end
    end
    -- #1443: a quest purchase that is shown (folded into a stop, NOW or a stop's tip) is one the drop card leaves alone
    local SUP = DR.Supply
    for _, g in ipairs(groups) do
      if g.near and g.only and SUP and SUP.QuestAsk and (g.folded or g.npc or g.plan) then SUP:QuestAsk(g.only) end
    end
    for k = #nowG, 1, -1 do if nowG[k].folded then table.remove(nowG, k) end end
    for k, g in ipairs(nowG) do
      if g.prof then self.trainShown[g.prof] = true end
      out[#out + 1] = { text = format("%s: %s %d yd", g.what, g.npc.name or "vendor", floor(g.d + 0.5))
          .. (g.detail ~= "" and format(" (%s)", g.detail) or ""),
        c = g.urgent and COLOR.urgent or COLOR.gate, prio = g.prio or ((k == 1) and 58 or 57) }
    end
    -- deferred: one tip per stop, "Sell junk + repair in Darkshire (next stop)"
    local byStop, order = {}, {}
    for _, g in ipairs(deferred) do
      if g.prof then self.trainShown[g.prof] = true end
      -- #809: a TRAIN step of the line at that NPC does the errand: no tip besides it
      if not g.folded and (g.near or not trainAt[g.plan.npc.id]) then
        local key = tostring(g.st.s) .. format(":%s:%.1f:%.1f", tostring(g.st.map), g.st.x, g.st.y)
        if not byStop[key] then byStop[key] = { st = g.st, npc = g.plan.npc, whats = {}, urgent = false }; order[#order + 1] = key end
        local e = byStop[key]
        if g.whatFor then g.what = g.whatFor(g.plan.npc) end -- #124: what that stop's vendor sells
        e.whats[#e.whats + 1] = #e.whats == 0 and g.what or lowerFirst(g.what)
        e.onWay = e.onWay or g.plan.onWay
        e.why = e.why or g.why
        e.urgent = e.urgent or g.urgent
      end
    end
    for _, key in ipairs(order) do
      local e = byStop[key]
      local when = e.st.k <= 2 and "next stop" or format("in ~%d min", max(1, floor(e.st.t / 60 + 0.5)))
      local where = e.onWay and ("at " .. tostring(e.npc.name or "the vendor")) or placeOf(e.st, e.npc)
      if e.onWay then when = "on the way, " .. when end
      out[#out + 1] = { text = format("%s %s (%s)", table.concat(e.whats, " + "), where, when)
          .. (e.why and (": " .. e.why) or ""),
        c = e.urgent and COLOR.urgent or COLOR.gate, prio = 57, kind = "town-later" }
    end
    self.townActive = #nowG > 0 or #order > 0
    self.townDeferred = #order > 0 and byStop[order[1]] or nil
    for _, b in ipairs(groups) do
      if b.kind == "bag" and not b.passOnly and (b.npc or b.plan) then Live.BagTipShown(now) break end -- #160: the tip's rounds
    end
    local g = nowG[1]
    -- #128: a latched bag errand keeps the arrow through a fight too (not dead, on a taxi or in an instance); #364: a held one
    if g and (not quiet or ((g.kept or g.latched or ((g.bagsy or g.latch) and latches[g.kind])) and not busy())) then
      local who = g.npc.name or "vendor"
      local act, actShort, why = townRows(g, who)
      -- #370: head is the action alone; who heads the where row, why has a row of its own (UI.BuildRows)
      self.townWp = { map = map, x = g.npc.x, y = g.npc.y, prio = 58, kind = "town",
        prof = g.prof, -- a training stop names its profession (#52: the professions tile shows it)
        title = format("%s: %s", g.what, who), key = format("town:%s:%.1f:%.1f", tostring(g.npc.id), g.npc.x, g.npc.y),
        head = g.what, who = who, act = act, actShort = actShort, why = why, whyShort = why and g.whyShort or nil }
    end
    -- #1395: what has NOW holds it; one that lost it (the objective, no slot for a bag) rests. A fight or a flight only hides it.
    local kind = self.townWp and g and g.kind or nil
    if self.townHold and self.townHold.kind ~= kind and not quiet then self:ErrandHoldEnd(now, "left") end
    if kind and not self.townHold then self:ErrandHoldStart(kind, g.npc, map, now, g.d) end
  end

  -- #182: the town stop is worked out again only when what it reads changed (any DR.Gen counter, durability, slots,
  -- junk, food and drink, position, combat or taxi, rest, idle, a merchant visit, the service list), at least every
  -- Live.MEMO_SEC; else its lines and fields come back as they were.
  local TOWN_FIELDS = { "townActive", "townWp", "townIdle", "townDeferred", "trainShown", "makeRoom" }
  -- its state tables, put back or replaced (a /reload, a test): worked out again
  local function townSame(self, f)
    return f.services == self.services and f.townPlans == self.townPlans and f.townNow == self.townNow
      and not (f.stopCache ~= nil and self.stopCache == nil)
  end
  local tickTown
  function Live:TickTown(out, map, px, py, now)
    tickTown(self, out, map, px, py, now)
    local cant = self:CantLine(now) -- #1444: the vendor or trainer you opened cannot do it (a route step's has no town errand)
    if cant then out[#out + 1] = { text = cant, c = COLOR.urgent, prio = 67, kind = "town-cant" } end
  end
  function tickTown(self, out, map, px, py, now)
    self:RefreshUpkeep(now)
    self:RefreshFood(now)
    local N = DR.Nav
    local quiet = inCombat() or busy()
    local idle = not quiet and N and N.IdleSec and N:IdleSec() >= TR.idleSec or false
    local served = self.merchantT and now - self.merchantT < K.SERVED_SEC
    local resting = IsResting and DR.Plain(IsResting())
    -- (#128: a bag errand's latch, and whether it is still alive: it ends by the clock, not by an event)
    local lt = ""
    for kind, l in pairs(self.townLatch or {}) do lt = lt .. kind .. floor(l.t) .. (now - l.t < TR.latchSec and "a" or "e") end
    -- (the level and the money are read too: two calls, and the errands never miss a change of either)
    local key = format("%s|%s:%s:%s|%s:%s:%s:%s:%s:%s|%s%s%s%s%s%s|%s|%s:%s|%s", DR.Gen.Key(), tostring(map), tostring(px),
      tostring(py), tostring(self.durability), tostring(self.durabilityAvg), tostring(self.freeSlots), tostring(self.junkCount),
      tostring(self.drinks), tostring(self.foods), quiet and "q" or "", idle and "i" or "", served and "s" or "",
      resting and "r" or "", self.services and "v" or "", self.servicesBuilding and "b" or "", tostring(self.merchantT),
      tostring(UnitLevel and DR.Plain(UnitLevel("player"))), tostring(Live.Money()), lt)
    local m = Live.MemoHit("town", key, now)
    if m and not townSame(self, m.f) then m = nil end
    if m then
      Live.MemoLines(m, out)
      for _, f in ipairs(TOWN_FIELDS) do self[f] = m.f[f] end
      return
    end
    local i0 = #out
    self:TickTownRun(out, map, px, py, now)
    m = Live.MemoPut("town", key, now, nil, out, i0)
    if m then
      local f = m.f or {}
      m.f = f
      for _, k in ipairs(TOWN_FIELDS) do f[k] = self[k] end
      f.services, f.townPlans, f.townNow, f.stopCache = self.services, self.townPlans, self.townNow, self.stopCache
    end
  end
end

DR:On("MERCHANT_SHOW", DR.Safe("live merchant", function() Live:LearnMerchant() end))

