-- DingRush XP buffs, part 2: the route ahead (timeline), the nudge, route BUFF steps and the use button.
local _, DR = ...
local XB = DR.XPBuff
local format, floor, max, min = string.format, math.floor, math.max, math.min
local tonumber, tostring, type = tonumber, tostring, type
local P, store, inCombat, itemName = XB._.P, XB._.store, XB._.inCombat, XB._.itemName
local itemIcon = XB._.itemIcon

-- The route ahead: minutes until kill XP, and kill minutes in the next hour
local function killStep(s)
  if type(s) ~= "table" then return false end
  if XB.KILL_TYPES[s.type] or s.enroute or s.node == "grind" or s.node == "dungeon" then return true end
  return s.type == "COMPLETE" and (s.mobs ~= nil or s.area ~= nil or (tonumber(s.xp) or 0) > 0
    or (tonumber(s.killXP) or 0) > 0)
end

-- #166: the plan's timeline from where you stand: each step's predicted seconds with the walk or flight to it, and
-- the XP it earns (kill XP over its work, quest XP at a turn-in's end). A trainer, vendor, flight, hearth: no kill XP.
do
  XB.TALK = { ACCEPT = DR.Model.K.TALK_SEC, TURNIN = DR.Model.K.HANDIN_SEC, GETFP = 10, NOTE = 0 }
  XB.TRAIN_SEC = 60
  XB.NEAR_BEST = 0.85   -- eating now must cover this share of what eating at the first kill would
  XB.TL_EVERY = 2       -- the timeline is worked out again after this many seconds (or another step / route)
  XB.TL_MOVE_YD = 10    -- #182: ... once you moved this far from where it was made (else after Live.MEMO_SEC)
  XB.TL_HORIZON = 7800  -- plan seconds looked at (the bag's 2 h and the lead)
  XB.TL_STEPS = 60
  -- what you do before the kills that is no place to eat: a kill-XP buff waits until after it
  XB.FOOD_STOP = { TRAIN = true, BUY = true, SELL = true, FLY = true, RUN = true, TRAVEL = true, HEARTH = true,
    BIND = true, LOGOFF = true, GETFP = true, DEATHWARP = true, BOAT = true, CRAFT = true, AH = true }

  local function travelFn()
    local R, RP = DR.Router, DR.Replan
    if R and R.Loaded and R.TravelSec and R:Loaded() then return function(a, b) return R:TravelSec(a, b) end end
    if RP and RP.LiveTravel then return RP.LiveTravel end
    return function(a, b)
      local d = DR.Nav.PointDistance(a, b)
      return d and d * DR.Model.K.PATH / DR.Model.K.RUN or 300
    end
  end

  -- XP per second: the rate the header's "level up in" uses (your pace, the route's median, its plan), else the
  -- one price's (#262, Plan.XPRate "buff": 1 / the bid with xpBuff; off: the usual rate of the level)
  function XB.Rate()
    local N = DR.Nav
    local UI = DR.UI
    local ok, r = false, nil
    if UI and UI.LevelUpRate and N then ok, r = pcall(UI.LevelUpRate, N) end
    r = ok and tonumber(r) or nil
    if r and r > 0 then return r / 3600 end
    local lvl = (N and N.MyLevel and N.MyLevel()) or 30
    local xmax = (N and N.MyXPMax and N.MyXPMax()) or 400
    return (DR.Plan.XPRate(lvl, "buff", nil, xmax))
  end

  -- #252 S5: with Plan.K.foodSec, the seconds an XP is worth (the bid, Plan.XPSec); else nil: today's pace rules
  local function bidSec()
    local Pl = DR.Plan
    if not (Pl and Pl.K and Pl.K.foodSec and Pl.XPSec) then return nil end
    local N = DR.Nav
    local bid = Pl.XPSec(N and N.MyLevel and N.MyLevel() or nil)
    return tonumber(bid)
  end

  local function work(s)
    local m = tonumber(s.minutes)
    if m then return m * 60 end
    if s.type == "TRAIN" then return XB.TRAIN_SEC end
    return XB.TALK[s.type] or 0
  end

  -- XB:Timeline() -> { rate = XP/s, {s, i, t0 (it starts: the leg first), k0 (the work starts), t1, kx, qx, kill}, ...}
  -- A step's minutes are its work; on a planner route they hold the leg to it, so the leg is split off them.
  -- kx: killXP, a kill step's xp, else its seconds at your rate.
  function XB:Timeline(now)
    local N = DR.Nav
    local n = DingRushLog and DingRushLog.nav
    if not (N and N.steps and n and n.step) then return nil end
    now = now or GetTime()
    local c = self.tl
    local same = c and c.step == n.step and c.route == N.route and c.n == #N.steps
    if same and now - (c.chk or c.at) < XB.TL_EVERY then return c.tl end
    local m, px, py = DR.Pos() -- #182: only when it may be worked out again
    -- #182: past TL_EVERY the same step and route keep it while you stand within TL_MOVE_YD of where it was made (its
    -- legs start there), at most Live.MEMO_SEC (the XP rate moves slowly); TL_EVERY with Live's memos off
    local L = DR.Live
    if same and not (L and L.noMemo) and now - c.at < ((L and L.MEMO_SEC) or 10) then
      local d = (c.pos and m and px and py and N.PointDistance) and N.PointDistance({ map = m, x = px, y = py }, c.pos)
      if (c.pos == nil and not (m and px and py)) or (d and d <= XB.TL_MOVE_YD) then c.chk = now return c.tl end
    end
    local route = type(N.route) == "table" and N.route or {}
    local v2 = (tonumber(route.version) or 1) >= 2
    local quests = type(route.quests) == "table" and route.quests or {}
    local travel = travelFn()
    local rate = XB.Rate()
    local pos = (m and px and py) and { map = m, x = px, y = py } or nil
    local tl = { rate = rate }
    local t = 0
    for i = n.step, min(#N.steps, n.step + XB.TL_STEPS) do
      local s = N.steps[i]
      if type(s) == "table" then
        local w = work(s)
        local leg = 0
        if pos and N.HasPos(s) then
          local d = N.PointDistance(pos, s)
          if d and d <= (tonumber(s.radius) or 0) then
            leg = 0 -- already there (in the camp)
          else
            local ok, v = pcall(travel, pos, s)
            leg = ok and tonumber(v) or 0
            -- a planner step's minutes hold the leg to it: split it off (the first one's leg is from here)
            if v2 and tonumber(s.minutes) and i > n.step then
              leg = min(leg, 0.7 * w)
              w = w - leg
            end
          end
        end
        local kill = killStep(s)
        local kx, qx = 0, 0
        if kill then
          kx = tonumber(s.killXP) or tonumber(s.xp) or 0
          if kx <= 0 and not bidSec() then kx = w * rate end -- foodSec: a step with no kill XP counts none
        elseif s.type == "TURNIN" then
          local qi = s.q and quests[s.q]
          qx = tonumber(s.xp) or (type(qi) == "table" and tonumber(qi.xp)) or 0
        end
        local e = { s = s, i = i, t0 = t, k0 = t + leg, t1 = t + leg + w, kx = kx, qx = qx, kill = kill }
        tl[#tl + 1] = e
        t = e.t1
        if N.HasPos(s) then pos = { map = s.map, x = s.x, y = s.y } end
        if type(s.tp) == "table" and s.tp.map then pos = s.tp end
        if t >= XB.TL_HORIZON then break end
      end
    end
    self.tl = { step = n.step, route = N.route, n = #N.steps, at = now, tl = tl,
      pos = (m and px and py) and { map = m, x = px, y = py } or nil }
    return tl
  end

  -- The XP a buff eaten at plan second `from` covers: kill XP, with scope "all" also the turn-ins inside it.
  function XB.WindowXP(tl, from, dur, scope)
    local z = from + dur
    local xp = 0
    for _, e in ipairs(tl or {}) do
      if e.k0 >= z then break end
      if e.kx > 0 then
        local len = e.t1 - e.k0
        if len <= 0 then
          if e.k0 >= from then xp = xp + e.kx end
        else
          xp = xp + e.kx * max(0, min(z, e.t1) - max(from, e.k0)) / len
        end
      end
      if scope == "all" and e.qx > 0 and e.t1 >= from and e.t1 <= z then xp = xp + e.qx end
    end
    return xp
  end

  -- Plan seconds until the first kills, when they are close (within FOOD_LEAD minutes, no stop before them):
  -- lead, timeline; else nil, why.
  function XB:KillLead(now)
    local tl = self:Timeline(now)
    if not tl or #tl == 0 then return nil, "no route" end
    local k
    for j, e in ipairs(tl) do
      if e.kill then k = j break end
      local s = e.s
      if XB.FOOD_STOP[s.type] or (s.node and s.node ~= "grind" and s.node ~= "dungeon") then
        return nil, format("%s first", tostring(s.type):lower())
      end
    end
    if not k then return nil, "no kills ahead" end
    local lead = tl[k].k0
    if lead > XB.FOOD_LEAD * 60 then return nil, format("kills in %d min", floor(lead / 60 + 0.5)) end
    return lead, tl
  end

  -- true, info when a kill-XP buff pays now: kills within FOOD_LEAD min with no stop before them (KillLead), the XP it
  -- covers pays for its setup, and eating now covers NEAR_BEST of what eating at the first kill would; else nil, why.
  function XB:FoodTime(rec, now)
    local lead, tl = self:KillLead(now)
    if not lead then return nil, tl end
    local dur = tonumber(rec.dur) or 900
    local p = (tonumber(rec.pct) or 0) / 100
    local vNow = p * XB.WindowXP(tl, 0, dur, rec.scope)
    local vBest = p * XB.WindowXP(tl, lead, dur, rec.scope)
    local setup = tonumber(rec.setup) or 10
    local bid = bidSec()
    -- foodSec: the covered XP at the bid against the setup seconds; else the setup at your pace, in XP
    local cost = bid and setup / max(bid, 1e-9) or setup * tl.rate
    local info = { lead = lead, now = vNow, best = vBest, cost = cost }
    if vNow < cost then return nil, "it doesn't pay", info end
    if vNow < XB.NEAR_BEST * vBest then return nil, "better at the kills", info end
    return true, info
  end
end

function XB:Ahead()
  local tl = self:Timeline()
  if not tl then return nil end
  local first, kill = nil, 0
  for _, e in ipairs(tl) do
    if e.t0 >= 3600 then break end
    if e.kill then
      first = first or e.k0 / 60
      kill = kill + max(0, min(e.t1, 3600) - min(e.k0, 3600)) / 60
    end
  end
  return first, kill
end

function XB:AtStop(now)
  if IsResting and P(IsResting()) then return true end
  if self.hearthT and now - self.hearthT <= XB.HEARTH_STOP then return true end
  local N = DR.Nav
  local cur = N and N.Current and N:Current()
  if cur and XB.STOP_TYPES[cur.type] then
    local d = N.StepDistance and N.HasPos and N.HasPos(cur) and N.StepDistance(cur)
    if cur.type == "LOGOFF" or cur.type == "HEARTH" or (d and d <= 40) then return true end
  end
  return N and N.logoffAdvice ~= nil or false
end

-- The nudge
local function pctText(rec)
  local p = tonumber(rec.pct) or 0
  local s = (p == floor(p)) and format("%d", p) or format("%.1f", p)
  return ((rec.src and rec.src.pct == "known" and not XB.KNOWN[rec.name or ""]) and "~" or "") .. s
end

local function durText(sec)
  sec = tonumber(sec)
  if not sec or sec <= 0 then return nil end
  if sec >= 3600 and sec % 3600 == 0 then return format("%d h", sec / 3600) end
  return format("%d min", floor(sec / 60 + 0.5))
end

function XB.Text(rec, stacksNow)
  local what = rec.scope == "kills" and "kill XP" or "XP"
  local d = durText(rec.dur)
  if rec.kind == "food" then
    return format("Eat %s: +%s%% %s%s", tostring(rec.name), pctText(rec), what, d and (" for " .. d) or "")
  end
  local n = tonumber(rec.stacks) or 1
  if rec.kind == "bag" or n > 1 then
    local per = (tonumber(rec.setup) or 60 * n) / n
    local left = n - (stacksNow or 0)
    local rest = per >= 60 and format("%d min", floor(per / 60 + 0.5)) or format("%d s", per)
    return format("Rest in the %s %s%s: +%s%% %s%s", tostring(rec.name), rest,
      n > 1 and format(" (\195\151%d%s)", left, (stacksNow or 0) > 0 and " more" or "") or "", pctText(rec), what,
      d and (" for " .. d) or "")
  end
  return format("Use %s: +%s%% %s%s", tostring(rec.name), pctText(rec), what, d and (" for " .. d) or "")
end

function XB:Dismiss(id)
  id = id or (self.offer and self.offer.id)
  if not id then return end
  self.dismissed[id] = GetTime() + XB.DISMISS
  if DR.AdviceDone then DR:AdviceDone("xpbuff:" .. id, "dismissed") end
  self.offer = nil
  self:ApplyButton()
end

-- Is any XP-buff food in the bags (Live's plain Well Fed nudge leaves it to this file)?
function XB:HasFood()
  for id, rec in pairs(store() or {}) do
    if rec.kind == "food" and (self.counts[id] or 0) > 0 and (tonumber(rec.pct) or 0) > 0 then return true end
  end
  return false
end

-- Why one buff item would be offered now: text, or nil. In the bags, off cooldown, not dismissed. Food: its buff
-- missing or under FOOD_LEFT s, per XB:FoodTime. The bag: at a stop you make anyway with kills within AHEAD_MIN,
-- or missing before LONG_KILL kill minutes in the next hour.
function XB:Want(id, rec, now, first, kill, atStop)
  if (self.counts[id] or 0) <= 0 or (tonumber(rec.pct) or 0) <= 0 then return nil end
  if (self.dismissed[id] or 0) > now then return nil end
  local cd = self:Cooldown(id)
  if cd and cd > 0 then return nil end
  local left, stacks = self:Left(id)
  if left == nil then return nil end
  local full = tonumber(rec.stacks) or 1
  if rec.kind == "food" or (rec.kind ~= "bag" and rec.scope == "kills") then
    -- #166: a kill-XP buff right before the kills (or while you fight in them), when it pays its setup
    if left > XB.FOOD_LEFT or not self:FoodTime(rec, now) then return nil end
    return XB.Text(rec)
  end
  local missing = left <= XB.FOOD_LEFT
  if not missing and not (atStop and stacks < full) then return nil end
  local ok = (atStop and first and first <= XB.AHEAD_MIN) or (missing and kill >= XB.LONG_KILL and first and first <= 5)
  if not ok then return nil end
  return XB.Text(rec, missing and 0 or stacks)
end

-- The bags and the auras, out of combat. The kill and hand-in records need the buffs with the live hints off too (/dr only).
function XB:Scan(now)
  -- #182: a bag, aura or combat-end event marks the scan dirty; with nothing marked, every SCAN_FLOOR s heals a
  -- missed one (SCAN_EVERY with Live's memos off)
  local L = DR.Live
  local every = (L and L.noMemo) and XB.SCAN_EVERY or XB.SCAN_FLOOR
  if self.scanT and now - self.scanT < every and not (self.dirty and now - self.scanT >= 2) then return end
  if inCombat() then return end
  self.scanT, self.dirty = now, nil
  local ok, err = pcall(self.ScanBags, self)
  if not ok then DR:Error("xpbuff bags", err) end
  ok, err = pcall(self.ScanAuras, self)
  if not ok then DR:Error("xpbuff auras", err) end
end

-- XB.offer: the nudge (#143: a NOW action, the NOW card's buff row); never in combat, dead or on a taxi. A route BUFF
-- step is the step itself (Navigator's Use row uses the item): no tip doubles it.
function XB:Tick(now)
  now = now or GetTime()
  self:Scan(now)
  local offer
  local N = DR.Nav
  local cur = N and N.Current and N:Current()
  local tc = DR.Live and DR.Live.tc -- #182: inside the live tick, what it read already
  local dead, taxi
  if tc and tc.dead ~= nil then dead = tc.dead else dead = UnitIsDeadOrGhost and P(UnitIsDeadOrGhost("player")) end
  if tc and tc.taxi ~= nil then taxi = tc.taxi
  elseif not dead then taxi = UnitOnTaxi and P(UnitOnTaxi("player")) end
  if not (inCombat() or dead or taxi) then
    local first, kill = self:Ahead()
    local atStop -- #182: worked out for the first item Want can offer (in the bags, with a bonus)
    local best
    for id, rec in pairs(store() or {}) do
      local stepHere = cur and cur.type == "BUFF" and (cur.item == id or cur.name == rec.name)
      if atStop == nil and first and not stepHere and (self.counts[id] or 0) > 0 and (tonumber(rec.pct) or 0) > 0 then
        atStop = self:AtStop(now) and true or false
      end
      local text = not stepHere and first and self:Want(id, rec, now, first, kill or 0, atStop) or nil
      if text then
        local rank = (rec.kind == "bag" and atStop) and 3 or rec.kind == "food" and 2 or 1
        if not best or rank > best.rank then
          best = { id = id, name = rec.name, kind = rec.kind, text = text, rank = rank, link = "item:" .. id,
            icon = itemIcon(id), rec = rec }
        end
      end
    end
    offer = best
  end
  if offer and DR.Advice then pcall(DR.Advice, DR, "xpbuff", "xpbuff:" .. offer.id, offer.text, { item = offer.id }) end
  self.offer = offer
  return offer
end

-- Hover lines for the tip row, as an DR.Tip list (#82): a short title, label/value rows, notes.
function XB:TipLines(o)
  o = o or self.offer
  if not o then return nil end
  local rec = o.rec or {}
  local src = rec.src or {}
  local out = { { title = tostring(o.name or rec.name or "XP buff") } }
  out[#out + 1] = { "Bonus", format("+%s%% %s%s", pctText(rec), rec.scope == "kills" and "kill XP" or "all XP",
    (tonumber(rec.stacks) or 1) > 1 and format(" (%d stacks)", rec.stacks) or "") }
  local d = durText(rec.dur)
  if d then out[#out + 1] = { "Lasts", d .. (rec.kind == "bag" and " of play" or "") } end
  if (tonumber(rec.setup) or 0) > 0 then
    out[#out + 1] = { "Takes", rec.setup >= 60 and format("%d min", floor(rec.setup / 60 + 0.5)) or format("%d s", rec.setup) }
  end
  if rec.kind == "bag" then out[#out + 1] = "It pauses while you're logged out." end
  local guess = {}
  for _, f in ipairs({ "pct", "dur", "cd" }) do if src[f] == "known" or not src[f] then guess[#guess + 1] = f end end
  if #guess > 0 then out[#out + 1] = { "Not measured yet", table.concat(guess, ", ") } end
  out[#out + 1] = { gap = true }
  out[#out + 1] = "|cff8cbfffClick the icon: use it. Right-click: not for 30 min|r"
  return out
end

-- The item for a route BUFF step (Navigator's Use row): {id, name, link, icon, text} or nil.
function XB:StepItem(s)
  local id = tonumber(s.item)
  if not id then
    for k, rec in pairs(store() or {}) do if rec.name == s.name and (self.counts[k] or 0) > 0 then id = k end end
  end
  if not id or (self.counts[id] or 0) <= 0 then return nil end
  local name = itemName(id) or s.name
  return { id = id, name = name, link = "item:" .. id, icon = itemIcon(id),
    text = format("+%s%% %s", tostring(s.pct or "?"), s.scope == "kills" and "kill XP" or "XP") }
end

-- A route BUFF step is done when its buff is up (food: over a minute left; the bag: every stack),
-- or it can't be done: none in the bags, on cooldown, dismissed, or a fight started meanwhile.
function XB:StepDone(s, isCurrent)
  local id = tonumber(s.item)
  local rec
  for k, r in pairs(store() or {}) do
    if (id and k == id) or (not id and r.name == s.name) then id, rec = k, r end
  end
  if not id then return self.scanT ~= nil end -- scanned and never seen in the bags
  if (self.counts[id] or 0) <= 0 then return true end
  if (self.dismissed[id] or 0) > GetTime() then return true end
  local cd = self:Cooldown(id)
  if cd and cd > 0 then return true end
  if isCurrent and DR.Nav and DR.Nav.flags and DR.Nav.flags.fought then return true end
  local left, stacks = self:Left(id)
  if not left then return false end
  local full = tonumber((rec and rec.stacks) or s.stacks) or 1
  local kind = rec and rec.kind or (s.stacks and "bag") or "food"
  if kind == "food" or (kind ~= "bag" and (rec and rec.scope or s.scope) == "kills") then
    if left > XB.FOOD_LEFT then return true end
    -- #166: the planner's food step stands right before the kills, the leg to them inside their step: while
    -- they are still a flight, a town or a trainer away it is passed, and the buff is offered at the kills
    if isCurrent and not self:KillLead() then return true end
    return false
  end
  return left > XB.FOOD_LEFT and (stacks or 0) >= full
end

-- #77 cooking tie-in: how many to keep for the buff's uptime (BUFF steps ahead on the route, else
-- the kill minutes in the next hours / duration), and the bag-mark reason.
local function recFor(id)
  local rec = (store() or {})[id]
  if rec then return rec end
  for name, k in pairs(XB.KNOWN) do
    if k.item == id then
      local r = { name = name, src = {} }
      for f, v in pairs(k) do r[f] = v end
      return r
    end
  end
  return nil
end

function XB:KeepCount(id)
  local rec = recFor(id)
  if not (rec and rec.kind == "food" and (tonumber(rec.pct) or 0) > 0) then return 0 end
  local N = DR.Nav
  local n = DingRushLog and DingRushLog.nav
  local steps, kill = 0, 0
  if N and N.steps and n and n.step then
    for i = n.step, #N.steps do
      local s = N.steps[i]
      if s.type == "BUFF" and (tonumber(s.item) == id or s.name == rec.name) then steps = steps + 1 end
      if killStep(s) then kill = kill + (tonumber(s.minutes) or 0) end
    end
  end
  if steps > 0 then return steps end
  local dur = max(60, tonumber(rec.dur) or 900)
  return min(20, max(4, floor(kill * 60 / dur + 0.5)))
end

function XB:KeepWhy(id)
  local rec = recFor(id)
  if not (rec and (tonumber(rec.pct) or 0) > 0) then return nil end
  if rec.kind ~= "food" then return format("XP buff: +%s%% %s", pctText(rec), rec.scope == "kills" and "kill XP" or "XP") end
  return format("XP buff: +%s%% kill XP for %s (keep %d)", pctText(rec), durText(rec.dur) or "a while", self:KeepCount(id))
end

-- The secure item button at the start of the buff row (#143): made and changed out of combat only; left-click
-- uses the item, right-click dismisses.
XB.SIZE = 14
function XB:EnsureButton()
  if self.button then return self.button end
  if InCombatLockdown and InCombatLockdown() then return nil end
  local b = CreateFrame("Button", "DingRushXPBuffButton", UIParent, "SecureActionButtonTemplate")
  b:SetSize(XB.SIZE, XB.SIZE)
  b:SetFrameStrata("MEDIUM")
  local f = DR.UI and DR.UI.frame
  if f and f.GetFrameLevel and b.SetFrameLevel then b:SetFrameLevel((f:GetFrameLevel() or 1) + 5) end
  if b.RegisterForClicks then b:RegisterForClicks("AnyUp", "AnyDown") end
  b:SetAttribute("type1", "item") -- left button only: the right button dismisses (PostClick)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints(b)
  b:SetScript("PostClick", function(_, button, down)
    if down then return end
    local o = XB.shown
    if button == "RightButton" then
      XB:Dismiss(o and o.id)
      if DR.UI and DR.UI.Refresh then DR.UI:Refresh() end
      return
    end
    if o then
      XB.used = { item = o.id, t = GetTime(), kind = o.kind, button = true }
      XB.dirty = true
    end
    if DR.RecUI then DR:RecUI("xpbuff-use", o and o.id) end
  end)
  b:SetScript("OnEnter", function(self)
    local o = XB.shown
    if not (GameTooltip and o) then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    if GameTooltip.SetItemByID then GameTooltip:SetItemByID(o.id) else GameTooltip:SetText(tostring(o.name)) end
    if DR.Tip then DR.Tip.Note(GameTooltip, "Right-click: not for 30 min", { 0.55, 0.75, 1 }) end -- #82
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  b:Hide()
  self.button = b
  return b
end

-- Show the button at the start of the NOW card's buff row while it shows the nudge (#143: UI.buffShown).
function XB:ApplyButton()
  if InCombatLockdown and InCombatLockdown() then
    self.pending = true
    return
  end
  self.pending = nil
  local UI = DR.UI
  local f = UI and UI.frame
  local o = self.offer
  local show = o and f and f:IsShown() and UI.buffShown
  local b = show and self:EnsureButton() or self.button
  if not b then return end
  if not show then
    if b:IsShown() then b:Hide() end
    self.shown, self.buttonKey = nil, nil
    return
  end
  local left, top = f:GetLeft(), f:GetTop()
  local y = UI.RowY and UI.RowY("buff") or -66
  local key = format("%s|%s|%s|%s", tostring(o.id), tostring(left), tostring(top), tostring(y)) -- #140: the row moves
  if key == self.buttonKey and b:IsShown() then self.shown = o return end
  self.buttonKey, self.shown = key, o
  b:SetAttribute("item", o.link)
  b.icon:SetTexture(o.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
  if left and top then
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left + (UI.NEXT_X or 10), top + y + 1)
  end
  b:Show()
end

---------------------------------------------------------------------------

XB._.durText = durText
