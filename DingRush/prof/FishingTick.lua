-- Fishing, part 3/3 (#153): the professions row, the live tick, the lure button, sessions.
local _, DR = ...
local Fish = DR.Fishing
local floor, min, max = math.floor, math.min, math.max
local format, tonumber, tostring, type, ipairs, pcall = string.format, tonumber, tostring, type, ipairs, pcall
-- #153: the earlier parts' locals (Fish._)
local DOT = Fish._.DOT
local DOT_RGB = Fish._.DOT_RGB
local COLOR_SAYS, FISH_SPELL, POLE_BUY, P = Fish._.COLOR_SAYS, Fish._.FISH_SPELL, Fish._.POLE_BUY, Fish._.P
local inCombat, busy, itemName, itemIcon = Fish._.inCombat, Fish._.busy, Fish._.itemName, Fish._.itemIcon
local mapName, pt, yd, store, round5 = Fish._.mapName, Fish._.pt, Fish._.yd, Fish._.store, Fish._.round5
local minutes, nearYd, spotKey, declinedAt = Fish._.minutes, Fish._.nearYd, Fish._.spotKey, Fish._.declinedAt
-- The professions row and its hover (for Craft). #80: "Stranglethorn Vale: needs +25 (Shiny Bauble), you have none, buy from Lure Vendor in Booty Bay (next stop)"
-- for need (Fish.LureNeedFor) in zone zoneMap; the vendor is the one on the way from map, px, py (Fish:VendorAhead). nil without a need.
function Fish:NeedText(need, zoneMap, map, px, py, now)
  if not need then return nil end
  local w = need.want
  local text = format("%s: needs +%d (%s)", mapName(zoneMap) or "this zone", w.bonus, w.name)
  if need.have then return text .. DOT .. format("apply your %s", need.have.name) end
  text = text .. DOT .. "you have none"
  if map and px and py then
    local okV, v = pcall(self.VendorAhead, self, w.id, map, px, py, now or GetTime())
    if okV and v then
      text = text .. DOT .. format("buy from %s in %s (%s)", tostring(v.vendor.name or "the vendor"), v.place, v.when)
    end
  end
  return text
end

-- "then with Shiny Bauble (+25): Menethil shore (Wetlands 12,53) on the route in ~1 h"
local function thenText(nx)
  local l = nx.lure
  local with = l and format("with %s (+%d)%s: ", l.name, l.bonus, nx.buy and ", buy it" or "") or ""
  return format("then %s%s on the route %s", with, Fish.Where(nx.spot), Fish.Eta(nx.t))
end

-- DR.Fishing:RowAdvice(p, to), Craft:Compute's gathering branch: {text, count, to, color}.
function Fish:RowAdvice(p, to)
  local plan = self:Plan()
  if not plan then return nil end
  to = tonumber(to) or plan.to
  local casts = plan.casts and (plan.rank == p.rank and plan.to == to and plan.casts or
    (plan.z and Fish.Casts(p.rank, to, plan.z, plan.gear.bonus))) or nil
  local n = casts and round5(casts)
  local dot = Fish.Dot(plan.color)
  local head = n and format("Fish ~%d casts to %d", n, to) or format("Fish to %d", to)
  local function ret(text)
    if plan.color == "red" and plan.need then
      local map, px, py = DR.Pos()
      map, px, py = P(map), P(px), P(py)
      local nt = self:NeedText(plan.need, map, map, px, py)
      if nt then text = text .. DOT .. nt end
    end
    if plan.bookPast and to == plan.max then text = text .. DOT .. format("%s needs the book past %d", plan.bookPast, to) end
    return { text = dot .. text, count = n, to = to, color = plan.color }
  end
  local nx = plan.next
  -- the count at that water (its zone and lure), for the next or the nearest water
  local function headAt(o)
    local c = o and o.z and Fish.Casts(p.rank, to, o.z, o.bonus)
    if c then n = round5(c); return format("Fish ~%d casts to %d", n, to) end
    return head
  end
  if plan.spot and plan.when == "here" then
    local stop = plan.stop or to
    if stop > plan.rank then
      local c = round5(plan.stopCatches or Fish.Catches(plan.rank, stop, plan.z))
      local text = format("Fish here to %d (~%d catches)", stop, c)
      if stop < to and nx then return ret(text .. DOT .. thenText(nx)) end
      return ret(format("%s%s%s", text, DOT, plan.place))
    end
    if nx then return ret(format("%s%snext: %s%son the route %s", headAt(nx), DOT, Fish.Where(nx.spot), DOT, Fish.Eta(nx.t))) end
    return ret(format("%s%shere (%s)", head, DOT, plan.place))
  end
  if plan.spot then
    local where = plan.detour and plan.detour <= Fish.K.ON_THE_WAY and "on the way" or "small detour"
    return ret(format("%s%sat %s, %s (%s)", head, DOT, plan.place, where, plan.when))
  end
  if nx then
    return ret(format("%s%snext: %s%son the route %s", headAt(nx), DOT, Fish.Where(nx.spot), DOT, Fish.Eta(nx.t)))
  end
  local nr = plan.nearest
  if nr then
    return ret(format("%s%snearest: %s%s~%d min off the route", headAt(nr), DOT, Fish.Where(nr.spot), DOT, minutes(nr.sec)))
  end
  if plan.zones and #plan.zones > 0 then
    return ret(format("%s%sin %s", head, DOT, table.concat(plan.zones, " or ")))
  end
  return ret(head .. DOT .. "cast once at any water to remember it")
end

local SRC_SAYS = { own = "you fished here", swim = "you swam here", pool = "GatherMate2 pool", npc = "fishing NPC",
  seed = "known fishing water" }
-- #80: the row's click target (Craft's #51 click): the spot to fish now or ahead, else the next on the route, else
-- the nearest. spot, place.
function Fish:Target()
  local plan = self:Plan()
  if type(plan) ~= "table" then return nil end
  if plan.spot then return plan.spot, plan.place end
  local o = plan.next or plan.nearest
  if o and o.spot then return o.spot, Fish.Where(o.spot) end
  return nil
end

-- DR.Fishing:Tooltip(tt): Craft:Tooltip's lines for the Fishing row.
function Fish:Tooltip(tt)
  if not (tt and tt.AddLine) then return end
  local plan = self:Plan()
  if not plan then return end
  local z = plan.z
  local T = DR.Tip -- #82: tooltip building only
  T.Gap(tt)
  T.Head(tt, format("Fishing %d/%d: to %d", plan.rank, plan.max, plan.to))
  if plan.train then T.Item(tt, "Train", format("%s Fishing at %d", plan.train, plan.to), { 0.6, 0.9, 1 }) end
  if plan.color then -- #80: the row's dot
    local c = DOT_RGB[plan.color]
    T.Item(tt, "This zone", format("%s: %s", plan.color, COLOR_SAYS[plan.color]), { c[1] / 255, c[2] / 255, c[3] / 255 })
  end
  if z then
    T.Item(tt, "Zone", format("fish from %d skill, no getaways at %d; %s", z[1], z[2],
      Fish.ZoneFactor(plan.rank, z) < 1 and "low for your skill (slower skill-ups)" or "good skill-ups"))
  end
  local map, px, py = DR.Pos()
  map, px, py = P(map), P(px), P(py)
  if plan.need then
    local nt = self:NeedText(plan.need, map, map, px, py)
    if nt then T.Note(tt, nt, { 1, 0.6, 0.3 }) end
  end
  if plan.unsafeHere then
    local u = plan.unsafeHere
    T.Note(tt, format("Not here: %s (level %d) within %d yd of %s", tostring(u.why.name), u.why.hi or 0, floor(u.why.d + 0.5),
      Fish.Place(u.spot, map)), { 1, 0.5, 0.4 })
  end
  if plan.spot then
    local s = plan.spot
    T.Item(tt, "Water", format("%s (%s%s)%s", plan.place, SRC_SAYS[s.src] or "water", s.src == "seed" and (s.q == "guess" or s.q == "mob")
      and ", approximate" or "", plan.detour and plan.detour > 0 and format(", ~%ds off the route", floor(plan.detour + 0.5)) or ""))
    if s.pools then T.Item(tt, "Pools", s.pools, { 0.7, 0.8, 0.9 }) end
    if plan.stop and plan.stop < plan.to then
      T.Note(tt, format("Fish here to %d: past it the next water on the route skills up faster", plan.stop), { 0.6, 0.9, 0.6 })
    end
  end
  local nx = plan.next
  if nx then
    T.Item(tt, "Next", format("%s %s (~%ds there and back)%s", Fish.Where(nx.spot), Fish.Eta(nx.t), floor(nx.detour + 0.5),
      nx.lure and format(", with %s (+%d)%s", nx.lure.name, nx.lure.bonus, nx.buy and ", buy it" or "") or ""), { 0.6, 0.8, 1 })
    local nn = Fish.LureNeedFor(plan.rank, plan.gear, nx.z)
    local nt = nn and self:NeedText(nn, nx.spot.map, map, px, py)
    if nt then T.Note(tt, nt, { 1, 0.6, 0.3 }) end
  end
  if plan.nearest then
    local nr = plan.nearest
    T.Item(tt, "Nearest", format("%s, ~%d min there and back", Fish.Where(nr.spot), minutes(nr.sec)), { 0.6, 0.8, 1 })
  end
  if plan.casts then
    T.Item(tt, "Casts", format("~%d, ~%d min at ~%ds a cast", round5(plan.casts), minutes(plan.casts * plan.spc), floor(plan.spc + 0.5)))
  end
  local g = plan.gear
  if not g.pole then
    local okO, own, _, _, at = pcall(Fish.OwnedPole)
    own = okO and own
    T.Note(tt, g.bagPole and "Equip your fishing pole first" or (own and at == "bank" and "Your fishing pole is in the bank")
      or (own and "Equip your fishing pole first") or "No fishing pole: buy one at a fishing supplier", { 1, 0.5, 0.4 })
  end
  if plan.lure then T.Item(tt, "Lure", format("%s (+%d) stops getaways here", plan.lure.name, plan.lure.bonus), { 0.6, 0.9, 1 }) end
  for i, u in ipairs(plan.cooking or {}) do
    if i > 3 then break end
    T.Item(tt, i == 1 and "Feeds Cooking" or " ", format("%s (%s)", tostring(u.recipe), u.color), { 0.6, 0.9, 0.6 })
  end
end

-- The live tick: tips, the stop-here errand, the button
-- Steps that shouldn't wait for fishing: travel in progress, dungeons, timed quests, a fight.
function Fish:Urgent()
  local L = DR.Live
  if L and L.townWp then return "town" end
  if L and L.ActiveQuest then
    local ok, q = pcall(L.ActiveQuest, L)
    if ok and q then return "quest" end
  end
  local last = L and L.lastKill
  if type(last) == "table" and last.t and GetTime() - last.t < 60 then return "fighting" end
  local s = L and L.step
  if type(s) == "table" then
    if s.type == "DUNGEON" or s.type == "FLY" or s.type == "HEARTH" then return "travel" end
    if s.timed or s.escort then return "timed" end
    if s.q and C_QuestLog and C_QuestLog.GetTimeAllowed then
      local ok, total = pcall(C_QuestLog.GetTimeAllowed, s.q)
      if ok and type(P(total)) == "number" and total > 0 then return "timed" end
    end
  end
  return nil
end

-- The nearest safe known water within reach (NEAR_YD, a seed's SEED_NEAR_YD) of here that gives
-- skill: spot, yards, zone, and the nearest unsafe one with why (#80) when that's all there is.
function Fish:NearWater(map, px, py, plan)
  local here = pt(map, px, py)
  local z = Fish.ZoneOf(map)
  if not z or not Fish.Casts(plan.rank, plan.to, z, plan.gear.bonus + 100) then return nil end
  local now = GetTime()
  local cands = {}
  for _, s in ipairs(self:Spots(map)) do
    if not declinedAt(self, spotKey(s), now) then
      local d = yd(here, s)
      if d and d <= nearYd(s) then cands[#cands + 1] = { s = s, d = d } end
    end
  end
  table.sort(cands, function(a, b) return a.d < b.d end)
  local bad, why
  for i, cd in ipairs(cands) do
    if i > 8 then break end
    local u = self:Unsafe(cd.s)
    if not u then return cd.s, cd.d, z end
    if not bad then bad, why = cd.s, u end
  end
  return nil, nil, z, bad, why
end

-- #80: water learned while swimming: out of combat, every SWIM_EVERY s, where no known spot of
-- yours is within 60 yd (at most 100 of them). The spot keeps src "swim" until you cast there.
local SWIM_GAP_YD, SWIM_MAX = 60, 100
function Fish:LearnSwim(map, px, py, now)
  if not (IsSwimming and P(IsSwimming())) then return nil end
  if not (map and px and py) or inCombat() or busy() then return nil end
  if self.swimT and now - self.swimT < Fish.K.SWIM_EVERY then return nil end
  self.swimT = now
  local l = store()
  if not l then return nil end
  local here, swims = pt(map, px, py), 0
  for _, s in ipairs(l.fishSpots) do
    if s.src == "swim" then swims = swims + 1 end
    if s.map == map then
      local d = yd(here, s)
      if d and d <= SWIM_GAP_YD then return nil end
    end
  end
  if swims >= SWIM_MAX then return nil end
  local s = self:LearnSpot(map, px, py, "w")
  if s and (s.n or 0) == 0 then s.src = "swim" end
  return s
end

local function iconText(id)
  local ic = itemIcon(id)
  return ic and format("|T%s:14:14|t ", tostring(ic)) or ""
end

-- new #23: fishing from rank to stop (casts there, detour seconds of walk) as an offer (Value.Offer): each point's
-- Value.Point and the catch (Value.Loot a catch) against the casts' time at the plan's rate. Kept for /dr why; the
-- same question again within 10 s gets the same answer (Value.Point per point is not free).
function Fish:Offer(rank, stop, z, casts, detour, spc, now)
  local V = DR.Value
  if not (V and V.Offer and casts and stop > rank) then return nil end
  local level = DR.U.level()
  local key = format("%d:%d:%d:%d:%d:%s:%s:%s", rank, stop, level, floor(casts + 0.5), floor((detour or 0) + 0.5),
    tostring(DR.ProfPace and DR.ProfPace("Fishing")), tostring(DR.Appetite and DR.Appetite()), tostring(V.SideFactor(now)))
  local m = self.priced
  if m and m.key == key and now - m.t < 10 and now >= m.t then return m.r end
  local r = V.Offer({ kind = "fish", prof = "Fishing", skill = rank, points = stop - rank, level = level,
    loot = V.Loot("Fishing", nil, nil, level) * Fish.Catches(rank, stop, z), work = casts * (spc or Fish.K.SEC_PER_CAST),
    detour = detour or 0, casts = casts, now = now })
  V.Noted("fish", r, now)
  self.priced = { key = key, t = now, r = r }
  return r
end

-- #128: a buy tip (pole, lure) on screen BUY_SHOW_SEC without a purchase rests BUY_QUIET_SEC (the rest of the session
-- after the second round). One memory per item, not per vendor or wording: the tip came back ~45 times in 4 h (the
-- vendor alternated; it hid in every fight and returned as new advice). The X / Next buttons still work.
local BUY_SHOW_SEC, BUY_QUIET_SEC = 120, 1800
Fish.BUY_SHOW_SEC, Fish.BUY_QUIET_SEC = BUY_SHOW_SEC, BUY_QUIET_SEC
function Fish:BuyTip(out, key, text, item, now, adviceText)
  if DR.AdviceRefused and DR.AdviceRefused(key) then return end
  self.buyShown = self.buyShown or {}
  local m = self.buyShown[key]
  if not m then m = { shown = 0, rounds = 0 }; self.buyShown[key] = m end
  if m.quietUntil then
    if now < m.quietUntil then return end
    m.quietUntil = nil
  end
  if m.last then m.shown = m.shown + min(5, max(0, now - m.last)) end
  m.last = now
  if m.shown >= BUY_SHOW_SEC then
    m.rounds = m.rounds + 1
    m.shown, m.last = 0, nil
    m.quietUntil = m.rounds >= 2 and math.huge or now + BUY_QUIET_SEC
    return
  end
  out[#out + 1] = { text = text, c = { 0.5, 0.8, 1 }, prio = Fish.K.PRIO_BUY }
  -- (the advice log carries the item only: the vendor and the "in ~N min" change every few seconds)
  if DR.Advice then pcall(DR.Advice, DR, "buy", key, adviceText or text, { item = item }) end
end

-- DR.Fishing:Tick(out, map, px, py, now), Live:Tick's: adds tip lines to out, returns the errand waypoint {map, x, y,
-- prio PRIO_ERRAND, kind "fish", head, act} or nil.
function Fish:Tick(out, map, px, py, now)
  self.want = nil
  self:CheckSession(now)
  local okS, errS = pcall(self.LearnSwim, self, map, px, py, now)
  if not okS then DR:Error("fishing swim", errS) end
  local plan = self:Plan()
  if not plan or not (map and px and py) then self:ApplyButton() return nil end
  local g = plan.gear
  local wp
  local quiet = inCombat() or busy()
  local swimming = IsSwimming and P(IsSwimming()) or false
  -- at the water
  local spot, d, z, bad, why = self:NearWater(map, px, py, plan)
  if not spot and self.session and self.session.map == map then
    spot, z = { map = map, x = self.session.x, y = self.session.y, src = "own", sub = self.session.sub }, Fish.ZoneOf(map)
  end
  if not spot and bad and not quiet then
    -- #80: hostiles by this water: point at safer water
    local alt = (plan.nearest and plan.nearest.spot) or (plan.spot and spotKey(plan.spot) ~= spotKey(bad) and plan.spot)
      or (plan.next and plan.next.spot)
    local text = format("Hostiles by this water (%s, level %d): fish at %s instead", tostring(why.name), why.hi or 0,
      alt and Fish.Where(alt) or "safer water")
    out[#out + 1] = { text = text, c = { 1, 0.6, 0.3 }, prio = Fish.K.PRIO_TIP + 1 }
    if DR.Advice then pcall(DR.Advice, DR, "tip", "fish:unsafe", text, nil) end
  end
  local key = spot and spotKey(spot)
  -- walked away from water you were offered without casting: declined for 15 minutes
  local off = self.offered
  if off and off.key ~= key then
    local dd = yd(pt(map, px, py), off.spot)
    if (not dd or dd > Fish.K.LEAVE_YD) and not off.cast then
      self.declined = self.declined or {}
      self.declined[off.key] = now + Fish.K.DECLINE_SEC
      if DR.AdviceDone then pcall(DR.AdviceDone, DR, "fish:stop", "ignored") end
      self.offered = nil
    elseif not dd or dd > Fish.K.LEAVE_YD then
      self.offered = nil
    end
  end
  local urgent = self:Urgent()
  if spot and g.pole == nil and not g.bagPole then spot = nil end -- nothing to fish with: the buy tip below
  if spot and not quiet and not urgent and not swimming then
    local lure = Fish.PickLure(g.lures, plan.rank, g.bonus, z)
    if g.lureOn then lure = nil end
    local bonus = g.bonus + max(g.lureBonus, lure and lure.bonus or 0)
    -- #80: fish here up to where the next water on the route gets cheaper
    local nx = plan.next
    if nx and nx.map == map then nx = nil end
    local stop = Fish.StopAt(plan.rank, plan.to, z, bonus, nx and nx.z, nx and nx.bonus, nx and nx.detour, plan.spc)
    local casts = stop > plan.rank and Fish.Casts(plan.rank, stop, z, bonus)
        -- new #23: only when the session pays its casts (the walk to the water there and back as its detour)
    local offer = casts and self:Offer(plan.rank, stop, z, casts, DR.Value.DetourSec(2 * (d or 0)), plan.spc, now)
    if offer and not offer.take then casts = nil end
    if casts then
      local n, m = round5(casts), minutes(casts * plan.spc)
      local place = Fish.Place(spot, map)
      local head = format("Stop here: fish ~%d casts (~%d min) to reach %d", n, m, stop)
      local act
      if not g.pole and g.bagPole then
        act = format("%sEquip %s, then fish", iconText(g.bagPole), itemName(g.bagPole) or "your fishing pole")
        self.want = { item = g.bagPole }
      elseif lure then
        act = format("%sApply %s (+%d), then fish", iconText(lure.id), lure.name, lure.bonus)
        self.want = { item = lure.id, slot = Fish.K.MAIN_HAND, bonus = lure.bonus }
      else
        local cook = plan.cooking and plan.cooking[1]
        act = format("Fishing %d/%d at %s", plan.rank, stop, place)
        if cook then act = act .. DOT .. format("catch feeds Cooking (%s)", tostring(cook.recipe)) end
      end
      if self.hostileIdx then act = act .. DOT .. "no hostiles near" end
      -- the key carries what the texts say (Live keeps an unchanged waypoint table by key and title)
      local state = format("%s:%d:%d:%s", tostring(self.want and self.want.item or 0), n, stop,
        plan.cooking and plan.cooking[1] and "c" or "")
      wp = { map = map, x = spot.x, y = spot.y, prio = Fish.K.PRIO_ERRAND, kind = "fish", key = "fish:" .. key .. ":" .. state,
        title = "Fish: " .. place, head = head, act = act }
      if not self.offered or self.offered.key ~= key then self.offered = { key = key, spot = spot, t = now } end
      if DR.Advice then pcall(DR.Advice, DR, "errand", "fish:stop", head, nil) end
    end
  end
  -- ahead: where to fish, and what to buy for it
    -- new #23: water ahead is named only when fishing there to the milestone pays its casts and its detour
  local ahead = not wp and plan.spot and plan.when ~= "here" and not quiet
  if ahead and plan.casts and plan.z then
    local o = self:Offer(plan.rank, plan.to, plan.z, plan.casts, plan.detour or 0, plan.spc, now)
    if o and not o.take then ahead = false end
  end
  if ahead then
    local way = plan.detour and plan.detour <= Fish.K.ON_THE_WAY and "on the way" or format("~%ds detour", floor((plan.detour or 0) + 0.5))
    local text = format("Fish at %s%s%s (%s)", plan.place, DOT, way, plan.when)
    out[#out + 1] = { text = text, c = { 0.5, 0.8, 1 }, prio = Fish.K.PRIO_TIP }
    if DR.Advice then pcall(DR.Advice, DR, "tip", "fish:where", text, nil) end
  end
  if not quiet then
    local okO, own = pcall(Fish.OwnedPole)
    if not g.pole and not g.bagPole and not (okO and own) then -- #151: no pole anywhere (bank, skill) either
      local v = self:VendorAhead(POLE_BUY, map, px, py, now)
      if v then
        local text = format("Buy a Fishing Pole from %s in %s (%s)", tostring(v.vendor.name or "the fishing supplier"), v.place, v.when)
        self:BuyTip(out, "fish:pole:" .. POLE_BUY, text, POLE_BUY, now, "Buy a Fishing Pole")
      end
    elseif #g.lures == 0 and not g.lureOn then
      local zz = z or plan.z
      local want = zz and Fish.LureToBuy(plan.rank, g.bonus, zz)
      local v = want and self:VendorAhead(want.id, map, px, py, now)
      if not v and want and plan.rank >= 1 and Fish.CatchChance(plan.rank + g.bonus, zz) < 1 then
        -- the wanted lure has no vendor ahead: the biggest smaller one a vendor here or ahead sells (Nightcrawlers
        -- before a Shiny Bauble)
        for _, l in ipairs(Fish.LuresFor(plan.rank)) do
          if l.bonus < want.bonus then
            local vv = self:VendorAhead(l.id, map, px, py, now)
            if vv then want, v = l, vv break end
          end
        end
      end
      if v then
        local text = format("Buy %s (+%d) from %s in %s (%s)", want.name, want.bonus, tostring(v.vendor.name or "the vendor"), v.place, v.when)
        self:BuyTip(out, "fish:lure:" .. want.id, text, want.id, now, format("Buy %s (+%d)", want.name, want.bonus))
      end
    else
      self.buyShown = nil -- a pole or a lure in the bags: bought; the next need starts afresh (#128)
    end
  end
  self:ApplyButton()
  return wp
end

-- DingRushLureButton: a secure item button over the objective row's icon while the fishing
-- errand asks to apply a lure (target-slot 16) or equip a pole. Changed only out of combat.
function Fish:EnsureButton()
  if self.button then return self.button end
  if InCombatLockdown and InCombatLockdown() then return nil end
  local b = CreateFrame("Button", "DingRushLureButton", UIParent, "SecureActionButtonTemplate")
  b:SetSize(16, 16)
  b:SetFrameStrata("MEDIUM")
  if b.RegisterForClicks then b:RegisterForClicks("AnyUp", "AnyDown") end
  b:SetAttribute("type", "item")
  b:SetScript("PostClick", function(_, _, down)
    if down then return end
    local w = Fish.shown
    if w and w.bonus then Fish.lastLure = w.bonus end
    if DR.RecUI then DR:RecUI("fish-lure", w and w.item) end
    if DR.AdviceHit then DR:AdviceHit("item", w and w.item) end
  end)
  b:SetScript("OnEnter", function(self)
    local w = Fish.shown
    if not (GameTooltip and w) then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    if GameTooltip.SetItemByID then GameTooltip:SetItemByID(w.item) else GameTooltip:SetText(itemName(w.item) or "lure") end
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  b:Hide()
  self.button = b
  return b
end

function Fish:ApplyButton()
  if InCombatLockdown and InCombatLockdown() then
    self.pending = true
    return
  end
  self.pending = nil
  local UI = DR.UI
  local w = self.want
  local f = UI and UI.frame
  local row = UI and UI.rows and UI.rows.what
  -- only while the fishing errand has the main tile
  local onTile = UI and type(UI.last) == "table" and UI.last.errand == "fish"
  local show = w and onTile and f and f:IsShown()
  local b = show and self:EnsureButton() or self.button
  if not b then return end
  if not show then
    if b:IsShown() then b:Hide() end
    self.shown, self.buttonKey = nil, nil
    return
  end
  local left, top = row and row.GetLeft and row:GetLeft(), row and row.GetTop and row:GetTop()
  local key = format("%s|%s|%s|%s", tostring(w.item), tostring(w.slot), tostring(left), tostring(top))
  if key == self.buttonKey then return end
  self.buttonKey, self.shown = key, w
  b:SetAttribute("item", "item:" .. w.item)
  b:SetAttribute("target-slot", w.slot) -- nil clears it (equipping a pole has no target)
  if left and top then
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top - 1)
  end
  b:Show()
end

---------------------------------------------------------------------------
-- Sessions and spots: casts, catches, skill; the fi record
---------------------------------------------------------------------------
local fishName
local function isFishing(spellID)
  spellID = P(spellID)
  if type(spellID) ~= "number" then return false end
  if FISH_SPELL[spellID] then return true end
  local get = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
  if not get then return false end
  if fishName == nil then
    local ok, n = pcall(get, 7620)
    fishName = ok and type(n) == "string" and n or false
  end
  if not fishName then return false end
  local ok, n = pcall(get, spellID)
  return ok and n == fishName
end

-- A cast at the player's spot: remember the spot (merged within 20 yd) and count it.
function Fish:LearnSpot(map, x, y, field)
  local l = store()
  if not (l and map and x and y) then return nil end
  local here = pt(map, x, y)
  local best, bd
  for _, s in ipairs(l.fishSpots) do
    if s.map == map then
      local d = yd(here, s)
      if d and d <= Fish.K.SPOT_MERGE_YD and (not bd or d < bd) then best, bd = s, d end
    end
  end
  if not best then
    if #l.fishSpots >= Fish.K.SPOTS_MAX then
      local oldest, oi
      for i, s in ipairs(l.fishSpots) do if not oldest or (s.t or 0) < oldest then oldest, oi = s.t or 0, i end end
      table.remove(l.fishSpots, oi)
    end
    local sub = GetSubZoneText and P(GetSubZoneText())
    local zone = GetRealZoneText and P(GetRealZoneText())
    best = { map = map, x = floor(x * 10 + 0.5) / 10, y = floor(y * 10 + 0.5) / 10, n = 0, c = 0,
      sub = (type(sub) == "string" and sub ~= "" and sub ~= zone) and sub or nil }
    l.fishSpots[#l.fishSpots + 1] = best
    self.spotsN = (self.spotsN or 0) + 1
  end
  best[field] = (best[field] or 0) + 1
  best.t = time()
  return best
end

function Fish:OnCast()
  local map, x, y = DR.Pos()
  map, x, y = P(map), P(x), P(y)
  local now = GetTime()
  local s = self.session
  if s and (s.map ~= map or (x and (yd(pt(map, x, y), s) or 0) > Fish.K.SESSION_MOVE_YD)) then self:EndSession() s = nil end
  local rank = self:Skill()
  if not s then
    local sub = GetSubZoneText and P(GetSubZoneText())
    s = { start = DR.Now and DR.Now() or 0, t0 = now, map = map, x = x, y = y, casts = 0, catches = 0, before = rank,
      sub = type(sub) == "string" and sub or nil, lure = 0 }
    self.session = s
  end
  local l = store()
  if l and s.lastCast and now - s.lastCast <= 40 then
    l.fishStats.casts = (l.fishStats.casts or 0) + 1
    l.fishStats.sec = (l.fishStats.sec or 0) + (now - s.lastCast)
  end
  s.casts, s.lastCast, s.last = s.casts + 1, now, DR.Now and DR.Now() or 0
  s.after = rank or s.after
  local g = self:Gear(rank)
  if g.lureOn then s.lure = max(s.lure or 0, g.lureBonus) end
  if self.offered then self.offered.cast = true end
  if DR.Value and DR.Value.SideNote then DR.Value.SideNote(Fish.SecPerCast(), now) end -- new #23: side time
  if DR.AdviceHit then pcall(DR.AdviceHit, DR, "kind", "fish") end
  self:LearnSpot(map, x, y, "n")
  self.plan = nil
end

function Fish:OnLoot()
  local s = self.session
  if not s then return end
  local fishing = IsFishingLoot and P(IsFishingLoot())
  if fishing == nil then fishing = s.lastCast and GetTime() - s.lastCast <= Fish.K.CATCH_GRACE end
  if not fishing then return end
  s.catches, s.last = s.catches + 1, DR.Now and DR.Now() or s.last
  self:LearnSpot(s.map, s.x, s.y, "c")
end

function Fish:OnSkill(value)
  local s = self.session
  if s then s.after = value end
  self.plan = nil
end

-- One "fi" record per session (its fields: core/Recorder.lua's header).
function Fish:EndSession()
  local s = self.session
  self.session = nil
  if not s then return end
  local rank = self:Skill()
  local after = s.after or rank
  if s.before and rank and rank > (after or 0) then after = rank end
  DR:Rec("fi", s.start, s.last or s.start, s.casts, s.catches, s.before, after, s.map, s.x, s.y, s.lure or 0, s.sub)
end

function Fish:CheckSession(now)
  local s = self.session
  if not s then return end
  now = now or GetTime()
  if now - (s.lastCast or s.t0) > Fish.K.SESSION_GAP then self:EndSession() return end
  local map, x, y = DR.Pos()
  map, x, y = P(map), P(x), P(y)
  if map ~= s.map or (x and (yd(pt(map, x, y), s) or 0) > Fish.K.SESSION_MOVE_YD) then self:EndSession() end
end

DR:On("UNIT_SPELLCAST_CHANNEL_START", function(_, unit, _, spellID)
  if P(unit) ~= "player" or not isFishing(spellID) then return end
  Fish:OnCast()
end)
DR:On("LOOT_OPENED", function() Fish:OnLoot() end)
DR:On("CHAT_MSG_SKILL", function(_, msg)
  msg = P(msg)
  if type(msg) ~= "string" then return end
  local skill, value = msg:match("Your skill in (.+) has increased to (%d+)")
  if skill == "Fishing" then Fish:OnSkill(tonumber(value)) end
end)
DR:On("PLAYER_REGEN_ENABLED", function() if Fish.pending then Fish:ApplyButton() end end)
-- #151: the bank's poles, cached while it is open
DR:On("BANKFRAME_OPENED", DR.Safe("fishing bank", function() Fish.ScanBank() end))
DR:On("PLAYERBANKSLOTS_CHANGED", DR.Safe("fishing bank", function() Fish.ScanBank() end))
DR:On("PLAYER_LOGOUT", function() Fish:EndSession() end)
DR:On("PLAYER_LOGIN", function()
  C_Timer.NewTicker(5, DR.Safe("fishing session", function() Fish:CheckSession() end))
end)
